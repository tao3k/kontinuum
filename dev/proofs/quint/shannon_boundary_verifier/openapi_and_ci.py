# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
from __future__ import annotations

import json
import pathlib
import re
import sys
from typing import Dict, List
from .state_and_gates import (
    REPO_ROOT, SYNC_MODES, TIERS, MIGRATIONS,
    MAX_LNZ_DRIFT_MILLI, TAU_CERT_MILLI_NATS, MAX_TTFT_REGRESSION_BPS,
    MAX_VSYNC_SLICE_US, MAX_INFLIGHT_CMDBUFS, MAX_HOST_JITTER_PCT,
)
from .contracts_and_waves import check_scheme_sexp_balance
from .exhaustive_and_mutants import MUTANTS
from .governance_and_mesh import GOV_MUTANTS



def verify_openapi_json_schema_bidirectional_parity() -> Dict[str, object]:
    manifest_path = REPO_ROOT / "runtime/residency/manifests/tile-crucible-open-tuning-openapi.json"
    raw_txt = manifest_path.read_text(encoding="utf-8")
    assert "llm-feedback-v1" not in raw_txt and "llm-feedback-v2" not in raw_txt
    doc = json.loads(raw_txt)

    assert doc["openapi"] == "3.1.0"
    assert doc["jsonSchemaDialect"] == "https://json-schema.org/draft/2020-12/schema"

    expected_paths = [
        "/v1/tile-crucible/openapi.json",
        "/v1/tile-crucible/telemetry",
        "/v1/tile-crucible/verify-boundary",
        "/v1/tile-crucible/measure-wave",
        "/v1/tile-crucible/capture-calibration",
        "/v1/tile-crucible/recover-catalog",
        "/v1/tile-crucible/adapt",
        "/v1/tile-crucible/stage-machine",
        "/v1/tile-crucible/rollback",
        "/v1/tile-crucible/federated-capsule",
        "/v1/admin/config/tile-catalog",
        "/v1/admin/config/tile-catalog/status",
        "/v1/admin/config/tile-catalog/schema",
        "/v1/admin/config/tile-catalog/plan",
        "/v1/admin/config/tile-catalog/json",
        "/v1/admin/config/tile-catalog/rollback",
    ]
    paths_obj = doc["paths"]
    assert list(paths_obj.keys()) == expected_paths, (
        f"OpenAPI route mismatch: {set(paths_obj.keys()) ^ set(expected_paths)}"
    )

    # Verify zero dangling $refs and zero orphan component schemas
    schemas = doc["components"]["schemas"]
    refs_found = set()

    def walk_refs(node: object) -> None:
        if isinstance(node, dict):
            if "$ref" in node:
                ref = node["$ref"]
                assert isinstance(ref, str) and ref.startswith("#/components/schemas/"), f"Bad $ref: {ref}"
                target = ref.split("#/components/schemas/", 1)[1]
                assert target in schemas, f"Dangling $ref target: {target}"
                refs_found.add(target)
            for v in node.values():
                walk_refs(v)
        elif isinstance(node, list):
            for item in node:
                walk_refs(item)

    walk_refs(doc["paths"])
    walk_refs(schemas)
    orphan_schemas = set(schemas.keys()) - refs_found
    assert not orphan_schemas, f"Orphan unused component schemas found: {orphan_schemas}"

    # Verify strict additionalProperties: false on all request envelopes
    strict_envelopes = (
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
    for sname in strict_envelopes:
        assert schemas[sname].get("additionalProperties") is False, f"{sname} missing additionalProperties: false"

    # Verify 1-to-1 numeric bounds & enums against Lean 4 / Quint / Scheme
    dre = schemas["DistortionRiskEnvelope"]["properties"]
    assert dre["batch_ulp_diff"]["const"] == 0
    assert dre["cow_ulp_diff"]["const"] == 0
    assert dre["ln_z_drift_milli"]["maximum"] == MAX_LNZ_DRIFT_MILLI
    assert dre["risk_milli_nats"]["maximum"] == TAU_CERT_MILLI_NATS
    assert dre["ttft_regression_bps"]["maximum"] == MAX_TTFT_REGRESSION_BPS
    assert dre["vsync_slice_us"]["maximum"] == MAX_VSYNC_SLICE_US
    assert dre["inflight_cmdbufs"]["maximum"] == MAX_INFLIGHT_CMDBUFS
    assert dre["host_jitter_pct"]["maximum"] == MAX_HOST_JITTER_PCT

    wbe = schemas["WaveBoundaryEdge"]["properties"]
    assert tuple(wbe["sync_mode"]["enum"]) == SYNC_MODES
    assert tuple(wbe["prod_tier"]["enum"]) == TIERS
    assert tuple(wbe["cons_tier"]["enum"]) == TIERS
    assert tuple(wbe["residency_migration"]["enum"]) == MIGRATIONS

    ece = schemas["EpistemicCutEnvelope"]["properties"]
    assert ece["m_cone_overlap_count"]["const"] == 0
    assert ece["m_cone_parallel_holes"]["minimum"] == 1
    assert ece["gqa_fold_ratio"]["minimum"] == 1

    sc = schemas["SolverCalibration"]["properties"]
    for fac in ("coalesced_narrow_factor", "zero_shift_factor", "fp32_epilogue_factor"):
        assert sc[fac]["minimum"] == 0.25 and sc[fac]["maximum"] == 4.0

    tcd = schemas["TileCatalogConfigDocument"]["properties"]
    assert tcd["target-platform-id"].get("readOnly") is True
    assert tcd["max-sram-ceiling-bytes"].get("readOnly") is True
    assert tcd["require-bundle-digest-seal"]["const"] is True
    assert tcd["turn-pin-catalog-snapshot"]["const"] is True
    assert tcd["zero-hot-path-eval"]["const"] is True
    assert tcd["drift-threshold-bps"]["minimum"] == 10100 and tcd["drift-threshold-bps"]["maximum"] == 30000

    tcp_props = schemas["TileCatalogConfigPatch"]["properties"]
    assert "target-platform-id" not in tcp_props
    assert "max-sram-ceiling-bytes" not in tcp_props

    assert len(schemas["MeasureWaveRequest"]["properties"]["wave_preset"]["enum"]) == 6
    assert len(schemas["AdaptCrucibleRequest"]["properties"]["preset"]["enum"]) == 9
    assert len(schemas["FederatedCapsuleAdmissionResponse"]["properties"]["outcome"]["enum"]) == 12
    assert "openapi_digest" in schemas["QuiescentTelemetryResponse"]["properties"]

    # Bidirectional HTTP route & loader parity across Scheme & Justfile & JD Org-Contract
    tco_txt = (REPO_ROOT / "server/http-plane/tile-crucible-openapi.ss").read_text(encoding="utf-8")
    tcs_txt = (REPO_ROOT / "server/http-plane/tile-crucible-serving.ss").read_text(encoding="utf-8")
    dcio_txt = (REPO_ROOT / "runtime/config/dynamic-config-io.ss").read_text(encoding="utf-8")
    http_build = (REPO_ROOT / "server/http-plane/build.ss").read_text(encoding="utf-8")
    bench_just = (REPO_ROOT / "dev/just/bench.just").read_text(encoding="utf-8")
    org_spec = (
        REPO_ROOT / "docs/40-49-specs/45.01-tile-crucible-shannon-boundary-and-open-tuning.org"
    ).read_text(encoding="utf-8")

    assert http_build.index('"tile-crucible-openapi"') < http_build.index('"tile-crucible-serving"')
    assert "tile-crucible-openapi-digest" in tco_txt and "export-tile-crucible-openapi-file!" in tco_txt
    assert '"openapi_digest"' in tcs_txt
    for route in expected_paths[:10]:
        assert f'"{route}"' in tcs_txt, f"Route {route} missing from tile-crucible-serving.ss"
    assert '"/v1/admin/config/tile-catalog/openapi.json"' in tcs_txt
    assert '"/v1/admin/config/tile-catalog/status"' in tcs_txt
    assert "dynamic-config-active-tile-catalog-status-hash" in dcio_txt and "make-quiescent-tile-catalog-admin-http-dispatch" in tcs_txt
    assert "export-open-tuning-schema" in bench_just
    assert "jd-45-01-25" in org_spec and "tile-crucible-open-tuning-openapi.json" in org_spec

    h = 1469598103934665603
    for b in raw_txt.encode("utf-8"):
        h = ((h ^ b) * 1099511628211) & 0x7FFFFFFFFFFFFFFF
    openapi_digest = f"fnv64:{h:016x}"

    return {
        "openapi_version": doc["openapi"],
        "json_schema_dialect": doc["jsonSchemaDialect"],
        "manifest_bytes": len(raw_txt.encode("utf-8")),
        "openapi_fnv64_digest": openapi_digest,
        "sealed_routes_verified": len(expected_paths),
        "tile_crucible_routes": 10,
        "tile_catalog_admin_routes": 6,
        "component_schemas_verified": len(schemas),
        "dangling_refs": 0,
        "orphan_schemas": len(orphan_schemas),
        "strict_request_envelopes": len(strict_envelopes),
        "legacy_v1_v2_schemas": 0,
        "cold_slots_excluded_from_online_patch": True,
        "org_contract_section_verified": "jd-45-01-25",
    }



def verify_ci_contract_gatekeeper_and_reference_wire_client() -> Dict[str, object]:
    sys.path.insert(0, str(REPO_ROOT / "dev"))
    import verify_openapi_contract_gate as ci_gate

    gate_rep = ci_gate.run_ci_contract_gate()
    assert gate_rep["ok"] is True
    assert gate_rep["ci_gate_mutants_killed"] == 6

    proofs_just = (REPO_ROOT / "dev/just/proofs.just").read_text(encoding="utf-8")
    bench_just = (REPO_ROOT / "dev/just/bench.just").read_text(encoding="utf-8")
    org_spec = (
        REPO_ROOT / "docs/40-49-specs/45.01-tile-crucible-shannon-boundary-and-open-tuning.org"
    ).read_text(encoding="utf-8")
    assert "verify-openapi-contract-gate:" in proofs_just
    assert "drill-weaver-marlin-wire" in bench_just
    assert "jd-45-01-26" in org_spec

    total_mutants = len(MUTANTS) + len(GOV_MUTANTS) + gate_rep["ci_gate_mutants_injected"]
    total_killed = len(MUTANTS) + len(GOV_MUTANTS) + gate_rep["ci_gate_mutants_killed"]
    assert total_mutants == 30 and total_killed == 30

    return {
        "pinned_openapi_digest": gate_rep["pinned_openapi_digest"],
        "constitutional_gpu_backends_verified": gate_rep["constitutional_gpu_backends_verified"],
        "cohort_routing_verified": gate_rep["cohort_routing_functions_verified"],
        "wire_routes_exercised": gate_rep["weaver_marlin_loopback_wire_conformance"]["sealed_routes_exercised"],
        "wire_roundtrips_schema_validated": gate_rep["weaver_marlin_loopback_wire_conformance"]["schema_validated_wire_roundtrips"],
        "ci_gate_mutants_killed": f"{gate_rep['ci_gate_mutants_killed']}/{gate_rep['ci_gate_mutants_injected']}",
        "cumulative_red_blue_mutants_killed": f"{total_killed}/{total_mutants}",
        "cumulative_kill_rate_pct": 100.0,
        "org_contract_section_verified": "jd-45-01-26",
    }

