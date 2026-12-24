# Official Mac releases

## GitHub Actions

The [Tide release workflow](../.github/workflows/release.yml) runs manually on the standard GitHub macOS runner. It uses no CodeBuild fleet. Pull requests and tags only run checks.

1. Use a private, versioned production bucket in Stockholm. Block public access, require HTTPS and initialize `releases/latest.txt` with a newline **only if absent**. Give the production store read access to `releases/`.
2. Configure [GitHub OIDC for AWS](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws). Restrict the role to the `Tide release` workflow, the audience `sts.amazonaws.com` and the exact immutable subject for `darasus/tide` on `refs/heads/main`. Allow reads of release artifacts and the pointer. Require If-None-Match for new artifacts and If-Match for pointer updates.
3. Set GitHub repository variables `TIDE_RELEASE_BUCKET` and `TIDE_RELEASE_ROLE_ARN`. Keep the Developer ID certificate and Apple notarization credentials in the existing GitHub secrets `MAC_CSC_LINK`, `MAC_CSC_KEY_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD` and `APPLE_TEAM_ID`.
4. Merge the reviewed version bump in Cargo.toml and Cargo.lock. Under **Actions → Tide release → Run workflow**, select `main` and enter the version without a leading v. Leave the publish box unchecked to run tests and check read access to S3. Check it to build and sign for `https://itstide.com` and upload both DMGs and both update ZIPs before advancing `releases/latest.txt`. A conflicting upload requires a new version.
5. Verify the version at `https://itstide.com/api/store`, both trial downloads and an activated in-app update. Publishing the binaries leaves the store’s checkout setting unchanged.

## Optional CodeBuild configuration

The [CodeBuild template](release.yaml) uses an existing reserved Mac medium fleet and a reviewed, full Git commit on main. Deploy the project in a [supported region](https://docs.aws.amazon.com/codebuild/latest/userguide/fleets.html), for example Frankfurt. Mac capacity has a [24-hour minimum charge](https://aws.amazon.com/codebuild/pricing/) and incurs charges while reserved. The template creates no fleet. The app and its S3 bucket stay in Stockholm.

1. Provision a private versioned bucket per environment, block public access, deny insecure transport and initialize releases/latest.txt with a newline. Link the bucket to the corresponding Amplify environment. Connect only read permissions to the server role. The preview bucket is already initialized.
2. Prepare a Developer ID Application certificate for team F7V5WN6QMV exported with its private key. With Python boto3 installed, set AWS_REGION to the build region and SIGNING_SECRET to a new secret name. Run `./scripts/setup-signing.sh path/to/DeveloperID.p12` from a trusted Mac. It checks the Apple login and creates the Secrets Manager entry in the build region. Never put the P12, its password or Apple credentials in this repository.
3. Bump Cargo.toml and Cargo.lock together. Review and merge the source before building. Keep old free releases intact. GitHub tags no longer upload installers after the workflow change is merged.
4. Deploy release.yaml in CloudFormation with the existing MacFleetArn, SigningSecretArn, ReleaseBucket, HTTPS Store origin and full Commit. The project name matches the stack. Restrict start and project modification to trusted release operators. CodeBuild overrides allow arbitrary code with the signing role. Do not trigger it from pull requests.
5. Start the project manually. It verifies main ancestry, runs Swift tests, cross-compiles both architectures, signs and notarizes, then publishes four versioned files before conditionally advancing latest.txt. A partial failure leaves the old pointer intact. If an artifact at that version already has different contents, bump the version. Keep the role limited to its one bucket, signing secret and logs.
6. Inspect /api/store, verify both DMGs on clean Macs and install from an older activated copy before selling. Use a separate production bucket and store URL. Old free clients continue to read GitHub and will not automatically migrate.

Local checks use Python 3.13 with requirements-test.txt installed. From the repository root run `python3 -m unittest discover -s aws` and `cfn-lint -r eu-central-1 -t aws/release.yaml`. For an isolated trial build use `TIDE_STORE=https://preview-f2lk--tide.amplify.app ./scripts/bundle.sh debug` followed by `TIDE_ISOLATED_ROOT="$(mktemp -d)" target/debug/Tide.app/Contents/MacOS/Tide`. This avoids using the installed copy's keychain entry and torrent session.
