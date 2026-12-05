#!/usr/bin/env bats
# Garde-fous : délai par appel, tours max, appels par heure, disjoncteur.

load helpers/common

setup() { setup_ws; forge_env; mk_remote app; export FAKE_LOG=$WSDIR/agent.log; }
teardown() { teardown_ws; }

@test "AGENT_CALL_TIMEOUT_MIN : un appel trop long est arrêté (agent et ses enfants), la raison est claire" {
  envset AGENT_CALL_TIMEOUT_MIN 0.02
  export FAKE_MODE=slow FAKE_SLEEP=30
  SECONDS=0
  run "$DEVQ" new explore -d proj -p "lent" --wait
  [ "$SECONDS" -lt 15 ]                                # 1 s de délai, pas les 30 s de l'agent
  [ "$(state S-0001 .status)" = error ]
  "$DEVQ" logs S-0001 | grep -q "appel d’agent arrêté : plus de 0.02 min"
  # 0 = aucun délai par appel
  envset AGENT_CALL_TIMEOUT_MIN 0
  export FAKE_SLEEP=2
  run "$DEVQ" new explore -d proj -p "un peu lent" --wait
  [ "$status" -eq 0 ]; [ "$(state S-0002 .status)" = answered ]
}

@test "AGENT_MAX_TURNS : --max-turns passé à Claude ; vide : rien" {
  export FAKE_ARGS_FILE=$WSDIR/args
  "$DEVQ" new explore -d proj -p x --wait >/dev/null
  ! grep -qx -- --max-turns args
  envset AGENT_MAX_TURNS 7
  "$DEVQ" new explore -d proj -p y --wait >/dev/null
  grep -A1 -x -- --max-turns args | grep -qx 7
}

@test "AGENT_MAX_CALLS_PER_HOUR : au-delà, la passe attend sa place (visible au tableau de bord) puis repart" {
  envset AGENT_MAX_CALLS_PER_HOUR 1
  export DEVQ_CALL_WINDOW_S=4                          # fenêtre courte pour le test (une heure en vrai)
  "$DEVQ" new explore -d proj -p "première" --wait >/dev/null
  "$DEVQ" new explore -d proj -p "deuxième" >/dev/null
  for _ in $(seq 50); do [ "$(state S-0002 '.rate_wait // 0')" != 0 ] && break; sleep 0.1; done
  [ "$(state S-0002 '.rate_wait // 0')" != 0 ]
  run env COLUMNS=150 "$DEVQ"
  [[ $output == *"en pause · reprise"* ]]
  wait_status S-0002 answered 20
  [ "$(state S-0002 '.rate_wait // 0')" = 0 ]
  "$DEVQ" logs S-0002 | grep -q "limite de 1 appels d’agent par heure atteinte"
  [ "$(wc -l < .devq/run/calls.log | tr -d ' ')" -le 1 ]   # les appels sortis de la fenêtre sont oubliés
}

@test "disjoncteur : deux corrections sans changement arrêtent la convergence" {
  export FAKE_SCRIPT=$WSDIR/script
  printf '%s\n' 'code edit a.txt x' 'review score 5' 'fix noedit' 'review score 5' 'fix noedit' 'review score 5' > "$FAKE_SCRIPT"
  "$DEVQ" new code -r app -p "Tâche" --converge --wait >/dev/null || true
  [ "$(pstate S-0001 app .converge.end)" = breaker ]
  [ "$(grep -c '^review' agent.log)" = 2 ]             # pas de troisième relecture du même code
  "$DEVQ" logs S-0001 | grep -q "disjoncteur : 2 corrections d’affilée sans changement"
  "$DEVQ" show S-0001 | grep -q "2 corrections sans changement"
  # AGENT_BREAKER=0 : pas de disjoncteur, la convergence va jusqu'au plafond de passes.
  envset AGENT_BREAKER 0
  printf '%s\n' 'code edit b.txt x' 'review score 5' 'fix noedit' 'review score 5' 'fix noedit' 'review score 5' 'fix noedit' 'review score 5' > "$FAKE_SCRIPT"
  "$DEVQ" new code -r app -p "Autre" --converge --wait >/dev/null || true
  [ "$(pstate S-0002 app .converge.end)" = max ]
}

@test "disjoncteur : la même erreur deux fois → plus de relance automatique ; relance à la main possible" {
  export FAKE_MODE=error
  "$DEVQ" new code -r app -p "Tâche" --wait >/dev/null || true
  [ "$(state S-0001 .breaker.count)" = 1 ]; [ "$(state S-0001 '.breaker.open // false')" = false ]
  "$DEVQ" run S-0001 --yes >/dev/null
  for _ in $(seq 300); do [ "$(state S-0001 '.breaker.count // 0')" = 2 ] && break; sleep 0.1; done
  [ "$(state S-0001 .breaker.count)" = 2 ]; [ "$(state S-0001 .breaker.open)" = true ]
  "$DEVQ" logs S-0001 | grep -q "disjoncteur : la même erreur 2 fois de suite"
  run env COLUMNS=150 "$DEVQ"
  [[ $output == *"⚡ "* ]]
  # Un suivi automatique (webhook) est refusé…
  envset DEVQ_HOOK_SECRET s; envset DEVQ_HOOK_USERS alice
  payload='{"object_kind":"note","user":{"username":"alice"},"object_attributes":{"note":"/devq encore"},"merge_request":{"source_branch":"ai/s-0001"},"project":{"web_url":"https://gitlab.test/grp/app"}}'
  run env DEVQ_HOOK_TOKEN=s "$DEVQ" hook <<<"$payload"
  [ "$status" -ne 0 ]; [[ $output == *"disjoncteur ouvert"* ]]
  # … une relance à la main referme le disjoncteur ; un succès remet le compte à zéro.
  unset FAKE_MODE; "$DEVQ" daemon stop >/dev/null    # le démon garde l'environnement qui l'a lancé
  "$DEVQ" continue S-0001 >/dev/null
  # Le disjoncteur est effacé juste après la fin du travail (status done d'abord) : on attend l'un puis l'autre.
  for _ in $(seq 300); do [ "$(state S-0001 .status)" = done ] && [ "$(state S-0001 '.breaker // "aucun"')" = aucun ] && break; sleep 0.1; done
  [ "$(state S-0001 .status)" = done ]
  [ "$(state S-0001 '.breaker // "aucun"')" = aucun ]
}

@test "disjoncteur : une récurrence qui échoue 3 fois d'affilée est mise en pause ; resume la relance" {
  export FAKE_MODE=error
  "$DEVQ" new code -r app:ai/nuit -p "Nuit" --every day --at 03:00 >/dev/null
  for n in 1 2 3; do
    "$DEVQ" recur now R-0001 >/dev/null
    wait_status "S-000$n" error 20
    for _ in $(seq 200); do [ "$(jq -r '.fails // 0' .devq/schedules/R-0001.json)" = "$n" ] && break; sleep 0.1; done
  done
  [ "$(jq -r .paused .devq/schedules/R-0001.json)" = true ]
  [ "$(jq -r .paused_by .devq/schedules/R-0001.json)" = breaker ]
  run "$DEVQ" recur ls
  [[ $output == *"⚡"* ]]
  "$DEVQ" logs S-0003 | grep -q "R-0001 mise en pause après 3 échecs"
  "$DEVQ" recur resume R-0001 >/dev/null
  [ "$(jq -r '.fails, .paused' .devq/schedules/R-0001.json | tr '\n' ' ')" = "0 false " ]
}

@test "daemon stop : avertit des sessions qui continuent et de celles qui attendent ; elles finissent sans lui" {
  export FAKE_MODE=slow FAKE_SLEEP=3
  "$DEVQ" new explore -d proj -p "lente" >/dev/null
  wait_status S-0001 running 10
  run "$DEVQ" daemon stop
  [ "$status" -eq 0 ]
  [[ $output == *"Démon arrêté"* ]]
  [[ $output == *"1 session(s) en cours continuent jusqu’à la fin de leur travail : S-0001"* ]]
  wait_status S-0001 answered 20                       # le job a fini sans le démon
  sleep 1
  run "$DEVQ" daemon stop
  [[ $output != *"continuent"* ]]
}
