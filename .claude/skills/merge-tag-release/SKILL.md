---
name: merge-tag-release
description: Merge a bandcamp-dl-rb pull request, tag the merge commit and let the release workflow publish it, after checking the version bump is right. Use when the user asks to merge, tag and release a PR, or to cut a release.
---

# Merge, tag and release

Follows the "Versioning and releases" rules in `CLAUDE.md`. Re-read that section
first: it is the source of truth if it disagrees with this skill.

The user's request to merge, tag and release is the authorisation for the
merge and the tag push. If they only asked for one of them, do only that.

## 1. Pick the PR

Use the PR number the user gave. Otherwise use the open PR for the current
branch: `gh pr view --json number,title,headRefName,isDraft,mergeable,mergeStateStatus`.
Stop and say so if it is a draft, has conflicts, or is not mergeable.

## 2. Check CI

`gh pr checks <n>`. If checks are pending, wait with `gh pr checks <n> --watch`.
Never merge on a failing check. Report the failure and stop.

## 3. Check the version bump

The bump must match the change, measured against `main`:

```sh
git fetch origin --tags
git diff origin/main...<pr-branch> --stat
git show origin/main:lib/bandcamp_dl_rb/version.rb | grep VERSION
git show <pr-branch>:lib/bandcamp_dl_rb/version.rb | grep VERSION
git describe --tags --abbrev=0 origin/main
```

Decide the expected bump from the diff, using the `CLAUDE.md` rules:

- **No bump**: only README/Markdown, `CLAUDE.md`, or man page prose changed.
- **MAJOR**: removes or renames a CLI flag, changes a default so existing
  invocations behave differently, makes the sync-state format incompatible, or
  drops a supported Ruby version. Removing a deprecated alias counts.
- **MINOR**: adds a backwards-compatible flag or mode.
- **PATCH**: everything else that is not docs-only: fixes, refactors, specs, CI,
  dependencies.

Then verify:

1. The PR's `version.rb` equals the expected bump of the version on `main`, and
   is not an already-tagged version (`git tag -l vX.Y.Z`).
2. Line 1 of `man/bandcamp_dl_rb.1` carries the same version and a release date
   (`YYYY-MM-DD`) of the day of the release.
3. If the PR bumps too little, too much, or not at all when it should, fix it on
   the PR branch (edit both places, run `bundle exec rspec spec/bandcamp_dl_rb/manpage_spec.rb`,
   commit `chore: bump version to X.Y.Z`, push, wait for CI again). If the right
   bump is a judgement call, such as MINOR vs MAJOR, ask the user.

If `main` moved ahead and bumped the version too, rebase first and re-bump
against the new `main`.

## 4. Merge

The repository's history uses squash merges with the PR number in the subject,
for example `feat(cli): ... (#58)`:

```sh
gh pr merge <n> --squash --delete-branch
```

The squash commit subject is the PR title. If the title lacks the release marker
used in recent commits (`; release X.Y.Z`), check `git log origin/main -5` and
follow whatever convention is current. Never merge with `--admin` to skip checks,
and never force-push `main`.

## 5. Tag

Tag the merge commit on `main`. The tag must match `version.rb` on that commit.

```sh
git fetch origin
git show origin/main:lib/bandcamp_dl_rb/version.rb | grep VERSION   # must equal X.Y.Z
git tag -a vX.Y.Z origin/main -m "vX.Y.Z"
git push origin vX.Y.Z
```

Do **not** run `gh release create`. Pushing the tag triggers
`.github/workflows/release.yml`, which runs the specs, builds the gem, creates
the GitHub release with generated notes and the `.gem` attached, and bumps the
Homebrew tap.

## 6. Watch the release

```sh
gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId -q '.[0].databaseId')"
gh release view vX.Y.Z
```

Report the release URL. If the workflow fails, show the failing step and stop.
Do not delete or re-push the tag without asking.

## 7. Release notes

The workflow generates notes from the merged PR titles and bodies. Read them
with `gh release view vX.Y.Z --json body -q .body`.

If they are empty or unhelpful, write better ones from the commits since the
previous tag and apply them with `gh release edit vX.Y.Z --notes-file <file>`:

```sh
git log --no-merges --format='- %s' "$(git describe --tags --abbrev=0 vX.Y.Z^)"..vX.Y.Z
```

Group them as Added, Changed, Fixed and Deprecated. Always call out deprecations
and breaking changes at the top. Do not add a `CHANGELOG.md`: this project relies
on the generated release notes.

## 8. Report

Finish with the merged PR, the tag, the release URL, and any bump you had to
correct.
