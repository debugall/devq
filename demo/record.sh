#!/usr/bin/env bash
# Enregistre la vidéo de présentation : demo/devq-presentation.mp4 (vhs, ttyd et ffmpeg requis).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v vhs >/dev/null || { echo "vhs requis : brew install vhs" >&2; exit 1; }
# Espace hors du dossier personnel : son chemin s'affiche à l'écran.
# Un démon resté d'un enregistrement précédent traiterait les tâches du nouvel espace en double.
[ ! -f /tmp/devq-demo/env.sh ] || bash -c "source /tmp/devq-demo/env.sh && devq daemon stop" >/dev/null 2>&1 || true
demo/setup.sh /tmp/devq-demo >/dev/null
trap 'bash -c "source /tmp/devq-demo/env.sh && devq daemon stop" >/dev/null 2>&1 || true' EXIT
vhs demo/devq.tape
