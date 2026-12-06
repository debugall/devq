# shellcheck shell=bash
# GitLab (API v4). Jeton : GITLAB_TOKEN, en-tête PRIVATE-TOKEN. Brouillon = titre préfixé « Draft: ».

gitlab_api() {
  local method=$1 path=$2 body=${3:-}
  http_call "$method" "${GITLAB_URL%/}/api/v4$path" "$body" "PRIVATE-TOKEN: ${GITLAB_TOKEN:-}"
}

_gl_proj() { jq -rn --arg p "$FORGE_PROJECT" '$p | @uri'; }

_gl_norm() {
  jq -c '{iid, url: .web_url, draft: ((.draft // .work_in_progress) // false), target: .target_branch,
          source: .source_branch, title: (.title // ""), description: (.description // ""), state: (if .state == "merged" then "merged" elif .state == "opened" then "opened" else "closed" end)}'
}

gitlab_mr_find() {
  local r src
  src=$(jq -rn --arg s "$1" '$s | @uri')
  r=$(gitlab_api GET "/projects/$(_gl_proj)/merge_requests?state=opened&source_branch=$src")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | jq -c '.[0] // empty' | { read -r m || true; [ -z "${m:-}" ] || _gl_norm <<<"$m"; }
}

gitlab_mr_create() {
  local title=$3 r
  [ "${5:-0}" != 1 ] || title="Draft: $title"
  r=$(gitlab_api POST "/projects/$(_gl_proj)/merge_requests" "$(jq -nc --arg s "$1" --arg t "$2" --arg ti "$title" --arg d "$4" \
       '{source_branch: $s, target_branch: $t, title: $ti, description: $d, remove_source_branch: true}')")
  if [ "$(http_code "$r")" = 409 ]; then gitlab_mr_find "$1"; return; fi
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | _gl_norm
}

gitlab_mr_get() {
  local r
  r=$(gitlab_api GET "/projects/$(_gl_proj)/merge_requests/$1")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | _gl_norm
}

gitlab_mr_ready() {
  local r title
  r=$(gitlab_api GET "/projects/$(_gl_proj)/merge_requests/$1"); http_ok "$r" || { _api_fail "$r"; return 1; }
  title=$(http_body "$r" | jq -r .title | sed -E 's/^(Draft:|\[Draft\]|WIP:)[[:space:]]*//')
  r=$(gitlab_api PUT "/projects/$(_gl_proj)/merge_requests/$1" "$(jq -nc --arg t "$title" '{title: $t}')")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | _gl_norm
}

gitlab_mr_retarget() {
  local r
  r=$(gitlab_api PUT "/projects/$(_gl_proj)/merge_requests/$1" "$(jq -nc --arg t "$2" '{target_branch: $t}')")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | _gl_norm
}

gitlab_mr_comment() {
  local r
  r=$(gitlab_api POST "/projects/$(_gl_proj)/merge_requests/$1/notes" "$(jq -nc --arg b "$2" '{body: $b}')")
  http_ok "$r" || { _api_fail "$r"; return 1; }
}

gitlab_user() {
  local r
  r=$(gitlab_api GET /user); http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | jq -r .username
}

# gitlab_list_repos GROUPE — sous-groupes compris, toutes les pages.
gitlab_list_repos() {
  local page=1 r n g
  g=$(jq -rn --arg g "$1" '$g | @uri')
  while :; do
    r=$(gitlab_api GET "/groups/$g/projects?include_subgroups=true&per_page=100&page=$page&archived=false")
    http_ok "$r" || { _api_fail "$r"; return 1; }
    n=$(http_body "$r" | jq length)
    [ "$n" -gt 0 ] || break
    http_body "$r" | jq -r '.[] | [.path, (.ssh_url_to_repo // .http_url_to_repo), (.default_branch // ""), .path_with_namespace] | @tsv'
    [ "$n" -eq 100 ] || break
    page=$((page + 1))
  done
}
