# shellcheck shell=bash
# Sessions : définition (session.json), état vivant (state.json), journal (events.jsonl).
#
# state.status : created | scheduled | queued | running | answered | done | validated | error | stopped
#                | asked | plan_ready | blocked (à toi)
# state.steps[] : {id, status: todo|queued|running|done|error|stopped|skipped, start, end, note}

sdir() { printf '%s/sessions/%s' "$DATA" "$1"; }

# Étapes affichées dans la frise, par saveur (lot 0 : explore et ask).
flavor_steps() {
  case $1 in
    explore) printf '%s\n' prepare explore answer ;;
    ask) printf '%s\n' explore answer ;;
    *) printf '%s\n' explore answer ;;
  esac
}

# session_create DÉFINITION_JSON — crée la session, imprime son id.
session_create() {
  local def=$1 id dir now steps
  id=$(id_next S)
  dir=$(sdir "$id")
  mkdir -p "$dir/annex" "$dir/passes"
  now=$(now_iso)
  local flavor projects='{}'
  flavor=$(jq -r .flavor <<<"$def")
  case $flavor in
    code|local)
      steps='[]'
      local ro; ro=$(jq -r '.review_only // false' <<<"$def")
      projects=$(jq -c '.projects[]' <<<"$def" | while IFS= read -r p; do
        if [ "$ro" = true ]; then jq -n --argjson p "$p" '{($p.name): {status: "todo", kind: $p.kind, steps: [], followups: [], scores: []}}'; continue; fi
        jq -n --argjson p "$p" --argjson st "$(work_steps "$(jq -c '.options // {}' <<<"$def")" "$flavor" \
              "$( [ -n "$(jq -r '.branch // ""' <<<"$p")" ] && echo 1 || echo 0)" | jq -R '{id: ., status: "todo"}' | jq -sc .)" \
          '{($p.name): {status: "todo", kind: $p.kind, steps: $st, followups: [], scores: []}}'
      done | jq -sc 'add // {}') ;;
    *) steps=$(flavor_steps "$flavor" | jq -R '{id: ., status: "todo"}' | jq -s .) ;;
  esac
  jq --arg id "$id" --arg now "$now" '. + {id: $id, created: $now}' <<<"$def" | json_write "$dir/session.json"
  jq -n --arg id "$id" --arg now "$now" --argjson steps "$steps" --argjson def "$def" '{
      id: $id, flavor: $def.flavor, label: ($def.label // ""), status: "created", attention: false,
      created: $now, updated: $now, started: null, ended: null, job: null, error: null,
      steps: $steps, agent_session: null, answer: null, cost: 0
    } + (if $def.flavor == "code" or $def.flavor == "local" then {projects: $projects, chain: {}} else {} end)' --argjson projects "$projects" | json_write "$dir/state.json"
  events_add "$id" created "$(t ev.created)"
  printf '%s\n' "$id"
}

# state_set ID FILTRE [args jq…] — modifie l'état sous verrou, horodate « updated ».
state_set() {
  local id=$1 filter=$2; shift 2
  with_lock "s-$id" json_update "$(sdir "$id")/state.json" "$filter | .updated = \$__now" --arg __now "$(now_iso)" "$@"
}

# step_set ID ÉTAPE STATUT [NOTE] — début/fin posés selon le statut.
step_set() {
  local id=$1 step=$2 st=$3 note=${4:-}
  state_set "$id" '
    .steps |= map(if .id == $step then
      .status = $st
      | (if $st == "running" then .start = $now | .end = null else . end)
      | (if ($st | IN("done","error","stopped","skipped")) then .end = $now else . end)
      | (if $note != "" then .note = $note else . end)
    else . end)' --arg step "$step" --arg st "$st" --arg now "$(now_iso)" --arg note "$note"
}

state_get() { jq -r "$2" "$(sdir "$1")/state.json"; }

session_get() { jq -r "$2" "$(sdir "$1")/session.json"; }

# Statut terminal : plus rien ne tourne ni n'attend dans la file.
status_is_final() { case $1 in answered|done|validated|error|stopped|created|asked|plan_ready|blocked|scheduled) return 0 ;; *) return 1 ;; esac; }

# events_add ID TYPE MESSAGE [RÉF_ANNEXE] — une ligne JSON ajoutée au journal (sans jq : appelé souvent).
events_add() {
  local id=$1 kind=$2 msg=$3 ref=${4:-}
  events_add_json "$id" "$kind" "$(json_str "$msg")" "$ref"
}

# events_add_json ID TYPE MESSAGE_DÉJÀ_EN_JSON [RÉF]
events_add_json() {
  local id=$1 kind=$2 m=$3 ref=${4:-} line
  line='{"t":"'$(now_iso)'","k":"'$kind'","m":'$m
  [ -z "$ref" ] || line+=',"ref":"'$ref'"'
  [ -z "${EV_PROJ:-}" ] || line+=",\"p\":$(json_str "$EV_PROJ")"
  printf '%s}\n' "$line" >> "$(sdir "$id")/events.jsonl"
}

# annex_add ID — lit stdin, le range dans annex/NNNN.txt, imprime la référence.
annex_add() {
  local id=$1 dir n ref
  dir=$(sdir "$id")/annex
  n=$(find "$dir" -name '*.txt' 2>/dev/null | wc -l)
  printf -v ref '%04d' $((n + 1))
  cat > "$dir/$ref.txt"
  printf '%s' "$ref"
}

# sessions_all — un tableau JSON des états, en cours d'abord puis la plus récemment terminée.
sessions_all() {
  local files=("$DATA"/sessions/*/state.json)
  [ -e "${files[0]}" ] || { printf '[]\n'; return 0; }
  jq -s '
    def rank: if .status == "running" then 0 elif .status == "queued" then 1 else 2 end;
    sort_by(rank, (-( (.ended // .created) | fromdateiso8601? // 0 )))' "${files[@]}"
}
