# shellcheck shell=bash
# Projets d'une session de codage (saveurs code et local) : state.projects[nom].
#
# projet : {status, kind, steps[], branch, base, base_ref, workdir, commit, pushed, mr, agent_session,
#           questions, plan_iter, scores[], converge, followups[], stats, feedback, error, attention_kind}
# étape  : {id, status: todo|queued|running|done|skipped|error|stopped|attention, start, end, note}
# Étapes possibles, dans l'ordre : plan code commit push mr converge verify tests validated.

# work_steps OPTIONS_JSON SAVEUR A_UNE_BRANCHE(0|1) — liste des étapes d'un projet.
work_steps() {
  jq -r --arg f "$2" --arg b "$3" '
    . as $o
    | (if $o.plan_first then ["plan"] else [] end) + ["code"]
    + (if $f == "code" or $b == "1" then
         ["commit"]
         + (if $o.push or (($o.chain // []) | length) > 0 then ["push"] else [] end)
         + (if $o.mr and ($o.push or (($o.chain // []) | length) > 0) then ["mr"] else [] end)
         + (if $o.mr and $o.converge and ($o.push or (($o.chain // []) | length) > 0) then ["converge"] else [] end)
       else [] end)
    + (if $f == "code" and (($o.chain // []) | length) > 0 then ["verify"] else [] end)
    + (if $f == "code" and (($o.chain // []) | length) > 0 and $o.tests then ["tests"] else [] end)
    + (if $f == "code" and (($o.chain // []) | length) > 0 then ["validated"] else [] end)
    | .[]' <<<"$1"
}

pj() { jq -r --arg p "$2" ".projects[\$p] | ($3)" "$(sdir "$1")/state.json"; }

# proj_set SESSION PROJET FILTRE [args jq…] — le filtre s'applique à l'objet du projet.
proj_set() {
  local sid=$1 p=$2 filter=$3; shift 3
  state_set "$sid" ".projects[\$__p] |= ($filter)" --arg __p "$p" "$@"
}

# pstep SESSION PROJET ÉTAPE STATUT [NOTE]
pstep() {
  local sid=$1 p=$2 step=$3 st=$4 note=${5-__keep__}
  proj_set "$sid" "$p" '
    .steps |= map(if .id == $step then
      .status = $st
      | (if $st == "running" then .start = $now | .end = null else . end)
      | (if ($st | IN("done","error","stopped","skipped","attention")) then .end = $now else . end)
      | (if $note != "__keep__" then .note = $note else . end)
    else . end)' --arg step "$step" --arg st "$st" --arg now "$(now_iso)" --arg note "$note"
}

pstep_status() { jq -r --arg p "$2" --arg s "$3" '.projects[$p].steps[] | select(.id == $s) | .status' "$(sdir "$1")/state.json"; }

pstep_has() { [ -n "$(pstep_status "$@")" ]; }

# projects_of SESSION — noms des projets, dans l'ordre de la définition.
projects_of() { jq -r '.projects[].name' "$(sdir "$1")/session.json"; }

# proj_def SESSION PROJET CHEMIN — champ de la définition du projet (session.json).
proj_def() { jq -r --arg p "$2" ".projects[] | select(.name == \$p) | ($3)" "$(sdir "$1")/session.json"; }

opt() { jq -r ".options$2 // empty" "$(sdir "$1")/session.json"; }

# session_aggregate SESSION — statut et « à toi » de la session, d'après ses projets.
session_aggregate() {
  state_set "$1" '
    ([.projects[]] ) as $ps
    | (if any($ps[]; .status == "running") then "running"
       elif any($ps[]; .status == "asked") then "asked"
       elif any($ps[]; .status == "plan_ready") then "plan_ready"
       elif any($ps[]; .status == "blocked") then "blocked"
       elif any($ps[]; .status == "error") then "error"
       elif any($ps[]; .status == "stopped") then "stopped"
       elif ($ps | length) > 0 and all($ps[]; .status == "validated") then "validated"
       elif ($ps | length) > 0 and all($ps[]; .status | IN("done","validated")) then "done"
       elif any($ps[]; .status | IN("done","validated")) then "done"
       elif any($ps[]; .status == "queued") then "queued"
       else "stopped" end) as $st
    | .status = $st
    | .attention = ($st | IN("asked","plan_ready","blocked","error"))
    | .error = (if $st == "error" then ([$ps[] | select(.status == "error") | .error // empty][0] // .error) else null end)'
}

# proj_refresh_status SESSION PROJET — statut du projet d'après sa première étape non terminée.
proj_refresh_status() {
  proj_set "$1" "$2" '
    ([.steps[] | select(.status | IN("done","skipped") | not)][0]) as $s
    | .status = (if $s == null then (if any(.steps[]; .id == "validated") then "validated" else "done" end)
                 elif $s.status == "running" then "running"
                 elif $s.status == "attention" then (.attention_kind // "blocked")
                 elif $s.status == "error" then "error"
                 elif $s.status == "stopped" then "stopped"
                 elif $s.status == "queued" then "queued"
                 else (if any(.steps[]; .status | IN("done","skipped")) then "todo" else "todo" end) end)
    | if .failed_follow and .status != "running" then .status = "error" else . end'
}
