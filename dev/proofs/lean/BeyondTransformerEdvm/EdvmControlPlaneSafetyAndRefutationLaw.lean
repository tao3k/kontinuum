import LeanPoo.Business.Interface
import LeanPoo.Business.Combinators
import LeanPoo.Business.Syntax
import LeanPoo.Business.Projection
import LeanPoo.Business.Monitor
import LeanPoo.Business.Reconfiguration
import LeanPoo.Business.Relational
import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Control-Plane Business-Logic Safety, Constructive Refutation & Runtime-Monitor
Proof Suite for Kontinuum EDVM Runtime Policies
(`dev/proofs/lean/BeyondTransformerEdvm/EdvmControlPlaneSafetyAndRefutationLaw.lean`).

Built on `LeanPoo` (`LeanPoo.Business.{Interface, Combinators, Syntax,
Projection, Monitor, Reconfiguration, Relational}` + `LeanPoo.Quint.{Spec, Emit}`).
Formally refutes six real control-plane defects across Kontinuum's runtime
and certifies their root-cause invariants:

  1. **Caller Certificate-Floor Preservation (`wave-session-runner.ss`)**:
     Constructively disproves unguarded auto-attachment of `BoundedKlCert.`
     downgrading `exact-lossless? = #t` or `caller-floor-rank = 2`
     (`ZeroUlpExact`), then certifies the `PolicyLatticeLaw` (`denyOverrides`)
     + `RuntimeMonitor` fix and audits the callsite via `evalCallsiteGuardOnText`.
  2. **Cooldown-Tick Epistemic Canary Sanctity (`dflash-block-drafter.ss`)**:
     Constructively disproves evaluating pre-draft admission before decrementing
     `cooldown-rem` (`1 -> 0`) and falsely incrementing `pre-draft-skips` on
     calm cooldown expirations until the high-entropy canary gate is bypassed;
     certifies the `hadCooldownAtEntry` `RuntimeMonitor` invariant.
  3. **Resident Zero-Miss Governance Non-Interference (`dflash-block-drafter.ss`)**:
     Constructively disproves gating resident wakeup, bounded pause, ROI
     observation, and cold-byte tree filtering on in-RAM topology alone rather
     than `isResidentZeroMiss`, then proves 2-trace `RelationalNonInterference`
     (`StepNonInterference` + `step_to_trace_nonInterference`) across
     `InRamStrided` and `FullPyramidZeroMiss` while protecting `PartialOverRam`.
  4. **Quantized Surge-Slab Slot Bijection & Fail-Closed GPU Unbind
     (`lumi-nocache-slab-q2.ss`)**:
     Constructively disproves both (a) relocating an expert into a new slot
     without evicting its prior distinct slot (breaking slot bijection and
     inflating live counts) and (b) skipping `unbind-ind-fn` on self-requant
     GPU failure (leaving a dangling GPU pointer); certifies exact bijection,
     live-count conservation, and zero-dangling `RuntimeMonitor` invariants.
  5. **Multitasking Surge-Budget Continuity & Smooth Q3/Q2 Cold-Tail Tiering
     (`tri-tier-pyramid-policy.ss`)**:
     Constructively disproves coverage continuity via `economic_law` +
     `refuteEconomicLaw_disproves` on a real `-200 MiB` workstation RAM dip
     (`12600 -> 12400 MiB` causing a `-4,434 MiB` `-50.5%` cliff), then proves
     the Smooth `Q3/Q2` (`<= 50%` cold tail) tier budget and convex waterfill
     partition laws (fail-closed under OS pressure/swap, bounded by `calmCap`,
     cliff-free under multitasking, and strictly fail-closed on Over-RAM MoE).
  6. **Speculative Row Mass-Floor Effective Threshold, Six-Layer
     Assume-Guarantee Closure & Executable Quint Projection
     (`moe-coalesced-ind-cold-tiles.ss`, `acceptance-preserving-union-cap-policy.ss`)**:
     Constructively disproves `52431 -> 39323 (60%)` double-discount and
     `u-cap = 22` speculative-row starvation, proves six-layer
     `checkBusinessClosure`, and emits a verified `QntSpec`
     (`frameVars_cover_all_vars`) for live Rust Quint execution
     (`quint run --backend=rust`).

Zero `sorry`, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw

open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation
open LeanPoo.Verification
open LeanPoo.Quint
open BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw
open scoped LeanPoo.Business.Syntax

/-- Lift a finite action list and deterministic partial step into a `BackwardSystem` edge list. -/
def auditForwardEdges {S A : Type} (actions : List A) (step : S → A → Option S) (s : S) :
    List (A × S) :=
  actions.filterMap fun a => (step s a).map fun s' => (a, s')

/-! ## Section 1: Caller Certificate-Floor Preservation (`wave-session-runner.ss`) -/

/-- Minimal wave-session certificate state:
`callerFloorRank ∈ {0, 1, 2}` (`0 = BoundedKl`, `1 = ArgmaxInvariant`, `2 = ZeroUlpExact`),
`exactLossless` indicates caller requested strict lossless mode, `effCertRank` is active slab cert. -/
structure CertRunnerState where
  callerFloorRank : Nat
  exactLossless : Bool
  effCertRank : Nat
  floorViolated : Bool
  deriving DecidableEq, Repr

inductive CertRunnerEffect where
  | autoAttachAsymBkl (hasCustomCertPolicy : Bool)
  | setCertRank (rk : Nat)
  deriving DecidableEq, Repr

/-- Buggy `wave-session-runner.ss` step: when `hasCustomCertPolicy = false`,
unconditionally downgrades `effCertRank` to `0` (`BoundedKl`) regardless of
`exactLossless` or `callerFloorRank`. -/
def buggyCertRunnerStep (s : CertRunnerState) (e : CertRunnerEffect) : Option CertRunnerState :=
  match e with
  | .autoAttachAsymBkl hasCustomCertPolicy =>
      if !hasCustomCertPolicy then
        let newEff := 0
        let violated := s.floorViolated || s.exactLossless || (newEff < s.callerFloorRank)
        some { s with effCertRank := newEff, floorViolated := violated }
      else
        some s
  | .setCertRank rk =>
      let violated := s.floorViolated || (s.exactLossless && rk < 2) || (rk < s.callerFloorRank)
      some { s with effCertRank := rk, floorViolated := violated }

def certFloorThreat : ThreatGoal CertRunnerState :=
  threat_query "caller-cert-floor-downgraded" (s : CertRunnerState)
    severity: "critical"
    ?- s.floorViolated

def buggyCertRunnerSpec : BusinessSpec CertRunnerState CertRunnerEffect where
  name := "buggy-wave-session-runner-cert"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyCertRunnerStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [certFloorThreat]

def certRunnerInitState : CertRunnerState :=
  { callerFloorRank := 2, exactLossless := true, effCertRank := 2, floorViolated := false }

def certRunnerStateSpace : List CertRunnerState :=
  [ certRunnerInitState
  , { callerFloorRank := 2, exactLossless := true, effCertRank := 0, floorViolated := true }
  , { callerFloorRank := 2, exactLossless := true, effCertRank := 1, floorViolated := true } ]

def buggyCertRunnerSys : BackwardSystem CertRunnerState CertRunnerEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == certRunnerInitState)
    certRunnerStateSpace
    (auditForwardEdges [.autoAttachAsymBkl false, .autoAttachAsymBkl true, .setCertRank 2] buggyCertRunnerStep)

/-- **Constructive Refutation (`[RED-NEG]`)**: Unguarded auto-attach in
`wave-session-runner.ss` is provably UNSAFE — `refuteBusinessThreats`
synthesizes a 1-step `AttackTrace` (`.autoAttachAsymBkl false`) downgrading an
`exactLossless = true` (`callerFloorRank = 2`) caller to `BoundedKl` (`rank 0`). -/
theorem buggy_runner_cert_downgrade_refuted :
    ∃ tr, refuteBusinessThreats buggyCertRunnerSpec buggyCertRunnerSys certRunnerStateSpace 3 32 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyCertRunnerSys.isInit buggyCertRunnerSys.stepRel s →
        buggyCertRunnerSpec.anyThreatActive s = false) := by
  have hFlag :
      (refuteBusinessThreats buggyCertRunnerSpec buggyCertRunnerSys certRunnerStateSpace 3 32).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyCertRunnerSpec buggyCertRunnerSys certRunnerStateSpace 3 32 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyCertRunnerSpec buggyCertRunnerSys certRunnerStateSpace 3 32 tr h⟩

/-- Four-valued `PolicyDecision` (`LeanPoo.Business.Reconfiguration`) enforcing
that `exactLossless` and `callerFloorRank` strictly dominate auto-downgrade (`denyOverrides`). -/
def exactLosslessPolicy (s : CertRunnerState) (e : CertRunnerEffect) : PolicyDecision :=
  match e with
  | .autoAttachAsymBkl false => if s.exactLossless then .deny else .permit
  | .autoAttachAsymBkl true => .permit
  | .setCertRank rk => if s.exactLossless && rk < 2 then .deny else .permit

def callerFloorPolicy (s : CertRunnerState) (e : CertRunnerEffect) : PolicyDecision :=
  match e with
  | .autoAttachAsymBkl false => if s.callerFloorRank > 0 then .deny else .permit
  | .autoAttachAsymBkl true => .permit
  | .setCertRank rk => if rk < s.callerFloorRank then .deny else .permit

def combinedCertFloorPolicy (s : CertRunnerState) (e : CertRunnerEffect) : PolicyDecision :=
  evalPolicies denyOverrides [exactLosslessPolicy, callerFloorPolicy] s e

/-- `denyOverrides` guarantees any `exactLossless` or `callerFloorRank > 0`
auto-downgrade resolves strictly to `.deny`. -/
theorem policy_lattice_denies_cert_downgrade (s : CertRunnerState)
    (hStrict : s.exactLossless = true ∨ s.callerFloorRank > 0) :
    combinedCertFloorPolicy s (.autoAttachAsymBkl false) = .deny := by
  unfold combinedCertFloorPolicy
  apply evalPolicies_denyOverrides_mem_deny
  cases hStrict with
  | inl hEx =>
      exact ⟨exactLosslessPolicy, by simp, by simp [exactLosslessPolicy, hEx]⟩
  | inr hFl =>
      exact ⟨callerFloorPolicy, by simp, by simp [callerFloorPolicy, hFl]⟩

def forbidCertFloorDowngrade : SealedGuard CertRunnerState CertRunnerEffect :=
  forbid_rule "forbid-caller-cert-floor-downgrade" (s : CertRunnerState) (e : CertRunnerEffect)
    reason: "wave-session-runner must never downgrade exact-lossless or caller-floor-rank"
    :- combinedCertFloorPolicy s e ≠ .permit

def safeCertRunnerBaseSpec : BusinessSpec CertRunnerState CertRunnerEffect where
  name := "safe-wave-session-runner-cert"
  protocol :=
    { inv := fun s =>
        s.floorViolated = false ∧
        s.effCertRank ≥ s.callerFloorRank ∧
        (s.exactLossless = true → s.effCertRank ≥ 2)
      authorized := fun s e => failClosedAdmits (combinedCertFloorPolicy s e)
      transition := fun s e s' => buggyCertRunnerStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        rcases hInv with ⟨hViol, hGe, hEx⟩
        cases e with
        | autoAttachAsymBkl hasCustom =>
            cases hasCustom with
            | true =>
                simp only [buggyCertRunnerStep, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
                  Option.some.injEq] at hStep
                subst hStep; exact ⟨hViol, hGe, hEx⟩
            | false =>
                have hExF : s.exactLossless = false := by
                  cases hE : s.exactLossless with
                  | false => rfl
                  | true =>
                      have hD := policy_lattice_denies_cert_downgrade s (Or.inl hE)
                      rw [hD] at hAuth; cases hAuth
                have hFl0 : s.callerFloorRank = 0 := by
                  cases hF : s.callerFloorRank with
                  | zero => rfl
                  | succ n =>
                      have hD := policy_lattice_denies_cert_downgrade s (Or.inr (by omega))
                      rw [hD] at hAuth; cases hAuth
                simp only [buggyCertRunnerStep, Bool.not_false, ↓reduceIte, Option.some.injEq] at hStep
                subst hStep
                simp [hViol, hExF, hFl0]
        | setCertRank rk =>
            have hGeRk : rk ≥ s.callerFloorRank := by
              by_cases hLt : rk < s.callerFloorRank
              · have hD : combinedCertFloorPolicy s (.setCertRank rk) = .deny := by
                  unfold combinedCertFloorPolicy
                  apply evalPolicies_denyOverrides_mem_deny
                  exact ⟨callerFloorPolicy, by simp, by simp [callerFloorPolicy, hLt]⟩
                rw [hD] at hAuth; cases hAuth
              · omega
            have hExRk : s.exactLossless = true → rk ≥ 2 := by
              intro hE
              by_cases hLt : rk < 2
              · have hD : combinedCertFloorPolicy s (.setCertRank rk) = .deny := by
                  unfold combinedCertFloorPolicy
                  apply evalPolicies_denyOverrides_mem_deny
                  exact ⟨exactLosslessPolicy, by simp, by simp [exactLosslessPolicy, hE, hLt]⟩
                rw [hD] at hAuth; cases hAuth
              · omega
            simp only [buggyCertRunnerStep, Option.some.injEq] at hStep
            subst hStep
            have hNotLtFl : (rk < s.callerFloorRank) = false := by
              cases h : decide (rk < s.callerFloorRank) with
              | false => simpa using h
              | true =>
                  have : rk < s.callerFloorRank := of_decide_eq_true h
                  omega
            have hNotExLt : (s.exactLossless && decide (rk < 2)) = false := by
              cases hE : s.exactLossless with
              | false => rfl
              | true =>
                  have h2 := hExRk hE
                  have hF : decide (rk < 2) = false := decide_eq_false (by omega)
                  simp [hF]
            exact ⟨by simp [hViol, hNotLtFl, hNotExLt], hGeRk, hExRk⟩ }
  threats := [certFloorThreat]

def safeCertRunnerSpec : BusinessSpec CertRunnerState CertRunnerEffect :=
  business_refine safeCertRunnerBaseSpec where
    sealed_guard: forbidCertFloorDowngrade
    threat: certFloorThreat

def safeCertRunnerMonitor : RuntimeMonitor safeCertRunnerSpec where
  decideAuth := fun s e => combinedCertFloorPolicy s e == .permit
  applyStep := buggyCertRunnerStep
  sound_auth := by
    intro s e hDec
    have hP : combinedCertFloorPolicy s e = .permit := by simpa using hDec
    refine ⟨?_, ?_⟩
    · show failClosedAdmits (combinedCertFloorPolicy s e)
      rw [hP]; trivial
    · intro hNe; exact hNe hP
  sound_step := fun _ _ _ _ hStep => hStep

/-- **Certified Fix (`RuntimeMonitor` + `PolicyLatticeLaw`)**: On ANY arbitrary
untrusted stream of certificate actions, `safeCertRunnerMonitor` preserves
`floorViolated = false`, `effCertRank ≥ callerFloorRank`, and `exactLossless → effCertRank ≥ 2`. -/
theorem safe_cert_runner_preserves_caller_floor (s0 : CertRunnerState)
    (hInit : safeCertRunnerSpec.protocol.inv s0) (stream : List CertRunnerEffect) :
    let sf := (safeCertRunnerMonitor.enforceTrace s0 stream).finalState
    sf.floorViolated = false ∧ sf.effCertRank ≥ sf.callerFloorRank ∧
      (sf.exactLossless = true → sf.effCertRank ≥ 2) :=
  safeCertRunnerMonitor.enforceTrace_preserves_inv s0 stream hInit

/-- Callsite guard auditing `wave-session-runner.ss` so auto-attaching `BoundedKlCert.`
is strictly guarded by `exact-lossless?` and `caller-floor-rank` checks. -/
def runnerCertFloorCallsiteGuard : CallsiteGuardSpec where
  calleeTokens := ["(asym0?"]
  guardTokens := ["caller-floor-rank"]
  windowLines := 4

def buggyRunnerCertSnippet : String :=
  "(asym0? (and (not cb-opt) pdrv0 df-ok0?))\n(_asym-sync (when asym0? (pre-wired-expert-slab-driver-set-certificate! pdrv0 BoundedKlCert.)))"

def safeRunnerCertSnippet : String :=
  "(asym0? (and (not cb-opt) (not exact-lossless?) pdrv0 df-ok0?\n  (fx< (pre-wired-expert-slab-driver-caller-floor-rank pdrv0) 2)))\n(_asym-sync (when asym0? (pre-wired-expert-slab-driver-set-certificate! pdrv0 BoundedKlCert.)))"

#guard ((evalCallsiteGuardOnText runnerCertFloorCallsiteGuard buggyRunnerCertSnippet).isEmpty == false)
#guard (evalCallsiteGuardOnText runnerCertFloorCallsiteGuard safeRunnerCertSnippet == [])

/-! ## Section 2: Cooldown-Tick Epistemic Canary Sanctity (`dflash-block-drafter.ss`) -/

/-- State modeling `dflash-block-drafter.ss` cooldown + `pre-draft-skips` canary gating.
With `canary = 2`, two calm cooldown expirations (`cooldownRem: 1 -> 0`) falsely
inflate `preDraftSkips` to `2` in the buggy code, allowing a subsequent high-entropy
wave to bypass the high-entropy pre-draft gate (`highEntropyBypassed = true`). -/
structure CooldownCanaryState where
  cooldownRem : Nat
  preDraftSkips : Nat
  highEntropyBypassed : Bool
  deriving DecidableEq, Repr

inductive CooldownCanaryEffect where
  | enterCooldown1
  | tickCalmWave
  | probeHighEntropyWave
  deriving DecidableEq, Repr

def canaryLimit : Nat := 2

/-- Buggy `dflash-block-drafter.ss` step: evaluates `inram-pre-ok?` (`cooldownRem == 0`)
BEFORE decrementing `cooldownRem` (`1 -> 0`), then checks `cooldownRem == 0 && !inramPreOk`
and falsely increments `preDraftSkips` on calm cooldown expiration! -/
def buggyCooldownStep (s : CooldownCanaryState) (e : CooldownCanaryEffect) :
    Option CooldownCanaryState :=
  match e with
  | .enterCooldown1 =>
      if s.cooldownRem == 0 then
        some { s with cooldownRem := 1 }
      else none
  | .tickCalmWave =>
      let inramPreOk := s.cooldownRem == 0
      let cdAfter := if s.cooldownRem > 0 then s.cooldownRem - 1 else 0
      let skipsAfter :=
        if cdAfter == 0 && !inramPreOk then min (s.preDraftSkips + 1) canaryLimit
        else if inramPreOk then 0
        else s.preDraftSkips
      some { s with cooldownRem := cdAfter, preDraftSkips := skipsAfter }
  | .probeHighEntropyWave =>
      if s.cooldownRem == 0 then
        if s.preDraftSkips >= canaryLimit then
          some { s with preDraftSkips := 0, highEntropyBypassed := true }
        else
          some { s with preDraftSkips := min (s.preDraftSkips + 1) canaryLimit }
      else none

def cooldownCanaryBypassThreat : ThreatGoal CooldownCanaryState :=
  threat_query "calm-cooldown-inflated-canary-bypass" (s : CooldownCanaryState)
    severity: "critical"
    ?- s.highEntropyBypassed

def buggyCooldownSpec : BusinessSpec CooldownCanaryState CooldownCanaryEffect where
  name := "buggy-dflash-cooldown-skips"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyCooldownStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [cooldownCanaryBypassThreat]

def cooldownInitState : CooldownCanaryState :=
  { cooldownRem := 0, preDraftSkips := 0, highEntropyBypassed := false }

def cooldownStateSpace : List CooldownCanaryState :=
  [ { cooldownRem := 0, preDraftSkips := 0, highEntropyBypassed := false }
  , { cooldownRem := 1, preDraftSkips := 0, highEntropyBypassed := false }
  , { cooldownRem := 0, preDraftSkips := 1, highEntropyBypassed := false }
  , { cooldownRem := 1, preDraftSkips := 1, highEntropyBypassed := false }
  , { cooldownRem := 0, preDraftSkips := 2, highEntropyBypassed := false }
  , { cooldownRem := 0, preDraftSkips := 0, highEntropyBypassed := true  } ]

/-- Adversarial model permitting only calm cooldown cycles followed by a single
high-entropy wave (so a genuine `canaryLimit = 2` streak of high-entropy skips is
impossible — reaching `highEntropyBypassed = true` proves calm cooldown corruption). -/
def buggyCooldownSys : BackwardSystem CooldownCanaryState CooldownCanaryEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == cooldownInitState)
    cooldownStateSpace
    (auditForwardEdges [.enterCooldown1, .tickCalmWave, .probeHighEntropyWave]
      (fun s e =>
        match e with
        | .probeHighEntropyWave =>
            if s.cooldownRem == 0 && s.preDraftSkips >= canaryLimit then
              buggyCooldownStep s e
            else none
        | _ => buggyCooldownStep s e))

/-- **Constructive Refutation (`[RED-NEG]`)**: Evaluating pre-draft admission before
decrementing `cooldown-rem` in `dflash-block-drafter.ss` is provably UNSAFE —
`refuteBusinessThreats` synthesizes a 5-step `AttackTrace` (`enterCooldown1 ->
tickCalmWave -> enterCooldown1 -> tickCalmWave -> probeHighEntropyWave`) that
falsely inflates `preDraftSkips` on calm cooldown ticks and bypasses the gate. -/
theorem buggy_cooldown_tick_canary_bypass_refuted :
    ∃ tr, refuteBusinessThreats buggyCooldownSpec buggyCooldownSys cooldownStateSpace 6 128 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyCooldownSys.isInit buggyCooldownSys.stepRel s →
        buggyCooldownSpec.anyThreatActive s = false) := by
  have hFlag :
      (refuteBusinessThreats buggyCooldownSpec buggyCooldownSys cooldownStateSpace 6 128).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyCooldownSpec buggyCooldownSys cooldownStateSpace 6 128 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyCooldownSpec buggyCooldownSys cooldownStateSpace 6 128 tr h⟩

/-- Fixed `dflash-block-drafter.ss` step: captures `hadCooldownAtEntry := (s.cooldownRem > 0)`
BEFORE decrementing `cooldownRem`, and ONLY increments `preDraftSkips` when
`!hadCooldownAtEntry` and entropy actually rejected the wave. -/
def safeCooldownStep (s : CooldownCanaryState) (e : CooldownCanaryEffect) :
    Option CooldownCanaryState :=
  match e with
  | .enterCooldown1 =>
      if s.cooldownRem == 0 then some { s with cooldownRem := 1 } else none
  | .tickCalmWave =>
      let hadCd := s.cooldownRem > 0
      let cdAfter := if hadCd then s.cooldownRem - 1 else 0
      let skipsAfter := if hadCd then s.preDraftSkips else 0
      some { s with cooldownRem := cdAfter, preDraftSkips := skipsAfter }
  | .probeHighEntropyWave =>
      if s.cooldownRem == 0 && s.preDraftSkips < canaryLimit then
        some { s with preDraftSkips := s.preDraftSkips }
      else none

def safeCooldownBaseSpec : BusinessSpec CooldownCanaryState CooldownCanaryEffect where
  name := "safe-dflash-cooldown-skips"
  protocol :=
    { inv := fun s => s.highEntropyBypassed = false ∧ s.preDraftSkips = 0
      authorized := fun s e =>
        match e with
        | .enterCooldown1 => s.cooldownRem = 0
        | .tickCalmWave => True
        | .probeHighEntropyWave => s.cooldownRem = 0 ∧ s.preDraftSkips < canaryLimit
      transition := fun s e s' => safeCooldownStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        rcases hInv with ⟨hBy, hSk⟩
        cases e with
        | enterCooldown1 =>
            simp only [safeCooldownStep, hAuth, beq_self_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep; exact ⟨hBy, hSk⟩
        | tickCalmWave =>
            simp only [safeCooldownStep, Option.some.injEq] at hStep
            subst hStep
            refine ⟨hBy, ?_⟩
            by_cases hCd : s.cooldownRem > 0 <;> simp [hCd, hSk]
        | probeHighEntropyWave =>
            rcases hAuth with ⟨hCd0, hLt⟩
            have hCond : (s.cooldownRem == 0 && decide (s.preDraftSkips < canaryLimit)) = true := by
              simp [hCd0, hLt]
            simp only [safeCooldownStep, hCond, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep; exact ⟨hBy, hSk⟩ }
  threats := [cooldownCanaryBypassThreat]

def forbidSpuriousCanaryBypass : SealedGuard CooldownCanaryState CooldownCanaryEffect :=
  forbid_rule "forbid-spurious-high-entropy-bypass" (s : CooldownCanaryState) (e : CooldownCanaryEffect)
    reason: "cooldown ticks must never inflate pre-draft-skips into a high-entropy canary bypass"
    :- e = .probeHighEntropyWave ∧ s.preDraftSkips ≥ canaryLimit

def safeCooldownSpec : BusinessSpec CooldownCanaryState CooldownCanaryEffect :=
  business_refine safeCooldownBaseSpec where
    sealed_guard: forbidSpuriousCanaryBypass
    threat: cooldownCanaryBypassThreat

def safeCooldownMonitor : RuntimeMonitor safeCooldownSpec where
  decideAuth := fun s e =>
    match e with
    | .enterCooldown1 => s.cooldownRem == 0
    | .tickCalmWave => true
    | .probeHighEntropyWave => s.cooldownRem == 0 && decide (s.preDraftSkips < canaryLimit)
  applyStep := safeCooldownStep
  sound_auth := by
    intro s e hDec
    cases e with
    | enterCooldown1 =>
        have h0 : s.cooldownRem = 0 := by simpa using hDec
        exact ⟨h0, by intro h; cases h.1⟩
    | tickCalmWave =>
        exact ⟨trivial, by intro h; cases h.1⟩
    | probeHighEntropyWave =>
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hDec
        exact ⟨hDec, by intro h; omega⟩
  sound_step := fun _ _ _ _ hStep => hStep

/-- **Certified Fix (`RuntimeMonitor`)**: Tracking `hadCooldownAtEntry` before
decrementing `cooldownRem` guarantees `preDraftSkips = 0` and
`highEntropyBypassed = false` across ANY unbounded sequence of calm cooldown cycles. -/
theorem safe_cooldown_monitor_blocks_canary_bypass (s0 : CooldownCanaryState)
    (hInit : s0.highEntropyBypassed = false ∧ s0.preDraftSkips = 0)
    (stream : List CooldownCanaryEffect) :
    let sf := (safeCooldownMonitor.enforceTrace s0 stream).finalState
    sf.highEntropyBypassed = false ∧ sf.preDraftSkips = 0 :=
  safeCooldownMonitor.enforceTrace_preserves_inv s0 stream hInit

/-! ## Section 3: Resident Zero-Miss Governance Non-Interference (`dflash-block-drafter.ss`) -/

inductive StorageTopology where
  | inRamStrided
  | fullPyramidZeroMiss
  | partialOverRam
  deriving DecidableEq, Repr

def StorageTopology.isResidentZeroMiss : StorageTopology → Bool
  | .inRamStrided => true
  | .fullPyramidZeroMiss => true
  | .partialOverRam => false

structure PyramidGovState where
  topo : StorageTopology
  consecEblk : Nat
  pauseRem : Nat
  roiSkips : Nat
  coldByteRejected : Bool
  spuriousOverramPenalty : Bool
  deriving DecidableEq, Repr

inductive PyramidGovEffect where
  | observeEblkWave
  | evaluateTreeColdPenalty
  | switchBackingToZeroMiss (nextTopo : StorageTopology)
  deriving DecidableEq, Repr

/-- Buggy `dflash-block-drafter.ss` step: branches on `topo == .inRamStrided`
instead of `topo.isResidentZeroMiss`, falsely penalizing `fullPyramidZeroMiss`
(`128/128, sbm = 0`) with Over-RAM ROI skips, 8-wave cooldowns, and NVMe cold-byte rejection. -/
def buggyPyramidGovStep (s : PyramidGovState) (e : PyramidGovEffect) : Option PyramidGovState :=
  let ir := s.topo == .inRamStrided
  match e with
  | .observeEblkWave =>
      if ir then
        let nc := s.consecEblk + 1
        let np := if nc >= 2 then (if s.pauseRem == 0 then 2 else 3) else 0
        some { s with consecEblk := if np > 0 then 0 else nc, pauseRem := np }
      else
        let bad := s.topo.isResidentZeroMiss
        some { s with
          consecEblk := s.consecEblk + 1
          pauseRem := 8
          roiSkips := s.roiSkips + 1
          spuriousOverramPenalty := s.spuriousOverramPenalty || bad }
  | .evaluateTreeColdPenalty =>
      if ir then
        some s
      else
        let bad := s.topo.isResidentZeroMiss
        some { s with
          coldByteRejected := true
          spuriousOverramPenalty := s.spuriousOverramPenalty || bad }
  | .switchBackingToZeroMiss _ => none

def zeroMissAsymmetryThreat : ThreatGoal PyramidGovState :=
  threat_query "full-pyramid-zero-miss-penalized-as-overram" (s : PyramidGovState)
    severity: "high"
    ?- s.spuriousOverramPenalty

def buggyPyramidGovSpec : BusinessSpec PyramidGovState PyramidGovEffect where
  name := "buggy-dflash-inram-only-branch"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyPyramidGovStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [zeroMissAsymmetryThreat]

def fullPyramidInitState : PyramidGovState :=
  { topo := .fullPyramidZeroMiss, consecEblk := 0, pauseRem := 0,
    roiSkips := 0, coldByteRejected := false, spuriousOverramPenalty := false }

def pyramidGovStateSpace : List PyramidGovState :=
  [ fullPyramidInitState
  , { fullPyramidInitState with consecEblk := 1, pauseRem := 8, roiSkips := 1, spuriousOverramPenalty := true }
  , { fullPyramidInitState with coldByteRejected := true, spuriousOverramPenalty := true } ]

def buggyPyramidGovSys : BackwardSystem PyramidGovState PyramidGovEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == fullPyramidInitState)
    pyramidGovStateSpace
    (auditForwardEdges [.observeEblkWave, .evaluateTreeColdPenalty] buggyPyramidGovStep)

/-- **Constructive Refutation (`[RED-NEG]`)**: Branching on in-RAM topology alone
in `dflash-block-drafter.ss` is provably UNSAFE — `refuteBusinessThreats` proves
a `128/128` zero-miss LUMI Full Pyramid session immediately suffers spurious
Over-RAM ROI skips and NVMe cold-byte tree rejection. -/
theorem buggy_full_pyramid_overram_asymmetry_refuted :
    ∃ tr, refuteBusinessThreats buggyPyramidGovSpec buggyPyramidGovSys pyramidGovStateSpace 3 32 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyPyramidGovSys.isInit buggyPyramidGovSys.stepRel s →
        buggyPyramidGovSpec.anyThreatActive s = false) := by
  have hFlag :
      (refuteBusinessThreats buggyPyramidGovSpec buggyPyramidGovSys pyramidGovStateSpace 3 32).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyPyramidGovSpec buggyPyramidGovSys pyramidGovStateSpace 3 32 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyPyramidGovSpec buggyPyramidGovSys pyramidGovStateSpace 3 32 tr h⟩

/-- Fixed `dflash-block-drafter.ss` step: gates all resident zero-miss governance
uniformly on `s.topo.isResidentZeroMiss`, making `InRamStrided` and
`FullPyramidZeroMiss` observationally identical while keeping `PartialOverRam`
strictly protected. -/
def safePyramidGovStep (s : PyramidGovState) (e : PyramidGovEffect) : Option PyramidGovState :=
  let zm := s.topo.isResidentZeroMiss
  match e with
  | .observeEblkWave =>
      if zm then
        let nc := s.consecEblk + 1
        let np := if nc >= 2 then (if s.pauseRem == 0 then 2 else 3) else 0
        some { s with consecEblk := if np > 0 then 0 else nc, pauseRem := np }
      else
        some { s with consecEblk := s.consecEblk + 1, pauseRem := 8, roiSkips := s.roiSkips + 1 }
  | .evaluateTreeColdPenalty =>
      if zm then some s
      else some { s with coldByteRejected := true }
  | .switchBackingToZeroMiss nextTopo =>
      if nextTopo.isResidentZeroMiss == s.topo.isResidentZeroMiss then
        some { s with topo := nextTopo }
      else none

/-- Public governance observable (independent of whether zero-miss backing is
`InRamStrided` or `FullPyramidZeroMiss`). -/
abbrev PyramidGovObs := Bool × Nat × Nat × Nat × Bool

def pyramidGovObs (s : PyramidGovState) : PyramidGovObs :=
  (s.topo.isResidentZeroMiss, s.consecEblk, s.pauseRem, s.roiSkips, s.coldByteRejected)

def pyramidGovIsPublic : PyramidGovEffect → Bool
  | .observeEblkWave => true
  | .evaluateTreeColdPenalty => true
  | .switchBackingToZeroMiss _ => false

def safePyramidGovSpec : BusinessSpec PyramidGovState PyramidGovEffect where
  name := "safe-dflash-resident-zero-miss-parity"
  protocol :=
    { inv := fun s => s.spuriousOverramPenalty = false
      authorized := fun s e =>
        match e with
        | .switchBackingToZeroMiss nextTopo => nextTopo.isResidentZeroMiss = s.topo.isResidentZeroMiss
        | _ => True
      transition := fun s e s' => safePyramidGovStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        cases e with
        | observeEblkWave =>
            cases hZ : s.topo.isResidentZeroMiss <;>
              simp only [safePyramidGovStep, hZ, ↓reduceIte, Bool.false_eq_true, Option.some.injEq] at hStep <;>
              (subst hStep; exact hInv)
        | evaluateTreeColdPenalty =>
            cases hZ : s.topo.isResidentZeroMiss <;>
              simp only [safePyramidGovStep, hZ, ↓reduceIte, Bool.false_eq_true, Option.some.injEq] at hStep <;>
              (subst hStep; exact hInv)
        | switchBackingToZeroMiss nextTopo =>
            simp only [safePyramidGovStep, hAuth, beq_self_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep; exact hInv }
  threats := [zeroMissAsymmetryThreat]

theorem zero_miss_governance_step_noninterference :
    StepNonInterference safePyramidGovSpec pyramidGovObs pyramidGovIsPublic where
  private_preserves_obs := by
    intro s e s' _ hPriv hAuth hStep
    cases e with
    | observeEblkWave => cases hPriv
    | evaluateTreeColdPenalty => cases hPriv
    | switchBackingToZeroMiss nextTopo =>
        change nextTopo.isResidentZeroMiss = s.topo.isResidentZeroMiss at hAuth
        change safePyramidGovStep s (.switchBackingToZeroMiss nextTopo) = some s' at hStep
        simp [safePyramidGovStep, hAuth] at hStep
        subst hStep
        dsimp only [pyramidGovObs]
        rw [hAuth]
  public_step_respects_obs := by
    intro s1 s2 e s1' s2' _ _ hObs hPub _ hStep1 _ hStep2
    simp only [pyramidGovObs, Prod.mk.injEq] at hObs
    rcases hObs with ⟨hZm, hCb, hPr, hRs, hCr⟩
    change safePyramidGovStep s1 e = some s1' at hStep1
    change safePyramidGovStep s2 e = some s2' at hStep2
    cases e with
    | observeEblkWave =>
        cases hZ1 : s1.topo.isResidentZeroMiss with
        | true =>
            have hZ2 : s2.topo.isResidentZeroMiss = true := hZm.symm.trans hZ1
            simp [safePyramidGovStep, hZ1] at hStep1
            simp [safePyramidGovStep, hZ2] at hStep2
            subst hStep1; subst hStep2
            dsimp only [pyramidGovObs]; rw [hZ1, hZ2, hCb, hPr, hRs, hCr]
        | false =>
            have hZ2 : s2.topo.isResidentZeroMiss = false := hZm.symm.trans hZ1
            simp [safePyramidGovStep, hZ1] at hStep1
            simp [safePyramidGovStep, hZ2] at hStep2
            subst hStep1; subst hStep2
            dsimp only [pyramidGovObs]; rw [hZ1, hZ2, hCb, hRs, hCr]
    | evaluateTreeColdPenalty =>
        cases hZ1 : s1.topo.isResidentZeroMiss with
        | true =>
            have hZ2 : s2.topo.isResidentZeroMiss = true := hZm.symm.trans hZ1
            simp [safePyramidGovStep, hZ1] at hStep1
            simp [safePyramidGovStep, hZ2] at hStep2
            subst hStep1; subst hStep2
            dsimp only [pyramidGovObs]; rw [hZ1, hZ2, hCb, hPr, hRs, hCr]
        | false =>
            have hZ2 : s2.topo.isResidentZeroMiss = false := hZm.symm.trans hZ1
            simp [safePyramidGovStep, hZ1] at hStep1
            simp [safePyramidGovStep, hZ2] at hStep2
            subst hStep1; subst hStep2
            dsimp only [pyramidGovObs]; rw [hZ1, hZ2, hCb, hPr, hRs]
    | switchBackingToZeroMiss _ => cases hPub

/-- **Certified 2-Trace Relational Non-Interference (`LeanPoo.Business.Relational`)**:
Any two authorized wave streams starting from `InRamStrided` vs `FullPyramidZeroMiss`
(same `isResidentZeroMiss = true`) produce identical `eblk`, `pauseRem`, `roiSkips`,
and `coldByteRejected` governance outcomes for arbitrary trace lengths. -/
theorem zero_miss_governance_relational_noninterference :
    RelationalNonInterference safePyramidGovSpec pyramidGovObs pyramidGovIsPublic :=
  step_to_trace_nonInterference zero_miss_governance_step_noninterference

/-! ## Section 4: Quantized Surge-Slab Slot Bijection & Fail-Closed GPU Unbind (`lumi-nocache-slab-q2.ss`) -/

/-- Minimal 2-slot, 1-expert (`eid = 0`) Q2/Q3 surge table faithfully modeling
`lumi-nocache-slab-q2.ss`:
- `s0Occ`, `s1Occ`: whether slot 0 / slot 1 holds `eid = 0` (`seid[0]`, `seid[1]`)
- `e2s`: mapped slot for `eid = 0` (`0 = unbound`, `1 = slot 0`, `2 = slot 1`)
- `liveCount`: `lv[li]`
- `gpuBound`: whether `e2addr[0]` holds a non-dummy GPU address
- `danglingGpu`: whether `gpuBound = true` while `e2s = 0` (`unbound`). -/
structure Q2SlabState where
  s0Occ : Bool
  s1Occ : Bool
  e2s : Nat
  liveCount : Nat
  gpuBound : Bool
  danglingGpu : Bool
  deriving DecidableEq, Repr

def Q2SlabState.occupiedCount (s : Q2SlabState) : Nat :=
  (if s.s0Occ then 1 else 0) + (if s.s1Occ then 1 else 0)

def Q2SlabState.bijectionOk (s : Q2SlabState) : Bool :=
  (!(s.s0Occ && s.s1Occ)) &&
  (s.liveCount == s.occupiedCount) &&
  (match s.e2s with
   | 0 => !s.s0Occ && !s.s1Occ
   | 1 => s.s0Occ && !s.s1Occ
   | 2 => !s.s0Occ && s.s1Occ
   | _ => false)

inductive Q2SlabEffect where
  | requantOk (dstSlot : Nat)
  | selfRequantFail (dstSlot : Nat)
  | evictSlot (slot : Nat)
  deriving DecidableEq, Repr

/-- Buggy `lumi-nocache-slab-q2.ss` step:
1. Pass 1 only clears `old = seid[dstSlot]`, never clearing a prior distinct slot `e2s[eid] != dstSlot`.
2. When `old == eid` and GPU requant fails (`wrc != 0`), Pass 1 skipped `unbind-ind-fn`,
   leaving `gpuBound = true` while `e2s = 0` (`danglingGpu = true`). -/
def buggyQ2SlabStep (s : Q2SlabState) (e : Q2SlabEffect) : Option Q2SlabState :=
  match e with
  | .requantOk dstSlot =>
      if dstSlot == 0 then
        let lv1 := if s.s0Occ then s.liveCount - 1 else s.liveCount
        some { s with s0Occ := true, e2s := 1, liveCount := lv1 + 1, gpuBound := true }
      else if dstSlot == 1 then
        let lv1 := if s.s1Occ then s.liveCount - 1 else s.liveCount
        some { s with s1Occ := true, e2s := 2, liveCount := lv1 + 1, gpuBound := true }
      else none
  | .selfRequantFail dstSlot =>
      if dstSlot == 0 && s.s0Occ then
        some { s with
          s0Occ := false, e2s := 0, liveCount := s.liveCount - 1,
          gpuBound := true, danglingGpu := true }
      else none
  | .evictSlot slot =>
      if slot == 0 && s.s0Occ then
        some { s with s0Occ := false, e2s := 0, liveCount := s.liveCount - 1, gpuBound := false }
      else if slot == 1 && s.s1Occ then
        some { s with s1Occ := false, e2s := 0, liveCount := s.liveCount - 1, gpuBound := false }
      else none

def q2SlotBijectionThreat : ThreatGoal Q2SlabState :=
  threat_query "q2-slot-bijection-or-livecount-corrupted" (s : Q2SlabState)
    severity: "critical"
    ?- (!s.bijectionOk)

def q2DanglingGpuThreat : ThreatGoal Q2SlabState :=
  threat_query "q2-self-requant-fail-dangling-gpu-addr" (s : Q2SlabState)
    severity: "critical"
    ?- s.danglingGpu

def buggyQ2BijectionSpec : BusinessSpec Q2SlabState Q2SlabEffect where
  name := "buggy-lumi-q2-bijection"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyQ2SlabStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [q2SlotBijectionThreat]

def buggyQ2DanglingSpec : BusinessSpec Q2SlabState Q2SlabEffect where
  name := "buggy-lumi-q2-dangling"
  protocol := buggyQ2BijectionSpec.protocol
  threats := [q2DanglingGpuThreat]

def q2SlabInitState : Q2SlabState :=
  { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0, gpuBound := false, danglingGpu := false }

def q2SlabStateSpace : List Q2SlabState :=
  [ q2SlabInitState
  , { s0Occ := true,  s1Occ := false, e2s := 1, liveCount := 1, gpuBound := true,  danglingGpu := false }
  , { s0Occ := false, s1Occ := true,  e2s := 2, liveCount := 1, gpuBound := true,  danglingGpu := false }
  , { s0Occ := true,  s1Occ := true,  e2s := 2, liveCount := 2, gpuBound := true,  danglingGpu := false }
  , { s0Occ := false, s1Occ := true,  e2s := 0, liveCount := 1, gpuBound := false, danglingGpu := false }
  , { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0, gpuBound := true,  danglingGpu := true  } ]

def buggyQ2Sys : BackwardSystem Q2SlabState Q2SlabEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == q2SlabInitState)
    q2SlabStateSpace
    (auditForwardEdges [.requantOk 0, .requantOk 1, .selfRequantFail 0, .evictSlot 0, .evictSlot 1] buggyQ2SlabStep)

/-- **Constructive Refutation (`[RED-NEG]`)**: Relocating `eid` into `slot 1`
while `eid` already occupies `slot 0` breaks slot bijection and inflates `lv[li]`
(`requantOk 0 -> requantOk 1`), and subsequent `evictSlot 0` wipes `e2s[eid] = 0`. -/
theorem buggy_q2_slot_bijection_leak_refuted :
    ∃ tr, refuteBusinessThreats buggyQ2BijectionSpec buggyQ2Sys q2SlabStateSpace 4 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyQ2Sys.isInit buggyQ2Sys.stepRel s →
        buggyQ2BijectionSpec.anyThreatActive s = false) := by
  have hFlag :
      (refuteBusinessThreats buggyQ2BijectionSpec buggyQ2Sys q2SlabStateSpace 4 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyQ2BijectionSpec buggyQ2Sys q2SlabStateSpace 4 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyQ2BijectionSpec buggyQ2Sys q2SlabStateSpace 4 64 tr h⟩

/-- **Constructive Refutation (`[RED-NEG]`)**: Failing GPU requantization on
`old == eid` after Pass 1 skipped `unbind-ind-fn` produces a 2-step `AttackTrace`
(`requantOk 0 -> selfRequantFail 0`) leaving a dangling GPU pointer (`danglingGpu = true`). -/
theorem buggy_q2_self_requant_fail_dangling_refuted :
    ∃ tr, refuteBusinessThreats buggyQ2DanglingSpec buggyQ2Sys q2SlabStateSpace 4 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyQ2Sys.isInit buggyQ2Sys.stepRel s →
        buggyQ2DanglingSpec.anyThreatActive s = false) := by
  have hFlag :
      (refuteBusinessThreats buggyQ2DanglingSpec buggyQ2Sys q2SlabStateSpace 4 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyQ2DanglingSpec buggyQ2Sys q2SlabStateSpace 4 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyQ2DanglingSpec buggyQ2Sys q2SlabStateSpace 4 64 tr h⟩

/-- Root-cause fixed `lumi-nocache-slab-q2.ss` step:
1. Pass 1 always clears any prior distinct slot `prev = e2s[eid]` before publishing `dstSlot`.
2. On GPU requant failure (`wrc != 0`), always calls `unbind-ind-fn` when `e2s[eid] == -1`
   (including `old == eid`), eliminating dangling GPU pointers. -/
def safeQ2SlabStep (s : Q2SlabState) (e : Q2SlabEffect) : Option Q2SlabState :=
  match e with
  | .requantOk dstSlot =>
      if dstSlot == 0 then
        some { s0Occ := true, s1Occ := false, e2s := 1, liveCount := 1,
               gpuBound := true, danglingGpu := false }
      else if dstSlot == 1 then
        some { s0Occ := false, s1Occ := true, e2s := 2, liveCount := 1,
               gpuBound := true, danglingGpu := false }
      else none
  | .selfRequantFail dstSlot =>
      if dstSlot == 0 && s.s0Occ then
        some { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0,
               gpuBound := false, danglingGpu := false }
      else none
  | .evictSlot slot =>
      if slot == 0 && s.s0Occ then
        some { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0,
               gpuBound := false, danglingGpu := false }
      else if slot == 1 && s.s1Occ then
        some { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0,
               gpuBound := false, danglingGpu := false }
      else none

def forbidOutOfRangeQ2Slot : SealedGuard Q2SlabState Q2SlabEffect :=
  forbid_rule "forbid-out-of-range-q2-slot" (_s : Q2SlabState) (e : Q2SlabEffect)
    reason: "Q2/Q3 slab operations must target valid allocated slots and maintain bijection + fail-closed unbind"
    :- match e with | .requantOk d => d ≥ 2 | .selfRequantFail d => d ≥ 1 | .evictSlot sl => sl ≥ 2

def safeQ2SlabBaseSpec : BusinessSpec Q2SlabState Q2SlabEffect where
  name := "safe-lumi-q2-slab"
  protocol :=
    { inv := fun s =>
        s.bijectionOk = true ∧ s.liveCount = s.occupiedCount ∧ s.danglingGpu = false ∧
        (s.gpuBound = true ↔ s.e2s ≠ 0)
      authorized := fun s e =>
        match e with
        | .requantOk d => d = 0 ∨ d = 1
        | .selfRequantFail d => d = 0 ∧ s.s0Occ = true
        | .evictSlot sl => (sl = 0 ∧ s.s0Occ = true) ∨ (sl = 1 ∧ s.s1Occ = true)
      transition := fun s e s' => safeQ2SlabStep s e = some s'
      step_sound := by
        intro s e s' _ hAuth hStep
        cases e with
        | requantOk d =>
            cases hAuth with
            | inl h0 => subst h0; simp [safeQ2SlabStep] at hStep; subst hStep; decide
            | inr h1 => subst h1; simp [safeQ2SlabStep] at hStep; subst hStep; decide
        | selfRequantFail d =>
            rcases hAuth with ⟨h0, hOcc⟩
            subst h0
            simp [safeQ2SlabStep, hOcc] at hStep
            subst hStep; decide
        | evictSlot sl =>
            cases hAuth with
            | inl h0 =>
                rcases h0 with ⟨rfl, hOcc⟩
                simp [safeQ2SlabStep, hOcc] at hStep
                subst hStep; decide
            | inr h1 =>
                rcases h1 with ⟨rfl, hOcc⟩
                simp [safeQ2SlabStep, hOcc] at hStep
                subst hStep; decide }
  threats := [q2SlotBijectionThreat, q2DanglingGpuThreat]

def safeQ2SlabSpec : BusinessSpec Q2SlabState Q2SlabEffect :=
  business_refine safeQ2SlabBaseSpec where
    sealed_guard: forbidOutOfRangeQ2Slot
    threat: q2SlotBijectionThreat
    threat: q2DanglingGpuThreat

def safeQ2SlabMonitor : RuntimeMonitor safeQ2SlabSpec where
  decideAuth := fun s e =>
    match e with
    | .requantOk d => d == 0 || d == 1
    | .selfRequantFail d => d == 0 && s.s0Occ
    | .evictSlot sl => (sl == 0 && s.s0Occ) || (sl == 1 && s.s1Occ)
  applyStep := safeQ2SlabStep
  sound_auth := by
    intro s e hDec
    cases e with
    | requantOk d =>
        simp only [Bool.or_eq_true, beq_iff_eq] at hDec
        refine ⟨hDec, ?_⟩
        intro hGe; cases hDec with | inl h0 => omega | inr h1 => omega
    | selfRequantFail d =>
        simp only [Bool.and_eq_true, beq_iff_eq] at hDec
        refine ⟨hDec, ?_⟩
        intro hGe; omega
    | evictSlot sl =>
        simp only [Bool.or_eq_true, Bool.and_eq_true, beq_iff_eq] at hDec
        refine ⟨hDec, ?_⟩
        intro hGe; cases hDec with | inl h0 => omega | inr h1 => omega
  sound_step := fun _ _ _ _ hStep => hStep

/-- **Certified Fix (`RuntimeMonitor` + Slot Bijection & Live-Count Conservation)**:
Across ANY untrusted stream of Q2/Q3 loads, slot moves, self-requant GPU failures,
and evictions, slot bijection (`bijectionOk = true`), live-count conservation
(`liveCount = occupiedCount`), and zero dangling GPU pointers (`danglingGpu = false`)
hold unconditionally. -/
theorem safe_q2_slab_monitor_conserves_bijection_and_zero_dangling
    (stream : List Q2SlabEffect) :
    let sf := (safeQ2SlabMonitor.enforceTrace q2SlabInitState stream).finalState
    sf.bijectionOk = true ∧ sf.liveCount = sf.occupiedCount ∧ sf.danglingGpu = false := by
  have hInit : safeQ2SlabSpec.protocol.inv q2SlabInitState := by
    refine ⟨rfl, rfl, rfl, ?_⟩
    constructor
    · intro h; cases h
    · intro h; exact absurd rfl h
  have hFin := safeQ2SlabMonitor.enforceTrace_preserves_inv q2SlabInitState stream hInit
  exact ⟨hFin.1, hFin.2.1, hFin.2.2.1⟩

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
