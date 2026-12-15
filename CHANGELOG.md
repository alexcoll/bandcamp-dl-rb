# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [1.6.0] - 2026-12-15

### Added
- `-u, --username NAME` option for the Bandcamp username, matching the other
  CLI options. Shell completions, the man page and the README are updated.

### Changed
- Extra positional arguments are now an error instead of being silently ignored.
- Passing two different usernames (`-u a b`) is an error.

### Deprecated
- Passing the username as a bare positional argument
  (`bandcamp_dl_rb -l ~/Music yourname`). It still works but prints a warning.
  It will be removed in a future release; see
  [#64](https://github.com/alexcoll/bandcamp-dl-rb/issues/64).
