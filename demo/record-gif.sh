#!/usr/bin/env bash
# Enregistre le GIF du README : demo/devq-features.gif (vhs, ttyd et ffmpeg requis).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v vhs >/dev/null || { echo "vhs requis : brew install vhs" >&2; exit 1; }
D=/tmp/devq-gif
# Un démon resté d'un enregistrement précédent traiterait les tâches du nouvel espace en double.
[ ! -f "$D/env.sh" ] || bash -c "source $D/env.sh && devq daemon stop" >/dev/null 2>&1 || true
demo/setup.sh "$D" >/dev/null
trap 'bash -c "source '"$D"'/env.sh && devq daemon stop" >/dev/null 2>&1 || true' EXIT
vhs demo/features.tape
