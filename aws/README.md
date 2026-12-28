# Official Tide releases

## GitHub Actions

Every push to `main`, including a squash, merge or rebase, triggers [Tide release](../.github/workflows/release.yml). Releases queue on the same ref. Pull requests and version tags run checks only. The production downloads stay in private S3. Legacy free clients keep their existing GitHub release feed.

### Versioning

The version in `Cargo.toml`, the Tide entry in `Cargo.lock` and `apps/windows/Tide.csproj` sets the base version. The commit that changes it gets that exact version. Subsequent first-parent commits on main increment the patch number. For example, the next merge after 0.3.9 produces 0.3.10, regardless of the number of commits on the merged branch. A push of several commits releases its tip and can skip patch numbers. Both runners stamp the calculated version locally. No bot commits are needed.

For a new minor or major release, update all three files together with `python3 scripts/stamp_version.py 0.4.0` and commit them. Choose a version above both live feeds. The workflow rejects downgrades and conflicting versions.

### Publication and recovery

1. The Mac job tests both languages, builds both architectures, signs and notarizes the apps and DMGs, and stages two DMGs and two update ZIPs. Windows signs and tests the installed application before staging its MSI.
2. The publisher reads back all five private files and checks their SHA-256 digests and source commit before updating `releases/latest.txt` and `releases/windows/latest.txt`. A conditional write protects each pointer from concurrent changes. The workflow checks both versions at [the live store](https://itstide.com/api/store).
3. Activated Macs discover updates automatically or through **Check for Updates**. Windows users quit Tide and run the new MSI. Verify trial downloads at `/api/trial/arm64`, `/api/trial/x64` and `/api/trial/windows-x64` and check an activated Mac. Checkout settings are unchanged.
4. Use **Re-run failed jobs** to retry a failure. If one pointer advanced, the publisher can finish the other without overwriting the first. A re-signed file can have different bytes. If a partial upload conflicts, push a new commit to get a fresh version. **Run workflow** on main defaults to checking access and computing the version. An optional expected version guards against releasing an unexpected build. Select **publish** to release that commit if still pending.

### Setup

1. Use a private, versioned production bucket in Stockholm. Block public access, require HTTPS and initialize both pointer files with a newline **only if absent**. Give the production store read access to `releases/`.
2. Configure [GitHub OIDC for AWS](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws). Restrict the role to the `Tide release` workflow, the audience `sts.amazonaws.com` and the exact immutable subject for `darasus/tide` on `refs/heads/main`. Allow reads of the two pointers and their release files. Require If-None-Match for new artifacts in `releases/VERSION/` and `releases/windows/VERSION/` and If-Match for pointer updates.
3. Set GitHub repository variables `TIDE_RELEASE_BUCKET` and `TIDE_RELEASE_ROLE_ARN`. Keep the Developer ID certificate and Apple notarization credentials in `MAC_CSC_LINK`, `MAC_CSC_KEY_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD` and `APPLE_TEAM_ID`. Configure [Windows signing](../apps/windows/README.md#release-signing).

## Optional CodeBuild configuration

The [CodeBuild template](release.yaml) uses an existing reserved Mac medium fleet and a reviewed, full Git commit on main. Deploy the project in a [supported region](https://docs.aws.amazon.com/codebuild/latest/userguide/fleets.html), for example Frankfurt. Mac capacity has a [24-hour minimum charge](https://aws.amazon.com/codebuild/pricing/) and incurs charges while reserved. The template creates no fleet. The app and its S3 bucket stay in Stockholm.

1. Provision a private versioned bucket per environment, block public access, deny insecure transport and initialize releases/latest.txt with a newline. Link the bucket to the corresponding Amplify environment. Connect only read permissions to the server role. The preview bucket is already initialized.
2. Prepare a Developer ID Application certificate for team F7V5WN6QMV exported with its private key. With Python boto3 installed, set AWS_REGION to the build region and SIGNING_SECRET to a new secret name. Run `./scripts/setup-signing.sh path/to/DeveloperID.p12` from a trusted Mac. It checks the Apple login and creates the Secrets Manager entry in the build region. Never put the P12, its password or Apple credentials in this repository.
3. This fallback builds only the Mac version declared in Cargo.toml. Use a separate bucket to avoid conflicts with automatic releases. Keep old free releases intact.
4. Deploy release.yaml in CloudFormation with the existing MacFleetArn, SigningSecretArn, ReleaseBucket, HTTPS Store origin and full Commit. The project name matches the stack. Restrict start and project modification to trusted release operators. CodeBuild overrides allow arbitrary code with the signing role. Do not trigger it from pull requests.
5. Start the project manually. It verifies main ancestry, runs Swift tests, cross-compiles both architectures, signs and notarizes, then publishes four versioned files before conditionally advancing latest.txt. A partial failure leaves the old pointer intact. If an artifact at that version already has different contents, bump the version. Keep the role limited to its one bucket, signing secret and logs.
6. Inspect /api/store, verify both DMGs on clean Macs and install from an older activated copy before selling. Use a separate production bucket and store URL. Old free clients continue to read GitHub and will not automatically migrate.

Local checks use Python 3.13 with requirements-test.txt installed. From the repository root run `python3 -m unittest discover -s aws` and `cfn-lint -r eu-central-1 -t aws/release.yaml`. For an isolated trial build use `TIDE_STORE=https://preview-f2lk--tide.amplify.app ./scripts/bundle.sh debug` followed by `TIDE_ISOLATED_ROOT="$(mktemp -d)" target/debug/Tide.app/Contents/MacOS/Tide`. This avoids using the installed copy's keychain entry and torrent session.
