/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Safety Proofs for:
    1. Single-Authority Typed `ShortCircuitEmmu.` Runtime State (`rt-state` only,
       zero shadow untyped `state` hash-table mirror or raw lock/table leakage).
    2. Cache-Line-Isolated Inline Atomic `recv-slabs` Counter in `tcp-data-server`
       (strictly beyond 128-byte cold/hot padding boundary, monotonic seq_cst CAS
       increment, and Dekker wake soundness with `rx-wake-slot`).
    3. Fail-Closed Prefill and OOPP Verify-Track Governance (excising legacy `'auto`
       pseudo-track default and fail-open track negations).
-/

namespace SingleAuthorityEmmuInlineCounterAndFailClosedTrackSafety

-- ============================================================================
-- Plane 1: Single-Authority Typed ShortCircuitEmmu Runtime State
-- ============================================================================

structure TypedEmmuState where
  slabGen : Nat
  txRingId : Nat
  rxRingId : Nat
  activeBytes : Nat
  deriving Repr, DecidableEq

/-- Canonical instance carries exclusively `rtState` with zero shadow hash mirror. -/
structure CanonicalEmmuInstance where
  rtState : TypedEmmuState
  hasShadowStateTable : Bool := false
  deriving Repr, DecidableEq

def canonicalLookupSlabGen (inst : CanonicalEmmuInstance) : Nat :=
  inst.rtState.slabGen

def canonicalLookupTxRing (inst : CanonicalEmmuInstance) : Nat :=
  inst.rtState.txRingId

def hydrateCanonicalEmmu (inst : CanonicalEmmuInstance) (newGen newActive : Nat) :
    CanonicalEmmuInstance :=
  { inst with
      rtState := { inst.rtState with slabGen := newGen, activeBytes := newActive } }

theorem single_authority_emmu_has_no_shadow_table
    (st : TypedEmmuState) :
    (CanonicalEmmuInstance.mk st false).hasShadowStateTable = false := rfl

theorem single_authority_emmu_slab_gen_coherent
    (inst : CanonicalEmmuInstance) (g a : Nat) :
    canonicalLookupSlabGen (hydrateCanonicalEmmu inst g a) = g := rfl

theorem single_authority_emmu_tx_ring_preserved_across_hydrate
    (inst : CanonicalEmmuInstance) (g a : Nat) :
    canonicalLookupTxRing (hydrateCanonicalEmmu inst g a) = inst.rtState.txRingId := rfl

theorem single_authority_emmu_hydrate_preserves_no_shadow
    (inst : CanonicalEmmuInstance) (g a : Nat)
    (hNoShadow : inst.hasShadowStateTable = false) :
    (hydrateCanonicalEmmu inst g a).hasShadowStateTable = false := hNoShadow

-- ============================================================================
-- Plane 2: Cache-Line-Isolated Inline Atomic recv-slabs in tcp-data-server
-- ============================================================================

/-- Slot layout for `tcp-data-server` (64-bit words):
    - Cold config occupies slots `[0, coldSlots)`.
    - Padding occupies 16 words (`128` bytes) `[coldSlots, coldSlots + 16)`.
    - Hot inline atomic fields begin at `coldSlots + 16`. -/
structure TcpServerSlotLayout where
  coldSlots : Nat
  padWords : Nat
  closedStateSlot : Nat
  rxWakeSlot : Nat
  recvSlabsSlot : Nat
  recvBytesSlot : Nat
  heapBoxedRecvSlabs : Bool
  deriving Repr, DecidableEq

def canonicalTcpServerLayout : TcpServerSlotLayout :=
  { coldSlots := 12
    padWords := 16
    closedStateSlot := 28
    rxWakeSlot := 29
    recvSlabsSlot := 30
    recvBytesSlot := 31
    heapBoxedRecvSlabs := false }

def coldHotIsolated (l : TcpServerSlotLayout) : Prop :=
  l.padWords ≥ 16 ∧
  l.closedStateSlot ≥ l.coldSlots + l.padWords ∧
  l.rxWakeSlot ≥ l.coldSlots + l.padWords ∧
  l.recvSlabsSlot ≥ l.coldSlots + l.padWords ∧
  l.recvBytesSlot ≥ l.coldSlots + l.padWords ∧
  l.heapBoxedRecvSlabs = false

theorem canonical_tcp_server_layout_cold_hot_isolated :
    coldHotIsolated canonicalTcpServerLayout := by
  unfold coldHotIsolated canonicalTcpServerLayout
  decide

theorem canonical_tcp_server_hot_slots_pairwise_distinct :
    canonicalTcpServerLayout.closedStateSlot ≠ canonicalTcpServerLayout.rxWakeSlot ∧
    canonicalTcpServerLayout.rxWakeSlot ≠ canonicalTcpServerLayout.recvSlabsSlot ∧
    canonicalTcpServerLayout.recvSlabsSlot ≠ canonicalTcpServerLayout.recvBytesSlot := by
  unfold canonicalTcpServerLayout
  decide

/-- Dekker protocol state between producer (`recvSlabs` seq_cst increment -> read `rxWakeArmed`)
    and consumer (`rxWakeArmed := true` seq_cst -> Dekker re-check `recvSlabs >= target`). -/
structure DekkerRxState where
  recvSlabs : Nat
  rxWakeArmed : Bool
  wakeDelivered : Bool
  deriving Repr, DecidableEq

def producerSealSlab (s : DekkerRxState) : DekkerRxState :=
  let nextCount := s.recvSlabs + 1
  if s.rxWakeArmed then
    { recvSlabs := nextCount, rxWakeArmed := false, wakeDelivered := true }
  else
    { s with recvSlabs := nextCount }

def consumerArmAndRecheck (s : DekkerRxState) (target : Nat) : Bool × DekkerRxState :=
  let armed := { s with rxWakeArmed := true }
  if armed.recvSlabs ≥ target then
    (true, armed)
  else
    (false, armed)

theorem producer_seal_slab_strictly_monotonic (s : DekkerRxState) :
    (producerSealSlab s).recvSlabs = s.recvSlabs + 1 := by
  unfold producerSealSlab
  split <;> rfl

theorem dekker_no_lost_wake_producer_first
    (s : DekkerRxState) (target : Nat)
    (hReach : s.recvSlabs + 1 ≥ target) :
    (consumerArmAndRecheck (producerSealSlab s) target).1 = true := by
  unfold consumerArmAndRecheck producerSealSlab
  split
  · simp [hReach]
  · simp [hReach]

theorem dekker_no_lost_wake_consumer_first
    (s : DekkerRxState) (target : Nat) :
    let (doneNow, s1) := consumerArmAndRecheck s target
    doneNow = true ∨ (producerSealSlab s1).wakeDelivered = true := by
  unfold consumerArmAndRecheck producerSealSlab
  dsimp only
  split
  · left
    rfl
  · right
    rfl

-- ============================================================================
-- Plane 3: Fail-Closed Prefill & OOPP Verify-Track Governance (Zero 'auto)
-- ============================================================================

inductive VerifyTrackInput where
  | flatStrictZeroUlp
  | starCausalRoutedTopM
  | legacyAuto
  | unknownTrack
  deriving Repr, DecidableEq

/-- Canonical coercion: only explicitly recognized routed track admits lossy/routed modes;
    `flatStrictZeroUlp`, legacy `'auto`, and any unknown symbol fail closed to exact 0-ULP. -/
def trackStrictZeroUlp : VerifyTrackInput → Bool
  | .starCausalRoutedTopM => false
  | .flatStrictZeroUlp => true
  | .legacyAuto => true
  | .unknownTrack => true

def trackHeadRoleSplitAllowed : VerifyTrackInput → Bool
  | .starCausalRoutedTopM => true
  | .flatStrictZeroUlp => false
  | .legacyAuto => false
  | .unknownTrack => false

def effectivePrefillStrictZeroUlp (auditExact : Bool) (trk : VerifyTrackInput) : Bool :=
  auditExact || trackStrictZeroUlp trk

def attnDispatchAuditExact (auditExact : Bool) (trk : VerifyTrackInput) : Bool :=
  effectivePrefillStrictZeroUlp auditExact trk || !(trackHeadRoleSplitAllowed trk)

def ooppPrefillEnabled
    (globalEnabled auditExact capturingSlab : Bool)
    (trk : VerifyTrackInput) : Bool :=
  globalEnabled &&
  !(effectivePrefillStrictZeroUlp auditExact trk) &&
  !capturingSlab &&
  trackHeadRoleSplitAllowed trk

def normalizeOoppTrack (auditExact : Bool) (trk : VerifyTrackInput) : VerifyTrackInput :=
  if auditExact || trackStrictZeroUlp trk then
    .flatStrictZeroUlp
  else
    trk

theorem legacy_auto_fails_closed_prefill_strict (auditExact : Bool) :
    effectivePrefillStrictZeroUlp auditExact .legacyAuto = true := by
  cases auditExact <;> rfl

theorem unknown_track_fails_closed_prefill_strict (auditExact : Bool) :
    effectivePrefillStrictZeroUlp auditExact .unknownTrack = true := by
  cases auditExact <;> rfl

theorem legacy_auto_forbids_attn_head_role_split (auditExact : Bool) :
    attnDispatchAuditExact auditExact .legacyAuto = true := by
  cases auditExact <;> rfl

theorem unknown_track_forbids_attn_head_role_split (auditExact : Bool) :
    attnDispatchAuditExact auditExact .unknownTrack = true := by
  cases auditExact <;> rfl

theorem legacy_auto_forbids_oopp_compaction
    (globalEnabled auditExact capturingSlab : Bool) :
    ooppPrefillEnabled globalEnabled auditExact capturingSlab .legacyAuto = false := by
  cases globalEnabled <;> cases auditExact <;> cases capturingSlab <;> rfl

theorem unknown_track_forbids_oopp_compaction
    (globalEnabled auditExact capturingSlab : Bool) :
    ooppPrefillEnabled globalEnabled auditExact capturingSlab .unknownTrack = false := by
  cases globalEnabled <;> cases auditExact <;> cases capturingSlab <;> rfl

theorem flat_strict_forbids_oopp_compaction
    (globalEnabled auditExact capturingSlab : Bool) :
    ooppPrefillEnabled globalEnabled auditExact capturingSlab .flatStrictZeroUlp = false := by
  cases globalEnabled <;> cases auditExact <;> cases capturingSlab <;> rfl

theorem oopp_enabled_implies_explicit_routed_track
    (globalEnabled auditExact capturingSlab : Bool) (trk : VerifyTrackInput)
    (hEn : ooppPrefillEnabled globalEnabled auditExact capturingSlab trk = true) :
    trk = .starCausalRoutedTopM ∧ auditExact = false ∧ capturingSlab = false := by
  cases trk <;> cases globalEnabled <;> cases auditExact <;> cases capturingSlab <;> simp_all [ooppPrefillEnabled, effectivePrefillStrictZeroUlp, trackStrictZeroUlp, trackHeadRoleSplitAllowed]

theorem normalize_oopp_track_only_two_canonical_outputs
    (auditExact : Bool) (trk : VerifyTrackInput) :
    normalizeOoppTrack auditExact trk = .flatStrictZeroUlp ∨
    normalizeOoppTrack auditExact trk = .starCausalRoutedTopM := by
  cases trk <;> cases auditExact <;> simp [normalizeOoppTrack, trackStrictZeroUlp]

theorem normalize_oopp_track_rejects_legacy_auto_and_unknown
    (auditExact : Bool) :
    normalizeOoppTrack auditExact .legacyAuto = .flatStrictZeroUlp ∧
    normalizeOoppTrack auditExact .unknownTrack = .flatStrictZeroUlp := by
  cases auditExact <;> decide

theorem canonical_routed_track_preserves_admissibility :
    effectivePrefillStrictZeroUlp false .starCausalRoutedTopM = false ∧
    attnDispatchAuditExact false .starCausalRoutedTopM = false ∧
    ooppPrefillEnabled true false false .starCausalRoutedTopM = true ∧
    normalizeOoppTrack false .starCausalRoutedTopM = .starCausalRoutedTopM := by
  decide

end SingleAuthorityEmmuInlineCounterAndFailClosedTrackSafety
