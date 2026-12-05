# shellcheck shell=bash
# Façade des forges : le reste du code n'appelle que forge_*, jamais gitlab_* ni github_* directement.
# Formes normalisées : MR = {iid, url, draft, state: opened|merged|closed, target, source}.
#
# forge_select KIND PROJET — fixe FORGE_KIND et FORGE_PROJECT pour les appels suivants.

FORGE_KIND=
FORGE_PROJECT=

# url_host_path URL — imprime « hôte<TAB>chemin » (chemin sans .git), vide si inexploitable.
url_host_path() {
  local u=$1 host path
  case $u in
    file://*|/*) return 1 ;;
    *://*)
      u=${u#*://}; u=${u#*@}
      host=${u%%/*}; host=${host%%:*}
      path=${u#*/} ;;
    *@*:*)
      u=${u#*@}; host=${u%%:*}; path=${u#*:} ;;
    *) return 1 ;;
  esac
  path=${path%.git}; path=${path%/}
  [ -n "$host" ] && [ -n "$path" ] || return 1
  printf '%s\t%s' "$host" "$path"
}

_host_of() { local h=${1#*://}; h=${h%%/*}; printf '%s' "${h%%:*}"; }

# forge_resolve URL [FORGE] [PROJET] — imprime « kind<TAB>projet » ; kind = none si le remote n'est pas
# une forge configurée (la MR est alors sautée, avec la raison).
forge_resolve() {
  local url=$1 kind=${2:-} project=${3:-} hp host path
  if hp=$(url_host_path "$url"); then
    host=${hp%%$'\t'*}; path=${hp#*$'\t'}
    if [ -z "$kind" ]; then
      if [ "$host" = github.com ] || { [ -n "${GITHUB_URL:-}" ] && [ "$host" = "$(_host_of "$GITHUB_URL")" ]; }; then kind=github
      elif [ -n "${GITLAB_URL:-}" ] && [ "$host" = "$(_host_of "$GITLAB_URL")" ]; then kind=gitlab
      else kind=none; fi
    fi
    [ -n "$project" ] || project=$path
  fi
  [ -n "$kind" ] || kind=none
  [ -n "$project" ] || kind=none
  printf '%s\t%s' "$kind" "$project"
}

forge_select() { FORGE_KIND=$1; FORGE_PROJECT=$2; }

# forge_ready — 0 si la forge choisie est utilisable (URL et jeton), sinon message sur stderr.
forge_ready() {
  case $FORGE_KIND in
    gitlab)
      [ -n "${GITLAB_URL:-}" ] || { _ferr "$(t err.forge_url GitLab GITLAB_URL)"; return 1; }
      [ -n "${GITLAB_TOKEN:-}" ] || { _ferr "$(t err.forge_token GITLAB_TOKEN)"; return 1; } ;;
    github)
      [ -n "${GITHUB_TOKEN:-}" ] || { _ferr "$(t err.forge_token GITHUB_TOKEN)"; return 1; } ;;
    *) _ferr "$(t err.forge_none)"; return 1 ;;
  esac
}

_forge() { local fn=$1; shift; "${FORGE_KIND}_$fn" "$@"; }

forge_mr_find() { _forge mr_find "$@"; }            # SOURCE → MR ou vide
forge_mr_create() { _forge mr_create "$@"; }        # SOURCE CIBLE TITRE DESCRIPTION DRAFT(0|1) → MR
forge_mr_get() { _forge mr_get "$@"; }              # IID → MR
forge_mr_ready() { _forge mr_ready "$@"; }          # IID → MR
forge_mr_retarget() { _forge mr_retarget "$@"; }    # IID CIBLE → MR
forge_mr_comment() { _forge mr_comment "$@"; }      # IID TEXTE
forge_list_repos() { _forge list_repos "$@"; }      # GROUPE|ORG → lignes nom<TAB>url<TAB>défaut
forge_user() { _forge user "$@"; }                  # → login

# forge_find_or_create SOURCE CIBLE TITRE DESCRIPTION DRAFT — retrouve la MR ouverte, sinon la crée.
forge_find_or_create() {
  local mr
  mr=$(forge_mr_find "$1") || return 1
  if [ -n "$mr" ]; then
    if [ "$(jq -r .target <<<"$mr")" != "$2" ]; then mr=$(forge_mr_retarget "$(jq -r .iid <<<"$mr")" "$2") || return 1; fi
    printf '%s' "$mr"; return 0
  fi
  forge_mr_create "$@"
}

# _api_fail RÉPONSE — message d'erreur lisible depuis une réponse HTTP.
_api_fail() {
  local code msg
  code=$(http_code "$1")
  msg=$(http_body "$1" | jq -r '(.message // .error // .errors // "") | tostring' 2>/dev/null | head -c 200 || true)
  _ferr "HTTP $code${msg:+ — $(redact "$msg")}"
  return 1
}

# Message brut sur stderr (repris tel quel dans l'état de l'étape).
_ferr() { printf '%s\n' "$*" >&2; }
