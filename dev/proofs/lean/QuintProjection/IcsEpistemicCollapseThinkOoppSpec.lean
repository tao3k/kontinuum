import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Trace Soundness Proof for Unified Epistemic Collapse,
Think-Phase Certificate Stratification, Non-Slab Query-Prefill OOPP Admission,
and Headroom-Safe Pre-Mount Caps (`neg1..neg6`).
-/

namespace Kontinuum.QuintProjection.IcsEpistemicCollapseThinkOopp

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure ThinkOoppCollapseState where
  callerCertRank     : Nat   -- 0=BoundedKl, 1=Argmax, 2=ZeroUlp
  activeCertRank     : Nat
  inThinkPhase       : Nat   -- 1=thinking, 0=answer
  thinkClosed        : Nat   -- 1=closed (absorbing)
  closeDelimLen      : Nat
  thinkToks          : Nat
  groundedHit        : Nat
  ooppActive         : Nat
  capturingSlab      : Nat
  peakTickets        : Nat
  pressureLevel      : Nat
  premountFilled     : Nat
  strictFpvLeakErr   : Nat
  slabOoppCorruptErr : Nat
  noDelimCloseErr    : Nat
  answerCertDriftErr : Nat
  staleDrafterErr    : Nat
  swapPressureFillErr : Nat
  lowResKvCorruptErr : Nat
  top1DropErr        : Nat
  coldModeBStormErr  : Nat
  modeBWinCooldownErr : Nat
  overRamSwapLeakErr : Nat
  modeAPrefixWasteErr : Nat
  occupiedBaseOverwriteErr : Nat
  overRamCapOversubErr : Nat
  preadviseOverflowErr : Nat

inductive ThinkOoppCollapseEffect where
  | beginQueryPrefillOopp
  | enterThinkStratified
  | observeGroundedAndCollapseThink
  | runAnswerCollapseWave
  | premountUnderPressure

def thinkOoppInv (s : ThinkOoppCollapseState) : Prop :=
  (s.capturingSlab = 1 → s.ooppActive = 0) ∧
  (s.callerCertRank = 2 → s.activeCertRank = 2) ∧
  (s.inThinkPhase = 0 → s.activeCertRank = s.callerCertRank) ∧
  s.peakTickets ≤ 3 ∧
  (s.pressureLevel > 0 → s.premountFilled = 0) ∧
  s.strictFpvLeakErr = 0 ∧
  s.slabOoppCorruptErr = 0 ∧
  s.noDelimCloseErr = 0 ∧
  s.answerCertDriftErr = 0 ∧
  s.staleDrafterErr = 0 ∧
  s.swapPressureFillErr = 0 ∧
  s.lowResKvCorruptErr = 0 ∧
  s.top1DropErr = 0 ∧
  s.coldModeBStormErr = 0 ∧
  s.modeBWinCooldownErr = 0 ∧
  s.overRamSwapLeakErr = 0 ∧
  s.modeAPrefixWasteErr = 0 ∧
  s.occupiedBaseOverwriteErr = 0 ∧
  s.overRamCapOversubErr = 0 ∧
  s.preadviseOverflowErr = 0

def thinkOoppAuth (_s : ThinkOoppCollapseState) : ThinkOoppCollapseEffect → Prop
  | _ => True

def thinkOoppTransition (s : ThinkOoppCollapseState) :
    ThinkOoppCollapseEffect → ThinkOoppCollapseState
  | .beginQueryPrefillOopp =>
      if decide (s.capturingSlab = 0 ∧ s.callerCertRank < 2) then
        { s with
            ooppActive := 1,
            peakTickets := 3,
            activeCertRank := s.callerCertRank,
            inThinkPhase := 0 }
      else
        { s with
            ooppActive := 0,
            peakTickets := 1,
            activeCertRank := s.callerCertRank,
            inThinkPhase := 0 }
  | .enterThinkStratified =>
      if decide (s.callerCertRank = 1) then
        { s with
            inThinkPhase := 1,
            thinkClosed := 0,
            thinkToks := 0,
            groundedHit := 0,
            ooppActive := 0,
            activeCertRank := 0 }
      else
        { s with
            inThinkPhase := 1,
            thinkClosed := 0,
            thinkToks := 0,
            groundedHit := 0,
            ooppActive := 0,
            activeCertRank := s.callerCertRank }
  | .observeGroundedAndCollapseThink =>
      if decide (s.inThinkPhase = 1 ∧ s.thinkClosed = 0 ∧ s.closeDelimLen > 0) then
        { s with
            groundedHit := 1,
            thinkToks := s.thinkToks + 24,
            inThinkPhase := 0,
            thinkClosed := 1,
            activeCertRank := s.callerCertRank }
      else s
  | .runAnswerCollapseWave =>
      if decide (s.inThinkPhase = 0) then
        { s with
            ooppActive := 0,
            activeCertRank := s.callerCertRank,
            peakTickets := 1 }
      else s
  | .premountUnderPressure =>
      { s with
          pressureLevel := 1,
          premountFilled := 0 }

@[instance_reducible]
def thinkOoppProtocol : Protocol ThinkOoppCollapseState ThinkOoppCollapseEffect where
  inv := thinkOoppInv
  authorized := thinkOoppAuth
  transition := fun s e s' => s' = thinkOoppTransition s e
  step_sound := by
    intro s e s' hInv _hAuth hStep
    subst hStep
    unfold thinkOoppInv at hInv ⊢
    rcases hInv with ⟨hSlab, hZu, hAns, hTk, hPrs, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    cases e <;> simp only [thinkOoppTransition]
    · by_cases hC : s.capturingSlab = 0 ∧ s.callerCertRank < 2
      · simp only [decide_eq_true hC, ↓reduceIte]
        refine ⟨by intro h; omega, by intro h; omega, by intro _; trivial, by omega, hPrs,
                hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
      · simp only [decide_eq_false hC, Bool.false_eq_true, ↓reduceIte]
        refine ⟨by intro _; trivial, by intro h; exact h, by intro _; trivial, by omega, hPrs,
                hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · by_cases hC : s.callerCertRank = 1
      · simp only [decide_eq_true hC, ↓reduceIte]
        refine ⟨by intro _; trivial, by intro h; omega, by intro h; omega, hTk, hPrs,
                hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
      · simp only [decide_eq_false hC, Bool.false_eq_true, ↓reduceIte]
        refine ⟨by intro _; trivial, by intro h; exact h, by intro h; omega, hTk, hPrs,
                hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · by_cases hC : s.inThinkPhase = 1 ∧ s.thinkClosed = 0 ∧ s.closeDelimLen > 0
      · simp only [decide_eq_true hC, ↓reduceIte]
        refine ⟨hSlab, by intro h; exact h, by intro _; trivial, hTk, hPrs,
                hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
      · simp only [decide_eq_false hC, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hSlab, hZu, hAns, hTk, hPrs, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · by_cases hC : s.inThinkPhase = 0
      · simp only [decide_eq_true hC, ↓reduceIte]
        refine ⟨by intro _; trivial, by intro h; exact h, by intro _; trivial, by omega, hPrs,
                hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
      · simp only [decide_eq_false hC, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hSlab, hZu, hAns, hTk, hPrs, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · refine ⟨hSlab, hZu, hAns, hTk, by intro _; trivial, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩

theorem thinkOopp_trace_soundness
    {s0 s1 : ThinkOoppCollapseState} {tr : List ThinkOoppCollapseEffect}
    (hinit : thinkOoppInv s0)
    (htr : AuthorizedTrace thinkOoppProtocol.toEffectSystem s0 tr s1) :
    thinkOoppInv s1 :=
  thinkOoppProtocol.trace_sound hinit htr

/-! ## 2. Positive `QntSpec` (Layer-2 Executable Specification) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "epistemicCollapseThinkOoppRun",
            steps :=
              [ .call "beginQueryPrefillOopp" [],
                .call "enterThinkStratified" [],
                .call "observeGroundedAndCollapseThink" [],
                .call "runAnswerCollapseWave" [],
                .call "premountUnderPressure" [],
                .expect (.conj
                  [ ((v "capturingSlab").eq (.int 0)).or ((v "ooppActive").eq (.int 0)),
                    ((v "callerCertRank").lt (.int 2)).or ((v "activeCertRank").eq (.int 2)),
                    ((v "inThinkPhase").eq (.int 1)).or ((v "activeCertRank").eq (v "callerCertRank")),
                    (v "peakTickets").le (.int 3),
                    ((v "pressureLevel").eq (.int 0)).or ((v "premountFilled").eq (.int 0)),
                    (v "strictFpvLeakErr").eq (.int 0),
                    (v "slabOoppCorruptErr").eq (.int 0),
                    (v "noDelimCloseErr").eq (.int 0),
                    (v "answerCertDriftErr").eq (.int 0),
                    (v "staleDrafterErr").eq (.int 0),
                    (v "swapPressureFillErr").eq (.int 0),
                    (v "lowResKvCorruptErr").eq (.int 0),
                    (v "top1DropErr").eq (.int 0),
                    (v "coldModeBStormErr").eq (.int 0),
                    (v "modeBWinCooldownErr").eq (.int 0),
                    (v "overRamSwapLeakErr").eq (.int 0),
                    (v "modeAPrefixWasteErr").eq (.int 0),
                    (v "occupiedBaseOverwriteErr").eq (.int 0),
                    (v "overRamCapOversubErr").eq (.int 0),
                    (v "preadviseOverflowErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "thinkOoppCollapseSafeInv",
            expr := .conj
              [ ((v "capturingSlab").eq (.int 0)).or ((v "ooppActive").eq (.int 0)),
                ((v "callerCertRank").lt (.int 2)).or ((v "activeCertRank").eq (.int 2)),
                ((v "inThinkPhase").eq (.int 1)).or ((v "activeCertRank").eq (v "callerCertRank")),
                (v "peakTickets").le (.int 3),
                ((v "pressureLevel").eq (.int 0)).or ((v "premountFilled").eq (.int 0)) ] },
          { name := "zeroThinkOoppCollapseFaultsInv",
            expr := .conj
              [ (v "strictFpvLeakErr").eq (.int 0),
                (v "slabOoppCorruptErr").eq (.int 0),
                (v "noDelimCloseErr").eq (.int 0),
                (v "answerCertDriftErr").eq (.int 0),
                (v "staleDrafterErr").eq (.int 0),
                (v "swapPressureFillErr").eq (.int 0),
                (v "lowResKvCorruptErr").eq (.int 0),
                (v "top1DropErr").eq (.int 0),
                (v "coldModeBStormErr").eq (.int 0),
                (v "modeBWinCooldownErr").eq (.int 0),
                (v "overRamSwapLeakErr").eq (.int 0),
                (v "modeAPrefixWasteErr").eq (.int 0),
                (v "occupiedBaseOverwriteErr").eq (.int 0),
                (v "overRamCapOversubErr").eq (.int 0),
                (v "preadviseOverflowErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "beginQueryPrefillOopp",
            guards := [ (v "capturingSlab").eq (.int 0), (v "callerCertRank").lt (.int 2) ],
            updates :=
              [ ("ooppActive", .int 1),
                ("peakTickets", .int 3),
                ("activeCertRank", v "callerCertRank"),
                ("inThinkPhase", .int 0) ] },
          { name := "enterThinkStratified",
            guards := [ (v "callerCertRank").eq (.int 1) ],
            updates :=
              [ ("inThinkPhase", .int 1),
                ("thinkClosed", .int 0),
                ("thinkToks", .int 0),
                ("groundedHit", .int 0),
                ("ooppActive", .int 0),
                ("activeCertRank", .int 0) ] },
          { name := "observeGroundedAndCollapseThink",
            guards :=
              [ (v "inThinkPhase").eq (.int 1),
                (v "thinkClosed").eq (.int 0),
                (QntExpr.int 0).lt (v "closeDelimLen") ],
            updates :=
              [ ("groundedHit", .int 1),
                ("thinkToks", (v "thinkToks").add (.int 24)),
                ("inThinkPhase", .int 0),
                ("thinkClosed", .int 1),
                ("activeCertRank", v "callerCertRank") ] },
          { name := "runAnswerCollapseWave",
            guards := [ (v "inThinkPhase").eq (.int 0) ],
            updates :=
              [ ("ooppActive", .int 0),
                ("activeCertRank", v "callerCertRank"),
                ("peakTickets", .int 1) ] },
          { name := "premountUnderPressure",
            guards := [],
            updates :=
              [ ("pressureLevel", .int 1),
                ("premountFilled", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "callerCertRank",     ty := .int, init := .int 1 },
          { name := "activeCertRank",     ty := .int, init := .int 1 },
          { name := "inThinkPhase",       ty := .int, init := .int 0 },
          { name := "thinkClosed",        ty := .int, init := .int 0 },
          { name := "closeDelimLen",      ty := .int, init := .int 2 },
          { name := "thinkToks",          ty := .int, init := .int 0 },
          { name := "groundedHit",        ty := .int, init := .int 0 },
          { name := "ooppActive",         ty := .int, init := .int 0 },
          { name := "capturingSlab",      ty := .int, init := .int 0 },
          { name := "peakTickets",        ty := .int, init := .int 1 },
          { name := "pressureLevel",      ty := .int, init := .int 0 },
          { name := "premountFilled",     ty := .int, init := .int 0 },
          { name := "strictFpvLeakErr",   ty := .int, init := .int 0 },
          { name := "slabOoppCorruptErr", ty := .int, init := .int 0 },
          { name := "noDelimCloseErr",    ty := .int, init := .int 0 },
          { name := "answerCertDriftErr", ty := .int, init := .int 0 },
          { name := "staleDrafterErr",    ty := .int, init := .int 0 },
          { name := "swapPressureFillErr", ty := .int, init := .int 0 },
          { name := "lowResKvCorruptErr", ty := .int, init := .int 0 },
          { name := "top1DropErr",        ty := .int, init := .int 0 },
          { name := "coldModeBStormErr",  ty := .int, init := .int 0 },
          { name := "modeBWinCooldownErr", ty := .int, init := .int 0 },
          { name := "overRamSwapLeakErr", ty := .int, init := .int 0 },
          { name := "modeAPrefixWasteErr", ty := .int, init := .int 0 },
          { name := "occupiedBaseOverwriteErr", ty := .int, init := .int 0 },
          { name := "overRamCapOversubErr", ty := .int, init := .int 0 },
          { name := "preadviseOverflowErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_epistemic_collapse_think_oopp_spec")

/-! ## 3. 6 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ECT-1..6`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

theorem mkMutant_preserves_oracle (m a e : String) (xs : List (String × QntExpr)) :
    (mkMutant m a e xs).vars = positiveSpec.vars ∧
    (mkMutant m a e xs).invariants = positiveSpec.invariants := ⟨rfl, rfl⟩

def neg1StrictFpvIndirectLeak : QntSpec :=
  mkMutant "neg1_strict_fpv_indirect_leak" "attackStrictFpvLeak" "strictFpvLeakErr"
    [ ("callerCertRank", .int 2), ("activeCertRank", .int 0) ]

def neg2SlabCaptureOoppCorrupt : QntSpec :=
  mkMutant "neg2_slab_capture_oopp_corrupt" "attackSlabOoppCorrupt" "slabOoppCorruptErr"
    [ ("capturingSlab", .int 1), ("ooppActive", .int 1) ]

def neg3NoDelimiterForceClose : QntSpec :=
  mkMutant "neg3_no_delimiter_force_close" "attackNoDelimForceClose" "noDelimCloseErr"
    [ ("closeDelimLen", .int 0), ("thinkClosed", .int 1) ]

def neg4AnswerCertFailsSnapback : QntSpec :=
  mkMutant "neg4_answer_cert_fails_snapback" "attackAnswerCertDrift" "answerCertDriftErr"
    [ ("inThinkPhase", .int 0), ("callerCertRank", .int 1), ("activeCertRank", .int 0) ]

def neg5StaleDrafterCutChange : QntSpec :=
  mkMutant "neg5_stale_drafter_cut_change" "attackStaleDrafterReuse" "staleDrafterErr" []

def neg6PressurePremountOversub : QntSpec :=
  mkMutant "neg6_pressure_premount_oversub" "attackPressurePremount" "swapPressureFillErr"
    [ ("pressureLevel", .int 1), ("premountFilled", .int 392) ]

def neg7LowResPrefillUnionKvCorrupt : QntSpec :=
  mkMutant "neg7_low_res_prefill_union_kv_corrupt" "attackLowResPrefillUnion" "lowResKvCorruptErr" []

def neg8LowResTop1Drop : QntSpec :=
  mkMutant "neg8_low_res_top1_drop" "attackLowResTop1Drop" "top1DropErr" []

def neg9ColdE2addrModeBStorm : QntSpec :=
  mkMutant "neg9_cold_e2addr_mode_b_storm" "attackColdModeBStorm" "coldModeBStormErr" []

def neg10ModeBWinForcedCooldown : QntSpec :=
  mkMutant "neg10_mode_b_win_forced_cooldown" "attackModeBWinCooldown" "modeBWinCooldownErr" []

def neg11OverRamPageCacheSwapLeak : QntSpec :=
  mkMutant "neg11_over_ram_page_cache_swap_leak" "attackOverRamSwapLeak" "overRamSwapLeakErr" []

def neg12ModeAMissPrefixWaste : QntSpec :=
  mkMutant "neg12_mode_a_miss_prefix_waste" "attackModeAPrefixWaste" "modeAPrefixWasteErr" []

def neg13OccupiedBaseSlotOverwrite : QntSpec :=
  mkMutant "neg13_occupied_base_slot_overwrite" "attackOccupiedBaseOverwrite" "occupiedBaseOverwriteErr" []

def neg14OverRamCapOversub : QntSpec :=
  mkMutant "neg14_over_ram_cap_oversub" "attackOverRamCapOversub" "overRamCapOversubErr" []

def neg15PreadviseOverflow : QntSpec :=
  mkMutant "neg15_preadvise_overflow" "attackPreadviseOverflow" "preadviseOverflowErr" []

theorem neg1_preserves_oracle :
    neg1StrictFpvIndirectLeak.vars = positiveSpec.vars ∧
    neg1StrictFpvIndirectLeak.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2SlabCaptureOoppCorrupt.vars = positiveSpec.vars ∧
    neg2SlabCaptureOoppCorrupt.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3NoDelimiterForceClose.vars = positiveSpec.vars ∧
    neg3NoDelimiterForceClose.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4AnswerCertFailsSnapback.vars = positiveSpec.vars ∧
    neg4AnswerCertFailsSnapback.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5StaleDrafterCutChange.vars = positiveSpec.vars ∧
    neg5StaleDrafterCutChange.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6PressurePremountOversub.vars = positiveSpec.vars ∧
    neg6PressurePremountOversub.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7LowResPrefillUnionKvCorrupt.vars = positiveSpec.vars ∧
    neg7LowResPrefillUnionKvCorrupt.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8LowResTop1Drop.vars = positiveSpec.vars ∧
    neg8LowResTop1Drop.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg9_preserves_oracle :
    neg9ColdE2addrModeBStorm.vars = positiveSpec.vars ∧
    neg9ColdE2addrModeBStorm.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg10_preserves_oracle :
    neg10ModeBWinForcedCooldown.vars = positiveSpec.vars ∧
    neg10ModeBWinForcedCooldown.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg11_preserves_oracle :
    neg11OverRamPageCacheSwapLeak.vars = positiveSpec.vars ∧
    neg11OverRamPageCacheSwapLeak.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg12_preserves_oracle :
    neg12ModeAMissPrefixWaste.vars = positiveSpec.vars ∧
    neg12ModeAMissPrefixWaste.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg13_preserves_oracle :
    neg13OccupiedBaseSlotOverwrite.vars = positiveSpec.vars ∧
    neg13OccupiedBaseSlotOverwrite.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg14_preserves_oracle :
    neg14OverRamCapOversub.vars = positiveSpec.vars ∧
    neg14OverRamCapOversub.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg15_preserves_oracle :
    neg15PreadviseOverflow.vars = positiveSpec.vars ∧
    neg15PreadviseOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_epistemic_collapse_think_oopp_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEpistemicCollapseThinkOoppSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1StrictFpvIndirectLeak,
      neg2SlabCaptureOoppCorrupt,
      neg3NoDelimiterForceClose,
      neg4AnswerCertFailsSnapback,
      neg5StaleDrafterCutChange,
      neg6PressurePremountOversub,
      neg7LowResPrefillUnionKvCorrupt,
      neg8LowResTop1Drop,
      neg9ColdE2addrModeBStorm,
      neg10ModeBWinForcedCooldown,
      neg11OverRamPageCacheSwapLeak,
      neg12ModeAMissPrefixWaste,
      neg13OccupiedBaseSlotOverwrite,
      neg14OverRamCapOversub,
      neg15PreadviseOverflow ]
  deltaBase := some "ics_epistemic_collapse_think_oopp_base"

end Kontinuum.QuintProjection.IcsEpistemicCollapseThinkOopp
