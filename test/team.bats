#!/usr/bin/env bats
# Lot 5 : review de MR hors session, webhook entrant, partage d'état par git.

load helpers/common

setup() { setup_ws; forge_env; mk_remote app; export FAKE_LOG=$WSDIR/agent.log; }
teardown() { teardown_ws; }

@test "review-mr : relit une MR ouverte par quelqu'un d'autre, note publiée" {
  # Une branche et sa MR, faites hors de devq.
  git clone -q remotes/app.git other && git -C other checkout -qb feature/x && echo x > other/x.txt
  git -C other add -A && git -C other commit -qm x && git -C other push -q origin feature/x
  mkdir -p forge/mr/grp_app
  jq -n '{iid: 1, title: "Ajoute X", description: "Pour le client Y.", source_branch: "feature/x", target_branch: "main", state: "opened", draft: false, web_url: "https://gitlab.test/grp/app/-/merge_requests/1"}' > forge/mr/grp_app/1.json
  script "review score 7"
  run "$DEVQ" review-mr app 1 --post --wait
  [ "$status" -eq 0 ]
  [[ $output == *"Note globale : 7/10"* ]]
  [ "$(state S-0001 .status)" = done ]
  [ "$(pstate S-0001 app '.scores | join(",")')" = 7 ]
  grep -q "Note globale : 7/10" forge/notes.log
  grep -q "x.txt" .devq/sessions/S-0001/passes/001-review-app/prompt.md
  # Titre et description de la MR : hors de la tâche, dans un bloc DATA encadré par le nonce.
  rp=.devq/sessions/S-0001/passes/001-review-app/prompt.md
  ! jq -r .prompt .devq/sessions/S-0001/session.json | grep -q "Pour le client Y."
  awk '/^Titre et description de la MR/{f=1} f' "$rp" | sed -n 2p | grep -q '^<<<DATA [0-9a-f]\{10\}$'
  awk '/^Titre et description de la MR/{f=1} f' "$rp" | grep -q "Pour le client Y."
  [ "$(git --git-dir=remotes/app.git rev-parse feature/x)" = "$(git -C other rev-parse HEAD)" ]   # rien poussé
  run "$DEVQ" review-mr app
  [ "$status" -ne 0 ]
}

@test "hook : « /devq … » en commentaire de MR devient un suivi de la session" {
  "$DEVQ" new code -r app -p "Base" --wait >/dev/null
  envset DEVQ_HOOK_SECRET s3cret-hook; envset DEVQ_HOOK_USERS "alice, bob"
  export DEVQ_HOOK_TOKEN=s3cret-hook
  payload='{"object_kind":"note","user":{"username":"alice"},"object_attributes":{"note":"/devq renomme la variable"},"merge_request":{"source_branch":"ai/s-0001"},"project":{"web_url":"https://gitlab.test/grp/app"}}'
  # Une review-mr sur la même branche ne doit pas capter le suivi.
  # (la branche ai/s-0001 est extraite par S-0001 : la review travaille sur une copie détachée)
  run "$DEVQ" review-mr app 1 --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0002 app '.scores | length')" = 1 ]
  run "$DEVQ" hook <<<"$payload"
  [ "$status" -eq 0 ]
  [[ $output == *"S-0001"* ]]
  for _ in $(seq 100); do [ "$(grep -c '^follow' agent.log)" = 1 ] && [ "$(state S-0001 .status)" = done ] && break; sleep 0.1; done
  grep -q "renomme la variable" .devq/sessions/S-0001/passes/002-follow-app/prompt.md
  run "$DEVQ" hook <<<'{"user":{"username":"alice"},"object_attributes":{"note":"bravo"},"merge_request":{"source_branch":"ai/s-0001"}}'
  [ "$status" -eq 0 ]; [[ $output == *"ignoré"* ]]
  run "$DEVQ" hook <<<'{"user":{"username":"alice"},"object_attributes":{"note":"/devq x"},"merge_request":{"source_branch":"inconnue"}}'
  [ "$status" -ne 0 ]
  run "$DEVQ" hook <<<'pas du json'
  [ "$status" -ne 0 ]
}

@test "hook : fermé par défaut — sans secret, mauvais secret, sans liste d'auteurs, auteur inconnu, autre dépôt : refusé" {
  "$DEVQ" new code -r app -p "Base" --wait >/dev/null
  ok='{"user":{"username":"alice"},"object_attributes":{"note":"/devq pousse ça"},"merge_request":{"source_branch":"ai/s-0001"},"project":{"web_url":"https://gitlab.test/grp/app"}}'
  run "$DEVQ" hook <<<"$ok"
  [ "$status" -eq 2 ]; [[ $output == *"règle DEVQ_HOOK_SECRET"* ]]
  envset DEVQ_HOOK_SECRET s3cret-hook
  run env DEVQ_HOOK_TOKEN=mauvais "$DEVQ" hook <<<"$ok"
  [ "$status" -eq 2 ]
  run "$DEVQ" hook <<<"$ok"                             # pas de jeton du tout
  [ "$status" -eq 2 ]
  export DEVQ_HOOK_TOKEN=s3cret-hook
  run "$DEVQ" hook <<<"$ok"
  [ "$status" -eq 2 ]; [[ $output == *"règle DEVQ_HOOK_USERS"* ]]
  envset DEVQ_HOOK_USERS bob
  run "$DEVQ" hook <<<"$ok"
  [ "$status" -eq 2 ]; [[ $output == *"alice n’est pas dans DEVQ_HOOK_USERS"* ]]
  envset DEVQ_HOOK_USERS bob,alice
  run "$DEVQ" hook <<<"${ok/grp\/app/pirate\/app}"
  [ "$status" -eq 2 ]; [[ $output == *"pas le dépôt de S-0001"* ]]
  run "$DEVQ" hook <<<"${ok/\"project\"/\"autre\"}"        # sans dépôt dans la charge
  [ "$status" -eq 2 ]
  [ "$(grep -c '^follow' agent.log)" = 0 ]             # aucun suivi n'est parti
  run "$DEVQ" hook <<<"$ok"
  [ "$status" -eq 0 ]
}

@test "hook : format GitHub (issue_comment)" {
  mk_remote gh github acme/gh
  "$DEVQ" new code -r gh -p "Base" --wait >/dev/null
  envset DEVQ_HOOK_SECRET s3cret-hook; envset DEVQ_HOOK_USERS octocat
  run env DEVQ_HOOK_TOKEN=s3cret-hook "$DEVQ" hook <<<'{"comment":{"body":"/devq ajoute un log","user":{"login":"octocat"}},"pull_request":{"head":{"ref":"ai/s-0001"}},"repository":{"html_url":"https://github.com/acme/gh"}}'
  [ "$status" -eq 0 ]
}

@test "share : publier et récupérer l'état d'un collègue, sans .env ni réglages figés" {
  git init -q --bare shared.git
  sed -i.bak "s#^DEVQ_SHARE_REMOTE=.*#DEVQ_SHARE_REMOTE=file://$WSDIR/shared.git#" .env && rm .env.bak
  "$DEVQ" new explore -d proj -p "Partagée" -l "pour l'équipe" --wait >/dev/null
  DEVQ_SHARE_NAME=alice run "$DEVQ" share push
  [ "$status" -eq 0 ]
  git --git-dir=shared.git rev-parse --verify -q devq/alice
  ! git --git-dir=shared.git show devq/alice:S-0001/session.json | jq -e .env
  ! git --git-dir=shared.git ls-tree -r --name-only devq/alice | grep -q '\.env'
  DEVQ_SHARE_NAME=bob run "$DEVQ" share pull
  [ "$status" -eq 0 ]
  [[ $output == *"1 collègue"* ]]
  run "$DEVQ" share ls
  [[ $output == *"alice"*"S-0001"*"pour l'équipe"* ]]
}

@test "share sans dépôt configuré : message clair" {
  run "$DEVQ" share push
  [ "$status" -ne 0 ]; [[ $output == *"DEVQ_SHARE_REMOTE"* ]]
}
