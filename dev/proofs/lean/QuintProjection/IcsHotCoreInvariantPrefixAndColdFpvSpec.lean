import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Hot-Core-Invariant Causal Prefix Co-Routing,
Spine-Adjacent Suffix Shielding, Prefix-Only Layer-Union Compaction & Defeat-Fenced
Cold-Tail Drafter Pre-Seeding (`ND-5a..5e`)
(`IcsHotCoreInvariantPrefixAndColdFpvSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsHotCoreInvariantPrefixAndColdFpv

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd5TraceState where
  liveEpoch            : Nat
  hotCoreGen           : Nat
  prefixDigestPass1    : Nat
  prefixDigestPass2    : Nat
  prefixUniqueExperts  : Nat
  prefixUnionCap       : Nat
  nd5Waves             : Nat
  nd4DriftedWaves      : Nat
  zeroUlpPruneErr      : Nat
  spineAdjDropErr      : Nat
  verifyDriftErr       : Nat
  poolCouplingErr      : Nat
  hardFloorUnderErr    : Nat
  staleSeedErr         : Nat
  tailCorruptErr       : Nat
  thinkingPleSeedErr   : Nat

inductive Nd5Effect where
  | coldFpvCausalPrefixWave
  | hotCoreChurnBetweenPasses
  | warmFpvExactClosureWave
  | causalPrefixUnionCompact
  | coldTailGroundedSeed
  | zeroUlpExactWave
  | bumpEpochReset
  | resetTurnWaves

def nd5Inv (s : Nd5TraceState) : Prop :=
  s.prefixDigestPass1 = s.prefixDigestPass2 ∧
  s.prefixUniqueExperts ≤ s.prefixUnionCap ∧
  s.nd5Waves ≤ s.nd4DriftedWaves ∧
  s.zeroUlpPruneErr = 0 ∧
  s.spineAdjDropErr = 0 ∧
  s.verifyDriftErr = 0 ∧
  s.poolCouplingErr = 0 ∧
  s.hardFloorUnderErr = 0 ∧
  s.staleSeedErr = 0 ∧
  s.tailCorruptErr = 0 ∧
  s.thinkingPleSeedErr = 0

def nd5Auth (_s : Nd5TraceState) : Nd5Effect → Prop
  | _ => True

def nd5Transition (s : Nd5TraceState) : Nd5Effect → Nd5TraceState
  | .coldFpvCausalPrefixWave =>
      { s with
        nd5Waves := s.nd5Waves + 2,
        nd4DriftedWaves := s.nd4DriftedWaves + 13 }
  | .hotCoreChurnBetweenPasses =>
      { s with hotCoreGen := s.hotCoreGen + 1 }
  | .warmFpvExactClosureWave =>
      { s with
        nd5Waves := s.nd5Waves + 1,
        nd4DriftedWaves := s.nd4DriftedWaves + 6,
        prefixDigestPass2 := s.prefixDigestPass1 }
  | .causalPrefixUnionCompact =>
      { s with prefixUniqueExperts := Nat.min s.prefixUniqueExperts s.prefixUnionCap }
  | .coldTailGroundedSeed =>
      { s with
        nd5Waves := s.nd5Waves + 1,
        nd4DriftedWaves := s.nd4DriftedWaves + 4 }
  | .zeroUlpExactWave =>
      { s with
        nd5Waves := s.nd5Waves + 1,
        nd4DriftedWaves := s.nd4DriftedWaves + 1 }
  | .bumpEpochReset =>
      { s with
        liveEpoch := s.liveEpoch + 1,
        prefixDigestPass1 := s.liveEpoch + 1,
        prefixDigestPass2 := s.liveEpoch + 1 }
  | .resetTurnWaves =>
      { s with
        nd5Waves := 0,
        nd4DriftedWaves := 0 }

@[instance_reducible]
def nd5Protocol : Protocol Nd5TraceState Nd5Effect where
  inv := nd5Inv
  authorized := nd5Auth
  transition := fun s e s' => s' = nd5Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    cases e <;> simp only [nd5Transition, nd5Inv, nd5Auth, Nat.min_def] at hauth ⊢
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨trivial, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · refine ⟨h1, ?_, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
      split <;> omega
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨trivial, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11⟩

theorem nd5_protocol_trace_sound
    {s0 s1 : Nd5TraceState} {tr : List Nd5Effect}
    (hinit : nd5Inv s0)
    (htr : AuthorizedTrace nd5Protocol.toEffectSystem s0 tr s1) :
    nd5Inv s1 :=
  nd5Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathHotCoreInvariantPrefixAndColdFpvRun",
            steps :=
              [ .call "coldFpvCausalPrefixWave" [],
                .call "coldTailGroundedSeed" [],
                .call "causalPrefixUnionCompact" [],
                .call "hotCoreChurnBetweenPasses" [],
                .call "warmFpvExactClosureWave" [],
                .call "zeroUlpExactWave" [],
                .call "bumpEpochReset" [],
                .call "resetTurnWaves" [],
                .expect (.conj
                  [ (v "prefixDigestPass1").eq (v "prefixDigestPass2"),
                    (v "prefixUniqueExperts").le (v "prefixUnionCap"),
                    (v "nd5Waves").le (v "nd4DriftedWaves"),
                    (v "zeroUlpPruneErr").eq (.int 0),
                    (v "spineAdjDropErr").eq (.int 0),
                    (v "verifyDriftErr").eq (.int 0),
                    (v "poolCouplingErr").eq (.int 0),
                    (v "hardFloorUnderErr").eq (.int 0),
                    (v "staleSeedErr").eq (.int 0),
                    (v "tailCorruptErr").eq (.int 0),
                    (v "thinkingPleSeedErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd5CausalPrefixDeterminismAndWaveClosureInv",
            expr := .conj
              [ (v "prefixDigestPass1").eq (v "prefixDigestPass2"),
                (v "prefixUniqueExperts").le (v "prefixUnionCap"),
                (v "nd5Waves").le (v "nd4DriftedWaves") ] },
          { name := "zeroNd5FaultsInv",
            expr := .conj
              [ (v "zeroUlpPruneErr").eq (.int 0),
                (v "spineAdjDropErr").eq (.int 0),
                (v "verifyDriftErr").eq (.int 0),
                (v "poolCouplingErr").eq (.int 0),
                (v "hardFloorUnderErr").eq (.int 0),
                (v "staleSeedErr").eq (.int 0),
                (v "tailCorruptErr").eq (.int 0),
                (v "thinkingPleSeedErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "coldFpvCausalPrefixWave",
            guards := [],
            updates :=
              [ ("nd5Waves", (v "nd5Waves").add (.int 2)),
                ("nd4DriftedWaves", (v "nd4DriftedWaves").add (.int 13)) ] },
          { name := "hotCoreChurnBetweenPasses",
            guards := [],
            updates := [ ("hotCoreGen", (v "hotCoreGen").add (.int 1)) ] },
          { name := "warmFpvExactClosureWave",
            guards := [],
            updates :=
              [ ("nd5Waves", (v "nd5Waves").add (.int 1)),
                ("nd4DriftedWaves", (v "nd4DriftedWaves").add (.int 6)),
                ("prefixDigestPass2", v "prefixDigestPass1") ] },
          { name := "causalPrefixUnionCompact",
            guards := [],
            updates := [ ("prefixUniqueExperts", v "prefixUnionCap") ] },
          { name := "coldTailGroundedSeed",
            guards := [],
            updates :=
              [ ("nd5Waves", (v "nd5Waves").add (.int 1)),
                ("nd4DriftedWaves", (v "nd4DriftedWaves").add (.int 4)) ] },
          { name := "zeroUlpExactWave",
            guards := [],
            updates :=
              [ ("nd5Waves", (v "nd5Waves").add (.int 1)),
                ("nd4DriftedWaves", (v "nd4DriftedWaves").add (.int 1)) ] },
          { name := "bumpEpochReset",
            guards := [],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("prefixDigestPass1", (v "liveEpoch").add (.int 1)),
                ("prefixDigestPass2", (v "liveEpoch").add (.int 1)) ] },
          { name := "resetTurnWaves",
            guards := [],
            updates :=
              [ ("nd5Waves", .int 0),
                ("nd4DriftedWaves", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",           ty := .int, init := .int 1 },
          { name := "hotCoreGen",          ty := .int, init := .int 1 },
          { name := "prefixDigestPass1",   ty := .int, init := .int 1 },
          { name := "prefixDigestPass2",   ty := .int, init := .int 1 },
          { name := "prefixUniqueExperts", ty := .int, init := .int 36 },
          { name := "prefixUnionCap",      ty := .int, init := .int 36 },
          { name := "nd5Waves",            ty := .int, init := .int 0 },
          { name := "nd4DriftedWaves",     ty := .int, init := .int 0 },
          { name := "zeroUlpPruneErr",     ty := .int, init := .int 0 },
          { name := "spineAdjDropErr",     ty := .int, init := .int 0 },
          { name := "verifyDriftErr",      ty := .int, init := .int 0 },
          { name := "poolCouplingErr",     ty := .int, init := .int 0 },
          { name := "hardFloorUnderErr",   ty := .int, init := .int 0 },
          { name := "staleSeedErr",        ty := .int, init := .int 0 },
          { name := "tailCorruptErr",      ty := .int, init := .int 0 },
          { name := "thinkingPleSeedErr",  ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_hotcore_invariant_prefix_and_cold_fpv_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND5-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1ZeroUlpPrefixPrune : QntSpec :=
  mkMutant "neg1_nd5_zero_ulp_prefix_prune" "attackZeroUlpPrefixPrune" "zeroUlpPruneErr"

def neg2SpineAdjWindowDrop : QntSpec :=
  mkMutant "neg2_nd5_spine_adj_window_drop" "attackSpineAdjWindowDrop" "spineAdjDropErr"

def neg3VerifyRowDriftPrune : QntSpec :=
  mkMutant "neg3_nd5_verify_row_drift_prune" "attackVerifyRowDriftPrune" "verifyDriftErr"

def neg4PoolChurnPrefixCoupling : QntSpec :=
  mkMutant "neg4_nd5_pool_churn_prefix_coupling" "attackPoolChurnPrefixCoupling" "poolCouplingErr"
    [ ("prefixDigestPass2", .int 99) ]

def neg5PrefixUnionHardFloorUnderflow : QntSpec :=
  mkMutant "neg5_nd5_prefix_union_hard_floor_underflow" "attackPrefixUnionHardFloorUnderflow" "hardFloorUnderErr"
    [ ("prefixUniqueExperts", .int 60) ]

def neg6StaleCutColdDrafterSeed : QntSpec :=
  mkMutant "neg6_nd5_stale_cut_cold_drafter_seed" "attackStaleCutColdDrafterSeed" "staleSeedErr"

def neg7CrossTenantOrTailCorruptSeed : QntSpec :=
  mkMutant "neg7_nd5_cross_tenant_or_tail_corrupt_seed" "attackCrossTenantOrTailCorruptSeed" "tailCorruptErr"

def neg8ThinkingOrPleColdDrafterSeed : QntSpec :=
  mkMutant "neg8_nd5_thinking_or_ple_cold_drafter_seed" "attackThinkingOrPleColdDrafterSeed" "thinkingPleSeedErr"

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
    neg1ZeroUlpPrefixPrune.vars = positiveSpec.vars ∧
    neg1ZeroUlpPrefixPrune.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2SpineAdjWindowDrop.vars = positiveSpec.vars ∧
    neg2SpineAdjWindowDrop.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3VerifyRowDriftPrune.vars = positiveSpec.vars ∧
    neg3VerifyRowDriftPrune.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4PoolChurnPrefixCoupling.vars = positiveSpec.vars ∧
    neg4PoolChurnPrefixCoupling.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5PrefixUnionHardFloorUnderflow.vars = positiveSpec.vars ∧
    neg5PrefixUnionHardFloorUnderflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6StaleCutColdDrafterSeed.vars = positiveSpec.vars ∧
    neg6StaleCutColdDrafterSeed.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7CrossTenantOrTailCorruptSeed.vars = positiveSpec.vars ∧
    neg7CrossTenantOrTailCorruptSeed.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8ThinkingOrPleColdDrafterSeed.vars = positiveSpec.vars ∧
    neg8ThinkingOrPleColdDrafterSeed.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_hotcore_invariant_prefix_and_cold_fpv_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHotCoreInvariantPrefixAndColdFpvSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1ZeroUlpPrefixPrune,
      neg2SpineAdjWindowDrop,
      neg3VerifyRowDriftPrune,
      neg4PoolChurnPrefixCoupling,
      neg5PrefixUnionHardFloorUnderflow,
      neg6StaleCutColdDrafterSeed,
      neg7CrossTenantOrTailCorruptSeed,
      neg8ThinkingOrPleColdDrafterSeed ]
  deltaBase := some "ics_hotcore_invariant_prefix_and_cold_fpv_base"

end Kontinuum.QuintProjection.IcsHotCoreInvariantPrefixAndColdFpv
