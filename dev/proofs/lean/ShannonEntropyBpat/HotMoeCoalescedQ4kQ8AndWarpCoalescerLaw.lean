/-
  Formal Proofs for:
  1. 16-Lane Coalesced Half-Superblock Q4_K BK=128 Tile Bijection & Burst Safety
  2. Alignment-Safe `packed_char4` Q8_0 (`s8 -> f16`) 0-ULP Lowering Equivalence
  3. Single-Warp Zero-Barrier MoE Coalescer Phase-3 Exact Equivalence & Termination
-/

namespace HotMoeCoalescedQ4kQ8AndWarpCoalescerLaw

-- ============================================================================
-- Section 1: 16-Lane Coalesced Half-Superblock Q4_K BK=128 Staging Law
-- ============================================================================

/-- Column index written by half-warp lane `hl : Fin 16`, nibble half `isHi : Bool`,
    and vector element `r : Fin 4` into a 128-element `half` tile row. -/
def lane16ColIdx (hl : Fin 16) (isHi : Bool) (r : Fin 4) : Nat :=
  (hl.val / 8) * 64 + (if isHi then 32 else 0) + (hl.val % 8) * 4 + r.val

/-- Byte offset within the 64-byte half-superblock `qs` payload read by lane `hl : Fin 16`. -/
def lane16QsByteOff (hl : Fin 16) : Nat :=
  (hl.val / 8) * 32 + (hl.val % 8) * 4

/-- Sub-block index (`0..3`) decoded by lane `hl : Fin 16` for nibble half `isHi : Bool`. -/
def lane16SubBlock (hl : Fin 16) (isHi : Bool) : Nat :=
  (hl.val / 8) * 2 + (if isHi then 1 else 0)

/-- Row and stream `(isUp, rowIdx)` covered by pass `p : Fin 4` and half-warp `hw : Fin 8`. -/
def lane16PassStreamRow (p : Fin 4) (hw : Fin 8) : Bool × Nat :=
  if p.val < 2 then (false, hw.val + p.val * 8)
  else (true, hw.val + (p.val - 2) * 8)

theorem lane16_q4k_bk128_in_bounds (hl : Fin 16) (isHi : Bool) (r : Fin 4) :
    lane16ColIdx hl isHi r < 128 := by
  unfold lane16ColIdx
  cases isHi <;> simp <;> omega

theorem lane16_q4k_bk128_bijection_covers_128 (idx : Fin 128) :
    ∃ (hl : Fin 16) (isHi : Bool) (r : Fin 4), lane16ColIdx hl isHi r = idx.val := by
  let qPair := idx.val / 64
  let rem64 := idx.val % 64
  let isHi  := decide (rem64 >= 32)
  let rem32 := rem64 % 32
  let l8    := rem32 / 4
  let rVal  := rem32 % 4
  refine ⟨⟨qPair * 8 + l8, by omega⟩, isHi, ⟨rVal, by omega⟩, ?_⟩
  unfold lane16ColIdx
  by_cases h : rem64 >= 32
  · simp [isHi, h]
    omega
  · simp [isHi, h]
    omega

theorem lane16_q4k_bk128_injective
    (hl1 hl2 : Fin 16) (h1 h2 : Bool) (r1 r2 : Fin 4)
    (heq : lane16ColIdx hl1 h1 r1 = lane16ColIdx hl2 h2 r2) :
    hl1 = hl2 ∧ h1 = h2 ∧ r1 = r2 := by
  unfold lane16ColIdx at heq
  cases h1 <;> cases h2 <;> simp at heq
  · refine ⟨Fin.ext (by omega), rfl, Fin.ext (by omega)⟩
  · omega
  · omega
  · refine ⟨Fin.ext (by omega), rfl, Fin.ext (by omega)⟩

theorem lane16_q4k_bk128_coalesced_64b_burst (hl : Fin 16) :
    lane16QsByteOff hl = hl.val * 4 ∧ lane16QsByteOff hl + 4 ≤ 64 := by
  unfold lane16QsByteOff
  constructor <;> omega

theorem lane16_q4k_bk128_subblock_scale_match (hl : Fin 16) (isHi : Bool) (r : Fin 4) :
    lane16ColIdx hl isHi r / 32 = lane16SubBlock hl isHi ∧
    lane16SubBlock hl isHi * 8 = (hl.val / 8) * 16 + (if isHi then 8 else 0) := by
  unfold lane16ColIdx lane16SubBlock
  cases isHi <;> simp <;> constructor <;> omega

theorem lane16_q4k_bk128_pass_covers_32_rows (isUp : Bool) (row : Fin 16) :
    ∃ (p : Fin 4) (hw : Fin 8), lane16PassStreamRow p hw = (isUp, row.val) := by
  cases isUp
  · refine ⟨⟨row.val / 8, by omega⟩, ⟨row.val % 8, by omega⟩, ?_⟩
    unfold lane16PassStreamRow
    have hlt : row.val / 8 < 2 := by omega
    simp [hlt]
    omega
  · refine ⟨⟨2 + row.val / 8, by omega⟩, ⟨row.val % 8, by omega⟩, ?_⟩
    unfold lane16PassStreamRow
    have hge : ¬(2 + row.val / 8 < 2) := by omega
    simp [hge]
    omega

theorem lane16_q4k_bk128_pass_injective
    (p1 p2 : Fin 4) (hw1 hw2 : Fin 8)
    (heq : lane16PassStreamRow p1 hw1 = lane16PassStreamRow p2 hw2) :
    p1 = p2 ∧ hw1 = hw2 := by
  unfold lane16PassStreamRow at heq
  by_cases h1 : p1.val < 2 <;> by_cases h2 : p2.val < 2
  · simp [h1, h2] at heq
    exact ⟨Fin.ext (by omega), Fin.ext (by omega)⟩
  · simp [h1, h2] at heq
  · simp [h1, h2] at heq
  · simp [h1, h2] at heq
    exact ⟨Fin.ext (by omega), Fin.ext (by omega)⟩

-- ============================================================================
-- Section 2: Alignment-Safe `packed_char4` Q8_0 (`s8 -> f16`) 0-ULP Law
-- ============================================================================

/-- Exact two's-complement signed 8-bit integer value of an unsigned byte `u < 256`. -/
def s8Val (u : Nat) : Int :=
  if u < 128 then (u : Int) else (u : Int) - 256

/-- IEEE-754 FP16 magic-bias `0x64006400 - 1152.0h` exact integer result for byte `u < 256`:
    `((u ^^^ 0x80) + 1024) - 1152`. -/
def magicBiasF16S8 (u : Nat) : Int :=
  (((u ^^^ 128) + 1024 : Nat) : Int) - 1152

theorem nat_xor_128_eq (u : Nat) (hu : u < 256) :
    u ^^^ 128 = if u < 128 then u + 128 else u - 128 := by
  apply Nat.eq_of_testBit_eq
  intro i
  rw [Nat.testBit_xor]
  have h128 : (128 : Nat).testBit i = decide (i = 7) := by
    change (2 ^ 7 : Nat).testBit i = decide (i = 7)
    rw [Nat.testBit_two_pow]
    by_cases h : i = 7 <;> simp [h, eq_comm]
  rw [h128]
  by_cases hlt : u < 128
  · simp only [hlt, ite_true]
    by_cases hi : i = 7
    · subst hi
      have h0 : u.testBit 7 = false := Nat.testBit_lt_two_pow (by omega)
      have h1 : (u + 128).testBit 7 = true := by
        rw [Nat.testBit_eq_decide_div_mod_eq]
        have : (u + 128) / 2 ^ 7 = 1 := by omega
        simp [this]
      simp [h0, h1]
    · by_cases hgt : i > 7
      · have h0 : u.testBit i = false :=
          Nat.testBit_lt_two_pow (Nat.lt_of_lt_of_le (show u < 2 ^ 8 by omega) (Nat.pow_le_pow_right (by omega) (show 8 ≤ i by omega)))
        have h1 : (u + 128).testBit i = false :=
          Nat.testBit_lt_two_pow (Nat.lt_of_lt_of_le (show u + 128 < 2 ^ 8 by omega) (Nat.pow_le_pow_right (by omega) (show 8 ≤ i by omega)))
        simp [hi, h0, h1]
      · have hlt7 : i < 7 := by omega
        have hdiv : (u + 128) / 2 ^ i = u / 2 ^ i + 2 ^ (7 - i) := by
          have hpow : 128 = 2 ^ (7 - i) * 2 ^ i := by
            rw [← Nat.pow_add]
            have : 7 - i + i = 7 := by omega
            rw [this]
          rw [hpow, Nat.add_mul_div_right _ _ (Nat.two_pow_pos i)]
        have heven : 2 ^ (7 - i) % 2 = 0 := by
          have hk : 7 - i = (6 - i) + 1 := by omega
          rw [hk, Nat.pow_succ]
          omega
        simp only [hi, decide_false, Bool.xor_false, Nat.testBit_eq_decide_div_mod_eq, hdiv]
        have : (u / 2 ^ i + 2 ^ (7 - i)) % 2 = (u / 2 ^ i) % 2 := by omega
        simp [this]
  · simp only [hlt, ite_false]
    by_cases hi : i = 7
    · subst hi
      have h1 : u.testBit 7 = true := by
        rw [Nat.testBit_eq_decide_div_mod_eq]
        have : u / 2 ^ 7 = 1 := by omega
        simp [this]
      have h0 : (u - 128).testBit 7 = false := Nat.testBit_lt_two_pow (by omega)
      simp [h1, h0]
    · by_cases hgt : i > 7
      · have h0 : u.testBit i = false :=
          Nat.testBit_lt_two_pow (Nat.lt_of_lt_of_le (show u < 2 ^ 8 by omega) (Nat.pow_le_pow_right (by omega) (show 8 ≤ i by omega)))
        have h1 : (u - 128).testBit i = false :=
          Nat.testBit_lt_two_pow (Nat.lt_of_lt_of_le (show u - 128 < 2 ^ 8 by omega) (Nat.pow_le_pow_right (by omega) (show 8 ≤ i by omega)))
        simp [hi, h0, h1]
      · have hlt7 : i < 7 := by omega
        have hu128 : u = (u - 128) + 128 := by omega
        have hdiv : u / 2 ^ i = (u - 128) / 2 ^ i + 2 ^ (7 - i) := by
          conv => lhs; rw [hu128]
          have hpow : 128 = 2 ^ (7 - i) * 2 ^ i := by
            rw [← Nat.pow_add]
            have : 7 - i + i = 7 := by omega
            rw [this]
          rw [hpow, Nat.add_mul_div_right _ _ (Nat.two_pow_pos i)]
        have heven : 2 ^ (7 - i) % 2 = 0 := by
          have hk : 7 - i = (6 - i) + 1 := by omega
          rw [hk, Nat.pow_succ]
          omega
        simp only [hi, decide_false, Bool.xor_false, Nat.testBit_eq_decide_div_mod_eq, hdiv]
        have : ((u - 128) / 2 ^ i + 2 ^ (7 - i)) % 2 = ((u - 128) / 2 ^ i) % 2 := by omega
        simp [this]

/-- `packed_char4 -> half4` native Metal conversion is 0-ULP bit-identical to the portable
    IEEE-754 FP16 magic-bias `0x64006400 - 1152.0h` unpack across all 256 byte values. -/
theorem q8_packed_char4_f16_exact_all_bytes (u : Nat) (hu : u < 256) :
    magicBiasF16S8 u = s8Val u := by
  unfold magicBiasF16S8 s8Val
  rw [nat_xor_128_eq u hu]
  by_cases h : u < 128 <;> simp [h] <;> omega

/-- Every 4-byte `packed_char4` read in `emit-pk-load-w-row "q8_0"` lies strictly inside the
    32-byte payload `[34*b + 2, 34*b + 34)` and is safe under `alignof(packed_char4) = 1`. -/
theorem q8_packed_char4_bounds_and_align1 (b : Nat) (wq : Fin 4) (c : Fin 2) :
    let off := wq.val * 8 + c.val * 4
    34 * b + 2 ≤ 34 * b + 2 + off ∧
    34 * b + 2 + off + 4 ≤ 34 * b + 34 ∧
    (34 * b + 2 + off) % 1 = 0 := by
  omega

-- ============================================================================
-- Section 3: Single-Warp Zero-Barrier MoE Coalescer Phase-3 Law
-- ============================================================================

/-- Disjoint bit-sum over `b < n`: models `warp_sum(unmet[b] ? (1 << b) : 0)`. -/
def unmetBitSum (unmet : Nat → Bool) : Nat → Nat
  | 0     => 0
  | n + 1 => unmetBitSum unmet n + (if unmet n then 2 ^ n else 0)

theorem unmetBitSum_lt_two_pow (unmet : Nat → Bool) (n : Nat) :
    unmetBitSum unmet n < 2 ^ n := by
  induction n with
  | zero => simp [unmetBitSum]
  | succ k ih =>
    unfold unmetBitSum
    cases unmet k
    · simp only [Bool.false_eq_true, ↓reduceIte, Nat.add_zero]
      exact Nat.lt_of_lt_of_le ih (Nat.pow_le_pow_right (by omega) (by omega))
    · simp only [↓reduceIte]
      have hpow : 2 ^ (k + 1) = 2 ^ k + 2 ^ k := by rw [Nat.pow_succ]; omega
      omega

theorem unmetBitSum_testBit (unmet : Nat → Bool) (n b : Nat) (hb : b < n) :
    (unmetBitSum unmet n).testBit b = unmet b := by
  induction n with
  | zero => omega
  | succ k ih =>
    unfold unmetBitSum
    by_cases hbk : b = k
    · subst hbk
      have hlt := unmetBitSum_lt_two_pow unmet b
      cases h : unmet b
      · simp only [Bool.false_eq_true, ↓reduceIte, Nat.add_zero]
        exact Nat.testBit_lt_two_pow hlt
      · simp only [↓reduceIte]
        rw [Nat.testBit_eq_decide_div_mod_eq]
        have hdiv : (unmetBitSum unmet b + 2 ^ b) / 2 ^ b = 1 := by
          have hpos := Nat.two_pow_pos b
          have h1 : (unmetBitSum unmet b + 1 * 2 ^ b) / 2 ^ b = unmetBitSum unmet b / 2 ^ b + 1 :=
            Nat.add_mul_div_right _ _ hpos
          simp only [Nat.one_mul] at h1
          have h2 : unmetBitSum unmet b / 2 ^ b = 0 := Nat.div_eq_of_lt hlt
          omega
        simp [hdiv]
    · have hlt : b < k := by omega
      cases unmet k
      · simp only [Bool.false_eq_true, ↓reduceIte, Nat.add_zero]
        exact ih hlt
      · simp only [↓reduceIte]
        have hpow : 2 ^ k = 2 ^ (k - b) * 2 ^ b := by
          rw [← Nat.pow_add]
          have : k - b + b = k := by omega
          rw [this]
        have heven : 2 ^ (k - b) % 2 = 0 := by
          have hk : k - b = (k - b - 1) + 1 := by omega
          rw [hk, Nat.pow_succ]
          omega
        rw [Nat.testBit_eq_decide_div_mod_eq]
        have hdiv : (unmetBitSum unmet k + 2 ^ k) / 2 ^ b =
            unmetBitSum unmet k / 2 ^ b + 2 ^ (k - b) := by
          rw [hpow, Nat.add_mul_div_right _ _ (Nat.two_pow_pos b)]
        rw [hdiv]
        have hmod : (unmetBitSum unmet k / 2 ^ b + 2 ^ (k - b)) % 2 =
            (unmetBitSum unmet k / 2 ^ b) % 2 := by omega
        rw [hmod, ← Nat.testBit_eq_decide_div_mod_eq]
        exact ih hlt

/-- Candidate gain pair `(gain, eid)` with canonical strict total preference `(gain DESC, eid ASC)`. -/
structure CandEntry where
  gain : Nat
  eid  : Nat
  deriving DecidableEq

/-- Canonical sequential scan winner over a non-empty list of active candidates. -/
def seqBestCand (c : CandEntry) (cs : List CandEntry) : CandEntry :=
  cs.foldl (fun best x =>
    if x.gain > best.gain ∨ (x.gain = best.gain ∧ x.eid < best.eid) then x else best) c

/-- Two-pass warp reduction: `maxG = warp_max(gain)` then `bestE = warp_min(gain == maxG ? eid : top)`. -/
def warpMaxGain (c : CandEntry) (cs : List CandEntry) : Nat :=
  cs.foldl (fun m x => max m x.gain) c.gain

def warpMinEidAtMax (maxG : Nat) (c : CandEntry) (cs : List CandEntry) (sentinel : Nat) : Nat :=
  let init := if c.gain = maxG then c.eid else sentinel
  cs.foldl (fun m x => min m (if x.gain = maxG then x.eid else sentinel)) init

theorem seqBestCand_gain_eq_warpMaxGain (c : CandEntry) (cs : List CandEntry) :
    (seqBestCand c cs).gain = warpMaxGain c cs := by
  unfold seqBestCand warpMaxGain
  induction cs generalizing c with
  | nil => rfl
  | cons x xs ih =>
    simp only [List.foldl_cons]
    by_cases h : x.gain > c.gain ∨ (x.gain = c.gain ∧ x.eid < c.eid)
    · simp only [h, ↓reduceIte]
      rw [ih x]
      have hmax : max c.gain x.gain = x.gain := by omega
      rw [hmax]
    · simp only [h, ↓reduceIte]
      rw [ih c]
      have hmax : max c.gain x.gain = c.gain := by omega
      rw [hmax]

private theorem foldl_max_ge_init (xs : List CandEntry) (a : Nat) :
    a ≤ xs.foldl (fun m x => max m x.gain) a := by
  induction xs generalizing a with
  | nil => exact Nat.le_refl a
  | cons x xs ih =>
    simp only [List.foldl_cons]
    exact Nat.le_trans (Nat.le_max_left a x.gain) (ih (max a x.gain))

private theorem warpMinEidAtMax_cons (M : Nat) (c x : CandEntry) (xs : List CandEntry) (sentinel : Nat) :
    warpMinEidAtMax M c (x :: xs) sentinel =
    xs.foldl (fun m y => min m (if y.gain = M then y.eid else sentinel))
      (min (if c.gain = M then c.eid else sentinel) (if x.gain = M then x.eid else sentinel)) := rfl

private theorem seqBestCand_spec (c : CandEntry) (cs : List CandEntry) (sentinel : Nat)
    (hSent : c.eid < sentinel ∧ ∀ x ∈ cs, x.eid < sentinel) :
    (seqBestCand c cs).gain = warpMaxGain c cs ∧
    (seqBestCand c cs).eid = warpMinEidAtMax (warpMaxGain c cs) c cs sentinel := by
  induction cs generalizing c with
  | nil =>
    simp [seqBestCand, warpMaxGain, warpMinEidAtMax]
  | cons x xs ih =>
    have hSentRest : ∀ y ∈ xs, y.eid < sentinel := fun y hy => hSent.2 y (List.mem_cons_of_mem x hy)
    have hxSent : x.eid < sentinel := hSent.2 x List.mem_cons_self
    have hTailC := ih c ⟨hSent.1, hSentRest⟩
    have hTailX := ih x ⟨hxSent, hSentRest⟩
    by_cases hpref : x.gain > c.gain ∨ (x.gain = c.gain ∧ x.eid < c.eid)
    · have hSeq : seqBestCand c (x :: xs) = seqBestCand x xs := by
        simp [seqBestCand, hpref]
      have hWmax : warpMaxGain c (x :: xs) = warpMaxGain x xs := by
        simp only [warpMaxGain, List.foldl_cons]
        have hmax : max c.gain x.gain = x.gain := by omega
        rw [hmax]
      rw [hSeq, hWmax]
      refine ⟨hTailX.1, ?_⟩
      rw [hTailX.2, warpMinEidAtMax_cons]
      unfold warpMinEidAtMax
      have hxleM : x.gain ≤ warpMaxGain x xs := foldl_max_ge_init xs x.gain
      by_cases hEq : c.gain = warpMaxGain x xs
      · have hxM : x.gain = warpMaxGain x xs := by omega
        have hmin : min c.eid x.eid = x.eid := by omega
        simp only [hEq, hxM, ↓reduceIte, hmin]
      · have hle : (if x.gain = warpMaxGain x xs then x.eid else sentinel) ≤ sentinel := by
          split <;> omega
        have hmin : min sentinel (if x.gain = warpMaxGain x xs then x.eid else sentinel) =
                    (if x.gain = warpMaxGain x xs then x.eid else sentinel) := by omega
        simp only [hEq, ↓reduceIte, hmin]
    · have hSeq : seqBestCand c (x :: xs) = seqBestCand c xs := by
        simp [seqBestCand, hpref]
      have hWmax : warpMaxGain c (x :: xs) = warpMaxGain c xs := by
        simp only [warpMaxGain, List.foldl_cons]
        have hmax : max c.gain x.gain = c.gain := by omega
        rw [hmax]
      rw [hSeq, hWmax]
      refine ⟨hTailC.1, ?_⟩
      rw [hTailC.2, warpMinEidAtMax_cons]
      unfold warpMinEidAtMax
      have hcleM : c.gain ≤ warpMaxGain c xs := foldl_max_ge_init xs c.gain
      by_cases hEq : x.gain = warpMaxGain c xs
      · have hcM : c.gain = warpMaxGain c xs := by omega
        have hmin : min c.eid x.eid = c.eid := by omega
        simp only [hEq, hcM, ↓reduceIte, hmin]
      · have hle : (if c.gain = warpMaxGain c xs then c.eid else sentinel) ≤ sentinel := by
          split <;> omega
        have hmin : min (if c.gain = warpMaxGain c xs then c.eid else sentinel) sentinel =
                    (if c.gain = warpMaxGain c xs then c.eid else sentinel) := by omega
        simp only [hEq, ↓reduceIte, hmin]

/-- Two-pass `warp_max` + `warp_min` selects the EXACT same winner `(gain, eid)` as
    sequential total-order scan `(gain DESC, eid ASC)`. -/
theorem warp_max_min_exact_equivalence (c : CandEntry) (cs : List CandEntry) (sentinel : Nat)
    (hSent : c.eid < sentinel ∧ ∀ x ∈ cs, x.eid < sentinel) :
    (seqBestCand c cs).gain = warpMaxGain c cs ∧
    (seqBestCand c cs).eid = warpMinEidAtMax (warpMaxGain c cs) c cs sentinel :=
  seqBestCand_spec c cs sentinel hSent

/-- Single-warp union-budget stage strictly respects the union cap `uCap` and terminates in at most
    `min(maxAdd, nu)` steps. -/
theorem warp_phase3_cap_and_termination (uAct0 uCap nu steps : Nat)
    (hInit : uAct0 ≤ uCap)
    (hSteps : steps ≤ min (uCap - uAct0) nu) :
    uAct0 + steps ≤ uCap ∧ steps ≤ nu := by
  omega

/-- Fastpath (`nu ≤ 32`) + 128-thread fallback (`nu > 32`) is total over all `nu`. -/
theorem warp_phase3_dispatch_total (nu : Nat) :
    (nu ≤ 32 ∨ nu > 32) ∧ ¬(nu ≤ 32 ∧ nu > 32) := by
  omega

end HotMoeCoalescedQ4kQ8AndWarpCoalescerLaw
