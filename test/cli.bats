#!/usr/bin/env bats
# Couverture complète de la ligne de commande : toutes les commandes, sous-commandes, options et réglages
# du .env qui ne sont pas déjà exercés par les scénarios des autres fichiers (voir test/coverage).

load helpers/common

setup() { setup_ws; forge_env; mk_remote app; export FAKE_LOG=$WSDIR/agent.log; }
teardown() { teardown_ws; }
PTY=$BATS_TEST_DIRNAME/helpers/pty-drive

# ── Administration ──────────────────────────────────────────────────────────

@test "help, version, help d'une commande" {
  run "$DEVQ" help
  [ "$status" -eq 0 ]; [[ $output == *"review-mr"* ]]; [[ $output == *"recur"* ]]
  run "$DEVQ" help new
  [[ $output == *"--plan-first"* ]]
  run "$DEVQ" version
  [[ $output =~ ^devq\ [0-9]+\.[0-9]+ ]]
  run "$DEVQ" --version
  [[ $output =~ ^devq\ [0-9] ]]
  run "$DEVQ" nimporte
  [ "$status" -ne 0 ]
}

@test "init --agent --model --lang : .env rempli ; init ailleurs" {
  mkdir autre && cd autre
  run "$DEVQ" init --yes --lang en --agent codex --model o4
  [ "$status" -eq 0 ]
  grep -qx 'AGENT=codex' .env; grep -qx 'AGENT_MODEL=o4' .env; grep -qx 'DEVQ_LANG=en' .env
  [ "$(stat -c %a .env 2>/dev/null || stat -f %Lp .env)" = 600 ]
}

@test "migration d'un espace ai52 (ancien nom) : dossiers, .env, prompts, chemins des worktrees ; démon encore actif → refus" {
  "$DEVQ" new code -r app -p "Avant le renommage" --wait >/dev/null
  "$DEVQ" daemon stop >/dev/null 2>&1 || true
  wd=$(pstate S-0001 app .workdir); [ -d "$wd" ]
  printf '[ai52:review]\nperso\n' > devq.d/prompts/review.fr.md
  # Retour à l'état d'avant : noms et chemins de l'ancien outil.
  mv .devq .ai52; mv devq.d ai52.d
  sed -i.b 's/^DEVQ_LANG/AI52_LANG/' .env; rm -f .env.b; chmod 600 .env
  grep -rlF "$WSDIR/.devq" .ai52 --include='*.json' --include=.git --include=gitdir | while read -r f; do
    sed -i.b "s#$WSDIR/.devq#$WSDIR/.ai52#g" "$f"; rm -f "$f.b"; done
  # Ancien démon vivant : on refuse de déplacer ses fichiers.
  sleep 30 & echo $! > .ai52/run/daemon.pid
  run "$DEVQ" ls
  [ "$status" -ne 0 ]; [[ $output == *"ancien démon ai52 tourne encore"* ]]; [ -d .ai52 ]
  kill %1 2>/dev/null || true; rm -f .ai52/run/daemon.pid
  run env -u DEVQ_LANG AI52_LANG=fr "$DEVQ" ls
  [ "$status" -eq 0 ]; [[ $output == *"converti au nouveau nom"* ]]
  [ -d .devq ] && [ ! -e .ai52 ] && [ -d devq.d ] && [ ! -e ai52.d ]
  grep -q '^DEVQ_LANG=' .env; ! grep -q '^AI52_' .env
  [ "$(stat -c %a .env 2>/dev/null || stat -f %Lp .env)" = 600 ]
  head -1 devq.d/prompts/review.fr.md | grep -qx '\[devq:review\]'
  ! grep -rqF "$WSDIR/.ai52" .devq --include='*.json'
  git -C "$(pstate S-0001 app .workdir)" status --short >/dev/null     # le worktree déplacé fonctionne
  "$DEVQ" diff S-0001 | grep -q "diff --git"
  run "$DEVQ" ls
  [[ $output != *"converti"* ]]                                       # une seule fois
}

@test "config : --example, get, set, edit" {
  run "$DEVQ" config --example
  [[ $output == *"CONVERGE_TARGET"* ]]
  "$DEVQ" config set AGENT_MODEL modele-x
  grep -qx 'AGENT_MODEL=modele-x' .env
  run "$DEVQ" config get AGENT_MODEL
  [ "$output" = modele-x ]
  run "$DEVQ" config set 'MAUVAISE CLÉ' x
  [ "$status" -ne 0 ]
  printf '#!/bin/sh\n[ "$1" = -w ] && echo EDITED=1 >> "$2"\n' > ed.sh; chmod +x ed.sh
  VISUAL= EDITOR="$WSDIR/ed.sh -w" run "$DEVQ" config edit
  [ "$status" -eq 0 ]
  grep -qx 'EDITED=1' .env
}

@test "doctor : outils, agent, forge, Jira, démon" {
  run "$DEVQ" doctor
  [ "$status" -eq 0 ]
  [[ $output == *"✔ agent claude"* ]]
  [[ $output == *"✔ GitLab gitlab.test"* ]]
  [[ $output == *"✔ Jira jira.test"* ]]
  envset GITLAB_TOKEN ''
  AGENT_BIN=/nexiste/pas run "$DEVQ" doctor
  [ "$status" -ne 0 ]
  [[ $output == *"✗ agent claude"* ]]
}

@test "daemon : status, start, restart, logs, stop" {
  run "$DEVQ" daemon status
  [ "$status" -ne 0 ]
  "$DEVQ" daemon start
  run "$DEVQ" daemon status
  [ "$status" -eq 0 ]; [[ $output == *"pid"* ]]
  pid1=$(cat .devq/run/daemon.pid)
  "$DEVQ" daemon restart
  [ "$(cat .devq/run/daemon.pid)" != "$pid1" ]
  run "$DEVQ" daemon logs
  [ "$status" -eq 0 ]; [ -n "$output" ]
  "$DEVQ" daemon stop
  run "$DEVQ" daemon status
  [ "$status" -ne 0 ]
}

@test "repo : add --group, ls --names, rm ; import --all" {
  git init -q --bare remotes/x.git
  "$DEVQ" repo add "file://$WSDIR/remotes/x.git" --name x --group finance --forge gitlab --project grp/x
  run "$DEVQ" repo ls --names
  [ "$(printf '%s\n' "$output" | sort | tr '\n' ' ')" = "app x " ]
  run "$DEVQ" repo ls
  [[ $output == *"x"*"[finance]"* ]]
  "$DEVQ" repo rm x
  run "$DEVQ" repo ls --names
  [ "$output" = app ]
  mkdir -p forge &&   jq -n '[{path: "api", ssh_url_to_repo: "git@gitlab.test:fin/api.git", default_branch: "main", path_with_namespace: "fin/api"}]' > forge/gitlab-group.json
  run "$DEVQ" repo import --gitlab-group fin --all
  [ "$status" -eq 0 ]; [[ $output == *"1 dépôt(s)"* ]]
}

# ── Sessions : liste, carte, journal ────────────────────────────────────────

@test "ls : --all, --mine, --ready, -q ; ps --json ; show --json ; todo --json" {
  for i in $(seq 22); do "$DEVQ" new ask -p "question $i" --save >/dev/null; done
  "$DEVQ" new explore -d proj -p "Où est la TVA ?" --wait >/dev/null
  run "$DEVQ" ls
  [[ $output == *"ls --all"* ]] || [[ $output == *"--all"* ]]
  [ "$(printf '%s\n' "$output" | grep -c '^S-')" = 20 ]
  run "$DEVQ" ls --all
  [ "$(printf '%s\n' "$output" | grep -c '^S-')" = 23 ]
  run "$DEVQ" ls --mine
  [ "$status" -eq 0 ]
  run "$DEVQ" ls -q TVA
  [ "$(printf '%s\n' "$output" | grep -c '^S-')" = 1 ]
  run "$DEVQ" ls --ready
  [ "$(printf '%s\n' "$output" | grep -c '^S-')" -ge 20 ]
  [[ $output != *"S-0023"* ]]
  run "$DEVQ" ps --json
  jq -e 'type == "array"' <<<"$output"
  run "$DEVQ" show S-0023 --json
  jq -e '.id == "S-0023" and .status == "answered" and .definition.prompt == "Où est la TVA ?"' <<<"$output"
  run "$DEVQ" todo --json
  jq -e 'type == "array"' <<<"$output"
}

@test "logs : --full déplie les textes longs, --follow / --quiet suivent jusqu'à la fin" {
  "$DEVQ" new explore -d proj -p "x" >/dev/null
  run "$DEVQ" logs S-0001 --follow --quiet
  [ "$status" -eq 0 ]
  [[ $output != *"Suivi en direct"* ]]; [[ $output == *"réponse prête"* ]]
  run "$DEVQ" logs S-0001
  [[ $output == *"…"* ]]
  run "$DEVQ" logs S-0001 --full
  [[ $output == *"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"* ]]
}

@test "run, run --yes (relance d'une session finie), rm --yes ; confirmations refusées sans terminal" {
  "$DEVQ" new explore -d proj -p "x" --save >/dev/null
  "$DEVQ" run S-0001
  wait_status S-0001 answered 20
  run "$DEVQ" run S-0001
  [ "$status" -ne 0 ]                                 # relancer une session finie : confirmation
  "$DEVQ" run S-0001 --yes
  wait_status S-0001 answered 20
  [ "$(grep -c '^explore' agent.log)" = 2 ]
  run "$DEVQ" rm S-0001
  [ "$status" -ne 0 ]
  "$DEVQ" rm S-0001 --yes
  [ ! -d .devq/sessions/S-0001 ]
}

@test "q --bg : la question part en fond, l'id est imprimé" {
  run "$DEVQ" q "Que fait ce projet ?" --bg
  [ "$status" -eq 0 ]
  [[ $output == *"S-0001"* ]]
  wait_status S-0001 answered 20
}

# ── Options de new ──────────────────────────────────────────────────────────

@test "new : --prompt-file (fichier et -), --json, --yes" {
  printf 'Demande depuis un fichier\n' > demande.md
  run "$DEVQ" new ask --prompt-file demande.md --json --yes --save
  [ "$status" -eq 0 ]
  jq -e '.id == "S-0001"' <<<"$output"
  [ "$(jq -r .prompt .devq/sessions/S-0001/session.json)" = "Demande depuis un fichier" ]
  run "$DEVQ" new ask --prompt-file - --save <<<"Depuis stdin"
  [ "$(jq -r .prompt .devq/sessions/S-0002/session.json)" = "Depuis stdin" ]
  run "$DEVQ" new ask --prompt-file nexiste.md
  [ "$status" -ne 0 ]
}

@test "new : --model, --mode yolo, --profile, --skill, --attach transmis à l'agent" {
  export FAKE_ARGS_FILE=$WSDIR/args
  mkdir -p devq.d/profiles
  printf 'AGENT_MODEL = modele-profil\nAGENT_EXTRA_ARGS = --verbose-x\n' > devq.d/profiles/rapide.conf
  printf 'maquette' > maquette.png
  run "$DEVQ" new code -r app -p "Profil" --profile rapide --skill revue-securite --skill /tests --attach maquette.png --wait
  [ "$status" -eq 0 ]
  grep -qx modele-profil args; grep -qx -- --verbose-x args
  p=.devq/sessions/S-0001/passes/001-code-app/prompt.md
  [ "$(head -n2 "$p" | tr '\n' ' ')" = "/revue-securite /tests " ]
  grep -q "Pièces jointes" "$p"
  grep -q "/attachments/maquette.png" "$p"
  [ -f .devq/sessions/S-0001/attachments/maquette.png ]
  grep -qx -- "--add-dir" args
  run "$DEVQ" new code -r app -p "Modèle" --model modele-cli --mode yolo --wait
  grep -qx modele-cli args
  grep -qx -- --dangerously-skip-permissions args
  run "$DEVQ" new code -r app -p x --mode nimporte
  [ "$status" -ne 0 ]
  run "$DEVQ" new code -r app -p x --profile absent
  [ "$status" -ne 0 ]
  run "$DEVQ" new code -r app -p x --attach absent.png
  [ "$status" -ne 0 ]
}

@test "new : --attach sur une exploration" {
  printf 'log' > erreur.log
  "$DEVQ" new explore -d proj -p "Que dit ce log ?" --attach erreur.log --wait >/dev/null
  grep -q "attachments/erreur.log" .devq/sessions/S-0001/passes/*/prompt.md
}

@test "new : --push / --mr explicites, --no-plan-first, --no-converge, --questions" {
  envset DEFAULT_PUSH 0
  envset DEFAULT_CREATE_MR 0
  envset DEFAULT_PLAN_FIRST 1
  envset DEFAULT_CONVERGE 1
  envset DEFAULT_ALLOW_QUESTIONS 0
  # Les défauts du .env s'appliquent…
  "$DEVQ" new code -r app -p "Défauts" --save >/dev/null
  jq -e '.options | (.push | not) and (.mr | not) and .plan_first and .converge and (.questions | not)' .devq/sessions/S-0001/session.json
  # … et les options les renversent.
  "$DEVQ" new code -r app -p "Options" --push --mr --no-plan-first --no-converge --questions --save >/dev/null
  jq -e '.options | .push and .mr and (.plan_first | not) and (.converge | not) and .questions' .devq/sessions/S-0002/session.json
  "$DEVQ" run S-0002
  wait_status S-0002 done 20
  [ "$(pstate S-0002 app '[.steps[].id] | join(",")')" = "code,commit,push,mr" ]
  grep -q "QUESTIONS" .devq/sessions/S-0002/passes/001-code-app/prompt.md
}

@test "new : --mr-title et --ready-on-converge" {
  run "$DEVQ" new code -r app -p "Titre" --mr-title "feat: taux réduit" --draft-mr --converge --ready-on-converge --wait
  [ "$status" -eq 0 ]
  jq -e '.title == "feat: taux réduit" and .draft == false' forge/mr/grp_app/1.json
  grep -q "Draft: feat: taux réduit" forge/bodies.log
}

@test "new : --context-repo monté en lecture pour l'agent" {
  mk_remote docs
  "$DEVQ" new code -r app --context-repo docs -p "Avec contexte" --wait >/dev/null
  grep -q ".devq-internal/context/docs" .devq/sessions/S-0001/passes/001-code-app/prompt.md
  [ -f .devq/work/S-0001/app/.devq-internal/context/docs/README.md ] || [ -d .devq/clones/docs ]
  # Le dépôt de contexte n'est jamais commité.
  ! git --git-dir=remotes/app.git show --stat ai/s-0001 | grep -q devq-internal
}

@test "new : --resume-agent-session reprend une session d'agent existante" {
  "$DEVQ" new code -r app -p "Reprise" --resume-agent-session sess-123 --wait >/dev/null
  [ "$(head -n1 agent.log | cut -f2)" = sess-123 ]
}

# ── Actions sur une session ─────────────────────────────────────────────────

@test "plan --print : le plan proposé, sans rien lancer" {
  "$DEVQ" new code -r app -p "Plan" --plan-first --wait >/dev/null || true
  run "$DEVQ" plan S-0001 --print
  [ "$status" -eq 0 ]
  [[ $output == *"Plan"* ]]
  [ "$(state S-0001 .status)" = plan_ready ]
}

@test "follow --interrupt : la passe en cours est arrêtée, le suivi part aussitôt" {
  script "code slow"
  export FAKE_SLEEP=30
  "$DEVQ" new code -r app -p "Long" >/dev/null
  for _ in $(seq 50); do [ -s agent.log ] && break; sleep 0.1; done
  "$DEVQ" follow S-0001 -m "Change de cap" --interrupt
  wait_status S-0001 done 30
  grep -q "Change de cap" .devq/sessions/S-0001/passes/*-follow-app/prompt.md
}

@test "verify --only : un seul vérificateur rejoué" {
  "$DEVQ" verifier add a --command true >/dev/null
  "$DEVQ" verifier add b --command true >/dev/null
  "$DEVQ" new code -r app -p "V" --verify a --verify b --wait >/dev/null
  "$DEVQ" verify S-0001 --only b
  wait_status S-0001 validated 30
  [ -f .devq/sessions/S-0001/verify/b/branch-2.log ]
  [ ! -f .devq/sessions/S-0001/verify/a/branch-2.log ]
}

@test "attach : ouvre l'agent dans le dossier de travail, sur sa session" {
  export FAKE_ARGS_FILE=$WSDIR/args FAKE_ENV_FILE=$WSDIR/envdump
  "$DEVQ" new code -r app -p "A" --wait >/dev/null
  sess=$(pstate S-0001 app .agent_session)
  run "$DEVQ" attach S-0001
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p args)" = --resume ]; [ "$(sed -n 2p args)" = "$sess" ]
  grep -q "^PWD=.*/work/S-0001/app" envdump
  ! grep -q "GITLAB_TOKEN" envdump
}

@test "to-code --save : une exploration devient une session de codage prête à lancer" {
  "$DEVQ" new explore -r app -p "Où ajouter le cache ?" --wait >/dev/null
  run "$DEVQ" to-code S-0001 --save
  [ "$status" -eq 0 ]
  [ "$(jq -r .flavor .devq/sessions/S-0002/session.json)" = code ]
  [ "$(state S-0002 .status)" = created ]
  [ "$(jq -r .from .devq/sessions/S-0002/session.json)" = S-0001 ]
}

@test "show : une réponse plus haute que l'écran passe par le pager (défilement, q) ; DEVQ_NO_PAGER : tout d'un bloc" {
  seq -f 'ligne %g' 60 > "$WSDIR/longue.md"
  FAKE_ANSWER_FILE=$WSDIR/longue.md "$DEVQ" new explore -d proj -p "Longue" --wait >/dev/null
  run env PTY_ROWS=10 "$PTY" 0.6 "$DEVQ" show S-0001 --answer -- ' ' q
  [[ $output == *"ligne 1"* ]]; [[ $output == *"ligne 12"* ]]   # premier écran, puis espace
  [[ $output != *"ligne 60"* ]]                                  # q avant la fin
  run env PTY_ROWS=10 DEVQ_NO_PAGER=1 "$PTY" 0.2 "$DEVQ" show S-0001 --answer --
  [[ $output == *"ligne 60"* ]]
}

@test "recur show : définition et prochaines exécutions" {
  "$DEVQ" new code -r app -p "Chaque mois" --every month:15 --at 08:00 >/dev/null
  run "$DEVQ" recur show R-0001
  [ "$status" -eq 0 ]
  [[ $output == *'"every": "month:15"'* ]]
  [[ $output == *"15/"*"08:00"* ]]
  run "$DEVQ" recur ls
  [[ $output == *"R-0001"*"Chaque mois"* ]]
}

@test "day --all et --from : tickets lancés avec les réglages d'une session donnée" {
  mkdir -p forge/jira
  jq -n '{key: "PROJ-1", fields: {summary: "Un", description: "&&app", comment: {comments: []}}}' > forge/jira/PROJ-1.json
  "$DEVQ" verifier add unit --command true >/dev/null
  "$DEVQ" new code -r app -p "Modèle" --verify unit --save >/dev/null
  run "$DEVQ" day PROJ-1 --all --from S-0001
  [ "$status" -eq 0 ]
  [[ $output == *"1 lancée"* ]]
  jq -e '.options.chain == ["unit"] and .jira.key == "PROJ-1"' .devq/sessions/S-0002/session.json
  wait_status S-0002 validated 30
}

@test "verifier add : --mode inplace --dir, --tests-repo, --diag-skill" {
  mk_remote qa
  git clone -q remotes/qa.git qaw && mkdir -p qaw/skills/diag && echo "Vérifie d'abord les logs." > qaw/skills/diag/SKILL.md
  git -C qaw add -A && git -C qaw commit -qm skill && git -C qaw push -q origin main
  mkdir deploy
  # En place : la commande tourne dans le dossier donné, quel que soit le côté.
  "$DEVQ" verifier add local --command "test \"\$PWD\" = \"$WSDIR/deploy\" && echo dans-deploy" --mode inplace --dir "$WSDIR/deploy"
  grep -q "mode     = inplace" devq.d/verifiers/local.conf
  run "$DEVQ" verifier test local
  [ "$status" -eq 0 ]; [[ $output == *"dans-deploy"* ]]
  # Rouge sur la branche : le diagnostic reçoit le skill du dépôt de tests, ouvert en lecture.
  "$DEVQ" verifier add e2e --command 'test ! -f "$DEVQ_REPO_APP/bug.txt"' --tests-repo qa --diag-skill qa:skills/diag/SKILL.md
  export FAKE_ARGS_FILE=$WSDIR/args
  script "code edit bug.txt bogue" "diag diag environnement"
  run "$DEVQ" new code -r app -p "E2E" --verify local --verify e2e --wait
  [ "$status" -eq 3 ]
  [ "$(state S-0001 '.chain.local.branch.status')" = green ]
  grep -q "Vérifie d'abord les logs." .devq/sessions/S-0001/passes/*-diag-app/prompt.md
  grep -q "clones/qa" args
  run "$DEVQ" verifier add z --command x --mode autre
  [ "$status" -ne 0 ]
}

# ── Réglages du .env ────────────────────────────────────────────────────────

@test "DEVQ_MAX_PARALLEL : au plus N jobs en même temps" {
  envset DEVQ_MAX_PARALLEL 1
  export FAKE_MODE=slow FAKE_SLEEP=2
  mkdir p1 p2
  "$DEVQ" new explore -d p1 -p a >/dev/null
  "$DEVQ" new explore -d p2 -p b >/dev/null
  sleep 1
  [ "$(state S-0001 .status)" = running ]; [ "$(state S-0002 .status)" = queued ]
  wait_status S-0002 answered 20
}

@test "AGENT_TIMEOUT_MIN : passe trop longue arrêtée, raison dans le journal" {
  envset AGENT_TIMEOUT_MIN 0.05
  export FAKE_MODE=slow FAKE_SLEEP=30
  "$DEVQ" new explore -d proj -p "lent" >/dev/null
  for _ in $(seq 100); do case $(state S-0001 .status) in running|queued) sleep 0.1 ;; *) break ;; esac; done
  [ "$(state S-0001 .status)" = stopped ] || [ "$(state S-0001 .status)" = error ]
  "$DEVQ" logs S-0001 | grep -q "délai"
}

@test "AGENT_EXTRA_ARGS : arguments ajoutés à chaque appel d'agent" {
  envset AGENT_EXTRA_ARGS '--add-x --add-y'
  export FAKE_ARGS_FILE=$WSDIR/args
  "$DEVQ" new explore -d proj -p x --wait >/dev/null
  grep -qx -- --add-x args; grep -qx -- --add-y args
}

@test "Jira : JIRA_EMAIL (Basic), JIRA_TECH_MARKER, JIRA_NOTIFY_ON_MR" {
  mkdir -p forge/jira
  jq -n '{key: "PROJ-7", fields: {summary: "Sept", description: "&&app\n&&> demande de la description", comment: {comments: [{body: "@dev\n&&> demande du commentaire technique"}]}}}' > forge/jira/PROJ-7.json
  envset JIRA_EMAIL moi@example.com
  envset JIRA_TECH_MARKER '@dev'
  envset JIRA_NOTIFY_ON_MR 1
  run "$DEVQ" new code --jira PROJ-7 --wait
  [ "$status" -eq 0 ]
  grep -q "Authorization: Basic" forge/calls.log
  [ "$(jq -r .prompt .devq/sessions/S-0001/session.json)" = "demande du commentaire technique" ]
  grep -q "merge_requests/1" forge/jira-comments.log
}

@test "CONVERGE_TARGET et CONVERGE_MAX_PASSES : valeurs par défaut de la convergence" {
  envset CONVERGE_TARGET 9.5
  envset CONVERGE_MAX_PASSES 1
  script "review score 9" "fix edit a.txt x" "review score 9.2"
  run "$DEVQ" new code -r app -p "C" --converge --wait
  [ "$status" -eq 3 ]
  [ "$(pstate S-0001 app .converge.target)" = 9.5 ]
  [ "$(pstate S-0001 app .converge.end)" = max ]
}

@test "DEVQ_RETENTION_DAYS : âge des sessions archivées par gc" {
  envset DEVQ_RETENTION_DAYS 1
  "$DEVQ" new explore -d proj -p x --wait >/dev/null
  jq --arg d "$(date -u -v-2d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '2 days ago' +%Y-%m-%dT%H:%M:%SZ)" '.ended = $d' \
    .devq/sessions/S-0001/state.json > s && mv s .devq/sessions/S-0001/state.json
  run "$DEVQ" gc --dry-run
  [[ $output == *"S-0001"* ]]
  envset DEVQ_RETENTION_DAYS 30
  run "$DEVQ" gc --dry-run
  [[ $output != *"S-0001"* ]]
}

@test "notifications : NOTIFY_ON filtre, NOTIFY_QUIET coupe le bureau mais pas le webhook" {
  mkdir -p stub
  printf '#!/bin/sh\necho "$@" >> %s/desktop.log\n' "$WSDIR" > stub/osascript
  cp stub/osascript stub/notify-send; chmod +x stub/*
  export PATH=$WSDIR/stub:$PATH
  unset NOTIFY_DESKTOP
  envset NOTIFY_DESKTOP 1
  envset NOTIFY_WEBHOOK_URL https://hooks.test/x
  envset NOTIFY_ON error
  "$DEVQ" new explore -d proj -p "réussie : pas notifiée" --wait >/dev/null || true
  sleep 0.5
  [ ! -f desktop.log ]
  "$DEVQ" new explore -d proj -p "échec FAKE:fail" --wait >/dev/null || true
  for _ in $(seq 30); do [ -f desktop.log ] && break; sleep 0.1; done
  grep -q "S-0002" desktop.log
  grep -q "S-0002" forge/webhook.log
  rm desktop.log
  envset NOTIFY_QUIET 00:00-23:59
  "$DEVQ" new explore -d proj -p "la nuit FAKE:fail" --wait >/dev/null || true
  for _ in $(seq 30); do grep -q "S-0003" forge/webhook.log 2>/dev/null && break; sleep 0.1; done
  [ ! -f desktop.log ]
  grep -q "S-0003" forge/webhook.log
}

# ── Assistants en pseudo-terminal ───────────────────────────────────────────

@test "assistant exploration (devq explore) en pseudo-terminal" {
  command -v python3 >/dev/null || skip "python3 absent"
  # question + ligne vide ; dépôt coché ; pas de dossier ; libellé ; « Lancer en arrière-plan ».
  "$PTY" 0.4 "$DEVQ" explore -- 'Où est la TVA ?\r' '\r' ' ' '\r' '\r' 'tva\r' '\x1b[B' '\r' > out.txt
  [ "$(jq -r .flavor .devq/sessions/S-0001/session.json)" = explore ]
  [ "$(jq -r .label .devq/sessions/S-0001/session.json)" = tva ]
  wait_status S-0001 answered 20
}

@test "day sans ticket en pseudo-terminal : mes tickets Jira, cochés, lancés" {
  command -v python3 >/dev/null || skip "python3 absent"
  mkdir -p forge/jira
  jq -n '{key: "PROJ-1", fields: {summary: "Un", description: "&&app", comment: {comments: []}}}' > forge/jira/PROJ-1.json
  jq -n '{issues: [{key: "PROJ-1", fields: {summary: "Un", status: {name: "À faire"}}}]}' > forge/jira/search.json
  # coche le ticket, valide ; « Lancer » pour le ticket.
  "$PTY" 0.5 "$DEVQ" day -- ' ' '\r' '\r' > out.txt
  grep -q "PROJ-1" out.txt
  [ "$(jq -r .jira.key .devq/sessions/S-0001/session.json)" = PROJ-1 ]
}

@test "tableau de bord au clavier : a (agir sur « à toi »), j, r (lancer), ?, Entrée, q" {
  command -v python3 >/dev/null || skip "python3 absent"
  "$DEVQ" new explore -d proj -p "À lancer plus tard" --save >/dev/null
  script "code ask"
  "$DEVQ" new code -r app -p "Questions" --wait >/dev/null || true
  [ "$(state S-0002 .status)" = asked ]
  # S-0002 (à toi) est en tête : a → répondre (↓ = fraud, puis texte), une touche pour revenir, q.
  DEVQ_NO_PAGER=1 "$PTY" 0.5 "$DEVQ" -- 'a' '\x1b[B' '\r' '10s\r' ' ' 'q' > dash.txt
  grep -q "À TOI" dash.txt
  wait_status S-0002 done 20
  # S-0002 terminée passe sous S-0001 (prête) : Début → S-0001, j → S-0002, k → S-0001, r → lancer ;
  # ? → aide ; Entrée → carte ; R → dépôts ; q.
  DEVQ_NO_PAGER=1 "$PTY" 0.5 "$DEVQ" -- '\x1b[H' 'j' 'k' 'r' ' ' '?' ' ' '\r' ' ' 'R' ' ' 'q' >> dash.txt
  grep -q "fraud" .devq/sessions/S-0002/passes/002-answer-app/prompt.md
  wait_status S-0001 answered 20
  grep -q "review-mr" dash.txt                       # l'aide s'est affichée
  grep -q "remotes/app" dash.txt                     # R : la liste des dépôts
  grep -q "R .*dépôts" dash.txt
}

@test "tableau de bord au clavier : R (dépôts, dossiers locaux), t, D, P (pause), v (diff), o (MR), x (supprimer)" {
  command -v python3 >/dev/null || skip "python3 absent"
  "$DEVQ" new code -r app -p "Avec MR" --wait >/dev/null
  "$DEVQ" new explore -d proj -p "Dans proj" --wait >/dev/null
  "$DEVQ" new code -r app:ai/nuit -p "Nuit" --every day --at 03:00 >/dev/null
  [ -n "$(state S-0001 '.projects[].mr.url // empty')" ]
  # Fin → S-0001 (la plus ancienne) : v, o, puis x confirmé.
  DEVQ_NO_PAGER=1 DEVQ_OPEN=echo "$PTY" 0.6 "$DEVQ" -- R ' ' t ' ' D ' ' P '\r' ' ' '\x1b[F' v ' ' o ' ' x 'o\r' ' ' q > dash.txt
  plain=$(sed 's/\x1b\[[0-9;?<>]*[a-zA-Z]//g' dash.txt)
  [[ $plain == *"Dépôts déclarés"* ]]; [[ $plain == *"remotes/app"* ]]
  [[ $plain == *"Dossiers locaux utilisés"* ]]; [[ $plain == *"$WSDIR/proj"*"1 session(s)"* ]]
  [[ $plain == *"devq doctor"* ]]
  [[ $plain == *"R-0001 : mettre en pause"* ]]
  [ "$(jq -r .paused .devq/schedules/R-0001.json)" = true ]
  [[ $plain == *"diff --git"* ]]
  [[ $plain == *"Ouvert : http"* ]]
  [ ! -d .devq/sessions/S-0001 ]                       # x : supprimée après confirmation
  [[ $plain == *"v "*"diff"* ]]; [[ $plain == *"o "*"ouvrir la MR"* ]]; [[ $plain == *"x "*"supprimer"* ]]
  [[ $plain == *"r "*"relancer"* ]]
  [[ $plain == *"t "*"à toi"*"P "*"programmées"*"R "*"dépôts"*"D "*"santé"* ]]
}

@test "tableau de bord : chaque geste possible est affiché (programmée : r lancer maintenant ; en cours : f ; supervision : Nouveau)" {
  command -v python3 >/dev/null || skip "python3 absent"
  "$DEVQ" new explore -d proj -p "Plus tard" --at 23:59 >/dev/null
  [ "$(state S-0001 .status)" = scheduled ]
  DEVQ_NO_PAGER=1 "$PTY" 0.6 "$DEVQ" -- r 'o\r' ' ' q > d1.txt
  grep -q "lancer maintenant" d1.txt
  grep -q "sans attendre l’heure prévue" d1.txt
  wait_status S-0001 answered 20
  export FAKE_MODE=slow FAKE_SLEEP=4
  "$DEVQ" new code -r app -p "Lente" >/dev/null
  wait_status S-0002 running 10
  run env COLUMNS=160 "$DEVQ"
  [[ $output == *"ajouter une consigne"* ]]
  [[ $output == *"❯ ▰▱▱ devq"* ]]                     # le logo : une session en cours
  run env COLUMNS=160 "$DEVQ" watch
  [[ $output == *"Nouveau"*"coder"* ]]
  "$DEVQ" stop S-0002 >/dev/null
}

@test "R : aucun dossier local → le dire ; un dossier local disparu est signalé" {
  command -v python3 >/dev/null || skip "python3 absent"
  DEVQ_NO_PAGER=1 "$PTY" 0.6 "$DEVQ" -- R ' ' q > d1.txt
  grep -q "Aucun dossier local" d1.txt
  mkdir "$WSDIR/ephemere"; "$DEVQ" new explore -d "$WSDIR/ephemere" -p x --wait >/dev/null; rmdir "$WSDIR/ephemere"
  DEVQ_NO_PAGER=1 "$PTY" 0.6 "$DEVQ" -- R ' ' q > d2.txt
  grep -q "ephemere" d2.txt; ! grep -q "Aucun dossier local" d2.txt
  grep -q "introuvable\|n’existe\|existe pas" d2.txt
}

@test "tableau de bord : accueil vide, puis « tout roule », « à toi », « tout est bouclé »" {
  run "$DEVQ"
  [ "$status" -eq 0 ]
  [[ $output == *"Tout est calme"* ]]; [[ $output == *"Bienvenue"* ]]; [[ $output == *"coder"* ]]
  [[ $output == *"❯ ▱▱▱ devq"* ]]                     # le logo : une file vide
  # Une session qui travaille (agent ralenti).
  FAKE_PACE=1 "$DEVQ" new explore -d proj -p "Lent" -l "Exploration lente" >/dev/null
  wait_status S-0001 running 20
  run "$DEVQ" watch
  [[ $output == *"Tout roule : une session travaille pour toi"* ]]
  [[ $output == *"EN COURS · 1"* ]]; [[ $output == *"suivre en direct"* ]]
  wait_status S-0001 answered 40
  run "$DEVQ" watch
  [[ $output == *"Tout est bouclé : une session terminée aujourd’hui"* ]]
  [[ $output == *"à l’instant"* ]]; [[ $output == *"demander une suite"* ]]
  # Une question de l'IA passe devant tout le reste, et le geste proposé est « répondre ».
  script "code ask"
  "$DEVQ" new code -r app -p "Questions" --wait >/dev/null || true
  run "$DEVQ"
  [[ $output == *"Une session attend ta réponse"* ]]
  [[ $output == *"a une question pour toi"* ]]
  [[ $output == *"S-0002"*"répondre"* ]]
  # Une session prête et une programmée : mentionnées discrètement.
  "$DEVQ" new explore -d proj -p "Plus tard" --save >/dev/null
  "$DEVQ" new code -r app -p "Cette nuit" --at "+2h" >/dev/null
  run "$DEVQ"
  [[ $output == *"une prête à lancer"* ]]; [[ $output == *"une programmée"* ]]
  run env DEVQ_LANG=en "$DEVQ"
  [[ $output == *"One session is waiting for you"* ]]; [[ $output == *"one scheduled"* ]]
}

@test "tableau de bord : six terminées au plus, le reste résumé ; colonnes adaptées à la largeur" {
  for i in 1 2 3 4 5 6 7 8; do "$DEVQ" new explore -d proj -p "Question $i" --wait >/dev/null; done
  run env COLUMNS=150 "$DEVQ"
  [[ $output == *"Tout est bouclé : 8 sessions terminées"* ]]
  [[ $output == *"… et 2 de plus"* ]]
  [[ $output != *"S-0001 "* ]]                       # les plus anciennes sont résumées
  [[ $output == *"✔ Préparation ━ ✔ Exploration ━ ✔ Réponse"* ]]   # la frise nommée, en large
  run env COLUMNS=90 "$DEVQ"
  [[ $output != *"✔ Préparation ━ ✔"* ]]             # étroit : la frise cède la place au titre
  # Les résumées restent atteignables : Fin → la plus ancienne, affichée et choisie.
  DEVQ_NO_PAGER=1 "$PTY" 0.5 "$DEVQ" -- '\x1b[F' '\r' ' ' q > dash.txt
  plain=$(sed 's/\x1b\[[0-9;?<>]*[a-zA-Z]//g' dash.txt)
  [[ $plain == *"▸ S-0001"* ]]; [[ $plain == *"S-0001 · Question 1"* ]]
  # / : recherche (titre, identifiant), Entrée sur la session trouvée, Échap pour tout revoir.
  DEVQ_NO_PAGER=1 "$PTY" 0.5 "$DEVQ" -- / 'question 2\r' '\r' ' ' / '\x15rien de tel\r' '\x1b' '\x1b' > dash.txt
  plain=$(sed 's/\x1b\[[0-9;?<>]*[a-zA-Z]//g' dash.txt)
  [[ $plain == *"Recherche « question 2 » · 1 trouvée(s)"* ]]; [[ $plain == *"S-0002 · Question 2"* ]]
  [[ $plain == *"Aucune session ne correspond à « rien de tel »"* ]]
  [[ $plain == *"/ "*"rechercher"* ]]
  run env COLUMNS=150 "$DEVQ" watch -q s-0007
  [[ $output == *"S-0007"* ]]; [[ $output != *"S-0006"* ]]; [[ $output == *"TERMINÉ · 1"* ]]
  # Finie il y a plus de 24 h : toujours listée et choisissable, mais hors du « bouclé aujourd'hui ».
  jq '.ended = "2020-01-01T00:00:00Z"' .devq/sessions/S-0008/state.json > s.json && mv s.json .devq/sessions/S-0008/state.json
  run env COLUMNS=150 "$DEVQ"
  [[ $output == *"Tout est bouclé : 7 sessions terminées"* ]]; [[ $output == *"TERMINÉ · 8"* ]]
  DEVQ_NO_PAGER=1 "$PTY" 0.5 "$DEVQ" -- '\x1b[F' '\r' ' ' q > dash.txt   # l'ancienne vient en dernier
  [[ $(sed 's/\x1b\[[0-9;?<>]*[a-zA-Z]//g' dash.txt) == *"S-0008 · Question 8"* ]]
}

@test "tableau de bord : bilan des 7 derniers jours (sessions, MR, note, durée, jetons)" {
  run "$DEVQ"
  [[ $output != *"7 derniers jours"* ]]               # rien encore : pas de bilan
  FAKE_SCRIPT=$WSDIR/script; printf '%s\n' 'code edit a.txt x' 'review score 7' 'fix edit a.txt y' 'review score 9' > "$FAKE_SCRIPT"
  export FAKE_SCRIPT
  "$DEVQ" new code -r app -p "Une tâche" --converge --wait >/dev/null
  "$DEVQ" new explore -d proj -p "Une question" --wait >/dev/null
  [ "$(state S-0001 .tokens.out)" = 1800 ]           # quatre passes de 450 jetons en sortie : le cumul de la session
  run env COLUMNS=150 "$DEVQ"
  [[ $output == *"7 derniers jours  2 sessions · 1 MR ouverte · note moyenne 9/10 · "*" de travail · 9,8 k jetons"* ]]
  run env COLUMNS=150 DEVQ_LANG=en "$DEVQ"
  [[ $output == *"Last 7 days  2 sessions · 1 MR opened · average score 9/10"*"9.8 k tokens"* ]]
}

@test "bilan des 7 derniers jours sans aucune note : pas d'erreur, chaque chiffre à sa place" {
  "$DEVQ" new explore -d proj -p "Question" --wait >/dev/null
  run env COLUMNS=150 "$DEVQ"
  [[ $output != *"integer expected"* ]]
  [[ $output == *"7 derniers jours  1 session · "*"2 k jetons"* ]]
  [[ $output != *"note moyenne"* ]]
}

@test "update : rien hors copie installée ; copie installée → à jour, --check, avis au tableau de bord, update" {
  run "$DEVQ" update
  [ "$status" -eq 0 ]; [[ $output == *"tourne depuis ses sources"* ]]
  local src=$WSDIR/src root=$BATS_TEST_DIRNAME/..
  mkdir -p "$src"
  cp -R "$root/bin" "$root/lib" "$root/share" "$root/install.sh" "$root/LICENSE" "$src/"
  "$src/install.sh" --prefix "$WSDIR/inst" --bin-dir "$WSDIR/bin" >/dev/null
  [ "$(sed -n 1p "$WSDIR/inst/.source")" = "$src" ]
  run "$WSDIR/bin/devq" update
  [ "$status" -eq 0 ]; [[ $output == *"est à jour"* ]]
  run "$WSDIR/bin/devq"
  [[ $output != *"devq update"* ]]
  sleep 1; printf '\n# changé\n' >> "$src/lib/cmd/view.sh"
  run "$WSDIR/bin/devq" update --check
  [ "$status" -eq 3 ]; [[ $output == *"Nouvelle version prête"* ]]
  run "$WSDIR/bin/devq"
  [[ $output == *"Nouvelle version de devq prête : devq update"* ]]
  "$WSDIR/bin/devq" daemon start >/dev/null
  run "$WSDIR/bin/devq" update
  [ "$status" -eq 0 ]; [[ $output == *"Mis à jour : devq"* ]]; [[ $output == *"Démon relancé"* ]]
  grep -q '# changé' "$WSDIR/inst/lib/cmd/view.sh"
  run "$WSDIR/bin/devq" update
  [[ $output == *"est à jour"* ]]
  "$WSDIR/bin/devq" daemon stop >/dev/null
  run "$WSDIR/bin/devq" update --pull
  [ "$status" -ne 0 ]; [[ $output == *"git pull a échoué"* ]]   # les sources ne sont pas un dépôt git
  printf '{"status": "running"}' > "$WSDIR/.devq/jobs/J-9999.json"
  sleep 1; printf '# encore\n' >> "$src/lib/cmd/view.sh"
  run "$WSDIR/bin/devq" update
  [ "$status" -ne 0 ]; [[ $output == *"1 session(s) travaillent"* ]]
  run "$WSDIR/bin/devq" update --force
  [ "$status" -eq 0 ]; [[ $output == *"Mis à jour"* ]]
  run "$WSDIR/bin/devq" update --nimporte
  [ "$status" -ne 0 ]
  rm -rf "$src/install.sh"
  sleep 1; printf '# x\n' >> "$src/lib/cmd/view.sh"
  run "$WSDIR/bin/devq" update
  [ "$status" -ne 0 ]; [[ $output == *"Sources introuvables"* ]]
}

@test "tableau de bord au clavier : la sélection suit la session, Fin/Début, l (journal)" {
  command -v python3 >/dev/null || skip "python3 absent"
  "$DEVQ" new explore -d proj -p "Première" --wait >/dev/null
  "$DEVQ" new explore -d proj -p "Deuxième" --wait >/dev/null
  "$DEVQ" new explore -d proj -p "Troisième" --save >/dev/null
  # S-0003 (prête) est choisie d'abord ; Fin → S-0001 ; l → son journal ; Début → S-0003 ; r → lancée.
  "$PTY" 0.5 "$DEVQ" -- '\x1b[F' 'l' ' ' '\x1b[H' 'r' ' ' 'q' > dash.txt
  grep -q "Première" dash.txt
  wait_status S-0003 answered 20
}

@test "choix parmi 30 dépôts : recherche exacte puis approchée, Ctrl-A sur le filtre, Entrée prend la ligne trouvée" {
  command -v python3 >/dev/null || skip "python3 absent"
  local i
  for i in $(seq -w 1 29); do "$DEVQ" repo add "file://$WSDIR/remotes/app.git" --name "svc-$i" --default main >/dev/null; done
  [ "$("$DEVQ" repo ls --names | wc -l | tr -d ' ')" = 30 ]
  # « svc-2 » → svc-20…29 ; Ctrl-A les coche tous ; Retour arrière n'efface que la recherche.
  "$PTY" 0.3 "$DEVQ" explore -- 'Q\r' '\r' 's' 'v' 'c' '-' '2' '\x01' '\x7f' '\r' '\r' '\r' '\x1b[B' '\r' > out.txt
  grep -q "10 coché(s) · 10 affiché(s) sur 30" out.txt
  grep -q "↓ 18 de plus" out.txt                     # la liste complète déborde : on le dit
  [ "$(jq '.projects | length' .devq/sessions/S-0001/session.json)" = 10 ]
  [ "$(jq -r '.projects[0].name' .devq/sessions/S-0001/session.json)" = svc-20 ]
  # Recherche approchée « sc29 » (lettres dans l'ordre) → svc-29 seul ; Entrée sans cocher le prend.
  "$PTY" 0.3 "$DEVQ" explore -- 'Q\r' '\r' 's' 'c' '2' '9' '\r' '\r' '\r' '\x1b[B' '\r' > out2.txt
  grep -q "0 coché(s) · 1 affiché(s) sur 30" out2.txt
  [ "$(jq -r '[.projects[].name] | join(",")' .devq/sessions/S-0002/session.json)" = svc-29 ]
  # Rien ne correspond : on le dit.
  "$PTY" 0.3 "$DEVQ" explore -- 'Q\r' '\r' 'z' 'z' 'z' '\x1b' > out3.txt
  grep -q "aucun résultat" out3.txt
}

# ── Déroulé visible et terminaux modernes (Ghostty…) ────────────────────────

@test "déroulé : panneau de la session choisie (toutes les étapes, étape k sur n), et dans le suivi en direct" {
  run "$DEVQ" new code -r app -p "Déroulé" --wait
  [ "$status" -eq 0 ]
  # Le suivi annonce le déroulé au départ, puis à chaque étape.
  [[ $output == *"étape 1 sur 4 · Code"* ]]
  [[ $output == *"Code ┄┄"*"Commit"*"Push"*"MR"* ]]
  [[ $output == *"toutes les étapes sont faites"* ]]
  # Le tableau de bord détaille la session choisie.
  "$DEVQ" new code -r app -p "Pas encore" --save >/dev/null
  run env COLUMNS=150 "$DEVQ"
  [[ $output == *"▸ S-0002  Pas encore"* ]]
  [[ $output == *"○ Code ┄┄ ○ Commit ┄┄ ○ Push ┄┄ ○ MR"* ]]
  [[ $output == *"étape 1 sur 4 · Code · à venir"* ]]
  # Étroit : seuls l'étape en cours et ses voisines gardent leur nom.
  run env COLUMNS=40 "$DEVQ"
  [[ $output == *"○ Code ┄┄ ○ Commit ┄┄ ○ ┄┄ ○"* ]]
}

@test "Ghostty : sortie synchronisée, titre d'onglet, progression d'onglet, liens MR cliquables" {
  command -v python3 >/dev/null || skip "python3 absent"
  "$DEVQ" new code -r app -p "Lien" --wait >/dev/null
  TERM_PROGRAM=ghostty "$PTY" 0.5 "$DEVQ" -- 'q' > g.txt
  grep -q $'\e\\[?2026h' g.txt                      # synchronisé
  grep -q $'\e\\]2;devq' g.txt                      # titre d'onglet
  grep -q $'\e\\]9;4;0' g.txt                       # progression d'onglet (rien en cours)
  grep -q $'\e\\]8;;https://' g.txt                 # MR cliquable
  # Ailleurs (Terminal.app…) : ni OSC 9 (ce serait une notification), ni liens.
  TERM_PROGRAM=Apple_Terminal "$PTY" 0.5 "$DEVQ" -- 'q' > a.txt
  ! grep -q $'\e\\]9;' a.txt
  ! grep -q $'\e\\]8;;' a.txt
}

# ── Personnaliser les prompts ───────────────────────────────────────────────

@test "config prompt : chaque prompt liste ses variables ; une variable inconnue des consignes est signalée" {
  run "$DEVQ" config prompt review --vars
  [ "$status" -eq 0 ]
  [[ $output == *"{{diff}}"*"diff de la branche"* ]]; [[ $output != *"{{answers}}"* ]]
  run "$DEVQ" config prompt answer --vars
  [[ $output == *"{{answers}}"*"tes réponses"* ]]
  run "$DEVQ" config prompt code --print
  [[ $output == *"variables : {{task}} {{project}} {{branch}}"* ]]
  printf '#!/bin/sh\nprintf "Branche {{branch}}, ticket {{tiket}}.\\n" >> "$1"\n' > ed.sh; chmod +x ed.sh
  run env EDITOR="$PWD/ed.sh" "$DEVQ" config prompt code
  [ "$status" -eq 0 ]
  [[ $output == *"Variables de code"* ]]
  [[ $output == *"{{tiket}} n’est pas une variable de code"* ]]; [[ $output != *"{{branch}} n’est pas"* ]]
  "$DEVQ" new code -r app -p "V" --wait >/dev/null
  grep -q "Branche ai/s-0001, ticket {{tiket}}" .devq/sessions/S-0001/passes/001-code-app/prompt.md
}

@test "config prompt : liste, personnaliser (copie + éditeur + contrôles), --print, --reset, standing ; utilisé par la passe" {
  run "$DEVQ" config prompt
  [[ $output == *"review"*"livré avec devq"* ]]; [[ $output == *"standing"*"aucune"* ]]
  # Personnaliser : copie du livré puis éditeur (ici, un « éditeur » qui ajoute une consigne).
  printf '#!/bin/sh\nprintf "Vérifie aussi les montants en centimes.\\n" >> "$1"\n' > ed.sh; chmod +x ed.sh
  run env EDITOR="$PWD/ed.sh" "$DEVQ" config prompt review
  [ "$status" -eq 0 ]; [[ $output == *"copiées dans devq.d/prompts/review.fr.md"* ]]
  # Seules les consignes sont copiées : le cadre (repère, données encadrées, note) reste livré.
  ! grep -q '^\[devq:review\]' devq.d/prompts/review.fr.md; ! grep -q 'nonce' devq.d/prompts/review.fr.md
  grep -q 'Revue de code' devq.d/prompts/review.fr.md
  grep -q 'montants en centimes' devq.d/prompts/review.fr.md
  run "$DEVQ" config prompt
  [[ $output == *"review"*"personnalisé · devq.d/prompts/review.fr.md"* ]]
  run "$DEVQ" config prompt review --print
  [[ $output == *"montants en centimes"* ]]; [[ $output == *"[devq:review]"* ]]; [[ $output == *"<<<DATA {{nonce}}"* ]]
  # Consignes permanentes : modèle commenté ; les commentaires ne partent pas à l'agent.
  printf '#!/bin/sh\nprintf "Toujours en TypeScript strict.\\n" >> "$1"\n' > ed2.sh; chmod +x ed2.sh
  EDITOR="$PWD/ed2.sh" "$DEVQ" config prompt standing >/dev/null
  run "$DEVQ" config prompt standing --print
  [[ $output == *"Consignes permanentes"* ]]; [[ $output == *"TypeScript strict"* ]]
  # La review utilise la version personnalisée, avec les consignes permanentes, sans les commentaires.
  "$DEVQ" new code -r app -p "R" --wait >/dev/null
  script "review score 8"
  "$DEVQ" review S-0001
  wait_status S-0001 done 20
  p=$(ls -d .devq/sessions/S-0001/passes/*review*/ | tail -n1)
  grep -q 'montants en centimes' "$p/prompt.md"
  grep -q 'TypeScript strict' "$p/prompt.md"
  ! grep -q 'Consignes permanentes' "$p/prompt.md"
  head -n1 "$p/prompt.md" | grep -q '^\[devq:review\]'                   # le cadre, toujours là
  grep -q '<<<DATA [0-9a-f]\{10\}' "$p/prompt.md"; grep -q 'Note globale : X/10' "$p/prompt.md"
  # Des consignes vides : signalées, le cadre suffit à faire tourner la passe.
  : > devq.d/prompts/review.fr.md
  run env EDITOR=true "$DEVQ" config prompt review
  [[ $output == *"Consignes vides"* ]]
  # Ancien format (prompt complet) : utilisé tel quel, signalé partout, avec ce qu'il a perdu.
  printf '[devq:review]\nRelis {{diff}}\n' > devq.d/prompts/review.fr.md
  run env EDITOR=true "$DEVQ" config prompt review
  [[ $output == *"ancien format"* ]]
  [[ $output == *"{{task}} a disparu"* ]]; [[ $output == *"{{nonce}} a disparu"* ]]; [[ $output == *"Note globale"* ]]
  run "$DEVQ" config prompt
  [[ $output == *"review"*"ancien format (prompt complet) · devq.d/prompts/review.fr.md"* ]]
  run "$DEVQ" doctor
  [[ $output == *"devq.d/prompts/review.fr.md est un prompt complet"* ]]
  run "$DEVQ" config prompt review --print
  [ "$(printf '%s\n' "$output" | tail -n1)" = 'Relis {{diff}}' ]
  # Retour au livré, la version perso gardée de côté.
  run "$DEVQ" config prompt review --reset
  [ "$status" -eq 0 ]; [ ! -f devq.d/prompts/review.fr.md ]; [ -f devq.d/prompts/review.fr.md.bak ]
  run "$DEVQ" config prompt review --reset
  [[ $output == *"déjà le prompt livré"* ]]
  "$DEVQ" config prompt standing --reset >/dev/null; [ ! -f devq.d/standing.md ]
  run "$DEVQ" config prompt standing --print
  [[ $output == *"Aucune consigne"* ]]
  run "$DEVQ" config prompt nimporte
  [ "$status" -ne 0 ]; [[ $output == *"Disponibles"*"review"* ]]
  run "$DEVQ" config prompt review --nope
  [ "$status" -ne 0 ]
}
