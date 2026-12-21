#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# deploy.sh — byg web-release (med Supabase-nøgler) og deploy til Vercel (prod)
#
# Mac/Linux-udgaven af deploy.ps1. Samme trin, samme flag.
#
# Brug:  ./deploy.sh
#
# Forudsætning ÉN gang:  npx vercel login
# Projektet er allerede knyttet via build/web/.vercel/project.json
# (de-talentlose), så der skal ikke vælges projekt igen.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail
cd "$(dirname "$0")"

# Flutter ligger ikke altid i PATH i en ikke-interaktiv shell.
if ! command -v flutter >/dev/null 2>&1; then
  export PATH="$HOME/development/flutter/bin:$PATH"
fi

# ── Vagt før udrulning ───────────────────────────────────────────────────
#
# --wasm laver BÅDE et wasm-build og et JS-fallback, og browseren vælger
# selv. Det betyder at en fejl i platform-laget kun rammer de browsere der
# kan WasmGC — Android Chrome gør, iOS Safari gjorde ikke — så den slipper
# gennem en almindelig testkørsel og gennem alt hvad man selv prøver på en
# iPhone.
#
# Præcis dét skete: den betingede import spurgte efter dart.library.html,
# som er falsk under wasm, så wasm-bygget valgte stubben og kaldte native
# kode i en browser. Derfor køres netop den prøve under wasm, hver gang,
# før der bygges.
echo "==> Tjekker platform-laget under WebAssembly..."
flutter test --platform chrome --wasm test/platform_web_test.dart

# --wasm: WebAssembly (skwasm) for hurtigste grafik. Flutter laver selv et
# JS-fallback til browsere uden WasmGC, så det er sikkert at slå til.
echo "==> Bygger web-release (WebAssembly)..."
flutter build web --release --wasm --dart-define-from-file=dart_defines.json

# vercel.json (HTTP cache-headers) skal med i build-output, så browseren
# tvinges til at gen-tjekke bootstrap-filerne ved hver udrulning. Uden den
# bliver den gamle app ved med at blive serveret fra cachen.
cp web/vercel.json build/web/vercel.json

echo "==> Deployer til Vercel (production)..."
cd build/web
npx --yes vercel --prod
