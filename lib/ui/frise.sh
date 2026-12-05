# shellcheck shell=bash
# La frise du déroulé : une ligne d'étapes reliées par un rail, et le détail étape par étape.

# step_sym STATUT
step_sym() {
  case $1 in
    done) printf '%s%s%s' "$C_OK" "$S_OK" "$C_OFF" ;;
    running) printf '%s%s%s' "$C_RUN$C_B" "$S_RUN" "$C_OFF" ;;
    queued) printf '%s%s%s' "$C_DIM" "$S_QUEUE" "$C_OFF" ;;
    error) printf '%s%s%s' "$C_ERR" "$S_ERR" "$C_OFF" ;;
    stopped) printf '%s%s%s' "$C_DIM" "$S_STOP" "$C_OFF" ;;
    attention) printf '%s%s%s' "$C_WARN" "$S_YOU" "$C_OFF" ;;
    skipped) printf '%s%s%s' "$C_DIM" "$S_COND" "$C_OFF" ;;
    *) printf '%s%s%s' "$C_DIM" "$S_TODO" "$C_OFF" ;;
  esac
}

# frise_line STATE_JSON — « ✔ Préparation ━━ ⟳ Exploration ┄┄ ○ Réponse »
frise_line() {
  local state=$1 id st out='' prev="done" first=1 label
  while IFS=$'\t' read -r id st; do
    label=$(t "step.$id")
    if [ "$first" = 0 ]; then
      if [ "$prev" = "done" ]; then out+=" $C_OK$S_RAIL_DONE$C_OFF "; else out+=" $C_DIM$S_RAIL_TODO$C_OFF "; fi
    fi
    out+="$(step_sym "$st") "
    case $st in
      running) out+="$C_B$label$C_OFF" ;;
      todo|queued) out+="$C_DIM$label$C_OFF" ;;
      *) out+=$label ;;
    esac
    prev=$st; first=0
  done < <(jq -r '.steps[] | [.id, .status] | @tsv' <<<"$state")
  printf '%s' "$out"
}

# frise_compact STATE_JSON — « ●━━⟳┄┄○ » pour les listes
frise_compact() {
  local state=$1 st out='' prev="done" first=1
  while IFS= read -r st; do
    if [ "$first" = 0 ]; then
      if [ "$prev" = "done" ]; then out+="$C_OK$S_RAIL_DONE$C_OFF"; else out+="$C_DIM$S_RAIL_TODO$C_OFF"; fi
    fi
    out+=$(step_sym "$st")
    prev=$st; first=0
  done < <(jq -r '(if (.steps // []) | length > 0 then .steps else ([.projects[]?][0].steps // []) end)[].status' <<<"$state")
  printf '%s' "$out"
}

# frise_details STATE_JSON — une ligne par étape : symbole, nom, heure, durée, note.
frise_details() {
  local state=$1 id st start end note label when dur now
  now=$(now_epoch)
  while IFS=$'\037' read -r id st start end note; do
    label=$(t "step.$id")
    when=''; dur=''
    if [ -n "$start" ]; then
      when=$(fmt_when "$start")
      if [ -n "$end" ]; then dur=$(fmt_dur $(( $(iso_epoch "$end") - $(iso_epoch "$start") )))
      elif [ "$st" = running ]; then dur="$(t ui.since) $(fmt_dur $((now - $(iso_epoch "$start"))))"; fi
    fi
    printf '    %s %s %s%s%s  %s\n' "$(step_sym "$st")" "$(pad "$label" 16)" "$C_DIM" "$(pad "$when" 12)" "$C_OFF" "$dur${note:+  $C_DIM$note$C_OFF}"
  done < <(jq -r '.steps[] | [.id, .status, (.start // ""), (.end // ""), (.note // "")] | @tsv | gsub("\t"; "\u001f")' <<<"$state")
}

# status_text STATE_JSON — l'état en mots : étape en cours, erreur, ou statut final.
status_text() {
  local state=$1 st step err
  st=$(jq -r .status <<<"$state")
  case $st in
    running)
      step=$(jq -r '[(.steps // [])[], ((.projects // {})[] | .steps[]) | select(.status == "running")][0].id // ""' <<<"$state")
      if [ -n "$step" ]; then printf '%s · %s' "$(t "step.$step")" "$(t status.running)"; else t status.running; fi ;;
    error)
      err=$(jq -r '.error // ""' <<<"$state")
      printf '%s%s' "$(t status.error)" "${err:+ : $err}" ;;
    *) t "status.$st" ;;
  esac
}

# session_flows SID — une ligne par déroulé : « projet \037 {steps} » ; projet vide pour une
# session sans projets à étapes propres (exploration, question).
session_flows() {
  jq -r 'if (.steps // []) | length > 0 then ["", ({steps} | tojson)]
         else ((.projects // {}) | to_entries[] | [.key, ({steps: (.value.steps // [])} | tojson)]) end
         | @tsv | gsub("\t"; "\u001f")' "$(sdir "$1")/state.json"
}

# frise_fit STATE_JSON LARGEUR — frise_line qui tient dans LARGEUR : au besoin, seule l'étape en cours
# (et ses voisines) garde son nom, les autres se réduisent à leur symbole.
frise_fit() {
  local state=$1 w=$2 id st i n cur=-1 mode len out='' prev="done" lab
  local -a ids=() sts=() labs=()
  while IFS=$'\t' read -r id st; do ids+=("$id"); sts+=("$st"); labs+=("$(t "step.$id")"); done \
    < <(jq -r '(.steps // [])[] | [.id, .status] | @tsv' <<<"$state")
  n=${#ids[@]}
  [ "$n" -gt 0 ] || return 0
  for ((i = 0; i < n; i++)); do case ${sts[i]} in done|skipped) ;; *) cur=$i; break ;; esac; done
  for mode in 0 1 2 3; do
    len=$((4 * (n - 1)))
    for ((i = 0; i < n; i++)); do
      len=$((len + 1))
      _frise_named "$mode" "$i" "$cur" && len=$((len + 1 + ${#labs[i]}))
    done
    [ "$len" -gt "$w" ] || break
  done
  for ((i = 0; i < n; i++)); do
    if [ "$i" -gt 0 ]; then
      if [ "$prev" = "done" ]; then out+=" $C_OK$S_RAIL_DONE$C_OFF "; else out+=" $C_DIM$S_RAIL_TODO$C_OFF "; fi
    fi
    out+=$(step_sym "${sts[i]}")
    if _frise_named "$mode" "$i" "$cur"; then
      lab=${labs[i]}
      case ${sts[i]} in
        running) out+=" $C_RUN$C_B$lab$C_OFF" ;;
        attention|error) out+=" $C_B$lab$C_OFF" ;;
        todo|queued|skipped) out+=" $C_DIM$lab$C_OFF" ;;
        *) out+=" $lab" ;;
      esac
    fi
    prev=${sts[i]}
  done
  printf '%s' "$out"
}

# Mode 0 : tous les noms ; 1 : l'en cours et ses voisines ; 2 : l'en cours seule ; 3 : aucun.
_frise_named() {
  case $1 in
    0) return 0 ;;
    1) [ "$3" -ge 0 ] && [ "$2" -ge $(($3 - 1)) ] && [ "$2" -le $(($3 + 1)) ] ;;
    2) [ "$2" = "$3" ] ;;
    *) return 1 ;;
  esac
}

# frise_progress STATE_JSON — « étape 5 sur 8 · Convergence · depuis 12 s · 7/10 » ou « toutes les étapes sont faites ».
frise_progress() {
  local state=$1 row k n id st start note out
  row=$(jq -r '(.steps // []) as $s | ($s | length) as $n
    | ([$s | to_entries[] | select(.value.status | IN("done","skipped") | not)][0]) as $c
    | if $c == null then [0, $n, "", "", "", ""] else
        [$c.key + 1, $n, $c.value.id, $c.value.status, (($c.value.start // "") | fromdateiso8601? // 0 | tostring), ($c.value.note // "")] end
    | @tsv | gsub("\t"; "\u001f")' <<<"$state")
  IFS=$'\037' read -r k n id st start note <<<"$row"
  [ "${n:-0}" -gt 0 ] || return 0
  if [ "$k" = 0 ]; then t ui.all_steps_done; return 0; fi
  out="$(t ui.step_of "$k" "$n") · $(t "step.$id")"
  case $st in
    running) [ "${start:-0}" = 0 ] || out+=" · $(t ui.since) $(fmt_dur $(( $(now_epoch) - start )))" ;;
    attention) out+=" · $(t ui.step_waits_you)" ;;
    error) out+=" · $(t status.error)" ;;
    queued) out+=" · $(t status.queued)" ;;
    *) out+=" · $(t ui.step_next)" ;;
  esac
  [ -z "$note" ] || out+=" · $note"
  printf '%s' "$out"
}
