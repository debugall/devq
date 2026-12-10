#!/usr/bin/env bats
# Lot 3 : convergence, chaîne de validation, diagnostic, écriture des tests, backends codex / gemini.

load helpers/common

setup() { setup_ws; forge_env; mk_remote app; export FAKE_LOG=$WSDIR/agent.log; }
teardown() { teardown_ws; }

# verifier NOM COMMANDE [covers]
verifier() { "$DEVQ" verifier add "$1" --command "$2" ${3:+--covers "$3"} >/dev/null; }

@test "convergence : 6 → correction → 9, seuil atteint, notes et courbe" {
  script "review score 6" "fix edit src/main.txt corrigé" "review score 9"
  run "$DEVQ" new code -r app -p "Converge" --converge --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 app '.scores | map(tostring) | join(",")')" = "6,9" ]
  [ "$(pstate S-0001 app .converge.end)" = target ]
  [ "$(cut -f1 agent.log | tr '\n' ' ')" = "code review fix review " ]
  # La review tourne dans une session neuve (regard indépendant) ; la correction reprend celle du code.
  [ "$(sed -n 2p agent.log | cut -f2)" = new ]
  [ "$(sed -n 3p agent.log | cut -f2)" != new ]
  [ "$(git --git-dir=remotes/app.git rev-list --count main..ai/s-0001)" = 2 ]
  # Le diff est passé à la review entre balises à nonce.
  grep -q "<<<DATA [0-9a-f]\{10\}" .devq/sessions/S-0001/passes/002-review-app/prompt.md
  grep -q "work-code.txt" .devq/sessions/S-0001/passes/002-review-app/prompt.md
  run "$DEVQ" show S-0001
  [[ $output == *"notes : 6 9"* ]]
}

@test "convergence : plafond de passes → à toi (code 3) ; continue reprend la convergence" {
  script "review score 5" "fix edit a.txt x" "review score 6"
  run "$DEVQ" new code -r app -p "Plafond" --converge --max-passes 1 --wait
  [ "$status" -eq 3 ]
  [ "$(state S-0001 .status)" = blocked ]
  [ "$(pstate S-0001 app .converge.end)" = max ]
  script "review score 9"
  "$DEVQ" converge S-0001
  wait_status S-0001 done 20
  [ "$(pstate S-0001 app '.scores | length')" = 3 ]
}

@test "convergence : note en baisse → arrêt, meilleure note gardée" {
  script "review score 7" "fix edit a.txt x" "review score 5"
  run "$DEVQ" new code -r app -p "Baisse" --converge --target 9 --wait
  [ "$status" -eq 3 ]
  [ "$(pstate S-0001 app .converge.end)" = drop ]
  pstate S-0001 app '.steps[] | select(.id == "converge") | .note' | grep -q "meilleure : 7"
}

@test "convergence : review sans note stricte → erreur lisible ; --post-review publie sur la MR" {
  script "review noedit"
  run "$DEVQ" new code -r app -p "Sans note" --converge --wait
  [ "$status" -eq 2 ]
  state S-0001 .error | grep -q "Note globale"
  run "$DEVQ" new code -r app -p "Publie" --converge --post-review --wait
  [ "$status" -eq 0 ]
  grep -q "Note globale : 9/10" forge/notes.log
}

@test "convergence : CONVERGE_AGENT / CONVERGE_MODEL pour la review" {
  export CONVERGE_MODEL=relecteur-x FAKE_ARGS_FILE=$WSDIR/args
  "$DEVQ" new code -r app -p "Modèle" --converge --wait >/dev/null
  # Dernier appel = la review : modèle dédié.
  grep -qx relecteur-x args
}

@test "review ponctuelle : une note, sans boucle" {
  "$DEVQ" new code -r app -p "R" --wait >/dev/null
  script "review score 4"
  "$DEVQ" review S-0001
  wait_status S-0001 done 20
  [ "$(pstate S-0001 app '.scores | join(",")')" = "4" ]
  [ "$(grep -c '^fix' agent.log)" = 0 ]
}

@test "chaîne : base puis branche vertes → validée, MR brouillon passée prête" {
  verifier unit 'test -f README.md && echo "side=$DEVQ_SIDE repos=$DEVQ_REPOS"' app
  run "$DEVQ" new code -r app -p "Chaîne" --verify unit --draft-mr --wait
  [ "$status" -eq 0 ]
  [ "$(state S-0001 .status)" = validated ]
  [ "$(pstate S-0001 app '[.steps[].id] | join(",")')" = "code,commit,push,mr,verify,validated" ]
  [ "$(state S-0001 '.chain.unit.base.status')" = green ]
  [ "$(state S-0001 '.chain.unit.branch.status')" = green ]
  grep -q "side=base repos=app" .devq/sessions/S-0001/verify/unit/base-1.log
  grep -q "side=branch" .devq/sessions/S-0001/verify/unit/branch-1.log
  jq -e '.draft == false' forge/mr/grp_app/1.json
  run "$DEVQ" show S-0001
  [[ $output == *"Validation"* ]]; [[ $output == *"unit"*"✔"*"✔"* ]]
}

@test "chaîne ajoutée après coup : verify --verify sur une session déjà finie, même sans push" {
  verifier unit 'test -f README.md' app
  "$DEVQ" new code -r app -p "Sans chaîne" --no-push --no-mr --wait >/dev/null
  [ "$(pstate S-0001 app '[.steps[].id] | join(",")')" = "code,commit" ]
  run "$DEVQ" verify S-0001
  [ "$status" -ne 0 ]; [[ $output == *"devq verify S-0001 --verify NOM"* ]]
  run "$DEVQ" verify S-0001 --verify nope
  [ "$status" -ne 0 ]; [ "$(pstate S-0001 app '.steps | length')" = 2 ]
  run "$DEVQ" verify S-0001 --verify unit
  [ "$status" -eq 0 ]
  wait_status S-0001 validated 20
  [ "$(pstate S-0001 app '[.steps[].id] | join(",")')" = "code,commit,push,verify,validated" ]
  jq -e '.options.chain == ["unit"] and .options.push' .devq/sessions/S-0001/session.json
  git --git-dir=remotes/app.git rev-parse --verify -q ai/s-0001
  [ "$(state S-0001 '.chain.unit.branch.status')" = green ]
  "$DEVQ" logs S-0001 | grep -q "chaîne de validation ajoutée : unit"
  # Le même vérificateur redonné n'est pas doublé.
  "$DEVQ" verify S-0001 --verify unit >/dev/null
  wait_status S-0001 validated 20
  jq -e '.options.chain == ["unit"]' .devq/sessions/S-0001/session.json
}

@test "chaîne : rouge ×2 sur la branche → diagnostic « branche », correctif poussé, branche rejouée verte" {
  verifier e2e 'test ! -f bug.txt || test -f fix.txt'
  script "code edit bug.txt bogue"
  run "$DEVQ" new code -r app -p "Bug" --verify e2e --wait
  [ "$status" -eq 0 ]
  [ "$(state S-0001 .status)" = validated ]
  [ "$(state S-0001 '.chain.e2e.diag.cause')" = branche ]
  [ -f .devq/sessions/S-0001/verify/e2e/branch-2.log ]
  [ -f .devq/sessions/S-0001/verify/e2e/branch-3.log ]
  git --git-dir=remotes/app.git show ai/s-0001:fix.txt | grep -q correctif
  grep -q '^diag' agent.log
  # Le diagnostic reçoit la fin du journal du vérificateur entre balises.
  grep -q "<<<DIAGNOSTIC [0-9a-f]\{10\}" .devq/sessions/S-0001/passes/*-diag-app/prompt.md
}

@test "chaîne : diagnostic « environnement » → rien touché, chaîne arrêtée (à toi) ; verify rejoue" {
  verifier e2e 'test ! -f bug.txt || test -f ok.txt'
  script "code edit bug.txt bogue" "diag diag environnement"
  run "$DEVQ" new code -r app -p "Env" --verify e2e --wait
  [ "$status" -eq 3 ]
  [ "$(state S-0001 .status)" = blocked ]
  [ "$(state S-0001 '.chain.e2e.blocked')" = environnement ]
  [ "$(git --git-dir=remotes/app.git rev-list --count main..ai/s-0001)" = 1 ]
  run "$DEVQ" todo
  [[ $output == *"devq verify S-0001"* ]]
  # L'environnement est réparé : verify rejoue les côtés non verts.
  touch .devq/work/S-0001/app/ok.txt
  "$DEVQ" verify S-0001
  wait_status S-0001 validated 30
}

@test "chaîne : base cassee → vérificateur ignoré, les suivants continuent ; vérificateur hors périmètre sauté" {
  verifier casse 'false'
  verifier autre 'true' other-repo
  verifier ok 'true'
  run "$DEVQ" new code -r app -p "Base" --verify casse --verify autre --verify ok --wait
  [ "$status" -eq 0 ]
  [ "$(state S-0001 '.chain["casse"].skipped')" = base_broken ]
  [ "$(state S-0001 '.chain.autre.skipped')" = not_covered ]
  [ "$(state S-0001 '.chain.ok.branch.status')" = green ]
  [ "$(ls .devq/sessions/S-0001/verify/casse | tr '\n' ' ')" = "base-1.log base-2.log " ]
}

@test "chaîne : deux tours de diagnostic sans succès → à toi" {
  verifier e2e 'false_on_branch() { [ "$DEVQ_SIDE" = base ]; }; false_on_branch'
  run "$DEVQ" new code -r app -p "Toujours rouge" --verify e2e --wait
  [ "$status" -eq 3 ]
  [ "$(state S-0001 '.chain.e2e.blocked')" = diag_max ]
  [ "$(grep -c '^diag' agent.log)" = 2 ]
}

@test "tests : écrits après le vert, commités, chaîne rejouée, validée" {
  verifier unit 'true'
  run "$DEVQ" new code -r app -p "Avec tests" --verify unit --tests --scenario "trois colonnes" --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 app '[.steps[].id] | join(",")')" = "code,commit,push,mr,verify,tests,validated" ]
  git --git-dir=remotes/app.git show ai/s-0001:tests/test_feature.txt >/dev/null
  [ "$(pstate S-0001 app .stats.tests)" = 1 ]
  grep -q "trois colonnes" .devq/sessions/S-0001/passes/*-tests-app/prompt.md
  ! grep -q "trois colonnes" .devq/sessions/S-0001/passes/001-code-app/prompt.md
}

@test "tests : un test existant cité (par:) et vérifié sur disque → couvert" {
  verifier unit 'true'
  script "tests par app:README.md"
  run "$DEVQ" new code -r app -p "Déjà couvert" --verify unit --tests --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 app '.steps[] | select(.id == "tests") | .status')" = skipped ]
  [ "$(pstate S-0001 app .tests_covered_by)" = "app:README.md" ]
  script "tests par app:nexiste/pas.txt"
  run "$DEVQ" new code -r app -p "Faux" --verify unit --tests --wait
  [ "$status" -eq 2 ]
}

@test "tests : rouges après les tests → 2 corrections, puis à toi" {
  verifier unit 'test ! -d tests'
  run "$DEVQ" new code -r app -p "Tests rouges" --verify unit --tests --wait
  [ "$status" -eq 3 ]
  [ "$(grep -c '^tests' agent.log)" = 3 ]
  grep -q "unit" .devq/sessions/S-0001/passes/*-tests-app/prompt.md
}

@test "deux dépôts dans la chaîne : la validation attend que les deux soient poussés" {
  mk_remote lib
  verifier both 'test -n "$DEVQ_REPO_APP" && test -n "$DEVQ_REPO_LIB" && test -d "$DEVQ_REPO_LIB"'
  run "$DEVQ" new code -r app -r lib -p "Deux" --verify both --wait
  [ "$status" -eq 0 ]
  [ "$(pstate S-0001 app '.steps[-1].status')" = done ]
  [ "$(pstate S-0001 lib '.steps[-1].status')" = done ]
  grep -q "" .devq/sessions/S-0001/verify/both/branch-1.log || true
}

@test "suivi après validation : la chaîne rejoue la branche" {
  verifier unit 'true'
  "$DEVQ" new code -r app -p "V" --verify unit --wait >/dev/null
  "$DEVQ" follow S-0001 -m "Petite retouche"
  wait_status S-0001 validated 30
  [ -f .devq/sessions/S-0001/verify/unit/branch-2.log ]
}

@test "verifier : add, ls, test, rm" {
  run "$DEVQ" verifier add unit --command 'echo vert' --covers app --timeout 2m
  [ "$status" -eq 0 ]
  run "$DEVQ" verifier ls
  [[ $output == *"unit"*"app"*"echo vert"* ]]
  run "$DEVQ" verifier test unit
  [ "$status" -eq 0 ]; [[ $output == *"vert"* ]]
  run "$DEVQ" verifier add unit --command x
  [ "$status" -ne 0 ]
  "$DEVQ" verifier rm unit
  run "$DEVQ" verifier ls --names
  [ -z "$output" ]
}

@test "vérificateur trop long : arrêté au timeout, rouge" {
  "$DEVQ" verifier add lent --command 'sleep 5' --timeout 1s >/dev/null
  run "$DEVQ" new code -r app -p "Lent" --verify lent --wait
  [ "$(state S-0001 '.chain.lent.skipped')" = base_broken ]
  grep -q "timeout" .devq/sessions/S-0001/verify/lent/base-1.log
}

@test "codex et gemini : arguments de lecture seule et d'écriture" {
  export FAKE_FORMAT=text FAKE_ARGS_FILE=$WSDIR/args
  run "$DEVQ" new explore -d proj -p "Lire" --agent codex --wait
  [ "$status" -eq 0 ]
  grep -qx exec args; grep -qx read-only args
  run "$DEVQ" new explore -d proj -p "Lire" --agent gemini --wait
  [ "$status" -eq 0 ]
  grep -qx -- --approval-mode args; grep -qx default args
  git init -q -b main proj2 && echo a > proj2/a && git -C proj2 add -A && git -C proj2 commit -qm i
  "$DEVQ" new local -d proj2 -p "Écrire" --agent gemini --wait || true
  grep -qx auto_edit args
}
