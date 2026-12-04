#!/usr/bin/env bash
# setup-subq-pine.sh
# Configura la API de SubQ (SubQ Savant) como provider de modelos en pine.
#
# Qué hace:
#   1. Pide la API Key de SubQ (oculta).
#   2. Respalda ~/.pine/models.json, ~/.pine/pine.json y ~/.pine/.env.
#   3. Guarda la key en ~/.pine/.env (modo 600) como SUBQ_API_KEY.
#   4. Declara el provider "subq" en ~/.pine/models.json (API compatible con OpenAI).
#   5. Pone subq/subq-savant-latest como modelo por defecto en ~/.pine/pine.json.
#   6. Valida con `pine check` y prueba la conexión contra la API (salvo --no-test).
#
# Uso:
#   ./setup-subq-pine.sh [--no-test]
#
# Variables opcionales:
#   PINE_HOME      home de pine (por defecto ~/.pine)
#   SUBQ_MODEL_ID  id del modelo (por defecto subq-savant-latest)
#   SUBQ_BASE_URL  base de la API (por defecto https://api.subq.ai/v1)

set -euo pipefail

TIMESTAMP=$(date +%Y%m%d_%H%M%S)
PINE_HOME="${PINE_HOME:-$HOME/.pine}"
MODELS_FILE="$PINE_HOME/models.json"
PINE_JSON="$PINE_HOME/pine.json"
ENV_FILE="$PINE_HOME/.env"
PROVIDER="subq"
MODEL_ID="${SUBQ_MODEL_ID:-subq-savant-latest}"
BASE_URL="${SUBQ_BASE_URL:-https://api.subq.ai/v1}"
RUN_TEST=1

for arg in "$@"; do
  case "$arg" in
    --no-test) RUN_TEST=0 ;;
    -h|--help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Opción desconocida: $arg (usa --no-test o --help)"; exit 1 ;;
  esac
done

# 0. Comprobaciones previas
if ! command -v pine >/dev/null 2>&1; then
  echo "Error: 'pine' no está en el PATH. Instálalo con: sudo npm install -g @pmndre/pine"
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "Error: falta 'jq'. Instálalo con: sudo pacman -S jq"
  exit 1
fi
if [[ ! -d "$PINE_HOME" ]]; then
  echo "Error: no existe $PINE_HOME. Ejecuta 'pine init' primero."
  exit 1
fi

# 1. Solicitar la API Key (oculta al escribir)
read -rsp "Introduce tu API Key de SubQ (sk-proj-...): " SUBQ_KEY
echo ""

if [[ -z "$SUBQ_KEY" ]]; then
  echo "Error: No introdujiste ninguna API Key."
  exit 1
fi

# 2. Respaldar la configuración actual de pine
for f in "$MODELS_FILE" "$PINE_JSON" "$ENV_FILE"; do
  if [[ -f "$f" ]]; then
    cp "$f" "${f}.bak.${TIMESTAMP}"
    echo "[OK] Respaldo creado: ${f}.bak.${TIMESTAMP}"
  fi
done

# 3. Guardar la key en ~/.pine/.env (sin duplicar entradas, modo 600)
touch "$ENV_FILE"
chmod 600 "$ENV_FILE"
sed -i '/^SUBQ_API_KEY=/d' "$ENV_FILE"
printf 'SUBQ_API_KEY=%s\n' "$SUBQ_KEY" >> "$ENV_FILE"
echo "[OK] SUBQ_API_KEY guardada en $ENV_FILE (modo 600)"

# 4. Declarar el provider en models.json (sin tocar otros providers/modelos)
jq --arg provider "$PROVIDER" --arg id "$MODEL_ID" --arg base "$BASE_URL" '
  .providers = (.providers // {}) |
  .providers[$provider] = (
    (.providers[$provider] // {})
    + {
        name: "SubQ",
        baseUrl: $base,
        api: "openai-completions",
        apiKey: "$SUBQ_API_KEY",
        models: (
          (((.providers[$provider] // {}).models // []) | map(select(.id != $id)))
          + [{
              id: $id,
              name: "SubQ Savant",
              # SubQ Savant: 4M tokens de contexto (entrada y salida comparten ventana).
              contextWindow: 4000000,
              # La doc recomienda max_tokens > 16000 o omitirlo; pi por defecto usa 16384.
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
echo "[OK] Provider '$PROVIDER' con el modelo '$MODEL_ID' escrito en $MODELS_FILE"

# 5. Usar el modelo por defecto
jq --arg model "$PROVIDER/$MODEL_ID" '
  .defaults = (.defaults // {}) |
  .defaults.model = $model
' "$PINE_JSON" > "${PINE_JSON}.tmp"
mv "${PINE_JSON}.tmp" "$PINE_JSON"
chmod 600 "$PINE_JSON"
echo "[OK] Modelo por defecto: $PROVIDER/$MODEL_ID"

# 6. Validar la configuración
echo ""
if ! pine check --home "$PINE_HOME" >/dev/null 2>&1; then
  echo "[ERROR] 'pine check' encontró problemas:"
  pine check --home "$PINE_HOME" || true
  exit 1
fi
echo "[OK] pine check: configuración válida"

# 7. Prueba real contra la API de SubQ
if (( RUN_TEST )); then
  echo ""
  echo "Probando la conexión con SubQ ($MODEL_ID)..."
  RESP_FILE=$(mktemp)
  BODY=$(jq -n --arg model "$MODEL_ID" \
    '{model: $model, messages: [{role: "user", content: "Responde solo OK"}], max_tokens: 64}')
  HTTP_CODE=$(curl -sS -m 180 -o "$RESP_FILE" -w '%{http_code}' \
    -H "Authorization: Bearer $SUBQ_KEY" \
    -H "Content-Type: application/json" \
    -d "$BODY" \
    "$BASE_URL/chat/completions" || true)

  if [[ "$HTTP_CODE" == "200" ]]; then
    echo "[OK] La API respondió correctamente:"
    jq -r '.choices[0].message.content // "(sin contenido visible: el razonamiento consumió max_tokens)"' "$RESP_FILE" | head -5
  else
    echo "[ERROR] La API devolvió HTTP ${HTTP_CODE:-sin respuesta}:"
    jq -r '.error.message? // .' "$RESP_FILE" 2>/dev/null | head -5 || head -5 "$RESP_FILE"
    rm -f "$RESP_FILE"
    echo ""
    echo "La configuración quedó escrita, pero la prueba falló. Revisa la API key."
    exit 1
  fi
  rm -f "$RESP_FILE"
fi

echo ""
echo "Listo. Abre pine con: pine"
echo "Si el daemon ya estaba corriendo, reinícialo para que tome la configuración: pine killall"
