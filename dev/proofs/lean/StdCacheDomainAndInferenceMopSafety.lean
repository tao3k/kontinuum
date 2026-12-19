/-
  Formal Safety Proofs for `Std.Cache` Common Domain, Zero-Leak Resource
  Conservation, Pin/TTL-Protected Eviction, Causal Epoch Fences, Compiled
  128B `still` Cache-Stat Slab Layout & `ExecutionEngineProto.` CLOS-MOP
  (`dev/proofs/lean/StdCacheDomainAndInferenceMopSafety.lean`).

  Zero `sorry`, zero `axiom`, zero digit identifiers; verified under
  `lean -DwarningAsError=true`.
-/

namespace StdCacheDomainAndInferenceMopSafety

-- ============================================================================
-- 1. Bounded Cache State & Zero-Leak Resource Conservation Model
-- ============================================================================

structure BoundedCacheState where
  capacity      : Nat
  live          : Nat
  totalRetained : Nat
  totalReleased : Nat
  currentEpoch  : Nat
  closed        : Bool
  deriving Repr, DecidableEq

def cacheWellFormed (s : BoundedCacheState) : Prop :=
  s.capacity > 0 ∧
  s.live ≤ s.capacity ∧
  s.totalRetained = s.totalReleased + s.live ∧
  (s.closed = true → s.live = 0)

def cacheInsertDirect (s : BoundedCacheState) (entryEpoch : Nat) : BoundedCacheState :=
  if s.closed = false ∧ s.live < s.capacity then
    { s with
      live          := s.live + 1,
      totalRetained := s.totalRetained + 1,
      currentEpoch  := max s.currentEpoch entryEpoch }
  else s

def cacheInsertWithEvict (s : BoundedCacheState) (entryEpoch : Nat) (hasVictim : Bool) : BoundedCacheState :=
  if s.closed = false ∧ s.live = s.capacity ∧ hasVictim = true ∧ s.live > 0 then
    { s with
      live          := s.live,
      totalRetained := s.totalRetained + 1,
      totalReleased := s.totalReleased + 1,
      currentEpoch  := max s.currentEpoch entryEpoch }
  else s

def cacheRemoveOne (s : BoundedCacheState) : BoundedCacheState :=
  if s.closed = false ∧ s.live > 0 then
    { s with
      live          := s.live - 1,
      totalReleased := s.totalReleased + 1 }
  else s

def cacheInvalidateBatch (s : BoundedCacheState) (fenceEpoch : Nat) (staleCount : Nat) : BoundedCacheState :=
  if s.closed = false ∧ staleCount ≤ s.live then
    { s with
      live          := s.live - staleCount,
      totalReleased := s.totalReleased + staleCount,
      currentEpoch  := max s.currentEpoch fenceEpoch }
  else s

def cacheClose (s : BoundedCacheState) : BoundedCacheState :=
  if s.closed = false then
    { s with
      live          := 0,
      totalReleased := s.totalReleased + s.live,
      closed        := true }
  else s

theorem cacheWellFormedPreservedOnInsertDirect
    (s : BoundedCacheState) (ep : Nat) (hwf : cacheWellFormed s) :
    cacheWellFormed (cacheInsertDirect s ep) := by
  rcases hwf with ⟨hcap, hle, hcons, hcl⟩
  simp only [cacheInsertDirect, cacheWellFormed]
  split
  · next h => dsimp only; exact ⟨hcap, by omega, by omega, by intro hc; simp [h.1] at hc⟩
  · exact ⟨hcap, hle, hcons, hcl⟩

theorem cacheWellFormedPreservedOnInsertWithEvict
    (s : BoundedCacheState) (ep : Nat) (hv : Bool) (hwf : cacheWellFormed s) :
    cacheWellFormed (cacheInsertWithEvict s ep hv) := by
  rcases hwf with ⟨hcap, hle, hcons, hcl⟩
  simp only [cacheInsertWithEvict, cacheWellFormed]
  split
  · next h => dsimp only; exact ⟨hcap, hle, by omega, by intro hc; simp [h.1] at hc⟩
  · exact ⟨hcap, hle, hcons, hcl⟩

theorem cacheWellFormedPreservedOnRemoveOne
    (s : BoundedCacheState) (hwf : cacheWellFormed s) :
    cacheWellFormed (cacheRemoveOne s) := by
  rcases hwf with ⟨hcap, hle, hcons, hcl⟩
  simp only [cacheRemoveOne, cacheWellFormed]
  split
  · next h => dsimp only; exact ⟨hcap, by omega, by omega, by intro hc; simp [h.1] at hc⟩
  · exact ⟨hcap, hle, hcons, hcl⟩

theorem cacheWellFormedPreservedOnInvalidateBatch
    (s : BoundedCacheState) (fence stale : Nat) (hwf : cacheWellFormed s) :
    cacheWellFormed (cacheInvalidateBatch s fence stale) := by
  rcases hwf with ⟨hcap, hle, hcons, hcl⟩
  simp only [cacheInvalidateBatch, cacheWellFormed]
  split
  · next h => dsimp only; exact ⟨hcap, by omega, by omega, by intro hc; simp [h.1] at hc⟩
  · exact ⟨hcap, hle, hcons, hcl⟩

theorem cacheWellFormedPreservedOnClose
    (s : BoundedCacheState) (hwf : cacheWellFormed s) :
    cacheWellFormed (cacheClose s) := by
  rcases hwf with ⟨hcap, hle, hcons, hcl⟩
  simp only [cacheClose, cacheWellFormed]
  split
  · dsimp only; exact ⟨hcap, by omega, by omega, by intro _; rfl⟩
  · exact ⟨hcap, hle, hcons, hcl⟩

theorem cacheCloseGuaranteesZeroResourceLeak
    (s : BoundedCacheState) (hwf : cacheWellFormed s) :
    (cacheClose s).live = 0 ∧
    (cacheClose s).totalReleased = (cacheClose s).totalRetained := by
  rcases hwf with ⟨_, _, hcons, hcl⟩
  simp only [cacheClose]
  split
  · dsimp only; exact ⟨rfl, by omega⟩
  · next h =>
    have htr : s.closed = true := by cases hc : s.closed <;> simp_all
    have hlive : s.live = 0 := hcl htr
    exact ⟨hlive, by omega⟩

theorem cacheCloseIsIdempotent
    (s : BoundedCacheState) :
    cacheClose (cacheClose s) = cacheClose s := by
  cases s with
  | mk cap lv ret rel ep cl =>
    cases cl <;> rfl

-- ============================================================================
-- 2. Pin Protection, Active-TTL Protection & Saturating Monotonic TTL Extension
-- ============================================================================

structure CacheEntryMeta where
  pins        : Nat
  ttlExpireMs : Nat
  epoch       : Nat
  lastHitMs   : Nat
  deriving Repr, DecidableEq

def baseEvictable (e : CacheEntryMeta) : Bool :=
  decide (e.pins = 0)

def pinProtectedEvictable (e : CacheEntryMeta) (nowMs : Nat) : Bool :=
  baseEvictable e && decide (e.ttlExpireMs = 0 ∨ nowMs ≥ e.ttlExpireMs)

def saturatePinTtl (oldExpire nowMs ttlMs boundMax : Nat) : Nat :=
  let candidate := min boundMax (nowMs + ttlMs)
  max oldExpire candidate

theorem positivePinsBlockEviction
    (e : CacheEntryMeta) (nowMs : Nat) (hpin : e.pins > 0) :
    pinProtectedEvictable e nowMs = false := by
  unfold pinProtectedEvictable baseEvictable
  have hne : e.pins ≠ 0 := by omega
  simp [hne]

theorem activeTtlPinBlocksEviction
    (e : CacheEntryMeta) (nowMs : Nat) (ht : e.ttlExpireMs > 0) (hactive : nowMs < e.ttlExpireMs) :
    pinProtectedEvictable e nowMs = false := by
  unfold pinProtectedEvictable
  have hnot : ¬ (e.ttlExpireMs = 0 ∨ nowMs ≥ e.ttlExpireMs) := by omega
  simp [hnot]

theorem expiredTtlAndZeroPinsAllowEviction
    (e : CacheEntryMeta) (nowMs : Nat) (hpin : e.pins = 0) (hexp : nowMs ≥ e.ttlExpireMs) :
    pinProtectedEvictable e nowMs = true := by
  unfold pinProtectedEvictable baseEvictable
  simp [hpin, hexp]

theorem saturatePinTtlMonotonic
    (oldExpire nowMs ttlMs boundMax : Nat) :
    saturatePinTtl oldExpire nowMs ttlMs boundMax ≥ oldExpire := by
  unfold saturatePinTtl
  exact Nat.le_max_left _ _

theorem saturatePinTtlBounded
    (oldExpire nowMs ttlMs boundMax : Nat) (hold : oldExpire ≤ boundMax) :
    saturatePinTtl oldExpire nowMs ttlMs boundMax ≤ boundMax := by
  unfold saturatePinTtl
  exact Nat.max_le.mpr ⟨hold, Nat.min_le_left _ _⟩

-- ============================================================================
-- 3. Causal Epoch Fence Monotonicity & Stale-Entry Eradication
-- ============================================================================

def filterByEpochFence (entries : List CacheEntryMeta) (fence : Nat) : List CacheEntryMeta :=
  entries.filter (fun e => decide (e.epoch ≥ fence))

theorem epochFenceSurvivingEntriesAreFresh
    (entries : List CacheEntryMeta) (fence : Nat) (e : CacheEntryMeta)
    (hmem : e ∈ filterByEpochFence entries fence) :
    e.epoch ≥ fence := by
  unfold filterByEpochFence at hmem
  rw [List.mem_filter] at hmem
  exact of_decide_eq_true hmem.2

theorem epochFenceLengthBounded
    (entries : List CacheEntryMeta) (fence : Nat) :
    (filterByEpochFence entries fence).length ≤ entries.length := by
  unfold filterByEpochFence
  exact List.length_filter_le _ _

theorem epochWatermarkMonotonicOnInvalidate
    (s : BoundedCacheState) (fence stale : Nat) :
    (cacheInvalidateBatch s fence stale).currentEpoch ≥ s.currentEpoch := by
  unfold cacheInvalidateBatch
  by_cases h : s.closed = false ∧ stale ≤ s.live
  · simp [h]; exact Nat.le_max_left _ _
  · simp [h]

-- ============================================================================
-- 4. ExecutionEngineProto CLOS-MOP `contract-and` & `policy-append` Soundness
-- ============================================================================

structure EngineProtocolState where
  hasActivePlan : Bool
  planRefcount  : Nat
  contractValid : Bool
  deriving Repr, DecidableEq

def engineContractAdmissible (st : EngineProtocolState) : Bool :=
  st.contractValid && st.hasActivePlan && decide (st.planRefcount ≥ 1)

theorem destroyedEngineRejectedFailClosed
    (st : EngineProtocolState) (hno : st.hasActivePlan = false) :
    engineContractAdmissible st = false := by
  unfold engineContractAdmissible
  simp [hno]

theorem zeroRefcountPlanRejectedFailClosed
    (st : EngineProtocolState) (hz : st.planRefcount = 0) :
    engineContractAdmissible st = false := by
  unfold engineContractAdmissible
  simp [hz]

theorem validLiveEngineAdmitted
    (st : EngineProtocolState)
    (hc : st.contractValid = true)
    (hp : st.hasActivePlan = true)
    (hr : st.planRefcount ≥ 1) :
    engineContractAdmissible st = true := by
  unfold engineContractAdmissible
  simp [hc, hp, hr]

def policyAppendCaps (baseCaps leafCaps : List String) : List String :=
  baseCaps ++ leafCaps

theorem policyAppendPreservesBaseAndLeafCaps
    (baseCaps leafCaps : List String) (c : String) :
    (c ∈ baseCaps → c ∈ policyAppendCaps baseCaps leafCaps) ∧
    (c ∈ leafCaps → c ∈ policyAppendCaps baseCaps leafCaps) := by
  unfold policyAppendCaps
  constructor
  · intro hb; exact List.mem_append_left leafCaps hb
  · intro hl; exact List.mem_append_right baseCaps hl

-- ============================================================================
-- 5. Compiled 128B `still` Cache-Stat Slab Layout & Disjointness
-- ============================================================================

def wordBytes : Nat := 8
def cachelineBytes : Nat := 128
def cachelineWords : Nat := cachelineBytes / wordBytes
def gambitHeaderBytes : Nat := 8
def cacheStatFieldCount : Nat := 5
def cacheStatPadWords : Nat := (cachelineBytes - gambitHeaderBytes) / wordBytes
def cacheStatStrideWords : Nat := cachelineWords

def cacheStatSlotByteAddr (slotIdx : Nat) : Nat :=
  gambitHeaderBytes + (cacheStatPadWords + slotIdx * cacheStatStrideWords) * wordBytes

theorem cacheStatFieldsFitInsideSingleCacheline :
    cacheStatFieldCount ≤ cacheStatStrideWords := by
  decide

theorem cacheStatSlotByteAddrAligned (slotIdx : Nat) :
    cacheStatSlotByteAddr slotIdx % cachelineBytes = 0 := by
  simp only [cacheStatSlotByteAddr, gambitHeaderBytes, cacheStatPadWords, cacheStatStrideWords, cachelineWords, wordBytes, cachelineBytes]
  omega

theorem cacheStatAdjacentSlotsDisjoint (slotIdx : Nat) :
    cacheStatSlotByteAddr slotIdx + cacheStatFieldCount * wordBytes <
    cacheStatSlotByteAddr (slotIdx + 1) := by
  simp only [cacheStatSlotByteAddr, gambitHeaderBytes, cacheStatPadWords, cacheStatStrideWords, cachelineWords, cacheStatFieldCount, wordBytes, cachelineBytes]
  omega

end StdCacheDomainAndInferenceMopSafety
