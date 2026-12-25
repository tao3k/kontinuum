import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for 1000M-Scale `EMMU-KV` + `Org/GQL` Multi-Turn
Follow-Up Memory, Model-Blind Framing, Local Cone-Bounded `DRed`, and Selective
Branch-Cache Preservation (`EF-1..6`, `neg1..neg8`).
-/

namespace Kontinuum.QuintProjection.IcsEmmuKv1000mFollowUp

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure EmmuKv1000mFollowUpState where
  bosLen              : Nat
  strippedLeading     : Nat
  promptFramed        : Nat
  storedTenantTag     : Nat
  activeTenantTag     : Nat
  storedEpoch         : Nat
  liveEpoch           : Nat
  virtualCorpusToks   : Nat
  cutLen              : Nat
  livePos             : Nat
  maxPhysSeq          : Nat
  localConeClosed     : Nat
  allocBundles        : Nat
  liveBundles         : Nat
  freedBundles        : Nat
  followUpTurn        : Nat
  bosStripErr         : Nat
  unframedErr         : Nat
  staleEpochErr       : Nat
  crossTenantErr      : Nat
  virtOverflowErr     : Nat
  unclosedConeErr     : Nat
  kvOverflowErr       : Nat
  zombieBranchErr     : Nat

inductive EmmuKv1000mFollowUpEffect where
  | frameQueryBosExact
  | mount1000mCausalCut
  | liveAppendFollowUp
  | ceilingRollbackToCut
  | monotoneCommitPreserveCache
  | selectiveDredEvictOne

def emmuKv1000mFollowUpInv (s : EmmuKv1000mFollowUpState) : Prop :=
  s.promptFramed = 1 ∧
  s.strippedLeading ≤ s.bosLen ∧
  s.storedTenantTag = s.activeTenantTag ∧
  s.storedEpoch = s.liveEpoch ∧
  s.cutLen ≤ s.livePos ∧
  s.livePos ≤ s.maxPhysSeq ∧
  s.localConeClosed = 1 ∧
  s.liveBundles + s.freedBundles = s.allocBundles ∧
  s.bosStripErr = 0 ∧
  s.unframedErr = 0 ∧
  s.staleEpochErr = 0 ∧
  s.crossTenantErr = 0 ∧
  s.virtOverflowErr = 0 ∧
  s.unclosedConeErr = 0 ∧
  s.kvOverflowErr = 0 ∧
  s.zombieBranchErr = 0

def emmuKv1000mFollowUpAuth (_s : EmmuKv1000mFollowUpState) :
    EmmuKv1000mFollowUpEffect → Prop
  | _ => True

def emmuKv1000mFollowUpTransition (s : EmmuKv1000mFollowUpState) :
    EmmuKv1000mFollowUpEffect → EmmuKv1000mFollowUpState
  | .frameQueryBosExact =>
      { s with promptFramed := 1, strippedLeading := s.bosLen }
  | .mount1000mCausalCut =>
      if decide (256 ≤ s.maxPhysSeq) then
        { s with
            cutLen := 256,
            livePos := 256,
            storedEpoch := s.liveEpoch,
            storedTenantTag := s.activeTenantTag,
            allocBundles := s.allocBundles + 1,
            liveBundles := s.liveBundles + 1,
            followUpTurn := 1 }
      else
        s
  | .liveAppendFollowUp =>
      if decide (s.livePos + 48 ≤ s.maxPhysSeq) then
        { s with
            livePos := s.livePos + 48,
            followUpTurn := s.followUpTurn + 1 }
      else
        s
  | .ceilingRollbackToCut =>
      { s with livePos := s.cutLen, followUpTurn := 0 }
  | .monotoneCommitPreserveCache =>
      { s with virtualCorpusToks := s.virtualCorpusToks + 64 }
  | .selectiveDredEvictOne =>
      if decide (s.liveBundles > 0) then
        { s with
            liveEpoch := s.liveEpoch + 1,
            storedEpoch := s.liveEpoch + 1,
            liveBundles := s.liveBundles - 1,
            freedBundles := s.freedBundles + 1,
            livePos := s.cutLen,
            followUpTurn := 0 }
      else
        s

@[instance_reducible]
def emmuKv1000mFollowUpProtocol :
    Protocol EmmuKv1000mFollowUpState EmmuKv1000mFollowUpEffect where
  inv := emmuKv1000mFollowUpInv
  authorized := emmuKv1000mFollowUpAuth
  transition := fun s e s' => s' = emmuKv1000mFollowUpTransition s e
  step_sound := by
    intro s e s' hinv _hauth hstep
    subst hstep
    unfold emmuKv1000mFollowUpInv at hinv ⊢
    rcases hinv with
      ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    cases e <;> simp only [emmuKv1000mFollowUpTransition]
    · exact ⟨trivial, Nat.le_refl _, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · by_cases hfit : 256 ≤ s.maxPhysSeq
      · simp only [decide_eq_true hfit, ↓reduceIte]
        exact ⟨h1, h2, trivial, trivial, Nat.le_refl _, hfit, h7, by omega, h9, h10, h11, h12, h13, h14, h15, h16⟩
      · simp only [decide_eq_false hfit, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · by_cases hfit : s.livePos + 48 ≤ s.maxPhysSeq
      · simp only [decide_eq_true hfit, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, by omega, hfit, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
      · simp only [decide_eq_false hfit, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · exact ⟨h1, h2, h3, h4, Nat.le_refl _, by omega, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · by_cases hlb : s.liveBundles > 0
      · simp only [decide_eq_true hlb, ↓reduceIte]
        exact ⟨h1, h2, h3, trivial, Nat.le_refl _, by omega, h7, by omega, h9, h10, h11, h12, h13, h14, h15, h16⟩
      · simp only [decide_eq_false hlb, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩

theorem emmu_kv_1000m_followup_trace_soundness
    {s0 s1 : EmmuKv1000mFollowUpState} {tr : List EmmuKv1000mFollowUpEffect}
    (hinit : emmuKv1000mFollowUpInv s0)
    (htr : AuthorizedTrace emmuKv1000mFollowUpProtocol.toEffectSystem s0 tr s1) :
    emmuKv1000mFollowUpInv s1 :=
  emmuKv1000mFollowUpProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "emmuKv1000mFollowUpLifecycleRun",
            steps :=
              [ .call "frameQueryBosExact" [],
                .call "mount1000mCausalCut" [],
                .call "liveAppendFollowUp" [],
                .call "liveAppendFollowUp" [],
                .call "monotoneCommitPreserveCache" [],
                .call "selectiveDredEvictOne" [],
                .expect (.conj
                  [ (v "promptFramed").eq (.int 1),
                    (v "strippedLeading").le (v "bosLen"),
                    (v "storedTenantTag").eq (v "activeTenantTag"),
                    (v "storedEpoch").eq (v "liveEpoch"),
                    (v "cutLen").le (v "livePos"),
                    (v "livePos").le (v "maxPhysSeq"),
                    (v "localConeClosed").eq (.int 1),
                    ((v "liveBundles").add (v "freedBundles")).eq (v "allocBundles"),
                    (v "bosStripErr").eq (.int 0),
                    (v "unframedErr").eq (.int 0),
                    (v "staleEpochErr").eq (.int 0),
                    (v "crossTenantErr").eq (.int 0),
                    (v "virtOverflowErr").eq (.int 0),
                    (v "unclosedConeErr").eq (.int 0),
                    (v "kvOverflowErr").eq (.int 0),
                    (v "zombieBranchErr").eq (.int 0),
                    (v "sbMtmpId").eq (v "liveMtmpId"),
                    (v "layerScanCap").le (v "actualLayerCap"),
                    (v "pdrvCertRank").eq (v "callerCertRank"),
                    (v "splitAdviseTensors").eq (.int 3),
                    (v "cutSufficientNoiseErr").eq (.int 0),
                    (v "certDesyncErr").eq (.int 0),
                    (v "splitUpBlindErr").eq (.int 0),
                    (v "traceScopeCollideErr").eq (.int 0),
                    (v "sbUafErr").eq (.int 0),
                    (v "layerCapOobErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "emmuKv1000mFollowUpSafetyInv",
            expr := .conj
              [ (v "promptFramed").eq (.int 1),
                (v "strippedLeading").le (v "bosLen"),
                (v "storedTenantTag").eq (v "activeTenantTag"),
                (v "storedEpoch").eq (v "liveEpoch"),
                (v "cutLen").le (v "livePos"),
                (v "livePos").le (v "maxPhysSeq"),
                (v "localConeClosed").eq (.int 1),
                ((v "liveBundles").add (v "freedBundles")).eq (v "allocBundles"),
                (v "sbMtmpId").eq (v "liveMtmpId"),
                (v "layerScanCap").le (v "actualLayerCap"),
                (v "pdrvCertRank").eq (v "callerCertRank"),
                (v "splitAdviseTensors").eq (.int 3) ] },
          { name := "zeroEmmuKv1000mFollowUpFaultsInv",
            expr := .conj
              [ (v "bosStripErr").eq (.int 0),
                (v "unframedErr").eq (.int 0),
                (v "staleEpochErr").eq (.int 0),
                (v "crossTenantErr").eq (.int 0),
                (v "virtOverflowErr").eq (.int 0),
                (v "unclosedConeErr").eq (.int 0),
                (v "kvOverflowErr").eq (.int 0),
                (v "zombieBranchErr").eq (.int 0),
                (v "sbUafErr").eq (.int 0),
                (v "layerCapOobErr").eq (.int 0),
                (v "cutSufficientNoiseErr").eq (.int 0),
                (v "certDesyncErr").eq (.int 0),
                (v "splitUpBlindErr").eq (.int 0),
                (v "traceScopeCollideErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "frameQueryBosExact",
            guards := [],
            updates :=
              [ ("promptFramed", .int 1),
                ("strippedLeading", v "bosLen") ] },
          { name := "mount1000mCausalCut",
            guards := [ (QntExpr.int 256).le (v "maxPhysSeq") ],
            updates :=
              [ ("cutLen", .int 256),
                ("livePos", .int 256),
                ("storedEpoch", v "liveEpoch"),
                ("storedTenantTag", v "activeTenantTag"),
                ("allocBundles", (v "allocBundles").add (.int 1)),
                ("liveBundles", (v "liveBundles").add (.int 1)),
                ("followUpTurn", .int 1) ] },
          { name := "liveAppendFollowUp",
            guards := [ ((v "livePos").add (.int 48)).le (v "maxPhysSeq") ],
            updates :=
              [ ("livePos", (v "livePos").add (.int 48)),
                ("followUpTurn", (v "followUpTurn").add (.int 1)) ] },
          { name := "ceilingRollbackToCut",
            guards := [],
            updates :=
              [ ("livePos", v "cutLen"),
                ("followUpTurn", .int 0) ] },
          { name := "monotoneCommitPreserveCache",
            guards := [],
            updates :=
              [ ("virtualCorpusToks", (v "virtualCorpusToks").add (.int 64)) ] },
          { name := "selectiveDredEvictOne",
            guards := [ (QntExpr.int 0).lt (v "liveBundles") ],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("storedEpoch", (v "liveEpoch").add (.int 1)),
                ("liveBundles", (v "liveBundles").sub (.int 1)),
                ("freedBundles", (v "freedBundles").add (.int 1)),
                ("livePos", v "cutLen"),
                ("followUpTurn", .int 0) ] },
          { name := "growMoeTmpAndReKeySbCache",
            guards := [],
            updates :=
              [ ("liveMtmpId", (v "liveMtmpId").add (.int 1)),
                ("sbMtmpId", (v "liveMtmpId").add (.int 1)) ] },
          { name := "rebalanceShrinkLayerCap",
            guards := [ (QntExpr.int 16).lt (v "actualLayerCap") ],
            updates :=
              [ ("actualLayerCap", (v "actualLayerCap").sub (.int 4)),
                ("layerScanCap", (v "actualLayerCap").sub (.int 4)) ] },
          { name := "syncPdrvCertArgmax",
            guards := [],
            updates :=
              [ ("callerCertRank", .int 1),
                ("pdrvCertRank", .int 1) ] },
          { name := "syncPdrvCertZeroUlp",
            guards := [],
            updates :=
              [ ("callerCertRank", .int 2),
                ("pdrvCertRank", .int 2) ] } ],
      QntSpec.addVars
        [ { name := "bosLen",            ty := .int, init := .int 0 },
          { name := "strippedLeading",   ty := .int, init := .int 0 },
          { name := "promptFramed",      ty := .int, init := .int 1 },
          { name := "storedTenantTag",   ty := .int, init := .int 7 },
          { name := "activeTenantTag",   ty := .int, init := .int 7 },
          { name := "storedEpoch",       ty := .int, init := .int 1 },
          { name := "liveEpoch",         ty := .int, init := .int 1 },
          { name := "virtualCorpusToks", ty := .int, init := .int 1000000000 },
          { name := "cutLen",            ty := .int, init := .int 128 },
          { name := "livePos",           ty := .int, init := .int 128 },
          { name := "maxPhysSeq",        ty := .int, init := .int 2048 },
          { name := "localConeClosed",   ty := .int, init := .int 1 },
          { name := "allocBundles",      ty := .int, init := .int 1 },
          { name := "liveBundles",       ty := .int, init := .int 1 },
          { name := "freedBundles",      ty := .int, init := .int 0 },
          { name := "followUpTurn",      ty := .int, init := .int 0 },
          { name := "liveMtmpId",        ty := .int, init := .int 5 },
          { name := "sbMtmpId",          ty := .int, init := .int 5 },
          { name := "actualLayerCap",    ty := .int, init := .int 56 },
          { name := "layerScanCap",      ty := .int, init := .int 56 },
          { name := "callerCertRank",    ty := .int, init := .int 1 },
          { name := "pdrvCertRank",      ty := .int, init := .int 1 },
          { name := "splitAdviseTensors",ty := .int, init := .int 3 },
          { name := "bosStripErr",       ty := .int, init := .int 0 },
          { name := "unframedErr",       ty := .int, init := .int 0 },
          { name := "staleEpochErr",     ty := .int, init := .int 0 },
          { name := "crossTenantErr",    ty := .int, init := .int 0 },
          { name := "virtOverflowErr",   ty := .int, init := .int 0 },
          { name := "unclosedConeErr",   ty := .int, init := .int 0 },
          { name := "kvOverflowErr",     ty := .int, init := .int 0 },
          { name := "zombieBranchErr",   ty := .int, init := .int 0 },
          { name := "sbUafErr",          ty := .int, init := .int 0 },
          { name := "layerCapOobErr",    ty := .int, init := .int 0 },
          { name := "cutSufficientNoiseErr", ty := .int, init := .int 0 },
          { name := "certDesyncErr",     ty := .int, init := .int 0 },
          { name := "splitUpBlindErr",   ty := .int, init := .int 0 },
          { name := "traceScopeCollideErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_emmu_kv_1000m_followup_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-EF-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1BlindCdrStripsImStart : QntSpec :=
  mkMutant "neg1_blind_cdr_strips_im_start" "attackBlindCdrStrip" "bosStripErr"
    [ ("bosLen", .int 0), ("strippedLeading", .int 1) ]

def neg2UnframedGemma4Prompt : QntSpec :=
  mkMutant "neg2_unframed_gemma4_prompt" "attackUnframedPrompt" "unframedErr"
    [ ("promptFramed", .int 0) ]

def neg3StaleEpochFastHit : QntSpec :=
  mkMutant "neg3_stale_epoch_fast_hit" "attackStaleEpochHit" "staleEpochErr"
    [ ("storedEpoch", .int 1), ("liveEpoch", .int 2) ]

def neg4CrossTenantBranchLeak : QntSpec :=
  mkMutant "neg4_cross_tenant_branch_leak" "attackCrossTenantLeak" "crossTenantErr"
    [ ("storedTenantTag", .int 7), ("activeTenantTag", .int 9) ]

def neg5Raw1000mVirtOffsetOverflow : QntSpec :=
  mkMutant "neg5_raw_1000m_virt_offset_overflow" "attackRawVirtOffset" "virtOverflowErr"
    [ ("livePos", .int 500000000) ]

def neg6UnclosedLocalDredCone : QntSpec :=
  mkMutant "neg6_unclosed_local_dred_cone" "attackUnclosedCone" "unclosedConeErr"
    [ ("localConeClosed", .int 0) ]

def neg7LiveAppendOverflowsKv : QntSpec :=
  mkMutant "neg7_live_append_overflows_kv" "attackLiveAppendOverflow" "kvOverflowErr"
    [ ("livePos", (v "maxPhysSeq").add (.int 64)) ]

def neg8ZombieBranchRetained : QntSpec :=
  mkMutant "neg8_zombie_branch_retained" "attackZombieBranch" "zombieBranchErr"
    [ ("liveBundles", (v "allocBundles").add (.int 1)) ]

def neg9StaleSbMtmpUafOverwrite : QntSpec :=
  mkMutant "neg9_stale_sb_mtmp_uaf_overwrite" "attackStaleSbMtmpUaf" "sbUafErr"
    [ ("liveMtmpId", .int 207), ("sbMtmpId", .int 5) ]

def neg10UniformCapOobAfterShrink : QntSpec :=
  mkMutant "neg10_uniform_cap_oob_after_shrink" "attackUniformCapOob" "layerCapOobErr"
    [ ("actualLayerCap", .int 45), ("layerScanCap", .int 56) ]

def neg11CutSufficientNoiseInject : QntSpec :=
  mkMutant "neg11_cut_sufficient_noise_inject" "attackCutSufficientNoise" "cutSufficientNoiseErr"

def neg12PdrvCertDesyncStuckExact : QntSpec :=
  mkMutant "neg12_pdrv_cert_desync_stuck_exact" "attackCertDesync" "certDesyncErr"
    [ ("callerCertRank", .int 1), ("pdrvCertRank", .int 2) ]

def neg13SplitUpAdviseOmitted : QntSpec :=
  mkMutant "neg13_split_up_advise_omitted" "attackSplitUpBlind" "splitUpBlindErr"
    [ ("splitAdviseTensors", .int 2) ]

def neg14LiveAppendTraceScopeCollision : QntSpec :=
  mkMutant "neg14_live_append_trace_scope_collision" "attackTraceScopeCollide" "traceScopeCollideErr"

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
    neg1BlindCdrStripsImStart.vars = positiveSpec.vars ∧
    neg1BlindCdrStripsImStart.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2UnframedGemma4Prompt.vars = positiveSpec.vars ∧
    neg2UnframedGemma4Prompt.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3StaleEpochFastHit.vars = positiveSpec.vars ∧
    neg3StaleEpochFastHit.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4CrossTenantBranchLeak.vars = positiveSpec.vars ∧
    neg4CrossTenantBranchLeak.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5Raw1000mVirtOffsetOverflow.vars = positiveSpec.vars ∧
    neg5Raw1000mVirtOffsetOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6UnclosedLocalDredCone.vars = positiveSpec.vars ∧
    neg6UnclosedLocalDredCone.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7LiveAppendOverflowsKv.vars = positiveSpec.vars ∧
    neg7LiveAppendOverflowsKv.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8ZombieBranchRetained.vars = positiveSpec.vars ∧
    neg8ZombieBranchRetained.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg9_preserves_oracle :
    neg9StaleSbMtmpUafOverwrite.vars = positiveSpec.vars ∧
    neg9StaleSbMtmpUafOverwrite.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg10_preserves_oracle :
    neg10UniformCapOobAfterShrink.vars = positiveSpec.vars ∧
    neg10UniformCapOobAfterShrink.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg11_preserves_oracle :
    neg11CutSufficientNoiseInject.vars = positiveSpec.vars ∧
    neg11CutSufficientNoiseInject.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg12_preserves_oracle :
    neg12PdrvCertDesyncStuckExact.vars = positiveSpec.vars ∧
    neg12PdrvCertDesyncStuckExact.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg13_preserves_oracle :
    neg13SplitUpAdviseOmitted.vars = positiveSpec.vars ∧
    neg13SplitUpAdviseOmitted.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg14_preserves_oracle :
    neg14LiveAppendTraceScopeCollision.vars = positiveSpec.vars ∧
    neg14LiveAppendTraceScopeCollision.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_emmu_kv_1000m_followup_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEmmuKv1000mFollowUpSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1BlindCdrStripsImStart,
      neg2UnframedGemma4Prompt,
      neg3StaleEpochFastHit,
      neg4CrossTenantBranchLeak,
      neg5Raw1000mVirtOffsetOverflow,
      neg6UnclosedLocalDredCone,
      neg7LiveAppendOverflowsKv,
      neg8ZombieBranchRetained,
      neg9StaleSbMtmpUafOverwrite,
      neg10UniformCapOobAfterShrink,
      neg11CutSufficientNoiseInject,
      neg12PdrvCertDesyncStuckExact,
      neg13SplitUpAdviseOmitted,
      neg14LiveAppendTraceScopeCollision ]
  deltaBase := some "ics_emmu_kv_1000m_followup_base"

end Kontinuum.QuintProjection.IcsEmmuKv1000mFollowUp
