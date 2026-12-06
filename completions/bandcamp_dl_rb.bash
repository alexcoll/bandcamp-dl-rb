_bandcamp_dl_rb() {
  local cur prev
  cur="${COMP_WORDS[COMP_CWORD]}"
  prev="${COMP_WORDS[COMP_CWORD-1]}"

  local opts="--library --format --browser --cookie-file --include-hidden --since --until --force --no-unzip --entry-encoding --temp-dir --state-file --no-state-file --dry-run --url --jobs --page-size --items --filter --no-progress --progress-interval --verbose --help --version"
  local format_values="flac mp3-320 mp3-v0 wav aiff-lossless aac-hi alac vorbis"
  local browser_values="firefox safari auto"
  local no_unzip_values="- no false + yes true nil"
  local no_state_file_values="- no false + yes true nil"
  local no_progress_values="- no false + yes true nil"

  case "$prev" in
    --format|-f) COMPREPLY=( $(compgen -W "$format_values" -- "$cur") ); return ;;
    --browser|-b) COMPREPLY=( $(compgen -W "$browser_values" -- "$cur") ); return ;;
    --no-unzip) COMPREPLY=( $(compgen -W "$no_unzip_values" -- "$cur") ); return ;;
    --no-state-file) COMPREPLY=( $(compgen -W "$no_state_file_values" -- "$cur") ); return ;;
    --no-progress) COMPREPLY=( $(compgen -W "$no_progress_values" -- "$cur") ); return ;;
    --library|-l|--cookie-file|-c|--since|--until|--entry-encoding|--temp-dir|--state-file|--url|--jobs|-j|--page-size|--items|--filter|--progress-interval) return ;;
  esac

  COMPREPLY=( $(compgen -W "$opts" -- "$cur") )
}

complete -o default -F _bandcamp_dl_rb bandcamp_dl_rb
