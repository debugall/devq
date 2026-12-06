# shellcheck shell=bash
# Widgets interactifs : dessinés sur /dev/tty, résultat sur stdout. Échap = annuler (code 1).

UI_TTY=/dev/tty

_ui_out() { printf '%s' "$*" > "$UI_TTY"; }
_ui_cursor_hide() { _ui_out $'\e[?25l'; }
_ui_cursor_show() { _ui_out $'\e[?25h'; }

# ui_key — lit une touche dans KEY (up down enter space esc bs tab char) et KEYCH (le caractère).
ui_key() {
  local k='' rest=''
  KEY=; KEYCH=
  IFS= read -rsn1 k < "$UI_TTY" || { KEY=esc; return 0; }
  if [ "$k" = $'\e' ]; then
    IFS= read -rsn2 -t 0.05 rest < "$UI_TTY" || true
    k+=$rest
  fi
  case $k in
    $'\e[A'|$'\eOA') KEY=up ;;
    $'\e[B'|$'\eOB') KEY=down ;;
    $'\e[C'|$'\eOC') KEY=right ;;
    $'\e[D'|$'\eOD') KEY=left ;;
    '') KEY=enter ;;
    ' ') KEY=space ;;
    $'\t') KEY=tab ;;
    $'\e') KEY=esc ;;
    $'\x7f'|$'\b') KEY=bs ;;
    $'\e'*) KEY=other ;;
    *) KEY=char; KEYCH=$k ;;
  esac
}

# ui_input LIBELLÉ [DÉFAUT] — une ligne (édition readline).
ui_input() {
  local label=$1 def=${2:-} v
  printf '%s%s%s ' "$C_B" "$label" "$C_OFF" > "$UI_TTY"
  if [ -n "$def" ]; then
    IFS= read -r -e -i "$def" v < "$UI_TTY" || return 1
  else
    IFS= read -r -e v < "$UI_TTY" || return 1
  fi
  printf '%s' "$v"
}

# ui_secret LIBELLÉ — saisie masquée.
ui_secret() {
  local v
  printf '%s%s%s ' "$C_B" "$1" "$C_OFF" > "$UI_TTY"
  IFS= read -rs v < "$UI_TTY" || return 1
  printf '\n' > "$UI_TTY"
  printf '%s' "$v"
}

# editor_run FICHIER — ouvre $VISUAL / $EDITOR, qui peut porter des options (« code -w »).
editor_run() {
  local -a ed
  read -r -a ed <<<"${VISUAL:-${EDITOR:-vi}}"
  "${ed[@]}" "$1"
}

# ui_text LIBELLÉ — texte sur plusieurs lignes : une ligne vide termine, « :e » ouvre $EDITOR.
# Avec UI_ATTACH_FILE (voir ui_prompt) : « :a FICHIER » ou un fichier glissé dans le terminal (la ligne
# n'est alors qu'un chemin existant) devient une pièce jointe, écrite dans ce fichier.
ui_text() {
  local label=$1 line text='' tmp a hint
  hint=$(t ui.text_hint); [ -z "${UI_ATTACH_FILE:-}" ] || hint=$(t ui.text_hint_attach)
  printf '%s%s%s %s%s%s\n' "$C_B" "$label" "$C_OFF" "$C_DIM" "$hint" "$C_OFF" > "$UI_TTY"
  while :; do
    printf '%s%s%s ' "$C_DIM" "$S_PTR" "$C_OFF" > "$UI_TTY"
    IFS= read -r -e line < "$UI_TTY" || return 1
    if [ "$line" = ':e' ]; then
      tmp=$(mktemp "${TMPDIR:-/tmp}/devq-prompt.XXXXXX")
      printf '%s' "$text" > "$tmp"
      # shellcheck disable=SC2094  # le terminal, en entrée et en sortie
      editor_run "$tmp" < "$UI_TTY" > "$UI_TTY"
      text=$(cat "$tmp"); rm -f "$tmp"
      break
    fi
    if [ -n "${UI_ATTACH_FILE:-}" ] && [ -n "$line" ]; then
      a=$(attach_path "${line#:a }")
      if [ -f "$a" ]; then
        printf '%s\n' "$a" >> "$UI_ATTACH_FILE"
        printf '  %s%s %s%s\n' "$C_DIM" "$(t ui.attached)" "$(basename "$a")" "$C_OFF" > "$UI_TTY"
        continue
      elif [[ $line == ':a '* ]]; then
        printf '  %s\n' "$(t err.no_file "$a")" > "$UI_TTY"; continue
      fi
    fi
    [ -n "$line" ] || break
    text+=${text:+$'\n'}$line
  done
  printf '%s' "$text"
}

# ui_prompt LIBELLÉ — ui_text qui accepte les pièces jointes : le texte dans UI_TEXT, les chemins
# absolus des pièces jointes dans UI_ATTACH.
UI_TEXT='' UI_ATTACH=()
ui_prompt() {
  local f rc=0
  UI_TEXT='' UI_ATTACH=()
  f=$(mktemp "${TMPDIR:-/tmp}/devq-attach.XXXXXX")
  UI_TEXT=$(UI_ATTACH_FILE=$f ui_text "$1") || rc=$?
  mapfile -t UI_ATTACH < "$f"; rm -f "$f"
  return "$rc"
}

# attach_path CHEMIN — chemin tapé ou glissé dans le terminal : blancs autour, guillemets, « \ »
# d'échappement et ~ retirés ; rendu absolu quand le fichier existe.
attach_path() {
  local p=$1
  p=${p#"${p%%[![:space:]]*}"}; p=${p%"${p##*[![:space:]]}"}
  case $p in \'*\') p=${p:1:${#p}-2} ;; \"*\") p=${p:1:${#p}-2} ;; *) p=$(printf '%s' "$p" | sed 's/\\\(.\)/\1/g') ;; esac
  p=${p/#\~/$HOME}
  if [ -f "$p" ]; then p=$(cd "$(dirname "$p")" && pwd)/$(basename "$p"); fi
  printf '%s' "$p"
}

# ui_confirm QUESTION [o|n] — 0 = oui.
ui_confirm() {
  local q=$1 def=${2:-o} a hint
  if [ "$def" = o ]; then hint='[O/n]'; else hint='[o/N]'; fi
  [ "$I18N_LANG" != en ] || hint=${hint//o/y}; [ "$I18N_LANG" != en ] || hint=${hint//O/Y}
  printf '%s %s ' "$q" "$hint" > "$UI_TTY"
  IFS= read -r a < "$UI_TTY" || return 1
  a=${a:-$def}
  case $a in [oOyY]*) return 0 ;; *) return 1 ;; esac
}

ui_menu() { local rc=0; _ui_cursor_hide; _ui_menu "$@" || rc=$?; _ui_cursor_show; return "$rc"; }
ui_checklist() { local rc=0; _ui_cursor_hide; _ui_checklist "$@" || rc=$?; _ui_cursor_show; return "$rc"; }

# ui_menu TITRE OPTION… — choix unique ; imprime l'index (0…). Flèches, j/k, chiffres, Entrée, Échap.
_ui_menu() {
  local title=$1; shift
  local -a opts=("$@")
  local n=${#opts[@]} sel=0 i drawn=0
  [ "$n" -gt 0 ] || return 1
  [ -z "$title" ] || printf '%s%s%s\n' "$C_B" "$title" "$C_OFF" > "$UI_TTY"
  while :; do
    [ "$drawn" = 0 ] || _ui_out $'\e['"$n"'A'
    for ((i = 0; i < n; i++)); do
      if [ "$i" = "$sel" ]; then
        printf '\e[2K  %s%s %s%s\n' "$C_RUN$C_B" "$S_PTR" "${opts[i]}" "$C_OFF" > "$UI_TTY"
      else
        printf '\e[2K    %s\n' "${opts[i]}" > "$UI_TTY"
      fi
    done
    drawn=1
    ui_key
    case $KEY in
      up) sel=$(((sel - 1 + n) % n)) ;;
      down|tab) sel=$(((sel + 1) % n)) ;;
      enter) printf '%s' "$sel"; return 0 ;;
      esc) return 1 ;;
      char)
        case $KEYCH in
          k) sel=$(((sel - 1 + n) % n)) ;;
          j) sel=$(((sel + 1) % n)) ;;
          q) return 1 ;;
          [1-9]) if [ "$KEYCH" -le "$n" ]; then printf '%s' "$((KEYCH - 1))"; return 0; fi ;;
        esac ;;
    esac
  done
}

# ui_checklist TITRE ITEM… — choix multiple, filtre à la frappe (qui cache sans décocher).
# Pensé pour de longues listes (30 dépôts et plus) : recherche exacte, sinon approchée (lettres dans
# l'ordre) ; compteur de cochés et de visibles ; Ctrl-A coche ou décoche tout ce qui est filtré ;
# Entrée sans rien cocher après une recherche prend la ligne choisie.
# Un ITEM préfixé de « + » est coché d'avance. Imprime les index cochés, un par ligne.
_ui_checklist() {
  local title=$1; shift
  local -a items=() checked=() vis=() plain=()
  local it i j c f rest n filter='' sel=0 height=12 drawn=0 lines top ok nchk all more info p
  for it in "$@"; do
    if [ "${it:0:1}" = + ]; then items+=("${it:1}"); checked+=(1); else items+=("$it"); checked+=(0); fi
    # La recherche porte sur le texte lu, sans les codes de couleur.
    p=${items[-1],,}
    while [[ $p =~ $'\e'\[[0-9\;]*m ]]; do p=${p/"${BASH_REMATCH[0]}"/}; done
    plain+=("$p")
  done
  n=${#items[@]}
  [ "$n" -gt 0 ] || return 1
  [ "$n" -ge "$height" ] || height=$n
  printf '%s%s%s %s%s%s\n' "$C_B" "$title" "$C_OFF" "$C_DIM" "$(t ui.check_hint)" "$C_OFF" > "$UI_TTY"
  lines=$((height + 2))
  while :; do
    vis=()
    f=${filter,,}
    for ((i = 0; i < n; i++)); do [[ ${plain[i]} != *"$f"* ]] || vis+=("$i"); done
    # Aucun résultat exact : recherche approchée, les lettres dans l'ordre (« apibil » → api-billing).
    if [ "${#vis[@]}" = 0 ]; then
      for ((i = 0; i < n; i++)); do
        rest=${plain[i]} ok=1
        for ((j = 0; j < ${#f}; j++)); do
          c=${f:j:1}
          [[ $rest == *"$c"* ]] || { ok=0; break; }
          rest=${rest#*"$c"}
        done
        [ "$ok" = 0 ] || vis+=("$i")
      done
    fi
    [ "$sel" -lt "${#vis[@]}" ] || sel=$((${#vis[@]} > 0 ? ${#vis[@]} - 1 : 0))
    top=0; [ "$sel" -lt "$height" ] || top=$((sel - height + 1))
    nchk=0; for ((i = 0; i < n; i++)); do nchk=$((nchk + checked[i])); done
    info=$(t ui.check_count "$nchk" "${#vis[@]}" "$n")
    [ "$drawn" = 0 ] || _ui_out $'\e['"$lines"'A'
    printf '\e[2K  %s/%s %s%s   %s%s\n' "$C_RUN$C_B" "$C_OFF" "$filter" "$C_DIM▏" "$info" "$C_OFF" > "$UI_TTY"
    for ((i = top; i < top + height; i++)); do
      if [ "$i" -lt "${#vis[@]}" ]; then
        local idx=${vis[i]} box=$S_UNCHK
        [ "${checked[idx]}" = 0 ] || box=$C_OK$S_CHK$C_OFF
        if [ "$i" = "$sel" ]; then
          printf '\e[2K  %s%s%s %s %s%s%s\n' "$C_RUN" "$S_PTR" "$C_OFF" "$box" "$C_B" "${items[idx]}" "$C_OFF" > "$UI_TTY"
        else
          printf '\e[2K    %s %s\n' "$box" "${items[idx]}" > "$UI_TTY"
        fi
      elif [ "$i" = 0 ]; then
        printf '\e[2K    %s%s%s\n' "$C_DIM" "$(t ui.check_none)" "$C_OFF" > "$UI_TTY"
      else
        printf '\e[2K\n' > "$UI_TTY"
      fi
    done
    # Ce qui dépasse de la fenêtre, en haut et en bas.
    more=''
    [ "$top" = 0 ] || more+="↑ $(t ui.check_more "$top")   "
    [ $((${#vis[@]} - top - height)) -le 0 ] || more+="↓ $(t ui.check_more $((${#vis[@]} - top - height)))"
    printf '\e[2K    %s%s%s\n' "$C_DIM" "$more" "$C_OFF" > "$UI_TTY"
    drawn=1
    ui_key
    case $KEY in
      up) [ "$sel" -eq 0 ] || sel=$((sel - 1)) ;;
      down|tab) [ "$sel" -ge $((${#vis[@]} - 1)) ] || sel=$((sel + 1)) ;;
      space) if [ "${#vis[@]}" -gt 0 ]; then i=${vis[sel]}; checked[i]=$((1 - checked[i])); fi ;;
      bs) filter=${filter%?}; sel=0 ;;
      enter)
        if [ "$nchk" = 0 ] && [ -n "$filter" ] && [ "${#vis[@]}" -gt 0 ]; then i=${vis[sel]}; checked[i]=1; fi
        for ((i = 0; i < n; i++)); do [ "${checked[i]}" = 0 ] || printf '%s\n' "$i"; done
        return 0 ;;
      esc) return 1 ;;
      char)
        if [ "$KEYCH" = $'\x01' ]; then
          # Ctrl-A : tout ce qui est visible coché → tout décocher ; sinon tout cocher.
          all=1; for i in "${vis[@]}"; do [ "${checked[i]}" = 1 ] || all=0; done
          for i in "${vis[@]}"; do checked[i]=$((1 - all)); done
        else
          filter+=$KEYCH; sel=0
        fi ;;
    esac
  done
}
