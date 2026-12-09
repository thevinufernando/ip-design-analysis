"""
eda_env.py - locate the Altera tools and prepare their environment.

Quartus' bin64 folder is not on PATH on the development machine, so every
script resolves executables through quartus_exe().  Override with the
QUARTUS_ROOTDIR environment variable (points at ...\\quartus).
"""
from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path

DEFAULT_QUARTUS_ROOT = Path(r"D:\Quartus_Prime_Lite\quartus")


def quartus_root() -> Path:
    env = os.environ.get("QUARTUS_ROOTDIR")
    if env and Path(env).exists():
        return Path(env)
    return DEFAULT_QUARTUS_ROOT


def quartus_exe(name: str) -> str:
    """Full path of a Quartus command-line tool, e.g. quartus_exe('quartus_sh')."""
    for sub in ("bin64", "sopc_builder/bin"):
        cand = quartus_root() / sub / (name + (".exe" if sys.platform == "win32" else ""))
        if cand.exists():
            return str(cand)
    found = shutil.which(name)
    if found:
        return found
    raise FileNotFoundError(f"Quartus tool '{name}' not found under {quartus_root()}")


def ensure_license_env() -> None:
    """Questa needs LM_LICENSE_FILE. On this machine it is a *user* environment
    variable, which shells started before it was set may not have inherited."""
    if os.environ.get("LM_LICENSE_FILE") or os.environ.get("SALT_LICENSE_SERVER"):
        return
    if sys.platform != "win32":
        return
    import winreg

    for hive, key in ((winreg.HKEY_CURRENT_USER, r"Environment"),
                      (winreg.HKEY_LOCAL_MACHINE,
                       r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment")):
        try:
            with winreg.OpenKey(hive, key) as k:
                val, _ = winreg.QueryValueEx(k, "LM_LICENSE_FILE")
                if val:
                    os.environ["LM_LICENSE_FILE"] = val
                    return
        except OSError:
            continue
