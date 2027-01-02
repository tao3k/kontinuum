/-
  Epistemic Execution Backbone Coherency & Ten-Engine Silicon Closure Safety Proofs
  (`dev/proofs/lean/EpistemicExecutionBackboneSafety.lean`):

  Machine-checked formal verification of the unified epistemic execution backbone
  binding the lock-free Plane-A seqlock arena, lattice session supersession,
  eight-engine frontier governance, margin-certified depth-adaptive early exit,
  and single-node constant-memory asymmetric-silicon streaming engine.

  Standalone self-contained proof module checked with `-DwarningAsError=true`
  and zero external dependencies or unproven obligations.
-/

namespace Kontinuum.EpistemicExecutionBackboneSafety

-- ============================================================================
-- Core State Models
-- ============================================================================

structure PlaneASlot where
  seqVer    : Nat     -- bit zero = writing, bit one = invalidated
  domainTag : Nat
  epochGen  : Nat
  payload   : Nat
  deriving DecidableEq, Repr

structure BackboneState where
  closed              : Bool
  graphEpoch          : Nat
  rewindEpoch         : Nat
  godelianEpoch       : Nat
  dredEpoch           : Nat
  siliconFenceOpen    : Bool
  certGraphEpoch      : Nat
  certRewindEpoch     : Nat
  certGodelianEpoch   : Nat
  certDredEpoch       : Nat
  tenEnginesSafe      : Bool
  zeroGpuClosures     : Nat
  savedDepthBytes     : Nat
  staleExecBlocked    : Nat
  totalDramBytesSaved : Nat
  deriving DecidableEq, Repr

structure DepthStreamQuery where
  layer           : Nat
  totalLayers     : Nat
  minRecLayer     : Nat
  tailRecDelta    : Nat
  margin          : Nat
  remBound        : Nat
  checkUs         : Nat
  sliceUs         : Nat
  layerBytes      : Nat
  cubeReadBank    : Nat
  vecWriteBank    : Nat
  powerMw         : Nat
  thermalCapMw    : Nat
  ubKib           : Nat
  prefetchUs      : Nat
  computeUs       : Nat
  deriving DecidableEq, Repr

-- ============================================================================
-- Predicates & Transition Functions
-- ============================================================================

def planeASlotReadable (slot : PlaneASlot) (reqDomain : Nat) : Bool :=
  (slot.seqVer % 4 == 0) && (slot.epochGen > 0) && (slot.domainTag == reqDomain)

def seqlockReadAdmissible (seqBefore seqAfter domainTag reqDomain epochGen : Nat) : Bool :=
  (seqBefore % 4 == 0) &&
  (seqBefore == seqAfter) &&
  (epochGen > 0) &&
  (domainTag == reqDomain)

def evictPlaneASlot (slot : PlaneASlot) : PlaneASlot :=
  { seqVer    := (slot.seqVer - (slot.seqVer % 4)) + 6
  , domainTag := 0
  , epochGen  := 0
  , payload   := 0 }

def siliconEpochMatches (st : BackboneState) (reqGraph reqRewind reqGodelian reqDred : Nat) : Bool :=
  (!st.closed) &&
  st.tenEnginesSafe &&
  st.siliconFenceOpen &&
  (st.certGraphEpoch == st.graphEpoch) &&
  (st.certRewindEpoch == st.rewindEpoch) &&
  (st.certGodelianEpoch == st.godelianEpoch) &&
  (st.certDredEpoch == st.dredEpoch) &&
  (reqGraph == st.graphEpoch) &&
  (reqRewind == st.rewindEpoch) &&
  (reqGodelian == st.godelianEpoch) &&
  (reqDred == st.dredEpoch)

def residualEpochMatches (st : BackboneState) (reqGraph reqRewind reqDred : Nat) : Bool :=
  (!st.closed) &&
  st.tenEnginesSafe &&
  (reqGraph == st.graphEpoch) &&
  (reqRewind == st.rewindEpoch) &&
  (reqDred == st.dredEpoch)

def applySupersessionShift (st : BackboneState) : BackboneState :=
  { st with
    dredEpoch        := st.dredEpoch + 1
  , rewindEpoch      := st.rewindEpoch + 1
  , siliconFenceOpen := false }

def applyGodelianAdvance (st : BackboneState) : BackboneState :=
  { st with
    godelianEpoch    := st.godelianEpoch + 1
  , siliconFenceOpen := false }

def closeBackbone (st : BackboneState) : BackboneState :=
  { st with
    closed           := true
  , siliconFenceOpen := false }

def depthExitAdmissible (q : DepthStreamQuery) : Bool :=
  (q.layer < q.totalLayers) &&
  ((q.layer >= q.minRecLayer) || (q.tailRecDelta == 0)) &&
  (q.checkUs <= 40) &&
  (q.sliceUs <= 1500) &&
  (q.margin > 2 * q.remBound)

def lowmemHardwareSafe (q : DepthStreamQuery) : Bool :=
  (q.cubeReadBank != q.vecWriteBank) &&
  (q.powerMw <= q.thermalCapMw) &&
  (q.thermalCapMw <= 35000) &&
  (q.ubKib <= 256) &&
  (q.prefetchUs <= q.computeUs)

def recordZeroGpuClosure (st : BackboneState) (avoidedBytes : Nat) : BackboneState :=
  if st.closed then st
  else
    { st with
      zeroGpuClosures     := st.zeroGpuClosures + 1
    , totalDramBytesSaved := st.totalDramBytesSaved + avoidedBytes }

-- ============================================================================
-- Red-Team Counterexample Theorems (Exposing Unfenced Cross-Engine Defects)
-- ============================================================================

-- Unfenced direct execution on an underlying silicon tile ignores rewind/supersession epochs.
def unfencedDirectSiliconExec (slotValid : Bool) : Bool := slotValid

theorem redTeamUnfencedSiliconExecBypassesSupersession :
    ∃ (st : BackboneState),
      st.siliconFenceOpen = false ∧
      unfencedDirectSiliconExec true = true ∧
      siliconEpochMatches st st.graphEpoch st.rewindEpoch st.godelianEpoch st.dredEpoch = false := by
  refine ⟨{
    closed := false
    graphEpoch := 2
    rewindEpoch := 2
    godelianEpoch := 1
    dredEpoch := 2
    siliconFenceOpen := false
    certGraphEpoch := 2
    certRewindEpoch := 1
    certGodelianEpoch := 1
    certDredEpoch := 1
    tenEnginesSafe := true
    zeroGpuClosures := 0
    savedDepthBytes := 0
    staleExecBlocked := 0
    totalDramBytesSaved := 0
  }, rfl, rfl, ?_⟩
  rfl

-- Unfenced Plane-A read without seqlock recheck accepts torn writes when seqBefore != seqAfter.
def unfencedPlaneARead (domainTag reqDomain epochGen : Nat) : Bool :=
  (epochGen > 0) && (domainTag == reqDomain)

theorem redTeamUnfencedPlaneAReadAcceptsTornWrite :
    ∃ (seqBefore seqAfter dom gen : Nat),
      seqBefore != seqAfter ∧
      unfencedPlaneARead dom dom gen = true ∧
      seqlockReadAdmissible seqBefore seqAfter dom dom gen = false := by
  exact ⟨4, 8, 7001, 1, by decide, by decide, by decide⟩

-- Unfenced direct residual folding ignores supersession epoch mismatches.
def unfencedDirectResidualFold (lutSafe : Bool) : Bool := lutSafe

theorem redTeamUnfencedResidualFoldIgnoresStaleDredEpoch :
    ∃ (st : BackboneState) (oldDred : Nat),
      oldDred < st.dredEpoch ∧
      unfencedDirectResidualFold true = true ∧
      residualEpochMatches st st.graphEpoch st.rewindEpoch oldDred = false := by
  refine ⟨{
    closed := false
    graphEpoch := 1
    rewindEpoch := 1
    godelianEpoch := 1
    dredEpoch := 3
    siliconFenceOpen := true
    certGraphEpoch := 1
    certRewindEpoch := 1
    certGodelianEpoch := 1
    certDredEpoch := 3
    tenEnginesSafe := true
    zeroGpuClosures := 0
    savedDepthBytes := 0
    staleExecBlocked := 0
    totalDramBytesSaved := 0
  }, 1, by decide, rfl, by decide⟩

-- Unfenced early exit before recurrent sync layer with nonzero tail delta leaks recurrent drift.
def unfencedMarginOnlyExit (margin remBound : Nat) : Bool := margin > 2 * remBound

theorem redTeamMarginOnlyExitBypassesRecurrentBarrier :
    ∃ (q : DepthStreamQuery),
      q.layer < q.minRecLayer ∧
      q.tailRecDelta > 0 ∧
      unfencedMarginOnlyExit q.margin q.remBound = true ∧
      depthExitAdmissible q = false := by
  refine ⟨{
    layer := 6, totalLayers := 32, minRecLayer := 16, tailRecDelta := 4,
    margin := 5000, remBound := 100, checkUs := 12, sliceUs := 800,
    layerBytes := 65536, cubeReadBank := 0, vecWriteBank := 1,
    powerMw := 18000, thermalCapMw := 28000, ubKib := 128,
    prefetchUs := 100, computeUs := 200
  }, by decide, by decide, by decide, by decide⟩

-- ============================================================================
-- Blue-Team Soundness & Coherency Theorems
-- ============================================================================

theorem blueTeamSeqlockRejectsOddWritingVersion
    (seqBefore seqAfter dom reqDom gen : Nat)
    (hOdd : seqBefore % 4 ≠ 0) :
    seqlockReadAdmissible seqBefore seqAfter dom reqDom gen = false := by
  have hMod : (seqBefore % 4 == 0) = false := beq_false_of_ne hOdd
  simp [seqlockReadAdmissible, hMod]

theorem blueTeamSeqlockRejectsConcurrentMutation
    (seqBefore seqAfter dom reqDom gen : Nat)
    (hChanged : seqBefore ≠ seqAfter) :
    seqlockReadAdmissible seqBefore seqAfter dom reqDom gen = false := by
  have hNe : (seqBefore == seqAfter) = false := beq_false_of_ne hChanged
  simp [seqlockReadAdmissible, hNe]

theorem blueTeamSeqlockEnforcesTenantIsolation
    (seqBefore seqAfter dom reqDom gen : Nat)
    (hDiff : dom ≠ reqDom) :
    seqlockReadAdmissible seqBefore seqAfter dom reqDom gen = false := by
  have hNe : (dom == reqDom) = false := beq_false_of_ne hDiff
  simp [seqlockReadAdmissible, hNe]

theorem blueTeamEvictedPlaneASlotNeverReadable
    (slot : PlaneASlot) (reqDomain : Nat) :
    planeASlotReadable (evictPlaneASlot slot) reqDomain = false := by
  simp [planeASlotReadable, evictPlaneASlot]

theorem blueTeamSupersessionClosesSiliconFenceAndBlocksStaleTile
    (st : BackboneState) (reqGraph reqRewind reqGodelian reqDred : Nat) :
    siliconEpochMatches (applySupersessionShift st) reqGraph reqRewind reqGodelian reqDred = false := by
  simp [siliconEpochMatches, applySupersessionShift]

theorem blueTeamSupersessionBlocksPreShiftResidualFold
    (st : BackboneState) (reqGraph : Nat) :
    residualEpochMatches (applySupersessionShift st) reqGraph st.rewindEpoch st.dredEpoch = false := by
  have hNe : (st.rewindEpoch == st.rewindEpoch + 1) = false := by
    apply beq_false_of_ne
    omega
  simp [residualEpochMatches, applySupersessionShift, hNe]

theorem blueTeamGodelianAdvanceClosesSiliconFence
    (st : BackboneState) (reqGraph reqRewind reqGodelian reqDred : Nat) :
    siliconEpochMatches (applyGodelianAdvance st) reqGraph reqRewind reqGodelian reqDred = false := by
  simp [siliconEpochMatches, applyGodelianAdvance]

theorem blueTeamClosedBackboneBlocksAllSiliconAndResidualOps
    (st : BackboneState) (reqGraph reqRewind reqGodelian reqDred : Nat) :
    siliconEpochMatches (closeBackbone st) reqGraph reqRewind reqGodelian reqDred = false ∧
    residualEpochMatches (closeBackbone st) reqGraph reqRewind reqDred = false := by
  constructor <;> simp [siliconEpochMatches, residualEpochMatches, closeBackbone]

theorem blueTeamDepthExitGuaranteesZeroArgmaxFlips
    (zOne zTwo remBound dOne dTwo : Int)
    (hMargin : zOne - zTwo > 2 * remBound)
    (hBoundOne : -remBound <= dOne)
    (hBoundTwo : dTwo <= remBound) :
    zOne + dOne > zTwo + dTwo := by
  omega

theorem blueTeamDepthExitRequiresRecurrentBarrierOrZeroDelta
    (q : DepthStreamQuery)
    (hAdmit : depthExitAdmissible q = true) :
    q.layer >= q.minRecLayer ∨ q.tailRecDelta = 0 := by
  simp only [depthExitAdmissible, Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdmit
  exact hAdmit.1.1.1.2

theorem blueTeamLowmemHardwareEnforcesBankDisjointAndThermalCap
    (q : DepthStreamQuery)
    (hSafe : lowmemHardwareSafe q = true) :
    q.cubeReadBank ≠ q.vecWriteBank ∧ q.powerMw <= 35000 ∧ q.prefetchUs <= q.computeUs := by
  simp only [lowmemHardwareSafe, Bool.and_eq_true, bne_iff_ne, decide_eq_true_eq] at hSafe
  refine ⟨hSafe.1.1.1.1, Nat.le_trans hSafe.1.1.1.2 hSafe.1.1.2, hSafe.2⟩

theorem blueTeamZeroGpuClosureMonotonicallyAccumulatesSavedDram
    (st : BackboneState) (avoidedBytes : Nat)
    (hOpen : st.closed = false)
    (hPos : avoidedBytes > 0) :
    (recordZeroGpuClosure st avoidedBytes).totalDramBytesSaved > st.totalDramBytesSaved ∧
    (recordZeroGpuClosure st avoidedBytes).zeroGpuClosures = st.zeroGpuClosures + 1 := by
  constructor
  · simp [recordZeroGpuClosure, hOpen]
    exact hPos
  · simp [recordZeroGpuClosure, hOpen]

theorem blueTeamUnsafeTenEnginesBlockExecution
    (st : BackboneState) (reqGraph reqRewind reqGodelian reqDred : Nat)
    (hUnsafe : st.tenEnginesSafe = false) :
    siliconEpochMatches st reqGraph reqRewind reqGodelian reqDred = false ∧
    residualEpochMatches st reqGraph reqRewind reqDred = false := by
  constructor <;> simp [siliconEpochMatches, residualEpochMatches, hUnsafe]

end Kontinuum.EpistemicExecutionBackboneSafety
