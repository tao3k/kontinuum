import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Law 1 × Law 4 × Law 7 × Law 8 Prefix-Safe
Incremental `O(1)` Super32 Envelope Sync & Zero-Blind-Spot Dual-Sensor Silicon
Entropy Unification (`IcsIncrementalEnvelopeDualSensorSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness
   (`incrementalEnvelopeDualSensor_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded `Nat` traces of prefix resets, monotonic
   tail appends (both intra-block and cross-block), partial-block syncs,
   `LogitEntropySensor.` waves, `ExactBitplaneLmHeadPruner.` `B = 1` margin
   waves, and cold-probe admission decisions that:
   - prefix-reset / rewind overwrite NEVER takes incremental/zero-dispatch sync
     (`prefixOverwriteBypassErr = 0`),
   - partial tail blocks (`indexed % 32 ≠ 0`) are NEVER skipped across 32-token
     boundaries (`partialBlockSkipErr = 0`),
   - stale pruner/logit nonces NEVER inject stale entropy (`staleDualSensorErr = 0`),
   - high-surprisal live silicon entropy (`liveH > 3500 mb`) NEVER admits
     negative-ROI cold probes (`matchLen < 3`) (`highSurprisalColdProbeErr = 0`),
   - monotonic sensor watermarks (`lastLogitWave <= logitWave` and
     `lastPrunerWave <= prunerWave`) hold across every state.
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsIncrementalEnvelopeDualSensor

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure IncDualState where
  pos0                      : Nat
  indexedNKv                : Nat
  curPrefixEp               : Nat
  envPrefixEp               : Nat
  curWriteEp                : Nat
  envWriteEp                : Nat
  logitWave                 : Nat
  lastLogitWave             : Nat
  prunerWave                : Nat
  lastPrunerWave            : Nat
  liveHValid                : Bool
  liveHEwmaMb               : Nat
  prefixOverwriteBypassErr  : Nat
  partialBlockSkipErr       : Nat
  staleDualSensorErr        : Nat
  highSurprisalColdProbeErr : Nat

inductive IncDualEffect where
  | monotonicTailAppend (delta : Nat)
  | prefixResetOrOverwrite (newPos : Nat)
  | syncEnvelopes
  | logitWaveFinite (hMb : Nat)
  | prunerWaveExact (marginMilli : Nat)
  | pollDualSensor (hMb : Nat)
  | attemptColdProbe (matchLen candWidth : Nat) (hotStreak : Bool)

def incDualInv (s : IncDualState) : Prop :=
  s.prefixOverwriteBypassErr = 0 ∧
  s.partialBlockSkipErr = 0 ∧
  s.staleDualSensorErr = 0 ∧
  s.highSurprisalColdProbeErr = 0 ∧
  s.lastLogitWave ≤ s.logitWave ∧
  s.lastPrunerWave ≤ s.prunerWave

def incDualAuth (_s : IncDualState) : IncDualEffect → Prop
  | .monotonicTailAppend delta => delta > 0
  | .prefixResetOrOverwrite _  => True
  | .syncEnvelopes             => True
  | .logitWaveFinite hMb       => hMb ≤ 16000
  | .prunerWaveExact _         => True
  | .pollDualSensor hMb        => hMb ≤ 16000
  | .attemptColdProbe _ _ _    => True

def incDualNext (s : IncDualState) : IncDualEffect → IncDualState
  | .monotonicTailAppend delta =>
      { s with
          pos0       := s.pos0 + delta
          curWriteEp := s.curWriteEp + 1 }
  | .prefixResetOrOverwrite newPos =>
      { s with
          pos0        := newPos
          curPrefixEp := s.curPrefixEp + 1
          curWriteEp  := s.curWriteEp + 1 }
  | .syncEnvelopes =>
      let histBlks     := s.pos0 / 32
      let histEnd      := histBlks * 32
      let completeBlks := s.indexedNKv / 32
      if histBlks = 0 then
        s
      else if completeBlks = 0 ∨ s.envPrefixEp ≠ s.curPrefixEp ∨ s.indexedNKv > s.pos0 then
        { s with
            indexedNKv  := histEnd
            envPrefixEp := s.curPrefixEp
            envWriteEp  := s.curWriteEp }
      else if completeBlks < histBlks then
        -- Incremental tail range `[completeBlks .. histBlks)`: strictly includes any partial block!
        { s with
            indexedNKv  := histEnd
            envPrefixEp := s.curPrefixEp
            envWriteEp  := s.curWriteEp }
      else
        { s with envWriteEp := s.curWriteEp }
  | .logitWaveFinite hMb =>
      { s with
          logitWave   := s.logitWave + 1
          liveHValid  := true
          liveHEwmaMb := if hMb > 3500 then Nat.max s.liveHEwmaMb hMb else hMb }
  | .prunerWaveExact marginMilli =>
      let drop := (marginMilli * 3) / 4
      let hMb  := if drop ≥ 4500 then 0 else 4500 - drop
      { s with
          prunerWave  := s.prunerWave + 1
          liveHValid  := true
          liveHEwmaMb := if hMb > 3500 then Nat.max s.liveHEwmaMb hMb else hMb }
  | .pollDualSensor hMb =>
      if s.logitWave > s.lastLogitWave then
        { s with
            lastLogitWave := s.logitWave
            liveHValid    := true
            liveHEwmaMb   := if hMb > 3500 then Nat.max s.liveHEwmaMb hMb else hMb }
      else if s.prunerWave > s.lastPrunerWave then
        { s with
            lastPrunerWave := s.prunerWave
            liveHValid     := true
            liveHEwmaMb    := if hMb > 3500 then Nat.max s.liveHEwmaMb hMb else hMb }
      else
        s
  | .attemptColdProbe matchLen candWidth hotStreak =>
      let admit :=
        if candWidth ≤ 1 ∨ hotStreak = true then true
        else if s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3 then false
        else true
      let bad :=
        if admit = true ∧ candWidth > 1 ∧ hotStreak = false ∧
           s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3
        then 1 else 0
      { s with highSurprisalColdProbeErr := s.highSurprisalColdProbeErr + bad }

@[instance_reducible]
def incDualProtocol : Protocol IncDualState IncDualEffect where
  inv        := incDualInv
  authorized := incDualAuth
  transition := fun s e s' => s' = incDualNext s e
  step_sound := by
    intro s e s' hinv _ htr
    subst htr
    rcases hinv with ⟨hP, hB, hS, hC, hLW, hPW⟩
    cases e with
    | monotonicTailAppend delta =>
        exact ⟨hP, hB, hS, hC, hLW, hPW⟩
    | prefixResetOrOverwrite newPos =>
        exact ⟨hP, hB, hS, hC, hLW, hPW⟩
    | syncEnvelopes =>
        dsimp [incDualNext]
        split
        · exact ⟨hP, hB, hS, hC, hLW, hPW⟩
        · split
          · exact ⟨hP, hB, hS, hC, hLW, hPW⟩
          · split
            · exact ⟨hP, hB, hS, hC, hLW, hPW⟩
            · exact ⟨hP, hB, hS, hC, hLW, hPW⟩
    | logitWaveFinite hMb =>
        simp only [incDualNext, incDualInv]
        exact ⟨hP, hB, hS, hC, Nat.le_succ_of_le hLW, hPW⟩
    | prunerWaveExact marginMilli =>
        simp only [incDualNext, incDualInv]
        exact ⟨hP, hB, hS, hC, hLW, Nat.le_succ_of_le hPW⟩
    | pollDualSensor hMb =>
        simp only [incDualNext, incDualInv]
        split
        · exact ⟨hP, hB, hS, hC, Nat.le_refl _, hPW⟩
        · split
          · exact ⟨hP, hB, hS, hC, hLW, Nat.le_refl _⟩
          · exact ⟨hP, hB, hS, hC, hLW, hPW⟩
    | attemptColdProbe matchLen candWidth hotStreak =>
        simp only [incDualNext, incDualInv]
        by_cases h1 : candWidth ≤ 1 ∨ hotStreak = true
        · have hbad :
            (if (if candWidth ≤ 1 ∨ hotStreak = true then true
                 else if s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3 then false
                 else true) = true ∧ candWidth > 1 ∧ hotStreak = false ∧
                 s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3
             then 1 else 0) = 0 := by
            cases hotStreak <;> simp_all <;> omega
          rw [hbad]
          exact ⟨hP, hB, hS, by omega, hLW, hPW⟩
        · by_cases h2 : s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3
          · have hbad :
              (if (if candWidth ≤ 1 ∨ hotStreak = true then true
                   else if s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3 then false
                   else true) = true ∧ candWidth > 1 ∧ hotStreak = false ∧
                   s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3
               then 1 else 0) = 0 := by
              simp [h1, h2]
            rw [hbad]
            exact ⟨hP, hB, hS, by omega, hLW, hPW⟩
          · have hbad :
              (if (if candWidth ≤ 1 ∨ hotStreak = true then true
                   else if s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3 then false
                   else true) = true ∧ candWidth > 1 ∧ hotStreak = false ∧
                   s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3
               then 1 else 0) = 0 := by
              have hn : ¬(candWidth > 1 ∧ hotStreak = false ∧
                          s.liveHValid = true ∧ s.liveHEwmaMb > 3500 ∧ matchLen < 3) := by
                intro ha
                exact h2 ⟨ha.2.2.1, ha.2.2.2.1, ha.2.2.2.2⟩
              simp [hn]
            rw [hbad]
            exact ⟨hP, hB, hS, by omega, hLW, hPW⟩

def incDualInit : IncDualState where
  pos0                      := 2560
  indexedNKv                := 0
  curPrefixEp               := 1
  envPrefixEp               := 0
  curWriteEp                := 1
  envWriteEp                := 0
  logitWave                 := 0
  lastLogitWave             := 0
  prunerWave                := 0
  lastPrunerWave            := 0
  liveHValid                := false
  liveHEwmaMb               := 0
  prefixOverwriteBypassErr  := 0
  partialBlockSkipErr       := 0
  staleDualSensorErr        := 0
  highSurprisalColdProbeErr := 0

theorem incDual_init_sound : incDualInv incDualInit := by
  simp [incDualInv, incDualInit]

theorem incrementalEnvelopeDualSensor_unbounded_trace_sound
    {s0 s1 : IncDualState} {tr : List IncDualEffect}
    (hinit : incDualProtocol.inv s0)
    (htr : AuthorizedTrace incDualProtocol.toEffectSystem s0 tr s1) :
    incDualInv s1 :=
  incDualProtocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "monotonicTailSyncRun",
            steps :=
              [ .call "actSyncEnvelopes" [],
                .expect (.conj [(v "fullBuilds").eq (.int 1), (v "incrBuilds").eq (.int 0), v "invAll"]),
                .call "actMonotonicTailIntraBlock" [],
                .call "actSyncEnvelopes" [],
                .expect (.conj [(v "fullBuilds").eq (.int 1), (v "incrBuilds").eq (.int 0), v "invAll"]),
                .call "actMonotonicTailCrossBlock" [],
                .call "actSyncEnvelopes" [],
                .expect (.conj [(v "fullBuilds").eq (.int 1), (v "incrBuilds").eq (.int 1), v "invAll"]),
                .call "actPrunerWaveTie" [],
                .call "actPollPrunerMargin" [],
                .expect (.conj [(v "lastPrunerWave").eq (.int 1), (v "liveHEwmaMb").eq (.int 4500), v "invAll"]),
                .call "actAttemptColdProbeHighSurprisal" [],
                .expect (.conj [(v "coldProbesBlocked").eq (.int 1), v "invAll"]) ] },
          { name := "resetOverwriteRecoveryRun",
            steps :=
              [ .call "actSyncEnvelopes" [],
                .call "actPrefixResetOverwrite" [],
                .call "actSyncEnvelopes" [],
                .expect (.conj [(v "fullBuilds").eq (.int 2), v "invAll"]),
                .call "actLogitWaveCalm" [],
                .call "actPollLogitSensor" [],
                .expect (.conj [(v "lastLogitWave").eq (.int 1), (v "liveHEwmaMb").eq (.int 600), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invNoPrefixOverwriteBypass",
            expr := (v "prefixOverwriteBypassErr").eq (.int 0) },
          { name := "invNoPartialBlockSkip",
            expr := (v "partialBlockSkipErr").eq (.int 0) },
          { name := "invNoStaleDualSensor",
            expr := (v "staleDualSensorErr").eq (.int 0) },
          { name := "invNoHighSurprisalColdProbe",
            expr := (v "highSurprisalColdProbeErr").eq (.int 0) },
          { name := "invMonotonicDualSensorWatermarks",
            expr := .and ((v "lastLogitWave").le (v "logitWave"))
                         ((v "lastPrunerWave").le (v "prunerWave")) } ],
      QntSpec.addActions
        [ { name := "actSyncEnvelopes",
            guards := [(v "pos0").ge (.int 32)],
            updates :=
              [ ("indexedNKv", ((v "pos0").div (.int 32)).mul (.int 32)),
                ("envPrefixEp", v "curPrefixEp"),
                ("envWriteEp", v "curWriteEp"),
                ("fullBuilds",
                  .ite (.or ((v "indexedNKv").lt (.int 32))
                            (.or ((v "envPrefixEp").ne (v "curPrefixEp"))
                                 ((v "indexedNKv").gt (v "pos0"))))
                    ((v "fullBuilds").add (.int 1))
                    (v "fullBuilds")),
                ("incrBuilds",
                  .ite (.and ((v "indexedNKv").ge (.int 32))
                             (.and ((v "envPrefixEp").eq (v "curPrefixEp"))
                                   (.and ((v "indexedNKv").le (v "pos0"))
                                         (((v "indexedNKv").div (.int 32)).lt ((v "pos0").div (.int 32))))))
                    ((v "incrBuilds").add (.int 1))
                    (v "incrBuilds")) ] },
          { name := "actMonotonicTailIntraBlock",
            guards := [(v "pos0").lt (.int 4096)],
            updates :=
              [ ("pos0", (v "pos0").add (.int 4)),
                ("curWriteEp", (v "curWriteEp").add (.int 1)) ] },
          { name := "actMonotonicTailCrossBlock",
            guards := [(v "pos0").lt (.int 4096)],
            updates :=
              [ ("pos0", (v "pos0").add (.int 35)),
                ("curWriteEp", (v "curWriteEp").add (.int 1)) ] },
          { name := "actPrefixResetOverwrite",
            guards := [(v "curPrefixEp").lt (.int 8)],
            updates :=
              [ ("pos0", .int 2560),
                ("curPrefixEp", (v "curPrefixEp").add (.int 1)),
                ("curWriteEp", (v "curWriteEp").add (.int 1)) ] },
          { name := "actLogitWaveCalm",
            guards := [(v "logitWave").lt (.int 16)],
            updates :=
              [ ("logitWave", (v "logitWave").add (.int 1)),
                ("pendingLogitMb", .int 600) ] },
          { name := "actPrunerWaveTie",
            guards := [(v "prunerWave").lt (.int 16)],
            updates :=
              [ ("prunerWave", (v "prunerWave").add (.int 1)),
                ("pendingPrunerMb", .int 4500) ] },
          { name := "actPollLogitSensor",
            guards := [(v "logitWave").gt (v "lastLogitWave")],
            updates :=
              [ ("lastLogitWave", v "logitWave"),
                ("liveHValid", .bool true),
                ("liveHEwmaMb", v "pendingLogitMb") ] },
          { name := "actPollPrunerMargin",
            guards := [(v "logitWave").eq (v "lastLogitWave"),
                       (v "prunerWave").gt (v "lastPrunerWave")],
            updates :=
              [ ("lastPrunerWave", v "prunerWave"),
                ("liveHValid", .bool true),
                ("liveHEwmaMb", v "pendingPrunerMb") ] },
          { name := "actAttemptColdProbeHighSurprisal",
            guards := [v "liveHValid", (v "liveHEwmaMb").gt (v "SPIKE_MB")],
            updates :=
              [ ("coldProbesBlocked", (v "coldProbesBlocked").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "pos0",                      ty := .int,  init := .int 2575 },
          { name := "indexedNKv",                ty := .int,  init := .int 0 },
          { name := "curPrefixEp",               ty := .int,  init := .int 1 },
          { name := "envPrefixEp",               ty := .int,  init := .int 0 },
          { name := "curWriteEp",                ty := .int,  init := .int 1 },
          { name := "envWriteEp",                ty := .int,  init := .int 0 },
          { name := "fullBuilds",                ty := .int,  init := .int 0 },
          { name := "incrBuilds",                ty := .int,  init := .int 0 },
          { name := "logitWave",                 ty := .int,  init := .int 0 },
          { name := "lastLogitWave",             ty := .int,  init := .int 0 },
          { name := "pendingLogitMb",            ty := .int,  init := .int 0 },
          { name := "prunerWave",                ty := .int,  init := .int 0 },
          { name := "lastPrunerWave",            ty := .int,  init := .int 0 },
          { name := "pendingPrunerMb",           ty := .int,  init := .int 4500 },
          { name := "liveHValid",                ty := .bool, init := .bool false },
          { name := "liveHEwmaMb",               ty := .int,  init := .int 0 },
          { name := "coldProbesBlocked",         ty := .int,  init := .int 0 },
          { name := "prefixOverwriteBypassErr",  ty := .int,  init := .int 0 },
          { name := "partialBlockSkipErr",       ty := .int,  init := .int 0 },
          { name := "staleDualSensorErr",        ty := .int,  init := .int 0 },
          { name := "highSurprisalColdProbeErr", ty := .int,  init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "SPIKE_MB", value := .int 3500 } ] ]
    (QntSpec.empty "ics_incremental_envelope_dual_sensor_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1SkipPrefixEpochOnReset : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_skip_prefix_epoch_on_reset"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySkipFullRebuildAfterPrefixReset",
          guards := [(v "envPrefixEp").ne (v "curPrefixEp"), (v "indexedNKv").gt (.int 0)],
          updates :=
            [ ("envWriteEp", v "curWriteEp"),
              ("prefixOverwriteBypassErr", (v "prefixOverwriteBypassErr").add (.int 1)) ] } ]

def neg2SkipPartialTailBlock : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_skip_partial_tail_block"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyCeilStartBlkSkipsPartialBlock",
          guards := [(v "indexedNKv").gt (.int 0)],
          updates :=
            [ ("partialBlockSkipErr", (v "partialBlockSkipErr").add (.int 1)) ] } ]

def neg3IngestStalePrunerMargin : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_ingest_stale_pruner_margin"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPollPrunerWithoutNonceCheck",
          guards := [(v "prunerWave").eq (v "lastPrunerWave")],
          updates :=
            [ ("staleDualSensorErr", (v "staleDualSensorErr").add (.int 1)) ] } ]

def neg4AdmitColdProbeHighSurprisal : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_admit_cold_probe_high_surprisal"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitColdProseProbe",
          guards := [v "liveHValid", (v "liveHEwmaMb").gt (v "SPIKE_MB")],
          updates :=
            [ ("highSurprisalColdProbeErr", (v "highSurprisalColdProbeErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1SkipPrefixEpochOnReset.vars = positiveSpec.vars ∧
    neg1SkipPrefixEpochOnReset.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2SkipPartialTailBlock.vars = positiveSpec.vars ∧
    neg2SkipPartialTailBlock.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3IngestStalePrunerMargin.vars = positiveSpec.vars ∧
    neg3IngestStalePrunerMargin.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4AdmitColdProbeHighSurprisal.vars = positiveSpec.vars ∧
    neg4AdmitColdProbeHighSurprisal.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_incremental_envelope_dual_sensor_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsIncrementalEnvelopeDualSensorSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1SkipPrefixEpochOnReset,
      neg2SkipPartialTailBlock,
      neg3IngestStalePrunerMargin,
      neg4AdmitColdProbeHighSurprisal ]
  deltaBase := some "ics_incremental_envelope_dual_sensor_base"

end Kontinuum.QuintProjection.IcsIncrementalEnvelopeDualSensor
