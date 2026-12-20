# State File Records Downloaded Albums: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Skip any album the state file records as downloaded, so albums that are
moved or renamed don't get downloaded again.

**Architecture:** A new `BandcampDlRb::StateFile` owns `.bandcamp-sync.json` in
version 2 format. It loads the file, answers `downloaded?`, and records and saves
atomically under a mutex. `Downloader.download_album` takes an optional `state:`
and checks it before the folder check. The CLI loads the state once, stops the run
if the file is corrupt, passes the state to every download, filters dry runs, and
saves `last_sync` and `username` at the end.

**Tech Stack:** Ruby 4.0, stdlib `json`/`fileutils`, RSpec + WebMock, RuboCop.

**Spec:** `docs/superpowers/specs/2026-12-19-state-file-design.md`

## Global Constraints

- File format: `{"version": 2, "last_sync", "username", "downloaded": {key => {"artist", "title", "format", "downloaded_at"}}}`. `item_ids` and `item_count` are no longer written.
- Key = `"#{item['sale_item_type']}#{item['sale_item_id']}"` (same as `CLI#item_key`).
- `artist` / `title` come from `item['band_name']` / `item['item_title']`. `format` is the requested format string. Times are `Time.now.iso8601`.
- Saving writes `"#{path}.tmp"`, then `File.rename` over `path`. A run adds entries and never drops existing ones.
- `--no-state-file` behaves exactly as today. `download_album` with `state: nil` behaves exactly as today.
- Leave out comments that only restate the code (user preference).
- `bundle exec rspec` and `bundle exec rubocop` must pass after every task.

## Review Focus

1. **JSON that parses but has the wrong shape** (a top-level array, or `downloaded` that isn't a Hash) gets the corrupt-file error, not a crash or an empty load. Task 1 test.
2. **A leftover `.tmp` from a killed run** doesn't affect loading, and the next save replaces it. Task 1 test.
3. **A state path that can't be written** (its parent is a file, or the path is a directory) stops the run before any download, not partway through. Task 3 test: CLI saves once right after loading.
4. **`--force` on a recorded album** downloads it and updates `downloaded_at`. It doesn't skip and doesn't add a duplicate. Task 2 test.
5. **A version 1 file** keeps `username` and `last_sync` until the end of the run. `item_ids` is dropped and not turned into records. Task 1 test.

---

### Task 1: `StateFile`

**Files:**
- Create: `lib/bandcamp_dl_rb/state_file.rb`
- Modify: `lib/bandcamp_dl_rb.rb` (add `require 'bandcamp_dl_rb/state_file'` before `downloader`)
- Test: `spec/bandcamp_dl_rb/state_file_spec.rb`

**Interfaces:**
- Produces:
  - `BandcampDlRb::StateFile::Error < StandardError`
  - `StateFile.key_for(item) -> String`
  - `StateFile.load(path) -> StateFile`: missing file → empty. Invalid JSON, a non-Hash top level, a non-Hash `downloaded`, or a read error (`SystemCallError`) → `Error` whose message includes `path`.
  - `#path -> String`
  - `#downloaded?(key) -> Boolean`
  - `#count -> Integer`
  - `#record(item, format) -> void`: sets the entry, then saves.
  - `#save(username: nil, touch_sync: false) -> void`: `mkdir_p` the parent, then writes the version 2 file atomically. `last_sync` and `username` (if non-nil) are updated only when `touch_sync: true`. A write failure (`SystemCallError`) → `Error`.
  - One `Mutex` is held across both `record` and `save`.

- [ ] **Step 1: Write the failing specs** in `state_file_spec.rb`, using `include_context 'with a temporary directory'` (`dest`) and `path = File.join(dest, '.bandcamp-sync.json')`:
  - `key_for({'sale_item_type'=>'a','sale_item_id'=>100})` → `'a100'`.
  - `load` when the file is missing → `count == 0`, and `downloaded?('a100')` is false.
  - `load` of version 1 `{"last_sync":"2026-01-01T00:00:00Z","username":"u","item_count":1,"item_ids":["a100"]}`:
    - `downloaded?('a100')` is false;
    - after `save`, the JSON has no `item_ids`, and `username == 'u'` and `last_sync == '2026-01-01T00:00:00Z'` are kept.
  - `load` of a version 2 file with `a100` → `downloaded?('a100')` is true.
  - `load` of `'{not json'`, `'[]'`, or `'{"version":2,"downloaded":[]}'` → raises `StateFile::Error` with a message that includes `path`.
  - `record(item, 'flac')` and then a fresh `load` → the entry equals `{'artist'=>'Radiohead','title'=>'Kid A','format'=>'flac','downloaded_at'=>String}`, and `version == 2`.
  - Recording into a file that already has `a100` keeps `a100` and adds the new key.
  - No `path + '.tmp'` exists after `record`.
  - With a stray `path + '.tmp'` present before `load`: load succeeds, and after `record` the `.tmp` is gone.
  - 8 threads each `record` a different item → a fresh `load` has `count == 8`.
  - `save(username: 'me', touch_sync: true)` → JSON `username == 'me'`, and `last_sync` parses with `Time.iso8601`.
  - `save` when `path`'s parent is a regular file → raises `StateFile::Error`.
  - Recording an existing key again → `count` is unchanged and `downloaded_at` is updated (freeze time with `spec/support/frozen_clock.rb` if that helps).

- [ ] **Step 2: Run** `bundle exec rspec spec/bandcamp_dl_rb/state_file_spec.rb`. Expected: FAIL (`uninitialized constant BandcampDlRb::StateFile`).

- [ ] **Step 3: Implement** `StateFile` with the interface above. Keep the parsed top-level Hash, drop `item_ids`/`item_count` from it, and write it back merged with `version: 2` and `downloaded`.

- [ ] **Step 4: Run** the spec file, then `bundle exec rubocop lib/bandcamp_dl_rb/state_file.rb spec/bandcamp_dl_rb/state_file_spec.rb`. Expected: all pass, no offenses.

- [ ] **Step 5: Commit** `feat(state): add StateFile for recording downloaded albums`

---

### Task 2: `download_album` consults and records state

**Files:**
- Modify: `lib/bandcamp_dl_rb/downloader.rb` (`download_album`)
- Test: `spec/bandcamp_dl_rb/downloader_spec.rb` (under `describe '.download_album'`)

**Interfaces:**
- Consumes: `StateFile.key_for`, `#downloaded?`, `#record` (Task 1).
- Produces: `download_album(..., state: nil)`, a new keyword. The return values are unchanged: `:downloaded`, `:skipped`, `:unavailable`, `:failed`.

Order inside `download_album`. The `force` branch skips steps 1 and 2.
1. `state&.downloaded?(key)` → log `Skipping: <label> (already downloaded)` and return `:skipped`, **before** `FileUtils.mkdir_p(album_dir)`.
2. `album_exists?(album_dir)` → `state&.record(item, format)`, log as today, and return `:skipped`.
3. Download as today. When the result is `:downloaded`, call `state&.record(item, format)`.

- [ ] **Step 1: Write the failing specs** with `let(:state) { BandcampDlRb::StateFile.load(File.join(dest, '.bandcamp-sync.json')) }` and `extra = { state: state }`:
  - An item already recorded, with no album folder → `:skipped`, the `download_url` was never requested, and `album_dir` does **not** exist.
  - Folder fallback: audio is in `album_dir` and the item isn't recorded → `:skipped`, and `state.downloaded?('a7')` becomes true.
  - A successful download → `:downloaded`, and a fresh `StateFile.load` has `a7` with `format == 'flac'`.
  - Moved album: a successful download, then `FileUtils.mv(album_dir, File.join(dest, 'Moved'))`, then a second call → `:skipped`, the download URL was requested exactly once, and `album_dir` doesn't exist.
  - No download offered (`pagedata` with an empty `download_items`) → `:unavailable`, and `a7` isn't recorded.
  - The download fails (stub the CDN with 500 and no retries, following the existing failure context) → `:failed`, and `a7` isn't recorded.
  - `force: true` with `a7` already recorded → `:downloaded`, the download URL was requested, and `count` is unchanged.
  - `state:` omitted → every existing spec still passes. No changes are needed for this.

- [ ] **Step 2: Run** `bundle exec rspec spec/bandcamp_dl_rb/downloader_spec.rb`. Expected: the new examples fail with `unknown keyword: :state`.

- [ ] **Step 3: Implement** the order above. If RuboCop flags method length or ABC size, extract a `skip_reason(state, item, album_dir, format)` helper rather than disabling the cop.

- [ ] **Step 4: Run** `bundle exec rspec spec/bandcamp_dl_rb/downloader_spec.rb && bundle exec rubocop lib spec`. Expected: pass.

- [ ] **Step 5: Commit** `feat(downloader): skip albums the state file records as downloaded`

---

### Task 3: CLI wiring, dry run, and docs

**Files:**
- Modify: `lib/bandcamp_dl_rb/cli.rb`, `README.md`, `man/bandcamp_dl_rb.1`, `completions/*` (regenerated)
- Test: `spec/bandcamp_dl_rb/cli_spec.rb`

**Interfaces:**
- Consumes: everything in Task 1, and `download_album(..., state:)` from Task 2.
- Changes in `cli.rb`:
  - `#item_key(item)` delegates to `StateFile.key_for`.
  - `#load_state(options) -> StateFile | nil`: nil when `state_file_disabled?`. Otherwise `StateFile.load(state_file_path(options))`, followed by `save` unless `options[:dry_run]`. This save is the writability check, and it also converts version 1 files.
  - In `#run`: call `load_state` after `prepare_run` and **before** `authenticate`. On `StateFile::Error`, print `ERROR: <message>` to `@err`, plus a hint to fix or delete the file or pass `--no-state-file`, and return `1`.
  - `download_items_serial` and `download_worker` pass `state: @state`.
  - `write_state_file` is removed. `finalize` instead calls `@state&.save(username: options[:username], touch_sync: true)` and logs `Sync state saved to <path>`.
  - `print_dry_run(client, items, format, state = nil)`: leaves out items where `state&.downloaded?(key)`. When any were left out, it adds the line `  N already downloaded (in <path>)` before `Total:`. `Total:` counts only the items listed.
  - Help text:
    - `--state-file PATH` → `'Path for the state file recording downloaded albums (default: <library>/.bandcamp-sync.json)'`;
    - `--no-state-file` → `'Do not read or write a state file; skip only albums found in the library'`;
    - `--force` → `'Re-download even if the album was downloaded before'`.

- [ ] **Step 1: Write the failing specs** in `cli_spec.rb`, alongside the existing `with --state-file` and `with --no-state-file` contexts. They use `recording_downloader` and `run_cli`:
  - Replace both `item_ids` expectations with this: when the stub returns `:downloaded`, the file has `version == 2` and `username == 'testuser'`. Recording itself is covered in Task 2. The stub doesn't record anything.
  - `download_album` receives `state: an_instance_of(BandcampDlRb::StateFile)`. With `--no-state-file` it receives `state: nil`.
  - A version 2 file that already holds `zz999` before a run survives the run (`--items a100`).
  - Corrupt file (`'{oops'`) → `exit_code == 1`, the output includes `.bandcamp-sync.json`, `download_album` isn't called, and no request goes to `profile_url`.
  - `--state-file` pointing under a regular file → `exit_code == 1`, and `download_album` isn't called.
  - `--dry-run` with `a100` recorded and `--items a100,a200` → the output includes `1 already downloaded`, doesn't include `[a100]`, and the file is byte-for-byte unchanged.
  - `--dry-run` with no state file present → no file is created.
  - Help text: `parse_args([])[:parser].to_s` includes `recording downloaded albums`.

- [ ] **Step 2: Run** `bundle exec rspec spec/bandcamp_dl_rb/cli_spec.rb`. Expected: the new examples fail.

- [ ] **Step 3: Implement** the CLI changes listed under Interfaces.

- [ ] **Step 4: Update the docs.**
  - README overview item 5: it records the albums it downloads, so moved or renamed albums aren't downloaded again.
  - README "Re-runs & state": the version 2 format, an example, the skip order (state file, then folder check), `--force`, `--no-state-file`, the corrupt-file error, and the fact that deleting an entry lets the album download again.
  - Options table rows: match the new help text.
  - Man page DESCRIPTION paragraph near line 34, the `--state-file`/`--no-state-file`/`--force` entries, and the re-runs paragraph near line 267: same content.
  - Run `bundle exec rake completions:generate`.

- [ ] **Step 5: Run** `bundle exec rspec && bundle exec rubocop`. Expected: all green, including `manpage_spec` and `completions_generator_spec`.

- [ ] **Step 6: Manual check** with a temp library:
  1. Run `ruby -Ilib exe/bandcamp_dl_rb --library "$CLAUDE_JOB_DIR/tmp/lib" --dry-run -u <user>` against a real account if cookies are available.
  2. Otherwise, check that `ruby -Ilib exe/bandcamp_dl_rb --library <tmp> --state-file <tmp>/bad.json` prints the error and exits 1 when `bad.json` holds `{oops`.

- [ ] **Step 7: Commit** `feat(cli): read the state file to skip downloaded albums`
