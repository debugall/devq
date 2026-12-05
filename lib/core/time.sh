# shellcheck shell=bash
# Dates : ISO UTC pour le stockage, heure locale pour l'affichage. printf %()T évite un fork de date.

now_epoch() { printf '%(%s)T' -1; }

now_iso() { TZ=UTC printf '%(%Y-%m-%dT%H:%M:%SZ)T' -1; }

# iso_epoch ISO — secondes depuis 1970 (BSD date sur macOS, GNU date ailleurs).
iso_epoch() {
  local s=$1
  [ -n "$s" ] && [ "$s" != null ] || { printf '0'; return 0; }
  date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$s" +%s 2>/dev/null || date -u -d "$s" +%s 2>/dev/null || printf '0'
}

# fmt_dur SECONDES — 42 s · 6 min · 2 h 05 · 3 j
fmt_dur() {
  local s=${1:-0}
  [ "$s" -ge 0 ] 2>/dev/null || s=0
  if [ "$s" -lt 60 ]; then printf '%s s' "$s"
  elif [ "$s" -lt 3600 ]; then printf '%s min' $((s / 60))
  elif [ "$s" -lt 86400 ]; then printf '%s h %02d' $((s / 3600)) $((s % 3600 / 60))
  else printf '%s j' $((s / 86400)); fi
}

# fmt_tokens N — 850 · 4,2 k · 37 k · 1,3 M (virgule décimale en français).
fmt_tokens() {
  local n=${1:-0} v u d
  [[ $n =~ ^[0-9]+$ ]] || n=0
  if [ "$n" -lt 1000 ]; then printf '%s' "$n"; return 0; fi
  if [ "$n" -lt 999500 ]; then v=$n u=k; else v=$((n / 1000)) u=M; fi
  if [ "$v" -lt 10000 ]; then
    d=$(((v + 50) / 100))
    if [ "$d" -lt 100 ] && [ $((d % 10)) != 0 ]; then printf '%s%s%s %s' $((d / 10)) "$([ "${I18N_LANG:-fr}" = fr ] && echo , || echo .)" $((d % 10)) "$u"; return 0; fi
  fi
  printf '%s %s' $(((v + 500) / 1000)) "$u"
}

# fmt_clock ISO — heure locale HH:MM:SS
fmt_clock() {
  local e
  e=$(iso_epoch "$1")
  printf '%(%H:%M:%S)T' "$e"
}

# fmt_when ISO — « 12:04 » aujourd'hui, sinon « 03/12 12:04 »
fmt_when() {
  local e today day
  e=$(iso_epoch "$1")
  [ "$e" -gt 0 ] || { printf -- '—'; return 0; }
  printf -v today '%(%Y%m%d)T' -1
  printf -v day '%(%Y%m%d)T' "$e"
  if [ "$day" = "$today" ]; then printf '%(%H:%M)T' "$e"; else printf '%(%d/%m %H:%M)T' "$e"; fi
}
