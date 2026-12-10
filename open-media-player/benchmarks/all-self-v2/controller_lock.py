"""Exclusive V2 controller ownership; no live transport or cutover.

Hold this lock for the entire controller lifetime, including reconciliation.
This does not acquire the legacy benchmark lock. Do not run live delivery yet.
Next: wire ownership into every sender/recovery path and test on macOS.
"""
import contextlib
import fcntl
import os
import stat
from pathlib import Path


class ControllerBusy(RuntimeError):
    pass


@contextlib.contextmanager
def controller_lock(db_path):
    path = Path(db_path).resolve()
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock = path.with_name(path.name + ".controller.lock")
    fd = os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
            raise ValueError("untrusted controller lock")
        if info.st_mode & 0o077:
            raise ValueError("controller lock permissions too broad")
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ControllerBusy("another V2 controller owns the queue") from exc
        yield
    finally:
        # Never unlink the lock: another process may already hold its inode.
        os.close(fd)


def selftest():
    import subprocess
    import sys
    import tempfile
    with tempfile.TemporaryDirectory() as tmp:
        db = Path(tmp) / "test.sqlite"
        command = [sys.executable, "-c",
                   "from controller_lock import controller_lock; import sys; "
                   "ctx=controller_lock(sys.argv[1]); ctx.__enter__(); "
                   "print('locked', flush=True); sys.stdin.read()", str(db)]
        child = subprocess.Popen(command, cwd=Path(__file__).resolve().parent,
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 text=True)
        try:
            if child.stdout.readline().strip() != "locked":
                raise AssertionError("child failed to acquire lock")
            try:
                with controller_lock(db):
                    raise AssertionError("second controller acquired lock")
            except ControllerBusy:
                pass
        finally:
            child.kill()
            child.communicate(timeout=5)
        with controller_lock(db):
            pass
    print("OMP_V2_CONTROLLER_LOCK_SELFTEST_OK")


if __name__ == "__main__":
    selftest()
