# bandcamp-dl-rb

[![CI](https://github.com/alexcoll/bandcamp-dl-rb/actions/workflows/ci.yml/badge.svg)](https://github.com/alexcoll/bandcamp-dl-rb/actions/workflows/ci.yml)

Download all your [Bandcamp](https://bandcamp.com/) purchases (FLAC or the
highest available quality) and organize them into a clean `Artist/Album`
library.

- **Firefox or Safari** cookie auth (Safari: macOS only)
- FLAC by default, with automatic fallback through a quality ladder
- Outputs to a clean `Artist/Album/track` layout
- Sync your whole collection, or download specific albums via **URL** or by **item ID**
- Fast re-runs: albums you've downloaded before are skipped, even after you move or rename them
- Cross-platform: macOS and Linux
  - Windows support via WSL. Untested in native windows

---

## What it does

1. Reads your Bandcamp **`identity` session cookie** from your local Firefox
   or Safari profile (the same cookie your logged-in browser uses).
2. Scans your Bandcamp **collection** for all purchased items.
3. Downloads each as FLAC (or the best format available).
4. Organizes everything into a clean layout:
   ```
   <library>/
     <Artist Name>/
       <Album Name>/
         track.flac
   ```
5. Records each album it downloads in `.bandcamp-sync.json`, and skips
   recorded albums on later runs, even if you've moved or renamed their folders.
6. Saves **cover art** (`cover.jpg`, fetched from Bandcamp's CDN) and a small
   **`album.json`** sidecar (release date, label, credits, tracklist) next to
   each album's audio.

You can instead download a single album or track by passing its Bandcamp URL
with `--url`, or pick specific items from your collection by ID with
`--items` (see [Individual items](#individual-items)).

---

## Requirements

- **Ruby** 3.4 or newer
- **Bundler** (optional, but recommended)

### Install with Homebrew

```bash
brew tap alexcoll/tap
brew install bandcamp-dl-rb

# The `bandcamp_dl_rb` command is then on your PATH
bandcamp_dl_rb --help

# A manpage is installed too
man bandcamp_dl_rb
```

Updating later:

```bash
brew update
brew upgrade bandcamp-dl-rb
```

### Install as a gem

```bash
gem build bandcamp-dl-rb.gemspec
gem install bandcamp-dl-rb-*.gem

# The `bandcamp_dl_rb` command is then on your PATH
bandcamp_dl_rb --help
```

### Run from a checkout

```bash
git clone https://github.com/alexcoll/bandcamp-dl-rb
cd bandcamp-dl-rb
bundle install

# Run it directly from the repo
bundle exec ruby exe/bandcamp_dl_rb --help
```

| Gem        | Used for                                       |
|------------|------------------------------------------------|
| `rubyzip`  | Extracting album zip archives                  |
| `sqlite3`  | Reading the Firefox cookie database            |
| `rspec`    | Only needed to run the tests                   |

> **Homebrew install:** the `alexcoll/tap` formula installs the gem (and its
> dependencies) into an isolated keg under Homebrew's Ruby, building the
> `sqlite3` native extension during `brew install`. A separate Ruby/Bundler
> setup isn't needed.

---

## Getting your Bandcamp username

Visit `bandcamp.com`, go to your profile, and look at the URL — it ends in
your username:

```
https://bandcamp.com/yourname
```

You'll pass `yourname` with `-u/--username`.

---

## Quick start

```bash
# With a Firefox or Safari profile already logged into bandcamp.com
bandcamp_dl_rb --library ~/Music/Bandcamp -u yourname
```

That's it — the script finds your `identity` cookie in Firefox (then Safari),
downloads your collection as FLAC, and files it under
`~/Music/Bandcamp/<Artist>/<Album>/`.

---

## Authentication

Bandcamp's **official API is only for labels/merch partners** — there is no
public download endpoint. This tool uses the same **undocumented
`/api/fancollection/*` endpoints** the website does, authenticated with your
session `identity` cookie.

### Automatic (Firefox or Safari)

By default the script tries Firefox first, then Safari, and detects the
relevant profile directory on every OS.

**Firefox** profile directories:

| OS      | Profile directory                                   |
|---------|-----------------------------------------------------|
| macOS   | `~/Library/Application Support/Firefox/Profiles/`   |
| Linux   | `$XDG_CONFIG_HOME/mozilla/firefox/` (default `~/.config/mozilla/firefox/`) |
|         | `~/.mozilla/firefox/`                               |
| Flatpak | `~/.var/app/org.mozilla.firefox/config/mozilla/firefox/` |
|         | `~/.var/app/org.mozilla.firefox/.mozilla/firefox/`  |
| Snap    | `~/snap/firefox/common/.mozilla/firefox/`           |

All of these are searched, and if more than one profile is logged in, the one
whose cookies changed most recently is used.

> **Safari (macOS only):** Safari stores cookies in a macOS-specific binary
> file. The script reads it in plaintext (no decryption needed) from the
> sandboxed container at
> `~/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies`
> (on older macOS, `~/Library/Cookies/...`). Because this path is protected by
> macOS privacy controls, the terminal must be granted **Full Disk Access**
> (System Settings → Privacy & Security → Full Disk Access, toggle your
> terminal app on, then restart it) or the cookie read is denied with
> "Operation not permitted".
>
> Firefox keeps `cookies.sqlite` locked while it runs, so the script copies the
> database, along with its `-wal` file, to a temp directory before reading it.
> That way a login you have only just made is picked up with Firefox still open.
> This works across all Firefox profiles — if you have several, they are checked
> from most to least recently used until one yields the `identity` cookie.

Use `--browser firefox` or `--browser safari` to force one specifically.

### Manual (fallback)

If automatic extraction fails, provide the cookie manually with
`--cookie-file`:

**Option A — cookie file.** Use a browser extension such as *"Get cookies.txt
LOCALLY"* to export a Netscape-format `cookies.txt`:

```bash
bandcamp_dl_rb --library ~/Music/Bandcamp \
  --cookie-file /path/to/cookies.txt -u yourname
```

**Option B — raw cookie value.** Open your browser's DevTools (F12) →
Application → Cookies → `bandcamp.com`, copy the value of the `identity`
cookie, and pass it directly:

```bash
bandcamp_dl_rb --library ~/Music/Bandcamp \
  --cookie-file "RAW-IDENTITY-VALUE" -u yourname
```

> **Security note:** The `identity` cookie is a full-session credential. Treat
> it like a password — don't commit it, don't share it, and don't leave it in
> shell history.

---

## Full usage

```
bandcamp_dl_rb [options] -u <bandcamp-username>

Downloads your Bandcamp purchases and organizes them into a music library.
```

> **Deprecated:** passing the username as a bare positional argument
> (`bandcamp_dl_rb -l ~/Music yourname`) still works but prints a warning and
> will be removed in a future release. Use `-u/--username` instead.

### Options

| Flag                         | Description                                                      |
|------------------------------|------------------------------------------------------------------|
| `-l, --library PATH`         | **(required)** library root path                            |
| `-u, --username NAME`        | Bandcamp username whose collection to download (required) |
| `-f, --format FORMAT`        | Download format (default: `flac`)                                |
| `-b, --browser NAME`         | `firefox`, `safari`, or `auto` (default: `auto`, tries Firefox then Safari [Safari is macOS-only]) |
| `-c, --cookie-file PATH`     | Path to `cookies.txt`, or a raw `identity` cookie value          |
| `-H, --include-hidden`       | Also download items hidden in your collection                    |
| `--since DATE`               | Only items purchased on/after `YYYY-MM-DD`                       |
| `--until DATE`               | Only items purchased before `YYYY-MM-DD`                         |
| `--url URL`                  | Download a specific album/track by Bandcamp URL (repeatable, requires `-u`) |
| `--items IDS`                | Download specific collection items by ID, e.g. `a100,t200` (requires `-u`) |
| `--filter REGEX`             | Download only items whose artist or title matches a regex (requires `-u`)  |
| `-j, --jobs N`               | Download up to `N` albums in parallel (1-16, default: `1`)       |
| `--page-size N`              | Collection items per page request (1-500, default: `100`)        |
| `--force`                    | Re-download even if the album was downloaded before              |
| `--no-unzip`                 | Save album downloads as ZIPs without extracting track files      |
| `--entry-encoding ENC`       | Source encoding for non-UTF-8 zip entry names (default: CP932, then CP437) |
| `--temp-dir PATH`            | Directory for temporary download files (default: a cache dir on disk). Override to place working files on a specific filesystem. Partial downloads older than 24h left there by interrupted runs are removed at startup, with a line reporting the count and space freed |
| `--state-file PATH`          | Path for the state file recording downloaded albums (default: `<library>/.bandcamp-sync.json`). Parent directory is created if missing |
| `--no-state-file`            | Do not read or write a state file; skip only albums found in the library |
| `--dry-run`                  | List what would be downloaded without downloading                |
| `--no-progress`              | Do not draw progress bars for in-flight downloads               |
| `--progress-interval SECONDS` | Repaint progress bars at most once every `SECONDS` seconds (default: `1.0`) |
| `-V, --version`              | Show the version and exit                                        |
| `-v, --verbose`              | Verbose output                                                   |
| `-h, --help`                 | Show help                                                        |

### Supported formats

`flac`, `mp3-320`, `mp3-v0`, `wav`, `aiff-lossless`, `aac-hi`, `alac`,
`vorbis`.

### Progress bars

While downloads run, each in-flight transfer gets its own line showing
percentage, transferred/total size, and throughput:

```
Boards of Canada - Music Has the... [===============]  57.2% 3.4 MB/6.0 MB 913.7 KB/s
Aphex Twin - Selected Ambie...    [        ===      ] 2.3 MB 630.5 KB/s
```

A line appears as its download starts and is removed when it finishes, so the
display stays the height of the number of active downloads — which with
`--jobs N` is up to `N`. Sizes come from the album metadata Bandcamp already
returned, so no extra request is made to measure them; when a size is missing
the bar shows transferred bytes and a moving indicator instead of a percentage.

Bars are drawn only when stderr is a terminal. Redirecting output to a file or
a log gives plain text with no cursor movement, which keeps piped runs and CI
output clean. Pass `--no-progress` to turn them off in a terminal too.

---

## Individual items

Instead of syncing your entire collection, you can download a single album or
track by URL, or specific items from your collection by ID.

### By URL with `--url`

Pass the album/track page URL (repeatable). The script finds that item in
your collection so it can use your download access, so your Bandcamp username
is required here too:

```bash
# A single album
bandcamp_dl_rb -l ~/Music/Bandcamp \
  --url https://radiohead.bandcamp.com/album/in-rainbows -u yourname

# Multiple albums / tracks
bandcamp_dl_rb -l ~/Music/Bandcamp \
  --url https://radiohead.bandcamp.com/album/in-rainbows \
  --url https://aphextwin.bandcamp.com/track/windowlicker -u yourname
```

If the item isn't in your collection (e.g. it was a gift or is owned by a
different account), the tool reports it as not found and moves on.

### By item ID with `--items`

Item IDs appear in dry-run output as `[a100] Artist - Album`. Pass a
comma-separated list to download just those:

```bash
# See the IDs first
bandcamp_dl_rb -l ~/Music/Bandcamp --dry-run -u yourname
# --- Dry Run ---
#   [a100] Radiohead - Kid A (1.1 MB)
#   [a200] Radiohead - Amnesiac (781.2 KB)

# Download just those two items
bandcamp_dl_rb -l ~/Music/Bandcamp --items a100,a200 -u yourname
```

Downloading by item ID requires your Bandcamp username, passed with `-u/--username`.
Item IDs are the `sale_item_type` + `sale_item_id` pair Bandcamp
uses internally (`a` = album, `t` = track, `p` = package or physical
purchase).

### By regex with `--filter`

Download only the collection items whose artist or title matches a regex
(case-insensitive):

```bash
# Every Radiohead album in your collection
bandcamp_dl_rb -l ~/Music/Bandcamp --filter '^radiohead' -u yourname

# Anything with 'acid' in the artist or title
bandcamp_dl_rb -l ~/Music/Bandcamp --filter acid -u yourname
```

The regex is matched against `"artist title"` for each item, so you can match
on both fields at once (e.g. `--filter 'radiohead.*amnesiac'`). An invalid
regex or a filter that matches nothing exits non-zero and downloads nothing.

### Downloading in parallel

Large collections download one album at a time by default. Pass `-j N` to
download up to `N` albums concurrently (`1`-`16`):

```bash
bandcamp_dl_rb -l ~/Music/Bandcamp -j 4 -u yourname
```

Downloads stream straight to disk, so parallelism isn't limited by RAM —
bandwidth and Bandcamp's own throttling are the practical limits. Keep `N`
small, because Bandcamp throttles. A failed transfer is retried a couple of
times after short, growing waits, but nothing limits the overall request rate,
so lower `N` if you see download errors. Running the same command again picks
up albums whose download failed.

### Cover art & album info

Each downloaded album gets a `cover.jpg` (from Bandcamp's CDN, via the
album's `art_id`) and an `album.json` sidecar with whatever metadata the
download page exposes — artist, title, release date, label, credits, and the
tracklist. If the CDN fetch fails, cover art is extracted from the album zip
as a fallback. Existing albums are skipped by default; `--force` re-downloads
and refreshes the sidecar.

---

## Examples

```bash
# Essentials: all purchases as FLAC
bandcamp_dl_rb --library ~/Music/Bandcamp -u yourname

# Only purchases since a date, as WAV
bandcamp_dl_rb -l ~/Music/Bandcamp --since 2025-01-01 -f wav -u yourname

# See what would be downloaded. No audio is saved, but each item's download
# page is requested to find its size
bandcamp_dl_rb -l ~/Music/Bandcamp --dry-run -u yourname

# Include hidden items and force a full re-download
bandcamp_dl_rb -l ~/Music/Bandcamp --include-hidden --force -u yourname

# Custom cookie file (when Firefox auto-detection fails)
bandcamp_dl_rb -l ~/Music/Bandcamp -c "identity-cookie-value" -u yourname
```

---

## Format fallback

When the exact format you requested isn't available, the script falls back
through this quality order:

```
flac → wav → aiff-lossless → alac → aac-hi → mp3-320 → mp3-v0 → vorbis
```

If nothing is available, the album is reported as *Unavailable* and skipped.

---

## Re-runs & state

The script keeps a record of every album it has downloaded in
`.bandcamp-sync.json` in your library directory. Each album is listed by its
Bandcamp item ID, so it stays recorded however you move or rename its
folder:

```json
{
  "version": 2,
  "last_sync": "2026-12-19T14:02:11-05:00",
  "username": "yourname",
  "downloaded": {
    "a100": { "artist": "Radiohead", "title": "Kid A",
              "format": "flac", "downloaded_at": "2026-12-19T13:58:40-05:00" }
  }
}
```

Each album is checked in this order:

1. It's recorded in the state file → skipped.
2. Its usual folder (`<library>/<Artist>/<Album>`) already has audio → skipped,
   and recorded (with no `format`, since the files may be any) so later runs
   know about it. This is how a library downloaded before the state file
   existed gets picked up.
3. Otherwise it's downloaded, and recorded once the download succeeds. Failed
   and unavailable albums aren't recorded, so the next run tries them again.

The file is saved after each download, so a run that is interrupted keeps what
it finished. `--force` ignores the record and downloads again. To get back a
single album you deleted, remove its entry from the file. `--dry-run` applies both
checks, lists only the albums that would be downloaded, and doesn't change the
file.

If the file can't be read (for example, it isn't valid JSON) or can't be
written, the run stops before downloading anything rather than ignore it and
re-download every album you've moved. The same goes for a file written by a
newer version of this tool. The writability check runs after logging in, so a
failed login doesn't touch the file. Fix or delete the file, or pass
`--no-state-file`.

To keep the file out of your library — useful when the library is a scanned or
synced mount — point it elsewhere:

```bash
bandcamp_dl_rb --library ~/Music/Bandcamp --state-file ~/.cache/bandcamp-sync.json -u yourname
```

The argument is a literal file path, and its parent directory is created if it
doesn't exist. `--no-state-file` neither reads nor writes it, so only albums
whose folders are in the library are skipped.

---

## Exit status

| Code | Meaning |
|------|---------|
| `0`  | Success, including runs where albums were skipped or unavailable. Also returned by `--dry-run`, `--help` and `--version` |
| `1`  | Failure: invalid arguments, no identity cookie, no downloadable items found, or one or more downloads failed |

An album whose download page no longer exists (HTTP 404 or 410) counts as
unavailable, not failed.

A download reported as failed does not stop the run: the remaining items are
processed, the state file is updated and the summary is printed before exiting
`1`. An unexpected error, such as a full disk, still stops a serial run
(`--jobs 1`, the default) immediately.

---

## Running the tests

```bash
bundle exec rspec
# or
rspec
```

## Shell completion

Tab completion for the CLI flags ships with the gem in `completions/`
(bash, zsh, and fish). The files are generated from the CLI's `OptionParser`
via `rake completions:generate`, so they can never drift from the options the
program actually defines. For a gem install, load the one for your shell from
your dotfiles:

```bash
# bash
source "$(gem contents bandcamp-dl-rb | grep bandcamp_dl_rb.bash)"

# zsh: the completion's directory has to be on fpath before compinit runs
fpath=("$(dirname "$(gem contents bandcamp-dl-rb | grep /_bandcamp_dl_rb)")" $fpath)
autoload -U compinit && compinit

# fish
source (gem contents bandcamp-dl-rb | grep bandcamp_dl_rb.fish)
```

The Homebrew formula does not set up completions, and `gem contents` does not
see its copy of the gem. The files are in the keg, under
`$(brew --prefix bandcamp-dl-rb)/libexec/gems/bandcamp-dl-rb-*/completions/`;
use them from there in place of the `gem contents` commands above.

## Manpage

A manpage (`man bandcamp_dl_rb`) ships with the gem in `man/`. Homebrew
installs it into `share/man/man1/`, so it works out of the box. For a
plain `gem install`, view it with:

```bash
man "$(gem contents bandcamp-dl-rb | grep bandcamp_dl_rb.1)"
```

---

## Project layout

```
exe/bandcamp_dl_rb                  Executable entrypoint (CLI.run)
lib/bandcamp_dl_rb.rb               Loads the library and defines the module/constants
lib/bandcamp_dl_rb/version.rb       Version constant
lib/bandcamp_dl_rb/cli.rb           Argument parsing + run loop
lib/bandcamp_dl_rb/cookie_extractor.rb  Cookie extraction facade
lib/bandcamp_dl_rb/cookie_extractor/   Per-browser extractors + cookies.txt parser
lib/bandcamp_dl_rb/client.rb        HTTP client for the Bandcamp collection API
lib/bandcamp_dl_rb/downloader.rb    Download + unzip + Artist/Album layout logic
lib/bandcamp_dl_rb/progress.rb      Progress bar display
lib/bandcamp_dl_rb/progress/        State of each in-flight download's bar
lib/bandcamp_dl_rb/utils.rb         Path sanitization helpers
lib/bandcamp_dl_rb/completions_generator.rb  Builds completions from the CLI options
completions/                        Generated bash, zsh, and fish completions
man/bandcamp_dl_rb.1                Manpage (roff source)
spec/                                 RSpec tests (one spec per class)
Gemfile / bandcamp-dl-rb.gemspec    Dependencies / packaging
Rakefile                              Tasks: spec, completions:generate
LICENSE                               GPL-3.0
```

---

## Why not use the other tools?

The well-known Bandcamp downloaders are Python ([bandcamp-downloader],
[bandcampsync]) or Kotlin ([bandcamp-collection-downloader]). This is a
self-contained Ruby implementation tailored to output directly into an
`Artist/Album/track` library layout.

## Inspiration & attribution

This tool is an **original, from-scratch Ruby implementation**. We researched
the undocumented Bandcamp API flow (the `identity` cookie, the
`/api/fancollection/*` endpoints, and the `redownload_url` → `data-blob` →
download flow) by studying how the following community projects approach the
same problem:

- [bandcamp-downloader](https://github.com/easlice/bandcamp-downloader) (MIT)
- [bandcampsync](https://github.com/meeb/bandcampsync) (GPL)
- [bandcamp-collection-downloader](https://github.com/Ezwen/bandcamp-collection-downloader)

No code was copied from these projects; they were used only as research
references.

---

## License

Distributed under the **GNU General Public License v3.0**. See [LICENSE](LICENSE)
for the full text.

---

## Disclaimer

Uses undocumented, unsupported Bandcamp endpoints. Bandcamp may change or
restrict these at any time (and actively discourages tooling that hits its
session endpoints). This tool is for downloading **music you have already paid
for** into a personal, locally-backed library.
