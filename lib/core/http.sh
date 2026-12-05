# shellcheck shell=bash
# HTTP (forges, Jira, webhooks) par curl. DEVQ_CURL remplace curl (les tests y mettent une fausse forge).
# Les jetons passent en en-têtes, jamais dans l'URL ni dans les journaux, ni dans les arguments de curl
# (visibles de tous par `ps`) : les en-têtes sont lus dans un fichier temporaire en droits 600.

# http_call MÉTHODE URL [CORPS_JSON] [en-tête…] — imprime « CODE\nCORPS ». Code 000 = injoignable.
http_call() {
  local method=$1 url=$2 body=${3:-} tmp code hdr
  shift 3 2>/dev/null || shift $#
  local -a args=(-sS -m "${DEVQ_HTTP_TIMEOUT:-20}" -X "$method" -o /dev/stdout -w '\n%{http_code}' -H 'Accept: application/json')
  if [ $# -gt 0 ]; then
    hdr=$(umask 077; mktemp "${TMPDIR:-/tmp}/devq-hdr.XXXXXX")
    printf '%s\n' "$@" > "$hdr"
    args+=(-H "@$hdr")
  fi
  [ -z "${DEVQ_CA_BUNDLE:-}" ] || args+=(--cacert "$DEVQ_CA_BUNDLE")
  if [ -n "$body" ]; then
    tmp=$(mktemp "${TMPDIR:-/tmp}/devq-http.XXXXXX")
    printf '%s' "$body" > "$tmp"
    args+=(-H 'Content-Type: application/json' --data-binary "@$tmp")
  fi
  local out
  out=$("${DEVQ_CURL:-curl}" "${args[@]}" "$url" 2>/dev/null) || true
  [ -z "${tmp:-}" ] || rm -f "$tmp"
  [ -z "${hdr:-}" ] || rm -f "$hdr"
  code=${out##*$'\n'}
  [[ $code =~ ^[0-9]{3}$ ]] || { code=000; out=$'\n000'; }
  printf '%s\n%s' "$code" "${out%$'\n'*}"
}

# http_code RÉPONSE / http_body RÉPONSE
http_code() { printf '%s' "${1%%$'\n'*}"; }
http_body() { printf '%s' "${1#*$'\n'}"; }
http_ok() { [[ $(http_code "$1") == 2* ]]; }

# redact TEXTE — masque les jetons connus (valeurs chargées et motifs usuels).
redact() {
  local s=$1 v k
  for k in "${DEVQ_SECRET_VARS[@]}"; do
    v=${!k:-}
    [ "${#v}" -lt 6 ] || s=${s//"$v"/***}
  done
  printf '%s' "$s" | sed -E 's/(glpat-|ghp_|github_pat_|gho_)[A-Za-z0-9_-]+/\1***/g'
}
