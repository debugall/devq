#!/usr/bin/env bats
# De bout en bout, avec le faux agent : démon, file, exploration, arrêt, reprise après crash.

load helpers/common

setup() { setup_ws; }
teardown() { teardown_ws; }

@test "init crée l'espace, un .env en 600 et le .gitignore" {
  [ -d .devq/sessions ] && [ -f devq.d/repos.conf ]
  [ "$(stat -c %a .env 2>/dev/null || stat -f %Lp .env)" = 600 ]
  grep -qx '.env' .gitignore && grep -qx '.devq/' .gitignore
}

@test "exploration d'un dossier : en fond, suivie, réponse écrite" {
  run "$DEVQ" new explore -p "Où est la TVA ?" -d proj -l TVA --wait
  [ "$status" -eq 0 ]
  [[ "$output" == *"réponse prête"* ]]
  [ "$(state S-0001 .status)" = answered ]
  [ "$(state S-0001 '[.steps[].status] | join(",")')" = "done,done,done" ]
  grep -q "Dossier : proj" "$WSDIR/.devq/sessions/S-0001/$(state S-0001 .answer)"
  run "$DEVQ" show 1 --answer
  [[ "$output" == *"Où est la TVA"* ]]
  [ "$(state S-0001 .cost)" = 0.0123 ]
  [ "$(state S-0001 '.tokens | "\(.in) \(.out) \(.cache)"')" = "1500 450 8000" ]
  [[ $(jq -c .tokens "$WSDIR"/.devq/sessions/S-0001/passes/*/meta.json) == '{"in":1500,"out":450,"cache":8000}' ]]
  run "$DEVQ" show 1
  [[ $output == *"jetons : 2 k (1,5 k en entrée, 450 en sortie) · 8 k relus en cache"* ]]
  [ "$(state S-0001 .agent_session)" != null ]
}

@test "la passe est en lecture seule et l'agent ne reçoit pas les jetons" {
  export FAKE_ARGS_FILE=$WSDIR/args FAKE_ENV_FILE=$WSDIR/env GITLAB_TOKEN=glpat-secret
  run "$DEVQ" new explore -p "x" -d proj --wait
  [ "$status" -eq 0 ]
  grep -qx -- '--allowedTools' "$WSDIR/args"
  grep -q -- 'Write,Edit' "$WSDIR/args"
  ! grep -q glpat-secret "$WSDIR/env"
}

@test "question libre : pas de projet, réponse imprimée" {
  run "$DEVQ" q "Combien font 2+2 ?"
  [ "$status" -eq 0 ]
  [[ "$output" == *"## Réponse"* ]]
  [ "$(state S-0001 .flavor)" = ask ]
}

@test "stop : la session s'arrête, aucun process orphelin" {
  "$DEVQ" new explore -p "FAKE:slow" -d proj
  wait_status S-0001 running
  sleep 0.5
  run "$DEVQ" stop 1
  [ "$status" -eq 0 ]
  wait_status S-0001 stopped
  [ "$(state S-0001 '.steps[1].status')" = stopped ]
  sleep 0.3
  ! pgrep -f "$WSDIR.*fake-agent" >/dev/null
  ! pgrep -f "FAKE:slow" >/dev/null
}

@test "échec de l'agent : erreur lisible, code 2, à toi" {
  run "$DEVQ" new explore -p "FAKE:fail" -d proj --wait
  [ "$status" -eq 2 ]
  [ "$(state S-0001 .status)" = error ]
  [ "$(state S-0001 .attention)" = true ]
  [[ "$(state S-0001 .error)" == *"code 3"*boom* ]]
}

@test "même dossier : deux sessions passent l'une après l'autre ; dossiers différents en parallèle" {
  mkdir proj2
  "$DEVQ" new explore -p "FAKE:slow" -d proj
  "$DEVQ" new explore -p "x" -d proj
  "$DEVQ" new explore -p "x" -d proj2
  wait_status S-0003 answered
  [ "$(state S-0002 .status)" = queued ]
  "$DEVQ" stop 1
  wait_status S-0002 answered
}

@test "reprise : un job dont le process a disparu est marqué en échec" {
  FAKE_SLEEP=60 "$DEVQ" new explore -p "FAKE:slow" -d proj
  wait_status S-0001 running
  pid=$(jq -r .pid "$WSDIR/.devq/jobs/J-0001.json")
  kill -KILL -- "-$pid"
  wait_status S-0001 error
  [[ "$(state S-0001 .error)" == *interrompue* ]]
  [ "$(jq -r .status "$WSDIR/.devq/jobs/J-0001.json")" = failed ]
}

@test "dépôt déclaré : clone géré, jeton &&dépôt dans la demande" {
  git init -q -b main "$WSDIR/origin-repo"
  git -C "$WSDIR/origin-repo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  "$DEVQ" repo add "file://$WSDIR/origin-repo" --name api-billing --default main
  run "$DEVQ" repo ls
  [[ "$output" == *api-billing* ]]
  run "$DEVQ" new explore -p "Explique &&billing stp" --wait
  [ "$status" -eq 0 ]
  [ -d "$WSDIR/.devq/clones/api-billing/.git" ]
  [ "$(jq -r .prompt "$WSDIR/.devq/sessions/S-0001/session.json")" = "Explique stp" ]
  [ "$(jq -r '.projects[0].name' "$WSDIR/.devq/sessions/S-0001/session.json")" = api-billing ]
}

@test "dépôt ambigu ou trop court : refusé, jamais deviné" {
  "$DEVQ" repo add https://example.com/a/api-billing.git
  "$DEVQ" repo add https://example.com/a/api-billing-legacy.git
  run "$DEVQ" new explore -p "x" -r billing
  [ "$status" -eq 1 ]
  [[ "$output" == *ambigu* ]]
  run "$DEVQ" new explore -p "x" -r api
  [ "$status" -eq 1 ]
}

@test "copilot : sortie texte, réponse = toute la sortie" {
  export AGENT=copilot FAKE_FORMAT=text FAKE_ARGS_FILE=$WSDIR/args
  run "$DEVQ" new explore -p "x" -d proj --wait
  [ "$status" -eq 0 ]
  grep -qx -- '--deny-tool' "$WSDIR/args"
  grep -qx 'write' "$WSDIR/args"
  grep -q "Réponse :" "$WSDIR/.devq/sessions/S-0001/$(state S-0001 .answer)"
}

@test "generic : AGENT_ARGS et AGENT_PROMPT_FORM" {
  export AGENT=generic FAKE_FORMAT=text FAKE_ARGS_FILE=$WSDIR/args AGENT_ARGS="--un --deux" AGENT_PROMPT_FORM=-p
  run "$DEVQ" new explore -p "x" -d proj --wait
  [ "$status" -eq 0 ]
  [ "$(head -n3 "$WSDIR/args" | tr '\n' ' ')" = "--un --deux -p " ]
}

@test "l'environnement de l'appelant est figé dans la session, pas dans le démon" {
  AGENT_MODEL=modele-a "$DEVQ" new explore -p "x" -d proj --wait
  [ "$(jq -r .env.AGENT_MODEL "$WSDIR/.devq/sessions/S-0001/session.json")" = modele-a ]
  export FAKE_ARGS_FILE=$WSDIR/args
  "$DEVQ" new explore -p "x" -d proj --wait
  ! grep -qx modele-a "$WSDIR/args"
}

@test "ls, ps, watch (sans terminal) et json" {
  "$DEVQ" new explore -p "x" -d proj -l "Mon libellé" --wait
  run "$DEVQ" ls
  [[ "$output" == *"Mon libellé"* ]]
  run "$DEVQ" ls --json
  [ "$(jq length <<<"$output")" = 1 ]
  run "$DEVQ" watch
  [[ "$output" == *"TERMINÉ"* ]]
  run "$DEVQ" ps
  [ "$status" -eq 0 ]
}

@test "en anglais" {
  run env DEVQ_LANG=en "$DEVQ" ls
  [[ "$output" == *"No sessions"* ]]
}
