"""Offline stdio contract test. No commands are approved or executed."""
import argparse
import json
import os
import select
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", nargs="?", default="build/FlashDive.app/Contents/MacOS/FlashDive")
    parser.add_argument("--prompt", action="store_true", help="Exercise native pending requests and cancel them.")
    args = parser.parse_args()
    p = subprocess.Popen([os.path.abspath(args.binary), "--mcp"], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, bufsize=0)

    def send(method, params=None, seq=None):
        message = {"jsonrpc": "2.0", "method": method, "params": params or {}}
        if seq is not None:
            message["id"] = seq
        p.stdin.write(json.dumps(message).encode() + b"\n")

    def recv(seq):
        assert select.select([p.stdout], [], [], 8)[0], "MCP timeout"
        line = p.stdout.readline()
        assert b"SENSITIVE_FIXTURE" not in line
        value = json.loads(line)
        assert value["jsonrpc"] == "2.0" and value["id"] == seq
        return value

    def tool(name, params, seq):
        send("tools/call", {"name": name, "arguments": params}, seq)

    def status(seq, error=False):
        result = recv(seq)["result"]
        assert result["isError"] == error
        data = json.loads(result["content"][0]["text"])
        assert set(data) <= {"state", "taskId", "error"}
        return data

    try:
        send("tools/list", seq=0)
        assert recv(0)["error"]["code"] == -32002
        send("initialize", {"protocolVersion": "2025-06-18", "clientInfo": {"name": "test", "version": "1"},
                            "capabilities": {}}, "hello")
        server = recv("hello")["result"]
        assert server["protocolVersion"] == "2025-06-18" and set(server["capabilities"]) == {"tools"}
        assert server["serverInfo"]["name"] == "flashdive"
        send("notifications/initialized")
        send("tools/list", seq=1)
        names = {t["name"] for t in recv(1)["result"]["tools"]}
        assert names == {"flashdive_run", "flashdive_status", "flashdive_cancel"}
        send("ping", seq=2)
        assert recv(2)["result"] == {}
        p.stdin.write(b"{bad json\n")
        assert recv(None)["error"]["code"] == -32700
        p.stdin.write(b"x" * 70000 + b"\n")
        assert recv(None)["error"]["code"] == -32700
        for i, invalid in enumerate([{}, {"command": " "}, {"command": "x" * 301}, {"command": 7},
                                     {"command": "x\ny"}, {"command": "forged\u202etext"},
                                     {"command": "SENSITIVE_FIXTURE", "approve": True}], 3):
            tool("flashdive_run", invalid, i)
            assert recv(i)["error"]["code"] == -32602
        tool("flashdive_status", {}, 10)
        assert status(10) == {"state": "idle"}
        tool("flashdive_cancel", {"taskId": "absent"}, 11)
        assert status(11, True)["state"] == "idle"
        tool("glide_status", {}, 110)
        assert status(110) == {"state": "idle"}
        if args.prompt:
            tool("flashdive_run", {"command": "SENSITIVE_FIXTURE · Test only, wait for auto-cancel"}, 12)
            tool("flashdive_status", {}, 13)
            current = status(13)
            assert current["state"] == "awaiting_approval"
            tool("flashdive_run", {"command": "SENSITIVE_FIXTURE"}, 14)
            assert status(14, True)["error"] == "Busy"
            tool("flashdive_cancel", {"taskId": "wrong"}, 15)
            assert status(15, True)["state"] == "awaiting_approval"
            tool("flashdive_cancel", {"taskId": current["taskId"]}, 16)
            assert status(12, True)["state"] == "stopped"
            assert status(16)["state"] == "stopped"
            tool("flashdive_run", {"command": "SENSITIVE_FIXTURE · Cancel this request"}, 17)
            send("notifications/cancelled", {"requestId": 17})
            tool("flashdive_status", {}, 18)
            assert status(18)["state"] == "stopped"
            tool("flashdive_run", {"command": "SENSITIVE_FIXTURE · Disconnect now"}, 19)
        p.stdin.close()
        assert p.wait(timeout=8) == 0 and not p.stdout.read()
        print("MCP PASS · initialize, ping, tools, bounds, privacy, EOF" +
              (", approval, reentry, cancel" if args.prompt else ""))
    finally:
        if p.poll() is None:
            p.kill()
            p.wait()


if __name__ == "__main__":
    main()
