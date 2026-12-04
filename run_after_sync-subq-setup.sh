#!/usr/bin/env bash
# ==============================================================================
# run_after_sync-subq-setup.sh
# Replica el repo de scripts SubQ (~/.local/share/subq-setup) en /zt/subq-setup
# para que cualquier usuario de la estación lo tenga a mano.
# Si /zt no existe o no es escribible, no falla: deja los scripts en el home.
# ==============================================================================
set -euo pipefail

SRC="${HOME}/.local/share/subq-setup"
DEST="/zt/subq-setup"

if [[ ! -d "$SRC" ]]; then
  exit 0
fi

if [[ ! -d /zt || ! -w /zt ]]; then
  echo "==> [chezmoi] subq-setup: /zt no existe o no es escribible; se queda en $SRC"
  exit 0
fi

if ! install -d "$DEST" || ! cp -a "$SRC/." "$DEST/" 2>/dev/null; then
  echo "==> [chezmoi] subq-setup: no se pudo escribir en $DEST (¿otro usuario?)" >&2
  exit 0
fi

echo "==> [chezmoi] subq-setup replicado en $DEST"
