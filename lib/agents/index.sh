# shellcheck shell=bash
# Façade des agents : le reste du code n'appelle que ces fonctions.
#
# agent_run CWD PROMPT_FILE MODE OUT_DIR [DOSSIER_EN_PLUS…]
#   MODE : read (lecture seule) | write. AGENT_RESUME=<id> reprend une session d'agent.
#   Écrit le flux brut dans OUT_DIR/raw.log, les erreurs dans OUT_DIR/stderr.log, et imprime des
#   événements normalisés « type<TAB>message JSON<TAB>texte complet JSON|vide » (voir share/jq/claude.jq).
#   Code de sortie = celui de l'agent.

AGENTS_SUPPORTED=(claude copilot codex gemini generic)

agent_known() { local a; for a in "${AGENTS_SUPPORTED[@]}"; do [ "$a" != "$1" ] || return 0; done; return 1; }

# agent_bin [AGENT] — binaire à lancer
agent_bin() {
  local a=${1:-$AGENT}
  if [ -n "${AGENT_BIN:-}" ]; then printf '%s' "$AGENT_BIN"; return 0; fi
  case $a in claude|copilot|codex|gemini) printf '%s' "$a" ;; *) printf '' ;; esac
}

agent_version() {
  local bin
  bin=$(agent_bin "${1:-$AGENT}")
  [ -n "$bin" ] && command -v "$bin" >/dev/null 2>&1 || return 1
  "$bin" --version 2>/dev/null | head -n1
}

agent_run() {
  agent_known "$AGENT" || die "$(t err.unknown_agent "$AGENT")"
  mkdir -p "$4"
  "${AGENT}_run" "$@"
}

# Arguments supplémentaires de l'utilisateur, découpés aux espaces (pas d'évaluation).
agent_extra_args() {
  EXTRA_ARGS=()
  [ -z "${AGENT_EXTRA_ARGS:-}" ] || read -r -a EXTRA_ARGS <<<"$AGENT_EXTRA_ARGS"
}
