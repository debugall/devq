# shellcheck shell=bash
# GitHub et GitHub Enterprise (REST v3 ; GraphQL pour passer une PR brouillon en prête).

_gh_base() {
  if [ -z "${GITHUB_URL:-}" ] || [ "$(_host_of "$GITHUB_URL")" = github.com ]; then printf 'https://api.github.com'
  else printf '%s/api/v3' "${GITHUB_URL%/}"; fi
}

_gh_graphql_url() {
  if [ -z "${GITHUB_URL:-}" ] || [ "$(_host_of "$GITHUB_URL")" = github.com ]; then printf 'https://api.github.com/graphql'
  else printf '%s/api/graphql' "${GITHUB_URL%/}"; fi
}

github_api() {
  local method=$1 path=$2 body=${3:-}
  http_call "$method" "$(_gh_base)$path" "$body" "Authorization: Bearer ${GITHUB_TOKEN:-}" 'X-GitHub-Api-Version: 2022-11-28'
}

_gh_norm() {
  jq -c '{iid: .number, url: .html_url, draft: (.draft // false), target: .base.ref, source: .head.ref, node_id,
          title: (.title // ""), description: (.body // ""),
          state: (if .merged_at then "merged" elif .state == "open" then "opened" else "closed" end)}'
}

github_mr_find() {
  local r owner=${FORGE_PROJECT%%/*}
  r=$(github_api GET "/repos/$FORGE_PROJECT/pulls?state=open&head=$owner:$1")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | jq -c '.[0] // empty' | { read -r m || true; [ -z "${m:-}" ] || _gh_norm <<<"$m"; }
}

github_mr_create() {
  local r
  r=$(github_api POST "/repos/$FORGE_PROJECT/pulls" "$(jq -nc --arg h "$1" --arg b "$2" --arg t "$3" --arg d "$4" --argjson dr "$([ "${5:-0}" = 1 ] && echo true || echo false)" \
       '{head: $h, base: $b, title: $t, body: $d, draft: $dr}')")
  if [ "$(http_code "$r")" = 422 ]; then github_mr_find "$1"; return; fi
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | _gh_norm
}

github_mr_get() {
  local r
  r=$(github_api GET "/repos/$FORGE_PROJECT/pulls/$1")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | _gh_norm
}

github_mr_ready() {
  local mr node r
  mr=$(github_mr_get "$1") || return 1
  [ "$(jq -r .draft <<<"$mr")" = true ] || { printf '%s' "$mr"; return 0; }
  node=$(jq -r .node_id <<<"$mr")
  r=$(http_call POST "$(_gh_graphql_url)" \
        "$(jq -nc --arg id "$node" '{query: "mutation($id: ID!) { markPullRequestReadyForReview(input: {pullRequestId: $id}) { pullRequest { number } } }", variables: {id: $id}}')" \
        "Authorization: Bearer ${GITHUB_TOKEN:-}")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  github_mr_get "$1"
}

github_mr_retarget() {
  local r
  r=$(github_api PATCH "/repos/$FORGE_PROJECT/pulls/$1" "$(jq -nc --arg b "$2" '{base: $b}')")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | _gh_norm
}

github_mr_comment() {
  local r
  r=$(github_api POST "/repos/$FORGE_PROJECT/issues/$1/comments" "$(jq -nc --arg b "$2" '{body: $b}')")
  http_ok "$r" || { _api_fail "$r"; return 1; }
}

github_user() {
  local r
  r=$(github_api GET /user); http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | jq -r .login
}

# github_list_repos ORGANISATION
github_list_repos() {
  local page=1 r n
  while :; do
    r=$(github_api GET "/orgs/$1/repos?per_page=100&page=$page")
    http_ok "$r" || { _api_fail "$r"; return 1; }
    n=$(http_body "$r" | jq length)
    [ "$n" -gt 0 ] || break
    http_body "$r" | jq -r '.[] | select(.archived | not) | [.name, .ssh_url, (.default_branch // ""), .full_name] | @tsv'
    [ "$n" -eq 100 ] || break
    page=$((page + 1))
  done
}
