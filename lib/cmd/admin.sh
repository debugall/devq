# shellcheck shell=bash
# Administrer : help, init, config, doctor, repo, daemon.

cmd_help() {
  local topic=${1:-}
  if [ -n "$topic" ] && [ -n "${T[help.$topic]+x}" ]; then t "help.$topic"; printf '\n'; return 0; fi
  t help.main "$DEVQ_VERSION"
  printf '\n'
}

# devq init [--yes] [--lang fr|en] [--agent claude|copilot|codex|gemini|generic]
cmd_init() {
  local yes=0 lang='' agent='' model='' a ws=$PWD
  while [ $# -gt 0 ]; do
    case $1 in
      -y|--yes) yes=1 ;;
      --lang) lang=${2?}; shift ;;
      --agent) agent=${2?}; shift ;;
      --model) model=${2?}; shift ;;
      -h|--help) cmd_help init; return 0 ;;
      *) die "$(t err.bad_option "$1")" ;;
    esac
    shift
  done
  is_tty || yes=1
  DATA=$ws/.devq; WS=$ws
  if [ -d "$DATA" ]; then info "$(t msg.init_exists "$ws")"; fi
  mkdir -p "$DATA"/{sessions,jobs,queue,locks,run,clones} "$ws/devq.d/prompts"
  [ -f "$DATA/VERSION" ] || printf '%s\n' "$DEVQ_FORMAT" > "$DATA/VERSION"
  [ -f "$ws/devq.d/repos.conf" ] || t tpl.repos_conf > "$ws/devq.d/repos.conf"

  if [ ! -f "$ws/.env" ]; then
    if [ "$yes" = 0 ]; then
      printf '\n%s%s%s\n' "$C_B" "$(t wiz.init_title)" "$C_OFF"; hr 60
      if [ -z "$lang" ]; then
        a=$(ui_menu "$(t wiz.lang)" 'Français' 'English') || return 1
        if [ "$a" = 1 ]; then lang=en; else lang=fr; fi
        DEVQ_LANG=$lang; i18n_load
      fi
      if [ -z "$agent" ]; then
        local -a opts=() ids=()
        for a in claude copilot codex gemini generic; do
          ids+=("$a")
          if [ "$a" = generic ]; then opts+=("generic  $C_DIM($(t wiz.agent_generic))$C_OFF")
          elif command -v "$a" >/dev/null 2>&1; then opts+=("$a  $C_OK$S_OK $(t wiz.detected)$C_OFF")
          else opts+=("$a  $C_DIM($(t wiz.not_found))$C_OFF"); fi
        done
        a=$(ui_menu "$(t wiz.agent_q)" "${opts[@]}") || return 1
        agent=${ids[a]}
      fi
      [ -n "$model" ] || model=$(ui_input "$(t wiz.model_q)") || return 1
    fi
    lang=${lang:-${DEVQ_LANG:-fr}}; agent=${agent:-claude}
    sed -e "s|^DEVQ_LANG=.*|DEVQ_LANG=$lang|" -e "s|^AGENT=.*|AGENT=$agent|" -e "s|^AGENT_MODEL=.*|AGENT_MODEL=$model|" \
      "$DEVQ_ROOT/share/env.example.$lang" > "$ws/.env"
    chmod 600 "$ws/.env"
    DEVQ_LANG=$lang; i18n_load
    ok "$(t msg.env_created "$ws/.env")"
  fi
  if [ ! -f "$ws/.gitignore" ] || ! grep -qxF '.devq/' "$ws/.gitignore"; then
    printf '.env\n.devq/\n' >> "$ws/.gitignore"
  fi
  ok "$(t msg.init_done "$ws")"
  say "$(t msg.init_next)"
}

# devq config [--example] | get CLÉ | set CLÉ VALEUR | edit | prompt [NOM] [--print|--reset]
cmd_config() {
  case ${1:-} in
    --example) cat "$DEVQ_ROOT/share/env.example.$(i18n_load; printf '%s' "$I18N_LANG")"; return 0 ;;
    -h|--help) cmd_help config; return 0 ;;
  esac
  ws_require
  case ${1:-} in
    get) local k=${2?}; printf '%s\n' "${!k-}" ;;
    set)
      local k=${2?} v=${3-} f=$WS/.env tmp
      [[ $k =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "$(t err.bad_key "$k")"
      tmp=$(mktemp "$f.XXXXXX")
      if grep -q "^$k=" "$f" 2>/dev/null; then
        awk -v k="$k" -v v="$v" 'index($0, k "=") == 1 { print k "=" v; next } { print }' "$f" > "$tmp"
      else
        { cat "$f" 2>/dev/null; printf '%s=%s\n' "$k" "$v"; } > "$tmp"
      fi
      chmod 600 "$tmp"; mv -f "$tmp" "$f"
      ok "$k" ;;
    edit) editor_run "$WS/.env" ;;
    prompt) shift; _config_prompt "$@" ;;
    '')
      local k
      for k in DEVQ_LANG AGENT AGENT_BIN AGENT_MODEL AGENT_MODE AGENT_TIMEOUT_MIN AGENT_CALL_TIMEOUT_MIN \
               AGENT_MAX_CALLS_PER_HOUR AGENT_BREAKER DEVQ_MAX_PARALLEL \
               GITLAB_URL GITLAB_TOKEN GITHUB_URL GITHUB_TOKEN JIRA_URL JIRA_EMAIL JIRA_TOKEN NOTIFY_DESKTOP NOTIFY_WEBHOOK_URL; do
        local v=${!k-}
        case $k in *TOKEN) [ -z "$v" ] || v='••••••' ;; esac
        printf '%s%s%s %s\n' "$C_DIM" "$(pad "$k" 25)" "$C_OFF" "${v:-$C_DIM—$C_OFF}"
      done ;;
    *) die "$(t err.bad_option "$1")" ;;
  esac
}

# devq config prompt                 liste les prompts : consignes livrées ou personnalisées (et où)
# devq config prompt NOM             copie les consignes livrées dans devq.d/prompts/ (si absentes) et les ouvre
# devq config prompt NOM --print     affiche le prompt assemblé (cadre + consignes), et d'où viennent les consignes
# devq config prompt NOM --reset     revient aux consignes livrées (la version personnalisée est gardée en .bak)
# NOM = review, code, fix, plan, tests, diag, explore… ou standing (consignes permanentes, dans tous les prompts).
# Seules les consignes se personnalisent : le cadre (repère, données encadrées, blocs relus par devq) est livré.
_config_prompt() {
  local name='' action=edit a f shipped dir=$WS/devq.d/prompts
  for a in "$@"; do
    case $a in
      --print) action=print ;;
      --reset) action=reset ;;
      --vars) action=vars ;;
      -*) die "$(t err.bad_option "$a")" ;;
      *) name=$a ;;
    esac
  done
  if [ -z "$name" ]; then
    for f in "$DEVQ_ROOT"/share/prompts/instructions/*."$I18N_LANG".md; do
      _prompt_status "$(basename "$f" ".$I18N_LANG.md")"
    done
    _prompt_status standing
    printf '\n%s%s%s\n' "$C_DIM" "$(t msg.prompt_hint)" "$C_OFF"
    return 0
  fi
  if [ "$name" = standing ]; then
    f=$WS/devq.d/standing.md
    case $action in
      print) if [ -f "$f" ]; then cat "$f"; else info "$(t msg.prompt_no_standing)"; fi ;;
      reset) [ ! -f "$f" ] || { mv -f "$f" "$f.bak"; ok "$(t msg.prompt_reset "standing" "${f#"$WS"/}.bak")"; } ;;
      edit)
        mkdir -p "$WS/devq.d"
        [ -f "$f" ] || t prompt.standing_seed > "$f"
        editor_run "$f"
        ok "$(t msg.prompt_saved "${f#"$WS"/}")" ;;
    esac
    return 0
  fi
  shipped=$(_prompt_shipped instructions/ "$name")
  [ -n "$shipped" ] || die "$(t err.prompt_unknown "$name" "$(cd "$DEVQ_ROOT/share/prompts/instructions" && ls -- *.fr.md | sed 's/\.fr\.md$//' | tr '\n' ' ')")"
  f=$(prompt_custom "$name")
  case $action in
    vars) _prompt_vars_show "$name" ;;
    print)
      printf '%s# %s%s\n' "$C_DIM" "$(t msg.prompt_from "${f:-$shipped}")" "$C_OFF" >&2
      printf '%s# %s%s\n' "$C_DIM" "$(t msg.prompt_vars_line "$(prompt_vars "$name" | sed -E 's/([a-z_-]+)/{{\1}}/g')")" "$C_OFF" >&2
      prompt_template "$name" ;;
    reset)
      if [ -z "$f" ]; then info "$(t msg.prompt_already_shipped "$name")"; return 0; fi
      mv -f "$f" "$f.bak"
      ok "$(t msg.prompt_reset "$name" "${f#"$WS"/}.bak")" ;;
    edit)
      if [ -z "$f" ]; then
        f=$dir/$name.$I18N_LANG.md
        mkdir -p "$dir"
        cp "$shipped" "$f"
        info "$(t msg.prompt_copied "${f#"$WS"/}")"
      fi
      _prompt_vars_show "$name"
      editor_run "$f"
      _prompt_check "$name" "$f"
      ok "$(t msg.prompt_saved "${f#"$WS"/}")" ;;
  esac
}

# _prompt_vars_show NOM — les variables du prompt, avec ce qu'elles contiennent.
_prompt_vars_show() {
  local v
  printf '%s%s%s\n' "$C_B" "$(t msg.prompt_vars "$1")" "$C_OFF"
  for v in $(prompt_vars "$1"); do printf '  %s %s%s%s\n' "$(pad "{{$v}}" 14)" "$C_DIM" "$(t "pvar.$v")" "$C_OFF"; done
}

_prompt_status() {
  local name=$1 f
  if [ "$name" = standing ]; then f=$WS/devq.d/standing.md; [ -f "$f" ] || f=''
  else f=$(prompt_custom "$name"); fi
  if [ -n "$f" ] && [ "$name" != standing ] && prompt_is_legacy "$f"; then
    printf '  %s%s%s %s %s%s%s\n' "$C_WARN" "$S_WARN" "$C_OFF" "$(pad "$name" 16)" "$C_WARN" "$(t msg.prompt_legacy "${f#"$WS"/}")" "$C_OFF"
  elif [ -n "$f" ]; then
    printf '  %s%s%s %s %s%s%s\n' "$C_OK" "$S_EDIT" "$C_OFF" "$(pad "$name" 16)" "$C_B" "$(t msg.prompt_custom "${f#"$WS"/}")" "$C_OFF"
  else
    local what=msg.prompt_shipped; [ "$name" != standing ] || what=msg.prompt_none
    printf '  %s%s %s %s%s\n' "$C_DIM" "$S_TODO" "$(pad "$name" 16)" "$(t "$what")" "$C_OFF"
  fi
}

# _prompt_check NOM FICHIER — après édition. Des consignes : seul un fichier vide est signalé (le cadre
# garantit le reste). Une ancienne copie complète : ce qu'elle a perdu du cadre, et le conseil de la convertir.
_prompt_check() {
  local name=$1 f=$2 frame v marker
  if ! prompt_is_legacy "$f"; then
    grep -q '[^[:space:]]' "$f" || warn "$(t warn.prompt_empty)"
    # Une variable que ce prompt ne reçoit pas resterait telle quelle dans le prompt (faute de frappe ?).
    while IFS= read -r v; do
      [[ " $(prompt_vars "$name") standing " == *" ${v//[\{\}]/} "* ]] || warn "$(t warn.prompt_unknown_var "$v" "$name")"
    done < <(grep -oE '\{\{[a-z_-]+\}\}' "$f" | sort -u)
    return 0
  fi
  warn "$(t warn.prompt_legacy "${f#"$WS"/}")"
  frame=$(_prompt_shipped '' "$name")
  marker=$(grep -m1 -oE '^\[devq:[a-z-]+\]' "$frame" || true)
  if [ -n "$marker" ] && ! grep -qF "$marker" "$f"; then warn "$(t warn.prompt_marker "$marker")"; fi
  while IFS= read -r v; do
    case $v in '{{standing}}'|'{{instructions}}') continue ;; esac
    grep -qF "$v" "$f" && continue
    if [ "$v" = '{{nonce}}' ]; then warn "$(t warn.prompt_nonce)"; else warn "$(t warn.prompt_var "$v")"; fi
  done < <(grep -oE '\{\{[a-z_]+\}\}' "$frame" | sort -u)
  if [ "$name" = review ] && ! grep -qE 'Note globale|Overall score' "$f"; then warn "$(t warn.prompt_score)"; fi
}

cmd_doctor() {
  local ws v bad=0 perm
  _doc() { # _doc ok|warn|fail texte
    case $1 in
      ok) printf '  %s%s%s %s\n' "$C_OK" "$S_OK" "$C_OFF" "$2" ;;
      warn) printf '  %s%s%s %s\n' "$C_WARN" "$S_WARN" "$C_OFF" "$2" ;;
      skip) printf '  %s%s %s%s\n' "$C_DIM" "$S_TODO" "$2" "$C_OFF" ;;
      *) printf '  %s%s %s%s\n' "$C_ERR" "$S_ERR" "$2" "$C_OFF"; bad=1 ;;
    esac
  }
  printf '%sdevq doctor%s  %s%s%s\n' "$C_B" "$C_OFF" "$C_DIM" "$DEVQ_VERSION" "$C_OFF"
  _doc ok "bash $BASH_VERSION"
  for v in git curl jq; do
    if command -v "$v" >/dev/null 2>&1; then _doc ok "$v $("$v" --version 2>&1 | head -n1 | grep -oE '[0-9]+(\.[0-9]+)+' | head -n1)"
    else _doc fail "$(t doc.missing "$v")"; fi
  done
  if command -v fzf >/dev/null 2>&1; then _doc ok fzf; else _doc skip "$(t doc.no_fzf)"; fi

  if ! ws=$(ws_find) || [ ! -d "$ws/.devq" ]; then
    _doc fail "$(t err.no_workspace)"
    return 1
  fi
  ws_require
  _doc ok "$(t doc.workspace "$WS")"
  if [ -f "$WS/.env" ]; then
    perm=$(stat -c '%a' "$WS/.env" 2>/dev/null || stat -f '%Lp' "$WS/.env" 2>/dev/null || echo '?')
    if [ "$perm" = 600 ]; then _doc ok "$(t doc.env_ok)"; else _doc warn "$(t doc.env_perm "$perm")"; fi
  else
    _doc warn "$(t doc.no_env)"
  fi
  # Anciennes personnalisations de prompt (copies complètes) : elles ne suivent plus le cadre de devq.
  local pf
  for pf in "$WS"/devq.d/prompts/*.md; do
    [ -f "$pf" ] && prompt_is_legacy "$pf" || continue
    _doc warn "$(t warn.prompt_legacy "${pf#"$WS"/}")"
  done
  if v=$(agent_version "$AGENT"); then _doc ok "$(t doc.agent "$AGENT" "$v")${AGENT_MODEL:+ · $AGENT_MODEL}"
  else _doc fail "$(t doc.no_agent "$AGENT" "$(agent_bin "$AGENT")")"; fi
  _doc_forge GitLab "${GITLAB_URL:-}" "${GITLAB_TOKEN:-}" '/api/v4/user' 'PRIVATE-TOKEN'
  _doc_forge GitHub "${GITHUB_URL:-https://api.github.com}" "${GITHUB_TOKEN:-}" '/user' 'Authorization'
  if [ -n "${JIRA_URL:-}" ] && [ -n "${JIRA_TOKEN:-}" ]; then
    local code
    code=$(http_code "$(DEVQ_HTTP_TIMEOUT=8 jira_api GET /myself)")
    if [ "$code" = 200 ]; then _doc ok "Jira ${JIRA_URL#*://}"; else _doc fail "Jira ${JIRA_URL#*://} (HTTP ${code:-?})"; fi
  else
    _doc skip "$(t doc.not_configured Jira)"
  fi
  if v=$(daemon_pid); then _doc ok "$(t doc.daemon_up "$v" "$( { jobs_running; queue_list; } | grep -c . || true)")"
  else _doc skip "$(t doc.daemon_down)"; fi
  [ "$bad" = 0 ]
}

# _doc_forge NOM URL JETON CHEMIN EN-TÊTE — jeton contrôlé sans jamais l'afficher.
_doc_forge() {
  local name=$1 url=$2 tok=$3 path=$4 hdr=$5 api code
  if [ -z "$tok" ]; then _doc skip "$(t doc.no_token "$name")"; return 0; fi
  if [ "$name" = GitLab ]; then api=${url%/}$path; [ -n "$url" ] || { _doc skip "$(t doc.not_configured GitLab)"; return 0; }
  elif [ "$url" = https://api.github.com ]; then api=$url$path
  else api=${url%/}/api/v3$path; fi
  if [ "$hdr" = Authorization ]; then hdr="Authorization: Bearer $tok"; else hdr="$hdr: $tok"; fi
  code=$(http_code "$(DEVQ_HTTP_TIMEOUT=8 http_call GET "$api" '' "$hdr")")
  if [ "$code" = 200 ]; then _doc ok "$name ${url#*://} · $(t doc.token_ok)"; else _doc fail "$name ${url#*://} · HTTP ${code:-?}"; fi
}

cmd_repo() {
  local sub=${1:-ls}; [ $# -eq 0 ] || shift
  case $sub in
    ls)
      local n=0 name url forge def group
      if [ "${1:-}" = --names ]; then repos_list | cut -f1; return 0; fi
      while IFS=$'\037' read -r name url forge def group _; do
        n=$((n + 1))
        printf '%s  %s%s  %s%s%s\n' "$(pad "$name" 26)" "$C_DIM" "$(pad "${forge:-?}" 7)" "$url${def:+ ($def)}" "${group:+ [$group]}" "$C_OFF"
      done < <(repos_list | tr '\t' '\037')
      [ "$n" -gt 0 ] || info "$(t msg.no_repos)" ;;
    add)
      local url=${1:-} name='' def='' group='' forge='' project=''
      [ -n "$url" ] || die "$(t err.need_url)"
      shift
      while [ $# -gt 0 ]; do
        case $1 in
          --name) name=${2?}; shift ;; --default) def=${2?}; shift ;; --group) group=${2?}; shift ;;
          --forge) forge=${2?}; shift ;; --project) project=${2?}; shift ;;
          *) die "$(t err.bad_option "$1")" ;;
        esac
        shift
      done
      [ -n "$name" ] || { name=${url%.git}; name=${name##*[/:]}; }
      repo_add "$name" "$url" "$def" "$group" "$forge" "$project"
      ok "$(t msg.repo_added "$name")" ;;
    rm)
      local name=${1:?} f
      repo_exists "$name" || die "$(t err.unknown_repo "$name")"
      f=$(repos_file)
      awk -v n="[$name]" '/^[[:space:]]*\[/ { skip = ($0 == n) } !skip' "$f" > "$f.tmp" && mv -f "$f.tmp" "$f"
      ok "$(t msg.repo_removed "$name")" ;;
    import)
      local kind='' src='' n=0 name url def full sel idx
      local -a lines=() items=()
      case ${1:-} in
        --gitlab-group) kind=gitlab; src=${2:?} ;;
        --github-org) kind=github; src=${2:?} ;;
        *) die "$(t err.import_usage)" ;;
      esac
      forge_select "$kind" ''
      forge_ready || exit 2
      mapfile -t lines < <(forge_list_repos "$src") || die "$(t err.import_failed "$src")"
      [ "${#lines[@]}" -gt 0 ] || die "$(t err.import_empty "$src")"
      if is_tty && [ "${3:-}" != --all ]; then
        for idx in "${!lines[@]}"; do items+=("+${lines[idx]%%$'\t'*}"); done
        sel=$(ui_checklist "$(t wiz.import_pick "$src")" "${items[@]}") || return 1
      else
        sel=${!lines[*]}
      fi
      for idx in $sel; do
        IFS=$'\037' read -r name url def full <<<"${lines[idx]//$'\t'/$'\037'}"
        repo_exists "$name" && continue
        ( repo_add "$name" "$url" "$def" "$src" "$kind" "$full" ) && n=$((n + 1))
      done
      ok "$(t msg.imported "$n" "$src")" ;;
    *) die "$(t err.bad_option "$sub")" ;;
  esac
}

cmd_daemon() {
  case ${1:-status} in
    start) daemon_ensure && ok "$(t doc.daemon_up "$(daemon_pid)" 0)" ;;
    stop) daemon_stop; ok "$(t msg.daemon_stopped)"; _daemon_stop_warn ;;
    restart) daemon_stop; daemon_ensure && ok "$(t doc.daemon_up "$(daemon_pid)" 0)" ;;
    run) daemon_run ;;
    logs) tail -n 50 "${@:2}" "$DATA/run/daemon.log" ;;
    install) daemon_service_install ;;
    uninstall) daemon_service_uninstall ;;
    status)
      if daemon_alive; then ok "$(t doc.daemon_up "$(daemon_pid)" "$( { jobs_running; queue_list; } | grep -c . || true)")"
      else info "$(t doc.daemon_down)"; return 1; fi ;;
    *) die "$(t err.bad_option "$1")" ;;
  esac
}

# Après l'arrêt : ce qui tourne encore (les jobs ont leur propre process) et ce qui attend.
_daemon_stop_warn() {
  local nr nq ids
  ids=$(for j in $(jobs_running); do pid_alive "$(job_get "$j" .pid)" && job_get "$j" .session; done | sort -u | tr '\n' ' ')
  nr=$(wc -w <<<"$ids" | tr -d ' ')
  nq=$(queue_list | grep -c . || true)
  [ "$nr" = 0 ] || warn "$(t warn.daemon_running_jobs "$nr" "${ids% }")"
  [ "$nq" = 0 ] || warn "$(t warn.daemon_queued "$nq")"
}

# Service utilisateur : launchd (macOS) ou systemd --user (Linux). Le démon redémarre avec la session.
_svc_name() { printf 'devq-%s' "$(printf '%s' "$WS" | sha256 | cut -c1-8)"; }

daemon_service_install() {
  local name f
  name=$(_svc_name)
  if [ "$(uname)" = Darwin ]; then
    f=$HOME/Library/LaunchAgents/io.devq.$name.plist
    mkdir -p "$(dirname "$f")"
    cat > "$f" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>io.devq.$name</string>
  <key>ProgramArguments</key><array><string>$DEVQ_BIN</string><string>daemon</string><string>run</string></array>
  <key>EnvironmentVariables</key><dict><key>DEVQ_HOME</key><string>$WS</string><key>PATH</key><string>$PATH</string></dict>
  <key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$DATA/run/daemon.log</string><key>StandardErrorPath</key><string>$DATA/run/daemon.log</string>
</dict></plist>
EOF
    [ -n "${DEVQ_SERVICE_DRY:-}" ] || { daemon_stop >/dev/null 2>&1 || true; launchctl load -w "$f"; }
  else
    f=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$name.service
    mkdir -p "$(dirname "$f")"
    cat > "$f" <<EOF
[Unit]
Description=devq daemon ($WS)

[Service]
Environment=DEVQ_HOME=$WS
Environment=PATH=$PATH
ExecStart=$DEVQ_BIN daemon run
Restart=on-failure

[Install]
WantedBy=default.target
EOF
    [ -n "${DEVQ_SERVICE_DRY:-}" ] || { daemon_stop >/dev/null 2>&1 || true; systemctl --user daemon-reload && systemctl --user enable --now "$name.service"; }
  fi
  ok "$(t msg.service_installed "$f")"
}

daemon_service_uninstall() {
  local name f
  name=$(_svc_name)
  if [ "$(uname)" = Darwin ]; then
    f=$HOME/Library/LaunchAgents/io.devq.$name.plist
    [ -n "${DEVQ_SERVICE_DRY:-}" ] || launchctl unload -w "$f" 2>/dev/null || true
  else
    f=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$name.service
    [ -n "${DEVQ_SERVICE_DRY:-}" ] || systemctl --user disable --now "$name.service" 2>/dev/null || true
  fi
  rm -f "$f"
  ok "$(t msg.service_removed)"
}

# Copie installée et ses sources : install.sh note le dossier source et le dossier du lien dans .source.
update_source() { sed -n 1p "$DEVQ_ROOT/.source" 2>/dev/null || true; }

# update_stale — vrai si les sources ont changé depuis l'installation (rien à faire hors copie installée).
update_stale() {
  local src
  src=$(update_source) && [ -n "$src" ] && [ -d "$src/lib" ] || return 1
  [ -n "$(find "$src/bin" "$src/lib" "$src/share" -type f -newer "$DEVQ_ROOT/.source" -print -quit 2>/dev/null)" ]
}

# devq update [--pull] [--check] [--force] — réinstalle depuis les sources, puis relance le démon de l'espace.
cmd_update() {
  local pull=0 check=0 force=0 src bindir n
  while [ $# -gt 0 ]; do
    case $1 in
      --pull) pull=1 ;;
      --check) check=1 ;;
      --force) force=1 ;;
      *) die "$(t err.bad_option "$1")" ;;
    esac
    shift
  done
  src=$(update_source)
  if [ -z "$src" ]; then info "$(t msg.update_from_source "$DEVQ_ROOT")"; return 0; fi
  [ -x "$src/install.sh" ] || die "$(t err.update_no_source "$src")"
  bindir=$(sed -n 2p "$DEVQ_ROOT/.source")
  if [ "$pull" = 1 ]; then git -C "$src" pull --ff-only -q || die "$(t err.update_pull "$src")"; fi
  if ! update_stale; then ok "$(t msg.update_none "$DEVQ_VERSION")"; return 0; fi
  if [ "$check" = 1 ]; then info "$(t msg.update_ready "$src")"; return 3; fi
  # Une passe en cours lit ses scripts au fil de l'eau : on ne remplace pas les fichiers sous ses pieds.
  if WS=$(ws_find 2>/dev/null) && [ -d "$WS/.devq" ]; then
    DATA=$WS/.devq
    n=$(jobs_running | grep -c . || true)
    if [ "$n" -gt 0 ] && [ "$force" = 0 ]; then die "$(t err.update_busy "$n")"; fi
  else
    DATA=''
  fi
  local was=0
  if [ -n "$DATA" ] && daemon_alive; then was=1; daemon_stop; fi
  "$src/install.sh" --prefix "$DEVQ_ROOT" ${bindir:+--bin-dir "$bindir"} >/dev/null || die "$(t err.update_failed)"
  ok "$(t msg.update_done "$("$DEVQ_BIN" --version)")"
  if [ "$was" = 1 ]; then "$DEVQ_BIN" daemon start >/dev/null && ok "$(t msg.update_daemon)"; fi
  return 0
}
