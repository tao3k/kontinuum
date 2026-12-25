/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  ADR-0104 Formal Proof Suite & Live Real-Code Contract for
  `kernel/tile-crucible/cps-egraph-silicon-crucible.ss`.
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.EmmuAsyncOverlapTierMigrateSafety

/-- Ping-pong micro-batch split validity: non-empty disjoint `[0, split)` and `[split, B)`. -/
def pingPongSplitValid (B split nLayers : Nat) : Bool :=
  nLayers > 0 && B >= 2 && B <= 64 && split >= 1 && split < B

/-- Serial vs Ping-Pong Overlap wall time for `N` layers (`tE`, `tF` = half-batch times). -/
def serialTime (tE tF nLayers : Nat) : Nat :=
  nLayers * (2 * tE + 2 * tF)

def overlapTime (tE tF nLayers : Nat) : Nat :=
  tE + (2 * nLayers - 1) * Nat.max tE tF + tF

/-- Hysteresis-guarded tier migration decision (`0=noop, 1=promote_Q8, 2=offload_Q4`). -/
def migrateDecide (curTier blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot : Nat) : Nat :=
  if !(nBlk > 0 && blk < nBlk && curTier <= 1) then 0
  else if promBps <= demBps || promBps > 10000 then 0
  else if elapsed < cd then 0
  else
    let isPin := blk < nSink || blk + nLoc >= nBlk
    if curTier == 1 then
      if massBps >= promBps && hotCnt < maxHot then 1 else 0
    else
      if isPin then 0
      else if massBps <= demBps then 2 else 0

/-- Theorem 1: Disjoint ping-pong micro-batches `[0, split)` & `[split, B)` never overlap (zero race!). -/
theorem thm_pingpong_microbatches_disjoint (B split i j : Nat)
    (hi : i < split) (hj : split <= j) (_hjb : j < B) :
    i ≠ j := by
  omega

/-- Theorem 2: Ping-pong overlap NEVER exceeds serial time (`overlapTime <= serialTime`). -/
theorem thm_overlap_never_slower_than_serial (tE tF nLayers : Nat) (hn : nLayers >= 1) :
    overlapTime tE tF nLayers <= serialTime tE tF nLayers := by
  unfold overlapTime serialTime
  have hmax : Nat.max tE tF <= tE + tF := Nat.max_le.mpr ⟨by omega, by omega⟩
  have hmul : (2 * nLayers - 1) * Nat.max tE tF <= (2 * nLayers - 1) * (tE + tF) :=
    Nat.mul_le_mul_left _ hmax
  have heq : tE + (2 * nLayers - 1) * (tE + tF) + tF = nLayers * (2 * tE + 2 * tF) := by
    have h1 : (2 * nLayers - 1) + 1 = 2 * nLayers := by omega
    have h2 : (2 * nLayers - 1) * (tE + tF) + (tE + tF) = ((2 * nLayers - 1) + 1) * (tE + tF) := by
      rw [Nat.add_mul, Nat.one_mul]
    have h3 : (2 * nLayers) * (tE + tF) = nLayers * (2 * tE + 2 * tF) := by
      rw [Nat.mul_add, Nat.mul_add]
      have ha : 2 * nLayers * tE = nLayers * (2 * tE) := by ac_rfl
      have hb : 2 * nLayers * tF = nLayers * (2 * tF) := by ac_rfl
      rw [ha, hb]
    calc
      tE + (2 * nLayers - 1) * (tE + tF) + tF
          = (2 * nLayers - 1) * (tE + tF) + (tE + tF) := by omega
      _   = ((2 * nLayers - 1) + 1) * (tE + tF) := h2
      _   = (2 * nLayers) * (tE + tF) := by rw [h1]
      _   = nLayers * (2 * tE + 2 * tF) := h3
  omega

/-- Theorem 3: Balanced 40-layer Qwen4 (`tE = tF = 500 us`) achieves `80,000 / 40,500 = 1.975x`! -/
theorem thm_qwen4_40l_balanced_overlap_197x :
    serialTime 500 500 40 = 80000 ∧ overlapTime 500 500 40 = 40500 := by
  decide

/-- Theorem 4: Lossless in-place `Q4 -> Q8` promotion scale factor `7 * 18 = 126 <= 127`! -/
theorem thm_q4_to_q8_promote_exact_in_i8_range (q : Nat) (hq : q <= 7) :
    q * 18 <= 127 := by
  omega

/-- Theorem 5: Promoted `Q4 -> Q8` vectors strictly preserve `< 2^24` exact FP32 dot bound (`hd <= 256`). -/
theorem thm_promoted_q8_exact_fp32_bound (hd : Nat) (h : hd <= 256) :
    hd * 127 * 126 < 2 ^ 24 := by
  omega

/-- Theorem 6: Red-Team RT-1 — Sink & local blocks NEVER offload to Q4_WARM. -/
theorem thm_migrate_never_offloads_sink_or_local
    (blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot : Nat)
    (hpin : blk < nSink ∨ blk + nLoc >= nBlk) :
    migrateDecide 0 blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot = 0 := by
  unfold migrateDecide
  rcases hpin with hs | hl
  · simp [hs]
  · simp [hl]

/-- Theorem 7: Strict deadband (`demBps < mass < promBps`) ALWAYS yields NOOP (zero thrashing!). -/
theorem thm_hysteresis_deadband_prevents_thrash
    (curTier blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot : Nat)
    (hlo : demBps < massBps) (hhi : massBps < promBps) :
    migrateDecide curTier blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot = 0 := by
  unfold migrateDecide
  have h1 : ¬(massBps >= promBps) := by omega
  have h2 : ¬(massBps <= demBps) := by omega
  simp [h1, h2]

/-- Theorem 8: Hot-interior budget saturation (`hotCnt >= maxHot`) blocks Q8 promotion. -/
theorem thm_hot_budget_caps_promotion
    (blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot : Nat)
    (hcap : hotCnt >= maxHot) :
    migrateDecide 1 blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot = 0 := by
  unfold migrateDecide
  have h1 : ¬(hotCnt < maxHot) := by omega
  simp [h1]

/-- Theorem 9: Active cooldown (`elapsed < cd`) blocks ALL migrations. -/
theorem thm_cooldown_blocks_migration
    (curTier blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot : Nat)
    (hcd : elapsed < cd) :
    migrateDecide curTier blk nBlk nSink nLoc massBps promBps demBps elapsed cd hotCnt maxHot = 0 := by
  unfold migrateDecide
  simp [hcd]

/-- Theorem 10: Seqlock commit (`seq + 4` from clean `seq % 4 = 0`) is strictly clean and monotonic. -/
theorem thm_seqlock_commit_clean_and_monotonic (seq : Nat) (hclean : seq % 4 = 0) :
    (seq + 4) % 4 = 0 ∧ seq + 4 > seq ∧ (seq + 1) % 4 ≠ 0 := by
  omega

/-- Domain contract for `kernel/tile-crucible/cps-egraph-silicon-crucible.ss`:
    Q4_0 32-element alignment, SRAM budget ceiling, and canonical `{4,8,16}` warp set. -/
def cpsCrucibleConfigAdmissible (h f cf nw sramBudget : Nat) : Bool :=
  (h > 0) && (f > 0) && (cf > 0) &&
  (h % 32 == 0) && (f % 32 == 0) && (cf % 32 == 0) && (cf <= f) &&
  (nw == 4 || nw == 8 || nw == 16) &&
  ((h + h + cf + 8) * 4 <= sramBudget)

theorem cpsCrucibleConfigFailClosed (h f cf nw sramBudget : Nat)
    (hOk : cpsCrucibleConfigAdmissible h f cf nw sramBudget = true) :
    h % 32 = 0 ∧ cf ≤ f ∧ (h + h + cf + 8) * 4 ≤ sramBudget := by
  unfold cpsCrucibleConfigAdmissible at hOk
  simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq, beq_iff_eq] at hOk
  omega

private def buggyCpsStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (256, 512, 8) => [("buggy_bad_q4_or_sram", (250, 8192, 12))]
  | _ => []

private def buggyCpsSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (256, 512, 8))
    [(256, 512, 8), (250, 8192, 12)]
    buggyCpsStep

theorem backwardSearchRefutesCpsBypass :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyCpsSys [(250, 8192, 12)] 4 16 = .refuted t ∧
      t.finalState = (250, 8192, 12) :=
  ⟨{ initial := (256, 512, 8),
     steps := [("buggy_bad_q4_or_sram", (250, 8192, 12))] },
   by native_decide, rfl⟩

private def fixedCpsStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (256, 512, 8) => [("selectShape", (2048, 1024, 16))]
  | (2048, 1024, 16) => [("selectShape", (512, 512, 4))]
  | _ => []

private def fixedCpsSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (256, 512, 8))
    [(256, 512, 8), (2048, 1024, 16), (512, 512, 4), (250, 8192, 12)]
    fixedCpsStep

theorem backwardSearchProvesCpsBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedCpsSys [(250, 8192, 12)] 6 32).isRefuted = false :=
  rfl

#guard cpsCrucibleConfigAdmissible 2048 2048 1024 16 32768 == true
#guard cpsCrucibleConfigAdmissible 250 512 512 8 32768 == false
#guard cpsCrucibleConfigAdmissible 4096 4096 2048 8 32768 == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: kernelCpsEgraphCrucibleSafetyEntry
  proves: [
    thm_pingpong_microbatches_disjoint,
    thm_overlap_never_slower_than_serial,
    thm_qwen4_40l_balanced_overlap_197x,
    thm_q4_to_q8_promote_exact_in_i8_range,
    thm_promoted_q8_exact_fp32_bound,
    thm_migrate_never_offloads_sink_or_local,
    thm_hysteresis_deadband_prevents_thrash,
    thm_hot_budget_caps_promotion,
    thm_cooldown_blocks_migration,
    thm_seqlock_commit_clean_and_monotonic,
    cpsCrucibleConfigFailClosed,
    backwardSearchRefutesCpsBypass,
    backwardSearchProvesCpsBypassUnreachable
  ]

end Kontinuum.EmmuAsyncOverlapTierMigrateSafety
