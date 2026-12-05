# shellcheck shell=bash
# diff, todo, hide/unhide, prompt-segment, recur/schedule, gc, completion, verifier, export, to-code, dup, edit.

# Frise d'un projet : réutilise les fonctions de frise sur {steps}.
_proj_state() { jq -c --arg p "$2" '.projects[$p] | {steps, status}' "$(sdir "$1")/state.json"; }

# Bloc « projets » de `show` pour les sessions de codage.
show_projects() {
  local sid=$1 p st mr br base stats line scores
  for p in $(projects_of "$sid"); do
    st=$(pj "$sid" "$p" .status)
    br=$(pj "$sid" "$p" '.branch // empty'); [ -n "$br" ] || br=$(proj_def "$sid" "$p" '.branch // ""')
    base=$(pj "$sid" "$p" '.base // empty'); [ -n "$base" ] || base=$(proj_def "$sid" "$p" '.base // ""')
    mr=$(pj "$sid" "$p" '.mr.url // empty')
    stats=$(pj "$sid" "$p" 'if .stats then "+\(.stats.add) −\(.stats.del) · \(.stats.tests) test(s)" else "" end')
    line=" $C_B$p$C_OFF  ${br:+$br}${base:+ ← $base}"
    [ -z "$mr" ] || line+="   ${C_DIM}MR !$(pj "$sid" "$p" '(.mr.iid | tostring) + (if .mr.draft then " (draft)" else "" end)') $mr$C_OFF"
    [ -z "$stats" ] || line+="   $C_DIM$stats$C_OFF"
    printf '%s\n' "$line"
    printf '   %s\n' "$(frise_line "$(_proj_state "$sid" "$p")")"
    scores=$(pj "$sid" "$p" '(.scores // []) | map(tostring) | join(" ")')
    if [ -n "$scores" ]; then
      local -a sc; read -r -a sc <<<"$scores"
      printf '   %s%s : %s  %s%s\n' "$C_DIM" "$(t ui.scores)" "$scores" "$(sparkline "${sc[@]}")" "$C_OFF"
    fi
    frise_details "$(_proj_state "$sid" "$p")" | sed 's/^/  /'
    case $st in
      asked) printf '   %s%s %s%s\n' "$C_WARN" "$S_YOU" "$(t hint.answer "$sid")" "$C_OFF" ;;
      plan_ready) printf '   %s%s %s%s\n' "$C_WARN" "$S_YOU" "$(t hint.plan "$sid" "$sid")" "$C_OFF" ;;
      error) printf '   %s%s %s%s\n' "$C_ERR" "$(pj "$sid" "$p" '.error // ""')" "· devq continue $sid" "$C_OFF" ;;
    esac
    printf '\n'
  done
  if [ "$(state_get "$sid" '(.chain // {}) | length')" != 0 ]; then show_chain "$sid"; fi
}

# Grille de validation (§ 9.4).
show_chain() {
  local sid=$1 v
  printf '   %s%s%s   %s   %s   %s\n' "$C_B" "$(pad "$(t ui.validation)" 28)" "$C_OFF" "$(pad base 10)" "$(pad "$(t side.branch)" 10)" "diag."
  for v in $(opt "$sid" '.chain[]?'); do
    printf '     %s %s %s %s\n' "$(pad "$v" 28)" "$(pad "$(_cell "$sid" "$v" base)" 10)" "$(pad "$(_cell "$sid" "$v" branch)" 10)" \
      "$(jq -r --arg v "$v" '.chain[$v] // {} | (.diag.cause // "—") + (if .skipped then " · " + .skipped else "" end) + (if .blocked then " · ◆ " + .blocked else "" end)' "$(sdir "$sid")/state.json")"
  done
  printf '\n'
}
_cell() {
  jq -r --arg v "$2" --arg s "$3" '.chain[$v][$s] // {} | (.status // "todo") as $st
    | if $st == "green" then "✔" elif $st == "red" then "✗ ×\(.tries)" elif $st == "running" then "⟳" elif $st == "error" then "!" else "○" end' \
    "$(sdir "$1")/state.json"
}

cmd_diff() {
  local p wd base fb stats
  _parse_sp "$@"
  _need_work "$SID"
  p=${PROJ:-$(projects_of "$SID" | head -n1)}
  wd=$(pj "$SID" "$p" '.workdir // empty'); base=$(pj "$SID" "$p" '.base_ref // empty')
  [ -n "$wd" ] && [ -d "$wd" ] || die "$(t err.no_workdir "$SID")"
  {
    fb=$(sdir "$SID")/feedback/$p.md
    if [ -s "$fb" ]; then printf '── %s ──\n' "$(t ui.feedback)"; cat "$fb"; printf '\n'; fi
    if [ -n "$base" ]; then
      stats=$(git_stats "$wd" "$base")
      printf '── %s ──\n' "$(t ui.diff_stats "$(jq .files <<<"$stats")" "$(jq .add <<<"$stats")" "$(jq .del <<<"$stats")" "$(jq .tests <<<"$stats")" "$(jq .deps <<<"$stats")")"
      _git -C "$wd" -c color.ui="$( [ -n "$C_OFF" ] && echo always || echo never)" diff "$base...HEAD"
    else
      _git -C "$wd" -c color.ui="$( [ -n "$C_OFF" ] && echo always || echo never)" diff
    fi
  } | if is_tty && [ -z "${DEVQ_NO_PAGER:-}" ] && command -v delta >/dev/null 2>&1; then delta; else page; fi
}

# Tout ce qui est « À toi », avec la commande à taper.
cmd_todo() {
  local id st p n=0 json=0
  [ "${1:-}" != --json ] || json=1
  local files=("$DATA"/sessions/*/state.json)
  if [ "$json" = 1 ]; then
    [ -e "${files[0]}" ] || { echo '[]'; return 0; }
    jq -s '[.[] | select(.attention and (.hidden | not)) | {id, status, error}]' "${files[@]}"; return 0
  fi
  [ -e "${files[0]}" ] || { info "$(t msg.nothing_todo)"; return 0; }
  while IFS=$'\t' read -r id st; do
    n=$((n + 1))
    printf '%s %s  %s  %s\n' "$(status_sym "$st")" "$id" "$(pad "$(_session_title "$id")" 36)" "$(status_color "$st")$(t "status.$st")$C_OFF"
    if _is_work "$id"; then
      while IFS=$'\t' read -r p st; do
        case $st in
          asked) say "      $p → devq answer $id $p" ;;
          plan_ready) say "      $p → devq plan $id $p" ;;
          blocked) say "      $p → devq show $id · devq verify $id · devq continue $id $p" ;;
          error) say "      $p → devq logs $id · devq continue $id $p" ;;
        esac
      done < <(jq -r '.projects | to_entries[] | [.key, .value.status] | @tsv' "$(sdir "$id")/state.json")
    else
      say "      → devq logs $id · devq run $id"
    fi
  done < <(jq -rs '.[] | select(.attention and (.hidden | not)) | [.id, .status] | @tsv' "${files[@]}")
  [ "$n" -gt 0 ] || info "$(t msg.nothing_todo)"
}

cmd_hide() { local sid; sid=$(sid_resolve "${1:-}"); state_set "$sid" '.hidden = true'; ok "$(t msg.hidden "$sid")"; }
cmd_unhide() { local sid; sid=$(sid_resolve "${1:-}"); state_set "$sid" '.hidden = false'; ok "$(t msg.unhidden "$sid")"; }

# « ⚑2 ⟳3 » pour l'invite du shell : un seul passage sur les fichiers d'état, pas de jq.
cmd_prompt_segment() {
  local f you=0 run=0 out=''
  for f in "$DATA"/sessions/*/state.json; do
    [ -e "$f" ] || continue
    grep -q '"hidden": true' "$f" && continue
    if grep -q '"attention": true' "$f"; then you=$((you + 1)); fi
    if grep -qE '"status": "(running|queued)"' "$f"; then run=$((run + 1)); fi
  done
  [ "$you" = 0 ] || out+="⚑$you"
  [ "$run" = 0 ] || out+="${out:+ }⟳$run"
  printf '%s' "$out"
}

# --- récurrences / programmations ------------------------------------------------------------------

cmd_recur() {
  local sub=${1:-ls} rid f
  [ $# -eq 0 ] || shift
  case $sub in
    ls|list)
      local any=0
      for f in "$DATA"/schedules/R-*.json; do
        [ -e "$f" ] || continue; any=1
        jq -r '[.id, (if .paused_by == "breaker" then "⚡" elif .paused then "⏸" else "⏱" end), .every, .at, ((.def.label // "") as $l | if $l != "" then $l else .def.prompt end | gsub("\\s+"; " ") | .[0:40]), (.runs | length | tostring)] | @tsv | gsub("\t"; "\u001f")' "$f" \
          | while IFS=$'\037' read -r rid sym ev at lab runs; do
              printf '%s %s  %s  %s  %s  %s%s · %s %s%s\n' "$sym" "$rid" "$(pad "$ev $at" 22)" "$(pad "$lab" 40)" \
                "$(fmt_epoch "$(recur_get "$rid" .next)")" "$C_DIM" "$(t ui.runs)" "$runs" "" "$C_OFF"
            done
      done
      for f in "$DATA"/sessions/*/state.json; do
        [ -e "$f" ] || continue
        grep -q '"status": "scheduled"' "$f" || continue; any=1
        printf '⏱ %s  %s  %s\n' "$(jq -r .id "$f")" "$(pad "$(fmt_epoch "$(jq -r .scheduled "$f")")" 22)" "$(_session_title "$(jq -r .id "$f")" | cut -c1-40)"
      done
      [ "$any" = 1 ] || info "$(t msg.no_schedules)" ;;
    now|run) rid=$(_rid "${1:-}"); f=$(recur_fire "$rid" manual); ok "$(t msg.launched "$f")" ;;
    pause) rid=$(_rid "${1:-}"); recur_set "$rid" '.paused = true'; ok "$(t msg.paused "$rid")" ;;
    resume)
      rid=$(_rid "${1:-}")
      recur_set "$rid" '.paused = false | .fails = 0 | del(.paused_by) | .next = $n' --argjson n "$(recur_next "$(recur_get "$rid" .every)" "$(recur_get "$rid" .at)" "$(now_epoch)")"
      ok "$(t msg.resumed "$rid" "$(fmt_epoch "$(recur_get "$rid" .next)")")" ;;
    rm)
      if [[ ${1:-} == R-* ]]; then rid=$(_rid "$1"); rm -f "$(rfile "$rid")"; ok "$(t msg.removed "$rid")"
      else
        local sid; sid=$(sid_resolve "${1:-}")
        [ "$(state_get "$sid" .status)" = scheduled ] || die "$(t err.not_scheduled "$sid")"
        state_set "$sid" '.status = "created" | .scheduled = null'; ok "$(t msg.unscheduled "$sid")"
      fi ;;
    show) rid=$(_rid "${1:-}"); jq . "$(rfile "$rid")"; recur_preview "$rid" ;;
    *) die "$(t err.bad_option "$sub")" ;;
  esac
}
_rid() {
  local r=${1:-}; [ -n "$r" ] || die "$(t err.need_recur)"
  r=${r#[Rr]}; r=${r#-}; [[ $r =~ ^[0-9]+$ ]] || die "$(t err.need_recur)"
  printf -v r 'R-%04d' "$((10#$r))"
  [ -f "$(rfile "$r")" ] || die "$(t err.no_recur "$r")"
  printf '%s' "$r"
}

# --- rangement -------------------------------------------------------------------------------------

# gc : sessions terminées depuis plus de DEVQ_RETENTION_DAYS → archive/AAAA-MM/S-xxxx.tar.gz, worktrees retirés.
cmd_gc() {
  local dry=0 days=${DEVQ_RETENTION_DAYS:-30} f sid end lim n=0 month p
  [ "${1:-}" != --dry-run ] || dry=1
  lim=$(( $(now_epoch) - days * 86400 ))
  for f in "$DATA"/sessions/*/state.json; do
    [ -e "$f" ] || continue
    sid=$(jq -r .id "$f")
    status_is_final "$(jq -r .status "$f")" || continue
    case $(jq -r .status "$f") in asked|plan_ready|blocked|scheduled) continue ;; esac
    end=$(jq -r '.ended // .created' "$f"); [ "$(iso_epoch "$end")" -lt "$lim" ] || continue
    n=$((n + 1))
    if [ "$dry" = 1 ]; then say "  $sid"; continue; fi
    if _is_work "$sid"; then for p in $(projects_of "$sid"); do [ "$(proj_def "$sid" "$p" .kind)" != repo ] || wt_remove "$sid" "$p"; done; fi
    rm -rf "$DATA/work/$sid"
    month=$(printf '%s' "$end" | cut -c1-7)
    mkdir -p "$DATA/archive/$month"
    tar -czf "$DATA/archive/$month/$sid.tar.gz" -C "$DATA/sessions" "$sid" && rm -rf "$(sdir "$sid")"
  done
  ok "$(t msg.gc "$n" "$days")"
}

# --- vérificateurs ---------------------------------------------------------------------------------

cmd_verifier() {
  local sub=${1:-ls} name f
  [ $# -eq 0 ] || shift
  case $sub in
    ls) local any=0
        if [ "${1:-}" = --names ]; then verifiers_list; return 0; fi
        for name in $(verifiers_list); do
          any=1; printf '%s  %s  %s%s%s\n' "$(pad "$name" 24)" "$(pad "$(verifier_get "$name" covers 2>/dev/null || echo '*')" 30)" "$C_DIM" "$(verifier_get "$name" command)" "$C_OFF"
        done
        [ "$any" = 1 ] || info "$(t msg.no_verifiers)" ;;
    add)
      name=${1:-}; shift || true
      local cmd='' covers='' mode=clone dir='' tmo='' tr='' skill=''
      while [ $# -gt 0 ]; do
        case $1 in
          --command) cmd=${2?}; shift ;; --covers) covers=${2?}; shift ;; --mode) mode=${2?}; shift ;;
          --dir) dir=${2?}; shift ;; --timeout) tmo=${2?}; shift ;; --tests-repo) tr=${2?}; shift ;; --diag-skill) skill=${2?}; shift ;;
          *) die "$(t err.bad_option "$1")" ;;
        esac; shift
      done
      if [ -z "$name" ] || [ -z "$cmd" ]; then
        is_tty || die "$(t err.verifier_usage)"
        [ -n "$name" ] || name=$(ui_input "$(t wiz.verifier_name)") || return 1
        [ -n "$cmd" ] || cmd=$(ui_input "$(t wiz.verifier_cmd)") || return 1
        [ -n "$covers" ] || covers=$(ui_input "$(t wiz.verifier_covers)") || return 1
      fi
      [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || die "$(t err.bad_repo_name "$name")"
      [[ $mode == clone || $mode == inplace ]] || die "$(t err.bad_value --mode "$mode")"
      mkdir -p "$(verifiers_dir)"; f=$(verifiers_dir)/$name.conf
      [ ! -e "$f" ] || die "$(t err.verifier_exists "$name")"
      { printf 'name     = %s\ncommand  = %s\nmode     = %s\n' "$name" "$cmd" "$mode"
        [ -z "$covers" ] || printf 'covers   = %s\n' "$covers"; [ -z "$dir" ] || printf 'dir      = %s\n' "$dir"
        [ -z "$tmo" ] || printf 'timeout  = %s\n' "$tmo"; [ -z "$tr" ] || printf 'tests_repo = %s\n' "$tr"
        [ -z "$skill" ] || printf 'diag_skill = %s\n' "$skill"; } > "$f"
      ok "$(t msg.verifier_added "$name")" ;;
    rm) name=${1:?}; verifier_exists "$name" || die "$(t err.unknown_verifier "$name")"; rm -f "$(verifiers_dir)/$name.conf"; ok "$(t msg.removed "$name")" ;;
    test)
      name=${1:?}; verifier_exists "$name" || die "$(t err.unknown_verifier "$name")"
      local d; d=$(verifier_get "$name" dir 2>/dev/null || true); d=${d/#\~\//$HOME/}
      [ -n "$d" ] || { local c; c=$(verifier_get "$name" covers 2>/dev/null | cut -d, -f1); [ -z "$c" ] || d=$(clone_sync "$c"); }
      [ -n "$d" ] && [ -d "$d" ] || die "$(t err.no_dir "${d:-?}")"
      info "$(t msg.verifier_test "$name" "$d")"
      env_scrub
      if ( cd "$d" && "${ENV_SCRUB[@]}" DEVQ_SIDE=test bash -c "$(verifier_get "$name" command)" ); then ok "$name ✔"; else err "$name ✗"; return 2; fi ;;
    *) die "$(t err.bad_option "$sub")" ;;
  esac
}

# --- reproduire / dériver --------------------------------------------------------------------------

# export : script bash autonome qui rejoue la session sans devq (clone, branche, agent, commit, push).
cmd_export() {
  local sid p url branch base prompt
  sid=$(sid_resolve "${1:-}")
  prompt=$(session_get "$sid" .prompt)
  printf '#!/usr/bin/env bash\n# %s — %s\n# %s\nset -euo pipefail\n' "$sid" "$(_session_title "$sid" | head -c 80)" "$(t export.head)"
  printf 'AGENT_BIN=${AGENT_BIN:-claude}\nWORK=${WORK:-$PWD/%s}\nmkdir -p "$WORK"\n' "$sid"
  printf 'PROMPT=%q\n' "$prompt"
  for p in $(session_get "$sid" '.projects[].name'); do
    case $(proj_def "$sid" "$p" .kind) in
      repo)
        url=$(repo_field "$p" url 2>/dev/null || echo "<url de $p>")
        branch=$(proj_def "$sid" "$p" '.branch // ""'); [ -n "$branch" ] || branch=$(state_get "$sid" ".projects[\"$p\"].branch // \"ai/$sid\"" 2>/dev/null || echo "ai/$sid")
        base=$(proj_def "$sid" "$p" '.base // ""')
        printf '\n# --- %s\n' "$p"
        printf 'git clone --quiet %q "$WORK/%s"\ncd "$WORK/%s"\n' "$url" "$p" "$p"
        if [ -n "$base" ]; then printf 'git checkout --quiet %q\n' "$base"; fi
        printf 'git checkout --quiet -B %q\n' "$branch"
        case $(session_get "$sid" .flavor) in
          code)
            printf '"$AGENT_BIN" -p "$PROMPT" --permission-mode acceptEdits\n'
            printf 'git add -A && git commit --quiet -m %q\n' "$(commit_message "$sid" 2>/dev/null || _session_title "$sid")"
            [ "$(opt "$sid" .push)" != true ] || printf 'git push --quiet -u origin %q\n' "$branch" ;;
          *) printf '"$AGENT_BIN" -p "$PROMPT" --permission-mode default --allowedTools Read,Glob,Grep\n' ;;
        esac ;;
      dir) printf '\n# --- %s (dossier local)\ncd %q\n"$AGENT_BIN" -p "$PROMPT"\n' "$p" "$(proj_def "$sid" "$p" .path)" ;;
    esac
  done
  [ "$(session_get "$sid" '.projects | length')" != 0 ] || printf '"$AGENT_BIN" -p "$PROMPT"\n'
}

# to-code : une exploration / question devient une session de codage, dans la même session d'agent.
cmd_to_code() {
  local sid def nsid
  sid=$(sid_resolve "${1:-}")
  shift || true
  case $(session_get "$sid" .flavor) in explore|ask) ;; *) die "$(t err.to_code_flavor "$sid")" ;; esac
  def=$(jq -c --arg s "$(state_get "$sid" '.agent_session // ""')" --arg from "$sid" '
      {flavor: "code", prompt: .prompt, label: .label, agent: .agent, model: .model, env: (.env // {}),
       projects: [.projects[] | select(.kind == "repo") | {name, kind, branch: "", base: ""}],
       options: {questions: true, push: true, mr: true}, context_repos: [], from: $from}
      + (if $s != "" then {resume_agent_session: $s} else {} end)' "$(sdir "$sid")/session.json")
  [ "$(jq '.projects | length' <<<"$def")" != 0 ] || die "$(t err.need_repo)"
  def=$(jq -c --argjson o "$(_opts_from_env)" '.options = $o' <<<"$def")
  nsid=$(session_create "$def")
  printf '%s\n' "$nsid" > "$DATA/last"
  if [ "${1:-}" = --save ]; then ok "$(t msg.saved "$nsid")"; else session_launch "$nsid"; ok "$(t msg.launched "$nsid")"; fi
}

_opts_from_env() {
  jq -nc --argjson push "$(_flag01 "${DEFAULT_PUSH:-1}")" --argjson mr "$(_flag01 "${DEFAULT_CREATE_MR:-1}")" \
    --argjson q "$(_flag01 "${DEFAULT_ALLOW_QUESTIONS:-1}")" --argjson plan "$(_flag01 "${DEFAULT_PLAN_FIRST:-0}")" \
    --argjson conv "$(_flag01 "${DEFAULT_CONVERGE:-0}")" \
    '{push: $push, mr: $mr, questions: $q, plan_first: $plan, converge: $conv, chain: []}'
}

# dup : copie de la définition, enregistrée sans être lancée.
cmd_dup() {
  local sid nsid
  sid=$(sid_resolve "${1:-}")
  nsid=$(session_create "$(jq -c 'del(.id, .created, .schedule, .recurrence) | .projects |= map(if .kind == "repo" then .branch = "" else . end)' "$(sdir "$sid")/session.json")")
  printf '%s\n' "$nsid" > "$DATA/last"
  ok "$(t msg.dup "$sid" "$nsid")"
}

# edit : demande, libellé, options ; projets figés tant qu'un job tourne.
cmd_edit() {
  local sid prompt='' label='' add='' rm='' tmp changed=0
  sid=$(sid_resolve "${1:-}"); shift || true
  while [ $# -gt 0 ]; do
    case $1 in
      -p|--prompt) prompt=${2?}; shift ;; -l|--label) label=${2?}; shift ;;
      --add-repo) add=${2?}; shift ;; --rm-project) rm=${2?}; shift ;;
      *) die "$(t err.bad_option "$1")" ;;
    esac; shift
  done
  if [ -z "$prompt$label$add$rm" ]; then
    is_tty || die "$(t err.edit_usage)"
    tmp=$(mktemp); session_get "$sid" .prompt > "$tmp"
    _edit_file "$tmp"; prompt=$(cat "$tmp"); rm -f "$tmp"
  fi
  if [ -n "$prompt" ]; then with_lock "s-$sid" json_update "$(sdir "$sid")/session.json" '.prompt = $p' --arg p "$prompt"; changed=1; fi
  if [ -n "$label" ]; then
    with_lock "s-$sid" json_update "$(sdir "$sid")/session.json" '.label = $l' --arg l "$label"
    state_set "$sid" '.label = $l' --arg l "$label"; changed=1
  fi
  if [ -n "$add$rm" ]; then
    _need_idle "$sid"
    if [ -n "$add" ]; then
      add=$(resolve_repo "$add")
      with_lock "s-$sid" json_update "$(sdir "$sid")/session.json" '.projects += [{name: $n, kind: "repo", branch: "", base: ""}]' --arg n "$add"
      if _is_work "$sid"; then
        state_set "$sid" '.projects[$n] = {status: "todo", kind: "repo", steps: $st, followups: [], scores: []}' --arg n "$add" \
          --argjson st "$(work_steps "$(session_get "$sid" '.options // {}')" "$(session_get "$sid" .flavor)" 1 | jq -R '{id: ., status: "todo"}' | jq -sc .)"
      fi
    fi
    if [ -n "$rm" ]; then
      with_lock "s-$sid" json_update "$(sdir "$sid")/session.json" '.projects |= map(select(.name != $n))' --arg n "$rm"
      ! _is_work "$sid" || state_set "$sid" 'del(.projects[$n])' --arg n "$rm"
    fi
    changed=1
  fi
  [ "$changed" = 0 ] || { events_add "$sid" info "$(t ev.edited)"; ok "$(t msg.edited "$sid")"; }
}

# --- complétion ------------------------------------------------------------------------------------

DEVQ_COMMANDS='new code explore local q ls show logs ps watch todo diff run continue rerun stop rm plan answer follow push mr converge verify review update-base reconcile attach export to-code dup edit hide unhide notify-jira day recur schedule repo verifier daemon init config doctor gc update completion prompt-segment review-mr hook share version help'

cmd_completion() {
  case ${1:-bash} in
    bash) cat <<EOF
_devq() {
  local cur=\${COMP_WORDS[COMP_CWORD]} prev=\${COMP_WORDS[COMP_CWORD-1]}
  if [ "\$COMP_CWORD" -eq 1 ]; then COMPREPLY=(\$(compgen -W "$DEVQ_COMMANDS" -- "\$cur")); return; fi
  case \$prev in
    -r|--repo|--context-repo) COMPREPLY=(\$(compgen -W "\$(devq repo ls --names 2>/dev/null)" -- "\$cur")); return ;;
    --verify) COMPREPLY=(\$(compgen -W "\$(devq verifier ls --names 2>/dev/null)" -- "\$cur")); return ;;
    -d|--dir|-f|--prompt-file|--attach) COMPREPLY=(\$(compgen -f -- "\$cur")); return ;;
  esac
  COMPREPLY=(\$(compgen -W "\$(devq ls --ids 2>/dev/null)" -- "\$cur"))
}
complete -F _devq devq
EOF
    ;;
    zsh) printf '#compdef devq\n_devq() { local -a c; c=(%s); if (( CURRENT == 2 )); then _describe command c; else compadd -- $(devq ls --ids 2>/dev/null); fi }\ncompdef _devq devq\n' "$DEVQ_COMMANDS" ;;
    fish) local c; for c in $DEVQ_COMMANDS; do printf 'complete -c devq -n __fish_use_subcommand -a %s\n' "$c"; done
          printf "complete -c devq -n 'not __fish_use_subcommand' -a '(devq ls --ids 2>/dev/null)'\n" ;;
    *) die "$(t err.bad_option "$1")" ;;
  esac
}
