import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for Execution-Engine
Refcount-Safe Plan Hot-Swap, CAS-Once Async Ticket Lifecycle, Sticky Destroy
Fence, and Atomic DAG/Bytecode Merge
(`dev/proofs/quint/refcount_safe_engine_hotswap_cas_ticket_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `engineHotswap_unbounded_trace_sound` proves across arbitrary `Nat` plans,
   tickets, generations, and finite traces that:
   - zero UAF, double-await, resurrection, or lost-update faults occur,
   - 3-way plan conservation holds (`plansCreated = active + retiredPinned + plansReclaimed`),
   - active-plan ticket refs plus retired-pinned plans never exceed `inflight`,
   - sticky destroy fences `activePlanId = 0` forever and guarantees zero plan
     leaks once `inflight` drains to `0`, and
   - active DAG/bytecode versions never lose concurrent updates.
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `refcount_safe_engine_hotswap_cas_ticket_spec.qnt` directly
   by path with automatic framing over all 16 state variables and injects all 6
   surgical concurrency fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.EngineHotswapCasTicket

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure EngineHotswapState where
  activePlanId : Nat
  activeRefcount : Nat
  activeDagVer : Nat
  activeBcVer : Nat
  nextPlanId : Nat
  destroyed : Bool
  inflight : Nat
  retiredPinned : Nat
  plansCreated : Nat
  plansReclaimed : Nat
  expectedDagVer : Nat
  expectedBcVer : Nat
  uafFaults : Nat
  doubleAwaitFaults : Nat
  resurrectionFaults : Nat
  lostUpdateFaults : Nat

inductive EngineHotswapEffect where
  | atomicHotswap (bumpDag bumpBc : Bool)
  | atomicSubmitAsync
  | casAwaitActive
  | casAwaitRetired (reclaimsLast : Bool)
  | casAwaitDuplicate
  | stickyDestroy

def hotswapInv (s : EngineHotswapState) : Prop :=
  s.uafFaults = 0 ∧
  s.doubleAwaitFaults = 0 ∧
  s.resurrectionFaults = 0 ∧
  s.lostUpdateFaults = 0 ∧
  (s.destroyed = true → s.activePlanId = 0 ∧ s.activeRefcount = 0) ∧
  (s.destroyed = false → s.activePlanId > 0 ∧ s.activeRefcount ≥ 1) ∧
  s.nextPlanId > s.activePlanId ∧
  s.plansCreated = (if s.activePlanId > 0 then 1 else 0) + s.retiredPinned + s.plansReclaimed ∧
  (if s.activePlanId > 0 then s.activeRefcount - 1 else 0) + s.retiredPinned ≤ s.inflight ∧
  (s.destroyed = true ∧ s.inflight = 0 → s.plansReclaimed = s.plansCreated) ∧
  (s.activePlanId > 0 → s.activeDagVer = s.expectedDagVer ∧ s.activeBcVer = s.expectedBcVer)

def hotswapAuth (s : EngineHotswapState) : EngineHotswapEffect → Prop
  | .atomicHotswap _ _ => True
  | .atomicSubmitAsync => True
  | .casAwaitActive => s.activePlanId > 0 ∧ s.activeRefcount ≥ 2 ∧ s.inflight > 0
  | .casAwaitRetired reclaimsLast =>
      s.retiredPinned > 0 ∧ s.inflight > 0 ∧
      (reclaimsLast = false →
        (if s.activePlanId > 0 then s.activeRefcount - 1 else 0) + s.retiredPinned < s.inflight)
  | .casAwaitDuplicate => True
  | .stickyDestroy => True

def hotswapNext (s : EngineHotswapState) : EngineHotswapEffect → EngineHotswapState
  | .atomicHotswap bumpDag bumpBc =>
      if s.destroyed || s.activePlanId == 0 then
        s
      else
        let oldNextRc := s.activeRefcount - 1
        let oldReclaimedNow := oldNextRc == 0
        let newDag := if bumpDag then s.activeDagVer + 1 else s.activeDagVer
        let newBc := if bumpBc then s.activeBcVer + 1 else s.activeBcVer
        let newExpDag := if bumpDag then s.expectedDagVer + 1 else s.expectedDagVer
        let newExpBc := if bumpBc then s.expectedBcVer + 1 else s.expectedBcVer
        { s with
          activePlanId := s.nextPlanId
          activeRefcount := 1
          activeDagVer := newDag
          activeBcVer := newBc
          nextPlanId := s.nextPlanId + 1
          retiredPinned := if oldReclaimedNow then s.retiredPinned else s.retiredPinned + 1
          plansCreated := s.plansCreated + 1
          plansReclaimed := if oldReclaimedNow then s.plansReclaimed + 1 else s.plansReclaimed
          expectedDagVer := newExpDag
          expectedBcVer := newExpBc }
  | .atomicSubmitAsync =>
      if s.destroyed || s.activePlanId == 0 then
        s
      else
        { s with
          activeRefcount := s.activeRefcount + 1
          inflight := s.inflight + 1 }
  | .casAwaitActive =>
      { s with
        activeRefcount := s.activeRefcount - 1
        inflight := s.inflight - 1 }
  | .casAwaitRetired reclaimsLast =>
      if reclaimsLast then
        { s with
          retiredPinned := s.retiredPinned - 1
          plansReclaimed := s.plansReclaimed + 1
          inflight := s.inflight - 1 }
      else
        { s with inflight := s.inflight - 1 }
  | .casAwaitDuplicate => s
  | .stickyDestroy =>
      if s.destroyed || s.activePlanId == 0 then
        s
      else
        let oldNextRc := s.activeRefcount - 1
        let recNow := oldNextRc == 0
        { s with
          activePlanId := 0
          activeRefcount := 0
          destroyed := true
          retiredPinned := if recNow then s.retiredPinned else s.retiredPinned + 1
          plansReclaimed := if recNow then s.plansReclaimed + 1 else s.plansReclaimed }

@[instance_reducible] def engineHotswapProtocol : Protocol EngineHotswapState EngineHotswapEffect where
  inv := hotswapInv
  authorized := hotswapAuth
  transition := fun s e s' => s' = hotswapNext s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hUaf, hDbl, hRes, hLost, hDest, hLive, hNext, hCons, hBound, hDrain, hVer⟩
    cases e with
    | atomicHotswap bumpDag bumpBc =>
        dsimp [hotswapNext]
        cases hD : s.destroyed
        · have ⟨hActPos, hRcGe⟩ := hLive hD
          have hActNe : (s.activePlanId == 0) = false := by
            simp only [beq_eq_false_iff_ne, ne_eq]; omega
          have ⟨hDagEq, hBcEq⟩ := hVer hActPos
          have hNextPos : s.nextPlanId > 0 := by omega
          simp only [hActPos, ↓reduceIte] at hCons hBound
          simp only [Bool.false_or, hActNe, Bool.false_eq_true, ↓reduceIte]
          by_cases hZero : (s.activeRefcount - 1 == 0) = true
          · simp only [hZero, ↓reduceIte, hotswapInv, hNextPos]
            refine ⟨hUaf, hDbl, hRes, hLost, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
            · intro hc; cases hc
            · intro _; exact ⟨trivial, by omega⟩
            · omega
            · omega
            · omega
            · intro ⟨hc, _⟩; cases hc
            · intro _; cases bumpDag <;> cases bumpBc <;> simp [hDagEq, hBcEq]
          · simp only [hZero, Bool.false_eq_true, ↓reduceIte, hotswapInv, hNextPos]
            have hRcGt : s.activeRefcount - 1 ≥ 1 := by
              simp only [beq_iff_eq] at hZero; omega
            refine ⟨hUaf, hDbl, hRes, hLost, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
            · intro hc; cases hc
            · intro _; exact ⟨trivial, by omega⟩
            · omega
            · omega
            · omega
            · intro ⟨hc, _⟩; cases hc
            · intro _; cases bumpDag <;> cases bumpBc <;> simp [hDagEq, hBcEq]
        · simp only [Bool.true_or, ↓reduceIte]
          exact ⟨hUaf, hDbl, hRes, hLost, hDest, hLive, hNext, hCons, hBound, hDrain, hVer⟩
    | atomicSubmitAsync =>
        dsimp [hotswapNext]
        cases hD : s.destroyed
        · have ⟨hActPos, hRcGe⟩ := hLive hD
          have hActNe : (s.activePlanId == 0) = false := by
            simp only [beq_eq_false_iff_ne, ne_eq]; omega
          simp only [hActPos, ↓reduceIte] at hCons hBound
          simp only [Bool.false_or, hActNe, Bool.false_eq_true, ↓reduceIte, hotswapInv, hActPos]
          refine ⟨hUaf, hDbl, hRes, hLost, ?_, ?_, hNext, hCons, ?_, ?_, ?_⟩
          · intro hc; exact False.elim hc
          · intro _; exact ⟨trivial, by omega⟩
          · omega
          · intro ⟨hc, _⟩; exact False.elim hc
          · intro _; exact hVer hActPos
        · simp only [Bool.true_or, ↓reduceIte]
          exact ⟨hUaf, hDbl, hRes, hLost, hDest, hLive, hNext, hCons, hBound, hDrain, hVer⟩
    | casAwaitActive =>
        rcases hAuth with ⟨hActPos, hRc2, hInfPos⟩
        dsimp [hotswapNext, hotswapInv]
        have hDestFalse : s.destroyed = false := by
          cases hD : s.destroyed
          · rfl
          · have ⟨h0, _⟩ := hDest hD; omega
        simp only [hActPos, ↓reduceIte] at hCons hBound ⊢
        refine ⟨hUaf, hDbl, hRes, hLost, ?_, ?_, hNext, hCons, ?_, ?_, ?_⟩
        · intro hc; rw [hDestFalse] at hc; cases hc
        · intro _; exact ⟨trivial, by omega⟩
        · omega
        · intro ⟨hc, _⟩; rw [hDestFalse] at hc; cases hc
        · intro _; exact hVer hActPos
    | casAwaitRetired reclaimsLast =>
        rcases hAuth with ⟨hRetPos, hInfPos, hStrict⟩
        dsimp [hotswapNext, hotswapInv]
        cases reclaimsLast
        · simp only [Bool.false_eq_true, ↓reduceIte]
          have hLt := hStrict rfl
          refine ⟨hUaf, hDbl, hRes, hLost, hDest, hLive, hNext, hCons, ?_, ?_, hVer⟩
          · omega
          · intro ⟨_, hInf0⟩; omega
        · simp only [↓reduceIte]
          refine ⟨hUaf, hDbl, hRes, hLost, hDest, hLive, hNext, ?_, ?_, ?_, hVer⟩
          · omega
          · omega
          · intro ⟨hD, hInf0⟩
            have ⟨hAct0, _⟩ := hDest hD
            have hActNotPos : ¬(s.activePlanId > 0) := by omega
            simp only [hActNotPos, ↓reduceIte] at hCons hBound
            omega
    | casAwaitDuplicate =>
        exact ⟨hUaf, hDbl, hRes, hLost, hDest, hLive, hNext, hCons, hBound, hDrain, hVer⟩
    | stickyDestroy =>
        dsimp [hotswapNext]
        cases hD : s.destroyed
        · have ⟨hActPos, hRcGe⟩ := hLive hD
          have hActNe : (s.activePlanId == 0) = false := by
            simp only [beq_eq_false_iff_ne, ne_eq]; omega
          have hZeroNotPos : ¬((0 : Nat) > 0) := by omega
          simp only [hActPos, ↓reduceIte] at hCons hBound
          simp only [Bool.false_or, hActNe, Bool.false_eq_true, ↓reduceIte]
          by_cases hZero : (s.activeRefcount - 1 == 0) = true
          · simp only [hZero, ↓reduceIte, hotswapInv, hZeroNotPos]
            refine ⟨hUaf, hDbl, hRes, hLost, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
            · intro _; exact ⟨trivial, trivial⟩
            · intro hc; cases hc
            · omega
            · omega
            · omega
            · intro ⟨_, hInf0⟩; omega
            · intro h0; omega
          · simp only [hZero, Bool.false_eq_true, ↓reduceIte, hotswapInv, hZeroNotPos]
            have hRcGt : s.activeRefcount - 1 ≥ 1 := by
              simp only [beq_iff_eq] at hZero; omega
            refine ⟨hUaf, hDbl, hRes, hLost, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
            · intro _; exact ⟨trivial, trivial⟩
            · intro hc; cases hc
            · omega
            · omega
            · omega
            · intro ⟨_, hInf0⟩; omega
            · intro h0; omega
        · simp only [Bool.true_or, ↓reduceIte]
          exact ⟨hUaf, hDbl, hRes, hLost, hDest, hLive, hNext, hCons, hBound, hDrain, hVer⟩

/-- Initial engine state satisfies `hotswapInv`. -/
def initialEngineState : EngineHotswapState where
  activePlanId := 1
  activeRefcount := 1
  activeDagVer := 1
  activeBcVer := 1
  nextPlanId := 2
  destroyed := false
  inflight := 0
  retiredPinned := 0
  plansCreated := 1
  plansReclaimed := 0
  expectedDagVer := 1
  expectedBcVer := 1
  uafFaults := 0
  doubleAwaitFaults := 0
  resurrectionFaults := 0
  lostUpdateFaults := 0

theorem initialEngineState_inv : hotswapInv initialEngineState := by
  simp [hotswapInv, initialEngineState]

/-- Unbounded Lean 4 trace soundness theorem for refcount-safe plan hotswap,
CAS-once async ticket await, sticky destroy fence, and zero-leak drain. -/
theorem engineHotswap_unbounded_trace_sound
    {s0 s1 : EngineHotswapState} {tr : List EngineHotswapEffect}
    (hInit : engineHotswapProtocol.inv s0)
    (hTr : AuthorizedTrace engineHotswapProtocol.toEffectSystem s0 tr s1) :
    engineHotswapProtocol.inv s1 :=
  engineHotswapProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def inheritedVars : List String :=
  [ "plans",
    "activePlanId",
    "nextPlanId",
    "destroyed",
    "tickets",
    "nextTicketId",
    "inflight",
    "plansCreated",
    "plansReclaimed",
    "reclaimedIds",
    "expectedDagVer",
    "expectedBcVer",
    "uafFaults",
    "doubleAwaitFaults",
    "resurrectionFaults",
    "lostUpdateFaults" ]

private def adversarialActions : List QntAction :=
  let activePlan := QntExpr.get (v "plans") (v "activePlanId")
  [ { name := "bugUnpinnedSubmitUaf",
      guards := [QntExpr.gt (QntExpr.size (v "reclaimedIds")) (.int 0)],
      updates := [("uafFaults", QntExpr.add (v "uafFaults") (.int 1))],
      includeInStep := false },
    { name := "bugNonAtomicDoubleAwait",
      params := [{ name := "tid", ty := .int }],
      guards :=
        [ QntExpr.contains (QntExpr.keys (v "tickets")) (v "tid"),
          QntExpr.eq (.field (QntExpr.get (v "tickets") (v "tid")) "status") (.int 2) ],
      updates :=
        [ ("inflight", QntExpr.sub (v "inflight") (.int 1)),
          ("doubleAwaitFaults", QntExpr.add (v "doubleAwaitFaults") (.int 1)) ],
      includeInStep := false },
    { name := "bugPostDestroyResurrection",
      guards := [v "destroyed"],
      updates :=
        [ ("activePlanId", v "nextPlanId"),
          ("nextPlanId", QntExpr.add (v "nextPlanId") (.int 1)),
          ("resurrectionFaults", QntExpr.add (v "resurrectionFaults") (.int 1)) ],
      includeInStep := false },
    { name := "bugUnlockedMergeLostUpdate",
      guards := [QntExpr.ne (v "activePlanId") (.int 0)],
      updates :=
        [ ("expectedBcVer", QntExpr.add (v "expectedBcVer") (.int 1)),
          ("lostUpdateFaults", QntExpr.add (v "lostUpdateFaults") (.int 1)) ],
      includeInStep := false },
    { name := "bugPrematureReclaimWhilePinned",
      guards :=
        [ QntExpr.ne (v "activePlanId") (.int 0),
          QntExpr.gt (.field activePlan "refcount") (.int 1) ],
      updates :=
        [ ("plans", QntExpr.put (v "plans") (v "activePlanId")
            (.recordWith activePlan [("active", .bool false), ("reclaimed", .bool true)])),
          ("plansReclaimed", QntExpr.add (v "plansReclaimed") (.int 1)),
          ("reclaimedIds", QntExpr.union (v "reclaimedIds") (.setLit [v "activePlanId"])),
          ("uafFaults", QntExpr.add (v "uafFaults") (.int 1)) ],
      includeInStep := false },
    { name := "bugUnfusedInflightWindow",
      guards := [QntExpr.not (v "destroyed"), QntExpr.ne (v "activePlanId") (.int 0)],
      updates :=
        [ ("plans", QntExpr.put (v "plans") (v "activePlanId")
            (.recordWith activePlan
              [("refcount", QntExpr.add (.field activePlan "refcount") (.int 1))])) ],
      includeInStep := false } ]

private def adversarialRuns : List QntRun :=
  [ { name := "posMultiWaveHotswapDrainZeroLeakTest",
      steps :=
        [ .call "atomicSubmitAsync" [],
          .call "atomicHotswap" [.bool true, .bool false],
          .call "atomicSubmitAsync" [],
          .call "atomicHotswap" [.bool false, .bool true],
          .call "stickyDestroy" [],
          .call "casAwaitTicket" [.int 1],
          .call "casAwaitTicket" [.int 1],
          .call "casAwaitTicket" [.int 2],
          .expect (.conj
            [ v "invAll",
              v "destroyed",
              QntExpr.eq (v "inflight") (.int 0),
              QntExpr.eq (v "plansReclaimed") (v "plansCreated") ]) ] },
    { name := "negUnpinnedSubmitUafCaughtTest",
      steps :=
        [ .call "atomicHotswap" [.bool true, .bool false],
          .call "bugUnpinnedSubmitUaf" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "negNonAtomicDoubleAwaitCaughtTest",
      steps :=
        [ .call "atomicSubmitAsync" [],
          .call "markTicketReady" [.int 1],
          .call "casAwaitTicket" [.int 1],
          .call "bugNonAtomicDoubleAwait" [.int 1],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "negPostDestroyResurrectionCaughtTest",
      steps :=
        [ .call "stickyDestroy" [],
          .call "bugPostDestroyResurrection" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "negUnlockedMergeLostUpdateCaughtTest",
      steps :=
        [ .call "atomicHotswap" [.bool true, .bool false],
          .call "bugUnlockedMergeLostUpdate" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "negPrematureReclaimWhilePinnedCaughtTest",
      steps :=
        [ .call "atomicSubmitAsync" [],
          .call "bugPrematureReclaimWhilePinned" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "negUnfusedInflightWindowCaughtTest",
      steps :=
        [ .call "bugUnfusedInflightWindow" [],
          .expect (QntExpr.not (v "invAll")) ] } ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions adversarialActions,
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.inheritFromFile
      "refcount_safe_engine_hotswap_cas_ticket_adversarial"
      "./refcount_safe_engine_hotswap_cas_ticket_spec"
      "refcount_safe_engine_hotswap_cas_ticket_spec"
      inheritedVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/refcount_safe_engine_hotswap_cas_ticket_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/EngineHotswapCasTicketSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Refcount-Safe Engine Hotswap."
  positive := adversarialSpec

end Kontinuum.QuintProjection.EngineHotswapCasTicket
