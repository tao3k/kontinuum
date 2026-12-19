/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Unbounded Algebraic & Linearization Proofs built directly on
   `tao3k/lean-poo` (`LeanPoo.C4.VerifiedOrder`) for eliminating 46 multi-field
   bare `set!`-mutated top-level globals and 2 blocking hot-path FIFO gates:

     1. Authentic `:clan/poo/mop` Tier-1 capability `StrataQsbrHooksCap.`
        (`std/contracts/strata-qsbr-hooks-capability.ss`, slice
        `emmu-kv.strata-qsbr-hooks`) + generic lock-free CAS slice updater
        `update-capability-slice!` in `std/contracts/capability-mop.ss`,
        replacing `*strata-hook-mu*` and 3 bare `set!` globals in
        `runtime/emmu-kv/moe-strata-engine.ss`.
     2. Lock-free CAS `SpecPolicySnapshot` replacing `*spec-policy-mu*` and
        3 bare `set!` globals in `runtime/emmu-kv/spec-orchestrator.ss`.
     3. Tear-free immutable 16-field `RuntimeProfileState` published via
        lock-free CAS in `server/speculative-plane/runtime-profile.ss`,
        eliminating torn multi-field hot-swap/rollback reads and concurrent
        `spec-policy` clobbering.
     4. Tear-free immutable `HwCalibState` with pre-publication anchor
        monotonicity and operator-pinned ITL guard replacing 18 bare `set!`
        globals and in-place mutated `f64vector`s in `server/wire/hw-calibration.ss`.
     5. Tear-free immutable 5-field `SelfSpecConfig` replacing 5 bare `set!`
        globals in `server/speculative-plane/self-spec-core.ss`, plus atomic
        fiber scheduler publication in `server/scheduler-plane/online-profile-tuner.ss`.

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder

namespace Kontinuum.PersistentCpsMimo.AtomicSnapshotConvergence

open LeanPoo.C4

/-! ## Section 1: `tao3k/lean-poo` C4 Linearization of `StrataQsbrHooksCap.` -/

private def strataQsbrMopGraph : Graph := ⟨[
  ⟨"ContractProtocolMixin",       [],                               true⟩,
  ⟨"CapabilitySliceBase",         [["ContractProtocolMixin"]],      false⟩,
  ⟨"StrataQsbrHooksCap",          [["CapabilitySliceBase"]],        false⟩,
  ⟨"EmmuKvStrataQsbrHooksCap",    [["StrataQsbrHooksCap"]],         false⟩
]⟩

private def strataQsbrMopOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard strataQsbrMopOrder strataQsbrMopGraph "EmmuKvStrataQsbrHooksCap" ==
  some ["EmmuKvStrataQsbrHooksCap", "StrataQsbrHooksCap",
        "CapabilitySliceBase", "ContractProtocolMixin"]

/-- Theorem 1 (`LeanPoo.C4.VerifiedOrder`): Every verified C4 linearization of
    the `StrataQsbrHooksCap.` CLOS-MOP hierarchy is duplicate-free. -/
theorem strata_qsbr_hooks_c4_linearizations_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

/-! ## Section 2: `StrataQsbrHooksCap.` Orthogonal CAS Update & Fail-Closed Admissibility -/

inductive HookSlotValue where
  | noneVal
  | structRecord (id : Nat)
  | procClosure  (id : Nat)
  | invalidScalar
  deriving DecidableEq, Repr

structure StrataQsbrHooksSnap where
  continuationRegistry : HookSlotValue
  currentRegistryProbe : HookSlotValue
  fiberMinEpochProbe   : HookSlotValue
  deriving DecidableEq, Repr

def isRegistrySlotAdmissible : HookSlotValue → Bool
  | .noneVal        => true
  | .structRecord _ => true
  | _               => false

def isProbeSlotAdmissible : HookSlotValue → Bool
  | .noneVal       => true
  | .procClosure _ => true
  | _              => false

def strataQsbrAdmissible (s : StrataQsbrHooksSnap) : Bool :=
  isRegistrySlotAdmissible s.continuationRegistry &&
  isProbeSlotAdmissible s.currentRegistryProbe &&
  isProbeSlotAdmissible s.fiberMinEpochProbe

def updateContinuationRegistry (s : StrataQsbrHooksSnap) (v : HookSlotValue) :
    StrataQsbrHooksSnap :=
  { s with continuationRegistry := if isRegistrySlotAdmissible v then v else .noneVal }

def updateCurrentRegistryProbe (s : StrataQsbrHooksSnap) (v : HookSlotValue) :
    StrataQsbrHooksSnap :=
  { s with currentRegistryProbe := if isProbeSlotAdmissible v then v else .noneVal }

def updateFiberMinEpochProbe (s : StrataQsbrHooksSnap) (v : HookSlotValue) :
    StrataQsbrHooksSnap :=
  { s with fiberMinEpochProbe := if isProbeSlotAdmissible v then v else .noneVal }

/-- Theorem 2: Atomic CAS updates on `StrataQsbrHooksCap.` preserve both
    orthogonal slots identically and preserve algebraic contract admissibility
    (ZERO `Any`) across all inputs. -/
theorem strata_qsbr_cas_updates_preserve_orthogonality_and_admissibility
    (s : StrataQsbrHooksSnap) (r p f : HookSlotValue) :
    let s1 := updateContinuationRegistry s r
    let s2 := updateCurrentRegistryProbe s1 p
    let s3 := updateFiberMinEpochProbe s2 f
    s1.currentRegistryProbe = s.currentRegistryProbe ∧
    s1.fiberMinEpochProbe = s.fiberMinEpochProbe ∧
    s2.continuationRegistry = s1.continuationRegistry ∧
    s2.fiberMinEpochProbe = s.fiberMinEpochProbe ∧
    s3.continuationRegistry = s1.continuationRegistry ∧
    s3.currentRegistryProbe = s2.currentRegistryProbe ∧
    strataQsbrAdmissible s3 = true := by
  simp only [updateContinuationRegistry, updateCurrentRegistryProbe,
             updateFiberMinEpochProbe, strataQsbrAdmissible, Bool.and_eq_true]
  refine ⟨trivial, trivial, trivial, trivial, trivial, trivial, ?_⟩
  constructor
  · constructor
    · cases hrv : isRegistrySlotAdmissible r
      · simp [isRegistrySlotAdmissible]
      · simp [hrv]
    · cases hpv : isProbeSlotAdmissible p
      · simp [isProbeSlotAdmissible]
      · simp [hpv]
  · cases hfv : isProbeSlotAdmissible f
    · simp [isProbeSlotAdmissible]
    · simp [hfv]

/-! ## Section 3: Lock-Free CAS `SpecPolicySnapshot` Monotonicity & Fail-Closed Digest -/

structure SpecPolicySnap where
  hasWords : Bool
  digest   : Nat
  gen      : Nat
  deriving DecidableEq, Repr

def specPolicyInstallCas (cur : SpecPolicySnap) (computedDigest expectedDigest : Nat) :
    Bool × SpecPolicySnap :=
  if expectedDigest ≠ 0 ∧ computedDigest ≠ expectedDigest then
    (false, cur)
  else
    let effectiveDigest := if expectedDigest = 0 then computedDigest else expectedDigest
    (true, ⟨true, effectiveDigest, cur.gen + 1⟩)

/-- Theorem 3: `spec-policy-install-u32!` rejects mismatched expected digests
    fail-closed without mutating state, and otherwise atomically increments
    generation while publishing cohesive `(words, digest, gen)`. -/
theorem spec_policy_cas_install_monotonic_and_fail_closed
    (cur : SpecPolicySnap) (computedDigest expectedDigest : Nat) :
    ((expectedDigest ≠ 0 ∧ computedDigest ≠ expectedDigest) →
      specPolicyInstallCas cur computedDigest expectedDigest = (false, cur)) ∧
    (¬(expectedDigest ≠ 0 ∧ computedDigest ≠ expectedDigest) →
      let res := specPolicyInstallCas cur computedDigest expectedDigest
      res.1 = true ∧
      res.2.hasWords = true ∧
      res.2.gen = cur.gen + 1 ∧
      res.2.digest = (if expectedDigest = 0 then computedDigest else expectedDigest)) := by
  constructor
  · intro hBad
    simp [specPolicyInstallCas, hBad]
  · intro hOk
    simp [specPolicyInstallCas, hOk]

/-! ## Section 4: Tear-Free 16-Field `RuntimeProfileState` Hot-Swap & Rollback Coherence -/

structure ProfileBundleTuple where
  gen        : Nat
  profileId  : Nat
  servingId  : Nat
  concId     : Nat
  memId      : Nat
  deriving DecidableEq, Repr

def BundleCoherent (b : ProfileBundleTuple) : Prop :=
  b.profileId = b.gen ∧ b.servingId = b.gen ∧ b.concId = b.gen ∧ b.memId = b.gen

structure RuntimeProfileState where
  active       : Option ProfileBundleTuple
  prev         : Option ProfileBundleTuple
  specPolicyId : Nat
  specGen      : Nat
  deriving DecidableEq, Repr

def RuntimeProfileCoherent (st : RuntimeProfileState) : Prop :=
  (∀ a, st.active = some a → BundleCoherent a) ∧
  (∀ p, st.prev = some p → BundleCoherent p)

def hotswapProfileCas (st : RuntimeProfileState) : Option RuntimeProfileState :=
  match st.active with
  | none => none
  | some cur =>
    let ng := cur.gen + 1
    let nxt : ProfileBundleTuple := ⟨ng, ng, ng, ng, ng⟩
    some { st with active := some nxt, prev := some cur }

def hotswapSpecPolicyCas (st : RuntimeProfileState) (newPolId : Nat) : RuntimeProfileState :=
  { st with specPolicyId := newPolId, specGen := st.specGen + 1 }

def rollbackProfileCas (st : RuntimeProfileState) : Option RuntimeProfileState :=
  match st.active, st.prev with
  | some cur, some prv =>
    some { st with active := some prv, prev := some cur }
  | _, _ => none

/-- Theorem 4: Atomic CAS `hotswapProfileCas` preserves full multi-field bundle
    coherence across active & previous slots AND never clobbers concurrent
    `specPolicyId` / `specGen`. -/
theorem runtime_profile_hotswap_preserves_coherence_and_spec_policy
    (st st' : RuntimeProfileState)
    (hCoh : RuntimeProfileCoherent st)
    (hSwap : hotswapProfileCas st = some st') :
    RuntimeProfileCoherent st' ∧
    st'.specPolicyId = st.specPolicyId ∧
    st'.specGen = st.specGen := by
  cases hAct : st.active with
  | none =>
    simp [hotswapProfileCas, hAct] at hSwap
  | some cur =>
    simp [hotswapProfileCas, hAct] at hSwap
    subst hSwap
    rcases hCoh with ⟨hActiveCoh, _⟩
    refine ⟨⟨?_, ?_⟩, rfl, rfl⟩
    · intro a ha
      injection ha with haEq
      subst haEq
      exact ⟨rfl, rfl, rfl, rfl⟩
    · intro p hp
      injection hp with hpEq
      subst hpEq
      exact hActiveCoh cur hAct

/-- Theorem 5: Atomic CAS `hotswapSpecPolicyCas` strictly increments `specGen`
    while leaving both `active` and `prev` profile bundles untouched. -/
theorem runtime_profile_spec_policy_cas_orthogonal
    (st : RuntimeProfileState) (newPolId : Nat)
    (hCoh : RuntimeProfileCoherent st) :
    let st' := hotswapSpecPolicyCas st newPolId
    RuntimeProfileCoherent st' ∧
    st'.active = st.active ∧
    st'.prev = st.prev ∧
    st'.specPolicyId = newPolId ∧
    st'.specGen = st.specGen + 1 := by
  exact ⟨hCoh, rfl, rfl, rfl, rfl⟩

/-- Theorem 6: Atomic CAS `rollbackProfileCas` preserves full coherence and
    `specGen`, and double rollback restores the exact original state. -/
theorem runtime_profile_rollback_coherent_and_involutive
    (st st1 : RuntimeProfileState)
    (hCoh : RuntimeProfileCoherent st)
    (hRb : rollbackProfileCas st = some st1) :
    RuntimeProfileCoherent st1 ∧
    st1.specGen = st.specGen ∧
    rollbackProfileCas st1 = some st := by
  cases hAct : st.active with
  | none =>
    simp [rollbackProfileCas, hAct] at hRb
  | some cur =>
    cases hPrv : st.prev with
    | none =>
      simp [rollbackProfileCas, hAct, hPrv] at hRb
    | some prv =>
      simp [rollbackProfileCas, hAct, hPrv] at hRb
      subst hRb
      rcases hCoh with ⟨hActiveCoh, hPrevCoh⟩
      refine ⟨⟨?_, ?_⟩, rfl, ?_⟩
      · intro a ha
        injection ha with haEq
        subst haEq
        exact hPrevCoh prv hPrv
      · intro p hp
        injection hp with hpEq
        subst hpEq
        exact hActiveCoh cur hAct
      · cases st
        simp [rollbackProfileCas] at hAct hPrv ⊢
        subst hAct
        subst hPrv
        exact ⟨rfl, rfl⟩

/-! ## Section 5: `HwCalibState` Phase N1 Self-Heal Monotonicity & Anchor Clamping -/

structure HwCalibSnap where
  t1MinEnvMilli     : Nat
  itlBudgetMilli    : Nat
  itlSelfHeal       : Bool
  itlOperatorPinned : Bool
  deriving DecidableEq, Repr

def clampItlMilli (raw : Nat) : Nat :=
  Nat.max 55000 (Nat.min 220000 raw)

def applyPhaseN1SelfHeal (s : HwCalibSnap) (pureDecode : Bool)
    (waveRows waveMilli : Nat) : HwCalibSnap :=
  if pureDecode && s.itlSelfHeal && !s.itlOperatorPinned &&
     waveRows ≤ 4 && waveMilli * 100 < s.t1MinEnvMilli * 97 then
    let nextEnv := Nat.max 500 ((s.t1MinEnvMilli + waveMilli) / 2)
    let nextBudget := clampItlMilli ((nextEnv * 65) / 10)
    { s with t1MinEnvMilli := nextEnv, itlBudgetMilli := nextBudget }
  else
    s

/-- Theorem 7: Phase N1 ITL self-healing NEVER mutates an operator-pinned SLA
    budget, contracts `t1MinEnvMilli` monotonically when `t1MinEnvMilli ≥ 500`,
    and keeps healed `itlBudgetMilli` strictly inside `[55000, 220000]` (55..220 ms). -/
theorem hw_calib_phase_n1_pinned_guard_and_bounded
    (s : HwCalibSnap) (pureDecode : Bool) (waveRows waveMilli : Nat)
    (hEnvFloor : s.t1MinEnvMilli ≥ 500) :
    (s.itlOperatorPinned = true →
      applyPhaseN1SelfHeal s pureDecode waveRows waveMilli = s) ∧
    (let s' := applyPhaseN1SelfHeal s pureDecode waveRows waveMilli
     s'.t1MinEnvMilli ≤ s.t1MinEnvMilli ∧
     (s' ≠ s → 55000 ≤ s'.itlBudgetMilli ∧ s'.itlBudgetMilli ≤ 220000)) := by
  constructor
  · intro hPin
    simp [applyPhaseN1SelfHeal, hPin]
  · dsimp only
    by_cases hTrig :
        (pureDecode && s.itlSelfHeal && !s.itlOperatorPinned &&
         decide (waveRows ≤ 4) && decide (waveMilli * 100 < s.t1MinEnvMilli * 97)) = true
    · have hLt : waveMilli < s.t1MinEnvMilli := by
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hTrig
        omega
      simp only [applyPhaseN1SelfHeal, hTrig, ↓reduceIte, clampItlMilli]
      refine ⟨?_, ?_⟩
      · simp only [Nat.max_def]
        split <;> omega
      · intro _
        simp only [Nat.max_def, Nat.min_def]
        split <;> split <;> split <;> omega
    · simp only [applyPhaseN1SelfHeal, hTrig]
      exact ⟨Nat.le_refl _, fun hNe => False.elim (hNe rfl)⟩

/-! ## Section 6: `SelfSpecConfig` Bounded Window & Target-Pass Invariant -/

structure SelfSpecConfigSnap where
  modeId       : Nat
  window       : Nat
  targetPasses : Nat
  deriving DecidableEq, Repr

def configureSelfSpecSnap (modeId window targetPasses : Nat) : SelfSpecConfigSnap :=
  ⟨modeId, Nat.max 1 (Nat.min 8 window), Nat.max 1 targetPasses⟩

def setSelfSpecWindowCapSnap (s : SelfSpecConfigSnap) (win : Nat) : SelfSpecConfigSnap :=
  { s with window := Nat.max 1 (Nat.min 15 win) }

/-- Theorem 8: Atomic `SelfSpecConfig` publication and CAS window clamping keep
    `1 ≤ window ≤ 15` and `targetPasses ≥ 1` unconditionally while preserving
    orthogonal `modeId` and `targetPasses` across window cap updates. -/
theorem self_spec_config_bounds_and_orthogonality
    (modeId window targetPasses cap : Nat) :
    let s1 := configureSelfSpecSnap modeId window targetPasses
    let s2 := setSelfSpecWindowCapSnap s1 cap
    (1 ≤ s1.window ∧ s1.window ≤ 8 ∧ 1 ≤ s1.targetPasses) ∧
    (1 ≤ s2.window ∧ s2.window ≤ 15 ∧
     s2.modeId = s1.modeId ∧ s2.targetPasses = s1.targetPasses) := by
  simp only [configureSelfSpecSnap, setSelfSpecWindowCapSnap, Nat.max_def, Nat.min_def]
  refine ⟨⟨?_, ?_, ?_⟩, ⟨?_, ?_, trivial, trivial⟩⟩
  · split <;> split <;> omega
  · split <;> split <;> omega
  · split <;> omega
  · split <;> split <;> omega
  · split <;> split <;> omega

end Kontinuum.PersistentCpsMimo.AtomicSnapshotConvergence
