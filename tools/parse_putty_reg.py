#!/usr/bin/env python3
r"""Parse a PuTTY .reg export and show the saved SSH sessions.

Usage:
    python3 tools/parse_putty_reg.py sessions.reg
    python3 tools/parse_putty_reg.py sessions.reg --json

The script only reads the file; it does not write to the registry, run
puttygen, or touch the agent. It turns PuTTY's Windows registry export into
a small normalized session list that the Swift app can consume later.

A .reg export looks like this:

    Windows Registry Editor Version 5.00

    [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\My%20Server]
    "HostName"="example.com"
    "PortNumber"=dword:00000016
    "UserName"="alice"
    "Protocol"="ssh"
    "PublicKeyFile"="C:\\Users\\alice\\Documents\\Keys\\id_rsa.ppk"

Values that may contain secrets (ProxyPassword, Password, Passphrase) are
redacted before they are printed.
"""

from __future__ import annotations

import argparse
import json
import re
import shlex
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Tuple
from urllib.parse import unquote

SESSION_MARKER = r"\Software\SimonTatham\PuTTY\Sessions"
SECRET_VALUE_NAMES = {"proxypassword", "password", "passphrase"}

# PuTTY proxy methods, from the Windows registry values.
PROXY_METHODS = {
    0: "none",
    1: "HTTP",
    2: "SOCKS5",
    3: "Telnet",
    4: "local command",
    5: "SOCKS4",
}


@dataclass
class RegValue:
    kind: str
    data: Any


@dataclass
class Session:
    name: str
    raw_name: str
    values: Dict[str, RegValue] = field(default_factory=dict)

    def text(self, key: str, default: str = "") -> str:
        value = self.values.get(key)
        if value is None or not isinstance(value.data, str):
            return default
        return value.data

    def dword(self, key: str, default: int = 0) -> int:
        value = self.values.get(key)
        if value is None:
            return default
        if isinstance(value.data, int):
            return value.data
        return default


def decode_reg_file(path: Path) -> str:
    """Decode UTF-16LE (normal), UTF-16BE, or UTF-8 .reg exports."""
    data = path.read_bytes()
    if data.startswith(b"\xff\xfe"):
        return data.decode("utf-16-le")
    if data.startswith(b"\xfe\xff"):
        return data.decode("utf-16-be")
    if data.startswith(b"\xef\xbb\xbf"):
        return data.decode("utf-8-sig")

    # A registry export is usually UTF-16LE without a BOM. The NUL pattern
    # catches that; plain ASCII exports should still decode as UTF-8.
    if len(data) > 4 and data[1::2].count(0) > max(8, len(data) // 8):
        return data.decode("utf-16-le", errors="replace")

    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return data.decode("cp1252", errors="replace")


def join_continuations(lines: Iterable[str]) -> List[str]:
    """Join .reg hex-data lines that end with a backslash."""
    result: List[str] = []
    pending = ""
    for line in lines:
        if pending:
            line = pending + line.lstrip()
            pending = ""
        if line.rstrip().endswith("\\"):
            pending = line.rstrip()[:-1]
            continue
        result.append(line)
    if pending:
        result.append(pending)
    return result


def parse_quoted(text: str, start: int = 0) -> Tuple[str, int]:
    """Parse a quoted .reg string starting at text[start]."""
    if start >= len(text) or text[start] != '"':
        raise ValueError("expected a quoted string")
    chars: List[str] = []
    index = start + 1
    while index < len(text):
        char = text[index]
        if char == "\\":
            index += 1
            if index >= len(text):
                break
            chars.append(text[index])
            index += 1
        elif char == '"':
            return "".join(chars), index + 1
        else:
            chars.append(char)
            index += 1
    raise ValueError("unterminated quoted string")


def parse_hex_bytes(text: str) -> bytes:
    cleaned = text.replace("\\", "").replace("\n", "")
    cleaned = re.sub(r"\s+", "", cleaned)
    if not cleaned:
        return b""
    try:
        return bytes(int(part, 16) for part in cleaned.split(",") if part)
    except ValueError as exc:
        raise ValueError("invalid hex data") from exc


def decode_hex_string(data: bytes) -> str:
    if not data:
        return ""
    if len(data) % 2:
        data += b"\x00"
    return data.decode("utf-16-le", errors="replace").rstrip("\x00")


def parse_value(text: str) -> RegValue:
    """Parse the right-hand side of a .reg value."""
    stripped = text.strip()
    if stripped.startswith('"'):
        value, end = parse_quoted(stripped, 0)
        if stripped[end:].strip():
            raise ValueError("unexpected data after quoted string")
        return RegValue("sz", value)
    if stripped.startswith("dword:"):
        return RegValue("dword", int(stripped[6:], 16))
    if stripped.startswith("hex"):
        match = re.match(r"hex(?:\(([0-9a-fA-F]+)\))?:(.*)$", stripped, re.S)
        if not match:
            raise ValueError("invalid hex value")
        kind = match.group(1)
        data = parse_hex_bytes(match.group(2))
        if kind == "2":  # REG_EXPAND_SZ
            return RegValue("expand_sz", decode_hex_string(data))
        if kind == "7":  # REG_MULTI_SZ
            decoded = data.decode("utf-16-le", errors="replace")
            return RegValue("multi_sz", [part for part in decoded.split("\x00") if part])
        if kind == "1":  # REG_SZ
            return RegValue("sz", decode_hex_string(data))
        return RegValue("binary", data)
    if stripped == "-":
        return RegValue("delete", None)
    raise ValueError("unsupported value: %s" % stripped[:40])


def parse_reg(text: str) -> List[Session]:
    sessions: List[Session] = []
    current_session: Optional[Session] = None
    current_key = ""

    for raw_line in join_continuations(text.splitlines()):
        line = raw_line.strip()
        if not line or line.startswith(";") or line.startswith("#"):
            continue
        if line.startswith("Windows Registry Editor") or line.upper() == "REGEDIT4":
            continue

        if line.startswith("[") and line.endswith("]"):
            current_key = line[1:-1]
            current_session = None
            marker_index = current_key.lower().find(SESSION_MARKER.lower())
            if marker_index < 0:
                continue
            remainder = current_key[marker_index + len(SESSION_MARKER):]
            if not remainder.startswith("\\"):
                continue
            raw_name = remainder[1:]
            if "\\" in raw_name:
                # Subkeys below a session are not part of the session values.
                continue
            if not raw_name:
                continue
            current_session = Session(
                name=unquote(raw_name),
                raw_name=raw_name,
            )
            sessions.append(current_session)
            continue

        if current_session is None or not line:
            continue

        if line.startswith("@"):
            # Default value; not useful for sessions.
            continue
        if not line.startswith('"'):
            continue

        try:
            value_name, index = parse_quoted(line, 0)
            rest = line[index:].lstrip()
            if not rest.startswith("="):
                continue
            value_text = rest[1:].strip()
            value = parse_value(value_text)
        except ValueError as exc:
            print(
                "warning: could not parse value in [%s]: %s (%s)"
                % (current_key, line[:80], exc),
                file=sys.stderr,
            )
            continue

        if value_name.lower() in SECRET_VALUE_NAMES and isinstance(value.data, str):
            value = RegValue(value.kind, "<redacted>")
        current_session.values[value_name] = value

    return sessions


def normalize(session: Session) -> Dict[str, Any]:
    protocol = session.text("Protocol", "ssh").lower() or "ssh"
    host = session.text("HostName")
    username = session.text("UserName")
    key_path = session.text("PublicKeyFile")
    proxy_method = session.dword("ProxyMethod", 0)
    proxy_host = session.text("ProxyHost")
    proxy_port = session.dword("ProxyPort", 0)
    proxy_username = session.text("ProxyUsername")
    proxy_command = session.text("ProxyCommand")
    port_forwardings = session.text("PortForwardings")
    remote_command = session.text("RemoteCommand")
    # PuTTY stores the keepalive seconds in PingIntervalSecs; PingInterval is
    # the separate boolean-ish "enable" setting on some versions.
    ping_interval = session.dword("PingIntervalSecs", session.dword("PingInterval", 0))
    agent_forwarding = bool(session.dword("AgentFwd", 0) or session.dword("AgentForwarding", 0))
    x11_forwarding = bool(session.dword("X11Forwarding", 0))
    port = session.dword("PortNumber", 22 if protocol == "ssh" else 0)

    key_needs_conversion = key_path.lower().endswith(".ppk")
    key_needs_relocation = bool(key_path) and (
        re.match(r"^[A-Za-z]:\\", key_path) is not None
        or key_path.lower().startswith("\\\\")
    )

    notes: List[str] = []
    if protocol != "ssh":
        notes.append("protocol %r is not supported by the SSH MVP" % protocol)
    if not host:
        notes.append("HostName is empty")
    if key_needs_conversion:
        notes.append("PPK key must be converted to OpenSSH format")
    if key_needs_relocation:
        notes.append("Windows key path must be relocated on macOS")
    if proxy_method != 0:
        notes.append("proxy must be mapped manually")
    if port_forwardings:
        notes.append("port forwardings must be mapped manually")
    if remote_command:
        notes.append("remote command is included in the SSH command")

    supported = protocol == "ssh" and bool(host)
    ssh_command: Optional[str] = None
    if supported:
        args: List[str] = ["ssh"]
        if port and port != 22:
            args.extend(["-p", str(port)])
        if key_path and not key_needs_conversion and not key_needs_relocation:
            args.extend(["-i", key_path])
        if ping_interval > 0:
            args.extend(["-o", "ServerAliveInterval=%d" % ping_interval])
        if agent_forwarding:
            args.append("-A")
        if x11_forwarding:
            args.append("-X")
        target = "%s@%s" % (username, host) if username else host
        args.append(target)
        if remote_command:
            args.append(remote_command)
        ssh_command = " ".join(shlex.quote(part) for part in args)

    return {
        "name": session.name,
        "rawName": session.raw_name,
        "protocol": protocol,
        "host": host,
        "port": port,
        "username": username,
        "publicKeyFile": key_path,
        "keyNeedsConversion": key_needs_conversion,
        "keyNeedsRelocation": key_needs_relocation,
        "proxy": {
            "method": proxy_method,
            "methodName": PROXY_METHODS.get(proxy_method, "unknown"),
            "host": proxy_host,
            "port": proxy_port,
            "username": proxy_username,
            "command": proxy_command,
        },
        "portForwardings": port_forwardings,
        "remoteCommand": remote_command,
        "pingInterval": ping_interval,
        "agentForwarding": agent_forwarding,
        "x11Forwarding": x11_forwarding,
        "supported": supported,
        "sshCommand": ssh_command,
        "notes": notes,
    }


def print_sessions(sessions: List[Dict[str, Any]]) -> None:
    print("PuTTY sessions: %d" % len(sessions))
    for index, session in enumerate(sessions, 1):
        print()
        print("%d. %s" % (index, session["name"]))
        print("   protocol: %s" % session["protocol"])
        print("   host: %s" % (session["host"] or "(empty)"))
        print("   port: %s" % session["port"])
        print("   user: %s" % (session["username"] or "(default)"))
        if session["publicKeyFile"]:
            print("   key: %s" % session["publicKeyFile"])
        if session["proxy"]["method"]:
            proxy = session["proxy"]
            print(
                "   proxy: %s %s:%s"
                % (proxy["methodName"], proxy["host"], proxy["port"])
            )
        if session["portForwardings"]:
            print("   forwards: %s" % session["portForwardings"])
        if session["remoteCommand"]:
            print("   remote command: %s" % session["remoteCommand"])
        print("   ssh: %s" % (session["sshCommand"] or "(not generated)"))
        for note in session["notes"]:
            print("   note: %s" % note)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reg_file", type=Path, help="PuTTY .reg export")
    parser.add_argument("--json", action="store_true", help="emit normalized JSON")
    args = parser.parse_args()

    if not args.reg_file.exists():
        print("error: file not found: %s" % args.reg_file, file=sys.stderr)
        return 2

    try:
        text = decode_reg_file(args.reg_file)
        sessions = parse_reg(text)
    except OSError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2
    except ValueError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2

    normalized = [normalize(session) for session in sessions]
    if args.json:
        print(json.dumps(normalized, indent=2))
    else:
        print_sessions(normalized)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
