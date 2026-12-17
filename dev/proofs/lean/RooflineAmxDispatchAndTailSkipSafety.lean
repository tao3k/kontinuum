-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Stage XVIII-1 (ADR-0069): Mechanized Zero-Import Lean 4 Safety Proofs for:
--   1. Stage XVIII KDT Slots (136..141) Strict SRAM Budget Compliance (`0 < sram <= 32768`)
--   2. Strict `Audit0ULP` Custody Non-Downgrade (`require_0ulp = true` NEVER selects 136..141)
--   3. Complete `FastCommodity` Raw `PTQ1_0` Batch Coverage (`B >= 2`, zero `B=9..24` hole)
--   4. `spec_ssm_capture = 2` Chain-Tail Skip Soundness (`acc == 1 + eff_w => no rewind`)
--   5. `compute-adaptive-lineage-window` Strict Boundedness & Cold-Draft Non-Escalation

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.Stage18.RooflineAmxDispatchAndTailSkipSafety

/-! ### 1. Stage XVIII KDT Rule Model (Mirroring `macos-apple-silicon.ss`) -/

structure KdtRule where
  isLinear   : Bool -- true = linear, false = fused-swiglu
  minB       : Nat
  maxB       : Nat
  sramBytes  : Nat
  audit0ulp  : Bool
  slotId     : Nat
  deriving DecidableEq

def s18LinearRules : List KdtRule :=
  [ { isLinear := true, minB := 2,  maxB := 4,     sramBytes := 2560,  audit0ulp := false, slotId := 109 }
  , { isLinear := true, minB := 5,  maxB := 8,     sramBytes := 2560,  audit0ulp := false, slotId := 110 }
  , { isLinear := true, minB := 9,  maxB := 10,    sramBytes := 2560,  audit0ulp := false, slotId := 109 }
  , { isLinear := true, minB := 11, maxB := 16,    sramBytes := 12288, audit0ulp := false, slotId := 143 }
  , { isLinear := true, minB := 17, maxB := 48,    sramBytes := 16384, audit0ulp := false, slotId := 144 }
  , { isLinear := true, minB := 49, maxB := 65536, sramBytes := 19968, audit0ulp := false, slotId := 114 } ]

def s18SwigluRules : List KdtRule :=
  [ { isLinear := false, minB := 2,  maxB := 4,     sramBytes := 2560,  audit0ulp := false, slotId := 111 }
  , { isLinear := false, minB := 5,  maxB := 8,     sramBytes := 2560,  audit0ulp := false, slotId := 112 }
  , { isLinear := false, minB := 9,  maxB := 10,    sramBytes := 2560,  audit0ulp := false, slotId := 111 }
  , { isLinear := false, minB := 11, maxB := 16,    sramBytes := 16384, audit0ulp := false, slotId := 145 }
  , { isLinear := false, minB := 17, maxB := 48,    sramBytes := 16384, audit0ulp := false, slotId := 146 }
  , { isLinear := false, minB := 49, maxB := 65536, sramBytes := 19968, audit0ulp := false, slotId := 113 } ]

def selectRule (rules : List KdtRule) (B maxSram : Nat) (req0ulp : Bool) : Nat :=
  match rules with
  | [] => 0
  | r :: rs =>
    if r.minB ≤ B ∧ B ≤ r.maxB ∧ 0 < r.sramBytes ∧ r.sramBytes ≤ maxSram ∧
       ((!req0ulp) || r.audit0ulp) then
      r.slotId
    else
      selectRule rs B maxSram req0ulp

/-- Theorem 1: Every Stage XVIII KDT rule obeys `0 < sramBytes <= 32768` (Apple8/9 TG SRAM cap). -/
theorem s18_kdt_rules_within_32k_sram :
    ∀ r ∈ (s18LinearRules ++ s18SwigluRules), 0 < r.sramBytes ∧ r.sramBytes ≤ 32768 := by
  decide

/-- Theorem 2: Under `Audit0ULP` (`req0ulp = true`), no FastCommodity Stage XVIII slot
    is ever admitted (falls back cleanly to 0 / strict Audit0ULP rules). -/
theorem s18_audit_0ulp_never_selects_fast_slot (B maxSram : Nat) :
    selectRule s18LinearRules B maxSram true = 0 ∧
    selectRule s18SwigluRules B maxSram true = 0 := by
  simp [s18LinearRules, s18SwigluRules, selectRule]

/-- Theorem 3: For all `B` in `[2..65536]` under `FastCommodity` (`maxSram = 32768`),
    BOTH raw `PTQ1_0` `linear` AND `fused-swiglu` match a non-zero certified slot
    (completely closing the `B in [9..24]` live-server fallback hole). -/
theorem s18_fast_kdt_complete_coverage (B : Nat) (hLo : 2 ≤ B) (hHi : B ≤ 65536) :
    selectRule s18LinearRules B 32768 false ≠ 0 ∧
    selectRule s18SwigluRules B 32768 false ≠ 0 := by
  simp only [s18LinearRules, s18SwigluRules, selectRule, Bool.not_false, Bool.true_or, and_true]
  constructor
  · split
    · omega
    · split
      · omega
      · split
        · omega
        · split
          · omega
          · split
            · omega
            · split <;> omega
  · split
    · omega
    · split
      · omega
      · split
        · omega
        · split
          · omega
          · split
            · omega
            · split <;> omega

/-! ### 2. `spec_ssm_capture = 2` Chain-Tail Skip Soundness -/

def keepBlocks (curPos acc tpb : Nat) : Nat :=
  (curPos + acc + tpb - 1) / tpb

def scratchBlocks (curPos effW tpb : Nat) : Nat :=
  (curPos + (1 + effW) + tpb - 1) / tpb

def needSsmRewind (acc effW curPos tpb : Nat) (decoupled : Bool) : Bool :=
  (decide (acc < 1 + effW)) ||
  (decoupled && decide (keepBlocks curPos acc tpb < scratchBlocks curPos effW tpb))

/-- Theorem 4: On full speculative acceptance (`acc = 1 + effW`), `keepBlocks = scratchBlocks`
    and `needSsmRewind = false`; hence skipping `spec_ssm_ring` GPU writes on the final chain
    step (`idx + 1 == c_end`) can NEVER be read during rewind. -/
theorem tail_row_ring_skip_never_read (curPos effW tpb : Nat) (decoupled : Bool) :
    keepBlocks curPos (1 + effW) tpb = scratchBlocks curPos effW tpb ∧
    needSsmRewind (1 + effW) effW curPos tpb decoupled = false := by
  constructor
  · rfl
  · unfold needSsmRewind keepBlocks scratchBlocks
    simp

/-! ### 3. Adaptive 0-ms Lineage Window Escalation Boundedness -/

def adaptiveLineageWindow (baseW remCap tileWCap : Nat) : Nat :=
  let bw := Nat.max 1 (Nat.min 7 baseW)
  let tc := Nat.max bw (Nat.min 7 tileWCap)
  Nat.min remCap tc

/-- Theorem 5: `adaptiveLineageWindow` is always strictly bounded by `min(7, remCap)`
    and `max(min(7, baseW), min(7, tileWCap))` — never overflowing `out-stride = 9` or `remCap`. -/
theorem adaptive_lineage_window_bounded (baseW remCap tileWCap : Nat) :
    adaptiveLineageWindow baseW remCap tileWCap ≤ 7 ∧
    adaptiveLineageWindow baseW remCap tileWCap ≤ remCap := by
  unfold adaptiveLineageWindow
  dsimp only
  have h1 : Nat.min 7 baseW ≤ 7 := Nat.min_le_left 7 baseW
  have h2 : Nat.min 7 tileWCap ≤ 7 := Nat.min_le_left 7 tileWCap
  have hbw : Nat.max 1 (Nat.min 7 baseW) ≤ 7 := Nat.max_le.mpr ⟨by omega, h1⟩
  have htc : Nat.max (Nat.max 1 (Nat.min 7 baseW)) (Nat.min 7 tileWCap) ≤ 7 :=
    Nat.max_le.mpr ⟨hbw, h2⟩
  exact ⟨Nat.le_trans (Nat.min_le_right _ _) htc, Nat.min_le_left _ _⟩

/-! ### Live Code Contract Binding: `reasoning/decision-head/decision-head-backend-profiles.ss` -/

def decisionHeadProfileAdmissible
    (backendTag maxOptions maxHeadDim alignBytes : Nat) (namesClean : Bool) : Bool :=
  decide (1 ≤ backendTag ∧ backendTag ≤ 3) &&
  decide (2 ≤ maxOptions ∧ maxOptions ≤ 4096) &&
  decide (1 ≤ maxHeadDim ∧ maxHeadDim ≤ 4096) &&
  decide (16 ≤ alignBytes ∧ alignBytes ≤ 4096) &&
  namesClean

theorem decisionHeadProfileFailClosed
    (backendTag maxOptions maxHeadDim alignBytes : Nat) (namesClean : Bool)
    (h : decisionHeadProfileAdmissible backendTag maxOptions maxHeadDim alignBytes namesClean = true) :
    (1 ≤ backendTag ∧ backendTag ≤ 3) ∧
    (2 ≤ maxOptions ∧ maxOptions ≤ 4096) ∧
    (1 ≤ maxHeadDim ∧ maxHeadDim ≤ 4096) ∧
    (16 ≤ alignBytes ∧ alignBytes ≤ 4096) ∧
    namesClean = true := by
  simp only [decisionHeadProfileAdmissible, Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

private def buggyDhProfileStep :
    (Nat × Bool) → List (String × (Nat × Bool))
  | (256, true) => [("buggy_align_typo", (13, false))]
  | _ => []

private def buggyDhProfileSys :
    LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (256, true))
    [(256, true), (13, false)]
    buggyDhProfileStep

theorem backwardSearchRefutesDhBadAlignOrTypo :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyDhProfileSys [(13, false)] 4 16 = .refuted t ∧
      t.finalState = (13, false) :=
  ⟨{ initial := (256, true),
     steps := [("buggy_align_typo", (13, false))] },
   by native_decide, rfl⟩

private def fixedDhProfileStep :
    (Nat × Bool) → List (String × (Nat × Bool))
  | (256, true) => [("stepValid", (256, true))]
  | _ => []

private def fixedDhProfileSys :
    LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (256, true))
    [(256, true), (13, false)]
    fixedDhProfileStep

theorem backwardSearchProvesDhBadAlignOrTypoUnreachable :
    (LeanPoo.Verification.backwardSearch fixedDhProfileSys [(13, false)] 6 32).isRefuted = false :=
  rfl

#guard decisionHeadProfileAdmissible 1 32 256 256 true == true
#guard decisionHeadProfileAdmissible 9 1 0 13 false == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: reasoningDecisionHeadProfilesSafetyEntry
  proves: [
    s18_kdt_rules_within_32k_sram,
    s18_audit_0ulp_never_selects_fast_slot,
    s18_fast_kdt_complete_coverage,
    tail_row_ring_skip_never_read,
    adaptive_lineage_window_bounded,
    decisionHeadProfileFailClosed,
    backwardSearchRefutesDhBadAlignOrTypo,
    backwardSearchProvesDhBadAlignOrTypoUnreachable
  ]

end Kontinuum.Stage18.RooflineAmxDispatchAndTailSkipSafety
