# Design: state file records downloaded albums

## Context

Whether an album gets skipped currently depends only on the folder check: does
`<library>/<Artist>/<Album>` contain audio (`Downloader.album_exists?`,
`lib/bandcamp_dl_rb/downloader.rb`). The user moves and renames albums after
downloading them, and every moved album gets downloaded again. `.bandcamp-sync.json`
is written at the end of a run (`CLI#write_state_file`, `lib/bandcamp_dl_rb/cli.rb`)
but nothing reads it. Its `item_ids` lists every item the run selected, failures
included, and each run overwrites it.

**Intent:** once an album has been downloaded, it isn't downloaded again unless the
user asks, wherever its files are now.

## Goals / non-goals / anti-goals

- **Goal:** skip an album the state file records as downloaded, even if its folder
  is gone.
- **Goal:** existing libraries keep working with no mass re-download. Albums the
  folder check finds get recorded.
- **Goal:** a run that is killed partway keeps a record of the albums it finished.
- **Non-goal:** skipping per format. That's #112. We store the format now so #112
  needs no migration.
- **Non-goal:** finding moved albums on disk, or checking whether recorded albums
  still exist.
- **Anti-goal:** anything that makes the tool forget its records and download moved
  albums again. Examples: a corrupt or half-written file read as empty, or a
  `--url` run overwriting the history.

## Approach (chosen: A)

- **A, chosen:** extend `.bandcamp-sync.json` with a `downloaded` map, merged and
  saved atomically after each album. One file and the same flags as now, and it
  makes the README's promise true.
- B, rejected: a separate log that only grows (`.jsonl`). It means two files and
  two sets of flags, and the old file would still be misleading.
- C, rejected: an item-ID marker in each album folder. It needs a full library scan
  every run, and the marker is lost when an album leaves the library or a tagger
  drops sidecar files.

## Design

### File format (version 2)

```json
{
  "version": 2,
  "last_sync": "2026-12-19T14:02:11-05:00",
  "username": "yourname",
  "downloaded": {
    "a100": { "artist": "Some Band", "title": "Some Album",
              "format": "flac", "downloaded_at": "2026-12-19T13:58:40-05:00" }
  }
}
```

- Keys use the existing item key, `sale_item_type` + `sale_item_id` (`CLI#item_key`).
- `item_ids` and `item_count` are removed.
- A version 1 file (no `version`) loads as an empty `downloaded` map. Its
  `item_ids` aren't trusted because they include failures. Its albums go through
  the folder check once and then get proper entries.

### Skip rules in `Downloader.download_album`, in order

1. `--force`: download, and record it on success.
2. The item key is in `downloaded`: skip (`:skipped`). This happens **before**
   `FileUtils.mkdir_p(album_dir)`, so an album the user moved doesn't leave an
   empty folder behind at its old path.
3. The folder check finds audio: record it with format `flac` or whatever was
   requested, then skip.
4. Otherwise download. Record it only when the result is `:downloaded`. Failed and
   unavailable items aren't recorded, so the next run retries them.

### Writing

- New class `BandcampDlRb::StateFile` (`lib/bandcamp_dl_rb/state_file.rb`) with
  `load(path)`, `downloaded?(key)`, `record(key, item, format)` and `save`. One
  mutex covers both record and save, so it's safe with `--jobs` workers.
- `record` saves straight away: write `path.tmp`, then `File.rename` it over the
  file. Each run adds to the map and never replaces it.
- `last_sync` and `username` are updated at the end of the run, which is the one
  place they're written today.
- The CLI loads the file before downloading and passes it to
  `Downloader.download_album` as a `state:` keyword. If `state:` is nil, behaviour
  is exactly as today.

### Flags and edge cases

- `--no-state-file`: no reading or writing, so only the folder check applies (as
  today).
- `--state-file PATH`: reads and writes there, creating the parent directory (as
  today).
- **Unreadable or invalid JSON (my call):** stop before downloading anything, with
  an error naming the file. Treating it as empty would download every moved album
  again. The user can fix or delete the file, or run with `--no-state-file`.
- **`--dry-run` (my call):** reads the state file and writes nothing. Items already
  recorded are left out of the list and the total, and shown as one count:
  "N already downloaded".
- `--url` and `--items` runs use the same rules and the same file.

## Files touched

- `lib/bandcamp_dl_rb/state_file.rb` (new). It's required from
  `lib/bandcamp_dl_rb.rb`.
- `lib/bandcamp_dl_rb/downloader.rb`: `download_album` takes `state:`. The skip
  checks move ahead of `mkdir_p`.
- `lib/bandcamp_dl_rb/cli.rb`: load and pass the state.
  `write_state_file` is replaced by a final `StateFile#save`.
  `print_dry_run` changes, and so do the `--state-file` and `--force` help text.
- `README.md` ("Re-runs & state" and the overview list) and
  `man/bandcamp_dl_rb.1`: describe the real behaviour.
- `completions/*`: regenerated only if help text feeds them.

## Tests (TDD, comprehensive unit specs per user preference)

- `spec/bandcamp_dl_rb/state_file_spec.rb` (new) covers:
  - load when the file is missing, version 1, version 2, or corrupt;
  - record and save round-trip;
  - atomic write, with no `.tmp` left behind;
  - records from earlier runs are kept;
  - parallel `record` calls from threads all land.
- `downloader_spec.rb` covers:
  - a recorded album whose folder is missing is skipped, and no folder is created;
  - the folder check fallback records the album;
  - failed and unavailable items are not recorded;
  - `--force` downloads and records.
- `cli_spec.rb`:
  - replace the `item_ids` expectations;
  - a second run after moving an album folder downloads nothing;
  - a `--url` run keeps earlier records;
  - a corrupt file stops the run;
  - `--dry-run` reports the already-downloaded count;
  - `--no-state-file` behaves as today.

## Verification

- `bundle exec rspec` and `bundle exec rubocop` are clean.
- Manual check, with WebMock-free fixtures or a real account:
  1. Sync one album.
  2. Rename its folder, then run again. It should report `Skipped: 1` with no
     download, and the old path shouldn't be recreated.
  3. Delete the entry from the JSON and run again. The folder check shouldn't
     find the renamed folder, so it downloads again, which is expected.

## Left to the builder

- Internal method names.
- The exact wording of log lines.
- Whether `record` also logs in verbose mode.
