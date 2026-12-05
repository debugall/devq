# shellcheck shell=bash
# Clones gérés par devq : .devq/clones/<dépôt>. Jamais les dossiers de l'utilisateur.

clone_dir() { printf '%s/clones/%s' "$DATA" "$1"; }

# clone_sync NOM — clone au premier usage, sinon fetch. Imprime le dossier.
clone_sync() {
  local name=$1 url dir
  url=$(repo_field "$name" url) || { err "$(t err.unknown_repo "$name")"; return 1; }
  dir=$(clone_dir "$name")
  mkdir -p "$DATA/clones"
  if [ ! -d "$dir/.git" ]; then
    rm -rf "$dir"
    GIT_TERMINAL_PROMPT=0 git clone --quiet "$url" "$dir" >&2 || return 1
  else
    GIT_TERMINAL_PROMPT=0 git -C "$dir" fetch --prune --quiet origin >&2 || return 1
  fi
  printf '%s' "$dir"
}

# clone_default_branch NOM — branche par défaut : repos.conf, sinon HEAD du remote.
clone_default_branch() {
  local name=$1 b
  b=$(repo_field "$name" default 2>/dev/null || true)
  if [ -z "$b" ]; then
    b=$(git -C "$(clone_dir "$name")" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)
    b=${b#origin/}
  fi
  printf '%s' "${b:-main}"
}

# clone_checkout_readonly NOM [BRANCHE] — met le clone sur origin/BRANCHE, détaché, propre.
clone_checkout_readonly() {
  local name=$1 branch=${2:-} dir
  dir=$(clone_dir "$name")
  [ -n "$branch" ] || branch=$(clone_default_branch "$name")
  git -C "$dir" rev-parse --verify --quiet "origin/$branch^{commit}" >/dev/null || {
    err "$(t err.no_branch "$branch" "$name")"; return 1; }
  git -C "$dir" checkout --quiet --force --detach "origin/$branch" >&2 &&
    git -C "$dir" clean -fdq >&2
}
