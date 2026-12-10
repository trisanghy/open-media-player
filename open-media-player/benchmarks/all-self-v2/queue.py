#!/usr/bin/env python3
"""All Self V2: OMP-only durable report queue. No browser or Codex side effects."""
import argparse
import hashlib
import json
import os
import re
import sqlite3
import tempfile
import time
from pathlib import Path

VERSION = "2.0.0-dev.1"
RETRY_SECONDS = 180
ROOT = Path.home() / "Library/Application Support"
OUTBOX = ROOT / "Open Media Player/BenchmarkSelfOptimize/outbox"
DB = ROOT / "AllSelfOptimizeV2/omp.sqlite3"
HEADER = "===== OMP MULTIMEDIA BENCHMARK SelfOptimize-Full-3 ====="
STATES = ("QUEUED", "SENDING", "VERIFY_DELIVERY", "SENT", "ACKED",
          "RETRY", "WAIT_QUOTA", "WAIT_LOGIN", "WAIT_USER", "WAIT_RESULT",
          "RESULT_VERIFIED")
# Uncertain sends are never retried before reconciliation. A quota/login
# block has no timed release; a fresh observation must clear it.
EDGES = {
    "QUEUED": {"SENDING", "WAIT_USER", "WAIT_QUOTA", "WAIT_LOGIN"},
    "SENDING": {"VERIFY_DELIVERY", "SENT", "RETRY", "WAIT_QUOTA", "WAIT_LOGIN", "WAIT_USER"},
    "VERIFY_DELIVERY": {"SENT", "RETRY", "ACKED", "WAIT_USER", "WAIT_QUOTA", "WAIT_LOGIN"},
    "SENT": {"ACKED", "WAIT_RESULT", "WAIT_USER", "WAIT_QUOTA", "WAIT_LOGIN"},
    "ACKED": {"WAIT_RESULT", "RESULT_VERIFIED"},
    "WAIT_RESULT": {"ACKED", "RESULT_VERIFIED", "WAIT_USER", "WAIT_QUOTA", "WAIT_LOGIN"},
    "RETRY": {"SENDING", "WAIT_USER", "WAIT_QUOTA", "WAIT_LOGIN"},
    "WAIT_QUOTA": {"VERIFY_DELIVERY"},
    "WAIT_LOGIN": {"VERIFY_DELIVERY"},
    "WAIT_USER": {"VERIFY_DELIVERY"},
    "RESULT_VERIFIED": set(),
}


def connect(path):
    path = Path(path)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    db = sqlite3.connect(path, timeout=15, isolation_level=None)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("PRAGMA synchronous=FULL")
    db.execute("PRAGMA busy_timeout=15000")
    db.executescript("""
        CREATE TABLE IF NOT EXISTS report(
          id TEXT PRIMARY KEY, target_sha TEXT NOT NULL,
          payload BLOB NOT NULL, source TEXT NOT NULL,
          state TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL,
          retry_at REAL, reason TEXT NOT NULL DEFAULT '');
        CREATE TABLE IF NOT EXISTS event(
          seq INTEGER PRIMARY KEY, report_id TEXT NOT NULL,
          old_state TEXT, new_state TEXT NOT NULL, at REAL NOT NULL,
          reason TEXT NOT NULL);
        CREATE UNIQUE INDEX IF NOT EXISTS single_sender
          ON report(state) WHERE state='SENDING';
    """)
    return db


def intake(db, path, now=None):
    now = time.time() if now is None else now
    path = Path(path)
    if path.is_symlink() or not path.is_file() or path.stat().st_uid != os.getuid():
        raise ValueError("untrusted report file")
    payload = path.read_bytes()
    if not payload or len(payload) > 64 * 1024 * 1024:
        raise ValueError("invalid report size")
    lines = payload.decode("utf-8").splitlines()
    shas = [x.removeprefix("Target commit: ") for x in lines if x.startswith("Target commit: ")]
    if HEADER not in lines or len(shas) != 1 or not re.fullmatch("[0-9a-f]{40}", shas[0]):
        raise ValueError("invalid OMP report header or target SHA")
    ident = hashlib.sha256(payload).hexdigest()
    db.execute("BEGIN IMMEDIATE")
    try:
        cur = db.execute("INSERT OR IGNORE INTO report VALUES(?,?,?,?,?,?,?,NULL,'')",
                         (ident, shas[0], payload, str(path), "QUEUED", now, now))
        if cur.rowcount:
            db.execute("INSERT INTO event(report_id,old_state,new_state,at,reason) VALUES(?,NULL,'QUEUED',?,'import')", (ident, now))
        db.commit()
    except BaseException:
        db.rollback()
        raise
    return ident


def move(db, ident, expected, new, reason, now=None):
    now = time.time() if now is None else now
    if new not in EDGES.get(expected, set()) or not reason.strip():
        raise ValueError("invalid transition or missing reason")
    # This phase cannot attest chat/GitHub results; the live adapter must
    # provide validated evidence before result transitions are enabled.
    if new in {"ACKED", "RESULT_VERIFIED", "SENT"}:
        raise ValueError("live evidence adapter not enabled in dev.1")
    db.execute("BEGIN IMMEDIATE")
    try:
        row = db.execute("SELECT state,retry_at FROM report WHERE id=?", (ident,)).fetchone()
        if not row or row["state"] != expected:
            raise ValueError("stale state")
        if expected == "RETRY" and new == "SENDING" and now < row["retry_at"]:
            raise ValueError("retry not due")
        if new == "SENDING" and db.execute(
            "SELECT 1 FROM report WHERE id<>? AND state NOT IN ('QUEUED','RETRY','RESULT_VERIFIED') LIMIT 1", (ident,)
        ).fetchone():
            raise ValueError("another delivery needs reconciliation")
        retry_at = now + RETRY_SECONDS if new == "RETRY" else None
        db.execute("UPDATE report SET state=?,updated=?,retry_at=?,reason=? WHERE id=?",
                   (new, now, retry_at, reason, ident))
        db.execute("INSERT INTO event(report_id,old_state,new_state,at,reason) VALUES(?,?,?,?,?)",
                   (ident, expected, new, now, reason))
        db.commit()
    except BaseException:
        db.rollback()
        raise


def recover(db):
    # Invoke only after the exclusive controller lock is obtained and
    # the prior sender is confirmed dead. Never resend an ambiguous click.
    for row in db.execute("SELECT id FROM report WHERE state='SENDING'").fetchall():
        move(db, row["id"], "SENDING", "VERIFY_DELIVERY", "interrupted sender")


def selftest():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        p = root / "report-sanitized.txt"
        p.write_text(HEADER + "\nTarget commit: " + "a"*40 + "\n", encoding="utf-8")
        db = connect(root / "test.sqlite")
        ident = intake(db, p, 100)
        assert ident == intake(db, p, 101)
        assert db.execute("SELECT count(*) FROM report").fetchone()[0] == 1
        move(db, ident, "QUEUED", "SENDING", "simulation", 110)
        db.close()
        db = connect(root / "test.sqlite")
        recover(db)
        assert db.execute("SELECT state FROM report").fetchone()[0] == "VERIFY_DELIVERY"
        move(db, ident, "VERIFY_DELIVERY", "RETRY", "verified not delivered in simulation", 120)
        try:
            move(db, ident, "RETRY", "SENDING", "too early", 299)
        except ValueError:
            pass
        else:
            raise AssertionError("retry fired early")
        move(db, ident, "RETRY", "SENDING", "due", 300)
        move(db, ident, "SENDING", "WAIT_QUOTA", "simulated usage limit", 301)
        try:
            move(db, ident, "WAIT_QUOTA", "SENDING", "not allowed", 10000)
        except ValueError:
            pass
        else:
            raise AssertionError("quota bypass")
        assert db.execute("SELECT payload FROM report").fetchone()[0] == p.read_bytes()
        db.close()
    print("OMP_ALL_SELF_V2_SELFTEST_OK")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=DB)
    parser.add_argument("--version", action="version", version=VERSION)
    subs = parser.add_subparsers(dest="cmd", required=True)
    subs.add_parser("selftest")
    subs.add_parser("status")
    imp = subs.add_parser("import")
    imp.add_argument("report", type=Path)
    scan = subs.add_parser("scan")
    scan.add_argument("--outbox", type=Path, default=OUTBOX)
    args = parser.parse_args()
    if args.cmd == "selftest":
        selftest()
        return
    db = connect(args.db)
    try:
        if args.cmd == "import":
            print(intake(db, args.report))
        elif args.cmd == "scan":
            # Explicit one-shot, read-only import of existing OMP reports.
            for p in sorted(args.outbox.glob("*/report-sanitized.txt")):
                try:
                    print(json.dumps({"id": intake(db, p), "source": str(p)}, ensure_ascii=False))
                except (OSError, ValueError) as e:
                    print(json.dumps({"source": str(p), "error": str(e)}, ensure_ascii=False))
        else:
            rows = db.execute("SELECT id,target_sha,state,created,updated,retry_at,reason FROM report ORDER BY created").fetchall()
            print(json.dumps([dict(r) for r in rows], indent=2))
    finally:
        db.close()


if __name__ == "__main__":
    main()
