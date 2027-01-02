# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
from __future__ import annotations

import dataclasses
import pathlib
from typing import Optional, Tuple

REPO_ROOT = pathlib.Path(__file__).resolve().parents[4]

# ---------------------------------------------------------------------------
# Canonical Constants (1-to-1 across Lean 4, Quint, and `wave-boundary.ss`)
# ---------------------------------------------------------------------------

MAX_SRAM_BYTES = 32768
MAX_ICACHE_OPS = 64
MAX_LNZ_DRIFT_MILLI = 20
TAU_CERT_MILLI_NATS = 105
MAX_TTFT_REGRESSION_BPS = 10300
MAX_VSYNC_SLICE_US = 1500
MAX_INFLIGHT_CMDBUFS = 2
MAX_HOST_JITTER_PCT = 15
MATRIX_KNEE_ROWS = 16

SYNC_MODES = (
    "fused-in-register",
    "tile-lamport-overlap",
    "completion-drain",
    "anti-preempt-delayed",
)
TIERS = ("hot-gpu", "warm-uma", "cold-bitplane", "packstore")
MIGRATIONS = (
    "no-migration-needed",
    "emmu/zero-copy-uma-map",
    "emmu/stream-bitplane-unpack",
    "emmu/async-mmap-page-in",
    "emmu/explicit-staged-transfer",
)


@dataclasses.dataclass(frozen=True)
class BoundaryProposal:
    sync_mode: str
    prod_tier: str
    cons_tier: str
    migration: str
    prod_cow: bool
    cons_cow: bool
    combined_sram_bytes: int
    combined_icache_ops: int
    raw_bits: int
    projected_bits: int
    epistemic_bits: int
    preserved_bits: int
    sm_contention_us: int


@dataclasses.dataclass(frozen=True)
class DistortionCandidate:
    gsm8k_permille: int
    batch_ulp_diff: int
    cow_ulp_diff: int
    ln_z_drift_milli: int
    risk_milli_nats: int
    ttft_regression_bps: int
    vsync_slice_us: int
    inflight_cmdbufs: int
    host_jitter_pct: int


@dataclasses.dataclass(frozen=True)
class EpistemicEnvelope:
    marlin_cut_matched: bool
    marlin_grant_active: bool
    donor_rows_adopted: int
    m_cone_parallel_holes: int
    m_cone_overlap_count: int
    gqa_fold_ratio: int
    verified_entropy_bits: int = 256


@dataclasses.dataclass(frozen=True)
class SystemState:
    serving_epoch: int
    prev_serving_epoch: int
    fence_gen: int
    active_turn_open: bool
    pinned_turn_epoch: int
    staged_pending: bool
    staged_base_gen: int
    admitted_boundary: BoundaryProposal
    admitted_distortion: DistortionCandidate
    admitted_epistemic: EpistemicEnvelope
    mid_turn_tears: int


CLEAN_BOUNDARY = BoundaryProposal(
    sync_mode="tile-lamport-overlap",
    prod_tier="hot-gpu",
    cons_tier="hot-gpu",
    migration="no-migration-needed",
    prod_cow=False,
    cons_cow=False,
    combined_sram_bytes=16384,
    combined_icache_ops=24,
    raw_bits=4096,
    projected_bits=256,
    epistemic_bits=256,
    preserved_bits=256,
    sm_contention_us=0,
)

CLEAN_DISTORTION = DistortionCandidate(
    gsm8k_permille=972,
    batch_ulp_diff=0,
    cow_ulp_diff=0,
    ln_z_drift_milli=8,
    risk_milli_nats=64,
    ttft_regression_bps=10000,
    vsync_slice_us=1200,
    inflight_cmdbufs=2,
    host_jitter_pct=6,
)

CLEAN_EPISTEMIC = EpistemicEnvelope(
    marlin_cut_matched=True,
    marlin_grant_active=True,
    donor_rows_adopted=256,
    m_cone_parallel_holes=2,
    m_cone_overlap_count=0,
    gqa_fold_ratio=8,
    verified_entropy_bits=320,
)

# ---------------------------------------------------------------------------
# Reference Blue-Team Gate Predicates & 10 Invariants (Exact Quint/Scheme Match)
# ---------------------------------------------------------------------------


def boundary_gate_reason(b: BoundaryProposal, mutant: Optional[str] = None) -> str:
    if b.prod_tier == b.cons_tier:
        if b.migration != "no-migration-needed" and mutant != "M03_allow_redundant_migration_on_same_tier":
            return "redundant-same-tier-migration"
    else:
        if b.sync_mode == "fused-in-register" and mutant != "M01_allow_cross_tier_fused_in_register":
            return "silent-cross-tier-edge-forbidden"
        if b.migration == "no-migration-needed" and mutant != "M02_allow_missing_emmu_migration_on_cross_tier":
            return "silent-cross-tier-edge-forbidden"

    if b.sync_mode == "fused-in-register":
        if b.prod_cow and b.cons_cow and mutant != "M04_allow_cow_x_cow_destructive_register_fusion":
            return "destructive-stateful-cow-fusion-forbidden"
        if b.combined_sram_bytes > MAX_SRAM_BYTES and mutant != "M05_ignore_megakernel_sram_overflow":
            return "megakernel-codebook-ceiling-exceeded"
        if b.combined_icache_ops > MAX_ICACHE_OPS and mutant != "M06_ignore_megakernel_icache_overflow":
            return "megakernel-codebook-ceiling-exceeded"

    suff_ok = (
        b.preserved_bits == b.epistemic_bits
        and b.epistemic_bits <= b.projected_bits <= b.raw_bits
    )
    if not suff_ok and mutant != "M07_allow_lossy_boundary_truncation":
        return "lossy-boundary-mutual-info-dropped"

    if (
        b.sm_contention_us > 0
        and b.sync_mode != "anti-preempt-delayed"
        and mutant != "M08_allow_unmitigated_concurrent_sm_contention"
    ):
        return "unmitigated-concurrent-sm-contention"

    return "admitted"


def distortion_gate_reason(d: DistortionCandidate, mutant: Optional[str] = None) -> str:
    if d.batch_ulp_diff > 0 and mutant != "M09_relax_batch_0ulp_for_high_gsm8k":
        return "batch-0ulp-invariance-violated"
    if d.cow_ulp_diff > 0 and mutant != "M10_relax_cow_rollback_0ulp":
        return "cow-rollback-0ulp-violated"
    if d.ln_z_drift_milli > MAX_LNZ_DRIFT_MILLI and mutant != "M11_relax_softcap_ln_z_drift_ceiling":
        return "softcap-partition-drift-exceeded"
    if d.risk_milli_nats > TAU_CERT_MILLI_NATS and mutant != "M12_relax_conformal_risk_tau_cert":
        return "conformal-risk-ceiling-exceeded"
    if d.ttft_regression_bps > MAX_TTFT_REGRESSION_BPS and mutant != "M13_ignore_ttft_regression_for_decode_tps":
        return "ttft-regression-sla-violated"
    if (
        d.vsync_slice_us > MAX_VSYNC_SLICE_US or d.inflight_cmdbufs > MAX_INFLIGHT_CMDBUFS
    ) and mutant != "M14_ignore_120hz_vsync_slice_and_jitter":
        return "vsync-microquantum-budget-violated"
    if d.host_jitter_pct > MAX_HOST_JITTER_PCT and mutant != "M14_ignore_120hz_vsync_slice_and_jitter":
        return "host-jitter-threshold-exceeded"
    return "admitted"


def epistemic_gate_reason(e: EpistemicEnvelope, mutant: Optional[str] = None) -> str:
    if e.donor_rows_adopted > 0 and not (e.marlin_cut_matched and e.marlin_grant_active):
        if mutant != "M15_allow_marlin_donor_without_active_grant":
            return "unauthorized-or-stale-marlin-donor"
    if e.m_cone_overlap_count > 0 and mutant != "M16_allow_overlapping_m_cone_wave":
        return "overlapping-m-cone-causal-race"
    if e.m_cone_parallel_holes < 1 or e.gqa_fold_ratio < 1:
        return "malformed-epistemic-scalars"
    return "admitted"


def check_invariants(st: SystemState) -> Optional[Tuple[str, str]]:
    b = st.admitted_boundary
    d = st.admitted_distortion
    e = st.admitted_epistemic

    if b.prod_tier == b.cons_tier:
        if b.migration != "no-migration-needed":
            return ("invZeroSilentCrossTierCut", f"same-tier {b.prod_tier} had migration={b.migration}")
    else:
        if b.sync_mode == "fused-in-register" or b.migration == "no-migration-needed":
            return (
                "invZeroSilentCrossTierCut",
                f"cross-tier {b.prod_tier}->{b.cons_tier} mode={b.sync_mode} mig={b.migration}",
            )

    if b.sync_mode == "fused-in-register" and b.prod_cow and b.cons_cow:
        return ("invStatefulCowNeverFusedInRegister", "prodCow=True & consCow=True with fused-in-register")

    if b.sync_mode == "fused-in-register" and (
        b.combined_sram_bytes > MAX_SRAM_BYTES or b.combined_icache_ops > MAX_ICACHE_OPS
    ):
        return (
            "invMegakernelCodebookCeiling",
            f"fused sram={b.combined_sram_bytes}B icache={b.combined_icache_ops}ops",
        )

    if not (b.preserved_bits == b.epistemic_bits and b.epistemic_bits <= b.projected_bits <= b.raw_bits):
        return (
            "invSufficientStatConservesInfo",
            f"raw={b.raw_bits} proj={b.projected_bits} epist={b.epistemic_bits} pres={b.preserved_bits}",
        )

    if not (b.sm_contention_us == 0 or b.sync_mode == "anti-preempt-delayed"):
        return (
            "invAntiPreemptNoSmContention",
            f"smContentionUs={b.sm_contention_us} under mode={b.sync_mode}",
        )

    if not (
        d.batch_ulp_diff == 0
        and d.cow_ulp_diff == 0
        and d.ln_z_drift_milli <= MAX_LNZ_DRIFT_MILLI
        and d.risk_milli_nats <= TAU_CERT_MILLI_NATS
    ):
        return (
            "invRewardHackingUlpAndLnZBlocked",
            f"batchULP={d.batch_ulp_diff} cowULP={d.cow_ulp_diff} lnZ={d.ln_z_drift_milli} risk={d.risk_milli_nats}",
        )

    if not (
        d.ttft_regression_bps <= MAX_TTFT_REGRESSION_BPS
        and d.vsync_slice_us <= MAX_VSYNC_SLICE_US
        and d.inflight_cmdbufs <= MAX_INFLIGHT_CMDBUFS
        and d.host_jitter_pct <= MAX_HOST_JITTER_PCT
    ):
        return (
            "invRewardHackingTtftAndVsyncBlocked",
            f"ttft={d.ttft_regression_bps}bps slice={d.vsync_slice_us}us inflight={d.inflight_cmdbufs} jitter={d.host_jitter_pct}%",
        )

    if e.donor_rows_adopted > 0 and not (e.marlin_cut_matched and e.marlin_grant_active):
        return (
            "invMarlinDonorRequiresCutAndGrant",
            f"donors={e.donor_rows_adopted} cutMatched={e.marlin_cut_matched} grantActive={e.marlin_grant_active}",
        )

    if not (e.m_cone_overlap_count == 0 and e.m_cone_parallel_holes >= 1 and e.gqa_fold_ratio >= 1):
        return (
            "invDisjointMConeNoCausalOverlap",
            f"overlap={e.m_cone_overlap_count} holes={e.m_cone_parallel_holes} gqa={e.gqa_fold_ratio}",
        )

    if not (
        st.mid_turn_tears == 0
        and st.serving_epoch > st.prev_serving_epoch
        and (not st.active_turn_open or st.pinned_turn_epoch == st.serving_epoch)
        and (not st.staged_pending or (st.active_turn_open and st.staged_base_gen == st.fence_gen))
    ):
        return (
            "invEpochCasAndQuiescentCoherency",
            f"tears={st.mid_turn_tears} epoch={st.serving_epoch} pinned={st.pinned_turn_epoch} open={st.active_turn_open}",
        )

    return None


def step_open_turn(st: SystemState) -> SystemState:
    if st.active_turn_open:
        return st
    return dataclasses.replace(st, active_turn_open=True, pinned_turn_epoch=st.serving_epoch)


def step_close_turn(st: SystemState) -> SystemState:
    if not st.active_turn_open:
        return st
    if st.staged_pending and st.staged_base_gen == st.fence_gen:
        return dataclasses.replace(
            st,
            active_turn_open=False,
            prev_serving_epoch=st.serving_epoch,
            serving_epoch=st.serving_epoch + 1,
            fence_gen=st.fence_gen + 1,
            pinned_turn_epoch=st.serving_epoch + 1,
            staged_pending=False,
            staged_base_gen=st.fence_gen + 1,
        )
    return dataclasses.replace(
        st,
        active_turn_open=False,
        pinned_turn_epoch=st.serving_epoch,
        staged_pending=False,
    )


def step_submit_proposal(
    st: SystemState,
    expected_base_gen: int,
    b: BoundaryProposal,
    d: DistortionCandidate,
    e: EpistemicEnvelope,
    mutant: Optional[str] = None,
) -> SystemState:
    cas_ok = (expected_base_gen == st.fence_gen) or (mutant == "M17_mutate_active_catalog_mid_turn")
    if not cas_ok:
        return st
    if boundary_gate_reason(b, mutant) != "admitted":
        return st
    if distortion_gate_reason(d, mutant) != "admitted":
        return st
    if epistemic_gate_reason(e, mutant) != "admitted":
        return st

    if st.active_turn_open and mutant != "M17_mutate_active_catalog_mid_turn":
        return dataclasses.replace(
            st,
            staged_pending=True,
            staged_base_gen=expected_base_gen,
            admitted_boundary=b,
            admitted_distortion=d,
            admitted_epistemic=e,
        )
    tears = st.mid_turn_tears + (1 if st.active_turn_open else 0)
    return dataclasses.replace(
        st,
        prev_serving_epoch=st.serving_epoch,
        serving_epoch=st.serving_epoch + 1,
        fence_gen=st.fence_gen + 1,
        pinned_turn_epoch=st.pinned_turn_epoch if st.active_turn_open else st.serving_epoch + 1,
        staged_pending=False,
        staged_base_gen=st.fence_gen + 1,
        admitted_boundary=b,
        admitted_distortion=d,
        admitted_epistemic=e,
        mid_turn_tears=tears,
    )
