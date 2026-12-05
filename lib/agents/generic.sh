# shellcheck shell=bash
# N'importe quel CLI : "$AGENT_BIN" $AGENT_ARGS $AGENT_PROMPT_FORM "<prompt>". Sortie texte, pas de reprise.
# Le mode lecture seule n'est garanti que par les arguments choisis par l'utilisateur.

generic_run() {
  local cwd=$1 pf=$2 out=$4 rc=0
  local -a args=() form=()
  [ -n "${AGENT_BIN:-}" ] || die "$(t err.generic_bin)"
  [ -z "${AGENT_ARGS:-}" ] || read -r -a args <<<"$AGENT_ARGS"
  [ -z "${AGENT_PROMPT_FORM:-}" ] || read -r -a form <<<"$AGENT_PROMPT_FORM"
  agent_extra_args; args+=(${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"})
  env_scrub
  ( cd "$cwd" && exec "${ENV_SCRUB[@]}" "$AGENT_BIN" ${args[@]+"${args[@]}"} ${form[@]+"${form[@]}"} "$(cat "$pf")" < /dev/null ) 2>>"$out/stderr.log" \
    | tee "$out/raw.log" \
    | jq -R -r --unbuffered -f "$DEVQ_ROOT/share/jq/text.jq" || rc=$?
  text_result "$out/raw.log"
  return "$rc"
}
