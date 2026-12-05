# shellcheck shell=bash
# Claude Code : stream-json, reprise --resume, lecture seule par liste d'outils.

CLAUDE_READ_TOOLS='Read,Glob,Grep,LS,Bash(git log:*),Bash(git show:*),Bash(git diff:*),Bash(git blame:*),Bash(git ls-files:*),Bash(ls:*),Bash(wc:*)'
CLAUDE_WRITE_DENY='WebFetch,WebSearch,Bash(git push:*),Bash(git remote:*),Bash(git config:*),Bash(curl:*),Bash(wget:*),Bash(ssh:*),Bash(scp:*),Bash(nc:*)'

claude_run() {
  local cwd=$1 pf=$2 mode=$3 out=$4 d bin
  shift 4
  bin=$(agent_bin claude)
  local -a args=(-p "$(cat "$pf")" --output-format stream-json --verbose)
  [ -z "${AGENT_MODEL:-}" ] || args+=(--model "$AGENT_MODEL")
  [ -z "${AGENT_RESUME:-}" ] || args+=(--resume "$AGENT_RESUME")
  [[ ! ${AGENT_MAX_TURNS:-} =~ ^[1-9][0-9]*$ ]] || args+=(--max-turns "$AGENT_MAX_TURNS")
  for d in "$@"; do args+=(--add-dir "$d"); done
  if [ "$mode" = read ]; then
    args+=(--permission-mode default --allowedTools "$CLAUDE_READ_TOOLS"
           --disallowedTools "Write,Edit,MultiEdit,NotebookEdit,$CLAUDE_WRITE_DENY")
  elif [ "${AGENT_MODE:-safe}" = yolo ]; then
    args+=(--dangerously-skip-permissions)
  else
    args+=(--permission-mode acceptEdits --disallowedTools "$CLAUDE_WRITE_DENY")
  fi
  agent_extra_args; args+=(${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"})
  env_scrub
  ( cd "$cwd" && exec "${ENV_SCRUB[@]}" "$bin" "${args[@]}" < /dev/null ) 2>>"$out/stderr.log" \
    | tee "$out/raw.log" \
    | jq -R -r --unbuffered -f "$DEVQ_ROOT/share/jq/claude.jq"
}
