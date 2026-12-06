# Espace de travail jetable par test, faux agent, démon arrêté à la fin.
DEVQ=$BATS_TEST_DIRNAME/../bin/devq
FAKE=$BATS_TEST_DIRNAME/fake-agent

setup_ws() {
  WSDIR=$(mktemp -d "${BATS_TMPDIR:-/tmp}/devq-ws.XXXXXX")
  WSDIR=$(cd "$WSDIR" && pwd -P)
  export DEVQ_HOME=$WSDIR NO_COLOR=1 DEVQ_LANG=fr NOTIFY_DESKTOP=0
  export AGENT=claude AGENT_BIN=$FAKE
  export DEVQ_CURL=$BATS_TEST_DIRNAME/fake-curl FAKE_FORGE=$WSDIR/forge FAKE_SCRIPT=$WSDIR/fake.script
  export GIT_AUTHOR_NAME=tester GIT_AUTHOR_EMAIL=tester@example.com GIT_COMMITTER_NAME=tester GIT_COMMITTER_EMAIL=tester@example.com
  unset AGENT_MODEL GITLAB_TOKEN GITHUB_TOKEN JIRA_TOKEN FAKE_LOG FAKE_MODE NOTIFY_WEBHOOK_URL AGENT_DAILY_BUDGET_USD
  cd "$WSDIR"
  "$DEVQ" init --yes --lang fr >/dev/null 2>&1
  sed -i.bak 's/^NOTIFY_DESKTOP=.*/NOTIFY_DESKTOP=0/' .env && rm -f .env.bak
  mkdir -p proj && echo hello > proj/README.md
}

teardown_ws() {
  local f pid i
  "$DEVQ" daemon stop >/dev/null 2>&1 || true
  # Jobs encore en cours (lancés sans attendre la fin) : tout leur groupe est arrêté.
  for f in "$WSDIR"/.devq/jobs/J-*.json; do
    [ -e "$f" ] || continue
    pid=$(jq -r '.pid // empty' "$f" 2>/dev/null || true)
    [ -z "$pid" ] || kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  done
  cd /
  for i in 1 2 3 4 5; do rm -rf "$WSDIR" 2>/dev/null && break; sleep 0.3; done
}

# wait_status ID STATUT [SECONDES]
wait_status() {
  local i st
  for ((i = 0; i < ${3:-10} * 10; i++)); do
    st=$(jq -r .status "$WSDIR/.devq/sessions/$1/state.json" 2>/dev/null || true)
    [ "$st" = "$2" ] && return 0
    sleep 0.1
  done
  echo "status of $1 = $st (expected $2)" >&2
  return 1
}

state() { jq -r "$2" "$WSDIR/.devq/sessions/$1/state.json"; }

# Charge les bibliothèques de devq dans le test (fonctions pures).
load_lib() {
  DEVQ_ROOT=$BATS_TEST_DIRNAME/..
  DEVQ_BIN=$DEVQ
  # shellcheck source=/dev/null
  . "$DEVQ_ROOT/lib/load.sh"
  DEVQ_LANG=${DEVQ_LANG:-fr} i18n_load; term_init   # français, quelle que soit la locale de la machine
}

# mk_remote NOM [forge] [projet] — dépôt distant (nu) avec main (README.md, src/main.txt) et dev, déclaré.
mk_remote() {
  local name=$1 forge=${2:-gitlab} project=${3:-grp/$1} seed
  seed=$WSDIR/seed-$name
  mkdir -p "$WSDIR/remotes" "$seed/src"
  git init -q -b main "$seed"
  echo "# $name" > "$seed/README.md"; echo "ligne 1" > "$seed/src/main.txt"
  git -C "$seed" add -A && git -C "$seed" commit -qm init
  git -C "$seed" branch dev
  git clone -q --bare "$seed" "$WSDIR/remotes/$name.git"
  rm -rf "$seed"
  if [ "$forge" = none ]; then "$DEVQ" repo add "file://$WSDIR/remotes/$name.git" --name "$name" --default main >/dev/null
  else "$DEVQ" repo add "file://$WSDIR/remotes/$name.git" --name "$name" --default main --forge "$forge" --project "$project" >/dev/null; fi
}

# remote_log NOM BRANCHE — sujets des commits de la branche distante.
remote_log() { git --git-dir="$WSDIR/remotes/$1.git" log --format=%s "$2" 2>/dev/null; }

# Jetons de forge et Jira dans le .env (jamais dans l'environnement : comme en vrai).
forge_env() {
  local kv
  for kv in GITLAB_URL=https://gitlab.test GITLAB_TOKEN=glpat-secret0123456789 GITHUB_TOKEN=ghp_secret0123456789 \
            JIRA_URL=https://jira.test JIRA_TOKEN=jira-secret-0123456789; do
    sed -i.bak "s#^${kv%%=*}=.*#$kv#" "$WSDIR/.env" && rm -f "$WSDIR/.env.bak"
  done
}

# script LIGNE… — le script du faux agent (une ligne consommée par passe).
script() { printf '%s\n' "$@" > "$FAKE_SCRIPT"; }

pstate() { jq -r --arg p "$2" ".projects[\$p] | ($3)" "$WSDIR/.devq/sessions/$1/state.json"; }

# envset CLÉ VALEUR — fixe une clé du .env (ajoutée si absente).
envset() {
  if grep -q "^$1=" "$WSDIR/.env"; then sed -i.bak "s#^$1=.*#$1=$2#" "$WSDIR/.env" && rm -f "$WSDIR/.env.bak"
  else printf '%s=%s\n' "$1" "$2" >> "$WSDIR/.env"; fi
}
