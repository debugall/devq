# shellcheck shell=bash
# Tableau de bord plein écran, construit à partir des fichiers d'état (aucun appel réseau).
# `devq` sans argument = l'accueil (avec les raccourcis de création) ; `devq watch` = la supervision.
#
# Deux rythmes : l'état est relu une fois par seconde (trois appels jq en tout), l'animation
# (sablier des sessions en cours) tourne à ~8 images/s en réaffichant les lignes déjà construites.
# La sélection suit une session (son identifiant), pas une position : elle ne saute pas quand
# une session change de section.

cmd_dashboard() { WATCH_HOME=1 cmd_watch "$@"; }

cmd_watch() {
  WATCH_FILTER=''
  if [ "${1:-}" = -q ]; then WATCH_FILTER=${2?}; shift 2; fi
  if [ -n "${1:-}" ]; then cmd_logs "$1" -f; return; fi
  _watch_init
  if ! is_tty; then
    _watch_render "$(term_cols)"
    local l; for l in "${WATCH_LINES[@]}"; do printf '%s\n' "${l//$'\001'/${WATCH_SPIN[0]}}"; done
    return 0
  fi
  local frame=0 last=-1 now dirty=1
  WATCH_INT=0 WATCH_SEL='' WATCH_TOP=0
  trap 'WATCH_INT=1' INT
  _watch_enter
  while :; do
    printf -v now '%(%s)T' -1
    if [ "$dirty" = 1 ] || [ "$now" != "$last" ]; then
      WATCH_ROWS=$(term_rows)
      _watch_render "$(term_cols)"
      last=$now dirty=0
    fi
    _watch_paint "$frame"
    frame=$(((frame + 1) % ${#WATCH_SPIN[@]}))
    KEY=
    _watch_key 0.12
    [ "$WATCH_INT" = 0 ] || break
    [ -n "$KEY" ] || continue
    dirty=1
    local cur=${WATCH_SEL:-}
    case $KEY in
      up) _watch_move -1 ;;
      down) _watch_move 1 ;;
      home) WATCH_SEL=${WATCH_IDS[0]:-} ;;
      end) [ "${#WATCH_IDS[@]}" = 0 ] || WATCH_SEL=${WATCH_IDS[-1]} ;;
      enter) _watch_sub cmd_show "$cur" ;;
      esc) if [ -n "${WATCH_FILTER:-}" ]; then WATCH_FILTER=''; else break; fi ;;
      char)
        case $KEYCH in
          q|Q) break ;;
          k) _watch_move -1 ;;
          j) _watch_move 1 ;;
          l) _watch_sub cmd_logs "$cur" -f ;;
          s) _watch_sub cmd_stop "$cur" ;;
          r) _watch_sub cmd_run "$cur" ;;
          e) _watch_sub cmd_explore_wizard ;;
          c) _watch_sub cmd_code_wizard ;;
          L) _watch_sub cmd_local_wizard ;;
          d) _watch_sub cmd_day ;;
          a) _watch_sub _watch_act "$cur" ;;
          f) _watch_sub cmd_follow "$cur" ;;
          n) _watch_sub cmd_q ;;
          R) _watch_sub _watch_repos ;;
          v) _watch_sub cmd_diff "$cur" ;;
          o) _watch_sub _watch_open "$cur" ;;
          x) _watch_sub cmd_rm "$cur" ;;
          t) _watch_sub _watch_todo ;;
          P) _watch_sub _watch_recur ;;
          D) _watch_sub cmd_doctor ;;
          '?') _watch_sub cmd_help ;;
          /) _watch_search ;;
        esac ;;
    esac
  done
  _watch_leave
  trap - INT
}

_watch_init() {
  term_caps
  if [ -n "${S_ASCII:-}" ]; then WATCH_SPIN=('|' '/' '-' $'\\'); else WATCH_SPIN=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏); fi
  # Prénom pour l'accueil : l'auteur git, sinon le compte.
  local who=${GIT_AUTHOR_NAME:-}
  [ -n "$who" ] || who=$(git config --get user.name 2>/dev/null || true)
  [ -n "$who" ] || who=${USER:-}
  WATCH_WHO=${who%% *}
  WATCH_STALE=0
  if update_stale; then WATCH_STALE=1; fi
}

# _tv VAR CLÉ ARGS… — comme `t`, sans sous-shell (le rendu tourne en boucle).
_tv() {
  local _v=$1 _k=$2; shift 2
  # shellcheck disable=SC2059  # le format vient des fichiers de traduction
  printf -v "$_v" -- "${T[$_k]-$_k}" "$@"
}

# _tvn VAR CLÉ N — CLÉ_1 si N = 1, sinon CLÉ_n (avec N).
_tvn() { if [ "$3" = 1 ]; then _tv "$1" "${2}_1" 1; else _tv "$1" "${2}_n" "$3"; fi; }

# Écran alterné, curseur caché, pas de retour à la ligne automatique (une ligne trop longue est coupée).
# Le titre de l'onglet est empilé puis restitué ; la progression d'onglet est effacée en sortant.
_watch_enter() {
  printf '\e[22;0t\e[?1049h\e[?25l\e[?7l\e[2J' > "$UI_TTY"
  WATCH_SHOWN=() WATCH_TAB_SHOWN=''              # écran neuf : la prochaine image est complète
}
_watch_leave() {
  [ "${TERM_PROGRESS:-0}" = 0 ] || printf '\e]9;4;0\a' > "$UI_TTY"
  printf '\e[?7h\e[?25h\e[?1049l\e[23;0t' > "$UI_TTY"
}

# _watch_tab RUN YOU — titre d'onglet vivant, et progression d'onglet (Ghostty, WezTerm).
_watch_tab() {
  local run=$1 you=$2 title=devq
  if [ "$you" -gt 0 ]; then title+=" · $S_YOU $you"; fi
  if [ "$run" -gt 0 ]; then title+=" · $S_RUN $run"; fi
  [ "$you$run" != 00 ] || title+=" · $S_OK"
  WATCH_TAB=$'\e]2;'"$title"$'\a'
  if [ "${TERM_PROGRESS:-0}" = 1 ]; then
    if [ "$you" -gt 0 ]; then WATCH_TAB+=$'\e]9;4;4;100\a'
    elif [ "$run" -gt 0 ]; then WATCH_TAB+=$'\e]9;4;3\a'
    else WATCH_TAB+=$'\e]9;4;0\a'; fi
  fi
}

# _watch_key DÉLAI — une touche, ou rien au bout du délai (prochaine image).
_watch_key() {
  local k='' rest=''
  IFS= read -rsn1 -t "$1" k < "$UI_TTY" || return 0
  if [ "$k" = $'\e' ]; then IFS= read -rsn3 -t 0.05 rest < "$UI_TTY" || true; k+=$rest; fi
  case $k in
    $'\e[A'|$'\eOA') KEY=up ;; $'\e[B'|$'\eOB') KEY=down ;;
    $'\e[H'|$'\eOH'|$'\e[1~') KEY=home ;; $'\e[F'|$'\eOF'|$'\e[4~') KEY=end ;;
    '') KEY=enter ;; $'\e') KEY=esc ;; $'\e'*) KEY=other ;;
    *) KEY=char; KEYCH=$k ;;
  esac
}

_watch_move() {
  local i n=${#WATCH_IDS[@]}
  [ "$n" -gt 0 ] || return 0
  for ((i = 0; i < n; i++)); do [ "${WATCH_IDS[i]}" != "$WATCH_SEL" ] || break; done
  [ "$i" -lt "$n" ] || i=0
  i=$((i + $1))
  [ "$i" -ge 0 ] || i=0
  [ "$i" -lt "$n" ] || i=$((n - 1))
  WATCH_SEL=${WATCH_IDS[i]}
}

# _watch_search — saisie du filtre sur la dernière ligne (identifiant, titre, demande, projet) ;
# vide = plus de filtre. Échap au tableau de bord l'efface aussi.
_watch_search() {
  local q=''
  printf '\e[%s;1H\e[K%s%s/%s %s ' "$WATCH_ROWS" "$C_RUN" "$C_B" "$C_OFF" "$(t ui.search_prompt)" > "$UI_TTY"
  printf '\e[?25h' > "$UI_TTY"
  IFS= read -r -e -i "${WATCH_FILTER:-}" q < "$UI_TTY" || q=''
  printf '\e[?25l' > "$UI_TTY"
  q=${q#"${q%%[![:space:]]*}"}; q=${q%"${q##*[![:space:]]}"}
  WATCH_FILTER=$q WATCH_SEL='' WATCH_SHOWN=()
}

# Sous-vue hors de l'écran alterné ; une touche y ramène.
_watch_sub() {
  [ -n "${2-x}" ] || return 0
  _watch_leave
  ( trap - INT; "$@" ) || true
  WATCH_INT=0
  printf '\n%s%s%s' "$C_DIM" "$(t ui.press_key)" "$C_OFF" > "$UI_TTY"
  IFS= read -rsn1 _ < "$UI_TTY" || true
  printf '\n\n' > "$UI_TTY"                    # la prochaine sortie ne colle pas à ce message
  _watch_enter
}

# _watch_paint IMAGE — affiche les lignes construites, dans la hauteur du terminal, avec le sablier animé.
_watch_paint() {
  local spin=${WATCH_SPIN[$1]} rows n hn fn body top i buf=$'\e[H' l
  rows=$WATCH_ROWS
  n=${#WATCH_LINES[@]} hn=$WATCH_HEAD_N fn=$WATCH_FOOT_N
  body=$((rows - hn - fn))
  top=0
  if [ "$((n - hn - fn))" -gt "$body" ] && [ "$body" -gt 2 ]; then
    # Fenêtre défilante qui garde la session choisie visible.
    top=$WATCH_TOP
    [ "$WATCH_SEL_LINE" -ge "$((top + hn))" ] || top=$((WATCH_SEL_LINE - hn - 1))
    [ "$WATCH_SEL_LINE" -lt "$((top + hn + body))" ] || top=$((WATCH_SEL_LINE - hn - body + 2))
    [ "$top" -ge 0 ] || top=0
    [ "$top" -le "$((n - hn - fn - body))" ] || top=$((n - hn - fn - body))
    WATCH_TOP=$top
  else
    body=$((n - hn - fn))
  fi
  # Les lignes d'écran de cette image, sablier compris.
  local -a scr=()
  for ((i = 0; i < hn; i++)); do scr+=("${WATCH_LINES[i]}"); done
  for ((i = hn + top; i < hn + top + body; i++)); do scr+=("${WATCH_LINES[i]}"); done
  # Le pied reste collé en bas de l'écran.
  for ((i = hn + body; i < rows - fn; i++)); do scr+=(''); done
  for ((i = n - fn; i < n; i++)); do scr+=("${WATCH_LINES[i]}"); done
  # On ne réécrit que les lignes qui ont changé depuis l'image précédente (le plus souvent : le
  # sablier et l'horloge) : réécrire tout l'écran 8 fois par seconde le fait scintiller.
  local -a old=(${WATCH_SHOWN[@]+"${WATCH_SHOWN[@]}"})
  [ "${#old[@]}" = "${#scr[@]}" ] || { old=(); buf+=$'\e[J'; }
  for ((i = 0; i < ${#scr[@]}; i++)); do
    l=${scr[i]//$'\001'/$spin}
    scr[i]=$l
    [ "${old[i]-$'\002'}" != "$l" ] || continue
    buf+=$'\e['"$((i + 1))"$';1H'"$l"$'\e[K'
  done
  WATCH_SHOWN=(${scr[@]+"${scr[@]}"})
  # Titre et progression d'onglet : seulement quand ils changent (les renvoyer relance leur animation).
  if [ "${WATCH_TAB:-}" != "${WATCH_TAB_SHOWN:-}" ]; then buf=${WATCH_TAB:-}$buf; WATCH_TAB_SHOWN=${WATCH_TAB:-}; fi
  [ "$buf" != $'\e[H' ] || return 0
  # Sortie synchronisée (mode 2026) : l'écran change d'un bloc.
  printf '\e[?2026h%s\e[?2026l' "$buf" > "$UI_TTY"

}

# _watch_render LARGEUR — remplit WATCH_LINES, WATCH_IDS, WATCH_HEAD_N, WATCH_FOOT_N, WATCH_SEL_LINE.
# Le caractère \001 marque l'emplacement du sablier animé.
_watch_render() {
  local cols=$1 states defs rows now
  WATCH_LINES=() WATCH_IDS=() WATCH_SEL_LINE=0
  printf -v now '%(%s)T' -1
  states=$(sessions_all)
  defs='{}'
  if [ -e "$DATA/sessions" ] && compgen -G "$DATA/sessions/*/session.json" >/dev/null; then
    defs=$(jq -n '[inputs | {key: (input_filename | split("/") | .[-2]),
                     value: {title: ((.label // "") as $l | if $l != "" then $l else ((.prompt // "") | gsub("\\s+"; " ")) end),
                             np: (.projects | length), p0: (.projects[0].name // ""),
                             q: ([.label, .prompt, (.projects[]? | .name, .path)] | map(select(. != null)) | join(" ") | ascii_downcase)}}] | from_entries' \
             "$DATA"/sessions/*/session.json)
  fi
  # Une ligne par session : section, identifiant, statut, titre, projets, étapes, étape en cours, erreur, début, fin.
  rows=$(jq -r --argjson d "$defs" --argjson now "$now" --arg f "${WATCH_FILTER:-}" '
    def ep: if . == null or . == "" then 0 else (fromdateiso8601? // 0) end;
    .[] | select(.hidden | not)
    | (if .attention then "you"
       elif .status == "running" or .status == "queued" then "run"
       elif .status == "created" then "ready"
       elif .status == "scheduled" then "sched"
       elif (.status | IN("answered","done","validated","stopped","error")) then
         (if ((.ended // .created) | ep) > ($now - 86400) then "done" else "old" end)
       else empty end) as $sec
    | ((if (.steps // []) | length > 0 then .steps else ([.projects[]?][0].steps // []) end) | map(.id + ":" + .status) | join(",")) as $steps
    | ([(.steps // [])[], ((.projects // {})[] | (.steps // [])[]) | select(.status == "running")][0].id // "") as $step
    | [$sec, .id, .status, ($d[.id].title // ""), ($d[.id].np // 0 | tostring), ($d[.id].p0 // ""),
       $steps, $step, ((.error // "") | tostring | gsub("\\s+"; " ")), (.started | ep | tostring), (.ended | ep | tostring),
       (.scheduled // "" | tostring), (.rate_wait // 0 | tostring), (if .breaker.open then "1" else "" end),
       (if [(.projects // {})[] | .mr.url // empty | select(. != "")] | length > 0 then "1" else "" end),
       (if $f == "" or ((.id | ascii_downcase) + " " + ($d[.id].q // "") | contains($f | ascii_downcase)) then "1" else "0" end)]
    | @tsv | gsub("\t"; "\u001f")' <<<"$states")
  local -a R_SEC=() R_ID=() R_ST=() R_TI=() R_NP=() R_P0=() R_STEPS=() R_STEP=() R_ERR=() R_BEG=() R_END=() R_SCH=() R_RW=() R_BRK=() R_MR=() R_HIT=()
  local sec id st ti np p0 steps step err beg end sch rw brk mr hit
  if [ -n "$rows" ]; then
    while IFS=$'\037' read -r sec id st ti np p0 steps step err beg end sch rw brk mr hit; do
      R_SEC+=("$sec") R_ID+=("$id") R_ST+=("$st") R_TI+=("$ti") R_NP+=("$np") R_P0+=("$p0")
      R_STEPS+=("$steps") R_STEP+=("$step") R_ERR+=("$err") R_BEG+=("$beg") R_END+=("$end") R_SCH+=("$sch") R_RW+=("$rw") R_BRK+=("$brk") R_MR+=("$mr") R_HIT+=("$hit")
    done <<<"$rows"
  fi
  local n=${#R_ID[@]} i nyou=0 nrun=0 nq=0 nready=0 nsched=0 ndone=0 nerr=0 nold=0
  for ((i = 0; i < n; i++)); do
    case ${R_SEC[i]} in
      you) nyou=$((nyou + 1)) ;;
      run) if [ "${R_ST[i]}" = queued ]; then nq=$((nq + 1)); else nrun=$((nrun + 1)); fi ;;
      ready) nready=$((nready + 1)) ;;
      sched) nsched=$((nsched + 1)) ;;
      done) if [ "${R_ST[i]}" = error ]; then nerr=$((nerr + 1)); else ndone=$((ndone + 1)); fi ;;
      old) nold=$((nold + 1)) ;;
    esac
  done
  # Du travail en file mais personne pour le prendre : on relance le démon, sans rien demander.
  local alive=1
  daemon_alive || alive=0
  if [ "$alive" = 0 ] && [ $((nrun + nq)) -gt 0 ]; then daemon_ensure >/dev/null 2>&1 && alive=1; fi

  _watch_tab $((nrun + nq)) "$nyou"
  _watch_header "$cols" "$alive" "$nrun" "$nq"
  _watch_mood "$nyou" "$nrun" "$nq" "$ndone" "$nerr" "$nsched" "$nready"
  _watch_week "$states" "$now"
  if [ "${WATCH_STALE:-0}" = 1 ]; then
    local up; _tv up ui.update_ready
    WATCH_LINES+=("   $C_WARN⬆ $up$C_OFF $C_RUN${C_B}devq update$C_OFF")
  fi
  WATCH_HEAD_N=${#WATCH_LINES[@]}

  # La sélection : la session choisie si elle est encore là, sinon la première.
  local keep=0
  for ((i = 0; i < n; i++)); do [ "${R_ID[i]}" != "${WATCH_SEL:-}" ] || [ "${R_HIT[i]}" != 1 ] || keep=1; done
  if [ "$keep" = 0 ]; then
    WATCH_SEL=''
    local want
    for want in you run ready sched "done" old; do
      for ((i = 0; i < n; i++)); do [ "${R_SEC[i]}" != "$want" ] || [ "${R_HIT[i]}" != 1 ] || { WATCH_SEL=${R_ID[i]}; break 2; }; done
    done
  fi

  if [ -n "${WATCH_FILTER:-}" ]; then
    local nhit=0 sl
    for ((i = 0; i < n; i++)); do [ "${R_HIT[i]}" != 1 ] || [ -z "${R_SEC[i]}" ] || nhit=$((nhit + 1)); done
    if [ "$nhit" -gt 0 ]; then _tv sl ui.search_on "$WATCH_FILTER" "$nhit"; else _tv sl ui.search_none "$WATCH_FILTER"; fi
    WATCH_LINES+=("" "   $C_RUN$C_B/$C_OFF $sl")
  fi
  # Étroit : la frise cède sa place au titre.
  WATCH_FRISE=1; [ "$cols" -ge 120 ] || WATCH_FRISE=0
  local wt=$((cols - 125 + 60 * (1 - WATCH_FRISE))); [ "$wt" -ge 16 ] || wt=16; [ "$wt" -le 50 ] || wt=50
  _watch_section you "$S_YOU" "$C_WARN" ui.sec_you "$nyou" "$cols" "$wt" "$now" 0
  _watch_section run "$C_RUN"$'\001'"$C_OFF" "$C_RUN" ui.sec_running $((nrun + nq)) "$cols" "$wt" "$now" 0
  _watch_section ready "$S_TODO" "$C_B" ui.sec_ready "$nready" "$cols" "$wt" "$now" 0
  _watch_section sched "⏱" "$C_B" ui.sec_scheduled "$nsched" "$cols" "$wt" "$now" 0
  # Terminées : celles des dernières 24 h d'abord, puis les plus anciennes ; six affichées, les autres
  # apparaissent quand la sélection descend jusqu'à elles.
  _watch_section "done" "$S_OK" "$C_OK" ui.sec_done $((ndone + nerr + nold)) "$cols" "$wt" "$now" 6
  [ "$n" -gt 0 ] || [ -n "${WATCH_FILTER:-}" ] || _watch_welcome
  WATCH_LINES+=("")

  local f0=${#WATCH_LINES[@]}
  _watch_footer "$cols"
  WATCH_FOOT_N=$((${#WATCH_LINES[@]} - f0 + 1))
}

_watch_header() {
  local cols=$1 alive=$2 hour greet left right clock dmn lw rw gap logo
  printf -v hour '%(%H)T' -1; hour=$((10#$hour))
  if [ "$hour" -ge 5 ] && [ "$hour" -lt 12 ]; then greet=ui.hello_morning
  elif [ "$hour" -ge 12 ] && [ "$hour" -lt 18 ]; then greet=ui.hello_afternoon
  else greet=ui.hello_evening; fi
  _tv greet "$greet" "$WATCH_WHO"
  printf -v clock '%(%H:%M)T' -1   # sans les secondes : la ligne ne change qu'une fois par minute
  if [ "$alive" = 1 ]; then _tv dmn ui.daemon_on; dmn="$C_OK●$C_OFF $C_DIM$dmn$C_OFF"; lw=2
  else _tv dmn ui.daemon_off; dmn="$C_DIM○ $dmn$C_OFF"; lw=2; fi
  local title=devq
  [ -n "${WATCH_HOME:-}" ] || _tv title ui.supervision
  logo=$(_watch_logo "${3:-0}" "${4:-0}")
  left=" $logo $C_B$C_RUN$title$C_OFF  $C_DIM·$C_OFF  $greet"
  local dplain; if [ "$alive" = 1 ]; then _tv dplain ui.daemon_on; else _tv dplain ui.daemon_off; fi
  lw=$((1 + 6 + ${#title} + 5 + ${#greet}))
  rw=$((2 + ${#dplain} + 3 + ${#clock} + 1))
  right="$dmn   $C_DIM$clock$C_OFF "
  gap=$((cols - lw - rw)); [ "$gap" -ge 2 ] || gap=2
  printf -v gap '%*s' "$gap" ''
  WATCH_LINES+=("$left$gap$right" "")
}

# _watch_logo EN_COURS EN_FILE — le logo, une file vivante : « ❯ » puis trois places, pleines pour les
# sessions en cours, claires pour celles en file, vides sinon (5 colonnes).
_watch_logo() {
  local run=$1 q=$2 i out full=▰ free=▱ chev=❯
  if [ -n "${S_ASCII:-}" ]; then full='#' free='.' chev='>'; fi
  out="$C_B$C_RUN$chev$C_OFF "
  for ((i = 0; i < 3; i++)); do
    if [ "$i" -lt "$run" ]; then out+="$C_RUN$full$C_OFF"
    elif [ "$i" -lt $((run + q)) ]; then out+="$C_DIM$C_RUN$full$C_OFF"
    else out+="$C_DIM$free$C_OFF"; fi
  done
  printf '%s' "$out"
}

# La phrase d'humeur : ce qu'il faut retenir d'un coup d'œil, dit simplement.
_watch_mood() {
  local nyou=$1 nrun=$2 nq=$3 ndone=$4 nerr=$5 nsched=$6 nready=$7 msg sub='' k
  if [ "$nyou" -gt 0 ]; then
    if [ "$nyou" = 1 ]; then _tv msg ui.mood_you_1; else _tv msg ui.mood_you_n "$nyou"; fi
    msg="$C_WARN$C_B$S_YOU $msg$C_OFF"
    if [ $((nrun + nq)) -gt 0 ]; then _tvn sub ui.mood_also_running $((nrun + nq)); fi
  elif [ $((nrun + nq)) -gt 0 ]; then
    if [ $((nrun + nq)) = 1 ]; then _tv msg ui.mood_run_1; else _tv msg ui.mood_run_n $((nrun + nq)); fi
    msg="$C_RUN"$'\001'"$C_OFF $C_B$msg$C_OFF"
    _tv sub ui.mood_run_sub
  elif [ $((ndone + nerr)) -gt 0 ]; then
    if [ "$ndone" -gt 0 ]; then
      if [ "$ndone" = 1 ]; then _tv msg ui.mood_done_1; else _tv msg ui.mood_done_n "$ndone"; fi
    else _tv msg ui.mood_calm; fi
    msg="$C_OK$C_B✨ $msg$C_OFF"
    _tv sub ui.mood_done_sub
  else
    _tv msg ui.mood_calm
    msg="$C_OK$C_B$S_OK$C_OFF $C_B$msg$C_OFF"
    _tv sub ui.mood_calm_sub
  fi
  WATCH_LINES+=("   $msg")
  [ -z "$sub" ] || WATCH_LINES+=("   $C_DIM$sub$C_OFF")
  # Ce qui attend sans urgence, en une ligne discrète.
  local later=''
  if [ "$nready" -gt 0 ]; then _tvn k ui.mood_ready "$nready"; later+="${later:+   }$S_TODO $k"; fi
  if [ "$nsched" -gt 0 ]; then _tvn k ui.mood_sched "$nsched"; later+="${later:+   }⏱ $k"; fi
  if [ "$nerr" -gt 0 ] && [ "$nyou" = 0 ]; then _tvn k ui.mood_err "$nerr"; later+="${later:+   }$S_STOP $k"; fi
  [ -z "$later" ] || WATCH_LINES+=("   $C_DIM$later$C_OFF")
}

# Le bilan des 7 derniers jours : ce que devq a produit pour toi, en une ligne.
_watch_week() {
  local row ns nmr score secs tk line='' k
  row=$(jq -r --argjson now "$2" '
    def ep: if . == null or . == "" then 0 else (fromdateiso8601? // 0) end;
    [.[] | select((.created | ep) > ($now - 604800))] as $w
    | [($w | length),
       ([$w[] | (.projects // {})[] | select((.mr.url // "") != "")] | length),
       ([$w[] | (.projects // {})[] | (.scores // [])[-1] // empty | tostring | gsub(",";".") | tonumber? // empty]
          | if length > 0 then (add / length * 10 | round / 10 | tostring) else "-" end),
       ([$w[] | select((.started | ep) > 0 and (.ended | ep) > 0) | (.ended | ep) - (.started | ep)] | add // 0),
       ([$w[] | (.tokens.in // 0) + (.tokens.out // 0)] | add // 0)]
    | @tsv' <<<"$1")
  # Aucun champ vide (« - » pour pas de note) : la tabulation est un blanc pour read, deux de suite
  # n'en font qu'une et décaleraient les champs.
  IFS=$'\t' read -r ns nmr score secs tk <<<"$row"
  [ "$score" != - ] || score=''
  [ "${ns:-0}" -gt 0 ] || return 0
  _tvn k ui.week_sessions "$ns"; line+=$k
  if [ "${nmr:-0}" -gt 0 ]; then _tvn k ui.week_mr "$nmr"; line+=" · $k"; fi
  if [ -n "$score" ]; then
    [ "${I18N_LANG:-fr}" != fr ] || score=${score/./,}
    _tv k ui.week_score "$score"; line+=" · $k"
  fi
  if [ "${secs:-0}" -gt 0 ]; then _tv k ui.week_time "$(fmt_dur "$secs")"; line+=" · $k"; fi
  if [ "${tk:-0}" -gt 0 ]; then _tv k ui.week_tokens "$(fmt_tokens "$tk")"; line+=" · $k"; fi
  _tv k ui.week
  WATCH_LINES+=("   $C_DIM$k$C_OFF  $line")
}

# _watch_section CLÉ SYMBOLE COULEUR TITRE NOMBRE LARGEUR LARGEUR_TITRE MAINTENANT MAX
_watch_section() {
  local key=$1 sym=$2 color=$3 tkey=$4 count=$5 cols=$6 wt=$7 now=$8 max=$9 head i shown=0 more pos=0 lim
  local -a idx=()
  [ "$count" -gt 0 ] || return 0
  for ((i = 0; i < ${#R_ID[@]}; i++)); do
    [ "${R_SEC[i]}" = "$key" ] || { [ "$key" = "done" ] && [ "${R_SEC[i]}" = old ]; } || continue
    [ "${R_HIT[i]}" = 1 ] || continue
    idx+=("$i")
    [ "${R_ID[i]}" != "${WATCH_SEL:-}" ] || pos=${#idx[@]}
  done
  # Pendant une recherche, le nombre et la liste sont ceux des sessions trouvées, toutes affichées.
  count=${#idx[@]}
  [ "$count" -gt 0 ] || return 0
  [ -z "${WATCH_FILTER:-}" ] || max=0
  _tv head "$tkey"
  WATCH_LINES+=("" " $color$sym $C_B$head$C_OFF $C_DIM· $count$C_OFF")
  # Au-delà de MAX, la liste s'allonge jusqu'à la session choisie ; les suivantes restent atteignables.
  lim=${#idx[@]}
  if [ "$max" -gt 0 ]; then lim=$max; [ "$pos" -le "$lim" ] || lim=$pos; fi
  for i in "${idx[@]}"; do
    if [ "$shown" -ge "$lim" ]; then WATCH_IDS+=("${R_ID[i]}"); continue; fi
    shown=$((shown + 1))
    _watch_row "$i" "$cols" "$wt" "$now"
  done
  if [ "$shown" -lt "$count" ]; then
    _tv more ui.more_done $((count - shown))
    WATCH_LINES+=("     $C_DIM$more$C_OFF")
  fi
}

_watch_row() {
  local i=$1 cols=$2 wt=$3 now=$4 id=${R_ID[$1]} st=${R_ST[$1]} ptr idc title proj stat='' frise='' s prev="done" first=1 extra='' last
  WATCH_IDS+=("$id")
  if [ "$id" = "${WATCH_SEL:-}" ]; then
    WATCH_SEL_LINE=${#WATCH_LINES[@]}
    ptr="$C_RUN$C_B$S_PTR$C_OFF" idc="$C_RUN$C_B"
  else
    ptr=' ' idc="$C_DIM"
  fi
  title=$(pad "${R_TI[i]}" "$wt")
  [ "$id" != "${WATCH_SEL:-}" ] || title="$C_B$title$C_OFF"
  case ${R_NP[i]} in 0) proj='—' ;; 1) proj=${R_P0[i]} ;; *) _tv proj ui.projects_n "${R_NP[i]}" ;; esac
  proj=$(pad "$proj" 14)
  # Frise nommée : chaque étape avec son nom ; si la place manque, seuls l'en cours et ses voisines.
  local -a stl=() sids=() ssts=() slab=()
  [ -z "${R_STEPS[i]}" ] || IFS=, read -ra stl <<<"${R_STEPS[i]}"
  for s in "${stl[@]}"; do sids+=("${s%%:*}"); ssts+=("${s#*:}"); slab+=("$(t "step.${s%%:*}")"); done
  local k nst=${#sids[@]} cur=-1 mode len avail=$((cols - 58 - wt)) sym
  for ((k = 0; k < nst; k++)); do case ${ssts[k]} in done|skipped) ;; *) cur=$k; break ;; esac; done
  for mode in 0 1 2 3; do
    len=$((3 * (nst - 1)))
    for ((k = 0; k < nst; k++)); do len=$((len + 1)); _frise_named "$mode" "$k" "$cur" && len=$((len + 1 + ${#slab[k]})); done
    [ "$len" -gt "$avail" ] || break
  done
  for ((k = 0; k < nst; k++)); do
    s=${ssts[k]}
    if [ "$first" = 0 ]; then
      if [ "$prev" = "done" ]; then frise+=" $C_OK${S_RAIL_DONE:0:1}$C_OFF "; else frise+=" $C_DIM${S_RAIL_TODO:0:1}$C_OFF "; fi
    fi
    case $s in
      running) sym="$C_RUN"$'\001'"$C_OFF" ;;
      done) sym="$C_OK$S_OK$C_OFF" ;;
      error) sym="$C_ERR$S_ERR$C_OFF" ;;
      attention) sym="$C_WARN$S_YOU$C_OFF" ;;
      queued) sym="$C_DIM$S_QUEUE$C_OFF" ;;
      stopped) sym="$C_DIM$S_STOP$C_OFF" ;;
      skipped) sym="$C_DIM$S_COND$C_OFF" ;;
      *) sym="$C_DIM$S_TODO$C_OFF" ;;
    esac
    frise+=$sym
    if _frise_named "$mode" "$k" "$cur"; then
      case $s in
        running) frise+=" $C_RUN$C_B${slab[k]}$C_OFF" ;;
        attention|error) frise+=" $C_WARN$C_B${slab[k]}$C_OFF" ;;
        done) frise+=" ${slab[k]}" ;;
        *) frise+=" $C_DIM${slab[k]}$C_OFF" ;;
      esac
    fi
    prev=$s first=0
  done
  # L'état, en mots, dans une colonne de largeur fixe.
  local sc="$C_DIM" sw=24
  case $st in
    running)
      if [ -n "${R_STEP[i]}" ]; then _tv stat "step.${R_STEP[i]}"; else _tv stat status.running; fi
      [ "${R_BEG[i]}" = 0 ] || stat+=" · $(fmt_dur $((now - R_BEG[i])))"
      sc=$C_RUN
      if [ "${R_RW[i]:-0}" -gt "$now" ]; then printf -v extra '%(%H:%M)T' "${R_RW[i]}"; _tv stat ui.row_rate "$extra"; sc=$C_WARN; fi ;;
    queued) _tv stat ui.row_queued ;;
    asked) _tv stat ui.row_asked; sc=$C_WARN ;;
    plan_ready) _tv stat ui.row_plan; sc=$C_WARN ;;
    error|blocked)
      _tv stat ui.row_error
      [ -z "${R_BRK[i]}" ] || stat="⚡ $stat"
      [ -z "${R_ERR[i]}" ] || [ "${R_ERR[i]}" = null ] || stat+=" : ${R_ERR[i]}"
      [ "${R_SEC[i]}" != you ] || sc=$C_WARN ;;
    created) _tv stat ui.row_ready ;;
    scheduled)
      _tv stat status.scheduled
      if [[ ${R_SCH[i]} =~ ^[0-9]+$ ]] && [ "${R_SCH[i]}" -gt "$now" ]; then stat+=" · $(fmt_epoch "${R_SCH[i]}")"; fi ;;
    *)
      _tv stat "status.$st"
      sc=$C_OK
      if [ "${R_END[i]}" -gt 0 ] && [ $((now - R_END[i])) -lt 30 ]; then
        _tv extra ui.just_now; stat+=" ✨ $extra"; sc="$C_OK$C_B"
        sw=$((sw - 1))   # ✨ occupe deux colonnes
      elif [ "${R_END[i]}" -gt 0 ]; then
        printf -v extra '%(%H:%M)T' "${R_END[i]}"; stat+=" · $extra"
      fi ;;
  esac
  [ "$st" != stopped ] || sc=$C_DIM
  stat="$sc$(pad "$stat" "$sw")$C_OFF"
  [ "$WATCH_FRISE" = 1 ] || frise=''

  WATCH_LINES+=("  $ptr $idc$(pad "$id" 6)$C_OFF  $title  $C_DIM$proj$C_OFF  $stat  $frise")
  # Ce que fait l'agent, en direct.
  if [ "$st" = running ]; then
    local pass
    pass=$(ls -d "$(sdir "$id")"/passes/*/ 2>/dev/null | tail -n1 || true)
    if [ -n "$pass" ] && [ -f "$pass/last" ]; then
      last=$(cut -f2 "$pass/last" | jq -r . 2>/dev/null || true)
      [ -z "$last" ] || WATCH_LINES+=("             $C_DIM└ $(trunc "$last" $((cols - 16)))$C_OFF")
    fi
  fi
}

_watch_welcome() {
  local a b c d
  _tv a ui.welcome_1; _tv b ui.welcome_c; _tv c ui.welcome_e; _tv d ui.welcome_n
  WATCH_LINES+=("" "   $a" "" "     $C_RUN$C_B c $C_OFF $b" "     $C_RUN$C_B e $C_OFF $c" "     $C_RUN$C_B n $C_OFF $d")
  if [ -z "$(repos_list 2>/dev/null | head -c1)" ]; then
    _tv a ui.welcome_repo
    WATCH_LINES+=("" "   $C_DIM$a$C_OFF")
  fi
}

# Le pied : les gestes possibles sur la session choisie, puis la création.
_watch_footer() {
  local cols=$1 st='' i acts=() line k mr='' work=''
  for ((i = 0; i < ${#R_ID[@]}; i++)); do
    [ "${R_ID[i]}" = "${WATCH_SEL:-}" ] || continue
    st=${R_ST[i]} mr=${R_MR[i]}
    [[ ,${R_STEPS[i]} == *,code:* ]] && work=1
  done
  WATCH_LINES+=("$(hr "$cols")")
  if [ -n "$st" ]; then
    _watch_focus "$cols"
    case $st in
      asked) acts+=("a:act_answer") ;;
      plan_ready) acts+=("a:act_plan") ;;
      error|blocked|stopped) acts+=("a:act_resume") ;;
      running|queued) acts+=("l:act_live" "s:act_stop"); [ -z "$work" ] || acts+=("f:act_follow_run") ;;
      created) acts+=("r:act_run") ;;
      scheduled) acts+=("r:act_run_now") ;;
      answered|done|validated) acts+=("f:act_follow") ;;
    esac
    acts+=("⏎:act_open")
    [[ $st == running || $st == queued ]] || acts+=("l:act_logs")
    [ -z "$work" ] || [[ $st == created || $st == scheduled || $st == queued ]] || acts+=("v:act_diff")
    [ -z "$mr" ] || acts+=("o:act_mr")
    case $st in answered|done|validated|error|blocked|stopped) acts+=("r:act_rerun") ;; esac
    [[ $st == running || $st == queued ]] || acts+=("x:act_rm")
    line="   "
    for k in "${acts[@]}"; do line+="$(_watch_key_label "${k%%:*}" "ui.${k#*:}")"; done
    WATCH_LINES+=("$line" "")
  fi
  # Création : aussi en supervision (devq watch), les touches y marchent.
  local nv; _tv nv ui.new
  line=" $C_DIM$nv$C_OFF  "
  for k in c:key_code e:key_explore n:key_question d:key_day L:key_local; do line+="$(_watch_key_label "${k%%:*}" "ui.${k#*:}")"; done
  WATCH_LINES+=("$line")
  line=" $C_DIM↑↓$C_OFF $(t ui.key_move)    "
  for k in /:key_search t:key_todo P:key_recur R:key_repos D:key_health '?':key_help q:key_quit; do line+="$(_watch_key_label "${k%%:*}" "ui.${k#*:}")"; done
  WATCH_LINES+=("$line")
}

# R : les dépôts déclarés, puis les dossiers locaux déjà donnés à une session (-d), le plus récent
# d'abord ; dans le pager si la liste est longue.
_watch_repos() {
  {
    printf '%s%s%s\n' "$C_B" "$(t ui.repos_declared)" "$C_OFF"
    cmd_repo ls
    printf '\n%s%s%s\n' "$C_B" "$(t ui.local_dirs)" "$C_OFF"
    local_dirs_ls
  } | page
}

# local_dirs_ls — « chemin  date  N sessions » pour chaque dossier local vu dans les sessions.
local_dirs_ls() {
  local files=("$DATA"/sessions/*/session.json) path when n any=0
  if [ -e "${files[0]}" ]; then
    while IFS=$'\t' read -r path when n; do
      any=1
      printf '%-40s  %s%s · %s%s%s\n' "$path" "$C_DIM" "$(fmt_when "$when")" "$n" " $(t ui.sessions_word)" "$C_OFF"
      [ -d "$path" ] || printf '   %s%s%s\n' "$C_WARN" "$(t err.no_dir "$path")" "$C_OFF"
    done < <(jq -rs '[.[] | .created as $c | (.projects // [])[] | select(.kind == "dir") | {path, c: $c}]
        | group_by(.path) | map({path: .[0].path, last: (map(.c) | max), n: length}) | sort_by(.last) | reverse[]
        | [.path, .last, (.n | tostring)] | @tsv' "${files[@]}")
  fi
  [ "$any" = 1 ] || info "$(t msg.no_local_dirs)"
}

# o : ouvre la (les) MR de la session dans le navigateur.
_watch_open() {
  local url any=0
  while IFS= read -r url; do
    [ -n "$url" ] || continue; any=1
    open_url "$url" && ok "$(t msg.opened "$url")"
  done < <(state_get "$1" '[(.projects // {})[] | .mr.url // empty | select(. != "")] | .[]')
  [ "$any" = 1 ] || info "$(t msg.no_mr "$1")"
}

# t : tout ce qui attend une réponse de toi.
_watch_todo() { cmd_todo | page; }

# P : récurrences et sessions programmées ; on peut mettre une récurrence en pause ou la reprendre.
_watch_recur() {
  local f rid i
  local -a ids=() opts=()
  cmd_recur ls
  for f in "$DATA"/schedules/R-*.json; do
    [ -e "$f" ] || continue
    rid=$(jq -r .id "$f"); ids+=("$rid")
    if [ "$(jq -r '.paused // false' "$f")" = true ]; then opts+=("$(t ui.recur_resume "$rid")"); else opts+=("$(t ui.recur_pause "$rid")"); fi
  done
  [ "${#ids[@]}" -gt 0 ] || return 0
  opts+=("$(t ui.back)")
  printf '\n'
  i=$(ui_menu "$(t ui.recur_menu)" "${opts[@]}") || return 0
  [ "$i" -lt "${#ids[@]}" ] || return 0
  if [ "$(recur_get "${ids[i]}" '.paused // false')" = true ]; then cmd_recur resume "${ids[i]}"; else cmd_recur pause "${ids[i]}"; fi
}

_watch_key_label() { printf '%s %s %s %s   ' "$C_RUN$C_B" "$1" "$C_OFF" "$(t "$2")"; }

# Le panneau de la session choisie : son titre, puis son déroulé complet — étapes faites, étape en
# cours (animée), étapes à venir — et où elle en est. Une ligne par projet (trois au plus).
_watch_focus() {
  local cols=$1 i ti='' p steps n=0 total prog fr mr url iid w
  for ((i = 0; i < ${#R_ID[@]}; i++)); do [ "${R_ID[i]}" != "$WATCH_SEL" ] || ti=${R_TI[i]}; done
  WATCH_LINES+=(" $C_RUN$C_B$S_PTR $WATCH_SEL$C_OFF  $C_B$(trunc "$ti" $((cols - 14)))$C_OFF")
  total=$(session_flows "$WATCH_SEL" | wc -l | tr -d ' ')
  while IFS=$'\037' read -r p steps; do
    n=$((n + 1))
    if [ "$n" -gt 3 ]; then WATCH_LINES+=("   $C_DIM$(t ui.more_done $((total - 3)))$C_OFF"); break; fi
    [ "$(jq '.steps | length' <<<"$steps")" -gt 0 ] || continue
    prog=$(frise_progress "$steps")
    # Lien vers la MR du projet, cliquable dans les terminaux qui le permettent.
    if [ -n "$p" ]; then
      read -r url iid < <(jq -r --arg p "$p" '.projects[$p].mr // {} | [(.url // ""), (.iid // "" | tostring)] | @tsv' "$(sdir "$WATCH_SEL")/state.json")
      [ -z "$url" ] || prog+=" · $(term_link "$url" "MR !$iid")"
    fi
    if [ "$total" -gt 1 ]; then
      w=$((cols - 20))
      fr=$(frise_fit "$steps" "$w")
      WATCH_LINES+=("   $C_DIM$(pad "$p" 14)$C_OFF ${fr//$S_RUN/$'\001'}")
      WATCH_LINES+=("                  $C_DIM$prog$C_OFF")
    else
      fr=$(frise_fit "$steps" $((cols - 6)))
      WATCH_LINES+=("   ${fr//$S_RUN/$'\001'}")
      WATCH_LINES+=("   $C_DIM$prog$C_OFF")
    fi
  done < <(session_flows "$WATCH_SEL")
}

# [a] : répondre ou approuver selon ce qui attend.
_watch_act() {
  local sid=$1
  [ -n "$sid" ] || return 0
  case $(state_get "$sid" .status) in
    asked) cmd_answer "$sid" ;;
    plan_ready) cmd_plan "$sid" ;;
    error|blocked|stopped) cmd_continue "$sid" ;;
    *) cmd_show "$sid" ;;
  esac
}
