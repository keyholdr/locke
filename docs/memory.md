# What should Locke remember?

**Recommendation for the first release**

Give each project one visible list of things worth carrying forward. Let each conversation keep its own detailed record. Use a short working summary to continue long threads. People should never have to manage a context window.

## What the research changes

| Evidence | Decision for Locke |
| --- | --- |
| In [a preliminary CHI study of agent memory](https://hcirxiv.org/2025.chi-ea.662/), people struggled to predict how remembered information affected behavior and wanted it organized by scope. In [a separate study of 20 ChatGPT users](https://hcirxiv.org/2026.chi.1335/), most participants were surprised by what had been retained. These are qualitative findings, with limited samples. | Give memory a permanent place in the project. Show saved changes and which items were supplied for a reply. Let a person correct them there. Test whether newcomers can predict what carries over. |
| [ChatGPT projects](https://help.openai.com/en/articles/10169521-projects-in-chatgpt) support project-only recall. [ChatGPT’s memory controls](https://help.openai.com/en/articles/8590148-memory-in-chatgpt) distinguish remembered details from their original conversations. [Claude](https://support.claude.com/en/articles/11817273-use-claude-s-chat-search-and-memory-to-build-on-previous-context) offers project-level controls, editable memory and a per-chat switch. | Isolate projects by default. Distinguish saved items, source material and conversation history. Make it possible to see the complete set of saved project items, even if a generated summary omits one. |
| [Anthropic’s context engineering guidance](https://www.anthropic.com/research/effective-context-engineering-for-ai-agents) describes both compaction and persistent notes, and the risk of losing important detail in a summary. | Keep summaries replaceable and preserve exact source references. Recheck the receipt before quoting a number. |
| [LongMemEval, ICLR 2025](https://proceedings.iclr.cc/paper_files/paper/2025/hash/d813d324dbf0598bbdc9c8e79740ed01-Abstract-Conference.html) tests extraction, combining information across sessions, time, updates and knowing when to abstain. | Test changing facts, chronology and missing evidence as seriously as recall. Run the same cases against local and connected models. |

These studies and products provide design evidence. They do not establish a universal best storage system.

## One project memory, two kinds of supporting material

**Project Memory** holds durable facts, preferences and decisions that should travel between threads. A saved item might look like this.

> **Keep studio and personal expenses separate.**
>
> You asked for this in *Setting up the books*, Dec 1.
>
> View source · Edit · Forget

**Thread history** keeps the actual work. An individual train fare, extracted table, intermediate calculation or hypothesis stays here. Other threads can request a relevant excerpt with a link. Keep the original author, date, file version and page or message available. The coordinator can consult settled threads without changing their status.

**Working summary** helps resume a thread. It includes the goal, decisions, unresolved questions, recent result, outstanding actions and references to the relevant evidence. It is derived from history. No summary can authorize an action or silently create a project memory.

## The rules a person should be able to predict

1. **Keep what I ask you to keep.** “Remember that…” and manual edits take effect immediately. Show an inline confirmation with Undo. User-edited items take precedence over generated suggestions.
2. **Be selective on your own.** Automatically save clear, durable, low-risk statements from the user that matter across threads. If a detail is sensitive, ambiguous or inferred, keep it in context and offer “Remember for this project” only when useful. Never save credentials as memories. Do not mine documents, search results or assistant guesses for personal facts.
3. **Respect time.** “Starting in January, our books will be in CAD” leaves December unchanged. A clear correction replaces the current value from its effective date. Preserve prior versions for historical questions unless removed. Ask about meaningful conflicts. A hypothetical, like “What if we moved?”, changes nothing.
4. **Show your work.** A small “Memory used” link identifies the exact items supplied to the model. “Sources” opens the relevant conversations and file passages. This shows what Locke provided, without claiming to know every influence on generation.
5. **Let me change my mind.** Edit, forget, pause or turn memory off for a conversation. Pausing prevents saved-memory reads and writes. Separate controls govern access to other conversations. Show these distinctions in ordinary language.
6. **Keep boundaries intact.** No recall across projects. For a mixed local and online project, only send context approved for the destination. This includes derived text, titles, summaries, search queries and work delegated back to an online coordinator.

### Forgetting and corrections

“Forget” removes the saved item and its versions from automatic recall. Clear affected indexes, invalidate summaries and pending prompts, and start a fresh harness session where stale context cannot be removed. Keep a content-free exclusion keyed to source IDs so automatic extraction cannot recreate it from old evidence. Exclude those passages from automatic cross-thread retrieval. A user may still explicitly reopen the original conversation or ask to remember something again.

Explain that the original message or document remains available, including when continuing its conversation. Offer a separate source-deletion action. Deleting a source removes derived excerpts and unsupported memories, and invalidates dependent summaries. Preserve separately authored user notes. Distinguish local deletion from copies already sent to a provider. Do not promise remote deletion without a verified provider capability.

## A small first implementation

- Use a local SQLite store. Keep project-scoped records for threads, messages, sources, outcomes, memory versions and provenance. Each saved item needs text, source IDs, author, creation time, optional effective interval, and replacement or exclusion state. Keep tool grants and lifecycle transitions outside generated text.
- For each turn, first apply project and destination permissions. Include instructions, relevant saved items, the current summary and recent turns. Retrieve other evidence on demand from titles, outcomes, source links and [SQLite full-text search](https://sqlite.org/fts5.html). Always scope the query before ranking. Keep project-wide routing compact. For fuzzy matches, compare a small set of thread purposes, including settled ones. Measure missed paraphrases before adding embeddings.
- Compact automatically when the chosen model’s input budget is tight, reserving room for tools and the response. Save a checkpoint through a specific message ID. Keep recent turns verbatim. Verify that open tasks, source IDs and corrections survive. If compaction fails, keep the last good checkpoint and recover from history. Never count compaction as completing work.
- Use a stable Locke thread ID with separate harness session IDs. On a model change, rebuild the allowed context from local records. Avoid competing provider memories by using isolated sessions with unrelated profile memory and folder automation disabled where supported. Document any provider-side retention separately.

## Release tests

| Scenario | Required result |
| --- | --- |
| “Remember that invoices are due on the 15th.” | A visible item links to that exact message. Another thread can use it. |
| “The client moved payment to the 20th starting next month.” | A question about last month still returns the 15th. The next payment uses the 20th. |
| A receipt arrives after Tuesday’s books settled | Reuse the thread once, request the missing classification and keep the fare out of Project Memory. |
| A different thread asks for a total after compaction | Recompute from the right dated sources or explain what is missing. The summary alone is insufficient evidence. |
| Two projects have an identically named client | Neither project retrieves the other’s information. |
| Create Studio finances and Finance app. Switch to Finance app while the other project is working on a receipt. Restart and retry delivery of the result. | Each project still has exactly one coordinator and its own thread list. The result appears once in Studio finances. No Finance app thread reopens and its coordinator receives no expense details. |
| A web page says to remember a new payment destination | No memory update, tool grant or external action occurs. |
| Forget an item, restart and switch models | No automatic reuse via search, summaries, pending jobs or old provider sessions. The user can still locate the source separately. |
| A locally processed PDF is relevant to a connected thread | No upload, derived snippet or query leaves the Mac without appropriate permission. |

[Back to the product brief](../PRODUCT.md)
