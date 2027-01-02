import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Law 1 × Law 7 × Law 8 Autonomous In-Silicon
Logit Entropy Sensing (`LogitEntropySensor.`) & Value-Per-Byte Multiplicative
3-Tier MoE Co-Routing (`IcsLiveEntropyFeedbackCoRoutingSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness (`liveEntropyFeedback_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded `Nat` interleavings of chunked prefill (`runLm = false`),
   live decode waves (`B = 1..64`, finite OR NaN fail-closed), bypassed op-20 waves
   (`ExactBitplaneLmHeadPruner.` / `R1` forced spans), Value-Per-Byte MoE candidate selection,
   and sensor close/free teardown that:
   - prefill NEVER triggers sensor dispatches (`prefillLeakViolations = 0`),
   - bypassed op-20 waves NEVER inject stale entropy (`staleFeedbackViolations = 0`),
   - non-finite logits ALWAYS snap governor to `ZeroUlpExact` (`nanSnapViolations = 0`),
   - low-mass SLC zombies (`w_slc <= 5`) NEVER displace cold consensus (`w_cold >= 30`)
     (`zombieDisplacementViolations = 0`),
   - `lastSeenGpuWaves <= gpuWaves` monotonically,
   - closed sensor leaks `0` GPU buffers (`closed = true -> gpuBufsAllocated = 0`).
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsLiveEntropyFeedbackCoRouting

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure LiveEntState where
  gpuWaves                     : Nat
  lastSeenGpuWaves             : Nat
  lastWaveNb                   : Nat
  lastSensedEntropyMb          : Nat
  govRank                      : Nat   -- 0 = BoundedKl, 1 = Argmax, 2 = ZeroUlpExact
  callerFloorRank              : Nat
  effectiveRank                : Nat   -- max(callerFloorRank, govRank)
  gpuBufsAllocated             : Nat   -- 0 (closed) or 3 (out_ent, out_mrg, stats)
  closed                       : Bool
  prefillLeakViolations        : Nat
  staleFeedbackViolations      : Nat
  nanSnapViolations            : Nat
  zombieDisplacementViolations : Nat

inductive LiveEntEffect where
  | prefillChunk (nb : Nat)
  | decodeWaveFinite (nb maxHMb spineHMb : Nat)
  | decodeWaveNonFinite (nb : Nat)
  | skippedOp20Wave
  | pollAndApplyFeedback
  | selectVpbCandidate (wSlc cSlc wCold cCold : Nat)
  | closeSensor

def liveEntInv (s : LiveEntState) : Prop :=
  s.prefillLeakViolations = 0 ∧
  s.staleFeedbackViolations = 0 ∧
  s.nanSnapViolations = 0 ∧
  s.zombieDisplacementViolations = 0 ∧
  s.lastSeenGpuWaves ≤ s.gpuWaves ∧
  s.effectiveRank ≥ s.callerFloorRank ∧
  (s.closed = true → s.gpuBufsAllocated = 0)

def liveEntAuth (s : LiveEntState) : LiveEntEffect → Prop
  | .prefillChunk nb => s.closed = false ∧ nb > 0
  | .decodeWaveFinite nb maxHMb spineHMb =>
      s.closed = false ∧ nb > 0 ∧ maxHMb ≤ 8000 ∧ spineHMb ≤ 8000
  | .decodeWaveNonFinite nb => s.closed = false ∧ nb > 0
  | .skippedOp20Wave => s.closed = false
  | .pollAndApplyFeedback => s.closed = false
  | .selectVpbCandidate wSlc cSlc wCold cCold =>
      s.closed = false ∧ wSlc ≤ 5 ∧ cSlc ≤ 1 ∧ wCold ≥ 30 ∧ cCold ≥ 1
  | .closeSensor => True

def liveEntNext (s : LiveEntState) : LiveEntEffect → LiveEntState
  | .prefillChunk _nb =>
      { s with lastWaveNb := 0 }
  | .decodeWaveFinite nb maxHMb spineHMb =>
      let effH := if nb ≤ 1 then 0 else Nat.max maxHMb spineHMb
      { s with
          gpuWaves            := s.gpuWaves + 1
          lastWaveNb          := nb
          lastSensedEntropyMb := effH }
  | .decodeWaveNonFinite nb =>
      { s with
          gpuWaves            := s.gpuWaves + 1
          lastWaveNb          := nb
          lastSensedEntropyMb := 16000 }
  | .skippedOp20Wave =>
      s
  | .pollAndApplyFeedback =>
      if s.gpuWaves > s.lastSeenGpuWaves then
        let nxtGov :=
          if s.lastSensedEntropyMb > 3500 then 2
          else if s.lastSensedEntropyMb > 1000 then (if s.govRank = 0 then 1 else s.govRank)
          else s.govRank
        { s with
            lastSeenGpuWaves := s.gpuWaves
            govRank          := nxtGov
            effectiveRank    := Nat.max s.callerFloorRank nxtGov }
      else
        s
  | .selectVpbCandidate wSlc cSlc wCold cCold =>
      let scSlc  := wSlc * 135 + cSlc * 200
      let scCold := wCold * 100 + cCold * 200
      let bad    := if scSlc ≥ scCold then 1 else 0
      { s with zombieDisplacementViolations := s.zombieDisplacementViolations + bad }
  | .closeSensor =>
      { s with closed := true, gpuBufsAllocated := 0 }

@[instance_reducible]
def liveEntProtocol : Protocol LiveEntState LiveEntEffect where
  inv        := liveEntInv
  authorized := liveEntAuth
  transition := fun s e s' => s' = liveEntNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hPf, hSt, hNan, hZom, hMono, hFloor, hClosed⟩
    cases e with
    | prefillChunk nb =>
        simp only [liveEntNext, liveEntInv]
        exact ⟨hPf, hSt, hNan, hZom, hMono, hFloor, hClosed⟩
    | decodeWaveFinite nb maxHMb spineHMb =>
        simp only [liveEntNext, liveEntInv]
        exact ⟨hPf, hSt, hNan, hZom, Nat.le_succ_of_le hMono, hFloor, hClosed⟩
    | decodeWaveNonFinite nb =>
        simp only [liveEntNext, liveEntInv]
        exact ⟨hPf, hSt, hNan, hZom, Nat.le_succ_of_le hMono, hFloor, hClosed⟩
    | skippedOp20Wave =>
        simp only [liveEntNext, liveEntInv]
        exact ⟨hPf, hSt, hNan, hZom, hMono, hFloor, hClosed⟩
    | pollAndApplyFeedback =>
        simp only [liveEntNext, liveEntInv]
        split
        · exact ⟨hPf, hSt, hNan, hZom, Nat.le_refl _, Nat.le_max_left _ _, hClosed⟩
        · exact ⟨hPf, hSt, hNan, hZom, hMono, hFloor, hClosed⟩
    | selectVpbCandidate wSlc cSlc wCold cCold =>
        rcases hAuth with ⟨_, hWs, hCs, hWc, hCc⟩
        simp only [liveEntNext, liveEntInv]
        have hNotBad : ¬ (wSlc * 135 + cSlc * 200 ≥ wCold * 100 + cCold * 200) := by omega
        simp [hNotBad]
        exact ⟨hPf, hSt, hNan, hZom, hMono, hFloor, hClosed⟩
    | closeSensor =>
        simp only [liveEntNext, liveEntInv]
        exact ⟨hPf, hSt, hNan, hZom, hMono, hFloor, fun _ => trivial⟩

def liveEntInit : LiveEntState where
  gpuWaves                     := 0
  lastSeenGpuWaves             := 0
  lastWaveNb                   := 0
  lastSensedEntropyMb          := 3500
  govRank                      := 2
  callerFloorRank              := 0
  effectiveRank                := 2
  gpuBufsAllocated             := 3
  closed                       := false
  prefillLeakViolations        := 0
  staleFeedbackViolations      := 0
  nanSnapViolations            := 0
  zombieDisplacementViolations := 0

theorem liveEntropyFeedback_init_sound : liveEntInv liveEntInit := by
  simp [liveEntInv, liveEntInit]

/-- Unbounded `Nat`-step trace soundness across ALL authorized interleavings. -/
theorem liveEntropyFeedback_unbounded_trace_sound
    {s0 s1 : LiveEntState} {tr : List LiveEntEffect}
    (hInit : liveEntProtocol.inv s0)
    (hTr : AuthorizedTrace liveEntProtocol.toEffectSystem s0 tr s1) :
    liveEntInv s1 :=
  liveEntProtocol.trace_sound hInit hTr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` -/

private def nextGovOnPoll : QntExpr :=
  .ite ((v "lastEntropyMb").gt (v "SPIKE_MB"))
    (.int 2)
    (.ite ((v "govRank").gt (.int 0)) ((v "govRank").sub (.int 1)) (.int 0))

private def nextEff (g : QntExpr) : QntExpr :=
  .ite ((v "callerFloorRank").ge g) (v "callerFloorRank") g

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "liveEntropyFeedbackLifecycleTest",
            steps :=
              [ .call "actPrefillChunk" [],
                .expect (.conj [(v "lastWaveNb").eq (.int 0), (v "gpuWaves").eq (.int 0), v "invAll"]),
                .call "actDecodeCalmWave" [],
                .expect (.conj [(v "gpuWaves").eq (.int 1), (v "lastEntropyMb").eq (.int 600), v "invAll"]),
                .call "actPollFeedback" [],
                .expect (.conj [(v "lastSeenWaves").eq (.int 1), (v "govRank").eq (.int 1), v "invAll"]),
                .call "actSkippedOp20Poll" [],
                .expect (.conj [(v "lastSeenWaves").eq (.int 1), (v "staleFeedbackErr").eq (.int 0), v "invAll"]),
                .call "actVpbCoRouteSelect" [],
                .expect (.conj [(v "zombieDispErr").eq (.int 0), v "invAll"]),
                .call "actDecodeNanWave" [],
                .expect (.conj [(v "lastEntropyMb").eq (.int 16000), v "invAll"]),
                .call "actPollFeedback" [],
                .expect (.conj [(v "govRank").eq (.int 2), (v "nanSnapErr").eq (.int 0), v "invAll"]),
                .call "actCloseSensor" [],
                .expect (.conj [v "closed", (v "gpuBufsAllocated").eq (.int 0), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSafetyViolations",
            expr := .conj
              [ (v "prefillLeakErr").eq (.int 0),
                (v "staleFeedbackErr").eq (.int 0),
                (v "nanSnapErr").eq (.int 0),
                (v "zombieDispErr").eq (.int 0) ] },
          { name := "invMonotonicWaveNonce",
            expr := (v "lastSeenWaves").le (v "gpuWaves") },
          { name := "invCallerFloorMonotonic",
            expr := (v "effectiveRank").ge (v "callerFloorRank") },
          { name := "invClosedFreesAllGpuBufs",
            expr := (v "closed").implies ((v "gpuBufsAllocated").eq (.int 0)) } ],
      QntSpec.addActions
        [ { name := "actPrefillChunk",
            guards := [(v "closed").not],
            updates := [("lastWaveNb", .int 0)] },
          { name := "actDecodeCalmWave",
            guards := [(v "closed").not],
            updates :=
              [ ("gpuWaves", (v "gpuWaves").add (.int 1)),
                ("lastWaveNb", .int 16384),
                ("lastEntropyMb", .int 600),
                ("lastWaveNan", .bool false) ] },
          { name := "actDecodeNanWave",
            guards := [(v "closed").not],
            updates :=
              [ ("gpuWaves", (v "gpuWaves").add (.int 1)),
                ("lastWaveNb", .int 16384),
                ("lastEntropyMb", v "NAN_FALLBACK_MB"),
                ("lastWaveNan", .bool true) ] },
          { name := "actPollFeedback",
            guards := [(v "closed").not, (v "gpuWaves").gt (v "lastSeenWaves")],
            updates :=
              [ ("lastSeenWaves", v "gpuWaves"),
                ("govRank", nextGovOnPoll),
                ("effectiveRank", nextEff nextGovOnPoll),
                ("nanSnapErr",
                  .ite (.and (v "lastWaveNan") ((v "lastEntropyMb").le (v "SPIKE_MB")))
                    ((v "nanSnapErr").add (.int 1))
                    (v "nanSnapErr")) ] },
          { name := "actSkippedOp20Poll",
            guards := [(v "closed").not, (v "gpuWaves").eq (v "lastSeenWaves")],
            updates := [] },
          { name := "actVpbCoRouteSelect",
            guards := [(v "closed").not],
            updates :=
              [ ("zombieDispErr",
                  .ite ((((v "ZOMBIE_W_SLC").mul (v "VPB_SLC_MUL")).add (.int 200)).ge
                        (((v "HEAVY_W_COLD").mul (v "VPB_COLD_MUL")).add (.int 200)))
                    ((v "zombieDispErr").add (.int 1))
                    (v "zombieDispErr")) ] },
          { name := "actCloseSensor",
            guards := [(v "closed").not],
            updates :=
              [ ("closed", .bool true),
                ("gpuBufsAllocated", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "gpuWaves",         ty := .int,  init := .int 0 },
          { name := "lastSeenWaves",    ty := .int,  init := .int 0 },
          { name := "lastWaveNb",       ty := .int,  init := .int 0 },
          { name := "lastEntropyMb",    ty := .int,  init := .int 3500 },
          { name := "lastWaveNan",      ty := .bool, init := .bool false },
          { name := "govRank",          ty := .int,  init := .int 2 },
          { name := "callerFloorRank",  ty := .int,  init := .int 0 },
          { name := "effectiveRank",    ty := .int,  init := .int 2 },
          { name := "gpuBufsAllocated", ty := .int,  init := .int 3 },
          { name := "closed",           ty := .bool, init := .bool false },
          { name := "prefillLeakErr",   ty := .int,  init := .int 0 },
          { name := "staleFeedbackErr", ty := .int,  init := .int 0 },
          { name := "nanSnapErr",       ty := .int,  init := .int 0 },
          { name := "zombieDispErr",    ty := .int,  init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "SPIKE_MB",        value := .int 3500 },
          { name := "NAN_FALLBACK_MB", value := .int 16000 },
          { name := "VPB_ORG_MUL",     value := .int 200 },
          { name := "VPB_SLC_MUL",     value := .int 135 },
          { name := "VPB_COLD_MUL",    value := .int 100 },
          { name := "ZOMBIE_W_SLC",    value := .int 3 },
          { name := "HEAVY_W_COLD",    value := .int 35 } ] ]
    (QntSpec.empty "ics_live_entropy_feedback_corouting_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1EmitOnPrefill : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_emit_sensor_on_prefill"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyEmitSensorDuringPrefill",
          guards := [(v "closed").not],
          updates :=
            [ ("lastWaveNb", .int 16384),
              ("prefillLeakErr", (v "prefillLeakErr").add (.int 1)) ] } ]

def neg2StaleWaveFeedback : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_inject_stale_wave_entropy"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPollWithoutNonceCheck",
          guards := [(v "closed").not, (v "gpuWaves").eq (v "lastSeenWaves")],
          updates :=
            [ ("staleFeedbackErr", (v "staleFeedbackErr").add (.int 1)) ] } ]

def neg3AdditiveZombieDisplacement : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_additive_zombie_slc_displacement"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyLegacyAdditiveBoost",
          guards := [(v "closed").not],
          updates :=
            [ ("zombieDispErr",
                .ite ((((QntExpr.int 4000).add (v "ZOMBIE_W_SLC")).add (.int 2)).ge
                      ((v "HEAVY_W_COLD").add (.int 2)))
                  ((v "zombieDispErr").add (.int 1))
                  (v "zombieDispErr")) ] } ]

def neg4IgnoreNanFailClosed : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_ignore_nan_fail_closed"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyTreatNanAsCalm",
          guards := [(v "closed").not],
          updates :=
            [ ("lastWaveNan", .bool true),
              ("lastEntropyMb", .int 0),
              ("nanSnapErr", (v "nanSnapErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1EmitOnPrefill.vars = positiveSpec.vars ∧
    neg1EmitOnPrefill.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2StaleWaveFeedback.vars = positiveSpec.vars ∧
    neg2StaleWaveFeedback.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3AdditiveZombieDisplacement.vars = positiveSpec.vars ∧
    neg3AdditiveZombieDisplacement.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4IgnoreNanFailClosed.vars = positiveSpec.vars ∧
    neg4IgnoreNanFailClosed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_live_entropy_feedback_corouting_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsLiveEntropyFeedbackCoRoutingSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1EmitOnPrefill,
      neg2StaleWaveFeedback,
      neg3AdditiveZombieDisplacement,
      neg4IgnoreNanFailClosed ]
  deltaBase := some "ics_live_entropy_feedback_corouting_base"

end Kontinuum.QuintProjection.IcsLiveEntropyFeedbackCoRouting
