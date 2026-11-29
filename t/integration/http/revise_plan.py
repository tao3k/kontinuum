#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Exercise disconnected clients against a running Kontinuum HTTP service."""
import argparse
import http.client
import json
import os
import socket
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import urlencode, urlsplit


def exercise(base_url):
    url = urlsplit(base_url)

    def request(method, path, payload=None, expected=200):
        # A new socket per operation, including both concurrent deliveries.
        client = http.client.HTTPConnection(url.hostname, url.port, timeout=90)
        try:
            client.request(method, path, json.dumps(payload) if payload is not None else None,
                           {"Content-Type": "application/json", "Connection": "close"})
            response = client.getresponse()
            result = json.loads(response.read())
            assert response.status == expected, (method, path, response.status, result)
            return result
        finally:
            client.close()

    health = request("GET", "/health")
    assert health["engine"] == "kontinuum"
    policy = {
        "quotes": {"Q": 180, "R": 180, "S": 190},
        "clauses": [{"id": "A", "preferred": "Q", "budget": 300},
                    {"id": "B", "preferred": "Q", "fallback": "S", "budget": 200},
                    {"id": "C", "preferred": "R", "budget": 200}],
    }
    first = request("POST", "/v1/plans", policy)
    plan = first["plan_id"]
    resource = "/v1/plans?" + urlencode({"id": plan})
    first_rows = first["clauses"]
    assert first["revision"] == 1 and first["tool_calls"] == 3
    assert {k: v["quote"] for k, v in first_rows.items()} == {"A": "Q", "B": "Q", "C": "R"}

    def receipts():
        return [row for row in request("GET", "/v1/writes")["writes"] if row.get("session_id") == plan]

    writes = receipts()
    assert len(writes) == 3
    assert {r["write_id"] for r in writes} == {r["receipt"]["write_id"] for r in first_rows.values()}
    assert all(row["receipt"]["arguments"] == {"clause": k, "budget": row["budget"]}
               for k, row in first_rows.items())
    update = {"plan_id": plan, "base_revision": 1, "event_id": "supplier-Q-2", "fact": "Q", "price": 240}
    path = "/v1/plans/facts"
    other = request("POST", "/v1/plans", {"quotes": {"Q": 150}, "clauses": [policy["clauses"][0]]})
    other_resource = "/v1/plans?" + urlencode({"id": other["plan_id"]})
    try:
        # Q=301 leaves A without an authorized supplier. No part may commit.
        request("POST", path, dict(update, event_id="reject", price=301), 409)
        assert request("GET", resource) == first
        with ThreadPoolExecutor(max_workers=2) as clients:
            a, b = clients.map(lambda _: request("POST", path, update), range(2))
        second = request("GET", resource)
        assert second == a == b
        assert second["revision"] == 2 and second["quotes"]["Q"] == 240
        assert sorted(second["readers"]) == ["A", "B"] and second["changed_clauses"] == ["B"]
        rows = second["clauses"]
        assert rows["A"] == first_rows["A"] and rows["C"] == first_rows["C"]
        assert rows["B"]["quote"] == "S" and rows["B"]["resumed_from"] == 1
        assert [rows[k]["evaluations"] for k in "ABC"] == [1, 2, 1]
        assert [rows[k]["resumes"] for k in "ABC"] == [0, 1, 0]
        assert rows["B"]["receipt"] == first_rows["B"]["receipt"]
        writes_after = receipts()
        assert second["tool_calls"] == first["tool_calls"] and writes_after == writes
        assert request("GET", resource + "&revision=1") == first
        request("POST", path, dict(update, price=241), 409)
        request("POST", path, dict(update, event_id="stale"), 409)
        # A later change back to exactly the cap consumes B's successor cut.
        third = request("POST", path, dict(update, event_id="supplier-Q-3", base_revision=2, price=200))
        assert third["revision"] == 3 and third["clauses"]["B"]["quote"] == "Q"
        assert third["clauses"]["B"]["resumed_from"] == 2
        assert third["clauses"]["B"]["resumes"] == 2 and receipts() == writes
        assert request("POST", path, update) == second
        assert request("GET", resource) == third
        assert request("GET", other_resource) == other
        fourth = request("POST", path, dict(update, event_id="supplier-Q-4", base_revision=3, price=199))
        assert fourth["revision"] == 4 and fourth["changed_clauses"] == []
        assert fourth["clauses"] == third["clauses"] and fourth["tool_calls"] == 3
        evidence = {
            "server": {k: health[k] for k in ("engine", "http_stack", "device", "model")},
            "revision_1": first,
            "revision_2": second,
            "writes_before_update": writes,
            "writes_after_update": writes_after,
            "concurrent_reply_revisions": [a["revision"], b["revision"]],
        }
    finally:
        request("DELETE", resource)
        request("DELETE", other_resource)
    request("GET", resource, expected=404)
    return evidence


def start_and_exercise(binary, model_dir):
    # Run on loopback. This subprocess and every plan created by the test are
    # owned by this invocation, even when a request or an assertion fails.
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    root = Path(__file__).resolve().parents[3]
    url = f"http://127.0.0.1:{port}"
    loadpath = subprocess.check_output(["just", "--evaluate", "kontinuum_loadpath"],
                                       cwd=root, text=True).strip()
    env = dict(os.environ, KONTINUUM_PORT=str(port), KONTINUUM_MODEL_DIR=str(model_dir.resolve()),
               KONTINUUM_QUANT="fp16", KONTINUUM_PLAN_LOADPATH=loadpath,
               KONTINUUM_PLAN_SOURCE=str(root / "server/http-gateway/plan-semantics.ss"))
    with tempfile.TemporaryDirectory() as tmp:
        logfile = Path(tmp) / "server.log"
        with logfile.open("w") as log:
            proc = subprocess.Popen([str(binary.resolve()), "-:p2,max-heap=2G,debug=q"], cwd=root,
                                    env=env, stdout=log, stderr=subprocess.STDOUT)
            try:
                deadline = time.monotonic() + 60
                while f"READY on {url}" not in logfile.read_text():
                    if proc.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError(f"server start failed (exit={proc.poll()})")
                    time.sleep(0.1)
                return exercise(url)
            except Exception:
                print(logfile.read_text(), flush=True)
                raise
            finally:
                proc.terminate()
                try:
                    proc.wait(5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    target = parser.add_mutually_exclusive_group(required=True)
    target.add_argument("base_url", nargs="?")
    target.add_argument("--server", type=Path, help="start the packaged service on a private port")
    parser.add_argument("--model-dir", type=Path, default=Path(".cache/models/Qwen2.5-0.5B-Instruct"))
    args = parser.parse_args()
    if args.server:
        report = start_and_exercise(args.server, args.model_dir)
    else:
        report = exercise(args.base_url)
    print(json.dumps(report, indent=2, sort_keys=True))
