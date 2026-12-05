# shellcheck shell=bash
# Verrous par mkdir (atomique, portable macOS/Linux, sans flock). Un verrou dont le process est mort est repris.

# lock_acquire CLÉ [TIMEOUT_S=30]
lock_acquire() {
  local key=$1 timeout=${2:-30} dir pid waited=0
  dir=$DATA/locks/$key.lock
  mkdir -p "$DATA/locks"
  until mkdir "$dir" 2>/dev/null; do
    pid=$(cat "$dir/pid" 2>/dev/null || true)
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
      rm -rf "$dir"; continue
    fi
    if [ "$waited" -ge $((timeout * 20)) ]; then
      err "verrou occupé : $key (pid ${pid:-?})"; return 1
    fi
    sleep 0.05; waited=$((waited + 1))
  done
  printf '%s\n' "${BASHPID:-$$}" > "$dir/pid"
}

lock_release() { rm -rf "$DATA/locks/$1.lock"; }

# with_lock CLÉ commande args… — exécute la commande sous verrou, le relâche quoi qu'il arrive.
with_lock() {
  local key=$1 rc=0; shift
  lock_acquire "$key" || return 1
  "$@" || rc=$?
  lock_release "$key"
  return "$rc"
}
