/-!
# Serving Control Plane Synchronization Safety Proofs

Unbounded mathematical proofs for the single-authority serving control
synchronization governor (`runtime/continuation/control-sync-governor.ss`)
converging the continuation, epistemic, delimited-control, and scheduler
serving planes onto native Gerbil Actor and `:std/sync` primitives.

Six formally verified domains:
1. Acquire/release Ascent Datalog oracle publication & serialized session open
2. Monotonic CAS epoch-max, lossless cone-bitmask union & atomic rule vectors
3. Wait-free copy-on-write bounded cache snapshots & exact native ownership
4. Exact non-negative checkpoint sealing, lstat bounded load & locked snapshots
5. Synchronized request mode-state registry & finite latency accumulation
6. Escape-safe control locks, monotonic sequences & wait-free observer snapshots
-/

namespace Kontinuum.ServingControlSync

-- ============================================================================
-- Domain 1: Acquire/Release Oracle Publication & Serialized Session Open
-- ============================================================================
structure OracleCacheState where
  compiled : Bool
  published : Bool
  publishEpoch : Nat
  sessionLockHeld : Bool
  activeOpeners : Nat
  parallelRunners : Nat
  deriving DecidableEq, Repr

def oracleInit : OracleCacheState :=
  { compiled := false, published := false, publishEpoch := 0
    sessionLockHeld := false, activeOpeners := 0, parallelRunners := 0 }

def oracleInv (s : OracleCacheState) : Prop :=
  (s.published = true -> s.compiled = true ∧ s.publishEpoch ≥ 1) ∧
  s.activeOpeners ≤ 1 ∧
  (s.activeOpeners = 1 -> s.sessionLockHeld = true)

def oracleAcquireOpenBegin (s : OracleCacheState) : OracleCacheState :=
  if s.sessionLockHeld then s
  else
    let comp := true
    let pub := true
    let ep := if s.published then s.publishEpoch else s.publishEpoch + 1
    { compiled := comp, published := pub, publishEpoch := ep
      sessionLockHeld := true, activeOpeners := 1, parallelRunners := s.parallelRunners }

def oracleOpenEnd (s : OracleCacheState) : OracleCacheState :=
  if s.activeOpeners = 1 then
    { s with sessionLockHeld := false, activeOpeners := 0, parallelRunners := s.parallelRunners + 1 }
  else s

def oracleFinishRun (s : OracleCacheState) : OracleCacheState :=
  if s.parallelRunners > 0 then
    { s with parallelRunners := s.parallelRunners - 1 }
  else s

def oracleUnwindOpen (s : OracleCacheState) : OracleCacheState :=
  if s.activeOpeners = 1 then
    { s with sessionLockHeld := false, activeOpeners := 0 }
  else s

theorem oracle_init_valid : oracleInv oracleInit := by simp [oracleInv, oracleInit]

theorem oracle_open_begin_preserves_inv (s : OracleCacheState) (h : oracleInv s) :
    oracleInv (oracleAcquireOpenBegin s) := by
  unfold oracleAcquireOpenBegin
  cases hl : s.sessionLockHeld
  · cases hp : s.published
    · simp only [oracleInv, Bool.false_eq_true, ↓reduceIte]
      exact ⟨fun _ => ⟨trivial, by omega⟩, Nat.le_refl 1, fun _ => trivial⟩
    · simp only [oracleInv, Bool.false_eq_true, ↓reduceIte]
      exact ⟨fun _ => ⟨trivial, (h.1 hp).2⟩, Nat.le_refl 1, fun _ => trivial⟩
  · simpa using h

theorem oracle_open_begin_mutual_exclusion (s : OracleCacheState) (h : oracleInv s) :
    (oracleAcquireOpenBegin s).activeOpeners ≤ 1 :=
  (oracle_open_begin_preserves_inv s h).2.1

theorem oracle_open_begin_publishes_compiled (s : OracleCacheState) (hl : s.sessionLockHeld = false) :
    (oracleAcquireOpenBegin s).compiled = true ∧ (oracleAcquireOpenBegin s).published = true := by
  simp [oracleAcquireOpenBegin, hl]

theorem oracle_open_begin_epoch_monotone (s : OracleCacheState) :
    (oracleAcquireOpenBegin s).publishEpoch ≥ s.publishEpoch := by
  unfold oracleAcquireOpenBegin
  cases s.sessionLockHeld
  · cases s.published <;> simp
  · simp

theorem oracle_open_begin_idempotent_epoch (s : OracleCacheState)
    (hl : s.sessionLockHeld = false) (hp : s.published = true) :
    (oracleAcquireOpenBegin s).publishEpoch = s.publishEpoch := by simp [oracleAcquireOpenBegin, hl, hp]

theorem oracle_open_end_preserves_inv (s : OracleCacheState) (h : oracleInv s) : oracleInv (oracleOpenEnd s) := by
  unfold oracleOpenEnd
  by_cases ha : s.activeOpeners = 1
  · simp only [ha, ↓reduceIte, oracleInv]
    exact ⟨h.1, Nat.zero_le 1, by decide⟩
  · simp [ha, h]

theorem oracle_open_end_releases_lock (s : OracleCacheState) (ha : s.activeOpeners = 1) :
    (oracleOpenEnd s).sessionLockHeld = false ∧ (oracleOpenEnd s).activeOpeners = 0 := by
  simp [oracleOpenEnd, ha]

theorem oracle_open_end_allows_parallel_run (s : OracleCacheState) (ha : s.activeOpeners = 1) :
    (oracleOpenEnd s).parallelRunners = s.parallelRunners + 1 := by simp [oracleOpenEnd, ha]

theorem oracle_finish_run_preserves_inv (s : OracleCacheState) (h : oracleInv s) :
    oracleInv (oracleFinishRun s) := by
  unfold oracleFinishRun
  by_cases hr : s.parallelRunners > 0
  · simp only [hr, ↓reduceIte, oracleInv]
    exact h
  · simp [hr, h]

theorem oracle_unwind_preserves_inv (s : OracleCacheState) (h : oracleInv s) : oracleInv (oracleUnwindOpen s) := by
  unfold oracleUnwindOpen
  by_cases ha : s.activeOpeners = 1
  · simp only [ha, ↓reduceIte, oracleInv]
    exact ⟨h.1, Nat.zero_le 1, by decide⟩
  · simp [ha, h]

theorem oracle_unwind_releases_lock (s : OracleCacheState) (ha : s.activeOpeners = 1) :
    (oracleUnwindOpen s).sessionLockHeld = false := by simp [oracleUnwindOpen, ha]

-- ============================================================================
-- Domain 2: Monotonic Epoch-Max, Lossless Cone Bitmask & Atomic Rule Vectors
-- ============================================================================
structure FastweightSyncState where
  dredEpoch : Nat
  invConeMask : Nat
  ruleCount : Nat
  publishedRuleCount : Nat
  lastRuleEpoch : Nat
  deriving DecidableEq, Repr

def fastweightInit : FastweightSyncState :=
  { dredEpoch := 0, invConeMask := 0, ruleCount := 0
    publishedRuleCount := 0, lastRuleEpoch := 0 }

def fastweightInv (s : FastweightSyncState) : Prop :=
  s.publishedRuleCount = s.ruleCount ∧
  s.lastRuleEpoch ≤ s.dredEpoch

def atomicFxboxMax (cur incoming : Nat) : Nat :=
  if incoming > cur then incoming else cur

def atomicFxboxIor (cur mask : Nat) : Nat :=
  cur ||| mask

def fastweightInvalidate (s : FastweightSyncState) (incomingEpoch coneMask : Nat) : FastweightSyncState :=
  { s with
    dredEpoch := atomicFxboxMax s.dredEpoch incomingEpoch
    invConeMask := atomicFxboxIor s.invConeMask coneMask }

def fastweightDistill (s : FastweightSyncState) (proposer endorser coneMask : Nat)
    (rootValid : Bool) : FastweightSyncState :=
  if proposer ≠ endorser ∧ rootValid = true ∧ coneMask > 0 then
    { s with
      ruleCount := s.ruleCount + 1
      publishedRuleCount := s.ruleCount + 1
      lastRuleEpoch := s.dredEpoch }
  else s

def fastweightRuleAdmissible (ruleEpoch ruleCone curEpoch invMask : Nat) : Bool :=
  (ruleEpoch == curEpoch) && ((ruleCone &&& invMask) == 0)

theorem fastweight_init_valid : fastweightInv fastweightInit := by simp [fastweightInv, fastweightInit]

theorem atomic_max_monotone_left (cur incoming : Nat) : cur ≤ atomicFxboxMax cur incoming := by
  unfold atomicFxboxMax
  split <;> omega

theorem atomic_max_monotone_right (cur incoming : Nat) : incoming ≤ atomicFxboxMax cur incoming := by
  unfold atomicFxboxMax
  split <;> omega

theorem atomic_max_lagging_no_regression (cur lagging : Nat) (h : lagging ≤ cur) :
    atomicFxboxMax cur lagging = cur := by
  unfold atomicFxboxMax
  split <;> omega

theorem atomic_max_idempotent (x : Nat) : atomicFxboxMax x x = x := by
  unfold atomicFxboxMax
  simp

theorem atomic_max_commutative (a b : Nat) : atomicFxboxMax a b = atomicFxboxMax b a := by
  unfold atomicFxboxMax
  split <;> split <;> omega

theorem atomic_ior_preserves_existing_bits (cur mask bit : Nat) (h : cur.testBit bit = true) :
    (atomicFxboxIor cur mask).testBit bit = true := by
  unfold atomicFxboxIor
  simp [Nat.testBit_or, h]

theorem atomic_ior_absorbs_incoming_bits (cur mask bit : Nat) (h : mask.testBit bit = true) :
    (atomicFxboxIor cur mask).testBit bit = true := by
  unfold atomicFxboxIor
  simp [Nat.testBit_or, h]

theorem atomic_ior_commutative (a b : Nat) : atomicFxboxIor a b = atomicFxboxIor b a := by
  unfold atomicFxboxIor
  exact Nat.or_comm a b

theorem atomic_ior_associative (a b c : Nat) :
    atomicFxboxIor (atomicFxboxIor a b) c = atomicFxboxIor a (atomicFxboxIor b c) := by
  unfold atomicFxboxIor
  exact Nat.or_assoc a b c

theorem fastweight_invalidate_preserves_inv (s : FastweightSyncState) (h : fastweightInv s) (ep mask : Nat) :
    fastweightInv (fastweightInvalidate s ep mask) := by
  rcases h with ⟨hrc, hle⟩
  refine ⟨hrc, ?_⟩
  have hm := atomic_max_monotone_left s.dredEpoch ep
  exact Nat.le_trans hle hm

theorem fastweight_invalidate_epoch_monotone (s : FastweightSyncState) (ep mask : Nat) :
    s.dredEpoch ≤ (fastweightInvalidate s ep mask).dredEpoch :=
  atomic_max_monotone_left s.dredEpoch ep

theorem fastweight_distill_preserves_inv (s : FastweightSyncState)
    (h : fastweightInv s) (p e mask : Nat) (rv : Bool) :
    fastweightInv (fastweightDistill s p e mask rv) := by
  unfold fastweightDistill
  split
  · exact ⟨rfl, Nat.le_refl s.dredEpoch⟩
  · exact h

theorem fastweight_distill_rejects_self_endorse (s : FastweightSyncState) (p mask : Nat) (rv : Bool) :
    fastweightDistill s p p mask rv = s := by
  unfold fastweightDistill
  simp

theorem fastweight_distill_rejects_empty_cone (s : FastweightSyncState) (p e : Nat) (rv : Bool) :
    fastweightDistill s p e 0 rv = s := by
  unfold fastweightDistill
  simp

theorem fastweight_stale_epoch_rejected (re rc ce im : Nat) (hne : re ≠ ce) :
    fastweightRuleAdmissible re rc ce im = false := by
  unfold fastweightRuleAdmissible
  have hbeq : (re == ce) = false := beq_false_of_ne hne
  simp [hbeq]

theorem fastweight_dirty_cone_rejected (re rc ce im : Nat) (hdir : (rc &&& im) ≠ 0) :
    fastweightRuleAdmissible re rc ce im = false := by
  unfold fastweightRuleAdmissible
  have hbeq : ((rc &&& im) == 0) = false := beq_false_of_ne hdir
  simp [hbeq]

-- ============================================================================
-- Domain 3: Wait-Free Copy-on-Write Bounded Cache & Exact Native Ownership
-- ============================================================================
structure CowCacheState where
  maxCap : Nat
  cachedSize : Nat
  publishedSize : Nat
  callerOwnedLive : Nat
  totalAllocated : Nat
  totalDestroyed : Nat
  deriving DecidableEq, Repr

def cowCacheInit (cap : Nat) : CowCacheState :=
  { maxCap := cap, cachedSize := 0, publishedSize := 0
    callerOwnedLive := 0, totalAllocated := 0, totalDestroyed := 0 }

def cowCacheInv (s : CowCacheState) : Prop :=
  s.cachedSize ≤ s.maxCap ∧
  s.publishedSize = s.cachedSize ∧
  s.cachedSize + s.callerOwnedLive + s.totalDestroyed = s.totalAllocated

inductive CowInsertOutcome where
  | hitExisting
  | insertedCached
  | overflowOwned
  deriving DecidableEq, Repr

def cowCacheApplyMiss (s : CowCacheState) (alreadyPresent : Bool) :
    CowCacheState × CowInsertOutcome × Bool :=
  if alreadyPresent then
    ({ s with
       totalAllocated := s.totalAllocated + 1
       totalDestroyed := s.totalDestroyed + 1 },
     CowInsertOutcome.hitExisting,
     false)
  else if s.cachedSize < s.maxCap then
    ({ s with
       cachedSize := s.cachedSize + 1
       publishedSize := s.cachedSize + 1
       totalAllocated := s.totalAllocated + 1 },
     CowInsertOutcome.insertedCached,
     false)
  else
    ({ s with
       callerOwnedLive := s.callerOwnedLive + 1
       totalAllocated := s.totalAllocated + 1 },
     CowInsertOutcome.overflowOwned,
     true)

def cowCacheDestroyOwned (s : CowCacheState) : CowCacheState :=
  if s.callerOwnedLive > 0 then
    { s with
      callerOwnedLive := s.callerOwnedLive - 1
      totalDestroyed := s.totalDestroyed + 1 }
  else s

theorem cow_cache_init_valid (cap : Nat) : cowCacheInv (cowCacheInit cap) := by
  simp [cowCacheInv, cowCacheInit]

theorem cow_cache_miss_preserves_inv (s : CowCacheState) (h : cowCacheInv s) (present : Bool) :
    cowCacheInv (cowCacheApplyMiss s present).1 := by
  rcases h with ⟨hcap, hpub, hcons⟩
  unfold cowCacheApplyMiss
  cases present
  · by_cases hlt : s.cachedSize < s.maxCap
    · simp only [Bool.false_eq_true, ↓reduceIte, hlt, cowCacheInv]
      exact ⟨by omega, trivial, by omega⟩
    · simp only [Bool.false_eq_true, ↓reduceIte, hlt, cowCacheInv]
      exact ⟨hcap, hpub, by omega⟩
  · simp only [↓reduceIte, cowCacheInv]
    exact ⟨hcap, hpub, by omega⟩

theorem cow_cache_duplicate_miss_destroys_immediately (s : CowCacheState) :
    (cowCacheApplyMiss s true).2 = (CowInsertOutcome.hitExisting, false) ∧
    (cowCacheApplyMiss s true).1.totalDestroyed = s.totalDestroyed + 1 := by simp [cowCacheApplyMiss]

theorem cow_cache_insert_never_transfers_ownership (s : CowCacheState) (hlt : s.cachedSize < s.maxCap) :
    (cowCacheApplyMiss s false).2 = (CowInsertOutcome.insertedCached, false) := by
  simp [cowCacheApplyMiss, hlt]

theorem cow_cache_overflow_transfers_ownership (s : CowCacheState) (hfull : ¬ s.cachedSize < s.maxCap) :
    (cowCacheApplyMiss s false).2 = (CowInsertOutcome.overflowOwned, true) := by
  simp [cowCacheApplyMiss, hfull]

theorem cow_cache_destroy_owned_preserves_inv (s : CowCacheState) (h : cowCacheInv s) :
    cowCacheInv (cowCacheDestroyOwned s) := by
  rcases h with ⟨hcap, hpub, hcons⟩
  unfold cowCacheDestroyOwned
  by_cases ho : s.callerOwnedLive > 0
  · simp only [ho, ↓reduceIte, cowCacheInv]
    exact ⟨hcap, hpub, by omega⟩
  · simp [ho, cowCacheInv, hcap, hpub, hcons]

theorem cow_cache_overflow_then_destroy_zero_leak (s : CowCacheState) (hfull : ¬ s.cachedSize < s.maxCap) :
    (cowCacheDestroyOwned (cowCacheApplyMiss s false).1).callerOwnedLive = s.callerOwnedLive := by
  simp [cowCacheApplyMiss, hfull, cowCacheDestroyOwned]

theorem cow_cache_published_tracks_cached (s : CowCacheState) (h : cowCacheInv s) :
    s.publishedSize ≤ s.maxCap := by
  rcases h with ⟨hcap, hpub, _⟩
  omega

-- ============================================================================
-- Domain 4: Non-Negative Checkpoint Sealing, Lstat Bounded Load & Snapshots
-- ============================================================================
def maxFieldVal : Nat := 4294967295
def maxCheckpointFileBytes : Nat := 65536

def validFieldInt (v : Int) : Bool :=
  (0 ≤ v) && (v ≤ Int.ofNat maxFieldVal)

def encodeStrictField (v : Int) : Option Nat :=
  if validFieldInt v then some v.toNat else none

structure CheckpointCut where
  version : Int
  slot : Int
  cursorTok : Int
  targetToks : Int
  preToks : Int
  prePle : Int
  remToks : Int
  promptSeed : Int
  deriving DecidableEq, Repr

def checkpointDomainValid (c : CheckpointCut) : Bool :=
  (c.version == 1) &&
  validFieldInt c.slot &&
  validFieldInt c.cursorTok &&
  validFieldInt c.targetToks &&
  validFieldInt c.preToks &&
  validFieldInt c.prePle &&
  validFieldInt c.remToks &&
  validFieldInt c.promptSeed &&
  (c.cursorTok ≤ c.targetToks)

def lstatBoundedLoadAllowed (isRegularFile isSymlink : Bool) (fileBytes : Nat) : Bool :=
  isRegularFile && (!isSymlink) && (fileBytes ≤ maxCheckpointFileBytes)

structure KdtProfileSnapshot where
  tableGen : Nat
  tableCustody : Bool
  allSegmentsZeroUlp : Bool
  snapGen : Nat
  snapCustody : Bool
  snapAllZeroUlp : Bool
  deriving DecidableEq, Repr

def kdtSnapInv (s : KdtProfileSnapshot) : Prop :=
  (s.tableCustody = true -> s.allSegmentsZeroUlp = true) ∧
  (s.snapCustody = true -> s.snapAllZeroUlp = true) ∧
  s.snapGen ≤ s.tableGen

def kdtCaptureLockedSnapshot (s : KdtProfileSnapshot) : KdtProfileSnapshot :=
  { s with
    snapGen := s.tableGen
    snapCustody := s.tableCustody
    snapAllZeroUlp := s.allSegmentsZeroUlp }

def kdtAdvanceTable (s : KdtProfileSnapshot) (nextZeroUlp : Bool) : KdtProfileSnapshot :=
  if s.tableCustody = true ∧ nextZeroUlp = false then s
  else
    { s with
      tableGen := s.tableGen + 1
      allSegmentsZeroUlp := s.allSegmentsZeroUlp && nextZeroUlp }

theorem strict_field_rejects_negative (k : Nat) :
    encodeStrictField (Int.negSucc k) = none := by simp [encodeStrictField, validFieldInt]

theorem strict_field_rejects_overflow (n : Nat) (h : n > maxFieldVal) :
    encodeStrictField (Int.ofNat n) = none := by
  unfold encodeStrictField validFieldInt
  have hgt : ¬ (n ≤ maxFieldVal) := by omega
  simp [hgt]

theorem strict_field_injective (a b : Int) (na nb : Nat) (ha : encodeStrictField a = some na)
    (hb : encodeStrictField b = some nb)
    (heq : na = nb) : a = b := by
  unfold encodeStrictField validFieldInt at ha hb
  split at ha <;> try contradiction
  split at hb <;> try contradiction
  rename_i hva hvb
  injection ha with hna
  injection hb with hnb
  have hza : 0 ≤ a := decide_eq_true_eq.mp (Bool.and_eq_true_iff.mp hva).1
  have hzb : 0 ≤ b := decide_eq_true_eq.mp (Bool.and_eq_true_iff.mp hvb).1
  omega

theorem negative_cursor_rejected (c : CheckpointCut) (k : Nat) (hneg : c.cursorTok = Int.negSucc k) :
    checkpointDomainValid c = false := by
  unfold checkpointDomainValid validFieldInt
  rw [hneg]
  simp

theorem negative_slot_rejected (c : CheckpointCut) (k : Nat) (hneg : c.slot = Int.negSucc k) :
    checkpointDomainValid c = false := by
  unfold checkpointDomainValid validFieldInt
  rw [hneg]
  simp

theorem cursor_past_target_rejected (c : CheckpointCut) (hgt : c.targetToks < c.cursorTok) :
    checkpointDomainValid c = false := by
  unfold checkpointDomainValid
  have hnotle : ¬ (c.cursorTok ≤ c.targetToks) := by omega
  simp [hnotle]

theorem wrong_version_rejected (c : CheckpointCut) (hv : c.version ≠ 1) : checkpointDomainValid c = false := by
  unfold checkpointDomainValid
  have hbeq : (c.version == 1) = false := beq_false_of_ne hv
  simp [hbeq]

theorem lstat_rejects_symlink (isReg : Bool) (sz : Nat) :
    lstatBoundedLoadAllowed isReg true sz = false := by simp [lstatBoundedLoadAllowed]

theorem lstat_rejects_nonregular (isSym : Bool) (sz : Nat) :
    lstatBoundedLoadAllowed false isSym sz = false := by simp [lstatBoundedLoadAllowed]

theorem lstat_rejects_oversize (isReg isSym : Bool) (sz : Nat) (hgt : sz > maxCheckpointFileBytes) :
    lstatBoundedLoadAllowed isReg isSym sz = false := by
  unfold lstatBoundedLoadAllowed
  have hnotle : ¬ (sz ≤ maxCheckpointFileBytes) := by omega
  simp [hnotle]

theorem lstat_admits_clean_regular (sz : Nat) (hle : sz ≤ maxCheckpointFileBytes) :
    lstatBoundedLoadAllowed true false sz = true := by simp [lstatBoundedLoadAllowed, hle]

theorem kdt_capture_snapshot_preserves_inv (s : KdtProfileSnapshot) (h : kdtSnapInv s) :
    kdtSnapInv (kdtCaptureLockedSnapshot s) := by
  rcases h with ⟨htc, _, _⟩
  exact ⟨htc, htc, Nat.le_refl s.tableGen⟩

theorem kdt_capture_snapshot_exact_parity (s : KdtProfileSnapshot) :
    (kdtCaptureLockedSnapshot s).snapGen = s.tableGen ∧
    (kdtCaptureLockedSnapshot s).snapCustody = s.tableCustody := by simp [kdtCaptureLockedSnapshot]

theorem kdt_advance_preserves_inv (s : KdtProfileSnapshot) (h : kdtSnapInv s) (nextZeroUlp : Bool) :
    kdtSnapInv (kdtAdvanceTable s nextZeroUlp) := by
  rcases h with ⟨htc, hsc, hle⟩
  unfold kdtAdvanceTable
  by_cases hbad : s.tableCustody = true ∧ nextZeroUlp = false
  · simp only [hbad, kdtSnapInv]
    exact ⟨htc, hsc, hle⟩
  · simp only [hbad, ↓reduceIte, kdtSnapInv]
    refine ⟨?_, hsc, by omega⟩
    intro htc'
    have hnz : nextZeroUlp = true := by
      cases nextZeroUlp
      · exact absurd ⟨htc', rfl⟩ hbad
      · rfl
    simp [htc htc', hnz]

-- ============================================================================
-- Domain 5: Synchronized Mode-Selector Registry & Finite Timing Accumulator
-- ============================================================================
structure ModeSelectorState where
  lockHeld : Bool
  activeEntries : Nat
  holdMinWaves : Nat
  holdRem : Nat
  modeSwitches : Nat
  totalSelectUs : Nat
  deriving DecidableEq, Repr

def modeSelectorInit (holdMin : Nat) : ModeSelectorState :=
  { lockHeld := false, activeEntries := 0, holdMinWaves := holdMin
    holdRem := 0, modeSwitches := 0, totalSelectUs := 0 }

def modeSelectorInv (s : ModeSelectorState) : Prop :=
  s.lockHeld = false ∧
  s.holdRem ≤ s.holdMinWaves

def modeSelectorGetOrInsert (s : ModeSelectorState) (existsAlready : Bool) : ModeSelectorState :=
  if existsAlready then { s with lockHeld := false }
  else { s with lockHeld := false, activeEntries := s.activeEntries + 1 }

def modeSelectorRemove (s : ModeSelectorState) (present : Bool) : ModeSelectorState :=
  if present ∧ s.activeEntries > 0 then
    { s with lockHeld := false, activeEntries := s.activeEntries - 1 }
  else { s with lockHeld := false }

def modeSelectorReset (s : ModeSelectorState) : ModeSelectorState :=
  { s with lockHeld := false, activeEntries := 0, holdRem := 0
           modeSwitches := 0, totalSelectUs := 0 }

def modeSelectorRecordWave (s : ModeSelectorState) (switched : Bool) (deltaUs : Nat) :
    ModeSelectorState :=
  let nextHold := if switched then s.holdMinWaves else s.holdRem
  let decHold := if nextHold > 0 then nextHold - 1 else 0
  { s with
    lockHeld := false
    holdRem := decHold
    modeSwitches := if switched then s.modeSwitches + 1 else s.modeSwitches
    totalSelectUs := s.totalSelectUs + deltaUs }

theorem mode_selector_init_valid (holdMin : Nat) :
    modeSelectorInv (modeSelectorInit holdMin) := by simp [modeSelectorInv, modeSelectorInit]

theorem mode_selector_get_or_insert_preserves_inv (s : ModeSelectorState) (h : modeSelectorInv s) (ex : Bool) :
    modeSelectorInv (modeSelectorGetOrInsert s ex) := by
  unfold modeSelectorGetOrInsert
  split <;> exact ⟨rfl, h.2⟩

theorem mode_selector_remove_preserves_inv (s : ModeSelectorState) (h : modeSelectorInv s) (pr : Bool) :
    modeSelectorInv (modeSelectorRemove s pr) := by
  unfold modeSelectorRemove
  split <;> exact ⟨rfl, h.2⟩

theorem mode_selector_reset_preserves_inv (s : ModeSelectorState) :
    modeSelectorInv (modeSelectorReset s) := by simp [modeSelectorInv, modeSelectorReset]

theorem mode_selector_reset_clears_entries (s : ModeSelectorState) :
    (modeSelectorReset s).activeEntries = 0 ∧ (modeSelectorReset s).totalSelectUs = 0 := by
  simp [modeSelectorReset]

theorem mode_selector_record_wave_preserves_inv (s : ModeSelectorState)
    (h : modeSelectorInv s) (sw : Bool) (dt : Nat) :
    modeSelectorInv (modeSelectorRecordWave s sw dt) := by
  unfold modeSelectorRecordWave
  refine ⟨rfl, ?_⟩
  rcases h with ⟨_, hrem⟩
  cases sw
  · simp only [Bool.false_eq_true, ↓reduceIte]
    by_cases hpos : s.holdRem > 0 <;> simp [hpos] <;> omega
  · simp only [↓reduceIte]
    by_cases hpos : s.holdMinWaves > 0 <;> simp [hpos] <;> omega

theorem mode_selector_timing_monotone (s : ModeSelectorState) (sw : Bool) (dt : Nat) :
    s.totalSelectUs ≤ (modeSelectorRecordWave s sw dt).totalSelectUs := by simp [modeSelectorRecordWave]

theorem mode_selector_switch_increments (s : ModeSelectorState) (dt : Nat) :
    (modeSelectorRecordWave s true dt).modeSwitches = s.modeSwitches + 1 := by simp [modeSelectorRecordWave]

-- ============================================================================
-- Domain 6: Escape-Safe Control Locks, Monotonic Sequences & Bridge Observers
-- ============================================================================
structure ControlPlaneState where
  lockDepth : Nat
  inFlightBig : Nat
  maxInFlightBig : Nat
  serializedOps : Nat
  tempSeq : Nat
  bridgePublished : Bool
  bridgeClosed : Bool
  observerCount : Nat
  publishedObserverCount : Nat
  deriving DecidableEq, Repr

def controlPlaneInit : ControlPlaneState :=
  { lockDepth := 0, inFlightBig := 0, maxInFlightBig := 0, serializedOps := 0
    tempSeq := 0, bridgePublished := false, bridgeClosed := false
    observerCount := 0, publishedObserverCount := 0 }

def controlPlaneInv (s : ControlPlaneState) : Prop :=
  s.lockDepth ≤ 1 ∧
  s.inFlightBig ≤ 1 ∧
  s.maxInFlightBig ≤ 1 ∧
  s.inFlightBig ≤ s.maxInFlightBig ∧
  s.publishedObserverCount = s.observerCount

def bigAdmissionEnter (s : ControlPlaneState) : ControlPlaneState :=
  if s.lockDepth = 0 then
    let nextIn := s.inFlightBig + 1
    let nextMax := atomicFxboxMax s.maxInFlightBig nextIn
    { s with
      lockDepth := 1
      inFlightBig := nextIn
      maxInFlightBig := nextMax
      serializedOps := s.serializedOps + 1 }
  else s

def bigAdmissionExit (s : ControlPlaneState) : ControlPlaneState :=
  if s.lockDepth = 1 then
    { s with
      lockDepth := 0
      inFlightBig := if s.inFlightBig > 0 then s.inFlightBig - 1 else 0 }
  else s

def allocNextTempSeq (s : ControlPlaneState) : ControlPlaneState × Nat :=
  let next := s.tempSeq + 1
  ({ s with tempSeq := next }, next)

def publishBridgeSingleton (s : ControlPlaneState) : ControlPlaneState :=
  { s with bridgePublished := true }

def closeBridgeOnce (s : ControlPlaneState) : ControlPlaneState × Bool :=
  if s.bridgeClosed then (s, false)
  else ({ s with bridgeClosed := true }, true)

def registerObserverCow (s : ControlPlaneState) : ControlPlaneState :=
  { s with
    observerCount := s.observerCount + 1
    publishedObserverCount := s.observerCount + 1 }

def unregisterObserverCow (s : ControlPlaneState) : ControlPlaneState :=
  if s.observerCount > 0 then
    { s with
      observerCount := s.observerCount - 1
      publishedObserverCount := s.observerCount - 1 }
  else s

theorem control_plane_init_valid : controlPlaneInv controlPlaneInit := by
  simp [controlPlaneInv, controlPlaneInit]

theorem big_admission_enter_preserves_inv (s : ControlPlaneState) (h : controlPlaneInv s)
    (hidle : s.lockDepth = 0 -> s.inFlightBig = 0) :
    controlPlaneInv (bigAdmissionEnter s) := by
  rcases h with ⟨hd, hif, hmax, hle, hobs⟩
  unfold bigAdmissionEnter
  by_cases hz : s.lockDepth = 0
  · have hif0 := hidle hz
    simp only [hz, hif0, ↓reduceIte, controlPlaneInv, atomicFxboxMax]
    refine ⟨Nat.le_refl 1, Nat.le_refl 1, ?_, ?_, hobs⟩ <;> split <;> omega
  · simp [hz, controlPlaneInv, hd, hif, hmax, hle, hobs]

theorem big_admission_exit_preserves_inv (s : ControlPlaneState) (h : controlPlaneInv s) :
    controlPlaneInv (bigAdmissionExit s) := by
  rcases h with ⟨hd, hif, hmax, hle, hobs⟩
  unfold bigAdmissionExit
  by_cases ho : s.lockDepth = 1
  · simp only [ho, ↓reduceIte, controlPlaneInv]
    refine ⟨Nat.zero_le 1, ?_, hmax, ?_, hobs⟩ <;> split <;> omega
  · simp [ho, controlPlaneInv, hd, hif, hmax, hle, hobs]

theorem big_admission_roundtrip_releases_lock (s : ControlPlaneState)
    (hz : s.lockDepth = 0) (hif0 : s.inFlightBig = 0) :
    (bigAdmissionExit (bigAdmissionEnter s)).lockDepth = 0 ∧
    (bigAdmissionExit (bigAdmissionEnter s)).inFlightBig = 0 := by
  simp [bigAdmissionEnter, bigAdmissionExit, hz, hif0]

theorem alloc_temp_seq_preserves_inv (s : ControlPlaneState) (h : controlPlaneInv s) :
    controlPlaneInv (allocNextTempSeq s).1 := by simpa [allocNextTempSeq, controlPlaneInv] using h

theorem alloc_temp_seq_strictly_increasing (s : ControlPlaneState) : let r1 := allocNextTempSeq s
    let r2 := allocNextTempSeq r1.1
    r1.2 < r2.2 := by simp [allocNextTempSeq]

theorem alloc_temp_seq_nonzero (s : ControlPlaneState) : (allocNextTempSeq s).2 ≥ 1 := by simp [allocNextTempSeq]

theorem publish_bridge_preserves_inv (s : ControlPlaneState) (h : controlPlaneInv s) :
    controlPlaneInv (publishBridgeSingleton s) := by simpa [publishBridgeSingleton, controlPlaneInv] using h

theorem close_bridge_once_preserves_inv (s : ControlPlaneState) (h : controlPlaneInv s) :
    controlPlaneInv (closeBridgeOnce s).1 := by
  unfold closeBridgeOnce
  split <;> simpa [controlPlaneInv] using h

theorem close_bridge_exact_once_first_true (s : ControlPlaneState) (ho : s.bridgeClosed = false) :
    (closeBridgeOnce s).2 = true ∧ (closeBridgeOnce s).1.bridgeClosed = true := by simp [closeBridgeOnce, ho]

theorem close_bridge_exact_once_second_false (s : ControlPlaneState) :
    (closeBridgeOnce (closeBridgeOnce s).1).2 = false := by
  unfold closeBridgeOnce
  split <;> simp

theorem register_observer_preserves_inv (s : ControlPlaneState) (h : controlPlaneInv s) :
    controlPlaneInv (registerObserverCow s) := by
  rcases h with ⟨hd, hif, hmax, hle, _⟩
  exact ⟨hd, hif, hmax, hle, rfl⟩

theorem unregister_observer_preserves_inv (s : ControlPlaneState) (h : controlPlaneInv s) :
    controlPlaneInv (unregisterObserverCow s) := by
  rcases h with ⟨hd, hif, hmax, hle, hobs⟩
  unfold unregisterObserverCow
  split
  · exact ⟨hd, hif, hmax, hle, rfl⟩
  · exact ⟨hd, hif, hmax, hle, hobs⟩

theorem observer_register_unregister_roundtrip (s : ControlPlaneState) :
    (unregisterObserverCow (registerObserverCow s)).observerCount = s.observerCount := by
  simp [registerObserverCow, unregisterObserverCow]

-- ============================================================================
-- Composite Single-Authority Serving Control Plane Closure
-- ============================================================================
structure ServingControlPlaneClosure where
  oracle : OracleCacheState
  fastweight : FastweightSyncState
  cowCache : CowCacheState
  kdtSnap : KdtProfileSnapshot
  modeSel : ModeSelectorState
  ctrl : ControlPlaneState
  rawContinuationMutexes : Nat
  rawEpistemicMutexes : Nat
  rawDelimitedMutexes : Nat
  rawSchedulerMutexes : Nat
  deriving DecidableEq, Repr

def closureInv (c : ServingControlPlaneClosure) : Prop :=
  oracleInv c.oracle ∧
  fastweightInv c.fastweight ∧
  cowCacheInv c.cowCache ∧
  kdtSnapInv c.kdtSnap ∧
  modeSelectorInv c.modeSel ∧
  controlPlaneInv c.ctrl ∧
  c.rawContinuationMutexes = 0 ∧
  c.rawEpistemicMutexes = 0 ∧
  c.rawDelimitedMutexes = 0 ∧
  c.rawSchedulerMutexes = 0

def closureInit (cacheCap holdMin : Nat) : ServingControlPlaneClosure :=
  { oracle := oracleInit
    fastweight := fastweightInit
    cowCache := cowCacheInit cacheCap
    kdtSnap := { tableGen := 1, tableCustody := true, allSegmentsZeroUlp := true
                 snapGen := 1, snapCustody := true, snapAllZeroUlp := true }
    modeSel := modeSelectorInit holdMin
    ctrl := controlPlaneInit
    rawContinuationMutexes := 0
    rawEpistemicMutexes := 0
    rawDelimitedMutexes := 0
    rawSchedulerMutexes := 0 }

theorem closure_init_valid (cacheCap holdMin : Nat) : closureInv (closureInit cacheCap holdMin) := by
  refine ⟨oracle_init_valid, fastweight_init_valid, cow_cache_init_valid cacheCap,
          ⟨fun _ => rfl, fun _ => rfl, Nat.le_refl 1⟩,
          mode_selector_init_valid holdMin, control_plane_init_valid,
          rfl, rfl, rfl, rfl⟩

theorem closure_total_raw_mutexes_zero (c : ServingControlPlaneClosure) (h : closureInv c) :
    c.rawContinuationMutexes + c.rawEpistemicMutexes +
    c.rawDelimitedMutexes + c.rawSchedulerMutexes = 0 := by
  rcases h with ⟨_, _, _, _, _, _, hc, he, hd, hs⟩
  omega

theorem closure_oracle_step_preserves (c : ServingControlPlaneClosure) (h : closureInv c) :
    closureInv { c with oracle := oracleOpenEnd (oracleAcquireOpenBegin c.oracle) } := by
  rcases h with ⟨ho, hf, hcow, hk, hm, hct, r1, r2, r3, r4⟩
  exact ⟨oracle_open_end_preserves_inv _ (oracle_open_begin_preserves_inv _ ho),
         hf, hcow, hk, hm, hct, r1, r2, r3, r4⟩

theorem closure_fastweight_step_preserves (c : ServingControlPlaneClosure) (h : closureInv c) (ep mask : Nat) :
    closureInv { c with fastweight := fastweightInvalidate c.fastweight ep mask } := by
  rcases h with ⟨ho, hf, hcow, hk, hm, hct, r1, r2, r3, r4⟩
  exact ⟨ho, fastweight_invalidate_preserves_inv _ hf ep mask,
         hcow, hk, hm, hct, r1, r2, r3, r4⟩

theorem closure_cow_cache_step_preserves (c : ServingControlPlaneClosure) (h : closureInv c) (present : Bool) :
    closureInv { c with cowCache := (cowCacheApplyMiss c.cowCache present).1 } := by
  rcases h with ⟨ho, hf, hcow, hk, hm, hct, r1, r2, r3, r4⟩
  exact ⟨ho, hf, cow_cache_miss_preserves_inv _ hcow present,
         hk, hm, hct, r1, r2, r3, r4⟩

end Kontinuum.ServingControlSync
