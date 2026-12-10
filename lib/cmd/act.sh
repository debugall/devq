# shellcheck shell=bash
# Agir sur une session de codage : continue, rerun, plan, answer, follow, push, mr, converge, verify,
# update-base, review, attach, notify-jira, reconcile.

_is_work() { case $(session_get "$1" .flavor) in code|local) return 0 ;; *) return 1 ;; esac; }
_need_work() { _is_work "$1" || die "$(t err.work_only "$1")"; }
_busy() { case $(state_get "$1" .status) in running|queued) return 0 ;; *) return 1 ;; esac; }
_need_idle() { ! _busy "$1" || die "$(t err.already_running "$1")"; }

# _projects_arg SESSION [PROJET] — le projet nommé (vérifié), sinon tous.
_projects_arg() {
  if [ -n "${2:-}" ]; then
    projects_of "$1" | grep -qxF -- "$2" || die "$(t err.no_project "$2" "$1")"
    printf '%s\n' "$2"
  else
    projects_of "$1"
  fi
}

# _parse_sp ARGS… — fixe SID, PROJ (2e argument positionnel), MSG (-m), REST (options restantes).
_parse_sp() {
  SID=''; PROJ=''; MSG=''; REST=(); ATTACH=()
  while [ $# -gt 0 ]; do
    case $1 in
      -m|--message) MSG=${2?}; shift ;;
      --attach) ATTACH+=("$(attach_path "${2?}")"); [ -f "${ATTACH[${#ATTACH[@]}-1]}" ] || die "$(t err.no_file "$2")"; shift ;;
      -*) REST+=("$1") ;;
      *) if [ -z "$SID" ]; then SID=$(sid_resolve "$1"); elif [ -z "$PROJ" ]; then PROJ=$1; else MSG+=${MSG:+ }$1; fi ;;
    esac
    shift
  done
  [ -n "$SID" ] || SID=$(sid_resolve .)
  printf '%s\n' "$SID" > "$DATA/last"
}

_has() { local x; for x in ${REST[@]+"${REST[@]}"}; do [ "$x" != "$1" ] || return 0; done; return 1; }

_enqueue_msg() {
  local sid=$1 action=$2 text=$3 projs=$4 jid
  jid=$(work_enqueue "$sid" "$action" "$text" "$projs" manual)
  state_set "$sid" '.status = (if .status == "running" then . else "queued" end) | .job = $j | .attention = false' --arg j "$jid"
  events_add "$sid" queued "$(t ev.queued_action "$(t "action.$action")" "$jid")"
  daemon_ensure
  ok "$(t msg.action_queued "$(t "action.$action")" "$sid")"
}

# --- continue / rerun -------------------------------------------------------------------------------

cmd_continue() {
  local p projs='' st
  _parse_sp "$@"
  _need_idle "$SID"
  if ! _is_work "$SID"; then cmd_run "$SID" --yes; return; fi
  for p in $(_projects_arg "$SID" "$PROJ"); do
    st=$(pj "$SID" "$p" .status)
    case $st in
      asked) die "$(t err.continue_asked "$SID" "$p")" ;;
      plan_ready) die "$(t err.continue_plan "$SID" "$p")" ;;
      done|validated) continue ;;
    esac
    projs+="$p "
  done
  [ -n "$projs" ] || die "$(t err.nothing_to_continue "$SID")"
  _enqueue_msg "$SID" continue '' "$projs"
}

cmd_rerun() {
  _parse_sp "$@"
  _need_idle "$SID"
  if [ "$(state_get "$SID" .status)" != created ] && ! _has -y && ! _has --yes; then
    is_tty || die "$(t err.confirm_needed)"
    ui_confirm "$(t ask.rerun "$SID")" n || return 1
  fi
  if ! _is_work "$SID"; then session_launch "$SID"; ok "$(t msg.launched "$SID")"; return; fi
  _enqueue_msg "$SID" run '' "${PROJ:-}"
}

# --- plan ------------------------------------------------------------------------------------------

cmd_plan() {
  local p f choice remark
  _parse_sp "$@"
  _need_work "$SID"
  if [ -z "$PROJ" ]; then
    PROJ=$(jq -r '[.projects | to_entries[] | select(.value.status == "plan_ready") | .key][0] // empty' "$(sdir "$SID")/state.json")
    [ -n "$PROJ" ] || PROJ=$(jq -r '[.projects | to_entries[] | select(.value.plan) | .key][0] // empty' "$(sdir "$SID")/state.json")
  fi
  [ -n "$PROJ" ] || die "$(t err.no_plan "$SID")"
  p=$PROJ
  f=$(pj "$SID" "$p" '.plan // empty')
  [ -n "$f" ] && [ -f "$(sdir "$SID")/$f" ] || die "$(t err.no_plan "$SID")"
  if _has --approve; then _plan_act "$SID" "$p" approve "$MSG"; return; fi
  if _has --regenerate; then [ -n "$MSG" ] || die "$(t err.need_feedback)"; _plan_act "$SID" "$p" regenerate "$MSG"; return; fi
  printf '\n %s%s · %s · %s%s   %s%s%s\n' "$C_B" "$(t ui.plan)" "$SID" "$p" "$C_OFF" "$C_DIM" "$(t ui.iteration "$(pj "$SID" "$p" .plan_iter)")" "$C_OFF"
  hr
  cat "$(sdir "$SID")/$f"
  hr
  if [ "$(pj "$SID" "$p" .status)" != plan_ready ]; then return 0; fi
  if ! is_tty || _has --print; then say "$C_DIM$(t hint.plan "$SID" "$SID")$C_OFF"; return 0; fi
  choice=$(ui_menu '' "$(t plan.approve)" "$(t plan.regenerate)" "$(t plan.edit)" "$(t plan.later)") || return 0
  case $choice in
    0) remark=$(ui_input "$(t plan.remark)") || return 0; _plan_act "$SID" "$p" approve "$remark" ;;
    1) remark=$(ui_text "$(t plan.feedback)") || return 0; [ -n "$remark" ] || return 0; _plan_act "$SID" "$p" regenerate "$remark" ;;
    2) _edit_file "$(sdir "$SID")/$f"; _plan_act "$SID" "$p" approve '' ;;
  esac
}

_plan_act() {
  local sid=$1 p=$2 act=$3 text=$4
  [ "$(pj "$sid" "$p" .status)" = plan_ready ] || die "$(t err.not_plan_ready "$sid" "$p")"
  _enqueue_msg "$sid" "$act" "$text" "$p"
}

# --- answer ----------------------------------------------------------------------------------------

cmd_answer() {
  local p q n i qtext opts ans all='' choice
  local -a o=()
  _parse_sp "$@"
  _need_work "$SID"
  if [ -z "$PROJ" ]; then PROJ=$(jq -r '[.projects | to_entries[] | select(.value.status == "asked") | .key][0] // empty' "$(sdir "$SID")/state.json"); fi
  [ -n "$PROJ" ] || die "$(t err.no_question "$SID")"
  p=$PROJ
  [ "$(pj "$SID" "$p" .status)" = asked ] || die "$(t err.no_question "$SID")"
  q=$(state_get "$SID" ".projects[\"$p\"].questions")
  n=$(jq length <<<"$q")
  if [ -n "$MSG" ]; then
    _enqueue_msg "$SID" answer "$MSG$(attach_note "$SID" ${ATTACH[@]+"${ATTACH[@]}"})" "$p"; return
  fi
  printf '\n %s%s · %s · %s%s\n' "$C_B" "$(t ui.ai_question)" "$SID" "$p" "$C_OFF"; hr
  if ! is_tty; then
    jq -r 'to_entries[] | "\(.key + 1). \(.value.question)" + (if (.value.options // []) | length > 0 then "\n   - " + (.value.options | join("\n   - ")) else "" end)' <<<"$q"
    say "$C_DIM$(t hint.answer "$SID")$C_OFF"; return 0
  fi
  for ((i = 0; i < n; i++)); do
    qtext=$(jq -r ".[$i].question" <<<"$q")
    printf '\n %s%d/%d%s  %s\n' "$C_B" $((i + 1)) "$n" "$C_OFF" "$qtext"
    opts=$(jq -r ".[$i].context // \"\"" <<<"$q"); [ -z "$opts" ] || printf '       %s%s%s\n' "$C_DIM" "$opts" "$C_OFF"
    mapfile -t o < <(jq -r ".[$i].options // [] | .[]" <<<"$q")
    if [ "${#o[@]}" -gt 0 ]; then
      choice=$(ui_menu '' "${o[@]}" "$(t ui.other)") || return 1
      if [ "$choice" -lt "${#o[@]}" ]; then ans=${o[choice]}; else ans=$(ui_input '›') || return 1; fi
    else
      ans=$(ui_input '›') || return 1
    fi
    all+="- $qtext"$'\n'"  → $ans"$'\n'
  done
  _enqueue_msg "$SID" answer "$all$(attach_note "$SID" ${ATTACH[@]+"${ATTACH[@]}"})" "$p"
}

# --- follow ----------------------------------------------------------------------------------------

cmd_follow() {
  local p projs text id jid choice
  _parse_sp "$@"
  if ! _is_work "$SID"; then
    if [ -z "$MSG" ] && is_tty; then ui_prompt "$(t wiz.followup)" || return 1; MSG=$UI_TEXT; ATTACH+=(${UI_ATTACH[@]+"${UI_ATTACH[@]}"}); fi
    [ -n "$MSG" ] || die "$(t err.need_prompt)"
    _need_idle "$SID"
    explore_follow "$SID" "$MSG$(attach_note "$SID" ${ATTACH[@]+"${ATTACH[@]}"})"; return
  fi
  projs=$(_projects_arg "$SID" "$PROJ" | tr '\n' ' ')
  if _has --send-saved; then
    local sent=0
    for p in $projs; do
      while IFS=$'\t' read -r id text; do
        [ -n "$id" ] || continue
        state_set "$SID" '.projects[$p].followups |= map(select(.id != $id))' --arg p "$p" --arg id "$id"
        work_enqueue "$SID" follow "$(jq -r . <<<"$text")" "$p" manual >/dev/null; sent=$((sent + 1))
      done < <(jq -r --arg p "$p" '.projects[$p].followups[]? | select(.auto | not) | [.id, (.text | tojson)] | @tsv' "$(sdir "$SID")/state.json")
    done
    [ "$sent" -gt 0 ] || die "$(t err.no_saved "$SID")"
    state_set "$SID" '.status = (if .status == "running" then . else "queued" end)'
    daemon_ensure; ok "$(t msg.followups_sent "$sent")"; return
  fi
  if [ -z "$MSG" ]; then
    is_tty || die "$(t err.need_prompt)"
    printf '\n %s%s · %s%s  %s\n' "$C_B" "$(t ui.followup)" "$SID" "$C_OFF" "$(status_text "$(cat "$(sdir "$SID")/state.json")")"; hr
    ui_prompt '›' || return 1
    MSG=$UI_TEXT; ATTACH+=(${UI_ATTACH[@]+"${UI_ATTACH[@]}"})
    [ -n "$MSG" ] || return 1
    if _busy "$SID" && ! _has --save && ! _has --when-done && ! _has --interrupt; then
      choice=$(ui_menu '' "$(t follow.queue)" "$(t follow.save)" "$(t follow.when_done)" "$(t follow.interrupt)") || return 1
      case $choice in 1) REST+=(--save) ;; 2) REST+=(--when-done) ;; 3) REST+=(--interrupt) ;; esac
    fi
  fi
  MSG+=$(attach_note "$SID" ${ATTACH[@]+"${ATTACH[@]}"})
  if _has --save || { _has --when-done && _busy "$SID"; }; then
    local auto=false; ! _has --when-done || auto=true
    for p in $projs; do
      id=F-$(date +%s)-$RANDOM
      state_set "$SID" '.projects[$p].followups += [{id: $id, text: $t, auto: $a, created: $now}]' \
        --arg p "$p" --arg id "$id" --arg t "$MSG" --argjson a "$auto" --arg now "$(now_iso)"
    done
    if [ "$auto" = true ]; then ok "$(t msg.followup_when_done "$SID")"; else ok "$(t msg.followup_saved "$SID")"; fi
    # Le travail a pu finir entre la vérification et l'enregistrement : le suivi part tout de suite.
    if [ "$auto" = true ] && ! _busy "$SID"; then followups_auto "$SID"; daemon_ensure >/dev/null 2>&1 || true; fi
    return 0
  fi
  if _has --interrupt && _busy "$SID"; then
    jid=$(state_get "$SID" '.job // ""')
    [ -z "$jid" ] || job_stop "$jid" >/dev/null 2>&1 || true
  fi
  _enqueue_msg "$SID" follow "$MSG" "$projs"
}

# Exploration / question : la suite garde le fil (même session d'agent).
explore_follow() {
  local sid=$1 text=$2 flavor scope jid
  _need_idle "$sid"
  flavor=$(session_get "$sid" .flavor)
  if [ "$flavor" = ask ]; then scope=$(jq -nc --arg s "session:$sid" '[$s]')
  else scope=$(jq -c '[.projects[] | if .kind == "repo" then "repo:" + .name else "dir:" + .path end]' "$(sdir "$sid")/session.json"); fi
  jid=$(job_enqueue "$sid" "$flavor" "$scope" manual "$(jq -nc --arg t "$text" '{action: "follow", text: $t}')")
  state_set "$sid" '.status = "queued" | .job = $jid | .attention = false
                    | .steps |= map(if .id == "prepare" then . else .status = "todo" end)' --arg jid "$jid"
  events_add "$sid" queued "$(t ev.queued "$jid")"
  daemon_ensure
  ok "$(t msg.launched "$sid")"
}

# --- gestes ----------------------------------------------------------------------------------------

cmd_push() { _parse_sp "$@"; _need_work "$SID"; _need_idle "$SID"; _enqueue_msg "$SID" push '' "$(_projects_arg "$SID" "$PROJ" | tr '\n' ' ')"; }
cmd_mr() { _parse_sp "$@"; _need_work "$SID"; _need_idle "$SID"; _enqueue_msg "$SID" mr '' "$(_projects_arg "$SID" "$PROJ" | tr '\n' ' ')"; }
cmd_converge() { _parse_sp "$@"; _need_work "$SID"; _need_idle "$SID"; _enqueue_msg "$SID" converge '' "$(_projects_arg "$SID" "$PROJ" | tr '\n' ' ')"; }
cmd_review() { _parse_sp "$@"; _need_work "$SID"; _need_idle "$SID"; _enqueue_msg "$SID" review '' "$(_projects_arg "$SID" "$PROJ" | tr '\n' ' ')"; }
cmd_update_base() { _parse_sp "$@"; _need_work "$SID"; _need_idle "$SID"; _enqueue_msg "$SID" update_base '' "$(_projects_arg "$SID" "$PROJ" | tr '\n' ' ')"; }

cmd_verify() {
  local only='' v i
  local -a add=() args=()
  while [ $# -gt 0 ]; do
    if [ "$1" = --verify ]; then add+=("${2?}"); shift 2; else args+=("$1"); shift; fi
  done
  _parse_sp ${args[@]+"${args[@]}"}
  _need_work "$SID"; _need_idle "$SID"
  [ "$(session_get "$SID" .flavor)" = code ] || die "$(t err.chain_code_only)"
  for v in ${add[@]+"${add[@]}"}; do verifier_exists "$v" || die "$(t err.unknown_verifier "$v")"; done
  [ "${#add[@]}" = 0 ] || _chain_add "$SID" "${add[@]}"
  [ "$(opt "$SID" '.chain | length')" != 0 ] 2>/dev/null || die "$(t err.no_chain "$SID" "$SID")"
  for ((i = 0; i < ${#REST[@]}; i++)); do [ "${REST[i]}" != --only ] || only=$PROJ; done
  if [ -n "$only" ]; then
    state_set "$SID" '.chain[$v] = {}' --arg v "$only"; PROJ=''
  else
    # Seuls les côtés non verts sont rejoués.
    state_set "$SID" '.chain |= with_entries(if .value.blocked or (.value.skipped == "base_broken") then .value = {} else . end)'
  fi
  _enqueue_msg "$SID" verify '' ''
}

# _chain_add SESSION VÉRIFICATEUR… — ajoute une chaîne (ou des vérificateurs) à une session déjà lancée :
# options (chaîne, push), puis étapes push, verify et validated des projets qui ne les ont pas.
_chain_add() {
  local sid=$1; shift
  with_lock "s-$sid" json_update "$(sdir "$sid")/session.json" '
    .options.chain = reduce $v[] as $x ((.options.chain // []); if any(.[]; . == $x) then . else . + [$x] end)
    | .options.push = true' --argjson v "$(printf '%s\n' "$@" | jq -R . | jq -sc .)"
  state_set "$sid" '.projects |= map_values(
    .steps as $s
    | ([$s[] | select(.id | IN("verify","tests","validated") | not)]
       | if any(.[]; .id == "commit") and (any(.[]; .id == "push") | not)
         then (map(.id) | index("commit")) as $i | .[0:$i + 1] + [{id: "push", status: "todo"}] + .[$i + 1:] else . end) as $base
    | .steps = $base
        + ([$s[] | select(.id == "verify")] | if length == 0 then [{id: "verify", status: "todo"}] else . end)
        + [$s[] | select(.id == "tests")]
        + ([$s[] | select(.id == "validated")] | if length == 0 then [{id: "validated", status: "todo"}] else . end))'
  events_add "$sid" info "$(t ev.chain_added "$(IFS=,; printf '%s' "$*")")"
}

cmd_attach() {
  local p wd sess lead q d
  local -a dirs=()
  _parse_sp "$@"
  _need_idle "$SID"
  if _is_work "$SID"; then
    p=${PROJ:-$(projects_of "$SID" | head -n1)}
    # Agent partagé : sa conversation est celle du projet qui mène, les autres dossiers lui sont ouverts.
    lead=$(shared_lead "$SID")
    if [ -n "$lead" ]; then
      p=$lead
      for q in $(projects_of "$SID"); do
        d=$(pj "$SID" "$q" '.workdir // empty'); [ "$q" = "$lead" ] || [ -z "$d" ] || dirs+=(--add-dir "$d")
      done
    fi
    wd=$(pj "$SID" "$p" '.workdir // empty'); sess=$(pj "$SID" "$p" '.agent_session // empty')
  else
    sess=$(state_get "$SID" '.agent_session // empty')
    wd=$(session_get "$SID" '.projects[0].path // empty')
    [ -n "$wd" ] || wd=$(clone_dir "$(session_get "$SID" '.projects[0].name // "none"')")
    [ -d "$wd" ] || wd=$(sdir "$SID")/scratch
  fi
  [ -n "$wd" ] && [ -d "$wd" ] || die "$(t err.no_workdir "$SID")"
  _flow_agent_env "$SID"
  local bin; bin=$(agent_bin)
  [ -n "$bin" ] || die "$(t err.unknown_agent "$AGENT")"
  info "$(t msg.attach "$wd" "${sess:-—}")"
  cd "$wd" || die "$wd"
  env_scrub
  case $AGENT in
    claude) exec "${ENV_SCRUB[@]}" "$bin" ${sess:+--resume "$sess"} ${dirs[@]+"${dirs[@]}"} ;;
    copilot) exec "${ENV_SCRUB[@]}" "$bin" ${sess:+--resume "$sess"} ${dirs[@]+"${dirs[@]}"} ;;
    *) exec "${ENV_SCRUB[@]}" "$bin" ;;
  esac
}

cmd_notify_jira() {
  local key p n=0
  _parse_sp "$@"
  _need_work "$SID"
  key=$(session_get "$SID" '.jira.key // empty')
  [ -n "$key" ] || die "$(t err.no_ticket "$SID")"
  jira_configured || die "$(t err.jira_conf)"
  if ! _has -y && ! _has --yes; then is_tty || die "$(t err.confirm_needed)"; ui_confirm "$(t ask.notify_jira "$key")" n || return 1; fi
  FLAVOR=$(session_get "$SID" .flavor)
  for p in $(_projects_arg "$SID" "$PROJ"); do
    [ -n "$(pj "$SID" "$p" '.mr.url // empty')" ] || continue
    BRANCH=$(pj "$SID" "$p" .branch)
    jira_notify_mr "$SID" "$p" "$key" || die "$(t err.jira_comment "$key")"
    n=$((n + 1))
  done
  [ "$n" -gt 0 ] || die "$(t err.no_mr "$SID")"
  ok "$(t msg.jira_notified "$key")"
}

# Relit les MR et les branches distantes (sans IA) et corrige l'état local.
cmd_reconcile() {
  local p iid mr wd b
  _parse_sp "$@"
  _need_work "$SID"; _need_idle "$SID"
  FLAVOR=$(session_get "$SID" .flavor)
  for p in $(_projects_arg "$SID" "$PROJ"); do
    iid=$(pj "$SID" "$p" '.mr.iid // empty')
    if [ -n "$iid" ] && forge_for_project "$SID" "$p" 2>/dev/null && forge_ready 2>/dev/null; then
      if mr=$(forge_mr_get "$iid" 2>/dev/null); then
        proj_set "$SID" "$p" '.mr = $m' --argjson m "$mr"
        say "  $p  !$iid  $(jq -r .state <<<"$mr")$( [ "$(jq -r .draft <<<"$mr")" = true ] && printf ' (draft)')"
      else warn "$p : !$iid ?"; fi
    fi
    wd=$(pj "$SID" "$p" '.workdir // empty'); b=$(pj "$SID" "$p" '.branch // empty')
    if [ -n "$wd" ] && [ -d "$wd" ] && [ -n "$b" ]; then
      _git -C "$wd" fetch --quiet origin 2>/dev/null || true
      if _git -C "$wd" rev-parse --verify --quiet "origin/$b" >/dev/null; then
        proj_set "$SID" "$p" '.pushed = $h' --arg h "$(_git -C "$wd" rev-parse "origin/$b")"
        say "  $p  origin/$b ✔"
      else
        proj_set "$SID" "$p" '.pushed = null | .steps |= map(if .id == "push" and .status == "done" then .status = "todo" else . end)'
        say "  $p  origin/$b —"
      fi
    fi
    proj_refresh_status "$SID" "$p"
  done
  session_aggregate "$SID"
  ok "$(t msg.reconciled "$SID")"
}

# Ouvre l'éditeur sur le terminal (lecture et écriture sur le même tty, voulu).
# shellcheck disable=SC2094
_edit_file() { editor_run "$1" < "$UI_TTY" > "$UI_TTY"; }
