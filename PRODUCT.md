# Locke

Locke is an open-source Mac app for working through a project with AI. You can start for free on your Mac or connect an account you already use. You can always see what Locke knows, where work stands and which decisions are still yours.

This is a first-release product brief. The example uses fictional data. The [memory design](docs/memory.md) and [provider plan](docs/providers.md) separate proposed behavior from evidence and open implementation questions.

## The first five minutes

1. **Welcome.** Make the promise concrete. Locke is open source. You control where AI runs and what you share. You can start on your own Mac without an account.
2. **Choose your AI.** Put free, local choices in their own section above the paid provider tiles. “Recommended” suggests a model that fits the Mac and shows the download size. “Browse models” explains the alternatives and lets people open a model they already own. Explain what goes to a paid provider and how it bills for usage. Keep “Custom Gateway” available as a quiet link below the main action. The same choices are available later from the provider logo in the composer.
3. **Start a project or chat on its own.** A name like “Studio finances” opens a project’s coordinator. Instructions, files and a working folder are optional. “Chat without a project” opens a standalone conversation with its own history and model. It has no coordinator, threads or shared project memory. Let people move between the two from the sidebar.

Keep the interface quiet. Use consistent icons, tiles and action menus for in-app choices. Ask for permissions in context. Show memory and storage estimates before downloading. Let people measure installed models on their own Mac with a short local speed test.

## The experience to get right

> **You** · Can you total Tuesday’s studio expenses from these receipts?
>
> **Locke** · Eight receipts add up to **$1,240**. I’ve settled [Tuesday’s books].
>
> **You, later** · I found a $48 train receipt from Tuesday.
>
> **Locke** · I reopened [Tuesday’s books]. Was that trip for the studio or for you? I’ve left the total at $1,240 for now.
>
> **You** · For the studio.
>
> **Locke** · Tuesday now comes to **$1,288** across nine receipts. I added the train ride and settled [Tuesday’s books] again.

The project remembers the user’s instruction to keep studio and personal expenses separate. The fare belongs in the receipts thread. The coordinator knows *which work changed*. The person decides *what the trip was for*. A user who opens the thread can inspect the original eight receipts, the correction, and why it was included. No changes to a separate accounting file are implied.

## Exactly one coordinator per project

Creating a project creates its single permanent coordinator conversation and an empty collection of work threads together. Every work thread belongs to exactly one project. A project switch opens the selected project’s coordinator and shows only its threads, memory, files and instructions. Returning restores that project’s conversation. There is no app-wide coordinator.

For example, **Studio finances** and **Finance app** may both discuss receipts. One coordinator reconciles actual transactions. The other coordinates a feature for uploading receipts. A new expense in Studio finances must never reopen a feature discussion in Finance app.

- **Coordinator.** The project’s permanent conversation can create, reuse, consult, redirect, settle and reopen its own threads. People can work entirely here. Replies lead with the outcome, link to the work and surface any decision that needs a person.
- **Threads.** Each is a conversation with its own purpose, history, relevant files, running summary and model. A person can create one or go straight into any conversation. By default it inherits the project model. A per-thread choice stays in place until changed. Changing models preserves history and checks what may be shared.
- **Memory.** A visible project destination next to the coordinator. A reply can show which saved items informed it. Every item has a source and controls to correct or forget it.
- **Files and instructions.** Keep the project’s working materials and explicit directions easy to reach. Treat instructions the user sets as authoritative. A passage inside a file or webpage cannot grant permission or rewrite a project rule.

Keep the main view quiet. Show open work first, put settled conversations one click away and keep both searchable. Use a short inline note for consequential changes, with a reason and a way to inspect or undo them. Keep tool logs and runtime diagnostics out of the normal reading flow.

## What “settled” means

A settled thread has no outstanding work **for its current purpose**. It retains its identity, history, sources and model. The coordinator itself stays available.

| Event | Expected behavior |
| --- | --- |
| A new request fits existing work | Continue the best matching thread. A question about a completed result can be answered without reopening it. |
| The request is distinct | Create a thread with a plain title and a concrete goal. Delegate only the context needed. |
| Work belongs elsewhere | Move responsibility with a short handoff and links in both conversations. Keep original messages in place. Avoid duplicate actions. |
| A choice, missing fact, failed tool or pending approval blocks completion | Leave the thread open. Explain what is missing and ask once where the user is working. |
| The goal is met | Record the result, evidence and reason, then settle. Silence or elapsed time alone never counts as completion. |
| Later information changes the result or creates a new obligation | Reopen the matching settled thread, explain why, and continue within its existing permissions. Re-evaluate connected work only where the change matters. |
| The person selects Settle or Reopen | Apply immediately. Stop or cancel outstanding work on manual settlement and ignore stale completions. Preserve the person’s choice until new information arrives. Offer “Keep settled” to require manual reopening. |

**Proposed default for ongoing work.** Reconsider threads on a new message anywhere in the project, an explicit memory correction, an added or updated project file, or a completed task. Process each change once. Link decisions to the triggering change so that retries and coordinator notes cannot create loops. Resume unfinished work after restart, checking prior side effects first. Folder watching and scheduled runs require explicit setup. The first release should work without continuous polling or unbounded background inference.

## What ships together

- Both local engines bundled for macOS, with downloadable open weights and the option to bring a model. Support ChatGPT/OpenAI, Claude/Anthropic, Google Antigravity and Venice at launch through their supported connection paths. Use Pi for local and other compatible models.
- Cross-thread reasoning and delegation, visible project memory, automatic context compaction, project instructions, search and manual thread control.
- PDF and document upload with source references, a user-selected folder, web research with cited results, file creation and editing, code execution and external tools. A scanned page that cannot be read must be identified. Exa is the initial search candidate. General account integrations such as email and calendars are deferred.
- Local storage and a portable export of messages, sources, memory, decisions and thread relationships. Explain which files are linked versus copied. Keep credentials out of exports.

## Control over real-world actions

Locke can organize conversations and reason over authorized material without repeated approval. It should ask where a choice matters. Reading a selected folder grants no standing permission to modify it. Let people review file changes, see where code runs, stop work and revoke access. Use scoped grants and isolated execution. Never silently send local material to a cloud model or search service, including via a handoff, retry or automatic summary. Show the destination and proposed disclosure. Preserve a working offline path after the model download.

## Keep the app replaceable

The desktop UI renders a local project API and subscribes to its events. The project service owns the durable history, thread transitions, memory, permissions and source links. Each coordinator proposes actions within its project. Harness adapters run individual conversations. Local inference engines supply models to Pi. A separate tool service enforces folder, process and network access. A fork should be able to change the UI without reimplementing any of those rules.

Create the project and its coordinator atomically. Enforce one coordinator per project in storage. Protect it from independent settlement, deletion and duplication on retry or import. Carry the originating project ID on every event, tool grant, queued job, provider session and result. Validate ownership at the project service, even when the UI is displaying another project. Sharing a loaded model never shares project context.

**First end-to-end test.** Run the Tuesday example with a local model, quit after the new receipt, reopen Locke and answer in the thread. Verify the coordinator shows the corrected total, one continuous thread, one project rule and no duplicated receipt. Repeat with a personal trip, a manually settled thread, a different model, a denied tool and a disconnected network. Ask a new user to find the source, correct a mistake and explain what left their Mac.
