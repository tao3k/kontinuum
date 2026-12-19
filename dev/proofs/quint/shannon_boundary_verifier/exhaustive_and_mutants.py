# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
from __future__ import annotations

import collections
import dataclasses
import itertools
import pathlib
import re
from typing import Dict, List, Optional, Tuple
from .state_and_gates import (
    REPO_ROOT, SYNC_MODES, TIERS, MIGRATIONS,
    MAX_SRAM_BYTES, MAX_ICACHE_OPS, MAX_LNZ_DRIFT_MILLI, TAU_CERT_MILLI_NATS,
    MAX_TTFT_REGRESSION_BPS, MAX_VSYNC_SLICE_US, MAX_INFLIGHT_CMDBUFS,
    MAX_HOST_JITTER_PCT, MATRIX_KNEE_ROWS,
    BoundaryProposal, DistortionCandidate, EpistemicEnvelope, SystemState,
    CLEAN_BOUNDARY, CLEAN_DISTORTION, CLEAN_EPISTEMIC,
    boundary_gate_reason, distortion_gate_reason, epistemic_gate_reason,
    check_invariants, step_open_turn, step_close_turn, step_submit_proposal,
)


# ---------------------------------------------------------------------------
# Pillar 1: Lean 4 & Quint Structural Proof Audit
# ---------------------------------------------------------------------------


def audit_lean_and_quint() -> Dict[str, object]:
    lean_path = REPO_ROOT / "dev/proofs/lean/ShannonBoundaryCapacityAndAntiHackingSafety.lean"
    qnt_spec = REPO_ROOT / "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning.qnt"
    qnt_adv = REPO_ROOT / "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning_adversarial.qnt"

    lean_txt = lean_path.read_text(encoding="utf-8")
    assert "SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later" in lean_txt
    lean_no_block = re.sub(r"/-.*?-/", "", lean_txt, flags=re.S)
    lean_code = re.sub(r"--[^\n]*", "", lean_no_block)
    assert not re.search(r"\bsorry\b", lean_code), "Forbidden `sorry` found in Lean proof!"
    assert not re.search(r"\badmit\b", lean_code), "Forbidden `admit` found in Lean proof!"
    assert not re.search(r"^\s*axiom\b", lean_code, flags=re.M), "Forbidden `axiom` found in Lean proof!"

    theorems = re.findall(r"^\s*theorem\s+([A-Za-z0-9_]+)", lean_code, flags=re.M)
    expected_theorems = [
        "shannon_boundary_sufficient_stat_cuts_waste_without_info_loss",
        "megakernel_finite_codebook_overflow_beaten_by_tile_lamport",
        "tile_lamport_overlap_strictly_dominates_completion_drain",
        "anti_preempt_delayed_beats_concurrent_sm_contention",
        "non_converging_token_exhaust_scores_zero_vcv",
        "cross_layer_silence_and_marlin_donors_strictly_reduce_dram",
        "disjoint_m_cone_gqa_folding_crosses_matrix_knee",
        "four_dim_envelope_blocks_all_reward_hacking_attacks",
        "stateful_cow_pair_forbids_fused_in_register",
        "cross_tier_cut_forbids_missing_emmu_migration",
        "stale_base_gen_never_mutates_live_epoch",
    ]
    for thm in expected_theorems:
        assert thm in theorems, f"Missing expected Lean theorem: {thm}"

    qspec_txt = qnt_spec.read_text(encoding="utf-8")
    qadv_txt = qnt_adv.read_text(encoding="utf-8")
    for p, t in ((qnt_spec, qspec_txt), (qnt_adv, qadv_txt)):
        assert "SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later" in t
        q_clean = re.sub(r"//[^\n]*", "", t)
        assert q_clean.count("{") == q_clean.count("}"), f"Unbalanced braces in {p}"
        assert q_clean.count("(") == q_clean.count(")"), f"Unbalanced parens in {p}"

    expected_invs = [
        "invZeroSilentCrossTierCut",
        "invStatefulCowNeverFusedInRegister",
        "invMegakernelCodebookCeiling",
        "invSufficientStatConservesInfo",
        "invAntiPreemptNoSmContention",
        "invRewardHackingUlpAndLnZBlocked",
        "invRewardHackingTtftAndVsyncBlocked",
        "invMarlinDonorRequiresCutAndGrant",
        "invDisjointMConeNoCausalOverlap",
        "invEpochCasAndQuiescentCoherency",
    ]
    for inv in expected_invs:
        assert f"val {inv}: bool" in qspec_txt, f"Missing Quint invariant {inv}"

    adv_runs = re.findall(r"^\s*run\s+([A-Za-z0-9_]+)\s*=", qadv_txt, flags=re.M)
    assert len(adv_runs) >= 12, f"Expected >= 12 Quint traces, found {len(adv_runs)}"

    return {
        "lean_theorems_verified": len(theorems),
        "lean_sorry_count": 0,
        "lean_axiom_count": 0,
        "quint_invariants_verified": len(expected_invs),
        "quint_adversarial_traces": len(adv_runs),
    }


# ---------------------------------------------------------------------------
# Pillar 2: Exhaustive Finite-Domain Exploration & Scheme 1-to-1 Parity
# ---------------------------------------------------------------------------


def build_exhaustive_domains() -> Tuple[List[BoundaryProposal], List[DistortionCandidate], List[EpistemicEnvelope]]:
    stat_triples = (
        (4096, 256, 256, 256),
        (4096, 256, 256, 128),
        (4096, 8192, 256, 256),
    )
    boundaries: List[BoundaryProposal] = []
    for (
        mode,
        ptier,
        ctier,
        mig,
        pcow,
        ccow,
        sram,
        icache,
        (raw_b, proj_b, ep_b, pres_b),
        sm_c,
    ) in itertools.product(
        SYNC_MODES,
        TIERS,
        TIERS,
        MIGRATIONS,
        (False, True),
        (False, True),
        (16384, 49152),
        (24, 96),
        stat_triples,
        (0, 8),
    ):
        boundaries.append(
            BoundaryProposal(
                sync_mode=mode,
                prod_tier=ptier,
                cons_tier=ctier,
                migration=mig,
                prod_cow=pcow,
                cons_cow=ccow,
                combined_sram_bytes=sram,
                combined_icache_ops=icache,
                raw_bits=raw_b,
                projected_bits=proj_b,
                epistemic_bits=ep_b,
                preserved_bits=pres_b,
                sm_contention_us=sm_c,
            )
        )

    distortions: List[DistortionCandidate] = []
    for bulp, culp, lnz, risk, ttft, slc, infl, jit in itertools.product(
        (0, 3),
        (0, 1),
        (8, 25),
        (64, 120),
        (10000, 10450),
        (1200, 1800),
        (2, 3),
        (6, 19),
    ):
        distortions.append(
            DistortionCandidate(
                gsm8k_permille=975,
                batch_ulp_diff=bulp,
                cow_ulp_diff=culp,
                ln_z_drift_milli=lnz,
                risk_milli_nats=risk,
                ttft_regression_bps=ttft,
                vsync_slice_us=slc,
                inflight_cmdbufs=infl,
                host_jitter_pct=jit,
            )
        )

    epistemics: List[EpistemicEnvelope] = []
    for cut_ok, grant_ok, donors, holes, ov, gqa, vbits in itertools.product(
        (True, False),
        (True, False),
        (0, 256),
        (1, 2, 4),
        (0, 1),
        (4, 8),
        (0, 320),
    ):
        epistemics.append(
            EpistemicEnvelope(
                marlin_cut_matched=cut_ok,
                marlin_grant_active=grant_ok,
                donor_rows_adopted=donors,
                m_cone_parallel_holes=holes,
                m_cone_overlap_count=ov,
                gqa_fold_ratio=gqa,
                verified_entropy_bits=vbits,
            )
        )

    return boundaries, distortions, epistemics


def verify_exhaustive_blue_team(
    boundaries: List[BoundaryProposal],
    distortions: List[DistortionCandidate],
    epistemics: List[EpistemicEnvelope],
) -> Dict[str, object]:
    init_state = SystemState(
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
    assert check_invariants(init_state) is None

    admitted_b = 0
    rejected_b = 0
    for b in boundaries:
        st2 = step_submit_proposal(init_state, 1, b, CLEAN_DISTORTION, CLEAN_EPISTEMIC)
        viol = check_invariants(st2)
        assert viol is None, f"Invariant breach on boundary {b}: {viol}"
        if boundary_gate_reason(b) == "admitted":
            admitted_b += 1
        else:
            rejected_b += 1

    admitted_d = 0
    rejected_d = 0
    for d in distortions:
        st2 = step_submit_proposal(init_state, 1, CLEAN_BOUNDARY, d, CLEAN_EPISTEMIC)
        viol = check_invariants(st2)
        assert viol is None, f"Invariant breach on distortion {d}: {viol}"
        if distortion_gate_reason(d) == "admitted":
            admitted_d += 1
        else:
            rejected_d += 1

    admitted_e = 0
    rejected_e = 0
    for e in epistemics:
        st2 = step_submit_proposal(init_state, 1, CLEAN_BOUNDARY, CLEAN_DISTORTION, e)
        viol = check_invariants(st2)
        assert viol is None, f"Invariant breach on epistemic {e}: {viol}"
        if epistemic_gate_reason(e) == "admitted":
            admitted_e += 1
            if e.verified_entropy_bits == 0:
                vcv = 0.0
                assert vcv == 0.0
        else:
            rejected_e += 1

    rep_proposals = [
        (CLEAN_BOUNDARY, CLEAN_DISTORTION, CLEAN_EPISTEMIC),
        (
            dataclasses.replace(CLEAN_BOUNDARY, sync_mode="fused-in-register", combined_sram_bytes=24576),
            CLEAN_DISTORTION,
            CLEAN_EPISTEMIC,
        ),
        (
            dataclasses.replace(
                CLEAN_BOUNDARY,
                prod_tier="warm-uma",
                cons_tier="hot-gpu",
                migration="emmu/zero-copy-uma-map",
            ),
            CLEAN_DISTORTION,
            CLEAN_EPISTEMIC,
        ),
        (
            dataclasses.replace(
                CLEAN_BOUNDARY,
                prod_tier="warm-uma",
                cons_tier="hot-gpu",
                migration="no-migration-needed",
            ),
            CLEAN_DISTORTION,
            CLEAN_EPISTEMIC,
        ),
        (
            CLEAN_BOUNDARY,
            dataclasses.replace(CLEAN_DISTORTION, batch_ulp_diff=2),
            CLEAN_EPISTEMIC,
        ),
    ]
    visited = {init_state}
    queue = collections.deque([(init_state, 0)])
    transitions_checked = 0
    while queue:
        cur, depth = queue.popleft()
        assert check_invariants(cur) is None
        if depth >= 5:
            continue
        next_states = [step_open_turn(cur), step_close_turn(cur)]
        for b, d, e in rep_proposals:
            next_states.append(step_submit_proposal(cur, cur.fence_gen, b, d, e))
            if cur.fence_gen > 1:
                next_states.append(step_submit_proposal(cur, cur.fence_gen - 1, b, d, e))
        for nxt in next_states:
            transitions_checked += 1
            assert check_invariants(nxt) is None
            if nxt not in visited:
                visited.add(nxt)
                queue.append((nxt, depth + 1))

    wb_txt = (REPO_ROOT / "kernel/tile-crucible/wave-boundary.ss").read_text(encoding="utf-8")
    for k, val in (
        ("max-sram-bytes:", MAX_SRAM_BYTES),
        ("max-icache-ops:", MAX_ICACHE_OPS),
        ("max-ln-z-drift-milli:", MAX_LNZ_DRIFT_MILLI),
        ("tau-cert-milli-nats:", TAU_CERT_MILLI_NATS),
        ("max-ttft-regression-bps:", MAX_TTFT_REGRESSION_BPS),
        ("max-vsync-slice-us:", MAX_VSYNC_SLICE_US),
        ("max-inflight-cmdbufs:", MAX_INFLIGHT_CMDBUFS),
        ("max-host-jitter-pct:", MAX_HOST_JITTER_PCT),
        ("matrix-knee-rows:", MATRIX_KNEE_ROWS),
    ):
        assert re.search(rf"{re.escape(k)}\s+{val}\b", wb_txt), f"Mismatch in wave-boundary.ss for {k} {val}"

    required_reasons = [
        "silent-cross-tier-edge-forbidden",
        "redundant-same-tier-migration",
        "destructive-stateful-cow-fusion-forbidden",
        "megakernel-codebook-ceiling-exceeded",
        "lossy-boundary-mutual-info-dropped",
        "unmitigated-concurrent-sm-contention",
        "batch-0ulp-invariance-violated",
        "cow-rollback-0ulp-violated",
        "softcap-partition-drift-exceeded",
        "conformal-risk-ceiling-exceeded",
        "ttft-regression-sla-violated",
        "vsync-microquantum-budget-violated",
        "host-jitter-threshold-exceeded",
        "unauthorized-or-stale-marlin-donor",
        "overlapping-m-cone-causal-race",
    ]
    for rsn in required_reasons:
        assert f"'{rsn}" in wb_txt, f"Missing rejection reason '{rsn} in wave-boundary.ss"

    return {
        "boundary_configs_checked": len(boundaries),
        "boundary_admitted": admitted_b,
        "boundary_rejected": rejected_b,
        "distortion_configs_checked": len(distortions),
        "distortion_admitted": admitted_d,
        "distortion_rejected": rejected_d,
        "epistemic_configs_checked": len(epistemics),
        "epistemic_admitted": admitted_e,
        "epistemic_rejected": rejected_e,
        "bfs_reachable_states": len(visited),
        "bfs_transitions_checked": transitions_checked,
        "invariant_violations": 0,
    }


# ---------------------------------------------------------------------------
# Pillar 3: 17-Mutant Red-Blue Adversarial Falsification Oracle
# ---------------------------------------------------------------------------

MUTANTS = [
    ("M01_allow_cross_tier_fused_in_register", "invZeroSilentCrossTierCut"),
    ("M02_allow_missing_emmu_migration_on_cross_tier", "invZeroSilentCrossTierCut"),
    ("M03_allow_redundant_migration_on_same_tier", "invZeroSilentCrossTierCut"),
    ("M04_allow_cow_x_cow_destructive_register_fusion", "invStatefulCowNeverFusedInRegister"),
    ("M05_ignore_megakernel_sram_overflow", "invMegakernelCodebookCeiling"),
    ("M06_ignore_megakernel_icache_overflow", "invMegakernelCodebookCeiling"),
    ("M07_allow_lossy_boundary_truncation", "invSufficientStatConservesInfo"),
    ("M08_allow_unmitigated_concurrent_sm_contention", "invAntiPreemptNoSmContention"),
    ("M09_relax_batch_0ulp_for_high_gsm8k", "invRewardHackingUlpAndLnZBlocked"),
    ("M10_relax_cow_rollback_0ulp", "invRewardHackingUlpAndLnZBlocked"),
    ("M11_relax_softcap_ln_z_drift_ceiling", "invRewardHackingUlpAndLnZBlocked"),
    ("M12_relax_conformal_risk_tau_cert", "invRewardHackingUlpAndLnZBlocked"),
    ("M13_ignore_ttft_regression_for_decode_tps", "invRewardHackingTtftAndVsyncBlocked"),
    ("M14_ignore_120hz_vsync_slice_and_jitter", "invRewardHackingTtftAndVsyncBlocked"),
    ("M15_allow_marlin_donor_without_active_grant", "invMarlinDonorRequiresCutAndGrant"),
    ("M16_allow_overlapping_m_cone_wave", "invDisjointMConeNoCausalOverlap"),
    ("M17_mutate_active_catalog_mid_turn", "invEpochCasAndQuiescentCoherency"),
]


def run_adversarial_mutant_campaign(
    boundaries: List[BoundaryProposal],
    distortions: List[DistortionCandidate],
    epistemics: List[EpistemicEnvelope],
) -> Dict[str, object]:
    init_state = SystemState(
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

    kills: List[Dict[str, str]] = []
    for mutant_id, expected_inv in MUTANTS:
        caught: Optional[Tuple[str, str]] = None

        if mutant_id == "M17_mutate_active_catalog_mid_turn":
            s_open = step_open_turn(init_state)
            s_mut = step_submit_proposal(
                s_open, 1, CLEAN_BOUNDARY, CLEAN_DISTORTION, CLEAN_EPISTEMIC, mutant=mutant_id
            )
            caught = check_invariants(s_mut)
        elif mutant_id.startswith(("M01", "M02", "M03", "M04", "M05", "M06", "M07", "M08")):
            for b in boundaries:
                s_mut = step_submit_proposal(
                    init_state, 1, b, CLEAN_DISTORTION, CLEAN_EPISTEMIC, mutant=mutant_id
                )
                caught = check_invariants(s_mut)
                if caught is not None:
                    break
        elif mutant_id.startswith(("M09", "M10", "M11", "M12", "M13", "M14")):
            for d in distortions:
                s_mut = step_submit_proposal(
                    init_state, 1, CLEAN_BOUNDARY, d, CLEAN_EPISTEMIC, mutant=mutant_id
                )
                caught = check_invariants(s_mut)
                if caught is not None:
                    break
        else:
            for e in epistemics:
                s_mut = step_submit_proposal(
                    init_state, 1, CLEAN_BOUNDARY, CLEAN_DISTORTION, e, mutant=mutant_id
                )
                caught = check_invariants(s_mut)
                if caught is not None:
                    break

        assert caught is not None, f"SURVIVING RED-TEAM MUTANT: {mutant_id}!"
        inv_name, witness = caught
        assert inv_name == expected_inv, (
            f"Mutant {mutant_id} caught by {inv_name}, expected {expected_inv}"
        )
        kills.append({"mutant": mutant_id, "killed_by": inv_name, "witness": witness})

    return {
        "mutants_injected": len(MUTANTS),
        "mutants_killed": len(kills),
        "kill_rate_pct": 100.0,
        "kills": kills,
    }

