-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

/-
  # Real Business-Protocol Anti-Shadowing, Capability Inheritance, Phase-Order &
    Four-Valued Policy Lattice Proofs (`WarpAutonomousMoeAndDualPassSuperwaveLaw.ProtocolDiscovery`)

  Instantiates `LeanPoo.Business` (`TieredDispatchPolicy`, `ModeCapabilityMatrix`,
  `InPlaceCompactionProtocol`, `Reconfiguration.PolicyDecision`), `LeanPoo.Challenge`
  (`evalTieredDispatchPolicies`, `evalChallengeGenerators`), and
  `DeterministicEngineering.Discipline.RealSourceDiscovery` directly on Kontinuum's
  real multi-tier GPU dispatch, dual-pass super-wave grafting, and topology
  capability matrix — proving both zero-shadowing soundness AND constructive
  refutation of the exact real bugs discovered in production code:
  1. `rmsnorm-glu` FP32 2-barrier tier shadowing `wks_glu_m{8,16}_f16` under `fp16-amx`;
  2. `q-ceil(8) = 8` zero-slack trap shadowing Pass-2 `B=16` bimodal fork / spine cascade;
  3. Silent topology capability omissions across `InRamStrided` / `FullPyramidZeroMiss` / `OverRam`;
  4. Out-of-order Pass-2 tape append clobbering unread Pass-1 spine entries;
  5. Four-valued `denyOverrides` absorption (`OverRam` / `ZeroUlpExact` deny overrides speculative permit).

  Zero `sorryAx`, zero `native_decide`, zero `Classical.choice`, zero SMT.
-/

import BeyondTransformerEdvm.WarpAutonomousMoeAndDualPassSuperwaveLaw.Core
import LeanPoo.Business.TieredDispatch
import LeanPoo.Business.ProtocolConcurrency
import LeanPoo.Business.Reconfiguration
import LeanPoo.Challenge.DispatchAndSafepoint
import DeterministicEngineering.Discipline.RealSourceDiscovery

namespace BeyondTransformerEdvm.WarpAutonomousMoeAndDualPassSuperwaveLaw.ProtocolDiscovery

open LeanPoo.Business
open LeanPoo.Challenge
open LeanPoo.Challenge.Generators
open DeterministicEngineering.Discipline.RealSourceDiscovery

/-! ## 1. Dense GLU Multi-Tier Anti-Shadowing (`gpu-weight-arena.ss`) -/

/-- Hardened multi-tier Dense `Q4_0_GPU` GLU dispatch policy:
`rmsnorm-glu` FP32 2-barrier is forbidden when `fp16_amx = true` on `B in [5..16]`,
so `wks_glu_m8_f16` and `wks_glu_m16_f16` are NEVER silently shadowed. -/
def wmdDenseGluTieredPolicy : TieredDispatchPolicy where
  name := "kontinuum_q4gpu_dense_glu_dispatch"
  tiers :=
    [ { name := "rmsnorm_glu_f32_fused"
        preferred := true
        cost := 18
        requiredAttrs := [("dtype", "q4_0")]
        forbiddenAttrs := [("fp16_amx", "true")] }
    , { name := "wks_glu_m8_f16"
        preferred := true
        cost := 9
        requiredAttrs := [("dtype", "q4_0"), ("fp16_amx", "true"), ("batch_cls", "b8")] }
    , { name := "wks_glu_m16_f16"
        preferred := true
        cost := 11
        requiredAttrs := [("dtype", "q4_0"), ("fp16_amx", "true"), ("batch_cls", "b16")] }
    , { name := "legacy_glu_m16_f32"
        preferred := false
        cost := 24
        requiredAttrs := [("dtype", "q4_0")] } ]
  fallbackTier := "unpacked_glu_fallback"
  fallbackCost := 40
  profiles :=
    [ { name := "bkl_b8_shared_mlp",  track := "b8",
        attrs := [("dtype", "q4_0"), ("fp16_amx", "true"), ("batch_cls", "b8")],
        expectPreferred := true }
    , { name := "bkl_b16_shared_mlp", track := "b16",
        attrs := [("dtype", "q4_0"), ("fp16_amx", "true"), ("batch_cls", "b16")],
        expectPreferred := true }
    , { name := "zue_b8_shared_mlp",  track := "zue",
        attrs := [("dtype", "q4_0"), ("fp16_amx", "false"), ("batch_cls", "b8")],
        expectPreferred := true } ]
  costOrderConstraints :=
    [ ("bkl_b8_shared_mlp", "zue_b8_shared_mlp")
    , ("bkl_b16_shared_mlp", "zue_b8_shared_mlp") ]

/-- Legacy buggy policy WITHOUT `forbiddenAttrs := [("fp16_amx", "true")]` on
`rmsnorm_glu_f32_fused` (marks FP32 fused as non-preferred for FP16 AMX track):
proves `TieredDispatchPolicy` catches the exact real bug in `gpu-weight-arena.ss`! -/
def legacyShadowedDenseGluPolicy : TieredDispatchPolicy :=
  { wmdDenseGluTieredPolicy with
    name := "legacy_shadowed_q4gpu_dense_glu"
    tiers :=
      [ { name := "rmsnorm_glu_f32_fused_unguarded"
          preferred := false
          cost := 22
          requiredAttrs := [("dtype", "q4_0")] }
      , { name := "wks_glu_m8_f16"
          preferred := true
          cost := 9
          requiredAttrs := [("dtype", "q4_0"), ("fp16_amx", "true"), ("batch_cls", "b8")] }
      , { name := "wks_glu_m16_f16"
          preferred := true
          cost := 11
          requiredAttrs := [("dtype", "q4_0"), ("fp16_amx", "true"), ("batch_cls", "b16")] } ] }

theorem wmd_dense_glu_dispatch_shadow_and_cost_clean :
    wmdDenseGluTieredPolicy.shadowedProfiles = [] ∧
    wmdDenseGluTieredPolicy.costViolations = [] ∧
    (evalTieredDispatchPolicies "dense-glu" [wmdDenseGluTieredPolicy]).isPassed = true := by
  decide

theorem legacy_rmsnorm_glu_shadowing_bug_provably_caught :
    legacyShadowedDenseGluPolicy.shadowedProfiles ≠ [] ∧
    (evalTieredDispatchPolicies "dense-glu-legacy" [legacyShadowedDenseGluPolicy]).isPassed = false := by
  decide

/-! ## 2. Dual-Pass Native-`bd=8` -> `B=16` Anti-Shadowing (`dflash-block-drafter.ss`) -/

/-- Hardened Dual-Pass dispatch policy where resident zero-miss `bd=8` waves with
`max_cap = 16` unlock Mode 1 (`bimodal_fork_b16`) and Mode 2 (`cascade_spine_b16`),
while `OverRam` fails closed (`overram_b4_fail_closed`). -/
def wmdDualPassTieredPolicy : TieredDispatchPolicy where
  name := "kontinuum_dual_pass_b8_to_b16_dispatch"
  tiers :=
    [ { name := "overram_fail_closed_b4"
        preferred := true
        cost := 5
        requiredAttrs := [("res_zm", "false")] }
    , { name := "dual_pass_bimodal_fork_b16"
        preferred := true
        cost := 10
        requiredAttrs := [("res_zm", "true"), ("bd", "8"), ("max_cap", "16"), ("regime", "bimodal")] }
    , { name := "dual_pass_cascade_spine_b16"
        preferred := true
        cost := 11
        requiredAttrs := [("res_zm", "true"), ("bd", "8"), ("max_cap", "16"), ("regime", "calm_spine")] }
    , { name := "native_b8_hold"
        preferred := false
        cost := 16
        requiredAttrs := [("res_zm", "true"), ("bd", "8")] } ]
  fallbackTier := "b1_fallback"
  fallbackCost := 30
  profiles :=
    [ { name := "inram_bimodal_fork_b16", track := "fork",
        attrs := [("res_zm", "true"), ("bd", "8"), ("max_cap", "16"), ("regime", "bimodal")],
        expectPreferred := true }
    , { name := "inram_calm_cascade_b16", track := "cascade",
        attrs := [("res_zm", "true"), ("bd", "8"), ("max_cap", "16"), ("regime", "calm_spine")],
        expectPreferred := true }
    , { name := "overram_narrow_safe", track := "overram",
        attrs := [("res_zm", "false"), ("bd", "8"), ("max_cap", "16"), ("regime", "calm_spine")],
        expectPreferred := true } ]
  costOrderConstraints :=
    [ ("inram_bimodal_fork_b16", "inram_calm_cascade_b16") ]

/-- Legacy `q-ceil(8) = 8` zero-slack trap shadowing BOTH Mode 1 & Mode 2 onto
`native_b8_hold` before either `B=16` tier can fire. -/
def legacyZeroSlackCap8Policy : TieredDispatchPolicy :=
  { wmdDualPassTieredPolicy with
    name := "legacy_qceil8_zero_slack_trap"
    tiers :=
      [ { name := "legacy_qceil8_clamp_b8"
          preferred := false
          cost := 16
          requiredAttrs := [("res_zm", "true"), ("bd", "8")] }
      , { name := "dual_pass_bimodal_fork_b16"
          preferred := true
          cost := 10
          requiredAttrs := [("res_zm", "true"), ("bd", "8"), ("max_cap", "16"), ("regime", "bimodal")] }
      , { name := "dual_pass_cascade_spine_b16"
          preferred := true
          cost := 11
          requiredAttrs := [("res_zm", "true"), ("bd", "8"), ("max_cap", "16"), ("regime", "calm_spine")] } ] }

theorem wmd_dual_pass_dispatch_shadow_and_cost_clean :
    wmdDualPassTieredPolicy.shadowedProfiles = [] ∧
    wmdDualPassTieredPolicy.costViolations = [] ∧
    (evalTieredDispatchPolicies "dual-pass" [wmdDualPassTieredPolicy]).isPassed = true := by
  decide

theorem legacy_qceil8_zero_slack_bug_provably_caught :
    legacyZeroSlackCap8Policy.shadowedProfiles ≠ [] ∧
    (evalTieredDispatchPolicies "dual-pass-legacy" [legacyZeroSlackCap8Policy]).isPassed = false := by
  decide

/-! ## 3. Topology Mode-Capability Inheritance (`ModeCapabilityMatrix`) -/

def wmdTopologyCapabilityMatrix : ModeCapabilityMatrix where
  name := "kontinuum_residency_topology_capabilities"
  modes := ["InRamStrided", "FullPyramidZeroMiss", "OverRam"]
  capabilities :=
    ["zero_ulp_exact_b8", "lm8k_shortlist", "wks_hot_moe_q40",
     "wks_dense_m16_f16", "dual_pass_b16_superwave"]
  inheritance :=
    [ { parentMode := "InRamStrided", childMode := "FullPyramidZeroMiss" }
    , { parentMode := "InRamStrided", childMode := "OverRam" } ]
  supported :=
    [ ("InRamStrided", "zero_ulp_exact_b8"), ("InRamStrided", "lm8k_shortlist"),
      ("InRamStrided", "wks_hot_moe_q40"),   ("InRamStrided", "wks_dense_m16_f16"),
      ("InRamStrided", "dual_pass_b16_superwave"),
      ("FullPyramidZeroMiss", "zero_ulp_exact_b8"), ("FullPyramidZeroMiss", "lm8k_shortlist"),
      ("FullPyramidZeroMiss", "wks_hot_moe_q40"),   ("FullPyramidZeroMiss", "wks_dense_m16_f16"),
      ("FullPyramidZeroMiss", "dual_pass_b16_superwave"),
      ("OverRam", "zero_ulp_exact_b8"), ("OverRam", "lm8k_shortlist") ]
  exemptions :=
    [ { childMode := "OverRam", capability := "wks_hot_moe_q40",
        reason := "OverRam uses split-indirect DMA cold staging rather than in-RAM hot coalesced slab" }
    , { childMode := "OverRam", capability := "wks_dense_m16_f16",
        reason := "OverRam caps speculative verify batch strictly <= 4 to prevent cold expert DMA amplification" }
    , { childMode := "OverRam", capability := "dual_pass_b16_superwave",
        reason := "OverRam fails closed (mode=0, cap<=4) on B=16 dual-pass expansion" } ]

theorem wmd_topology_capability_matrix_complete :
    wmdTopologyCapabilityMatrix.missingInherited = [] := by
  decide

theorem wmd_topology_capability_drop_mutant_caught :
    (ModeCapabilityMatrix.stack
      [ModeCapabilityMatrix.dropSupport "FullPyramidZeroMiss" "dual_pass_b16_superwave"]
      wmdTopologyCapabilityMatrix).missingInherited ≠ [] := by
  decide

/-! ## 4. Dual-Pass In-Place Tree Buffer Phase Order (`InPlaceCompactionProtocol`) -/

def wmdDualPassTreePhaseProtocol : InPlaceCompactionProtocol where
  name := "kontinuum_dual_pass_tree_graft_phase_order"
  maxInputLen := 8
  phases :=
    [ { name := "pass1_scan_native_bd8_spine", kind := .inPlaceScanCompact }
    , { name := "pass2_append_grafted_slots_8_to_15", kind := .externalAppend } ]

theorem wmd_dual_pass_tree_phase_order_valid :
    wmdDualPassTreePhaseProtocol.orderValid = true ∧
    ({ wmdDualPassTreePhaseProtocol with
         phases := wmdDualPassTreePhaseProtocol.phases.reverse }).orderValid = false := by
  decide

/-! ## 5. Four-Valued `denyOverrides` Policy Lattice (`LeanPoo.Business.Reconfiguration`) -/

/-- Four-valued authorization composition for speculative acceleration:
- `certDecision`: `ZeroUlpExact` (`rk = 2`) emits `.deny` for FP16 AMX; `BoundedKl` emits `.permit`.
- `residencyDecision`: `OverRam` (`resZm = false`) emits `.deny` for `B=16` Dual-Pass; resident zero-miss emits `.permit`.
Using `PolicyDecision.denyOverrides`, ANY `.deny` strictly absorbs `.permit`! -/
def wmdCombinedAccelerationDecision (resZm : Bool) (certRank : Nat) : PolicyDecision :=
  let certDec : PolicyDecision := if certRank == 0 then .permit else .deny
  let resDec  : PolicyDecision := if resZm then .permit else .deny
  denyOverrides certDec resDec

theorem wmd_deny_overrides_fail_closed (resZm : Bool) (certRank : Nat) :
    (resZm = false ∨ certRank ≠ 0) →
    wmdCombinedAccelerationDecision resZm certRank = .deny := by
  intro h
  unfold wmdCombinedAccelerationDecision
  rcases h with hRes | hCert
  · subst hRes
    cases hC : (certRank == 0) <;> simp [denyOverrides]
  · have hC : (certRank == 0) = false := beq_false_of_ne hCert
    simp [hC, denyOverrides]

/-! ## 6. Unified Pluggable `ChallengeGenerator` Suite (`RealSourceDiscovery`) -/

def wmdBusinessGenerators : List ChallengeGenerator :=
  [ makeTieredDispatchGenerator wmdDenseGluTieredPolicy "runtime/wavefront/gpu-weight-arena.ss"
  , makeTieredDispatchGenerator wmdDualPassTieredPolicy "runtime/epistemic-collapse/dflash-block-drafter.ss"
  , makeModeCapabilityMatrixGenerator wmdTopologyCapabilityMatrix "runtime/wavefront/pre-wired-inram-strided.ss"
  , makeCompactionPhaseOrderGenerator wmdDualPassTreePhaseProtocol "runtime/epistemic-collapse/dflash-block-drafter.ss" ]

theorem wmd_all_business_generators_pass :
    (evalChallengeGenerators "kontinuum-wmd-business-protocols" wmdBusinessGenerators).isPassed = true := by
  decide

#print axioms wmd_dense_glu_dispatch_shadow_and_cost_clean
#print axioms legacy_rmsnorm_glu_shadowing_bug_provably_caught
#print axioms wmd_dual_pass_dispatch_shadow_and_cost_clean
#print axioms legacy_qceil8_zero_slack_bug_provably_caught
#print axioms wmd_topology_capability_matrix_complete
#print axioms wmd_topology_capability_drop_mutant_caught
#print axioms wmd_dual_pass_tree_phase_order_valid
#print axioms wmd_deny_overrides_fail_closed
#print axioms wmd_all_business_generators_pass

end BeyondTransformerEdvm.WarpAutonomousMoeAndDualPassSuperwaveLaw.ProtocolDiscovery
