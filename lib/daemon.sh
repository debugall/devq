# shellcheck shell=bash
# Démon : un par espace de travail. Lit la file toutes les 0,5 s, lance les jobs dans leur propre
# groupe de process (set -m), repère les jobs dont le process a disparu.

daemon_pidfile() { printf '%s/run/daemon.pid' "$DATA"; }

daemon_pid() {
  local pid
  pid=$(cat "$(daemon_pidfile)" 2>/dev/null || true)
  if pid_alive "$pid"; then printf '%s' "$pid"; return 0; fi
  return 1
}

daemon_alive() { daemon_pid >/dev/null; }

# daemon_ensure — démarre le démon s'il ne tourne pas (dans son propre groupe : Ctrl-C ne l'atteint pas).
daemon_ensure() {
  daemon_alive && return 0
  mkdir -p "$DATA/run"
  local -a unset=(env)
  local k
  for k in "${DEVQ_SESSION_VARS[@]}"; do unset+=(-u "$k"); done
  # Descripteurs 3 à 9 fermés : le démon ne doit rien garder de son appelant (tube, terminal de test…).
  ( set -m; nohup "${unset[@]}" "$DEVQ_BIN" daemon run >> "$DATA/run/daemon.log" 2>&1 < /dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & )
  local i
  for ((i = 0; i < 40; i++)); do
    daemon_alive && return 0
    sleep 0.05
  done
  err "$(t err.daemon_start "$DATA/run/daemon.log")"
  return 1
}

daemon_stop() {
  local pid i
  pid=$(daemon_pid) || return 0
  kill -TERM "$pid" 2>/dev/null || true
  for ((i = 0; i < 50; i++)); do pid_alive "$pid" || return 0; sleep 0.1; done
  kill -KILL "$pid" 2>/dev/null || true
}

daemon_run() {
  local other
  mkdir -p "$DATA/run" "$DATA/jobs" "$DATA/queue"
  if other=$(daemon_pid) && [ "$other" != "$$" ]; then die "$(t err.daemon_running "$other")"; fi
  printf '%s\n' "$$" > "$(daemon_pidfile)"
  trap 'rm -f "$(daemon_pidfile)"; exit 0' TERM INT
  trap '' HUP
  set -m
  printf '%s daemon start pid=%s v%s\n' "$(now_iso)" "$$" "$DEVQ_VERSION"
  while :; do
    daemon_tick || printf '%s tick error\n' "$(now_iso)"
    sleep 0.5
  done
}

daemon_tick() {
  local jid pid sid st running='' queue='' scope picks
  # 1. Jobs « running » dont le process a disparu (kill -9, redémarrage) : échec, étape marquée.
  for jid in $(jobs_running); do
    pid=$(job_get "$jid" .pid)
    if pid_alive "$pid"; then
      running+=$(job_get "$jid" '.scope | join(" ")')$'\n'
      continue
    fi
    sid=$(job_get "$jid" .session)
    job_set "$jid" '.status = "failed" | .ended = $now' --arg now "$(now_iso)"
    st=$(state_get "$sid" .status 2>/dev/null || true)
    if [ "$st" = running ]; then
      state_set "$sid" '.status = "error" | .error = $msg | .ended = $now | .attention = true
                        | .steps |= map(if .status == "running" then .status = "error" | .end = $now else . end)' \
        --arg msg "$(t err.interrupted)" --arg now "$(now_iso)"
      events_add "$sid" error "$(t err.interrupted)"
    fi
    printf '%s %s lost (pid %s)\n' "$(now_iso)" "$jid" "$pid"
  done
  # 2. Programmations et récurrences échues.
  schedule_tick 2>>"$DATA/run/daemon.log" || true
  # 3. Ce qui peut démarrer.
  for jid in $(queue_list); do
    if [ ! -f "$(jfile "$jid")" ]; then queue_remove "$jid"; continue; fi
    scope=$(job_get "$jid" '.scope | join(" ")')
    queue+="$jid $scope"$'\n'
  done
  [ -n "$queue" ] || return 0
  picks=$(sched_pick "${DEVQ_MAX_PARALLEL:-3}" "$running" "$queue")
  for jid in $picks; do daemon_launch "$jid"; done
}

daemon_launch() {
  local jid=$1 pid
  queue_remove "$jid"
  "$DEVQ_BIN" __run-job "$jid" < /dev/null >> "$DATA/jobs/$jid.log" 2>&1 &
  pid=$!
  job_set "$jid" 'if .status == "queued" then .status = "running" | .pid = $pid | .started = $now else . end' \
    --argjson pid "$pid" --arg now "$(now_iso)"
  printf '%s %s start pid=%s\n' "$(now_iso)" "$jid" "$pid"
}

# job_stop JID — TERM au groupe du job, KILL après 10 s.
job_stop() {
  local jid=$1 pid i
  pid=$(job_get "$jid" .pid)
  pid_alive "$pid" || return 0
  kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  for ((i = 0; i < 100; i++)); do pid_alive "$pid" || return 0; sleep 0.1; done
  kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
}
