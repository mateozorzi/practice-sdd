#!/usr/bin/env bash
# Hook de practice-sdd para el workflow de calidad.
# Compila y testea igual que ci.yml: contenedor Ubuntu 26.04 (g++ 15, Qt 6.10) y `make test`.
# El repo se monta en la MISMA ruta que en el runner para que compile_commands.json y
# build/coverage.xml tengan las rutas que después ve el scanner de Sonar.
# Recibe TAG y OUT del workflow. Lo que deje en $OUT se adjunta al Release.
set -euo pipefail

docker run --rm \
  -e TAG -e OUT -e DEBIAN_FRONTEND=noninteractive \
  -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
  -v "$PWD:$PWD" -w "$PWD" \
  ubuntu:26.04 bash -euo pipefail -c '
    apt-get update
    apt-get install -y --no-install-recommends \
      build-essential cmake git pkg-config ca-certificates gcovr \
      libopus-dev libopusfile-dev libxmp-dev libfluidsynth-dev libwavpack-dev libfreetype-dev \
      qt6-base-dev qt6-tools-dev qt6-l10n-tools qt6-multimedia-dev \
      libgl1-mesa-dev libgles2-mesa-dev libegl1-mesa-dev

    # Igual que install_assets() de installer.sh; sin esto se saltean los tests de SDL
    mkdir -p /var/nfs/assets /var/nfs/races /var/nfs/world
    cp -r client/assets/* /var/nfs/assets/
    cp -r server/races/* /var/nfs/races/
    cp -r server/world/* /var/nfs/world/

    # Mismos flags que ci.yml, más compile_commands.json para el análisis C++ de Sonar
    make test \
      EXTRA_GENERATE="-DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DSDL_PIPEWIRE=OFF -DCMAKE_EXPORT_COMPILE_COMMANDS=ON" \
      EXTRA_COMPILE="-j$(nproc)" 2>&1 | tee "$OUT/$TAG-tests.txt"

    # Resumen de cobertura para el Release (make test ya generó build/coverage.xml)
    gcovr --root . --object-directory build \
      --filter client/ --filter server/ --filter common/ --filter editor/ \
      --exclude-throw-branches --exclude-unreachable-branches \
      --print-summary -o /dev/null | tee "$OUT/$TAG-cobertura.txt"

    chown -R "$HOST_UID:$HOST_GID" build "$OUT"
  '

test -s build/coverage.xml || { echo "No se generó build/coverage.xml" >&2; exit 1; }
test -s build/compile_commands.json || { echo "No se generó build/compile_commands.json" >&2; exit 1; }
