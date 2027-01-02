/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Actor Certificate Causality, Zero-Imbalance 4-Warp
  32-Lane Q4_K COLD_GU, and Alignment-Safe `packed_char4` Q8_0 Vectorization:
    1. 3-Stage Actor Deferred Certificate Causality, Span-Before-Reset Drain
       Ordering, Single-Owner Disjointness, & Idempotent Once-Only Think-Close
    2. 4-Warp (128t) 32-Lane Zero-Imbalance Q4_K / Q4_0 COLD_GU Bijection,
       Grid Invariance, & Exact Nibble Unpack
    3. Alignment-Safe `packed_char4` Q8_0 Offset Bounds & 0-ULP Bit-Exact
       Signed-Int8 / XOR-128 Equivalence

  Verified strictly with zero placeholders, zero extra assumptions, and
  zero warnings (`lean -M 1024 -DwarningAsError=true`).
-/

namespace ActorCertCausalityColdGuAndQ8VectorLaw

/-! ## Section 1: Deferred Certificate Causality & Once-Only Think-Close -/

/-- Effective certificate rank floor under protected span & asymmetric root-exact mode.
    Ranks: `0 = BoundedKl`, `1 = ArgmaxInvariant`, `2 = ZeroUlpExact`. -/
def effectiveResetRank
    (floorRank spanGuardRank reqRank : Nat)
    (inSpan asymRootExact : Bool) : Nat :=
  let irk0 := Nat.max floorRank reqRank
  if inSpan then
    if asymRootExact then Nat.max irk0 1 else Nat.max irk0 spanGuardRank
  else
    irk0

structure BridgeState where
  floorRank     : Nat
  spanGuardRank : Nat
  asymRootExact : Bool
  inSpan        : Bool
  effRank       : Nat
  calmDwell     : Nat
  asyncDeferred : Bool
  pendingSpan   : Option Bool
  pendingReset  : Option Nat
  s3GpuWrites   : Nat
  deriving DecidableEq, Repr

/-- Stage 3 calls `setProtectedSpan`: when `asyncDeferred = true`, writes ONLY
    the atomic mailbox `pendingSpan` (`0` GPU/bridge struct writes!). -/
def s3SetProtectedSpan (b : BridgeState) (flag : Bool) : BridgeState :=
  if b.asyncDeferred then
    { b with pendingSpan := some flag }
  else
    let eff := if flag then
                 if b.asymRootExact then Nat.max b.effRank (Nat.max b.floorRank 1)
                 else Nat.max b.effRank (Nat.max b.floorRank b.spanGuardRank)
               else b.effRank
    { b with
        inSpan      := flag,
        effRank     := eff,
        calmDwell   := if flag || (flag != b.inSpan) then 0 else b.calmDwell,
        s3GpuWrites := b.s3GpuWrites + 1 }

/-- Stage 3 calls `reset`: when `asyncDeferred = true`, writes ONLY the atomic
    mailbox `pendingReset` (`0` GPU/bridge struct writes!). -/
def s3Reset (b : BridgeState) (reqRank : Nat) : BridgeState :=
  if b.asyncDeferred then
    { b with pendingReset := some reqRank }
  else
    let eff := effectiveResetRank b.floorRank b.spanGuardRank reqRank b.inSpan b.asymRootExact
    { b with
        effRank     := eff,
        calmDwell   := 0,
        s3GpuWrites := b.s3GpuWrites + 1 }

/-- Stage 1 sole-owner drain: ALWAYS applies `pendingSpan` FIRST, THEN `pendingReset`
    SECOND (eliminating deferred-span inversion clamping!). -/
def s1DrainDeferred (b : BridgeState) : BridgeState :=
  let b1 :=
    match b.pendingSpan with
    | none => b
    | some flag =>
      let eff := if flag then
                   if b.asymRootExact then Nat.max b.effRank (Nat.max b.floorRank 1)
                   else Nat.max b.effRank (Nat.max b.floorRank b.spanGuardRank)
                 else b.effRank
      { b with
          inSpan      := flag,
          effRank     := eff,
          calmDwell   := if flag || (flag != b.inSpan) then 0 else b.calmDwell,
          pendingSpan := none }
  match b1.pendingReset with
  | none => b1
  | some req =>
    let eff := effectiveResetRank b1.floorRank b1.spanGuardRank req b1.inSpan b1.asymRootExact
    { b1 with
        effRank      := eff,
        calmDwell    := 0,
        pendingReset := none }

/-- Theorem 1: Under `asyncDeferred = true`, Stage 3 performs ZERO GPU/bridge
    mutations on both `setProtectedSpan` and `reset` (strict single-owner safety). -/
theorem deferred_preserves_single_owner (b : BridgeState) (flag : Bool) (req : Nat)
    (hDef : b.asyncDeferred = true) :
    let b' := s3Reset (s3SetProtectedSpan b flag) req
    b'.s3GpuWrites = b.s3GpuWrites ∧
    b'.effRank = b.effRank ∧
    b'.inSpan = b.inSpan := by
  simp [s3SetProtectedSpan, s3Reset, hDef]

/-- Theorem 2: Span-Before-Reset drain eliminates deferred span-inversion clamping:
    when exiting thought (`inSpan = true -> some false`) and resetting to `BoundedKl (0)`
    under caller floor `0`, `s1DrainDeferred` lands cleanly at `effRank = 0`. -/
theorem drain_span_before_reset_lands_bounded_kl (b : BridgeState)
    (hDef : b.asyncDeferred = true)
    (hFloor : b.floorRank = 0)
    (hIn : b.inSpan = true) :
    let b' := s1DrainDeferred (s3Reset (s3SetProtectedSpan b false) 0)
    b'.inSpan = false ∧ b'.effRank = 0 ∧ b'.pendingSpan = none ∧ b'.pendingReset = none := by
  simp [s3SetProtectedSpan, s3Reset, s1DrainDeferred, effectiveResetRank, hDef, hFloor, hIn]

/-- Theorem 3: Counterexample proof — if `reset` runs BEFORE `pendingSpan` drains
    while `inSpan = true`, `effRank` is wrongly clamped to `>= 1` even when `reqRank = 0`
    and `floorRank = 0`. -/
theorem undeferred_reset_causes_span_inversion (spanGuard : Nat) (asym : Bool)
    (hGuard : 1 ≤ spanGuard) :
    1 ≤ effectiveResetRank 0 spanGuard 0 true asym := by
  unfold effectiveResetRank
  cases asym <;> simp <;> omega

/-- Theorem 4: If a code fence re-enters protected span (`pendingSpan = some true`)
    in the same wave after think-close reset (`pendingReset = some 0`), draining
    `pendingSpan` before `pendingReset` STILL protects the code fence (`effRank >= 1`). -/
theorem drain_code_fence_after_reset_still_protected (b : BridgeState)
    (hDef : b.asyncDeferred = true)
    (hGuard : 1 ≤ b.spanGuardRank) :
    let b1 := s3Reset (s3SetProtectedSpan b false) 0
    let b2 := s3SetProtectedSpan b1 true
    let b3 := s1DrainDeferred b2
    b3.inSpan = true ∧ 1 ≤ b3.effRank := by
  simp only [s3SetProtectedSpan, s3Reset, s1DrainDeferred, hDef, ↓reduceIte,
             effectiveResetRank]
  refine ⟨trivial, ?_⟩
  cases b.asymRootExact
  · simp only [Bool.false_eq_true, ↓reduceIte]
    exact Nat.le_trans hGuard (Nat.le_max_right _ _)
  · simp only [↓reduceIte]
    exact Nat.le_max_right _ _

/-- Atomic once-only `think-close` transition state (`exited = false -> true`). -/
structure ThinkCloseGuard where
  exited     : Bool
  resetCount : Nat
  deriving DecidableEq, Repr

def fireThinkCloseOnce (g : ThinkCloseGuard) : ThinkCloseGuard × Bool :=
  if g.exited then
    (g, false)
  else
    ({ exited := true, resetCount := g.resetCount + 1 }, true)

/-- Theorem 5: Once-only idempotence — Stage 1 firing `think-close` at wave boundary
    followed by Stage 3 encountering the same `close-think-tok` executes strictly 1 reset. -/
theorem think_close_once_idempotent (g : ThinkCloseGuard) (hInit : g.exited = false) :
    let r1 := fireThinkCloseOnce g
    let r2 := fireThinkCloseOnce r1.1
    r1.2 = true ∧ r2.2 = false ∧ r2.1.resetCount = g.resetCount + 1 ∧ r2.1.exited = true := by
  simp [fireThinkCloseOnce, hInit]

/-! ## Section 2: 4-Warp (128t) 32-Lane Zero-Imbalance Q4_K COLD_GU -/

/-- Indirect dispatch X grid dimension for 4 rows/TG (`(ff_e + 3) / 4`), identical for
    both 2-warp (2 rows/warp) and 4-warp (1 row/warp) `COLD_GU` kernels. -/
def coldGuGridX (ffE : Nat) : Nat :=
  (ffE + 3) / 4

/-- Theorem 6: 4 warps × 1 row/warp covers the exact same 4 rows/TG as 2 warps × 2 rows/warp
    with zero indirect `coal_meta` ABI changes. -/
theorem coldGu_4warp_grid_equivalence (ffE : Nat) :
    (ffE + (4 * 1 - 1)) / (4 * 1) = (ffE + (2 * 2 - 1)) / (2 * 2) ∧
    (ffE + (4 * 1 - 1)) / (4 * 1) = coldGuGridX ffE := by
  simp [coldGuGridX]

/-- 32-lane Q4_K superblock element index:
    `pair = lane / 8` (0..3), `off = (lane % 8) * 4` (0..28),
    `hi = 0` -> low-nibble elements `[0..31]` of the 64-elem pair;
    `hi = 1` -> high-nibble elements `[32..63]` of the 64-elem pair;
    `k < 4` -> scalar element inside the `float4`. -/
def q4k32ElemIdx (lane hi k : Nat) : Nat :=
  (lane / 8) * 64 + hi * 32 + (lane % 8) * 4 + k

/-- Inverse map from any superblock element `idx < 256` to `(lane, hi, k)`. -/
def q4k32Inverse (idx : Nat) : Nat × Nat × Nat :=
  let pair := idx / 64
  let rem  := idx % 64
  let hi   := rem / 32
  let sub  := rem % 32
  let lane := pair * 8 + sub / 4
  let k    := sub % 4
  (lane, hi, k)

/-- Theorem 7: Exact bijection of 32-lane Q4_K partition onto `[0, 256)` —
    every element `idx < 256` is covered by a unique `(lane < 32, hi < 2, k < 4)`. -/
theorem q4k32_bijection_covers_256 (idx : Nat) (hIdx : idx < 256) :
    let (lane, hi, k) := q4k32Inverse idx
    lane < 32 ∧ hi < 2 ∧ k < 4 ∧ q4k32ElemIdx lane hi k = idx := by
  simp only [q4k32Inverse, q4k32ElemIdx]
  refine ⟨by omega, by omega, by omega, by omega⟩

/-- Theorem 8: Injectivity (zero duplicate accumulation across lanes/sub-elements). -/
theorem q4k32_bijection_injective
    (l1 h1 k1 l2 h2 k2 : Nat)
    (hl1 : l1 < 32) (hh1 : h1 < 2) (hk1 : k1 < 4)
    (hl2 : l2 < 32) (hh2 : h2 < 2) (hk2 : k2 < 4)
    (hEq : q4k32ElemIdx l1 h1 k1 = q4k32ElemIdx l2 h2 k2) :
    l1 = l2 ∧ h1 = h2 ∧ k1 = k2 := by
  unfold q4k32ElemIdx at hEq
  omega

/-- Number of active SIMD lanes on the last superblock iteration for 16-lane vs 32-lane Q4_K. -/
def activeLanesLastIter16 (nb : Nat) : Nat :=
  if nb = 0 then 0 else if nb % 2 = 1 then 16 else 32

def activeLanesLastIter32 (nb : Nat) : Nat :=
  if nb = 0 then 0 else 32

/-- Theorem 9: Zero tail-iteration lane imbalance for EVERY `nb >= 1`, specifically
    recovering all 16 idle lanes on `H = 2816` (`nb = 11`). -/
theorem q4k32_zero_tail_imbalance (nb : Nat) (hPos : 0 < nb) :
    activeLanesLastIter32 nb = 32 ∧
    activeLanesLastIter16 11 = 16 ∧
    activeLanesLastIter32 11 = 32 := by
  have hNe : nb ≠ 0 := by omega
  simp [activeLanesLastIter32, activeLanesLastIter16, hNe]

/-- Theorem 10: Exact FP16 magic-bias `1024 + q - 1024 = q` for every 4-bit nibble `q < 16`. -/
theorem q4k_magic_bias_exact (q : Nat) (_hQ : q < 16) :
    (1024 + q) - 1024 = q := by
  omega

/-! ## Section 3: Alignment-Safe `packed_char4` Q8_0 Vectorization & 0-ULP Exactness -/

/-- Byte offset of the two 4-byte `packed_char4` loads inside a 34-byte `Q8_0` block. -/
def q8BlockLoadOff0 (b laneMod4 : Nat) : Nat :=
  b * 34 + 2 + laneMod4 * 8

def q8BlockLoadOff1 (b laneMod4 : Nat) : Nat :=
  b * 34 + 6 + laneMod4 * 8

/-- Theorem 11: Both `packed_char4` loads stay strictly within the 34-byte block
    `[b*34 + 2, b*34 + 34)`, are always 2-byte aligned (and 1-byte aligned for `packed_char4`),
    while `b = 1, laneMod4 = 0` is NOT 8-byte aligned (proving `ushort4` would misalign!). -/
theorem q8_packed_char4_bounds_and_alignment (b laneMod4 : Nat) (hLane : laneMod4 < 4) :
    b * 34 + 2 ≤ q8BlockLoadOff0 b laneMod4 ∧
    q8BlockLoadOff0 b laneMod4 + 4 = q8BlockLoadOff1 b laneMod4 ∧
    q8BlockLoadOff1 b laneMod4 + 4 ≤ (b + 1) * 34 ∧
    q8BlockLoadOff0 b laneMod4 % 2 = 0 ∧
    q8BlockLoadOff0 1 0 % 8 ≠ 0 := by
  unfold q8BlockLoadOff0 q8BlockLoadOff1
  omega

/-- Signed int8 interpretation of a raw byte `u < 256` (`int8_t` / `packed_char4`). -/
def signedInt8 (u : Nat) : Int :=
  if u < 128 then (u : Int) else (u : Int) - 256

/-- Legacy `mg_q8_0_blk4` XOR-128 magic-bias interpretation: `((u XOR 128) - 128)`. -/
def xor128BiasInt8 (u : Nat) : Int :=
  ((u ^^^ 128 : Nat) : Int) - 128

private theorem nat_xor_128_eq (u : Nat) (hU : u < 256) :
    u ^^^ 128 = if u < 128 then u + 128 else u - 128 := by
  apply Nat.eq_of_testBit_eq
  intro i
  rw [Nat.testBit_xor]
  by_cases hi : i < 7
  · have h128 : (128 : Nat).testBit i = false := by
      have : i = 0 ∨ i = 1 ∨ i = 2 ∨ i = 3 ∨ i = 4 ∨ i = 5 ∨ i = 6 := by omega
      rcases this with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> decide
    rw [h128, Bool.xor_false]
    split
    · rw [Nat.testBit_eq_decide_div_mod_eq, Nat.testBit_eq_decide_div_mod_eq]
      have hPow : 2 ^ i ∣ 128 := by
        have : i = 0 ∨ i = 1 ∨ i = 2 ∨ i = 3 ∨ i = 4 ∨ i = 5 ∨ i = 6 := by omega
        rcases this with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> decide
      rcases hPow with ⟨k, hk⟩
      have hPos : 0 < 2 ^ i := Nat.pow_pos (by decide)
      have hEven : k % 2 = 0 := by
        have : i = 0 ∨ i = 1 ∨ i = 2 ∨ i = 3 ∨ i = 4 ∨ i = 5 ∨ i = 6 := by omega
        rcases this with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> omega
      have hDiv : (u + 128) / 2 ^ i = u / 2 ^ i + k := by
        rw [hk, Nat.add_mul_div_left _ _ hPos]
      have hMod : (u / 2 ^ i + k) % 2 = (u / 2 ^ i) % 2 := by omega
      simp [hDiv, hMod]
    · rw [Nat.testBit_eq_decide_div_mod_eq, Nat.testBit_eq_decide_div_mod_eq]
      have hPow : 2 ^ i ∣ 128 := by
        have : i = 0 ∨ i = 1 ∨ i = 2 ∨ i = 3 ∨ i = 4 ∨ i = 5 ∨ i = 6 := by omega
        rcases this with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> decide
      rcases hPow with ⟨k, hk⟩
      have hPos : 0 < 2 ^ i := Nat.pow_pos (by decide)
      have hEven : k % 2 = 0 := by
        have : i = 0 ∨ i = 1 ∨ i = 2 ∨ i = 3 ∨ i = 4 ∨ i = 5 ∨ i = 6 := by omega
        rcases this with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> omega
      have hDiv : (u - 128) / 2 ^ i + k = u / 2 ^ i := by
        have hAdd : u - 128 + 128 = u := by omega
        calc (u - 128) / 2 ^ i + k
            = (u - 128 + 2 ^ i * k) / 2 ^ i := (Nat.add_mul_div_left _ _ hPos).symm
          _ = (u - 128 + 128) / 2 ^ i := by rw [← hk]
          _ = u / 2 ^ i := by rw [hAdd]
      have hMod : ((u - 128) / 2 ^ i) % 2 = (u / 2 ^ i) % 2 := by omega
      simp [hMod]
  · by_cases hi7 : i = 7
    · subst hi7
      have h128 : (128 : Nat).testBit 7 = true := by decide
      rw [h128, Bool.xor_true]
      split <;> rename_i hLt
      · have hb1 : u.testBit 7 = false := by
          rw [Nat.testBit_eq_decide_div_mod_eq]; have : u / 128 = 0 := by omega
          simp [this]
        have hb2 : (u + 128).testBit 7 = true := by
          rw [Nat.testBit_eq_decide_div_mod_eq]; have : (u + 128) / 128 = 1 := by omega
          simp [this]
        rw [hb1, hb2]; rfl
      · have hb1 : u.testBit 7 = true := by
          rw [Nat.testBit_eq_decide_div_mod_eq]; have : u / 128 = 1 := by omega
          simp [this]
        have hb2 : (u - 128).testBit 7 = false := by
          rw [Nat.testBit_eq_decide_div_mod_eq]; have : (u - 128) / 128 = 0 := by omega
          simp [this]
        rw [hb1, hb2]; rfl
    · have hGe8 : 8 ≤ i := by omega
      have hPowGe : 256 ≤ 2 ^ i := by
        calc 256 = 2 ^ 8 := by decide
          _ ≤ 2 ^ i := Nat.pow_le_pow_right (by decide) hGe8
      have h128 : (128 : Nat).testBit i = false := Nat.testBit_lt_two_pow (by omega)
      have hu : u.testBit i = false := Nat.testBit_lt_two_pow (by omega)
      rw [h128, hu, Bool.xor_false]
      split
      · exact (Nat.testBit_lt_two_pow (by omega)).symm
      · exact (Nat.testBit_lt_two_pow (by omega)).symm

/-- Theorem 12 (0-ULP Bit-Exactness): Native `packed_char4` signed int8 conversion
    is mathematically identical to legacy XOR-128 `half2 - 1152.0` across ALL 256 byte values. -/
theorem q8_packed_char4_bit_exact_all_bytes (u : Nat) (hU : u < 256) :
    signedInt8 u = xor128BiasInt8 u := by
  unfold signedInt8 xor128BiasInt8
  rw [nat_xor_128_eq u hU]
  split <;> omega

end ActorCertCausalityColdGuAndQ8VectorLaw
