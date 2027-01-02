-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

/-
  # Contiguous `Q6_K_GPU` Shortlist Anti-Shadowing, Dual-Slot Prewarm Dimension
    Discovery, Pack-Before-Publish Protocol & Topology Capability Matrix
    (`ContiguousQ6kShortlistAndDualSlotRooflineLaw.ProtocolDiscovery`)

  Instantiates `LeanPoo.Business` (`TieredDispatchPolicy`, `ModeCapabilityMatrix`,
  `InPlaceCompactionProtocol`, `Reconfiguration.denyOverrides`) AND
  `DeterministicEngineering.Discipline.RealSourceDiscovery`
  (`DualDimensionPrewarmRule`, `checkDualDimensionPrewarm`,
  `makeDualDimensionPrewarmGenerator`) to:
    1. Constructively catch indirect `Q6_K` shortlist shadowing of contiguous
       `Q6_K_GPU` `BN=64` dispatch in `graph-dispatch-ops.ss`;
    2. Constructively catch missing `stage-slot 1` & `pos = 256` dimensions in
       `dflash-session-lifecycle.ss` (`DualDimensionPrewarmRule`);
    3. Prove `pack -> fence -> publish` ordering for the contiguous `Q6_K_GPU`
       shortlist arena and quiescent swizzle refresh;
    4. Prove topology capability isolation across `InRamQ6kGpu`, `InRamFallback`,
       and `OverRamFailClosed`.

  Zero `sorryAx`, zero `native_decide`, zero `Classical.choice`, zero SMT.
-/

import BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw.Core
import LeanPoo.Business.TieredDispatch
import LeanPoo.Business.ProtocolConcurrency
import LeanPoo.Business.Reconfiguration
import LeanPoo.Challenge.DispatchAndSafepoint
import DeterministicEngineering.Discipline.RealSourceDiscovery

namespace BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw.ProtocolDiscovery

open LeanPoo.Business
open LeanPoo.Challenge
open LeanPoo.Challenge.Generators
open DeterministicEngineering.Discipline.RealSourceDiscovery

/-! ## 1. `Q6_K` Shortlist LM-Head Anti-Shadowing Policy -/

def q6slLmHeadTieredPolicy : TieredDispatchPolicy where
  name := "kontinuum_q6k_shortlist_lmhead_dispatch"
  tiers :=
    [ { name := "contig_q6k_gpu_frspec_m16"
        preferred := true
        cost := 18
        requiredAttrs := [("dtype", "q6_k"), ("q6_contig", "true"), ("batch_cls", "b16")] }
    , { name := "contig_q6k_gpu_frspec_m8"
        preferred := true
        cost := 15
        requiredAttrs := [("dtype", "q6_k"), ("q6_contig", "true"), ("batch_cls", "b8")] }
    , { name := "indirect_q6k_kmajor_m16"
        preferred := true
        cost := 79
        requiredAttrs := [("dtype", "q6_k"), ("q6_contig", "false"), ("batch_cls", "b16")] }
    , { name := "indirect_q6k_kmajor_m8"
        preferred := true
        cost := 43
        requiredAttrs := [("dtype", "q6_k"), ("q6_contig", "false"), ("batch_cls", "b8")] } ]
  fallbackTier := "full_vocab_q6k_fallback"
  fallbackCost := 157
  profiles :=
    [ { name := "inram_q6k_b16", track := "b16",
        attrs := [("dtype", "q6_k"), ("q6_contig", "true"), ("batch_cls", "b16")],
        expectPreferred := true }
    , { name := "inram_q6k_b8",  track := "b8",
        attrs := [("dtype", "q6_k"), ("q6_contig", "true"), ("batch_cls", "b8")],
        expectPreferred := true }
    , { name := "overram_q6k_b8", track := "overram",
        attrs := [("dtype", "q6_k"), ("q6_contig", "false"), ("batch_cls", "b8")],
        expectPreferred := true } ]
  costOrderConstraints :=
    [ ("inram_q6k_b8", "overram_q6k_b8")
    , ("inram_q6k_b16", "overram_q6k_b8") ]

def legacyShadowedQ6kShortlistPolicy : TieredDispatchPolicy :=
  { q6slLmHeadTieredPolicy with
    name := "legacy_indirect_shadows_contig_q6k"
    tiers :=
      [ { name := "indirect_q6k_unguarded"
          preferred := false
          cost := 79
          requiredAttrs := [("dtype", "q6_k"), ("batch_cls", "b16")] }
      , { name := "contig_q6k_gpu_frspec_m16"
          preferred := true
          cost := 18
          requiredAttrs := [("dtype", "q6_k"), ("q6_contig", "true"), ("batch_cls", "b16")] } ] }

theorem q6sl_lmhead_dispatch_clean :
    q6slLmHeadTieredPolicy.shadowedProfiles = [] ∧
    q6slLmHeadTieredPolicy.costViolations = [] ∧
    (evalTieredDispatchPolicies "q6k-shortlist-lmhead" [q6slLmHeadTieredPolicy]).isPassed = true := by
  decide

theorem q6sl_legacy_indirect_shadowing_caught :
    legacyShadowedQ6kShortlistPolicy.shadowedProfiles ≠ [] ∧
    (evalTieredDispatchPolicies "q6k-shortlist-legacy" [legacyShadowedQ6kShortlistPolicy]).isPassed = false := by
  decide

/-! ## 2. Dual-Slot & Dual-Position Prewarm Dimension Parity Discovery -/

def q6slDualSlotPrewarmRule : DualDimensionPrewarmRule where
  label := "dflash-dual-slot-and-pos-prewarm"
  filePath := "runtime/residency/features/idwr-mesh/dflash-session-lifecycle.ss"
  dimensionGroups :=
    [ ("stage-slots-0-and-1", ["stage-slot! prog 0", "stage-slot! prog 1"])
    , ("gqa-pos-tiers",       ["(0 256)"])
    , ("shortlist-packed-ids", ["set-shortlist!", "q6-bid"]) ]

/-- Constructive refutation proving `checkDualDimensionPrewarm` catches the
exact production bug where `stage-slot 1` was omitted from shortlist prewarm. -/
theorem q6sl_dual_slot_prewarm_gap_provably_caught :
    let legacySrc := "set-shortlist! (0 256) q6-bid stage-slot! prog 0"
    let fixedSrc  := "set-shortlist! (0 256) q6-bid stage-slot! prog 0 stage-slot! prog 1"
    (checkDualDimensionPrewarm q6slDualSlotPrewarmRule legacySrc).isEmpty = false ∧
    (checkDualDimensionPrewarm q6slDualSlotPrewarmRule fixedSrc).isEmpty = true := by
  decide

/-! ## 3. Topology Capability Matrix & Pack-Before-Publish Protocol -/

def q6slTopologyCapabilityMatrix : ModeCapabilityMatrix where
  name := "kontinuum_q6k_gpu_shortlist_topology_matrix"
  modes := ["InRamQ6kGpu", "InRamFallback", "OverRamFailClosed"]
  capabilities :=
    [ "zero_ulp_exact_q6k_lmhead", "dual_slot_tape_prewarm",
      "contig_q6k_gpu_shortlist_arena", "width_normalized_confidence",
      "quiescent_swizzle_refresh", "contig_tau16_prior" ]
  inheritance :=
    [ { parentMode := "InRamQ6kGpu", childMode := "InRamFallback" }
    , { parentMode := "InRamQ6kGpu", childMode := "OverRamFailClosed" } ]
  supported :=
    [ ("InRamQ6kGpu", "zero_ulp_exact_q6k_lmhead"), ("InRamQ6kGpu", "dual_slot_tape_prewarm"),
      ("InRamQ6kGpu", "contig_q6k_gpu_shortlist_arena"), ("InRamQ6kGpu", "width_normalized_confidence"),
      ("InRamQ6kGpu", "quiescent_swizzle_refresh"), ("InRamQ6kGpu", "contig_tau16_prior"),
      ("InRamFallback", "zero_ulp_exact_q6k_lmhead"), ("InRamFallback", "dual_slot_tape_prewarm"),
      ("InRamFallback", "width_normalized_confidence"), ("InRamFallback", "quiescent_swizzle_refresh"),
      ("OverRamFailClosed", "zero_ulp_exact_q6k_lmhead"), ("OverRamFailClosed", "dual_slot_tape_prewarm") ]
  exemptions :=
    [ { childMode := "InRamFallback", capability := "contig_q6k_gpu_shortlist_arena",
        reason := "Tight UMA headroom or pressure keeps Q6_K_GPU shortlist arena at 0 B" }
    , { childMode := "InRamFallback", capability := "contig_tau16_prior",
        reason := "Without contiguous shortlist buffer, tau16 keeps conservative baseline prior" }
    , { childMode := "OverRamFailClosed", capability := "contig_q6k_gpu_shortlist_arena",
        reason := "Over-RAM strictly allocates 0 B extra shortlist weight arena" }
    , { childMode := "OverRamFailClosed", capability := "width_normalized_confidence",
        reason := "Over-RAM fails closed to raw EWMA without instantaneous lift" }
    , { childMode := "OverRamFailClosed", capability := "quiescent_swizzle_refresh",
        reason := "Over-RAM has no hot-expert swizzle arena to refresh" }
    , { childMode := "OverRamFailClosed", capability := "contig_tau16_prior",
        reason := "Over-RAM caps verify width <= 4 and keeps unmodified tau16 prior" } ]

def q6slArenaPublishProtocol : InPlaceCompactionProtocol where
  name := "q6k_gpu_shortlist_pack_fence_before_publish"
  maxInputLen := 16
  phases :=
    [ { name := "gpu_pack_q6k_shortlist_tiles_and_fence", kind := .inPlaceScanCompact }
    , { name := "publish_q6k_gpu_buf_id_and_dispatch_lmhead", kind := .externalAppend } ]

theorem q6sl_capability_matrix_and_publish_order_clean :
    q6slTopologyCapabilityMatrix.missingInherited = [] ∧
    q6slArenaPublishProtocol.orderValid = true ∧
    ({ q6slArenaPublishProtocol with
         phases := q6slArenaPublishProtocol.phases.reverse }).orderValid = false := by
  decide

/-! ## 4. Pluggable Business `ChallengeGenerator` Bundle & Deny-Overrides -/

def q6slBusinessGenerators : List ChallengeGenerator :=
  [ makeTieredDispatchGenerator q6slLmHeadTieredPolicy "runtime/wavefront/graph-dispatch-ops.ss"
  , makeModeCapabilityMatrixGenerator q6slTopologyCapabilityMatrix "runtime/epistemic-collapse/dflash-ckpt-binding.ss"
  , makeCompactionPhaseOrderGenerator q6slArenaPublishProtocol "runtime/epistemic-collapse/dflash-ckpt-binding.ss" ]

theorem q6sl_all_business_generators_pass :
    (evalChallengeGenerators "kontinuum-q6k-shortlist-business" q6slBusinessGenerators).isPassed = true := by
  decide

def q6slArenaActivationDecision (resZm : Bool) (lmDtype pressureLevel swapouts : Nat) : PolicyDecision :=
  let dtypeDec : PolicyDecision := if lmDtype == 14 then .permit else .deny
  let hostDec  : PolicyDecision := if resZm && pressureLevel == 0 && swapouts == 0 then .permit else .deny
  denyOverrides dtypeDec hostDec

theorem q6sl_deny_overrides_protects_overram_and_pressure
    (resZm : Bool) (lmDtype pressureLevel swapouts : Nat) :
    (resZm = false ∨ lmDtype ≠ 14 ∨ pressureLevel ≠ 0 ∨ swapouts ≠ 0) →
    q6slArenaActivationDecision resZm lmDtype pressureLevel swapouts = .deny := by
  intro h
  unfold q6slArenaActivationDecision
  rcases h with hRes | hDt | hPrs | hSwp
  · subst hRes; cases hD : (lmDtype == 14) <;> simp [denyOverrides]
  · have hD : (lmDtype == 14) = false := beq_false_of_ne hDt
    simp [hD, denyOverrides]
  · have hP : (pressureLevel == 0) = false := beq_false_of_ne hPrs
    cases hD : (lmDtype == 14) <;> simp [hP, denyOverrides]
  · have hS : (swapouts == 0) = false := beq_false_of_ne hSwp
    cases hD : (lmDtype == 14) <;> simp [hS, denyOverrides]

#print axioms q6sl_lmhead_dispatch_clean
#print axioms q6sl_legacy_indirect_shadowing_caught
#print axioms q6sl_dual_slot_prewarm_gap_provably_caught
#print axioms q6sl_capability_matrix_and_publish_order_clean
#print axioms q6sl_all_business_generators_pass
#print axioms q6sl_deny_overrides_protects_overram_and_pressure

end BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw.ProtocolDiscovery
