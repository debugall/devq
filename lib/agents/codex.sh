# shellcheck shell=bash
# OpenAI Codex CLI (`codex exec`) : sortie texte ; lecture seule par le bac à sable read-only.
# Reprise : `codex exec resume <id>` (l'id de session n'est pas lu sur la sortie texte : reprise si fourni).

codex_run() {
  local cwd=$1 pf=$2 mode=$3 out=$4 d bin rc=0
  shift 4
  bin=$(agent_bin codex)
  local -a args=(exec)
  [ -z "${AGENT_RESUME:-}" ] || args+=(resume "$AGENT_RESUME")
  args+=(--skip-git-repo-check --color never -C "$cwd")
  [ -z "${AGENT_MODEL:-}" ] || args+=(-m "$AGENT_MODEL")
  for d in "$@"; do args+=(--add-dir "$d"); done
  if [ "$mode" = read ]; then args+=(--sandbox read-only)
  elif [ "${AGENT_MODE:-safe}" = yolo ]; then args+=(--dangerously-bypass-approvals-and-sandbox)
  else args+=(--sandbox workspace-write); fi
  agent_extra_args; args+=(${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"})
  args+=("$(cat "$pf")")
  env_scrub
  ( cd "$cwd" && NO_COLOR=1 exec "${ENV_SCRUB[@]}" "$bin" "${args[@]}" < /dev/null ) 2>>"$out/stderr.log" \
    | tee "$out/raw.log" \
    | jq -R -r --unbuffered -f "$DEVQ_ROOT/share/jq/text.jq" || rc=$?
  text_result "$out/raw.log"
  return "$rc"
}
