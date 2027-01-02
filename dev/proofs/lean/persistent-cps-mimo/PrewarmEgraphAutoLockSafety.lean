/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Safety Proofs built directly on `tao3k/lean-poo`
   (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`,
   `LeanPoo.Proof.Invalidation`) for Live-Silicon Prewarm In-Process E-Graph
   Top-3 PSO Auto-Locking on Cold-Resident Weights.

   Proves:
   1. `LeanPoo.C4.VerifiedOrder` duplicate-free prewarm stage linearization.
   2. `LeanPoo.Proof.Patch` + `LeanPoo.Proof.Batch` frame preservation: hot-tuning
      Top-3 Persistent Megakernel VM PSOs mutates only the transient probe scratch
      and lock slot, leaving frozen mmap weight digests, KV cache contents, and
      caller `pos`/recurrent flags bitwise identical on exit.
   3. `LeanPoo.Proof.Invalidation` soundness: hardware profile or cold SRAM slot
      changes invalidate cached PSO lock certificates and force clean re-evaluation.
   4. Fail-closed `0-ULP` + strict speedup Pareto selection: any candidate that
      breaks `0-ULP`, exceeds register/SRAM/occupancy envelopes, or fails to beat
      live baseline latency (`candUs < baseUs`) is strictly rejected.
   5. Time-bounded Top-K (`K ≤ 3`) early-cutoff termination (`elapsedMs ≤ budgetMs`).

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation
import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.PersistentCpsMimo.PrewarmEgraphAutoLock

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. `tao3k/lean-poo` C4 Prewarm Pipeline Order & Non-Destructive Frame Laws -/

private def prewarmAutolockGraph : Graph := ⟨[
  ⟨"FrozenWeightArena",    [],                                         true⟩,
  ⟨"DyadicWavePrewarm",    [["FrozenWeightArena"]],                    false⟩,
  ⟨"OrderedEgraphSat",     [["FrozenWeightArena"]],                    false⟩,
  ⟨"TopKSiliconProbe",     [["OrderedEgraphSat", "DyadicWavePrewarm"]],false⟩,
  ⟨"ZeroUlpAutoLocker",    [["TopKSiliconProbe"]],                     false⟩
]⟩

private def prewarmAutolockOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard prewarmAutolockOrder prewarmAutolockGraph "ZeroUlpAutoLocker" ==
  some ["ZeroUlpAutoLocker", "TopKSiliconProbe", "OrderedEgraphSat",
        "DyadicWavePrewarm", "FrozenWeightArena"]

/-- Theorem (`LeanPoo.C4.VerifiedOrder`): Any verified C4 linearization of the
    live prewarm E-Graph auto-lock pipeline is strictly duplicate-free. -/
theorem prewarm_autolock_c4_order_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

inductive PrewarmSlot where
  | frozenWeightsDigest
  | kvCacheState
  | progPosAndFlags
  | hardwareEnvelopeDigest
  | coldSramBudget
  | lockedPsoConfig
  | probeScratch
  deriving DecidableEq

def prewarmSlotType : PrewarmSlot → Type
  | .frozenWeightsDigest    => Nat
  | .kvCacheState           => Nat
  | .progPosAndFlags        => Nat
  | .hardwareEnvelopeDigest => Nat
  | .coldSramBudget         => Nat
  | .lockedPsoConfig        => Nat
  | .probeScratch           => Nat

/-- A live prewarm auto-lock patch mutates ONLY `lockedPsoConfig` and transient
    `probeScratch`, preserving `frozenWeightsDigest`, `kvCacheState`, and
    `progPosAndFlags` untouched. -/
def mkPrewarmAutolockPatch (newLock newScratch : Nat) :
    Patch PrewarmSlot prewarmSlotType :=
  Patch.setMany
    [⟨PrewarmSlot.lockedPsoConfig, newLock⟩,
     ⟨PrewarmSlot.probeScratch, newScratch⟩]

/-- Theorem (`LeanPoo.Proof.Patch.frame`): Applying a live prewarm auto-lock probe
    patch leaves frozen mmap weights, KV cache state, and caller `pos`/flags
    bitwise invariant (zero weight eviction, zero state leak). -/
theorem prewarm_autolock_preserves_frozen_weights_and_kv
    (s : State PrewarmSlot prewarmSlotType) (newLock newScratch : Nat) :
    (mkPrewarmAutolockPatch newLock newScratch).apply s .frozenWeightsDigest = s .frozenWeightsDigest ∧
    (mkPrewarmAutolockPatch newLock newScratch).apply s .kvCacheState = s .kvCacheState ∧
    (mkPrewarmAutolockPatch newLock newScratch).apply s .progPosAndFlags = s .progPosAndFlags := by
  have ht := Patch.setMany_touched
    (updates := ([⟨PrewarmSlot.lockedPsoConfig, newLock⟩,
                  ⟨PrewarmSlot.probeScratch, newScratch⟩] : List (Sigma prewarmSlotType)))
  refine ⟨?_, ?_, ?_⟩
  · apply (mkPrewarmAutolockPatch newLock newScratch).frame; unfold mkPrewarmAutolockPatch; rw [ht]; simp
  · apply (mkPrewarmAutolockPatch newLock newScratch).frame; unfold mkPrewarmAutolockPatch; rw [ht]; simp
  · apply (mkPrewarmAutolockPatch newLock newScratch).frame; unfold mkPrewarmAutolockPatch; rw [ht]; simp

/-- Theorem (`LeanPoo.Proof.Batch`): Composing Top-K probe patches into one
    atomic `Patch.composeAll` prewarm transaction matches stepwise `foldl append`. -/
theorem prewarm_autolock_batch_composeAll_eq_foldl
    (obj : ProofObject PrewarmSlot prewarmSlotType)
    (probes : List (Patch PrewarmSlot prewarmSlotType)) :
    append obj (Patch.composeAll probes) = probes.foldl append obj :=
  append_composeAll obj probes

/-! ## 2. `LeanPoo.Proof.Invalidation` Certificate Freshness under Hardware/Config Drift -/

/-- Obligation certifying that the locked PSO matches the active hardware envelope
    and cold SRAM budget. Depends ONLY on `hardwareEnvelopeDigest` and `coldSramBudget`. -/
def autolockCertObligation (expectedHw expectedSram : Nat) :
    Obligation PrewarmSlot prewarmSlotType where
  dependencies := [.hardwareEnvelopeDigest, .coldSramBudget]
  holds        := fun st => st .hardwareEnvelopeDigest = expectedHw ∧ st .coldSramBudget = expectedSram
  stable       := by
    intro before after hAgree hHolds
    have h1 := hAgree .hardwareEnvelopeDigest (by simp)
    have h2 := hAgree .coldSramBudget (by simp)
    rw [← h1, ← h2]
    exact hHolds

def hardwareDriftPatch (nextHw : Nat) : Patch PrewarmSlot prewarmSlotType :=
  Patch.setMany [⟨PrewarmSlot.hardwareEnvelopeDigest, nextHw⟩]

/-- Theorem (`LeanPoo.Proof.Invalidation`):
    (a) A normal probe scratch / lock update produces ZERO changed dependencies for
        `autolockCertObligation` (keeping it out of `pending`), while
    (b) A hardware-envelope drift patch explicitly flags `.hardwareEnvelopeDigest`
        in `changedDependencies`, forcing re-qualification on a new chip. -/
theorem prewarm_autolock_invalidation_exact
    (obj : ProofObject PrewarmSlot prewarmSlotType)
    (expectedHw expectedSram newLock newScratch nextHw : Nat) :
    changedDependencies (autolockCertObligation expectedHw expectedSram)
      (mkPrewarmAutolockPatch newLock newScratch) = [] ∧
    autolockCertObligation expectedHw expectedSram ∉
      pending obj (mkPrewarmAutolockPatch newLock newScratch) ∧
    PrewarmSlot.hardwareEnvelopeDigest ∈
      changedDependencies (autolockCertObligation expectedHw expectedSram)
        (hardwareDriftPatch nextHw) := by
  have htProbe := Patch.setMany_touched
    (updates := ([⟨PrewarmSlot.lockedPsoConfig, newLock⟩,
                  ⟨PrewarmSlot.probeScratch, newScratch⟩] : List (Sigma prewarmSlotType)))
  have htHw := Patch.setMany_touched
    (updates := ([⟨PrewarmSlot.hardwareEnvelopeDigest, nextHw⟩] : List (Sigma prewarmSlotType)))
  have hEmpty : changedDependencies (autolockCertObligation expectedHw expectedSram)
      (mkPrewarmAutolockPatch newLock newScratch) = [] := by
    unfold changedDependencies autolockCertObligation mkPrewarmAutolockPatch
    rw [htProbe]
    simp
  refine ⟨hEmpty, ?_, ?_⟩
  · intro hMem
    have hIff := (mem_pending_iff obj (mkPrewarmAutolockPatch newLock newScratch)
      (autolockCertObligation expectedHw expectedSram)).mp hMem
    rcases hIff with ⟨_, hAff⟩ | hInPatch
    · apply hAff
      intro k hDep hTouch
      have hIn : k ∈ changedDependencies (autolockCertObligation expectedHw expectedSram)
          (mkPrewarmAutolockPatch newLock newScratch) := by
        simp [changedDependencies, hDep, hTouch]
      simp [hEmpty] at hIn
    · unfold mkPrewarmAutolockPatch Patch.setMany at hInPatch
      simp at hInPatch
  · unfold changedDependencies autolockCertObligation hardwareDriftPatch
    rw [htHw]
    simp

/-! ## 3. Hardware-Envelope Admissibility, Strict `0-ULP` & Strict Speedup Selection -/

structure HardwareEnvelope where
  computeUnits : Nat
  maxResidentTgs : Nat
  maxRegsPerThread : Nat
  maxSramBytes : Nat

structure PsoCandidate where
  kRes : Nat
  regsPerThread : Nat
  sramBytes : Nat
  zeroUlpExact : Bool
  latencyUs : Nat
  deriving DecidableEq

def candidateHardwareAdmissible (hw : HardwareEnvelope) (c : PsoCandidate) : Bool :=
  decide (0 < c.kRes ∧
          0 < hw.computeUnits ∧
          c.kRes * hw.computeUnits ≤ hw.maxResidentTgs ∧
          c.regsPerThread ≤ hw.maxRegsPerThread ∧
          c.sramBytes ≤ hw.maxSramBytes)

def candidateStrictlyBetter (hw : HardwareEnvelope) (baseUs : Nat) (c : PsoCandidate) : Bool :=
  candidateHardwareAdmissible hw c && c.zeroUlpExact && decide (0 < c.latencyUs ∧ c.latencyUs < baseUs)

def selectBestStep (hw : HardwareEnvelope) (baseUs : Nat)
    (best : Option PsoCandidate) (c : PsoCandidate) : Option PsoCandidate :=
  if candidateStrictlyBetter hw baseUs c then
    match best with
    | none => some c
    | some b => if c.latencyUs < b.latencyUs then some c else some b
  else
    best

def selectBestPso (hw : HardwareEnvelope) (baseUs : Nat)
    (cands : List PsoCandidate) : Option PsoCandidate :=
  cands.foldl (selectBestStep hw baseUs) none

/-- Helper: `selectBestStep` preserves validity of the winning candidate. -/
theorem selectBestStep_preserves_valid (hw : HardwareEnvelope) (baseUs : Nat)
    (best : Option PsoCandidate) (c : PsoCandidate)
    (hBest : ∀ b, best = some b → candidateStrictlyBetter hw baseUs b = true) :
    ∀ w, selectBestStep hw baseUs best c = some w →
      candidateStrictlyBetter hw baseUs w = true := by
  intro w hwEq
  unfold selectBestStep at hwEq
  split at hwEq
  · rename_i hBetter
    cases best with
    | none =>
      simp at hwEq
      subst hwEq
      exact hBetter
    | some b =>
      simp at hwEq
      split at hwEq
      · simp at hwEq; subst hwEq; exact hBetter
      · simp at hwEq; subst hwEq; exact hBest b rfl
  · exact hBest w hwEq

/-- Helper: foldl preserves `candidateStrictlyBetter` for any returned winner. -/
theorem foldl_selectBestStep_valid (hw : HardwareEnvelope) (baseUs : Nat)
    (cands : List PsoCandidate) (init : Option PsoCandidate)
    (hInit : ∀ b, init = some b → candidateStrictlyBetter hw baseUs b = true) :
    ∀ w, cands.foldl (selectBestStep hw baseUs) init = some w →
      candidateStrictlyBetter hw baseUs w = true := by
  induction cands generalizing init with
  | nil => exact hInit
  | cons c cs ih =>
    intro w hFold
    simp only [List.foldl_cons] at hFold
    exact ih (selectBestStep hw baseUs init c)
      (selectBestStep_preserves_valid hw baseUs init c hInit) w hFold

/-- Theorem (Fail-Closed `0-ULP` & Strict-Speedup Pareto Soundness):
    For any unbounded candidate list `cands` and any hardware envelope `hw`,
    if `selectBestPso hw baseUs cands = some w`, then `w` is guaranteed to:
    1. Satisfy hardware occupancy (`0 < w.kRes`, `w.kRes * cu ≤ maxResidentTgs`),
    2. Respect register and SRAM ceilings (`w.regsPerThread ≤ maxRegs`, `w.sramBytes ≤ maxSram`),
    3. Be literally `0-ULP` exact (`w.zeroUlpExact = true`), AND
    4. Strictly outperform baseline latency (`0 < w.latencyUs < baseUs`, zero regression!). -/
theorem prewarm_autolock_winner_zero_ulp_and_strict_speedup
    (hw : HardwareEnvelope) (baseUs : Nat) (cands : List PsoCandidate) (w : PsoCandidate)
    (hWin : selectBestPso hw baseUs cands = some w) :
    0 < w.kRes ∧
    0 < hw.computeUnits ∧
    w.kRes * hw.computeUnits ≤ hw.maxResidentTgs ∧
    w.regsPerThread ≤ hw.maxRegsPerThread ∧
    w.sramBytes ≤ hw.maxSramBytes ∧
    w.zeroUlpExact = true ∧
    0 < w.latencyUs ∧
    w.latencyUs < baseUs := by
  have hBetter : candidateStrictlyBetter hw baseUs w = true :=
    foldl_selectBestStep_valid hw baseUs cands none (fun _ h => by cases h) w hWin
  unfold candidateStrictlyBetter candidateHardwareAdmissible at hBetter
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hBetter
  exact ⟨hBetter.1.1.1, hBetter.1.1.2.1, hBetter.1.1.2.2.1, hBetter.1.1.2.2.2.1,
         hBetter.1.1.2.2.2.2, hBetter.1.2, hBetter.2.1, hBetter.2.2⟩

/-- Theorem (Fail-Closed Rejection of 1-ULP or Slower Candidates):
    If every candidate in `cands` either fails `0-ULP` or fails to beat `baseUs`,
    `selectBestPso` returns `none` (baseline strictly retained). -/
theorem prewarm_autolock_fails_closed_when_no_faster_zero_ulp
    (hw : HardwareEnvelope) (baseUs : Nat) (cands : List PsoCandidate)
    (hNone : ∀ c ∈ cands, c.zeroUlpExact = false ∨ baseUs ≤ c.latencyUs) :
    selectBestPso hw baseUs cands = none := by
  cases hRes : selectBestPso hw baseUs cands with
  | none => rfl
  | some w =>
    have hMem : ∀ (xs : List PsoCandidate) (acc : Option PsoCandidate) (x : PsoCandidate),
        xs.foldl (selectBestStep hw baseUs) acc = some x →
        (acc = some x ∨ x ∈ xs) := by
      intro xs
      induction xs with
      | nil => intro acc x h; exact Or.inl h
      | cons y ys ih =>
        intro acc x h
        simp only [List.foldl_cons] at h
        rcases ih (selectBestStep hw baseUs acc y) x h with hAcc | hTail
        · unfold selectBestStep at hAcc
          split at hAcc
          · cases acc with
            | none =>
              simp at hAcc; subst hAcc; exact Or.inr List.mem_cons_self
            | some b =>
              simp at hAcc
              split at hAcc
              · simp at hAcc; subst hAcc; exact Or.inr List.mem_cons_self
              · simp at hAcc; subst hAcc; exact Or.inl rfl
          · exact Or.inl hAcc
        · exact Or.inr (List.mem_cons_of_mem _ hTail)
    have hIn : w ∈ cands := by
      rcases hMem cands none w hRes with hAbs | hIn
      · cases hAbs
      · exact hIn
    have hWin := prewarm_autolock_winner_zero_ulp_and_strict_speedup hw baseUs cands w hRes
    rcases hNone w hIn with hNot0 | hSlow
    · rw [hWin.2.2.2.2.2.1] at hNot0; cases hNot0
    · exact absurd hWin.2.2.2.2.2.2.2 (Nat.not_lt.mpr hSlow)

/-! ## 4. Time-Bounded Top-K (`K ≤ 3`) Hot-Tune Budget & Exact Pre-State Restoration -/

structure PrewarmProbeState where
  progPos : Nat
  saveRecurIn : Bool
  gdnReadonly : Nat
  prevRewriterId : Nat
  testedCount : Nat
  elapsedMs : Nat

def runBoundedTopKProbes (budgetMs maxK : Nat) (st : PrewarmProbeState)
    (probeCostsMs : List Nat) : PrewarmProbeState :=
  let rec go (cur : PrewarmProbeState) : List Nat → PrewarmProbeState
    | [] => cur
    | cost :: rest =>
      if cur.testedCount < maxK ∧ cur.elapsedMs + cost ≤ budgetMs then
        go { cur with testedCount := cur.testedCount + 1, elapsedMs := cur.elapsedMs + cost } rest
      else
        cur
  go st probeCostsMs

theorem runBoundedTopKProbes_bounds_and_restores
    (budgetMs maxK : Nat) (st : PrewarmProbeState) (costs : List Nat)
    (hInitK : st.testedCount ≤ maxK) (hInitT : st.elapsedMs ≤ budgetMs) :
    let fin := runBoundedTopKProbes budgetMs maxK st costs
    fin.testedCount ≤ maxK ∧
    fin.elapsedMs ≤ budgetMs ∧
    fin.progPos = st.progPos ∧
    fin.saveRecurIn = st.saveRecurIn ∧
    fin.gdnReadonly = st.gdnReadonly ∧
    fin.prevRewriterId = st.prevRewriterId := by
  suffices ∀ (xs : List Nat) (cur : PrewarmProbeState),
      cur.testedCount ≤ maxK → cur.elapsedMs ≤ budgetMs →
      let fin := runBoundedTopKProbes.go budgetMs maxK cur xs
      fin.testedCount ≤ maxK ∧
      fin.elapsedMs ≤ budgetMs ∧
      fin.progPos = cur.progPos ∧
      fin.saveRecurIn = cur.saveRecurIn ∧
      fin.gdnReadonly = cur.gdnReadonly ∧
      fin.prevRewriterId = cur.prevRewriterId by
    exact this costs st hInitK hInitT
  intro xs
  induction xs with
  | nil =>
    intro cur hK hT
    exact ⟨hK, hT, rfl, rfl, rfl, rfl⟩
  | cons c cs ih =>
    intro cur hK hT
    simp only [runBoundedTopKProbes.go]
    split
    · rename_i hCond
      exact ih _ (Nat.succ_le_of_lt hCond.1) hCond.2
    · exact ⟨hK, hT, rfl, rfl, rfl, rfl⟩

/-! ## 5. Constructive Algorithmic Refutation (`LeanPoo.Verification.AlgorithmicRefutation`) -/

section AlgorithmicRefutation

open LeanPoo.Verification

/-- Unsound latency-only E-Graph selector skipping the `0-ULP` exactness guard. -/
def naiveLatencyOnlyAdmits (hw : HardwareEnvelope) (baseUs : Nat) (c : PsoCandidate) : Bool :=
  candidateHardwareAdmissible hw c && decide (0 < c.latencyUs ∧ c.latencyUs < baseUs)

def witnessHwEnv : HardwareEnvelope :=
  { computeUnits := 8, maxResidentTgs := 64, maxRegsPerThread := 128, maxSramBytes := 32768 }

def witnessFastOneUlpCandidate : PsoCandidate :=
  { kRes := 2, regsPerThread := 64, sramBytes := 16384, zeroUlpExact := false, latencyUs := 50 }

def egraphLatencyOnlyRefutation : Option PsoCandidate :=
  refuteOptimization [witnessFastOneUlpCandidate]
    (fun c => candidateStrictlyBetter witnessHwEnv 100 c)
    (fun c => naiveLatencyOnlyAdmits witnessHwEnv 100 c)
    (fun _ a b => a == b)

theorem egraph_latency_only_selector_refuted :
    ¬ (∀ c : PsoCandidate,
      (candidateStrictlyBetter witnessHwEnv 100 c == naiveLatencyOnlyAdmits witnessHwEnv 100 c) = true) :=
  refuteOptimization_disproves [witnessFastOneUlpCandidate]
    (fun c => candidateStrictlyBetter witnessHwEnv 100 c)
    (fun c => naiveLatencyOnlyAdmits witnessHwEnv 100 c)
    (fun _ a b => a == b)
    witnessFastOneUlpCandidate rfl

def egraphLatencyOnlyWitness : CounterexampleWitness :=
  exportOptimizationCounterexample
    "egraph-rewrite-non-zero-ulp-fastpath"
    witnessFastOneUlpCandidate
    (fun c => candidateStrictlyBetter witnessHwEnv 100 c)
    (fun c => naiveLatencyOnlyAdmits witnessHwEnv 100 c)
    (fun c => Lean.Json.mkObj [("candUs", Lean.Json.num c.latencyUs),
                               ("zeroUlpExact", Lean.Json.bool c.zeroUlpExact)])
    Lean.Json.bool
    "Faster candidate (50us < 100us) with zeroUlpExact=false is strictly rejected by selectBestPso."

#guard egraphLatencyOnlyRefutation == some witnessFastOneUlpCandidate
#guard detectWitnessProbeKind egraphLatencyOnlyWitness.toJson == .optimizationRefinement
#guard (CounterexampleWitness.fromJson? egraphLatencyOnlyWitness.toJson).isSome

end AlgorithmicRefutation

/-! ## 6. Code-Bound Empirical Contract Grounding (`LeanPoo.Verification`) -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  prewarmEgraphAutolockEntry
  proves: [prewarm_autolock_preserves_frozen_weights_and_kv,
           prewarm_autolock_invalidation_exact,
           prewarm_autolock_winner_zero_ulp_and_strict_speedup,
           prewarm_autolock_fails_closed_when_no_faster_zero_ulp,
           runBoundedTopKProbes_bounds_and_restores,
           egraph_latency_only_selector_refuted]

end Kontinuum.PersistentCpsMimo.PrewarmEgraphAutoLock
