"""Publish a complete notarized release. Only advance the pointer after all uploads."""
import hashlib
import os
from pathlib import Path
import sys

import boto3
from botocore.exceptions import ClientError


def publish(s3, bucket, version, folder):
    pointer = dict(Bucket=bucket, Key="releases/latest.txt")
    old = s3.get_object(**pointer)
    previous = old["Body"].read().decode().strip()
    if previous and tuple(map(int, previous.split("."))) >= tuple(map(int, version.split("."))):
        raise ValueError(f"Version must exceed {previous}")
    paths = [folder / f"Tide-{version}-{arch}.{ext}" for arch in ("arm64", "x64") for ext in ("dmg", "zip")]
    if not all(path.stat().st_size > 0 for path in paths):
        raise ValueError("Empty artifact")
    for path in paths:
        obj = dict(Bucket=bucket, Key=f"releases/{version}/{path.name}")
        body = path.read_bytes()
        digest = hashlib.sha256(body).hexdigest()
        try:
            s3.put_object(**obj, Body=body, IfNoneMatch="*", Metadata={"sha256": digest},
                          ContentDisposition=f'attachment; filename="{path.name}"')
        except ClientError as error:
            if error.response["ResponseMetadata"]["HTTPStatusCode"] != 412:
                raise
            if s3.head_object(**obj)["Metadata"].get("sha256") != digest:
                raise ValueError("Version already has different artifacts. Bump the version.") from error
    s3.put_object(**pointer, Body=version.encode(), IfMatch=old["ETag"])


if __name__ == "__main__":
    publish(boto3.client("s3", region_name="eu-north-1"), os.environ["RELEASE_BUCKET"], sys.argv[1], Path("dist"))
