#!/usr/bin/env bats
# Lot 1 : saveur code (clones gérés, worktrees, commit, push, MR), continue / rerun, gestes manuels, forges.

load helpers/common

setup() { setup_ws; forge_env; mk_remote app; export FAKE_LOG=$WSDIR/agent.log; }
teardown() { teardown_ws; }

@test "code : code → commit → push → MR, jeton en en-tête et jamais dans l'URL" {
  run "$DEVQ" new code -r app -p "Ajoute la TVA réduite" --wait
  [ "$status" -eq 0 ]
  [ "$(state S-0001 .status)" = "done" ]
  [ "$(pstate S-0001 app '[.steps[].id] | join(",")')" = "code,commit,push,mr" ]
  [ "$(pstate S-0001 app '[.steps[].status] | unique | join(",")')" = "done" ]
  [ "$(pstate S-0001 app .branch)" = "ai/s-0001" ]
  [ "$(remote_log app ai/s-0001 | head -n1)" = "Ajoute la TVA réduite" ]
  [ "$(pstate S-0001 app .mr.iid)" = 1 ]
  jq -e '.source_branch == "ai/s-0001" and .target_branch == "main" and (.title == "Ajoute la TVA réduite")' forge/mr/grp_app/1.json
  grep -q 'PRIVATE-TOKEN: glpat-secret' forge/calls.log
  ! grep -E '^[A-Z]+ [^ ]*glpat' forge/calls.log
  # Le worktree est dans .devq/work, le dossier interne est exclu de git.
  [ -d .devq/work/S-0001/app ]
  grep -qxF '.devq-internal/' .devq/clones/app/.git/info/exclude
  # L'agent ne reçoit pas les jetons du .env.
  export FAKE_ENV_FILE=$WSDIR/env.out
  "$DEVQ" daemon stop >/dev/null
  run "$DEVQ" new code -r app -p "encore" --wait
  ! grep -q glpat "$WSDIR/env.out"
}

@test "code : jetons &&dépôt:branche<départ dans la demande, commit message et stats" {
  run "$DEVQ" new code -p "Corrige le bug &&app:feature/fix<dev vite" --commit-message "fix: le bug" --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 app .branch)" = "feature/fix" ]
  [ "$(pstate S-0001 app .base)" = "dev" ]
  [ "$(jq -r .prompt .devq/sessions/S-0001/session.json)" = "Corrige le bug vite" ]
  [ "$(remote_log app feature/fix | head -n1)" = "fix: le bug" ]
  jq -e '.target_branch == "dev"' forge/mr/grp_app/1.json
  [ "$(pstate S-0001 app .stats.files)" = 1 ]
}

@test "code : les commits de l'agent sont repris dans celui de devq, trailers interdits retirés" {
  script "code commit src/main.txt modifié par l'agent"
  run "$DEVQ" new code -r app -p "Change main" --commit-message $'feat: main\n\nCo-authored-by: Copilot <x@y>' --wait
  [ "$status" -eq 0 ]
  [ "$(git --git-dir=remotes/app.git rev-list --count main..ai/s-0001)" = 1 ]
  ! git --git-dir=remotes/app.git log -1 --format=%B ai/s-0001 | grep -qi copilot
  git --git-dir=remotes/app.git show ai/s-0001:src/main.txt | grep -q "modifié par l'agent"
}

@test "code : l'IA répond sans coder → erreur lisible, code 2 ; continue recode seulement ce projet" {
  script "code noedit"
  run "$DEVQ" new code -r app -p "Fais un truc" --wait
  [ "$status" -eq 2 ]
  [ "$(state S-0001 .status)" = "error" ]
  [ "$(state S-0001 .attention)" = "true" ]
  state S-0001 .error | grep -q "l’IA a répondu au lieu de coder"
  [ "$(pstate S-0001 app '.steps[0].status')" = "error" ]
  run "$DEVQ" continue S-0001
  [ "$status" -eq 0 ]
  wait_status S-0001 done 20
  [ "$(grep -c '^code' agent.log)" = 2 ]
  # La deuxième passe reprend la session d'agent de la première.
  [ "$(sed -n 2p agent.log | cut -f2)" != new ]
}

@test "code : deux dépôts, un échoue, l'autre aboutit ; continue ne recode que celui en échec" {
  mk_remote lib
  script "code fail" "code edit lib.txt ok"
  run "$DEVQ" new code -r app -r lib -p "Deux dépôts" --wait
  [ "$status" -eq 2 ]
  [ "$(pstate S-0001 app .status)" = "error" ]
  [ "$(pstate S-0001 lib .status)" = "done" ]
  pstate S-0001 app .error | grep -q "boom"
  run "$DEVQ" continue S-0001
  wait_status S-0001 done 20
  [ "$(grep -c '^code' agent.log)" = 3 ]
  [ "$(ls forge/mr/grp_lib | wc -l | tr -d ' ')" = 1 ]
  # Le prompt de chaque projet nomme les autres projets de la session.
  grep -q -- "- lib" .devq/sessions/S-0001/passes/001-code-app/prompt.md
}

@test "code : agent partagé — une passe pour tous les dépôts, une MR par dépôt modifié, suivi partagé" {
  mk_remote lib; mk_remote doc
  script "code editin 0,1 x.txt partagé"
  run "$DEVQ" new code -r app -r lib -r doc -p "Trois dépôts" --shared-agent --wait
  [ "$status" -eq 0 ]
  [ "$(grep -c '^code' agent.log)" = 1 ]                                   # un seul agent
  jq -e '.options.shared_agent' .devq/sessions/S-0001/session.json
  # Il voit les dossiers des autres dépôts, nommés dans son prompt.
  p=.devq/sessions/S-0001/passes/001-code-app/prompt.md
  grep -q "TOUS les dépôts" "$p"; grep -q -- "- lib : .*(branche ai/s-0001)" "$p"; grep -q -- "- doc : " "$p"
  [[ $(pstate S-0001 lib '.steps[] | select(.id == "code") | .note') == *"agent partagé (app)"* ]]
  # app et lib modifiés : commit, push, MR chacun ; doc inchangé : ni commit, ni push, ni MR.
  git --git-dir=remotes/app.git show ai/s-0001:x.txt | grep -q partagé
  git --git-dir=remotes/lib.git show ai/s-0001:x.txt | grep -q partagé
  [ -f forge/mr/grp_app/1.json ]; [ -f forge/mr/grp_lib/1.json ]; [ ! -d forge/mr/grp_doc ]
  [ "$(pstate S-0001 doc '[.steps[].status] | join(",")')" = "done,skipped,skipped,skipped" ]
  [ "$(pstate S-0001 doc .status)" = done ]
  # Un suivi passe par le même agent, quel que soit le projet visé ; ici il ne touche que doc.
  script "follow editin 2 y.txt suite"
  "$DEVQ" follow S-0001 lib -m "Documente-le" >/dev/null
  for _ in $(seq 100); do [ "$(grep -c '^follow' agent.log)" = 1 ] && [ "$(state S-0001 .status)" = done ] && break; sleep 0.1; done
  [ "$(state S-0001 .status)" = done ]
  [ "$(grep -c '^follow' agent.log)" = 1 ]
  [ "$(grep '^follow' agent.log | cut -f2)" != new ]                     # la conversation de l'agent partagé
  [ -f .devq/sessions/S-0001/passes/002-follow-app/prompt.md ]
  git --git-dir=remotes/doc.git show ai/s-0001:y.txt | grep -q suite
  [ -f forge/mr/grp_doc/1.json ]
  [ "$(git --git-dir=remotes/app.git rev-list --count main..ai/s-0001)" = 1 ]   # app pas retouché
  # Un seul projet : l'option n'a pas d'effet ; --no-shared-agent la retire.
  "$DEVQ" new code -r app -r lib -p "Sans" --shared-agent --no-shared-agent --save >/dev/null
  ! jq -e '.options.shared_agent' .devq/sessions/S-0002/session.json
}

@test "code : agent partagé — plan et questions passent par le projet qui mène" {
  mk_remote lib
  script "plan noedit" "approve ask" "answer editin 1 z.txt réponse"
  run "$DEVQ" new code -r app -r lib -p "Plan partagé" --shared-agent --plan-first --wait
  [ "$status" -eq 3 ]
  [ "$(pstate S-0001 app .status)" = plan_ready ]
  [ "$(pstate S-0001 lib '.steps[0].status')" = todo ]                    # attend le projet qui mène
  "$DEVQ" plan S-0001 --approve >/dev/null
  wait_status S-0001 asked 20
  "$DEVQ" answer S-0001 -m "payment, 2 jours" >/dev/null
  wait_status S-0001 done 20
  [ "$(cut -f1 agent.log | tr '\n' ' ')" = "plan approve answer " ]
  [ -f forge/mr/grp_lib/1.json ]; [ ! -d forge/mr/grp_app ]
  [ "$(pstate S-0001 app .unchanged)" = true ]
}


@test "code : --no-push --no-mr → commit local seulement" {
  run "$DEVQ" new code -r app -p "Local seulement" --no-push --no-mr --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 app '[.steps[].id] | join(",")')" = "code,commit" ]
  ! git --git-dir=remotes/app.git rev-parse --verify -q ai/s-0001
  [ ! -e forge/calls.log ]
  # Push et MR à la main, ensuite.
  run "$DEVQ" push S-0001
  [ "$status" -eq 0 ]
  wait_status S-0001 done 20
  git --git-dir=remotes/app.git rev-parse --verify -q ai/s-0001
  run "$DEVQ" mr S-0001 app
  wait_status S-0001 done 20
  [ "$(pstate S-0001 app .mr.iid)" = 1 ]
}

@test "code : rerun réutilise la branche et retrouve la MR ouverte (pas de doublon)" {
  run "$DEVQ" new code -r app -p "Premier" --wait
  run "$DEVQ" rerun S-0001
  [ "$status" -ne 0 ]                       # confirmation exigée sans terminal
  run "$DEVQ" rerun S-0001 --yes
  [ "$status" -eq 0 ]
  wait_status S-0001 done 20
  [ "$(git --git-dir=remotes/app.git rev-list --count main..ai/s-0001)" = 2 ]
  [ "$(ls forge/mr/grp_app | wc -l | tr -d ' ')" = 1 ]
}

@test "code : pas de forge reconnue → MR sautée, avec la raison" {
  mk_remote nof none
  run "$DEVQ" new code -r nof -p "Sans forge" --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 nof '.steps[] | select(.id == "mr") | .status')" = "skipped" ]
  pstate S-0001 nof '.steps[] | select(.id == "mr") | .note' | grep -q "pas de forge"
}

@test "code : MR refusée par la forge → erreur à l'étape MR ; continue ne repousse pas, refait la MR" {
  mkdir -p forge && touch forge/mr-fail
  run "$DEVQ" new code -r app -p "MR KO" --wait
  [ "$status" -eq 2 ]
  [ "$(pstate S-0001 app '.steps[] | select(.id == "mr") | .status')" = "error" ]
  [ "$(pstate S-0001 app '.steps[] | select(.id == "push") | .status')" = "done" ]
  pstate S-0001 app .error | grep -q "HTTP 403"
  rm forge/mr-fail
  "$DEVQ" continue S-0001
  wait_status S-0001 done 20
  [ "$(grep -c '^code' agent.log)" = 1 ]
  [ "$(pstate S-0001 app .mr.iid)" = 1 ]
}

@test "code : jeton de forge absent → erreur claire à l'étape MR" {
  sed -i.bak 's/^GITLAB_TOKEN=.*/GITLAB_TOKEN=/' .env && rm .env.bak
  run "$DEVQ" new code -r app -p "Sans jeton" --wait
  [ "$status" -eq 2 ]
  pstate S-0001 app .error | grep -q "GITLAB_TOKEN"
}

@test "code : GitHub, PR en brouillon" {
  mk_remote gh github acme/gh
  run "$DEVQ" new code -r gh -p "Via GitHub" --draft-mr --wait
  [ "$status" -eq 0 ]
  jq -e '.draft == true and .head.ref == "ai/s-0001" and .base.ref == "main"' forge/mr/acme_gh/1.json
  [ "$(pstate S-0001 gh .mr.draft)" = "true" ]
  grep -q 'Authorization: Bearer ghp_secret' forge/calls.log
  grep -q 'api.github.com/repos/acme/gh/pulls' forge/calls.log
}

@test "code : stop pendant le codage, puis continue" {
  export FAKE_SLEEP=30
  script "code slow"
  "$DEVQ" new code -r app -p "Long" >/dev/null
  wait_status S-0001 running 10
  for _ in $(seq 100); do [ -s agent.log ] && break; sleep 0.1; done
  run "$DEVQ" stop S-0001
  [ "$status" -eq 0 ]
  wait_status S-0001 stopped 15
  [ "$(pstate S-0001 app '.steps[0].status')" = "stopped" ]
  ! pgrep -f "fake-agent" >/dev/null || ! pgrep -f "fake-agent" | xargs ps -o command= -p | grep -q "$WSDIR"
  run "$DEVQ" continue S-0001
  wait_status S-0001 done 20
}

@test "code : refus des actions incohérentes (projet inconnu, session non codage, verify sans chaîne)" {
  run "$DEVQ" new code -d proj -p "x"
  [ "$status" -ne 0 ]; [[ $output == *"dépôts déclarés"* ]]
  run "$DEVQ" new code -p "x"
  [ "$status" -ne 0 ]
  run "$DEVQ" new local -r app -p "x"
  [ "$status" -ne 0 ]
  run "$DEVQ" new explore -d proj -p "x" --verify nope
  [ "$status" -ne 0 ]
  "$DEVQ" new code -r app -p "ok" --wait >/dev/null
  run "$DEVQ" continue S-0001 nope
  [ "$status" -ne 0 ]; [[ $output == *"nope"* ]]
  run "$DEVQ" verify S-0001
  [ "$status" -ne 0 ]
  "$DEVQ" new explore -d proj -p "lecture" --wait >/dev/null
  run "$DEVQ" push S-0002
  [ "$status" -ne 0 ]; [[ $output == *"pas une session de codage"* ]]
}

@test "code : diff (retour de l'IA + diff), show par projet, todo, hide/unhide, prompt-segment" {
  script "code noedit"
  "$DEVQ" new code -r app -p "Erreur d'abord" --wait >/dev/null || true
  "$DEVQ" new code -r app -p "Puis OK" --wait >/dev/null
  run "$DEVQ" diff S-0002
  [ "$status" -eq 0 ]
  [[ $output == *"Retour de l’IA"* ]]
  [[ $output == *"work-code.txt"* ]]
  [[ $output == *"+1 −0"* ]]
  run "$DEVQ" show S-0002
  [[ $output == *"app"*"ai/s-0002"*"MR !1"* ]]
  [[ $output == *"Commit"* ]]
  run "$DEVQ" todo
  [[ $output == *"S-0001"* ]]; [[ $output == *"devq continue S-0001 app"* ]]
  [[ $output != *"S-0002"* ]]
  run "$DEVQ" prompt-segment
  [ "$output" = "⚑1" ]
  "$DEVQ" hide S-0001
  run "$DEVQ" prompt-segment
  [ "$output" = "" ]
  run "$DEVQ" ls
  [[ $output != *"S-0001"* ]]
  run "$DEVQ" ls --hidden
  [[ $output == *"S-0001"* ]]
  "$DEVQ" unhide S-0001
  run "$DEVQ" ls --json
  [ "$(jq length <<<"$output")" = 2 ]
}

@test "code : update-base — conflit avec la base résolu par l'IA, push forcé" {
  script "code edit src/main.txt ligne branche"
  "$DEVQ" new code -r app -p "Branche" --wait >/dev/null
  # La base bouge sur la même ligne.
  git clone -q remotes/app.git upd && echo "ligne base" >> upd/src/main.txt
  git -C upd commit -qam "base bouge" && git -C upd push -q origin main
  run "$DEVQ" update-base S-0001
  [ "$status" -eq 0 ]
  wait_status S-0001 done 30
  grep -q '^conflict' agent.log
  [ "$(pstate S-0001 app .force_push)" = "true" ] || [ "$(pstate S-0001 app '.steps[] | select(.id == "push") | .status')" = todo ]
  "$DEVQ" push S-0001
  wait_status S-0001 done 20
  git --git-dir=remotes/app.git merge-base --is-ancestor main ai/s-0001
}

@test "code : reconcile relit la MR et la branche distante" {
  "$DEVQ" new code -r app -p "R" --wait >/dev/null
  jq '.state = "merged"' forge/mr/grp_app/1.json > m && mv m forge/mr/grp_app/1.json
  run "$DEVQ" reconcile S-0001
  [ "$status" -eq 0 ]
  [[ $output == *"merged"* ]]
  [ "$(pstate S-0001 app .mr.state)" = "merged" ]
}

@test "code : webhook de notification à la fin" {
  sed -i.bak 's#^NOTIFY_WEBHOOK_URL=.*#NOTIFY_WEBHOOK_URL=https://hooks.test/x#' .env && rm .env.bak
  "$DEVQ" new code -r app -p "Notifie" --wait >/dev/null
  for _ in $(seq 30); do [ -s forge/webhook.log ] && break; sleep 0.1; done
  grep -q 'S-0001' forge/webhook.log
  grep -q 'devq show S-0001' forge/webhook.log
}

@test "code : budget quotidien atteint → passe refusée, erreur claire" {
  sed -i.bak 's/^AGENT_DAILY_BUDGET_USD=.*/AGENT_DAILY_BUDGET_USD=0.01/' .env && rm .env.bak
  "$DEVQ" new code -r app -p "Premier" --wait >/dev/null
  run "$DEVQ" new code -r app -p "Second" --wait
  [ "$status" -eq 2 ]
  state S-0002 .error | grep -q "budget"
}
