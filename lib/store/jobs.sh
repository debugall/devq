# shellcheck shell=bash
# Jobs : jobs/J-0001.json (statut, pid, périmètre) + un marqueur par job en attente dans queue/.
# Le nom du marqueur donne l'ordre : <priorité>-<numéro>-<id> (0 = lancé à la main, 1 = automatique).
#
# job.status : queued | running | done | failed | stopped
# job.scope  : ["repo:api-core", "dir:/abs/path"] ; ["*"] = périmètre inconnu (attend tout le monde).

jfile() { printf '%s/jobs/%s.json' "$DATA" "$1"; }

# job_enqueue SESSION TYPE SCOPE_JSON [manual|auto] [EXTRA_JSON] — imprime l'id du job.
job_enqueue() {
  local sid=$1 kind=$2 scope=$3 origin=${4:-manual} extra=${5:-'{}'} jid prio=0
  mkdir -p "$DATA/jobs" "$DATA/queue"
  jid=$(id_next J)
  [ "$origin" = manual ] || prio=1
  jq -n --arg id "$jid" --arg sid "$sid" --arg kind "$kind" --argjson scope "$scope" \
        --arg origin "$origin" --arg now "$(now_iso)" --argjson extra "$extra" '$extra + {
      id: $id, session: $sid, kind: $kind, scope: $scope, origin: $origin, status: "queued",
      pid: null, created: $now, started: null, ended: null, rc: null, last: null
    }' | json_write "$(jfile "$jid")"
  : > "$DATA/queue/$prio-${jid#J-}-$jid"
  printf '%s\n' "$jid"
}

job_set() {
  local jid=$1 filter=$2; shift 2
  with_lock "j-$jid" json_update "$(jfile "$jid")" "$filter" "$@"
}

job_get() { jq -r "$2" "$(jfile "$1")"; }

# queue_list — ids en attente, dans l'ordre de passage.
queue_list() {
  local f
  for f in $(ls "$DATA/queue" 2>/dev/null | sort); do printf '%s\n' "${f#*-*-}"; done
}

queue_remove() { rm -f "$DATA"/queue/*-"$1"; }

# jobs_running — ids des jobs dont le statut est running.
jobs_running() {
  local f
  for f in "$DATA"/jobs/J-*.json; do
    [ -e "$f" ] || continue
    if grep -q '"status": "running"' "$f"; then basename "$f" .json; fi
  done
}

pid_alive() { [ -n "${1:-}" ] && [ "$1" != null ] && kill -0 "$1" 2>/dev/null; }

# sched_pick MAX RUNNING_SCOPES QUEUE — fonction pure, testable : décide quels jobs démarrer.
#   RUNNING_SCOPES : une ligne par job en cours, clés séparées par des espaces.
#   QUEUE          : une ligne par job en attente, dans l'ordre : « JID clé clé… ».
# Règles : périmètres disjoints → parallèle (jusqu'à MAX) ; même clé → l'ordre de la file est gardé
# (une clé réclamée par un job en attente plus ancien bloque les suivants) ; « * » attend tout et bloque tout.
sched_pick() {
  local max=$1 running=$2 queue=$3 line jid key ok n=0 star=0
  local -a keys
  local -A busy=()
  # Les clés passent par `read -a` : jamais de développement de « * » en noms de fichiers.
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    n=$((n + 1))
    read -r -a keys <<<"$line"
    for key in "${keys[@]}"; do if [ "$key" = '*' ]; then star=1; else busy[$key]=1; fi; done
  done <<<"$running"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    read -r -a keys <<<"$line"
    jid=${keys[0]}; keys=("${keys[@]:1}")
    ok=1
    [ "$star" = 0 ] || ok=0
    if [ "$ok" = 1 ]; then
      for key in ${keys[@]+"${keys[@]}"}; do
        if [ "$key" = '*' ]; then { [ "$n" = 0 ] && [ "${#busy[@]}" = 0 ]; } || ok=0
        elif [ -n "${busy[$key]:-}" ]; then ok=0; fi
      done
    fi
    [ "$n" -lt "$max" ] || ok=0
    if [ "$ok" = 1 ]; then printf '%s\n' "$jid"; n=$((n + 1)); fi
    # Démarré ou non, ses clés sont prises : les jobs suivants sur le même périmètre attendent.
    for key in ${keys[@]+"${keys[@]}"}; do if [ "$key" = '*' ]; then star=1; else busy[$key]=1; fi; done
  done <<<"$queue"
}
