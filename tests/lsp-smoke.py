#!/usr/bin/env python3
"""Minimal LSP smoke test: start a server, open one file, ask for symbols/hover.

Usage: lsp-smoke.py ROOT FILE LANGUAGE_ID -- COMMAND [ARGS...]

Prints a one-line verdict plus any server stderr/log messages, so a missing
mount or env var in the language-server sandbox shows up as a concrete error.
Exit 0 when the server initialized and answered documentSymbol.
"""

import json
import os
import subprocess
import sys
import threading
import time

TIMEOUT = float(os.environ.get("LSP_SMOKE_TIMEOUT", "60"))


def main() -> int:
    sep = sys.argv.index("--")
    root, path, lang = sys.argv[1:sep]
    cmd = sys.argv[sep + 1 :]
    root, path = os.path.abspath(root), os.path.abspath(path)
    uri = "file://" + path

    proc = subprocess.Popen(
        cmd,
        cwd=root,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    assert proc.stdin and proc.stdout and proc.stderr
    stdin, stdout, stderr = proc.stdin, proc.stdout, proc.stderr
    stderr_lines: list[str] = []
    threading.Thread(
        target=lambda: [
            stderr_lines.append(l.decode(errors="replace").rstrip()) for l in stderr
        ],
        daemon=True,
    ).start()

    msgs: list[dict] = []
    lock = threading.Condition()

    def reader() -> None:
        out = stdout
        while True:
            headers = {}
            while True:
                line = out.readline()
                if not line:
                    with lock:
                        lock.notify_all()
                    return
                line = line.decode().strip()
                if not line:
                    break
                k, _, v = line.partition(":")
                headers[k.lower()] = v.strip()
            body = out.read(int(headers["content-length"]))
            msg = json.loads(body)
            # Answer server->client requests so servers that wait on them proceed.
            if "id" in msg and "method" in msg:
                result = (
                    [None] * len(msg.get("params", {}).get("items", []))
                    if msg["method"] == "workspace/configuration"
                    else None
                )
                send({"jsonrpc": "2.0", "id": msg["id"], "result": result})
            with lock:
                msgs.append(msg)
                lock.notify_all()

    def send(obj: dict) -> None:
        data = json.dumps(obj).encode()
        try:
            stdin.write(b"Content-Length: %d\r\n\r\n" % len(data) + data)
            stdin.flush()
        except (BrokenPipeError, ValueError):
            pass

    def wait_for(msg_id: int):
        deadline = time.time() + TIMEOUT
        with lock:
            while time.time() < deadline:
                for m in msgs:
                    if m.get("id") == msg_id and "method" not in m:
                        return m
                if proc.poll() is not None:
                    return None
                lock.wait(timeout=0.5)
        return None

    threading.Thread(target=reader, daemon=True).start()
    send(
        {
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {
                "processId": os.getpid(),
                "rootUri": "file://" + root,
                "workspaceFolders": [{"uri": "file://" + root, "name": "w"}],
                "capabilities": {
                    "textDocument": {
                        "documentSymbol": {"hierarchicalDocumentSymbolSupport": True},
                        "hover": {"contentFormat": ["plaintext"]},
                    },
                    "workspace": {"configuration": True, "workspaceFolders": True},
                },
            },
        }
    )
    init = wait_for(1)
    verdict = "FAIL"
    detail = ""
    if init is None:
        detail = f"no initialize response (exit={proc.poll()})"
    elif "error" in init:
        detail = f"initialize error: {init['error']}"
    else:
        send({"jsonrpc": "2.0", "method": "initialized", "params": {}})
        with open(path) as f:
            text = f.read()
        send(
            {
                "jsonrpc": "2.0",
                "method": "textDocument/didOpen",
                "params": {
                    "textDocument": {
                        "uri": uri,
                        "languageId": lang,
                        "version": 1,
                        "text": text,
                    }
                },
            }
        )
        time.sleep(float(os.environ.get("LSP_SMOKE_SETTLE", "2")))
        send(
            {
                "jsonrpc": "2.0",
                "id": 2,
                "method": "textDocument/documentSymbol",
                "params": {"textDocument": {"uri": uri}},
            }
        )
        sym = wait_for(2)
        if sym is None:
            detail = f"no documentSymbol response (exit={proc.poll()})"
        elif "error" in sym:
            detail = f"documentSymbol error: {sym['error']}"
        else:
            names = [s.get("name") for s in (sym.get("result") or [])]
            verdict = "OK" if names else "EMPTY"
            detail = f"symbols={names[:6]}"
    diags = [
        d["message"]
        for m in msgs
        if m.get("method") == "textDocument/publishDiagnostics"
        for d in m["params"].get("diagnostics", [])
    ]
    logs = [
        m["params"]["message"]
        for m in msgs
        if m.get("method") in ("window/logMessage", "window/showMessage")
        and m["params"].get("type", 4) <= 2
    ]
    send({"jsonrpc": "2.0", "id": 3, "method": "shutdown"})
    send({"jsonrpc": "2.0", "method": "exit"})
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()
    print(f"{verdict}: {detail}")
    for d in diags[:4]:
        print("  diag:", d[:200])
    for l in logs[:6]:
        print("  log :", l[:300])
    for l in [l for l in stderr_lines if l][:8]:
        print("  err :", l[:300])
    return 0 if verdict == "OK" else 1


if __name__ == "__main__":
    sys.exit(main())
