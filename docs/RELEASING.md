# Releasing LuaComp

LuaComp uses Release Please to manage versions and changelogs. GitHub Actions builds
and attaches the platform archives after a release is created.

## Normal development

Use Conventional Commits so Release Please can determine the next version:

- `feat: ...` for a backward-compatible feature (minor release)
- `fix: ...` for a backward-compatible bug fix (patch release)
- `perf: ...` for a performance improvement (patch release)
- `feat!:` or a `BREAKING CHANGE:` footer for a breaking change (major release)
- `docs:`, `test:`, `ci:`, and `chore:` for changes that do not normally trigger a release

Keep each commit focused. A pull request can contain several commits; Release Please
uses the commit history on `main` when it prepares the next release.

## Release flow

1. Merge pull requests into `main`.
2. The Release Please workflow reads the Conventional Commits since the last release.
3. Release Please opens or updates a release pull request with the version bump and
   `CHANGELOG.md`.
4. Review the changelog and version, then merge the release pull request.
5. Release Please creates the matching `vX.Y.Z` Git tag and GitHub release.
6. The cross-platform CI workflow runs for that tag, builds on Linux, Windows/MSVC,
   and macOS, and uploads the compiler and example archives to the release.

The existing CI workflow remains the source of truth for compiler builds and tests.
Release Please does not build binaries itself.

## Repository secret

Create a fine-grained personal access token (or GitHub App token) with access to this
repository and **Contents: read/write** plus **Pull requests: read/write**. Add it as
the repository Actions secret:

`RELEASE_PLEASE_TOKEN`

The workflow has a `GITHUB_TOKEN` fallback so Release Please can still be tested
before the secret is configured. For fully automated releases, configure
`RELEASE_PLEASE_TOKEN` before merging the first release PR. Events created with the
default `GITHUB_TOKEN` do not start other workflow runs, so the tag build would not
run automatically.

## Initial version

The manifest starts at `0.1.0`, matching LuaComp's current early-beta status. Update
`.release-please-manifest.json` before the first release if a different starting
version is intended.

## Manual recovery

- Use **Actions → Release Please → Run workflow** to retry release PR generation.
- Use **Actions → CI → Run workflow** for a manual build/test run.
- Do not create a release tag by hand during normal operation. The release PR is the
  versioning checkpoint and should be reviewed like any other code change.
