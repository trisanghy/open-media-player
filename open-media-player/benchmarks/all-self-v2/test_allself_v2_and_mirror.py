#!/usr/bin/env python3
"""Offline tests for All Self V2 queue/policy/lock and OMP_SelfOptimize_Auto.command mirror/ACK parser."""
import os
import pathlib
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
RUNNER = HERE.parent / "OMP_SelfOptimize_Auto.command"
sys.path.insert(0, str(HERE))

import controller_lock  # noqa: E402
import queue as v2queue  # noqa: E402
import transport_policy  # noqa: E402


def test_legacy_schema_migration():
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)
        path = root / "legacy.sqlite"
        db = sqlite3.connect(path)
        db.execute("""CREATE TABLE report(
          id TEXT PRIMARY KEY, target_sha TEXT NOT NULL,
          payload BLOB NOT NULL, source TEXT NOT NULL,
          state TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL,
          retry_at REAL, reason TEXT NOT NULL DEFAULT '')""")
        db.execute("INSERT INTO report VALUES(?,?,?,?,?,?,?,NULL,?)",
                   ("legacy", "d"*40, b"old report", "old.txt", "QUEUED", 1, 1, "old"))
        db.commit()
        db.close()
        db = v2queue.connect(path)
        p = root / "report-sanitized.txt"
        p.write_text(v2queue.HEADER + "\nTarget commit: " + "e"*40 + "\n", encoding="utf-8")
        ident = v2queue.intake(db, p, 2)
        row = db.execute("SELECT payload,reason,lease_until FROM report WHERE id=?", (ident,)).fetchone()
        assert row["payload"] == p.read_bytes() and row["reason"] == "" and row["lease_until"] is None
        old = db.execute("SELECT payload,reason FROM report WHERE id='legacy'").fetchone()
        assert old["payload"] == b"old report" and old["reason"] == "old"
        db.close()


def test_v2_queue_and_policy():
    v2queue.selftest()
    test_legacy_schema_migration()
    controller_lock.selftest()

    # Policy matrix: offline, security prompt, uncertain, stale retry, quota.
    o = transport_policy.Observation
    assert transport_policy.decide(o()) == transport_policy.Action.REVIEW
    assert transport_policy.decide(o(consent=True, project_verified=True, security_prompt=False, online=False)) == transport_policy.Action.WAIT
    assert transport_policy.decide(o(consent=True, project_verified=True, security_prompt=False, online=True, authenticated=True, quota_clear=True, delivery="uncertain")) == transport_policy.Action.RECONCILE
    assert transport_policy.decide(o(consent=True, project_verified=True, security_prompt=False, online=True, authenticated=True, quota_clear=True, busy=False, composer="empty", attachments=False, delivery="not_attempted")) == transport_policy.Action.STAGE
    assert transport_policy.decide(o(consent=True, project_verified=True, security_prompt=False, online=True, authenticated=True, quota_clear=True, busy=False, composer="empty", attachments=False, delivery="absent_verified", retry_due=True)) == transport_policy.Action.RETRY

    # Queue dev.1 fail-closed check: never fake SENT/ACKED/RESULT_VERIFIED.
    with tempfile.TemporaryDirectory() as tmp:
        db = v2queue.connect(pathlib.Path(tmp) / "compat.sqlite")
        p = pathlib.Path(tmp) / "r.txt"
        p.write_text(v2queue.HEADER + "\nTarget commit: " + "c" * 40 + "\n", encoding="utf-8")
        ident = v2queue.intake(db, p, 1000)
        v2queue.move(db, ident, "QUEUED", "SENDING", "start", 1001, lease_seconds=60)
        for blocked in ("SENT", "ACKED", "RESULT_VERIFIED"):
            try:
                v2queue.move(db, ident, "SENDING" if blocked == "SENT" else "VERIFY_DELIVERY", blocked, "fake", 1002)
            except ValueError:
                pass
            else:
                raise AssertionError(f"dev.1 unexpectedly allowed {blocked}")
        db.close()


def extract_ack2_probe_js():
    text = RUNNER.read_text(encoding="utf-8")
    m = re.search(r"omp_ack2_probe\(\)\{.*?cat <<'OMP_ACK2_JS'\n(.*?)\nOMP_ACK2_JS", text, re.S)
    assert m, "Could not locate omp_ack2_probe JS block"
    return m.group(1)


def test_mirror_dom_and_plain_parser():
    node = shutil.which("node")
    assert node, "node binary required to test JS mirror/ACK parser"
    raw_js = extract_ack2_probe_js()
    # Replace the template placeholder cleanly per test invocation.
    harness = r"""
const RAW_FN = __RAW_FN__;
function evalProbe(marker, doc) {
  globalThis.document = doc;
  const code = RAW_FN.replace(/__OMP_MARKER__/g, marker);
  return eval(code);
}

class FakeNode {
  constructor(tag, attrs = {}, text = '', children = []) {
    this.tagName = tag.toUpperCase();
    this.attrs = { ...attrs };
    this._text = text;
    this.children = [];
    this.parentElement = null;
    for (const c of children) this.appendChild(c);
  }
  appendChild(c) {
    c.parentElement = this;
    this.children.push(c);
    return c;
  }
  getAttribute(k) { return Object.prototype.hasOwnProperty.call(this.attrs, k) ? String(this.attrs[k]) : null; }
  get textContent() {
    if (this.children.length) return this.children.map(c => c.textContent).join('\n');
    return this._text;
  }
  get innerText() { return this.textContent; }
  contains(other) {
    let cur = other;
    while (cur) { if (cur === this) return true; cur = cur.parentElement; }
    return false;
  }
  closest(sel) {
    const parts = sel.split(',').map(s => s.trim());
    let cur = this;
    while (cur) {
      if (parts.some(p => cur.matches(p))) return cur;
      cur = cur.parentElement;
    }
    return null;
  }
  matches(sel) {
    const t = this.tagName.toLowerCase();
    if (sel === t) return true;
    const mAttr = sel.match(/^\[([^\]=*^$]+)(?:(=|\^=)"?([^"\]]*)"?)?\]$/);
    if (mAttr) {
      const [, k, op, v] = mAttr;
      const got = this.getAttribute(k);
      if (got === null) return false;
      if (!op) return true;
      if (op === '=') return got === v;
      if (op === '^=') return got.startsWith(v);
    }
    if (sel === '#prompt-textarea') return this.getAttribute('id') === 'prompt-textarea';
    return false;
  }
  cloneNode(deep = false) {
    const kids = deep ? this.children.map(c => c.cloneNode(true)) : [];
    return new FakeNode(this.tagName, this.attrs, this._text, kids);
  }
  remove() {
    if (!this.parentElement) return;
    this.parentElement.children = this.parentElement.children.filter(x => x !== this);
    this.parentElement = null;
  }
  querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
  querySelectorAll(sel) {
    const selectors = sel.split(',').map(s => s.trim());
    const out = [];
    const matchDescendantChain = (node, chain) => {
      const parts = chain.split(/\s+/).filter(Boolean);
      const last = parts[parts.length - 1];
      if (!node.matches(last)) return false;
      if (parts.length === 1) return true;
      let cur = node.parentElement;
      for (let i = parts.length - 2; i >= 0; i--) {
        while (cur && !cur.matches(parts[i])) cur = cur.parentElement;
        if (!cur) return false;
        cur = cur.parentElement;
      }
      return true;
    };
    const walk = (node) => {
      for (const c of node.children) {
        if (selectors.some(s => matchDescendantChain(c, s))) out.push(c);
        walk(c);
      }
    };
    walk(this);
    return out;
  }
}
const el = (tag, attrs, text, kids) => {
  if (typeof text !== 'string' && !Array.isArray(text)) return new FakeNode(tag, attrs, '');
  if (Array.isArray(text)) return new FakeNode(tag, attrs, '', text);
  return new FakeNode(tag, attrs, text, kids || []);
};
const makeDoc = (root) => ({
  querySelector: (s) => root.querySelector(s) || (s.split(',').some(p => root.matches(p.trim())) ? root : null),
  querySelectorAll: (s) => root.querySelectorAll(s),
});

const M = 'OMP-SELFOPT3-1797090000-12345';
const OLD = 'OMP-SELFOPT3-1796000000-99999';

// 1. Role DOM with Copy/Regenerate buttons + code block + streaming -> ACK -> DONE
const streamingAssistant = el('div', { 'data-message-author-role': 'assistant' }, [
  el('p', {}, 'OMP_ACK: ' + M),
  el('pre', {}, [el('code', {}, 'OMP_ACK_DONE: ' + M)]),
  el('p', {}, 'Analyzing...'),
  el('button', {}, 'Copy code'),
]);
const userPrompt = el('div', { 'data-message-author-role': 'user' },
  M + ' - Analyze this OMP Self Optimize FULL UI benchmark. OMP_ACK: ' + M + ' OMP_ACK_DONE: ' + M);
const doc1 = makeDoc(el('main', {}, [userPrompt, streamingAssistant]));
if (evalProbe(M, doc1) !== 'ACK') throw new Error('Case 1 failed: expected ACK');

streamingAssistant.children.splice(3, 0, el('p', {}, 'OMP_ACK_DONE: ' + M));
if (evalProbe(M, doc1) !== 'DONE') throw new Error('Case 1b failed: expected DONE despite trailing button');

// 2. Role-less turn container (roles=0 style) using headings
const doc2 = makeDoc(el('div', { role: 'main' }, [
  el('article', { 'data-testid': 'conversation-turn-1' }, [
    el('h5', {}, 'You said:'),
    el('div', {}, M + '\n===== OMP MULTIMEDIA BENCHMARK SelfOptimize-Full-3 ====='),
  ]),
  el('article', { 'data-testid': 'conversation-turn-2' }, [
    el('h6', {}, 'ChatGPT said:'),
    el('p', {}, 'OMP_ACK: ' + M),
    el('p', {}, 'Hoàn tất kiểm tra.'),
    el('p', {}, 'OMP_ACK_DONE: ' + M),
    el('button', {}, 'Sao chép'),
  ]),
]));
if (evalProbe(M, doc2) !== 'DONE') throw new Error('Case 2 failed: role-less heading turn');

// 3. Pure plain mirror (no role attrs, no turn testids) with composer draft + old ACK + chrome + collapsed chars
const doc3 = makeDoc(el('main', {}, [
  el('div', {}, [
    el('div', {}, 'You said:'),
    el('div', {}, OLD + ' - Analyze this OMP Self Optimize benchmark'),
    el('div', {}, 'ChatGPT said:'),
    el('div', {}, 'OMP_ACK: ' + OLD),
    el('div', {}, 'OMP_ACK_DONE: ' + OLD),
    el('div', {}, 'You said:'),
    el('div', {}, M + ' - Analyze this OMP Self Optimize benchmark. First line OMP_ACK: ' + M + '; final line OMP_ACK_DONE: ' + M),
    el('div', {}, 'ChatGPT đã nói:'),
    el('div', {}, 'Đã suy nghĩ trong 6 giây'),
    el('div', {}, 'OMP_ACK: ' + M),
    el('div', {}, 'Đang xử lý báo cáo...'),
    el('div', {}, 'OMP_ACK_DONE: ' + M),
    el('div', {}, 'ChatGPT có thể mắc lỗi. Hãy kiểm tra các thông tin quan trọng.'),
  ]),
  el('form', {}, [el('div', { id: 'prompt-textarea', contenteditable: 'true' }, 'OMP_ACK: ' + M + '\nOMP_ACK_DONE: ' + M)]),
]));
if (evalProbe(M, doc3) !== 'DONE') throw new Error('Case 3 failed: plain mirror');

// 4. Reject old ACK or user echo when assistant has not ACKed current marker M
const doc4 = makeDoc(el('main', {}, [
  el('div', {}, [
    el('div', {}, 'You said:'),
    el('div', {}, M + ' - Analyze this OMP Self Optimize benchmark (OMP_ACK: ' + M + ')'),
    el('div', {}, 'ChatGPT said:'),
    el('div', {}, 'OMP_ACK: ' + OLD),
    el('pre', {}, [el('code', {}, 'OMP_ACK: ' + M)]),
    el('div', {}, 'Chưa phản hồi token mới.'),
  ]),
]));
if (evalProbe(M, doc4) !== 'USER') throw new Error('Case 4 failed: expected USER without false ACK');

console.log('OMP_MIRROR_DOM_PARSER_TESTS_OK');
"""
    script = harness.replace("__RAW_FN__", repr(raw_js))
    res = subprocess.run([node, "-e", script], capture_output=True, text=True, check=True)
    assert "OMP_MIRROR_DOM_PARSER_TESTS_OK" in res.stdout
    print(res.stdout.strip())


if __name__ == "__main__":
    test_v2_queue_and_policy()
    test_mirror_dom_and_plain_parser()
    print("ALL_SELF_V2_AND_MIRROR_SUITE_OK")
