# Releasing mouse-keeper

English | [简体中文](RELEASING.zh-CN.md)

Releases are tag-driven. A pushed `X.Y.Z` tag builds a universal DMG and creates
a GitHub Release, but only when the matching bilingual release note is on
`master`, the tag points at a commit on `master`, and the tag, CLI version, and
Info.plist version agree.

Every release goes through a short-lived `release/X.Y.Z` branch and a pull
request. `master` is never pushed directly.

## Version and tag format

- Use `X.Y.Z` without a leading `v` (for example `0.3.0`).
- The tag must equal:
  - `CLI.version` in `Sources/MouseKeeperCLI/CLI.swift`;
  - `CFBundleShortVersionString` in `Resources/Info.plist`.
- `CFBundleVersion` is an independent build number; the release script
  increments it.
- Existing local tags `0.0.1`–`0.2.0` are not backfilled. Do not push them as
  release tags.

## 1. Write the release note

Copy the template:

```sh
cp docs/releases/TEMPLATE.md docs/releases/0.3.0.md
```

Fill in both the English and Simplified Chinese sections. The GitHub Release
body is this file plus an automatically generated SHA256 section.

You do not need to commit the note on `master`. The release script commits it
on the release branch together with the version bump.

## 2. Prepare the release branch

```sh
./scripts/release.sh 0.3.0
```

The script:

1. requires `master` and a clean tree, except for
   `docs/releases/0.3.0.md`;
2. checks that `origin/master` is older than `0.3.0`, and that the branch and
   tag do not already exist;
3. creates `release/0.3.0` from `origin/master`;
4. updates `CLI.version`, `CFBundleShortVersionString`, and increments
   `CFBundleVersion`;
5. runs `tests/version.sh`, `make test`, and `make dmg`;
6. commits the release note and version files as `Release 0.3.0`.

If a step fails before the commit, the script restores the version files,
switches back to `master`, and deletes the empty release branch. The release
note is left in place.

To push the branch and open the PR in the same step:

```sh
./scripts/release.sh 0.3.0 --push
```

This requires an authenticated `gh` CLI. The PR targets `master`, uses
`Release 0.3.0` as its title, and uses the release note as its body.

Without `--push`, the script prints the commands:

```sh
git push -u origin release/0.3.0
gh pr create --base master --head release/0.3.0 \
  --title "Release 0.3.0" --body-file docs/releases/0.3.0.md
```

## 3. Merge the release PR

Wait for the required `test` check to pass. Merge the PR with **squash** or
**rebase** (the `master` ruleset allows those two methods, not merge commits),
then delete the release branch.

Do not create the tag yet. The tag must point at the merged commit on
`master`, not at the release branch.

## 4. Tag the merged commit

```sh
./scripts/release.sh 0.3.0 --tag --push
```

The tag phase:

1. requires a clean working tree;
2. fetches `origin/master` and fast-forwards local `master`; refuses to tag if
   local `master` has diverged or is ahead of `origin/master`;
3. verifies that both version locations equal `0.3.0` and that the release
   note is on `master`;
4. creates annotated tag `0.3.0` on the merged commit;
5. pushes only the tag.

Without `--push`, it creates the tag locally and prints:

```sh
git push origin 0.3.0
```

Never tag before the PR is merged. The script refuses to tag when `master` still
has the old version or no release note.

## 5. GitHub Actions

Pushing the tag runs `.github/workflows/release.yml` on `macos-15`:

1. checks out the tag with full history;
2. verifies that the tagged commit is an ancestor of `origin/master`; a tag on
   an unmerged branch fails;
3. validates the tag format;
4. runs `tests/version.sh`; fails if the tag and versions differ;
5. requires `docs/releases/<version>.md`;
6. runs `make test-ci`;
7. runs `make dmg` (universal `arm64` + `x86_64`);
8. downloads the pinned Sparkle 2.10.1 tools, verifies their SHA256, and runs
   `scripts/make-appcast.sh` to create a signed `dist/appcast.xml`;
9. writes `dist/SHA256SUMS`;
10. creates or updates the GitHub Release with the release note as the body and
    uploads the DMG, checksum, and appcast.

`GITHUB_TOKEN` with `contents: write` is sufficient for the release itself. The
only extra repository secret is `SPARKLE_PRIVATE_KEY`, used to sign the
appcast. No personal access token, signing certificate, or notarization secret
is used.

## Sparkle update key

The app checks
`https://github.com/heruiwoniou/mouse-keeper/releases/latest/download/appcast.xml`
once a day and verifies each update with the EdDSA public key in
`Resources/Info.plist` (`SUPublicEDKey`). The matching private key exists only
as the repository secret `SPARKLE_PRIVATE_KEY`; never commit it or pass it on
a command line.

Generate a key pair once with the Sparkle tools:

```sh
generate_keys                 # stores the private key in the login Keychain
generate_keys -p              # prints the public key for Info.plist
generate_keys -x /path/to/private-key   # export for the CI secret
```

The export path must not already exist: Sparkle writes nothing if the file is
there. Then store the private key:

```sh
gh secret set SPARKLE_PRIVATE_KEY < /path/to/private-key
rm /path/to/private-key
```

To replace the key, generate a new pair, update `SUPublicEDKey`, and update the
secret in the same release. Existing installations trust only the public key
they shipped with, so a key rotation needs one manual install.

You can test appcast generation locally with the same tools:

```sh
SPARKLE_BIN=/path/to/sparkle/bin \
SPARKLE_PRIVATE_KEY_FILE=/path/to/private-key \
    ./scripts/make-appcast.sh 0.4.0
```

The script refuses to run without a DMG at `dist/mouse-keeper-<version>.dmg`,
checks that the enclosure is signed, and validates the result with `xmllint`
when available.

## 6. Verify the release

Check:

- the GitHub Release exists for the tag;
- the title is `Mouse Keeper X.Y.Z`;
- the body contains both language sections and the SHA256 block;
- assets include `mouse-keeper-X.Y.Z.dmg`, `SHA256SUMS`, and `appcast.xml`;
- the appcast lists `sparkle:shortVersionString` `X.Y.Z`, the matching
  `sparkle:version` build number, a `sparkle:edSignature`, and the DMG URL under
  `releases/download/X.Y.Z/`;
- `lipo -info` on both app binaries inside the DMG reports `arm64` and `x86_64`;
- `https://github.com/heruiwoniou/mouse-keeper/releases/latest/download/appcast.xml`
  returns the new appcast;
- the README version badge updates automatically from GitHub Releases.

If the workflow fails before creating a release, fix the issue and re-run the
workflow from the Actions tab. If the release exists but an asset is wrong,
re-running the workflow updates the body and overwrites the assets.

The first release that contains the updater must be installed manually by
users still on an older version. From that release onward, **Updates → Check
for Updates…** and the daily check can install later releases in place. Before
Sparkle relaunches the app, the app stops the daemon; the relaunched app starts
it again, so the daemon does not keep running the previous binary.

## Branch protection

The repository ruleset for `master` requires a pull request and the `test`
status check. Release tags `X.Y.Z` are protected by a tag ruleset that blocks
deletion and force pushes.

Branch protection and tag rules are repository settings, not workflow files.
They are configured once in GitHub, outside this repository.

## Signing and notarization

The app and DMG are ad-hoc signed (`codesign --sign -`) and are not notarized.
Users may need to right-click the app and choose **Open** on first launch; the
README and DMG install note document this.

Because the app is ad-hoc signed, an update can invalidate its Accessibility
permission. After an update, the app may need **Reset permission and request
again…** and the Accessibility toggle re-enabled. Make this clear in release
notes that include an update. Developer ID signing and notarization would make
updates seamless; that is a separate change requiring Apple Developer
credentials and repository secrets, and must not be added to this workflow
without an explicit security review.

## Manual fallback

If the script cannot be used:

1. `git switch master && git pull --ff-only`;
2. `git switch -c release/X.Y.Z`;
3. add `docs/releases/X.Y.Z.md` and bump the two versions and the build number;
4. run `make test`, `tests/version.sh`, and `make dmg`;
5. commit `Release X.Y.Z`, push the branch, and open a pull request to
   `master`;
6. after the PR merges, `git switch master && git pull --ff-only`, create the
   annotated tag `git tag -a X.Y.Z -m "Mouse Keeper X.Y.Z"`, and push only the
   tag with `git push origin X.Y.Z`.

The tag workflow generates and uploads the appcast automatically. If you publish
a release by hand, generate the appcast with `scripts/make-appcast.sh`, upload
`dist/appcast.xml` next to the DMG, and never edit an existing appcast by hand.
Do not publish a release whose note is missing, whose versions disagree, whose
tag is not on `master`, or whose appcast is unsigned or points at the wrong DMG.
