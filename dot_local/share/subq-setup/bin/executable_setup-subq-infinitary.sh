#!/usr/bin/env bash
# setup-subq-infinitary.sh
# Prepara la conexión de SubQ Savant para Infinitary usando su "Connection file":
# un models.json en formato de Pi que Infinitary lee y nunca modifica.
#
# Importante: Infinitary NUNCA usa una key escrita en ese archivo. Después de
# crearlo hay que aprobar la conexión una vez en la app:
#   Settings -> Intelligence -> Connection file -> Choose file -> Approve
# y pegar allí la API key de SubQ (Infinitary la guarda en su almacén seguro).
#
# Uso:
#   ./setup-subq-infinitary.sh
#
# Variables opcionales:
#   INFINITARY_MODELS_FILE  ruta del archivo (por defecto ~/.config/infinitary/subq-models.json)
#   SUBQ_MODEL_ID           id del modelo (por defecto subq-savant-latest)
#   SUBQ_BASE_URL           base de la API (por defecto https://api.subq.ai/v1)

set -euo pipefail

MODELS_FILE="${INFINITARY_MODELS_FILE:-$HOME/.config/infinitary/subq-models.json}"
PROVIDER="subq"
MODEL_ID="${SUBQ_MODEL_ID:-subq-savant-latest}"
BASE_URL="${SUBQ_BASE_URL:-https://api.subq.ai/v1}"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

if ! command -v jq >/dev/null 2>&1; then
  echo "Error: falta 'jq'. Instálalo con: sudo pacman -S jq"
  exit 1
fi
if ! command -v infinitary >/dev/null 2>&1; then
  echo "Aviso: 'infinitary' no está en el PATH; instálalo con update-infinitary.sh (en bin/ de este repo)."
fi

mkdir -p "$(dirname "$MODELS_FILE")"

# Respaldo del archivo anterior (solo si existe).
if [[ -f "$MODELS_FILE" ]]; then
  cp "$MODELS_FILE" "${MODELS_FILE}.bak.${TIMESTAMP}"
  echo "[OK] Respaldo creado: ${MODELS_FILE}.bak.${TIMESTAMP}"
fi

# Si el archivo es nuevo, parte de un models.json vacío.
if [[ ! -f "$MODELS_FILE" ]]; then
  printf '{\n  "providers": {}\n}\n' > "$MODELS_FILE"
fi
if ! jq empty "$MODELS_FILE" >/dev/null 2>&1; then
  echo "Error: $MODELS_FILE no es JSON válido; revísalo antes de continuar." >&2
  exit 1
fi

# Declara el provider sin apiKey: Infinitary ignora las keys del archivo a propósito.
jq --arg provider "$PROVIDER" --arg id "$MODEL_ID" --arg base "$BASE_URL" '
  .providers = (.providers // {}) |
  .providers[$provider] = (
    (.providers[$provider] // {})
    + {
        name: "SubQ",
        baseUrl: $base,
        api: "openai-completions",
        models: (
          (((.providers[$provider] // {}).models // []) | map(select(.id != $id)))
          + [{
              id: $id,
              name: "SubQ Savant",
              # SubQ Savant: 4M tokens de contexto (entrada y salida comparten ventana).
              contextWindow: 4000000,
              # La doc de SubQ recomienda max_tokens > 16000 o omitirlo.
              maxTokens: 65536,
              input: ["text"],
              # Savant siempre razona: no se puede desactivar (reasoning_effort "none" da 400).
              reasoning: true,
              thinkingLevelMap: {
                off: "low", minimal: "low", low: "low",
                medium: "high", high: "high",
                xhigh: "max", max: "max"
              },
              # Precios oficiales USD por 1M de tokens: 0.10 entrada / 0.01 cacheada / 0.50 salida.
              cost: { input: 0.1, output: 0.5, cacheRead: 0.01, cacheWrite: 0 },
              # La API solo acepta temperature 1.
              samplingParams: { temperature: 1 },
              compat: {
                supportsStore: false,
                supportsDeveloperRole: false,
                maxTokensField: "max_tokens",
                supportsReasoningEffort: true,
                thinkingFormat: "openai"
              }
            }]
        )
      }
  )
' "$MODELS_FILE" > "${MODELS_FILE}.tmp"
mv "${MODELS_FILE}.tmp" "$MODELS_FILE"
chmod 600 "$MODELS_FILE"

if ! jq empty "$MODELS_FILE" >/dev/null 2>&1; then
  echo "Error: el archivo generado no es JSON válido." >&2
  exit 1
fi
echo "[OK] Conexión '$PROVIDER/$MODEL_ID' escrita en $MODELS_FILE"

cat <<EOF

Siguiente paso (una sola vez, en Infinitary):
  1. Abre Infinitary y ve a Settings (Ctrl+,) -> Intelligence.
  2. En la fila "Connection file", pulsa "Choose file" y elige:
       $MODELS_FILE
  3. La conexión SubQ aparecerá como "From your file / Not approved yet".
     Pulsa "Approve", pega tu API key de SubQ (console.subq.ai) y guarda.

Notas:
  - La key NO está en el archivo: Infinitary nunca usa keys escritas ahí; la
    pide al aprobar y la guarda en su propio almacén seguro.
  - Si SubQ cambia modelos, contexto o precios, vuelve a ejecutar este script.
    Infinitary sigue el archivo: nombre/precio se aplican solos, los límites se
    re-verifican y un cambio de dirección o protocolo pide "Approve again".
EOF
