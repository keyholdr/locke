# Developing Locke

[Build and run](../README.md#build-and-run) covers the prerequisites. To work on the core or write tests without downloading engines, start with `swift test`.

## Boundaries

| Module | Responsibility |
| --- | --- |
| [LockeCore](../Sources/LockeCore) | SQLite storage, standalone chats, project threads, coordinator, memory and context assembly. No UI or model dependencies. |
| [LockeRuntime](../Sources/LockeRuntime) | Implements the core harness contract. Owns the catalog, downloads, settings, local measurements, Keychain, search, streaming and process lifetime. |
| [Runtime](../Runtime) | Line-oriented worker for Pi, local inference and provider CLI adapters. It has no project database connection. |
| [Locke](../Sources/Locke) | SwiftUI and AppKit window, menu bar, session, onboarding and file browser. |

To build a different interface, import the two Swift libraries, create a `Library` and provide a `Harness` to `Coordinator`. Keep state changes scoped to the originating project and conversation, even if the user switches projects mid-reply. Supply a deterministic harness in unit tests.

SwiftPM builds the UI and libraries. The [bundle step](../scripts/bundle.sh) includes Node, Pi, llama.cpp, a private Python interpreter and MLX. Running the bare Swift executable skips packaging. One local engine stays warm at a time. Switching models replaces it. Local inference uses authenticated loopback. The app installs no background service.

## Build a development copy

```sh
make app CONFIG=release
codesign --verify --strict .build/Locke.app
```

The build signs the app locally. To reduce parallel compiler jobs, set `LOCKE_BUILD_JOBS=4` on the first build. The default is eight. To inspect which libraries the bundled Node binary needs, run `otool -L .build/Locke.app/Contents/Resources/Runtime/node`. Use a standalone Node distribution for a portable build.

For a separate test library, quit any running copy of Locke and build a **debug** copy. Release builds ignore `LOCKE_TEST_HOME`.

```sh
make app CONFIG=debug
LOCKE_TEST_HOME="$PWD/.build/test-profile" .build/Locke.app/Contents/MacOS/Locke
```

This redirects profile files, including model downloads. Keychain and signed-in provider tools still belong to the current macOS account. Use synthetic data and keep test profiles inside the ignored build directory.

## Verify a change

```sh
make test
swift build -c release
npm ci --prefix Runtime --ignore-scripts --omit=dev --no-audit --no-fund
node --test Runtime/gateway.test.mjs
```

The default Swift tests require no downloads, credentials or GPU. The Node tests use local loopback fixtures and a dummy key. Installing npm dependencies requires network access. [CI](../.github/workflows/checks.yml) also checks the Python bridge, shell scripts and Info.plist.

### Optional integration tests

```sh
LOCKE_MODEL="/absolute/path/to/model.gguf" make smoke
LOCKE_MODEL="/absolute/path/to/mlx-model-directory" make smoke
```

Use trusted weights on a Mac that can run them. Each smoke test builds the app, checks two short answers and interrupts a third reply. The fixture expects a model that follows a simple arithmetic instruction. Recognized, compatible catalog installations also exercise the speed test in a temporary profile.

```sh
LOCKE_TEST_DOWNLOAD=1 swift test --filter CatalogTests
make app
.build/Locke.app/Contents/Resources/Runtime/Engines/python/bin/python3 -B -s scripts/check-mlx.py
```

The opt-in catalog tests download roughly 350 MB into temporary storage. The separate MLX check caches verified metadata in `.build/catalog-metadata` and exercises prompt formatting without loading weights.

Before contributing, follow the [manual checks](../CONTRIBUTING.md). Before distributing binaries, review [third-party notices](third-party.md), signing, sandboxing and notarization. The project currently publishes source.
