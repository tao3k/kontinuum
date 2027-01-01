import LeanPoo.Object.MOP
import LeanPoo.Object.CodeBoundMOP
import LeanPoo.Business.Interface
import LeanPoo.Business.Combinators
import LeanPoo.Business.Syntax
import LeanPoo.Business.Projection
import LeanPoo.Business.Monitor

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Refutation & Scheme CLOS-MOP Governance Constitution for Kontinuum GPU
Wavefront Execution (`dev/proofs/lean/BeyondTransformerEdvm/WavefrontBusinessInterfaceAndMopRefutationLaw.lean`).

Built directly on `LeanPoo` REV `a8cd4be` (`LeanPoo.Object.{MOP, CodeBoundMOP}` +
`LeanPoo.Business.{Interface, Combinators, Syntax, Projection, Monitor}`):

  1. **Scheme CLOS-MOP C4 Dispatch (`LeanPoo.Object.MOP`)**:
     Models Kontinuum's pure-Scheme `:clan/poo/mop` wavefront policy hierarchy
     (`WavefrontDispatchPolicy.` -> `SlicedMoeWavePolicy.` / `RoutedAttnWavePolicy.`
     / `DeviceTicketWavePolicy.`) via `[C4Dispatch]` + `MOP.simple1 SimplePolicy.all`
     (`contract-and`) + `MOP.standard1` (`:around` / `:primary`).
  2. **Refutation R1 — MoE Sliced Down-Accum Duplicate-`(b, e)` WAW Race**:
     Constructively disproves (`refuteBusinessThreats_disproves_safety`) unguarded
     `(b, e)` grouping for `mg_moe_down_slice_q4_0` (`per-expert-sliced-driver.ss`),
     then refines via `business_refine` + `forbid_rule` + certified `RuntimeMonitor`
     proving `wawCorrupted = false` across arbitrary untrusted routing streams.
  3. **Refutation R2 — Non-Quiescent Ticket Destroy vs Unbounded Multi-Chunk Leak**:
     Constructively disproves BOTH premature `gpu-prog-release-tickets!` while
     async `tk-B` is live AND unbounded multi-chunk ticket retention without
     quiescent release (`pre-wired-expert-slab-driver{-core}.ss`), then proves the
     refined Quiescent Drain-Before-Release `RuntimeMonitor` preserves both safety
     and bounded retired tickets for all unbounded traces.
  4. **Refutation R3 — Cross-Layer RAW/WAR Aliasing in Concurrent Routed Attention**:
     Constructively disproves output-only (`o_i ≠ o_j`) disjointness checks in
     `routed-attn-bank-exec-all-layers!` (`routed-attention-driver.ss`) when
     `o_i ∈ {q_j, k_j, v_j, kept_j}` under `MTLDispatchTypeConcurrent`, then proves
     the full WAW + RAW/WAR `business_refine` + `RuntimeMonitor` prevents aliasing
     races by forcing deterministic in-CB serial fallback.

Zero `sorry`, zero axioms, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.WavefrontBusinessInterfaceAndMopRefutationLaw

open LeanPoo.Object
open LeanPoo.Object.MethodCombination
open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation
open LeanPoo.Verification
open scoped LeanPoo.Business.Syntax

/-! ## Part 1: Scheme CLOS-MOP C4 Wavefront Policy Dispatch (`LeanPoo.Object.MOP`) -/

/-- Carrier mirroring Kontinuum's Scheme CLOS-MOP wavefront policy prototypes
(`runtime/wavefront/wavefront-dispatch-mop.ss`). -/
structure WavefrontPolicyCarrier where
  protoChain : List String
  hasDupTokenExpert : Bool
  asyncTicketsLive : Nat
  hasCrossLayerRawWar : Bool
  deriving DecidableEq, Repr

instance : C4Dispatch WavefrontPolicyCarrier where
  precedence c := c.protoChain

/-- Algebraic unfolding lemmas for `MethodIndex` well-founded recursion. -/
private theorem lookup_node_nil {M : Type} (v : List M) (cs : List (Specializer × MethodIndex M)) :
    (MethodIndex.node v cs).lookup [] = v := by
  conv => lhs; unfold MethodIndex.lookup

private theorem lookup_node_cons {M : Type} (v : List M) (cs : List (Specializer × MethodIndex M))
    (k : Specializer) (ks : List Specializer) :
    (MethodIndex.node v cs).lookup (k :: ks) =
      ((MethodIndex.child? cs k).map (fun c => c.lookup ks)).getD [] := by
  conv => lhs; unfold MethodIndex.lookup

private theorem alter_node_nil {M : Type} (v : List M) (cs : List (Specializer × MethodIndex M))
    (f : List M → List M) :
    (MethodIndex.node v cs).alter [] f = .node (f v) cs := by
  conv => lhs; unfold MethodIndex.alter

private theorem alter_node_cons {M : Type} (v : List M) (cs : List (Specializer × MethodIndex M))
    (k : Specializer) (ks : List Specializer) (f : List M → List M) :
    (MethodIndex.node v cs).alter (k :: ks) f =
      let child := (MethodIndex.child? cs k).getD MethodIndex.empty
      let updated := child.alter ks f
      let children :=
        if cs.any (fun entry => entry.1 == k) then
          cs.map fun entry => if entry.1 == k then (k, updated) else entry
        else cs ++ [(k, updated)]
      .node v children := by
  conv => lhs; unfold MethodIndex.alter

/-- C4 `contract-and` (`SimplePolicy.all`) CLOS-MOP generic function checking
wavefront dispatch admissibility across inherited policy layers. -/
def wavefrontContractMop :
    Multimethod WavefrontPolicyCarrier
      (SimpleContribution WavefrontPolicyCarrier Id Bool Bool) (Id Bool) :=
  let gf0 : Multimethod WavefrontPolicyCarrier
      (SimpleContribution WavefrontPolicyCarrier Id Bool Bool) (Id Bool) :=
    MOP.simple1 (M := Id) SimplePolicy.all
  { gf0 with
    index :=
      ((((gf0.index.prepend (MOP.on1 "base-wave") (MethodCandidate.always (.item fun _ => pure true)))
        |>.prepend (MOP.on1 "sliced-moe-wave") (MethodCandidate.always (.item fun c => pure (!c.hasDupTokenExpert))))
        |>.prepend (MOP.on1 "device-ticket-wave") (MethodCandidate.always (.item fun c => pure (c.asyncTicketsLive == 0))))
        |>.prepend (MOP.on1 "routed-attn-wave") (MethodCandidate.always (.item fun c => pure (!c.hasCrossLayerRawWar)))) }

/-- Theorem 1 (`LeanPoo.Object.MOP` `contract-and`): Under C4 `SimplePolicy.all`
combination, any child policy in `["sliced-moe-wave", "device-ticket-wave",
"routed-attn-wave", "base-wave"]` strictly tightens admissibility:
- valid quiescent, WAW-free, alias-free wave is admitted (`.ok true`);
- duplicate `(b, e)` WAW hazard, live async ticket release, or cross-layer
  RAW/WAR aliasing is conjunctively rejected (`.ok false`). -/
theorem wavefront_mop_contract_and_sound :
    wavefrontContractMop.referenceCall
      { protoChain := ["sliced-moe-wave", "device-ticket-wave", "routed-attn-wave", "base-wave"]
        hasDupTokenExpert := false
        asyncTicketsLive := 0
        hasCrossLayerRawWar := false } = .ok true ∧
    wavefrontContractMop.referenceCall
      { protoChain := ["sliced-moe-wave", "base-wave"]
        hasDupTokenExpert := true
        asyncTicketsLive := 0
        hasCrossLayerRawWar := false } = .ok false ∧
    wavefrontContractMop.referenceCall
      { protoChain := ["device-ticket-wave", "base-wave"]
        hasDupTokenExpert := false
        asyncTicketsLive := 1
        hasCrossLayerRawWar := false } = .ok false ∧
    wavefrontContractMop.referenceCall
      { protoChain := ["routed-attn-wave", "base-wave"]
        hasDupTokenExpert := false
        asyncTicketsLive := 0
        hasCrossLayerRawWar := true } = .ok false := by
  simp [wavefrontContractMop, MOP.simple1, Multimethod.simple, MOP.on1,
    C4Dispatch.precedence, Multimethod.referenceCall,
    MethodIndex.prepend, MethodIndex.empty, MethodIndex.reference,
    MethodIndex.tuples, MethodIndex.child?,
    alter_node_nil, alter_node_cons, lookup_node_nil, lookup_node_cons,
    MethodCandidate.selected, MethodCandidate.applies, MethodCandidate.method,
    SimpleMethods.prepend, BEq.beq, instBEqSpecializer.beq]
  exact ⟨rfl, rfl, rfl, rfl⟩

/-- CLOS standard combination (`MOP.standard1`) with `:around` fail-closed
membrane wrapping `:primary` concurrent dispatch selection (`true` = concurrent,
`false` = deterministic in-CB serial fallback). -/
def routedModeStandardMop :
    Multimethod WavefrontPolicyCarrier
      (Contribution WavefrontPolicyCarrier Id Bool) (Id Bool) :=
  let gf0 : Multimethod WavefrontPolicyCarrier
      (Contribution WavefrontPolicyCarrier Id Bool) (Id Bool) :=
    MOP.standard1 (M := Id) (fun _ => pure false)
  { gf0 with
    index :=
      ((gf0.index.prepend (MOP.on1 "base-wave")
          (MethodCandidate.always (.primary fun _ _ => pure true)))
        |>.prepend (MOP.on1 "routed-attn-wave")
          (MethodCandidate.always (.around fun callNext c =>
            if c.hasCrossLayerRawWar then pure false else callNext ()))) }

/-- Theorem 2 (`LeanPoo.Object.MOP` CLOS `:around` combination): The `:around`
membrane on `routed-attn-wave` overrides `:primary` concurrent mode to `.ok false`
(serial fallback) whenever cross-layer RAW/WAR aliasing is present, while
delegating via `callNext ()` to concurrent mode (`.ok true`) when disjoint. -/
theorem routed_mode_around_membrane_sound :
    routedModeStandardMop.referenceCall
      { protoChain := ["routed-attn-wave", "base-wave"]
        hasDupTokenExpert := false
        asyncTicketsLive := 0
        hasCrossLayerRawWar := false } = .ok true ∧
    routedModeStandardMop.referenceCall
      { protoChain := ["routed-attn-wave", "base-wave"]
        hasDupTokenExpert := false
        asyncTicketsLive := 0
        hasCrossLayerRawWar := true } = .ok false := by
  simp [routedModeStandardMop, MOP.standard1, Multimethod.standard, MOP.on1,
    C4Dispatch.precedence, Multimethod.referenceCall,
    MethodIndex.prepend, MethodIndex.empty, MethodIndex.reference,
    MethodIndex.tuples, MethodIndex.child?,
    alter_node_nil, alter_node_cons, lookup_node_nil, lookup_node_cons,
    MethodCandidate.selected, MethodCandidate.applies, MethodCandidate.method,
    Methods.prepend, effective, callChain, runSides,
    BEq.beq, instBEqSpecializer.beq]
  exact ⟨rfl, rfl⟩

/-! ## Part 2: Refutation R1 — MoE Sliced Down-Accum Duplicate-`(b, e)` WAW Race -/

/-- Helper lifting a finite action list and deterministic partial step into a
`BackwardSystem` successor list. -/
def forwardEdges {S A : Type} (actions : List A) (step : S → A → Option S) (s : S) :
    List (A × S) :=
  actions.filterMap fun a => (step s a).map fun s' => (a, s')

/-- Minimal state capturing whether token-expert slots have already been
scheduled in the current `mg_moe_down_slice_q4_0` micro-wave and whether a
duplicate `(b, e)` WAW race occurred. -/
structure MoeWaveState where
  seenPair0 : Bool
  seenPair1 : Bool
  wawCorrupted : Bool
  deriving DecidableEq, Repr

inductive MoeRouteEffect where
  | enqueuePair0
  | enqueuePair1
  deriving DecidableEq, Repr

def moePairSeen (s : MoeWaveState) : MoeRouteEffect → Bool
  | .enqueuePair0 => s.seenPair0
  | .enqueuePair1 => s.seenPair1

def buggyMoeStep (s : MoeWaveState) (e : MoeRouteEffect) : Option MoeWaveState :=
  match e with
  | .enqueuePair0 =>
      some { s with
        seenPair0 := true
        wawCorrupted := s.wawCorrupted || s.seenPair0 }
  | .enqueuePair1 =>
      some { s with
        seenPair1 := true
        wawCorrupted := s.wawCorrupted || s.seenPair1 }

def moeWawThreat : ThreatGoal MoeWaveState :=
  threat_query "moe-down-waw-race" (s : MoeWaveState)
    severity: "critical"
    ?- s.wawCorrupted

def buggyMoeSpec : BusinessSpec MoeWaveState MoeRouteEffect where
  name := "buggy-per-expert-sliced-moe"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyMoeStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [moeWawThreat]

def allMoeStates : List MoeWaveState :=
  [ { seenPair0 := false, seenPair1 := false, wawCorrupted := false }
  , { seenPair0 := true,  seenPair1 := false, wawCorrupted := false }
  , { seenPair0 := false, seenPair1 := true,  wawCorrupted := false }
  , { seenPair0 := true,  seenPair1 := true,  wawCorrupted := false }
  , { seenPair0 := true,  seenPair1 := false, wawCorrupted := true  }
  , { seenPair0 := false, seenPair1 := true,  wawCorrupted := true  }
  , { seenPair0 := true,  seenPair1 := true,  wawCorrupted := true  } ]

def buggyMoeSys : BackwardSystem MoeWaveState MoeRouteEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == { seenPair0 := false, seenPair1 := false, wawCorrupted := false })
    allMoeStates
    (forwardEdges [.enqueuePair0, .enqueuePair1] buggyMoeStep)

/-- **R1 Constructive Refutation (`[RED-NEG]`)**: Unguarded `(b, e)` grouping in
`per-expert-sliced-driver.ss` is provably UNSAFE — `refuteBusinessThreats`
synthesizes a shortest 2-step `AttackTrace` reaching `wawCorrupted = true`. -/
theorem r1_buggy_moe_waw_refuted :
    ∃ tr, refuteBusinessThreats buggyMoeSpec buggyMoeSys allMoeStates 4 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyMoeSys.isInit buggyMoeSys.stepRel s →
        buggyMoeSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyMoeSpec buggyMoeSys allMoeStates 4 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyMoeSpec buggyMoeSys allMoeStates 4 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyMoeSpec buggyMoeSys allMoeStates 4 64 tr h⟩

/-- Non-bypassable `forbid_rule` blocking duplicate `(b, e)` routing entries. -/
def forbidDupTokenExpert : SealedGuard MoeWaveState MoeRouteEffect :=
  forbid_rule "forbid-duplicate-token-expert" (s : MoeWaveState) (e : MoeRouteEffect)
    reason: "mg_moe_down_slice_q4_0 non-atomic ym[b, r0] += requires unique (b, e) per wave"
    :- moePairSeen s e = true

def safeMoeBaseSpec : BusinessSpec MoeWaveState MoeRouteEffect where
  name := "safe-per-expert-sliced-moe"
  protocol :=
    { inv := fun s => s.wawCorrupted = false
      authorized := fun s e => moePairSeen s e = false
      transition := fun s e s' => buggyMoeStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        cases e <;> simp only [buggyMoeStep, moePairSeen, Option.some.injEq] at hAuth hStep
        · subst hStep; simp [hInv, hAuth]
        · subst hStep; simp [hInv, hAuth] }
  threats := [moeWawThreat]

def safeMoeSpec : BusinessSpec MoeWaveState MoeRouteEffect :=
  business_refine safeMoeBaseSpec where
    sealed_guard: forbidDupTokenExpert
    threat: moeWawThreat

def safeMoeMonitor : RuntimeMonitor safeMoeSpec where
  decideAuth := fun s e => !moePairSeen s e
  applyStep := buggyMoeStep
  sound_auth := by
    intro s e hDec
    have hFalse : moePairSeen s e = false := by
      simpa using hDec
    refine ⟨hFalse, ?_⟩
    simp [forbidDupTokenExpert, hFalse]
  sound_step := fun _ _ _ _ hStep => hStep

/-- **R1 Certified Fix (`RuntimeMonitor`)**: On ANY arbitrary untrusted routing
stream (even adversarial streams full of duplicate `(b, e)` pairs!), suppressing
duplicates via `safeMoeMonitor.enforceTrace` preserves `wawCorrupted = false`. -/
theorem r1_safe_moe_monitor_preserves_zero_waw (s0 : MoeWaveState)
    (hInit : s0.wawCorrupted = false) (stream : List MoeRouteEffect) :
    (safeMoeMonitor.enforceTrace s0 stream).finalState.wawCorrupted = false :=
  safeMoeMonitor.enforceTrace_preserves_inv s0 stream hInit

/-! ## Part 3: Refutation R2 — Non-Quiescent Ticket Destroy vs Unbounded Multi-Chunk Leak -/

/-- State modeling Metal command-buffer ticket lifecycle across overlapped
`tk-B` Dense FFN (`asyncInFlight`) and multi-chunk MoE waves (`retiredTickets`). -/
structure TicketWaveState where
  asyncInFlight : Nat
  retiredTickets : Nat
  liveTicketDestroyed : Bool
  deriving DecidableEq, Repr

inductive TicketEffect where
  | launchAsyncB
  | waitAsyncB
  | finishChunkWaitOnly
  | releaseAllTickets
  deriving DecidableEq, Repr

def maxRetiredCap : Nat := 2

def rawTicketStep (s : TicketWaveState) (e : TicketEffect) : Option TicketWaveState :=
  match e with
  | .launchAsyncB =>
      if s.asyncInFlight < 1 then
        some { s with asyncInFlight := s.asyncInFlight + 1 }
      else none
  | .waitAsyncB =>
      if s.asyncInFlight > 0 then
        some { s with
          asyncInFlight := s.asyncInFlight - 1
          retiredTickets := min (s.retiredTickets + 1) (maxRetiredCap + 2) }
      else none
  | .finishChunkWaitOnly =>
      some { s with retiredTickets := min (s.retiredTickets + 1) (maxRetiredCap + 2) }
  | .releaseAllTickets =>
      if s.asyncInFlight > 0 then
        some { s with
          asyncInFlight := 0
          retiredTickets := 0
          liveTicketDestroyed := true }
      else
        some { s with retiredTickets := 0 }

def liveDestroyThreat : ThreatGoal TicketWaveState :=
  threat_query "live-ticket-destroyed" (s : TicketWaveState)
    severity: "critical"
    ?- s.liveTicketDestroyed

def ticketLeakThreat : ThreatGoal TicketWaveState :=
  threat_query "ticket-leak-overflow" (s : TicketWaveState)
    severity: "critical"
    ?- (decide (s.retiredTickets > maxRetiredCap))

def buggyTicketSpec : BusinessSpec TicketWaveState TicketEffect where
  name := "buggy-device-ticket-wave"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => rawTicketStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [liveDestroyThreat, ticketLeakThreat]

def allTicketStates : List TicketWaveState :=
  (List.range 2).flatMap fun a =>
    (List.range (maxRetiredCap + 3)).flatMap fun r =>
      [false, true].map fun d =>
        { asyncInFlight := a, retiredTickets := r, liveTicketDestroyed := d }

def buggyPrematureSys : BackwardSystem TicketWaveState TicketEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == { asyncInFlight := 0, retiredTickets := 0, liveTicketDestroyed := false })
    allTicketStates
    (forwardEdges [.launchAsyncB, .releaseAllTickets] rawTicketStep)

def buggyLeakOnlySys : BackwardSystem TicketWaveState TicketEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == { asyncInFlight := 0, retiredTickets := 0, liveTicketDestroyed := false })
    allTicketStates
    (forwardEdges [.finishChunkWaitOnly] rawTicketStep)

/-- **R2a Constructive Refutation (`[RED-NEG]`)**: Calling
`gpu-prog-release-tickets!` while async `tk-B` is in flight (`asyncInFlight > 0`)
is provably UNSAFE — `refuteBusinessThreats` proves `liveTicketDestroyed = true`
is reachable in 2 steps. -/
theorem r2a_premature_ticket_release_refuted :
    ∃ tr, refuteBusinessThreats buggyTicketSpec buggyPrematureSys allTicketStates 4 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyPrematureSys.isInit buggyPrematureSys.stepRel s →
        buggyTicketSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyTicketSpec buggyPrematureSys allTicketStates 4 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyTicketSpec buggyPrematureSys allTicketStates 4 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyTicketSpec buggyPrematureSys allTicketStates 4 64 tr h⟩

/-- **R2b Constructive Refutation (`[RED-NEG]`)**: Waiting non-last batch chunks
without quiescent `gpu-prog-release-tickets!` (current
`pre-wired-expert-slab-driver-core.ss` L516) leaks retired tickets past
`maxRetiredCap`. -/
theorem r2b_unreleased_chunk_ticket_leak_refuted :
    ∃ tr, refuteBusinessThreats buggyTicketSpec buggyLeakOnlySys allTicketStates 5 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyLeakOnlySys.isInit buggyLeakOnlySys.stepRel s →
        buggyTicketSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyTicketSpec buggyLeakOnlySys allTicketStates 5 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyTicketSpec buggyLeakOnlySys allTicketStates 5 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyTicketSpec buggyLeakOnlySys allTicketStates 5 64 tr h⟩

def forbidNonQuiescentRelease : SealedGuard TicketWaveState TicketEffect :=
  forbid_rule "forbid-non-quiescent-release" (s : TicketWaveState) (e : TicketEffect)
    reason: "kont_gpu_dev_release_tickets frees ALL device tickets; require asyncInFlight == 0"
    :- e = .releaseAllTickets; s.asyncInFlight > 0

def forbidUnboundedRetiredLeak : SealedGuard TicketWaveState TicketEffect :=
  forbid_rule "forbid-unbounded-retired-leak" (s : TicketWaveState) (e : TicketEffect)
    reason: "must drain quiescently before retiredTickets exceeds cap"
    :- (e = .waitAsyncB ∨ e = .finishChunkWaitOnly); s.retiredTickets ≥ maxRetiredCap

def safeTicketBaseSpec : BusinessSpec TicketWaveState TicketEffect where
  name := "safe-quiescent-ticket-wave"
  protocol :=
    { inv := fun s => s.liveTicketDestroyed = false ∧ s.retiredTickets ≤ maxRetiredCap
      authorized := fun s e =>
        match e with
        | .launchAsyncB => s.asyncInFlight < 1
        | .waitAsyncB => s.asyncInFlight > 0 ∧ s.retiredTickets < maxRetiredCap
        | .finishChunkWaitOnly => s.retiredTickets < maxRetiredCap
        | .releaseAllTickets => s.asyncInFlight = 0
      transition := fun s e s' => rawTicketStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        cases e <;> simp only [rawTicketStep] at hStep
        · simp only [hAuth, ↓reduceIte, Option.some.injEq] at hStep
          subst hStep; exact hInv
        · simp only [hAuth.1, ↓reduceIte, Option.some.injEq] at hStep
          subst hStep
          refine ⟨hInv.1, ?_⟩
          have hLt : s.retiredTickets < maxRetiredCap := hAuth.2
          exact Nat.le_trans (Nat.min_le_left _ _) hLt
        · simp only [Option.some.injEq] at hStep
          subst hStep
          refine ⟨hInv.1, ?_⟩
          have hLt : s.retiredTickets < maxRetiredCap := hAuth
          exact Nat.le_trans (Nat.min_le_left _ _) hLt
        · have hZero : s.asyncInFlight = 0 := hAuth
          simp only [hZero, Nat.lt_irrefl, ↓reduceIte, Option.some.injEq] at hStep
          subst hStep
          exact ⟨hInv.1, Nat.zero_le _⟩ }
  threats := [liveDestroyThreat, ticketLeakThreat]

def safeTicketSpec : BusinessSpec TicketWaveState TicketEffect :=
  business_refine safeTicketBaseSpec where
    sealed_guard: forbidNonQuiescentRelease
    sealed_guard: forbidUnboundedRetiredLeak

def safeTicketMonitor : RuntimeMonitor safeTicketSpec where
  decideAuth := fun s e =>
    match e with
    | .launchAsyncB => decide (s.asyncInFlight < 1)
    | .waitAsyncB => decide (s.asyncInFlight > 0) && decide (s.retiredTickets < maxRetiredCap)
    | .finishChunkWaitOnly => decide (s.retiredTickets < maxRetiredCap)
    | .releaseAllTickets => decide (s.asyncInFlight == 0)
  applyStep := rawTicketStep
  sound_auth := by
    intro s e hDec
    cases e
    · have h1 : s.asyncInFlight < 1 := by simpa using hDec
      refine ⟨⟨h1, ?_⟩, ?_⟩
      · intro h; rcases h.1 with hEq | hEq <;> cases hEq
      · intro h; cases h.1
    · simp only [Bool.and_eq_true, decide_eq_true_eq] at hDec
      refine ⟨⟨hDec, ?_⟩, ?_⟩
      · intro h; omega
      · intro h; cases h.1
    · have h1 : s.retiredTickets < maxRetiredCap := by simpa using hDec
      refine ⟨⟨h1, ?_⟩, ?_⟩
      · intro h; omega
      · intro h; cases h.1
    · have h1 : s.asyncInFlight = 0 := by simpa using hDec
      refine ⟨⟨h1, ?_⟩, ?_⟩
      · intro h; rcases h.1 with hEq | hEq <;> cases hEq
      · intro h; omega
  sound_step := fun _ _ _ _ hStep => hStep

/-- **R2 Certified Fix (`RuntimeMonitor`)**: On ANY untrusted stream of async/sync
chunk and release operations, `safeTicketMonitor.enforceTrace` simultaneously
prevents live `tk-B` destruction (`liveTicketDestroyed = false`) AND bounds
retired tickets (`retiredTickets ≤ maxRetiredCap`). -/
theorem r2_safe_ticket_monitor_preserves_quiescence_and_bound (s0 : TicketWaveState)
    (hInit : s0.liveTicketDestroyed = false ∧ s0.retiredTickets ≤ maxRetiredCap)
    (stream : List TicketEffect) :
    let sf := (safeTicketMonitor.enforceTrace s0 stream).finalState
    sf.liveTicketDestroyed = false ∧ sf.retiredTickets ≤ maxRetiredCap :=
  safeTicketMonitor.enforceTrace_preserves_inv s0 stream hInit

/-! ## Part 4: Refutation R3 — Cross-Layer RAW/WAR Aliasing in Concurrent Routed Attention -/

/-- State modeling 1-CB multi-layer routed attention execution
(`routed-attn-bank-exec-all-layers!`). -/
structure RoutedAttnWaveState where
  dispatched : Bool
  aliasRace : Bool
  deriving DecidableEq, Repr

/-- Bank execution request carrying explicit WAW (`outputsDisjoint`) and
cross-layer RAW/WAR (`outputsDisjointFromInputs`) predicates plus requested mode. -/
inductive RoutedAttnEffect where
  | execConcurrent (outputsDisjoint : Bool) (outputsDisjointFromInputs : Bool)
  | execSerial
  deriving DecidableEq, Repr

/-- Buggy `routed-attn-bank-exec-all-layers!` check: only requires
`outputsDisjoint = true`, ignoring cross-layer `o_i == q_j / k_j / v_j / kept_j`! -/
def buggyRoutedAttnStep (s : RoutedAttnWaveState) (e : RoutedAttnEffect) :
    Option RoutedAttnWaveState :=
  match e with
  | .execConcurrent outDisj rawWarDisj =>
      if outDisj then
        some { dispatched := true
               aliasRace := s.aliasRace || (!rawWarDisj) }
      else none
  | .execSerial =>
      some { s with dispatched := true }

def routedAliasThreat : ThreatGoal RoutedAttnWaveState :=
  threat_query "concurrent-cross-layer-raw-war" (s : RoutedAttnWaveState)
    severity: "critical"
    ?- s.aliasRace

def buggyRoutedAttnSpec : BusinessSpec RoutedAttnWaveState RoutedAttnEffect where
  name := "buggy-routed-attn-output-only-disjoint"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyRoutedAttnStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [routedAliasThreat]

def allRoutedStates : List RoutedAttnWaveState :=
  [ { dispatched := false, aliasRace := false }
  , { dispatched := true,  aliasRace := false }
  , { dispatched := false, aliasRace := true  }
  , { dispatched := true,  aliasRace := true  } ]

def buggyRoutedSys : BackwardSystem RoutedAttnWaveState RoutedAttnEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == { dispatched := false, aliasRace := false })
    allRoutedStates
    (forwardEdges
      [ .execConcurrent true true
      , .execConcurrent true false
      , .execConcurrent false true
      , .execSerial ]
      buggyRoutedAttnStep)

/-- **R3 Constructive Refutation (`[RED-NEG]`)**: Checking ONLY output-vs-output
disjointness (`o_i ≠ o_j`) in `routed-attn-bank-exec-all-layers!` is provably
UNSAFE — `refuteBusinessThreats` produces a 1-step counterexample
(`.execConcurrent true false`, e.g. `o_0 == q_1`) triggering `aliasRace = true`. -/
theorem r3_buggy_routed_attn_raw_war_refuted :
    ∃ tr, refuteBusinessThreats buggyRoutedAttnSpec buggyRoutedSys allRoutedStates 3 32 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyRoutedSys.isInit buggyRoutedSys.stepRel s →
        buggyRoutedAttnSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyRoutedAttnSpec buggyRoutedSys allRoutedStates 3 32).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyRoutedAttnSpec buggyRoutedSys allRoutedStates 3 32 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyRoutedAttnSpec buggyRoutedSys allRoutedStates 3 32 tr h⟩

def forbidConcurrentRawWar : SealedGuard RoutedAttnWaveState RoutedAttnEffect :=
  forbid_rule "forbid-concurrent-cross-layer-raw-war"
    (_s : RoutedAttnWaveState) (e : RoutedAttnEffect)
    reason: "MTLDispatchTypeConcurrent requires BOTH WAW (o_i != o_j) AND RAW/WAR (o_i not in {q_j,k_j,v_j,kept_j})"
    :- match e with | .execConcurrent _ false => True | _ => False

def safeRoutedBaseSpec : BusinessSpec RoutedAttnWaveState RoutedAttnEffect where
  name := "safe-routed-attn-full-disjoint"
  protocol :=
    { inv := fun s => s.aliasRace = false
      authorized := fun _ e =>
        match e with
        | .execConcurrent outDisj rawWarDisj => outDisj = true ∧ rawWarDisj = true
        | .execSerial => True
      transition := fun s e s' => buggyRoutedAttnStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        cases e with
        | execConcurrent outDisj rawWarDisj =>
            simp only [buggyRoutedAttnStep, hAuth.1, hAuth.2, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep; simp [hInv]
        | execSerial =>
            simp only [buggyRoutedAttnStep, Option.some.injEq] at hStep
            subst hStep; exact hInv }
  threats := [routedAliasThreat]

def safeRoutedAttnSpec : BusinessSpec RoutedAttnWaveState RoutedAttnEffect :=
  business_refine safeRoutedBaseSpec where
    sealed_guard: forbidConcurrentRawWar

def safeRoutedAttnMonitor : RuntimeMonitor safeRoutedAttnSpec where
  decideAuth := fun _ e =>
    match e with
    | .execConcurrent outDisj rawWarDisj => outDisj && rawWarDisj
    | .execSerial => true
  applyStep := buggyRoutedAttnStep
  sound_auth := by
    intro _ e hDec
    cases e with
    | execConcurrent outDisj rawWarDisj =>
        simp only [Bool.and_eq_true] at hDec
        refine ⟨hDec, ?_⟩
        dsimp only [forbidConcurrentRawWar]
        rw [hDec.2]
        intro h; cases h
    | execSerial =>
        exact ⟨trivial, by intro h; cases h⟩
  sound_step := fun _ _ _ _ hStep => hStep

/-- **R3 Certified Fix (`RuntimeMonitor`)**: On ANY untrusted multi-layer routed
attention dispatch stream, requiring full WAW + RAW/WAR disjointness before
`MTLDispatchTypeConcurrent` (and otherwise falling back to `.execSerial`)
preserves `aliasRace = false` unconditionally. -/
theorem r3_safe_routed_attn_preserves_zero_alias_race (s0 : RoutedAttnWaveState)
    (hInit : s0.aliasRace = false) (stream : List RoutedAttnEffect) :
    (safeRoutedAttnMonitor.enforceTrace s0 stream).finalState.aliasRace = false :=
  safeRoutedAttnMonitor.enforceTrace_preserves_inv s0 stream hInit

end BeyondTransformerEdvm.WavefrontBusinessInterfaceAndMopRefutationLaw
