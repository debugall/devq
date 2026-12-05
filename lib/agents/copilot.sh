# shellcheck shell=bash
# GitHub Copilot CLI : sortie texte, outils autorisés un par un (--allow-tool / --deny-tool).

COPILOT_READ_SHELL=(cat ls head tail wc grep find 'git log' 'git show' 'git diff' 'git blame' 'git ls-files')
COPILOT_DENY_SHELL=('git push' 'git remote' 'git config' curl wget ssh scp nc rm)

copilot_run() {
  local cwd=$1 pf=$2 mode=$3 out=$4 d c bin rc
  shift 4
  bin=$(agent_bin copilot)
  local -a args=(--add-dir "$cwd")
  [ -z "${AGENT_MODEL:-}" ] || args+=(--model "$AGENT_MODEL")
  [ -z "${AGENT_RESUME:-}" ] || args+=(--resume "$AGENT_RESUME")
  for d in "$@"; do args+=(--add-dir "$d"); done
  if [ "$mode" != read ] && [ "${AGENT_MODE:-safe}" = yolo ]; then
    args+=(--allow-all-tools)
  else
    for c in "${COPILOT_READ_SHELL[@]}"; do args+=(--allow-tool "shell($c:*)"); done
    for c in "${COPILOT_DENY_SHELL[@]}"; do args+=(--deny-tool "shell($c:*)"); done
    if [ "$mode" = read ]; then args+=(--deny-tool write); else args+=(--allow-tool write); fi
  fi
  agent_extra_args; args+=(${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"})
  args+=(-p "$(cat "$pf")")
  env_scrub
  rc=0
  ( cd "$cwd" && NO_COLOR=1 exec "${ENV_SCRUB[@]}" "$bin" "${args[@]}" < /dev/null ) 2>>"$out/stderr.log" \
    | tee "$out/raw.log" \
    | jq -R -r --unbuffered -f "$DEVQ_ROOT/share/jq/text.jq" || rc=$?
  text_result "$out/raw.log"
  return "$rc"
}

# text_result RAW — la réponse d'un agent texte = toute sa sortie, codes ANSI retirés ; puis ses jetons
# s'il les affiche (sortie ou erreurs) :
#   Codex « tokens used: 12,345 » · Copilot « 12.3k input, 1.2k output » · « … tokens » en général.
text_result() {
  text_tokens "$1" "$(dirname "$1")/stderr.log"
  jq -R -s -r '
    gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") as $t
    | ($t | if length > 600 then .[0:600] + "…" else . end) as $s
    | ["result", ($s | tojson), (if ($t | length) > 600 then ($t | tojson) else "" end)] | join("\t")' "$1"
}

text_tokens() {
  cat "$@" 2>/dev/null | jq -R -s -r '
    def num: gsub("[ ,\u00a0]"; "") | if test("[kK]$") then (.[:-1] | tonumber * 1000)
             elif test("[mM]$") then (.[:-1] | tonumber * 1000000) else tonumber end | floor;
    gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") | ascii_downcase as $t
    | ([$t | scan("tokens? used[: \t\n]*([0-9][0-9, ]*[0-9]|[0-9])") | .[0] | num] | last) as $used
    | [$t | scan("([0-9.]+[km]?) input, ([0-9.]+[km]?) output") | map(num)] as $io
    | if ($io | length) > 0 then {in: ([$io[][0]] | add), out: ([$io[][1]] | add), cache: 0}
      elif $used != null then {in: $used, out: 0, cache: 0}
      else empty end
    | "tokens\t\(tojson)\t"'
}
