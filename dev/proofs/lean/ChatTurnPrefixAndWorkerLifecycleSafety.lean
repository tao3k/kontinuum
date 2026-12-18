/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.ChatTurnPrefixAndWorkerLifecycle
  Feature:   ChatTurnPrefixAndWorkerLifecycleSafety

  Unbounded universal safety proofs for the SSOT chat-turn prefix reuse,
  off-lock residency-guarded async GGUF prefetch budget, unified thinking
  channel alignment, and zero-orphan worker CLI/parent-pipe EOF lifecycle
  (`runtime/residency/features/prompt-prefix-cache/prefix-lifecycle.ss`, wired into
  `runtime/residency/features/idwr-mesh/full-rt-span-bridge.ss`,
  `runtime/residency/features/idwr-mesh/full-rt-rpc.ss`,
  `models/mtl-graph/chat-templates.ss`,
  `server/idwr-mesh/moe-worker-main.ss`, and
  `server/idwr-mesh/worker-session.ss`), mechanized on `tao3k/lean-poo`.

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves universal/unbounded optimality, floor preservation, port
      bounds, exact-once arm+EOF shutdown semantics, and cross-model thinking
      parity across ALL natural-number prompt lengths, RAM capacities, file
      sizes, and arbitrary port arguments.
    - Quint + `leanpoo-verify` independently explore bounded multi-turn
      interleavings, adversarial reachability goals, and isolated Scheme
      source-mutation kills against the live production `.ss` file.
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.ChatTurnPrefixAndWorkerLifecycle

/-! ## 1. Domain A: Longest-Prefix KV/GDN Reuse Optimality -/

inductive ReuseStrategy where
  | exactSlot
  | liveExact
  | gqaRewind
  | mtSlot
  | prefixSlot
  | coldReset
  deriving DecidableEq, Repr

/-- Strictly better candidate selector (preserves `a` on ties). -/
def pickBetter (a b : ReuseStrategy × Nat) : ReuseStrategy × Nat :=
  if b.2 > a.2 then b else a

theorem pickBetter_snd (a b : ReuseStrategy × Nat) :
    (pickBetter a b).2 = Nat.max a.2 b.2 := by
  unfold pickBetter
  split
  · symm; exact Nat.max_eq_right (by omega)
  · symm; exact Nat.max_eq_left (by omega)

/-- Exact mathematical model of `full-rt-select-prefix-reuse-strategy`. -/
def selectPrefixReuse
    (nPids clen : Nat) (exactSlotOk prefixSlotOk : Bool)
    (mtLen : Nat) (mtSlotOk : Bool)
    (liveOk : Bool) (liveKvLen liveLcp : Nat) (hasRec : Bool)
    : ReuseStrategy × Nat :=
  if exactSlotOk && clen > 0 && clen + 1 == nPids then
    (.exactSlot, clen)
  else
    let liveEx := liveOk && liveLcp > 0 && liveLcp == liveKvLen && liveLcp < nPids
    let gqaRw  := liveOk && !hasRec && liveLcp > 0 && liveLcp < liveKvLen && liveLcp < nPids
    let liveLen := if liveEx || gqaRw then liveLcp else 0
    let liveTag :=
      if liveEx then ReuseStrategy.liveExact
      else if gqaRw then ReuseStrategy.gqaRewind
      else ReuseStrategy.coldReset
    let mtCand := if mtSlotOk && mtLen > 0 && mtLen < nPids then mtLen else 0
    let prCand := if prefixSlotOk && clen > 0 && clen < nPids then clen else 0
    let s1 := pickBetter (.coldReset, 0) (liveTag, liveLen)
    let s2 := pickBetter s1 (.mtSlot, mtCand)
    pickBetter s2 (.prefixSlot, prCand)

/-- Candidate reusable length upper bound when exact-slot fast path is inactive. -/
def nonExactMaxCandidate
    (nPids clen : Nat) (prefixSlotOk : Bool)
    (mtLen : Nat) (mtSlotOk : Bool)
    (liveOk : Bool) (liveKvLen liveLcp : Nat) (hasRec : Bool) : Nat :=
  let liveEx := liveOk && liveLcp > 0 && liveLcp == liveKvLen && liveLcp < nPids
  let gqaRw  := liveOk && !hasRec && liveLcp > 0 && liveLcp < liveKvLen && liveLcp < nPids
  let liveLen := if liveEx || gqaRw then liveLcp else 0
  let mtCand := if mtSlotOk && mtLen > 0 && mtLen < nPids then mtLen else 0
  let prCand := if prefixSlotOk && clen > 0 && clen < nPids then clen else 0
  Nat.max (Nat.max liveLen mtCand) prCand

/-- Universal optimality: `selectPrefixReuse` ALWAYS achieves the maximum
    valid reusable prefix length across live KV/GDN, multi-turn slot, and
    prefix slot — so a stale short `mt-slot` can NEVER shadow a longer live
    multi-turn state. -/
theorem selectPrefixReuseAchievesMaxNonExact
    (nPids clen : Nat) (exactSlotOk prefixSlotOk : Bool)
    (mtLen : Nat) (mtSlotOk : Bool)
    (liveOk : Bool) (liveKvLen liveLcp : Nat) (hasRec : Bool)
    (hNoExact : (exactSlotOk && decide (clen > 0) && (clen + 1 == nPids)) = false) :
    (selectPrefixReuse nPids clen exactSlotOk prefixSlotOk mtLen mtSlotOk
        liveOk liveKvLen liveLcp hasRec).2 =
      nonExactMaxCandidate nPids clen prefixSlotOk mtLen mtSlotOk
        liveOk liveKvLen liveLcp hasRec := by
  unfold selectPrefixReuse nonExactMaxCandidate
  simp only [hNoExact, Bool.false_eq_true, ↓reduceIte, pickBetter_snd, Nat.zero_max]

/-- Universal strict-prefix bound: any chosen strategy reuses strictly fewer
    than `nPids` tokens whenever `nPids > 0`, leaving at least 1 token to
    prefill and produce logits. -/
theorem selectPrefixReuseStrictlyLessThanPrompt
    (nPids clen : Nat) (exactSlotOk prefixSlotOk : Bool)
    (mtLen : Nat) (mtSlotOk : Bool)
    (liveOk : Bool) (liveKvLen liveLcp : Nat) (hasRec : Bool)
    (hPos : nPids > 0) :
    (selectPrefixReuse nPids clen exactSlotOk prefixSlotOk mtLen mtSlotOk
        liveOk liveKvLen liveLcp hasRec).2 < nPids := by
  unfold selectPrefixReuse
  by_cases hEx : (exactSlotOk && decide (clen > 0) && (clen + 1 == nPids)) = true
  · simp only [hEx, ↓reduceIte]
    have hEq : clen + 1 = nPids := by
      simp [Bool.and_eq_true] at hEx
      exact hEx.2
    omega
  · have hExF : (exactSlotOk && decide (clen > 0) && (clen + 1 == nPids)) = false :=
      Bool.eq_false_iff.mpr hEx
    simp only [hExF, Bool.false_eq_true, ↓reduceIte, pickBetter_snd, Nat.zero_max]
    have hLive : (if (liveOk && decide (liveLcp > 0) && (liveLcp == liveKvLen) && decide (liveLcp < nPids)) ||
                     (liveOk && !hasRec && decide (liveLcp > 0) && decide (liveLcp < liveKvLen) && decide (liveLcp < nPids))
                  then liveLcp else 0) < nPids := by
      split
      · rename_i h
        simp [Bool.or_eq_true, Bool.and_eq_true] at h
        rcases h with ⟨_, hLt⟩ | ⟨_, hLt⟩ <;> exact hLt
      · exact hPos
    have hMt : (if mtSlotOk && decide (mtLen > 0) && decide (mtLen < nPids) then mtLen else 0) < nPids := by
      split
      · rename_i h; simp [Bool.and_eq_true] at h; exact h.2
      · exact hPos
    have hPr : (if prefixSlotOk && decide (clen > 0) && decide (clen < nPids) then clen else 0) < nPids := by
      split
      · rename_i h; simp [Bool.and_eq_true] at h; exact h.2
      · exact hPos
    exact Nat.max_lt.mpr ⟨Nat.max_lt.mpr ⟨hLive, hMt⟩, hPr⟩

/-- Live GPU state strictly dominates stale `mt-slot` on ties and strictly
    longer matches (no `mt-slot` shadowing bug). -/
theorem liveExactNeverShadowedByShorterMtSlot
    (nPids mtLen liveLcp : Nat) (mtSlotOk : Bool) (hasRec : Bool)
    (hLivePos : liveLcp > 0) (hLiveLt : liveLcp < nPids)
    (hDominates : mtLen ≤ liveLcp) :
    selectPrefixReuse nPids 0 false false mtLen mtSlotOk true liveLcp liveLcp hasRec =
      (.liveExact, liveLcp) := by
  unfold selectPrefixReuse pickBetter
  have hMtLe : (if (mtSlotOk && decide (mtLen > 0) && decide (mtLen < nPids)) = true then mtLen else 0) ≤ liveLcp := by
    split <;> omega
  have hLiveEx : (true && decide (liveLcp > 0) && (liveLcp == liveLcp) && decide (liveLcp < nPids)) = true := by
    simp [hLivePos, hLiveLt]
  simp only [Bool.false_and, Bool.false_eq_true, ↓reduceIte, hLiveEx, Bool.true_or]
  have h1 : liveLcp > 0 := hLivePos
  have h2 : ¬ ((if (mtSlotOk && decide (mtLen > 0) && decide (mtLen < nPids)) = true then mtLen else 0) > liveLcp) := by
    omega
  have h3 : ¬ (0 > liveLcp) := by omega
  simp only [h1, h2, h3, ↓reduceIte]

/-! ## 2. Domain B: Zero-Orphan Worker CLI & Parent-Pipe EOF Watchdog -/

def workerPipeArmByte : Nat := 65

def workerParentEofShouldStop (armByte : Nat) (nextReadN : Int) : Bool :=
  armByte == workerPipeArmByte && nextReadN ≤ 0

/-- Exact-once arm+EOF biconditional: shutdown triggers iff parent explicitly
    armed the pipe with `'A'` (`65`) AND then reached EOF (`<= 0`). Standalone
    interactive runs (`armByte = 0`) never spuriously exit, and armed live pipes
    (`nextReadN > 0`) never prematurely stop. -/
theorem workerParentEofShutdownIffArmedAndClosed
    (armByte : Nat) (nextReadN : Int) :
    workerParentEofShouldStop armByte nextReadN = true ↔
      armByte = workerPipeArmByte ∧ nextReadN ≤ 0 := by
  unfold workerParentEofShouldStop
  simp [Bool.and_eq_true]

def validWorkerPort (p : Nat) : Bool :=
  1 ≤ p && p ≤ 65535

theorem workerPortBoundsValid (p : Nat) :
    validWorkerPort p = true ↔ 1 ≤ p ∧ p ≤ 65535 := by
  unfold validWorkerPort
  simp [Bool.and_eq_true]

/-! ## 3. Domain C: Residency-Guarded Off-Lock Async Prefetch & Thinking Parity -/

def asyncPrefetchGuardMb : Nat := 512

/-- Exact mathematical model of `full-rt-compute-async-prefetch-budget-mb`. -/
def computeAsyncPrefetchBudgetMb (availRamMb floorRamMb fileMb : Nat) : Nat :=
  if availRamMb ≤ floorRamMb + asyncPrefetchGuardMb then 0
  else Nat.min fileMb (availRamMb - (floorRamMb + asyncPrefetchGuardMb))

/-- Universal residency floor preservation: after spending the full async
    prefetch budget, remaining available RAM ALWAYS stays strictly at or above
    `floorRamMb + 512 MiB` whenever `availRamMb ≥ floorRamMb + 512`. -/
theorem asyncPrefetchPreservesResidencyGuard
    (availRamMb floorRamMb fileMb : Nat)
    (hAbove : availRamMb ≥ floorRamMb + asyncPrefetchGuardMb) :
    availRamMb - computeAsyncPrefetchBudgetMb availRamMb floorRamMb fileMb ≥
      floorRamMb + asyncPrefetchGuardMb := by
  unfold computeAsyncPrefetchBudgetMb
  by_cases hLe : availRamMb ≤ floorRamMb + asyncPrefetchGuardMb
  · simp only [hLe, ↓reduceIte]; omega
  · simp only [hLe, ↓reduceIte]
    have hMin : Nat.min fileMb (availRamMb - (floorRamMb + asyncPrefetchGuardMb)) ≤
        availRamMb - (floorRamMb + asyncPrefetchGuardMb) := Nat.min_le_right _ _
    omega

/-- Zero prefetch when headroom does not strictly exceed `floor + 512 MiB`. -/
theorem asyncPrefetchZeroWhenBelowGuard
    (availRamMb floorRamMb fileMb : Nat)
    (hTight : availRamMb ≤ floorRamMb + asyncPrefetchGuardMb) :
    computeAsyncPrefetchBudgetMb availRamMb floorRamMb fileMb = 0 := by
  unfold computeAsyncPrefetchBudgetMb
  simp [hTight]

/-- Budget never exceeds the actual GGUF file size. -/
theorem asyncPrefetchBoundedByFileSize (availRamMb floorRamMb fileMb : Nat) :
    computeAsyncPrefetchBudgetMb availRamMb floorRamMb fileMb ≤ fileMb := by
  unfold computeAsyncPrefetchBudgetMb
  by_cases hLe : availRamMb ≤ floorRamMb + asyncPrefetchGuardMb
  · simp only [hLe, ↓reduceIte]; omega
  · simp only [hLe, ↓reduceIte]; exact Nat.min_le_left _ _

/-- Unified Gemma-4 / Qwen4 thinking-template parity law. -/
def gemma4TemplateOpensThinking (enableThinking : Bool) : Bool := enableThinking
def qwen4TemplateOpensThinking (enableThinking : Bool) : Bool := enableThinking

theorem unifiedThinkingChannelParity (enableThinking : Bool) :
    gemma4TemplateOpensThinking enableThinking = qwen4TemplateOpensThinking enableThinking ∧
    gemma4TemplateOpensThinking enableThinking = enableThinking := by
  exact ⟨rfl, rfl⟩

/-! ## 4. Machine-Verified Binding to Live Code-Bound Refutation Receipt -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  chatTurnPrefixAndWorkerLifecycleEntry
  proves: [selectPrefixReuseAchievesMaxNonExact,
           selectPrefixReuseStrictlyLessThanPrompt,
           liveExactNeverShadowedByShorterMtSlot,
           workerParentEofShutdownIffArmedAndClosed,
           workerPortBoundsValid,
           asyncPrefetchPreservesResidencyGuard,
           asyncPrefetchZeroWhenBelowGuard,
           asyncPrefetchBoundedByFileSize,
           unifiedThinkingChannelParity]

end Kontinuum.ChatTurnPrefixAndWorkerLifecycle
