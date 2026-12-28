import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import boto3
from botocore.exceptions import ClientError
from moto import mock_aws

from scripts.publish import pending, promote, publish, stage


@mock_aws
class PublishTest(unittest.TestCase):
    def test_incomplete_or_conflicting_release_never_advances(self):
        client = boto3.client("s3", region_name="eu-north-1")
        bucket = "tide-release-test"
        client.create_bucket(Bucket=bucket, CreateBucketConfiguration={"LocationConstraint": "eu-north-1"})
        pointer = dict(Bucket=bucket, Key="releases/latest.txt")
        client.put_object(**pointer, Body=b"0.9.9")
        with TemporaryDirectory() as temp:
            folder = Path(temp)
            with self.assertRaises(FileNotFoundError):
                publish(client, bucket, "1.0.0", folder)
            self.assertEqual(client.get_object(**pointer)["Body"].read(), b"0.9.9")
            for arch in ("arm64", "x64"):
                for ext in ("dmg", "zip"):
                    (folder / f"Tide-1.0.0-{arch}.{ext}").write_bytes(os.urandom(48))
            publish(client, bucket, "1.0.0", folder)
            self.assertEqual(client.get_object(**pointer)["Body"].read(), b"1.0.0")
            self.assertEqual(client.list_objects_v2(Bucket=bucket, Prefix="releases/1.0.0/")["KeyCount"], 4)
            with self.assertRaises(ValueError):
                publish(client, bucket, "1.0.0", folder)
            with self.assertRaises(ValueError):
                publish(client, bucket, "0.9.9", folder)


@mock_aws
class StoreReleaseTest(unittest.TestCase):
    bucket = "tide-store-test"
    mac = "releases/latest.txt"
    windows = "releases/windows/latest.txt"
    msi = "releases/windows/1.0.0/Tide-1.0.0-Windows-x64.msi"
    commit = "a" * 40

    def setUp(self):
        self.s3 = boto3.client("s3", region_name="eu-north-1")
        self.s3.create_bucket(Bucket=self.bucket, CreateBucketConfiguration={"LocationConstraint": "eu-north-1"})
        for key in (self.mac, self.windows):
            self.s3.put_object(Bucket=self.bucket, Key=key, Body=b"0.9.9")
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        for arch in ("arm64", "x64"):
            for ext in ("dmg", "zip"):
                name = f"Tide-1.0.0-{arch}.{ext}"
                (self.folder / name).write_bytes(name.encode())
        (self.folder / Path(self.msi).name).write_bytes(b"signed installer")

    def _stage(self, *platforms):
        for platform in platforms:
            stage(self.s3, self.bucket, "1.0.0", self.folder, platform, self.commit)

    def _pointers(self):
        return tuple(self.s3.get_object(Bucket=self.bucket, Key=key)["Body"].read()
                     for key in (self.mac, self.windows))

    def test_promote_requires_both_platforms_and_is_idempotent(self):
        self._stage("mac")
        with self.assertRaises(self.s3.exceptions.NoSuchKey):
            promote(self.s3, self.bucket, "1.0.0", self.commit)
        self._stage("windows")
        self.assertEqual(self._pointers(), (b"0.9.9", b"0.9.9"))
        promote(self.s3, self.bucket, "1.0.0", self.commit)
        self.assertEqual(self._pointers(), (b"1.0.0", b"1.0.0"))
        self.assertEqual(pending(self.s3, self.bucket, "1.0.0", self.commit), {})
        for version in ("0.9.9", "1.0.0"):
            with self.subTest(version=version), self.assertRaises(ValueError):
                pending(self.s3, self.bucket, version, "b" * 40)

    def test_corrupted_installer_blocks_both_pointers(self):
        self._stage("mac", "windows")
        obj = dict(Bucket=self.bucket, Key=self.msi)
        metadata = self.s3.head_object(**obj)["Metadata"]
        self.s3.put_object(**obj, Body=b"changed", Metadata=metadata)
        with self.assertRaisesRegex(ValueError, "Unverified release file"):
            promote(self.s3, self.bucket, "1.0.0", self.commit)
        self.assertEqual(self._pointers(), (b"0.9.9", b"0.9.9"))

    def test_retry_cannot_replace_staged_artifacts(self):
        self._stage("windows", "windows")
        with self.assertRaisesRegex(ValueError, "Conflicting artifact"):
            stage(self.s3, self.bucket, "1.0.0", self.folder, "windows", "b" * 40)
        (self.folder / Path(self.msi).name).write_bytes(b"different installer")
        with self.assertRaisesRegex(ValueError, "Conflicting artifact"):
            self._stage("windows")
        self.assertEqual(self.s3.get_object(Bucket=self.bucket, Key=self.msi)["Body"].read(), b"signed installer")

    def test_retry_only_advances_unfinished_pointer(self):
        self._stage("mac", "windows")
        self.s3.put_object(Bucket=self.bucket, Key=self.mac, Body=b"1.0.0", Metadata={"commit": self.commit})
        with patch.object(self.s3, "put_object", wraps=self.s3.put_object) as put:
            promote(self.s3, self.bucket, "1.0.0", self.commit)
            put.assert_called_once()
            self.assertEqual(put.call_args.kwargs["Key"], self.windows)
        self.assertEqual(self._pointers(), (b"1.0.0", b"1.0.0"))

    def test_concurrent_release_is_not_overwritten(self):
        self._stage("mac", "windows")
        put = self.s3.put_object

        def race(**kwargs):
            put(Bucket=self.bucket, Key=self.mac, Body=b"1.0.1")
            return put(**kwargs)

        with patch.object(self.s3, "put_object", side_effect=race), self.assertRaises(ClientError) as error:
            promote(self.s3, self.bucket, "1.0.0", self.commit)
        self.assertEqual(error.exception.response["ResponseMetadata"]["HTTPStatusCode"], 412)
        self.assertEqual(self._pointers(), (b"1.0.1", b"0.9.9"))
