#!/usr/bin/env bats
# Lot 2 : plan d'abord, questions de l'IA, suivis, saveur local, Jira, dériver une session.

load helpers/common

setup() { setup_ws; forge_env; mk_remote app; export FAKE_LOG=$WSDIR/agent.log; }
teardown() { teardown_ws; }

@test "plan d'abord : plan à approuver (code 3), régénéré dans la même session d'agent, approuvé avec remarque" {
  run "$DEVQ" new code -r app -p "Refonte TVA" --plan-first --wait
  [ "$status" -eq 3 ]
  [ "$(state S-0001 .status)" = "plan_ready" ]
  [ "$(state S-0001 .attention)" = "true" ]
  [ "$(pstate S-0001 app '.steps[0] | .id + ":" + .status')" = "plan:attention" ]
  # La passe de plan est en lecture seule et ne touche à rien.
  [ -z "$(git -C .devq/work/S-0001/app status --porcelain)" ]
  run "$DEVQ" plan S-0001
  [ "$status" -eq 0 ]
  [[ $output == *"## Plan"* ]]; [[ $output == *"itération 1"* ]]
  run "$DEVQ" plan S-0001 --regenerate
  [ "$status" -ne 0 ]                                    # retours obligatoires
  "$DEVQ" plan S-0001 --regenerate -m "garde l'API publique"
  wait_status S-0001 plan_ready 20
  [ "$(pstate S-0001 app .plan_iter)" = 2 ]
  [ "$(sed -n 2p agent.log | cut -f2)" = "$(sed -n 1p agent.log | cut -f2 | sed 's/new//')$(sed -n 2p agent.log | cut -f2)" ] || [ "$(sed -n 2p agent.log | cut -f2)" != new ]
  grep -q "garde l'API publique" .devq/sessions/S-0001/passes/002-plan-app/prompt.md
  "$DEVQ" plan S-0001 --approve -m "sans migration"
  wait_status S-0001 done 20
  grep -q '^approve' agent.log
  grep -q "sans migration" .devq/sessions/S-0001/passes/003-code-app/prompt.md
  grep -q "## Plan" .devq/sessions/S-0001/passes/003-code-app/prompt.md
  run "$DEVQ" plan S-0001 --approve
  [ "$status" -ne 0 ]                                    # plus rien à approuver
}

@test "plan : continue refuse et oriente vers plan / answer" {
  "$DEVQ" new code -r app -p "P" --plan-first --wait >/dev/null || true
  run "$DEVQ" continue S-0001
  [ "$status" -ne 0 ]
  [[ $output == *"devq plan"* ]]
}

@test "plan approuvé dont le codage échoue : relancé sans réapprobation" {
  script "approve fail"
  "$DEVQ" new code -r app -p "P" --plan-first --wait >/dev/null || true
  "$DEVQ" plan S-0001 --approve
  wait_status S-0001 error 20
  [ "$(pstate S-0001 app '.steps[0].status')" = "done" ]
  "$DEVQ" rerun S-0001 --yes
  wait_status S-0001 done 20
  [ "$(grep -c '^plan' agent.log)" = 1 ]
}

@test "questions : l'IA s'arrête (code 3), todo, réponse → reprise dans la même session d'agent" {
  script "code ask"
  run "$DEVQ" new code -r app -p "Timeout paiement" --wait
  [ "$status" -eq 3 ]
  [ "$(state S-0001 .status)" = "asked" ]
  [ "$(pstate S-0001 app '.questions | length')" = 2 ]
  run "$DEVQ" todo
  [[ $output == *"devq answer S-0001 app"* ]]
  run "$DEVQ" answer S-0001
  [[ $output == *"Quel service ?"* ]]; [[ $output == *"payment"* ]]
  run "$DEVQ" continue S-0001
  [ "$status" -ne 0 ]; [[ $output == *"devq answer"* ]]
  "$DEVQ" answer S-0001 -m "payment, 8 s"
  wait_status S-0001 done 20
  [ "$(sed -n 2p agent.log)" = "answer	$(sed -n 1p agent.log | cut -f2 | sed 's/new/fake/')" ] || [ "$(sed -n 2p agent.log | cut -f1)" = answer ]
  [ "$(sed -n 2p agent.log | cut -f2)" != new ]
  grep -q "payment, 8 s" .devq/sessions/S-0001/passes/002-answer-app/prompt.md
  # Le prompt de codage contenait les instructions de questions, avec le nonce.
  grep -q "<<<QUESTIONS [0-9a-f]\{10\}" .devq/sessions/S-0001/passes/001-code-app/prompt.md
}

@test "questions : --no-questions ne propose pas le bloc ; nonce faux ou JSON invalide ignorés" {
  "$DEVQ" new code -r app -p "Sans questions" --no-questions --wait >/dev/null
  ! grep -q "QUESTIONS" .devq/sessions/S-0001/passes/001-code-app/prompt.md
  script "code inject"
  run "$DEVQ" new code -r app -p "Injection" --wait
  [ "$status" -eq 0 ]
  [ "$(state S-0002 .status)" = "done" ]
  script "code badquestions"
  "$DEVQ" new code -r app -p "JSON cassé" --wait >/dev/null || true
  "$DEVQ" logs S-0003 | grep -q "QUESTIONS illisible"
}

@test "suivi en échec : gardé, signalé, et continue le rejoue" {
  "$DEVQ" new code -r app -p "Premier jet" --wait >/dev/null
  script "follow fail"
  "$DEVQ" follow S-0001 -m "Ajoute un test" >/dev/null
  wait_status S-0001 error 20
  [ "$(pstate S-0001 app .failed_follow)" = "Ajoute un test" ]
  run "$DEVQ" show S-0001
  [[ $output == *"Suivi en échec (app) : devq continue S-0001 le rejoue"* ]]
  script "follow edit t.txt ok"
  run "$DEVQ" continue S-0001
  [ "$status" -eq 0 ]
  wait_status S-0001 done 20
  [ "$(cut -f1 agent.log | tr '\n' ' ')" = "code follow follow " ]        # le suivi, pas la demande initiale
  grep -q "Ajoute un test" .devq/sessions/S-0001/passes/003-follow-app/prompt.md
  [ "$(pstate S-0001 app '.failed_follow // "none"')" = none ]
  [ "$(git --git-dir=remotes/app.git rev-list --count main..ai/s-0001)" = 2 ]
  "$DEVQ" logs S-0001 | grep -q "suivi en échec rejoué"
}


@test "suivi : même session d'agent, nouveau commit poussé, même MR" {
  "$DEVQ" new code -r app -p "Premier jet" --wait >/dev/null
  run "$DEVQ" follow S-0001 -m "Ajoute aussi un test"
  [ "$status" -eq 0 ]
  wait_status S-0001 done 20
  [ "$(sed -n 2p agent.log | cut -f1)" = follow ]
  [ "$(sed -n 2p agent.log | cut -f2)" != new ]
  [ "$(git --git-dir=remotes/app.git rev-list --count main..ai/s-0001)" = 2 ]
  [ "$(ls forge/mr/grp_app | wc -l | tr -d ' ')" = 1 ]
  grep -q "Ajoute aussi un test" .devq/sessions/S-0001/passes/002-follow-app/prompt.md
  # Suivi sans changement de code : signalé, rien de commité.
  script "follow noedit"
  "$DEVQ" follow S-0001 -m "Explique"
  wait_status S-0001 done 20
  "$DEVQ" logs S-0001 | grep -q "aucun changement de code"
  [ "$(git --git-dir=remotes/app.git rev-list --count main..ai/s-0001)" = 2 ]
}

@test "suivi : enregistré puis envoyé ; --when-done pendant que ça tourne part tout seul à la fin" {
  "$DEVQ" new code -r app -p "Base" --wait >/dev/null
  "$DEVQ" follow S-0001 -m "Plus tard" --save
  [ "$(pstate S-0001 app '.followups | length')" = 1 ]
  run "$DEVQ" follow S-0001 --send-saved
  [ "$status" -eq 0 ]
  wait_status S-0001 done 20
  [ "$(pstate S-0001 app '.followups | length')" = 0 ]
  grep -q '^follow' agent.log
  run "$DEVQ" follow S-0001 --send-saved
  [ "$status" -ne 0 ]
  # Pendant un travail long : le suivi attend la fin puis part.
  export FAKE_SLEEP=2
  "$DEVQ" daemon stop >/dev/null                      # le démon garde l'environnement qui l'a lancé
  script "follow slow"
  "$DEVQ" follow S-0001 -m "Long" >/dev/null
  wait_status S-0001 running 10
  "$DEVQ" follow S-0001 -m "Après coup" --when-done
  [ "$(pstate S-0001 app '[.followups[] | select(.auto)] | length')" = 1 ]
  for _ in $(seq 150); do [ "$(grep -c '^follow' agent.log)" -ge 3 ] && [ "$(state S-0001 .status)" = done ] && break; sleep 0.2; done
  [ "$(grep -c '^follow' agent.log)" = 3 ]
  grep -rq "Après coup" .devq/sessions/S-0001/passes/*/prompt.md
}

@test "suivi en file : part après la passe en cours, dans l'ordre" {
  export FAKE_SLEEP=2
  script "code slow"
  "$DEVQ" new code -r app -p "Lent" >/dev/null
  wait_status S-0001 running 10
  "$DEVQ" follow S-0001 -m "Suite 1" >/dev/null
  wait_status S-0001 done 30
  for _ in $(seq 50); do [ "$(grep -c . agent.log)" -ge 2 ] && [ "$(state S-0001 .status)" = done ] && break; sleep 0.2; done
  [ "$(cut -f1 agent.log | tr '\n' ' ')" = "code follow " ]
}

@test "local : en place sans branche — pas de commit, les fichiers restent modifiés" {
  git init -q -b main proj && git -C proj add -A && git -C proj commit -qm init
  run "$DEVQ" new local -d proj -p "Modifie en place" --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 proj '[.steps[].id] | join(",")')" = "code" ]
  [ -f proj/work-code.txt ]
  [ "$(git -C proj rev-list --count HEAD)" = 1 ]
}

@test "local : avec branche — refus si travail non commité, commit sur la branche, branche d'origine rendue" {
  git init -q -b main proj && git -C proj add -A && git -C proj commit -qm init
  echo "sale" >> proj/README.md
  run "$DEVQ" new local -d proj:ai/x -p "Branche" --no-push --wait
  [ "$status" -eq 2 ]
  state S-0001 .error | grep -q "non commité"
  git -C proj checkout -q -- README.md
  echo "à moi" > proj/perso.txt                          # non suivi : jamais ajouté
  run "$DEVQ" new local -d proj:ai/x -p "Branche" --no-push --restore-branch --wait
  [ "$status" -eq 0 ]
  [ "$(git -C proj rev-list --count main..ai/x)" = 1 ]
  ! git -C proj show --stat ai/x | grep -q perso.txt
  [ "$(git -C proj symbolic-ref --short HEAD)" = main ]
  [ -f proj/perso.txt ]
}

@test "local : --dirty-ok passe outre" {
  git init -q -b main proj && git -C proj add -A && git -C proj commit -qm init
  echo "sale" >> proj/README.md
  run "$DEVQ" new local -d proj:ai/y -p "Quand même" --no-push --dirty-ok --wait
  [ "$status" -eq 0 ]
}

@test "Jira : contexte, jetons &&, demande &&>, scénario &&?, branche feature/CLÉ-titre, commentaire + transition" {
  mkdir -p forge/jira
  jq -n '{key: "PROJ-12", fields: {summary: "Export CSV des factures", status: {name: "En cours"},
          description: "Il faut un export.\n&&app<dev\n&&> Ajoute GET /export.csv\n&&? un CSV avec 3 colonnes",
          comment: {comments: [{body: "#tech utiliser le streamer existant"}]}}}' > forge/jira/PROJ-12.json
  run "$DEVQ" new code --jira PROJ-12 --notify-jira --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 app .branch)" = "feature/PROJ-12-export-csv-des-factures" ]
  [ "$(pstate S-0001 app .base)" = "dev" ]
  [ "$(jq -r .prompt .devq/sessions/S-0001/session.json)" = "Ajoute GET /export.csv" ]
  [ "$(jq -r .scenario .devq/sessions/S-0001/session.json)" = "un CSV avec 3 colonnes" ]
  p=.devq/sessions/S-0001/passes/001-code-app/prompt.md
  grep -q "PROJ-12 — Export CSV des factures" "$p"
  grep -q "utiliser le streamer existant" "$p"
  ! grep -q "3 colonnes" "$p"                            # le scénario ne part qu'à l'étape tests
  [ "$(remote_log app feature/PROJ-12-export-csv-des-factures | head -n1)" = "PROJ-12 Export CSV des factures" ]
  grep -q "merge_requests/1" forge/jira-comments.log
  grep -q '"21"' forge/jira-transitions.log
  grep -q "Authorization: Bearer jira-secret" forge/calls.log
}

@test "Jira injoignable : la session part sans le ticket, et le dit" {
  run "$DEVQ" new code --jira PROJ-99 -r app -p "Sans ticket" --wait
  [ "$status" -eq 0 ]
  [[ $output == *"PROJ-99"* ]]
  [ "$(jq -r '.jira // "none"' .devq/sessions/S-0001/session.json)" = none ]
  run "$DEVQ" notify-jira S-0001 --yes
  [ "$status" -ne 0 ]
}

@test "notify-jira à la main (confirmation exigée)" {
  mkdir -p forge/jira
  jq -n '{key: "PROJ-7", fields: {summary: "Petit fix", description: "&&app", comment: {comments: []}}}' > forge/jira/PROJ-7.json
  "$DEVQ" new code --jira PROJ-7 -p "Fix" --wait >/dev/null
  [ ! -e forge/jira-comments.log ]
  run "$DEVQ" notify-jira S-0001
  [ "$status" -ne 0 ]
  run "$DEVQ" notify-jira S-0001 --yes
  [ "$status" -eq 0 ]
  grep -q "feature/PROJ-7-petit-fix" forge/jira-comments.log
}

@test "to-code : une exploration devient une session de codage dans la même session d'agent" {
  "$DEVQ" new explore -r app -p "Où est la TVA ?" --wait >/dev/null
  run "$DEVQ" to-code S-0001
  [ "$status" -eq 0 ]
  wait_status S-0002 done 20
  [ "$(jq -r .flavor .devq/sessions/S-0002/session.json)" = code ]
  [ "$(jq -r .resume_agent_session .devq/sessions/S-0002/session.json)" = "$(state S-0001 .agent_session)" ]
  [ "$(sed -n 2p agent.log | cut -f2)" = "$(state S-0001 .agent_session)" ]
}

@test "q <id> : la suite d'une question garde le fil" {
  "$DEVQ" q "Première question" >/dev/null
  run "$DEVQ" q S-0001 "Et ensuite ?"
  [ "$status" -eq 0 ]
  [[ $output == *"Et ensuite ?"* ]]
  [ "$(sed -n 2p agent.log | cut -f1)" = explore-follow ]
  [ "$(sed -n 2p agent.log | cut -f2)" != new ]
  run "$DEVQ" follow S-0001 -m "Encore une"
  wait_status S-0001 answered 20
}

@test "pièces jointes : follow, answer et q (--attach), recopiées dans la session et données à l'agent" {
  export FAKE_ARGS_FILE=$WSDIR/args
  printf 'capture' > capture.png; mkdir -p autre; printf 'autre' > autre/capture.png; printf 'log' > "trace erreur.log"
  "$DEVQ" new code -r app -p "Premier jet" --wait >/dev/null
  "$DEVQ" follow S-0001 -m "Vois la capture" --attach capture.png --attach autre/capture.png
  wait_status S-0001 done 20
  p=.devq/sessions/S-0001/passes/002-follow-app/prompt.md
  grep -q "Pièces jointes de ce message" "$p"
  grep -q "attachments/capture.png" "$p"; grep -q "attachments/2-capture.png" "$p"   # même nom : préfixé
  [ "$(cat .devq/sessions/S-0001/attachments/2-capture.png)" = autre ]
  grep -qx -- "--add-dir" args
  run "$DEVQ" follow S-0001 -m x --attach absent.png
  [ "$status" -ne 0 ]
  # answer -m --attach
  script "code ask"
  "$DEVQ" new code -r app -p "Questions" --wait >/dev/null || true
  "$DEVQ" answer S-0002 -m "payment, 8 s" --attach "trace erreur.log"
  wait_status S-0002 done 20
  grep -q "attachments/trace erreur.log" .devq/sessions/S-0002/passes/002-answer-app/prompt.md
  # q --attach, puis q <id> --attach (la suite garde le fil)
  "$DEVQ" q --attach capture.png "Que montre cette image ?" >/dev/null
  grep -q "attachments/capture.png" .devq/sessions/S-0003/passes/*/prompt.md
  "$DEVQ" q S-0003 --attach "trace erreur.log" "Et ce log ?" >/dev/null
  wait_status S-0003 answered 20
  [ "$(ls .devq/sessions/S-0003/attachments | wc -l | tr -d ' ')" = 2 ]
  grep -l "Et ce log" .devq/sessions/S-0003/passes/*/prompt.md | xargs grep -q "trace erreur.log"
}

@test "pièces jointes au clavier : « :a FICHIER », fichier glissé (guillemets, espaces échappés), absent signalé" {
  command -v python3 >/dev/null || skip "python3 absent"
  printf 'log' > "trace erreur.log"; printf 'img' > capture.png
  PTY=$BATS_TEST_DIRNAME/helpers/pty-drive
  "$PTY" 0.4 "$DEVQ" q -- 'Que disent ces fichiers ?\r' "'$WSDIR/trace erreur.log' \r" ':a capture.png\r' ':a absent.txt\r' '\r' > out.txt
  wait_status S-0001 answered 20
  grep -q "📎 joint : trace erreur.log" out.txt; grep -q "📎 joint : capture.png" out.txt
  grep -q "Fichier introuvable : absent.txt" out.txt
  p=$(ls .devq/sessions/S-0001/passes/*/prompt.md | head -1)
  grep -q "attachments/trace erreur.log" "$p"; grep -q "attachments/capture.png" "$p"
  ! grep -q "absent.txt" "$p"
  [ "$(jq -r .prompt .devq/sessions/S-0001/session.json)" = "Que disent ces fichiers ?" ]
  # Suivi au clavier (touche f du tableau de bord) : chemin échappé à la façon du glisser-déposer.
  "$PTY" 0.4 "$DEVQ" follow S-0001 -- 'Et maintenant ?\r' "${WSDIR// /\\ }/trace\\ erreur.log\r" '\r' > out2.txt
  wait_status S-0001 answered 20
  grep -q "📎 joint : trace erreur.log" out2.txt
  grep -l "Et maintenant" .devq/sessions/S-0001/passes/*/prompt.md | xargs grep -q "Pièces jointes de ce message"
}

@test "show : section Suivis (en attente, puis envoyés avec projet, pièces jointes et issue)" {
  printf 'img' > maquette.png
  "$DEVQ" new code -r app -p "Premier jet" --wait >/dev/null
  run "$DEVQ" show S-0001
  [[ $output != *"Suivis"* ]]                          # aucun suivi : pas de section
  "$DEVQ" follow S-0001 -m "Plus tard, renomme la fonction" --save >/dev/null
  run "$DEVQ" show S-0001
  [[ $output == *"Suivis"* ]]; [[ $output == *"En attente"* ]]
  [[ $output == *"enregistré"*"Plus tard, renomme la fonction"* ]]
  [[ $output == *"devq follow S-0001 --send-saved"* ]]
  "$DEVQ" follow S-0001 --send-saved >/dev/null
  wait_status S-0001 done 20
  "$DEVQ" follow S-0001 -m "Suis la maquette" --attach maquette.png >/dev/null
  wait_status S-0001 done 20
  run "$DEVQ" show S-0001
  [[ $output != *"En attente"* ]]; [[ $output == *"Envoyés"* ]]
  [[ $output == *"✔"*"app"*"suivi"*"Plus tard, renomme la fonction"* ]]
  [[ $output == *"suivi"*"Suis la maquette"*"📎 maquette.png"* ]]
  # Une question d'exploration : la suite (q <id>) apparaît aussi, sans projet.
  "$DEVQ" q "Première question" >/dev/null
  "$DEVQ" q S-0002 "Et ensuite ?" >/dev/null
  run "$DEVQ" show S-0002
  [[ $output == *"—"*"suivi"*"Et ensuite ?"* ]]
}

@test "dup, edit, export" {
  "$DEVQ" new code -r app -p "Original" -l "lib" --save >/dev/null
  run "$DEVQ" dup S-0001
  [ "$status" -eq 0 ]
  [ "$(state S-0002 .status)" = created ]
  [ "$(jq -r .prompt .devq/sessions/S-0002/session.json)" = Original ]
  "$DEVQ" edit S-0002 -p "Modifiée" -l "nouveau"
  [ "$(jq -r .prompt .devq/sessions/S-0002/session.json)" = "Modifiée" ]
  [ "$(state S-0002 .label)" = nouveau ]
  mk_remote lib2
  "$DEVQ" edit S-0002 --add-repo lib2
  [ "$(pstate S-0002 lib2 .status)" = todo ]
  "$DEVQ" edit S-0002 --rm-project app
  [ "$(jq '.projects | length' .devq/sessions/S-0002/session.json)" = 1 ]
  run "$DEVQ" export S-0001
  [ "$status" -eq 0 ]
  [[ $output == *"git clone"* ]]; [[ $output == *"remotes/app.git"* ]]
  bash -n <(printf '%s\n' "$output")
}

@test "en anglais : messages et prompts" {
  sed -i.bak 's/^DEVQ_LANG=.*/DEVQ_LANG=en/' .env && rm .env.bak
  export DEVQ_LANG=en
  run "$DEVQ" new code -r app -p "Add VAT" --wait
  [ "$status" -eq 0 ]
  [[ $output == *"work done"* ]]
  grep -q "Carry out the following development task" .devq/sessions/S-0001/passes/001-code-app/prompt.md
}
