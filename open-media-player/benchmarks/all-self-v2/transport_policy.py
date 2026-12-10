"""Pure, fail-closed delivery policy. No browser actions or credentials."""
from dataclasses import dataclass
from enum import Enum

class Action(str, Enum):
    WAIT = "WAIT"
    REVIEW = "REVIEW"
    NEW_THREAD = "NEW_THREAD"
    STAGE = "STAGE"
    RECONCILE = "RECONCILE"
    RETRY = "RETRY"
    VERIFY_RECEIPT = "VERIFY_RECEIPT"

@dataclass(frozen=True)
class Observation:
    consent: bool = False
    project_verified: bool = False
    online: bool = False
    authenticated: bool = False
    quota_clear: bool = False
    security_prompt: bool = True
    busy: bool = True
    thread_full: bool = False
    composer: str = "unknown"  # empty, owned, foreign, unknown
    attachments: bool = True
    delivery: str = "unknown"  # not_attempted, uncertain, present, absent_verified
    retry_due: bool = False

def decide(o: Observation) -> Action:
    if not o.consent or not o.project_verified or o.security_prompt:
        return Action.REVIEW
    if not o.online or not o.authenticated or not o.quota_clear:
        return Action.WAIT
    if o.delivery == "present":
        return Action.VERIFY_RECEIPT
    if o.delivery == "uncertain" or o.delivery == "unknown":
        return Action.RECONCILE
    if o.delivery not in ("not_attempted", "absent_verified"):
        return Action.REVIEW
    if o.busy:
        return Action.WAIT
    if o.composer != "empty" or o.attachments:
        return Action.REVIEW
    if o.delivery == "absent_verified" and not o.retry_due:
        return Action.WAIT
    if o.thread_full:
        return Action.NEW_THREAD
    return Action.RETRY if o.delivery == "absent_verified" else Action.STAGE
