# Models, accounts and tools

Integration research for the first macOS release, reviewed December 17, 2026. These are documented paths and proposed tests. No provider integration, redistribution right or hardware configuration has been validated in a Locke build yet.

## What the person chooses

**On this Mac · Free** downloads a recommended open-weight model once. The project can then work offline. Online search is a separate choice.

**Connect an account** shows the four launch providers. Explain what is included in a plan, what costs extra, and who receives the data. Show a connection as ready only after a small, disclosed test succeeds. Never switch providers, upload a local conversation or fall back to metered billing silently.

## How to connect

| Choice | Proposed integration | What to verify before shipping |
| --- | --- | --- |
| ChatGPT / OpenAI | Use [Sign in with ChatGPT for open-source clients](https://developers.openai.com/siwc/quickstart) and the [Codex app-server integration](https://developers.openai.com/siwc/token-sharing-open-source/codex-app-server). Ask eligible users for plan usage separately from identity. Support a user’s [OpenAI API key](https://developers.openai.com/codex/auth/) as an explicitly metered alternative through Codex. | Register the client correctly, check granted scopes and complete a real turn. Test revoked access and account limits. The [preview constraints](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) affect tools and history. Do not assume every model in the catalog is available or that hosted file search and code execution are included. |
| Claude / Anthropic | Offer **Open Claude Code**. Let users authenticate in Anthropic’s own unmodified binary, retaining all native sign-in methods. [Anthropic’s product and authentication conditions](https://code.claude.com/docs/en/legal-and-compliance) distinguish running that binary from a third-party app offering Claude.ai login. For a user’s Anthropic API key, use the [Claude Agent SDK](https://code.claude.com/docs/en/agent-sdk/overview). | Check applicable Commercial Terms, distribution and the exact unattended coordination flow with Anthropic. Approval for third-party Claude.ai login or routing plan usage through Locke cannot be assumed from permission to run the binary. Never read session cookies or collect subscription tokens. Until confirmed, describe API billing and native Claude Code access separately. |
| Google / Antigravity | Launch the unmodified CLI through [`agy acp`](https://antigravity.google/docs/cli/acp/) and let Antigravity handle account authentication. [Google’s terms](https://antigravity.google/terms/) expressly describe third-party interfaces and subagent use through supported interfaces. | Test installation, sign-in, account entitlement, approvals, cancellation and resume. Preserve the official agent loop. Never extract OAuth tokens or turn the harness into a raw model endpoint for Pi. |
| Venice | Connect an inference-only API key to [Venice’s OpenAI-compatible API](https://docs.venice.ai/getting-started/quick-start) via a [Pi custom provider](https://docs.pi.dev/latest/custom-provider). Explain where to [create the key](https://learn.venice.ai/guides/getting-started-with-the-venice-api-staking-keys-and-pricing). | Paid plans can include API credits. Show that usage consumes credits and handle an exhausted balance. Verify tool calls and streaming on the offered models. Do not advertise unlimited access or assume consumer OAuth. |

Bundle the adapters and guide users through any required official installation or sign-in. Prefer a verified provider installer where redistribution has not been cleared. Keep app-managed secrets in the macOS Keychain and provider-owned sign-ins with their harness. Scrub logs and give child processes only the credentials they require.

## Local models

- Bundle [llama.cpp](https://github.com/ggml-org/llama.cpp) for GGUF and [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm) for supported Apple silicon configurations. The model weights are downloaded separately. Check each weight license, version and checksum before adding it to a curated catalog.
- Embed the [Pi SDK](https://docs.pi.dev/latest/sdk) as the agent layer. Pi documents [llama.cpp integration](https://docs.pi.dev/latest/models). Prototype a local adapter for MLX with equivalent streaming, cancellation, structured tool calls and errors. Keep inference private to the app with an authenticated local channel. A compatible streaming API alone does not establish reliable tool use.
- Measure real machines by chip, available memory, memory pressure and disk space. Compare candidate models on first response time, sustained use, context size, receipt extraction, function calls, safe abstention and correct thread reuse. Include limited-memory Macs. Prefer the smallest model that meets the quality bar on each tier. Publish the measurements before naming a default or a minimum Mac.
- Default to one loaded model at a time on constrained machines. Queue work across threads, share loaded weights and keep conversations isolated. Make model changes cancellable. A thread’s own model setting does not require an always-running process.

## One project, different harnesses

The project service owns thread IDs, decisions and source references. Each adapter maps a thread to a provider session and exposes capabilities, authentication status, model choices, start, resume, cancel, approvals, streamed output, tool results, usage and failure. Require an explicit terminal outcome. Deduplicate effects after interruptions. Keep the full event stream available for inspection while the app presents a short human-readable outcome.

Let the coordinator request a handoff with a purpose, relevant references and completion criteria. The project service applies the destination’s access policy before the adapter receives anything. Check the return path too. A local result can contain private information that an online coordinator is not entitled to read.

## Tool boundary

[Pi’s security guidance](https://docs.pi.dev/latest/security) explains that commands can inherit the launching account’s privileges. Treat model output, downloaded files, web pages and folder configuration as untrusted inputs. Explicitly register the tool set, avoid automatic loading of project scripts and extensions, and enforce restrictions outside the model process.

- **Documents and folders.** Parse locally, retain page references, and use [user-selected macOS access](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox). Scope writes separately. Enforce boundaries through filesystem isolation as well as path checks. Test symlinks, revocation, external modifications and recovery from partial writes.
- **Web.** Show the proposed query and destination when permission is needed. [Exa Search](https://exa.ai/docs/reference/search) takes an API key. For development, use a locally configured key. For distribution, decide between a user-supplied key, a separately funded service with limits, or an alternate free search path. Never ship a shared secret in the open-source client. Keep source URLs and treat page instructions as data.
- **Files, code and external tools.** Preview edits and provide recovery for writes. Isolate arbitrary commands and tool processes with limited files, network, execution time and credentials. Let the user stop work. Test each harness’s native tools for bypasses. If containment cannot be enforced for a capability, disable that capability and explain why.

## Proof before release

Use a clean Mac without development tools. Run the same [Tuesday scenario](../PRODUCT.md) through each connection. Test installation, first use, an interrupted turn, a denied action, account revocation, exhausted credits and a model switch. Verify that local mode runs without network connectivity after setup, and that a local-only document never appears in outgoing queries, logs or handoffs. Recheck provider conditions and packaging rights before shipping.
