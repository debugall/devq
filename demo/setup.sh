#!/usr/bin/env bash
# Prépare un espace de démo reproductible (sans IA ni réseau) pour demo/devq.tape :
#   demo/setup.sh DOSSIER   puis, dans le shell enregistré : source DOSSIER/env.sh
# L'agent est le faux agent des tests (au ralenti), la forge GitLab et Jira sont simulées par
# test/fake-curl ; les URL git@gitlab.test:… pointent vers des dépôts nus locaux (url.insteadOf).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=${1:?dossier}
rm -rf "$D"; mkdir -p "$D"; D=$(cd "$D" && pwd -P)
W=$D/equipe-finance

cat > "$D/env.sh" <<EOF
export PATH="$ROOT/bin:\$PATH"
export GIT_CONFIG_GLOBAL="$D/gitconfig" GIT_AUTHOR_NAME="Camille" GIT_AUTHOR_EMAIL="camille@example.com"
export GIT_COMMITTER_NAME="Camille" GIT_COMMITTER_EMAIL="camille@example.com"
export AGENT_BIN="$ROOT/test/fake-agent" DEVQ_CURL="$ROOT/test/fake-curl" FAKE_FORGE="$D/forge"
export FAKE_SCRIPT="$D/agent.script" FAKE_PACE=0.35 NOTIFY_DESKTOP=0 DEVQ_LANG=fr EDITOR=true
export FAKE_ANSWER_FILE="$D/answer.md" FAKE_DEMO=1
export PS1='\[\e[1;35m\]equipe-finance\[\e[0m\] \$ '
cd "$W"
# Carton de chapitre (hors champ dans la vidéo : seul l'affichage est enregistré).
chap() {
  clear
  printf '\n\n   \e[2m%s\e[0m\n\n   \e[1;35m%s\e[0m\n\n' "\$1" "\$2"
  [ -z "\${3:-}" ] || printf '   %s\n' "\$3"
  [ -z "\${4:-}" ] || printf '   %s\n' "\$4"
  printf '\n'
}
# Ce que fera le faux agent aux prochaines passes (une ligne par passe).
agent() { printf '%s\n' "\$@" > "\$FAKE_SCRIPT"; }
EOF
# shellcheck disable=SC1091
. "$D/env.sh" 2>/dev/null || true
cd "$D"
git config --file "$D/gitconfig" url."file://$D/remotes/".insteadOf "git@gitlab.test:"
git config --file "$D/gitconfig" init.defaultBranch main

# Dépôts « distants » : un back en JS et un front.
seed() {
  local name=$1 s; s=$D/seed-$name; shift
  mkdir -p "$s" "$D/remotes/fin"
  git init -q -b main "$s"
  while [ $# -gt 0 ]; do mkdir -p "$s/$(dirname "$1")"; printf '%b\n' "$2" > "$s/$1"; shift 2; done
  find "$s" -name '*.sh' -exec chmod +x {} +
  git -C "$s" add -A && git -C "$s" commit -qm "Initial import"
  git -C "$s" branch develop
  git clone -q --bare "$s" "$D/remotes/fin/$name.git"
  rm -rf "$s"
}
seed api-billing README.md "# api-billing\nFacturation et TVA." \
  src/tax/rates.js "export const RATES = { normal: 0.2, intermediaire: 0.1 };" \
  src/invoice.js "import { RATES } from './tax/rates.js';\nexport const total = (ht, r) => ht * (1 + RATES[r]);" \
  test/invoice.test.js "// tests" \
  run-tests.sh "#!/bin/sh\necho '▶ node --test'\nsleep 1\necho '✔ 12 tests passés (0,8 s)'"
seed front-web README.md "# front-web" src/app.js "console.log('app');"

mkdir -p "$W" "$D/forge/jira"
cd "$W"
devq init --yes --lang fr >/dev/null
for kv in GITLAB_URL=https://gitlab.test GITLAB_TOKEN=glpat-demo0123456789 JIRA_URL=https://jira.test \
          JIRA_TOKEN=jira-demo-0123456789 NOTIFY_DESKTOP=0; do
  sed -i.bak "s#^${kv%%=*}=.*#$kv#" .env && rm -f .env.bak
done
devq repo add git@gitlab.test:fin/front-web.git --default main --group front >/dev/null
# Une trentaine de dépôts, comme dans une vraie équipe (même contenu, peu importe : seul le choix compte).
while read -r grp names; do
  for n in $names; do devq repo add git@gitlab.test:fin/front-web.git --name "$n" --default main --group "$grp" >/dev/null; done
done <<'LIST'
finance compta-export compta-rapports factures-pdf tva-referentiel
paiement paiement-api paiement-worker paiement-3ds remboursements fraude-scoring
front front-admin front-mobile design-system landing
plateforme auth-service notif-service gateway config-service feature-flags audit-log
data data-pipeline data-warehouse reporting-bi exports-csv catalogue-produits
outils ci-templates infra-terraform scripts-ops docs-interne
LIST

# Tickets Jira.
jq -n '{key: "FIN-42", fields: {summary: "Taux de TVA réduit à 5,5 %", status: {name: "À faire"},
  description: "Les produits alimentaires passent au taux réduit.\n&&api-billing\n&&> Ajoute le taux réduit (5,5 %) et utilise-le pour les produits alimentaires.\n&&? Une facture de 100 € HT alimentaire donne 105,50 € TTC.",
  comment: {comments: []}}}' > "$D/forge/jira/FIN-42.json"
jq -n '{key: "FIN-43", fields: {summary: "Arrondi des totaux au centime", status: {name: "À faire"},
  description: "&&api-billing\nArrondir le total TTC au centime le plus proche.", comment: {comments: []}}}' > "$D/forge/jira/FIN-43.json"
jq -n '{issues: [{key: "FIN-42", fields: {summary: "Taux de TVA réduit à 5,5 %", status: {name: "À faire"}}},
                 {key: "FIN-43", fields: {summary: "Arrondi des totaux au centime", status: {name: "À faire"}}}]}' > "$D/forge/jira/search.json"

cat > "$D/answer.md.ask" <<'EOF'
**merge** garde l'historique tel quel et ajoute un commit de fusion ;
**rebase** rejoue tes commits au-dessus de la branche cible : historique linéaire,
mais les SHA changent. Règle simple : rebase sur ta branche perso, merge sur les branches partagées.
EOF
cat > "$D/answer.md.plan" <<'EOF'
## Plan
1. `src/invoice.js` : ajouter `round2(x)` (arrondi au centime, demi vers le haut).
2. Appliquer `round2` au résultat de `total()`.
3. Tests : 100 € à 5,5 % → 105,50 € ; 0,005 → 0,01.
## Risques
- Les appelants qui comparent des totaux non arrondis (aucun trouvé).
EOF
cat > "$D/answer.md.explore-follow" <<'EOF'
Oui : `total()` est appelée par `src/invoice.js` uniquement ; aucun autre module ne lit `RATES`.
EOF
cat > "$D/answer.md" <<'EOF'
## Où est calculée la TVA ?

- Les taux sont dans `src/tax/rates.js` : `normal` (20 %) et `intermediaire` (10 %).
- `src/invoice.js` calcule le TTC : `total(ht, r) = ht × (1 + RATES[r])`.
- Aucun test ne couvre encore `total()` (`test/invoice.test.js` est vide).

Point d'attention : pas d'arrondi au centime, les totaux peuvent avoir 3 décimales.
EOF
printf '%s\n' "$D"
