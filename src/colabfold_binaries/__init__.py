import stat
from pathlib import Path

__all__ = ["binary_path", "bin_dir"]

_BIN_DIR = Path(__file__).resolve().parent / "bin"
_EXEC = stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH


def bin_dir() -> str:
    return str(_BIN_DIR)


def binary_path(name: str) -> str:
    p = _BIN_DIR / name
    try:
        mode = p.stat().st_mode
    except FileNotFoundError:
        raise FileNotFoundError(f"{name} not bundled in this wheel") from None
    if mode & _EXEC != _EXEC:
        p.chmod(mode | _EXEC)
    return str(p)
