#!/usr/bin/env bash
# Installe devq : copie dans PREFIX (défaut ~/.local/share/devq) et lien dans BIN_DIR (défaut ~/.local/bin).
#   ./install.sh [--prefix DIR] [--bin-dir DIR]
set -eu
src=$(cd "$(dirname "$0")" && pwd)
prefix=${HOME}/.local/share/devq
bindir=${HOME}/.local/bin
while [ $# -gt 0 ]; do
  case $1 in
    --prefix) prefix=$2; shift ;;
    --bin-dir) bindir=$2; shift ;;
    -h|--help) sed -n '2,3p' "$0"; exit 0 ;;
    *) echo "option inconnue : $1" >&2; exit 1 ;;
  esac
  shift
done
mkdir -p "$prefix" "$bindir"
for d in bin lib share; do
  rm -rf "${prefix:?}/$d"
  cp -R "$src/$d" "$prefix/$d"
done
cp "$src/LICENSE" "$prefix/"
ln -sf "$prefix/bin/devq" "$bindir/devq"
# D'où vient cette copie : `devq update` réinstalle depuis là et signale quand les sources ont bougé.
[ "$src" = "$(cd "$prefix" && pwd)" ] || printf '%s\n%s\n' "$src" "$bindir" > "$prefix/.source"
echo "devq installé dans $prefix — commande : $bindir/devq"
case ":$PATH:" in *":$bindir:"*) ;; *) echo "Ajoute $bindir à ton PATH." ;; esac
"$bindir/devq" --version
