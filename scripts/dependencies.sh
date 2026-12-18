#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -sm)" == "Darwin arm64" ]] || { echo "The bundled engines currently need an Apple silicon Mac." >&2; exit 1; }
vendor="$PWD/.build/vendor"
mkdir -p "$vendor"
# The first upstream revision with NemoChonk (Mistral 5) support. A static
# build keeps the bundle independent of the developer's Homebrew libraries.
revision=80ca635e13fe0baadbb82861e5937b0400ce7ba2
archive="$vendor/locke-llama-$revision.tar.gz"
src="$vendor/llama.cpp-$revision"
build="$vendor/llama-build-$revision"
if [[ ! -f "$archive" ]]; then
  curl -fL --retry 2 "https://codeload.github.com/ggml-org/llama.cpp/tar.gz/$revision" -o "$archive.partial"
  mv "$archive.partial" "$archive"
fi
echo "6b1622fbca9d5549b0ad040729dd552f242f3848568bf97575247755eddfb62d  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$vendor"
cmake -S "$src" -B "$build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF \
  -DGGML_NATIVE=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_UI=OFF \
  -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_SERVER=ON -DLLAMA_BUILD_TOOLS=ON
cmake --build "$build" --config Release --target llama-server --parallel "${LOCKE_BUILD_JOBS:-8}"
mkdir -p "$vendor/llama"
cp "$build/bin/llama-server" "$src/LICENSE" "$vendor/llama/"
npm ci --prefix Runtime --ignore-scripts --omit=dev --no-audit --no-fund
export UV_CACHE_DIR="$PWD/.build/uv-cache"
uv python install 3.12.12 --install-dir "$vendor/python" --no-bin --no-registry
uv pip install --python "$vendor/python/cpython-3.12.12-macos-aarch64-none/bin/python3" \
  --target "$vendor/mlx" --require-hashes --no-deps -r Runtime/requirements.lock
# Describe the engines that actually built this bundle, independent of file dates.
PYTHONPATH="$vendor/mlx" "$vendor/python/cpython-3.12.12-macos-aarch64-none/bin/python3" \
  -B -s - "$revision" > "$vendor/EngineVersions.json" <<'PY'
import json, sys
from importlib.metadata import version

print(json.dumps({
    "gguf": "llama.cpp@" + sys.argv[1],
    "mlx": " ".join(f"{name}@{version(name)}" for name in ("mlx", "mlx-metal", "mlx-lm")),
}))
PY
touch "$vendor/.ready"
