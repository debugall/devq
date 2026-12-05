# shellcheck shell=bash
# Google Gemini CLI : sortie texte ; lecture seule = mode d'approbation par défaut (aucune écriture
# approuvée en non interactif), écriture = auto_edit, yolo = --yolo.

gemini_run() {
  local cwd=$1 pf=$2 mode=$3 out=$4 d bin rc=0
  shift 4
  bin=$(agent_bin gemini)
  local -a args=()
  [ -z "${AGENT_MODEL:-}" ] || args+=(-m "$AGENT_MODEL")
  [ -z "${AGENT_RESUME:-}" ] || args+=(--resume "$AGENT_RESUME")
  for d in "$@"; do args+=(--include-directories "$d"); done
  if [ "$mode" = read ]; then args+=(--approval-mode default)
  elif [ "${AGENT_MODE:-safe}" = yolo ]; then args+=(--yolo)
  else args+=(--approval-mode auto_edit); fi
  agent_extra_args; args+=(${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"})
  args+=(-p "$(cat "$pf")")
  env_scrub
  ( cd "$cwd" && NO_COLOR=1 exec "${ENV_SCRUB[@]}" "$bin" "${args[@]}" < /dev/null ) 2>>"$out/stderr.log" \
    | tee "$out/raw.log" \
    | jq -R -r --unbuffered -f "$DEVQ_ROOT/share/jq/text.jq" || rc=$?
  text_result "$out/raw.log"
  return "$rc"
}
