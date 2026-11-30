#!/usr/bin/env bash
# scripts/bajar-analisis.sh <tag>
# Espera que termine el workflow "calidad" del tag, baja los reportes del Release
# a docs/experimento/salidas/<tag>/ y muestra si pasó el gate.
# Requiere gh (GitHub CLI) autenticado.
set -euo pipefail

TAG="${1:?uso: bajar-analisis.sh <tag>}"
DEST="docs/experimento/salidas/$TAG"

RUN_ID=$(gh run list --workflow calidad.yml --branch "$TAG" --limit 1 --json databaseId -q '.[0].databaseId')
if [ -z "$RUN_ID" ]; then
  echo "No hay corrida del workflow para $TAG (¿subiste el tag?)" >&2
  exit 1
fi

echo "Esperando la corrida $RUN_ID..."
gh run watch "$RUN_ID" --exit-status || echo "El workflow terminó con error (gate fallido o herramienta caída). Igual bajo los reportes."

mkdir -p "$DEST"
gh release download "$TAG" --dir "$DEST" --clobber
echo
cat "$DEST/$TAG-resumen.txt"
echo
echo "Reportes en $DEST:"
ls -1 "$DEST"
