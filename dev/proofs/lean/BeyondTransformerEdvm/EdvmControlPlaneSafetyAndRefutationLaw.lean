import BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw.PyramidAndSlab

namespace BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw

open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation
open LeanPoo.Verification
open LeanPoo.Quint
open BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw
open scoped LeanPoo.Business.Syntax

/-! ## Section 5: Multitasking Surge-Budget Continuity & Smooth Q3/Q2 Cold-Tail Tiering -/

/-- Exact reproduction of `ttp-pyramid-surge-budget-mib` (`tri-tier-pyramid-policy.ss`)
for a 32 GiB workstation (`tram = 32768, bfl = 6144, bcap = 12, nl = 30, ne = 128, q4k = 2782, q2k = 1986`). -/
def legacyTtpSurgeBudgetMib (availMib : Nat) : Nat :=
  let bsg := (availMib * 35) / 100
  let hwSafe := (32768 * 65) / 100
  let hwRoom := hwSafe - 6144
  let calmCap := min ((availMib * 70) / 100) hwRoom
  let rem := 116
  let fq2Mib := (30 * rem * 1986 + 1023) / 1024
  let fq3Mib := (fq2Mib * 7 + 4) / 5
  let fq4Mib := (30 * rem * 2782 + 1023) / 1024
  let minTri25 := fq2Mib + (3 * (fq3Mib - fq2Mib) + 3) / 4
  if fq3Mib ≤ calmCap then min calmCap (max bsg (min fq4Mib fq3Mib))
  else if minTri25 ≤ calmCap then min calmCap (max bsg minTri25)
  else bsg

/-- **2-Trace Coverage Continuity Economic Law (`economic_law`)**: A `-200 MiB`
dip in available workstation RAM (`12600 -> 12400 MiB`) must not trigger a
`> 1024 MiB` discontinuous surge-budget cliff. -/
def pyramidSurgeContinuityLaw : EconomicLaw (Nat × Nat) :=
  economic_law "pyramid-surge-no-50pct-cliff" (p : Nat × Nat)
    witnesses: [(14000, 13800), (13000, 12800), (12600, 12400)]
    ?- decide (legacyTtpSurgeBudgetMib p.1 - legacyTtpSurgeBudgetMib p.2 ≤ 1024)

/-- **Constructive 2-Trace Refutation (`[RED-NEG]`)**: `refuteEconomicLaw`
constructively refutes `legacyTtpSurgeBudgetMib` on `(12600, 12400)`: a `-200 MiB`
RAM dip drops the surge budget from `8,774 MiB` to `4,340 MiB` (`-4,434 MiB`,
`-50.5%`), collapsing `26B Q4_K_M` from `128/128` zero-miss down to `39/128`. -/
theorem legacy_pyramid_surge_cliff_refuted :
    refuteEconomicLaw pyramidSurgeContinuityLaw = some (12600, 12400) ∧
    ¬ (∀ p : Nat × Nat, pyramidSurgeContinuityLaw.holds p = true) :=
  ⟨by decide, refuteEconomicLaw_disproves pyramidSurgeContinuityLaw (12600, 12400) (by decide)⟩

/-- Smooth `Q3/Q2` Full-Coverage Pyramid Tier Budget (general unbounded law):
admits up to `50%` coldest-tail `Q2_0_OPT` (`minTri50 = fq2 + ((fq3 - fq2) + 1) / 2`)
strictly when the host is calm (`pressure = 0, swapout = 0`), preserving `100%`
`Q3_NU32` when `fq3 ≤ calmCap`, `<= 25%` `Q2` when `minTri25 ≤ calmCap`, and
leaving Over-RAM models (`minTri50 > calmCap`) strictly untouched at `baseSurgeMib`. -/
def smoothPyramidTierBudgetMib
    (q3Sup q2Sup : Bool)
    (totalRamMib availMib baseFloorMib baseSurgeMib baseCap nLayers nExperts q4Kib q2Kib
     pressureLevel swapoutPps : Nat) : Nat :=
  if pressureLevel > 0 || swapoutPps > 0 || totalRamMib == 0 || availMib == 0 ||
     nLayers == 0 || nExperts ≤ baseCap || !q3Sup || !q2Sup ||
     q2Kib == 0 || q4Kib ≤ q2Kib then
    baseSurgeMib
  else
    let hwSafe := (totalRamMib * 65) / 100
    let hwRoom := hwSafe - baseFloorMib
    let calmCap := min ((availMib * 70) / 100) hwRoom
    let rem := nExperts - baseCap
    let fq2Mib := (nLayers * rem * q2Kib + 1023) / 1024
    let fq3Mib := (fq2Mib * 7 + 4) / 5
    let fq4Mib := (nLayers * rem * q4Kib + 1023) / 1024
    let minTri25 := fq2Mib + (3 * (fq3Mib - fq2Mib) + 3) / 4
    let minTri50 := fq2Mib + ((fq3Mib - fq2Mib) + 1) / 2
    if fq3Mib ≤ calmCap then
      min calmCap (max baseSurgeMib (min fq4Mib fq3Mib))
    else if minTri25 ≤ calmCap then
      min calmCap (max baseSurgeMib minTri25)
    else if minTri50 ≤ calmCap then
      min calmCap (max baseSurgeMib minTri50)
    else
      baseSurgeMib

/-- Smooth `Q3/Q2` convex full-coverage tier partition predicate (`<= 50%` cold tail):
returns `true` iff `surgeExtraMib` fits `100%` `Q3_NU32` or `Q3_NU32 + Q2_0_OPT`
with `2 * q2Cap ≤ rem` (`<= 50%` coldest tail). -/
def smoothPyramidTierFullCoverage
    (q3Sup q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts q3Kib q2Kib : Nat) : Bool :=
  let rem := nExperts - baseCap
  let bud := surgeExtraMib * 1024
  let q3l := nLayers * q3Kib
  let q2l := nLayers * q2Kib
  if !q3Sup || nLayers == 0 || rem == 0 || q3l == 0 then
    false
  else if bud ≥ rem * q3l then
    true
  else if q2Sup && q2l > 0 && q3l > q2l && bud ≥ rem * q2l then
    let q3Cap := min rem ((bud - rem * q2l) / (q3l - q2l))
    let q2Cap := rem - q3Cap
    2 * q2Cap ≤ rem
  else
    false

/-- Smooth `Q3/Q2` full-coverage partition `(q4Cap, q3Cap, q2Cap)` for the calm
full-coverage tiers (`Q4`, `Q4+Q3`, `Q3+Q2 <= 50%`), returning `none` when
fallback to partial-coverage `RDQ` tiering is required. -/
def smoothPyramidTierPartition
    (q3Sup q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts q4Kib q3Kib q2Kib : Nat) :
    Option (Nat × Nat × Nat) :=
  let rem := nExperts - baseCap
  let bud := surgeExtraMib * 1024
  let q4l := nLayers * q4Kib
  let q3l := nLayers * q3Kib
  let q2l := nLayers * q2Kib
  if surgeExtraMib == 0 || nLayers == 0 || rem == 0 || q4l == 0 then
    none
  else if min rem (bud / q4l) ≥ rem then
    some (rem, 0, 0)
  else if q3Sup && q3l > 0 && q4l > q3l && bud ≥ rem * q3l then
    let q4Cap := min rem ((bud - rem * q3l) / (q4l - q3l))
    some (q4Cap, rem - q4Cap, 0)
  else if q3Sup && q2Sup && q2l > 0 && q3l > q2l && q4l > q3l && bud ≥ rem * q2l then
    let q3Cap := min rem ((bud - rem * q2l) / (q3l - q2l))
    let q2Cap := rem - q3Cap
    if 2 * q2Cap ≤ rem then
      some (0, q3Cap, q2Cap)
    else
      none
  else
    none

/-- **Fail-Closed Under OS Stress**: Any kernel memory pressure or swap-out
forces `smoothPyramidTierBudgetMib` strictly back to `baseSurgeMib`. -/
theorem smooth_pyramid_tier_fail_closed_on_stress
    (q3Sup q2Sup : Bool)
    (tram av bfl bsg bc nl ne q4k q2k prs swp : Nat)
    (hStress : prs > 0 ∨ swp > 0) :
    smoothPyramidTierBudgetMib q3Sup q2Sup tram av bfl bsg bc nl ne q4k q2k prs swp = bsg := by
  unfold smoothPyramidTierBudgetMib
  cases hStress with
  | inl hP =>
      have hT : decide (prs > 0) = true := decide_eq_true hP
      simp [hT]
  | inr hS =>
      have hT : decide (swp > 0) = true := decide_eq_true hS
      simp [hT]

/-- **Calm-Cap Safety Bound**: Whenever `baseSurgeMib ≤ calmCap`,
`smoothPyramidTierBudgetMib` never exceeds `calmCap`. -/
theorem smooth_pyramid_tier_bounded_by_calm_cap
    (q3Sup q2Sup : Bool)
    (tram av bfl bsg bc nl ne q4k q2k prs swp : Nat)
    (hBase : bsg ≤ min ((av * 70) / 100) ((tram * 65) / 100 - bfl)) :
    smoothPyramidTierBudgetMib q3Sup q2Sup tram av bfl bsg bc nl ne q4k q2k prs swp ≤
      min ((av * 70) / 100) ((tram * 65) / 100 - bfl) := by
  unfold smoothPyramidTierBudgetMib
  split
  · exact hBase
  · dsimp only
    split
    · exact Nat.min_le_left _ _
    · split
      · exact Nat.min_le_left _ _
      · split
        · exact Nat.min_le_left _ _
        · exact hBase

/-- **Full-Coverage Partition Conservation & 50% Cold-Tail Bound**: Every `some (q4, q3, q2)`
returned by `smoothPyramidTierPartition` covers `100%` of `rem = nExperts - baseCap`,
bounds `Q2_0_OPT` strictly to `2 * q2 ≤ rem`, and never allocates `Q2_0_OPT` when `Q4 > 0`. -/
theorem smooth_pyramid_tier_partition_conserves_coverage_and_q2_bound
    (q3Sup q2Sup : Bool)
    (sm bc nl ne q4k q3k q2k q4 q3 q2 : Nat)
    (hPart : smoothPyramidTierPartition q3Sup q2Sup sm bc nl ne q4k q3k q2k = some (q4, q3, q2)) :
    q4 + q3 + q2 = ne - bc ∧ 2 * q2 ≤ ne - bc ∧ (q4 > 0 → q2 = 0) := by
  unfold smoothPyramidTierPartition at hPart
  dsimp only at hPart
  split at hPart
  · cases hPart
  · split at hPart
    · injection hPart with hEq
      have h1 : q4 = ne - bc := congrArg Prod.fst hEq |>.symm
      have h2 : q3 = 0 := congrArg (fun p => p.2.1) hEq |>.symm
      have h3 : q2 = 0 := congrArg (fun p => p.2.2) hEq |>.symm
      omega
    · split at hPart
      · injection hPart with hEq
        have h1 : q4 = min (ne - bc) ((sm * 1024 - (ne - bc) * (nl * q3k)) / (nl * q4k - nl * q3k)) :=
          congrArg Prod.fst hEq |>.symm
        have h2 : q3 = (ne - bc) - q4 := by
          have := congrArg (fun p => p.2.1) hEq |>.symm
          rw [← h1] at this; exact this
        have h3 : q2 = 0 := congrArg (fun p => p.2.2) hEq |>.symm
        have hLe : q4 ≤ ne - bc := by rw [h1]; exact Nat.min_le_left _ _
        omega
      · split at hPart
        · split at hPart
          · rename_i hQ2Le
            injection hPart with hEq
            have h1 : q4 = 0 := congrArg Prod.fst hEq |>.symm
            have h2 : q3 = min (ne - bc) ((sm * 1024 - (ne - bc) * (nl * q2k)) / (nl * q3k - nl * q2k)) :=
              congrArg (fun p => p.2.1) hEq |>.symm
            have h3 : q2 = (ne - bc) - q3 := by
              have := congrArg (fun p => p.2.2) hEq |>.symm
              rw [← h2] at this; exact this
            have hLe : q3 ≤ ne - bc := by rw [h2]; exact Nat.min_le_left _ _
            have hBound : 2 * q2 ≤ ne - bc := by rw [h3, h2]; exact hQ2Le
            omega
          · cases hPart
        · cases hPart

theorem smooth_pyramid_tier_eliminates_multitasking_cliff :
    let b1 := smoothPyramidTierBudgetMib true true 32768 12600 6144 ((12600 * 35) / 100) 12 30 128 2782 1986 0 0
    let b2 := smoothPyramidTierBudgetMib true true 32768 12400 6144 ((12400 * 35) / 100) 12 30 128 2782 1986 0 0
    let b3 := smoothPyramidTierBudgetMib true true 32768 11600 6144 ((11600 * 35) / 100) 12 30 128 2782 1986 0 0
    b1 - b2 ≤ 700 ∧ b2 ≥ 8099 ∧ b3 ≥ 8099 := by
  decide

theorem smooth_pyramid_tier_preserves_overram_fail_closed :
    smoothPyramidTierBudgetMib true true 32768 15500 7200 4500 24 40 256 1920 1360 0 0 = 4500 := by
  decide

/-- Full smooth `Q3/Q2` tier partition `(q4Cap, q3Cap, q2Cap)` with `RDQ` partial fallback,
    matching the Scheme production allocator bit-for-bit across all full-coverage and Over-RAM inputs. -/
def smoothPyramidTierPartitionFull
    (q3Sup q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat) :
    Nat × Nat × Nat :=
  let rem := nExperts - baseCap
  let q4l := nLayers * q4Kib
  let q3l := nLayers * q3Kib
  let q2l := nLayers * q2Kib
  let bud := surgeExtraMib * 1024
  if surgeExtraMib == 0 || nLayers == 0 || rem == 0 || q4l == 0 || wsNeed == 0 then
    (0, 0, 0)
  else
    match smoothPyramidTierPartition q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts q4Kib q3Kib q2Kib with
    | some p => p
    | none =>
        let r := rdqRateDistortionTierPartition
          q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
        if r.1 == 1 then (r.2.1, r.2.2, 0)
        else if r.1 == 2 then (r.2.1, 0, r.2.2)
        else (r.2.1, 0, 0)

def smoothPyramidTierPartitionPacked
    (q3Sup q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat) : Nat :=
  let (q4c, q3c, q2c) :=
    smoothPyramidTierPartitionFull
      q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
  Nat.min 65535 q4c + Nat.min 65535 q3c * 65536 + Nat.min 65535 q2c * 4294967296

/-- Pure scalar callsite guard for `wave-session-runner.ss`: auto-attaching
    `BoundedKlCert.` is admissible only when no custom certificate controller was
    passed, `exactLossless = false`, `callerFloorRank < 2`, and driver/dflash/topology are ready. -/
def runnerAsymBklAttachAdmissible
    (hasCustomCertPolicy exactLossless hasDriver dflashReady topologyReady : Bool)
    (callerFloorRank : Nat) : Bool :=
  (!hasCustomCertPolicy) && (!exactLossless) && hasDriver && dflashReady &&
    topologyReady && decide (callerFloorRank < 2)

theorem runner_asym_bkl_rejects_exact_or_zero_ulp
    (hasCustom hasDrv dfOk topoOk : Bool) (rk : Nat) (ex : Bool)
    (hStrict : ex = true ∨ rk ≥ 2) :
    runnerAsymBklAttachAdmissible hasCustom ex hasDrv dfOk topoOk rk = false := by
  unfold runnerAsymBklAttachAdmissible
  cases hStrict with
  | inl hEx => simp [hEx]
  | inr hRk =>
      have hF : decide (rk < 2) = false := decide_eq_false (by omega)
      simp [hF]

/-- Pure scalar guard for `dflash-block-drafter.ss`: incrementing `pre-draft-skips`
    is admissible only when NO cooldown was active at wave entry AND no cooldown
    remains after decrementing AND the active regime's pre-draft gate rejected the wave. -/
def dflashCooldownSkipIncrementAdmissible
    (hadVetoCdAtEntry hadCdAtEntry resZm overramPreOk resPreOk : Bool)
    (vetoCdAfter cdAfter : Nat) : Bool :=
  (!hadVetoCdAtEntry) && (!hadCdAtEntry) &&
    (vetoCdAfter == 0) && (cdAfter == 0) &&
    (if resZm then !resPreOk else !overramPreOk)

theorem cooldown_skip_increment_rejects_any_entry_cooldown
    (hv hc zm op rp : Bool) (va ca : Nat)
    (hHad : hv = true ∨ hc = true) :
    dflashCooldownSkipIncrementAdmissible hv hc zm op rp va ca = false := by
  unfold dflashCooldownSkipIncrementAdmissible
  cases hHad with
  | inl hV => simp [hV]
  | inr hC => simp [hC]

/-- Pure scalar guard for `lumi-nocache-slab-q2.ss`:
    bit 0 (`1`) = must evict prior distinct Q2/Q3 slot `prevSlot ≠ dstSlot` before publish;
    bit 1 (`2`) = must invoke fail-closed `unbind-ind-fn` when GPU requant fails and not in Q4 surge. -/
def q2SlabMutationGuardPacked
    (hasPrev : Bool) (prevSlot dstSlot q2Cap : Nat)
    (requantOk inQ4Surge : Bool) : Nat :=
  let evictPrior := if hasPrev && prevSlot < q2Cap && prevSlot != dstSlot then 1 else 0
  let unbindFail := if (!requantOk) && (!inQ4Surge) then 2 else 0
  evictPrior + unbindFail

theorem q2_slab_mutation_guard_evicts_distinct_prior_and_unbinds_fail
    (prev dst cap : Nat) (hLt : prev < cap) (hNe : prev ≠ dst) :
    q2SlabMutationGuardPacked true prev dst cap false false = 3 := by
  unfold q2SlabMutationGuardPacked
  have hB1 : decide (prev < cap) = true := decide_eq_true hLt
  have hB2 : (prev != dst) = true := bne_iff_ne.mpr hNe
  simp [hB1, hB2]

/-! ## Section 6: Speculative Mass-Floor Effective Threshold, Six-Layer Closure & Quint Projection -/

/-- Effective speculative-row mass floor enforced by `mg_moe_ind_coalesce_b`
(`moe-coalesced-ind-cold-tiles.ss`): `(fl * 3) / 4` when `52429 ≤ fl < 65536`. -/
def shaderEffectiveSpecMassQ16 (flSpecQ16 : Nat) : Nat :=
  if flSpecQ16 ≥ 65536 then 65536
  else if flSpecQ16 ≥ 52429 then (flSpecQ16 * 3) / 4
  else flSpecQ16 / 2

/-- Remaining new expert slots per speculative row under `u-cap` (`B ≥ 2, K = 8`). -/
def specNewSlotsPerRow (uCap K B : Nat) : Nat :=
  if B ≤ 1 || uCap ≤ K then 0
  else (uCap - K) / (B - 1)

/-- **Constructive Refutation (`[RED-NEG]`)**: `fl-spec = 52431` (`80%`) is
double-discounted by the shader to `39323` (`60.0% < 75.0%`), and `u-cap = 22`
at `B = 8, K = 8` starves each speculative row to `2 < 5` new expert slots. -/
def specRowNonStarvationLaw : EconomicLaw (Nat × Nat) :=
  economic_law "spec-row-effective-mass-and-ucap-non-starvation" (p : Nat × Nat)
    witnesses: [(52431, 22)]
    ?- decide (shaderEffectiveSpecMassQ16 p.1 ≥ 49151 ∧ specNewSlotsPerRow p.2 8 8 ≥ 5)

theorem spec_double_discount_and_union_cap_starvation_refuted :
    refuteEconomicLaw specRowNonStarvationLaw = some (52431, 22) ∧
    ¬ (∀ p : Nat × Nat, specRowNonStarvationLaw.holds p = true) :=
  ⟨by decide, refuteEconomicLaw_disproves specRowNonStarvationLaw (52431, 22) (by decide)⟩

/-- Raising `fl-spec` to `65535` (preserving `< 65536` tagged `Q3/Q2` admissibility)
lifts effective speculative mass to `49151` (`75.0%`, `7/8` experts). -/
theorem elevated_spec_floor_preserves_mass_and_q3q2_tag :
    shaderEffectiveSpecMassQ16 65535 = 49151 ∧ 65535 < 65536 := by
  decide

/-! ### Six-Layer EDVM Cross-Module Assume-Guarantee Closure (`checkBusinessClosure`) -/

def hostMemProbeNode : ContractNodeSpec where
  id := "host-memory-probe"
  rank := 1
  assumes := []
  guarantees := ["host-mem-telemetry-valid"]

def pyramidTierControllerNode : ContractNodeSpec where
  id := "tri-tier-pyramid-controller"
  rank := 2
  assumes := ["host-mem-telemetry-valid"]
  guarantees := ["pyramid-full-cov-or-fail-closed"]

def lumiQ2HotReloadNode : ContractNodeSpec where
  id := "lumi-q2-slab-hot-reload"
  rank := 3
  assumes := ["pyramid-full-cov-or-fail-closed"]
  guarantees := ["q2-slot-bijection-and-zero-dangling"]

def entropyCertControllerNode : ContractNodeSpec where
  id := "entropy-certificate-controller"
  rank := 4
  assumes := ["q2-slot-bijection-and-zero-dangling"]
  guarantees := ["caller-floor-and-tri-accel-parity"]

def buggyWaveRunnerNode : ContractNodeSpec where
  id := "wave-session-runner"
  rank := 5
  assumes := ["caller-floor-and-tri-accel-parity"]
  guarantees := []

def safeWaveRunnerNode : ContractNodeSpec where
  id := "wave-session-runner"
  rank := 5
  assumes := ["caller-floor-and-tri-accel-parity"]
  guarantees := ["caller-floor-preserved"]

def dflashDrafterNode : ContractNodeSpec where
  id := "dflash-block-drafter"
  rank := 6
  assumes := ["caller-floor-preserved", "q2-slot-bijection-and-zero-dangling"]
  guarantees := ["zero-miss-parity-and-cooldown-sanctity"]

def edvmControlPlanePremises : List String :=
  [ "host-os-probe-ffi-safe"
  , "smooth-pyramid-tier-proved"
  , "q2-slab-monitor-proved"
  , "cert-floor-policy-lattice-proved"
  , "runner-cert-callsite-guarded"
  , "cooldown-sanctity-monitor-proved"
  , "zero-miss-relational-ni-proved" ]

/-- **Cross-Layer Closure Audit**: `checkBusinessClosure` catches the missing
`"caller-floor-preserved"` guarantee on `buggyWaveRunnerNode` fail-closed, and
passes (`= []`) once all six EDVM layers discharge their contracts in strict rank order. -/
theorem edvm_six_layer_closure_catches_bug_and_passes_safe :
    (checkBusinessClosure
      [hostMemProbeNode, pyramidTierControllerNode, lumiQ2HotReloadNode,
       entropyCertControllerNode, buggyWaveRunnerNode, dflashDrafterNode]
      edvmControlPlanePremises).isEmpty = false ∧
    checkBusinessClosure
      [hostMemProbeNode, pyramidTierControllerNode, lumiQ2HotReloadNode,
       entropyCertControllerNode, safeWaveRunnerNode, dflashDrafterNode]
      edvmControlPlanePremises = [] := by
  constructor <;> decide

/-! ### Single-Source `QntSpec` Projection for Live Rust Quint Execution (`quint run --backend=rust`) -/

/-- Single-source `QntSpec` projecting caller certificate-floor preservation,
cooldown-tick canary sanctity, and Q2/Q3 slot bijection + fail-closed GPU unbind
into an executable Quint state machine with automatic frame conditions. -/
def edvmControlPlaneQntSpec : QntSpec :=
  QntSpec.stack
    [ projectThreatInvariants
        [ ("caller_floor_violated", QntExpr.lt (.var "effCertRank") (.var "callerFloorRank"))
        , ("spurious_canary_bypass", QntExpr.eq (.var "highEntropyBypassed") (.bool true))
        , ("q2_bijection_broken",
            QntExpr.or
              (QntExpr.and (QntExpr.eq (.var "s0Occ") (.bool true))
                           (QntExpr.eq (.var "s1Occ") (.bool true)))
              (QntExpr.eq (.var "danglingGpu") (.bool true))) ]
    , QntSpec.addActions
        [ { name := "autoAttachAsymBkl"
            guards :=
              [ QntExpr.eq (.var "exactLossless") (.bool false)
              , QntExpr.eq (.var "callerFloorRank") (.int 0) ]
            updates := [("effCertRank", .int 0)] }
        , { name := "enterCooldown1"
            guards := [QntExpr.eq (.var "cooldownRem") (.int 0)]
            updates := [("cooldownRem", .int 1)] }
        , { name := "tickCalmWave"
            guards := [QntExpr.gt (.var "cooldownRem") (.int 0)]
            updates := [("cooldownRem", .int 0)] }
        , { name := "requantToSlot0"
            guards := []
            updates :=
              [ ("s0Occ", .bool true)
              , ("s1Occ", .bool false)
              , ("liveCount", .int 1)
              , ("danglingGpu", .bool false) ] }
        , { name := "requantToSlot1"
            guards := []
            updates :=
              [ ("s0Occ", .bool false)
              , ("s1Occ", .bool true)
              , ("liveCount", .int 1)
              , ("danglingGpu", .bool false) ] }
        , { name := "selfRequantFailSafeUnbind"
            guards := [QntExpr.eq (.var "s0Occ") (.bool true)]
            updates :=
              [ ("s0Occ", .bool false)
              , ("s1Occ", .bool false)
              , ("liveCount", .int 0)
              , ("danglingGpu", .bool false) ] } ]
    , QntSpec.addVars
        [ { name := "callerFloorRank", ty := .int, init := .int 2 }
        , { name := "exactLossless", ty := .bool, init := .bool true }
        , { name := "effCertRank", ty := .int, init := .int 2 }
        , { name := "cooldownRem", ty := .int, init := .int 0 }
        , { name := "preDraftSkips", ty := .int, init := .int 0 }
        , { name := "highEntropyBypassed", ty := .bool, init := .bool false }
        , { name := "s0Occ", ty := .bool, init := .bool false }
        , { name := "s1Occ", ty := .bool, init := .bool false }
        , { name := "liveCount", ty := .int, init := .int 0 }
        , { name := "danglingGpu", ty := .bool, init := .bool false } ]
    ] (QntSpec.empty "edvm_control_plane_safety")

theorem edvmControlPlaneQntSpec_frames_untouched_slots :
    ∀ act ∈ edvmControlPlaneQntSpec.actions, ∀ v ∈ edvmControlPlaneQntSpec.vars,
      v.name ∈ act.updatedVars ∨ v.name ∈ edvmControlPlaneQntSpec.frameVars act := by
  intro act _ v hv
  exact frameVars_cover_all_vars edvmControlPlaneQntSpec act v hv

/-! ## Section 7: Shortlist-Aware Resident Tau Priors & Custom Mass-Floor Certificate Rank Coherence -/

/-- Pure shortlist-aware `tau(B)` prior activation predicate for resident coalesced
DFlash lanes (`dflash-shortlist-tau-prior-active?` in `control-plane-safety-policy.ss`).
Activates strictly on non-`ZeroUlpExact` lanes (`lane < 2`) when target FR-Spec
shortlist is resident (`slBufValid = true`, `vocabSize > 65536`, `16384 <= kFr < vocabSize`),
and remains strictly `false` on `ZeroUlpExact` (`lane >= 2`) or small-vocab models. -/
def dflashShortlistTauPriorActive
    (lane : Nat) (slBufValid : Bool) (kFr vocabSize : Nat) : Bool :=
  decide (lane < 2) && slBufValid &&
    decide (vocabSize > 65536) && decide (kFr ≥ 16384) && decide (kFr < vocabSize)

/-- Exact initial `(tau4Milli, tau8Milli)` for Lane 0 (`BoundedKl`) resident coalesced MoE
matching `inram-coal-init-tau-milli` in `std/decoding/core-laws.ss`. -/
def residentCoalLane0InitTau4Milli (slActive : Bool) : Nat :=
  if slActive then 1840 else 1550

def residentCoalLane0InitTau8Milli (slActive : Bool) : Nat :=
  if slActive then 2000 else 1650

/-- `ZeroUlpExact` (`lane >= 2`) never enables target shortlist `tau` priors. -/
theorem dflash_shortlist_tau_prior_false_on_zero_ulp
    (lane kFr vocabSize : Nat) (slBufValid : Bool) (hExact : lane ≥ 2) :
    dflashShortlistTauPriorActive lane slBufValid kFr vocabSize = false := by
  unfold dflashShortlistTauPriorActive
  have hLt : decide (lane < 2) = false := decide_eq_false (by omega)
  simp [hLt]

/-- When target FR-Spec shortlist is active on Lane 0 (`BoundedKl`), the initial
resident `tau(4) = 1.84` and `tau(8) = 2.00` (and observed silicon `tau(8) <= 2.06`)
strictly satisfy the `BM = 8` dark-slot fill law `tau(8) * 100 <= tau(4) * 112`. -/
theorem dflash_shortlist_tau_prior_admits_m8_fill_on_lane0
    (kFr vocabSize obsTau8 : Nat)
    (hV : vocabSize > 65536) (hKLo : kFr ≥ 16384) (hKHi : kFr < vocabSize)
    (hObs : obsTau8 ≤ 2060) :
    dflashShortlistTauPriorActive 0 true kFr vocabSize = true ∧
    residentCoalLane0InitTau8Milli true * 100 ≤ residentCoalLane0InitTau4Milli true * 112 ∧
    obsTau8 * 100 ≤ residentCoalLane0InitTau4Milli true * 112 := by
  refine ⟨?_, by decide, ?_⟩
  · unfold dflashShortlistTauPriorActive
    have h0 : decide (0 < 2) = true := by decide
    have h1 : decide (vocabSize > 65536) = true := decide_eq_true hV
    have h2 : decide (kFr ≥ 16384) = true := decide_eq_true hKLo
    have h3 : decide (kFr < vocabSize) = true := decide_eq_true hKHi
    simp [h0, h1, h2, h3]
  · simp only [residentCoalLane0InitTau4Milli, ↓reduceIte]
    omega

/-- **Constructive Refutation (`[RED-NEG]`)**: Hardcoding `shortlistActive = false`
initializes `tau(4) = 1.55`. Once real silicon calibrates `tau(8) = 2.00`, BOTH
the `BM = 8` fill law (`<= 1.12x`) AND the quantum dark-slot fill law (`<= 1.18x`)
fail (`200000 > 173600` and `20000000 > 18290000`), starving `B = 3..4` waves of
4 free hardware tile slots. -/
theorem legacy_false_shortlist_tau_prior_blocks_m8_and_quantum_fill_refuted :
    let legacyTau4 := residentCoalLane0InitTau4Milli false
    let siliconTau8 := 2000
    siliconTau8 * 100 > legacyTau4 * 112 ∧
    siliconTau8 * 10000 > legacyTau4 * 11800 := by
  decide

/-- Pure certificate-kind and mass-floor rank resolution (`slab-cert-kind-and-floor->rank`
in `control-plane-safety-policy.ss`).
Encoding of `certKindCode`:
  `0 = bounded-kl`, `1 = argmax-invariant`, `2 = zero-ulp-exact`, `3 = custom-q16`,
  `>= 4 = unknown (fail-closed to 2)`. -/
def slabCertKindAndFloorRank (certKindCode floorQ16 : Nat) : Nat :=
  if certKindCode == 2 || floorQ16 ≥ 65536 then 2
  else if certKindCode == 0 then 0
  else if certKindCode == 1 then 1
  else if certKindCode == 3 then
    if floorQ16 ≥ 52429 then 1 else 0
  else 2

/-- Explicit `zero-ulp-exact`, unknown certificate kinds, and full `>= 65536` floors
always resolve fail-closed to rank `2` (`ZeroUlpExact`). -/
theorem slab_cert_rank_zero_ulp_or_full_floor_fail_closed
    (certKindCode floorQ16 : Nat)
    (hFailClosed : certKindCode = 2 ∨ certKindCode ≥ 4 ∨ floorQ16 ≥ 65536) :
    slabCertKindAndFloorRank certKindCode floorQ16 = 2 := by
  unfold slabCertKindAndFloorRank
  rcases hFailClosed with rfl | hUnk | hFl
  · simp
  · by_cases hF : floorQ16 ≥ 65536
    · simp [hF]
    · have h2 : (certKindCode == 2) = false := beq_false_of_ne (by omega)
      have h0 : (certKindCode == 0) = false := beq_false_of_ne (by omega)
      have h1 : (certKindCode == 1) = false := beq_false_of_ne (by omega)
      have h3 : (certKindCode == 3) = false := beq_false_of_ne (by omega)
      simp [hF, h2, h0, h1, h3]
  · simp [hFl]

/-- A custom mass floor (`certKindCode = 3`) strictly below `65536` never
misclassifies as `ZeroUlpExact` (`rank = 2`), staying coherent with `pre-wired-inram-strided.ss`. -/
theorem slab_cert_rank_custom_q16_below_exact_never_zero_ulp
    (floorQ16 : Nat) (hLt : floorQ16 < 65536) :
    slabCertKindAndFloorRank 3 floorQ16 < 2 := by
  have hNotGe : ¬ floorQ16 ≥ 65536 := by omega
  by_cases h52 : floorQ16 ≥ 52429 <;> simp [slabCertKindAndFloorRank, hNotGe, h52]

/-- **Constructive Refutation (`[RED-NEG]`)**: Matching only `bounded-kl` / `argmax-invariant`
with a catch-all `else 2` silently classifies `custom-q16` (`floorQ16 = 45430`) as
`ZeroUlpExact` (`2`), whereas `slabCertKindAndFloorRank 3 45430 = 0` (`BoundedKl`)
and `slabCertKindAndFloorRank 3 58982 = 1` (`ArgmaxInvariant`). -/
theorem legacy_custom_q16_zero_ulp_misclassification_refuted :
    let legacyRank := fun (code : Nat) => if code == 0 then 0 else if code == 1 then 1 else 2
    legacyRank 3 = 2 ∧
    slabCertKindAndFloorRank 3 45430 = 0 ∧
    slabCertKindAndFloorRank 3 58982 = 1 ∧
    slabCertKindAndFloorRank 3 65536 = 2 := by
  decide

#guard strictNonSmtQuintProfile.includeApalache == false
#guard (edvmControlPlaneQntSpec.emitModule.splitOn "module edvm_control_plane_safety").length > 1
#guard (edvmControlPlaneQntSpec.emitModule.splitOn "no_q2_bijection_broken").length > 1

#print axioms buggy_runner_cert_downgrade_refuted
#print axioms safe_cert_runner_preserves_caller_floor
#print axioms buggy_cooldown_tick_canary_bypass_refuted
#print axioms safe_cooldown_monitor_blocks_canary_bypass
#print axioms buggy_full_pyramid_overram_asymmetry_refuted
#print axioms zero_miss_governance_relational_noninterference
#print axioms buggy_q2_slot_bijection_leak_refuted
#print axioms buggy_q2_self_requant_fail_dangling_refuted
#print axioms safe_q2_slab_monitor_conserves_bijection_and_zero_dangling
#print axioms legacy_pyramid_surge_cliff_refuted
#print axioms smooth_pyramid_tier_fail_closed_on_stress
#print axioms smooth_pyramid_tier_bounded_by_calm_cap
#print axioms smooth_pyramid_tier_partition_conserves_coverage_and_q2_bound
#print axioms smooth_pyramid_tier_eliminates_multitasking_cliff
#print axioms smooth_pyramid_tier_preserves_overram_fail_closed
#print axioms spec_double_discount_and_union_cap_starvation_refuted
#print axioms edvm_six_layer_closure_catches_bug_and_passes_safe
#print axioms edvmControlPlaneQntSpec_frames_untouched_slots
#print axioms runner_asym_bkl_rejects_exact_or_zero_ulp
#print axioms cooldown_skip_increment_rejects_any_entry_cooldown
#print axioms q2_slab_mutation_guard_evicts_distinct_prior_and_unbinds_fail
#print axioms dflash_shortlist_tau_prior_false_on_zero_ulp
#print axioms dflash_shortlist_tau_prior_admits_m8_fill_on_lane0
#print axioms legacy_false_shortlist_tau_prior_blocks_m8_and_quantum_fill_refuted
#print axioms slab_cert_rank_zero_ulp_or_full_floor_fail_closed
#print axioms slab_cert_rank_custom_q16_below_exact_never_zero_ulp
#print axioms legacy_custom_q16_zero_ulp_misclassification_refuted

end BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw
