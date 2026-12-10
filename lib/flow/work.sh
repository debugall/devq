# shellcheck shell=bash
# Saveurs `code` (dépôts clonés par devq, un worktree par projet) et `local` (dossiers de l'utilisateur).
# Un job exécute une ACTION puis fait avancer chaque projet d'étape en étape jusqu'à la fin, une attente
# humaine (« à toi ») ou une erreur. Un projet en échec n'interrompt pas les autres.
#
# Actions : run (lancer / relancer) · continue · approve · regenerate · answer · follow · converge · verify
#           · update_base · review
# Code de retour d'une étape : 0 faite · 2 sautée · 10 à toi · autre = erreur (message dans STEP_ERR).

STEP_ERR=
FLAVOR=
TASK=
SHARED_LEAD=
SHARED_FOLLOW_RC=1
SHARED_DIRS=()

flow_code() { flow_work "$1"; }
flow_local() { flow_work "$1"; }

flow_work() {
  local sid=$1 action text p
  local -a projs=()
  action=$(job_get "$RUN_JID" '.action // "run"')
  text=$(job_get "$RUN_JID" '.text // ""')
  mapfile -t projs < <(job_get "$RUN_JID" '(.projects // []) | .[]')
  [ "${#projs[@]}" -gt 0 ] || mapfile -t projs < <(projects_of "$sid")
  FLAVOR=$(session_get "$sid" .flavor)
  TASK=$(_task_text "$sid")
  QUESTIONS_ON=0; [ "$(opt "$sid" .questions)" != true ] || QUESTIONS_ON=1
  _flow_agent_env "$sid"
  SHARED_LEAD=$(shared_lead "$sid"); SHARED_FOLLOW_RC=1
  # Agent partagé : le projet qui mène passe en premier, les autres suivent ce qu'il a fait.
  if [ -n "$SHARED_LEAD" ]; then
    case $action in run|continue|approve|regenerate|answer|follow) mapfile -t projs < <(projects_of "$sid") ;; esac
  fi
  state_set "$sid" '.status = "running" | .started = $now | .ended = null | .error = null | .attention = false | .job = $jid' \
    --arg now "$(now_iso)" --arg jid "$RUN_JID"
  events_add "$sid" start "$(t ev.start_action "$(t "action.$action")" "$(t "flavor.$FLAVOR")" "$AGENT")"

  for p in "${projs[@]}"; do work_apply_action "$sid" "$p" "$action" "$text"; done
  for p in "${projs[@]}"; do
    EV_PROJ=$p
    project_advance "$sid" "$p" "$action" "$text" || true
    proj_refresh_status "$sid" "$p"
  done
  EV_PROJ=
  if [ "$FLAVOR" = code ] && [ "$action" != review ] && [ "$action" != update_base ]; then session_phase "$sid" || true; fi
  for p in $(projects_of "$sid"); do proj_refresh_status "$sid" "$p"; done
  [ "$FLAVOR" != local ] || local_restore_branches "$sid"
  state_set "$sid" '.ended = $now' --arg now "$(now_iso)"
  session_aggregate "$sid"
  work_announce "$sid"
  followups_auto "$sid"
}

# Demande envoyée aux agents : contexte du ticket (s'il y en a un) puis la demande.
_task_text() {
  local ctx
  ctx=$(session_get "$1" '.jira_context // ""')
  if [ -n "$ctx" ]; then printf '%s\n\n%s' "$ctx" "$(session_get "$1" .prompt)"; else session_get "$1" .prompt; fi
}

# Fin de job : une ligne de bilan, et la notification qui va avec.
work_announce() {
  local sid=$1 st
  st=$(state_get "$sid" .status)
  case $st in
    validated) events_add "$sid" "done" "$(t ev.validated)"; notify_event "$sid" validated "$(t ev.validated)" ;;
    done) events_add "$sid" "done" "$(t ev.work_done)"; notify_event "$sid" "done" "$(t ev.work_done)" ;;
    asked) notify_event "$sid" question "$(t status.asked)" ;;
    plan_ready) notify_event "$sid" plan "$(t status.plan_ready)" ;;
    blocked) notify_event "$sid" chain_blocked "$(t status.blocked)" ;;
    error) notify_event "$sid" error "$(state_get "$sid" '.error // ""')" ;;
  esac
}

# work_apply_action SESSION PROJET ACTION TEXTE — prépare les étapes avant d'avancer.
work_apply_action() {
  local sid=$1 p=$2 action=$3 text=$4
  case $action in
    run)
      # Relance : tout repart, sauf un plan approuvé dont le codage a échoué (recodé sans réapprobation).
      proj_set "$sid" "$p" '
        ((.steps[] | select(.id == "code") | .status) // "") as $code
        | .steps |= map(if .id == "plan" and .status == "done" and $code == "error" then .
                        else .status = "todo" | .start = null | .end = null | del(.note) end)
        | .error = null | .attention_kind = null | .converge = null | .questions = null | .failed_follow = null' ;;
    continue)
      proj_set "$sid" "$p" '
        .steps |= map(if (.status | IN("error","stopped","queued"))
                         or (.status == "attention" and ((.id | IN("plan","code")) | not)) then .status = "todo" else . end)
        | .error = null | (if .attention_kind | IN("asked","plan_ready") then . else .attention_kind = null end)' ;;
    approve)
      proj_set "$sid" "$p" '.steps |= map(if .id == "plan" then .status = "done" else . end)
        | .approved = true | .approve_used = false | .remark = $t | .attention_kind = null' --arg t "$text" ;;
    regenerate)
      proj_set "$sid" "$p" '.steps |= map(if .id == "plan" then .status = "todo" else . end)
        | .plan_feedback = $t | .attention_kind = null' --arg t "$text" ;;
    answer)
      proj_set "$sid" "$p" '.steps |= map(if .status == "attention" then .status = "todo" else . end)
        | .answers = $t | .attention_kind = null | .questions = null' --arg t "$text" ;;
    converge)
      proj_set "$sid" "$p" '
        if any(.steps[]; .id == "converge") then . else
          .steps |= (map(.id) | index("mr")) as $i
                    | if $i == null then . else .[0:$i + 1] + [{id: "converge", status: "todo"}] + .[$i + 1:] end end
        | .steps |= map(if .id | IN("converge","verify","tests","validated") then .status = "todo" else . end)
        | .converge = null' ;;
    verify)
      proj_set "$sid" "$p" '.steps |= map(if .id | IN("verify","tests","validated") then .status = "todo" else . end)' ;;
    push|mr)
      proj_set "$sid" "$p" '
        def ensure($id; $after): if any(.steps[]; .id == $id) then . else
          .steps |= ((map(.id) | index($after)) as $i
                     | if $i == null then . + [{id: $id, status: "todo"}] else .[0:$i + 1] + [{id: $id, status: "todo"}] + .[$i + 1:] end) end;
        ensure("commit"; "code") | ensure("push"; "commit") | (if $a == "mr" then ensure("mr"; "push") else . end)
        | .steps |= map(if .id == $a or (.id == "push" and .status != "done") or (.id == "commit" and .status != "done")
                        or (.status | IN("error","stopped","queued")) then .status = "todo" else . end)
        | .error = null' --arg a "$action" ;;
  esac
}

# project_advance SESSION PROJET ACTION TEXTE
project_advance() {
  local sid=$1 p=$2 action=$3 text=$4 id st rc
  case $action in
    follow) work_follow "$sid" "$p" "$text" || return 0 ;;
    continue)
      # Un suivi en échec est rejoué tel quel, avant le reste.
      text=$(pj "$sid" "$p" '.failed_follow // empty')
      if [ -n "$text" ]; then
        events_add "$sid" followup "$(t ev.follow_replay "$p")"
        work_follow "$sid" "$p" "$text" || return 0
      fi ;;
    update_base) work_update_base "$sid" "$p"; return 0 ;;
    review)
      # Une review qui échoue laisse le projet en erreur (la session ne doit pas finir « terminée »).
      work_review_once "$sid" "$p" "$text" || proj_set "$sid" "$p" '.status = "error" | .error = (.error // $e)' --arg e "${STEP_ERR:-review}"
      return 0 ;;
  esac
  while IFS=$'\t' read -r id st; do
    case $st in done|skipped) continue ;; attention) return 0 ;; esac
    # Vérification, tests et validation sont des phases de session (session_phase).
    case $id in verify|tests|validated) return 0 ;; esac
    # Agent partagé : plan et codage des autres projets sont ceux du projet qui mène.
    if [ -n "$SHARED_LEAD" ] && [ "$p" != "$SHARED_LEAD" ] && [[ $id == plan || $id == code ]]; then
      case $(pstep_status "$sid" "$SHARED_LEAD" "$id") in
        done|skipped) pstep "$sid" "$p" "$id" "done" "$(t note.shared "$SHARED_LEAD")"; proj_set "$sid" "$p" '.answers = null'; continue ;;
        *) return 0 ;;
      esac
    fi
    pstep "$sid" "$p" "$id" running ''
    proj_set "$sid" "$p" '.status = "running"'
    RUN_STEP=; RUN_PSTEP="$p:$id"
    STEP_ERR=; STEP_NOTE=
    rc=0
    "step_$id" "$sid" "$p" || rc=$?
    RUN_PSTEP=
    case $rc in
      0) pstep "$sid" "$p" "$id" "done" "${STEP_NOTE:-}" ;;
      2) pstep "$sid" "$p" "$id" skipped "${STEP_NOTE:-}" ;;
      10) pstep "$sid" "$p" "$id" attention "${STEP_NOTE:-}"; return 0 ;;
      *)
        pstep "$sid" "$p" "$id" error "${STEP_ERR:-?}"
        proj_set "$sid" "$p" '.error = $e' --arg e "$p : ${STEP_ERR:-?}"
        events_add "$sid" error "${STEP_ERR:-?}"
        return 0 ;;
    esac
  done < <(jq -r --arg p "$p" '.projects[$p].steps[] | [.id, .status] | @tsv' "$(sdir "$sid")/state.json")
}

# --- Préparation du dossier de travail -------------------------------------------------------------

# work_prepare SESSION PROJET — fixe WORKDIR, BRANCH, BASE_REF (et les enregistre).
work_prepare() {
  local sid=$1 p=$2 wd branch base dir
  WORKDIR=$(pj "$sid" "$p" '.workdir // empty')
  BRANCH=$(pj "$sid" "$p" '.branch // empty')
  BASE_REF=$(pj "$sid" "$p" '.base_ref // empty')
  if [ -n "$WORKDIR" ] && [ -d "$WORKDIR" ]; then return 0; fi
  branch=$(proj_def "$sid" "$p" '.branch // ""')
  base=$(proj_def "$sid" "$p" '.base // ""')
  if [ "$FLAVOR" = code ]; then
    events_add "$sid" git "$(t ev.sync "$p")"
    clone_sync "$p" >/dev/null 2>>"$(sdir "$sid")/git.log" || { STEP_ERR=$(t err.clone "$p"); return 1; }
    [ -n "$base" ] || base=$(clone_default_branch "$p")
    [ -n "$branch" ] || branch=$(default_branch_name "$sid")
    wd=$(wt_prepare "$sid" "$p" "$branch" "$base" "$([ "$(session_get "$sid" '.review_only // false')" = true ] && echo 1 || echo 0)" 2>>"$(sdir "$sid")/git.log") || { STEP_ERR=$(tail -n1 "$(sdir "$sid")/git.log"); return 1; }
    BASE_REF=origin/$base
    work_context_repos "$sid" "$wd"
  else
    wd=$(proj_def "$sid" "$p" .path)
    [ -d "$wd" ] || { STEP_ERR=$(t err.no_dir "$wd"); return 1; }
    BASE_REF=
    if [ -n "$branch" ]; then
      _git -C "$wd" rev-parse --git-dir >/dev/null 2>&1 || { STEP_ERR=$(t err.not_git "$wd"); return 1; }
      if [ "$(opt "$sid" .dirty_ok)" != true ] && git_tracked_dirty "$wd"; then STEP_ERR=$(t err.dirty "$wd"); return 1; fi
      proj_set "$sid" "$p" '.orig_branch = $b' --arg b "$(git_current_branch "$wd")"
      [ -n "$base" ] || base=$(git_current_branch "$wd")
      mkdir -p "$wd/.devq-internal"; _git_exclude_internal "$wd"
      _git -C "$wd" ls-files --others --exclude-standard > "$wd/.devq-internal/untracked-before"
      if _git -C "$wd" show-ref --verify --quiet "refs/heads/$branch"; then
        _git -C "$wd" checkout --quiet "$branch" 2>>"$(sdir "$sid")/git.log" || { STEP_ERR=$(t err.checkout "$p" "$branch"); return 1; }
      else
        _git -C "$wd" checkout --quiet -b "$branch" "$base" 2>>"$(sdir "$sid")/git.log" || { STEP_ERR=$(t err.checkout "$p" "$base"); return 1; }
      fi
      BASE_REF=$base
    fi
  fi
  WORKDIR=$wd; BRANCH=$branch
  proj_set "$sid" "$p" '.workdir = $w | .branch = $b | .base = $base | .base_ref = $r' \
    --arg w "$wd" --arg b "$branch" --arg base "$base" --arg r "$BASE_REF"
}

default_branch_name() {
  local label slug
  label=$(session_get "$1" '.label // ""')
  [ -n "$label" ] || label=$(session_get "$1" '.jira.summary // ""')
  slug=$(printf '%s' "$label" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-|-$//g' | cut -c1-40 | sed 's/-$//')
  printf 'ai/%s%s' "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" "${slug:+-$slug}"
}

# Dépôts liés en lecture seule : liens sous .devq-internal/context/, l'agent les lit, n'y écrit jamais.
work_context_repos() {
  local sid=$1 wd=$2 c
  CONTEXT_DIRS=()
  for c in $(session_get "$sid" '(.context_repos // [])[]'); do
    clone_sync "$c" >/dev/null 2>>"$(sdir "$sid")/git.log" || continue
    clone_checkout_readonly "$c" "" 2>>"$(sdir "$sid")/git.log" || continue
    mkdir -p "$wd/.devq-internal/context"
    ln -sfn "$(clone_dir "$c")" "$wd/.devq-internal/context/$c"
    CONTEXT_DIRS+=("$(clone_dir "$c")")
  done
}

_context_dirs() {
  local c
  CONTEXT_DIRS=()
  for c in $(session_get "$1" '(.context_repos // [])[]'); do [ ! -d "$(clone_dir "$c")" ] || CONTEXT_DIRS+=("$(clone_dir "$c")"); done
}

# Blocs du prompt communs : autres projets de la session, dépôts liés.
_prompt_others() {
  local sid=$1 p=$2 others q
  if [ "${SHARED_PASS:-0}" = 1 ]; then
    printf '%s\n' "$(t prompt.shared)"
    for q in $(projects_of "$sid"); do
      [ "$q" != "$p" ] || continue
      printf -- '- %s : %s (%s %s)\n' "$q" "$(pj "$sid" "$q" '.workdir // "?"')" "$(t prompt.branch)" "$(pj "$sid" "$q" '.branch // "—"')"
    done
    return 0
  fi
  others=$(projects_of "$sid" | grep -vxF -- "$p" | sed 's/^/- /' || true)
  [ -z "$others" ] || printf '%s\n%s\n' "$(t prompt.others)" "$others"
}
_prompt_context() {
  local c
  c=$(session_get "$1" '(.context_repos // []) | map("- .devq-internal/context/" + .) | join("\n")')
  [ -z "$c" ] || printf '%s\n%s\n' "$(t prompt.context)" "$c"
}

# _work_pass SESSION PROJET TYPE GABARIT MODE [clé valeur…] — passe standard dans le dossier du projet.
_work_pass() {
  local sid=$1 p=$2 kind=$3 tpl=$4 mode=$5 rc=0 SHARED_PASS=0
  shift 5
  # Passe de l'agent partagé : les dossiers des autres projets lui sont ouverts.
  [ -z "$SHARED_LEAD" ] || [ "$p" != "$SHARED_LEAD" ] || [[ ! $kind =~ ^(plan|code|answer|follow)$ ]] || SHARED_PASS=1
  PASS_PROMPT=$(prompt_build "$tpl" task "$TASK" project "$p" branch "${BRANCH:-—}" base "${BASE_REF:-—}" \
    others "$(_prompt_others "$sid" "$p")" context "$(_prompt_context "$sid")" "$@")
  _context_dirs "$sid"
  [ "$SHARED_PASS" = 1 ] || SHARED_DIRS=()
  pass_agent "$sid" "$p" "$kind" "$mode" "$WORKDIR" 1 ${SHARED_DIRS[@]+"${SHARED_DIRS[@]}"} ${CONTEXT_DIRS[@]+"${CONTEXT_DIRS[@]}"} || rc=$?
  rm -f "$PASS_PROMPT"
  case $rc in
    0) ;;
    4) STEP_ERR=$(t err.budget "${AGENT_DAILY_BUDGET_USD:-}"); return 1 ;;
    *) STEP_ERR=$(pass_error); return 1 ;;
  esac
  if [ -f "$PASS_DIR/questions.json" ]; then
    proj_set "$sid" "$p" '.questions = $q | .attention_kind = "asked"' --argjson q "$(cat "$PASS_DIR/questions.json")"
    events_add "$sid" question "$(t ev.asked "$(jq length "$PASS_DIR/questions.json")")"
    STEP_NOTE=$(t status.asked)
    return 10
  fi
  return 0
}

# Le « retour de l'IA » : ce que l'agent dit avoir fait.
_save_feedback() {
  local sid=$1 p=$2 dir
  dir=$(sdir "$sid")/feedback; mkdir -p "$dir"
  printf '%s\n' "$PASS_TEXT" > "$dir/$p.md"
}

# --- Étapes d'un projet ----------------------------------------------------------------------------

step_plan() {
  local sid=$1 p=$2 rc=0 fb n dir
  work_prepare "$sid" "$p" || return 1
  shared_prepare "$sid" "$p" || return 1
  fb=$(pj "$sid" "$p" '.plan_feedback // ""')
  [ -z "$fb" ] || fb="$(t prompt.feedback)"$'\n'"$fb"
  _work_pass "$sid" "$p" plan plan plan feedback "$fb" || rc=$?
  [ "$rc" = 0 ] || return "$rc"
  n=$(( $(pj "$sid" "$p" '.plan_iter // 0') + 1 ))
  dir=$(sdir "$sid")/plans; mkdir -p "$dir"
  printf '%s\n' "$PASS_TEXT" > "$dir/$p-$n.md"
  proj_set "$sid" "$p" '.plan = $f | .plan_iter = $n | .attention_kind = "plan_ready" | .plan_feedback = null' \
    --arg f "plans/$p-$n.md" --argjson n "$n"
  events_add "$sid" plan "$(t ev.plan_ready "$n")"
  STEP_NOTE=$(t status.plan_ready)
  return 10
}

step_code() {
  local sid=$1 p=$2 rc=0 pre answers tpl ahead q
  work_prepare "$sid" "$p" || return 1
  shared_prepare "$sid" "$p" || return 1
  pre=$(pj "$sid" "$p" '.pre_head // empty')
  if [ -z "$pre" ]; then pre=$(git_head "$WORKDIR" || true); proj_set "$sid" "$p" '.pre_head = $h' --arg h "$pre"; fi
  answers=$(pj "$sid" "$p" '.answers // ""')
  if [ -n "$answers" ]; then
    _work_pass "$sid" "$p" answer answer write answers "$answers" || rc=$?
  elif [ "$(pj "$sid" "$p" '.approved // false')" = true ] && [ "$(pj "$sid" "$p" '.approve_used // false')" != true ]; then
    local remark plan
    remark=$(pj "$sid" "$p" '.remark // ""'); [ -z "$remark" ] || remark="$(t prompt.remark) $remark"
    plan=$(cat "$(sdir "$sid")/$(pj "$sid" "$p" '.plan // "none"')" 2>/dev/null || true)
    _work_pass "$sid" "$p" code approve write plan "$plan" remark "$remark" || rc=$?
    [ "$rc" != 0 ] || proj_set "$sid" "$p" '.approve_used = true'
  else
    _work_pass "$sid" "$p" code code write || rc=$?
  fi
  [ "$rc" = 0 ] || return "$rc"
  proj_set "$sid" "$p" '.answers = null'
  _save_feedback "$sid" "$p"
  if [ -n "$SHARED_LEAD" ] && [ "$p" = "$SHARED_LEAD" ]; then
    for q in $(projects_of "$sid"); do _proj_changed "$sid" "$q" && return 0; done
    STEP_ERR=$(t err.no_change "$(printf '%s' "$PASS_TEXT" | tr '\n' ' ' | head -c 240)"); return 1
  fi
  if git_dirty "$WORKDIR" || { [ -n "$pre" ] && [ "$(git_head "$WORKDIR")" != "$pre" ]; }; then return 0; fi
  if [ -n "$BASE_REF" ]; then
    ahead=$(git_ahead "$WORKDIR" "$BASE_REF")
    if [ "$ahead" -gt 0 ]; then STEP_NOTE=$(t note.already_on_branch); return 0; fi
  fi
  STEP_ERR=$(t err.no_change "$(printf '%s' "$PASS_TEXT" | tr '\n' ' ' | head -c 240)")
  return 1
}

commit_message() {
  local sid=$1 msg key
  msg=$(opt "$sid" .commit_message)
  if [ -z "$msg" ]; then
    msg=$(session_get "$sid" '(.label // "") as $l | if $l != "" then $l else (.prompt | split("\n")[0]) end' | cut -c1-72)
    key=$(session_get "$sid" '.jira.key // ""')
    [ -z "$key" ] || [[ $msg == *"$key"* ]] || msg="$key $msg"
  fi
  printf '%s' "$msg"
}

step_commit() {
  local sid=$1 p=$2 rc=0 pre stats sha
  work_prepare "$sid" "$p" || return 1
  pre=$(pj "$sid" "$p" '.pre_head // empty')
  git_commit_all "$WORKDIR" "$(commit_message "$sid")" "$pre" 2>>"$(sdir "$sid")/git.log" || rc=$?
  if [ "$rc" = 3 ]; then
    if [ -n "$BASE_REF" ] && [ "$(git_ahead "$WORKDIR" "$BASE_REF")" -gt 0 ]; then STEP_NOTE=$(t note.nothing_new)
    elif [ -n "$SHARED_LEAD" ]; then
      # Agent partagé : un dépôt qu'il n'a pas touché n'a ni commit, ni push, ni MR.
      proj_set "$sid" "$p" '.unchanged = true'; STEP_NOTE=$(t note.unchanged); return 2
    else STEP_ERR=$(t err.nothing_to_commit); return 1; fi
  elif [ "$rc" != 0 ]; then
    STEP_ERR=$(t err.commit_failed "$(tail -n1 "$(sdir "$sid")/git.log")"); return 1
  fi
  sha=$(git_head "$WORKDIR")
  stats='{}'
  [ -z "$BASE_REF" ] || stats=$(git_stats "$WORKDIR" "$BASE_REF")
  proj_set "$sid" "$p" '.commit = $c | .pre_head = null | .stats = $s | .unchanged = null' --arg c "$sha" --argjson s "$stats"
  events_add "$sid" commit "$(t ev.commit "${sha:0:7}" "$(commit_message "$sid" | head -n1)")"
  STEP_NOTE="${sha:0:7} · +$(jq .add <<<"$stats" 2>/dev/null || echo 0) −$(jq .del <<<"$stats" 2>/dev/null || echo 0)"
  local nt
  nt=$(jq -r '.tests // 0' <<<"$stats")
  STEP_NOTE+=" · $(t note.tests "$nt")"
  return 0
}

step_push() {
  local sid=$1 p=$2 force
  work_prepare "$sid" "$p" || return 1
  [ -n "$BRANCH" ] || { STEP_NOTE=$(t note.no_branch); return 2; }
  [ "$(pj "$sid" "$p" '.unchanged // false')" != true ] || { STEP_NOTE=$(t note.unchanged); return 2; }
  force=$(pj "$sid" "$p" 'if .force_push then "1" else "" end')
  if ! git_push "$WORKDIR" "$BRANCH" "$force" 2>>"$(sdir "$sid")/git.log"; then
    STEP_ERR=$(t err.push "$(tail -n2 "$(sdir "$sid")/git.log" | tr '\n' ' ' | head -c 200)"); return 1
  fi
  proj_set "$sid" "$p" '.pushed = $h | .force_push = false' --arg h "$(git_head "$WORKDIR")"
  events_add "$sid" push "$(t ev.push "$BRANCH")"
  STEP_NOTE=$BRANCH
}

# forge_for_project SESSION PROJET — choisit la forge du projet ; code 2 = pas de forge connue (raison dans STEP_NOTE).
forge_for_project() {
  local sid=$1 p=$2 url kind proj res
  if [ "$FLAVOR" = code ]; then
    url=$(repo_field "$p" url); kind=$(repo_field "$p" forge 2>/dev/null || true); proj=$(repo_field "$p" project 2>/dev/null || true)
  else
    work_prepare "$sid" "$p" || return 1
    url=$(git_origin_url "$WORKDIR"); kind=''; proj=''
  fi
  res=$(forge_resolve "$url" "$kind" "$proj")
  forge_select "${res%%$'\t'*}" "${res#*$'\t'}"
  if [ "$FORGE_KIND" = none ]; then STEP_NOTE=$(t note.no_forge "${url:-?}"); return 2; fi
  return 0
}

step_mr() {
  local sid=$1 p=$2 rc=0 title desc draft mr base key
  work_prepare "$sid" "$p" || return 1
  [ "$(pj "$sid" "$p" '.unchanged // false')" != true ] || { STEP_NOTE=$(t note.unchanged); return 2; }
  forge_for_project "$sid" "$p" || return $?
  forge_ready 2>"$PASS_ERR_FILE" || { STEP_ERR=$(cat "$PASS_ERR_FILE"); return 1; }
  title=$(opt "$sid" .mr_title); [ -n "$title" ] || title=$(commit_message "$sid" | head -n1)
  desc=$(mr_description "$sid")
  draft=0; [ "$(opt "$sid" .draft_mr)" != true ] || draft=1
  base=$(pj "$sid" "$p" .base)
  mr=$(forge_find_or_create "$BRANCH" "$base" "$title" "$desc" "$draft" 2>"$PASS_ERR_FILE") || rc=$?
  if [ "$rc" != 0 ] || [ -z "$mr" ]; then STEP_ERR=$(t err.mr "$(cat "$PASS_ERR_FILE")"); return 1; fi
  proj_set "$sid" "$p" '.mr = $m' --argjson m "$mr"
  events_add "$sid" mr "$(t ev.mr "$(jq -r .iid <<<"$mr")" "$(jq -r .url <<<"$mr")")"
  STEP_NOTE="!$(jq -r .iid <<<"$mr") $(jq -r .url <<<"$mr")"
  key=$(session_get "$sid" '.jira.key // ""')
  if [ -n "$key" ] && [ "$(opt "$sid" .notify_jira)" = true ]; then jira_notify_mr "$sid" "$p" "$key" || true; fi
  return 0
}

mr_description() {
  local sid=$1 url
  url=$(session_get "$sid" '.jira.url // ""')
  session_get "$sid" .prompt | head -c 1500
  [ -z "$url" ] || printf '\n\n%s %s' "$(t mr.ticket)" "$url"
  printf '\n\n— %s' "$(t mr.footer "$sid")"
}

# Commentaire Jira (gabarit) + transition « en revue » si Jira la propose.
jira_notify_mr() {
  local sid=$1 p=$2 key=$3 tpl mr body
  jira_configured || return 1
  mr=$(state_get "$sid" ".projects[\"$p\"].mr")
  tpl=${JIRA_COMMENT_TEMPLATE:-$(t jira.comment_tpl)}
  body=$tpl
  body=${body//"{url}"/$(jq -r .url <<<"$mr")}; body=${body//"{iid}"/$(jq -r .iid <<<"$mr")}
  body=${body//"{project}"/$p}; body=${body//"{branch}"/$BRANCH}; body=${body//"{target}"/$(jq -r .target <<<"$mr")}
  body=${body//"{key}"/$key}; body=${body//"{title}"/$(commit_message "$sid" | head -n1)}
  jira_comment "$key" "$body" 2>/dev/null || { events_add "$sid" error "$(t err.jira_comment "$key")"; return 1; }
  jira_to_review "$key" 2>/dev/null || true
  events_add "$sid" jira "$(t ev.jira_notified "$key")"
}

# --- Actions ponctuelles ---------------------------------------------------------------------------

# Suivi : même session d'agent ; s'il change le code, commit → push → MR repartent, et la chaîne rejoue la branche.
# En échec, le texte est gardé (.failed_follow) : `continue` le rejoue. Agent partagé : une seule passe, par
# le projet qui mène, et chaque projet qu'elle a changé repart.
work_follow() {
  local sid=$1 p=$2 text=$3 rc=0 q wd pre changed=0
  if [ -n "$SHARED_LEAD" ] && [ "$p" != "$SHARED_LEAD" ]; then return "$SHARED_FOLLOW_RC"; fi
  work_prepare "$sid" "$p" && shared_prepare "$sid" "$p" || { _follow_failed "$sid" "$p" "$text"; return 1; }
  for q in $( if [ -n "$SHARED_LEAD" ]; then projects_of "$sid"; else printf '%s' "$p"; fi ); do
    proj_set "$sid" "$q" '.follow_pre = $h' --arg h "$(git_head "$(pj "$sid" "$q" '.workdir // empty')" 2>/dev/null || true)"
  done
  _work_pass "$sid" "$p" follow follow write text "$text" || rc=$?
  if [ "$rc" = 10 ]; then
    proj_set "$sid" "$p" '.failed_follow = null | .steps |= map(if .id == "code" then .status = "attention" else . end)'
    return 1
  elif [ "$rc" != 0 ]; then
    _follow_failed "$sid" "$p" "$text"
    return 1
  fi
  proj_set "$sid" "$p" '.failed_follow = null'
  _save_feedback "$sid" "$p"
  for q in $( if [ -n "$SHARED_LEAD" ]; then projects_of "$sid"; else printf '%s' "$p"; fi ); do
    wd=$(pj "$sid" "$q" '.workdir // empty'); pre=$(pj "$sid" "$q" '.follow_pre // ""')
    [ -n "$wd" ] || continue
    if git_dirty "$wd" || [ "$(git_head "$wd")" != "$pre" ]; then
      changed=1
      proj_set "$sid" "$q" '.pre_head = $h | .unchanged = null
        | .steps |= map(if .id | IN("commit","push","mr","verify","tests","validated") then .status = "todo" else . end)' --arg h "$pre"
    fi
  done
  if [ "$changed" = 1 ]; then
    state_set "$sid" '.chain |= (if . then with_entries(.value.branch = {status: "todo", tries: 0} | .value.blocked = null) else . end)'
  else
    events_add "$sid" info "$(t ev.follow_nochange)"
  fi
  SHARED_FOLLOW_RC=0
  return 0
}

_follow_failed() {
  events_add "$1" error "$STEP_ERR"
  proj_set "$1" "$2" '.error = $e | .failed_follow = $t' --arg e "$STEP_ERR" --arg t "$3"
}

# --- Agent partagé ---------------------------------------------------------------------------------

# shared_lead SESSION — le projet qui mène quand la session confie tous ses projets à un seul agent
# (option shared_agent, au moins deux projets) ; rien sinon.
shared_lead() {
  [ "$(opt "$1" .shared_agent)" = true ] || return 0
  [ "$(projects_of "$1" | wc -l | tr -d ' ')" -ge 2 ] || return 0
  projects_of "$1" | head -n1
}

# shared_prepare SESSION PROJET — pour le projet qui mène : prépare les dossiers des autres projets
# (SHARED_DIRS), note leur point de départ, puis remet WORKDIR, BRANCH, BASE_REF sur le projet qui mène.
shared_prepare() {
  local sid=$1 p=$2 q
  SHARED_DIRS=()
  [ -n "$SHARED_LEAD" ] && [ "$p" = "$SHARED_LEAD" ] || return 0
  for q in $(projects_of "$sid"); do
    [ "$q" != "$p" ] || continue
    work_prepare "$sid" "$q" || { STEP_ERR="$q : $STEP_ERR"; work_prepare "$sid" "$p"; return 1; }
    [ -n "$(pj "$sid" "$q" '.pre_head // empty')" ] || proj_set "$sid" "$q" '.pre_head = $h' --arg h "$(git_head "$WORKDIR" || true)"
    SHARED_DIRS+=("$WORKDIR")
  done
  work_prepare "$sid" "$p"
}

# _proj_changed SESSION PROJET — l'agent a changé le dossier du projet (ou sa branche a déjà de l'avance).
_proj_changed() {
  local wd pre base
  wd=$(pj "$1" "$2" '.workdir // empty'); pre=$(pj "$1" "$2" '.pre_head // empty'); base=$(pj "$1" "$2" '.base_ref // empty')
  [ -n "$wd" ] || return 1
  git_dirty "$wd" && return 0
  [ -n "$pre" ] && [ "$(git_head "$wd")" != "$pre" ] && return 0
  [ -n "$base" ] && [ "$(git_ahead "$wd" "$base")" -gt 0 ]
}

# Mettre à jour avec la base : rebase, conflits résolus par l'IA (5 passes au plus), sans push.
work_update_base() {
  local sid=$1 p=$2 i files
  work_prepare "$sid" "$p" || { events_add "$sid" error "$STEP_ERR"; return 1; }
  [ -n "$BASE_REF" ] || return 0
  _git -C "$WORKDIR" fetch --quiet origin 2>/dev/null || true
  if _git -C "$WORKDIR" rebase --quiet "$BASE_REF" >/dev/null 2>&1; then
    proj_set "$sid" "$p" '.force_push = true'
    events_add "$sid" git "$(t ev.rebased "$BASE_REF")"; return 0
  fi
  for ((i = 1; i <= 5; i++)); do
    files=$(_git -C "$WORKDIR" diff --name-only --diff-filter=U)
    [ -n "$files" ] || break
    _work_pass "$sid" "$p" conflict conflict write text "$files" || break
    _git -C "$WORKDIR" add -A
    GIT_EDITOR=true _git -C "$WORKDIR" rebase --continue >/dev/null 2>&1 && break
  done
  if [ -d "$(_git -C "$WORKDIR" rev-parse --git-path rebase-merge)" ] || [ -d "$(_git -C "$WORKDIR" rev-parse --git-path rebase-apply)" ]; then
    _git -C "$WORKDIR" rebase --abort >/dev/null 2>&1 || true
    events_add "$sid" error "$(t err.rebase "$BASE_REF")"
    proj_set "$sid" "$p" '.error = $e' --arg e "$(t err.rebase "$BASE_REF")"
    return 1
  fi
  proj_set "$sid" "$p" '.force_push = true'
  events_add "$sid" git "$(t ev.rebased "$BASE_REF")"
}

# Branche d'origine rendue aux dossiers locaux terminés (option restore_branch).
local_restore_branches() {
  local sid=$1 p wd orig st
  [ "$(opt "$sid" .restore_branch)" = true ] || return 0
  for p in $(projects_of "$sid"); do
    st=$(pj "$sid" "$p" .status); wd=$(pj "$sid" "$p" '.workdir // empty'); orig=$(pj "$sid" "$p" '.orig_branch // empty')
    case $st in done|error) ;; *) continue ;; esac
    [ -n "$wd" ] && [ -n "$orig" ] || continue
    git_tracked_dirty "$wd" && continue
    _git -C "$wd" checkout --quiet "$orig" 2>/dev/null && proj_set "$sid" "$p" '.workdir = null'
  done
}

# Suivis enregistrés « à envoyer à la fin » : un job par projet, dès que la session ne tourne plus.
# Sous verrou : la fin du travail (runner) et `follow --when-done` peuvent l'appeler en même temps,
# chaque suivi ne doit partir qu'une fois.
followups_auto() {
  ! breaker_open "$1" || return 0
  with_lock "followups-$1" _followups_auto "$1"
}
_followups_auto() {
  local sid=$1 line p text id
  while IFS=$'\t' read -r p id text; do
    [ -n "$p" ] || continue
    state_set "$sid" '.projects[$p].followups |= map(select(.id != $id))' --arg p "$p" --arg id "$id"
    work_enqueue "$sid" follow "$(jq -rn --arg t "$text" '$t')" "$p" auto >/dev/null
    events_add "$sid" queued "$(t ev.followup_auto "$p")"
  done < <(jq -r '.projects | to_entries[] | .key as $p | (.value.followups // [])[] | select(.auto) | [$p, .id, .text] | @tsv' "$(sdir "$sid")/state.json")
}

# work_enqueue SESSION ACTION TEXTE [PROJETS séparés par des espaces] [manual|auto] — imprime l'id du job.
work_enqueue() {
  local sid=$1 action=$2 text=${3:-} plist=${4:-} origin=${5:-manual} flavor scope pj_json
  local -a pl=()
  # Disjoncteur ouvert : rien d'automatique ; une relance à la main le referme (le compte reste).
  if breaker_open "$sid"; then
    if [ "$origin" = auto ]; then err "$(t err.breaker_open "$sid" "$sid")"; return 1; fi
    state_set "$sid" '.breaker.open = false'
  fi
  flavor=$(session_get "$sid" .flavor)
  read -r -a pl <<<"$plist"
  if [ "${#pl[@]}" -gt 0 ]; then pj_json=$(printf '%s\n' "${pl[@]}" | jq -R . | jq -sc .); else pj_json='[]'; fi
  scope=$(jq -c --argjson only "$pj_json" '[.projects[] | select(($only | length) == 0 or (.name as $n | $only | index($n)))
            | if .kind == "repo" then "repo:" + .name else "dir:" + .path end]' "$(sdir "$sid")/session.json")
  job_enqueue "$sid" "$flavor" "$scope" "$origin" \
    "$(jq -nc --arg a "$action" --arg t "$text" --argjson p "$pj_json" '{action: $a, text: $t, projects: $p}')"
}
