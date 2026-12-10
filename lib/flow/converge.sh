# shellcheck shell=bash
# Convergence : review (lecture seule) → correction → commit → push → review… jusqu'au seuil,
# au plafond de passes, ou à une note en baisse (on garde le meilleur, à toi).

# score_of FICHIER — la DERNIÈRE ligne stricte « Note globale : X/10 » / « Overall score: X/10 ».
score_of() {
  grep -E '^[[:space:]*_]*(Note globale|Overall score)[[:space:]]*:[[:space:]]*[0-9]+([.,][0-9])?[[:space:]]*/[[:space:]]*10[[:space:]*_]*$' "$1" 2>/dev/null \
    | tail -n1 | sed -E 's/.*:[[:space:]]*([0-9]+)([.,]([0-9]))?.*/\1.\3/; s/\.0?$//' \
    | awk '{ if ($1 + 0 <= 10) print $1 }'
}

score_ge() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 >= b + 0) }'; }
score_lt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 < b + 0) }'; }

sparkline() {
  local s out='' bars=(▁ ▂ ▃ ▄ ▅ ▆ ▇ █) i
  for s in "$@"; do i=$(awk -v s="$s" 'BEGIN { i = int(s * 8 / 10.01); if (i > 7) i = 7; print i }'); out+=${bars[i]}; done
  printf '%s' "$out"
}

# Review d'un projet : passe en lecture seule, nouvelle session d'agent (regard indépendant).
# Fixe REVIEW_SCORE et REVIEW_FILE. Code : 0 · 1 erreur · 3 pas de note.
_review_pass() {
  local sid=$1 p=$2 diff nonce rc=0 save_agent=$AGENT save_model=${AGENT_MODEL:-}
  diff=$(git_diff "$WORKDIR" "$BASE_REF" | head -c "${REVIEW_MAX_DIFF:-120000}")
  nonce=$(nonce_for "$sid")
  [ -z "${CONVERGE_AGENT:-}" ] || AGENT=$CONVERGE_AGENT
  [ -z "${CONVERGE_MODEL:-}" ] || AGENT_MODEL=$CONVERGE_MODEL
  # MR relue hors session : titre et description de son auteur, encadrés par le nonce (qu'ils ne peuvent
  # pas contenir), comme le diff. En dernier : leur texte n'est pas relu par les substitutions suivantes.
  local mr='' mt md
  mt=$(session_get "$sid" '.mr_title // ""'); md=$(session_get "$sid" '.mr_description // ""')
  if [ -n "$mt$md" ]; then
    mr=$(printf '%s\n<<<DATA %s\n%s\n\n%s\nDATA %s>>>' "$(t prompt.mr_about)" "$nonce" "${mt//$nonce/}" "${md//$nonce/}" "$nonce")
  fi
  PASS_PROMPT=$(QUESTIONS_ON=0 prompt_build review task "$TASK" project "$p" branch "$BRANCH" base "$BASE_REF" diff "$diff" mr "$mr")
  pass_agent "$sid" "$p" review read "$WORKDIR" 0 || rc=$?
  AGENT=$save_agent; AGENT_MODEL=$save_model
  rm -f "$PASS_PROMPT"
  case $rc in 0) ;; 4) STEP_ERR=$(t err.budget "${AGENT_DAILY_BUDGET_USD:-}"); return 1 ;; *) STEP_ERR=$(pass_error); return 1 ;; esac
  REVIEW_FILE=$PASS_DIR/answer.md
  REVIEW_SCORE=$(score_of "$REVIEW_FILE")
  [ -n "$REVIEW_SCORE" ] || { STEP_ERR=$(t err.no_score); return 3; }
  printf '%s' "$REVIEW_SCORE" > "$PASS_DIR/score"
  events_add "$sid" score "$(t ev.score "$REVIEW_SCORE")" "$(annex_add "$sid" < "$REVIEW_FILE")"
}

step_converge() {
  local sid=$1 p=$2 target max n scores best rc idle=0 lim=${AGENT_BREAKER:-2}
  work_prepare "$sid" "$p" || return 1
  [ "$(pj "$sid" "$p" '.unchanged // false')" != true ] || { STEP_NOTE=$(t note.unchanged); return 2; }
  target=$(opt "$sid" .target); target=${target:-${CONVERGE_TARGET:-8}}
  max=$(opt "$sid" .max_passes); max=${max:-${CONVERGE_MAX_PASSES:-3}}
  # Reprise : passes déjà faites gardées ; une question répondue reprend par la correction.
  n=$(pj "$sid" "$p" '.converge.pass // 0')
  if [ "$(pj "$sid" "$p" '.converge.pending_fix // false')" = true ] && [ -n "$(pj "$sid" "$p" '.converge.last_review // empty')" ]; then
    REVIEW_FILE=$(sdir "$sid")/$(pj "$sid" "$p" .converge.last_review)
  else
    REVIEW_FILE=
  fi
  while :; do
    if [ -z "$REVIEW_FILE" ]; then
      pstep "$sid" "$p" converge running "$(t note.review "$n" "$max")"
      rc=0; _review_pass "$sid" "$p" || rc=$?
      [ "$rc" = 0 ] || return 1
      proj_set "$sid" "$p" '.scores = ((.scores // []) + [$s]) | .converge = ((.converge // {}) + {last_review: $f, pending_fix: false, pass: $n, target: $t, max: $m})' \
        --argjson s "$REVIEW_SCORE" --arg f "${REVIEW_FILE#"$(sdir "$sid")"/}" --argjson n "$n" --argjson t "$target" --argjson m "$max"
      _post_review "$sid" "$p" "$REVIEW_FILE"
      mapfile -t scores < <(pj "$sid" "$p" '.scores[]')
      if score_ge "$REVIEW_SCORE" "$target"; then
        STEP_NOTE="$REVIEW_SCORE/10 $(sparkline "${scores[@]}") · $(t note.converged)"
        proj_set "$sid" "$p" '.converge.end = "target"'
        events_add "$sid" "done" "$(t ev.converged "$REVIEW_SCORE" "$target")"
        _mr_ready_if_draft "$sid" "$p"
        return 0
      fi
      if [ "${#scores[@]}" -ge 2 ] && score_lt "$REVIEW_SCORE" "${scores[-2]}"; then
        best=$(printf '%s\n' "${scores[@]}" | sort -g | tail -n1)
        STEP_NOTE="$REVIEW_SCORE/10 $(sparkline "${scores[@]}") · $(t note.score_drop "$best")"
        proj_set "$sid" "$p" '.converge.end = "drop" | .attention_kind = "blocked"'
        events_add "$sid" error "$(t ev.score_drop "${scores[-2]}" "$REVIEW_SCORE")"
        return 10
      fi
      if [ "$n" -ge "$max" ]; then
        STEP_NOTE="$REVIEW_SCORE/10 $(sparkline "${scores[@]}") · $(t note.max_passes "$max")"
        proj_set "$sid" "$p" '.converge.end = "max" | .attention_kind = "blocked"'
        events_add "$sid" error "$(t ev.max_passes "$max" "$REVIEW_SCORE" "$target")"
        return 10
      fi
    fi
    # Correction n : session de codage reprise.
    n=$((n + 1))
    proj_set "$sid" "$p" '.converge.pass = $n | .converge.pending_fix = true' --argjson n "$n"
    pstep "$sid" "$p" converge running "$(t note.fix "$n" "$max")"
    local pre review
    pre=$(git_head "$WORKDIR")
    review=$(cat "$REVIEW_FILE")
    rc=0; _work_pass "$sid" "$p" fix fix write review "$review" || rc=$?
    [ "$rc" = 0 ] || return "$rc"
    proj_set "$sid" "$p" '.converge.pending_fix = false'
    _save_feedback "$sid" "$p"
    rc=0; git_commit_all "$WORKDIR" "$(commit_message "$sid") (review $n)" "$pre" 2>>"$(sdir "$sid")/git.log" || rc=$?
    if [ "$rc" = 0 ]; then
      events_add "$sid" commit "$(t ev.commit "$(git_head "$WORKDIR" | cut -c1-7)" "review $n")"
      git_push "$WORKDIR" "$BRANCH" 2>>"$(sdir "$sid")/git.log" || { STEP_ERR=$(t err.push "$(tail -n1 "$(sdir "$sid")/git.log")"); return 1; }
      proj_set "$sid" "$p" '.pushed = $h | .commit = $h' --arg h "$(git_head "$WORKDIR")"
      idle=0
      events_add "$sid" push "$(t ev.push "$BRANCH")"
      state_set "$sid" '.chain |= (if . then with_entries(.value.branch = {status: "todo", tries: 0}) else . end)'
    elif [ "$rc" != 3 ]; then
      STEP_ERR=$(t err.commit_failed "$(tail -n1 "$(sdir "$sid")/git.log")"); return 1
    else
      # Correction sans changement : relire le même code ne mène nulle part. Disjoncteur au bout de N.
      idle=$((idle + 1))
      events_add "$sid" info "$(t ev.fix_nochange "$n")"
      if [[ $lim =~ ^[1-9][0-9]*$ ]] && [ "$idle" -ge "$lim" ]; then
        STEP_NOTE="$(t note.breaker_idle "$idle")"
        proj_set "$sid" "$p" '.converge.end = "breaker" | .attention_kind = "blocked"'
        events_add "$sid" error "$(t ev.breaker_idle "$idle")"
        return 10
      fi
    fi
    REVIEW_FILE=
  done
}

_post_review() {
  local sid=$1 p=$2 f=$3 iid
  [ "$(opt "$sid" .post_review)" = true ] || return 0
  iid=$(pj "$sid" "$p" '.mr.iid // empty'); [ -n "$iid" ] || return 0
  forge_for_project "$sid" "$p" >/dev/null 2>&1 || return 0
  forge_mr_comment "$iid" "$(cat "$f")" 2>/dev/null || events_add "$sid" error "$(t err.post_review)"
}

_mr_ready_if_draft() {
  local sid=$1 p=$2 iid mr
  [ "$(pj "$sid" "$p" '.mr.draft // false')" = true ] || return 0
  [ "$(opt "$sid" .ready_on_converge)" = true ] || return 0
  iid=$(pj "$sid" "$p" .mr.iid)
  forge_for_project "$sid" "$p" >/dev/null 2>&1 || return 0
  mr=$(forge_mr_ready "$iid" 2>/dev/null) && proj_set "$sid" "$p" '.mr = $m' --argjson m "$mr"
}

# Review ponctuelle (`devq review`) : une note, sans boucle.
work_review_once() {
  local sid=$1 p=$2 rc=0
  work_prepare "$sid" "$p" || { events_add "$sid" error "$STEP_ERR"; return 1; }
  [ -n "$BASE_REF" ] || { events_add "$sid" error "$(t err.no_branch_review)"; return 1; }
  _review_pass "$sid" "$p" || rc=$?
  if [ "$rc" != 0 ]; then events_add "$sid" error "$STEP_ERR"; proj_set "$sid" "$p" '.error = $e' --arg e "$STEP_ERR"; return 1; fi
  proj_set "$sid" "$p" '.scores = ((.scores // []) + [$s]) | .last_review = $f' --argjson s "$REVIEW_SCORE" --arg f "${REVIEW_FILE#"$(sdir "$sid")"/}"
  _post_review "$sid" "$p" "$REVIEW_FILE"
}
