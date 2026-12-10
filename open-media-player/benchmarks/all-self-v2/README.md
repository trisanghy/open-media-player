# All Self V2 — OMP only

Status: 2.0.0-dev.1, isolated queue prototype. No live cutover, no Codex, no API required for this phase.
Checkpoint: checkpoint/omp-self-optimize-before-all-self-rebuild-20261209 (840f42b7e3ab5584fa7891d35da981d0192e07c4).

## Design
- Preserve existing benchmark, app source, signing identity, reports, thresholds, ACK ledger and original launcher until acceptance. Only the OMP self-optimize branch is in scope.
- Separate benchmark-only worker, durable controller, one delivery adapter and independent watchdog. No browser access from a benchmark worker. One exclusive owner of the delivery lock and existing OMP benchmark lock; never run the old and new controllers together.
- Import sanitized evidence without modifying its bytes; SHA256 deduplication, SQLite WAL, atomic transitions and journal. Preserve original marker/evidence SHA when reconciling preexisting transactions; a raw report digest is not an ACK evidence hash.
- A crash during submit becomes VERIFY_DELIVERY, not another send. Reconcile visible marker and exact GitHub receipt first. Retry confirmed transient non-delivery after 180 seconds; react immediately to verified relevant changes. Unknown send status, user draft, login, consent, quota and security prompts are distinct states. Never clear a user draft or bypass usage/access controls. Preserve reports across waits.
- A functional result requires exact receipt binding and verified descendant commit/change classification, or a documented terminal result. ACK alone is not completion. Only verified achievement of all existing optimization gates can mark optimization complete. No fake PASS or no-op version bumps.
- Keep old app installed until local acceptance and migration of its unfinished OMP reports. Other projects are not started or modified by this migration.

## Phase 1
queue.py provides a one-shot import, duplicate-safe durable storage, state-transition prototype, and simulated self-test. It does not deliver messages, claim GitHub ACKs, start benchmarks, or replace the installed app. Requires Python 3.9+.

    python3 queue.py selftest
    python3 queue.py status
    python3 queue.py import /path/to/report-sanitized.txt

The optional scan command imports historical reports as QUEUED for inspection only; do not connect them to live delivery without reconciling the old transaction journal and classifying already completed rounds.

## Acceptance before live cutover
1. Execute queue self-test and crash/restart/concurrent-sender tests.
2. Integrate existing benchmark handoff with immutable payload + marker and ledger migration; verify baseline parity.
3. Implement a dedicated consented ChatGPT transport and explicit state observation for empty, user draft, stale owned draft, attachment, thread full, busy, rejected, ambiguous, offline, quota, login and unknown state. Confirm no duplicate submit, no destructive draft edits.
4. Verify ACK and terminal evidence against current branch and ancestry. Test no-change, blocked, functional commit, stale SHA and restart.
5. Provide macOS app and user-session LaunchAgent with heartbeat, bounded child operations, crash recovery, stop control and diagnostics. Never kill unrelated apps or processes.
6. Run end-to-end on the user's Mac, then perform an explicit one-controller cutover. Roll back using the checkpoint without rewriting Git history.

No automatic deployment in dev.1.
