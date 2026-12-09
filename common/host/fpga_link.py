"""
fpga_link.py - Python access to the on-FPGA bench over the USB-Blaster.

Spawns ``quartus_stp -t jtag_server.tcl <port>`` once and talks to it over a
localhost TCP socket (quartus_stp buffers stdout on pipes, so stdin/stdout
cannot be used).  See jtag_server.tcl for the line protocol.

    from fpga_link import FpgaLink
    with FpgaLink() as link:
        link.write(0x000D, 0x12345678)
        print(hex(link.read(0x000D)))
"""
from __future__ import annotations

import socket
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "scripts"))
from eda_env import quartus_exe  # noqa: E402


class FpgaLinkError(RuntimeError):
    pass


class FpgaLink:
    """Word-addressed read/write access to bench_core through Virtual JTAG."""

    def __init__(self, hw_pattern: str = "USB-Blaster*", instance: int = 0, timeout: float = 90.0):
        with socket.socket() as s:          # pick a free local port
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        self.log_path = HERE / "jtag_server.log"   # gitignored scratch log
        self._log = open(self.log_path, "w")
        self.proc = subprocess.Popen(
            [quartus_exe("quartus_stp"), "-t", str(HERE / "jtag_server.tcl"), str(port), hw_pattern,
             str(instance)], stdout=self._log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        self.sock = None
        t_end = time.time() + timeout
        while time.time() < t_end:          # quartus_stp needs a few seconds to start
            if self.proc.poll() is not None:
                raise FpgaLinkError(f"JTAG server exited early, see {self.log_path}")
            try:
                self.sock = socket.create_connection(("127.0.0.1", port), timeout=1.0)
                break
            except OSError:
                time.sleep(0.25)
        if self.sock is None:
            self.close()
            raise FpgaLinkError("could not connect to the JTAG server")
        self.sock.settimeout(60.0)
        self._rx = self.sock.makefile("r", encoding="ascii", newline="\n")
        ready = self._reply()
        if not ready.startswith("READY"):
            self.close()
            raise FpgaLinkError(f"JTAG server: {ready}")
        self.target = ready[len("READY "):]

    # ------------------------------------------------------------ protocol
    def _reply(self) -> str:
        line = self._rx.readline()
        if not line:
            raise FpgaLinkError(f"JTAG server closed the connection, see {self.log_path}")
        if not line.startswith("@@"):
            raise FpgaLinkError(f"unexpected reply: {line!r}")
        return line[2:].strip()

    def _cmd(self, line: str) -> list[str]:
        assert self.sock is not None
        self.sock.sendall((line + "\n").encode("ascii"))
        rep = self._reply()
        if not rep.startswith("OK"):
            raise FpgaLinkError(f"'{line[:60]}' -> {rep}")
        return rep.split()[1:]

    # ----------------------------------------------------------------- API
    def bridge_id(self) -> int:
        return int(self._cmd("ID")[0], 16)

    def write(self, addr: int, *words: int) -> None:
        """Write one or more consecutive words starting at addr."""
        for i in range(0, len(words), 512):  # keep command lines reasonable
            chunk = words[i:i + 512]
            self._cmd(f"W {addr + i:x} " + " ".join(f"{w & 0xFFFFFFFF:x}" for w in chunk))

    def read(self, addr: int) -> int:
        return self.read_burst(addr, 1)[0]

    def read_burst(self, addr: int, n: int) -> list[int]:
        out: list[int] = []
        for i in range(0, n, 512):
            k = min(512, n - i)
            out += [int(x, 16) for x in self._cmd(f"R {addr + i:x} {k:x}")]
        return out

    def close(self) -> None:
        if self.sock is not None:
            try:
                self.sock.sendall(b"Q\n")
            except OSError:
                pass
            self.sock.close()
            self.sock = None
        if self.proc.poll() is None:
            try:
                self.proc.wait(timeout=15)
            except subprocess.TimeoutExpired:
                self.proc.kill()
        self._log.close()

    def __enter__(self) -> "FpgaLink":
        return self

    def __exit__(self, *exc) -> None:
        self.close()
