# shellcheck shell=bash
# Espace de travail (dossier qui contient .devq/) et lecture du .env.

# Variables lues dans le .env : jamais exportées, donc jamais vues par l'agent.
DEVQ_SECRET_VARS=(GITLAB_TOKEN GITHUB_TOKEN JIRA_TOKEN)

# ws_find — renvoie le dossier de l'espace de travail : DEVQ_HOME, sinon le premier parent qui contient .devq/.
ws_find() {
  if [ -n "${DEVQ_HOME:-}" ]; then printf '%s\n' "$DEVQ_HOME"; return 0; fi
  local d=$PWD
  while :; do
    if [ -d "$d/.devq" ] || [ -d "$d/.ai52" ]; then printf '%s\n' "$d"; return 0; fi   # .ai52 : ancien nom
    [ "$d" != / ] || return 1
    d=$(dirname "$d")
  done
}

# ws_require — fixe WS (espace), DATA (WS/.devq), lit le .env ; sans espace : message et sortie 1.
ws_require() {
  [ -z "${DATA:-}" ] || return 0
  WS=$(ws_find) || die "$(t err.no_workspace)"
  ws_migrate "$WS"
  [ -d "$WS/.devq" ] || die "$(t err.no_workspace)"
  DATA=$WS/.devq
  env_load "$WS/.env"
  env_defaults
}

# ws_migrate WS — un espace créé quand l'outil s'appelait ai52 devient un espace devq, une fois pour
# toutes : .ai52/ → .devq/, ai52.d/ → devq.d/, clés AI52_* du .env → DEVQ_*, repères [ai52:…] des
# prompts personnalisés, chemins absolus des fichiers d'état et des worktrees git, ancien service retiré.
ws_migrate() {
  local ws=$1 pid f s old new svc
  [ -d "$ws/.ai52" ] && [ ! -e "$ws/.devq" ] || return 0
  # L'ancien démon tourne encore sur cet espace : déplacer ses fichiers sous lui casserait ses jobs.
  pid=$(cat "$ws/.ai52/run/daemon.pid" 2>/dev/null || true)
  if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then die "$(t err.migrate_daemon "$ws")"; fi
  mv "$ws/.ai52" "$ws/.devq"
  [ ! -d "$ws/ai52.d" ] || [ -e "$ws/devq.d" ] || mv "$ws/ai52.d" "$ws/devq.d"
  _migrate_text() { s=$(cat "$1"; printf x); s=${s%x}; s=${s//"$2"/"$3"}; printf '%s' "$s" > "$1"; }
  if [ -f "$ws/.env" ] && grep -q '^[[:space:]]*\(export \)\{0,1\}AI52_' "$ws/.env"; then
    s=$(cat "$ws/.env"; printf x); s=${s%x}
    printf '%s' "$s" | sed -E 's/^([[:space:]]*(export )?)AI52_/\1DEVQ_/' > "$ws/.env.tmp"
    cat "$ws/.env.tmp" > "$ws/.env"; rm -f "$ws/.env.tmp"     # cat > : garde les droits 600 du .env
  fi
  for f in "$ws"/devq.d/prompts/*.md; do
    [ -e "$f" ] || continue
    ! grep -qF '[ai52:' "$f" || _migrate_text "$f" '[ai52:' '[devq:'
  done
  old=$ws/.ai52 new=$ws/.devq
  while IFS= read -r -d '' f; do
    ! grep -qF "$old" "$f" || _migrate_text "$f" "$old" "$new"
  done < <(find "$new" \( -name '*.json' -o -name .git -o -name gitdir \) -type f -print0)
  # Ancien service utilisateur (ai52 daemon install) : il relancerait l'ancienne commande en boucle.
  svc=ai52-$(printf '%s' "$ws" | sha256 | cut -c1-8)
  for f in "$HOME/Library/LaunchAgents/io.ai52.$svc.plist" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$svc.service"; do
    [ -f "$f" ] || continue
    if [ -z "${DEVQ_SERVICE_DRY:-}" ]; then
      case $f in *.plist) launchctl unload -w "$f" 2>/dev/null || true ;; *) systemctl --user disable --now "$svc.service" 2>/dev/null || true ;; esac
    fi
    rm -f "$f"; info "$(t msg.migrated_service)"
  done
  info "$(t msg.migrated "$ws")"
}

# env_load FILE — une ligne NOM=valeur par variable. Pas de `source` : rien n'est exécuté.
# Une variable déjà définie dans l'environnement l'emporte sur le fichier.
env_load() {
  local file=$1 line key val
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    line=${line#"${line%%[![:space:]]*}"}
    line=${line#export }
    case $line in '#'*|'') continue ;; *=*) ;; *) continue ;; esac
    key=${line%%=*}
    case $key in ''|[0-9]*|*[!A-Za-z0-9_]*) continue ;; esac
    [ -z "${!key+x}" ] || continue
    val=${line#*=}
    # Valeur entre guillemets : prise telle quelle ; sinon, commentaire de fin de ligne retiré.
    if [[ $val == \"*\"* ]]; then val=${val#\"}; val=${val%\"*}
    elif [[ $val == \'*\'* ]]; then val=${val#\'}; val=${val%\'*}
    else
      val=${val%%[[:space:]]#*}
      val=${val%"${val##*[![:space:]]}"}
    fi
    # shellcheck disable=SC2088  # « ~/ » littéral à remplacer
    [[ $val != '~/'* ]] || val=$HOME/${val#'~/'}
    printf -v "$key" '%s' "$val"
  done < "$file"
}

env_defaults() {
  : "${DEVQ_LANG:=fr}"
  : "${DEVQ_MAX_PARALLEL:=3}"
  : "${DEVQ_WORKSPACE_DIR:=$WS}"
  : "${AGENT:=claude}"
  : "${AGENT_BIN:=}"
  : "${AGENT_MODEL:=}"
  : "${AGENT_MODE:=safe}"
  : "${AGENT_TIMEOUT_MIN:=60}"
  : "${AGENT_CALL_TIMEOUT_MIN:=20}"
  : "${AGENT_MAX_TURNS:=}"
  : "${AGENT_MAX_CALLS_PER_HOUR:=}"
  : "${AGENT_BREAKER:=2}"
  : "${AGENT_EXTRA_ARGS:=}"
  : "${AGENT_ARGS:=}"
  : "${AGENT_PROMPT_FORM:=-p}"
  : "${NOTIFY_DESKTOP:=1}"
  i18n_load
}

# env_agent_cmd — préfixe `env -u …` qui retire les jetons de l'environnement d'un process enfant
# (au cas où l'utilisateur les aurait exportés dans son shell).
env_scrub() {
  local v
  ENV_SCRUB=(env)
  for v in "${DEVQ_SECRET_VARS[@]}"; do ENV_SCRUB+=(-u "$v"); done
  # Délai par appel d'agent (minutes, décimales admises ; 0 ou vide = aucun).
  local s
  s=$(call_timeout_secs)
  [ "$s" = 0 ] || ENV_SCRUB=("$DEVQ_ROOT/bin/devq-timeout" "$s" "${ENV_SCRUB[@]}")
}

# call_timeout_secs — AGENT_CALL_TIMEOUT_MIN en secondes (0 = pas de délai).
call_timeout_secs() {
  local m=${AGENT_CALL_TIMEOUT_MIN:-}
  [[ $m =~ ^[0-9]+([.][0-9]+)?$ ]] || { printf 0; return 0; }
  awk -v m="$m" 'BEGIN { s = int(m * 60); if (m > 0 && s < 1) s = 1; print s }'

}

# Réglages qu'une session fige à sa création : ceux exportés dans le shell de l'utilisateur à ce
# moment-là l'emportent sur le .env (option > environnement > .env). Le démon, lui, démarre sans eux :
# sinon l'environnement du shell qui l'a lancé un jour s'appliquerait à toutes les sessions suivantes.
DEVQ_SESSION_VARS=(AGENT AGENT_BIN AGENT_MODEL AGENT_MODE AGENT_TIMEOUT_MIN AGENT_CALL_TIMEOUT_MIN AGENT_MAX_TURNS AGENT_EXTRA_ARGS AGENT_ARGS AGENT_PROMPT_FORM DEVQ_LANG
                   CONVERGE_TARGET CONVERGE_MAX_PASSES CONVERGE_AGENT CONVERGE_MODEL COMMIT_TRAILERS_FORBIDDEN)

# env_overrides_json — {"AGENT_MODEL": "…"} pour les variables exportées par l'environnement appelant.
env_overrides_json() {
  local k args=()
  for k in "${DEVQ_SESSION_VARS[@]}"; do
    if [[ $(declare -p "$k" 2>/dev/null) =~ ^declare\ -([A-Za-z-]*) ]] && [[ ${BASH_REMATCH[1]} == *x* ]]; then
      args+=(--arg "$k" "${!k}")
    fi
  done
  jq -n '$ARGS.named' ${args[@]+"${args[@]}"}
}

# env_apply_json JSON — pose les variables d'un objet {"NOM": "valeur"} (noms de la liste seulement).
env_apply_json() {
  local k v
  while IFS=$'\t' read -r k v; do
    case " ${DEVQ_SESSION_VARS[*]} " in *" $k "*) printf -v "$k" '%s' "$v" ;; esac
  done < <(jq -r 'to_entries[]? | [.key, .value] | @tsv' <<<"$1")
  i18n_load
}
