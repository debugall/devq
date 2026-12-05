# shellcheck shell=bash
# Exécution d'un job, dans son propre groupe de process (lancé par le démon).
# Appelé par `devq __run-job J-0001`. Les erreurs sont vérifiées explicitement : le flux est appelé
# dans un `||`, où `set -e` ne s'applique pas.

RUN_JID=
RUN_SID=
RUN_STEP=
RUN_PSTEP=
PASS_ERR_FILE=

runner_main() {
  local rc=0 kind
  RUN_JID=${1:?}
  RUN_SID=$(job_get "$RUN_JID" .session)
  kind=$(job_get "$RUN_JID" .kind)
  # Réglages figés à la création de la session (environnement de l'utilisateur à ce moment-là).
  env_apply_json "$(session_get "$RUN_SID" '.env // {}')"
  PASS_ERR_FILE=$(sdir "$RUN_SID")/.last-error
  trap 'runner_on_term' TERM INT HUP
  runner_watchdog &
  local wd=$!
  declare -F "flow_$kind" >/dev/null || { err "flux inconnu : $kind"; rc=2; }
  [ "$rc" != 0 ] || "flow_$kind" "$RUN_SID" || rc=$?
  kill "$wd" 2>/dev/null || true
  breaker_record "$RUN_SID" || true
  job_set "$RUN_JID" '.status = (if $rc == 0 then "done" else "failed" end) | .ended = $now | .rc = $rc' \
    --argjson rc "$rc" --arg now "$(now_iso)"
  return 0
}

# Délai dépassé : tout le groupe (agent compris) reçoit TERM.
runner_watchdog() {
  local min=${AGENT_TIMEOUT_MIN:-60} left step
  # Minutes, décimales admises (0.5 = 30 s).
  [[ $min =~ ^[0-9]+([.][0-9]+)?$ ]] || min=60
  left=$(awk -v m="$min" 'BEGIN { s = int(m * 60); print (s < 1 ? 1 : s) }')
  trap - TERM INT HUP
  # Par tranches de 5 s au plus : s'arrête de lui-même si le runner a fini (pas de sleep orphelin).
  while [ "$left" -gt 0 ]; do
    kill -0 "$$" 2>/dev/null || exit 0
    step=$((left < 5 ? left : 5)); sleep "$step"
    # Attente de la limite horaire (call_gate) : ne compte pas dans le délai du job.
    [ -e "$(sdir "$RUN_SID")/.rate-wait" ] || left=$((left - step))
  done
  events_add "$RUN_SID" error "$(t ev.timeout "$min")"
  kill -TERM -- "-$$" 2>/dev/null || kill -TERM "$$"
}

runner_on_term() {
  trap '' TERM INT HUP
  [ -z "$RUN_STEP" ] || step_set "$RUN_SID" "$RUN_STEP" stopped
  if [ -n "$RUN_PSTEP" ]; then
    pstep "$RUN_SID" "${RUN_PSTEP%%:*}" "${RUN_PSTEP#*:}" stopped
    proj_set "$RUN_SID" "${RUN_PSTEP%%:*}" '.status = "stopped"'
  fi
  # Les projets qui attendaient leur tour dans ce job repassent à « à faire ».
  state_set "$RUN_SID" 'if .projects then .projects |= map_values(.steps |= map(if .status | IN("queued","running") then .status = "todo" else . end)
                         | if .status | IN("queued","running") then .status = "stopped" else . end) else . end' 2>/dev/null || true
  state_set "$RUN_SID" '.status = "stopped" | .ended = $now | .attention = false' --arg now "$(now_iso)"
  events_add "$RUN_SID" stopped "$(t ev.stopped)"
  job_set "$RUN_JID" '.status = "stopped" | .ended = $now | .rc = 143' --arg now "$(now_iso)"
  exit 143
}

# runner_step ÉTAPE STATUT [NOTE] — garde trace de l'étape en cours pour l'arrêt.
runner_step() {
  local step=$1 st=$2
  if [ "$st" = running ]; then RUN_STEP=$step; else RUN_STEP=; fi
  step_set "$RUN_SID" "$@"
}

runner_fail() {
  local msg=$1
  [ -z "$RUN_STEP" ] || step_set "$RUN_SID" "$RUN_STEP" error "$msg"
  RUN_STEP=
  state_set "$RUN_SID" '.status = "error" | .error = $msg | .ended = $now | .attention = true' \
    --arg msg "$msg" --arg now "$(now_iso)"
  events_add "$RUN_SID" error "$msg"
  notify_event "$RUN_SID" error "$msg"
  return 1
}

# runner_consume SESSION PASSE — lit les événements normalisés d'un agent (stdin).
runner_consume() {
  local sid=$1 pass=$2 kind m full ref
  while IFS=$'\t' read -r kind m full; do
    case $kind in
      session) jq -r . <<<"$m" > "$pass/session_id" ;;
      cost) printf '%s' "$m" > "$pass/cost" ;;
      tokens) printf '%s' "$m" > "$pass/tokens" ;;
      result)
        if [ -n "$full" ]; then jq -r . <<<"$full"; else jq -r . <<<"$m"; fi > "$pass/answer.md" ;;
      error)
        if [ -n "$full" ]; then jq -r . <<<"$full"; else jq -r . <<<"$m"; fi > "$pass/error.txt"
        events_add_json "$sid" error "$m" ;;
      think|msg|read|edit|bash|tool)
        ref=
        if [ -n "$full" ]; then ref=$(jq -r . <<<"$full" | annex_add "$sid"); fi
        events_add_json "$sid" "$kind" "$m" "$ref"
        # Dernière activité, pour `ps` et la supervision.
        printf '%s\t%s\n' "$kind" "$m" > "$pass/last" ;;
    esac
  done
}

# pass_new SESSION TYPE — crée passes/NNN-TYPE, imprime son chemin.
pass_new() {
  local sid=$1 kind=$2 dir n
  dir=$(sdir "$sid")/passes
  n=$(find "$dir" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l)
  printf -v n '%03d' $((n + 1))
  mkdir -p "$dir/$n-$kind"
  printf '%s' "$dir/$n-$kind"
}

# Disjoncteur — la même erreur AGENT_BREAKER fois de suite (empreinte du message, chiffres ignorés) ouvre
# le disjoncteur de la session : plus aucune relance automatique (suivi par webhook, suivis en attente)
# jusqu'à une relance à la main. Une récurrence dont 3 exécutions d'affilée échouent est mise en pause.
BREAKER_RECUR_FAILS=3
breaker_record() {
  local sid=$1 st msg fp n lim=${AGENT_BREAKER:-2} rid
  st=$(state_get "$sid" .status)
  rid=$(session_get "$sid" '.recurrence // empty')
  if [ "$st" != error ]; then
    state_set "$sid" 'del(.breaker)'
    case $st in done|answered|validated) [ -z "$rid" ] || recur_set "$rid" '.fails = 0' 2>/dev/null || true ;; esac
    return 0
  fi
  msg=$(state_get "$sid" '(.error // "") as $e | if $e != "" then $e else ([(.projects // {})[] | .error // empty] | join(" | ")) end')
  fp=$(printf '%s' "$msg" | tr '[:upper:]' '[:lower:]' | sed -E 's/[0-9]+/#/g; s/[[:space:]]+/ /g' | cut -c1-300 | sha256 | cut -c1-12)
  [[ $lim =~ ^[1-9][0-9]*$ ]] || lim=0
  # Compte et ouverture d'un seul geste : qui lit l'état ne voit jamais l'un sans l'autre.
  state_set "$sid" '.breaker = (if (.breaker.fp // "") == $fp then .breaker + {count: ((.breaker.count // 0) + 1)} else {fp: $fp, count: 1} end)
                    | if $lim > 0 and .breaker.count >= $lim then .breaker.open = true | .attention = true else . end' \
    --arg fp "$fp" --argjson lim "$lim"
  n=$(state_get "$sid" '.breaker.count')
  if [ "$(state_get "$sid" '.breaker.open // false')" = true ]; then
    events_add "$sid" error "$(t ev.breaker_same "$n")"
    notify_event "$sid" error "$(t ev.breaker_same "$n")"
  fi
  [ -n "$rid" ] && [ -f "$(rfile "$rid")" ] || return 0
  # Compte et pause en une seule écriture : un lecteur ne voit jamais l'un sans l'autre.
  recur_set "$rid" '.fails = ((.fails // 0) + 1) | if .fails >= $lim then .paused = true | .paused_by = "breaker" else . end' \
    --argjson lim "$BREAKER_RECUR_FAILS"
  n=$(recur_get "$rid" .fails)
  if [ "$n" -ge "$BREAKER_RECUR_FAILS" ]; then
    events_add "$sid" error "$(t ev.breaker_recur "$rid" "$n" "$rid")"
    notify_event "$sid" error "$(t ev.breaker_recur "$rid" "$n" "$rid")"
  fi
}

breaker_open() { [ "$(state_get "$1" '.breaker.open // false')" = true ]; }
