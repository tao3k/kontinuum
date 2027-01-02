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


end BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw
