# shellcheck shell=bash
# Programmation (--at) et récurrence (--every). C'est le démon qui déclenche : un seul endroit, visible,
# et rattrapage d'UNE occurrence manquée pendant un arrêt (signalée).
#
# schedules/R-0001.json : {id, def, every, at, next, paused, keep, only_if_commits, last_run, last_base, runs[]}

rfile() { printf '%s/schedules/%s.json' "$DATA" "$1"; }
recur_get() { jq -r "$2" "$(rfile "$1")"; }
recur_set() { local r=$1 f=$2; shift 2; with_lock "r-$r" json_update "$(rfile "$r")" "$f" "$@"; }

# every : day | weekdays | week[:lun,mer] | month[:15]  →  SPEC de recur_next
_every_spec() {
  local e=${1,,}
  case $e in
    day|daily|jour) printf day ;;
    weekdays|semaine) printf weekdays ;;
    week) printf 'week:%s' "$(printf '%(%u)T' -1)" ;;
    week:*) printf '%s' "$e" ;;
    month) printf 'month:%d' "$((10#$(printf '%(%d)T' -1)))" ;;
    month:*) printf '%s' "$e" ;;
    *) return 1 ;;
  esac
}

# recur_create DÉF EVERY AT KEEP ONLY_IF_COMMITS — imprime R-xxxx
recur_create() {
  local def=$1 every=$2 at=${3:-07:00} keep=${4:-} only=${5:-0} spec rid next
  spec=$(_every_spec "$every") || die "$(t err.bad_every "$every")"
  [[ $at =~ ^[0-9]{1,2}(:|h)?[0-9]{0,2}$ ]] || die "$(t err.bad_value --at "$at")"
  at=${at/h/:}; [[ $at == *:* ]] || at="$at:00"; [[ $at != *: ]] || at="${at}00"
  printf -v at '%02d:%s' "$((10#${at%%:*}))" "${at#*:}"
  recur_valid "$spec" "$at" || die "$(t err.bad_every "$every --at $at")"
  next=$(recur_next "$spec" "$at" "$(now_epoch)") || die "$(t err.bad_every "$every")"
  mkdir -p "$DATA/schedules"
  rid=$(id_next R)
  jq -n --arg id "$rid" --argjson def "$def" --arg spec "$spec" --arg at "$at" --argjson next "$next" \
        --arg keep "$keep" --argjson only "$([ "$only" = 1 ] && echo true || echo false)" --arg now "$(now_iso)" \
    '{id: $id, def: $def, every: $spec, at: $at, next: $next, paused: false,
      keep: (if $keep == "" then null else ($keep | tonumber) end), only_if_commits: $only,
      created: $now, last_run: null, last_base: {}, runs: []}' | json_write "$(rfile "$rid")"
  daemon_ensure
  printf '%s' "$rid"
}

recur_preview() {
  local rid=$1 e i spec at
  spec=$(recur_get "$rid" .every); at=$(recur_get "$rid" .at); e=$(recur_get "$rid" .next)
  say "  $(t ui.next_runs)"
  for i in 1 2 3; do
    say "    $(fmt_epoch "$e")"
    e=$(recur_next "$spec" "$at" "$e") || break
  done
}

# Branche datée : ai/deps → ai/deps-2026-12-07 ; {date} place la date ; -2, -3… si déjà prise le même jour.
_dated_branch() {
  local b=$1 day=$2 n=$3
  if [[ $b == *'{date}'* ]]; then b=${b//\{date\}/$day}; else b="$b-$day"; fi
  [ "$n" -le 1 ] || b="$b-$n"
  printf '%s' "$b"
}

# recur_fire RID [manual] — crée et lance l'exécution du jour.
recur_fire() {
  local rid=$1 manual=${2:-} def day n sid name heads
  def=$(recur_get "$rid" .def)
  day=$(printf '%(%Y-%m-%d)T' -1)
  # --only-if-commits : rien si la base de chaque dépôt n'a pas bougé depuis la dernière exécution.
  if [ "$(recur_get "$rid" .only_if_commits)" = true ] && [ -z "$manual" ]; then
    heads='{}'
    for name in $(jq -r '.projects[] | select(.kind == "repo") | .name' <<<"$def"); do
      clone_sync "$name" >/dev/null 2>&1 || continue
      local base; base=$(jq -r --arg n "$name" '.projects[] | select(.name == $n) | .base // ""' <<<"$def")
      [ -n "$base" ] || base=$(clone_default_branch "$name")
      heads=$(jq -c --arg n "$name" --arg h "$(git -C "$(clone_dir "$name")" rev-parse "origin/$base" 2>/dev/null)" '. + {($n): $h}' <<<"$heads")
    done
    if [ "$heads" = "$(recur_get "$rid" '.last_base | tojson')" ]; then
      recur_set "$rid" '.runs += [{at: $now, skipped: "no_commits"}]' --arg now "$(now_iso)"
      return 0
    fi
    recur_set "$rid" '.last_base = $h' --argjson h "$heads"
  fi
  n=$(recur_get "$rid" "[.runs[] | select(.day == \"$day\" and (.session // null))] | length")
  n=$((n + 1))
  def=$(jq -c --arg day "$day" --argjson n "$n" --arg rid "$rid" '
      def dated($b): (if ($b | contains("{date}")) then ($b | gsub("\\{date\\}"; $day)) else $b + "-" + $day end)
                     + (if $n > 1 then "-" + ($n | tostring) else "" end);
      .recurrence = $rid
      | .label = ((.label // "") + (if (.label // "") != "" then " · " else "" end) + $day)
      | .projects |= map(if (.branch // "") != "" then .branch = dated(.branch) else . end)' <<<"$def")
  sid=$(session_create "$def")
  recur_set "$rid" '.runs += [{at: $now, day: $day, session: $sid}] | .last_run = $now' --arg now "$(now_iso)" --arg day "$day" --arg sid "$sid"
  session_launch "$sid" >/dev/null
  recur_prune "$rid"
  printf '%s' "$sid"
}

# --keep N : au-delà, les plus anciennes exécutions terminées sont supprimées.
recur_prune() {
  local rid=$1 keep s
  keep=$(recur_get "$rid" '.keep // empty'); [ -n "$keep" ] || return 0
  for s in $(recur_get "$rid" "[.runs[] | select(.session) | .session] | .[0:(length - $keep)] | .[]" 2>/dev/null); do
    [ -d "$(sdir "$s")" ] || continue
    status_is_final "$(state_get "$s" .status)" || continue
    case $(state_get "$s" .status) in asked|plan_ready|blocked) continue ;; esac
    rm -rf "$(sdir "$s")"
  done
}

# Appelé à chaque tour du démon (toutes les 0,5 s) : programmations à l'heure et récurrences échues.
schedule_tick() {
  local now f sid at rid next spec rat missed
  now=$(now_epoch)
  for f in "$DATA"/sessions/*/state.json; do
    [ -e "$f" ] || continue
    grep -q '"status": "scheduled"' "$f" || continue
    sid=$(jq -r .id "$f"); at=$(jq -r '.scheduled // 0' "$f")
    if [ "$at" -le "$now" ]; then events_add "$sid" info "$(t ev.schedule_fired)"; session_launch "$sid" >/dev/null; fi
  done
  for f in "$DATA"/schedules/R-*.json; do
    [ -e "$f" ] || continue
    rid=$(basename "$f" .json)
    [ "$(jq -r .paused "$f")" = false ] || continue
    next=$(jq -r .next "$f")
    [ "$next" -le "$now" ] || continue
    spec=$(jq -r .every "$f"); rat=$(jq -r .at "$f")
    # Plusieurs échéances manquées (démon arrêté) : une seule exécution, signalée.
    missed=0
    local nn=$next
    while nn=$(recur_next "$spec" "$rat" "$nn") && [ "$nn" -le "$now" ]; do missed=$((missed + 1)); done
    recur_set "$rid" '.next = $n | .missed = $m' --argjson n "$nn" --argjson m "$missed"
    sid=$(recur_fire "$rid" || true)
    [ -z "$sid" ] || [ "$missed" = 0 ] || events_add "$sid" info "$(t ev.catch_up "$missed")"
  done
}
