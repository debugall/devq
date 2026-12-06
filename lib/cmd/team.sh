# shellcheck shell=bash
# Lot 5 : review d'une MR hors session, webhook entrant, partage d'état entre collègues par git.

# devq review-mr DÉPÔT IID [--post] [--wait] — relit n'importe quelle MR ouverte (lecture seule, une note).
cmd_review_mr() {
  local repo=${1:-} iid=${2:-} post=false wait=0 a mr res def sid jid
  shift 2 2>/dev/null || true
  for a in "$@"; do case $a in --post) post=true ;; --wait) wait=1 ;; *) die "$(t err.bad_option "$a")" ;; esac; done
  [ -n "$repo" ] && [[ $iid =~ ^[0-9]+$ ]] || die "$(t err.review_mr_usage)"
  repo=$(resolve_repo "$repo")
  res=$(forge_resolve "$(repo_field "$repo" url)" "$(repo_field "$repo" forge 2>/dev/null || true)" "$(repo_field "$repo" project 2>/dev/null || true)")
  forge_select "${res%%$'\t'*}" "${res#*$'\t'}"
  forge_ready || exit 2
  mr=$(forge_mr_get "$iid") || die "$(t err.mr "!$iid")"
  # Titre et description de la MR : écrits par son auteur, jamais dans la tâche. Gardés à part, la review
  # les reçoit encadrés comme des données (voir _review_pass).
  def=$(jq -nc --arg r "$repo" --argjson mr "$mr" --argjson post "$post" --argjson env "$(env_overrides_json)" '
    {flavor: "code", review_only: true, prompt: ("Review MR !" + ($mr.iid | tostring) + " (" + $mr.source + " → " + $mr.target + ")"),
     mr_title: ($mr.title // ""), mr_description: ($mr.description // "" | .[0:4000]),
     label: ("review !" + ($mr.iid | tostring)), agent: "", model: "", env: $env, context_repos: [],
     projects: [{name: $r, kind: "repo", branch: $mr.source, base: $mr.target}],
     options: {post_review: $post, push: false, mr: false, questions: false}}')
  sid=$(session_create "$def")
  state_set "$sid" '.projects[$r].mr = $m' --arg r "$repo" --argjson m "$mr"
  printf '%s\n' "$sid" > "$DATA/last"
  jid=$(work_enqueue "$sid" review '' "$repo" manual)
  state_set "$sid" '.status = "queued" | .job = $j' --arg j "$jid"
  daemon_ensure
  ok "$(t msg.launched "$sid")"
  if [ "$wait" = 1 ]; then cmd_logs "$sid" -f --quiet; printf '\n'; cat "$(sdir "$sid")/$(pj "$sid" "$repo" '.last_review // "none"')" 2>/dev/null || true; session_exit_code "$sid"; fi
}

# devq hook < CHARGE_JSON — webhook entrant (GitLab « Note Hook », GitHub « issue_comment »), à brancher
# derrière n'importe quel récepteur HTTP. Un commentaire « /devq <consigne> » sur la MR d'une session
# devient un suivi de cette session : l'agent modifie et pousse la branche. Donc, tout est fermé par
# défaut : secret partagé obligatoire (DEVQ_HOOK_SECRET, que le récepteur passe dans DEVQ_HOOK_TOKEN),
# auteurs autorisés obligatoires (DEVQ_HOOK_USERS), et le dépôt de la charge doit être celui de la session.
cmd_hook() {
  local payload body branch repo_url sid p text f author want got
  payload=$(cat)
  [ -n "${DEVQ_HOOK_SECRET:-}" ] || die "$(t err.hook_no_secret)" 2
  # Empreintes comparées plutôt que les secrets : la durée de la comparaison ne dit rien du secret.
  [ "$(printf '%s' "${DEVQ_HOOK_TOKEN:-}" | sha256)" = "$(printf '%s' "$DEVQ_HOOK_SECRET" | sha256)" ] || die "$(t err.hook_secret)" 2
  [ -n "${DEVQ_HOOK_USERS:-}" ] || die "$(t err.hook_no_users)" 2
  jq -e . <<<"$payload" >/dev/null 2>&1 || die "$(t err.hook_payload)"
  body=$(jq -r '.object_attributes.note // .comment.body // ""' <<<"$payload")
  branch=$(jq -r '.merge_request.source_branch // .pull_request.head.ref // empty' <<<"$payload")
  [[ $body == /devq\ * ]] || { info "$(t msg.hook_ignored)"; return 0; }
  text=${body#/devq }
  [ -n "$branch" ] || die "$(t err.hook_payload)"
  author=$(jq -r '.user.username // .comment.user.login // .sender.login // ""' <<<"$payload")
  _hook_user_ok "$author" || die "$(t err.hook_user "${author:-?}")" 2
  # La session de codage la plus récente dont un projet travaille sur cette branche.
  sid='' p=''
  for f in "$DATA"/sessions/*/state.json; do
    [ -e "$f" ] || continue
    # Une session review-mr lit la même branche mais n'y écrit pas : jamais cible d'un suivi.
    [ "$(jq -r '.review_only // false' "${f%state.json}session.json" 2>/dev/null)" != true ] || continue
    local hit
    hit=$(jq -r --arg b "$branch" '(.projects // {}) | to_entries[] | select(.value.branch == $b) | .key' "$f" | head -n1)
    [ -z "$hit" ] || { sid=$(jq -r .id "$f"); p=$hit; }
  done
  [ -n "$sid" ] || die "$(t err.hook_no_session "$branch")"
  repo_url=$(jq -r '.project.web_url // .repository.html_url // ""' <<<"$payload")
  # Même nom de branche dans un autre dépôt : pas cette session.
  want=$(repo_field "$p" project 2>/dev/null || true)
  [ -n "$want" ] || want=$(_url_project "$(repo_field "$p" url 2>/dev/null || true)")
  got=$(_url_project "$repo_url")
  [ -n "$got" ] && [ "$got" = "$want" ] || die "$(t err.hook_repo "${repo_url:-?}" "$sid")" 2
  events_add "$sid" followup "$(t ev.hook "${repo_url:-?}")"
  work_enqueue "$sid" follow "$text" "$p" auto >/dev/null || return 1
  state_set "$sid" '.status = (if .status == "running" then . else "queued" end)'
  daemon_ensure
  ok "$(t msg.hook_queued "$sid" "$p")"
}

# _hook_user_ok AUTEUR — vrai si AUTEUR est dans DEVQ_HOOK_USERS (liste séparée par des virgules ou des espaces).
_hook_user_ok() {
  local u
  [ -n "$1" ] || return 1
  for u in ${DEVQ_HOOK_USERS//,/ }; do [ "$u" != "$1" ] || return 0; done
  return 1
}

# _url_project URL — le chemin du projet sur la forge, en minuscules : « grp/app » pour
# https://gitlab.test/grp/app, git@gitlab.test:grp/app.git ou ssh://git@host/grp/app.git.
_url_project() {
  local u=${1%/}
  [ -n "$u" ] || return 0
  u=${u%.git}; u=${u#*://}; u=${u#*@}
  if [[ $u == *:* && $u != */*:* ]]; then u=${u#*:}; else u=${u#*/}; fi
  printf '%s' "$u" | tr '[:upper:]' '[:lower:]'
}

# devq share push|pull|ls — état partagé par un dépôt git (DEVQ_SHARE_REMOTE), une branche par personne.
# On publie la définition, l'état et le journal (jamais .env, jamais les dossiers de travail) ;
# les sessions des autres sont lisibles dans .devq/shared/<personne>/ (devq share ls).
cmd_share() {
  local sub=${1:-ls} dir who remote
  remote=${DEVQ_SHARE_REMOTE:-}
  who=${DEVQ_SHARE_NAME:-$(git config --get user.email 2>/dev/null || id -un)}
  who=$(printf '%s' "$who" | tr -c 'A-Za-z0-9._-' '_')
  dir=$DATA/share
  case $sub in
    push)
      [ -n "$remote" ] || die "$(t err.share_remote)"
      _share_repo "$remote" "$dir" || die "$(t err.share_git)"
      _git -C "$dir" checkout --quiet -B "devq/$who" 2>/dev/null
      _git -C "$dir" rm -rq --cached . >/dev/null 2>&1 || true
      find "$dir" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
      local s
      for s in "$DATA"/sessions/S-*; do
        [ -d "$s" ] || continue
        mkdir -p "$dir/$(basename "$s")"
        cp "$s/session.json" "$s/state.json" "$s/events.jsonl" "$dir/$(basename "$s")/" 2>/dev/null || true
        # Les réglages figés peuvent contenir des chemins personnels : retirés.
        jq 'del(.env)' "$s/session.json" > "$dir/$(basename "$s")/session.json"
      done
      _git -C "$dir" add -A
      git_ident
      _git -C "$dir" ${GIT_IDENT[@]+"${GIT_IDENT[@]}"} commit --quiet --allow-empty -m "devq share $(now_iso)" >/dev/null
      _git -C "$dir" push --quiet --force origin "devq/$who" 2>/dev/null || die "$(t err.share_git)"
      ok "$(t msg.share_pushed "$who")" ;;
    pull)
      [ -n "$remote" ] || die "$(t err.share_remote)"
      _share_repo "$remote" "$dir" || die "$(t err.share_git)"
      _git -C "$dir" fetch --quiet --prune origin '+refs/heads/devq/*:refs/remotes/origin/devq/*' 2>/dev/null || die "$(t err.share_git)"
      rm -rf "$DATA/shared"; mkdir -p "$DATA/shared"
      local ref person n=0
      for ref in $(_git -C "$dir" for-each-ref --format='%(refname:short)' refs/remotes/origin/devq/); do
        person=${ref#origin/devq/}
        [ "$person" != "$who" ] || continue
        mkdir -p "$DATA/shared/$person"
        _git -C "$dir" archive "$ref" | tar -x -C "$DATA/shared/$person"
        n=$((n + 1))
      done
      ok "$(t msg.share_pulled "$n")" ;;
    ls)
      local f any=0
      for f in "$DATA"/shared/*/S-*/state.json; do
        [ -e "$f" ] || continue; any=1
        local person; person=$(basename "$(dirname "$(dirname "$f")")")
        jq -r --arg w "$person" '[$w, .id, .status, (.label // "")] | @tsv' "$f" \
          | while IFS=$'\t' read -r w id st lab; do
              printf '%s  %s  %s %s  %s\n' "$(pad "$w" 20)" "$id" "$(status_sym "$st")" "$(pad "$(t "status.$st")" 16)" "$lab"
            done
      done
      [ "$any" = 1 ] || info "$(t msg.share_empty)" ;;
    *) die "$(t err.bad_option "$sub")" ;;
  esac
}

_share_repo() {
  local remote=$1 dir=$2
  if [ ! -d "$dir/.git" ]; then
    rm -rf "$dir"
    _git init --quiet "$dir" && _git -C "$dir" remote add origin "$remote"
  fi
}
