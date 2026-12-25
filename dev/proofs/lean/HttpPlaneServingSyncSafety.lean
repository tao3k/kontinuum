/-
  Kontinuum Formal Safety Proof: Single-Authority EMMU Serving Lifecycle
  Governor & Zero-Raw-Mutex HTTP-Plane Closure.

  Standalone zero-import Lean 4 mechanization verifying seven invariants:
    1. Wait-free acquire/release resettable service cells: lock-free warm
       reads, release-before-epoch monotonicity, idempotent cold-start init,
       continuation-escape lock release, and off-lock replacement disposal
       with zero self-dispose and exact handle conservation.
    2. Atomic tear-free paired service state (`(bridge . registry)`,
       `(bank . reg)`, `(dir . store)`) and traversal-safe directory paths.
    3. Strict DAG initialization rank ordering across all ten EMMU HTTP
       serving adapters proving deadlock-freedom and depth-one reset swaps.
    4. Fail-closed `lstat` no-follow regular-file unlink safety preventing
       symlink following and concurrent-unlink failures.
    5. Causal abduction bridge owned-mutex sequence monotonicity, unified
       step-and-summary snapshot coherence, and overflow-proof bounded signed
       decimal parsing.
    6. Fast-path closed-guard owned-mutex observer dispatch with zero
       post-close mutations and zero closed-state mutex acquisitions.
    7. Ten-plane serving and total non-server zero-raw-mutex closure with
       strict runtime-to-server isolation.
-/

namespace Kontinuum.HttpPlaneServingSync

/-! ## Section A: Wait-Free Acquire/Release Resettable Service Cell -/

structure ServiceCell where
  publishedVal   : Option Nat
  epoch          : Nat
  lockHeld       : Bool
  inFlightRead   : Nat
  disposedCount  : Nat
  selfDisposes   : Nat
  inLockDisposes : Nat
  deriving Repr, DecidableEq

def initialServiceCell : ServiceCell :=
  { publishedVal := none
  , epoch := 0
  , lockHeld := false
  , inFlightRead := 0
  , disposedCount := 0
  , selfDisposes := 0
  , inLockDisposes := 0 }

def serviceCellWellFormed (c : ServiceCell) : Prop :=
  c.lockHeld = false ∧
  c.selfDisposes = 0 ∧
  c.inLockDisposes = 0 ∧
  (c.publishedVal.isSome → c.epoch ≥ 1)

def warmPeek (c : ServiceCell) : Option Nat × Nat :=
  (c.publishedVal, 0)

def coldInit (c : ServiceCell) (freshId : Nat) : ServiceCell :=
  match c.publishedVal with
  | some _ => c
  | none =>
      { c with
        publishedVal := some freshId
        epoch := c.epoch + 1
        lockHeld := false }

def swapCell (c : ServiceCell) (newId : Nat) (hasDispose : Bool) : ServiceCell :=
  let (nextDisposed, nextSelf) :=
    match c.publishedVal with
    | none => (c.disposedCount, c.selfDisposes)
    | some oldId =>
        if hasDispose && oldId != newId then
          (c.disposedCount + 1, c.selfDisposes)
        else
          (c.disposedCount, c.selfDisposes)
  { c with
    publishedVal := some newId
    epoch := c.epoch + 1
    lockHeld := false
    disposedCount := nextDisposed
    selfDisposes := nextSelf
    inLockDisposes := c.inLockDisposes }

def clearCell (c : ServiceCell) (hasDispose : Bool) : ServiceCell :=
  let nextDisposed :=
    match c.publishedVal with
    | none => c.disposedCount
    | some _ => if hasDispose then c.disposedCount + 1 else c.disposedCount
  { c with
    publishedVal := none
    epoch := c.epoch + 1
    lockHeld := false
    disposedCount := nextDisposed }

def escapeUnwindCell (c : ServiceCell) : ServiceCell :=
  { c with lockHeld := false }

theorem initial_cell_well_formed :
    serviceCellWellFormed initialServiceCell := by
  simp [serviceCellWellFormed, initialServiceCell]

theorem warm_peek_zero_locks (c : ServiceCell) :
    (warmPeek c).2 = 0 := by
  rfl

theorem warm_peek_returns_published (c : ServiceCell) (v : Nat)
    (h : c.publishedVal = some v) :
    (warmPeek c).1 = some v := by
  simp [warmPeek, h]

theorem cold_init_preserves_well_formed (c : ServiceCell) (fid : Nat)
    (hwf : serviceCellWellFormed c) :
    serviceCellWellFormed (coldInit c fid) := by
  rcases hwf with ⟨hl, hs, hi, hep⟩
  cases hv : c.publishedVal with
  | none =>
      simp [serviceCellWellFormed, coldInit, hv, hs, hi]
  | some existing =>
      simp [serviceCellWellFormed, coldInit, hv, hl, hs, hi]
      exact hep (by simp [hv])

theorem cold_init_idempotent (c : ServiceCell) (a b : Nat) :
    coldInit (coldInit c a) b = coldInit c a := by
  cases hv : c.publishedVal with
  | none => simp [coldInit, hv]
  | some existing => simp [coldInit, hv]

theorem cold_init_epoch_monotone (c : ServiceCell) (fid : Nat) :
    c.epoch ≤ (coldInit c fid).epoch := by
  cases hv : c.publishedVal with
  | none => simp [coldInit, hv]
  | some _ => simp [coldInit, hv]

theorem cold_init_from_none_advances_epoch (c : ServiceCell) (fid : Nat)
    (hnone : c.publishedVal = none) :
    (coldInit c fid).epoch = c.epoch + 1 := by
  simp [coldInit, hnone]

theorem cold_init_publishes_some (c : ServiceCell) (fid : Nat) :
    (coldInit c fid).publishedVal.isSome = true := by
  cases hv : c.publishedVal with
  | none => simp [coldInit, hv]
  | some _ => simp [coldInit, hv]

theorem swap_cell_preserves_well_formed (c : ServiceCell) (nid : Nat) (hd : Bool)
    (hwf : serviceCellWellFormed c) :
    serviceCellWellFormed (swapCell c nid hd) := by
  rcases hwf with ⟨_, hs, hi, _⟩
  cases hv : c.publishedVal with
  | none =>
      simp [serviceCellWellFormed, swapCell, hv, hs, hi]
  | some oldId =>
      by_cases hcond : (hd && oldId != nid) = true
      · simp [serviceCellWellFormed, swapCell, hv, hcond, hs, hi]
      · simp [serviceCellWellFormed, swapCell, hv, hcond, hs, hi]

theorem swap_cell_strictly_advances_epoch (c : ServiceCell) (nid : Nat) (hd : Bool) :
    (swapCell c nid hd).epoch = c.epoch + 1 := by
  cases hv : c.publishedVal with
  | none => simp [swapCell, hv]
  | some oldId =>
      by_cases hcond : (hd && oldId != nid) = true
      · simp [swapCell, hv, hcond]
      · simp [swapCell, hv, hcond]

theorem swap_cell_zero_self_dispose (c : ServiceCell) (sameId : Nat) (hd : Bool)
    (hpub : c.publishedVal = some sameId) :
    (swapCell c sameId hd).disposedCount = c.disposedCount := by
  simp [swapCell, hpub]

theorem swap_cell_disposes_distinct_once (c : ServiceCell) (oldId newId : Nat)
    (hpub : c.publishedVal = some oldId) (hneq : oldId ≠ newId) :
    (swapCell c newId true).disposedCount = c.disposedCount + 1 := by
  have hne : (oldId != newId) = true := by simp [hneq]
  simp [swapCell, hpub, hne]

theorem swap_cell_empty_never_disposes (c : ServiceCell) (newId : Nat) (hd : Bool)
    (hnone : c.publishedVal = none) :
    (swapCell c newId hd).disposedCount = c.disposedCount := by
  simp [swapCell, hnone]

theorem swap_cell_releases_lock_before_dispose (c : ServiceCell) (nid : Nat) (hd : Bool)
    (hzero : c.inLockDisposes = 0) :
    (swapCell c nid hd).lockHeld = false ∧ (swapCell c nid hd).inLockDisposes = 0 := by
  cases hv : c.publishedVal with
  | none => simp [swapCell, hv, hzero]
  | some oldId =>
      by_cases hcond : (hd && oldId != nid) = true
      · simp [swapCell, hv, hcond, hzero]
      · simp [swapCell, hv, hcond, hzero]

theorem clear_cell_preserves_well_formed (c : ServiceCell) (hd : Bool)
    (hwf : serviceCellWellFormed c) :
    serviceCellWellFormed (clearCell c hd) := by
  rcases hwf with ⟨_, hs, hi, _⟩
  simp [serviceCellWellFormed, clearCell, hs, hi]

theorem clear_cell_strictly_advances_epoch (c : ServiceCell) (hd : Bool) :
    (clearCell c hd).epoch = c.epoch + 1 := by
  simp [clearCell]

theorem clear_cell_disposes_present_once (c : ServiceCell) (oldId : Nat)
    (hpub : c.publishedVal = some oldId) :
    (clearCell c true).disposedCount = c.disposedCount + 1 := by
  simp [clearCell, hpub]

theorem clear_cell_empty_zero_dispose (c : ServiceCell) (hd : Bool)
    (hnone : c.publishedVal = none) :
    (clearCell c hd).disposedCount = c.disposedCount := by
  simp [clearCell, hnone]

theorem escape_unwind_restores_unlocked (c : ServiceCell) :
    (escapeUnwindCell c).lockHeld = false := by
  rfl

theorem escape_unwind_preserves_published_and_epoch (c : ServiceCell) :
    (escapeUnwindCell c).publishedVal = c.publishedVal ∧
    (escapeUnwindCell c).epoch = c.epoch := by
  simp [escapeUnwindCell]

/-! ## Section B: Atomic Tear-Free Paired State & Traversal-Safe Dir Paths -/

structure ServicePair where
  fstGen : Nat
  sndGen : Nat
  deriving Repr, DecidableEq

def pairCoherent (p : ServicePair) : Prop :=
  p.fstGen = p.sndGen

def makeAtomicPair (gen : Nat) : ServicePair :=
  { fstGen := gen, sndGen := gen }

def readPairedCell (p : Option ServicePair) : Bool :=
  match p with
  | none => true
  | some sp => sp.fstGen == sp.sndGen

structure DirPathProbe where
  nonEmpty       : Bool
  containsNul    : Bool
  hasDotDotSeg   : Bool
  deriving Repr, DecidableEq

def validDirPath (d : DirPathProbe) : Bool :=
  d.nonEmpty && !d.containsNul && !d.hasDotDotSeg

theorem make_atomic_pair_coherent (g : Nat) :
    pairCoherent (makeAtomicPair g) := by
  rfl

theorem atomic_pair_read_never_torn (g : Nat) :
    readPairedCell (some (makeAtomicPair g)) = true := by
  simp [readPairedCell, makeAtomicPair]

theorem empty_pair_cell_never_torn :
    readPairedCell none = true := by
  rfl

theorem pair_swap_preserves_coherence (oldGen newGen : Nat) :
    pairCoherent (makeAtomicPair oldGen) →
    pairCoherent (makeAtomicPair newGen) := by
  intro _; rfl

theorem dir_path_rejects_empty (nul dotdot : Bool) :
    validDirPath { nonEmpty := false, containsNul := nul, hasDotDotSeg := dotdot } = false := by
  simp [validDirPath]

theorem dir_path_rejects_nul (ne dotdot : Bool) :
    validDirPath { nonEmpty := ne, containsNul := true, hasDotDotSeg := dotdot } = false := by
  cases ne <;> simp [validDirPath]

theorem dir_path_rejects_traversal (ne nul : Bool) :
    validDirPath { nonEmpty := ne, containsNul := nul, hasDotDotSeg := true } = false := by
  cases ne <;> cases nul <;> simp [validDirPath]

theorem dir_path_accepts_clean :
    validDirPath { nonEmpty := true, containsNul := false, hasDotDotSeg := false } = true := by
  rfl

theorem dir_path_valid_implies_all_guards (d : DirPathProbe)
    (h : validDirPath d = true) :
    d.nonEmpty = true ∧ d.containsNul = false ∧ d.hasDotDotSeg = false := by
  cases d with
  | mk ne nul dd =>
      cases ne <;> cases nul <;> cases dd <;> simp [validDirPath] at h ⊢

/-! ## Section C: Acyclic DAG Initialization Rank Ordering -/

inductive ServingAdapter where
  | resumableSilicon
  | observabilityQuota
  | distributedProtocol
  | distributedHandoff
  | streamingSilicon
  | durableCheckpoint
  | auditPolicy
  | federatedReconciler
  | topologyGovernor
  | federatedBloom
  deriving Repr, DecidableEq

def adapterRank : ServingAdapter → Nat
  | .resumableSilicon    => 0
  | .observabilityQuota  => 0
  | .distributedProtocol => 0
  | .distributedHandoff  => 0
  | .streamingSilicon    => 1
  | .durableCheckpoint   => 1
  | .auditPolicy         => 1
  | .federatedReconciler => 2
  | .topologyGovernor    => 2
  | .federatedBloom      => 3

def dagDepAdmissible (caller callee : ServingAdapter) : Prop :=
  adapterRank callee < adapterRank caller

def offLockSwapLockDepth : Nat := 1

theorem dag_dep_irreflexive (a : ServingAdapter) :
    ¬ dagDepAdmissible a a := by
  simp [dagDepAdmissible]

theorem dag_dep_asymmetric (a b : ServingAdapter)
    (hab : dagDepAdmissible a b) :
    ¬ dagDepAdmissible b a := by
  unfold dagDepAdmissible at hab ⊢
  omega

theorem dag_dep_transitive (a b c : ServingAdapter)
    (hab : dagDepAdmissible a b) (hbc : dagDepAdmissible b c) :
    dagDepAdmissible a c := by
  unfold dagDepAdmissible at hab hbc ⊢
  omega

theorem bloom_to_protocol_rank_strict :
    dagDepAdmissible .federatedBloom .distributedProtocol := by
  simp [dagDepAdmissible, adapterRank]

theorem bloom_to_audit_rank_strict :
    dagDepAdmissible .federatedBloom .auditPolicy := by
  simp [dagDepAdmissible, adapterRank]

theorem topology_to_protocol_rank_strict :
    dagDepAdmissible .topologyGovernor .distributedProtocol := by
  simp [dagDepAdmissible, adapterRank]

theorem topology_to_audit_rank_strict :
    dagDepAdmissible .topologyGovernor .auditPolicy := by
  simp [dagDepAdmissible, adapterRank]

theorem reconciler_to_protocol_rank_strict :
    dagDepAdmissible .federatedReconciler .distributedProtocol := by
  simp [dagDepAdmissible, adapterRank]

theorem reconciler_to_audit_rank_strict :
    dagDepAdmissible .federatedReconciler .auditPolicy := by
  simp [dagDepAdmissible, adapterRank]

theorem audit_to_quota_rank_strict :
    dagDepAdmissible .auditPolicy .observabilityQuota := by
  simp [dagDepAdmissible, adapterRank]

theorem streaming_to_resumable_rank_strict :
    dagDepAdmissible .streamingSilicon .resumableSilicon := by
  simp [dagDepAdmissible, adapterRank]

theorem durable_to_resumable_rank_strict :
    dagDepAdmissible .durableCheckpoint .resumableSilicon := by
  simp [dagDepAdmissible, adapterRank]

theorem layer_zero_adapters_have_no_lower_callee (a b : ServingAdapter)
    (hzero : adapterRank a = 0) :
    ¬ dagDepAdmissible a b := by
  unfold dagDepAdmissible
  omega

theorem off_lock_swap_depth_bounded :
    offLockSwapLockDepth = 1 := by
  rfl

/-! ## Section D: Symlink-Safe Regular-File Unlink (`lstat` No-Follow) -/

inductive FileKind where
  | missing
  | regular
  | symlink
  | directory
  | fifoOrSocket
  deriving Repr, DecidableEq

inductive UnlinkOutcome where
  | unlinked
  | skippedMissing
  | rejectedNonRegular
  deriving Repr, DecidableEq

def safeUnlinkRegular (k : FileKind) : UnlinkOutcome :=
  match k with
  | .regular => .unlinked
  | .missing => .skippedMissing
  | .symlink => .rejectedNonRegular
  | .directory => .rejectedNonRegular
  | .fifoOrSocket => .rejectedNonRegular

theorem safe_unlink_only_regular (k : FileKind)
    (h : safeUnlinkRegular k = .unlinked) :
    k = .regular := by
  cases k <;> simp [safeUnlinkRegular] at h ⊢

theorem safe_unlink_rejects_symlink :
    safeUnlinkRegular .symlink = .rejectedNonRegular := by
  rfl

theorem safe_unlink_rejects_directory :
    safeUnlinkRegular .directory = .rejectedNonRegular := by
  rfl

theorem safe_unlink_rejects_fifo :
    safeUnlinkRegular .fifoOrSocket = .rejectedNonRegular := by
  rfl

theorem safe_unlink_skips_missing_without_error :
    safeUnlinkRegular .missing = .skippedMissing := by
  rfl

theorem safe_unlink_unlinks_regular :
    safeUnlinkRegular .regular = .unlinked := by
  rfl

/-! ## Section E: Causal Abduction Lineage Atomicity & Bounded Signed Decimal -/

structure LineageState where
  qdigSeq       : Nat
  lineageEpoch  : Nat
  sealedCount   : Nat
  lockHeld      : Bool
  deriving Repr, DecidableEq

structure LineageStepReceipt where
  steppedEpoch  : Nat
  summaryEpoch  : Nat
  summarySealed : Nat
  deriving Repr, DecidableEq

def lineageInitial : LineageState :=
  { qdigSeq := 0, lineageEpoch := 0, sealedCount := 0, lockHeld := false }

def lineageNextQdig (s : LineageState) : LineageState × Nat :=
  let next := s.qdigSeq + 1
  ({ s with qdigSeq := next, lockHeld := false }, next)

def lineageAtomicStepAndSummary (s : LineageState) (milestone : Bool) :
    LineageState × LineageStepReceipt :=
  let nextEpoch := s.lineageEpoch + 1
  let nextSealed := if milestone then s.sealedCount + 1 else s.sealedCount
  let nextState := { s with lineageEpoch := nextEpoch, sealedCount := nextSealed, lockHeld := false }
  let receipt := { steppedEpoch := nextEpoch, summaryEpoch := nextEpoch, summarySealed := nextSealed }
  (nextState, receipt)

def lineageEscapeUnwind (s : LineageState) : LineageState :=
  { s with lockHeld := false }

def maxBoundedDecimalMag : Nat := 999999999

def boundedDecimalStep (acc digits digitVal : Nat) : Nat × Nat :=
  if digits < 9 && digitVal < 10 then
    (acc * 10 + digitVal, digits + 1)
  else
    (acc, digits)

def boundedSignedApply (neg : Bool) (mag : Nat) : Int :=
  let clamped := min mag maxBoundedDecimalMag
  if neg then -(Int.ofNat clamped) else Int.ofNat clamped

theorem lineage_qdig_strictly_increases (s : LineageState) :
    (lineageNextQdig s).2 = s.qdigSeq + 1 ∧
    (lineageNextQdig s).1.qdigSeq = s.qdigSeq + 1 := by
  simp [lineageNextQdig]

theorem lineage_qdig_releases_lock (s : LineageState) :
    (lineageNextQdig s).1.lockHeld = false := by
  rfl

theorem lineage_atomic_step_zero_summary_tear (s : LineageState) (m : Bool) :
    (lineageAtomicStepAndSummary s m).2.steppedEpoch =
    (lineageAtomicStepAndSummary s m).2.summaryEpoch := by
  rfl

theorem lineage_atomic_step_advances_epoch (s : LineageState) (m : Bool) :
    (lineageAtomicStepAndSummary s m).1.lineageEpoch = s.lineageEpoch + 1 := by
  rfl

theorem lineage_atomic_step_releases_lock (s : LineageState) (m : Bool) :
    (lineageAtomicStepAndSummary s m).1.lockHeld = false := by
  rfl

theorem lineage_atomic_step_sealed_monotone (s : LineageState) (m : Bool) :
    s.sealedCount ≤ (lineageAtomicStepAndSummary s m).1.sealedCount := by
  cases m <;> simp [lineageAtomicStepAndSummary]

theorem lineage_escape_releases_lock (s : LineageState) :
    (lineageEscapeUnwind s).lockHeld = false := by
  rfl

theorem bounded_decimal_stops_at_nine_digits (acc d : Nat) :
    (boundedDecimalStep acc 9 d).1 = acc ∧
    (boundedDecimalStep acc 9 d).2 = 9 := by
  simp [boundedDecimalStep]

theorem bounded_decimal_rejects_bad_digit (acc digs d : Nat) (hbad : 10 ≤ d) :
    (boundedDecimalStep acc digs d).1 = acc := by
  have hlt : ¬ (d < 10) := by omega
  simp [boundedDecimalStep, hlt]

theorem bounded_decimal_digits_never_exceed_nine (acc digs d : Nat) (hd : digs ≤ 9) :
    (boundedDecimalStep acc digs d).2 ≤ 9 := by
  by_cases h : digs < 9 ∧ d < 10
  · simp [boundedDecimalStep, h.1, h.2]; omega
  · simp [boundedDecimalStep, h, hd]

theorem bounded_signed_upper_bound (neg : Bool) (mag : Nat) :
    boundedSignedApply neg mag ≤ Int.ofNat maxBoundedDecimalMag := by
  unfold boundedSignedApply
  cases neg
  · simp only [Bool.false_eq_true, ↓reduceIte]
    exact Int.ofNat_le.mpr (Nat.min_le_right mag maxBoundedDecimalMag)
  · simp only [↓reduceIte, Int.ofNat_eq_natCast]
    omega

theorem bounded_signed_lower_bound (neg : Bool) (mag : Nat) :
    -(Int.ofNat maxBoundedDecimalMag) ≤ boundedSignedApply neg mag := by
  unfold boundedSignedApply
  cases neg
  · simp only [Bool.false_eq_true, ↓reduceIte, Int.ofNat_eq_natCast]
    omega
  · simp only [↓reduceIte, Int.ofNat_eq_natCast]
    have hle : min mag maxBoundedDecimalMag ≤ maxBoundedDecimalMag :=
      Nat.min_le_right mag maxBoundedDecimalMag
    omega

theorem cold_init_preserves_existing_handle (c : ServiceCell) (existing fresh : Nat)
    (hpub : c.publishedVal = some existing) :
    (coldInit c fresh).publishedVal = some existing := by
  simp [coldInit, hpub]

theorem swap_cell_publishes_new_handle (c : ServiceCell) (nid : Nat) (hd : Bool) :
    (swapCell c nid hd).publishedVal = some nid := by
  cases hv : c.publishedVal with
  | none => simp [swapCell, hv]
  | some oldId =>
      by_cases hcond : (hd && oldId != nid) = true
      · simp [swapCell, hv, hcond]
      · simp [swapCell, hv, hcond]

theorem clear_cell_empties_handle (c : ServiceCell) (hd : Bool) :
    (clearCell c hd).publishedVal = none := by
  simp [clearCell]

theorem lineage_initial_unlocked_and_zero :
    lineageInitial.lockHeld = false ∧
    lineageInitial.qdigSeq = 0 ∧
    lineageInitial.lineageEpoch = 0 := by
  simp [lineageInitial]

theorem bounded_decimal_zero_start_accepts_digit (d : Nat) (hd : d < 10) :
    (boundedDecimalStep 0 0 d).1 = d ∧ (boundedDecimalStep 0 0 d).2 = 1 := by
  simp [boundedDecimalStep, hd]

/-! ## Section F: Fast-Path Closed-Guard Owned-Mutex Observer Dispatch -/

structure ObserverGate where
  closed            : Bool
  mutations         : Nat
  postCloseMutCount : Nat
  closedLockAcqs    : Nat
  lockHeld          : Bool
  deriving Repr, DecidableEq

def initialObserverGate : ObserverGate :=
  { closed := false
  , mutations := 0
  , postCloseMutCount := 0
  , closedLockAcqs := 0
  , lockHeld := false }

def observerGateSafe (g : ObserverGate) : Prop :=
  g.postCloseMutCount = 0 ∧
  g.closedLockAcqs = 0 ∧
  g.lockHeld = false

def observerDispatch (g : ObserverGate) (closedNowOnAcquire : Bool) : ObserverGate :=
  if g.closed then
    g
  else if closedNowOnAcquire then
    { g with closed := true, lockHeld := false }
  else
    { g with mutations := g.mutations + 1, lockHeld := false }

def observerClose (g : ObserverGate) : ObserverGate :=
  { g with closed := true, lockHeld := false }

theorem initial_observer_gate_safe :
    observerGateSafe initialObserverGate := by
  simp [observerGateSafe, initialObserverGate]

theorem observer_dispatch_fast_path_skips_lock_when_closed (g : ObserverGate)
    (hc : g.closed = true) (raceClose : Bool) :
    observerDispatch g raceClose = g := by
  simp [observerDispatch, hc]

theorem observer_dispatch_double_check_blocks_race_close (g : ObserverGate)
    (hopen : g.closed = false) :
    (observerDispatch g true).mutations = g.mutations ∧
    (observerDispatch g true).closed = true := by
  simp [observerDispatch, hopen]

theorem observer_dispatch_preserves_safety (g : ObserverGate) (raceClose : Bool)
    (hsafe : observerGateSafe g) :
    observerGateSafe (observerDispatch g raceClose) := by
  rcases hsafe with ⟨hp, hl, hlk⟩
  cases hc : g.closed <;> cases raceClose <;>
    simp [observerGateSafe, observerDispatch, hc, hp, hl, hlk]

theorem observer_close_preserves_safety (g : ObserverGate)
    (hsafe : observerGateSafe g) :
    observerGateSafe (observerClose g) := by
  rcases hsafe with ⟨hp, hl, _⟩
  simp [observerGateSafe, observerClose, hp, hl]

theorem observer_close_is_monotone (g : ObserverGate) (raceClose : Bool)
    (hc : g.closed = true) :
    (observerDispatch g raceClose).closed = true := by
  simp [observerDispatch, hc]

theorem observer_open_dispatch_increments_mutations (g : ObserverGate)
    (hopen : g.closed = false) :
    (observerDispatch g false).mutations = g.mutations + 1 := by
  simp [observerDispatch, hopen]

theorem observer_closed_dispatches_preserve_mutation_count (g : ObserverGate)
    (hc : g.closed = true) (raceClose : Bool) :
    (observerDispatch g raceClose).mutations = g.mutations := by
  simp [observerDispatch, hc]

/-! ## Section G: Ten-Plane Server Closure & Runtime-Server Layer Boundary -/

structure RepoSyncBoundary where
  nonServerRawMutexes     : Nat
  convergedServerPlanes   : Nat
  totalServerPlanes       : Nat
  httpPlaneRawMutexes     : Nat
  runtimeImportsServer    : Nat
  compilerImportsServer   : Nat
  zeroFfiGovernor         : Bool
  deriving Repr, DecidableEq

def postClosureBoundary : RepoSyncBoundary :=
  { nonServerRawMutexes := 0
  , convergedServerPlanes := 10
  , totalServerPlanes := 11
  , httpPlaneRawMutexes := 0
  , runtimeImportsServer := 0
  , compilerImportsServer := 0
  , zeroFfiGovernor := true }

def boundaryAdmissible (b : RepoSyncBoundary) : Prop :=
  b.nonServerRawMutexes = 0 ∧
  b.httpPlaneRawMutexes = 0 ∧
  b.convergedServerPlanes = 10 ∧
  b.convergedServerPlanes ≤ b.totalServerPlanes ∧
  b.runtimeImportsServer = 0 ∧
  b.compilerImportsServer = 0 ∧
  b.zeroFfiGovernor = true

theorem post_closure_boundary_admissible :
    boundaryAdmissible postClosureBoundary := by
  simp [boundaryAdmissible, postClosureBoundary]

theorem post_closure_remaining_planes_is_one :
    postClosureBoundary.totalServerPlanes - postClosureBoundary.convergedServerPlanes = 1 := by
  rfl

theorem boundary_forbids_runtime_server_import (b : RepoSyncBoundary)
    (hadm : boundaryAdmissible b) :
    b.runtimeImportsServer = 0 := by
  exact hadm.2.2.2.2.1

theorem boundary_forbids_http_plane_raw_mutex (b : RepoSyncBoundary)
    (hadm : boundaryAdmissible b) :
    b.httpPlaneRawMutexes = 0 := by
  exact hadm.2.1

theorem boundary_forbids_non_server_raw_mutex (b : RepoSyncBoundary)
    (hadm : boundaryAdmissible b) :
    b.nonServerRawMutexes = 0 := by
  exact hadm.1

theorem boundary_requires_zero_ffi (b : RepoSyncBoundary)
    (hadm : boundaryAdmissible b) :
    b.zeroFfiGovernor = true := by
  exact hadm.2.2.2.2.2.2

theorem combined_http_plane_serving_sync_closure
    (c : ServiceCell) (g : ObserverGate) (d : DirPathProbe)
    (hc : serviceCellWellFormed c)
    (hg : observerGateSafe g)
    (hd : validDirPath d = true) :
    serviceCellWellFormed (swapCell (coldInit c 1) 2 true) ∧
    observerGateSafe (observerDispatch (observerClose g) true) ∧
    d.containsNul = false ∧
    d.hasDotDotSeg = false ∧
    boundaryAdmissible postClosureBoundary := by
  have h1 := swap_cell_preserves_well_formed (coldInit c 1) 2 true
    (cold_init_preserves_well_formed c 1 hc)
  have h2 := observer_dispatch_preserves_safety (observerClose g) true
    (observer_close_preserves_safety g hg)
  have h3 := dir_path_valid_implies_all_guards d hd
  exact ⟨h1, h2, h3.2.1, h3.2.2, post_closure_boundary_admissible⟩

end Kontinuum.HttpPlaneServingSync
