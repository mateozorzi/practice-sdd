#!/usr/bin/env bash
# Hook de practice-sdd para el workflow de calidad (C++ / CMake / GoogleTest).
# Recibe TAG y OUT del workflow. Lo que deje en $OUT se adjunta al Release.
set -euo pipefail

sudo apt-get update
sudo apt-get install -y cmake ninja-build qt6-base-dev qt6-multimedia-dev \
  libgl1-mesa-dev libfreetype-dev libx11-dev libxext-dev
pipx install gcovr

cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug \
  -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
  -DCMAKE_CXX_FLAGS="--coverage" -DCMAKE_EXE_LINKER_FLAGS="--coverage"
cmake --build build

./build/nfs_tests --gtest_output=xml:"$OUT/$TAG-tests.xml" | tee "$OUT/$TAG-tests.txt"

gcovr --root . --exclude 'build/' --exclude 'tests/' --sonarqube coverage.xml --print-summary \
  | tee "$OUT/$TAG-cobertura.txt"
