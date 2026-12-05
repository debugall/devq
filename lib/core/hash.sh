# shellcheck shell=bash
# Nonce des blocs balisés : HMAC simplifié (sha256 du secret de l'espace + session). Stable d'une passe à
# l'autre, impossible à produire par hasard ou par un texte du dépôt qui ne connaît pas le secret.

sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64; else shasum -a 256 | cut -c1-64; fi; }

ws_secret() {
  local f=$DATA/secret
  if [ ! -s "$f" ]; then
    ( umask 077; { date +%s%N; echo "$$ $RANDOM $RANDOM $RANDOM"; ls -la "$DATA"; } | sha256 > "$f" )
  fi
  cat "$f"
}

nonce_for() { printf '%s:%s' "$(ws_secret)" "$1" | sha256 | cut -c1-10; }

# block_extract FICHIER NOM NONCE — contenu entre « <<<NOM nonce » et « NOM nonce>>> » (le dernier bloc).
block_extract() {
  awk -v op="<<<$2 $3" -v cl="$2 $3>>>" '
    index($0, op) { buf = ""; inb = 1; rest = substr($0, index($0, op) + length(op)); if (rest ~ /[^ \t]/) buf = rest "\n"; next }
    inb && index($0, cl) { pre = substr($0, 1, index($0, cl) - 1); if (pre ~ /[^ \t]/) buf = buf pre "\n"; last = buf; inb = 0; next }
    inb { buf = buf $0 "\n" }
    END { printf "%s", last }' "$1"
}

# block_remove FICHIER NOM NONCE — le texte sans les blocs (pour le « retour de l'IA »).
block_remove() {
  awk -v op="<<<$2 $3" -v cl="$2 $3>>>" '
    index($0, op) { inb = 1; next }
    inb && index($0, cl) { inb = 0; next }
    !inb' "$1"
}
