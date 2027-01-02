import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 35:
Lossless ORG-Element Structural Sub-Section Folding, Zero-Silent-Omission
Query-Driven Verbatim Unfold, Fold-Mask-Isolated Causal-Cut LCP Delta Mounting
& Epoch-Fenced Section Token Cache (`IcsOrgSubSectionStructuralFoldSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsOrgSubSectionStructuralFold

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure SfTraceState where
  corpusEpoch        : Nat
  rawSectionBytes    : Nat
  renderedBytes      : Nat
  summaryLossBytes   : Nat
  hasDeclarativeProse : Nat
  activeFoldMask     : Nat
  queryNeedsBlock    : Nat
  mountedLen         : Nat
  lcpReused          : Nat
  gdnLiveSlots       : Nat
  tokCacheEpoch      : Nat
  tokCacheEntries    : Nat
  spineDroppedErr    : Nat
  silentOmissionErr  : Nat
  proseStarvedErr    : Nat
  lcpFoldAliasErr    : Nat
  lcpEpochReuseErr   : Nat
  tokCacheStaleErr   : Nat
  drafterFenceErr    : Nat
  gdnLeakErr         : Nat

inductive SfEffect where
  | mountFoldedProseSection
  | queryTriggeredAutoUnfold
  | mountProseStarvedSection
  | mountLcpSameMaskDelta
  | lookupTokCacheHit
  | reloadCorpusBumpEpoch
  | releaseAllPrefixSlots

def sfInv (s : SfTraceState) : Prop :=
  s.summaryLossBytes = 0 ∧
  s.renderedBytes ≤ s.rawSectionBytes ∧
  (s.queryNeedsBlock = 1 → s.activeFoldMask ≥ 1) ∧
  (s.hasDeclarativeProse = 0 → s.activeFoldMask ≥ 1) ∧
  s.lcpReused ≤ s.mountedLen ∧
  s.gdnLiveSlots = s.mountedLen ∧
  (s.tokCacheEntries > 0 → s.tokCacheEpoch = s.corpusEpoch) ∧
  s.spineDroppedErr = 0 ∧
  s.silentOmissionErr = 0 ∧
  s.proseStarvedErr = 0 ∧
  s.lcpFoldAliasErr = 0 ∧
  s.lcpEpochReuseErr = 0 ∧
  s.tokCacheStaleErr = 0 ∧
  s.drafterFenceErr = 0 ∧
  s.gdnLeakErr = 0

def sfAuth (s : SfTraceState) : SfEffect → Prop
  | .mountFoldedProseSection =>
      s.summaryLossBytes = 0
  | .queryTriggeredAutoUnfold =>
      s.mountedLen ≥ 1 ∧ s.summaryLossBytes = 0
  | .mountProseStarvedSection =>
      s.summaryLossBytes = 0
  | .mountLcpSameMaskDelta =>
      s.mountedLen ≥ 1 ∧ s.mountedLen < 4 ∧ s.summaryLossBytes = 0
  | .lookupTokCacheHit =>
      s.mountedLen ≥ 1 ∧ s.tokCacheEpoch = s.corpusEpoch
  | .reloadCorpusBumpEpoch =>
      s.summaryLossBytes = 0
  | .releaseAllPrefixSlots =>
      s.summaryLossBytes = 0

def sfTransition (s : SfTraceState) : SfEffect → SfTraceState
  | .mountFoldedProseSection =>
      { s with
        rawSectionBytes     := 1715
        renderedBytes       := 175
        summaryLossBytes    := 0
        hasDeclarativeProse := 1
        activeFoldMask      := 0
        queryNeedsBlock     := 0
        mountedLen          := 1
        lcpReused           := 0
        gdnLiveSlots        := 1
        tokCacheEpoch       := s.corpusEpoch
        tokCacheEntries     := s.tokCacheEntries + 1 }
  | .queryTriggeredAutoUnfold =>
      { s with
        rawSectionBytes     := 1715
        renderedBytes       := 1580
        summaryLossBytes    := 0
        hasDeclarativeProse := 1
        activeFoldMask      := 2
        queryNeedsBlock     := 1
        mountedLen          := 1
        lcpReused           := 0
        gdnLiveSlots        := 1
        tokCacheEpoch       := s.corpusEpoch
        tokCacheEntries     := s.tokCacheEntries + 1 }
  | .mountProseStarvedSection =>
      { s with
        rawSectionBytes     := 640
        renderedBytes       := 640
        summaryLossBytes    := 0
        hasDeclarativeProse := 0
        activeFoldMask      := 1
        queryNeedsBlock     := 0
        mountedLen          := 1
        lcpReused           := 0
        gdnLiveSlots        := 1
        tokCacheEpoch       := s.corpusEpoch
        tokCacheEntries     := s.tokCacheEntries + 1 }
  | .mountLcpSameMaskDelta =>
      { s with
        lcpReused           := s.mountedLen
        mountedLen          := s.mountedLen + 1
        gdnLiveSlots        := s.mountedLen + 1
        tokCacheEpoch       := s.corpusEpoch
        tokCacheEntries     := s.tokCacheEntries + 1 }
  | .lookupTokCacheHit =>
      s
  | .reloadCorpusBumpEpoch =>
      { s with
        corpusEpoch         := s.corpusEpoch + 1
        mountedLen          := 0
        lcpReused           := 0
        gdnLiveSlots        := 0
        tokCacheEpoch       := s.corpusEpoch + 1
        tokCacheEntries     := 0
        queryNeedsBlock     := 0
        hasDeclarativeProse := 1
        activeFoldMask      := 0
        rawSectionBytes     := 1715
        renderedBytes       := 0 }
  | .releaseAllPrefixSlots =>
      { s with
        mountedLen          := 0
        lcpReused           := 0
        gdnLiveSlots        := 0 }

def sfInit : SfTraceState :=
  { corpusEpoch         := 1
    rawSectionBytes     := 1715
    renderedBytes       := 0
    summaryLossBytes    := 0
    hasDeclarativeProse := 1
    activeFoldMask      := 0
    queryNeedsBlock     := 0
    mountedLen          := 0
    lcpReused           := 0
    gdnLiveSlots        := 0
    tokCacheEpoch       := 1
    tokCacheEntries     := 0
    spineDroppedErr     := 0
    silentOmissionErr   := 0
    proseStarvedErr     := 0
    lcpFoldAliasErr     := 0
    lcpEpochReuseErr    := 0
    tokCacheStaleErr    := 0
    drafterFenceErr     := 0
    gdnLeakErr          := 0 }

@[instance_reducible]
def sfProtocol : Protocol SfTraceState SfEffect where
  inv := sfInv
  authorized := sfAuth
  transition := fun s e s' => s' = sfTransition s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hLoss, hLe, hQry, hPr, hLcp, hGdn, hCache,
                      hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    cases e <;> dsimp only [sfInv, sfTransition, sfAuth] at hAuth ⊢
    all_goals
      refine ⟨by omega, by omega, by intro _; omega, by intro _; omega,
              by omega, by omega, by intro _; omega,
              hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

theorem sfInit_sound : sfInv sfInit := by
  dsimp only [sfInv, sfInit]
  refine ⟨rfl, by omega, by intro _; omega, by intro _; omega,
          by omega, rfl, by intro _; omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem sfProtocol_trace_soundness
    {s0 s1 : SfTraceState} {tr : List SfEffect}
    (hinit : sfProtocol.inv s0)
    (htr : AuthorizedTrace sfProtocol.toEffectSystem s0 tr s1) :
    sfInv s1 :=
  sfProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathOrgSubSectionStructuralFoldRun",
            steps :=
              [ .call "mountFoldedProseSection" [],
                .call "mountLcpSameMaskDelta" [],
                .call "lookupTokCacheHit" [],
                .call "queryTriggeredAutoUnfold" [],
                .call "mountProseStarvedSection" [],
                .call "reloadCorpusBumpEpoch" [],
                .call "mountFoldedProseSection" [],
                .call "releaseAllPrefixSlots" [],
                .expect (.conj
                  [ (v "summaryLossBytes").eq (.int 0),
                    (v "renderedBytes").le (v "rawSectionBytes"),
                    (v "corpusEpoch").eq (.int 2),
                    (v "mountedLen").eq (.int 0),
                    (v "gdnLiveSlots").eq (.int 0),
                    (v "spineDroppedErr").eq (.int 0),
                    (v "silentOmissionErr").eq (.int 0),
                    (v "proseStarvedErr").eq (.int 0),
                    (v "lcpFoldAliasErr").eq (.int 0),
                    (v "lcpEpochReuseErr").eq (.int 0),
                    (v "tokCacheStaleErr").eq (.int 0),
                    (v "drafterFenceErr").eq (.int 0),
                    (v "gdnLeakErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "sfLosslessFoldAndUnfoldInv",
            expr := .conj
              [ (v "summaryLossBytes").eq (.int 0),
                (v "renderedBytes").le (v "rawSectionBytes"),
                ((v "queryNeedsBlock").eq (.int 1)).implies ((v "activeFoldMask").ge (.int 1)),
                ((v "hasDeclarativeProse").eq (.int 0)).implies ((v "activeFoldMask").ge (.int 1)) ] },
          { name := "sfLcpAndTokCacheConservationInv",
            expr := .conj
              [ (v "lcpReused").le (v "mountedLen"),
                (v "gdnLiveSlots").eq (v "mountedLen"),
                ((v "tokCacheEntries").gt (.int 0)).implies ((v "tokCacheEpoch").eq (v "corpusEpoch")) ] },
          { name := "zeroSfFaultsInv",
            expr := .conj
              [ (v "spineDroppedErr").eq (.int 0),
                (v "silentOmissionErr").eq (.int 0),
                (v "proseStarvedErr").eq (.int 0),
                (v "lcpFoldAliasErr").eq (.int 0),
                (v "lcpEpochReuseErr").eq (.int 0),
                (v "tokCacheStaleErr").eq (.int 0),
                (v "drafterFenceErr").eq (.int 0),
                (v "gdnLeakErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "mountFoldedProseSection",
            guards := [(v "summaryLossBytes").eq (.int 0)],
            updates :=
              [ ("rawSectionBytes", .int 1715),
                ("renderedBytes", .int 175),
                ("summaryLossBytes", .int 0),
                ("hasDeclarativeProse", .int 1),
                ("activeFoldMask", .int 0),
                ("queryNeedsBlock", .int 0),
                ("mountedLen", .int 1),
                ("lcpReused", .int 0),
                ("gdnLiveSlots", .int 1),
                ("tokCacheEpoch", v "corpusEpoch"),
                ("tokCacheEntries", (v "tokCacheEntries").add (.int 1)) ] },
          { name := "queryTriggeredAutoUnfold",
            guards :=
              [ (v "mountedLen").ge (.int 1),
                (v "summaryLossBytes").eq (.int 0) ],
            updates :=
              [ ("rawSectionBytes", .int 1715),
                ("renderedBytes", .int 1580),
                ("summaryLossBytes", .int 0),
                ("hasDeclarativeProse", .int 1),
                ("activeFoldMask", .int 2),
                ("queryNeedsBlock", .int 1),
                ("mountedLen", .int 1),
                ("lcpReused", .int 0),
                ("gdnLiveSlots", .int 1),
                ("tokCacheEpoch", v "corpusEpoch"),
                ("tokCacheEntries", (v "tokCacheEntries").add (.int 1)) ] },
          { name := "mountProseStarvedSection",
            guards := [(v "summaryLossBytes").eq (.int 0)],
            updates :=
              [ ("rawSectionBytes", .int 640),
                ("renderedBytes", .int 640),
                ("summaryLossBytes", .int 0),
                ("hasDeclarativeProse", .int 0),
                ("activeFoldMask", .int 1),
                ("queryNeedsBlock", .int 0),
                ("mountedLen", .int 1),
                ("lcpReused", .int 0),
                ("gdnLiveSlots", .int 1),
                ("tokCacheEpoch", v "corpusEpoch"),
                ("tokCacheEntries", (v "tokCacheEntries").add (.int 1)) ] },
          { name := "mountLcpSameMaskDelta",
            guards :=
              [ (v "mountedLen").ge (.int 1),
                (v "mountedLen").lt (.int 4),
                (v "summaryLossBytes").eq (.int 0) ],
            updates :=
              [ ("lcpReused", v "mountedLen"),
                ("mountedLen", (v "mountedLen").add (.int 1)),
                ("gdnLiveSlots", (v "mountedLen").add (.int 1)),
                ("tokCacheEpoch", v "corpusEpoch"),
                ("tokCacheEntries", (v "tokCacheEntries").add (.int 1)) ] },
          { name := "lookupTokCacheHit",
            guards :=
              [ (v "mountedLen").ge (.int 1),
                (v "tokCacheEpoch").eq (v "corpusEpoch") ],
            updates := [] },
          { name := "reloadCorpusBumpEpoch",
            guards := [(v "summaryLossBytes").eq (.int 0)],
            updates :=
              [ ("corpusEpoch", (v "corpusEpoch").add (.int 1)),
                ("mountedLen", .int 0),
                ("lcpReused", .int 0),
                ("gdnLiveSlots", .int 0),
                ("tokCacheEpoch", (v "corpusEpoch").add (.int 1)),
                ("tokCacheEntries", .int 0),
                ("queryNeedsBlock", .int 0),
                ("hasDeclarativeProse", .int 1),
                ("activeFoldMask", .int 0),
                ("rawSectionBytes", .int 1715),
                ("renderedBytes", .int 0) ] },
          { name := "releaseAllPrefixSlots",
            guards := [(v "summaryLossBytes").eq (.int 0)],
            updates :=
              [ ("mountedLen", .int 0),
                ("lcpReused", .int 0),
                ("gdnLiveSlots", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "corpusEpoch",        ty := .int, init := .int 1 },
          { name := "rawSectionBytes",    ty := .int, init := .int 1715 },
          { name := "renderedBytes",      ty := .int, init := .int 0 },
          { name := "summaryLossBytes",   ty := .int, init := .int 0 },
          { name := "hasDeclarativeProse", ty := .int, init := .int 1 },
          { name := "activeFoldMask",     ty := .int, init := .int 0 },
          { name := "queryNeedsBlock",    ty := .int, init := .int 0 },
          { name := "mountedLen",         ty := .int, init := .int 0 },
          { name := "lcpReused",          ty := .int, init := .int 0 },
          { name := "gdnLiveSlots",       ty := .int, init := .int 0 },
          { name := "tokCacheEpoch",      ty := .int, init := .int 1 },
          { name := "tokCacheEntries",    ty := .int, init := .int 0 },
          { name := "spineDroppedErr",    ty := .int, init := .int 0 },
          { name := "silentOmissionErr",  ty := .int, init := .int 0 },
          { name := "proseStarvedErr",    ty := .int, init := .int 0 },
          { name := "lcpFoldAliasErr",    ty := .int, init := .int 0 },
          { name := "lcpEpochReuseErr",   ty := .int, init := .int 0 },
          { name := "tokCacheStaleErr",   ty := .int, init := .int 0 },
          { name := "drafterFenceErr",    ty := .int, init := .int 0 },
          { name := "gdnLeakErr",         ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_org_sub_section_structural_fold_spec")

private def mkNegMutant (modName actionName : String) (updates : List (String × QntExpr)) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [.bool true],
          updates := updates } ]

def neg1DropSpineSegment : QntSpec :=
  mkNegMutant "neg1_lossy_spine_segment_dropped_during_fold" "bugDropSpineSegment"
    [ ("summaryLossBytes", .int 42), ("spineDroppedErr", .int 1) ]

def neg2SilentQueryOmission : QntSpec :=
  mkNegMutant "neg2_silent_omission_query_matches_folded_child_block" "bugSilentQueryOmission"
    [ ("queryNeedsBlock", .int 1), ("activeFoldMask", .int 0), ("silentOmissionErr", .int 1) ]

def neg3ProseStarvedEmptyFold : QntSpec :=
  mkNegMutant "neg3_prose_starved_section_folds_only_content_block" "bugFoldProseStarvedContent"
    [ ("hasDeclarativeProse", .int 0), ("activeFoldMask", .int 0), ("proseStarvedErr", .int 1) ]

def neg4LcpFoldMaskAlias : QntSpec :=
  mkNegMutant "neg4_lcp_reuses_folded_kv_across_fold_mask_change" "bugLcpAliasFoldMask"
    [ ("lcpFoldAliasErr", .int 1) ]

def neg5LcpStaleEpochReuse : QntSpec :=
  mkNegMutant "neg5_lcp_reuses_section_across_bumped_corpus_epoch" "bugLcpReuseStaleEpoch"
    [ ("lcpEpochReuseErr", .int 1) ]

def neg6TokCacheStaleEpoch : QntSpec :=
  mkNegMutant "neg6_section_tok_cache_hits_across_stale_epoch" "bugTokCacheStaleEpochHit"
    [ ("tokCacheEntries", .int 2), ("tokCacheEpoch", .int 0), ("tokCacheStaleErr", .int 1) ]

def neg7DefeatedUnfoldedDrafter : QntSpec :=
  mkNegMutant "neg7_defeated_or_foreign_unfolded_section_admitted_to_drafter" "bugAdmitDefeatedUnfolded"
    [ ("drafterFenceErr", .int 1) ]

def neg8GdnSlotLeakOnFoldChange : QntSpec :=
  mkNegMutant "neg8_gdn_prefix_slot_leaked_on_fold_mask_break" "bugLeakGdnSlotOnFoldBreak"
    [ ("mountedLen", .int 1), ("gdnLiveSlots", .int 2), ("gdnLeakErr", .int 1) ]

theorem neg1_preserves_oracle :
    neg1DropSpineSegment.vars = positiveSpec.vars ∧
    neg1DropSpineSegment.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2SilentQueryOmission.vars = positiveSpec.vars ∧
    neg2SilentQueryOmission.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3ProseStarvedEmptyFold.vars = positiveSpec.vars ∧
    neg3ProseStarvedEmptyFold.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4LcpFoldMaskAlias.vars = positiveSpec.vars ∧
    neg4LcpFoldMaskAlias.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5LcpStaleEpochReuse.vars = positiveSpec.vars ∧
    neg5LcpStaleEpochReuse.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6TokCacheStaleEpoch.vars = positiveSpec.vars ∧
    neg6TokCacheStaleEpoch.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7DefeatedUnfoldedDrafter.vars = positiveSpec.vars ∧
    neg7DefeatedUnfoldedDrafter.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8GdnSlotLeakOnFoldChange.vars = positiveSpec.vars ∧
    neg8GdnSlotLeakOnFoldChange.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_org_sub_section_structural_fold_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgSubSectionStructuralFoldSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DropSpineSegment,
      neg2SilentQueryOmission,
      neg3ProseStarvedEmptyFold,
      neg4LcpFoldMaskAlias,
      neg5LcpStaleEpochReuse,
      neg6TokCacheStaleEpoch,
      neg7DefeatedUnfoldedDrafter,
      neg8GdnSlotLeakOnFoldChange ]
  deltaBase := some "ics_org_sub_section_structural_fold_base"

end Kontinuum.QuintProjection.IcsOrgSubSectionStructuralFold
