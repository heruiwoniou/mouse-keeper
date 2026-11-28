# Releasing mouse-keeper

English | [简体中文](RELEASING.zh-CN.md)

Releases are tag-driven. A pushed `X.Y.Z` tag builds a universal DMG and creates
a GitHub Release, but only when the matching bilingual release note already
exists and the tag, CLI version, and Info.plist version agree.

## Version and tag format

- Use `X.Y.Z` without a leading `v` (for example `0.3.0`).
- The tag must equal:
  - `CLI.version` in `Sources/MouseKeeperCLI/CLI.swift`;
  - `CFBundleShortVersionString` in `Resources/Info.plist`.
- `CFBundleVersion` is an independent build number; the release script
  increments it.
- Existing local tags `0.0.1`–`0.2.0` are not backfilled. Do not push them as
  release tags.

## 1. Prepare the release note

Copy the template:

```sh
cp docs/releases/TEMPLATE.md docs/releases/0.3.0.md
```

Fill in both the English and Simplified Chinese sections. The GitHub Release body
is this file plus an automatically generated SHA256 section.

Commit the note before tagging:

```sh
git add docs/releases/0.3.0.md
git commit -m "docs: add 0.3.0 release notes"
```

## 2. Run the release script

```sh
./scripts/release.sh 0.3.0
```

The script:

1. requires a clean working tree and an existing release note;
2. runs the full local suite (`make test`, including the real cursor nudge);
3. updates `CLI.version`, `CFBundleShortVersionString`, and increments
   `CFBundleVersion`;
4. builds and verifies the universal DMG;
5. commits `Release 0.3.0`;
6. creates annotated tag `0.3.0`;
7. prints the exact push commands.

If a step after the version bump fails, the script restores the two version
files. It does not push unless `--push` is given.

To push immediately:

```sh
./scripts/release.sh 0.3.0 --push
```

The script pushes only the current branch and the new tag:

```sh
git push origin master
git push origin 0.3.0
```

It never uses `--follow-tags`, because that could push older tags and trigger
unwanted release runs.

## 3. GitHub Actions

Pushing the tag runs `.github/workflows/release.yml` on `macos-15`:

1. validates the tag format;
2. runs `tests/version.sh`; fails if the tag and versions differ;
3. requires `docs/releases/<version>.md`;
4. runs `make test-ci`;
5. runs `make dmg` (universal `arm64` + `x86_64`);
6. writes `dist/SHA256SUMS`;
7. creates or updates the GitHub Release with the release note as the body and
   uploads the DMG and checksum.

`GITHUB_TOKEN` with `contents: write` is sufficient. No personal access token,
signing certificate, or notarization secret is used.

## 4. Verify the release

Check:

- the GitHub Release exists for the tag;
- the title is `Mouse Keeper X.Y.Z`;
- the body contains both language sections and the SHA256 block;
- assets include `mouse-keeper-X.Y.Z.dmg` and `SHA256SUMS`;
- `lipo -info` on both app binaries inside the DMG reports `arm64` and `x86_64`;
- the README version badge updates automatically from GitHub Releases.

If the workflow fails before creating a release, fix the issue and re-run the
workflow from the Actions tab. If the release exists but an asset is wrong,
re-running the workflow updates the body and overwrites the assets.

## Branch protection

Enable branch protection or a repository ruleset for `master` and require the
`Tests` workflow check before merge. The workflow file cannot enforce this
setting by itself; it is a one-time repository configuration.

## Signing and notarization

The app and DMG are ad-hoc signed (`codesign --sign -`) and are not notarized.
Users may need to right-click the app and choose **Open** on first launch; the
README and DMG install note document this.

Adding Developer ID signing and notarization is a separate change. It requires
Apple Developer credentials and repository secrets, and must not be added to
this workflow without an explicit security review.

## Manual fallback

If the script cannot be used:

1. run `make test`;
2. update the two version locations and build number;
3. run `tests/version.sh`;
4. run `make dmg`;
5. commit `Release X.Y.Z`;
6. create an annotated tag: `git tag -a X.Y.Z -m "Mouse Keeper X.Y.Z"`;
7. push the branch and only the new tag.

Do not publish a release whose note is missing or whose versions disagree.
