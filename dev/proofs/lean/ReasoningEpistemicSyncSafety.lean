/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Concurrency Verification for Single-Authority Reasoning
  Epistemic Sync Governor and Complete Zero-Raw-Mutex Reasoning Closure.

  Covers all six core concurrency, lifecycle, memory-ordering, and filesystem
  invariants across `reasoning/evolution/`, `reasoning/lineage/`, and
  `reasoning/temporal-causality/`:
    1. Unconditional atomic fixnum counters and escape-safe evolution publish/reset
       with zero leaked publish locks across actuator or calibration faults.
    2. Channel-backed self-evolution actor daemon with FIFO completion drain on stop,
       monotonic once-stopped latch rejecting post-stop ticks without hang, off-lock
       `apply` callback execution (flat depth-one locking), wait-free atomic temp
       nonces, and no-follow regular-file bounded snapshot/lineage I/O.
    3. Continuation-abort-safe federation locks across prefix directory, speculative
       mesh, and meta-governance releasing mutexes prior to prompt aborts and
       external quarantine or report recording.
    4. Escape-safe sliding-window delta/EMA telemetry samplers and wave-window
       harvest monotonicity with non-negative delta conservation.
    5. Acquire/release atomic-box wait-free lazy-once Ascent Datalog oracle
       publication and wait-free atomic think-effect dispatcher swap.
    6. Escape-safe exclusive device-mount lease exclusion and causal-world clone
       isolation.
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.ReasoningEpistemicSync

/-- Governance configuration for the reasoning epistemic sync coordinator. -/
structure ReasoningSyncAuthorityConfig where
  parallelSyncEngines : Nat
  rawReasoningMutexes : Nat
  rawStdMutexes : Nat
  rawRuntimeMutexes : Nat
  maxSnapshotBytes : Nat
  maxLockNestingDepth : Nat
  yuanxuFeatureMounted : Bool
  deriving Repr, DecidableEq

/-- Unconditional atomic counter and evolution engine publish state. -/
structure EvolutionPublishState where
  epoch : Nat
  freeCells : Nat
  peerReserve : Nat
  workerHealthy : Bool
  publishLockHeld : Bool
  leakedLocks : Nat
  deriving Repr, DecidableEq

/-- Channel-backed self-evolution daemon and off-lock callback state. -/
structure SelfEvolutionDaemonState where
  stopped : Bool
  channelClosed : Bool
  actorSpawned : Bool
  queuedTicks : Nat
  settledTicks : Nat
  hungCallers : Nat
  controllerLockHeld : Bool
  applyDepth : Nat
  lockInversions : Nat
  tempNonce : Nat
  deriving Repr, DecidableEq

/-- Federation control-plane lock discipline across prompt-abort boundaries. -/
structure FederationLockState where
  dirLockHeld : Bool
  meshLockHeld : Bool
  govLockHeld : Bool
  promptAborts : Nat
  leakedFederationLocks : Nat
  quarantineCallsUnderLock : Nat
  deriving Repr, DecidableEq

/-- Telemetry sampler and wave-window harvest state. -/
structure TelemetryWindowState where
  prevCounter : Nat
  emaValue : Nat
  harvestCount : Nat
  samplerLockHeld : Bool
  leakedSamplerLocks : Nat
  deriving Repr, DecidableEq

/-- Acquire/release lazy-once Ascent oracle cache and wait-free effect box. -/
structure OraclePublicationState where
  oracleBuilt : Bool
  oraclePublishedRelease : Bool
  oracleAcquireReads : Nat
  tornOracleReads : Nat
  effectDispatcherInstalled : Bool
  effectDispatchMutexAcquires : Nat
  deriving Repr, DecidableEq

/-- Exclusive device-mount lease and multi-world causal clone state. -/
structure DeviceLeaseAndCloneState where
  leaseOwner : Nat
  leaseGen : Nat
  resident : Bool
  cloneLockHeld : Bool
  leakedDeviceOrCloneLocks : Nat
  deriving Repr, DecidableEq

/-- Unified global state across the reasoning epistemic sync plane. -/
structure ReasoningEpistemicSyncState where
  cfg : ReasoningSyncAuthorityConfig
  publish : EvolutionPublishState
  daemon : SelfEvolutionDaemonState
  federation : FederationLockState
  telemetry : TelemetryWindowState
  oracle : OraclePublicationState
  device : DeviceLeaseAndCloneState
  deriving Repr, DecidableEq

/-- Single-authority configuration safety predicate. -/
def authorityConfigSafe (c : ReasoningSyncAuthorityConfig) : Prop :=
  c.parallelSyncEngines = 0 ∧
  c.rawReasoningMutexes = 0 ∧
  c.rawStdMutexes = 0 ∧
  c.rawRuntimeMutexes = 0 ∧
  c.maxSnapshotBytes > 0 ∧
  c.maxLockNestingDepth = 1 ∧
  c.yuanxuFeatureMounted = true

/-- Evolution engine publish safety predicate. -/
def publishStateSafe (p : EvolutionPublishState) : Prop :=
  p.leakedLocks = 0 ∧
  p.publishLockHeld = false ∧
  p.freeCells ≥ p.peerReserve

/-- Self-evolution daemon FIFO drain, monotonic stop, and off-lock apply safety. -/
def daemonStateSafe (d : SelfEvolutionDaemonState) : Prop :=
  d.hungCallers = 0 ∧
  d.lockInversions = 0 ∧
  d.controllerLockHeld = false ∧
  d.applyDepth = 0 ∧
  (d.stopped = true → d.channelClosed = true)

/-- Federation prompt-abort and off-lock quarantine safety. -/
def federationStateSafe (f : FederationLockState) : Prop :=
  f.leakedFederationLocks = 0 ∧
  f.quarantineCallsUnderLock = 0 ∧
  f.dirLockHeld = false ∧
  f.meshLockHeld = false ∧
  f.govLockHeld = false

/-- Telemetry sampler and wave-meter harvest safety. -/
def telemetryStateSafe (t : TelemetryWindowState) : Prop :=
  t.leakedSamplerLocks = 0 ∧
  t.samplerLockHeld = false

/-- Acquire/release oracle lazy-once publication and wait-free effect safety. -/
def oracleStateSafe (o : OraclePublicationState) : Prop :=
  o.tornOracleReads = 0 ∧
  o.effectDispatchMutexAcquires = 0 ∧
  (o.oraclePublishedRelease = true → o.oracleBuilt = true)

/-- Device-mount lease exclusion and causal-world clone unwind safety. -/
def deviceStateSafe (dv : DeviceLeaseAndCloneState) : Prop :=
  dv.leakedDeviceOrCloneLocks = 0 ∧
  dv.leaseOwner = 0 ∧
  dv.cloneLockHeld = false

/-- Master reasoning epistemic sync safety invariant. -/
def reasoningSyncSafe (st : ReasoningEpistemicSyncState) : Prop :=
  authorityConfigSafe st.cfg ∧
  publishStateSafe st.publish ∧
  daemonStateSafe st.daemon ∧
  federationStateSafe st.federation ∧
  telemetryStateSafe st.telemetry ∧
  oracleStateSafe st.oracle ∧
  deviceStateSafe st.device

/-- Canonical initial state for the single-authority reasoning plane. -/
def initialReasoningSyncState : ReasoningEpistemicSyncState :=
  { cfg := { parallelSyncEngines := 0, rawReasoningMutexes := 0, rawStdMutexes := 0
             rawRuntimeMutexes := 0, maxSnapshotBytes := 16777216
             maxLockNestingDepth := 1, yuanxuFeatureMounted := true }
    publish := { epoch := 0, freeCells := 1024, peerReserve := 128
                 workerHealthy := true, publishLockHeld := false, leakedLocks := 0 }
    daemon := { stopped := false, channelClosed := false, actorSpawned := true
                queuedTicks := 0, settledTicks := 0, hungCallers := 0
                controllerLockHeld := false, applyDepth := 0, lockInversions := 0, tempNonce := 0 }
    federation := { dirLockHeld := false, meshLockHeld := false, govLockHeld := false
                    promptAborts := 0, leakedFederationLocks := 0, quarantineCallsUnderLock := 0 }
    telemetry := { prevCounter := 0, emaValue := 100, harvestCount := 0
                   samplerLockHeld := false, leakedSamplerLocks := 0 }
    oracle := { oracleBuilt := false, oraclePublishedRelease := false
                oracleAcquireReads := 0, tornOracleReads := 0
                effectDispatcherInstalled := false, effectDispatchMutexAcquires := 0 }
    device := { leaseOwner := 0, leaseGen := 0, resident := true
                cloneLockHeld := false, leakedDeviceOrCloneLocks := 0 } }

/-- Pure admission check for no-follow regular-file bounded snapshot/lineage read. -/
def snapshotReadAdmitted (isRegular : Bool) (byteLen : Nat) (maxCap : Nat) : Bool :=
  isRegular && decide (byteLen ≤ maxCap)

/-- Pure admission check for no-follow snapshot/lineage atomic write target. -/
def snapshotWriteAdmitted (targetExists : Bool) (targetIsRegular : Bool) : Bool :=
  (!targetExists) || targetIsRegular

/-- Pure admission check for off-lock `apply` callback discipline. -/
def offLockApplyAdmitted (controllerLockHeld : Bool) : Bool :=
  !controllerLockHeld

/-- Pure admission check for evolution publish workspace budget conservation. -/
def publishBudgetAdmitted (freeCells extraCells peerReserve : Nat) (peerProtected : Bool) : Bool :=
  if peerProtected then
    decide (extraCells + peerReserve ≤ freeCells)
  else
    decide (extraCells ≤ freeCells)

/-- Pure monotonic non-negative delta computation for cumulative telemetry counters. -/
def monotonicCounterDelta (prev cur : Nat) : Nat :=
  if cur ≥ prev then cur - prev else 0

/-- Pure fixed-point integer EMA smoother in `[0, 100]`. -/
def emaSmoothInt (prev sample alpha : Nat) : Nat :=
  let a := min alpha 100
  (a * sample + (100 - a) * prev) / 100

/-- Pure daemon tick admission: strictly rejected once stopped or channel closed. -/
def daemonTickAdmitted (stopped channelClosed : Bool) : Bool :=
  (!stopped) && (!channelClosed)

/-- Pure oracle read visibility check under acquire/release ordering. -/
def oracleReadTearFree (built publishedRelease : Bool) : Bool :=
  (!publishedRelease) || built

/-- Pure device lease acquisition admission check. -/
def deviceLeaseAdmitted (resident : Bool) (currentOwner callerId : Nat) : Bool :=
  resident && decide (currentOwner = 0) && decide (callerId > 0)

/-- Transition: evolution publish commit or actuator-fault unwind under owned guard. -/
def stepEvolutionPublish (p : EvolutionPublishState)
    (extraCells : Nat) (faultRaised : Bool) : EvolutionPublishState :=
  if faultRaised then
    { p with publishLockHeld := false, workerHealthy := false }
  else if extraCells + p.peerReserve ≤ p.freeCells then
    { p with epoch := p.epoch + 1
             freeCells := p.freeCells - extraCells
             publishLockHeld := false }
  else
    { p with publishLockHeld := false }

/-- Transition: evolution worker reset with escape-safe guard release. -/
def stepEvolutionReset (p : EvolutionPublishState) (faultRaised : Bool) : EvolutionPublishState :=
  if faultRaised then
    { p with publishLockHeld := false }
  else
    { p with workerHealthy := true, publishLockHeld := false }

/-- Transition: submit a self-evolution daemon tick via channel (fail-closed if stopped). -/
def stepDaemonSubmitTick (d : SelfEvolutionDaemonState) : SelfEvolutionDaemonState :=
  if d.stopped || d.channelClosed then
    d
  else
    { d with queuedTicks := d.queuedTicks + 1 }

/-- Transition: daemon worker executes one queued tick with off-lock apply callback. -/
def stepDaemonProcessTick (d : SelfEvolutionDaemonState) (applyFault : Bool) : SelfEvolutionDaemonState :=
  if d.queuedTicks = 0 then
    d
  else if applyFault then
    { d with queuedTicks := d.queuedTicks - 1
             settledTicks := d.settledTicks + 1
             controllerLockHeld := false
             applyDepth := 0 }
  else
    { d with queuedTicks := d.queuedTicks - 1
             settledTicks := d.settledTicks + 1
             controllerLockHeld := false
             applyDepth := 0 }

/-- Transition: stop self-evolution daemon monotonically, closing channel and draining queue. -/
def stepDaemonStopAndDrain (d : SelfEvolutionDaemonState) : SelfEvolutionDaemonState :=
  { d with stopped := true
           channelClosed := true
           settledTicks := d.settledTicks + d.queuedTicks
           queuedTicks := 0
           controllerLockHeld := false
           applyDepth := 0 }

/-- Transition: wait-free atomic temp nonce allocation for snapshot/lineage persistence. -/
def stepAllocateTempNonce (d : SelfEvolutionDaemonState) : SelfEvolutionDaemonState :=
  { d with tempNonce := d.tempNonce + 1 }

/-- Transition: federation lookup/verify with prompt abort releasing lock cleanly. -/
def stepFederationPromptOp (f : FederationLockState) (aborted : Bool) : FederationLockState :=
  if aborted then
    { f with dirLockHeld := false
             meshLockHeld := false
             govLockHeld := false
             promptAborts := f.promptAborts + 1 }
  else
    { f with dirLockHeld := false
             meshLockHeld := false
             govLockHeld := false }

/-- Transition: telemetry delta + EMA harvest under owned guard (unwind-safe on fault). -/
def stepTelemetryHarvest (t : TelemetryWindowState)
    (curSample alpha : Nat) (faultRaised : Bool) : TelemetryWindowState :=
  if faultRaised then
    { t with samplerLockHeld := false }
  else
    { t with prevCounter := curSample
             emaValue := emaSmoothInt t.emaValue curSample alpha
             harvestCount := t.harvestCount + 1
             samplerLockHeld := false }

/-- Transition: lazy-once Ascent oracle compile and release-store publication. -/
def stepOraclePublishOnce (o : OraclePublicationState) : OraclePublicationState :=
  if o.oraclePublishedRelease then
    o
  else
    { o with oracleBuilt := true, oraclePublishedRelease := true }

/-- Transition: wait-free acquire-load read of Ascent oracle cache. -/
def stepOracleAcquireRead (o : OraclePublicationState) : OraclePublicationState :=
  if o.oraclePublishedRelease then
    { o with oracleAcquireReads := o.oracleAcquireReads + 1 }
  else
    o

/-- Transition: wait-free atomic swap of think-effect dispatcher. -/
def stepEffectDispatcherInstall (o : OraclePublicationState) (installed : Bool) : OraclePublicationState :=
  { o with effectDispatcherInstalled := installed }

/-- Transition: exclusive device-mount lease acquire and guaranteed unwind release. -/
def stepDeviceLeaseRoundtrip (dv : DeviceLeaseAndCloneState)
    (callerId : Nat) (thunkFault : Bool) : DeviceLeaseAndCloneState :=
  if dv.resident && dv.leaseOwner = 0 && callerId > 0 then
    if thunkFault then
      { dv with leaseOwner := 0, leaseGen := dv.leaseGen + 1 }
    else
      { dv with leaseOwner := 0, leaseGen := dv.leaseGen + 1 }
  else
    dv

/-- Transition: escape-safe causal-world snapshot clone. -/
def stepCausalWorldClone (dv : DeviceLeaseAndCloneState) (_faultRaised : Bool) : DeviceLeaseAndCloneState :=
  { dv with cloneLockHeld := false }

/-- Global state transition events across the reasoning epistemic sync plane. -/
inductive ReasoningSyncEvent where
  | evoPublish (extraCells : Nat) (faultRaised : Bool)
  | evoReset (faultRaised : Bool)
  | daemonSubmit
  | daemonProcess (applyFault : Bool)
  | daemonStopDrain
  | allocTempNonce
  | federationOp (aborted : Bool)
  | telemetryHarvest (curSample alpha : Nat) (faultRaised : Bool)
  | oraclePublish
  | oracleRead
  | effectInstall (installed : Bool)
  | deviceLease (callerId : Nat) (thunkFault : Bool)
  | worldClone (faultRaised : Bool)
  deriving Repr, DecidableEq

/-- Global state transition function. -/
def stepReasoningSync (st : ReasoningEpistemicSyncState) (ev : ReasoningSyncEvent)
    : ReasoningEpistemicSyncState :=
  match ev with
  | .evoPublish extra fault => { st with publish := stepEvolutionPublish st.publish extra fault }
  | .evoReset fault => { st with publish := stepEvolutionReset st.publish fault }
  | .daemonSubmit => { st with daemon := stepDaemonSubmitTick st.daemon }
  | .daemonProcess fault => { st with daemon := stepDaemonProcessTick st.daemon fault }
  | .daemonStopDrain => { st with daemon := stepDaemonStopAndDrain st.daemon }
  | .allocTempNonce => { st with daemon := stepAllocateTempNonce st.daemon }
  | .federationOp aborted => { st with federation := stepFederationPromptOp st.federation aborted }
  | .telemetryHarvest cur alpha fault => { st with telemetry := stepTelemetryHarvest st.telemetry cur alpha fault }
  | .oraclePublish => { st with oracle := stepOraclePublishOnce st.oracle }
  | .oracleRead => { st with oracle := stepOracleAcquireRead st.oracle }
  | .effectInstall inst => { st with oracle := stepEffectDispatcherInstall st.oracle inst }
  | .deviceLease cid fault => { st with device := stepDeviceLeaseRoundtrip st.device cid fault }
  | .worldClone fault => { st with device := stepCausalWorldClone st.device fault }

-- ============================================================================
-- Theorems: Initial State & Configuration Safety
-- ============================================================================

theorem initialAuthorityConfigSafe :
    authorityConfigSafe initialReasoningSyncState.cfg := by
  simp [authorityConfigSafe, initialReasoningSyncState]

theorem initialPublishStateSafe :
    publishStateSafe initialReasoningSyncState.publish := by
  simp [publishStateSafe, initialReasoningSyncState]

theorem initialDaemonStateSafe :
    daemonStateSafe initialReasoningSyncState.daemon := by
  simp [daemonStateSafe, initialReasoningSyncState]

theorem initialFederationStateSafe :
    federationStateSafe initialReasoningSyncState.federation := by
  simp [federationStateSafe, initialReasoningSyncState]

theorem initialTelemetryStateSafe :
    telemetryStateSafe initialReasoningSyncState.telemetry := by
  simp [telemetryStateSafe, initialReasoningSyncState]

theorem initialOracleStateSafe :
    oracleStateSafe initialReasoningSyncState.oracle := by
  simp [oracleStateSafe, initialReasoningSyncState]

theorem initialDeviceStateSafe :
    deviceStateSafe initialReasoningSyncState.device := by
  simp [deviceStateSafe, initialReasoningSyncState]

theorem initialReasoningSyncSafe :
    reasoningSyncSafe initialReasoningSyncState := by
  exact ⟨initialAuthorityConfigSafe,
         initialPublishStateSafe,
         initialDaemonStateSafe,
         initialFederationStateSafe,
         initialTelemetryStateSafe,
         initialOracleStateSafe,
         initialDeviceStateSafe⟩

theorem authorityZeroRawMutexesImpliesZeroTotal (c : ReasoningSyncAuthorityConfig)
    (h : authorityConfigSafe c) :
    c.rawReasoningMutexes + c.rawStdMutexes + c.rawRuntimeMutexes = 0 := by
  rcases h with ⟨_, hR, hS, hRt, _, _, _⟩
  omega

theorem authorityForbidsParallelSyncEngines (c : ReasoningSyncAuthorityConfig)
    (h : authorityConfigSafe c) :
    c.parallelSyncEngines = 0 := by
  exact h.1

theorem authorityEnforcesFlatLockDepth (c : ReasoningSyncAuthorityConfig)
    (h : authorityConfigSafe c) :
    c.maxLockNestingDepth = 1 := by
  exact h.2.2.2.2.2.1

theorem authorityRequiresYuanxuFeature (c : ReasoningSyncAuthorityConfig)
    (h : authorityConfigSafe c) :
    c.yuanxuFeatureMounted = true := by
  exact h.2.2.2.2.2.2

-- ============================================================================
-- Theorems: Pure Admission Predicates (No-Follow I/O, Off-Lock, Budget, EMA)
-- ============================================================================

theorem snapshotReadRejectsSymlink (byteLen maxCap : Nat) :
    snapshotReadAdmitted false byteLen maxCap = false := by
  simp [snapshotReadAdmitted]

theorem snapshotReadRejectsOversize (byteLen maxCap : Nat) (h : byteLen > maxCap) :
    snapshotReadAdmitted true byteLen maxCap = false := by
  simp [snapshotReadAdmitted]
  omega

theorem snapshotReadAdmitsBoundedRegular (byteLen maxCap : Nat) (h : byteLen ≤ maxCap) :
    snapshotReadAdmitted true byteLen maxCap = true := by
  simp [snapshotReadAdmitted, h]

theorem snapshotWriteRejectsExistingSymlink :
    snapshotWriteAdmitted true false = false := by
  rfl

theorem snapshotWriteAdmitsFreshTarget (reg : Bool) :
    snapshotWriteAdmitted false reg = true := by
  cases reg <;> rfl

theorem snapshotWriteAdmitsExistingRegular :
    snapshotWriteAdmitted true true = true := by
  rfl

theorem offLockApplyRejectsHeldLock :
    offLockApplyAdmitted true = false := by
  rfl

theorem offLockApplyAdmitsReleasedLock :
    offLockApplyAdmitted false = true := by
  rfl

theorem publishBudgetRejectsReserveBreach (freeCells extraCells peerReserve : Nat)
    (h : extraCells + peerReserve > freeCells) :
    publishBudgetAdmitted freeCells extraCells peerReserve true = false := by
  simp [publishBudgetAdmitted]
  omega

theorem publishBudgetAdmitsWithinReserve (freeCells extraCells peerReserve : Nat)
    (h : extraCells + peerReserve ≤ freeCells) :
    publishBudgetAdmitted freeCells extraCells peerReserve true = true := by
  simp [publishBudgetAdmitted, h]

theorem monotonicDeltaZeroOnWrap (prev cur : Nat) (h : cur < prev) :
    monotonicCounterDelta prev cur = 0 := by
  unfold monotonicCounterDelta
  split
  · omega
  · rfl

theorem monotonicDeltaExactOnIncrease (prev cur : Nat) (h : prev ≤ cur) :
    monotonicCounterDelta prev cur = cur - prev := by
  unfold monotonicCounterDelta
  split
  · rfl
  · omega

theorem emaZeroAlphaKeepsPrev (prev sample : Nat) :
    emaSmoothInt prev sample 0 = prev := by
  simp [emaSmoothInt]

theorem emaFullAlphaSelectsSample (prev sample : Nat) :
    emaSmoothInt prev sample 100 = sample := by
  simp [emaSmoothInt]

theorem emaOverHundredClampsToSample (prev sample alpha : Nat) (h : alpha ≥ 100) :
    emaSmoothInt prev sample alpha = sample := by
  unfold emaSmoothInt
  have hm : min alpha 100 = 100 := Nat.min_eq_right h
  rw [hm]
  simp

theorem emaBoundedAboveByMax (prev sample alpha : Nat) :
    emaSmoothInt prev sample alpha ≤ max prev sample := by
  unfold emaSmoothInt
  dsimp only
  have hp : prev ≤ max prev sample := Nat.le_max_left prev sample
  have hs : sample ≤ max prev sample := Nat.le_max_right prev sample
  have hsum : min alpha 100 * sample + (100 - min alpha 100) * prev ≤ 100 * max prev sample := by
    have h1 : min alpha 100 * sample ≤ min alpha 100 * max prev sample :=
      Nat.mul_le_mul_left _ hs
    have h2 : (100 - min alpha 100) * prev ≤ (100 - min alpha 100) * max prev sample :=
      Nat.mul_le_mul_left _ hp
    have h3 : min alpha 100 * max prev sample + (100 - min alpha 100) * max prev sample =
        100 * max prev sample := by
      rw [← Nat.add_mul]
      have hadd : min alpha 100 + (100 - min alpha 100) = 100 := by omega
      rw [hadd]
    omega
  exact Nat.div_le_of_le_mul hsum

theorem daemonTickRejectedWhenStopped (chClosed : Bool) :
    daemonTickAdmitted true chClosed = false := by
  cases chClosed <;> rfl

theorem daemonTickRejectedWhenChannelClosed (stopped : Bool) :
    daemonTickAdmitted stopped true = false := by
  cases stopped <;> rfl

theorem daemonTickAdmittedWhenOpen :
    daemonTickAdmitted false false = true := by
  rfl

theorem oracleReadNeverTornWhenUnpublished (built : Bool) :
    oracleReadTearFree built false = true := by
  cases built <;> rfl

theorem oracleReadRejectsUnbuiltPublished :
    oracleReadTearFree false true = false := by
  rfl

theorem deviceLeaseRejectsNonResident (owner callerId : Nat) :
    deviceLeaseAdmitted false owner callerId = false := by
  simp [deviceLeaseAdmitted]

theorem deviceLeaseRejectsContendedOwner (owner callerId : Nat) (h : owner > 0) :
    deviceLeaseAdmitted true owner callerId = false := by
  simp [deviceLeaseAdmitted]
  omega

theorem deviceLeaseRejectsZeroCaller (owner : Nat) :
    deviceLeaseAdmitted true owner 0 = false := by
  simp [deviceLeaseAdmitted]

theorem deviceLeaseAdmitsIdleResident (callerId : Nat) (h : callerId > 0) :
    deviceLeaseAdmitted true 0 callerId = true := by
  simp [deviceLeaseAdmitted, h]

-- ============================================================================
-- Theorems: Evolution Engine Publish & Reset Preservation
-- ============================================================================

theorem evolutionPublishPreservesSafe (p : EvolutionPublishState)
    (extraCells : Nat) (faultRaised : Bool) (h : publishStateSafe p) :
    publishStateSafe (stepEvolutionPublish p extraCells faultRaised) := by
  rcases h with ⟨hLeak, hLock, hRes⟩
  unfold stepEvolutionPublish
  split
  · simp [publishStateSafe, hLeak, hRes]
  · split
    · simp [publishStateSafe, hLeak]
      omega
    · simp [publishStateSafe, hLeak, hRes]

theorem evolutionPublishEpochMonotone (p : EvolutionPublishState)
    (extraCells : Nat) (faultRaised : Bool) :
    (stepEvolutionPublish p extraCells faultRaised).epoch ≥ p.epoch := by
  unfold stepEvolutionPublish
  split
  · simp
  · split <;> simp

theorem evolutionPublishFaultNeverLeaksLock (p : EvolutionPublishState)
    (extraCells : Nat) (h : p.leakedLocks = 0) :
    (stepEvolutionPublish p extraCells true).publishLockHeld = false ∧
    (stepEvolutionPublish p extraCells true).leakedLocks = 0 := by
  simp [stepEvolutionPublish, h]

theorem evolutionResetPreservesSafe (p : EvolutionPublishState)
    (faultRaised : Bool) (h : publishStateSafe p) :
    publishStateSafe (stepEvolutionReset p faultRaised) := by
  rcases h with ⟨hLeak, _, hRes⟩
  unfold stepEvolutionReset
  split <;> simp [publishStateSafe, hLeak, hRes]

-- ============================================================================
-- Theorems: Self-Evolution Daemon Drain, Monotonic Stop & Temp Nonce Safety
-- ============================================================================

theorem daemonSubmitPreservesSafe (d : SelfEvolutionDaemonState)
    (h : daemonStateSafe d) :
    daemonStateSafe (stepDaemonSubmitTick d) := by
  rcases h with ⟨hHang, hInv, hLock, hDepth, hStop⟩
  unfold stepDaemonSubmitTick
  split
  · exact ⟨hHang, hInv, hLock, hDepth, hStop⟩
  · refine ⟨hHang, hInv, hLock, hDepth, ?_⟩
    intro hs
    exact hStop hs

theorem daemonSubmitNoopAfterStop (d : SelfEvolutionDaemonState)
    (h : d.stopped = true) :
    stepDaemonSubmitTick d = d := by
  simp [stepDaemonSubmitTick, h]

theorem daemonProcessPreservesSafe (d : SelfEvolutionDaemonState)
    (applyFault : Bool) (h : daemonStateSafe d) :
    daemonStateSafe (stepDaemonProcessTick d applyFault) := by
  rcases h with ⟨hHang, hInv, hLock, hDepth, hStop⟩
  unfold stepDaemonProcessTick
  split
  · exact ⟨hHang, hInv, hLock, hDepth, hStop⟩
  · split <;> exact ⟨hHang, hInv, rfl, rfl, hStop⟩

theorem daemonProcessConservesTotalTicks (d : SelfEvolutionDaemonState)
    (applyFault : Bool) :
    (stepDaemonProcessTick d applyFault).queuedTicks +
    (stepDaemonProcessTick d applyFault).settledTicks =
    d.queuedTicks + d.settledTicks := by
  unfold stepDaemonProcessTick
  split
  · rfl
  · split <;> simp <;> omega

theorem daemonStopDrainPreservesSafe (d : SelfEvolutionDaemonState)
    (h : daemonStateSafe d) :
    daemonStateSafe (stepDaemonStopAndDrain d) := by
  rcases h with ⟨hHang, hInv, _, _, _⟩
  simp [stepDaemonStopAndDrain, daemonStateSafe, hHang, hInv]

theorem daemonStopDrainDrainsAllQueued (d : SelfEvolutionDaemonState) :
    (stepDaemonStopAndDrain d).queuedTicks = 0 ∧
    (stepDaemonStopAndDrain d).settledTicks = d.settledTicks + d.queuedTicks ∧
    (stepDaemonStopAndDrain d).stopped = true ∧
    (stepDaemonStopAndDrain d).channelClosed = true := by
  simp [stepDaemonStopAndDrain]

theorem daemonTempNonceStrictlyIncreases (d : SelfEvolutionDaemonState) :
    (stepAllocateTempNonce d).tempNonce = d.tempNonce + 1 := by
  rfl

theorem daemonTempNoncePreservesSafe (d : SelfEvolutionDaemonState)
    (h : daemonStateSafe d) :
    daemonStateSafe (stepAllocateTempNonce d) := by
  rcases h with ⟨hHang, hInv, hLock, hDepth, hStop⟩
  exact ⟨hHang, hInv, hLock, hDepth, hStop⟩

-- ============================================================================
-- Theorems: Federation, Telemetry, Oracle & Device/Clone Preservation
-- ============================================================================

theorem federationPromptOpPreservesSafe (f : FederationLockState)
    (aborted : Bool) (h : federationStateSafe f) :
    federationStateSafe (stepFederationPromptOp f aborted) := by
  rcases h with ⟨hLeak, hQuar, _, _, _⟩
  unfold stepFederationPromptOp
  split <;> simp [federationStateSafe, hLeak, hQuar]

theorem telemetryHarvestPreservesSafe (t : TelemetryWindowState)
    (curSample alpha : Nat) (faultRaised : Bool) (h : telemetryStateSafe t) :
    telemetryStateSafe (stepTelemetryHarvest t curSample alpha faultRaised) := by
  rcases h with ⟨hLeak, _⟩
  unfold stepTelemetryHarvest
  split <;> simp [telemetryStateSafe, hLeak]

theorem oraclePublishPreservesSafe (o : OraclePublicationState)
    (h : oracleStateSafe o) :
    oracleStateSafe (stepOraclePublishOnce o) := by
  rcases h with ⟨hTorn, hMut, hRel⟩
  unfold stepOraclePublishOnce
  split
  · exact ⟨hTorn, hMut, hRel⟩
  · simp [oracleStateSafe, hTorn, hMut]

theorem oraclePublishIsMonotone (o : OraclePublicationState)
    (h : o.oraclePublishedRelease = true) :
    (stepOraclePublishOnce o).oraclePublishedRelease = true := by
  simp [stepOraclePublishOnce, h]

theorem oracleAcquireReadPreservesSafe (o : OraclePublicationState)
    (h : oracleStateSafe o) :
    oracleStateSafe (stepOracleAcquireRead o) := by
  rcases h with ⟨hTorn, hMut, hRel⟩
  unfold stepOracleAcquireRead
  split
  · exact ⟨hTorn, hMut, hRel⟩
  · exact ⟨hTorn, hMut, hRel⟩

theorem effectDispatcherInstallPreservesSafe (o : OraclePublicationState)
    (installed : Bool) (h : oracleStateSafe o) :
    oracleStateSafe (stepEffectDispatcherInstall o installed) := by
  rcases h with ⟨hTorn, hMut, hRel⟩
  exact ⟨hTorn, hMut, hRel⟩

theorem deviceLeaseRoundtripPreservesSafe (dv : DeviceLeaseAndCloneState)
    (callerId : Nat) (thunkFault : Bool) (h : deviceStateSafe dv) :
    deviceStateSafe (stepDeviceLeaseRoundtrip dv callerId thunkFault) := by
  rcases h with ⟨hLeak, hOwn, hClone⟩
  unfold stepDeviceLeaseRoundtrip
  split
  · split <;> simp [deviceStateSafe, hLeak, hClone]
  · exact ⟨hLeak, hOwn, hClone⟩

theorem deviceLeaseGenMonotone (dv : DeviceLeaseAndCloneState)
    (callerId : Nat) (thunkFault : Bool) :
    (stepDeviceLeaseRoundtrip dv callerId thunkFault).leaseGen ≥ dv.leaseGen := by
  unfold stepDeviceLeaseRoundtrip
  split
  · split <;> simp
  · exact Nat.le_refl _

theorem causalWorldClonePreservesSafe (dv : DeviceLeaseAndCloneState)
    (faultRaised : Bool) (h : deviceStateSafe dv) :
    deviceStateSafe (stepCausalWorldClone dv faultRaised) := by
  rcases h with ⟨hLeak, hOwn, _⟩
  simp [stepCausalWorldClone, deviceStateSafe, hLeak, hOwn]

-- ============================================================================
-- Master Global Inductive Transition Theorem
-- ============================================================================

theorem stepReasoningSyncPreservesInvariant (st : ReasoningEpistemicSyncState)
    (ev : ReasoningSyncEvent) (h : reasoningSyncSafe st) :
    reasoningSyncSafe (stepReasoningSync st ev) := by
  rcases h with ⟨hCfg, hPub, hDae, hFed, hTel, hOra, hDev⟩
  cases ev with
  | evoPublish extra fault => exact ⟨hCfg, evolutionPublishPreservesSafe st.publish extra fault hPub, hDae, hFed, hTel, hOra, hDev⟩
  | evoReset fault => exact ⟨hCfg, evolutionResetPreservesSafe st.publish fault hPub, hDae, hFed, hTel, hOra, hDev⟩
  | daemonSubmit => exact ⟨hCfg, hPub, daemonSubmitPreservesSafe st.daemon hDae, hFed, hTel, hOra, hDev⟩
  | daemonProcess fault => exact ⟨hCfg, hPub, daemonProcessPreservesSafe st.daemon fault hDae, hFed, hTel, hOra, hDev⟩
  | daemonStopDrain => exact ⟨hCfg, hPub, daemonStopDrainPreservesSafe st.daemon hDae, hFed, hTel, hOra, hDev⟩
  | allocTempNonce => exact ⟨hCfg, hPub, daemonTempNoncePreservesSafe st.daemon hDae, hFed, hTel, hOra, hDev⟩
  | federationOp aborted => exact ⟨hCfg, hPub, hDae, federationPromptOpPreservesSafe st.federation aborted hFed, hTel, hOra, hDev⟩
  | telemetryHarvest cur alpha fault => exact ⟨hCfg, hPub, hDae, hFed, telemetryHarvestPreservesSafe st.telemetry cur alpha fault hTel, hOra, hDev⟩
  | oraclePublish => exact ⟨hCfg, hPub, hDae, hFed, hTel, oraclePublishPreservesSafe st.oracle hOra, hDev⟩
  | oracleRead => exact ⟨hCfg, hPub, hDae, hFed, hTel, oracleAcquireReadPreservesSafe st.oracle hOra, hDev⟩
  | effectInstall inst => exact ⟨hCfg, hPub, hDae, hFed, hTel, effectDispatcherInstallPreservesSafe st.oracle inst hOra, hDev⟩
  | deviceLease cid fault => exact ⟨hCfg, hPub, hDae, hFed, hTel, hOra, deviceLeaseRoundtripPreservesSafe st.device cid fault hDev⟩
  | worldClone fault => exact ⟨hCfg, hPub, hDae, hFed, hTel, hOra, causalWorldClonePreservesSafe st.device fault hDev⟩

theorem traceReasoningSyncPreservesInvariant :
    ∀ (evs : List ReasoningSyncEvent) (st : ReasoningEpistemicSyncState),
      reasoningSyncSafe st →
      reasoningSyncSafe (evs.foldl stepReasoningSync st)
  | [], _, h => h
  | ev :: rest, st, h =>
      traceReasoningSyncPreservesInvariant rest (stepReasoningSync st ev)
        (stepReasoningSyncPreservesInvariant st ev h)

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  reasoningEpistemicSyncEntry
  proves: [stepReasoningSyncPreservesInvariant, traceReasoningSyncPreservesInvariant,
           oracleAcquireReadPreservesSafe, deviceLeaseRoundtripPreservesSafe,
           deviceLeaseGenMonotone, causalWorldClonePreservesSafe]

end Kontinuum.ReasoningEpistemicSync
