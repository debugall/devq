# shellcheck shell=bash
# Passe d'agent sur un projet : prompt rendu, reprise de la session d'agent, budget, événements, blocs balisés.
#
# pass_agent SESSION PROJET TYPE MODE CWD RESUME(0|1) [DOSSIER_EN_PLUS…]
#   Le prompt est dans $PASS_PROMPT (fichier). Fixe PASS_DIR, PASS_TEXT (réponse sans blocs).
#   Code 0 = passe réussie ; 1 = échec de l'agent ; 4 = budget dépassé.
#   Si l'agent a posé des questions : PASS_DIR/questions.json existe.

PASS_DIR=
PASS_PROMPT=
PASS_TEXT=

pass_agent() {
  local sid=$1 p=$2 kind=$3 mode=$4 cwd=$5 resume=$6 rc sess cost nonce tk
  shift 6
  if ! budget_ok; then return 4; fi
  PASS_DIR=$(pass_new "$sid" "$kind${p:+-$p}")
  prompt_extras "$sid" "$PASS_PROMPT" > "$PASS_DIR/prompt.md"
  [ -z "$PROMPT_ATTACH_DIR" ] || set -- "$@" "$PROMPT_ATTACH_DIR"
  AGENT_RESUME=
  if [ "$resume" = 1 ]; then
    AGENT_RESUME=$(pj "$sid" "$p" '.agent_session // empty')
    [ -n "$AGENT_RESUME" ] || AGENT_RESUME=$(session_get "$sid" '.resume_agent_session // empty')
  fi
  EV_PROJ=$p
  call_gate "$sid"
  events_add "$sid" pass "$(t ev.pass_kind "$(t "pass.$kind")" "$p" "${AGENT}${AGENT_MODEL:+ ($AGENT_MODEL)}")"
  rc=0
  agent_run "$cwd" "$PASS_DIR/prompt.md" "$mode" "$PASS_DIR" "$@" | runner_consume "$sid" "$PASS_DIR" || rc=$?
  [ "$rc" != 124 ] || call_timed_out "$sid" "$PASS_DIR"
  sess=$(cat "$PASS_DIR/session_id" 2>/dev/null || true)
  cost=$(cat "$PASS_DIR/cost" 2>/dev/null || echo 0)
  [[ $cost =~ ^[0-9.]+$ ]] || cost=0
  tk=$(pass_tokens "$PASS_DIR")
  jq -n --arg agent "$AGENT" --arg model "${AGENT_MODEL:-}" --argjson rc "$rc" --arg sess "$sess" --argjson cost "$cost" \
        --arg end "$(now_iso)" --arg kind "$kind" --arg p "$p" --arg sid "$sid" --argjson tk "$tk" \
        '{session: $sid, project: $p, kind: $kind, agent: $agent, model: $model, rc: $rc, agent_session: $sess, cost: $cost, tokens: $tk, ended: $end}' \
        > "$PASS_DIR/meta.json"
  state_set "$sid" ".cost = ((.cost // 0) + \$c) | $TOKENS_ADD" --argjson c "$cost" --argjson tk "$tk"
  # Les passes de relecture tournent dans leur propre session : elles ne remplacent pas celle du codage.
  if [ -n "$sess" ] && [ -n "$p" ] && [ "$kind" != review ]; then proj_set "$sid" "$p" '.agent_session = $s' --arg s "$sess"; fi
  touch "$PASS_DIR/answer.md"
  nonce=$(nonce_for "$sid")
  PASS_TEXT=$(block_remove "$PASS_DIR/answer.md" QUESTIONS "$nonce")
  local q
  q=$(block_extract "$PASS_DIR/answer.md" QUESTIONS "$nonce")
  if [ -n "$q" ]; then
    if jq -e 'type == "array" and length > 0' <<<"$q" >/dev/null 2>&1; then
      jq -c '.[0:5]' <<<"$q" > "$PASS_DIR/questions.json"
    else
      events_add "$sid" error "$(t err.bad_questions)"
    fi
  fi
  if [ "$rc" != 0 ] || [ -s "$PASS_DIR/error.txt" ]; then return 1; fi
  return 0
}

# call_timed_out SESSION PASSE — l'appel a dépassé AGENT_CALL_TIMEOUT_MIN : la raison, en clair.
call_timed_out() {
  t err.call_timeout "${AGENT_CALL_TIMEOUT_MIN:-}" > "$2/error.txt"
  events_add "$1" error "$(cat "$2/error.txt")"
}

# call_gate SESSION — au plus AGENT_MAX_CALLS_PER_HOUR appels d'agent par heure dans l'espace.
# Au-delà, la passe attend qu'une place se libère (le délai du job est suspendu pendant l'attente).
call_gate() {
  local sid=$1 lim=${AGENT_MAX_CALLS_PER_HOUR:-} f until now waited=0 left
  [[ $lim =~ ^[1-9][0-9]*$ ]] || return 0
  f=$DATA/run/calls.log
  mkdir -p "$DATA/run"
  while :; do
    now=$(now_epoch)
    until=$(with_lock calls _call_take "$f" "$now" "$lim") || until=''
    [ -n "$until" ] || break
    if [ "$waited" = 0 ]; then
      waited=1
      : > "$(sdir "$sid")/.rate-wait"
      state_set "$sid" '.rate_wait = $u' --argjson u "$until"
      events_add "$sid" info "$(t ev.rate_wait "$lim" "$(fmt_epoch "$until")")"
    fi
    left=$((until - now)); [ "$left" -ge 1 ] || left=1; [ "$left" -le 5 ] || left=5
    sleep "$left"
  done
  [ "$waited" = 0 ] && return 0
  rm -f "$(sdir "$sid")/.rate-wait"
  state_set "$sid" 'del(.rate_wait)'
}

# _call_take FICHIER MAINTENANT LIMITE — prend une place (rien imprimé) ou imprime quand la prochaine se libère.
_call_take() {
  local f=$1 now=$2 lim=$3 win=${DEVQ_CALL_WINDOW_S:-3600} tmp
  tmp=$f.tmp
  awk -v min=$((now - win)) '$1 > min' "$f" 2>/dev/null > "$tmp" || true
  if [ "$(wc -l < "$tmp" | tr -d ' ')" -lt "$lim" ]; then
    printf '%s\n' "$now" >> "$tmp"; mv -f "$tmp" "$f"; return 0
  fi
  mv -f "$tmp" "$f"
  printf '%s' $(($(sort -n "$f" | head -n1) + win))
}

# pass_tokens PASSE — jetons de la passe {in, out, cache} (zéros si l'agent ne les donne pas).
pass_tokens() {
  jq -c 'if type == "object" then {in: (.in // 0), out: (.out // 0), cache: (.cache // 0)} else error end' "$1/tokens" 2>/dev/null \
    || printf '{"in":0,"out":0,"cache":0}'
}
# À ajouter à un state_set qui reçoit --argjson tk : cumule les jetons de la session.
# shellcheck disable=SC2016  # expression jq
TOKENS_ADD='.tokens = ((.tokens // {in: 0, out: 0, cache: 0}) as $o | {in: ($o.in + $tk.in), out: ($o.out + $tk.out), cache: ($o.cache + $tk.cache)})'

# pass_error — message lisible de la dernière passe en échec.
pass_error() {
  local why
  why=$(head -c 300 "$PASS_DIR/error.txt" 2>/dev/null || true)
  [ -n "$why" ] || why=$(tail -n 3 "$PASS_DIR/stderr.log" 2>/dev/null | tr '\n' ' ' | head -c 300 || true)
  printf '%s' "$(t err.agent_failed "$(jq -r .rc "$PASS_DIR/meta.json" 2>/dev/null || echo '?')")${why:+ — $why}"
}

# budget_ok — dépense du jour sous AGENT_DAILY_BUDGET_USD (vide = pas de plafond).
budget_ok() {
  [ -n "${AGENT_DAILY_BUDGET_USD:-}" ] || return 0
  local spent
  spent=$(cost_today)
  awk -v s="$spent" -v b="$AGENT_DAILY_BUDGET_USD" 'BEGIN { exit !(s < b) }'
}

cost_today() {
  local day
  day=$(TZ=UTC printf '%(%Y-%m-%d)T' -1)
  find "$DATA/sessions" -name meta.json -path '*/passes/*' -newermt "$day" -exec cat {} + 2>/dev/null \
    | jq -s --arg d "$day" '[.[] | select((.ended // "") | startswith($d)) | .cost // 0] | add // 0'
}

# prompt_extras SESSION FICHIER — le prompt, précédé d'une ligne « /nom » par skill demandé (--skill) et
# suivi de la liste des pièces jointes (--attach), recopiées dans la session : l'agent les lit sur place,
# leur dossier est ouvert en lecture (PROMPT_ATTACH_DIR, vide sans pièce jointe).
PROMPT_ATTACH_DIR=
prompt_extras() {
  local sid=$1 f=$2 a dir n
  PROMPT_ATTACH_DIR=
  session_get "$sid" '(.skills // [])[] | "/" + ltrimstr("/")'
  cat "$f"
  n=$(session_get "$sid" '(.attachments // []) | length')
  [ "$n" -gt 0 ] || return 0
  dir=$(attach_dir "$sid")
  PROMPT_ATTACH_DIR=$dir
  printf '\n%s\n' "$(t prompt.attachments)"
  for a in "$dir"/*; do [ ! -e "$a" ] || printf -- '- %s\n' "$a"; done
}

# attach_dir SESSION — le dossier des pièces jointes, créé au premier besoin avec celles de la création.
attach_dir() {
  local dir a
  dir=$(sdir "$1")/attachments
  if [ ! -d "$dir" ]; then
    mkdir -p "$dir"
    while IFS= read -r a; do [ ! -f "$a" ] || cp "$a" "$dir/"; done < <(session_get "$1" '(.attachments // [])[]')
  fi
  printf '%s' "$dir"
}

# attach_note SESSION FICHIER… — pièces jointes d'un suivi ou d'une réponse : recopiées dans la session
# (un nom déjà pris reçoit un préfixe 2-, 3-…), ajoutées à la liste (l'agent reçoit le dossier) ; imprime
# le paragraphe à joindre au message.
attach_note() {
  local sid=$1 dir a f n; shift
  [ $# -gt 0 ] || return 0
  dir=$(attach_dir "$sid")
  printf '\n\n%s\n' "$(t prompt.attachments_new)"
  for a; do
    f=$dir/$(basename "$a"); n=1
    while [ -e "$f" ]; do n=$((n + 1)); f=$dir/$n-$(basename "$a"); done
    cp "$a" "$f"
    with_lock "s-$sid" json_update "$(sdir "$sid")/session.json" '.attachments = ((.attachments // []) + [$a])' --arg a "$a"
    printf -- '- %s\n' "$f"
  done
}

# prompt_build TYPE clé valeur… — rend le gabarit dans un fichier temporaire, imprime son chemin.
# {{questions}} vaut le bloc d'instructions quand la session autorise les questions (QUESTIONS_ON=1).
prompt_build() {
  local kind=$1 f nonce q=''
  shift
  nonce=$(nonce_for "$RUN_SID")
  if [ "${QUESTIONS_ON:-0}" = 1 ]; then q=$(prompt_render "$(prompt_template questions)" nonce "$nonce"); fi
  f=$(mktemp "${TMPDIR:-/tmp}/devq-prompt.XXXXXX")
  prompt_render "$(prompt_template "$kind")" questions "$q" nonce "$nonce" "$@" | _prompt_squeeze > "$f"
  printf '%s' "$f"
}

# Plus de deux lignes vides d'affilée → une seule (variables vides).
_prompt_squeeze() { awk 'NF { blank = 0; print; next } { if (++blank <= 1) print }'; }
