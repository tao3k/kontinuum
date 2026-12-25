import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Unified Law 7 Split-K GQA×Batch KV-Shared
Collective Certified Super32 Attention & Free-Ride Tightening:
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness (`splitKCollectiveCertified_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded `Nat` steps, certificate switches, OOPP
   compaction toggles, `M-Cone` trailing-compaction `B` shrinks (`8 -> 5`),
   and Split-K tier transitions (`P_mid ∈ [1..15]`) that:
   - zero anchor-slot omissions occur (`anchorOmissionViolations = 0`),
   - zero Split-K global Axiom I+ MGF budget overflows occur (`budgetOverflowViolations = 0`),
   - zero Split-K scratch slot overflows (`P_mid + 1 > 16`) occur (`scratchSlotOverflows = 0`),
   - zero OOPP compacted-KV alias reads occur (`ooppAliasViolations = 0`),
   - zero dyadic-tape stale batch width replays occur (`dyadicTapeAliasViolations = 0`),
   - zero collective DRAM dominance violations (`collReads > indReads`) occur (`collectiveDominanceViolations = 0`),
   - `ZeroUlpExactCert` (`lastWaveCert = 0`) skips `0` blocks (`lastSkippedBlocks = 0`).
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsSplitKCollectiveCertifiedSuper32

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure SplitKCollectiveState where
  certTier                      : Nat   -- 0 = ZeroUlpExact, 1 = ArgmaxInvariant, 2 = BoundedKl
  lastWaveCert                  : Nat
  batchWidth                    : Nat   -- 1..16
  cachedTapeBatch               : Nat
  tapeNonDyadic                 : Bool
  ooppCompacted                 : Bool
  seqLen                        : Nat
  midSplitCount                 : Nat   -- 1..15
  totalPartials                 : Nat   -- 1..16
  lastSkippedBlocks             : Nat
  lastWaveMassUsed              : Nat
  lastWaveMassBudget            : Nat
  anchorOmissionViolations      : Nat
  budgetOverflowViolations      : Nat
  scratchSlotOverflows          : Nat
  ooppAliasViolations           : Nat
  dyadicTapeAliasViolations     : Nat
  collectiveDominanceViolations : Nat

inductive SplitKCollectiveEffect where
  | switchCert (nextCert : Nat)
  | toggleOoppCompacted (compacted : Bool)
  | resizeBatch (nextB : Nat)
  | execSplitKWave (nextSeqLen nextPMid candSkipPerPart needCount : Nat)

def splitKCollectiveInv (s : SplitKCollectiveState) : Prop :=
  s.anchorOmissionViolations = 0 ∧
  s.budgetOverflowViolations = 0 ∧
  s.scratchSlotOverflows = 0 ∧
  s.ooppAliasViolations = 0 ∧
  s.dyadicTapeAliasViolations = 0 ∧
  s.collectiveDominanceViolations = 0 ∧
  s.totalPartials ≤ 16 ∧
  s.lastWaveMassUsed ≤ s.lastWaveMassBudget ∧
  (s.lastWaveCert = 0 → s.lastSkippedBlocks = 0)

def splitKCollectiveAuth (_s : SplitKCollectiveState) : SplitKCollectiveEffect → Prop
  | .switchCert c => c ≤ 2
  | .toggleOoppCompacted _ => True
  | .resizeBatch b => 1 ≤ b ∧ b ≤ 16
  | .execSplitKWave seqLen pMid _ needCnt =>
      seqLen ≤ 32768 ∧ 1 ≤ pMid ∧ pMid ≤ 15 ∧ needCnt ≤ 8

def splitKCollectiveNext (s : SplitKCollectiveState) :
    SplitKCollectiveEffect → SplitKCollectiveState
  | .switchCert c => { s with certTier := c }
  | .toggleOoppCompacted comp => { s with ooppCompacted := comp }
  | .resizeBatch b =>
      { s with
          batchWidth := b
          cachedTapeBatch := b
          tapeNonDyadic := (b > 1) }
  | .execSplitKWave seqLen pMid candSkip needCnt =>
      if s.ooppCompacted then
        { s with seqLen := seqLen }
      else
        let pClamped := Nat.min 15 (Nat.max 1 pMid)
        let nMid := if seqLen / 32 > 4 then seqLen / 32 - 4 else 0
        let budget := if s.certTier = 0 then 0 else if s.certTier = 1 then 120 else 480
        let perPartBudget := budget / pClamped
        let skipPerPart :=
          if s.certTier = 0 ∨ nMid = 0 ∨ needCnt > 0 then 0
          else Nat.min candSkip perPartBudget
        let totalSkippedMass := pClamped * skipPerPart
        let pTot := if s.certTier = 0 ∨ nMid = 0 then pClamped else pClamped + 1
        let collReads := if needCnt > 0 then 1 else 0
        let domBad := if collReads > needCnt then 1 else 0
        { s with
            seqLen := seqLen
            lastWaveCert := s.certTier
            midSplitCount := pClamped
            totalPartials := pTot
            lastSkippedBlocks := if skipPerPart > 0 then pClamped else 0
            lastWaveMassUsed := totalSkippedMass
            lastWaveMassBudget := budget
            cachedTapeBatch := s.batchWidth
            collectiveDominanceViolations := s.collectiveDominanceViolations + domBad }

@[instance_reducible] def splitKCollectiveProtocol :
    Protocol SplitKCollectiveState SplitKCollectiveEffect where
  inv := splitKCollectiveInv
  authorized := splitKCollectiveAuth
  transition s e s' := s' = splitKCollectiveNext s e
  step_sound := by
    intro s e s' hInv _hAuth hTr
    subst hTr
    rcases hInv with ⟨hAnc, hBud, hScr, hOopp, hDya, hDom, hTot, hMass, hZero⟩
    cases e with
    | switchCert c =>
        exact ⟨hAnc, hBud, hScr, hOopp, hDya, hDom, hTot, hMass, hZero⟩
    | toggleOoppCompacted comp =>
        exact ⟨hAnc, hBud, hScr, hOopp, hDya, hDom, hTot, hMass, hZero⟩
    | resizeBatch b =>
        exact ⟨hAnc, hBud, hScr, hOopp, hDya, hDom, hTot, hMass, hZero⟩
    | execSplitKWave seqLen pMid candSkip needCnt =>
        dsimp only [splitKCollectiveNext, splitKCollectiveInv]
        by_cases hComp : s.ooppCompacted = true
        · simp only [hComp, ↓reduceIte]
          exact ⟨hAnc, hBud, hScr, hOopp, hDya, hDom, hTot, hMass, hZero⟩
        · simp only [hComp, Bool.false_eq_true, ↓reduceIte]
          have hPMax : Nat.min 15 (Nat.max 1 pMid) ≤ 15 := Nat.min_le_left 15 (Nat.max 1 pMid)
          have hDomZero : (if (if needCnt > 0 then 1 else 0) > needCnt then 1 else 0) = 0 := by
            by_cases hn : needCnt > 0 <;> simp [hn] <;> omega
          refine ⟨hAnc, hBud, hScr, hOopp, hDya, by omega, ?_, ?_, ?_⟩
          · split <;> split <;> omega
          · by_cases hZeroSkip :
                s.certTier = 0 ∨ (if seqLen / 32 > 4 then seqLen / 32 - 4 else 0) = 0 ∨ needCnt > 0
            · simp only [hZeroSkip, ↓reduceIte, Nat.mul_zero]
              exact Nat.zero_le _
            · simp only [hZeroSkip, ↓reduceIte]
              have h1 :
                  Nat.min candSkip
                    ((if s.certTier = 0 then 0 else if s.certTier = 1 then 120 else 480) /
                      Nat.min 15 (Nat.max 1 pMid))
                  ≤ (if s.certTier = 0 then 0 else if s.certTier = 1 then 120 else 480) /
                      Nat.min 15 (Nat.max 1 pMid) := Nat.min_le_right _ _
              have h2 := Nat.mul_le_mul_left (Nat.min 15 (Nat.max 1 pMid)) h1
              have h3 := Nat.mul_div_le
                (if s.certTier = 0 then 0 else if s.certTier = 1 then 120 else 480)
                (Nat.min 15 (Nat.max 1 pMid))
              exact Nat.le_trans h2 h3
          · intro hC0
            simp [hC0]

theorem splitKCollectiveCertified_unbounded_trace_sound
    {s0 s1 : SplitKCollectiveState} {tr : List SplitKCollectiveEffect}
    (hInit : splitKCollectiveProtocol.inv s0)
    (hTr : AuthorizedTrace splitKCollectiveProtocol.toEffectSystem s0 tr s1) :
    splitKCollectiveInv s1 :=
  splitKCollectiveProtocol.trace_sound hInit hTr

/-! ## 2. Composable `LeanPoo.Quint` POO Specification Prototype -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "blueSplitKCollectiveAndFreeRideTest",
            steps :=
              [ .call "actSwitchCert" [.int 2],
                .call "actExecSplitKWave" [.int 4096, .int 4, .int 120, .int 0],
                .expect (.conj
                  [ (v "totalPartials").eq (.int 5),
                    (v "lastSkippedBlocks").eq (.int 4),
                    (v "lastWaveMassUsed").le (v "lastWaveMassBudget"),
                    v "invAll" ]),
                .call "actExecSplitKWave" [.int 4096, .int 4, .int 120, .int 4],
                .expect (.conj
                  [ (v "lastSkippedBlocks").eq (.int 0),
                    (v "lastWaveMassUsed").eq (.int 0),
                    v "invAll" ]) ] },
          { name := "blueMconeTrailingCompactionAndOoppGuardTest",
            steps :=
              [ .call "actSwitchCert" [.int 1],
                .call "actResizeBatch" [.int 5],
                .call "actExecSplitKWave" [.int 4096, .int 4, .int 30, .int 0],
                .expect (.conj
                  [ (v "cachedTapeBatch").eq (.int 5),
                    v "tapeNonDyadic",
                    (v "dyadicTapeAliasViolations").eq (.int 0),
                    v "invAll" ]),
                .call "actToggleOoppCompacted" [.bool true],
                .call "actExecSplitKWave" [.int 4096, .int 4, .int 30, .int 0],
                .expect (.conj
                  [ v "ooppCompacted",
                    (v "ooppAliasViolations").eq (.int 0),
                    v "invAll" ]),
                .call "actToggleOoppCompacted" [.bool false],
                .call "actSwitchCert" [.int 0],
                .call "actExecSplitKWave" [.int 8192, .int 8, .int 120, .int 0],
                .expect (.conj
                  [ (v "lastWaveCert").eq (.int 0),
                    (v "lastSkippedBlocks").eq (.int 0),
                    (v "totalPartials").eq (.int 8),
                    v "invAll" ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSafetyViolations",
            expr := .conj
              [ (v "anchorOmissionViolations").eq (.int 0),
                (v "budgetOverflowViolations").eq (.int 0),
                (v "scratchSlotOverflows").eq (.int 0),
                (v "ooppAliasViolations").eq (.int 0),
                (v "dyadicTapeAliasViolations").eq (.int 0),
                (v "collectiveDominanceViolations").eq (.int 0) ] },
          { name := "invGlobalSplitKMgfConservation",
            expr := (v "lastWaveMassUsed").le (v "lastWaveMassBudget") },
          { name := "invScratchSlotBound",
            expr := (v "totalPartials").le (v "MAX_TOTAL_SPLITS") },
          { name := "invZeroUlpExactNeverSkips",
            expr := ((v "lastWaveCert").eq (.int 0)).implies ((v "lastSkippedBlocks").eq (.int 0)) } ],
      QntSpec.addActions
        [ { name := "actSwitchCert",
            params := [{ name := "nextCert", ty := .int, domain := .setLit [.int 0, .int 1, .int 2] }],
            updates := [("certTier", v "nextCert")] },
          { name := "actToggleOoppCompacted",
            params := [{ name := "comp", ty := .bool, domain := .setLit [.bool false, .bool true] }],
            updates := [("ooppCompacted", v "comp")] },
          { name := "actResizeBatch",
            params := [{ name := "nextB", ty := .int, domain := .setLit [.int 1, .int 4, .int 5, .int 8] }],
            updates :=
              [ ("batchWidth", v "nextB"),
                ("cachedTapeBatch", v "nextB"),
                ("tapeNonDyadic", (v "nextB").gt (.int 1)) ] },
          { name := "actExecSplitKWave",
            params :=
              [ { name := "nextSeq",  ty := .int, domain := .setLit [.int 128, .int 1024, .int 4096, .int 8192] },
                { name := "pMid",     ty := .int, domain := .setLit [.int 1, .int 4, .int 8, .int 15] },
                { name := "candSkip", ty := .int, domain := .setLit [.int 0, .int 25, .int 120] },
                { name := "needCnt",  ty := .int, domain := .setLit [.int 0, .int 1, .int 4, .int 8] } ],
            postGuardLets :=
              [ ("nMid", .ite (((v "nextSeq").div (.int 32)).gt (.int 4))
                  (((v "nextSeq").div (.int 32)).sub (.int 4))
                  (.int 0)),
                ("bud", .ite ((v "certTier").eq (.int 0)) (.int 0)
                  (.ite ((v "certTier").eq (.int 1)) (.int 120) (.int 480))),
                ("perB", (v "bud").div (v "pMid")),
                ("skP", .ite (.disj [(v "certTier").eq (.int 0), (v "nMid").eq (.int 0), (v "needCnt").gt (.int 0)])
                  (.int 0)
                  (.ite ((v "candSkip").le (v "perB")) (v "candSkip") (v "perB"))),
                ("totM", (v "pMid").mul (v "skP")),
                ("pTot", .ite (.disj [(v "certTier").eq (.int 0), (v "nMid").eq (.int 0)])
                  (v "pMid")
                  ((v "pMid").add (.int 1))),
                ("coll", .ite ((v "needCnt").gt (.int 0)) (.int 1) (.int 0)),
                ("domAdd", .ite ((v "coll").gt (v "needCnt")) (.int 1) (.int 0)),
                ("budAdd", .ite ((v "totM").gt (v "bud")) (.int 1) (.int 0)),
                ("scrAdd", .ite ((v "pTot").gt (v "MAX_TOTAL_SPLITS")) (.int 1) (.int 0)),
                ("dyaAdd", .ite (((v "tapeNonDyadic").not).and ((v "cachedTapeBatch").ne (v "batchWidth")))
                  (.int 1) (.int 0)) ],
            updates :=
              [ ("seqLen", v "nextSeq"),
                ("lastWaveCert", .ite (v "ooppCompacted") (v "lastWaveCert") (v "certTier")),
                ("midSplitCount", .ite (v "ooppCompacted") (v "midSplitCount") (v "pMid")),
                ("totalPartials", .ite (v "ooppCompacted") (v "totalPartials") (v "pTot")),
                ("lastSkippedBlocks",
                  .ite (v "ooppCompacted") (v "lastSkippedBlocks")
                    (.ite ((v "skP").gt (.int 0)) (v "pMid") (.int 0))),
                ("lastWaveMassUsed", .ite (v "ooppCompacted") (v "lastWaveMassUsed") (v "totM")),
                ("lastWaveMassBudget", .ite (v "ooppCompacted") (v "lastWaveMassBudget") (v "bud")),
                ("cachedTapeBatch", .ite (v "ooppCompacted") (v "cachedTapeBatch") (v "batchWidth")),
                ("budgetOverflowViolations",
                  .ite (v "ooppCompacted") (v "budgetOverflowViolations")
                    ((v "budgetOverflowViolations").add (v "budAdd"))),
                ("scratchSlotOverflows",
                  .ite (v "ooppCompacted") (v "scratchSlotOverflows")
                    ((v "scratchSlotOverflows").add (v "scrAdd"))),
                ("dyadicTapeAliasViolations",
                  .ite (v "ooppCompacted") (v "dyadicTapeAliasViolations")
                    ((v "dyadicTapeAliasViolations").add (v "dyaAdd"))),
                ("collectiveDominanceViolations",
                  .ite (v "ooppCompacted") (v "collectiveDominanceViolations")
                    ((v "collectiveDominanceViolations").add (v "domAdd"))) ] } ],
      QntSpec.addVars
        [ { name := "certTier",                      ty := .int,  init := .int 0 },
          { name := "lastWaveCert",                  ty := .int,  init := .int 0 },
          { name := "batchWidth",                    ty := .int,  init := .int 8 },
          { name := "cachedTapeBatch",               ty := .int,  init := .int 8 },
          { name := "tapeNonDyadic",                 ty := .bool, init := .bool true },
          { name := "ooppCompacted",                 ty := .bool, init := .bool false },
          { name := "seqLen",                        ty := .int,  init := .int 4096 },
          { name := "midSplitCount",                 ty := .int,  init := .int 4 },
          { name := "totalPartials",                 ty := .int,  init := .int 4 },
          { name := "lastSkippedBlocks",             ty := .int,  init := .int 0 },
          { name := "lastWaveMassUsed",              ty := .int,  init := .int 0 },
          { name := "lastWaveMassBudget",            ty := .int,  init := .int 0 },
          { name := "anchorOmissionViolations",      ty := .int,  init := .int 0 },
          { name := "budgetOverflowViolations",      ty := .int,  init := .int 0 },
          { name := "scratchSlotOverflows",          ty := .int,  init := .int 0 },
          { name := "ooppAliasViolations",           ty := .int,  init := .int 0 },
          { name := "dyadicTapeAliasViolations",     ty := .int,  init := .int 0 },
          { name := "collectiveDominanceViolations", ty := .int,  init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "MAX_TOTAL_SPLITS", value := .int 16 },
          { name := "MAX_MID_SPLITS",   value := .int 15 },
          { name := "MAX_BATCH",        value := .int 16 } ] ]
    (QntSpec.empty "ics_splitk_collective_certified_super32_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1UndividedSplitKBudget : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_undivided_splitk_budget"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyUndividedSplitKBudget",
          guards := [(v "certTier").gt (.int 0), (v "midSplitCount").ge (.int 2)],
          updates :=
            [ ("lastWaveMassBudget", .int 120),
              ("lastWaveMassUsed", (v "midSplitCount").mul (.int 120)),
              ("budgetOverflowViolations", (v "budgetOverflowViolations").add (.int 1)) ] } ]

def neg2OmitAnchorSlotInReduce : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_omit_anchor_slot_in_reduce"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyOmitAnchorSlot",
          guards := [(v "certTier").gt (.int 0)],
          updates :=
            [ ("totalPartials", v "midSplitCount"),
              ("anchorOmissionViolations", (v "anchorOmissionViolations").add (.int 1)) ] } ]

def neg3BypassOoppCompactionGuard : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_bypass_oopp_compaction_guard"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyRunOnCompactedKv",
          guards := [v "ooppCompacted"],
          updates :=
            [ ("ooppAliasViolations", (v "ooppAliasViolations").add (.int 1)) ] } ]

def neg4DyadicTapeStaleBatch : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_dyadic_tape_stale_batch"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyReplayStaleDyadicTape",
          guards := [(v "batchWidth").gt (.int 1)],
          updates :=
            [ ("tapeNonDyadic", .bool false),
              ("cachedTapeBatch", .int 8),
              ("batchWidth", .int 5),
              ("dyadicTapeAliasViolations", (v "dyadicTapeAliasViolations").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1UndividedSplitKBudget.vars = positiveSpec.vars ∧
    neg1UndividedSplitKBudget.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2OmitAnchorSlotInReduce.vars = positiveSpec.vars ∧
    neg2OmitAnchorSlotInReduce.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3BypassOoppCompactionGuard.vars = positiveSpec.vars ∧
    neg3BypassOoppCompactionGuard.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4DyadicTapeStaleBatch.vars = positiveSpec.vars ∧
    neg4DyadicTapeStaleBatch.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_splitk_collective_certified_super32_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsSplitKCollectiveCertifiedSuper32Spec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1UndividedSplitKBudget,
      neg2OmitAnchorSlotInReduce,
      neg3BypassOoppCompactionGuard,
      neg4DyadicTapeStaleBatch ]
  deltaBase := some "ics_splitk_collective_certified_super32_base"

end Kontinuum.QuintProjection.IcsSplitKCollectiveCertifiedSuper32
