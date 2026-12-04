#!/usr/bin/env bash
set -euo pipefail

TIMESTAMP=$(date +%Y%m%d_%H%M%S)
CONFIG_DIR="$HOME/.config/opencode"
BASHRC_FILE="$HOME/.bashrc"

# 1. Solicitar la API Key (oculta al escribir)
read -rsp "Introduce tu API Key de SubQ (sk-proj-...): " SUBQ_KEY
echo ""

if [[ -z "$SUBQ_KEY" ]]; then
  echo "Error: No introdujiste ninguna API Key."
  exit 1
fi

# 2. Respaldar ~/.bashrc si existe
if [[ -f "$BASHRC_FILE" ]]; then
  cp "$BASHRC_FILE" "${BASHRC_FILE}.bak.${TIMESTAMP}"
  echo "[OK] Respaldo creado: ${BASHRC_FILE}.bak.${TIMESTAMP}"
fi

# 3. Respaldar configuraciones previas de OpenCode
mkdir -p "$CONFIG_DIR"

if [[ -f "$CONFIG_DIR/opencode.json" ]]; then
  cp "$CONFIG_DIR/opencode.json" "$CONFIG_DIR/opencode.json.bak.${TIMESTAMP}"
  rm -f "$CONFIG_DIR/opencode.json"
  echo "[OK] Respaldo creado y .json antiguo eliminado: $CONFIG_DIR/opencode.json.bak.${TIMESTAMP}"
fi

if [[ -f "$CONFIG_DIR/opencode.jsonc" ]]; then
  cp "$CONFIG_DIR/opencode.jsonc" "$CONFIG_DIR/opencode.jsonc.bak.${TIMESTAMP}"
  echo "[OK] Respaldo creado: $CONFIG_DIR/opencode.jsonc.bak.${TIMESTAMP}"
fi

# 4. Escribir la configuración funcional de OpenCode v2
cat << 'EOF' > "$CONFIG_DIR/opencode.jsonc"
{
  "$schema": "https://opencode.ai/config.json",
  "model": "subq/subq-savant-latest",
  "providers": {
    "subq": {
      "name": "SubQ",
      "env": ["SUBQ_API_KEY"],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": {
        "baseURL": "https://api.subq.ai/v1",
        "apiKey": "{env:SUBQ_API_KEY}"
      },
      "models": {
        "subq-savant-latest": {
          "name": "SubQ Savant",
          "limit": { "context": 4000000 }
        }
      }
    }
  }
}
EOF
echo "[OK] Configuración escrita en $CONFIG_DIR/opencode.jsonc"

# 5. Actualizar SUBQ_API_KEY en ~/.bashrc sin duplicar entradas y cargarla en esta sesión
touch "$BASHRC_FILE"
sed -i '/SUBQ_API_KEY/d' "$BASHRC_FILE"
printf 'export SUBQ_API_KEY=%q\n' "$SUBQ_KEY" >> "$BASHRC_FILE"
export SUBQ_API_KEY="$SUBQ_KEY"
echo "[OK] Variable SUBQ_API_KEY actualizada en $BASHRC_FILE"

# 6. Registrar en opencode service y reiniciar si el demonio está activo
if command -v opencode >/dev/null 2>&1; then
  opencode service set env SUBQ_API_KEY "$SUBQ_KEY" 2>/dev/null || true
  opencode service restart 2>/dev/null || true
  echo "[OK] Servicio de OpenCode actualizado"
else
  echo "Error: El comando 'opencode' no está en el PATH."
  exit 1
fi

# 7. Prueba automatizada de conexión y respuesta
echo ""
echo "Ejecutando prueba contra SubQ Savant..."
opencode run "Responde solo OK"

echo ""
echo "Listo. Si vas a usar la terminal actual, ejecuta: source ~/.bashrc"