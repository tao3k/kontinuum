import LeanPoo.Verification.AlgorithmicRefutation
import BeyondTransformerEdvm.ColdExpertTrimAndDaemonFederationLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Worker-Hosted Zero-Interference `Tier-1` Cross-Vocab
Verification (`WTC-1`), Monotonic Worker-to-Coordinator Cold-Expert Trim Telemetry
Handoff (`WTC-2`), and Live Multi-Turn `Bucket-3` Split-Merkle Cadence Driving (`WTC-3`)
(`dev/proofs/lean/BeyondTransformerEdvm/WorkerTier1TrimAndCadenceLaw.lean`).

Covers three mechanized law families (`WTC-1 .. WTC-3`) plus two constructive
refutations via `LeanPoo.Verification.AlgorithmicRefutation.refuteOptimization_disproves`.
Zero `sorry`, zero custom `axiom`.
-/

namespace BeyondTransformerEdvm.WorkerTier1TrimAndCadenceLaw

open LeanPoo.Verification
open BeyondTransformerEdvm.ColdExpertTrimAndDaemonFederationLaw

/-! ## `WTC-1`: Worker-Hosted `Tier-1` Cross-Vocab Probe Admission & Live-KV Coherence -/

/-- Decides whether the isolated GPU worker may execute a `Tier-1` cross-vocab
    margin probe (`+op-idwr-full-tier1-probe+`):
    - `0` = fail-closed skip (shutting down, slot unloaded, graph not ready,
            foreground user turns active, kernel VM pressure elevated, or
            empty/oversized UTF-8 prompt/lemma payload; `0` GPU waves, `0` KV mutation)
    - `1` = execute real `1`-TG shortlist aligned margin verification on the loaded
            model session, then cleanly reset KV (`liveKvLen = gpuProgPos = 0`)
            and increment `kvGen`. -/
def workerTier1ProbeAdmission
    (shuttingDown slotLoaded progReady : Bool)
    (activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes : Nat) : Nat :=
  if shuttingDown || !slotLoaded || !progReady ||
     decide (0 < activeTurns) || decide (0 < vmPressure) ||
     decide (promptBytes = 0) || decide (lemmaBytes = 0) ||
     decide (maxPromptBytes < promptBytes) || decide (maxLemmaBytes < lemmaBytes) then
    0
  else
    1

structure WorkerKvState where
  liveKvLen  : Nat
  gpuProgPos : Nat
  kvGen      : Nat
  deriving DecidableEq, Repr

/-- Post-probe worker KV state transition induced by `WTC-1`. -/
def workerTier1PostProbeState (admit : Nat) (st : WorkerKvState) : WorkerKvState :=
  if admit = 1 then
    { liveKvLen := 0, gpuProgPos := 0, kvGen := st.kvGen + 1 }
  else
    st

/-- `WTC-1a`: Active foreground user turns (`activeTurns > 0`) ALWAYS block worker `Tier-1` probes. -/
theorem wtc1_never_preempts_active_turn
    (shuttingDown slotLoaded progReady : Bool)
    (activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes : Nat)
    (hBusy : 0 < activeTurns) :
    workerTier1ProbeAdmission shuttingDown slotLoaded progReady
      activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes = 0 := by
  unfold workerTier1ProbeAdmission
  have h1 : decide (0 < activeTurns) = true := decide_eq_true hBusy
  simp [h1]

/-- `WTC-1b`: Unloaded worker slots NEVER trigger unsolicited multi-GB cold loads for `Tier-1` probes. -/
theorem wtc1_never_cold_loads_unloaded_slot
    (shuttingDown progReady : Bool)
    (activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes : Nat) :
    workerTier1ProbeAdmission shuttingDown false progReady
      activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes = 0 := by
  simp [workerTier1ProbeAdmission]

/-- `WTC-1c`: Kernel VM pressure (`vmPressure > 0`) ALWAYS blocks worker `Tier-1` probes. -/
theorem wtc1_never_runs_under_vm_pressure
    (shuttingDown slotLoaded progReady : Bool)
    (activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes : Nat)
    (hPr : 0 < vmPressure) :
    workerTier1ProbeAdmission shuttingDown slotLoaded progReady
      activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes = 0 := by
  unfold workerTier1ProbeAdmission
  have h1 : decide (0 < vmPressure) = true := decide_eq_true hPr
  simp [h1]

/-- `WTC-1d`: Empty or oversized prompt/lemma UTF-8 payloads are rejected fail-closed (`0`). -/
theorem wtc1_rejects_invalid_payload_bounds
    (shuttingDown slotLoaded progReady : Bool)
    (activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes : Nat)
    (hBad : promptBytes = 0 ∨ lemmaBytes = 0 ∨ maxPromptBytes < promptBytes ∨ maxLemmaBytes < lemmaBytes) :
    workerTier1ProbeAdmission shuttingDown slotLoaded progReady
      activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes = 0 := by
  unfold workerTier1ProbeAdmission
  rcases hBad with h0 | h1 | h2 | h3
  · simp [h0]
  · simp [h1]
  · have hb : decide (maxPromptBytes < promptBytes) = true := decide_eq_true h2
    simp [hb]
  · have hb : decide (maxLemmaBytes < lemmaBytes) = true := decide_eq_true h3
    simp [hb]

/-- `WTC-1e`: Idle, loaded, calm worker with valid payload bounds admits real GPU `Tier-1` probe (`1`). -/
theorem wtc1_admits_idle_loaded_healthy
    (promptBytes lemmaBytes maxPromptBytes maxLemmaBytes : Nat)
    (hpPos : 0 < promptBytes) (hlPos : 0 < lemmaBytes)
    (hpMax : promptBytes <= maxPromptBytes) (hlMax : lemmaBytes <= maxLemmaBytes) :
    workerTier1ProbeAdmission false true true 0 0 promptBytes lemmaBytes maxPromptBytes maxLemmaBytes = 1 := by
  unfold workerTier1ProbeAdmission
  have h1 : decide (promptBytes = 0) = false := decide_eq_false (by omega)
  have h2 : decide (lemmaBytes = 0) = false := decide_eq_false (by omega)
  have h3 : decide (maxPromptBytes < promptBytes) = false := decide_eq_false (by omega)
  have h4 : decide (maxLemmaBytes < lemmaBytes) = false := decide_eq_false (by omega)
  simp [h1, h2, h3, h4]

/-- `WTC-1f`: Executing a probe leaves `liveKvLen == gpuProgPos == 0` (zero cross-request KV bleed)
    and strictly advances `kvGen` so concurrent quiescent actors abort safely. -/
theorem wtc1_executed_probe_preserves_kv_coherence_and_bumps_gen (st : WorkerKvState) :
    let st' := workerTier1PostProbeState 1 st
    st'.liveKvLen = st'.gpuProgPos ∧ st'.liveKvLen = 0 ∧ st'.kvGen = st.kvGen + 1 := by
  simp [workerTier1PostProbeState]

/-- `WTC-1g`: Skipping a probe (`admit = 0`) causes zero mutation to worker KV state or generation. -/
theorem wtc1_skipped_probe_zero_mutation (st : WorkerKvState) :
    workerTier1PostProbeState 0 st = st := by
  simp [workerTier1PostProbeState]

/-! ## `WTC-2`: Monotonic Worker-to-Coordinator Cold-Expert Trim Telemetry Merge -/

/-- Validates whether an incoming worker `cold_expert_trim` snapshot may replace
    the coordinator's cached telemetry snapshot without counter regression or
    accounting contradiction (`async + sync == trims`, `urgent <= sync`). -/
def workerTrimSnapshotAccept
    (prevTrims prevBytesMib prevSpans
     candTrims candAsync candSync candUrgent candBytesMib candSpans : Nat) : Bool :=
  decide (candAsync + candSync = candTrims) &&
  decide (candUrgent <= candSync) &&
  decide (prevTrims <= candTrims) &&
  decide (prevBytesMib <= candBytesMib) &&
  decide (prevSpans <= candSpans)

structure WorkerTrimSnapshot where
  trims    : Nat
  asyncCnt : Nat
  syncCnt  : Nat
  urgent   : Nat
  bytesMib : Nat
  spans    : Nat
  deriving DecidableEq, Repr

def workerTrimSnapshotMerge (prev cand : WorkerTrimSnapshot) : WorkerTrimSnapshot :=
  if workerTrimSnapshotAccept
       prev.trims prev.bytesMib prev.spans
       cand.trims cand.asyncCnt cand.syncCnt cand.urgent cand.bytesMib cand.spans then
    cand
  else
    prev

/-- `WTC-2a`: Out-of-order RPC snapshots with regressing trim count are ALWAYS rejected. -/
theorem wtc2_rejects_regressing_trims
    (prevTrims prevBytesMib prevSpans
     candTrims candAsync candSync candUrgent candBytesMib candSpans : Nat)
    (hReg : candTrims < prevTrims) :
    workerTrimSnapshotAccept
      prevTrims prevBytesMib prevSpans
      candTrims candAsync candSync candUrgent candBytesMib candSpans = false := by
  unfold workerTrimSnapshotAccept
  have h1 : decide (prevTrims <= candTrims) = false := decide_eq_false (by omega)
  simp [h1]

/-- `WTC-2b`: Inconsistent partition (`async + sync != trims`) is ALWAYS rejected. -/
theorem wtc2_rejects_inconsistent_partition
    (prevTrims prevBytesMib prevSpans
     candTrims candAsync candSync candUrgent candBytesMib candSpans : Nat)
    (hBad : candAsync + candSync ≠ candTrims) :
    workerTrimSnapshotAccept
      prevTrims prevBytesMib prevSpans
      candTrims candAsync candSync candUrgent candBytesMib candSpans = false := by
  unfold workerTrimSnapshotAccept
  have h1 : decide (candAsync + candSync = candTrims) = false := decide_eq_false hBad
  simp [h1]

/-- `WTC-2c`: `workerTrimSnapshotMerge` preserves monotonicity (`trims`, `bytesMib`, `spans`)
    and exact accounting invariants (`async + sync == trims`, `urgent <= sync`) inductively. -/
theorem wtc2_merge_preserves_monotonicity_and_invariants
    (prev cand : WorkerTrimSnapshot)
    (hPrevPart : prev.asyncCnt + prev.syncCnt = prev.trims)
    (hPrevUrg : prev.urgent <= prev.syncCnt) :
    let out := workerTrimSnapshotMerge prev cand
    prev.trims <= out.trims ∧
    prev.bytesMib <= out.bytesMib ∧
    prev.spans <= out.spans ∧
    out.asyncCnt + out.syncCnt = out.trims ∧
    out.urgent <= out.syncCnt := by
  unfold workerTrimSnapshotMerge
  by_cases hAcc :
      workerTrimSnapshotAccept
        prev.trims prev.bytesMib prev.spans
        cand.trims cand.asyncCnt cand.syncCnt cand.urgent cand.bytesMib cand.spans = true
  · simp [hAcc]
    unfold workerTrimSnapshotAccept at hAcc
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hAcc
    exact ⟨hAcc.1.1.2, hAcc.1.2, hAcc.2, hAcc.1.1.1.1, hAcc.1.1.1.2⟩
  · simp [hAcc, hPrevPart, hPrevUrg]

/-! ## `WTC-3`: Live Multi-Turn `Bucket-3` Split-Merkle Cadence Driving -/

/-- Computes exact `Bucket-3` Split-Merkle cut-set progression after emitting
    `emittedTokens` decoded tokens from a live `delimited-gateway` turn.
    Returns `0` fail-closed if `cutInterval` / `tailLimit` violate `BFL-2`
    (`0 < cutInterval < tailLimit <= 256`); otherwise packs
    `((cutsAdded * 512 + tokensAfter) * 2) + 1`. -/
def gatewayBucket3CadenceStep
    (tokensBefore cutInterval tailLimit emittedTokens : Nat) : Nat :=
  if decide (cutInterval = 0) || decide (tailLimit <= cutInterval) || decide (256 < tailLimit) then
    0
  else
    let total     := tokensBefore + emittedTokens
    let cutsAdded := total / cutInterval
    let toksAfter := total % cutInterval
    ((cutsAdded * 512 + toksAfter) * 2) + 1

/-- `WTC-3a`: Invalid `BFL-2` cadence bounds fail closed (`0`). -/
theorem wtc3_invalid_cadence_rejects_zero
    (tokensBefore cutInterval tailLimit emittedTokens : Nat)
    (hBad : cutInterval = 0 ∨ tailLimit <= cutInterval ∨ 256 < tailLimit) :
    gatewayBucket3CadenceStep tokensBefore cutInterval tailLimit emittedTokens = 0 := by
  unfold gatewayBucket3CadenceStep
  rcases hBad with h0 | h1 | h2
  · simp [h0]
  · have hb : decide (tailLimit <= cutInterval) = true := decide_eq_true h1
    simp [hb]
  · have hb : decide (256 < tailLimit) = true := decide_eq_true h2
    simp [hb]

/-- `WTC-3b`: Valid cadence unpacks exact Euclidean `cutsAdded` and `tokensAfter`,
    with `tokensAfter < cutInterval < tailLimit` strictly enforced after every turn. -/
theorem wtc3_valid_cadence_exact_and_bounded
    (tokensBefore cutInterval tailLimit emittedTokens : Nat)
    (hPos : 0 < cutInterval) (hLt : cutInterval < tailLimit) (hCap : tailLimit <= 256) :
    let packed    := gatewayBucket3CadenceStep tokensBefore cutInterval tailLimit emittedTokens
    let cutsAdded := (packed / 2) / 512
    let toksAfter := (packed / 2) % 512
    packed % 2 = 1 ∧
    cutsAdded = (tokensBefore + emittedTokens) / cutInterval ∧
    toksAfter = (tokensBefore + emittedTokens) % cutInterval ∧
    toksAfter < cutInterval ∧
    toksAfter < tailLimit := by
  unfold gatewayBucket3CadenceStep
  have h1 : decide (cutInterval = 0) = false := decide_eq_false (by omega)
  have h2 : decide (tailLimit <= cutInterval) = false := decide_eq_false (by omega)
  have h3 : decide (256 < tailLimit) = false := decide_eq_false (by omega)
  simp only [h1, h2, h3, Bool.false_or, Bool.false_eq_true, ↓reduceIte]
  have hRemLtCi : (tokensBefore + emittedTokens) % cutInterval < cutInterval :=
    Nat.mod_lt _ hPos
  have hRemLt512 : (tokensBefore + emittedTokens) % cutInterval < 512 := by omega
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · omega
  · omega
  · omega
  · omega
  · omega

/-- `WTC-3c`: Live `gatewayBucket3CadenceStep` inductively preserves `CHF-3`
    `bucket3CadenceTelemetryHealthy` across arbitrary multi-turn decode streams. -/
theorem wtc3_preserves_chf3_cadence_health
    (tokensBefore cutInterval tailLimit emittedTokens maxTailBefore : Nat)
    (hPos : 0 < cutInterval) (hLt : cutInterval < tailLimit) (hCap : tailLimit <= 256)
    (hMaxPrev : maxTailBefore <= cutInterval) :
    let total     := tokensBefore + emittedTokens
    let cutsAdded := total / cutInterval
    let toksAfter := total % cutInterval
    let maxTailAfter := max maxTailBefore (if 0 < cutsAdded then cutInterval else toksAfter)
    bucket3CadenceTelemetryHealthy cutInterval tailLimit toksAfter maxTailAfter = true := by
  have hRemLtCi : (tokensBefore + emittedTokens) % cutInterval < cutInterval :=
    Nat.mod_lt _ hPos
  have hMaxLe : max maxTailBefore (if 0 < (tokensBefore + emittedTokens) / cutInterval
                                    then cutInterval
                                    else (tokensBefore + emittedTokens) % cutInterval) <= cutInterval := by
    split <;> omega
  unfold bucket3CadenceTelemetryHealthy
  simp only [Bool.and_eq_true, decide_eq_true_eq]
  exact ⟨⟨⟨⟨hPos, hLt⟩, hCap⟩, by omega⟩, hMaxLe⟩

/-! ## Constructive Refutations (`refuteOptimization_disproves`) -/

/-- Refutation 1: Ignoring `activeTurns > 0` in worker `Tier-1` admission violates
    zero-interference foreground GPU isolation. -/
structure WorkerProbeRefuteInput where
  activeTurns : Nat
  promptBytes : Nat
  lemmaBytes  : Nat
  deriving DecidableEq, Repr

private def safeWorkerProbe (x : WorkerProbeRefuteInput) : Nat :=
  workerTier1ProbeAdmission false true true x.activeTurns 0 x.promptBytes x.lemmaBytes 4096 256

private def unsafeBusyWorkerProbe (x : WorkerProbeRefuteInput) : Nat :=
  workerTier1ProbeAdmission false true true 0 0 x.promptBytes x.lemmaBytes 4096 256

private def witnessBusyWorkerInput : WorkerProbeRefuteInput :=
  { activeTurns := 1, promptBytes := 48, lemmaBytes := 3 }

theorem wtc1_busy_probe_refuted :
    ¬ (∀ x : WorkerProbeRefuteInput,
        decide (unsafeBusyWorkerProbe x = safeWorkerProbe x) = true) :=
  refuteOptimization_disproves
    [witnessBusyWorkerInput]
    safeWorkerProbe
    unsafeBusyWorkerProbe
    (fun _ safe cand => decide (cand = safe))
    witnessBusyWorkerInput
    (by decide)

/-- Refutation 2: Overwriting coordinator `cold_expert_trim` counters without a
    monotonic guard regresses telemetry under out-of-order worker replies. -/
structure TrimMergeRefuteInput where
  prevTrims : Nat
  candTrims : Nat
  deriving DecidableEq, Repr

private def safeMonotoneTrimCount (x : TrimMergeRefuteInput) : Nat :=
  if workerTrimSnapshotAccept x.prevTrims 0 0 x.candTrims x.candTrims 0 0 0 0
  then x.candTrims
  else x.prevTrims

private def unsafeOverwriteTrimCount (x : TrimMergeRefuteInput) : Nat :=
  x.candTrims

private def witnessOutOfOrderTrim : TrimMergeRefuteInput :=
  { prevTrims := 5, candTrims := 3 }

theorem wtc2_unmonotone_overwrite_refuted :
    ¬ (∀ x : TrimMergeRefuteInput,
        decide (x.prevTrims <= unsafeOverwriteTrimCount x) = true) :=
  refuteOptimization_disproves
    [witnessOutOfOrderTrim]
    safeMonotoneTrimCount
    unsafeOverwriteTrimCount
    (fun x _ cand => decide (x.prevTrims <= cand))
    witnessOutOfOrderTrim
    (by decide)

end BeyondTransformerEdvm.WorkerTier1TrimAndCadenceLaw
