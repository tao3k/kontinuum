import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & POO Policies `ND-13a..13d`:
Cross-Session Signed Topic-Cluster Sediment & Temporal-Decay Evolution,
Certificate-Stratified POO Residency Budgets & Triple-Accelerator Parity,
and Bounded Zero-Eviction Markov Next-Topic `MADV_WILLNEED` Prefetch
(`IcsTopicSedimentDecayAndCertificateBudgetSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsTopicSedimentDecayAndCertificateBudget

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd13TraceState where
  liveEpoch             : Nat
  turnClock             : Nat
  maxTopicEntries       : Nat
  topicEntryCount       : Nat
  capPerLayer           : Nat
  baseCoreCap           : Nat
  baseWiredSlots        : Nat
  dynamicLiveSlots      : Nat
  callerFloorRank       : Nat
  effCertRank           : Nat
  cs32Rank              : Nat
  holoRank              : Nat
  slabRank              : Nat
  sedimentHydrates      : Nat
  sedimentSaves         : Nat
  staleEvictions        : Nat
  markovPrefetches      : Nat
  crossTenantSedErr     : Nat
  badDigestSedErr       : Nat
  expiredRecallErr      : Nat
  registryOverflowErr   : Nat
  floorWeakenErr        : Nat
  triAccelDesyncErr     : Nat
  crossTenantMarkovErr  : Nat
  markovOverflowErr     : Nat

inductive Nd13Effect where
  | hydrateSignedTopicSediment
  | commitTopicTurnAndSave
  | pruneExpiredTopicEntry
  | morphCertTriAccelRelax
  | morphCertTriAccelTighten
  | issueMarkovAdvisory
  | bumpCorpusEpochFlush

def nd13Inv (s : Nd13TraceState) : Prop :=
  s.topicEntryCount ≤ s.maxTopicEntries ∧
  s.baseCoreCap ≤ s.capPerLayer ∧
  s.baseWiredSlots ≤ s.baseCoreCap ∧
  s.baseWiredSlots + s.dynamicLiveSlots ≤ s.capPerLayer ∧
  s.callerFloorRank ≤ s.effCertRank ∧
  s.effCertRank ≤ 2 ∧
  s.cs32Rank = s.effCertRank ∧
  s.holoRank = s.effCertRank ∧
  s.slabRank = s.effCertRank ∧
  s.crossTenantSedErr = 0 ∧
  s.badDigestSedErr = 0 ∧
  s.expiredRecallErr = 0 ∧
  s.registryOverflowErr = 0 ∧
  s.floorWeakenErr = 0 ∧
  s.triAccelDesyncErr = 0 ∧
  s.crossTenantMarkovErr = 0 ∧
  s.markovOverflowErr = 0

def nd13Auth (_s : Nd13TraceState) : Nd13Effect → Prop
  | _ => True

def nd13Transition (s : Nd13TraceState) : Nd13Effect → Nd13TraceState
  | .hydrateSignedTopicSediment =>
      if s.topicEntryCount < s.maxTopicEntries then
        { s with
            topicEntryCount := s.topicEntryCount + 1,
            sedimentHydrates := s.sedimentHydrates + 1 }
      else s
  | .commitTopicTurnAndSave =>
      if s.topicEntryCount < s.maxTopicEntries then
        { s with
            turnClock := s.turnClock + 1,
            topicEntryCount := s.topicEntryCount + 1,
            sedimentSaves := s.sedimentSaves + 1 }
      else
        { s with
            turnClock := s.turnClock + 1,
            staleEvictions := s.staleEvictions + 1,
            sedimentSaves := s.sedimentSaves + 1 }
  | .pruneExpiredTopicEntry =>
      if 0 < s.topicEntryCount then
        { s with
            topicEntryCount := s.topicEntryCount - 1,
            staleEvictions := s.staleEvictions + 1 }
      else s
  | .morphCertTriAccelRelax =>
      if s.callerFloorRank < s.effCertRank then
        let nr := s.effCertRank - 1
        { s with effCertRank := nr, cs32Rank := nr, holoRank := nr, slabRank := nr }
      else s
  | .morphCertTriAccelTighten =>
      { s with effCertRank := 2, cs32Rank := 2, holoRank := 2, slabRank := 2 }
  | .issueMarkovAdvisory =>
      if 0 < s.topicEntryCount then
        { s with markovPrefetches := s.markovPrefetches + 1 }
      else s
  | .bumpCorpusEpochFlush =>
      { s with
          liveEpoch := s.liveEpoch + 1,
          topicEntryCount := 0,
          dynamicLiveSlots := 0 }

@[instance_reducible]
def nd13Protocol : Protocol Nd13TraceState Nd13Effect where
  inv := nd13Inv
  authorized := nd13Auth
  transition := fun s e s' => s' = nd13Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    cases e <;> simp only [nd13Transition, nd13Inv, nd13Auth] at hauth ⊢
    · split
      · refine ⟨?_, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩; dsimp only; omega
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · split
      · refine ⟨?_, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩; dsimp only; omega
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · split
      · refine ⟨?_, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩; dsimp only; omega
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · split
      · refine ⟨h0, h1, h2, h3, ?_, ?_, rfl, rfl, rfl, h9, h10, h11, h12, h13, h14, h15, h16⟩ <;> (dsimp only; omega)
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · refine ⟨h0, h1, h2, h3, ?_, ?_, trivial, trivial, trivial, h9, h10, h11, h12, h13, h14, h15, h16⟩ <;> omega
    · split
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · refine ⟨?_, h1, h2, ?_, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩ <;> omega

theorem nd13_protocol_trace_sound
    {s0 s1 : Nd13TraceState} {tr : List Nd13Effect}
    (hinit : nd13Inv s0)
    (htr : AuthorizedTrace nd13Protocol.toEffectSystem s0 tr s1) :
    nd13Inv s1 :=
  nd13Protocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "nd13TopicSedimentAndCertBudgetRun",
            steps :=
              [ .call "hydrateSignedTopicSediment" [],
                .call "commitTopicTurnAndSave" [],
                .call "morphCertTriAccelRelax" [],
                .call "issueMarkovAdvisory" [],
                .call "commitTopicTurnAndSave" [],
                .call "pruneExpiredTopicEntry" [],
                .call "morphCertTriAccelTighten" [],
                .call "bumpCorpusEpochFlush" [],
                .expect (.conj
                  [ (v "topicEntryCount").le (v "maxTopicEntries"),
                    (v "baseCoreCap").le (v "capPerLayer"),
                    (v "baseWiredSlots").le (v "baseCoreCap"),
                    ((v "baseWiredSlots").add (v "dynamicLiveSlots")).le (v "capPerLayer"),
                    (v "callerFloorRank").le (v "effCertRank"),
                    (v "effCertRank").le (.int 2),
                    (v "cs32Rank").eq (v "effCertRank"),
                    (v "holoRank").eq (v "effCertRank"),
                    (v "slabRank").eq (v "effCertRank"),
                    (v "crossTenantSedErr").eq (.int 0),
                    (v "badDigestSedErr").eq (.int 0),
                    (v "expiredRecallErr").eq (.int 0),
                    (v "registryOverflowErr").eq (.int 0),
                    (v "floorWeakenErr").eq (.int 0),
                    (v "triAccelDesyncErr").eq (.int 0),
                    (v "crossTenantMarkovErr").eq (.int 0),
                    (v "markovOverflowErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd13SedimentAndTriAccelInv",
            expr := .conj
              [ (v "topicEntryCount").le (v "maxTopicEntries"),
                (v "baseCoreCap").le (v "capPerLayer"),
                (v "baseWiredSlots").le (v "baseCoreCap"),
                ((v "baseWiredSlots").add (v "dynamicLiveSlots")).le (v "capPerLayer"),
                (v "callerFloorRank").le (v "effCertRank"),
                (v "effCertRank").le (.int 2),
                (v "cs32Rank").eq (v "effCertRank"),
                (v "holoRank").eq (v "effCertRank"),
                (v "slabRank").eq (v "effCertRank") ] },
          { name := "zeroNd13FaultsInv",
            expr := .conj
              [ (v "crossTenantSedErr").eq (.int 0),
                (v "badDigestSedErr").eq (.int 0),
                (v "expiredRecallErr").eq (.int 0),
                (v "registryOverflowErr").eq (.int 0),
                (v "floorWeakenErr").eq (.int 0),
                (v "triAccelDesyncErr").eq (.int 0),
                (v "crossTenantMarkovErr").eq (.int 0),
                (v "markovOverflowErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "hydrateSignedTopicSediment",
            guards := [ (v "topicEntryCount").lt (v "maxTopicEntries") ],
            updates := [ ("topicEntryCount", (v "topicEntryCount").add (.int 1)),
                         ("sedimentHydrates", (v "sedimentHydrates").add (.int 1)) ] },
          { name := "commitTopicTurnAndSave",
            guards := [ (v "topicEntryCount").lt (v "maxTopicEntries") ],
            updates := [ ("turnClock", (v "turnClock").add (.int 1)),
                         ("topicEntryCount", (v "topicEntryCount").add (.int 1)),
                         ("sedimentSaves", (v "sedimentSaves").add (.int 1)) ] },
          { name := "commitTopicTurnEvictOldest",
            guards := [ (v "topicEntryCount").eq (v "maxTopicEntries") ],
            updates := [ ("turnClock", (v "turnClock").add (.int 1)),
                         ("staleEvictions", (v "staleEvictions").add (.int 1)),
                         ("sedimentSaves", (v "sedimentSaves").add (.int 1)) ] },
          { name := "pruneExpiredTopicEntry",
            guards := [ (QntExpr.int 0).lt (v "topicEntryCount") ],
            updates := [ ("topicEntryCount", (v "topicEntryCount").sub (.int 1)),
                         ("staleEvictions", (v "staleEvictions").add (.int 1)) ] },
          { name := "morphCertTriAccelRelax",
            guards := [ (v "callerFloorRank").lt (v "effCertRank") ],
            updates := [ ("effCertRank", (v "effCertRank").sub (.int 1)),
                         ("cs32Rank",    (v "effCertRank").sub (.int 1)),
                         ("holoRank",    (v "effCertRank").sub (.int 1)),
                         ("slabRank",    (v "effCertRank").sub (.int 1)) ] },
          { name := "morphCertTriAccelTighten",
            guards := [],
            updates := [ ("effCertRank", .int 2),
                         ("cs32Rank",    .int 2),
                         ("holoRank",    .int 2),
                         ("slabRank",    .int 2) ] },
          { name := "issueMarkovAdvisory",
            guards := [ (QntExpr.int 0).lt (v "topicEntryCount") ],
            updates := [ ("markovPrefetches", (v "markovPrefetches").add (.int 1)) ] },
          { name := "bumpCorpusEpochFlush",
            guards := [],
            updates := [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                         ("topicEntryCount", .int 0),
                         ("dynamicLiveSlots", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",            ty := .int, init := .int 1 },
          { name := "turnClock",            ty := .int, init := .int 0 },
          { name := "maxTopicEntries",      ty := .int, init := .int 64 },
          { name := "topicEntryCount",      ty := .int, init := .int 0 },
          { name := "capPerLayer",          ty := .int, init := .int 29 },
          { name := "baseCoreCap",          ty := .int, init := .int 11 },
          { name := "baseWiredSlots",       ty := .int, init := .int 11 },
          { name := "dynamicLiveSlots",     ty := .int, init := .int 0 },
          { name := "callerFloorRank",      ty := .int, init := .int 0 },
          { name := "effCertRank",          ty := .int, init := .int 2 },
          { name := "cs32Rank",             ty := .int, init := .int 2 },
          { name := "holoRank",             ty := .int, init := .int 2 },
          { name := "slabRank",             ty := .int, init := .int 2 },
          { name := "sedimentHydrates",     ty := .int, init := .int 0 },
          { name := "sedimentSaves",        ty := .int, init := .int 0 },
          { name := "staleEvictions",       ty := .int, init := .int 0 },
          { name := "markovPrefetches",     ty := .int, init := .int 0 },
          { name := "crossTenantSedErr",    ty := .int, init := .int 0 },
          { name := "badDigestSedErr",      ty := .int, init := .int 0 },
          { name := "expiredRecallErr",     ty := .int, init := .int 0 },
          { name := "registryOverflowErr",  ty := .int, init := .int 0 },
          { name := "floorWeakenErr",       ty := .int, init := .int 0 },
          { name := "triAccelDesyncErr",    ty := .int, init := .int 0 },
          { name := "crossTenantMarkovErr", ty := .int, init := .int 0 },
          { name := "markovOverflowErr",    ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_topic_sediment_decay_and_certificate_budget_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND13-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1CrossTenantSediment : QntSpec :=
  mkMutant "neg1_nd13_cross_tenant_sediment" "attackCrossTenantTopicSediment" "crossTenantSedErr"

def neg2BadDigestSediment : QntSpec :=
  mkMutant "neg2_nd13_bad_digest_sediment" "attackBadDigestTopicSediment" "badDigestSedErr"

def neg3ExpiredTopicRecall : QntSpec :=
  mkMutant "neg3_nd13_expired_topic_recall" "attackExpiredTopicRecall" "expiredRecallErr"

def neg4RegistryOverflow : QntSpec :=
  mkMutant "neg4_nd13_registry_overflow" "attackTopicRegistryOverflow" "registryOverflowErr"
    [ ("topicEntryCount", (v "maxTopicEntries").add (.int 2)) ]

def neg5CallerFloorWeaken : QntSpec :=
  mkMutant "neg5_nd13_caller_floor_weaken" "attackWeakenCallerCertFloor" "floorWeakenErr"
    [ ("callerFloorRank", .int 2), ("effCertRank", .int 0) ]

def neg6TriAccelDesync : QntSpec :=
  mkMutant "neg6_nd13_tri_accel_desync" "attackTriAccelSlabDesync" "triAccelDesyncErr"
    [ ("effCertRank", .int 0), ("slabRank", .int 2) ]

def neg7CrossTenantMarkov : QntSpec :=
  mkMutant "neg7_nd13_cross_tenant_markov" "attackCrossTenantMarkovPrefetch" "crossTenantMarkovErr"

def neg8MarkovOverflow : QntSpec :=
  mkMutant "neg8_nd13_markov_overflow" "attackMarkovAdvisoryOverflow" "markovOverflowErr"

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
    neg1CrossTenantSediment.vars = positiveSpec.vars ∧
    neg1CrossTenantSediment.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2BadDigestSediment.vars = positiveSpec.vars ∧
    neg2BadDigestSediment.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3ExpiredTopicRecall.vars = positiveSpec.vars ∧
    neg3ExpiredTopicRecall.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4RegistryOverflow.vars = positiveSpec.vars ∧
    neg4RegistryOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5CallerFloorWeaken.vars = positiveSpec.vars ∧
    neg5CallerFloorWeaken.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6TriAccelDesync.vars = positiveSpec.vars ∧
    neg6TriAccelDesync.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7CrossTenantMarkov.vars = positiveSpec.vars ∧
    neg7CrossTenantMarkov.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8MarkovOverflow.vars = positiveSpec.vars ∧
    neg8MarkovOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_topic_sediment_decay_and_certificate_budget_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTopicSedimentDecayAndCertificateBudgetSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1CrossTenantSediment,
      neg2BadDigestSediment,
      neg3ExpiredTopicRecall,
      neg4RegistryOverflow,
      neg5CallerFloorWeaken,
      neg6TriAccelDesync,
      neg7CrossTenantMarkov,
      neg8MarkovOverflow ]
  deltaBase := some "ics_topic_sediment_decay_and_certificate_budget_base"

end Kontinuum.QuintProjection.IcsTopicSedimentDecayAndCertificateBudget
