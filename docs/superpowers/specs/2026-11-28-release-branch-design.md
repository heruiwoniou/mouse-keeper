# Release branch workflow

Date: 2026-11-28
Status: Approved

## Intent

Make releases go through a short-lived `release/X.Y.Z` branch and a pull
request instead of pushing directly to protected `master`, while keeping the
tag as the release trigger.

This matches the common versioned open-source flow: `main`/`master` is the
only long-lived branch, release preparation is reviewed in a PR, and the
release tag points at the merged commit.

## Goals

- No direct push to `master`; every release change passes the required `test`
  CI check.
- A release tag always points to a commit on `master`.
- One command prepares the release branch and PR; one command tags after the
  merge.
- Release notes and version bumps are reviewed in the same PR.
- The existing release workflow and DMG pipeline remain unchanged except for
  an ancestry check.

## Non-goals

- A permanent `release` branch or LTS branches.
- Automatic merging of the release PR.
- Changing the tag format, release workflow trigger, or DMG contents.
- Localizing the release script output.

## Approaches considered

1. **Short-lived `release/X.Y.Z` branch, PR to `master`, tag the merge commit
   (chosen).** One release PR, no long-lived divergence, tag on mainline.
2. **Permanent `release` branch with back-merges.** Useful only when
   maintaining old versions or long stabilization windows; adds version and
   release-note synchronization work.
3. **No release branch; version-bump PR directly on `master`.** Simplest, but
   does not give release preparation its own branch and makes the release
   commit harder to distinguish from normal work.

Approach 1 is the common versioned open-source flow and the smallest change
that satisfies the protected-`master` constraint.

## Flow

```text
master ──cut──> release/X.Y.Z ──PR (test)──> master ──tag X.Y.Z──> Release
```

1. Create `docs/releases/X.Y.Z.md` from the template.
2. Run `scripts/release.sh X.Y.Z` to create the release branch, bump versions,
   run the full local suite, build the DMG, and commit.
3. Add `--push` to push the branch and open a PR to `master`.
4. Wait for the required `test` check; merge with squash or rebase; delete the
   branch.
5. Run `scripts/release.sh X.Y.Z --tag --push` to tag the merge commit on
   `master` and push the tag.
6. The tag triggers `.github/workflows/release.yml`.

## Script interface

Keep one script, with two phases:

```sh
./scripts/release.sh X.Y.Z                 # prepare locally
./scripts/release.sh X.Y.Z --push          # prepare, push branch, open PR
./scripts/release.sh X.Y.Z --tag           # tag merged master locally
./scripts/release.sh X.Y.Z --tag --push    # tag and push
```

`--push` only affects the current phase. The script never merges a PR
automatically; the merge stays a human decision.

### Prepare phase

1. Validate `X.Y.Z`.
2. Require the current branch to be `master`.
3. Require `origin`, fetch `origin/master`.
4. Require `docs/releases/X.Y.Z.md` to exist and be non-empty. Allow that file
   to be the only modified or untracked path; reject any other dirty path.
5. Reject an existing local or remote `release/X.Y.Z` branch.
6. Reject an existing local or remote tag `X.Y.Z`.
7. Read `CLI.version` from `origin/master`. Fail if it is equal to or newer
   than the requested version; if equal, point the user at `--tag`.
8. Create `release/X.Y.Z` from `origin/master`.
9. Update `CLI.version`, `CFBundleShortVersionString`, and increment
   `CFBundleVersion`.
10. Run `tests/version.sh`, `make test`, and `make dmg` as a pre-flight.
11. Commit the release note and version files as `Release X.Y.Z`.
12. With `--push`, push the branch and create a PR to `master` with title
    `Release X.Y.Z` and the release note as the body. If a PR already exists,
    print its URL instead of creating a duplicate.
13. Print the next step: merge after `test` passes, then run `--tag --push`.

The local DMG is a pre-flight check only; the release workflow rebuilds it
from the tag.

### Tag phase

1. Validate `X.Y.Z`.
2. Require a clean working tree.
3. Fetch `origin/master`, switch to `master`, and fast-forward only. Require
   `HEAD` to equal `origin/master`; fail if local `master` is ahead or has
   diverged, so a local-only commit cannot be tagged.
4. Reject an existing local or remote tag `X.Y.Z`.
5. Run `tests/version.sh` and require both version locations to equal `X.Y.Z`.
6. Require `docs/releases/X.Y.Z.md` on `HEAD` and non-empty.
7. Create the annotated tag `X.Y.Z` with message `Mouse Keeper X.Y.Z`.
8. With `--push`, push only `X.Y.Z`; otherwise print the push command.

The tag is created only after the release PR is merged, so it always points at
the merge commit on `master`.

### Failure handling

- Prepare fails before the commit: restore version files, switch back to
  `master`, delete the empty release branch, and leave the release-note file
  untouched.
- Prepare fails after the commit: leave the branch and print recovery steps;
  never force-push or rewrite history.
- Tag push fails: leave the local tag and print the exact push command.

## Workflow changes

`.github/workflows/release.yml` gains one check after checkout:

```sh
git fetch --no-tags origin master
git merge-base --is-ancestor "$GITHUB_SHA" origin/master
```

The checkout must use `fetch-depth: 0` so the ancestry check sees full
history; the default shallow checkout can make `merge-base` unreliable.

This fails a tag that is not on `master`, enforcing the release-branch flow.
The rest of the workflow is unchanged: version validation, release-note
requirement, `make test-ci`, `make dmg`, checksums, and GitHub Release
creation.

`.github/workflows/test.yml` is unchanged. It already runs on every
`pull_request`, so the release PR gets the required `test` check.

## Documentation changes

Update English and Chinese versions of:

- `docs/RELEASING.md`
- `README.md` release section and project-layout comment
- `CONTRIBUTING.md` release-note guidance

The docs must no longer instruct a direct `git push origin master` for
releases.

## Verification

- `tests/version.sh` remains the version gate.
- Prepare phase can be exercised in a throwaway clone with
  `./scripts/release.sh <next-version>` and no `--push`; inspect the branch,
  commit, and version files.
- The tag phase is exercised by the first real release.
- `make test` and `make test-ci` must still pass.
- A tag not on `master` must fail the release workflow's ancestry check.

No new automated test is added for the shell script in this change; the
release workflow remains the end-to-end gate.

## Acceptance criteria

- `scripts/release.sh X.Y.Z` creates `release/X.Y.Z` and one commit, without
  touching `master` or creating a tag.
- `--push` pushes the branch and opens a PR; it never pushes `master`.
- `--tag` refuses to run before the version bump and release note are on
  `master`.
- The tag is created on the merged `master` commit and protected by the tag
  ruleset.
- The release workflow rejects a tag that is not an ancestor of `master`.
- English and Chinese release docs describe the same two-phase flow.

## Builder calls

- Exact flag names and error messages.
- Whether to keep the local DMG pre-flight build in the prepare phase.
- Whether to recommend squash or rebase in the printed merge command.
- Whether a future `--publish` convenience flag should automate the merge.
