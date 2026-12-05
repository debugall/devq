# shellcheck shell=bash
# Couleurs, symboles (Unicode ou ASCII), largeur du terminal.

term_init() {
  local color=1
  if [ -n "${NO_COLOR:-}" ] || [ "${DEVQ_COLOR:-auto}" = never ] || { [ "${DEVQ_COLOR:-auto}" = auto ] && [ ! -t 2 ]; }; then
    color=0
  fi
  [ "${DEVQ_COLOR:-auto}" != always ] || color=1
  if [ "$color" = 1 ]; then
    C_OK=$'\e[32m'; C_ERR=$'\e[31m'; C_WARN=$'\e[33m'; C_RUN=$'\e[36m'; C_DIM=$'\e[2m'
    C_B=$'\e[1m'; C_REV=$'\e[7m'; C_OFF=$'\e[0m'
  else
    C_OK=; C_ERR=; C_WARN=; C_RUN=; C_DIM=; C_B=; C_REV=; C_OFF=
  fi
  if [ -n "${DEVQ_ASCII:-}" ] || ! [[ ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} =~ [Uu][Tt][Ff]-?8 ]]; then
    S_OK='[ok]'; S_ERR='[x]'; S_WARN='[!]'; S_RUN='[~]'; S_YOU='[?]'; S_TODO='[ ]'; S_COND='[.]'
    S_INFO='-'; S_STOP='[#]'; S_QUEUE='[..]'; S_END='(o)'; S_ARROW='>'; S_EDIT='*'; S_READ='.'
    S_THINK='~'; S_MSG='>'; S_BASH='$'; S_RAIL_DONE='=='; S_RAIL_TODO='..'; S_HR='-'; S_PTR='>'
    S_CHK='[x]'; S_UNCHK='[ ]'; S_ASCII=1
  else
    S_OK='✔'; S_ERR='✗'; S_WARN='⚠'; S_RUN='⟳'; S_YOU='◆'; S_TODO='○'; S_COND='◌'
    S_INFO='·'; S_STOP='■'; S_QUEUE='⏳'; S_END='◎'; S_ARROW='▶'; S_EDIT='✎'; S_READ='⚙'
    S_THINK='∴'; S_MSG='›'; S_BASH='$'; S_RAIL_DONE='━━'; S_RAIL_TODO='┄┄'; S_HR='─'; S_PTR='▸'
    S_CHK='[x]'; S_UNCHK='[ ]'; S_ASCII=
  fi
}

# Capacités du terminal, en amélioration progressive (jamais requises) :
#   TERM_LINKS    liens cliquables OSC 8 (Ghostty, kitty, WezTerm, iTerm2, VS Code)
#   TERM_PROGRESS progression dans l'onglet OSC 9;4 (Ghostty, WezTerm) — ailleurs, OSC 9 serait une notification
term_caps() {
  TERM_LINKS=0 TERM_PROGRESS=0
  case "${TERM_PROGRAM:-}:${TERM:-}" in
    ghostty:*|*:xterm-ghostty|WezTerm:*) TERM_LINKS=1 TERM_PROGRESS=1 ;;
    iTerm.app:*|vscode:*|*:xterm-kitty) TERM_LINKS=1 ;;
  esac
  [ "${DEVQ_TERM_LINKS:-}" = "" ] || TERM_LINKS=$DEVQ_TERM_LINKS
}

# term_link URL TEXTE — lien cliquable si le terminal sait faire, sinon le texte seul.
term_link() {
  if [ "${TERM_LINKS:-0}" = 1 ] && [ -n "$1" ]; then printf '\e]8;;%s\a%s\e]8;;\a' "$1" "$2"; else printf '%s' "$2"; fi
}

term_cols() {
  local c=${COLUMNS:-} sz
  # Dans $(…), tput ne voit plus le terminal (sortie capturée) : on interroge /dev/tty.
  if [ -z "$c" ] && sz=$(stty size 2>/dev/null < /dev/tty); then c=${sz#* }; fi
  [ -n "$c" ] || c=$(tput cols 2>/dev/null || echo 100)
  [ "$c" -gt 20 ] 2>/dev/null || c=100
  printf '%s' "$c"
}

term_rows() {
  local r=${LINES:-} sz
  if [ -z "$r" ] && sz=$(stty size 2>/dev/null < /dev/tty); then r=${sz% *}; fi
  [ -n "$r" ] || r=$(tput lines 2>/dev/null || echo 40)
  [ "$r" -gt 5 ] 2>/dev/null || r=40
  printf '%s' "$r"
}

# hr [LARGEUR] — ligne horizontale
hr() {
  local w=${1:-$(term_cols)} line
  printf -v line '%*s' "$w" ''
  printf '%s%s%s\n' "$C_DIM" "${line// /$S_HR}" "$C_OFF"
}

# trunc TEXTE LARGEUR — coupe proprement (caractères, pas octets)
trunc() {
  local s=$1 w=$2
  s=${s//$'\n'/ }
  if [ "${#s}" -gt "$w" ]; then printf '%s…' "${s:0:$((w - 1))}"; else printf '%s' "$s"; fi
}

# pad TEXTE LARGEUR — tronque et complète à droite
pad() {
  local s
  s=$(trunc "$1" "$2")
  printf '%s%*s' "$s" $(($2 - ${#s})) ''
}

is_tty() { [ -t 0 ] && [ -t 1 ]; }

# open_url URL — ouvre dans le navigateur (DEVQ_OPEN : commande à utiliser à la place).
open_url() {
  local cmd=${DEVQ_OPEN:-}
  if [ -z "$cmd" ]; then
    if command -v open >/dev/null 2>&1 && [ "$(uname)" = Darwin ]; then cmd=open
    elif command -v xdg-open >/dev/null 2>&1; then cmd=xdg-open
    else warn "$(t err.no_opener "$1")"; return 1; fi
  fi
  "$cmd" "$1" >/dev/null 2>&1 </dev/null
}

# page — recopie l'entrée dans un pager si on est dans un terminal (less : défile avec ↑ ↓, espace,
# b, / pour chercher, q pour quitter ; quitte tout seul si le texte tient dans l'écran).
# DEVQ_NO_PAGER=1 : jamais de pager.
page() {
  # Seule la sortie compte : l'entrée est le tuyau qui amène le texte.
  if [ ! -t 1 ] || [ -n "${DEVQ_NO_PAGER:-}" ]; then cat; return; fi
  local opts=-RFX
  # Molette de la souris (less ≥ 551 ; plus ancien : l'option est inconnue, on s'en passe).
  if [ -z "${PAGER:-}" ] && [ "$(less -V 2>/dev/null | sed -n '1s/^less \([0-9]*\).*/\1/p')" -ge 551 ] 2>/dev/null; then
    opts+=' --mouse --wheel-lines=3'
  fi
  LESS=${LESS:-$opts} ${PAGER:-less}
}

# Symbole + couleur d'un statut de session / d'étape.
status_sym() {
  case $1 in
    done|answered|validated) printf '%s%s%s' "$C_OK" "$S_OK" "$C_OFF" ;;
    running) printf '%s%s%s' "$C_RUN" "$S_RUN" "$C_OFF" ;;
    queued) printf '%s%s%s' "$C_DIM" "$S_QUEUE" "$C_OFF" ;;
    asked|plan_ready|attention) printf '%s%s%s' "$C_WARN" "$S_YOU" "$C_OFF" ;;
    error|failed) printf '%s%s%s' "$C_ERR" "$S_ERR" "$C_OFF" ;;
    stopped) printf '%s%s%s' "$C_DIM" "$S_STOP" "$C_OFF" ;;
    created|saved) printf '%s%s%s' "$C_DIM" "$S_TODO" "$C_OFF" ;;
    *) printf '%s%s%s' "$C_DIM" "$S_TODO" "$C_OFF" ;;
  esac
}

status_color() {
  case $1 in
    done|answered|validated) printf '%s' "$C_OK" ;;
    running) printf '%s' "$C_RUN" ;;
    asked|plan_ready) printf '%s' "$C_WARN" ;;
    error|failed) printf '%s' "$C_ERR" ;;
    *) printf '%s' "$C_DIM" ;;
  esac
}
