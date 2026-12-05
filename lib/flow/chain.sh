# shellcheck shell=bash
# Chaîne de validation (saveur code) : vérificateurs sur la base puis sur la branche, 2 essais par côté,
# diagnostic par l'IA (2 tours), puis écriture des tests et validation.
#
# Vérificateur : devq.d/verifiers/<nom>.conf (clé = valeur) : name, covers, mode (clone|inplace), dir,
# command, timeout (20m, 90s…), tests_repo, diag_skill (dépôt:chemin).
# La commande tourne dans le dossier du premier dépôt couvert (ou `dir` en inplace) avec :
#   DEVQ_SIDE=base|branch  DEVQ_SESSION  DEVQ_REPOS="a b"  DEVQ_REPO_<NOM>=chemin (nom en MAJUSCULES, _)
# Code 0 = vert.
#
# state.chain[nom] = {base: {status, tries, log}, branch: {status, tries, log}, diag: {rounds, cause},
#                     blocked: raison|null, skipped: raison|null}

verifiers_dir() { printf '%s/devq.d/verifiers' "$WS"; }

# verifier_get NOM CLÉ
verifier_get() {
  local f
  f=$(verifiers_dir)/$1.conf
  [ -f "$f" ] || return 1
  awk -v k="$2" '
    /^[[:space:]]*[#;]/ || /^[[:space:]]*$/ { next }
    { key = $0; sub(/=.*/, "", key); gsub(/[[:space:]]/, "", key)
      if (key != k) next
      val = $0; sub(/^[^=]*=/, "", val); sub(/[[:space:]]+#.*$/, "", val); gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
      print val; found = 1; exit }
    END { exit !found }' "$f"
}

verifiers_list() { local f; for f in "$(verifiers_dir)"/*.conf; do [ -e "$f" ] || continue; basename "$f" .conf; done; }

verifier_exists() { [ -f "$(verifiers_dir)/$1.conf" ]; }

# dur_secs « 20m » | « 90s » | « 1h » | « 300 »
dur_secs() {
  case $1 in
    *h) printf '%s' $(( ${1%h} * 3600 )) ;; *m) printf '%s' $(( ${1%m} * 60 )) ;; *s) printf '%s' "${1%s}" ;;
    '') printf 1200 ;; *) printf '%s' "$1" ;;
  esac
}

# verifier_covered SESSION NOM — projets de la session couverts par le vérificateur.
verifier_covered() {
  local covers p
  covers=$(verifier_get "$2" covers 2>/dev/null || true)
  for p in $(projects_of "$1"); do
    if [ -z "$covers" ] || [[ ",${covers// /}," == *",$p,"* ]]; then printf '%s\n' "$p"; fi
  done
}

# verifier_run SESSION NOM CÔTÉ — exécute la commande ; journal dans verify/NOM/CÔTÉ-n.log ; code de la commande.
verifier_run() {
  local sid=$1 name=$2 side=$3 cmd mode dir cwd='' p path tmo log n pid left rc
  local -a envs=(DEVQ_SIDE="$side" DEVQ_SESSION="$sid")
  local repos=''
  cmd=$(verifier_get "$name" command) || { VERIFY_LOG=; return 2; }
  mode=$(verifier_get "$name" mode 2>/dev/null || echo clone)
  tmo=$(dur_secs "$(verifier_get "$name" timeout 2>/dev/null || true)")
  for p in $(verifier_covered "$sid" "$name"); do
    if [ "$side" = base ]; then
      if [ "$FLAVOR" = code ]; then path=$(wt_base "$sid" "$p" "$(pj "$sid" "$p" .base)" 2>/dev/null) || return 2
      else path=$(pj "$sid" "$p" .workdir); fi
    else
      path=$(pj "$sid" "$p" .workdir)
    fi
    repos+="$p "
    envs+=("DEVQ_REPO_$(printf '%s' "$p" | tr '[:lower:]' '[:upper:]' | tr -c 'A-Z0-9\n' '_')=$path")
    [ -n "$cwd" ] || cwd=$path
  done
  envs+=(DEVQ_REPOS="${repos% }")
  if [ "$mode" = inplace ]; then
    dir=$(verifier_get "$name" dir 2>/dev/null || true); dir=${dir/#\~\//$HOME/}
    [ -d "$dir" ] || { VERIFY_LOG=; return 2; }
    cwd=$dir
  fi
  [ -n "$cwd" ] || { VERIFY_LOG=; return 2; }
  mkdir -p "$(sdir "$sid")/verify/$name"
  n=$(find "$(sdir "$sid")/verify/$name" -name "$side-*.log" | wc -l | tr -d ' ')
  log=$(sdir "$sid")/verify/$name/$side-$((n + 1)).log
  VERIFY_LOG=$log
  env_scrub; ( cd "$cwd" && exec "${ENV_SCRUB[@]}" "${envs[@]}" bash -c "$cmd" ) > "$log" 2>&1 </dev/null &
  pid=$!
  left=$((tmo * 10))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$left" -le 0 ]; then kill -TERM "$pid" 2>/dev/null; printf '\n[devq] timeout %ss\n' "$tmo" >> "$log"; break; fi
    sleep 0.1; left=$((left - 1))
  done
  rc=0; wait "$pid" || rc=$?
  return "$rc"
}

_chain_get() { jq -r --arg v "$2" ".chain[\$v]$3" "$(sdir "$1")/state.json"; }
_chain_set() { local sid=$1 v=$2 f=$3; shift 3; state_set "$sid" ".chain[\$__v] |= ($f)" --arg __v "$v" "$@"; }

# _side SESSION NOM CÔTÉ — deux essais ; 0 vert, 1 rouge ×2, 2 impossible.
_side() {
  local sid=$1 v=$2 side=$3 try rc
  [ "$(_chain_get "$sid" "$v" ".$side.status // \"todo\"")" != green ] || return 0
  for try in 1 2; do
    _chain_set "$sid" "$v" ".$side = {status: \"running\", tries: \$n}" --argjson n "$try"
    events_add "$sid" verify "$(t ev.verify_run "$v" "$(t "side.$side")" "$try")"
    rc=0; verifier_run "$sid" "$v" "$side" || rc=$?
    if [ "$rc" = 0 ]; then
      _chain_set "$sid" "$v" ".$side = {status: \"green\", tries: \$n, log: \$l}" --argjson n "$try" --arg l "${VERIFY_LOG#"$(sdir "$sid")"/}"
      events_add "$sid" verify "$(t ev.verify_green "$v" "$(t "side.$side")")"
      return 0
    fi
    [ -n "$VERIFY_LOG" ] || { _chain_set "$sid" "$v" ".$side = {status: \"error\", tries: \$n}" --argjson n "$try"; return 2; }
    _chain_set "$sid" "$v" ".$side = {status: \"red\", tries: \$n, log: \$l}" --argjson n "$try" --arg l "${VERIFY_LOG#"$(sdir "$sid")"/}"
    events_add "$sid" error "$(t ev.verify_red "$v" "$(t "side.$side")" "$try")" "$(tail -n 40 "$VERIFY_LOG" | annex_add "$sid")"
  done
  return 1
}

# session_phase SESSION — vérification → tests → validée, quand tous les projets ont fini leur partie.
session_phase() {
  local sid=$1 p v rc all_ok=1 blocked='' n_green=0 n_total=0
  local -a chain=() projs=()
  mapfile -t chain < <(opt "$sid" '.chain[]?')
  [ "${#chain[@]}" -gt 0 ] || return 0
  for p in $(projects_of "$sid"); do
    pstep_has "$sid" "$p" verify || continue
    # Une étape antérieure non terminée : la chaîne attend.
    if [ -n "$(jq -r --arg p "$p" '.projects[$p].steps | (map(.id) | index("verify")) as $i
           | .[0:$i][] | select(.status | IN("done","skipped") | not) | .id' "$(sdir "$sid")/state.json")" ]; then return 0; fi
    projs+=("$p")
  done
  [ "${#projs[@]}" -gt 0 ] || return 0
  for p in "${projs[@]}"; do work_prepare "$sid" "$p" >/dev/null 2>&1 || true; done

  # 1. Vérificateurs.
  if [ "$(pstep_status "$sid" "${projs[0]}" verify)" != "done" ]; then
    for p in "${projs[@]}"; do pstep "$sid" "$p" verify running ''; proj_set "$sid" "$p" '.status = "running"'; done
    state_set "$sid" '.chain = (.chain // {})'
    for v in "${chain[@]}"; do
      n_total=$((n_total + 1))
      if ! verifier_exists "$v"; then _chain_set "$sid" "$v" '.skipped = "unknown"'; events_add "$sid" error "$(t err.unknown_verifier "$v")"; all_ok=0; blocked=$v; continue; fi
      if [ -z "$(verifier_covered "$sid" "$v")" ]; then _chain_set "$sid" "$v" '.skipped = "not_covered"'; n_green=$((n_green + 1)); continue; fi
      _chain_set "$sid" "$v" '.blocked = null'
      rc=0; _side "$sid" "$v" base || rc=$?
      if [ "$rc" != 0 ]; then
        _chain_set "$sid" "$v" '.skipped = "base_broken"'
        events_add "$sid" error "$(t ev.base_broken "$v")"
        continue
      fi
      _chain_verify_branch "$sid" "$v" || { all_ok=0; blocked=$v; break; }
      n_green=$((n_green + 1))
    done
    if [ "$all_ok" = 0 ]; then
      for p in "${projs[@]}"; do
        proj_set "$sid" "$p" '.attention_kind = "blocked"'
        pstep "$sid" "$p" verify attention "$(t note.chain_blocked "$blocked")"
      done
      return 0
    fi
    for p in "${projs[@]}"; do pstep "$sid" "$p" verify "done" "$(t note.chain_green "$n_green" "$n_total")"; done
  fi

  # 2. Tests.
  for p in "${projs[@]}"; do
    pstep_has "$sid" "$p" tests || continue
    case $(pstep_status "$sid" "$p" tests) in done|skipped) continue ;; esac
    EV_PROJ=$p
    pstep "$sid" "$p" tests running ''
    rc=0; _chain_tests "$sid" "$p" || rc=$?
    case $rc in
      0) pstep "$sid" "$p" tests "done" "${STEP_NOTE:-}" ;;
      2) pstep "$sid" "$p" tests skipped "${STEP_NOTE:-}" ;;
      10) pstep "$sid" "$p" tests attention "${STEP_NOTE:-}"; EV_PROJ=; return 0 ;;
      *) pstep "$sid" "$p" tests error "$STEP_ERR"; proj_set "$sid" "$p" '.error = $e' --arg e "$p : $STEP_ERR"; events_add "$sid" error "$STEP_ERR"; EV_PROJ=; return 0 ;;
    esac
  done
  EV_PROJ=

  # 3. Validée : les MR brouillon passent prêtes.
  for p in "${projs[@]}"; do
    pstep "$sid" "$p" validated "done" ''
    _validated_mr_ready "$sid" "$p"
  done
}

# Côté branche + diagnostic. 0 vert · 1 bloqué (raison dans la chaîne).
_chain_verify_branch() {
  local sid=$1 v=$2 rc rounds p cause
  while :; do
    rc=0; _side "$sid" "$v" branch || rc=$?
    [ "$rc" != 0 ] || return 0
    [ "$rc" = 1 ] || { _chain_set "$sid" "$v" '.blocked = "error"'; return 1; }
    rounds=$(_chain_get "$sid" "$v" '.diag.rounds // 0')
    if [ "$rounds" -ge 2 ]; then
      _chain_set "$sid" "$v" '.blocked = "diag_max"'
      events_add "$sid" error "$(t ev.diag_max "$v")"; return 1
    fi
    p=$(verifier_covered "$sid" "$v" | head -n1)
    EV_PROJ=$p
    rc=0; _chain_diag "$sid" "$v" "$p" "$((rounds + 1))" || rc=$?
    EV_PROJ=
    cause=$(_chain_get "$sid" "$v" '.diag.cause // ""')
    if [ "$rc" != 0 ] || [ "$cause" != branche ]; then
      _chain_set "$sid" "$v" '.blocked = $c' --arg c "${cause:-error}"
      return 1
    fi
    # Correctif poussé : tous les vérificateurs rejouent le côté branche.
    state_set "$sid" '.chain |= with_entries(.value.branch = {status: "todo", tries: 0})'
  done
}

# Passe de diagnostic : session de codage reprise ; si cause = branche et code modifié → commit + push.
_chain_diag() {
  local sid=$1 v=$2 p=$3 round=$4 nonce block cause proof skill='' tr ref pre log rc=0
  local -a extra=()
  work_prepare "$sid" "$p" || return 1
  nonce=$(nonce_for "$sid")
  ref=$(verifier_get "$v" diag_skill 2>/dev/null || true)
  # Le dépôt du skill est synchronisé avant lecture (clone absent ou en retard).
  [ -z "$ref" ] || clone_sync "${ref%%:*}" >/dev/null 2>&1 || true
  if [ -n "$ref" ] && [ -f "$(clone_dir "${ref%%:*}")/${ref#*:}" ]; then
    skill="$(t prompt.skill)"$'\n'"$(head -c 20000 "$(clone_dir "${ref%%:*}")/${ref#*:}")"
  fi
  tr=$(verifier_get "$v" tests_repo 2>/dev/null || true)
  if [ -n "$tr" ] && clone_sync "$tr" >/dev/null 2>&1; then extra+=("$(clone_dir "$tr")"); fi
  log=$(tail -n 120 "$(sdir "$sid")/$(_chain_get "$sid" "$v" '.branch.log // "none"')" 2>/dev/null || true)
  events_add "$sid" diag "$(t ev.diag "$v" "$round")"
  pre=$(git_head "$WORKDIR")
  PASS_PROMPT=$(QUESTIONS_ON=0 prompt_build diag task "$TASK" project "$p" branch "$BRANCH" verifier "$v" skill "$skill" log "$log")
  pass_agent "$sid" "$p" diag write "$WORKDIR" 1 ${extra[@]+"${extra[@]}"} || rc=$?
  rm -f "$PASS_PROMPT"
  [ "$rc" = 0 ] || { _chain_set "$sid" "$v" '.diag = {rounds: $r, cause: "error"}' --argjson r "$round"; STEP_ERR=$(pass_error); events_add "$sid" error "$STEP_ERR"; return 1; }
  block=$(block_extract "$PASS_DIR/answer.md" DIAGNOSTIC "$nonce")
  cause=$(sed -nE 's/^[[:space:]]*(cause|cause:)[[:space:]]*:?[[:space:]]*([a-zé]+).*/\2/p' <<<"$block" | head -n1)
  proof=$(sed -nE 's/^[[:space:]]*(preuve|proof)[[:space:]]*:[[:space:]]*(.*)/\2/p' <<<"$block" | head -n1)
  case $cause in branche|branch) cause=branche ;; base|environnement|environment|instable|flaky) ;; *) cause=unknown ;; esac
  _chain_set "$sid" "$v" '.diag = {rounds: $r, cause: $c, proof: $pr}' --argjson r "$round" --arg c "$cause" --arg pr "$proof"
  events_add "$sid" diag "$(t ev.diag_result "$v" "$(t "cause.$cause")" "$proof")"
  [ "$cause" = branche ] || { _git -C "$WORKDIR" checkout --quiet -- . 2>/dev/null || true; return 0; }
  rc=0; git_commit_all "$WORKDIR" "$(commit_message "$sid") (fix $v)" "$pre" 2>>"$(sdir "$sid")/git.log" || rc=$?
  if [ "$rc" = 3 ]; then
    _chain_set "$sid" "$v" '.diag.cause = "unknown"'; events_add "$sid" error "$(t err.diag_nochange)"; return 0
  fi
  [ "$rc" = 0 ] || { STEP_ERR=$(t err.commit_failed ''); return 1; }
  git_push "$WORKDIR" "$BRANCH" 2>>"$(sdir "$sid")/git.log" || { STEP_ERR=$(t err.push ''); events_add "$sid" error "$STEP_ERR"; return 1; }
  proj_set "$sid" "$p" '.pushed = $h | .commit = $h' --arg h "$(git_head "$WORKDIR")"
  events_add "$sid" push "$(t ev.push "$BRANCH")"
}

# Écriture des tests : passe d'écriture, commit, push, rejeu de la chaîne côté branche (2 corrections max).
_chain_tests() {
  local sid=$1 p=$2 scen pre rc try failure='' par v
  work_prepare "$sid" "$p" || return 1
  scen=$(session_get "$sid" '.scenario // ""')
  [ -z "$scen" ] || scen="$(t prompt.scenario)"$'\n'"$scen"
  for try in 0 1 2; do
    pre=$(git_head "$WORKDIR")
    rc=0; _work_pass "$sid" "$p" tests tests write scenario "$scen" failure "$failure" || rc=$?
    [ "$rc" = 0 ] || return "$rc"
    par=$(grep -oE '^par:[[:space:]]*[A-Za-z0-9._-]+:[^ ]+' <<<"$PASS_TEXT" | head -n1 | sed -E 's/^par:[[:space:]]*//')
    if [ -n "$par" ] && ! git_dirty "$WORKDIR"; then
      if [ -e "$(_par_path "$sid" "$par")" ]; then
        STEP_NOTE=$(t note.covered_by "$par"); proj_set "$sid" "$p" '.tests_covered_by = $c' --arg c "$par"; return 2
      fi
      STEP_ERR=$(t err.par_missing "$par"); return 1
    fi
    rc=0; git_commit_all "$WORKDIR" "$(commit_message "$sid") (tests)" "$pre" 2>>"$(sdir "$sid")/git.log" || rc=$?
    if [ "$rc" = 3 ]; then [ "$try" -gt 0 ] || { STEP_ERR=$(t err.no_tests); return 1; }
    elif [ "$rc" != 0 ]; then STEP_ERR=$(t err.commit_failed ''); return 1
    else
      git_push "$WORKDIR" "$BRANCH" 2>>"$(sdir "$sid")/git.log" || { STEP_ERR=$(t err.push ''); return 1; }
      proj_set "$sid" "$p" '.pushed = $h | .commit = $h | .stats = $s' --arg h "$(git_head "$WORKDIR")" --argjson s "$(git_stats "$WORKDIR" "$BASE_REF")"
      events_add "$sid" push "$(t ev.push "$BRANCH")"
    fi
    # Rejeu de toute la chaîne côté branche, avec les tests.
    state_set "$sid" '.chain |= with_entries(.value.branch = {status: "todo", tries: 0})'
    failure=''
    for v in $(opt "$sid" '.chain[]?'); do
      [ "$(_chain_get "$sid" "$v" '.skipped // ""')" = "" ] || continue
      if ! _side "$sid" "$v" branch; then
        failure="$(t prompt.tests_failed "$v")"$'\n'"$(tail -n 60 "$VERIFY_LOG" 2>/dev/null)"
        break
      fi
    done
    if [ -z "$failure" ]; then STEP_NOTE=$(t note.tests "$(pj "$sid" "$p" '.stats.tests // 0')"); return 0; fi
  done
  STEP_NOTE=$(t note.tests_red)
  proj_set "$sid" "$p" '.attention_kind = "blocked"'
  return 10
}

_par_path() {
  local sid=$1 par=$2 repo=${2%%:*} path=${2#*:}
  if repo_exists "$repo" && [ -d "$(clone_dir "$repo")" ]; then
    local wd; wd=$(pj "$sid" "$repo" '.workdir // empty' 2>/dev/null || true)
    printf '%s/%s' "${wd:-$(clone_dir "$repo")}" "$path"
  else
    printf '%s/%s' "$WORKDIR" "$path"
  fi
}

_validated_mr_ready() {
  local sid=$1 p=$2 mr
  [ "$(pj "$sid" "$p" '.mr.draft // false')" = true ] || return 0
  forge_for_project "$sid" "$p" >/dev/null 2>&1 || return 0
  mr=$(forge_mr_ready "$(pj "$sid" "$p" .mr.iid)" 2>/dev/null) || { events_add "$sid" error "$(t err.mr_ready)"; return 0; }
  proj_set "$sid" "$p" '.mr = $m' --argjson m "$mr"
  events_add "$sid" mr "$(t ev.mr_ready "$(jq -r .iid <<<"$mr")")"
}
