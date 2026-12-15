#!/usr/bin/env python3
"""Remove only the legacy ASO-private Ollama installation and its models."""
import fcntl
import os
from pathlib import Path
import shutil
import stat
import subprocess


def clean(root):
    if root.is_symlink():
        raise SystemExit('Thư mục ASO là symlink; không xóa.')
    if not root.exists():
        print('Không còn dữ liệu AI Local của ASO.'); return
    if not root.is_dir() or root.stat().st_uid != os.getuid():
        raise SystemExit('Thư mục ASO không hợp lệ; không xóa.')
    lock = root / 'ai.lock'
    fd = os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
            raise SystemExit('Khóa AI không hợp lệ; không xóa.')
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit('AI Local đang chạy. Dừng AI Local rồi chạy lại lệnh.')
        ps = subprocess.run(['/bin/ps', '-axww', '-o', 'command='], capture_output=True, text=True, check=True, timeout=10).stdout
        if any(str(root / 'runtime') + '/' in line for line in ps.splitlines()):
            raise SystemExit('Runtime AI riêng của ASO đang chạy. Thoát tiến trình đó rồi chạy lại.')
        targets = [root / name for name in ('runtime', 'models', 'ollama.log')]
        for p in targets:
            if p.is_symlink() or (p.exists() and p.stat().st_uid != os.getuid()):
                raise SystemExit('Đường dẫn AI không an toàn; không xóa: ' + str(p))
        for p in targets:
            if p.is_dir(): shutil.rmtree(p)
            elif p.is_file(): p.unlink()
            print('Đã dọn: ' + str(p))
        # Keep the empty lock inode so old programs cannot race a second lock.
        os.ftruncate(fd, 0)
        print('Hoàn tất. Giữ nguyên dữ liệu OMP, Telegram và Ollama dùng chung.')
    finally:
        os.close(fd)


if __name__ == '__main__':
    clean(Path.home() / 'Library/Application Support/AllSelfOptimizeV2')
