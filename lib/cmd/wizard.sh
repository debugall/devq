# shellcheck shell=bash
# Assistants : `devq code` (5 étapes), `devq local`, `devq day` (Lancer ma journée).
# Chaque assistant aboutit à la commande `devq new …` équivalente, affichée avant de lancer.

_wiz_head() { printf '\n %s%s%s%s%s\n' "$C_B" "$1" "$C_OFF" "$C_DIM" "${2:+   $2}$C_OFF"; hr 70; }

# Options communes (étape 4) : ajoute à WIZ_ARGS.
_wiz_options() {
  local flavor=$1 sel idx v
  local -a items=() keys=() vnames=() vitems=()
  _o() { keys+=("$1"); if [ "$3" = 1 ]; then items+=("+$2"); else items+=("$2"); fi; }
  _o plan "$(t wiz.o_plan)" "${DEFAULT_PLAN_FIRST:-0}"
  _o questions "$(t wiz.o_questions)" "${DEFAULT_ALLOW_QUESTIONS:-1}"
  _o push "$(t wiz.o_push)" "${DEFAULT_PUSH:-1}"
  _o mr "$(t wiz.o_mr)" "${DEFAULT_CREATE_MR:-1}"
  _o draft "$(t wiz.o_draft)" 0
  _o converge "$(t wiz.o_converge)" "${DEFAULT_CONVERGE:-0}"
  [ "$flavor" != code ] || _o tests "$(t wiz.o_tests)" 0
  [ "${WIZ_NPROJ:-1}" -lt 2 ] || _o shared "$(t wiz.o_shared)" 0
  sel=$(ui_checklist "$(t wiz.options)" "${items[@]}") || return 1
  sel=" $(printf '%s' "$sel" | tr '\n' ' ') "
  for idx in "${!keys[@]}"; do
    local on=0; [[ $sel != *" $idx "* ]] || on=1
    case ${keys[idx]} in
      plan) [ "$on" = 1 ] && WIZ_ARGS+=(--plan-first) || WIZ_ARGS+=(--no-plan-first) ;;
      questions) [ "$on" = 1 ] && WIZ_ARGS+=(--questions) || WIZ_ARGS+=(--no-questions) ;;
      push) [ "$on" = 1 ] && WIZ_ARGS+=(--push) || WIZ_ARGS+=(--no-push) ;;
      mr) [ "$on" = 1 ] && WIZ_ARGS+=(--mr) || WIZ_ARGS+=(--no-mr) ;;
      draft) [ "$on" = 0 ] || WIZ_ARGS+=(--draft-mr) ;;
      converge) [ "$on" = 1 ] && WIZ_ARGS+=(--converge) || WIZ_ARGS+=(--no-converge) ;;
      tests) [ "$on" = 0 ] || WIZ_ARGS+=(--tests) ;;
      shared) [ "$on" = 0 ] || WIZ_ARGS+=(--shared-agent) ;;
    esac
  done
  if [ "$flavor" = code ]; then
    for v in $(verifiers_list); do vnames+=("$v"); vitems+=("$v"); done
    if [ "${#vnames[@]}" -gt 0 ]; then
      sel=$(ui_checklist "$(t wiz.chain)" "${vitems[@]}") || return 1
      for idx in $sel; do WIZ_ARGS+=(--verify "${vnames[idx]}"); done
    fi
  fi
}

# Étape 5 : récapitulatif, commande équivalente, choix.
_wiz_finish() {
  local flavor=$1 prompt=$2 cmdline choice
  shift 2
  _wiz_head "$(t wiz.recap)" "5/5"
  printf '  %s\n' "$(trunc "$prompt" 80)"
  printf '  %s%s : %s%s\n' "$C_DIM" "$(t wiz.agent)" "$AGENT${AGENT_MODEL:+ ($AGENT_MODEL)} · ${AGENT_MODE:-safe}" "$C_OFF"
  printf -v cmdline '%q ' devq new "$flavor" -p "$prompt" "$@"
  printf '  %s%s :%s\n  %s\n\n' "$C_DIM" "$(t wiz.equiv)" "$C_OFF" "$cmdline"
  choice=$(ui_menu '' "$(t wiz.launch_follow)" "$(t wiz.launch)" "$(t wiz.save)" "$(t wiz.schedule)" "$(t wiz.cancel)") || return 1
  case $choice in
    0) cmd_new "$flavor" -p "$prompt" "$@" --wait ;;
    1) cmd_new "$flavor" -p "$prompt" "$@" ;;
    2) cmd_new "$flavor" -p "$prompt" "$@" --save ;;
    3) local at; at=$(ui_input "$(t wiz.when)") || return 1; cmd_new "$flavor" -p "$prompt" "$@" --at "$at" ;;
    *) return 1 ;;
  esac
}

cmd_code_wizard() {
  [ $# -eq 0 ] || { cmd_new code "$@"; return; }
  is_tty || die "$(t err.need_tty)"
  local prompt jira='' label sel idx b base name
  local -a names=() items=()
  WIZ_ARGS=()
  _wiz_head "$(t wiz.code_title)" "1/5 · $(t wiz.step_prompt)"
  if jira_configured; then
    jira=$(ui_input "$(t wiz.jira_key)") || return 1
    if [ -n "$jira" ]; then
      local issue
      if issue=$(jira_issue "$jira" 2>/dev/null); then
        ok "$(jq -r '.key + " — " + .summary' <<<"$issue")"
        WIZ_ARGS+=(--jira "$jira")
      else warn "$(t warn.jira_unreachable "$jira" '')"; jira=''; fi
    fi
  fi
  ui_prompt "$(t wiz.task)" || return 1
  prompt=$UI_TEXT
  [ -n "$prompt$jira" ] || die "$(t err.need_prompt)"
  for b in ${UI_ATTACH[@]+"${UI_ATTACH[@]}"}; do WIZ_ARGS+=(--attach "$b"); done

  _wiz_head "$(t wiz.code_title)" "2/5 · $(t wiz.step_projects)"
  while IFS=$'\037' read -r name _ forge def group _; do
    names+=("$name"); items+=("$(pad "$name" 28) $C_DIM${group:-—} · ${forge:-?} · ${def:-HEAD}$C_OFF")
  done < <(repos_list | tr '\t' '\037')
  [ "${#names[@]}" -gt 0 ] || die "$(t msg.no_repos)"
  sel=$(ui_checklist "$(t wiz.repos_code)" "${items[@]}") || return 1
  [ -n "$sel$jira" ] || die "$(t err.need_repo)"

  _wiz_head "$(t wiz.code_title)" "3/5 · $(t wiz.step_branches)"
  label=$(ui_input "$(t wiz.label)") || return 1
  [ -z "$label" ] || WIZ_ARGS+=(-l "$label")
  for idx in $sel; do
    name=${names[idx]}
    b=$(ui_input "$(t wiz.branch_for "$name")" "") || return 1
    base=$(ui_input "$(t wiz.base_for "$name")" "$(repo_field "$name" default 2>/dev/null || true)") || return 1
    WIZ_ARGS+=(-r "$name${b:+:$b}${base:+<$base}")
  done

  _wiz_head "$(t wiz.code_title)" "4/5 · $(t wiz.step_options)"
  WIZ_NPROJ=$(wc -w <<<"$sel" | tr -d ' ')
  _wiz_options code || return 1
  _wiz_finish code "$prompt" "${WIZ_ARGS[@]}"
}

cmd_local_wizard() {
  [ $# -eq 0 ] || { cmd_new local "$@"; return; }
  is_tty || die "$(t err.need_tty)"
  local prompt path b any=0
  WIZ_ARGS=()
  _wiz_head "$(t wiz.local_title)" "1/5 · $(t wiz.step_prompt)"
  ui_prompt "$(t wiz.task)" || return 1
  prompt=$UI_TEXT
  [ -n "$prompt" ] || die "$(t err.need_prompt)"
  for b in ${UI_ATTACH[@]+"${UI_ATTACH[@]}"}; do WIZ_ARGS+=(--attach "$b"); done
  _wiz_head "$(t wiz.local_title)" "2/5 · $(t wiz.step_projects)"
  while :; do
    path=$(ui_input "$(t wiz.add_dir)" "$( [ "$any" = 0 ] && printf '%s' "$PWD")") || return 1
    [ -n "$path" ] || break
    path=${path/#\~/$HOME}
    [ -d "$path" ] || { warn "$(t err.no_dir "$path")"; continue; }
    b=''
    if git -C "$path" rev-parse --git-dir >/dev/null 2>&1; then b=$(ui_input "$(t wiz.branch_optional)") || return 1; fi
    WIZ_ARGS+=(-d "$path${b:+:$b}"); any=$((any + 1)); ok "$path${b:+ @ $b}"
  done
  [ "$any" -gt 0 ] || die "$(t err.need_dir)"
  _wiz_head "$(t wiz.local_title)" "4/5 · $(t wiz.step_options)"
  WIZ_NPROJ=$any
  _wiz_options local || return 1
  ui_confirm "$(t wiz.restore_branch)" n && WIZ_ARGS+=(--restore-branch)
  _wiz_finish local "$prompt" "${WIZ_ARGS[@]}"
}

# --- Lancer ma journée ------------------------------------------------------------------------------
# devq day [CLÉ…] [--from S-xxxx] [--all|--save] — une session de codage par ticket, réglages d'un modèle.
cmd_day() {
  local from='' mode='' key issue toks sel idx i
  local -a keys=() items=() model=()
  while [ $# -gt 0 ]; do
    case $1 in
      --from) from=$(sid_resolve "${2?}"); shift ;;
      --all) mode=launch ;; --save) mode=save ;;
      -*) die "$(t err.bad_option "$1")" ;;
      *) keys+=("$1") ;;
    esac; shift
  done
  jira_configured || die "$(t err.jira_conf)"
  [ -n "$from" ] || from=$(_day_last_model)
  [ -z "$from" ] || mapfile -t model < <(_day_model_args "$from")
  if [ "${#keys[@]}" = 0 ]; then
    is_tty || die "$(t err.day_keys)"
    local -a lines=()
    mapfile -t lines < <(jira_my_issues) || die "$(t err.jira_conf)"
    [ "${#lines[@]}" -gt 0 ] || { info "$(t msg.no_tickets)"; return 0; }
    _wiz_head "$(t wiz.day_title)" "${from:+$(t wiz.day_model "$from")}"
    for i in "${!lines[@]}"; do items+=("$(printf '%s' "${lines[i]}" | awk -F '\t' '{ printf "%-12s %-40.40s %s", $1, $3, $2 }')"); done
    sel=$(ui_checklist "$(t wiz.day_pick)" "${items[@]}") || return 1
    for idx in $sel; do keys+=("${lines[idx]%%$'\t'*}"); done
  fi
  [ "${#keys[@]}" -gt 0 ] || return 0
  local launched=0 saved=0 skipped=0 choice repo
  for key in "${keys[@]}"; do
    if ! issue=$(jira_issue "$key" 2>/dev/null); then warn "$(t warn.jira_unreachable "$key" '')"; skipped=$((skipped + 1)); continue; fi
    toks=$(jira_tokens "$issue" | tr '\n' ' ')
    printf '\n %s%s%s %s\n' "$C_B" "$key" "$C_OFF" "$(jq -r .summary <<<"$issue")"
    local -a extra=()
    if [ -z "$toks" ]; then
      warn "$(t wiz.day_no_repo)"
      if ! is_tty || [ "$mode" != '' ]; then skipped=$((skipped + 1)); continue; fi
      repo=$(ui_input "$(t wiz.day_repo)") || { skipped=$((skipped + 1)); continue; }
      [ -n "$repo" ] || { skipped=$((skipped + 1)); continue; }
      extra=(-r "$repo")
    else
      say "   $C_DIM$toks· $(jira_branch "$issue")$C_OFF"
    fi
    choice=$mode
    if [ -z "$choice" ]; then
      case $(ui_menu '' "$(t wiz.launch)" "$(t wiz.save)" "$(t wiz.skip)") in 0) choice=launch ;; 1) choice=save ;; *) choice=skip ;; esac
    fi
    case $choice in
      launch) if ( cmd_new code --jira "$key" ${extra[@]+"${extra[@]}"} ${model[@]+"${model[@]}"} ); then launched=$((launched + 1)); else skipped=$((skipped + 1)); fi ;;
      save) if ( cmd_new code --jira "$key" ${extra[@]+"${extra[@]}"} ${model[@]+"${model[@]}"} --save ); then saved=$((saved + 1)); else skipped=$((skipped + 1)); fi ;;
      *) skipped=$((skipped + 1)) ;;
    esac
  done
  ok "$(t msg.day_done "$launched" "$saved" "$skipped")"
}

# Modèle : la dernière session de codage liée à un ticket.
_day_last_model() {
  local f i
  local -a files=("$DATA"/sessions/*/session.json)
  for ((i = ${#files[@]} - 1; i >= 0; i--)); do
    f=${files[i]}; [ -e "$f" ] || continue
    if jq -e '.flavor == "code" and .jira' "$f" >/dev/null 2>&1; then jq -r .id "$f"; return 0; fi
  done
}

# Réglages du modèle → options de `new` (jamais ses projets ni sa demande).
_day_model_args() {
  jq -r '(.options // {}) as $o
    | (if $o.plan_first then "--plan-first" else "--no-plan-first" end),
      (if $o.questions then "--questions" else "--no-questions" end),
      (if $o.push then "--push" else "--no-push" end),
      (if $o.mr then "--mr" else "--no-mr" end),
      (if $o.draft_mr then "--draft-mr" else empty end),
      (if $o.converge then "--converge" else "--no-converge" end),
      (if $o.tests then "--tests" else empty end),
      (if $o.shared_agent then "--shared-agent" else empty end),
      ($o.chain // [] | .[] | ("--verify", .))' "$(sdir "$1")/session.json"
}
