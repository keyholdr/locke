# Community speed estimates

**Status · proposal.** Locke v0 runs speed tests on demand and saves the results on the Mac. There is no contribution endpoint, analytics event, background upload or community download. Opening a model card works offline.

The goal is to answer “How fast will this model reply on a Mac like mine?” before someone spends time and disk space downloading it. Everyone should be able to read an estimate without contributing.

## What ships today

**Workload 1.** The [worker](../Runtime/worker.mjs) runs a fixed, synthetic writing prompt directly against the same local engine used for chat. It warms up once with an eight-token limit, then measures three replies capped at 64 tokens each. Each must produce at least 16 tokens with a positive, finite decode time. The result is `1,000 × sum(generated tokens) / sum(decode milliseconds)`. Load time and prompt evaluation are excluded. A cancelled or incomplete test leaves earlier results intact.

[ModelBenchmark](../Sources/LockeRuntime/ModelBenchmark.swift) and [BenchmarkDetails](../Sources/LockeRuntime/BenchmarkDetails.swift) write `ModelBenchmarks.json` in the local profile. Schema 2 keeps the last ten successful tests per catalog repository, oldest first. The card uses the newest valid result matching the local context. The original single-result format migrates on the next successful save. Missing historical fields stay absent. An unreadable or newer archive is preserved. Quit Locke and remove this one file to clear the history.

| Local record | Meaning |
| --- | --- |
| Model | Conversion repository, upstream ID when available, pinned revision, quantization, total file bytes and a digest of the catalog file set. The digest hashes the sorted SHA-256 strings joined by newlines. It identifies the expected files without reading the weights again. |
| Engine and settings | GGUF or MLX, bundled llama.cpp commit or MLX package versions, app version when bundled, workload version, effective sampling values and whether they matched the catalog defaults. |
| Mac | Chip, CPU and GPU core counts, physical memory, macOS version, initial Low Power Mode and thermal state at the start and end. Unavailable observations are omitted. |
| Measurements | Per pass, generated tokens and decode milliseconds. When reported, full input tokens, tokens actually evaluated, prompt processing milliseconds, process footprint bytes and MLX allocator peak bytes. |
| Local cache | Measurement time and modification dates for the engine installation and model. File dates help invalidate a local result after reinstalling. |

Locke samples the inference process’s physical footprint after each pass. This includes engine overhead and can miss transient allocations. The MLX allocator peak is measured separately after resetting its counter for each pass. Keep those metrics separate. A cached prompt can require very little evaluation. Prompt processing time does not measure time to first visible text. This short workload says little about long-context speed or answer quality.

The worker passes a process ID transiently to the host for the memory reading. The file contains no process ID, prompt text, generated text, chat or project identifier, hostname, serial number, account, key or local file path. Treat the file as private anyway. Exact hardware details and timestamps can be identifying.

## Proposed model card

1. Prefer a matching result from this Mac. Keep **Run speed test** available after installation.
2. Otherwise show a recent estimate for the exact model build and a matching class of Macs. An illustrative card could read **About 38 tokens/s on similar Macs** with **Usually 32–44 · 18 contributions** in the details.
3. When data is missing, stale or too sparse, keep the current hardware estimate. Keep memory and storage warnings visible even if a model runs quickly elsewhere.

Download one small, versioned snapshot of public summaries, cache it with an ETag and match locally. Ship a baseline snapshot with a future release so first launch can work offline. Make refresh optional and independent of sharing. Never send a request per model, hardware profile or search. An offline or failed refresh must leave onboarding and chat usable.

## Proposed contribution flow

After a successful test, offer **Share this result** as a separate action. Show the destination, every outgoing field, the retention period and how to withdraw. Require confirmation for each submission. No account, automatic sharing, preselected checkbox or retroactive upload. Previously saved results stay local. Require a new compatible test before sharing.

Use a separate, strictly validated request type. Never transmit the local archive. Include only a known catalog artifact ID, engine build, workload and default-settings profile IDs, chip class, GPU core count, memory tier, OS major version and the three sets of generation counters. Optionally include rounded footprint samples if disclosed. Compute rates again on the server. Exclude raw settings, precise dates, file metadata and all free-form text. Explain that the service sees a network address when contacted. Minimize access logs and keep abuse controls separate from results.

Start with complete tests using known recommended settings and normal power and thermal conditions. A local result remains useful even if it is ineligible. Version the workload when the prompt, token limits, warm-up, reasoning mode, caching policy or timing semantics change. Version storage separately.

## Proposed service

Keep a small, separately deployable open-source service with PostgreSQL. Allow forks to configure their own service or omit it. The desktop app must run without it.

| Operation | Contract |
| --- | --- |
| `GET /v1/estimates` | Cacheable, compressed aggregate snapshot with schema version, publication date, class keys, sample counts and percentiles. No individual records. |
| `POST /v1/results` | Accept only allowlisted fields and pinned builds. Check ranges, sample count, lengths and timing consistency. Return an opaque receipt and deletion secret. |
| `DELETE /v1/results/{receipt}` | Require the secret, delete the contribution and recompute affected summaries. Remove a summary if it falls below the minimum. |

Give each contributing installation a random token scoped to one comparison group. A retry or retest replaces its earlier contribution in that group. Keep receipts and secrets in Keychain and only digests on the server. No cross-model device ID. Use request limits, replay protection and anomaly checks. A token is a duplicate control, not proof of a unique Mac.

Group by artifact, engine build, workload, settings profile, chip variant, GPU cores, memory tier and OS major. Keep MLX and llama.cpp separate. Reject invalid samples, quarantine suspicious clusters and inspect outliers using robust statistics. Start with a rolling 90-day window. Publish the median and 25th–75th percentiles only after at least five distinct accepted contributions remain. Report the count and freshness. Avoid extrapolation across unmatched machines. Label all figures as community estimates.

Before launch, test suppression, retries, deletion, expiry, stale caches and malformed uploads. Publish the retention and logging policy, including backup expiry and the limits of withdrawal from already downloaded summaries. Review small-group privacy and abuse resistance before enabling either network path.
