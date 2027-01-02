# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Zero-dependency Python 3 client SDK for Kontinuum's sealed 5-route HTTP API.

Exposes Kontinuum's differentiated inference wedges without requiring Scheme:
  1. Wedge A (Coding Agent): C4 Compaction Shield + Tier-3 SHA-256 KV-Cartridge
  2. Route 1 (Continuation Program VM): `race_verified` / `verify_and_rewind`
  3. Wedge B (0-ULP RLVR / GRPO): `rlvr_rollout` group rollouts with exact
     per-token logprobs, `logits_chain_fnv64`, and O(1) COW prefix sharing
  4. Telemetry: `/health` and `/metrics` (Plan Bytecode, Staged MSL PSOs, C4, VM)
"""

from __future__ import annotations

import json
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional


class KontinuumError(RuntimeError):
    """Raised when Kontinuum rejects a request (e.g. fail-closed HTTP 400)."""

    def __init__(self, status: int, body: Any) -> None:
        self.status = status
        self.body = body
        super().__init__(f"Kontinuum HTTP {status}: {body}")


@dataclass
class ProgramBudget:
    max_tokens: int = 256
    max_branches: int = 4
    max_rewinds: int = 2
    max_wall_ms: int = 20000

    def to_dict(self) -> Dict[str, int]:
        return {
            "max_tokens": int(self.max_tokens),
            "max_branches": int(self.max_branches),
            "max_rewinds": int(self.max_rewinds),
            "max_wall_ms": int(self.max_wall_ms),
        }


@dataclass
class AgentShieldOptions:
    enabled: bool = True
    relocate_volatile: bool = True
    sort_tools: bool = True
    preserve_compaction: bool = True

    def to_dict(self) -> Dict[str, bool]:
        return {
            "enabled": self.enabled,
            "relocate_volatile": self.relocate_volatile,
            "sort_tools": self.sort_tools,
            "preserve_compaction": self.preserve_compaction,
        }


@dataclass
class KvCartridgeOptions:
    id: str
    pin: bool = True
    ttl_ms: int = 600000

    def to_dict(self) -> Dict[str, Any]:
        return {"id": self.id, "pin": self.pin, "ttl_ms": int(self.ttl_ms)}


@dataclass
class KontinuumClient:
    base_url: str = "http://127.0.0.1:8080"
    timeout_s: float = 60.0
    extra_headers: Dict[str, str] = field(default_factory=dict)

    def _request(self, method: str, path: str, payload: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        url = self.base_url.rstrip("/") + path
        data = None
        headers = {"Accept": "application/json", **self.extra_headers}
        if payload is not None:
            data = json.dumps(payload).encode("utf-8")
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=self.timeout_s) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as exc:
            raw = exc.read().decode("utf-8", errors="replace")
            try:
                parsed: Any = json.loads(raw)
            except json.JSONDecodeError:
                parsed = raw
            raise KontinuumError(exc.code, parsed) from exc

    def health(self) -> Dict[str, Any]:
        return self._request("GET", "/health")

    def metrics(self) -> Dict[str, Any]:
        return self._request("GET", "/metrics")

    def models(self) -> Dict[str, Any]:
        return self._request("GET", "/v1/models")

    def chat_with_c4_shield(
        self,
        messages: List[Dict[str, Any]],
        *,
        max_tokens: int = 64,
        temperature: float = 0.0,
        shield: Optional[AgentShieldOptions] = None,
        cartridge: Optional[KvCartridgeOptions] = None,
        tools: Optional[List[Dict[str, Any]]] = None,
        kv_scope: Optional[Dict[str, str]] = None,
    ) -> Dict[str, Any]:
        body: Dict[str, Any] = {
            "messages": messages,
            "max_tokens": int(max_tokens),
            "temperature": float(temperature),
            "stream": False,
            "c4_shield": True,
            "agent_shield": (shield or AgentShieldOptions()).to_dict(),
        }
        if cartridge is not None:
            body["kv_cartridge"] = cartridge.to_dict()
        if tools is not None:
            body["tools"] = tools
        if kv_scope is not None:
            body["kv_scope"] = kv_scope
        return self._request("POST", "/v1/chat/completions", body)

    def run_inference_program(
        self,
        messages: List[Dict[str, Any]],
        *,
        strategy: str = "race_verified",
        branches: int = 4,
        max_branch_tokens: int = 32,
        base_seed: int = 42,
        temperature: float = 0.6,
        verifier: Optional[Dict[str, Any]] = None,
        budget: Optional[ProgramBudget] = None,
        clause_delimiters: Optional[List[str]] = None,
    ) -> Dict[str, Any]:
        prog: Dict[str, Any] = {
            "strategy": strategy,
            "branches": int(branches),
            "max_branch_tokens": int(max_branch_tokens),
            "base_seed": int(base_seed),
            "budget": (budget or ProgramBudget(max_branches=branches)).to_dict(),
        }
        if verifier is not None:
            prog["verifier"] = verifier
        if clause_delimiters is not None:
            prog["clause_delimiters"] = clause_delimiters
        return self._request(
            "POST",
            "/v1/chat/completions",
            {
                "messages": messages,
                "temperature": float(temperature),
                "stream": False,
                "inference_program": prog,
            },
        )

    def run_rlvr_rollout(
        self,
        messages: List[Dict[str, Any]],
        *,
        group_size: int = 8,
        base_seed: int = 20260401,
        turns: int = 1,
        max_tokens: int = 32,
        temperature: float = 0.7,
        verify_0ulp: bool = True,
        return_token_ids: bool = True,
        return_logprobs: bool = True,
        verifier: Optional[Dict[str, Any]] = None,
    ) -> Dict[str, Any]:
        rlvr: Dict[str, Any] = {
            "group_size": int(group_size),
            "base_seed": int(base_seed),
            "turns": int(turns),
            "max_tokens": int(max_tokens),
            "return_token_ids": bool(return_token_ids),
            "return_logprobs": bool(return_logprobs),
            "verify_0ulp": bool(verify_0ulp),
        }
        if verifier is not None:
            rlvr["verifier"] = verifier
        return self._request(
            "POST",
            "/v1/chat/completions",
            {
                "messages": messages,
                "temperature": float(temperature),
                "stream": False,
                "rlvr_rollout": rlvr,
            },
        )
