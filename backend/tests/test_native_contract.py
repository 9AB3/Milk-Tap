"""Pipe exact sync payloads between production Swift code and the real API."""

import json
import selectors
import shutil
import subprocess
import sys
from pathlib import Path

import pytest


@pytest.mark.skipif(
    sys.platform != "linux" or not shutil.which("swiftc"),
    reason="Cross-language transport test requires Swift on Linux",
)
def test_two_native_stores(client, sign_in, tmp_path):
    tests = Path(__file__).parent
    ios = tests.parents[1] / "ios"
    binary = tmp_path / "SyncProbe"
    subprocess.run(
        [
            "swiftc",
            *(ios / "Core").glob("*.swift"),
            *(ios / "App/Account/Transport").glob("*.swift"),
            tests / "native/SyncProbe.swift",
            "-o",
            binary,
        ],
        check=True,
        timeout=120,
    )
    _, first = sign_in()
    _, second = sign_in()
    with (
        subprocess.Popen(
            [binary], cwd=tmp_path, stdin=subprocess.PIPE, stdout=subprocess.PIPE
        ) as process,
        selectors.DefaultSelector() as ready,
    ):
        ready.register(process.stdout, selectors.EVENT_READ)
        try:
            for device in [first, second, second, first]:
                assert ready.select(15), "Timed out waiting for sync request"
                body = process.stdout.readline()
                assert body, "Swift client exited early"
                response = client.post(
                    "/v1/sync",
                    headers={**device, "Content-Type": "application/json"},
                    content=body,
                )
                assert response.status_code == 200
                if json.loads(body)["changes"]:
                    replay = client.post(
                        "/v1/sync", headers=device, json=json.loads(body)
                    )
                    assert replay.json() == response.json()
                process.stdin.write(response.content + b"\n")
                process.stdin.flush()
            assert process.wait(timeout=10) == 0
        finally:
            if process.poll() is None:
                process.kill()
