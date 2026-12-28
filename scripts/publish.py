"""Stage signed Tide downloads privately, then publish complete releases to the store."""
import hashlib
import os
from pathlib import Path
import sys

import boto3
from botocore.exceptions import ClientError

from scripts.stamp_version import parse_version, release_version


PREFIX = {"mac": "releases", "windows": "releases/windows"}


def artifacts(platform, version):
    parse_version(version)
    if platform == "windows":
        return [f"Tide-{version}-Windows-x64.msi"]
    return [f"Tide-{version}-{arch}.{ext}" for arch in ("arm64", "x64") for ext in ("dmg", "zip")]


def pending(s3, bucket, version, commit, platforms=PREFIX):
    """Read both pointers before any writes. A retry can finish a split promotion."""
    target = parse_version(version)
    updates = {}
    for platform in platforms:
        key = f"{PREFIX[platform]}/latest.txt"
        old = s3.get_object(Bucket=bucket, Key=key)
        previous = old["Body"].read().decode().strip()
        print(f"{platform} currently serves {previous or 'no version'}")
        if previous == version and commit and old["Metadata"].get("commit") == commit:
            continue
        if previous and parse_version(previous) >= target:
            raise ValueError(f"{platform} version must exceed {previous}")
        updates[key] = old["ETag"]
    return updates


def stage(s3, bucket, version, folder, platform, commit):
    paths = [folder / name for name in artifacts(platform, version)]
    if not all(path.stat().st_size > 0 for path in paths):
        raise ValueError("Empty artifact")
    for path in paths:
        obj = dict(Bucket=bucket, Key=f"{PREFIX[platform]}/{version}/{path.name}")
        body = path.read_bytes()
        digest = hashlib.sha256(body).hexdigest()
        metadata = {"sha256": digest, "commit": commit}
        try:
            s3.put_object(**obj, Body=body, IfNoneMatch="*", Metadata=metadata,
                          ContentDisposition=f'attachment; filename="{path.name}"')
        except ClientError as error:
            if error.response["ResponseMetadata"]["HTTPStatusCode"] != 412:
                raise
            if s3.head_object(**obj)["Metadata"] != metadata:
                raise ValueError(f"Conflicting artifact {path.name}. Use a new version.") from error
        print(f"{digest}  {path.name}")


def promote(s3, bucket, version, commit, platforms=PREFIX):
    updates = pending(s3, bucket, version, commit, platforms)
    for platform in platforms:
        for name in artifacts(platform, version):
            key = f"{PREFIX[platform]}/{version}/{name}"
            obj = s3.get_object(Bucket=bucket, Key=key)
            digest = hashlib.sha256(obj["Body"].read()).hexdigest()
            if not obj["ContentLength"] or obj["Metadata"] != {"sha256": digest, "commit": commit}:
                raise ValueError(f"Unverified release file {key}")
    for key, etag in updates.items():
        s3.put_object(Bucket=bucket, Key=key, Body=version.encode(), IfMatch=etag, Metadata={"commit": commit})
        print(f"Published {version} to {key}")


def publish(s3, bucket, version, folder):
    """Standalone Mac-only CodeBuild path."""
    commit = os.environ.get("COMMIT", "")
    pending(s3, bucket, version, commit, ["mac"])
    stage(s3, bucket, version, folder, "mac", commit)
    promote(s3, bucket, version, commit, ["mac"])


def main():
    s3 = boto3.client("s3", region_name="eu-north-1")
    bucket = os.environ["RELEASE_BUCKET"]
    if len(sys.argv) == 2:
        publish(s3, bucket, sys.argv[1], Path("dist"))
        return
    command, version = sys.argv[1:]
    commit = os.environ["GITHUB_SHA"]
    if not commit or not bucket or "preview" in bucket:
        raise ValueError("Missing commit or invalid production bucket")
    if command == "plan":
        calculated = release_version()
        if version and version != calculated:
            raise ValueError(f"Expected {version}, calculated {calculated}")
        updates = pending(s3, bucket, calculated, commit)
        print(f"Tide {calculated} for {commit}")
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            print(f"version={calculated}", file=output)
            print(f"publish={'true' if updates else 'false'}", file=output)
    elif command == "promote":
        promote(s3, bucket, version, commit)
    elif command in PREFIX:
        stage(s3, bucket, version, Path("dist"), command, commit)
    else:
        raise ValueError("Unknown release command")


if __name__ == "__main__":
    main()
