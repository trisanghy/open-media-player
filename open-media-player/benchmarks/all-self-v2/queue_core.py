#!/usr/bin/env python3
"""OMP-only durable queue, stage 1. No browser actions, Codex or API.
An adapter must independently verify observations before recording events.
Never run alongside the legacy sender as an active sender.
"""
import argparse
import hashlib
import json
import re
import sqlite3
import time
from pathlib import Path

RETRY = 180
MARKER = re.compile(r"OMP-SELFOPT3-[0-9]{10}-[0-9]+")
SHA = re.compile(r"[0-9a-f]{64}")
SCHEMA = """
CREATE TABLE IF NOT EXISTS jobs(
 marker TEXT PRIMARY KEY, digest TEXT NOT NULL, evidence_digest TEXT NOT NULL, payload BLOB NOT NULL,
 state TEXT NOT NULL, next_at INTEGER NOT NULL, updated INTEGER NOT NULL,
 route TEXT, reason TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS events(
 id INTEGER PRIMARY KEY, marker TEXT NOT NULL REFERENCES jobs(marker),
 at INTEGER NOT NULL, previous TEXT, state TEXT NOT NULL, evidence TEXT NOT NULL
);
"""
# A durable intent precedes any external submit. An ambiguous outcome must
# be reconciled, not retried blindly. ACK alone is not a terminal result.
TRANSITIONS = {
 "QUEUED": {"prepare":"PREPARING", "remote_ack":"ACKED"},
 "PREPARING": {"safe_empty":"READY", "chat_full":"ROTATE", "foreign_draft":"ROTATE",
               "quota":"WAIT_QUOTA", "login":"WAIT_LOGIN", "temporary":"RETRY"},
 "ROTATE": {"new_chat_verified":"PREPARING", "quota":"WAIT_QUOTA",
            "login":"WAIT_LOGIN", "temporary":"RETRY"},
 "READY": {"submit_intent":"SUBMIT_UNKNOWN", "temporary":"RETRY",
           "foreign_draft":"ROTATE", "chat_full":"ROTATE"},
 "SUBMIT_UNKNOWN": {"message_verified":"SENT", "remote_ack":"ACKED",
                    "not_sent_verified":"RETRY", "unknown":"SUBMIT_UNKNOWN",
                    "quota":"WAIT_QUOTA_UNKNOWN", "login":"WAIT_LOGIN_UNKNOWN"},
 "SENT": {"remote_ack":"ACKED", "unknown":"SENT"},
 "ACKED": {"functional_head_verified":"ROUND_DONE",
           "terminal_verified":"ROUND_DONE", "unknown":"ACKED"},
 "RETRY": {"retry_due":"QUEUED", "remote_ack":"ACKED"},
 "WAIT_QUOTA": {"quota_available":"QUEUED", "remote_ack":"ACKED"},
 "WAIT_LOGIN": {"login_verified":"QUEUED", "remote_ack":"ACKED"},
 "WAIT_QUOTA_UNKNOWN": {"quota_available":"SUBMIT_UNKNOWN", "remote_ack":"ACKED"},
 "WAIT_LOGIN_UNKNOWN": {"login_verified":"SUBMIT_UNKNOWN", "remote_ack":"ACKED"},
 "ROUND_DONE": {},
}
def connect(path):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path, timeout=15, isolation_level=None)
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("PRAGMA synchronous=FULL")
    db.execute("PRAGMA foreign_keys=ON")
    db.row_factory = sqlite3.Row
    db.executescript(SCHEMA)
    return db

def enqueue(db, marker, payload, now=None):
    if not MARKER.fullmatch(marker): raise ValueError("invalid OMP marker")
    if not payload or payload.splitlines()[0] != marker.encode(): raise ValueError("marker must be first line")
    digest = hashlib.sha256(payload).hexdigest()
    evidence = re.findall(rb"(?m)^OMP_EVIDENCE_SHA256=([0-9a-f]{64})\r?$", payload)
    if len(evidence) != 1: raise ValueError("missing or ambiguous evidence digest; legacy migration required")
    evidence_digest = evidence[0].decode("ascii")
    now = int(time.time()) if now is None else now
    db.execute("BEGIN IMMEDIATE")
    try:
        row = db.execute("SELECT digest FROM jobs WHERE marker=?", (marker,)).fetchone()
        if row:
            if row["digest"] != digest: raise ValueError("marker collision; retain both sources")
        else:
            db.execute("INSERT INTO jobs(marker,digest,evidence_digest,payload,state,next_at,updated) VALUES(?,?,?,?,'QUEUED',?,?)",(marker,digest,evidence_digest,payload,now,now))
            db.execute("INSERT INTO events(marker,at,state,evidence) VALUES(?,?,'QUEUED',?)",(marker,now,digest))
        db.commit()
    except BaseException:
        db.rollback()
        raise
    return digest

def observe(db, marker, event, evidence, now=None):
    if not isinstance(evidence, dict) or not evidence.get("proof"):
        raise ValueError("adapter observation requires proof")
    now = int(time.time()) if now is None else now
    db.execute("BEGIN IMMEDIATE")
    try:
        row = db.execute("SELECT * FROM jobs WHERE marker=?", (marker,)).fetchone()
        if not row: raise ValueError("unknown job")
        old = row["state"]
        new = TRANSITIONS.get(old,{}).get(event)
        if event == "remote_ack" and old not in ("ROUND_DONE","ACKED"): new = "ACKED"
        if new is None: raise ValueError("invalid transition: "+old+"/"+event)
        if event == "retry_due" and now < row["next_at"]: raise ValueError("retry not due")
        if event in ("remote_ack","functional_head_verified","terminal_verified"):
            if evidence.get("marker") != marker or evidence.get("evidence_sha256") != row["evidence_digest"]:
                raise ValueError("receipt must bind exact marker and evidence digest")
        if event == "functional_head_verified":
            if not re.fullmatch(r"[0-9a-f]{40}",evidence.get("head","")) or evidence.get("branch") != "experiment/open-media-player-self-optimize":
                raise ValueError("unverified branch/head")
        if event == "terminal_verified" and evidence.get("result") not in ("NO_CHANGE","BLOCKED"):
            raise ValueError("invalid terminal result")
        # ROUND_DONE is a single report's outcome, never global optimization complete.
        due = now + RETRY if new in ("RETRY","WAIT_QUOTA","WAIT_LOGIN","WAIT_QUOTA_UNKNOWN","WAIT_LOGIN_UNKNOWN","SUBMIT_UNKNOWN","SENT","ACKED") else now
        db.execute("UPDATE jobs SET state=?,next_at=?,updated=?,reason=? WHERE marker=?",(new,due,now,event,marker))
        db.execute("INSERT INTO events(marker,at,previous,state,evidence) VALUES(?,?,?,?,?)",(marker,now,old,new,json.dumps(evidence,ensure_ascii=False,sort_keys=True)))
        db.commit()
        return new
    except BaseException:
        db.rollback()
        raise

def status(db):
    return [dict(r) for r in db.execute("SELECT marker,digest,evidence_digest,state,next_at,updated,reason FROM jobs ORDER BY updated,marker")]

def selftest():
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        p=Path(d)/"test.sqlite"
        m="OMP-SELFOPT3-1796816626-123"
        b=(m+"\nOMP_EVIDENCE_SHA256="+"a"*64+"\nfixture").encode()
        db=connect(p); digest=enqueue(db,m,b,0)
        assert enqueue(db,m,b,0)==digest and len(status(db))==1
        try: enqueue(db,m,b+b"x",0)
        except ValueError: pass
        else: raise AssertionError("collision accepted")
        e={"proof":"synthetic test only"}
        assert observe(db,m,"prepare",e,0)=="PREPARING"
        assert observe(db,m,"foreign_draft",e,0)=="ROTATE"
        assert observe(db,m,"new_chat_verified",e,0)=="PREPARING"
        assert observe(db,m,"safe_empty",e,0)=="READY"
        assert observe(db,m,"submit_intent",e,0)=="SUBMIT_UNKNOWN"
        db.close(); db=connect(p)
        assert status(db)[0]["state"]=="SUBMIT_UNKNOWN"
        try: observe(db,m,"prepare",e,180)
        except ValueError: pass
        else: raise AssertionError("blind resend accepted")
        assert observe(db,m,"not_sent_verified",e,180)=="RETRY"
        try: observe(db,m,"retry_due",e,359)
        except ValueError: pass
        else: raise AssertionError("early retry accepted")
        assert observe(db,m,"retry_due",e,360)=="QUEUED"
        receipt=dict(e,marker=m,evidence_sha256="a"*64)
        assert observe(db,m,"remote_ack",receipt,361)=="ACKED"
        assert observe(db,m,"terminal_verified",dict(receipt,result="NO_CHANGE"),362)=="ROUND_DONE"
        db.close()
    print("OMP_QUEUE_SELFTEST_OK (synthetic only)")

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--selftest",action="store_true")
    parser.add_argument("--status",type=Path)
    args=parser.parse_args()
    if args.selftest: selftest()
    elif args.status:
        if not args.status.is_file(): parser.error("database not found")
        print(json.dumps(status(connect(args.status)),ensure_ascii=False,indent=2))
    else: parser.print_help()
