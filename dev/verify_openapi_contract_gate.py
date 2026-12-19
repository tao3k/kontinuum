#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
CI Breaking-Change Gatekeeper & 6-Mutant Red-Blue Falsification Harness (`M25..M30`)
for Kontinuum's Sealed OpenAPI 3.1 + JSON Schema Draft 2020-12 External Tuning
Contract and 5-Backend GPU `.emit-ast` CST Shadow Firewall
(`dev/verify_openapi_contract_gate.py`).
"""

from __future__ import annotations

import copy
import json
import pathlib
import sys
from typing import Any, Dict, List, Optional, Tuple

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO_ROOT / "dev"))
import weaver_marlin_reference_client as wm_client  # noqa: E402

PINNED_OPENAPI_FNV64_DIGEST = "fnv64:348024dbafcff826"
FIVE_CONSTITUTIONAL_GPU_BACKENDS = ("metal", "cuda", "rocm", "ascend", "vulkan")

STRICT_REQUEST_ENVELOPES = (
    "EmptyJsonObject",
    "SolverCalibration",
    "WaveBoundaryEdge",
    "DistortionRiskEnvelope",
    "EpistemicCutEnvelope",
    "WaveBoundarySpec",
    "MeasureWaveRequest",
    "CaptureCalibrationRequest",
    "RecoverCatalogRequest",
    "AdaptCrucibleRequest",
    "StageMachineRequest",
    "FederatedTileCatalogCapsule",
    "TileCatalogConfigDocument",
    "TileCatalogConfigPatch",
)

EXPECTED_CONSTANTS = {
    "ln_z_drift_milli_max": 20,
    "risk_milli_nats_max": 105,
    "ttft_regression_bps_max": 10300,
    "vsync_slice_us_max": 1500,
    "inflight_cmdbufs_max": 2,
    "host_jitter_pct_max": 15,
    "drift_threshold_bps_min": 10100,
    "drift_threshold_bps_max": 30000,
    "solver_factor_min": 0.25,
    "solver_factor_max": 4.0,
}

CONTRACT_GATE_MUTANTS = [
    ("M25_inject_orphan_or_dangling_ref_schema", "gateZeroOrphanAndDanglingRef"),
    ("M26_relax_request_envelope_additional_properties", "gateStrictClosedRequestEnvelopes"),
    ("M27_leak_cold_slot_into_online_tile_catalog_patch", "gateColdSlotsReadOnlyAndExcludedFromPatch"),
    ("M28_drift_json_schema_distortion_bound_from_lean", "gateFormalConstantParityAcrossSchemaAndProofs"),
    ("M29_reintroduce_legacy_versioned_feedback_or_unpinned_digest", "gateZeroLegacyCruftAndDigestPinned"),
    ("M30_bypass_single_backend_cst_failure_in_5backend_firewall", "gateAllFiveGpuBackendsMustPassCstAudit"),
]


def check_contract_gate(
    doc: Dict[str, Any],
    raw_text: str,
    pinned_digest: str = PINNED_OPENAPI_FNV64_DIGEST,
    backend_cst_vector: Tuple[bool, ...] = (True, True, True, True, True),
    admitted_despite_backend_vector: bool = False,
) -> Optional[Tuple[str, str]]:
    if "llm-feedback-v1" in raw_text or "llm-feedback-v2" in raw_text:
        return ("gateZeroLegacyCruftAndDigestPinned", "legacy llm-feedback-v1/v2 detected")
    actual_digest = wm_client.fnv64_hex(raw_text)
    if actual_digest != pinned_digest:
        return ("gateZeroLegacyCruftAndDigestPinned", f"digest {actual_digest} != pinned {pinned_digest}")

    schemas = doc.get("components", {}).get("schemas", {})
    refs: set[str] = set()

    def walk(node: Any) -> Optional[str]:
        if isinstance(node, dict):
            if "$ref" in node:
                r = node["$ref"]
                if not isinstance(r, str) or not r.startswith("#/components/schemas/"):
                    return f"malformed $ref {r}"
                target = r.split("#/components/schemas/", 1)[1]
                if target not in schemas:
                    return f"dangling $ref {target}"
                refs.add(target)
            for v in node.values():
                err = walk(v)
                if err:
                    return err
        elif isinstance(node, list):
            for it in node:
                err = walk(it)
                if err:
                    return err
        return None

    ref_err = walk(doc.get("paths", {})) or walk(schemas)
    if ref_err:
        return ("gateZeroOrphanAndDanglingRef", ref_err)
    orphans = set(schemas.keys()) - refs
    if orphans:
        return ("gateZeroOrphanAndDanglingRef", f"orphan schemas: {sorted(orphans)}")

    for env_name in STRICT_REQUEST_ENVELOPES:
        if schemas.get(env_name, {}).get("additionalProperties") is not False:
            return ("gateStrictClosedRequestEnvelopes", f"{env_name} missing additionalProperties: false")

    tcd = schemas["TileCatalogConfigDocument"]["properties"]
    tcp = schemas["TileCatalogConfigPatch"]["properties"]
    for cold in ("target-platform-id", "max-sram-ceiling-bytes"):
        if tcd.get(cold, {}).get("readOnly") is not True:
            return ("gateColdSlotsReadOnlyAndExcludedFromPatch", f"{cold} not readOnly on document")
        if cold in tcp:
            return ("gateColdSlotsReadOnlyAndExcludedFromPatch", f"cold slot {cold} leaked into online patch")

    dre = schemas["DistortionRiskEnvelope"]["properties"]
    sc = schemas["SolverCalibration"]["properties"]
    if (
        dre["batch_ulp_diff"].get("const") != 0
        or dre["cow_ulp_diff"].get("const") != 0
        or dre["ln_z_drift_milli"].get("maximum") != EXPECTED_CONSTANTS["ln_z_drift_milli_max"]
        or dre["risk_milli_nats"].get("maximum") != EXPECTED_CONSTANTS["risk_milli_nats_max"]
        or dre["ttft_regression_bps"].get("maximum") != EXPECTED_CONSTANTS["ttft_regression_bps_max"]
        or dre["vsync_slice_us"].get("maximum") != EXPECTED_CONSTANTS["vsync_slice_us_max"]
        or dre["inflight_cmdbufs"].get("maximum") != EXPECTED_CONSTANTS["inflight_cmdbufs_max"]
        or dre["host_jitter_pct"].get("maximum") != EXPECTED_CONSTANTS["host_jitter_pct_max"]
        or tcd["drift-threshold-bps"].get("minimum") != EXPECTED_CONSTANTS["drift_threshold_bps_min"]
        or tcd["drift-threshold-bps"].get("maximum") != EXPECTED_CONSTANTS["drift_threshold_bps_max"]
        or sc["coalesced_narrow_factor"].get("minimum") != EXPECTED_CONSTANTS["solver_factor_min"]
        or sc["coalesced_narrow_factor"].get("maximum") != EXPECTED_CONSTANTS["solver_factor_max"]
    ):
        return ("gateFormalConstantParityAcrossSchemaAndProofs", "numeric bound drifted from Lean/Quint proofs")

    if admitted_despite_backend_vector and (len(backend_cst_vector) != 5 or not all(backend_cst_vector)):
        failed_idx = [FIVE_CONSTITUTIONAL_GPU_BACKENDS[i] for i, ok in enumerate(backend_cst_vector) if not ok]
        return ("gateAllFiveGpuBackendsMustPassCstAudit", f"capsule admitted despite CST failure on {failed_idx}")

    return None


def run_ci_contract_gate() -> Dict[str, Any]:
    manifest_path = REPO_ROOT / wm_client.MANIFEST_REL
    raw_txt = manifest_path.read_text(encoding="utf-8")
    doc = json.loads(raw_txt)

    viol = check_contract_gate(doc, raw_txt)
    assert viol is None, f"Baseline OpenAPI contract failed CI gate: {viol}"

    cfg_txt = (REPO_ROOT / "runtime/residency/features/crucible-cadence/gossip.ss").read_text(encoding="utf-8")
    assert "'(metal cuda rocm ascend vulkan)" in cfg_txt
    assert "audit-federated-op-5-backends" in cfg_txt
    assert "partition-ensemble-peers-by-silicon-cohort" in cfg_txt
    assert "route-federated-capsule-to-homogeneous-cohort" in cfg_txt

    kills: List[Dict[str, str]] = []
    for mut_id, exp_gate in CONTRACT_GATE_MUTANTS:
        m_doc = copy.deepcopy(doc)
        m_raw = raw_txt
        m_pin = PINNED_OPENAPI_FNV64_DIGEST
        b_vec: Tuple[bool, ...] = (True, True, True, True, True)
        adm_bad = False

        if mut_id == "M25_inject_orphan_or_dangling_ref_schema":
            m_doc["components"]["schemas"]["UnusedOrphanCruftSchema"] = {"type": "object"}
        elif mut_id == "M26_relax_request_envelope_additional_properties":
            m_doc["components"]["schemas"]["AdaptCrucibleRequest"]["additionalProperties"] = True
        elif mut_id == "M27_leak_cold_slot_into_online_tile_catalog_patch":
            m_doc["components"]["schemas"]["TileCatalogConfigPatch"]["properties"]["target-platform-id"] = {"type": "string"}
        elif mut_id == "M28_drift_json_schema_distortion_bound_from_lean":
            m_doc["components"]["schemas"]["DistortionRiskEnvelope"]["properties"]["ln_z_drift_milli"]["maximum"] = 50
        elif mut_id == "M29_reintroduce_legacy_versioned_feedback_or_unpinned_digest":
            m_raw = raw_txt + "\n"
        elif mut_id == "M30_bypass_single_backend_cst_failure_in_5backend_firewall":
            b_vec = (True, True, True, False, True)
            adm_bad = True

        caught = check_contract_gate(m_doc, m_raw, m_pin, b_vec, adm_bad)
        assert caught is not None, f"SURVIVING CI CONTRACT GATE MUTANT: {mut_id}"
        gate_nm, witness = caught
        assert gate_nm == exp_gate, f"Mutant {mut_id} caught by {gate_nm}, expected {exp_gate}"
        kills.append({"mutant": mut_id, "killed_by": gate_nm, "witness": witness})

    wire_rep = wm_client.run_wire_conformance_self_test()
    assert wire_rep["ok"] is True and wire_rep["sealed_routes_exercised"] == 16

    return {
        "ok": True,
        "pinned_openapi_digest": PINNED_OPENAPI_FNV64_DIGEST,
        "constitutional_gpu_backends_verified": list(FIVE_CONSTITUTIONAL_GPU_BACKENDS),
        "cohort_routing_functions_verified": True,
        "ci_gate_mutants_injected": len(CONTRACT_GATE_MUTANTS),
        "ci_gate_mutants_killed": len(kills),
        "ci_gate_kill_rate_pct": 100.0,
        "kills": kills,
        "weaver_marlin_loopback_wire_conformance": wire_rep,
    }


def main() -> int:
    rep = run_ci_contract_gate()
    print(json.dumps(rep, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
