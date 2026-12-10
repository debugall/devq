# shellcheck shell=bash
# Consulter : ls, show, logs, ps.

# Texte d'une session pour les listes : libellé, sinon début de la demande.
_session_title() { jq -r '(.label // "") as $l | if $l != "" then $l else (.prompt | gsub("\\s+"; " ")) end' "$(sdir "$1")/session.json"; }
_session_projects() {
  local n
  n=$(jq '.projects | length' "$(sdir "$1")/session.json")
  case $n in 0) printf '—' ;; 1) jq -r '.projects[0].name' "$(sdir "$1")/session.json" ;; *) t ui.projects_n "$n" ;; esac
}

cmd_ls() {
  local all=0 json=0 filter='' a limit=20 states n=0 cols wt hidden=0 ready=0
  while [ $# -gt 0 ]; do
    case $1 in
      --ids) ls "$DATA/sessions" 2>/dev/null; return 0 ;;
      --hidden) hidden=1 ;;
      --ready) ready=1 ;;
      --mine) ;;
      -a|--all) all=1 ;;
      --json) json=1 ;;
      -q) filter=${2?}; shift ;;
      -h|--help) cmd_help ls; return 0 ;;
      *) die "$(t err.bad_option "$1")" ;;
    esac
    shift
  done
  states=$(sessions_all | jq --argjson h "$hidden" --argjson r "$ready" \
    '[.[] | select(((.hidden // false) == ($h == 1))) | select($r == 0 or .status == "created")]')
  if [ "$json" = 1 ]; then printf '%s\n' "$states"; return 0; fi
  if [ "$(jq length <<<"$states")" = 0 ]; then info "$(t msg.no_sessions)"; return 0; fi
  cols=$(term_cols); wt=$((cols - 62)); [ "$wt" -ge 16 ] || wt=16
  printf '%s%s  %s  %s  %s  %s  %s%s\n' "$C_DIM" "$(pad ID 6)" "$(pad "$(t col.status)" 14)" "$(pad "$(t col.flavor)" 11)" \
    "$(pad "$(t col.title)" "$wt")" "$(pad "$(t col.projects)" 14)" "$(t col.when)" "$C_OFF"
  local id st flavor title
  while IFS=$'\t' read -r id st flavor; do
    title=$(_session_title "$id")
    if [ -n "$filter" ] && ! grep -qiF -- "$filter" <<<"$title $(_session_projects "$id")"; then continue; fi
    n=$((n + 1))
    [ "$all" = 1 ] || [ "$n" -le "$limit" ] || { info "$(t msg.more_sessions)"; break; }
    printf '%s  %s %s%s%s  %s  %s  %s  %s%s%s\n' "$(pad "$id" 6)" "$(status_sym "$st")" "$(status_color "$st")" "$(pad "$(t "status.$st")" 12)" "$C_OFF" \
      "$(pad "$(t "flavor.$flavor")" 11)" "$(pad "$title" "$wt")" "$(pad "$(_session_projects "$id")" 14)" \
      "$C_DIM" "$(fmt_when "$(state_get "$id" '.ended // .started // .created')")" "$C_OFF"
  done < <(jq -r '.[] | [.id, .status, .flavor] | @tsv' <<<"$states")
}

cmd_show() {
  # Une réponse longue ne doit pas défiler hors de l'écran : tout passe par le pager.
  if [ -z "${_DEVQ_PAGED:-}" ] && is_tty && [ -z "${DEVQ_NO_PAGER:-}" ]; then
    _DEVQ_PAGED=1 cmd_show "$@" | page; return "${PIPESTATUS[0]}"
  fi
  local sid answer=0 json=0 a state dir cols p
  for a in "$@"; do
    case $a in --answer) answer=1 ;; --json) json=1 ;; -h|--help) cmd_help show; return 0 ;; esac
  done
  sid=$(sid_resolve "${1:-}")
  dir=$(sdir "$sid")
  state=$(cat "$dir/state.json")
  if [ "$json" = 1 ]; then jq -s '.[0] + {definition: .[1]}' "$dir/state.json" "$dir/session.json"; return 0; fi
  if [ "$answer" = 1 ]; then
    a=$(jq -r '.answer // ""' <<<"$state")
    [ -n "$a" ] && [ -f "$dir/$a" ] || die "$(t err.no_answer "$sid")"
    cat "$dir/$a"; return 0
  fi
  cols=$(term_cols)
  printf '\n %s%s · %s%s   %s%s · %s · %s%s\n' "$C_B" "$sid" "$(_session_title "$sid" | cut -c1-60)" "$C_OFF" "$C_DIM" \
    "$(t "flavor.$(jq -r .flavor <<<"$state")")" "$(t ui.created) $(fmt_when "$(jq -r .created <<<"$state")")" \
    "$(_session_agent "$sid")" "$C_OFF"
  hr "$cols"
  printf ' %s%s%s  ' "$C_DIM" "$(t ui.prompt)" "$C_OFF"
  session_get "$sid" .prompt | fold -s -w $((cols - 12)) | head -n 4 | sed '2,$s/^/          /'
  while IFS=$'\t' read -r p; do printf ' %s%s%s  %s\n' "$C_DIM" "$(t col.projects)" "$C_OFF" "$p"; done \
    < <(session_get "$sid" '.projects[] | "\(.name)\(if .kind == "dir" then " (" + .path + ")" elif (.branch // "") != "" then " @ " + .branch else "" end)"')
  if _is_work "$sid"; then printf '\n'; show_projects "$sid"
  else printf '\n   %s\n\n' "$(frise_line "$state")"; frise_details "$state"; fi
  show_followups "$sid" "$cols"
  printf '\n   %s%s%s' "$(status_color "$(jq -r .status <<<"$state")")" "$(status_text "$state")" "$C_OFF"
  local tin tout tcache
  read -r tin tout tcache < <(jq -r '.tokens // {} | "\(.in // 0) \(.out // 0) \(.cache // 0)"' <<<"$state")
  if [ $((tin + tout)) -gt 0 ]; then
    printf '   %s%s' "$C_DIM" "$(t ui.tokens "$(fmt_tokens $((tin + tout)))" "$(fmt_tokens "$tin")" "$(fmt_tokens "$tout")")"
    [ "$tcache" = 0 ] || printf ' · %s' "$(t ui.tokens_cache "$(fmt_tokens "$tcache")")"
    printf '%s' "$C_OFF"
  fi
  printf '\n'
  a=$(jq -r '.answer // ""' <<<"$state")
  if [ -n "$a" ] && [ -f "$dir/$a" ]; then
    hr "$cols"
    head -n 25 "$dir/$a"
    [ "$(wc -l < "$dir/$a")" -le 25 ] || printf '%s… %s%s\n' "$C_DIM" "$(t msg.answer_more "$sid")" "$C_OFF"
  fi
  hr "$cols"
  printf ' %s%s%s\n' "$C_DIM" "$(t hint.show "$sid" "$sid" "$sid" "$sid")" "$C_OFF"
}

# devq logs ID [-f] [--full] — -f suit en direct jusqu'à la fin de la session.
cmd_logs() {
  local sid follow=0 full='' quiet=0 a file n=0 total st jid
  for a in "$@"; do
    case $a in -f|--follow) follow=1 ;; --full) full=--full ;; --quiet) quiet=1 ;; -h|--help) cmd_help logs; return 0 ;; esac
  done
  sid=$(sid_resolve "${1:-}")
  file=$(sdir "$sid")/events.jsonl
  if [ "$follow" = 0 ]; then events_format "$sid" "$full" < "$file"; return 0; fi
  [ "$quiet" = 1 ] || say "$C_DIM$(t msg.following "$sid")$C_OFF"
  local sig='' nsig
  while :; do
    total=$(wc -l < "$file")
    if [ "$total" -gt "$n" ]; then
      tail -n +$((n + 1)) "$file" | head -n $((total - n)) | events_format "$sid" "$full"
      n=$total
    fi
    # Le déroulé, au départ puis à chaque changement d'étape : on voit ce qui est fait, ce qui tourne, ce qui vient.
    nsig=$(jq -c '[(.steps // [])[].status, ((.projects // {})[] | (.steps // [])[].status)]' "$(sdir "$sid")/state.json" 2>/dev/null || true)
    if [ "$nsig" != "$sig" ]; then sig=$nsig; _logs_flow "$sid"; fi
    st=$(state_get "$sid" .status)
    # Le job peut finir après le statut (notification, suivis auto) : on attend qu'il ait rendu la main.
    jid=$(state_get "$sid" '.job // ""')
    if [ -n "$jid" ] && [ -f "$(jfile "$jid")" ]; then case $(job_get "$jid" .status) in running|queued) st=running ;; esac; fi
    case $st in running|queued) ;; *)
      # Dernières lignes écrites entre la lecture et le changement de statut.
      total=$(wc -l < "$file")
      [ "$total" -le "$n" ] || tail -n +$((n + 1)) "$file" | events_format "$sid" "$full"
      break ;;
    esac
    sleep 0.4
  done
}

# _logs_flow SID — une ligne de déroulé par projet (frise nommée et « étape k sur n »).
_logs_flow() {
  local sid=$1 p steps cols multi=0
  cols=$(term_cols)
  [ "$(session_flows "$sid" | wc -l)" -le 1 ] || multi=1
  while IFS=$'\037' read -r p steps; do
    [ "$(jq '.steps | length' <<<"$steps")" -gt 0 ] || continue
    if [ "$multi" = 1 ]; then
      printf '         %s%s%s %s\n' "$C_DIM" "$(pad "$p" 14)" "$C_OFF" "$(frise_fit "$steps" $((cols - 26)))"
    else
      printf '         %s\n' "$(frise_fit "$steps" $((cols - 10)))"
    fi
    printf '         %s%s%s\n' "$C_DIM" "$(frise_progress "$steps")" "$C_OFF"
  done < <(session_flows "$sid")
}

cmd_ps() {
  local json=0 jid st sid kind since last any=0 pass
  [ "${1:-}" != --json ] || json=1
  if [ "$json" = 1 ]; then
    local files=("$DATA"/jobs/J-*.json)
    [ -e "${files[0]}" ] || { echo '[]'; return 0; }
    jq -s '[.[] | select(.status == "running" or .status == "queued")]' "${files[@]}"; return 0
  fi
  for jid in $(jobs_running) $(queue_list); do
    any=1
    st=$(job_get "$jid" .status); sid=$(job_get "$jid" .session); kind=$(job_get "$jid" .kind)
    since=$(job_get "$jid" '.started // .created')
    pass=$(ls -d "$(sdir "$sid")"/passes/*/ 2>/dev/null | tail -n1 || true)
    last=''
    [ -z "$pass" ] || [ ! -f "$pass/last" ] || last=$(cut -f2 "$pass/last" | jq -r . 2>/dev/null || true)
    printf '%s %s  %s  %s  %s  %s%s%s\n' "$(status_sym "$st")" "$jid" "$sid" "$(pad "$(t "flavor.$kind")" 11)" \
      "$(pad "$(fmt_dur $(( $(now_epoch) - $(iso_epoch "$since") )))" 8)" "$C_DIM" "$(trunc "$last" 60)" "$C_OFF"
  done
  [ "$any" = 1 ] || info "$(t msg.nothing_running)"
}

# Agent d'une session : option --agent, sinon environnement figé à la création, sinon .env.
_session_agent() {
  local a
  a=$(session_get "$1" '(.agent // "") as $a | if $a != "" then $a else (.env.AGENT // "") end')
  printf '%s' "${a:-$AGENT}"
}

# show_followups SESSION LARGEUR — les suivis : en attente (enregistrés, ou envoyés à la fin du travail),
# puis l'historique des suivis et réponses envoyés (depuis les jobs : texte, projet, pièces jointes, issue).
show_followups() {
  local sid=$1 cols=$2 dir pend hist failed w when proj kind text att st sym files=()
  dir=$(sdir "$sid")
  pend=$(jq -r '[.projects // {} | to_entries[] | .key as $p | (.value.followups // [])[]
                 | [.created, $p, (if .auto then "auto" else "saved" end), (.text | split("\n") | map(select(. != ""))[0] // "")]]
                | sort_by(.[0])[] | @tsv | gsub("\t"; "\u001f")' "$dir/state.json")
  [ -d "$DATA/jobs" ] && files=("$DATA"/jobs/J-*.json)
  hist=''
  if [ -e "${files[0]:-}" ]; then
    hist=$(jq -rn --arg s "$sid" --arg ad "$dir/attachments/" '[inputs | select(.session == $s and ((.action // "") | IN("follow","answer")))]
      | sort_by(.created)[]
      | (.text // "") as $t
      | [.created, ((.projects // []) | join(" ") | if . == "" then "—" else . end), .action,
         ($t | split("\n") | map(select(. != ""))[0] // ""),
         ([$t | split("\n")[] | select(startswith("- " + $ad)) | ltrimstr("- " + $ad)] | join(", ")),
         (if .status == "done" then (if (.rc // 0) == 0 then "done" else "failed" end) else .status end),
         (if .origin == "auto" then "auto" else "" end)]
      | @tsv | gsub("\t"; "\u001f")' "${files[@]}")
  fi
  failed=$(jq -r '[.projects // {} | to_entries[] | select(.value.failed_follow) | .key] | join(", ")' "$dir/state.json")
  [ -n "$pend$hist$failed" ] || return 0
  w=$((cols - 44)); [ "$w" -ge 20 ] || w=20
  printf '\n %s%s%s\n' "$C_B" "$(t ui.followups)" "$C_OFF"
  if [ -n "$pend" ]; then
    printf '   %s%s%s\n' "$C_DIM" "$(t ui.followups_pending)" "$C_OFF"
    while IFS=$'\037' read -r when proj kind text; do
      printf '     %s %s  %s %s%s%s %s\n' "$S_TODO" "$(fmt_when "$when")" "$(pad "$proj" 12)" "$C_DIM" "$(pad "$(if [ "$kind" = auto ]; then t ui.followup_auto; else t ui.followup_saved; fi)" 20)" "$C_OFF" "$(trunc "$text" "$w")"
    done <<<"$pend"
    [[ $pend != *$'\037'saved$'\037'* ]] || printf '     %s%s%s\n' "$C_DIM" "$(t hint.send_saved "$sid")" "$C_OFF"
  fi
  if [ -n "$hist" ]; then
    printf '   %s%s%s\n' "$C_DIM" "$(t ui.followups_sent)" "$C_OFF"
    while IFS=$'\037' read -r when proj kind text att st auto; do
      case $st in done) sym="$C_OK$S_OK$C_OFF" ;; failed|stopped) sym="$C_ERR$S_ERR$C_OFF" ;; running) sym="$C_RUN$S_RUN$C_OFF" ;; *) sym=$S_TODO ;; esac
      printf '     %s %s  %s %s%s%s %s' "$sym" "$(fmt_when "$when")" "$(pad "$proj" 12)" "$C_DIM" "$(pad "$(t "action.$kind")${auto:+ · auto}" 20)" "$C_OFF" "$(trunc "$text" "$w")"
      [ -z "$att" ] || printf '  %s📎 %s%s' "$C_DIM" "$att" "$C_OFF"
      printf '\n'
    done <<<"$hist"
  fi
  [ -z "$failed" ] || printf '     %s%s %s%s\n' "$C_ERR" "$S_ERR" "$(t hint.follow_replay "$failed" "$sid")" "$C_OFF"
}
