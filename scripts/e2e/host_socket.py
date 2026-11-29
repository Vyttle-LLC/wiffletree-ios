#!/usr/bin/env python3
"""Gives a headless Wiffletree host the human's commands for the end-to-end check, over its socket.

Usage: host_socket.py <data folder> <client credential> <step> [arguments]

  prepare <project name>              creates the project, turns remote access on, opens pairing
                                      mode and prints the pairing QR code's payload
  terminal-code <device id>           gives the device Control, allows terminals from this Mac
                                      and prints the payload of a setup code for it
  terminal-allow <device id> <key id> allows the key once the host takes it
"""
import json
import socket
import sys
import time
import uuid


class Host:
    def __init__(self, data_dir: str, credential: str) -> None:
        connection = socket.socket(socket.AF_UNIX)
        connection.connect(f"{data_dir}/host.sock")
        self.lines = connection.makefile("rwb")
        self.send({"hello": {
            "protocols": [2, 2],
            "app_version": "e2e",
            "client": {"name": "wiffletree-ios end-to-end", "kind": "script"},
            "capabilities": [],
            "credential": credential,
        }})
        answer = json.loads(self.lines.readline())
        if "welcome" not in answer:
            sys.exit(f"The host refused Hello: {answer}")

    def send(self, value: dict) -> None:
        self.lines.write(json.dumps(value).encode() + b"\n")
        self.lines.flush()

    def reply(self, kind: str, **fields) -> dict:
        request_id = str(uuid.uuid4())
        self.send({"version": 2, "id": request_id, "command": {"type": kind, **fields}})
        while True:
            reply = json.loads(self.lines.readline())
            if reply.get("id") == request_id:
                return reply

    def command(self, kind: str, **fields):
        reply = self.reply(kind, **fields)
        if reply.get("error"):
            sys.exit(f"{kind}: {reply['error']}")
        return reply.get("result")


def prepare(host: Host, project: str) -> None:
    host.command("create_project", name=project)
    access = host.command("set_remote_access", enabled=True)
    if access.get("error"):
        sys.exit(f"Remote access is on but not listening: {access['error']}")
    host.command("open_pairing")
    print(json.dumps(host.command("pairing_qr")["payload"]))


def terminal_code(host: Host, device_id: str) -> None:
    host.command("set_device_level", device_id=device_id, level="control")
    # A caller on this Mac counts as loopback, whichever of its addresses it connects to.
    host.command("terminal_set_network", network="127.0.0.0/8", allowed=True)
    print(json.dumps(host.command("terminal_enroll_open", device_id=device_id)["payload"]))


def terminal_allow(host: Host, device_id: str, key_id: str) -> None:
    # The host refuses for the request's first 6 seconds.
    for _ in range(20):
        reply = host.reply("terminal_allow", device_id=device_id, key_id=key_id)
        if not reply.get("error"):
            return
        time.sleep(0.5)
    sys.exit(f"terminal_allow: {reply['error']}")


STEPS = {"prepare": prepare, "terminal-code": terminal_code, "terminal-allow": terminal_allow}

if __name__ == "__main__":
    data_folder, client_credential, step, *arguments = sys.argv[1:]
    STEPS[step](Host(data_folder, client_credential), *arguments)
