# bandcamp-dl-rb

## Versioning and releases

The gem follows [Semantic Versioning](https://semver.org/) (MAJOR.MINOR.PATCH).

**Every change that touches anything besides documentation bumps the version
in the same PR.** Documentation-only means README/other Markdown files,
`CLAUDE.md`, and man page prose; those need no bump. Code, specs, CI
workflows, dependencies, and the Ruby version all count as changes.

Pick the part to bump against the version currently on `main`:

- **MAJOR**: breaks existing usage, e.g. removing or renaming a CLI flag,
  changing a default so existing invocations behave differently, an
  incompatible sync-state-file format, or dropping a supported Ruby version.
- **MINOR**: adds backwards-compatible functionality, e.g. a new flag or mode.
- **PATCH**: everything else: bug fixes, refactors, test-only changes,
  CI and dependency updates.

A bump updates both places that carry the version:

1. `lib/bandcamp_dl_rb/version.rb`: `VERSION = 'X.Y.Z'`
2. `man/bandcamp_dl_rb.1` line 1: `.TH ... "<release date YYYY-MM-DD>" "bandcamp-dl-rb X.Y.Z" ...`

### Cutting the release

Once the PR is merged, release from the merge commit on `main` by pushing
a tag. Do not run `gh release create`: the tag triggers
`.github/workflows/release.yml`, which runs the specs, builds the gem,
publishes the GitHub release with generated notes and the `.gem` attached,
and bumps the Homebrew tap formula.

```sh
git fetch origin
git tag -a vX.Y.Z origin/main -m "vX.Y.Z"
git push origin vX.Y.Z
gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId -q '.[0].databaseId')"
```

The tag must match `version.rb` on that commit.
