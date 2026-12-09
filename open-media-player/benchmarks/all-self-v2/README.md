# OMP All Self rebuild — isolated stage 1

Scope: Open Media Player only. No Codex, no API requirement, no change to main or the live self-optimize runner. Existing All Self app remains installed. This branch is not a deployment.

## Checkpoint
- GitHub: checkpoint/omp-before-all-self-rebuild-20261209-840f42b7 (840f42b7e3ab5584fa7891d35da981d0192e07c4).
- Local checkpoint required before migration: OMP BenchmarkSelfOptimize, AllSelfOptimize, app bundle, related LaunchAgents, OMP-Mouse, and any local source tree. Preserve sealed payloads, receipts, ACK ledger, local state and user drafts. Do not upload raw local state or browser profiles.
- Do not remove legacy components until the new transport passes acceptance.

## Design
1. Existing benchmark produces immutable report. New coordinator owns queue, journal and recovery. SQLite WAL with FULL sync; exact marker and two hashes (payload bytes and GitHub evidence).
2. Single sender per machine; share existing chrome-delivery.lock during migration. Stop legacy sender before enabling new sender; independent watchdog must not spawn a second instance.
3. Browser adapter must observe correct project, current chat, composer and attachments before mutation. Prefer semantic accessibility/DOM observations; never use fixed coordinates alone. Preserve foreign drafts by moving to a verified new chat; never clear them. Chat full triggers new chat in the same verified project. No quota bypass.
4. Persist submit intent before sending. On crash or ambiguous response, reconcile exact marker, message/attachment and GitHub ACK before another send. Retry only when no-send is positively verified, or an explicit same-report recovery policy can be proved safe. Do not repeat benchmark merely to recover transport.
5. Temporary errors retry after 180 seconds; check HEAD and positive observations immediately. Login/security challenges, unavailable quota or missing permissions remain pending until available; no false completion. ACK is receipt, not optimization completion. A terminal/functional HEAD completes one report only, not the optimization program.
6. Keep optimization running until all verified gates pass; NO_CHANGE/BLOCKED must retain evidence and trigger a new safe strategy or a pending prerequisite, not a false success.
7. Watchdog via LaunchAgent only after app source and actual launch contract are identified; avoid user-session interference and preserve manual stop controls.

## Current implementation
queue_core.py is a standalone, inactive state machine and SQLite journal. It does not send, start/stop processes, read Chrome, migrate existing journals or verify GitHub independently. An adapter must independently verify evidence, not just pass a string. Run python3 queue_core.py --selftest for synthetic queue tests; not a live delivery test.

## Migration and acceptance
- Locate actual All Self app source/build and interface. Inventory current local state; copy and verify checkpoint with writers paused.
- Implement import/reconciliation of legacy transactions and exact ACK/evidence hash handling. Legacy reports without embedded evidence hash need explicit verified migration, not silent rejection or deletion.
- Implement read-only browser observation, then controlled sender with exclusive lock and persisted intent. Test empty composer, foreign draft/attachment, full chat, login/quota, disconnected browser, unknown submit, process restart, new HEAD and concurrent runner.
- Fault-injection tests must include crash before/after intent and send, stale UI, duplicate marker and corrupted payload.
- Require ten consecutive real deliveries without duplicate, wrong project, or lost draft. Synthetic tests do not count. Verify exact GitHub receipt and outcome; benchmark on macOS before cutover.
- Cutover is explicit and reversible; keep old branch and local snapshot. No other runner/repo changes.
