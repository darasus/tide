import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import boto3
from moto import mock_aws

from scripts.publish import publish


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
