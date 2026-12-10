# shellcheck shell=bash
# Saveurs `explore` (lecture seule sur des dépôts / dossiers, une réponse) et `ask` (question libre, sans dépôt).

flow_explore() { _flow_answer "$1"; }
flow_ask() { _flow_answer "$1"; }

_flow_answer() {
  local sid=$1 flavor dir pass n i name kind path branch rc=0 sess cost tk prompt_tpl projects_txt=''
  local -a dirs=()
  local action ftext
  action=$(job_get "$RUN_JID" '.action // "run"'); ftext=$(job_get "$RUN_JID" '.text // ""')
  dir=$(sdir "$sid")
  flavor=$(session_get "$sid" .flavor)
  state_set "$sid" '.status = "running" | .started = $now | .ended = null | .error = null | .attention = false | .job = $jid' \
    --arg now "$(now_iso)" --arg jid "$RUN_JID"
  _flow_agent_env "$sid"
  events_add "$sid" start "$(t ev.start "$(t "flavor.$flavor")" "$AGENT")"

  # 1. Préparer les projets : clone géré (dépôt) ou dossier existant.
  if [ "$flavor" = explore ]; then
    runner_step prepare running
    n=$(session_get "$sid" '.projects | length')
    for ((i = 0; i < n; i++)); do
      name=$(session_get "$sid" ".projects[$i].name")
      kind=$(session_get "$sid" ".projects[$i].kind")
      if [ "$kind" = repo ]; then
        branch=$(session_get "$sid" ".projects[$i].branch // \"\"")
        events_add "$sid" git "$(t ev.sync "$name")"
        path=$(clone_sync "$name" 2>>"$dir/git.log") || { runner_fail "$(t err.clone "$name")"; return 1; }
        clone_checkout_readonly "$name" "$branch" 2>>"$dir/git.log" || { runner_fail "$(t err.checkout "$name" "${branch:-default}")"; return 1; }
      else
        path=$(session_get "$sid" ".projects[$i].path")
        [ -d "$path" ] || { runner_fail "$(t err.no_dir "$path")"; return 1; }
      fi
      dirs+=("$path")
      projects_txt+="- $name : $path"$'\n'
    done
    [ "${#dirs[@]}" -gt 0 ] || { runner_fail "$(t err.no_projects)"; return 1; }
    runner_step prepare "done"
  else
    mkdir -p "$dir/scratch"
    dirs=("$dir/scratch")
  fi

  # 2. La passe d'agent, en lecture seule.
  runner_step explore running
  pass=$(pass_new "$sid" "$flavor")
  prompt_tpl=$(prompt_template "$flavor")
  AGENT_RESUME=
  if [ "$action" = follow ]; then
    prompt_tpl=$(prompt_template follow-explore)
    AGENT_RESUME=$(state_get "$sid" '.agent_session // empty')
    events_add "$sid" followup "$ftext"
  fi
  prompt_render "$prompt_tpl" task "$(session_get "$sid" .prompt)" projects "$projects_txt" text "$ftext" > "$pass/prompt.raw"
  prompt_extras "$sid" "$pass/prompt.raw" > "$pass/prompt.md" && rm -f "$pass/prompt.raw"
  [ -z "$PROMPT_ATTACH_DIR" ] || dirs+=("$PROMPT_ATTACH_DIR")
  call_gate "$sid"
  events_add "$sid" pass "$(t ev.pass "$(t "flavor.$flavor")" "${AGENT}${AGENT_MODEL:+ ($AGENT_MODEL)}")"
  agent_run "${dirs[0]}" "$pass/prompt.md" read "$pass" "${dirs[@]:1}" | runner_consume "$sid" "$pass"
  rc=${PIPESTATUS[0]}
  [ "$rc" != 124 ] || call_timed_out "$sid" "$pass"

  sess=$(cat "$pass/session_id" 2>/dev/null || true)
  cost=$(cat "$pass/cost" 2>/dev/null || echo 0)
  tk=$(pass_tokens "$pass")
  jq -n --arg agent "$AGENT" --arg model "${AGENT_MODEL:-}" --argjson rc "$rc" --arg sess "$sess" \
        --argjson cost "${cost:-0}" --arg end "$(now_iso)" --argjson tk "$tk" \
        '{agent: $agent, model: $model, rc: $rc, agent_session: $sess, cost: $cost, tokens: $tk, ended: $end}' > "$pass/meta.json"
  state_set "$sid" "$TOKENS_ADD" --argjson tk "$tk"

  if [ "$rc" != 0 ] || [ -s "$pass/error.txt" ] || [ ! -s "$pass/answer.md" ]; then
    local why
    why=$(head -c 300 "$pass/error.txt" 2>/dev/null || true)
    [ -n "$why" ] || why=$(tail -n 3 "$pass/stderr.log" 2>/dev/null | tr '\n' ' ' | head -c 300 || true)
    runner_fail "$(t err.agent_failed "$rc")${why:+ — $why}"
    return 1
  fi

  runner_step explore "done"
  step_set "$sid" answer "done"
  state_set "$sid" '.status = "answered" | .ended = $now | .answer = $ans | .agent_session = (if $sess != "" then $sess else .agent_session end)
                    | .cost = ((.cost // 0) + $cost) | .attention = false' \
    --arg now "$(now_iso)" --arg ans "${pass#"$dir"/}/answer.md" --arg sess "$sess" --argjson cost "${cost:-0}"
  events_add "$sid" "done" "$(t ev.answered "$(wc -l < "$pass/answer.md" | tr -d ' ')")"
  notify_event "$sid" "done" "$(t ev.answered_short)"
}

# Agent de la session (choisi à la création), sinon celui du .env.
_flow_agent_env() {
  local a m
  a=$(session_get "$1" '.agent // ""'); [ -z "$a" ] || AGENT=$a
  m=$(session_get "$1" '.model // ""'); [ -z "$m" ] || AGENT_MODEL=$m
}

# Un prompt = un cadre livré (share/prompts/NOM.<lang>.md : repère [devq:…], données encadrées par le
# nonce, blocs et lignes que devq relit) + des consignes, à l'emplacement {{instructions}} du cadre.
# Les consignes sont celles de l'espace (devq.d/prompts/NOM.<lang>.md ou NOM.md), sinon celles livrées
# (share/prompts/instructions/). Le cadre n'est pas surchargeable : il suit les mises à jour de devq.

# prompt_custom NOM — chemin des consignes personnalisées de l'espace (vide si aucune).
prompt_custom() {
  local f
  for f in "$WS/devq.d/prompts/$1.$I18N_LANG.md" "$WS/devq.d/prompts/$1.md"; do
    [ ! -f "$f" ] || { printf '%s' "$f"; return 0; }
  done
}

# prompt_is_legacy FICHIER — ancienne personnalisation : un prompt complet (repère en 1re ligne), pas
# des consignes. Toujours utilisée telle quelle, mais elle ne suit plus le cadre.
prompt_is_legacy() { head -n1 "$1" 2>/dev/null | grep -q '^\[devq:'; }

# _prompt_shipped DIR NOM — le fichier livré dans la langue, sinon en français.
_prompt_shipped() {
  local f
  for f in "$DEVQ_ROOT/share/prompts/$1$2.$I18N_LANG.md" "$DEVQ_ROOT/share/prompts/$1$2.fr.md"; do
    [ ! -f "$f" ] || { printf '%s' "$f"; return 0; }
  done
}

# prompt_template NOM — le gabarit assemblé : cadre + consignes.
# prompt_vars NOM — variables que devq remplit pour ce prompt : utilisables telles quelles dans ses consignes.
prompt_vars() {
  local w='task project branch base others context'
  case $1 in
    code) printf '%s' "$w" ;;
    plan) printf '%s feedback' "$w" ;;
    approve) printf '%s plan remark' "$w" ;;
    answer) printf '%s answers' "$w" ;;
    follow|conflict) printf '%s text' "$w" ;;
    fix) printf '%s review' "$w" ;;
    tests) printf '%s scenario failure' "$w" ;;
    review) printf 'task project branch base diff mr' ;;
    diag) printf 'task project branch verifier skill log' ;;
    explore) printf 'task projects' ;;
    ask) printf 'task' ;;
    follow-explore) printf 'task projects text' ;;
  esac
}

prompt_template() {
  local custom frame ins='' f
  custom=$(prompt_custom "$1")
  if [ -n "$custom" ] && prompt_is_legacy "$custom"; then cat "$custom"; return 0; fi
  f=$(_prompt_shipped '' "$1"); [ -n "$f" ] || return 0
  frame=$(cat "$f")
  if [ -n "$custom" ]; then ins=$(cat "$custom")
  else f=$(_prompt_shipped instructions/ "$1"); [ -z "$f" ] || ins=$(cat "$f"); fi
  printf '%s\n' "${frame//"{{instructions}}"/"$ins"}"
}

# prompt_render GABARIT clé valeur… — remplace {{clé}} ; {{standing}} = consignes permanentes de l'espace.
prompt_render() {
  local s=$1; shift
  while [ $# -ge 2 ]; do s=${s//"{{$1}}"/"$2"}; shift 2; done
  local standing=''
  # Les lignes qui commencent par « # » sont des commentaires (le modèle créé par `config prompt standing`).
  [ ! -f "$WS/devq.d/standing.md" ] || standing=$(grep -v '^#' "$WS/devq.d/standing.md" || true)
  s=${s//"{{standing}}"/"$standing"}
  printf '%s\n' "$s"
}
