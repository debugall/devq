# shellcheck shell=bash
# Dossiers de travail : un worktree par projet de session (saveur code), ou le dossier de l'utilisateur
# (saveur local). Commit, push, diff et indicateurs. devq commite et pousse ; l'agent, jamais.

_git() { GIT_TERMINAL_PROMPT=0 git "$@"; }

# Identité de commit : celle de l'utilisateur, sinon DEVQ_GIT_NAME / DEVQ_GIT_EMAIL, sinon « devq ».
git_ident() {
  GIT_IDENT=()
  git config --get user.name >/dev/null 2>&1 || GIT_IDENT+=(-c "user.name=${DEVQ_GIT_NAME:-devq}")
  git config --get user.email >/dev/null 2>&1 || GIT_IDENT+=(-c "user.email=${DEVQ_GIT_EMAIL:-devq@localhost}")
}

work_dir() { printf '%s/work/%s/%s' "$DATA" "$1" "$2"; }

# wt_prepare SESSION DÉPÔT BRANCHE DÉPART — worktree prêt sur BRANCHE ; imprime son chemin.
# Branche locale existante → reprise ; sur origin → suivie ; sinon créée depuis origin/DÉPART.
wt_prepare() {
  local sid=$1 name=$2 branch=$3 base=$4 detach=${5:-0} clone dir
  clone=$(clone_dir "$name"); dir=$(work_dir "$sid" "$name")
  if [ -d "$dir" ] && _git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then printf '%s' "$dir"; return 0; fi
  mkdir -p "$(dirname "$dir")"
  _git -C "$clone" worktree prune
  _git -C "$clone" rev-parse --verify --quiet "origin/$base^{commit}" >/dev/null || { err "$(t err.no_branch "$base" "$name")"; return 1; }
  # Lecture seule (review-mr) : copie détachée de la branche distante, même si une autre session l'a extraite.
  if [ "$detach" = 1 ]; then
    _git -C "$clone" rev-parse --verify --quiet "origin/$branch^{commit}" >/dev/null || { err "$(t err.no_branch "$branch" "$name")"; return 1; }
    _git -C "$clone" worktree add --quiet --detach "$dir" "origin/$branch" >&2 || return 1
  elif _git -C "$clone" show-ref --verify --quiet "refs/heads/$branch"; then
    _git -C "$clone" worktree add --quiet "$dir" "$branch" >&2 || { err "$(t err.branch_busy "$branch")"; return 1; }
  elif _git -C "$clone" rev-parse --verify --quiet "origin/$branch^{commit}" >/dev/null; then
    _git -C "$clone" worktree add --quiet -b "$branch" "$dir" "origin/$branch" >&2 || return 1
  else
    _git -C "$clone" worktree add --quiet --no-track -b "$branch" "$dir" "origin/$base" >&2 || return 1
  fi
  _git_exclude_internal "$dir"
  printf '%s' "$dir"
}

# wt_base SESSION DÉPÔT DÉPART — worktree détaché sur origin/DÉPART (côté « base » des vérificateurs).
wt_base() {
  local sid=$1 name=$2 base=$3 clone dir
  clone=$(clone_dir "$name"); dir=$(work_dir "$sid" ".base-$name")
  if [ ! -d "$dir" ]; then
    _git -C "$clone" worktree prune
    _git -C "$clone" worktree add --quiet --detach "$dir" "origin/$base" >&2 || return 1
  else
    _git -C "$dir" checkout --quiet --force --detach "origin/$base" >&2 && _git -C "$dir" clean -fdq >&2
  fi
  printf '%s' "$dir"
}

wt_remove() {
  local sid=$1 name=$2
  _git -C "$(clone_dir "$name")" worktree remove --force "$(work_dir "$sid" "$name")" >/dev/null 2>&1 || true
  _git -C "$(clone_dir "$name")" worktree remove --force "$(work_dir "$sid" ".base-$name")" >/dev/null 2>&1 || true
}

# Le dossier interne (consignes, dépôts liés) n'apparaît jamais dans git status.
_git_exclude_internal() {
  local ex
  ex=$(_git -C "$1" rev-parse --git-common-dir 2>/dev/null)/info/exclude
  [[ $ex == /* ]] || ex=$1/$ex
  mkdir -p "$(dirname "$ex")"
  grep -qxF '.devq-internal/' "$ex" 2>/dev/null || printf '.devq-internal/\n' >> "$ex"
}

git_head() { _git -C "$1" rev-parse HEAD 2>/dev/null; }
git_dirty() { [ -n "$(_git -C "$1" status --porcelain --untracked-files=normal 2>/dev/null)" ]; }
git_tracked_dirty() { [ -n "$(_git -C "$1" status --porcelain --untracked-files=no 2>/dev/null)" ]; }
git_current_branch() { _git -C "$1" symbolic-ref --short -q HEAD 2>/dev/null; }

# git_ahead DOSSIER RÉF_BASE — nombre de commits de la branche absents de la base.
git_ahead() { _git -C "$1" rev-list --count "$2..HEAD" 2>/dev/null || echo 0; }

# git_commit_all DOSSIER MESSAGE [HEAD_AVANT] — reprend les commits de l'agent (reset --soft) dans un
# commit de devq. Code 3 = rien à commiter. Les fichiers non suivis listés dans DOSSIER/.devq-internal/untracked-before
# (présents avant la passe, saveur local) ne sont jamais ajoutés.
git_commit_all() {
  local dir=$1 msg=$2 before=${3:-} f
  if [ -n "$before" ] && [ "$(git_head "$dir")" != "$before" ]; then _git -C "$dir" reset --quiet --soft "$before"; fi
  _git -C "$dir" add -A
  if [ -f "$dir/.devq-internal/untracked-before" ]; then
    while IFS= read -r f; do [ -z "$f" ] || _git -C "$dir" reset --quiet -- "$f" 2>/dev/null || true; done < "$dir/.devq-internal/untracked-before"
  fi
  _git -C "$dir" diff --cached --quiet && return 3
  git_ident
  msg=$(_commit_msg_clean "$msg")
  _git -C "$dir" ${GIT_IDENT[@]+"${GIT_IDENT[@]}"} commit --quiet --no-verify -m "$msg" >&2
}

# Retire les trailers interdits (COMMIT_TRAILERS_FORBIDDEN, séparés par « ; »).
_commit_msg_clean() {
  local msg=$1 t
  local IFS=';'
  for t in ${COMMIT_TRAILERS_FORBIDDEN:-Co-authored-by: Copilot}; do
    [ -z "$t" ] || msg=$(grep -viF -- "$t" <<<"$msg" || true)
  done
  printf '%s' "$msg"
}

# git_push DOSSIER BRANCHE [force]
git_push() {
  local dir=$1 branch=$2 force=${3:-}
  local -a args=(push --quiet -u origin "$branch")
  [ -z "$force" ] || args+=(--force-with-lease)
  _git -C "$dir" "${args[@]}" >&2
}

git_diff() { _git -C "$1" diff "$2...HEAD"; }

# git_stats DOSSIER RÉF_BASE — JSON {files, add, del, tests, deps}
git_stats() {
  local dir=$1 base=$2
  _git -C "$dir" diff --numstat "$base...HEAD" 2>/dev/null | awk -F '\t' '
    { files++; if ($1 != "-") add += $1; if ($2 != "-") del += $2
      p = tolower($3)
      if (p ~ /(^|\/)(tests?|__tests__|spec)\// || p ~ /(_test\.go|_test\.py|\.test\.[jt]sx?|\.spec\.[jt]sx?|test_[^\/]*\.py|tests?\.php|test\.java)$/) tests++
      if (p ~ /(^|\/)(package\.json|composer\.json|go\.mod|requirements[^\/]*\.txt|pyproject\.toml|pom\.xml|build\.gradle|cargo\.toml|gemfile)$/) deps++ }
    END { printf "{\"files\":%d,\"add\":%d,\"del\":%d,\"tests\":%d,\"deps\":%d}\n", files, add, del, tests, deps }'
}

# git_origin_url DOSSIER
git_origin_url() { _git -C "$1" remote get-url origin 2>/dev/null; }
