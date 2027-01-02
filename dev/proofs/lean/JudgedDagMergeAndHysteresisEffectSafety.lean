/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Phase 65 Zero-C Algebraic-Effect Invariants:
    1. Verifier-guided & `EpistemicBranchJudge` algebraic-effect DAG merge
       (`server/delta-strata-dag-effects.ss`, ADR-0066 x REQ-IDWR-47..48):
       all-failed rejection (`422`), strict `requireBothVerified` rejection,
       low-confidence 1-shot `abort-effect-k!` pruning (`conf < thresh`),
       deterministic tie-break (`left >= right -> left`), and exact iff.
    2. Materialized merge-head session continuation (`materialize?: #t` in
       `server/delta-strata-timeline-binding.ss`): non-destructive existing-session
       denial (`409`), exact chain length `lca + 1`, and strict LCA lineage progress.
    3. Hysteresis-guarded `'attention/migrate-block-tiers` effect mirroring
       `ADR-0104` `decide-emmu-block-tier-migration`: deadband anti-thrash,
       cooldown gate, RT-1 sink/local anchor immunity, hot-interior budget cap
       preservation, monotone even Seqlock `+4*k` commit, and exact `*18`
       signed `int8` range safety for lossless `Q4_0 -> Q8_0` promotion.

  15 theorem declarations, zero `sorry`, zero extra axioms (`-DwarningAsError=true`).
-/

import LeanPoo.Object.CodeContractSyntax
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.JudgedDagMergeAndHysteresisEffectSafety

inductive JudgeOutcome where
  | admitLeft
  | admitRight
  | abortLowConf
  | rejectAllFailed
  | rejectOneFailed
  deriving DecidableEq, Repr

def evalJudgedMerge (leftOk rightOk reqBoth : Bool)
                    (leftScore rightScore pruneThresh : Nat) : JudgeOutcome :=
  if !leftOk && !rightOk then
    .rejectAllFailed
  else if reqBoth && (!leftOk || !rightOk) then
    .rejectOneFailed
  else if leftOk && rightOk then
    let winConf := if leftScore ≥ rightScore then leftScore else rightScore
    if winConf < pruneThresh then
      .abortLowConf
    else if leftScore ≥ rightScore then
      .admitLeft
    else
      .admitRight
  else if leftOk then
    .admitLeft
  else
    .admitRight

/-- 1. If both candidate branches fail verification, merge ALWAYS fails closed. -/
theorem judge_rejects_when_all_fail (rb : Bool) (ls rs th : Nat) :
    evalJudgedMerge false false rb ls rs th = .rejectAllFailed := by
  simp [evalJudgedMerge]

/-- 2. With `requireBothVerified = true`, any single verifier failure rejects. -/
theorem judge_req_both_rejects_single_fail (ls rs th : Nat) :
    evalJudgedMerge true false true ls rs th = .rejectOneFailed ∧
    evalJudgedMerge false true true ls rs th = .rejectOneFailed := by
  simp [evalJudgedMerge]

/-- 3. When both pass verification, `max(left, right) < thresh` fires 1-shot abort. -/
theorem judge_aborts_low_confidence (rb : Bool) (ls rs th : Nat)
    (hL : ls < th) (hR : rs < th) :
    evalJudgedMerge true true rb ls rs th = .abortLowConf := by
  unfold evalJudgedMerge
  by_cases h : ls ≥ rs <;> simp [h, hL, hR]

/-- 4. Equal verified scores meeting threshold deterministically select `.admitLeft`. -/
theorem judge_tie_breaks_left (rb : Bool) (s th : Nat) (hGe : s ≥ th) :
    evalJudgedMerge true true rb s s th = .admitLeft := by
  unfold evalJudgedMerge
  have hNot : ¬ (s < th) := by omega
  simp [hNot]

/-- 5. Exact iff characterization for admitting `.admitRight` when both pass verification. -/
theorem judge_both_admit_right_iff (rb : Bool) (ls rs th : Nat) :
    evalJudgedMerge true true rb ls rs th = .admitRight ↔
      rs > ls ∧ rs ≥ th := by
  unfold evalJudgedMerge
  by_cases h1 : ls ≥ rs
  · by_cases h2 : ls < th <;> simp [h1, h2] <;> omega
  · by_cases h2 : rs < th <;> simp [h1, h2] <;> omega

/-- 6. No unverified branch is ever chosen as winner. -/
theorem judge_never_picks_unverified (lo ro rb : Bool) (ls rs th : Nat) :
    (evalJudgedMerge lo ro rb ls rs th = .admitLeft → lo = true) ∧
    (evalJudgedMerge lo ro rb ls rs th = .admitRight → ro = true) := by
  cases lo <;> cases ro <;> cases rb <;> unfold evalJudgedMerge
  all_goals first
    | simp
    | (by_cases h1 : ls ≥ rs <;> by_cases h2 : ls < th <;> by_cases h3 : rs < th <;> simp [h1, h2, h3])

/-- Materialized merge-head session continuation (`materialize?: #t`). -/
inductive MatResult where
  | created (newLen : Nat)
  | rejectExists
  deriving DecidableEq, Repr

def materializeMergeHead (targetExists : Bool) (lca : Nat) : MatResult :=
  if targetExists then .rejectExists else .created (lca + 1)

/-- 7. Existing target session fails closed non-destructively (`409`). -/
theorem materialize_rejects_existing (lca : Nat) :
    materializeMergeHead true lca = .rejectExists := rfl

/-- 8. Fresh materialized merge head has exact length `lca + 1 > lca` preserving `1..lca`. -/
theorem materialize_strictly_extends_lca (lca : Nat) :
    ∃ n, materializeMergeHead false lca = .created n ∧ n = lca + 1 ∧ lca < n := by
  exact ⟨lca + 1, rfl, rfl, Nat.lt_succ_self lca⟩

/-- `ADR-0104` Hysteresis block tier migration effect (`0 = Q8_HOT`, `1 = Q4_WARM`). -/
inductive BlockMigAction where
  | noop
  | promoteQ8
  | offloadQ4
  deriving DecidableEq, Repr

def decideMig (promoteBps demoteBps cooldown maxHot : Nat)
              (curIsWarm : Bool) (blk nBlocks nSink nLocal : Nat)
              (massBps elapsed hotInt : Nat) : BlockMigAction :=
  if nBlocks = 0 ∨ blk ≥ nBlocks then
    .noop
  else if elapsed < cooldown then
    .noop
  else if curIsWarm then
    if massBps ≥ promoteBps ∧ hotInt < maxHot then .promoteQ8 else .noop
  else if blk < nSink ∨ blk + nLocal ≥ nBlocks then
    .noop
  else if massBps ≤ demoteBps then
    .offloadQ4
  else
    .noop

def applyHotIntDelta (hotInt : Nat) : BlockMigAction → Nat
  | .noop      => hotInt
  | .promoteQ8 => hotInt + 1
  | .offloadQ4 => hotInt - 1

/-- 9. Cooldown gate suppresses migration whenever `elapsed < cooldown`. -/
theorem mig_respects_cooldown (pb db cd mh : Nat) (w : Bool) (b nb ns nl m el hi : Nat)
    (hCd : el < cd) :
    decideMig pb db cd mh w b nb ns nl m el hi = .noop := by
  unfold decideMig
  by_cases h0 : nb = 0 ∨ b ≥ nb <;> simp [h0, hCd]

/-- 10. Strict deadband (`demoteBps < mass < promoteBps`) always yields `.noop` (zero thrash!). -/
theorem mig_deadband_no_thrash (pb db cd mh : Nat) (w : Bool) (b nb ns nl m el hi : Nat)
    (hLo : db < m) (hHi : m < pb) :
    decideMig pb db cd mh w b nb ns nl m el hi = .noop := by
  unfold decideMig
  cases w <;>
    by_cases h0 : nb = 0 ∨ b ≥ nb <;>
    by_cases h1 : el < cd <;>
    simp [h0, h1] <;> omega

/-- 11. Red-Team RT-1: sink blocks (`blk < nSink`) NEVER offload to `Q4_WARM`. -/
theorem mig_sink_anchor_immune (pb db cd mh b nb ns nl m el hi : Nat) (hSink : b < ns) :
    decideMig pb db cd mh false b nb ns nl m el hi = .noop := by
  unfold decideMig
  by_cases h0 : nb = 0 ∨ b ≥ nb <;> by_cases h1 : el < cd <;> simp [h0, h1, hSink]

/-- 12. Red-Team RT-1: local blocks (`blk + nLocal >= nBlocks`) NEVER offload to `Q4_WARM`. -/
theorem mig_local_anchor_immune (pb db cd mh b nb ns nl m el hi : Nat)
    (hLoc : b + nl ≥ nb) :
    decideMig pb db cd mh false b nb ns nl m el hi = .noop := by
  unfold decideMig
  by_cases h0 : nb = 0 ∨ b ≥ nb <;> by_cases h1 : el < cd <;> simp [h0, h1, hLoc]

/-- 13. Hot-interior budget invariant (`hotInt ≤ maxHot`) is preserved by every step. -/
theorem mig_preserves_hot_budget (pb db cd mh : Nat) (w : Bool) (b nb ns nl m el hi : Nat)
    (hLe : hi ≤ mh) :
    applyHotIntDelta hi (decideMig pb db cd mh w b nb ns nl m el hi) ≤ mh := by
  unfold decideMig
  cases w
  · by_cases h0 : nb = 0 ∨ b ≥ nb
    · simp [h0, applyHotIntDelta, hLe]
    · by_cases h1 : el < cd
      · simp [h0, h1, applyHotIntDelta, hLe]
      · by_cases h2 : b < ns ∨ b + nl ≥ nb
        · simp [h0, h1, h2, applyHotIntDelta, hLe]
        · by_cases h3 : m ≤ db <;> simp [h0, h1, h2, h3, applyHotIntDelta] <;> omega
  · by_cases h0 : nb = 0 ∨ b ≥ nb
    · simp [h0, applyHotIntDelta, hLe]
    · by_cases h1 : el < cd
      · simp [h0, h1, applyHotIntDelta, hLe]
      · by_cases h2 : m ≥ pb ∧ hi < mh <;> simp [h0, h1, h2, applyHotIntDelta] <;> omega

/-- 14. Batch of `k` Seqlock `+4` commits keeps sequence counter even & strictly monotone. -/
theorem seqlock_batch_even_monotone (seq k : Nat) (hEven : seq % 2 = 0) :
    (seq + 4 * k) % 2 = 0 ∧ (k > 0 → seq < seq + 4 * k) := by
  omega

/-- 15. Exact `*18` lossless `Q4_0 -> Q8_0` promotion never overflows signed `int8` (`[-127, 127]`). -/
theorem q4_to_q8_times18_no_int8_overflow (q : Int) (hLo : -7 ≤ q) (hHi : q ≤ 7) :
    -126 ≤ q * 18 ∧ q * 18 ≤ 126 ∧ (q * 18) / 18 = q := by
  omega

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: reasoningEvolutionPrefixDirectorySafetyEntry
  proves: [
    judge_rejects_when_all_fail,
    judge_req_both_rejects_single_fail,
    judge_aborts_low_confidence,
    judge_tie_breaks_left,
    seqlock_batch_even_monotone,
    q4_to_q8_times18_no_int8_overflow
  ]

end Kontinuum.JudgedDagMergeAndHysteresisEffectSafety
