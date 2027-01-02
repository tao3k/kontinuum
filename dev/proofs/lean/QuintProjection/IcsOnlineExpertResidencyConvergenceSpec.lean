import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Online Multi-Turn Cold/Hot Expert Residency
Convergence (`IcsOnlineExpertResidencyConvergenceSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsOnlineExpertResidencyConvergence

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure OnlineResidencyTraceState where
  baseCap              : Nat
  capPerLayer          : Nat
  liveSlots            : Nat
  baseIntact           : Nat
  prevTopic            : Nat
  activeTopic          : Nat
  shiftArmed           : Bool
  shiftBoostWaves      : Nat
  maxSigHashes         : Nat
  sigHashCount         : Nat
  maxHandoffSwaps      : Nat
  handoffSwapsDone     : Nat
  compEpoch            : Nat
  nextWaveEpoch        : Nat
  sameClusterChurnErr  : Nat
  baseCoreEvictErr     : Nat
  incomingEvictErr     : Nat
  inflightWarErr       : Nat
  handoffOverCapErr    : Nat
  sigOverflowErr       : Nat
  crossTenantMatchErr  : Nat
  zombieContinuityErr  : Nat

inductive OnlineResidencyEffect where
  | sameClusterFollowUp
  | crossClusterShiftReclaimAndDecay
  | prefillDecodeHandoffSwap
  | onlineShiftPromote
  | consolidateClusterSignature
  | advanceGpuEpoch

def onlineResidencyInv (s : OnlineResidencyTraceState) : Prop :=
  s.baseCap ≤ s.capPerLayer ∧
  s.baseIntact = s.baseCap ∧
  s.baseCap ≤ s.liveSlots ∧
  s.liveSlots ≤ s.capPerLayer ∧
  s.sigHashCount ≤ s.maxSigHashes ∧
  s.handoffSwapsDone ≤ s.maxHandoffSwaps ∧
  s.compEpoch < s.nextWaveEpoch ∧
  s.sameClusterChurnErr = 0 ∧
  s.baseCoreEvictErr = 0 ∧
  s.incomingEvictErr = 0 ∧
  s.inflightWarErr = 0 ∧
  s.handoffOverCapErr = 0 ∧
  s.sigOverflowErr = 0 ∧
  s.crossTenantMatchErr = 0 ∧
  s.zombieContinuityErr = 0

def onlineResidencyAuth (_s : OnlineResidencyTraceState) : OnlineResidencyEffect → Prop
  | _ => True

def onlineResidencyTransition (s : OnlineResidencyTraceState) :
    OnlineResidencyEffect → OnlineResidencyTraceState
  | .sameClusterFollowUp =>
      { s with
          prevTopic := s.activeTopic,
          shiftArmed := false,
          handoffSwapsDone := 0 }
  | .crossClusterShiftReclaimAndDecay =>
      let dynLive := s.liveSlots - s.baseCap
      let recN := min 4 dynLive
      { s with
          prevTopic := s.activeTopic,
          activeTopic := s.activeTopic + 1,
          liveSlots := s.liveSlots - recN,
          shiftArmed := true,
          shiftBoostWaves := 16,
          handoffSwapsDone := 0 }
  | .prefillDecodeHandoffSwap =>
      if s.shiftArmed && decide (s.handoffSwapsDone < s.maxHandoffSwaps) then
        let nextLive := if s.liveSlots < s.capPerLayer then s.liveSlots + 1 else s.liveSlots
        { s with
            liveSlots := nextLive,
            handoffSwapsDone := s.handoffSwapsDone + 1 }
      else
        s
  | .onlineShiftPromote =>
      if 0 < s.shiftBoostWaves then
        let nextLive := if s.liveSlots < s.capPerLayer then s.liveSlots + 1 else s.liveSlots
        { s with
            liveSlots := nextLive,
            shiftBoostWaves := s.shiftBoostWaves - 1 }
      else
        s
  | .consolidateClusterSignature =>
      let nextSigs := min s.maxSigHashes (s.sigHashCount + 4)
      { s with sigHashCount := nextSigs }
  | .advanceGpuEpoch =>
      { s with
          compEpoch := s.compEpoch + 1,
          nextWaveEpoch := s.nextWaveEpoch + 1 }

@[instance_reducible]
def onlineResidencyProtocol : Protocol OnlineResidencyTraceState OnlineResidencyEffect where
  inv := onlineResidencyInv
  authorized := onlineResidencyAuth
  transition := fun s e s' => s' = onlineResidencyTransition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    cases e <;> simp only [onlineResidencyTransition, onlineResidencyInv, onlineResidencyAuth] at hauth ⊢
    · exact ⟨h0, h1, h2, h3, h4, Nat.zero_le _, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · refine ⟨h0, h1, ?_, ?_, h4, Nat.zero_le _, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩ <;> omega
    · split
      · rename_i hcond
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
        rcases hcond with ⟨_, hlt⟩
        refine ⟨h0, h1, ?_, ?_, h4, ?_, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
        · dsimp only; split <;> omega
        · dsimp only; split <;> omega
        · dsimp only; omega
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · split
      · refine ⟨h0, h1, ?_, ?_, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩ <;> (dsimp only; split <;> omega)
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · refine ⟨h0, h1, h2, h3, ?_, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
      exact Nat.min_le_left _ _
    · refine ⟨h0, h1, h2, h3, h4, h5, ?_, h7, h8, h9, h10, h11, h12, h13, h14⟩
      omega

theorem online_residency_protocol_trace_sound
    {s0 s1 : OnlineResidencyTraceState} {tr : List OnlineResidencyEffect}
    (hinit : onlineResidencyInv s0)
    (htr : AuthorizedTrace onlineResidencyProtocol.toEffectSystem s0 tr s1) :
    onlineResidencyInv s1 :=
  onlineResidencyProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "onlineExpertResidencyConvergenceRun",
            steps :=
              [ .call "crossClusterShiftReclaimAndDecay" [],
                .call "prefillDecodeHandoffSwap" [],
                .call "onlineShiftPromote" [],
                .call "sameClusterFollowUp" [],
                .call "consolidateClusterSignature" [],
                .call "advanceGpuEpoch" [],
                .expect (.conj
                  [ (v "baseCap").le (v "capPerLayer"),
                    (v "baseIntact").eq (v "baseCap"),
                    (v "baseCap").le (v "liveSlots"),
                    (v "liveSlots").le (v "capPerLayer"),
                    (v "sigHashCount").le (v "maxSigHashes"),
                    (v "handoffSwapsDone").le (v "maxHandoffSwaps"),
                    (v "compEpoch").lt (v "nextWaveEpoch"),
                    (v "sameClusterChurnErr").eq (.int 0),
                    (v "baseCoreEvictErr").eq (.int 0),
                    (v "incomingEvictErr").eq (.int 0),
                    (v "inflightWarErr").eq (.int 0),
                    (v "handoffOverCapErr").eq (.int 0),
                    (v "sigOverflowErr").eq (.int 0),
                    (v "crossTenantMatchErr").eq (.int 0),
                    (v "zombieContinuityErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "onlineResidencySafetyInv",
            expr := .conj
              [ (v "baseCap").le (v "capPerLayer"),
                (v "baseIntact").eq (v "baseCap"),
                (v "baseCap").le (v "liveSlots"),
                (v "liveSlots").le (v "capPerLayer"),
                (v "sigHashCount").le (v "maxSigHashes"),
                (v "handoffSwapsDone").le (v "maxHandoffSwaps"),
                (v "compEpoch").lt (v "nextWaveEpoch") ] },
          { name := "zeroOnlineResidencyFaultsInv",
            expr := .conj
              [ (v "sameClusterChurnErr").eq (.int 0),
                (v "baseCoreEvictErr").eq (.int 0),
                (v "incomingEvictErr").eq (.int 0),
                (v "inflightWarErr").eq (.int 0),
                (v "handoffOverCapErr").eq (.int 0),
                (v "sigOverflowErr").eq (.int 0),
                (v "crossTenantMatchErr").eq (.int 0),
                (v "zombieContinuityErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "sameClusterFollowUp",
            guards := [],
            updates :=
              [ ("prevTopic",        v "activeTopic"),
                ("shiftArmed",       .int 0),
                ("handoffSwapsDone", .int 0) ] },
          { name := "crossClusterShiftReclaimAndDecay",
            guards := [ (v "baseCap").le (v "liveSlots") ],
            updates :=
              [ ("prevTopic",        v "activeTopic"),
                ("activeTopic",      (v "activeTopic").add (.int 1)),
                ("liveSlots",
                  .ite ((v "liveSlots").sub (v "baseCap") |>.ge (.int 4))
                       ((v "liveSlots").sub (.int 4))
                       (v "baseCap")),
                ("shiftArmed",       .int 1),
                ("shiftBoostWaves",  .int 16),
                ("handoffSwapsDone", .int 0) ] },
          { name := "prefillDecodeHandoffSwap",
            guards :=
              [ (v "shiftArmed").eq (.int 1),
                (v "handoffSwapsDone").lt (v "maxHandoffSwaps") ],
            updates :=
              [ ("liveSlots",
                  .ite ((v "liveSlots").lt (v "capPerLayer"))
                       ((v "liveSlots").add (.int 1))
                       (v "liveSlots")),
                ("handoffSwapsDone", (v "handoffSwapsDone").add (.int 1)) ] },
          { name := "onlineShiftPromote",
            guards := [ (QntExpr.int 0).lt (v "shiftBoostWaves") ],
            updates :=
              [ ("liveSlots",
                  .ite ((v "liveSlots").lt (v "capPerLayer"))
                       ((v "liveSlots").add (.int 1))
                       (v "liveSlots")),
                ("shiftBoostWaves", (v "shiftBoostWaves").sub (.int 1)) ] },
          { name := "consolidateClusterSignature",
            guards := [],
            updates :=
              [ ("sigHashCount",
                  .ite (((v "sigHashCount").add (.int 4)).le (v "maxSigHashes"))
                       ((v "sigHashCount").add (.int 4))
                       (v "maxSigHashes")) ] },
          { name := "advanceGpuEpoch",
            guards := [],
            updates :=
              [ ("compEpoch",     (v "compEpoch").add (.int 1)),
                ("nextWaveEpoch", (v "nextWaveEpoch").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "baseCap",              ty := .int, init := .int 10 },
          { name := "capPerLayer",          ty := .int, init := .int 27 },
          { name := "liveSlots",            ty := .int, init := .int 10 },
          { name := "baseIntact",           ty := .int, init := .int 10 },
          { name := "prevTopic",            ty := .int, init := .int 1 },
          { name := "activeTopic",          ty := .int, init := .int 1 },
          { name := "shiftArmed",           ty := .int, init := .int 0 },
          { name := "shiftBoostWaves",      ty := .int, init := .int 0 },
          { name := "maxSigHashes",         ty := .int, init := .int 48 },
          { name := "sigHashCount",         ty := .int, init := .int 8 },
          { name := "maxHandoffSwaps",      ty := .int, init := .int 4 },
          { name := "handoffSwapsDone",     ty := .int, init := .int 0 },
          { name := "compEpoch",            ty := .int, init := .int 1 },
          { name := "nextWaveEpoch",        ty := .int, init := .int 2 },
          { name := "sameClusterChurnErr",  ty := .int, init := .int 0 },
          { name := "baseCoreEvictErr",     ty := .int, init := .int 0 },
          { name := "incomingEvictErr",     ty := .int, init := .int 0 },
          { name := "inflightWarErr",       ty := .int, init := .int 0 },
          { name := "handoffOverCapErr",    ty := .int, init := .int 0 },
          { name := "sigOverflowErr",       ty := .int, init := .int 0 },
          { name := "crossTenantMatchErr",  ty := .int, init := .int 0 },
          { name := "zombieContinuityErr",  ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_online_expert_residency_convergence_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1SameClusterSelfChurn : QntSpec :=
  mkMutant "neg1_same_cluster_self_churn" "attackSameClusterSelfEvict" "sameClusterChurnErr"

def neg2BaseCoreDynamicEvict : QntSpec :=
  mkMutant "neg2_base_core_dynamic_evict" "attackEvictBaseCoreSlot" "baseCoreEvictErr"
    [ ("baseIntact", .int 9) ]

def neg3IncomingClusterEvict : QntSpec :=
  mkMutant "neg3_incoming_cluster_evict" "attackEvictIncomingActiveExpert" "incomingEvictErr"

def neg4InflightGpuSlotOverwrite : QntSpec :=
  mkMutant "neg4_inflight_gpu_slot_overwrite" "attackOverwriteInflightGpuSlot" "inflightWarErr"

def neg5PrefillHandoffOverCap : QntSpec :=
  mkMutant "neg5_prefill_handoff_over_cap" "attackPrefillHandoffOverCap" "handoffOverCapErr"
    [ ("handoffSwapsDone", .int 5) ]

def neg6ClusterSigOverflow : QntSpec :=
  mkMutant "neg6_cluster_sig_overflow" "attackClusterSigOverflow" "sigOverflowErr"
    [ ("sigHashCount", .int 64) ]

def neg7CrossTenantContinuity : QntSpec :=
  mkMutant "neg7_cross_tenant_continuity" "attackCrossTenantContinuity" "crossTenantMatchErr"

def neg8ZombieContinuityRecall : QntSpec :=
  mkMutant "neg8_zombie_continuity_recall" "attackZombieContinuityRecall" "zombieContinuityErr"

private theorem mkMutant_preserves_oracle (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr)) :
    (mkMutant modName actionName errVar extraUpdates).vars = positiveSpec.vars ∧
    (mkMutant modName actionName errVar extraUpdates).invariants = positiveSpec.invariants := by
  unfold mkMutant
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg1_preserves_oracle :
    neg1SameClusterSelfChurn.vars = positiveSpec.vars ∧
    neg1SameClusterSelfChurn.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2BaseCoreDynamicEvict.vars = positiveSpec.vars ∧
    neg2BaseCoreDynamicEvict.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3IncomingClusterEvict.vars = positiveSpec.vars ∧
    neg3IncomingClusterEvict.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4InflightGpuSlotOverwrite.vars = positiveSpec.vars ∧
    neg4InflightGpuSlotOverwrite.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5PrefillHandoffOverCap.vars = positiveSpec.vars ∧
    neg5PrefillHandoffOverCap.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6ClusterSigOverflow.vars = positiveSpec.vars ∧
    neg6ClusterSigOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7CrossTenantContinuity.vars = positiveSpec.vars ∧
    neg7CrossTenantContinuity.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8ZombieContinuityRecall.vars = positiveSpec.vars ∧
    neg8ZombieContinuityRecall.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_online_expert_residency_convergence_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOnlineExpertResidencyConvergenceSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1SameClusterSelfChurn,
      neg2BaseCoreDynamicEvict,
      neg3IncomingClusterEvict,
      neg4InflightGpuSlotOverwrite,
      neg5PrefillHandoffOverCap,
      neg6ClusterSigOverflow,
      neg7CrossTenantContinuity,
      neg8ZombieContinuityRecall ]
  deltaBase := some "ics_online_expert_residency_convergence_base"

end Kontinuum.QuintProjection.IcsOnlineExpertResidencyConvergence
