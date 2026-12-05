# shellcheck shell=bash
# Jira (API v2) : lecture d'un ticket, jetons &&, recherche, commentaire, transition.
# Cloud : JIRA_EMAIL + JIRA_TOKEN (Basic). Data Center / Server : JIRA_TOKEN seul (Bearer).

jira_configured() { [ -n "${JIRA_URL:-}" ] && [ -n "${JIRA_TOKEN:-}" ]; }

jira_api() {
  local method=$1 path=$2 body=${3:-} auth
  if [ -n "${JIRA_EMAIL:-}" ]; then
    auth="Authorization: Basic $(printf '%s:%s' "$JIRA_EMAIL" "$JIRA_TOKEN" | base64 | tr -d '\n')"
  else
    auth="Authorization: Bearer ${JIRA_TOKEN:-}"
  fi
  http_call "$method" "${JIRA_URL%/}/rest/api/2$path" "$body" "$auth"
}

# jira_issue CLÉ — {key, summary, status, description, tech, url} ; tech = premier commentaire #tech, sans le marqueur.
jira_issue() {
  local key=$1 r marker=${JIRA_TECH_MARKER:-#tech}
  [[ $key =~ ^[A-Z][A-Z0-9_]+-[0-9]+$ ]] || { _ferr "$(t err.jira_key "$key")"; return 1; }
  jira_configured || { _ferr "$(t err.jira_conf)"; return 1; }
  r=$(jira_api GET "/issue/$key?fields=summary,description,status,comment")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | jq -c --arg m "$marker" --arg url "${JIRA_URL%/}/browse/$key" '
    def lower: ascii_downcase;
    {key, url: $url, summary: (.fields.summary // ""), status: (.fields.status.name // ""),
     description: (.fields.description // "" | if type == "string" then . else tostring end),
     tech: ([.fields.comment.comments[]?.body // "" | select(($m != "") and (ltrimstr(" ") | lower | startswith($m | lower)))][0]
            // "" | if $m == "" then "" else (.[($m | length):] | sub("^[ \t]+"; "")) end)}'
}

# jira_context ISSUE_JSON — bloc de contexte mis en tête de la demande (lignes &&> et &&? retirées).
jira_context() {
  jq -r --arg h "$(t jira.context_head)" --arg th "$(t jira.tech_head)" '
    def clean: split("\n") | map(select(test("^\\s*`?&&[>?]") | not)) | join("\n");
    "\($h) \(.key) — \(.summary)\n\(.url)\n\n\(.description | clean)"
    + (if (.tech // "") != "" then "\n\n\($th)\n\(.tech | clean)" else "" end) + "\n\n---"' <<<"$1"
}

# jira_lines ISSUE_JSON PRÉFIXE — lignes « &&> » (demande) ou « &&? » (scénario) ; celles du #tech l'emportent.
jira_lines() {
  jq -r --arg p "$2" '
    def grab($t): $t | split("\n") | map(capture("^\\s*`?&&\\" + $p + "\\s?(?<l>.*?)`?\\s*$").l) ;
    (grab(.tech // "")) as $t | (grab(.description // "")) as $d
    | (if ($t | length) > 0 then $t else $d end) | join("\n")' <<<"$1"
}

# jira_tokens ISSUE_JSON — jetons &&dépôt[:branche][<départ] (description puis #tech, le dernier gagne).
jira_tokens() {
  jq -r '((.description // "") + "\n" + (.tech // "")) | [scan("&&([A-Za-z0-9._*-]+(?::[^\\s<`]+)?(?:<[^\\s`]+)?)")[0]] | .[]' <<<"$1" \
    | awk '!/^[>?]/'
}

# jira_branch ISSUE_JSON — feature/CLÉ-titre-en-minuscules
jira_branch() {
  jq -r '"feature/" + .key + "-" + (.summary | ascii_downcase | gsub("[àâäÀÂÄ]"; "a") | gsub("[éèêëÉÈÊË]"; "e") | gsub("[îïÎÏ]"; "i")
         | gsub("[ôöÔÖ]"; "o") | gsub("[ùûüÙÛÜ]"; "u") | gsub("[çÇ]"; "c") | gsub("[^a-z0-9]+"; "-") | gsub("^-|-$"; "") | .[0:40] | sub("-$"; ""))' <<<"$1"
}

# jira_my_issues — tickets non terminés assignés à l'utilisateur : clé<TAB>statut<TAB>titre
jira_my_issues() {
  local r jql
  jql=$(jq -rn '"assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC" | @uri')
  r=$(jira_api GET "/search?jql=$jql&fields=summary,status&maxResults=50")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  http_body "$r" | jq -r '.issues[] | [.key, .fields.status.name, .fields.summary] | @tsv'
}

jira_comment() {
  local r
  r=$(jira_api POST "/issue/$1/comment" "$(jq -nc --arg b "$2" '{body: $b}')")
  http_ok "$r" || { _api_fail "$r"; return 1; }
}

# jira_to_review CLÉ — transition vers un statut « review / revue » si Jira la propose. 0 = faite.
jira_to_review() {
  local r id
  r=$(jira_api GET "/issue/$1/transitions")
  http_ok "$r" || { _api_fail "$r"; return 1; }
  id=$(http_body "$r" | jq -r '[.transitions[] | select((.name + " " + (.to.name // "")) | ascii_downcase | test("review|revue|relecture"))][0].id // empty')
  [ -n "$id" ] || return 2
  r=$(jira_api POST "/issue/$1/transitions" "$(jq -nc --arg id "$id" '{transition: {id: $id}}')")
  http_ok "$r" || { _api_fail "$r"; return 1; }
}

# jira_key_in TEXTE — première clé de ticket (PROJ-123) trouvée.
jira_key_in() { grep -oE '[A-Z][A-Z0-9_]+-[0-9]+' <<<"$1" | head -n1; }
