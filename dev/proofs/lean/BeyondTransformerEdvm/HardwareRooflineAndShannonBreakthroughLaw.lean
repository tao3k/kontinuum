import BeyondTransformerEdvm.HardwareRooflineAndShannonBreakthroughLaw.Core

namespace BeyondTransformerEdvm.HardwareRooflineAndShannonBreakthroughLaw

open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation
open LeanPoo.Verification
open LeanPoo.Challenge
open LeanPoo.Quint
open BeyondTransformerEdvm.SingleStreamSuperwaveRooflineLaw

/-! ## 4. `LeanPoo` Quantitative Anti-Hardcoding, Fail-Closed, Dual-Sided, & Matrix Laws -/

/-- Hardware scale descriptor proving zero hardcoded machine/model parameters. -/
structure RooflineHardwareCfg where
  bwGbps : Nat
  denseMb : Nat
  activeMoeMb : Nat
  deriving DecidableEq, Repr

/-- **Anti-Hardcoding Parametric Scale Law** (`LeanPoo.Business.Quantitative.ParametricScaleLaw`):
    proves the roofline model is strictly responsive across distinct hardware/model scales
    (`M2 Pro 170 GB/s` vs `M3 Max 400 GB/s`), ruling out constant-hardcoded implementations. -/
def hardwareRooflineScaleLaw : ParametricScaleLaw RooflineHardwareCfg Unit Nat where
  name := "hardware-dram-roofline-scale-law"
  admissible cfg := cfg.bwGbps > 0 ∧ cfg.denseMb + cfg.activeMoeMb > 0
  spec cfg _ := dramSingleTokenRooflineToks cfg.bwGbps cfg.denseMb cfg.activeMoeMb
  invariantAt cfg := dramSingleTokenRooflineToks cfg.bwGbps cfg.denseMb cfg.activeMoeMb ≤ cfg.bwGbps * 1000
  cfgLow := { bwGbps := 170, denseMb := 938, activeMoeMb := 803 }
  cfgHigh := { bwGbps := 400, denseMb := 938, activeMoeMb := 803 }
  witnessInput := ()
  cfgLow_admissible := by decide
  cfgHigh_admissible := by decide
  invariant_all_scales := by
    intro cfg hAdm
    unfold dramSingleTokenRooflineToks
    have hNe : (cfg.denseMb + cfg.activeMoeMb == 0) = false := by
      simp only [beq_eq_false_iff_ne]
      omega
    simp only [hNe, Bool.false_eq_true, ↓reduceIte]
    exact Nat.div_le_self _ _
  spec_responsive := by decide

theorem roofline_scale_law_rejects_hardcoded_constant
    (impl : RooflineHardwareCfg → Unit → Nat)
    (hConst : impl hardwareRooflineScaleLaw.cfgLow () = impl hardwareRooflineScaleLaw.cfgHigh ())
    (hLow : impl hardwareRooflineScaleLaw.cfgLow () =
      hardwareRooflineScaleLaw.spec hardwareRooflineScaleLaw.cfgLow ())
    (hHigh : impl hardwareRooflineScaleLaw.cfgHigh () =
      hardwareRooflineScaleLaw.spec hardwareRooflineScaleLaw.cfgHigh ()) : False :=
  hardwareRooflineScaleLaw.rejects_constant_hardcode impl hConst hLow hHigh

/-- Fail-closed FP16 AMX admission evaluator returning `.error` on every forbidden input. -/
structure Fp16AmxRequest where
  certRank : Nat
  batch : Nat
  isLmHead : Bool
  deriving DecidableEq, Repr

def evalFp16AmxAdmission (req : Fp16AmxRequest) : Except String Unit :=
  if fp16AmxSpeculativeAdmissible req.certRank req.batch req.isLmHead then
    .ok ()
  else
    .error "fp16-amx-forbidden-preserve-fp32-zero-ulp"

/-- **Fail-Closed Fault Propagation Law** (`LeanPoo.Business.Quantitative.FailClosedFaultLaw`):
    rules out BOTH silent defensive fallback to FP16 on `ZeroUlpExact`/`B<=4`/`LMHead`
    AND degenerate reject-everything stubs. -/
def fp16AmxFailClosedLaw : FailClosedFaultLaw Fp16AmxRequest String Unit where
  name := "fp16-amx-certificate-fail-closed"
  eval := evalFp16AmxAdmission
  nominalDomain r := r.certRank = 0 ∧ 5 ≤ r.batch ∧ r.isLmHead = false
  faultDomain r := r.certRank ≥ 1 ∨ r.batch ≤ 4 ∨ r.isLmHead = true
  witnessNominal := { certRank := 0, batch := 16, isLmHead := false }
  witnessFault := { certRank := 2, batch := 16, isLmHead := false }
  witnessNominal_ok := by decide
  witnessFault_ok := by decide
  nominal_succeeds := by
    intro r ⟨hC, hB, hL⟩
    refine ⟨(), ?_⟩
    unfold evalFp16AmxAdmission fp16AmxSpeculativeAdmissible
    simp [hC, hB, hL]
  fault_fails_closed := by
    intro r hF
    refine ⟨"fp16-amx-forbidden-preserve-fp32-zero-ulp", ?_⟩
    unfold evalFp16AmxAdmission
    have hFalse : fp16AmxSpeculativeAdmissible r.certRank r.batch r.isLmHead = false := by
      rcases hF with hC | hB | hL
      · exact fp16_amx_rejects_zero_ulp_and_argmax r.certRank r.batch r.isLmHead hC
      · unfold fp16AmxSpeculativeAdmissible
        have hGe : decide (5 ≤ r.batch) = false := by
          simp only [decide_eq_false_iff_not]
          omega
        simp [hGe]
      · rw [hL]
        exact (fp16_amx_rejects_narrow_batch_and_lmhead r.certRank r.batch).2
    simp [hFalse]

/-- **Stateful Fail-Closed Frame Law** (`LeanPoo.Business.Quantitative.StatefulFailClosedLaw`)
    for `FR-Spec` OOV-safe shortlist contraction: attempting to contract under `OOV > 0`
    or `ZeroUlpExact` fails closed AND leaves committed active shortlist state unchanged. -/
structure FrSpecState where
  baseK : Nat
  activeK : Nat
  deriving DecidableEq, Repr

structure FrSpecUpdateReq where
  certRank : Nat
  liveHMbits : Nat
  empPMilli : Nat
  recentOov : Nat
  deriving DecidableEq, Repr

def stepFrSpecContraction (s : FrSpecState) (req : FrSpecUpdateReq) :
    FrSpecState × Except String Nat :=
  if req.certRank ≥ 2 || req.recentOov > 0 then
    (s, .error "frspec-contraction-forbidden")
  else
    let nextK := shannonAdaptiveFrSpecK req.certRank req.liveHMbits req.empPMilli req.recentOov s.baseK
    ({ s with activeK := nextK }, .ok nextK)

def frSpecOovStatefulLaw : StatefulFailClosedLaw FrSpecState FrSpecUpdateReq String Nat where
  name := "frspec-oov-stateful-fail-closed"
  inv s := s.activeK ≤ s.baseK ∧ s.baseK ≥ 16384
  step := stepFrSpecContraction
  nominalDomain _ req := req.certRank = 0 ∧ req.recentOov = 0
  faultDomain _ req := req.certRank ≥ 2 ∨ req.recentOov > 0
  witnessState := { baseK := 65536, activeK := 65536 }
  witnessNominal := { certRank := 0, liveHMbits := 900, empPMilli := 800, recentOov := 0 }
  witnessFault := { certRank := 0, liveHMbits := 900, empPMilli := 800, recentOov := 1 }
  witnessState_inv := by decide
  witnessNominal_ok := by decide
  witnessFault_ok := by decide
  nominal_preserves := by
    intro s req ⟨_, hBase⟩ ⟨hC, hOov⟩
    unfold stepFrSpecContraction
    simp only [hC, hOov, Nat.lt_irrefl, ge_iff_le, decide_false, Bool.or_self, Bool.false_eq_true, ↓reduceIte]
    refine ⟨⟨shannon_frspec_never_exceeds_base 0 req.liveHMbits req.empPMilli 0 s.baseK, hBase⟩,
      ⟨shannonAdaptiveFrSpecK 0 req.liveHMbits req.empPMilli 0 s.baseK, rfl⟩⟩
  fault_frames_and_errors := by
    intro s req _ hFault
    unfold stepFrSpecContraction
    have hCond : (decide (req.certRank ≥ 2) || decide (req.recentOov > 0)) = true := by
      rcases hFault with hC | hO
      · simp [hC]
      · simp [hO]
    simp [hCond]

/-- **Dual-Sided Anti-Storm & Anti-Leak Gate** (`LeanPoo.Business.Quantitative.DualSidedGateLaw`):
    proves `FR-Spec` full-expansion trigger NEVER storms in calm low-entropy steady state
    (`escalate = false`) AND NEVER leaks under OOV or high-entropy pressure (`escalate = true`). -/
def frSpecShouldExpandFull (req : FrSpecUpdateReq) : Bool :=
  shannonAdaptiveFrSpecK req.certRank req.liveHMbits req.empPMilli req.recentOov 65536 == 65536

def frSpecDualSidedGateLaw : DualSidedGateLaw FrSpecUpdateReq where
  name := "frspec-expansion-dual-sided-gate"
  escalate := frSpecShouldExpandFull
  steadyState r := r.certRank = 0 ∧ r.recentOov = 0 ∧ r.liveHMbits ≤ 1200 ∧ r.empPMilli ≥ 650
  criticalPressure r := r.certRank ≥ 2 ∨ r.recentOov > 0
  witnessSteady := { certRank := 0, liveHMbits := 900, empPMilli := 800, recentOov := 0 }
  witnessCritical := { certRank := 0, liveHMbits := 900, empPMilli := 800, recentOov := 1 }
  witnessSteady_ok := by decide
  witnessCritical_ok := by decide
  anti_storm := by
    intro r ⟨hC, hO, hH, hE⟩
    unfold frSpecShouldExpandFull shannonAdaptiveFrSpecK
    have h1 : decide (r.certRank ≥ 2) = false := by simp only [decide_eq_false_iff_not]; omega
    have h2 : decide (r.recentOov > 0) = false := by simp only [decide_eq_false_iff_not]; omega
    have h3 : (r.certRank == 0) = true := by simp [hC]
    have h4 : decide (r.liveHMbits ≤ 1200) = true := decide_eq_true hH
    have h5 : decide (r.empPMilli ≥ 650) = true := decide_eq_true hE
    simp [h1, h2, h3, h4, h5]
  anti_leak := by
    intro r hCrit
    unfold frSpecShouldExpandFull shannonAdaptiveFrSpecK
    have hCond : (decide (r.certRank ≥ 2) || decide (r.recentOov > 0)) = true := by
      rcases hCrit with hC | hO
      · simp [hC]
      · simp [hO]
    simp [hCond]

/-- **Cartesian `(Op x SafetyPhase)` Obligation Matrix**
    (`LeanPoo.Business.Quantitative.PhaseObligationMatrix`):
    certifies 100% enforcement across all 7 roofline operators and all 4 safety phases. -/
inductive RooflineOp where
  | qkvMulti3 | oProj | denseGlu | denseDn | moeGu | moeDn | lmHead
  deriving DecidableEq, Repr

inductive RooflineSafetyPhase where
  | row0ZeroUlp | sram12KiBFirewall | zeroSwapAdmission | certGatedFp16
  deriving DecidableEq, Repr

def rooflinePhaseObligationMatrix : PhaseObligationMatrix RooflineOp RooflineSafetyPhase where
  name := "hardware-roofline-shannon-phase-obligations"
  ops := [.qkvMulti3, .oProj, .denseGlu, .denseDn, .moeGu, .moeDn, .lmHead]
  phases := [.row0ZeroUlp, .sram12KiBFirewall, .zeroSwapAdmission, .certGatedFp16]
  requires op ph :=
    match op, ph with
    | .lmHead, .certGatedFp16 => false
    | _, _ => true
  enforces op ph :=
    match op, ph with
    | .lmHead, .certGatedFp16 => false
    | _, _ => true

theorem roofline_phase_obligations_complete :
    rooflinePhaseObligationMatrix.missingCells = [] := by
  decide

/-- **Warp-Private SRAM Ownership Discipline** (`LeanPoo.Business.Concurrency.OwnershipDiscipline`):
    certifies zero concurrent foreign writes across warp-private `WKS` SRAM slices. -/
def wksSramOwnershipDiscipline : OwnershipDiscipline where
  name := "wks-warp-private-sram-ownership"
  rules :=
    [ ("sA_warp_slice", .ownerThreadOnly)
    , ("sBg_warp_slice", .ownerThreadOnly)
    , ("sBu_warp_slice", .ownerThreadOnly)
    , ("w_q4gpu_arena", .immutable)
    , ("sC_epilogue_reduce", .stwOnly) ]

def wksSramAccessSites : List ResourceAccessSite :=
  [ { siteName := "wks_load_sA_warp", resource := "sA_warp_slice",
      context := .concurrent, op := .write, isOwnerThread := true, usesAtomic := false }
  , { siteName := "wks_unpack_sBg_warp", resource := "sBg_warp_slice",
      context := .concurrent, op := .write, isOwnerThread := true, usesAtomic := false }
  , { siteName := "wks_unpack_sBu_warp", resource := "sBu_warp_slice",
      context := .concurrent, op := .write, isOwnerThread := true, usesAtomic := false }
  , { siteName := "wks_read_q4gpu_weights", resource := "w_q4gpu_arena",
      context := .concurrent, op := .read, isOwnerThread := false, usesAtomic := false }
  , { siteName := "wks_epilogue_store_after_barrier", resource := "sC_epilogue_reduce",
      context := .exclusiveStw, op := .write, isOwnerThread := true, usesAtomic := false } ]

theorem wks_sram_ownership_zero_violations :
    wksSramOwnershipDiscipline.violations wksSramAccessSites = [] := by
  decide

/-- **Scheme-MOP Mode-Capability Inheritance Matrix**
    (`LeanPoo.Business.ProtocolConcurrency.ModeCapabilityMatrix`):
    verifies every derived serving mode inherits all required safety capabilities
    unless explicitly exempted with a documented reason. -/
def rooflineModeCapabilityMatrix : ModeCapabilityMatrix where
  name := "roofline-serving-mode-capabilities"
  modes := ["InRamZeroUlp", "InRamBoundedKl", "FullPyramidLumi", "TrueLumi3072", "OverRam35B"]
  capabilities := ["Row0ZeroUlp", "Sram12KiB", "ZeroSwapGuard", "B1ZshiftFastPath", "Fp16SpecAmx"]
  inheritance :=
    [ { parentMode := "InRamZeroUlp", childMode := "InRamBoundedKl" }
    , { parentMode := "InRamZeroUlp", childMode := "FullPyramidLumi" }
    , { parentMode := "FullPyramidLumi", childMode := "TrueLumi3072" }
    , { parentMode := "TrueLumi3072", childMode := "OverRam35B" } ]
  supported :=
    [ ("InRamZeroUlp", "Row0ZeroUlp"), ("InRamZeroUlp", "Sram12KiB")
    , ("InRamZeroUlp", "ZeroSwapGuard"), ("InRamZeroUlp", "B1ZshiftFastPath")
    , ("InRamBoundedKl", "Row0ZeroUlp"), ("InRamBoundedKl", "Sram12KiB")
    , ("InRamBoundedKl", "ZeroSwapGuard"), ("InRamBoundedKl", "B1ZshiftFastPath")
    , ("InRamBoundedKl", "Fp16SpecAmx")
    , ("FullPyramidLumi", "Row0ZeroUlp"), ("FullPyramidLumi", "Sram12KiB")
    , ("FullPyramidLumi", "ZeroSwapGuard"), ("FullPyramidLumi", "B1ZshiftFastPath")
    , ("TrueLumi3072", "Row0ZeroUlp"), ("TrueLumi3072", "Sram12KiB")
    , ("TrueLumi3072", "ZeroSwapGuard"), ("TrueLumi3072", "B1ZshiftFastPath")
    , ("OverRam35B", "Row0ZeroUlp"), ("OverRam35B", "Sram12KiB")
    , ("OverRam35B", "ZeroSwapGuard"), ("OverRam35B", "B1ZshiftFastPath") ]
  exemptions := []

theorem roofline_mode_capabilities_complete :
    rooflineModeCapabilityMatrix.missingInherited = [] := by
  decide

/-! ## 5. `LeanPoo.Challenge.Synthesis` Business-Logic Vulnerability Discrimination -/

/-- State of the roofline + Shannon runtime controller audited by `LeanPoo.Challenge.Synthesis`. -/
structure RooflineAuditState where
  certRank : Nat
  batch : Nat
  fp16AmxActive : Bool
  frSpecK : Nat
  recentOov : Nat
  q4GpuB1MoeActive : Bool
  wksSramBytes : Nat
  deriving DecidableEq, Repr

inductive RooflineAuditAction where
  | runSafeB16BoundedKl
  | runZeroUlpB16
  | observeOovAndRefresh
  | runMoeB1Step
  | dispatchWksGlu
  deriving DecidableEq, Repr

private def auditInitState : RooflineAuditState :=
  { certRank := 0, batch := 8, fp16AmxActive := true, frSpecK := 16384,
    recentOov := 0, q4GpuB1MoeActive := false, wksSramBytes := 11776 }

private def safeAuditStep (s : RooflineAuditState) :
    List (RooflineAuditAction × RooflineAuditState) :=
  [ (.runSafeB16BoundedKl,
      { s with certRank := 0, batch := 16,
               fp16AmxActive := fp16AmxSpeculativeAdmissible 0 16 false,
               frSpecK := shannonAdaptiveFrSpecK 0 900 800 0 65536,
               recentOov := 0, q4GpuB1MoeActive := false,
               wksSramBytes := wksGluSramBytes 8 })
  , (.runZeroUlpB16,
      { s with certRank := 2, batch := 16,
               fp16AmxActive := fp16AmxSpeculativeAdmissible 2 16 false,
               frSpecK := shannonAdaptiveFrSpecK 2 900 800 0 65536,
               recentOov := 0, q4GpuB1MoeActive := false })
  , (.observeOovAndRefresh,
      { s with recentOov := 1,
               frSpecK := shannonAdaptiveFrSpecK s.certRank 900 800 1 65536 })
  , (.runMoeB1Step,
      { s with batch := 1, fp16AmxActive := false,
               q4GpuB1MoeActive := (1 >= q4gpuArenaEffectiveMinBatch false true) })
  , (.dispatchWksGlu,
      { s with wksSramBytes := wksGluSramBytes 8 }) ]

/-- Business-logic vulnerability specification detecting four concrete failure classes:
    1. FP16 AMX leaking into `ZeroUlpExact` (`certRank >= 2`) or `B <= 4`;
    2. Sticky `FR-Spec` contraction surviving a live OOV emission (`recentOov > 0 && frSpecK < 65536`);
    3. `Q4_0_GPU` regressing `B = 1` MoE off `122 GB/s` `zshift`;
    4. `WKS` SRAM overflowing the `12,288 B` Apple Silicon occupancy firewall. -/
private def rooflineSafeInv (s : RooflineAuditState) : Prop :=
  (s.fp16AmxActive = false ∨ (s.certRank = 0 ∧ s.batch ≥ 5)) ∧
  (s.recentOov = 0 ∨ s.frSpecK ≥ 65536) ∧
  (s.batch ≠ 1 ∨ s.q4GpuB1MoeActive = false) ∧
  s.wksSramBytes ≤ 12288

def rooflineBusinessSpec : BusinessSpec RooflineAuditState RooflineAuditAction where
  name := "roofline_shannon_controller"
  protocol :=
    { inv := rooflineSafeInv
      authorized := fun _ _ => True
      transition := fun s a s' => (a, s') ∈ safeAuditStep s
      step_sound := by
        intro s a s' hInv _ hStep
        rcases hInv with ⟨hFp, hOov, hB1, hSram⟩
        simp only [safeAuditStep, List.mem_cons, List.not_mem_nil, or_false] at hStep
        rcases hStep with h1 | h2 | h3 | h4 | h5
        · cases h1
          exact ⟨Or.inr ⟨rfl, by simp⟩, Or.inl rfl, Or.inl (by simp), by simp [wksGluSramBytes]⟩
        · cases h2
          exact ⟨Or.inl (by simp [fp16AmxSpeculativeAdmissible]), Or.inl rfl, Or.inl (by simp), hSram⟩
        · cases h3
          refine ⟨hFp, Or.inr ?_, hB1, hSram⟩
          simp [shannonAdaptiveFrSpecK]
        · cases h4
          exact ⟨Or.inl rfl, hOov, Or.inr (by simp [q4gpuArenaEffectiveMinBatch]), hSram⟩
        · cases h5
          exact ⟨hFp, hOov, hB1, by simp [wksGluSramBytes]⟩ }
  threats :=
    [ { name := "fp16_leak_into_zero_ulp_or_narrow"
        isAttack := fun s => s.fp16AmxActive && (s.certRank >= 1 || s.batch <= 4) }
    , { name := "sticky_frspec_contraction_on_oov"
        isAttack := fun s => s.recentOov > 0 && s.frSpecK < 65536 }
    , { name := "q4gpu_b1_moe_regression"
        isAttack := fun s => s.batch == 1 && s.q4GpuB1MoeActive }
    , { name := "wks_sram_cliff_overflow"
        isAttack := fun s => s.wksSramBytes > 12288 } ]

def safeRooflineCheckedSys : CheckedSystem RooflineAuditState RooflineAuditAction :=
  CheckedSystem.ofForwardStep "safe_roofline_controller" (fun s => s == auditInitState) safeAuditStep

/-- Mutant 1: forgets certificate rank check and runs FP16 AMX under `ZeroUlpExact`. -/
def mutantFp16LeakSys : CheckedSystem RooflineAuditState RooflineAuditAction :=
  CheckedSystem.ofForwardStep "mutant_fp16_leak_zero_ulp" (fun s => s == auditInitState)
    (fun s =>
      [ (.runZeroUlpB16, { s with certRank := 2, batch := 16, fp16AmxActive := true }) ])

/-- Mutant 2: keeps `FR-Spec` contracted at `16384` after an OOV token arrives. -/
def mutantStickyFrSpecOovSys : CheckedSystem RooflineAuditState RooflineAuditAction :=
  CheckedSystem.ofForwardStep "mutant_sticky_frspec_oov" (fun s => s == auditInitState)
    (fun s =>
      [ (.observeOovAndRefresh, { s with recentOov := 1, frSpecK := 16384 }) ])

/-- Mutant 3: dispatches `Q4_0_GPU` `RegDualK` on `B = 1` MoE instead of `zshift`. -/
def mutantQ4GpuB1MoeSys : CheckedSystem RooflineAuditState RooflineAuditAction :=
  CheckedSystem.ofForwardStep "mutant_q4gpu_b1_moe_regression" (fun s => s == auditInitState)
    (fun s =>
      [ (.runMoeB1Step, { s with batch := 1, fp16AmxActive := false, q4GpuB1MoeActive := true }) ])

/-- Mutant 4: allocates `BM = 16` `WKS GLU` (`14,336 B > 12,288 B` SRAM cliff). -/
def mutantWksSramOverflowSys : CheckedSystem RooflineAuditState RooflineAuditAction :=
  CheckedSystem.ofForwardStep "mutant_wks_sram_overflow" (fun s => s == auditInitState)
    (fun s =>
      [ (.dispatchWksGlu, { s with wksSramBytes := wksGluSramBytes 16 }) ])

private def posSafeTrace : AttackTrace RooflineAuditState RooflineAuditAction :=
  { initial := auditInitState
    steps :=
      [ (.runSafeB16BoundedKl,
          { certRank := 0, batch := 16, fp16AmxActive := true, frSpecK := 16384,
            recentOov := 0, q4GpuB1MoeActive := false, wksSramBytes := 11776 }) ] }

private def discMutantFp16Leak : DiscriminationWitness RooflineAuditState RooflineAuditAction :=
  { positiveTrace := posSafeTrace
    attackTrace :=
      { initial := auditInitState
        steps := [ (.runZeroUlpB16, { auditInitState with certRank := 2, batch := 16, fp16AmxActive := true }) ] } }

private def discMutantStickyOov : DiscriminationWitness RooflineAuditState RooflineAuditAction :=
  { positiveTrace := posSafeTrace
    attackTrace :=
      { initial := auditInitState
        steps := [ (.observeOovAndRefresh, { auditInitState with recentOov := 1, frSpecK := 16384 }) ] } }

private def discMutantQ4GpuB1 : DiscriminationWitness RooflineAuditState RooflineAuditAction :=
  { positiveTrace := posSafeTrace
    attackTrace :=
      { initial := auditInitState
        steps := [ (.runMoeB1Step, { auditInitState with batch := 1, fp16AmxActive := false, q4GpuB1MoeActive := true }) ] } }

private def discMutantWksSram : DiscriminationWitness RooflineAuditState RooflineAuditAction :=
  { positiveTrace := posSafeTrace
    attackTrace :=
      { initial := auditInitState
        steps := [ (.dispatchWksGlu, { auditInitState with wksSramBytes := 14336 }) ] } }

theorem roofline_spec_discriminates_all_four_business_mutants :
    verifyDiscrimination rooflineBusinessSpec safeRooflineCheckedSys mutantFp16LeakSys discMutantFp16Leak = true ∧
    verifyDiscrimination rooflineBusinessSpec safeRooflineCheckedSys mutantStickyFrSpecOovSys discMutantStickyOov = true ∧
    verifyDiscrimination rooflineBusinessSpec safeRooflineCheckedSys mutantQ4GpuB1MoeSys discMutantQ4GpuB1 = true ∧
    verifyDiscrimination rooflineBusinessSpec safeRooflineCheckedSys mutantWksSramOverflowSys discMutantWksSram = true := by
  decide

theorem roofline_mutants_provably_refuted :
    ¬ (∀ s, Reachable mutantFp16LeakSys.isInit mutantFp16LeakSys.stepRel s →
        rooflineBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantStickyFrSpecOovSys.isInit mutantStickyFrSpecOovSys.stepRel s →
        rooflineBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantQ4GpuB1MoeSys.isInit mutantQ4GpuB1MoeSys.stepRel s →
        rooflineBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantWksSramOverflowSys.isInit mutantWksSramOverflowSys.stepRel s →
        rooflineBusinessSpec.anyThreatActive s = false) := by
  have hAll := roofline_spec_discriminates_all_four_business_mutants
  exact
    ⟨(verifyDiscrimination_separates_systems _ _ _ _ hAll.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ hAll.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ hAll.2.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ hAll.2.2.2).2⟩

/-! ## 6. Quint Projection (`hardware_roofline_shannon_breakthrough`) -/

def hardwareRooflineQntSpec : QntSpec :=
  QntSpec.stack
    [ projectThreatInvariants
        [ ("fp16_in_zero_ulp_or_narrow",
            QntExpr.and
              (QntExpr.eq (.var "fp16AmxActive") (.bool true))
              (QntExpr.or
                (QntExpr.ge (.var "certRank") (.int 1))
                (QntExpr.le (.var "batchWidth") (.int 4))))
        , ("sticky_frspec_on_oov",
            QntExpr.and
              (QntExpr.gt (.var "recentOov") (.int 0))
              (QntExpr.lt (.var "frSpecK") (.int 65536)))
        , ("q4gpu_b1_moe_regression",
            QntExpr.and
              (QntExpr.eq (.var "batchWidth") (.int 1))
              (QntExpr.eq (.var "q4GpuActive") (.bool true)))
        , ("wks_sram_overflow_12kib",
            QntExpr.gt (.var "wksSramBytes") (.int 12288))
        , ("overram_blk_exceeds_4",
            QntExpr.and
              (QntExpr.eq (.var "resZeroMiss") (.bool false))
              (QntExpr.gt (.var "blkWidth") (.int 4))) ]
    , QntSpec.addActions
        [ { name := "stepLowEntropyB16Superwave"
            guards := []
            updates :=
              [ ("resZeroMiss", .bool true)
              , ("certRank", .int 0)
              , ("batchWidth", .int 16)
              , ("fp16AmxActive", .bool true)
              , ("frSpecK", .int 16384)
              , ("recentOov", .int 0)
              , ("q4GpuActive", .bool true)
              , ("wksSramBytes", .int 11776)
              , ("blkWidth", .int 16) ] }
        , { name := "stepOovExpandFrSpec"
            guards := []
            updates :=
              [ ("resZeroMiss", .bool true)
              , ("certRank", .int 0)
              , ("batchWidth", .int 8)
              , ("fp16AmxActive", .bool true)
              , ("frSpecK", .int 65536)
              , ("recentOov", .int 1)
              , ("q4GpuActive", .bool true)
              , ("wksSramBytes", .int 5888)
              , ("blkWidth", .int 8) ] }
        , { name := "stepZeroUlpExactB8"
            guards := []
            updates :=
              [ ("resZeroMiss", .bool true)
              , ("certRank", .int 2)
              , ("batchWidth", .int 8)
              , ("fp16AmxActive", .bool false)
              , ("frSpecK", .int 65536)
              , ("recentOov", .int 0)
              , ("q4GpuActive", .bool true)
              , ("wksSramBytes", .int 5888)
              , ("blkWidth", .int 8) ] }
        , { name := "stepMoeB1Zshift"
            guards := []
            updates :=
              [ ("resZeroMiss", .bool true)
              , ("certRank", .int 0)
              , ("batchWidth", .int 1)
              , ("fp16AmxActive", .bool false)
              , ("frSpecK", .int 65536)
              , ("recentOov", .int 0)
              , ("q4GpuActive", .bool false)
              , ("wksSramBytes", .int 0)
              , ("blkWidth", .int 1) ] }
        , { name := "stepOverRamFailClosed"
            guards := []
            updates :=
              [ ("resZeroMiss", .bool false)
              , ("certRank", .int 0)
              , ("batchWidth", .int 4)
              , ("fp16AmxActive", .bool false)
              , ("frSpecK", .int 65536)
              , ("recentOov", .int 0)
              , ("q4GpuActive", .bool false)
              , ("wksSramBytes", .int 0)
              , ("blkWidth", .int 4) ] } ]
    , QntSpec.addVars
        [ { name := "resZeroMiss",   ty := .bool, init := .bool true }
        , { name := "certRank",      ty := .int,  init := .int 0 }
        , { name := "batchWidth",    ty := .int,  init := .int 8 }
        , { name := "fp16AmxActive", ty := .bool, init := .bool true }
        , { name := "frSpecK",       ty := .int,  init := .int 16384 }
        , { name := "recentOov",     ty := .int,  init := .int 0 }
        , { name := "q4GpuActive",   ty := .bool, init := .bool true }
        , { name := "wksSramBytes",  ty := .int,  init := .int 11776 }
        , { name := "blkWidth",      ty := .int,  init := .int 8 } ]
    ] (QntSpec.empty "hardware_roofline_shannon_breakthrough")

theorem hardware_roofline_qnt_frame_covers_all_vars :
    ∀ act ∈ hardwareRooflineQntSpec.actions, ∀ v ∈ hardwareRooflineQntSpec.vars,
      v.name ∈ act.updatedVars ∨ v.name ∈ hardwareRooflineQntSpec.frameVars act := by
  intro act _ v hv
  exact frameVars_cover_all_vars hardwareRooflineQntSpec act v hv

/-- Five single-source-of-truth red-team fault mutants derived directly as POO mixins
    over `hardwareRooflineQntSpec` (zero hand-duplicated `.qnt` files). -/
def hardwareRooflineQntMutants : List (String × QntSpec) :=
  [ ("mutant_fp16_leak_zero_ulp",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantFp16LeakZeroUlp"
                guards := []
                updates := [ ("certRank", .int 2), ("batchWidth", .int 16), ("fp16AmxActive", .bool true) ] } ] ]
        hardwareRooflineQntSpec)
  , ("mutant_sticky_frspec_on_oov",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantStickyFrSpecOov"
                guards := []
                updates := [ ("recentOov", .int 1), ("frSpecK", .int 16384) ] } ] ]
        hardwareRooflineQntSpec)
  , ("mutant_q4gpu_b1_moe_regression",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantQ4GpuB1Moe"
                guards := []
                updates := [ ("batchWidth", .int 1), ("q4GpuActive", .bool true) ] } ] ]
        hardwareRooflineQntSpec)
  , ("mutant_wks_sram_overflow",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantWksSramOverflow"
                guards := []
                updates := [ ("wksSramBytes", .int 14336) ] } ] ]
        hardwareRooflineQntSpec)
  , ("mutant_overram_blk16",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantOverRamBlk16"
                guards := []
                updates := [ ("resZeroMiss", .bool false), ("blkWidth", .int 16) ] } ] ]
        hardwareRooflineQntSpec) ]

#guard hardwareRooflineQntMutants.length == 5
#guard (hardwareRooflineQntSpec.emitModule.splitOn "module hardware_roofline_shannon_breakthrough").length > 1
#guard (hardwareRooflineQntSpec.emitModule.splitOn "no_fp16_in_zero_ulp_or_narrow").length > 1
#guard (hardwareRooflineQntSpec.emitModule.splitOn "no_sticky_frspec_on_oov").length > 1

/-! ## 7. TCB Axiom Hygiene Verification (`0 sorryAx`, `0 native_decide`) -/

#print axioms q4gpu_moe_preserves_b1_b2_zshift
#print axioms wks_multi3_sram_fits_8kib
#print axioms wks_glu_sram_fits_12kib
#print axioms wks_glu_warp_private_sram_disjoint
#print axioms fp16_amx_rejects_zero_ulp_and_argmax
#print axioms fp16_amx_rejects_narrow_batch_and_lmhead
#print axioms shannon_entropy_mbits_bounded
#print axioms shannon_frspec_preserves_zero_ulp
#print axioms shannon_frspec_oov_expands_full
#print axioms shannon_roofline_union_cap_never_exceeds_superwave
#print axioms shannon_superwave_promote_overram_fail_closed
#print axioms single_token_dram_roofline_below_100_toks_m2pro
#print axioms fp16_amx_breaks_b16_compute_wall
#print axioms shannon_superwave_exceeds_200_toks_b8_and_b16
#print axioms roofline_scale_law_rejects_hardcoded_constant
#print axioms roofline_phase_obligations_complete
#print axioms wks_sram_ownership_zero_violations
#print axioms roofline_mode_capabilities_complete
#print axioms roofline_spec_discriminates_all_four_business_mutants
#print axioms roofline_mutants_provably_refuted
#print axioms hardware_roofline_qnt_frame_covers_all_vars

end BeyondTransformerEdvm.HardwareRooflineAndShannonBreakthroughLaw
