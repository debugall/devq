# shellcheck shell=bash
# Notifications : bureau (macOS / Linux) et webhook (Slack, Teams, Mattermost…). Jamais bloquantes.

# notify_event SESSION ÉVÉNEMENT MESSAGE — ÉVÉNEMENT : done | validated | error | question | plan | chain_blocked
# NOTIFY_QUIET=20:00-08:00 : pas de notification bureau dans la plage (le webhook part quand même).
notify_event() {
  local sid=$1 ev=$2 msg=$3 on=${NOTIFY_ON:-question,plan,error,chain_blocked,validated,done} title label
  [[ ",$on," == *",$ev,"* ]] || return 0
  label=$(state_get "$sid" '.label // ""' 2>/dev/null || true)
  title="devq · $sid${label:+ · $label}"
  if [ "${NOTIFY_DESKTOP:-1}" = 1 ] && ! _notify_quiet; then
    if command -v osascript >/dev/null 2>&1; then
      osascript -e "display notification $(json_str "$msg") with title $(json_str "$title")" >/dev/null 2>&1 || true
    elif command -v notify-send >/dev/null 2>&1; then
      notify-send "$title" "$msg" >/dev/null 2>&1 || true
    fi
  fi
  if [ -n "${NOTIFY_WEBHOOK_URL:-}" ]; then
    DEVQ_HTTP_TIMEOUT=5 http_call POST "$NOTIFY_WEBHOOK_URL" "{\"text\":$(json_str "$title — $msg · devq show $sid")}" >/dev/null 2>&1 || true
  fi
  return 0
}

_notify_quiet() {
  local q=${NOTIFY_QUIET:-} a b now
  [[ $q =~ ^([0-9]{2}):([0-9]{2})-([0-9]{2}):([0-9]{2})$ ]] || return 1
  a=$((10#${BASH_REMATCH[1]} * 60 + 10#${BASH_REMATCH[2]})); b=$((10#${BASH_REMATCH[3]} * 60 + 10#${BASH_REMATCH[4]}))
  now=$((10#$(printf '%(%H)T' -1) * 60 + 10#$(printf '%(%M)T' -1)))
  if [ "$a" -le "$b" ]; then [ "$now" -ge "$a" ] && [ "$now" -lt "$b" ]; else [ "$now" -ge "$a" ] || [ "$now" -lt "$b" ]; fi
}
