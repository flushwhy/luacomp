# LuaComp Research Mode and Data Sharing

This document defines the proposed consent and data boundaries for compiler-side research telemetry. It is a design contract for implementation, not a claim that telemetry or a collection service exists today.

## The three modes

| Mode | Compiler instrumentation | Local storage | Network upload |
| --- | --- | --- | --- |
| Normal | No research instrumentation | No telemetry records | Never |
| Local research | Enabled for the research session | User-controlled local dataset | Never |
| Shared research | Enabled for the research session | Local queue/export as needed | Only after explicit programme enrollment |

Research mode is intentionally explicit. A user who invokes a research build is choosing to participate in local data collection for that session. It must not silently enroll them in remote sharing.

Shared research is a separate, affirmative choice. The user must review and accept the current data-sharing notice before any upload can occur.

## Meaning of "research mode"

A research build enables the compiler observations required by the selected experiment. It should fail clearly if required instrumentation cannot be enabled; it must not silently run an incomplete experiment and label it complete.

Research mode does not:
- change Lua semantics or bypass optimization guards;
- require a network connection;
- require a user account;
- automatically upload data;
- enable itself during an ordinary build;
- make the compiler unusable when sharing is disabled.

The first implementation should support local research mode before remote sharing exists.

## Consent and sharing agreement

The shared-research enrollment flow must show a readable notice before the first upload. The notice must identify:

1. The purpose of collection: improving and researching LuaComp compiler behaviour.
2. The exact event categories and fields collected.
3. The endpoint/operator receiving the data.
4. Whether data is public, private, or shared with named research collaborators.
5. Retention and deletion practices.
6. Whether and how users can withdraw.
7. The current notice version and a link to the full policy.

Consent is versioned. If the categories, recipient, purpose, or retention terms materially change, require renewed consent before sending data under the new terms.

Store a local consent record containing the notice version, acceptance time, and sharing state. Do not use a machine fingerprint or account identity as the consent identifier.

Users can disable sharing at any time. Disabling sharing stops future uploads. Provide a way to delete queued, unsent events locally. If server-side deletion is supported, explain how to request deletion of previously uploaded records; do not promise deletion until the service can actually perform it.

## Initial shared-event allowlist

Start with a small allowlist. Every event must be schema-validated before it is queued or sent.

Allowed initial fields:
- Telemetry schema and event version.
- LuaComp release version and, where available, source revision.
- Operating system family and CPU architecture.
- LLVM/clang major version and selected backend identifier.
- Lua dialect and explicitly supported build-mode flags.
- Compilation duration and coarse resource measurements.
- Aggregate counts of optimization candidates, selections, fast-path hits, and fallbacks.
- Categorized compiler outcome and stable diagnostic code.
- Research experiment identifier from a built-in or user-selected public experiment list.

Do not upload raw command lines. Represent supported options as named, allowlisted fields.

## Explicitly excluded data

Never collect or upload:
- Lua source, generated LLVM IR, binaries, or program output.
- File names, directory paths, usernames, home directories, or machine names.
- Repository URLs, project names, or source digests.
- Environment variable values.
- Arbitrary command-line arguments.
- Secrets, credentials, access tokens, or private keys.
- Raw compiler error text that could contain source snippets or paths.
- Stable hardware identifiers, advertising identifiers, or a persistent cross-project user ID.

Do not treat hashing a path, source file, or repository URL as anonymization. Those values remain excluded.

The collector should construct events from typed fields, not serialize arbitrary compiler state and attempt to scrub it afterwards.

## Network and failure behaviour

- Normal builds perform no telemetry network activity.
- Local research mode performs no telemetry network activity.
- Shared mode sends only allowlisted, validated events after consent.
- Uploads are asynchronous and must never block or fail a compilation.
- Network errors must not change the compiler exit status or build output.
- Use bounded queues and payload sizes. Drop or retain locally according to a documented policy; never grow storage without a limit.
- Use HTTPS and avoid putting participant identifiers or event data in URLs.
- Do not bundle an endpoint until its operator, privacy notice, retention, access controls, and deletion process are defined.
- No third-party analytics SDK in the compiler.

## Local data controls

Provide commands with clear, predictable effects. Proposed interface:

```text
luacomp research status
luacomp research export
luacomp research clear
luacomp telemetry status
luacomp telemetry join
luacomp telemetry disable
```

- `research status` explains the active mode and what is being collected.
- `research export` exports the local research dataset to a user-chosen file.
- `research clear` removes locally queued research records after confirmation.
- `telemetry status` shows whether remote sharing is enabled and which notice version was accepted.
- `telemetry join` displays the current sharing notice and requires affirmative acceptance.
- `telemetry disable` immediately stops future uploads and offers to clear unsent records.

Exact command names can change during CLI design, but the separation between local research and remote sharing must remain.

## Implementation sequence

1. Add a typed event schema and allowlist, with unit tests for rejected fields.
2. Add explicit research-mode selection and prove normal builds emit no events.
3. Add local JSONL collection, export, bounded storage, and clear controls.
4. Add the consent notice and versioned local consent state.
5. Choose and document the receiving service, access policy, retention, and deletion process.
6. Only then implement HTTPS batching and upload, with tests for disabled, unconsented, revoked, offline, and malformed-event cases.
7. Add cross-platform coverage for Windows/MSVC, Linux, and macOS.

Do not combine the local collector and network transport into one subsystem. The collector should work with no network code present, and the uploader should only accept validated events from the collector.

## Research data quality

Telemetry is observational data, not controlled benchmark ground truth. Participants self-select, workloads differ, and machine environments vary. Keep telemetry datasets separate from benchmark labels. Use telemetry to discover patterns and candidate hypotheses; validate performance claims with reproducible, controlled experiments.

## Release gate

Remote sharing is not ready to ship until:
- the public notice matches the actual event schema;
- event validation rejects unknown and sensitive fields;
- normal and local-only builds are proven network-silent;
- consent and withdrawal paths are tested;
- uploads are bounded, asynchronous, and fail-open for compilation;
- the receiving service has documented access, retention, and deletion controls;
- Windows/MSVC, Linux, and macOS tests pass.
