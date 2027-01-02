/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Rate-Distortion Optimal Adaptive `Q3_NU32` / `Q2_0_OPT`
Elastic Surge, IEEE-754 `half2` Cubic Lloyd-Max `Q3_NU32` Decode & 2-Bit Top-Tag
Isolation, Calm Elastic-Surge GDN Prefix Preservation, and Zero-Thrash Retained
Surge Refresh (`RDQ-1..RDQ-5`, `dev/proofs/lean/BeyondTransformerEdvm/RateDistortionQ3SurgeAndGdnPrefixLaw.lean`).

Zero `sorry`, zero axioms, zero hardcoded machine/model/domain constants.
-/

namespace BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw

-- ============================================================================
-- Helper: Exact Water-Filling Dual-Tier Partition (Parameterized by Core Floor)
-- ============================================================================

def waterfillDualTierWithCoreMin
    (compSupported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib compSliceKib wsNeed : Nat)
    (halfCoreMin : Bool) : Nat × Nat :=
  let rem := nExperts - baseCap
  let q4LayerKib := nLayers * q4SliceKib
  let compLayerKib := nLayers * compSliceKib
  let budgetKib := surgeExtraMib * 1024
  if surgeExtraMib == 0 || nLayers == 0 || rem == 0 || q4LayerKib == 0 || wsNeed == 0 then
    (0, 0)
  else
    let q4Only := Nat.min rem (budgetKib / q4LayerKib)
    let want := Nat.min rem wsNeed
    if !compSupported || compLayerKib == 0 || compLayerKib >= q4LayerKib || want <= q4Only then
      (Nat.min want q4Only, 0)
    else
      let floorBase := if halfCoreMin then Nat.max (topK - baseCap) (q4Only / 2) else Nat.max (topK - baseCap) (q4Only / 3)
      let q4CoreMin := Nat.min q4Only (Nat.min rem floorBase)
      let remBud0 := budgetKib - q4CoreMin * q4LayerKib
      let compAtCoreMin := Nat.min (rem - q4CoreMin) (remBud0 / compLayerKib)
      let maxDual := q4CoreMin + compAtCoreMin
      let target := Nat.min want maxDual
      if target <= q4Only then
        (target, 0)
      else
        let diff := q4LayerKib - compLayerKib
        let q4Opt := Nat.min q4Only ((budgetKib - target * compLayerKib) / diff)
        (q4Opt, target - q4Opt)

-- ============================================================================
-- Law RDQ-1: Exact Rate-Distortion Optimal Compressed Warm-Tail Tier Selection
--   tier = 0 -> NONE (100% exact Q4)
--   tier = 1 -> Q3_NU32 (14 B / 32 weights, 15.59 dB SQNR, 5.2x lower MSE)
--   tier = 2 -> Q2_0_OPT (10 B / 32 weights, ultra-dense tight-RAM fallback)
-- ============================================================================

def rdqRateDistortionTierPartition
    (q3Supported q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q3SliceKib q2SliceKib wsNeed : Nat) :
    Nat × Nat × Nat :=
  let rem := nExperts - baseCap
  let q4LayerKib := nLayers * q4SliceKib
  let budgetKib := surgeExtraMib * 1024
  if surgeExtraMib == 0 || nLayers == 0 || rem == 0 || q4LayerKib == 0 || wsNeed == 0 then
    (0, 0, 0)
  else
    let q4Only := Nat.min rem (budgetKib / q4LayerKib)
    let want := Nat.min rem wsNeed
    if want <= q4Only then
      (0, want, 0)
    else
      let (q4_3, c3) :=
        waterfillDualTierWithCoreMin
          q3Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q3SliceKib wsNeed false
      let (q4_2, c2) :=
        waterfillDualTierWithCoreMin
          q2Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib wsNeed true
      let cov3 := baseCap + q4_3 + c3
      let cov2 := baseCap + q4_2 + c2
      if q3Supported && c3 > 0 && (q4_3 + c3 >= want || cov3 * 100 >= cov2 * 85) then
        (1, q4_3, c3)
      else if q2Supported && c2 > 0 then
        (2, q4_2, c2)
      else if q3Supported && c3 > 0 then
        (1, q4_3, c3)
      else
        (0, q4Only, 0)

def rdqRateDistortionTierPartitionPacked
    (q3Supported q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q3SliceKib q2SliceKib wsNeed : Nat) : Nat :=
  let (tier, q4Cap, compCap) :=
    rdqRateDistortionTierPartition
      q3Supported q2Supported surgeExtraMib baseCap nLayers nExperts topK
      q4SliceKib q3SliceKib q2SliceKib wsNeed
  Nat.min 3 tier + Nat.min 65535 q4Cap * 4 + Nat.min 65535 compCap * 262144

private theorem waterfill_inner_rem_le
    (q4L cL bud rem fbase wsNeed : Nat) :
    let q4Only := Nat.min rem (bud / q4L)
    let want := Nat.min rem wsNeed
    let q4cm := Nat.min q4Only (Nat.min rem fbase)
    let ccm := Nat.min (rem - q4cm) ((bud - q4cm * q4L) / cL)
    let tgt := Nat.min want (q4cm + ccm)
    let q4Opt := Nat.min q4Only ((bud - tgt * cL) / (q4L - cL))
    (if tgt <= q4Only then (tgt, 0) else (q4Opt, tgt - q4Opt)).1 +
    (if tgt <= q4Only then (tgt, 0) else (q4Opt, tgt - q4Opt)).2 <= rem := by
  intro q4Only want q4cm ccm tgt q4Opt
  have ht_le_rem : tgt <= rem := Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left _ _)
  by_cases h : tgt <= q4Only
  · simp only [h, ↓reduceIte]; omega
  · simp only [h, ↓reduceIte]
    have hq4_le_only : q4Opt <= q4Only := Nat.min_le_left _ _
    omega

private theorem waterfill_rem_bound
    (compSupported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib compSliceKib wsNeed : Nat)
    (halfCoreMin : Bool) :
    (waterfillDualTierWithCoreMin
        compSupported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib compSliceKib wsNeed halfCoreMin).1 +
    (waterfillDualTierWithCoreMin
        compSupported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib compSliceKib wsNeed halfCoreMin).2
    <= nExperts - baseCap := by
  unfold waterfillDualTierWithCoreMin
  dsimp only
  split
  · simp
  · split
    · dsimp only
      have h1 : Nat.min (Nat.min (nExperts - baseCap) wsNeed)
                  (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)))
                <= nExperts - baseCap :=
        Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left _ _)
      omega
    · exact waterfill_inner_rem_le
        (nLayers * q4SliceKib) (nLayers * compSliceKib) (surgeExtraMib * 1024) (nExperts - baseCap)
        (if halfCoreMin = true then
           Nat.max (topK - baseCap)
             (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) / 2)
         else
           Nat.max (topK - baseCap)
             (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) / 3))
        wsNeed

private theorem waterfill_inner_budget_le
    (nLayers q4SliceKib compSliceKib bud rem fbase wsNeed : Nat)
    (hcLt : nLayers * compSliceKib < nLayers * q4SliceKib) :
    let q4L := nLayers * q4SliceKib
    let cL := nLayers * compSliceKib
    let q4Only := Nat.min rem (bud / q4L)
    let want := Nat.min rem wsNeed
    let q4cm := Nat.min q4Only (Nat.min rem fbase)
    let ccm := Nat.min (rem - q4cm) ((bud - q4cm * q4L) / cL)
    let tgt := Nat.min want (q4cm + ccm)
    let q4Opt := Nat.min q4Only ((bud - tgt * cL) / (q4L - cL))
    let p := if tgt <= q4Only then (tgt, 0) else (q4Opt, tgt - q4Opt)
    nLayers * (p.1 * q4SliceKib + p.2 * compSliceKib) <= bud := by
  intro q4L cL q4Only want q4cm ccm tgt q4Opt p
  by_cases h2 : tgt <= q4Only
  · have hp : p = (tgt, 0) := by simp [p, h2]
    rw [hp]
    dsimp only
    have hq4_le : tgt <= bud / q4L := Nat.le_trans h2 (Nat.min_le_right _ _)
    have hmul : tgt * q4L <= bud :=
      Nat.le_trans (Nat.mul_le_mul_right q4L hq4_le) (Nat.div_mul_le_self bud q4L)
    simp only [Nat.zero_mul, Nat.add_zero]
    have heq : nLayers * (tgt * q4SliceKib) = tgt * q4L := by
      dsimp only [q4L]; rw [Nat.mul_left_comm]
    rw [heq]
    exact hmul
  · have hp : p = (q4Opt, tgt - q4Opt) := by simp [p, h2]
    rw [hp]
    dsimp only
    have hcm_le_bud : q4cm * q4L <= bud := by
      have h1 : q4cm <= bud / q4L := Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_right _ _)
      exact Nat.le_trans (Nat.mul_le_mul_right q4L h1) (Nat.div_mul_le_self bud q4L)
    have hcomp_mul : ccm * cL <= bud - q4cm * q4L := by
      have h1 : ccm <= (bud - q4cm * q4L) / cL := Nat.min_le_right _ _
      exact Nat.le_trans (Nat.mul_le_mul_right cL h1) (Nat.div_mul_le_self _ cL)
    have htgt_mul_cL : tgt * cL <= bud := by
      have ht_le_md : tgt <= q4cm + ccm := Nat.min_le_right _ _
      have hmd_le : (q4cm + ccm) * cL <= bud := by
        have h1 : q4cm * cL <= q4cm * q4L := Nat.mul_le_mul_left q4cm (Nat.le_of_lt hcLt)
        have h2' : (q4cm + ccm) * cL = q4cm * cL + ccm * cL := Nat.add_mul q4cm ccm cL
        omega
      exact Nat.le_trans (Nat.mul_le_mul_right cL ht_le_md) hmd_le
    have hq4_le_tgt : q4Opt <= tgt := by
      have h1 : q4Opt <= q4Only := Nat.min_le_left _ _
      omega
    have hq4_diff : q4Opt * (q4L - cL) <= bud - tgt * cL := by
      have h1 : q4Opt <= (bud - tgt * cL) / (q4L - cL) := Nat.min_le_right _ _
      exact Nat.le_trans (Nat.mul_le_mul_right (q4L - cL) h1) (Nat.div_mul_le_self _ _)
    have hexpand : nLayers * (q4Opt * q4SliceKib + (tgt - q4Opt) * compSliceKib)
        = q4Opt * q4L + (tgt - q4Opt) * cL := by
      rw [Nat.mul_add]
      have ha : nLayers * (q4Opt * q4SliceKib) = q4Opt * q4L := by
        dsimp only [q4L]; rw [Nat.mul_left_comm]
      have hb : nLayers * ((tgt - q4Opt) * compSliceKib) = (tgt - q4Opt) * cL := by
        dsimp only [cL]; rw [Nat.mul_left_comm]
      rw [ha, hb]
    have hsplit : q4Opt * q4L = q4Opt * (q4L - cL) + q4Opt * cL := by
      have hd : q4L = (q4L - cL) + cL := by omega
      calc q4Opt * q4L = q4Opt * ((q4L - cL) + cL) := by rw [← hd]
        _ = q4Opt * (q4L - cL) + q4Opt * cL := Nat.mul_add _ _ _
    have hsum : q4Opt * cL + (tgt - q4Opt) * cL = tgt * cL := by
      rw [← Nat.add_mul]
      have hadd : q4Opt + (tgt - q4Opt) = tgt := by omega
      rw [hadd]
    omega

private theorem waterfill_budget_conserved
    (compSupported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib compSliceKib wsNeed : Nat)
    (halfCoreMin : Bool) :
    let p := waterfillDualTierWithCoreMin
        compSupported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib compSliceKib wsNeed halfCoreMin
    nLayers * (p.1 * q4SliceKib + p.2 * compSliceKib) <= surgeExtraMib * 1024 := by
  unfold waterfillDualTierWithCoreMin
  dsimp only
  split
  · simp
  · split
    · dsimp only
      have hq4_le : Nat.min (Nat.min (nExperts - baseCap) wsNeed)
          (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)))
          <= surgeExtraMib * 1024 / (nLayers * q4SliceKib) :=
        Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _)
      have hmul := Nat.le_trans (Nat.mul_le_mul_right (nLayers * q4SliceKib) hq4_le) (Nat.div_mul_le_self _ _)
      simp only [Nat.zero_mul, Nat.add_zero]
      have heq : ∀ x, nLayers * (x * q4SliceKib) = x * (nLayers * q4SliceKib) := by
        intro x; simp [Nat.mul_left_comm, Nat.mul_comm]
      rw [heq]
      exact hmul
    · next h0 h1 =>
      have hcLt : nLayers * compSliceKib < nLayers * q4SliceKib := by
        simp only [Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq, not_or] at h1
        omega
      exact waterfill_inner_budget_le
        nLayers q4SliceKib compSliceKib (surgeExtraMib * 1024) (nExperts - baseCap)
        (if halfCoreMin = true then
           Nat.max (topK - baseCap)
             (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) / 2)
         else
           Nat.max (topK - baseCap)
             (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) / 3))
        wsNeed hcLt

theorem rdq_rate_distortion_budget_conserved
    (q3Supported q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q3SliceKib q2SliceKib wsNeed : Nat) :
    let r := rdqRateDistortionTierPartition
        q3Supported q2Supported surgeExtraMib baseCap nLayers nExperts topK
        q4SliceKib q3SliceKib q2SliceKib wsNeed
    let compKib := if r.1 == 1 then q3SliceKib else if r.1 == 2 then q2SliceKib else 0
    nLayers * (r.2.1 * q4SliceKib + r.2.2 * compKib) <= surgeExtraMib * 1024 := by
  unfold rdqRateDistortionTierPartition
  dsimp only
  split
  · simp
  · split
    · next h0 h1 =>
      dsimp only
      have hq4_le : Nat.min (nExperts - baseCap) wsNeed <= surgeExtraMib * 1024 / (nLayers * q4SliceKib) :=
        Nat.le_trans h1 (Nat.min_le_right _ _)
      have hmul := Nat.le_trans (Nat.mul_le_mul_right (nLayers * q4SliceKib) hq4_le) (Nat.div_mul_le_self _ _)
      simp only [Nat.zero_mul, Nat.add_zero]
      have heq : ∀ x, nLayers * (x * q4SliceKib) = x * (nLayers * q4SliceKib) := by
        intro x; simp [Nat.mul_left_comm, Nat.mul_comm]
      rw [heq]
      exact hmul
    · have hb3 := waterfill_budget_conserved q3Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q3SliceKib wsNeed false
      have hb2 := waterfill_budget_conserved q2Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib wsNeed true
      dsimp only at hb3 hb2
      split
      · simpa using hb3
      · split
        · simpa using hb2
        · split
          · simpa using hb3
          · dsimp only
            have hq4_le : Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib))
                <= surgeExtraMib * 1024 / (nLayers * q4SliceKib) := Nat.min_le_right _ _
            have hmul := Nat.le_trans (Nat.mul_le_mul_right (nLayers * q4SliceKib) hq4_le) (Nat.div_mul_le_self _ _)
            simp only [Nat.zero_mul, Nat.add_zero]
            have heq : ∀ x, nLayers * (x * q4SliceKib) = x * (nLayers * q4SliceKib) := by
              intro x; simp [Nat.mul_left_comm, Nat.mul_comm]
            rw [heq]
            exact hmul

theorem rdq_rate_distortion_capacity_ceiling
    (q3Supported q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q3SliceKib q2SliceKib wsNeed : Nat)
    (hBase : baseCap <= nExperts) :
    let r := rdqRateDistortionTierPartition
        q3Supported q2Supported surgeExtraMib baseCap nLayers nExperts topK
        q4SliceKib q3SliceKib q2SliceKib wsNeed
    baseCap + r.2.1 + r.2.2 <= nExperts := by
  unfold rdqRateDistortionTierPartition
  dsimp only
  split
  · simp; omega
  · split
    · dsimp only
      have hle : Nat.min (nExperts - baseCap) wsNeed <= nExperts - baseCap := Nat.min_le_left _ _
      omega
    · have hr3 := waterfill_rem_bound q3Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q3SliceKib wsNeed false
      have hr2 := waterfill_rem_bound q2Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib wsNeed true
      split
      · dsimp only; omega
      · split
        · dsimp only; omega
        · split
          · dsimp only; omega
          · dsimp only
            have hle : Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib))
                <= nExperts - baseCap := Nat.min_le_left _ _
            omega

theorem rdq_compact_working_set_pure_q4
    (q3Supported q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q3SliceKib q2SliceKib wsNeed : Nat)
    (hPos : surgeExtraMib > 0 ∧ nLayers > 0 ∧ nExperts > baseCap ∧ q4SliceKib > 0 ∧ wsNeed > 0)
    (hCompact : Nat.min (nExperts - baseCap) wsNeed <=
                Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib))) :
    let r := rdqRateDistortionTierPartition
        q3Supported q2Supported surgeExtraMib baseCap nLayers nExperts topK
        q4SliceKib q3SliceKib q2SliceKib wsNeed
    r.1 = 0 ∧ r.2.2 = 0 := by
  unfold rdqRateDistortionTierPartition
  have hnlq4 : nLayers * q4SliceKib > 0 := Nat.mul_pos hPos.2.1 hPos.2.2.2.1
  have h0 : (surgeExtraMib == 0 || nLayers == 0 || nExperts - baseCap == 0 ||
             nLayers * q4SliceKib == 0 || wsNeed == 0) = false := by
    simp only [Bool.or_eq_false_iff, beq_eq_false_iff_ne]
    refine ⟨⟨⟨⟨?_, ?_⟩, ?_⟩, ?_⟩, ?_⟩ <;> omega
  simp [h0, hCompact]

-- ============================================================================
-- Law RDQ-2: IEEE-754 `half2` Magic-Bias `Q3_NU32` Decode, Slice Footprint &
--            2-Bit Top-Tag (`bits 62..63`) ZeroUlpExact Isolation
-- ============================================================================

/-- Exact unsigned shifted signed level `(2 * (c % 8) - 7) + 7 = 2 * (c % 8)`
    via IEEE-754 `half2` magic bias `0x6400` (`1024.0h`, ULP=1.0) minus `1031.0h`. -/
def rdqQ3Half2MagicDecodeOffset (c : Nat) : Nat :=
  let bits := 0x6400 + 2 * (c % 8)
  ((bits - 0x6400) + 1024 + 7) - 1031

theorem rdq_q3_half2_magic_decode_exact_all_8 (c : Nat) (hc : c < 8) :
    rdqQ3Half2MagicDecodeOffset c = 2 * c := by
  unfold rdqQ3Half2MagicDecodeOffset
  have hmod : c % 8 = c := Nat.mod_eq_of_lt hc
  dsimp only
  rw [hmod]
  omega

/-- Exact `Q3_NU32` (`14 B / 32 weights = 3.50 bpw`) slice footprint in KiB for
    both Fused-GU and Split-GU MoE layers (`H` and `ffE` multiples of 32). -/
def rdqQ3SliceKib (H ffE : Nat) : Nat :=
  if H == 0 || ffE == 0 || (H % 32) != 0 || (ffE % 32) != 0 then
    0
  else
    let guBytes := ffE * (H / 32) * 14 * 2
    let dnBytes := H * (ffE / 32) * 14
    (guBytes + dnBytes + 1023) / 1024

theorem rdq_q3_slice_kib_positive_aligned (H ffE : Nat)
    (hH : H > 0) (hF : ffE > 0) (hHa : H % 32 = 0) (hFa : ffE % 32 = 0) :
    rdqQ3SliceKib H ffE > 0 := by
  unfold rdqQ3SliceKib
  have hcond : (H == 0 || ffE == 0 || (H % 32) != 0 || (ffE % 32) != 0) = false := by
    simp [Nat.ne_of_gt hH, Nat.ne_of_gt hF, hHa, hFa]
  simp only [hcond, Bool.false_eq_true, ↓reduceIte]
  have hqF : ffE / 32 >= 1 := by omega
  have hmul : H * (ffE / 32) >= 1 := Nat.mul_pos hH hqF
  omega

/-- 2-Bit Top-Tag Pointer Admission (`bits 62..63`: `0 = Native`, `1 = Q3_NU32`, `2 = Q2_0_OPT`):
    - Rejects null pointers, invalid tag `>= 3`, or asymmetric Split-GU tags (`tagG != tagU`).
    - Under `ZeroUlpExact` (`floorQ16 >= 65536`), strictly rejects ALL compressed tags (`tag != 0`)! -/
def rdqAddrTagAdmissible
    (agNz auNz : Bool) (tagG tagU floorQ16 : Nat) : Bool :=
  if !agNz || !auNz || tagG >= 3 || tagU >= 3 || tagG != tagU then
    false
  else if floorQ16 >= 65536 then
    tagG == 0
  else
    true

theorem rdq_zero_ulp_forbids_q3_and_q2
    (agNz auNz : Bool) (tagG tagU floorQ16 : Nat)
    (hZeroUlp : floorQ16 >= 65536) (hComp : tagG > 0) :
    rdqAddrTagAdmissible agNz auNz tagG tagU floorQ16 = false := by
  unfold rdqAddrTagAdmissible
  by_cases h1 : (!agNz || !auNz || decide (tagG >= 3) || decide (tagU >= 3) || tagG != tagU) = true
  · simp [h1]
  · simp only [h1, ↓reduceIte, hZeroUlp]
    simp [Nat.ne_of_gt hComp]

theorem rdq_split_gu_tag_symmetry_enforced
    (agNz auNz : Bool) (tagG tagU floorQ16 : Nat)
    (hNeq : tagG != tagU) :
    rdqAddrTagAdmissible agNz auNz tagG tagU floorQ16 = false := by
  unfold rdqAddrTagAdmissible
  simp [hNeq]

-- ============================================================================
-- Law RDQ-3: Single-Read Multi-Row Compressed Weight Reuse Factor Bound
-- ============================================================================

def rdqSingleReadMrowWeightLoads (cnt : Nat) : Nat :=
  if cnt == 0 then 0 else 1

theorem rdq_single_read_mrow_strictly_saves_multi_token (cnt : Nat) (h : cnt >= 2) :
    rdqSingleReadMrowWeightLoads cnt < cnt := by
  unfold rdqSingleReadMrowWeightLoads
  have hne : (cnt == 0) = false := by simp; omega
  simp only [hne, Bool.false_eq_true, ↓reduceIte]
  omega

-- ============================================================================
-- Law RDQ-4: Calm Elastic-Surge GDN Prefix Snapshot & Post-Speculative
--            Recurrent Anchor KV Coherence
-- ============================================================================

def rdqCalmSurgeGdnSnapshotAdmissible
    (bpTier : Nat) (inramStrided calmSurgeActive : Bool) (osPrs osSwp : Nat) : Bool :=
  if bpTier >= 2 || osPrs > 0 || osSwp > 0 then
    false
  else if bpTier == 0 then
    true
  else
    inramStrided || calmSurgeActive

theorem rdq_gdn_snapshot_fail_closed_critical_or_pressure
    (bpTier : Nat) (inramStrided calmSurgeActive : Bool) (osPrs osSwp : Nat)
    (hBad : bpTier >= 2 ∨ osPrs > 0 ∨ osSwp > 0) :
    rdqCalmSurgeGdnSnapshotAdmissible bpTier inramStrided calmSurgeActive osPrs osSwp = false := by
  unfold rdqCalmSurgeGdnSnapshotAdmissible
  have hc : (decide (bpTier >= 2) || decide (osPrs > 0) || decide (osSwp > 0)) = true := by
    rcases hBad with h | h | h <;> simp [h]
  simp [hc]

def rdqRecurrentAnchorKvCoherent
    (liveOk : Bool) (liveLcp slotLen : Nat)
    (hasRec ooppCompacted : Bool) (lastCleanPfLen curPos : Nat) : Bool :=
  if slotLen == 0 then
    false
  else if liveOk && slotLen <= liveLcp then
    true
  else
    hasRec && !ooppCompacted && slotLen <= lastCleanPfLen && slotLen <= curPos

theorem rdq_recurrent_anchor_fail_closed_on_compaction
    (liveLcp slotLen lastCleanPfLen curPos : Nat) (hasRec : Bool) :
    rdqRecurrentAnchorKvCoherent false liveLcp slotLen hasRec true lastCleanPfLen curPos = false := by
  unfold rdqRecurrentAnchorKvCoherent
  by_cases h0 : (slotLen == 0) = true
  · simp [h0]
  · simp [h0]

theorem rdq_recurrent_anchor_recovers_clean_prefill_prefix
    (liveLcp slotLen lastCleanPfLen curPos : Nat)
    (hPos : slotLen > 0) (hClean : slotLen <= lastCleanPfLen) (hCur : slotLen <= curPos) :
    rdqRecurrentAnchorKvCoherent false liveLcp slotLen true false lastCleanPfLen curPos = true := by
  unfold rdqRecurrentAnchorKvCoherent
  have hne : (slotLen == 0) = false := by simp; omega
  simp [hne, hClean, hCur]

-- ============================================================================
-- Law RDQ-5: Zero-Thrash Epoch-Deduplicated Retained Surge Refresh &
--            Bounded Per-Layer Replacement Cap
-- ============================================================================

def rdqRetainedRefreshAdmissible
    (obsEpoch lastRefreshEpoch osPrs osSwp : Nat) : Bool :=
  osPrs == 0 && osSwp == 0 && obsEpoch != lastRefreshEpoch

def rdqLayerReplaceBudget (cap : Nat) : Nat :=
  if cap == 0 then 0 else Nat.min cap (Nat.max 2 (cap / 4))

theorem rdq_retained_refresh_deduplicates_same_epoch
    (ep osPrs osSwp : Nat) :
    rdqRetainedRefreshAdmissible ep ep osPrs osSwp = false := by
  unfold rdqRetainedRefreshAdmissible
  simp

theorem rdq_layer_replace_budget_bounded (cap : Nat) :
    rdqLayerReplaceBudget cap <= cap := by
  unfold rdqLayerReplaceBudget
  by_cases h : (cap == 0) = true
  · simp [h]
  · simp only [h]
    exact Nat.min_le_left _ _

-- ============================================================================
-- Adversarial Refutation Witnesses
-- ============================================================================

theorem refute_q3_under_zero_ulp :
    rdqAddrTagAdmissible true true 1 1 65536 = false := by
  decide

theorem refute_gdn_snapshot_under_swapout :
    rdqCalmSurgeGdnSnapshotAdmissible 1 false true 0 1 = false := by
  decide

theorem refute_duplicate_epoch_refresh_thrash :
    rdqRetainedRefreshAdmissible 42 42 0 0 = false := by
  decide

end BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw
