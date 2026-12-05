# shellcheck shell=bash
# Mise en forme du journal (events.jsonl) : une ligne courte par événement, heure locale.

# events_format SESSION [--full] — lit des lignes JSON sur stdin.
events_format() {
  local sid=$1 full=${2:-} clock kind msg ref sym color w annex
  w=$(( $(term_cols) - 13 ))
  [ "$w" -gt 20 ] || w=60
  jq -r --unbuffered '[(.t | fromdateiso8601 | localtime | strftime("%H:%M:%S")), .k, (.m | gsub("\n"; " ⏎ ")), (.ref // "")] | @tsv | gsub("\t"; "\u001f")' \
  | while IFS=$'\037' read -r clock kind msg ref; do
      color=''
      case $kind in
        created) sym=$S_TODO; color=$C_DIM ;;
        queued) sym=$S_QUEUE; color=$C_DIM ;;
        start|pass) sym=$S_ARROW; color=$C_B ;;
        git) sym=$S_ARROW; color=$C_DIM ;;
        think) sym=$S_THINK; color=$C_DIM ;;
        msg) sym=$S_MSG ;;
        read|tool) sym=$S_READ; color=$C_DIM ;;
        edit) sym=$S_EDIT ;;
        bash) sym=$S_BASH; msg="Bash $msg" ;;
        done) sym=$S_OK; color=$C_OK ;;
        error) sym=$S_ERR; color=$C_ERR ;;
        stopped) sym=$S_STOP; color=$C_DIM ;;
        *) sym=$S_INFO ;;
      esac
      [ "$msg" = '' ] || msg=${msg//\\t/ }
      if [ -n "$ref" ] && [ -z "$full" ]; then
        printf '%s%s%s  %s%s %s%s  %s… %s%s\n' "$C_DIM" "$clock" "$C_OFF" "$color" "$sym" "$(trunc "$msg" $((w - 8)))" "$C_OFF" "$C_DIM" "#$ref" "$C_OFF"
      else
        printf '%s%s%s  %s%s %s%s\n' "$C_DIM" "$clock" "$C_OFF" "$color" "$sym" "$(trunc "$msg" "$w")" "$C_OFF"
      fi
      if [ -n "$ref" ] && [ -n "$full" ]; then
        annex=$(sdir "$sid")/annex/$ref.txt
        [ ! -f "$annex" ] || sed 's/^/          │ /' "$annex"
      fi
    done
}
