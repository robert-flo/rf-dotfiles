#!/usr/bin/env bash
# update-infinitary.sh
# Instala o actualiza Infinitary en Arch Linux con su PKGBUILD oficial:
#   1. Consulta la última versión publicada (GitHub releases de infinitary-apps).
#   2. Descarga el PKGBUILD de esa versión y verifica su SHA256.
#   3. Compila el paquete con makepkg (instala las dependencias que falten).
#   4. Lo instala con pacman -U, sustituyendo la versión anterior.
#
# Uso:
#   ./update-infinitary.sh            comprueba e instala/actualiza
#   ./update-infinitary.sh --check    solo comprueba, no cambia nada
#
# Ejecútalo como tu usuario normal (makepkg no puede ejecutarse como root).

set -euo pipefail

REPO="infinitary-labs/infinitary-apps"
PKGNAME="infinitary-bin"
API_URL="https://api.github.com/repos/$REPO/releases/latest"
DOWNLOAD_BASE="https://downloads.getinfinitary.com/releases"
CHECK_ONLY=0

for arg in "$@"; do
  case "$arg" in
    --check) CHECK_ONLY=1 ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Opción desconocida: $arg (usa --check o --help)"; exit 1 ;;
  esac
done

if [[ $EUID -eq 0 ]]; then
  echo "Error: ejecútalo como tu usuario normal, no como root (makepkg lo rechaza; se usará sudo para pacman)."
  exit 1
fi
SUDO="sudo"

# ---------------------------------------------------------------- dependencias
deps_missing=()
want() { command -v "$1" >/dev/null 2>&1 || deps_missing+=("$2"); }
want curl curl
want jq jq
want bsdtar libarchive
# makepkg necesita base-devel.
if ! command -v makepkg >/dev/null 2>&1 || ! command -v fakeroot >/dev/null 2>&1 \
  || ! command -v gcc >/dev/null 2>&1; then
  deps_missing+=("base-devel")
fi

if [[ ${#deps_missing[@]} -gt 0 ]]; then
  mapfile -t deps_missing < <(printf '%s\n' "${deps_missing[@]}" | sort -u)
  if (( CHECK_ONLY )); then
    echo "Dependencias que faltan: ${deps_missing[*]}"
  elif command -v pacman >/dev/null 2>&1; then
    echo "Instalando dependencias que faltan: ${deps_missing[*]}"
    "$SUDO" pacman -S --needed --noconfirm "${deps_missing[@]}"
  else
    echo "Error: faltan ${deps_missing[*]} y no hay pacman para instalarlas." >&2
    exit 1
  fi
fi

for cmd in curl jq makepkg; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Error: falta '$cmd' y no se pudo instalar."; exit 1; }
done

# Devuelve 0 si $2 (última) es más nueva que $1 (actual).
newer() {
  [[ "$1" != "$2" ]] && [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$2" ]]
}

latest_tag=$(curl -fsSL -H 'Accept: application/vnd.github+json' "$API_URL" | jq -r '.tag_name')
latest="${latest_tag#v}"
echo "Última versión publicada de Infinitary: $latest"

installed=""
if pacman -Q "$PKGNAME" >/dev/null 2>&1; then
  installed=$(pacman -Q "$PKGNAME" | awk '{print $2}' | sed 's/-[^-]*$//')
fi
echo "Versión instalada: ${installed:-no instalada}"
echo ""

if [[ -z "$installed" ]] || newer "$installed" "$latest"; then
  if (( CHECK_ONLY )); then
    echo "Hay una versión nueva disponible: ${installed:-ninguna} -> $latest"
    echo "Solo comprobación: no se cambió nada."
    exit 0
  fi

  workdir=$(mktemp -d)
  trap 'rm -rf "$workdir"' EXIT

  pkgbuild_name="$PKGNAME-$latest.PKGBUILD"
  pkgbuild_url="$DOWNLOAD_BASE/v$latest/$pkgbuild_name"
  sums_url="$pkgbuild_url.sha256"

  echo "Descargando $pkgbuild_name..."
  curl -fsSL -o "$workdir/$pkgbuild_name" "$pkgbuild_url"
  curl -fsSL -o "$workdir/$pkgbuild_name.sha256" "$sums_url"

  expected=$(awk '{print $1}' "$workdir/$pkgbuild_name.sha256")
  actual=$(sha256sum "$workdir/$pkgbuild_name" | awk '{print $1}')
  if [[ -z "$expected" || "$expected" != "$actual" ]]; then
    echo "Error: el SHA256 del PKGBUILD no coincide (esperado: ${expected:-?}, real: $actual)." >&2
    exit 1
  fi
  echo "PKGBUILD verificado (SHA256 OK)"

  if ! grep -q "^pkgver=$latest$" "$workdir/$pkgbuild_name"; then
    echo "Error: el PKGBUILD no declara pkgver=$latest." >&2
    exit 1
  fi

  # makepkg exige que el archivo se llame exactamente PKGBUILD.
  cp "$workdir/$pkgbuild_name" "$workdir/PKGBUILD"

  echo "Compilando con makepkg (descarga el .deb oficial y lo empaqueta)..."
  (
    cd "$workdir"
    makepkg -s --noconfirm --force
  )

  pkgfile=$(find "$workdir" -maxdepth 1 -name "$PKGNAME-$latest-*.pkg.tar.*" ! -name '*.sig' | head -n1)
  if [[ -z "$pkgfile" ]]; then
    echo "Error: makepkg no generó el paquete $PKGNAME-$latest." >&2
    exit 1
  fi

  echo "Instalando $(basename "$pkgfile")..."
  "$SUDO" pacman -U --noconfirm "$pkgfile"
  echo ""
  echo "Infinitary instalado: $(pacman -Q "$PKGNAME")"
else
  echo "Ya está al día."
fi

# Reinstala el icono en todas las tallas y en el tema activo (evita el genérico).
ensure_icons() {
  local src theme size px resizer
  src=/usr/share/icons/hicolor/1024x1024/apps/infinitary.png
  [[ -f "$src" ]] || return 0

  if command -v magick >/dev/null 2>&1; then
    resizer="magick"
  elif command -v convert >/dev/null 2>&1; then
    resizer="convert"
  else
    echo "Aviso: falta ImageMagick; no se regeneran las tallas del icono."
    return 0
  fi

  for size in 16 24 32 48 64 128 256 512; do
    "$resizer" "$src" -resize "${size}x${size}" "/tmp/infinitary-$size.png" 2>/dev/null
    "$SUDO" install -Dm644 "/tmp/infinitary-$size.png" "/usr/share/icons/hicolor/${size}x${size}/apps/infinitary.png"
    rm -f "/tmp/infinitary-$size.png"
  done
  "$SUDO" install -Dm644 "$src" /usr/share/pixmaps/infinitary.png

  theme=$(awk -F= '/^gtk-icon-theme-name=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' \
    "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini" 2>/dev/null || true)
  if [[ -n "$theme" && -d "/usr/share/icons/$theme" ]]; then
    for pair in 16:16 22:24 32:32 scalable:256; do
      size=${pair%%:*}
      px=${pair##*:}
      "$SUDO" install -Dm644 "/usr/share/icons/hicolor/${px}x${px}/apps/infinitary.png" \
        "/usr/share/icons/$theme/apps/$size/infinitary.png"
    done
    "$SUDO" gtk-update-icon-cache -f "/usr/share/icons/$theme" >/dev/null 2>&1 || true
  fi
  "$SUDO" gtk-update-icon-cache -f /usr/share/icons/hicolor >/dev/null 2>&1 || true
  echo "Iconos: actualizados (hicolor + ${theme:-tema activo})"
}

if (( ! CHECK_ONLY )); then
  ensure_icons
  echo "Si el lanzador sigue con el icono viejo: ~/.local/bin/clavis-reload.sh"
fi
