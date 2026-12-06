# shellcheck shell=bash
# Créer, lancer, arrêter, supprimer des sessions.

# resolve_repo MOT — nom exact, sinon le seul dépôt qui contient MOT (≥ 4 lettres). Jamais deviné.
resolve_repo() {
  local w=$1 cand n
  if repo_exists "$w"; then printf '%s' "$w"; return 0; fi
  [ "${#w}" -ge 4 ] || die "$(t err.repo_short "$w")"
  cand=$(repo_match "$w")
  n=$(printf '%s' "$cand" | grep -c . || true)
  case $n in
    0) die "$(t err.unknown_repo "$w")" ;;
    1) printf '%s' "$cand" ;;
    *) die "$(t err.repo_ambiguous "$w" "$(printf '%s' "$cand" | tr '\n' ' ')")" ;;
  esac
}

# session_launch ID [ACTION] — met la session dans la file et réveille le démon.
session_launch() {
  local sid=$1 action=${2:-run} flavor scope jid
  flavor=$(session_get "$sid" .flavor)
  case $flavor in
    code|local)
      jid=$(work_enqueue "$sid" "$action" '' '' manual)
      state_set "$sid" '.status = "queued" | .job = $jid | .error = null | .ended = null | .attention = false | .scheduled = null
        | .projects |= map_values(.status = "queued")' --arg jid "$jid"
      events_add "$sid" queued "$(t ev.queued "$jid")"
      daemon_ensure
      return 0 ;;
  esac
  if [ "$flavor" = ask ]; then
    scope=$(jq -nc --arg s "session:$sid" '[$s]')
  else
    scope=$(jq -c '[.projects[] | if .kind == "repo" then "repo:" + .name else "dir:" + .path end]' "$(sdir "$sid")/session.json")
  fi
  jid=$(job_enqueue "$sid" "$flavor" "$scope" manual)
  state_set "$sid" '.status = "queued" | .job = $jid | .error = null | .ended = null | .attention = false
                    | .steps |= map(.status = "todo" | .start = null | .end = null | del(.note))
                    | .steps[0].status = "queued"' --arg jid "$jid"
  events_add "$sid" queued "$(t ev.queued "$jid")"
  daemon_ensure
}

# Code de sortie d'une session terminée (§ 22) : 0 ok, 2 erreur, 3 à toi, 4 arrêtée.
session_exit_code() {
  case $(state_get "$1" .status) in
    answered|done|validated) return 0 ;;
    error) return 2 ;;
    asked|plan_ready|blocked) return 3 ;;
    stopped) return 4 ;;
    *) return 0 ;;
  esac
}

# devq q "question" [--bg] — question libre : lancée et suivie, puis la réponse.
cmd_q() {
  local bg=0 prompt='' a sid=''
  local -a pass=() att=()
  # devq q <id> "suite…" : même fil, même session d'agent.
  if [ $# -ge 2 ] && [[ $1 =~ ^([Ss]-?)?[0-9]+$|^\.$ ]]; then sid=$(sid_resolve "$1"); shift; fi
  while [ $# -gt 0 ]; do
    a=$1
    case $a in
      --bg) bg=1 ;;
      --agent=*|--model=*) pass+=("${a%%=*}" "${a#*=}") ;;
      --attach) att+=("$(attach_path "${2?}")"); [ -f "${att[${#att[@]}-1]}" ] || die "$(t err.no_file "$2")"; shift ;;
      -h|--help) cmd_help q; return 0 ;;
      *) prompt+=${prompt:+ }$a ;;
    esac
    shift
  done
  if [ -z "$prompt" ]; then
    is_tty || die "$(t err.need_prompt)"
    ui_prompt "$(t wiz.question)" || return 1
    prompt=$UI_TEXT; att+=(${UI_ATTACH[@]+"${UI_ATTACH[@]}"})
    [ -n "$prompt" ] || return 1
  fi
  if [ -n "$sid" ]; then
    _need_idle "$sid"
    explore_follow "$sid" "$prompt$(attach_note "$sid" ${att[@]+"${att[@]}"})" >/dev/null
  else
    for a in ${att[@]+"${att[@]}"}; do pass+=(--attach "$a"); done
    sid=$(cmd_new ask -p "$prompt" ${pass[@]+"${pass[@]}"} --json | jq -r .id)
  fi
  if [ "$bg" = 1 ]; then ok "$(t msg.launched "$sid")"; say "  $(t msg.follow_hint "$sid" "$sid")"; return 0; fi
  say "$C_DIM$sid · $(t msg.ctrl_c_bg)$C_OFF"
  cmd_logs "$sid" -f --quiet
  if [ "$(state_get "$sid" .status)" = answered ]; then
    printf '\n'; hr; cat "$(sdir "$sid")/$(state_get "$sid" .answer)"; hr
  fi
  session_exit_code "$sid"
}

# devq explore — assistant pas à pas.
cmd_explore_wizard() {
  [ $# -eq 0 ] || { cmd_new explore "$@"; return; }
  is_tty || die "$(t err.need_tty)"
  local prompt label sel idx path choice cmdline
  local -a names=() items=() args=()
  printf '\n%s%s%s\n' "$C_B" "$(t wiz.explore_title)" "$C_OFF"; hr 60
  ui_prompt "$(t wiz.question)" || return 1
  prompt=$UI_TEXT
  [ -n "$prompt" ] || die "$(t err.need_prompt)"
  for path in ${UI_ATTACH[@]+"${UI_ATTACH[@]}"}; do args+=(--attach "$path"); done

  while IFS=$'\037' read -r name _ forge _ group _; do
    names+=("$name"); items+=("$(pad "$name" 28) $C_DIM${group:-—} · ${forge:-?}$C_OFF")
  done < <(repos_list | tr '\t' '\037')
  if [ "${#names[@]}" -gt 0 ]; then
    printf '\n'
    sel=$(ui_checklist "$(t wiz.repos)" "${items[@]}") || return 1
    for idx in $sel; do args+=(-r "${names[idx]}"); done
  else
    info "$(t wiz.no_repos)"
  fi
  while :; do
    path=$(ui_input "$(t wiz.add_dir)") || return 1
    [ -n "$path" ] || break
    path=${path/#\~/$HOME}
    if [ -d "$path" ]; then args+=(-d "$path"); ok "$path"; else warn "$(t err.no_dir "$path")"; fi
  done
  [ "${#args[@]}" -gt 0 ] || die "$(t err.need_project)"
  label=$(ui_input "$(t wiz.label)") || return 1
  [ -z "$label" ] || args+=(-l "$label")

  printf '\n%s%s%s\n' "$C_B" "$(t wiz.recap)" "$C_OFF"; hr 60
  printf '  %s\n' "$(trunc "$prompt" 70)"
  printf '  %s%s : %s%s\n' "$C_DIM" "$(t wiz.agent)" "$AGENT${AGENT_MODEL:+ ($AGENT_MODEL)} · $(t wiz.readonly)" "$C_OFF"
  printf -v cmdline '%q ' devq new explore -p "$prompt" "${args[@]}"
  printf '  %s%s :%s\n  %s\n\n' "$C_DIM" "$(t wiz.equiv)" "$C_OFF" "$cmdline"
  choice=$(ui_menu '' "$(t wiz.launch_follow)" "$(t wiz.launch)" "$(t wiz.save)" "$(t wiz.cancel)") || return 1
  case $choice in
    0) cmd_new explore -p "$prompt" "${args[@]}" --wait ;;
    1) cmd_new explore -p "$prompt" "${args[@]}" ;;
    2) cmd_new explore -p "$prompt" "${args[@]}" --save ;;
    *) return 1 ;;
  esac
}

# devq run ID — lance une session enregistrée ; relance (avec confirmation) une session déjà passée.
cmd_run() {
  local sid yes=0 a st
  for a in "$@"; do case $a in -y|--yes) yes=1 ;; esac; done
  sid=$(sid_resolve "${1:-}")
  st=$(state_get "$sid" .status)
  case $st in
    running|queued) die "$(t err.already_running "$sid")" ;;
    created) ;;
    scheduled)
      if [ "$yes" = 0 ]; then
        is_tty || die "$(t err.confirm_needed)"
        ui_confirm "$(t ask.run_now "$sid")" o || return 1
      fi ;;
    *)
      if [ "$yes" = 0 ]; then
        is_tty || die "$(t err.confirm_needed)"
        ui_confirm "$(t ask.rerun "$sid")" n || return 1
      fi ;;
  esac
  session_launch "$sid"
  ok "$(t msg.launched "$sid")"; say "  $(t msg.follow_hint "$sid" "$sid")"
}

cmd_stop() {
  local sid jid st
  sid=$(sid_resolve "${1:-}")
  st=$(state_get "$sid" .status)
  jid=$(state_get "$sid" '.job // ""')
  case $st in
    queued)
      queue_remove "$jid"
      job_set "$jid" '.status = "stopped" | .ended = $now' --arg now "$(now_iso)"
      state_set "$sid" '.status = "stopped" | .ended = $now | .steps |= map(if .status == "queued" then .status = "stopped" else . end)' --arg now "$(now_iso)"
      events_add "$sid" stopped "$(t ev.stopped)" ;;
    running) job_stop "$jid" ;;
    *) die "$(t err.not_running "$sid")" ;;
  esac
  ok "$(t msg.stopped "$sid")"
}

cmd_rm() {
  local sid yes=0 a st
  for a in "$@"; do case $a in -y|--yes) yes=1 ;; esac; done
  sid=$(sid_resolve "${1:-}")
  st=$(state_get "$sid" .status)
  case $st in running|queued) die "$(t err.rm_running "$sid")" ;; esac
  if [ "$yes" = 0 ]; then
    is_tty || die "$(t err.confirm_needed)"
    ui_confirm "$(t ask.rm "$sid")" n || return 1
  fi
  rm -rf "$(sdir "$sid")"
  ok "$(t msg.removed "$sid")"
}
