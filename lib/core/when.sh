# shellcheck shell=bash
# Dates de programmation : « 2026-12-05 22:00 », « 22:00 », « +2h », « +30m », « demain 7h », « tomorrow 07:30 ».

# _date_epoch « AAAA-MM-JJ HH:MM » — heure locale → epoch (BSD ou GNU date).
_date_epoch() {
  date -j -f '%Y-%m-%d %H:%M' "$1" +%s 2>/dev/null || date -d "$1" +%s 2>/dev/null
}

# when_parse TEXTE — imprime l'epoch, code 1 si illisible.
when_parse() {
  local s=${1,,} now day h m
  now=$(now_epoch)
  s=${s//h/:}; s=${s%:}
  if [[ $1 =~ ^\+([0-9]+)\ ?(m|min|h)$ ]]; then
    case ${BASH_REMATCH[2]} in h) printf '%s' $((now + BASH_REMATCH[1] * 3600)) ;; *) printf '%s' $((now + BASH_REMATCH[1] * 60)) ;; esac
    return 0
  fi
  if [[ $s =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2})[\ t]([0-9]{1,2}):?([0-9]{2})?$ ]]; then
    h=${BASH_REMATCH[2]}; m=${BASH_REMATCH[3]:-00}
    _date_epoch "$(printf '%s %02d:%s' "${BASH_REMATCH[1]}" "$((10#$h))" "$m")"; return
  fi
  if [[ $s =~ ^(demain|tomorrow)?\ ?([0-9]{1,2}):?([0-9]{2})?$ ]]; then
    h=$((10#${BASH_REMATCH[2]})); m=${BASH_REMATCH[3]:-00}
    [ "$h" -lt 24 ] || return 1
    printf -v day '%(%Y-%m-%d)T' "$now"
    local e
    e=$(_date_epoch "$(printf '%s %02d:%s' "$day" "$h" "$m")") || return 1
    if [ -n "${BASH_REMATCH[1]}" ] || [ "$e" -le "$now" ]; then e=$((e + 86400)); fi
    printf '%s' "$e"; return 0
  fi
  return 1
}

# Récurrence : SPEC = day | weekdays | week:lun,mer | month:15 ; AT = HH:MM.
# recur_next SPEC AT APRÈS_EPOCH — prochaine occurrence strictement après APRÈS.
recur_next() {
  local spec=$1 at=$2 after=$3 i e day dow dom wanted
  for ((i = 0; i <= 62; i++)); do
    printf -v day '%(%Y-%m-%d)T' $((after + i * 86400))
    e=$(_date_epoch "$day $at") || return 1
    [ "$e" -gt "$after" ] || continue
    printf -v dow '%(%u)T' "$e"   # 1 = lundi
    printf -v dom '%(%d)T' "$e"
    case $spec in
      day) ;;
      weekdays) [ "$dow" -le 5 ] || continue ;;
      week:*)
        wanted=${spec#week:}
        _dow_in "$dow" "$wanted" || continue ;;
      month:*) [ "$((10#$dom))" = "${spec#month:}" ] || continue ;;
      *) return 1 ;;
    esac
    printf '%s' "$e"; return 0
  done
  return 1
}

_dow_in() {
  local dow=$1 list=,${2,,}, names=(x lun mar mer jeu ven sam dim) en=(x mon tue wed thu fri sat sun)
  [[ $list == *",${names[dow]},"* || $list == *",${en[dow]},"* || $list == *",$dow,"* ]]
}

recur_valid() { [[ $1 =~ ^(day|weekdays|week:[a-z0-9,]+|month:([1-9]|[12][0-9]|3[01]))$ ]] && [[ $2 =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; }

fmt_epoch() { local d; printf -v d '%(%w)T' "$1"; printf '%s %(%d/%m %H:%M)T' "$(t "day.$d")" "$1"; }
