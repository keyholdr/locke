<p align="center">
  <img src="docs/images/locke.png" width="104" height="104" alt="">
</p>
<h1 align="center">Locke</h1>

<p align="center">
  An open-source AI workspace for your Mac.<br>
  Run a model locally, keep your projects separate, and decide what Locke remembers.
</p>

<p align="center">
  <a href="#build-and-run">Build and run</a> ·
  <a href="docs/guide.md">User guide</a> ·
  <a href="docs/development.md">Architecture and tests</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

**v0.1.0 · Developer preview for Apple silicon.** This is a source release. You can build and sign the app locally. A notarized installer is still ahead.

![Locke’s coordinator discussing café names, with project memory and four threads in the sidebar](docs/images/project.png)

*An example project with a fictional conversation.*

## What you can do

- **Start on your Mac.** No account or subscription is required for local chat. Locke recommends a model that fits your Mac. Compare alternatives, review the download size or open your own GGUF file or MLX folder.
- **Organize a project.** Each project has one coordinator. Give a piece of work its own thread, return to it later, or let the coordinator pick it back up. You can also chat without a project.
- **See what Locke remembers.** Open project memory to inspect a saved fact, follow it back to its source, correct it or forget it.
- **Measure reply speed.** Run a short test on an installed model to see tokens per second on your Mac. Adjust that model’s settings or restore the recommended defaults.

## Build and run

Use an Apple silicon Mac running macOS 14 or later. Install Xcode with Swift 6, CMake, [Node.js](https://nodejs.org/) 22.19 or later with npm, and [uv](https://docs.astral.sh/uv/). Use a standalone Node binary without dependencies on Homebrew libraries.

```sh
git clone https://github.com/keyholdr/locke.git
cd locke
make run
```

The first build needs internet access, several GB of free disk space and time to compile llama.cpp. It bundles both local engines. Model weights download separately after you choose a model. For an optimized build, run `make app CONFIG=release` and open `.build/Locke.app`.

Choose **Free** to run locally. Start a project or choose **Chat without a project**. Close the window to leave Locke in the menu bar. Choose **Quit Locke** or press ⌘Q to stop the app and its engines.

## Your data

Local chat and speed tests work offline once the model is installed. Locke stores chats, project memory, settings and results under `~/Library/Application Support/Locke`. The database has no separate encryption. The development app runs with your macOS account’s permissions.

Choosing a hosted provider or custom gateway sends conversation context to that service. Optional web search sends the query to Exa. Connected services may charge for use. Read the [account and data guide](docs/guide.md#accounts-and-data) and [security notes](SECURITY.md).

## Build on Locke

The SwiftUI app, conversation logic and model runtime are separate. You can reuse the [Swift libraries](Package.swift) in another interface or implement a different model harness. For a quick check without downloading weights, run `make test`.

| I want to… | Start here |
| --- | --- |
| Try a project, import a model or connect an account | [User guide](docs/guide.md) |
| Change the UI, runtime or conversation logic | [Architecture and tests](docs/development.md) |
| Update the model catalog or dependency pins | [Third-party components](docs/third-party.md) |
| Understand the design and future plans | [Product brief](PRODUCT.md) · [Memory](docs/memory.md) · [Community benchmarks](docs/community-benchmarks.md) |
| Submit a change or report an issue | [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) |

This preview supports short text and searchable PDF excerpts, explicit project memory and one level of delegation. Automatic handoffs depend on the model. General-purpose code execution, OCR and background folder monitoring are outside this release. Official provider integrations require separate CLI setup and remain experimental.

## License

Locke’s source is available under the [MIT license](LICENSE). Third-party software, artwork and model weights retain their [own terms](docs/third-party.md).
