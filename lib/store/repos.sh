# shellcheck shell=bash
# Dépôts connus : devq.d/repos.conf, format INI.
#   [api-billing]
#   url     = git@gitlab.example.com:finance/api-billing.git
#   forge   = gitlab        (déduit de l'URL si absent)
#   default = develop       (branche par défaut ; vide = HEAD du remote)
#   group   = finance

repos_file() { printf '%s/devq.d/repos.conf' "$WS"; }

# repos_list — une ligne par dépôt : nom<TAB>url<TAB>forge<TAB>default<TAB>group<TAB>project (chemin sur la forge)
repos_list() {
  local f
  f=$(repos_file)
  [ -f "$f" ] || return 0
  awk '
    function flush() { if (name != "") printf "%s\t%s\t%s\t%s\t%s\t%s\n", name, v["url"], v["forge"], v["default"], v["group"], v["project"] }
    /^[[:space:]]*[#;]/ || /^[[:space:]]*$/ { next }
    /^[[:space:]]*\[.*\][[:space:]]*$/ {
      flush(); name = $0; gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", name); delete v; next }
    {
      k = $0; sub(/=.*/, "", k); gsub(/[[:space:]]/, "", k)
      val = $0; sub(/^[^=]*=/, "", val); sub(/[[:space:]]+#.*$/, "", val); gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
      v[k] = val
    }
    END { flush() }' "$f"
}

# repo_field NOM CHAMP — url | forge | default | group | project
repo_field() {
  local name=$1 field=$2 col
  case $field in url) col=2 ;; forge) col=3 ;; default) col=4 ;; group) col=5 ;; project) col=6 ;; *) return 1 ;; esac
  repos_list | awk -F '\t' -v n="$name" -v c="$col" '$1 == n { print $c; found = 1 } END { exit !found }'
}

repo_exists() { repos_list | cut -f1 | grep -qxF -- "$1"; }

# repo_match MOT — dépôts dont le nom contient MOT (pour les jetons &&mot), un par ligne.
repo_match() { repos_list | cut -f1 | grep -iF -- "$1" || true; }

forge_from_url() {
  case $1 in
    file://*|/*) printf none ;;
    *github.com[:/]*) printf 'github' ;;
    *) if [ -n "${GITHUB_URL:-}" ] && [[ $1 == *"${GITHUB_URL#*://}"* ]]; then printf 'github'; else printf 'gitlab'; fi ;;
  esac
}

# repo_add NOM URL [DÉFAUT] [GROUPE] [FORGE] [PROJET]
repo_add() {
  local name=$1 url=$2 def=${3:-} group=${4:-} forge=${5:-} project=${6:-} f
  f=$(repos_file)
  mkdir -p "$(dirname "$f")"
  [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || die "$(t err.bad_repo_name "$name")"
  ! repo_exists "$name" || die "$(t err.repo_exists "$name")"
  {
    printf '\n[%s]\nurl     = %s\nforge   = %s\n' "$name" "$url" "${forge:-$(forge_from_url "$url")}"
    [ -z "$project" ] || printf 'project = %s\n' "$project"
    [ -z "$def" ] || printf 'default = %s\n' "$def"
    [ -z "$group" ] || printf 'group   = %s\n' "$group"
  } >> "$f"
}
