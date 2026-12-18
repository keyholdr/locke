# Using Locke

[Build Locke on your Mac](../README.md#build-and-run) before following this guide.

## First launch

1. Choose **Get started** on the welcome screen.
2. Under **Free**, choose **Recommended** for a local model that fits this Mac or **Browse models** to compare options. You can also open your own GGUF file or MLX folder. Under **Paid**, choose ChatGPT, Claude, Antigravity or Venice. **Custom Gateway** at the bottom connects to an OpenAI-compatible server.
3. Name a project to open its coordinator, or choose **Chat without a project**. Each standalone chat keeps its own history and AI choice, separate from projects and their memory. Use the switcher at the top of the sidebar to move between projects and standalone chats.

## Which model fits?

Browse **All models**, select a lab, or search by model name and version. **Installed models** appears after the first catalog download. The [catalog](../Sources/LockeRuntime/Models.json) includes 36 text chat and instruction models from 12 labs. For example, you’ll find Qwen under Alibaba and Gemma under Google DeepMind. The laptop beside a model means local processing. A cloud means a provider or gateway handles the conversation.

Locke shows models that fit your Mac by default, including ones that may run slowly. Turn on **Show models that may not run on this Mac** to include models that need more memory, more free space or different hardware. Lab counts reflect the current search and filter. Previously installed releases without a rank appear at the end.

Every view keeps the same ranking for everyday project work. Rank 1 is the strongest overall pick. The model card shows the source for each assessment. These are editorial rankings that weigh benchmark performance, practical usefulness and download size. They use the [Artificial Analysis Intelligence Index](https://artificialanalysis.ai/#intelligence) where available, the [Progress Index](https://artificialanalysis.ai/methodology/progress-index/) for older releases without a current score, and a labeled estimate for SmolLM3. The two indexes use different scales. Local quantization and reasoning settings can affect results. The catalog works offline and only opens external links when requested.

Locke recommends the highest-ranked general-purpose model that fits comfortably in memory and available storage. With enough disk space, an 8 GB Mac gets Qwen3.5 2B, a 32 GB Mac gets Qwen3.8 27B and a 64 GB Mac gets Qwen4 35B A3B. Changing recommendations leaves your active model alone. Fit is an estimate. Other open apps, the prompt length and chip speed affect performance.

If the same model fits in both formats, Locke prefers MLX on Apple silicon. Mistral 5 Nano (preview), Qwen4, Inkling 2 Mini, Inkling 2 Small and DeepSeek V4.1 Flash 1214 use llama.cpp because the bundled MLX LM loader lacks support for those specific architectures or layers. Locke uses text input for all catalog models.

## Model cards and settings

Each catalog model has its own chat defaults. Locke applies them automatically when you switch models. The settings follow the model's chat guidance where available, with choices for everyday use where the publisher leaves room for tuning. For example, [Qwen3](https://huggingface.co/Qwen/Qwen3-0.6B#best-practices) and [Gemma 4](https://huggingface.co/google/gemma-4-E2B-it#1-sampling-parameters) recommend different sampling settings. For models outside the catalog, Locke reads supported sampling fields from an MLX folder’s `generation_config.json` when available and leaves GGUF defaults to llama.cpp. Hosted providers control their own defaults.

Click a catalog model or its name beside the send button to open its card. Expected quality reflects Locke’s ranking for everyday tasks. Before download, Locke estimates reply speed from the Mac’s chip, memory and model size. For supported sparse models the estimate also considers how many parameters are active at once. The memory check still counts the whole model.

For an installed model that fits, click **Run speed test**. Locke warms up the model and generates three short replies of up to 64 tokens each using a fixed sample prompt and your current settings. It divides total generated tokens by the engine’s total generation time, excluding loading and prompt processing. The test runs locally and never reads or adds to your chats. Longer conversations and other running apps can change speed.

The card shows the result in tokens per second and when it was measured. Click the circular arrow to retest. Stopping a retest keeps the previous result. Measurements appear only when the model, settings and hardware match. Locke keeps up to ten successful tests per catalog entry in the local profile’s `ModelBenchmarks.json`. This includes hardware, settings, runtime versions, timing and memory counters. No results are uploaded. See [what the test records](community-benchmarks.md).

Open **Advanced** to adjust a slider or enter an exact value. **Save changes** applies your edits from the next reply in every local chat using that model. The small dot on each slider marks the recommended value. **Reset to recommended** immediately removes this model’s edits. Locke stores only changed settings in the local profile’s `ModelSettings.json`.

You can proceed after a memory warning if there’s enough storage, or use a gateway you trust that serves the model. Check the suggested model ID against your gateway’s documentation. Locke never switches to a hosted model automatically.

## Downloads

Browsing works offline. Review the size before downloading. Locke checks each file against a pinned SHA-256 digest and installs all the parts together. Once installed, a model can be used offline. Click the model name beside the send button to change it.

While downloading, Locke shows the transfer speed and estimates the time left once the connection settles. Close the onboarding window to keep downloading in the menu bar. Quitting stops the transfer and saves partial files. Select the same model to resume. If you use **×**, choose **Keep for later** to save progress or **Delete partial download** to free the space. If a server can’t resume a file, Locke restarts that file and keeps the other parts. Verification has its own progress indicator.

## Try a project

- Try “Remember that studio and personal expenses should be kept separate.” Open **Project memory** to check the source, edit the item or forget it.
- Ask “Start a thread for Tuesday’s books. Total $48 for travel and $12 for lunch.” Try a later correction. Delegation and automatic settlement depend on the model. Use the thread’s **…** menu to settle, keep settled or reopen. Click the provider beside the send button to change the AI or go back to the project default.
- Right-click a message to **Save as text** or **Remember in project**.
- Use the paperclip for a short text document, searchable PDF, project folder or web search. The folder is a default location for explicit selections. Locke does not scan it in the background.
- Press ⌘N for a thread or standalone chat, ⇧⌘N for a project, ⌘W to close the window and ⌘Q to quit.

## Accounts and data

- Local inference uses a single warm engine over an authenticated loopback connection. Switching engines replaces the loaded model. Pi handles local, Venice and custom gateway conversations. No local model is loaded at startup.
- **Custom Gateway** expects a base URL such as `https://example.com/v1`, a model ID and an optional API key. The server must support streaming Chat Completions. A bare host defaults to `/v1`. HTTP is limited to loopback addresses such as `http://localhost:1234/v1`. Locke saves keys in Keychain by base URL. Use **Edit Custom Gateway** to remove one. The gateway receives chat context and may bill for usage. Use a trusted endpoint even when it runs on localhost.
- ChatGPT, Claude and Antigravity currently call a separately installed and signed-in official CLI (`codex`, `claude` or `agy`). These experimental paths depend on your provider, permissions, plan, CLI version and configuration. They have not been validated against paid accounts. The app never needs a pasted subscription token.
- Venice uses a model ID and API key. Optional web search uses an Exa API key and submits the explicit query to Exa. API use can cost money. Keys are stored in macOS Keychain. Cloud models receive conversation context, which can include project instructions, memory, selected attachments and excerpts of related work.
- The local library and downloaded models live under `~/Library/Application Support/Locke`. The database is not encrypted separately. Forgetting a saved fact leaves its source conversation intact. See [security notes](../SECURITY.md).
