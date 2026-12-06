#!/usr/bin/env bats
# Lot 4 : programmation, récurrences, Lancer ma journée, import de dépôts, gc, complétion, service.

load helpers/common

setup() { setup_ws; forge_env; mk_remote app; export FAKE_LOG=$WSDIR/agent.log; }
teardown() { teardown_ws; }

@test "--at : session programmée, visible, lancée par le démon à l'heure" {
  run "$DEVQ" new code -r app -p "Cette nuit" --at "+1h"
  [ "$status" -eq 0 ]
  [[ $output == *"programmée"* ]]
  [ "$(state S-0001 .status)" = scheduled ]
  run "$DEVQ" recur ls
  [[ $output == *"S-0001"* ]]
  run "$DEVQ" watch
  [[ $output == *"PROGRAMMÉ"* ]]
  # L'heure arrive.
  jq '.scheduled = 1' .devq/sessions/S-0001/state.json > s && mv s .devq/sessions/S-0001/state.json
  wait_status S-0001 done 30
  "$DEVQ" logs S-0001 | grep -q "échéance programmée"
}

@test "--at : date passée ou illisible refusée ; programmation annulée" {
  run "$DEVQ" new code -r app -p "x" --at "2001-01-01 10:00"
  [ "$status" -ne 0 ]; [[ $output == *"déjà passé"* ]]
  run "$DEVQ" new code -r app -p "x" --at "un jour"
  [ "$status" -ne 0 ]; [[ $output == *"illisible"* ]]
  "$DEVQ" new code -r app -p "x" --at "+2h" >/dev/null
  "$DEVQ" recur rm S-0001
  [ "$(state S-0001 .status)" = created ]
}

@test "--every : récurrence, 3 prochaines exécutions, ▶ maintenant avec branche datée, pause / reprise" {
  run "$DEVQ" new code -r app:ai/deps -p "Mets à jour les dépendances" --every weekdays --at 07:30 --keep 2
  [ "$status" -eq 0 ]
  [[ $output == *"R-0001"* ]]; [[ $output == *"Prochaines exécutions"* ]]
  [ "$(grep -c '07:30' <<<"$output")" -ge 3 ]
  [ "$(jq -r .every .devq/schedules/R-0001.json)" = weekdays ]
  run "$DEVQ" recur now R-0001
  [ "$status" -eq 0 ]
  wait_status S-0001 done 20
  day=$(date +%Y-%m-%d)
  [ "$(pstate S-0001 app .branch)" = "ai/deps-$day" ]
  "$DEVQ" recur now 1 >/dev/null
  wait_status S-0002 done 20
  [ "$(pstate S-0002 app .branch)" = "ai/deps-$day-2" ]
  # --keep 2 : la troisième exécution fait partir la plus ancienne.
  "$DEVQ" recur now 1 >/dev/null
  wait_status S-0003 done 20
  "$DEVQ" recur now 1 >/dev/null
  [ ! -d .devq/sessions/S-0001 ]
  wait_status S-0004 done 20
  "$DEVQ" recur pause R-0001
  [ "$(jq -r .paused .devq/schedules/R-0001.json)" = true ]
  run "$DEVQ" recur ls
  [[ $output == *"⏸ R-0001"* ]]
  "$DEVQ" recur resume R-0001
  [ "$(jq -r .paused .devq/schedules/R-0001.json)" = false ]
  "$DEVQ" recur rm R-0001
  [ ! -f .devq/schedules/R-0001.json ]
}

@test "récurrence échue pendant un arrêt : une seule exécution de rattrapage, signalée" {
  "$DEVQ" new code -r app -p "Quotidien" --every day --at 07:00 >/dev/null
  # Trois jours manqués.
  jq --argjson n $(( $(date +%s) - 3 * 86400 - 60 )) '.next = $n' .devq/schedules/R-0001.json > r && mv r .devq/schedules/R-0001.json
  "$DEVQ" daemon start >/dev/null
  wait_status S-0001 done 30
  sleep 1.5
  [ ! -d .devq/sessions/S-0002 ]
  "$DEVQ" logs S-0001 | grep -q "manquée"
  [ "$(jq -r .next .devq/schedules/R-0001.json)" -gt "$(date +%s)" ]
}

@test "--only-if-commits : échéance sautée si la base n'a pas bougé" {
  "$DEVQ" new code -r app -p "Si commits" --every day --at 07:00 --only-if-commits >/dev/null
  past() { jq --argjson n $(( $(date +%s) - 10 )) '.next = $n' .devq/schedules/R-0001.json > r && mv r .devq/schedules/R-0001.json; }
  past; "$DEVQ" daemon start >/dev/null
  wait_status S-0001 done 30
  # Le démon peut réécrire la récurrence juste après la fin de S-0001 : l'échéance est reposée tant
  # que la deuxième exécution n'est pas consignée.
  for _ in $(seq 100); do
    [ "$(jq '.runs | length' .devq/schedules/R-0001.json)" = 2 ] && break
    [ "$(jq -r .next .devq/schedules/R-0001.json)" -le "$(date +%s)" ] || past
    sleep 0.2
  done
  [ "$(jq -r '.runs[1].skipped' .devq/schedules/R-0001.json)" = no_commits ]
  [ ! -d .devq/sessions/S-0002 ]
}

@test "récurrence invalide refusée" {
  run "$DEVQ" new code -r app -p "x" --every hourly
  [ "$status" -ne 0 ]
  run "$DEVQ" new code -r app -p "x" --every day --at 25:00
  [ "$status" -ne 0 ]
}

@test "day : une session par ticket, réglages du modèle, ticket sans dépôt ignoré sans terminal" {
  mkdir -p forge/jira
  jq -n '{key: "PROJ-1", fields: {summary: "Export CSV", description: "&&app", comment: {comments: []}}}' > forge/jira/PROJ-1.json
  jq -n '{key: "PROJ-2", fields: {summary: "Pagination", description: "aucun dépôt ici", comment: {comments: []}}}' > forge/jira/PROJ-2.json
  "$DEVQ" verifier add unit --command true >/dev/null
  "$DEVQ" new code --jira PROJ-1 --verify unit --converge --save >/dev/null      # le modèle
  run "$DEVQ" day PROJ-1 PROJ-2 --save
  [ "$status" -eq 0 ]
  [[ $output == *"1 enregistrée"* ]]; [[ $output == *"1 ignorée"* ]]
  jq -e '.options.converge and (.options.chain == ["unit"]) and .jira.key == "PROJ-1"' .devq/sessions/S-0002/session.json
  run "$DEVQ" day
  [ "$status" -ne 0 ]                                        # sans terminal : tickets obligatoires
}

@test "repo import : groupe GitLab et organisation GitHub" {
  mkdir -p forge
  jq -n '[{path: "api", ssh_url_to_repo: "git@gitlab.test:fin/api.git", default_branch: "develop", path_with_namespace: "fin/api"},
          {path: "web", ssh_url_to_repo: "git@gitlab.test:fin/web.git", default_branch: "main", path_with_namespace: "fin/web"}]' > forge/gitlab-group.json
  run "$DEVQ" repo import --gitlab-group fin
  [ "$status" -eq 0 ]
  [[ $output == *"2 dépôt(s)"* ]]
  [ "$(repo_field_t api project)" = "fin/api" ]
  jq -n '[{name: "site", ssh_url: "git@github.com:acme/site.git", default_branch: "main", full_name: "acme/site", archived: false},
          {name: "old", ssh_url: "git@github.com:acme/old.git", default_branch: "main", full_name: "acme/old", archived: true}]' > forge/github-org.json
  run "$DEVQ" repo import --github-org acme
  [[ $output == *"1 dépôt(s)"* ]]
  run "$DEVQ" repo ls
  [[ $output == *"site"*"github"* ]]
  [[ $output != *"acme/old"* ]]
  run "$DEVQ" repo import --gitlab-group fin
  [[ $output == *"0 dépôt(s)"* ]]                           # déjà connus
}

repo_field_t() { awk -v n="[$1]" -v k="$2" '$0 == n { f = 1; next } /^\[/ { f = 0 } f && $1 == k { print $3 }' devq.d/repos.conf; }

@test "gc : archive les sessions terminées anciennes, garde le reste" {
  "$DEVQ" new explore -d proj -p "vieux" --wait >/dev/null
  "$DEVQ" new explore -d proj -p "récent" --wait >/dev/null
  jq '.ended = "2020-01-01T00:00:00Z"' .devq/sessions/S-0001/state.json > s && mv s .devq/sessions/S-0001/state.json
  run "$DEVQ" gc --dry-run
  [[ $output == *"S-0001"* ]]; [[ $output != *"S-0002"* ]]
  [ -d .devq/sessions/S-0001 ]
  "$DEVQ" gc
  [ ! -d .devq/sessions/S-0001 ]
  [ -f .devq/archive/2020-01/S-0001.tar.gz ]
  [ -d .devq/sessions/S-0002 ]
}

@test "completion bash / zsh / fish : scripts valides" {
  run "$DEVQ" completion bash
  [ "$status" -eq 0 ]
  bash -n <(printf '%s\n' "$output")
  [[ $output == *"complete -F _devq devq"* ]]
  run "$DEVQ" completion zsh
  [[ $output == *"#compdef devq"* ]]
  run "$DEVQ" completion fish
  [[ $output == *"complete -c devq"* ]]
  "$DEVQ" new explore -d proj -p "x" --save >/dev/null
  run "$DEVQ" ls --ids
  [ "$output" = S-0001 ]
}

@test "daemon install / uninstall : fichier de service écrit (sans le charger)" {
  export DEVQ_SERVICE_DRY=1 HOME=$WSDIR/home XDG_CONFIG_HOME=$WSDIR/home/.config
  run "$DEVQ" daemon install
  [ "$status" -eq 0 ]
  f=$(find "$WSDIR/home" -name 'io.devq.*.plist' -o -name 'devq-*.service' | head -n1)
  [ -n "$f" ]
  grep -q "daemon" "$f"; grep -q "$WSDIR" "$f"
  "$DEVQ" daemon uninstall
  [ ! -e "$f" ]
}

PTY=$BATS_TEST_DIRNAME/helpers/pty-drive

@test "assistant code en pseudo-terminal : 5 étapes jusqu'au lancement, options par défaut cochées" {
  command -v python3 >/dev/null || skip "python3 absent"
  # tâche + ligne vide ; dépôt coché (espace, Entrée) ; libellé ; branche ; départ (défaut) ;
  # options (Entrée = défauts) ; « Lancer en arrière-plan » (↓ Entrée).
  "$PTY" 0.4 "$DEVQ" code -- '\r' 'Ajoute un endpoint\r' '\r' ' ' '\r' 'mon-lib\r' 'feature/ep\r' '\r' '\r' '\x1b[B' '\r' > out.txt
  [ -f .devq/sessions/S-0001/session.json ]
  [ "$(jq -r '.projects[0].branch' .devq/sessions/S-0001/session.json)" = feature/ep ]
  [ "$(jq -r '.projects[0].base' .devq/sessions/S-0001/session.json)" = main ]
  [ "$(jq -r .label .devq/sessions/S-0001/session.json)" = mon-lib ]
  jq -e '.options.push and .options.mr and .options.questions and (.options.plan_first | not)' .devq/sessions/S-0001/session.json
  grep -q "Commande équivalente" out.txt
  wait_status S-0001 done 20
}

@test "assistant local, plan, réponse et tableau de bord en pseudo-terminal" {
  command -v python3 >/dev/null || skip "python3 absent"
  git init -q -b main proj && git -C proj add -A && git -C proj commit -qm init
  # tâche ; dossier (défaut = dossier courant, effacé puis tapé) ; pas de branche ; fin ; options ; non ; enregistrer.
  "$PTY" 0.4 "$DEVQ" local -- 'Range le README\r' '\r' '\x15'"$WSDIR/proj"'\r' '\r' '\r' '\r' 'n\r' '\x1b[B' '\x1b[B' '\r' > out.txt
  [ "$(jq -r .flavor .devq/sessions/S-0001/session.json)" = local ]
  [ "$(state S-0001 .status)" = created ]
  # Tableau de bord : la session prête à lancer y figure ; « q » quitte.
  "$PTY" 0.5 "$DEVQ" -- 'q' > dash.txt
  grep -q "PRÊT À LANCER" dash.txt
  grep -q "S-0001" dash.txt
  # Plan à approuver, au clavier : « Approuver et coder », remarque.
  "$DEVQ" new code -r app -p "Plan" --plan-first --wait >/dev/null || true
  "$PTY" 0.4 "$DEVQ" plan S-0002 -- '\r' 'ok pour moi\r' > plan.txt
  grep -q "## Plan" plan.txt
  wait_status S-0002 done 20
  # Questions, au clavier : 1re question à choix (↓ = fraud), 2e en texte libre.
  script "code ask"
  "$DEVQ" new code -r app -p "Q" --wait >/dev/null || true
  "$PTY" 0.4 "$DEVQ" answer S-0003 -- '\x1b[B' '\r' '10s\r' > ans.txt
  wait_status S-0003 done 20
  grep -q "fraud" .devq/sessions/S-0003/passes/002-answer-app/prompt.md
  grep -q "10s" .devq/sessions/S-0003/passes/002-answer-app/prompt.md
}
