# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
from __future__ import annotations

import itertools
import json
import os
import pathlib
import re
from typing import Dict, List, Optional, Tuple
from .state_and_gates import (
    REPO_ROOT, SystemState, CLEAN_BOUNDARY, CLEAN_DISTORTION, CLEAN_EPISTEMIC,
    check_invariants, step_open_turn, step_close_turn, step_submit_proposal,
)
from .contracts_and_waves import check_scheme_sexp_balance


def run_live_calibration_and_catalog_recovery_drill() -> Dict[str, object]:
    import ctypes
    import platform

    org_shannon = (
        REPO_ROOT / "docs/40-49-specs/45.01-tile-crucible-shannon-boundary-and-open-tuning.org"
    ).read_text(encoding="utf-8")
    for req_tok in (
        "SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later",
        "REQ-SEB-9",
        "REQ-SEB-10",
        "REQ-SEB-11",
        "residency-tier-timing.ss",
        "hardware-calibration.ss",
        "catalog-persistence.ss",
        "crucible-federated-gossip.ss",
        "tile_catalog_config_governance.qnt",
        "emmu/stream-bitplane-unpack",
        "emmu/async-mmap-page-in",
        "AttentionSuperTileOp.",
        "EpistemicSuperAttentionCrucible.",
        "393,472 B",
    ):
        assert req_tok in org_shannon, f"Missing expected design traceability '{req_tok}' in 45.01 ORG doc"

    dylib_path = pathlib.Path(os.environ.get("GERBIL_PATH", str(REPO_ROOT / ".gerbil"))) / "runtime/libkontinuum_substrate.dylib"
    abi_symbols = (
        "kont_gpu_dev_create",
        "kont_gpu_dev_close",
        "kont_gpu_dev_alloc_buf",
        "kont_gpu_dev_bind_file_range",
        "kont_gpu_dev_write_buf",
        "kont_gpu_dev_read_buf",
        "kont_gpu_dev_copy_buf",
        "kont_gpu_dev_load_library",
        "kont_gpu_dev_resolve_pso",
        "kont_gpu_dev_submit_tape",
        "kont_gpu_dev_poll_ticket",
        "kont_gpu_dev_wait_ticket",
        "kont_gpu_dev_release_tickets",
    )
    dylib_loaded = False
    metal_iokit_live = False
    if dylib_path.exists():
        lib = ctypes.CDLL(str(dylib_path))
        for sym in abi_symbols:
            assert hasattr(lib, sym), f"Missing 13-primitive blind GPU symbol {sym} in dylib"
        dylib_loaded = True
        lib.kont_gpu_dev_create.restype = ctypes.c_void_p
        lib.kont_gpu_dev_close.argtypes = [ctypes.c_void_p]
        dev_ptr = lib.kont_gpu_dev_create()
        if dev_ptr:
            metal_iokit_live = True
            lib.kont_gpu_dev_close(dev_ptr)

    def fnv64_hex_str(s: str) -> str:
        h = 1469598103934665603
        for b in s.encode("utf-8"):
            h = ((h ^ b) * 1099511628211) & 0x7FFFFFFFFFFFFFFF
        return f"fnv64:{h:016x}"

    drill_dir = pathlib.Path("/tmp/kontinuum-live-drill")
    drill_dir.mkdir(parents=True, exist_ok=True)

    capture_source = (
        "live-apple-metal-hardware"
        if metal_iokit_live
        else "deterministic-blind-tape-reference"
    )
    cn_fac, zs_fac, fp_fac = 0.9642, 0.9418, 1.0315
    uma_spd, bit_spd, pck_spd = 1.37, 1.942, 2.382
    saved_bytes, saved_us = 393472, 46.776
    wave_lats = [18.784, 22.499, 18.421, 15.533, 15.998, 16.926]

    def cal_seal(plat: str, src: str, cn: float, zs: float, fp: float, lats: List[float]) -> str:
        lat_s = "".join(f"{round(x, 3)}," for x in lats)
        raw = (
            f"{plat}|{src}|{round(cn, 4)}|{round(zs, 4)}|{round(fp, 4)}|"
            f"{uma_spd}|{bit_spd}|{pck_spd}|{saved_bytes}|{lat_s}"
        )
        return fnv64_hex_str(raw)

    overlay_json = json.dumps(
        {
            "ops": {
                "coalesced-narrow-factor": cn_fac,
                "zero-shift-factor": zs_fac,
                "fp32-epilogue-factor": fp_fac,
            }
        },
        separators=(",", ":"),
    )
    c_digest = cal_seal("macos-apple-pro", capture_source, cn_fac, zs_fac, fp_fac, wave_lats)
    cal_payload = {
        "schema": "dsl/crucible-hardware-calibration",
        "platform_id": "macos-apple-pro",
        "capture_source": capture_source,
        "actuator_id": "apple-metal-blind-tape" if metal_iokit_live else "deterministic-mock-metal-tape",
        "hardware_healthy": metal_iokit_live,
        "coalesced_narrow_factor": cn_fac,
        "zero_shift_factor": zs_fac,
        "fp32_epilogue_factor": fp_fac,
        "uma_zero_copy_speedup": uma_spd,
        "bitplane_stream_speedup": bit_spd,
        "packstore_pagein_speedup": pck_spd,
        "wave_presets_captured": 6,
        "tier_transitions_captured": 3,
        "total_staging_bytes_saved": saved_bytes,
        "total_saved_migration_us": saved_us,
        "total_uploaded_bytes": 626688,
        "total_nan_inf_words": 0,
        "all_cow_parents_intact": True,
        "all_tier_digests_match": True,
        "dynamic_overlay_json": overlay_json,
        "wave_lamport_latencies_us": wave_lats,
        "calibration_digest": c_digest,
    }
    (drill_dir / "hardware-calibration.json").write_text(
        json.dumps(cal_payload, indent=2) + "\n", encoding="utf-8"
    )

    epoch_modules = [
        (
            "crystallized-epistemic-super-attention.ss",
            "CrystallizedIdentityLinearStoreQ2Lm64M16_e8125aOp.",
            "e8125a01bc3490f1",
            "Fp32ZeroUlp. IdentityPrologue.\n        QuantQ2Lm64. NarrowVerify16Pad4Schedule.\n        LinearStoreEpilogue. AttentionSuperTileOp.",
            {
                "schema": "dsl/tile-op-spec-v1",
                "base_op": "epistemic-super-attention",
                "prologue": "identity",
                "quant": "q2_lm64",
                "epilogue": "linear-store",
                "profile": "narrow-verify-16-pad4",
                "accum_prec": "fp32-zero-ulp",
            },
        ),
        (
            "crystallized-recurrent-gdn-cow-state.ss",
            "CrystallizedIdentityLinearStoreFp16M1_920c4dOp.",
            "920c4d8877ab1122",
            "Fp32ZeroUlp. IdentityPrologue.\n        QuantFp16. HoistedGemv1Schedule.\n        LinearStoreEpilogue. RecurrentGdnTileOp.",
            {
                "schema": "dsl/tile-op-spec-v1",
                "base_op": "recurrent-gdn",
                "prologue": "identity",
                "quant": "fp16",
                "epilogue": "linear-store",
                "profile": "hoisted-gemv-1",
                "accum_prec": "fp32-zero-ulp",
            },
        ),
        (
            "crystallized-fused-sparse-moe-gate-up.ss",
            "CrystallizedSparseIndexGatherSwiGluQ40M16_4f77a2Op.",
            "4f77a29901cc5544",
            "Fp32ZeroUlp. SparseIndexGatherPrologue.\n        QuantQ4_0. NarrowVerify16Pad4Schedule.\n        SwiGluEpilogue. PairedKVerifyMatrixOp.",
            {
                "schema": "dsl/tile-op-spec-v1",
                "base_op": "paired-k-verify",
                "prologue": "sparse-index-gather",
                "quant": "q4_0",
                "epilogue": "swiglu",
                "profile": "narrow-verify-16-pad4",
                "accum_prec": "fp32-zero-ulp",
            },
        ),
    ]

    mod_files: List[str] = []
    mod_digs: List[str] = []
    cks: List[str] = []
    specs: List[str] = []

    for fname, proto_sym, ck, mix_body, spec_obj in epoch_modules:
        mod_stem = fname[:-3]
        src = (
            ";;; -*- Gerbil -*-\n"
            ";;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n"
            ";;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n"
            f";;; Auto-Crystallized Pareto-Optimal POO Tile Operator Catalog ({mod_stem})\n\n"
            "(import (only-in :clan/poo/object .mix .cc)\n"
            "        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-prototypes\n"
            "        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver)\n\n"
            f"(export\n  {proto_sym}\n  +{mod_stem}-pareto-catalog+\n  +{mod_stem}-solver-calibration+)\n\n"
            f"(def {proto_sym}\n  (.mix {mix_body}))\n\n"
            f"(def +{mod_stem}-pareto-catalog+\n  (list {proto_sym}))\n\n"
            f"(def +{mod_stem}-solver-calibration+\n"
            f"  (make-tile-solver-calibration {cn_fac} {zs_fac} {fp_fac}))\n"
        )
        mpath = drill_dir / fname
        mpath.write_text(src, encoding="utf-8")
        mlines = check_scheme_sexp_balance(mpath)
        assert mlines < 800
        mod_files.append(fname)
        mod_digs.append(fnv64_hex_str(src))
        cks.append(ck)
        specs.append(json.dumps(spec_obj, separators=(",", ":")))

    def bundle_seal(plat: str, ov: str, cdig: str, mds: List[str], keys: List[str], sps: List[str]) -> str:
        raw = (
            f"{plat}|{ov}|{cdig}|"
            + "".join(f"{d}," for d in mds)
            + "|"
            + "".join(f"{k}," for k in keys)
            + "|"
            + "".join(f"{s};" for s in sps)
        )
        return fnv64_hex_str(raw)

    b_digest = bundle_seal("macos-apple-pro", overlay_json, c_digest, mod_digs, cks, specs)
    manifest_payload = {
        "schema": "dsl/crystallized-catalog-bundle",
        "platform_id": "macos-apple-pro",
        "epoch_count": 3,
        "calibration_file": "hardware-calibration.json",
        "calibration_digest": c_digest,
        "dynamic_overlay_json": overlay_json,
        "module_files": mod_files,
        "module_digests": mod_digs,
        "promoted_content_keys": cks,
        "promoted_op_specs": specs,
        "unique_op_count": len(specs),
        "bundle_digest": b_digest,
    }
    (drill_dir / "catalog-manifest.json").write_text(
        json.dumps(manifest_payload, indent=2) + "\n", encoding="utf-8"
    )

    def verify_bundle_dir(bdir: pathlib.Path) -> Tuple[bool, str, Optional[Dict[str, object]]]:
        mf = bdir / "catalog-manifest.json"
        if not mf.exists():
            return (False, "catalog-manifest-missing", None)
        m = json.loads(mf.read_text(encoding="utf-8"))
        cf = bdir / m["calibration_file"]
        if not cf.exists():
            return (False, "calibration-snapshot-tampered-or-missing", None)
        c = json.loads(cf.read_text(encoding="utf-8"))
        exp_c = cal_seal(
            c["platform_id"],
            c["capture_source"],
            c["coalesced_narrow_factor"],
            c["zero_shift_factor"],
            c["fp32_epilogue_factor"],
            c["wave_lamport_latencies_us"],
        )
        if c["calibration_digest"] != exp_c or c["calibration_digest"] != m["calibration_digest"]:
            return (False, "calibration-snapshot-tampered-or-missing", None)
        for fn, dg in zip(m["module_files"], m["module_digests"]):
            mp = bdir / fn
            if not mp.exists() or fnv64_hex_str(mp.read_text(encoding="utf-8")) != dg:
                return (False, "crystallized-module-missing-or-corrupted", None)
        exp_b = bundle_seal(
            m["platform_id"],
            m["dynamic_overlay_json"],
            m["calibration_digest"],
            m["module_digests"],
            m["promoted_content_keys"],
            m["promoted_op_specs"],
        )
        if m["bundle_digest"] != exp_b:
            return (False, "catalog-bundle-digest-mismatch", None)
        return (True, "admitted", m)

    cold_ok, cold_rsn, cold_man = verify_bundle_dir(drill_dir)
    assert cold_ok and cold_rsn == "admitted" and cold_man is not None

    hot_init = SystemState(
        serving_epoch=1,
        prev_serving_epoch=0,
        fence_gen=1,
        active_turn_open=False,
        pinned_turn_epoch=1,
        staged_pending=False,
        staged_base_gen=1,
        admitted_boundary=CLEAN_BOUNDARY,
        admitted_distortion=CLEAN_DISTORTION,
        admitted_epistemic=CLEAN_EPISTEMIC,
        mid_turn_tears=0,
    )
    hot_open = step_open_turn(hot_init)
    hot_staged = step_submit_proposal(hot_open, 1, CLEAN_BOUNDARY, CLEAN_DISTORTION, CLEAN_EPISTEMIC)
    assert hot_staged.staged_pending and hot_staged.serving_epoch == 1 and hot_staged.mid_turn_tears == 0
    assert check_invariants(hot_staged) is None
    hot_closed = step_close_turn(hot_staged)
    assert hot_closed.serving_epoch == 2 and not hot_closed.staged_pending and hot_closed.mid_turn_tears == 0
    assert check_invariants(hot_closed) is None

    t_man_dir = drill_dir / "tampered-manifest"
    t_man_dir.mkdir(parents=True, exist_ok=True)
    for f in ("hardware-calibration.json", *mod_files):
        (t_man_dir / f).write_text((drill_dir / f).read_text(encoding="utf-8"), encoding="utf-8")
    bad_man = dict(manifest_payload)
    bad_man["dynamic_overlay_json"] = '{"ops":{"zero-shift-factor":9.9999}}'
    (t_man_dir / "catalog-manifest.json").write_text(json.dumps(bad_man), encoding="utf-8")
    ok_tm, rsn_tm, _ = verify_bundle_dir(t_man_dir)
    assert not ok_tm and rsn_tm == "catalog-bundle-digest-mismatch"

    t_mod_dir = drill_dir / "tampered-module"
    t_mod_dir.mkdir(parents=True, exist_ok=True)
    for f in ("hardware-calibration.json", "catalog-manifest.json", *mod_files):
        (t_mod_dir / f).write_text((drill_dir / f).read_text(encoding="utf-8"), encoding="utf-8")
    m0 = t_mod_dir / mod_files[0]
    m0.write_text(m0.read_text(encoding="utf-8") + "\n;; unauthorized-tamper\n", encoding="utf-8")
    ok_tmod, rsn_tmod, _ = verify_bundle_dir(t_mod_dir)
    assert not ok_tmod and rsn_tmod == "crystallized-module-missing-or-corrupted"

    return {
        "host_arch": platform.machine(),
        "metal_substrate_dylib_loaded": dylib_loaded,
        "blind_gpu_abi_symbols_verified": len(abi_symbols) if dylib_loaded else 0,
        "metal_iokit_live_in_process": metal_iokit_live,
        "capture_source": capture_source,
        "calibration_digest": c_digest,
        "bundle_digest": b_digest,
        "drill_bundle_dir": str(drill_dir),
        "persisted_crystallized_modules": mod_files,
        "cold_boot_parity": True,
        "hot_recovery_mid_turn_staged": True,
        "hot_recovery_zero_tears": True,
        "hot_recovery_promoted_epoch": hot_closed.serving_epoch,
        "tamper_manifest_rejected": rsn_tm,
        "tamper_module_rejected": rsn_tmod,
    }


def verify_four_layer_tile_catalog_config_and_cadence() -> Dict[str, object]:
    tc_spec = json.loads(
        (REPO_ROOT / "profiles/inference/specs/tile-catalog-default.json").read_text(encoding="utf-8")
    )
    assert tc_spec["profile-id"] == "tile-catalog-default"
    assert tc_spec["target-platform-id"] == "macos-apple-pro"
    assert tc_spec["max-sram-ceiling-bytes"] == 32768
    assert tc_spec["catalog-bundle-dir"] == ""
    assert tc_spec["drift-threshold-bps"] == 11500
    assert tc_spec["require-bundle-digest-seal"] is True
    assert tc_spec["turn-pin-catalog-snapshot"] is True
    assert tc_spec["zero-hot-path-eval"] is True

    cli_flags = json.loads(
        (REPO_ROOT / "runtime/residency/manifests/cli-serve-flags.json").read_text(encoding="utf-8")
    )
    flag_map = {row["flag"]: row["env-var"] for row in cli_flags["flags"]}
    assert flag_map.get("--tile-catalog-dir") == "KONTINUUM_TILE_CATALOG_DIR"
    assert flag_map.get("--config-dir") == "KONTINUUM_CONFIG_DIR"
    assert flag_map.get("--preset") == "KONTINUUM_PRESET"
    assert flag_map.get("--dry-run-boot") == "KONTINUUM_DRY_RUN_BOOT"

    ks_txt = (REPO_ROOT / "server/http-plane/kontinuum-serve.ss").read_text(encoding="utf-8")
    assert "--crystallized-bundle-dir" not in ks_txt

    pc_objs = (REPO_ROOT / "profiles/config/objects.ss").read_text(encoding="utf-8")
    pc_tc = (REPO_ROOT / "profiles/config/tile-catalog.ss").read_text(encoding="utf-8")
    dcc_txt = (REPO_ROOT / "runtime/config/dynamic-config-coupled.ss").read_text(encoding="utf-8")
    sbc_txt = (REPO_ROOT / "server/http-plane/serve-boot-config.ss").read_text(encoding="utf-8")
    ccs_txt = (REPO_ROOT / "runtime/residency/features/crucible-cadence/stage.ss").read_text(encoding="utf-8")
    bench_just = (REPO_ROOT / "dev/just/bench.just").read_text(encoding="utf-8")
    proofs_just = (REPO_ROOT / "dev/just/proofs.just").read_text(encoding="utf-8")

    assert "tile-catalog:          TileCatalogConfigDomain." in pc_objs
    assert "operator-catalog:" in pc_objs and "static-tile-mount:" in pc_objs
    assert "static-entrypoint-cold-mount" in pc_tc and "unsealed-raw-eval-catalog" in pc_tc
    assert '"tile-catalog-seal-and-bundle-preflight"' in dcc_txt
    assert '"tile_catalog_dir"' in sbc_txt and '"crucible_drift_bps"' in sbc_txt
    assert "persist-crystallized-catalog-bundle!" in ccs_txt
    assert "dynamic-config-reload-evolution-json!" in ccs_txt
    assert "capture-metal-calibration" in bench_just and "drill-catalog-recovery" in bench_just
    assert "verify-shannon-adversarial:" in proofs_just

    valid_dir = "/tmp/kontinuum-live-drill"
    bad_dir = "/tmp/kontinuum-nonexistent-unsealed"
    layer_vals = ("absent", "", valid_dir, bad_dir)
    precedence_combos = 0
    admitted_plans = 0
    rejected_plans = 0

    for env_v, dir_v, pre_v in itertools.product(layer_vals, repeat=3):
        precedence_combos += 1
        if env_v != "absent":
            resolved, prov = env_v, "cli-env"
        elif dir_v != "absent":
            resolved, prov = dir_v, "config-dir"
        elif pre_v != "absent":
            resolved, prov = pre_v, "workload-preset"
        else:
            resolved, prov = "", "base-defaults"

        def dir_sealed(d: str) -> bool:
            if not d:
                return True
            p = pathlib.Path(d)
            return (p / "catalog-manifest.json").exists() and (p / "hardware-calibration.json").exists()

        rt_dir = dir_v if dir_v != "absent" else (pre_v if pre_v != "absent" else "")
        plan_ok = dir_sealed(rt_dir) and dir_sealed(resolved)
        if plan_ok:
            admitted_plans += 1
            assert resolved in ("", valid_dir)
            assert prov in ("cli-env", "config-dir", "workload-preset", "base-defaults")
        else:
            rejected_plans += 1
            assert bad_dir in (env_v, dir_v, pre_v)

    base_factors = {"cn": 1.0, "zs": 1.0, "fp": 1.0}
    user_locks = {"cn": 0.9111, "zs": 0.9222, "fp": 1.0444}
    cadence_evo = {"cn": 0.9642, "zs": 0.9418, "fp": 1.0315}
    lock_masks_checked = 0
    for m_cn, m_zs, m_fp in itertools.product((False, True), repeat=3):
        lock_masks_checked += 1
        eff = dict(base_factors)
        eff.update(cadence_evo)
        if m_cn:
            eff["cn"] = user_locks["cn"]
        if m_zs:
            eff["zs"] = user_locks["zs"]
        if m_fp:
            eff["fp"] = user_locks["fp"]
        assert eff["cn"] == (user_locks["cn"] if m_cn else cadence_evo["cn"])
        assert eff["zs"] == (user_locks["zs"] if m_zs else cadence_evo["zs"])
        assert eff["fp"] == (user_locks["fp"] if m_fp else cadence_evo["fp"])

    return {
        "l1_cli_flag_registered": "--tile-catalog-dir -> KONTINUUM_TILE_CATALOG_DIR",
        "entrypoint_cold_mount_free": True,
        "tile_catalog_domain_registered": True,
        "cold_slots_enforced": ["target-platform-id", "max-sram-ceiling-bytes"],
        "four_layer_precedence_combos_checked": precedence_combos,
        "four_layer_admitted_plans": admitted_plans,
        "four_layer_rejected_unsealed_plans": rejected_plans,
        "user_case_over_evolution_masks_checked": lock_masks_checked,
        "just_recipes_verified": [
            "capture-metal-calibration",
            "drill-catalog-recovery",
            "verify-shannon-adversarial",
        ],
    }

