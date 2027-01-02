#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Zero-Dependency Reference External `Weaver` & `Marlin` OpenAPI 3.1 Wire Client
and 16-Route JSON Schema Draft 2020-12 Loopback TCP Conformance Harness
(`dev/weaver_marlin_reference_client.py`).
"""

from __future__ import annotations

import argparse
import http.server
import json
import pathlib
import re
import sys
import threading
import urllib.error
import urllib.request
from typing import Any, Dict, List, Optional, Tuple

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]
MANIFEST_REL = "runtime/residency/manifests/tile-crucible-open-tuning-openapi.json"


def fnv64_hex(raw_text: str) -> str:
    h = 1469598103934665603
    for b in raw_text.encode("utf-8"):
        h = ((h ^ b) * 1099511628211) & 0x7FFFFFFFFFFFFFFF
    return f"fnv64:{h:016x}"


class SchemaValidationError(ValueError):
    pass


class JsonSchema202012Validator:
    """Zero-dependency recursive JSON Schema Draft 2020-12 structural validator."""

    def __init__(self, openapi_doc: Dict[str, Any]) -> None:
        self.doc = openapi_doc
        self.schemas: Dict[str, Any] = openapi_doc["components"]["schemas"]

    def resolve_ref(self, ref: str) -> Dict[str, Any]:
        prefix = "#/components/schemas/"
        if not ref.startswith(prefix):
            raise SchemaValidationError(f"Unsupported $ref pointer: {ref}")
        name = ref[len(prefix):]
        if name not in self.schemas:
            raise SchemaValidationError(f"Dangling $ref target: {name}")
        return self.schemas[name]

    def validate(self, instance: Any, schema: Dict[str, Any], path: str = "$") -> None:
        if "$ref" in schema:
            self.validate(instance, self.resolve_ref(schema["$ref"]), path)
            return

        if "oneOf" in schema:
            matches = 0
            errors: List[str] = []
            for idx, branch in enumerate(schema["oneOf"]):
                try:
                    self.validate(instance, branch, f"{path}[oneOf:{idx}]")
                    matches += 1
                except SchemaValidationError as exc:
                    errors.append(str(exc))
            if matches != 1:
                raise SchemaValidationError(
                    f"{path}: expected exactly 1 oneOf branch match, got {matches}: {errors}"
                )
            return

        expected_type = schema.get("type")
        if expected_type == "object":
            if not isinstance(instance, dict):
                raise SchemaValidationError(f"{path}: expected object, got {type(instance).__name__}")
            for req_key in schema.get("required", ()):
                if req_key not in instance:
                    raise SchemaValidationError(f"{path}: missing required key '{req_key}'")
            props = schema.get("properties", {})
            if schema.get("additionalProperties") is False:
                extra = set(instance.keys()) - set(props.keys())
                if extra:
                    raise SchemaValidationError(f"{path}: forbidden additionalProperties {sorted(extra)}")
            for k, v in instance.items():
                if k in props:
                    self.validate(v, props[k], f"{path}.{k}")
        elif expected_type == "array":
            if not isinstance(instance, list):
                raise SchemaValidationError(f"{path}: expected array, got {type(instance).__name__}")
            if "minItems" in schema and len(instance) < schema["minItems"]:
                raise SchemaValidationError(f"{path}: array length {len(instance)} < minItems {schema['minItems']}")
            if "items" in schema:
                for idx, elem in enumerate(instance):
                    self.validate(elem, schema["items"], f"{path}[{idx}]")
        elif expected_type == "string":
            if not isinstance(instance, str):
                raise SchemaValidationError(f"{path}: expected string, got {type(instance).__name__}")
            if "minLength" in schema and len(instance) < schema["minLength"]:
                raise SchemaValidationError(f"{path}: string shorter than minLength {schema['minLength']}")
            if "maxLength" in schema and len(instance) > schema["maxLength"]:
                raise SchemaValidationError(f"{path}: string exceeds maxLength {schema['maxLength']}")
            if "pattern" in schema and not re.match(schema["pattern"], instance):
                raise SchemaValidationError(f"{path}: '{instance}' does not match pattern {schema['pattern']}")
        elif expected_type == "integer":
            if isinstance(instance, bool) or not isinstance(instance, int):
                raise SchemaValidationError(f"{path}: expected integer, got {instance!r}")
            if "minimum" in schema and instance < schema["minimum"]:
                raise SchemaValidationError(f"{path}: {instance} < minimum {schema['minimum']}")
            if "maximum" in schema and instance > schema["maximum"]:
                raise SchemaValidationError(f"{path}: {instance} > maximum {schema['maximum']}")
        elif expected_type == "number":
            if isinstance(instance, bool) or not isinstance(instance, (int, float)):
                raise SchemaValidationError(f"{path}: expected number, got {instance!r}")
            if "minimum" in schema and instance < schema["minimum"]:
                raise SchemaValidationError(f"{path}: {instance} < minimum {schema['minimum']}")
            if "maximum" in schema and instance > schema["maximum"]:
                raise SchemaValidationError(f"{path}: {instance} > maximum {schema['maximum']}")
        elif expected_type == "boolean":
            if not isinstance(instance, bool):
                raise SchemaValidationError(f"{path}: expected boolean, got {instance!r}")

        if "const" in schema and instance != schema["const"]:
            raise SchemaValidationError(f"{path}: expected const {schema['const']!r}, got {instance!r}")
        if "enum" in schema and instance not in schema["enum"]:
            raise SchemaValidationError(f"{path}: {instance!r} not in enum {schema['enum']}")

    def validate_operation_request(self, method: str, route: str, body: Optional[Dict[str, Any]]) -> None:
        op = self.doc["paths"][route][method.lower()]
        req_spec = op.get("requestBody")
        if req_spec is None:
            return
        if body is None:
            if req_spec.get("required"):
                raise SchemaValidationError(f"{method} {route}: missing required requestBody")
            return
        schema = req_spec["content"]["application/json"]["schema"]
        self.validate(body, schema, f"REQ({method} {route})")

    def validate_operation_response(self, method: str, route: str, status: int, body: Dict[str, Any]) -> None:
        op = self.doc["paths"][route][method.lower()]
        code_key = str(status)
        if code_key not in op["responses"]:
            raise SchemaValidationError(f"{method} {route}: undocumented status code {status}")
        schema = op["responses"][code_key]["content"]["application/json"]["schema"]
        self.validate(body, schema, f"RESP({method} {route} -> {status})")


class _ReferenceQuiescentState:
    """Deterministic reference state machine mirroring `tile-crucible-serving.ss`."""

    def __init__(self, raw_openapi: str, openapi_doc: Dict[str, Any]) -> None:
        self.raw_openapi = raw_openapi
        self.openapi_doc = openapi_doc
        self.openapi_digest = fnv64_hex(raw_openapi)
        self.epoch_id = 1
        self.fence_gen = 1
        self.active_gen = 1
        self.turn_active = False
        self.has_pending = False
        self.cas_conflicts = 0
        self.staged_deferrals = 0
        self.immediate_commits = 0
        self.rollbacks = 0
        self.platform_id = "macos-apple-pro"
        self.sram_bytes = 32768
        self.user_case_zero_shift_lock = 1.2400
        self.cn_factor = 0.9642
        self.zs_factor = self.user_case_zero_shift_lock
        self.fp_factor = 1.0315
        self.drift_bps = 11500
        self.bundle_dir = ""
        self.bundle_digest = "fnv64:0bfe8875b5981ac5"
        self.cal_digest = "fnv64:453412fcc5205812"

    def telemetry(self) -> Dict[str, Any]:
        return {
            "ok": True,
            "openapi_digest": self.openapi_digest,
            "active_epoch_id": self.epoch_id,
            "active_fence_gen": self.fence_gen,
            "pinned_fence_gen": self.fence_gen if self.turn_active else 0,
            "active_platform_id": self.platform_id,
            "adaptation_tier": "crystallized-poo",
            "artifact_digest": self.bundle_digest,
            "active_op_count": 12,
            "promoted_op_count": 3,
            "quiescent": not self.turn_active,
            "has_pending_staged": self.has_pending,
            "turn_active": self.turn_active,
            "fence_think_open": self.turn_active,
            "immediate_commits": self.immediate_commits,
            "staged_deferrals": self.staged_deferrals,
            "boundary_commits": 0,
            "rollbacks": self.rollbacks,
            "cas_conflicts": self.cas_conflicts,
            "weight_reloads": 0,
            "torn_reads": 0,
            "solver_calibration": {
                "coalesced_narrow_factor": self.cn_factor,
                "zero_shift_factor": self.zs_factor,
                "fp32_epilogue_factor": self.fp_factor,
            },
            "available_presets": [
                "apple-silicon-combat",
                "fused-rmsnorm-gemm",
                "fused-rmsnorm-swiglu-ffn",
                "fused-rope-shortlist",
                "formal-verified",
                "fused-sparse-moe-gate-up",
                "fused-moe-mega-prefill",
                "recurrent-gdn-cow-state",
                "epistemic-super-attention",
            ],
        }

    def swap_receipt(self, admitted: bool, outcome: str, pending: bool = False) -> Dict[str, Any]:
        return {
            "admitted": admitted,
            "outcome": outcome,
            "epoch_id": self.epoch_id,
            "fence_gen": self.fence_gen,
            "selected_route": "quiescent-epoch-cas",
            "platform_id": self.platform_id,
            "adaptation_tier": "crystallized-poo",
            "artifact_digest": self.bundle_digest,
            "promoted_op_count": 3 if admitted else 0,
            "kv_reusable": True,
            "weight_reloads": 0,
            "torn_reads": 0,
            "pending": pending,
        }


def _make_reference_handler(st: _ReferenceQuiescentState):
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *args: Any) -> None:
            return

        def _send(self, code: int, payload: Any, raw_str: Optional[str] = None) -> None:
            data = (raw_str if raw_str is not None else json.dumps(payload)).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _read_json(self) -> Optional[Dict[str, Any]]:
            clen = int(self.headers.get("Content-Length", "0"))
            if clen <= 0:
                return {}
            raw = self.rfile.read(clen).decode("utf-8")
            return json.loads(raw)

        def do_GET(self) -> None:
            if self.path in ("/v1/tile-crucible/openapi.json", "/v1/admin/config/tile-catalog/openapi.json"):
                self._send(200, None, raw_str=st.raw_openapi)
            elif self.path == "/v1/tile-crucible/telemetry":
                self._send(200, st.telemetry())
            elif self.path == "/v1/admin/config/tile-catalog":
                self._send(200, {
                    "profile-id": "tile-catalog-default",
                    "target-platform-id": st.platform_id,
                    "max-sram-ceiling-bytes": st.sram_bytes,
                    "catalog-bundle-dir": st.bundle_dir,
                    "coalesced-narrow-factor": st.cn_factor,
                    "zero-shift-factor": st.zs_factor,
                    "fp32-epilogue-factor": st.fp_factor,
                    "drift-threshold-bps": st.drift_bps,
                    "auto-persist-cadence-promotions": True,
                    "require-bundle-digest-seal": True,
                    "turn-pin-catalog-snapshot": True,
                    "zero-hot-path-eval": True,
                })
            elif self.path == "/v1/admin/config/tile-catalog/status":
                self._send(200, {
                    "ok": True,
                    "domain": "tile-catalog",
                    "active_gen": st.active_gen,
                    "target_platform_id": st.platform_id,
                    "max_sram_ceiling_bytes": st.sram_bytes,
                    "cold_slots": ["target-platform-id", "max-sram-ceiling-bytes"],
                    "catalog_bundle_dir": st.bundle_dir,
                    "bundle_configured": bool(st.bundle_dir),
                    "drift_threshold_bps": st.drift_bps,
                    "auto_persist_cadence_promotions": True,
                    "solver_calibration": {
                        "coalesced_narrow_factor": st.cn_factor,
                        "zero_shift_factor": st.zs_factor,
                        "fp32_epilogue_factor": st.fp_factor,
                    },
                    "formal_seals": {
                        "require_bundle_digest_seal": True,
                        "turn_pin_catalog_snapshot": True,
                        "zero_hot_path_eval": True,
                    },
                    "on_disk_bundle": {
                        "manifest_present": True,
                        "calibration_present": True,
                        "bundle_digest": st.bundle_digest,
                        "calibration_digest": st.cal_digest,
                        "calibration_digests_match": True,
                        "manifest_platform_id": st.platform_id,
                        "platform_homogeneous_match": True,
                        "capture_source": "deterministic-blind-tape-reference",
                        "epoch_count": 3,
                        "unique_op_count": 3,
                        "promoted_content_keys": ["e8125a01bc3490f1", "920c4d8877ab1122", "4f77a29901cc5544"],
                        "preflight_sealed_ok": True,
                    },
                    "quiescent_coordinator": st.telemetry(),
                })
            elif self.path == "/v1/admin/config/tile-catalog/schema":
                self._send(200, {
                    "domain_id": "tile-catalog",
                    "schema_version": 1,
                    "cold_slots": ["target-platform-id", "max-sram-ceiling-bytes"],
                    "slots": [
                        {"name": "target-platform-id", "cold": True},
                        {"name": "max-sram-ceiling-bytes", "cold": True},
                        {"name": "drift-threshold-bps", "cold": False},
                    ],
                })
            else:
                self._send(404, {"ok": False, "error": "not-found"})

        def do_POST(self) -> None:
            body = self._read_json() or {}
            if self.path == "/v1/tile-crucible/verify-boundary":
                d = body.get("distortion_envelope", {})
                e0 = (body.get("boundary_edges") or [{}])[0]
                if d.get("batch_ulp_diff", 0) > 0:
                    self._send(422, {"ok": False, "admitted": False, "reason": "batch-0ulp-invariance-violated"})
                elif e0.get("prod_tier") != e0.get("cons_tier") and e0.get("sync_mode") == "fused-in-register":
                    self._send(422, {"ok": False, "admitted": False, "reason": "silent-cross-tier-edge-forbidden"})
                else:
                    self._send(200, {
                        "ok": True,
                        "admitted": True,
                        "reason": "admitted",
                        "saved_Wait_us": 8.316,
                        "entropy_waste_bytes_cut": 57344,
                        "verified_convergence_velocity": 26.67,
                    })
            elif self.path == "/v1/tile-crucible/measure-wave":
                self._send(200, {
                    "ok": True,
                    "winner_sync_mode": "tile-lamport-overlap",
                    "drain_baseline_us": 24.874,
                    "winner_wave_us": 22.499,
                    "speedup_vs_drain": 1.106,
                    "transition_count": 3,
                    "total_staging_bytes_saved": 393472,
                    "total_saved_migration_us": 46.776,
                    "mode_receipts": [{"mode": "tile-lamport-overlap", "latency_us": 22.499}],
                })
            elif self.path == "/v1/tile-crucible/capture-calibration":
                self._send(200, {
                    "ok": True,
                    "schema": "dsl/crucible-hardware-calibration",
                    "platform_id": st.platform_id,
                    "capture_source": "deterministic-blind-tape-reference",
                    "hardware_healthy": True,
                    "coalesced_narrow_factor": st.cn_factor,
                    "zero_shift_factor": 0.9418,
                    "fp32_epilogue_factor": st.fp_factor,
                    "total_staging_bytes_saved": 393472,
                    "total_saved_migration_us": 46.776,
                    "wave_lamport_latencies_us": [18.784, 22.499, 18.421, 15.533, 15.998, 16.926],
                    "dynamic_overlay_json": "{\"ops\":{\"coalesced-narrow-factor\":0.9642}}",
                    "calibration_digest": st.cal_digest,
                })
            elif self.path == "/v1/tile-crucible/recover-catalog":
                exp = body.get("expected_base_gen")
                if exp is not None and exp != st.fence_gen:
                    st.cas_conflicts += 1
                    self._send(409, {
                        "ok": False,
                        "admitted": False,
                        "swap_receipt": st.swap_receipt(False, "stale-base-gen-conflict"),
                        "telemetry": st.telemetry(),
                    })
                else:
                    st.epoch_id += 1
                    st.fence_gen += 1
                    st.immediate_commits += 1
                    self._send(200, {
                        "ok": True,
                        "admitted": True,
                        "bundle_digest": st.bundle_digest,
                        "calibration_digest": st.cal_digest,
                        "swap_receipt": st.swap_receipt(True, "committed-quiescent"),
                        "telemetry": st.telemetry(),
                    })
            elif self.path == "/v1/tile-crucible/adapt":
                exp = body.get("expected_base_gen")
                if exp is not None and exp != st.fence_gen:
                    st.cas_conflicts += 1
                    self._send(409, {
                        "ok": False,
                        "outcome": "stale-base-gen-conflict",
                        "artifact_digest": st.bundle_digest,
                        "crucible_id": body.get("preset", "apple-silicon-combat"),
                        "pareto_winner_count": 0,
                        "promoted_op_count": 0,
                        "llm_feedback": {"summary": "stale-base-gen-conflict"},
                        "swap_receipt": st.swap_receipt(False, "stale-base-gen-conflict"),
                        "telemetry": st.telemetry(),
                    })
                else:
                    st.epoch_id += 1
                    st.fence_gen += 1
                    st.immediate_commits += 1
                    self._send(200, {
                        "ok": True,
                        "outcome": "committed-quiescent",
                        "artifact_digest": st.bundle_digest,
                        "crucible_id": body.get("preset", "apple-silicon-combat"),
                        "candidate_count": 6,
                        "trials_executed": 6,
                        "pareto_winner_count": 2,
                        "promoted_op_count": 2,
                        "formal_cas_tier": "funflow-verified",
                        "hardware_dispatches": 12,
                        "compiled_psos": 2,
                        "llm_feedback": {"winner_profile": "narrow-verify-16-pad4"},
                        "swap_receipt": st.swap_receipt(True, "committed-quiescent"),
                        "telemetry": st.telemetry(),
                    })
            elif self.path == "/v1/tile-crucible/stage-machine":
                st.epoch_id += 1
                st.fence_gen += 1
                st.immediate_commits += 1
                self._send(200, {
                    "ok": True,
                    "swap_receipt": st.swap_receipt(True, "committed-quiescent"),
                    "telemetry": st.telemetry(),
                })
            elif self.path == "/v1/tile-crucible/rollback":
                st.rollbacks += 1
                st.epoch_id = max(1, st.epoch_id - 1)
                st.fence_gen += 1
                self._send(200, {
                    "ok": True,
                    "swap_receipt": st.swap_receipt(True, "rolled-back"),
                    "telemetry": st.telemetry(),
                })
            elif self.path == "/v1/tile-crucible/federated-capsule":
                cap = body.get("capsule", body)
                trusted = body.get("trusted_peer_dids", [])
                sdid = cap.get("sender_did", "")
                pplat = cap.get("target_platform_id", "")
                psram = cap.get("max_sram_ceiling_bytes", 0)
                specs = cap.get("promoted_op_specs", [])
                base_resp = {
                    "sender_did": sdid,
                    "local_platform_id": st.platform_id,
                    "peer_platform_id": pplat,
                    "local_sram_ceiling_bytes": st.sram_bytes,
                    "peer_sram_ceiling_bytes": psram,
                    "weight_reloads": 0,
                    "torn_reads": 0,
                }
                if trusted and sdid not in trusted:
                    self._send(403, {
                        **base_resp,
                        "ok": False,
                        "admitted": False,
                        "outcome": "untrusted-ensemble-peer-did",
                        "verified_op_count": 0,
                        "verified_backends_count": 0,
                        "telemetry": st.telemetry(),
                    })
                elif pplat != st.platform_id:
                    self._send(422, {
                        **base_resp,
                        "ok": False,
                        "admitted": False,
                        "outcome": "heterogeneous-silicon-catalog-rejected",
                        "verified_op_count": 0,
                        "verified_backends_count": 0,
                        "telemetry": st.telemetry(),
                    })
                elif any("mega-prefill-64" in sp for sp in specs):
                    self._send(422, {
                        **base_resp,
                        "ok": False,
                        "admitted": False,
                        "outcome": "local-shadow-synthesis-rejected",
                        "verified_op_count": 0,
                        "verified_backends_count": 0,
                        "telemetry": st.telemetry(),
                    })
                else:
                    st.epoch_id += 1
                    st.fence_gen += 1
                    st.cn_factor = cap["coalesced_narrow_factor"]
                    self._send(200, {
                        **base_resp,
                        "ok": True,
                        "admitted": True,
                        "outcome": "committed-quiescent",
                        "verified_op_count": len(specs),
                        "verified_backends_count": 5,
                        "active_epoch_id": st.epoch_id,
                        "pending_quiescent": False,
                        "evolution_layer_updated": True,
                        "telemetry": st.telemetry(),
                    })
            elif self.path == "/v1/admin/config/tile-catalog/plan":
                if "target-platform-id" in body or "max-sram-ceiling-bytes" in body:
                    self._send(422, {"ok": False, "domain": "tile-catalog", "doctor_ok": False, "error": "cold-slot-immutable"})
                else:
                    self._send(200, {
                        "ok": True,
                        "domain": "tile-catalog",
                        "doctor_ok": True,
                        "next_bundle_digest": st.bundle_digest,
                    })
            elif self.path == "/v1/admin/config/tile-catalog/json":
                if "target-platform-id" in body or "max-sram-ceiling-bytes" in body:
                    self._send(422, {"ok": False, "active_gen": st.active_gen, "detail": "cold-slot-immutable"})
                else:
                    st.active_gen += 1
                    st.epoch_id += 1
                    st.fence_gen += 1
                    if "drift-threshold-bps" in body:
                        st.drift_bps = body["drift-threshold-bps"]
                    self._send(200, {"ok": True, "active_gen": st.active_gen, "detail": "reloaded-quiescent"})
            elif self.path == "/v1/admin/config/tile-catalog/rollback":
                st.active_gen = max(1, st.active_gen - 1)
                st.epoch_id = max(1, st.epoch_id - 1)
                st.fence_gen += 1
                st.rollbacks += 1
                self._send(200, {"ok": True, "active_gen": st.active_gen, "detail": "coupled-rolled-back"})
            else:
                self._send(404, {"ok": False, "error": "not-found"})

    return Handler


def _dispatch_http11_bytes(handler_cls: Any, method: str, route: str, body_bytes: Optional[bytes]) -> Tuple[int, str]:
    import io

    payload = body_bytes or b""
    raw_req = (
        f"{method.upper()} {route} HTTP/1.1\r\n"
        f"Host: 127.0.0.1\r\n"
        f"Content-Type: application/json\r\n"
        f"Content-Length: {len(payload)}\r\n"
        f"Connection: close\r\n\r\n"
    ).encode("utf-8") + payload

    class _BytesSocket:
        def __init__(self, req_buf: bytes) -> None:
            self._r = io.BytesIO(req_buf)
            self._w = io.BytesIO()

        def makefile(self, mode: str, *args: Any, **kwargs: Any) -> Any:
            return self._r if "r" in mode else self._w

        def sendall(self, data: bytes) -> None:
            self._w.write(data)

        def close(self) -> None:
            return

    sock = _BytesSocket(raw_req)
    handler_cls(sock, ("127.0.0.1", 0), None)
    resp_bytes = sock._w.getvalue()
    head, _, raw_body = resp_bytes.partition(b"\r\n\r\n")
    status_line = head.splitlines()[0].decode("utf-8")
    status_code = int(status_line.split()[1])
    return status_code, raw_body.decode("utf-8")


class WeaverMarlinReferenceClient:
    """Strict schema-enforcing HTTP/1.1 client for external Weaver & Marlin tuners."""

    def __init__(
        self,
        base_url: str,
        manifest_path: Optional[pathlib.Path] = None,
        inproc_handler_cls: Optional[Any] = None,
    ) -> None:
        mpath = manifest_path or (REPO_ROOT / MANIFEST_REL)
        self.local_raw = mpath.read_text(encoding="utf-8")
        self.local_digest = fnv64_hex(self.local_raw)
        self.openapi_doc = json.loads(self.local_raw)
        self.validator = JsonSchema202012Validator(self.openapi_doc)
        self.base_url = base_url.rstrip("/")
        self.inproc_handler_cls = inproc_handler_cls
        self.routes_exercised: set[str] = set()
        self.wire_calls = 0

    def call(
        self,
        method: str,
        route: str,
        body: Optional[Dict[str, Any]] = None,
        validate_req: bool = True,
    ) -> Tuple[int, Dict[str, Any], str]:
        if validate_req:
            self.validator.validate_operation_request(method, route, body)
        data = None if body is None else json.dumps(body).encode("utf-8")
        if self.inproc_handler_cls is not None:
            status, raw_resp = _dispatch_http11_bytes(self.inproc_handler_cls, method, route, data)
        else:
            req = urllib.request.Request(
                f"{self.base_url}{route}",
                data=data,
                method=method.upper(),
                headers={"Content-Type": "application/json"} if data is not None else {},
            )
            try:
                with urllib.request.urlopen(req, timeout=5.0) as resp:
                    status = resp.status
                    raw_resp = resp.read().decode("utf-8")
            except urllib.error.HTTPError as err:
                status = err.code
                raw_resp = err.read().decode("utf-8")
        parsed = json.loads(raw_resp)
        self.validator.validate_operation_response(method, route, status, parsed)
        self.routes_exercised.add(route)
        self.wire_calls += 1
        return status, parsed, raw_resp


def run_wire_conformance_session(
    base_url: str,
    inproc_handler_cls: Optional[Any] = None,
    transport_mode: str = "tcp-http11",
) -> Dict[str, Any]:
    cli = WeaverMarlinReferenceClient(base_url, inproc_handler_cls=inproc_handler_cls)

    s_oa, oa_doc, oa_raw = cli.call("GET", "/v1/tile-crucible/openapi.json")
    assert s_oa == 200 and oa_doc["openapi"] == "3.1.0"
    remote_digest = fnv64_hex(oa_raw)
    assert remote_digest == cli.local_digest

    s_tel, tel, _ = cli.call("GET", "/v1/tile-crucible/telemetry")
    assert s_tel == 200 and tel.get("openapi_digest") == remote_digest
    pinned_gen = tel["active_fence_gen"]

    s_cfg, cfg_doc, _ = cli.call("GET", "/v1/admin/config/tile-catalog")
    assert s_cfg == 200 and cfg_doc["target-platform-id"] == "macos-apple-pro"
    locked_zs = cfg_doc["zero-shift-factor"]

    s_st, st_doc, _ = cli.call("GET", "/v1/admin/config/tile-catalog/status")
    assert s_st == 200 and st_doc["formal_seals"]["zero_hot_path_eval"] is True

    s_sch, sch_doc, _ = cli.call("GET", "/v1/admin/config/tile-catalog/schema")
    assert s_sch == 200 and "target-platform-id" in sch_doc["cold_slots"]

    valid_boundary = {
        "schema": "dsl/wave-boundary-spec",
        "boundary_edges": [{
            "sync_mode": "tile-lamport-overlap",
            "prod_tier": "warm-uma",
            "cons_tier": "hot-gpu",
            "residency_migration": "emmu/zero-copy-uma-map",
            "sufficient_stat": "sparse-u32-index-map",
            "prod_cow": False,
            "cons_cow": False,
            "combined_sram_bytes": 24576,
            "combined_icache_ops": 32,
            "raw_bytes": 65536,
            "projected_bytes": 8192,
            "epistemic_min_bytes": 8192,
            "preserved_epistemic_bytes": 8192,
        }],
        "distortion_envelope": {
            "batch_ulp_diff": 0,
            "cow_ulp_diff": 0,
            "ln_z_drift_milli": 8,
            "risk_milli_nats": 64,
            "ttft_regression_bps": 10000,
            "vsync_slice_us": 1200,
            "inflight_cmdbufs": 2,
            "host_jitter_pct": 6,
        },
        "epistemic_envelope": {
            "schema": "dsl/epistemic-cut-envelope",
            "marlin_cut_matched": True,
            "marlin_grant_active": True,
            "donor_rows_adopted": 256,
            "m_cone_parallel_holes": 2,
            "m_cone_overlap_count": 0,
            "gqa_fold_ratio": 8,
        },
    }
    s_vb, vb_ok, _ = cli.call("POST", "/v1/tile-crucible/verify-boundary", valid_boundary)
    assert s_vb == 200 and vb_ok["admitted"] is True

    bad_cross_tier = json.loads(json.dumps(valid_boundary))
    bad_cross_tier["boundary_edges"][0]["sync_mode"] = "fused-in-register"
    s_vb_bad, vb_bad, _ = cli.call("POST", "/v1/tile-crucible/verify-boundary", bad_cross_tier)
    assert s_vb_bad == 422 and vb_bad["reason"] == "silent-cross-tier-edge-forbidden"

    s_mw, mw_doc, _ = cli.call("POST", "/v1/tile-crucible/measure-wave", {
        "wave_preset": "sparse-moe-gate-up-down",
        "compare_all_tiers": True,
        "actuator_mode": "mock",
    })
    assert s_mw == 200 and mw_doc["ok"] is True

    s_cc, cc_doc, _ = cli.call("POST", "/v1/tile-crucible/capture-calibration", {"actuator_mode": "mock"})
    assert s_cc == 200 and cc_doc["calibration_digest"].startswith("fnv64:")

    s_ad_409, ad_409, _ = cli.call("POST", "/v1/tile-crucible/adapt", {
        "preset": "epistemic-super-attention",
        "actuator_mode": "mock",
        "expected_base_gen": pinned_gen + 99,
    })
    assert s_ad_409 == 409 and ad_409["swap_receipt"]["outcome"] == "stale-base-gen-conflict"

    _, tel_repin, _ = cli.call("GET", "/v1/tile-crucible/telemetry")
    s_ad_200, ad_200, _ = cli.call("POST", "/v1/tile-crucible/adapt", {
        "preset": "epistemic-super-attention",
        "actuator_mode": "mock",
        "expected_base_gen": tel_repin["active_fence_gen"],
    })
    assert s_ad_200 == 200 and ad_200["swap_receipt"]["weight_reloads"] == 0

    s_rc, rc_doc, _ = cli.call("POST", "/v1/tile-crucible/recover-catalog", {
        "bundle_dir": "/tmp/kontinuum-live-drill",
        "expected_base_gen": ad_200["telemetry"]["active_fence_gen"],
    })
    assert s_rc == 200 and rc_doc["admitted"] is True

    s_sm, sm_doc, _ = cli.call("POST", "/v1/tile-crucible/stage-machine", {
        "artifact_digest": "fnv64:0bfe8875b5981ac5",
        "ai_op_specs": ["{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"epistemic-super-attention\",\"quant\":\"q2_lm64\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-16-pad4\"}"],
    })
    assert s_sm == 200 and sm_doc["swap_receipt"]["torn_reads"] == 0

    cold_slot_rejected_client_side = False
    try:
        cli.validator.validate_operation_request(
            "POST",
            "/v1/admin/config/tile-catalog/plan",
            {"target-platform-id": "cuda-tensor"},
        )
    except SchemaValidationError:
        cold_slot_rejected_client_side = True
    assert cold_slot_rejected_client_side

    s_pl, pl_doc, _ = cli.call("POST", "/v1/admin/config/tile-catalog/plan", {"drift-threshold-bps": 12200})
    assert s_pl == 200 and pl_doc["doctor_ok"] is True

    s_js, js_doc, _ = cli.call("POST", "/v1/admin/config/tile-catalog/json", {"drift-threshold-bps": 12200})
    assert s_js == 200 and js_doc["ok"] is True

    base_cap = {
        "schema": "dsl/federated-tile-catalog-capsule",
        "sender_did": "did:kontinuum:apple-node-beta",
        "target_platform_id": "macos-apple-pro",
        "max_sram_ceiling_bytes": 32768,
        "epoch_id": 3,
        "pareto_speedup_bps": 12850,
        "coalesced_narrow_factor": 0.9510,
        "zero_shift_factor": 0.9100,
        "fp32_epilogue_factor": 1.0210,
        "dynamic_overlay_json": "{\"ops\":{\"coalesced-narrow-factor\":0.951}}",
        "calibration_digest": "fnv64:453412fcc5205812",
        "promoted_content_keys": ["e8125a01bc3490f1"],
        "promoted_op_specs": ["{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"epistemic-super-attention\",\"quant\":\"q2_lm64\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-16-pad4\"}"],
        "bundle_digest": "fnv64:0bfe8875b5981ac5",
        "capsule_seal": "fnv64:348024dbafcff826",
    }
    trusted = ["did:kontinuum:apple-node-beta", "did:kontinuum:cuda-node-gamma"]

    rogue_cap = {**base_cap, "sender_did": "did:kontinuum:rogue-mallory"}
    s_rog, rog_doc, _ = cli.call("POST", "/v1/tile-crucible/federated-capsule", {
        "capsule": rogue_cap,
        "trusted_peer_dids": trusted,
    })
    assert s_rog == 403 and rog_doc["outcome"] == "untrusted-ensemble-peer-did"

    cuda_cap = {**base_cap, "sender_did": "did:kontinuum:cuda-node-gamma", "target_platform_id": "cuda-tensor", "max_sram_ceiling_bytes": 49152}
    s_het, het_doc, _ = cli.call("POST", "/v1/tile-crucible/federated-capsule", {
        "capsule": cuda_cap,
        "trusted_peer_dids": trusted,
    })
    assert s_het == 422 and het_doc["outcome"] == "heterogeneous-silicon-catalog-rejected"

    bad5_cap = {**base_cap, "promoted_op_specs": ["{\"schema\":\"dsl/tile-op-spec-v1\",\"profile\":\"mega-prefill-64\"}" ]}
    s_b5, b5_doc, _ = cli.call("POST", "/v1/tile-crucible/federated-capsule", {
        "capsule": bad5_cap,
        "trusted_peer_dids": trusted,
    })
    assert s_b5 == 422 and b5_doc["outcome"] == "local-shadow-synthesis-rejected"

    s_fc, fc_doc, _ = cli.call("POST", "/v1/tile-crucible/federated-capsule", {
        "capsule": base_cap,
        "trusted_peer_dids": trusted,
    })
    assert s_fc == 200 and fc_doc["verified_backends_count"] == 5

    _, cfg_after, _ = cli.call("GET", "/v1/admin/config/tile-catalog")
    assert abs(cfg_after["zero-shift-factor"] - locked_zs) < 1e-6

    s_arb, arb_doc, _ = cli.call("POST", "/v1/admin/config/tile-catalog/rollback", {})
    assert s_arb == 200 and arb_doc["ok"] is True

    s_crb, crb_doc, _ = cli.call("POST", "/v1/tile-crucible/rollback", {})
    assert s_crb == 200 and crb_doc["swap_receipt"]["outcome"] == "rolled-back"

    expected_16 = set(cli.openapi_doc["paths"].keys())
    assert cli.routes_exercised == expected_16, f"Missing routes: {expected_16 - cli.routes_exercised}"

    return {
        "ok": True,
        "transport_mode": transport_mode,
        "openapi_digest": remote_digest,
        "sealed_routes_exercised": len(cli.routes_exercised),
        "schema_validated_wire_roundtrips": cli.wire_calls,
        "optimistic_cas_409_recovered": True,
        "cold_slot_patch_blocked_client_side": cold_slot_rejected_client_side,
        "r22_heterogeneous_blocked": True,
        "five_backend_shadow_failure_blocked": True,
        "user_case_lock_preserved": True,
        "weight_reloads": 0,
        "torn_reads": 0,
    }


def run_wire_conformance_self_test() -> Dict[str, Any]:
    mpath = REPO_ROOT / MANIFEST_REL
    raw = mpath.read_text(encoding="utf-8")
    doc = json.loads(raw)
    st = _ReferenceQuiescentState(raw, doc)
    handler_cls = _make_reference_handler(st)
    try:
        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler_cls)
    except PermissionError:
        return run_wire_conformance_session(
            "http://127.0.0.1:0",
            inproc_handler_cls=handler_cls,
            transport_mode="http11-bytestream-sandbox",
        )
    port = srv.server_address[1]
    th = threading.Thread(target=srv.serve_forever, daemon=True)
    th.start()
    try:
        return run_wire_conformance_session(f"http://127.0.0.1:{port}", transport_mode="loopback-tcp-http11")
    finally:
        srv.shutdown()
        srv.server_close()


def main() -> int:
    ap = argparse.ArgumentParser(description="Weaver & Marlin OpenAPI 3.1 Wire Conformance Client")
    ap.add_argument("--base-url", default="", help="Live Kontinuum server URL (if empty, runs loopback TCP self-test)")
    ap.add_argument("--self-test", action="store_true", help="Run full 16-route loopback TCP conformance self-test")
    args = ap.parse_args()
    rep = run_wire_conformance_self_test() if (args.self_test or not args.base_url) else run_wire_conformance_session(args.base_url)
    print(json.dumps(rep, indent=2))
    return 0 if rep.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
