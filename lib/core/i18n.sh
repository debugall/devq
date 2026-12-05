# shellcheck shell=bash
# Traductions : share/i18n/<lang>.sh remplit le tableau T. `t clé args…` imprime le texte formaté (sans \n).

declare -gA T=()
I18N_LANG=

i18n_load() {
  local lang=${DEVQ_LANG:-}
  if [ -z "$lang" ]; then
    case ${LC_ALL:-${LC_MESSAGES:-${LANG:-}}} in en*) lang=en ;; *) lang=fr ;; esac
  fi
  [ -f "$DEVQ_ROOT/share/i18n/$lang.sh" ] || lang=fr
  [ "$lang" != "$I18N_LANG" ] || return 0
  T=()
  # shellcheck source=/dev/null
  . "$DEVQ_ROOT/share/i18n/$lang.sh"
  I18N_LANG=$lang
}

t() {
  local key=$1; shift
  local fmt=${T[$key]-$key}
  # shellcheck disable=SC2059  # le format vient des fichiers de traduction
  printf -- "$fmt" "$@"
}
