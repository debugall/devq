# shellcheck shell=bash
# JSON : échappement sans jq (pour les événements, appelés souvent) et écriture atomique avec jq.

# json_str TEXTE — imprime TEXTE en chaîne JSON.
json_str() {
  local s=$1
  s=${s//\\/\\\\}; s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}; s=${s//$'\r'/\\r}; s=${s//$'\t'/\\t}
  s=${s//$'\b'/\\b}; s=${s//$'\f'/\\f}
  # Autres caractères de contrôle (séquences ANSI d'un agent…) : retirés.
  s=${s//[$'\001'-$'\007'$'\013'$'\016'-$'\037']/}
  printf '"%s"' "$s"
}

# json_write FILE — écrit stdin dans FILE de façon atomique (tmp + mv), après contrôle que c'est du JSON.
json_write() {
  local file=$1 tmp
  tmp=$(mktemp "${file}.XXXXXX")
  if ! cat > "$tmp" || ! jq -e . "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"; err "JSON invalide : $file"; return 1
  fi
  mv -f "$tmp" "$file"
}

# json_update FILE FILTRE [args jq…] — applique un filtre jq à FILE, atomiquement. À appeler sous verrou.
json_update() {
  local file=$1 filter=$2; shift 2
  local tmp
  tmp=$(mktemp "${file}.XXXXXX")
  # Garde-fou : un filtre qui ne rend pas exactement un objet n'écrase jamais l'état.
  if jq "$@" "$filter" "$file" > "$tmp" && [ "$(jq -s 'length == 1 and (.[0] | type == "object")' "$tmp")" = true ]; then
    mv -f "$tmp" "$file"
  else
    rm -f "$tmp"; err "mise à jour refusée : $file"; return 1
  fi
}
