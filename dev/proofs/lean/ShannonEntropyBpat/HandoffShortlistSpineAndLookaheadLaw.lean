import LeanPoo

/-!
# Handoff Critical-Path Decoupling, Closed-Set Shortlist Entropy Stratum,
# Linear Spine-Tip Collapse, and Multi-Hop Corouter Lookahead Laws

Formal verification for:
1. Over-RAM destructive prefill-to-decode handoff swap suppression on closed-set
   grammar shortlists and short-prompt noise hits (`overramHandoffSwapAdmissible`),
   while preserving zero-eviction free-slot fills and genuine long-prompt topic shifts.
2. Shannon First Law closed-set grammar shortlist entropy projection
   (`effectiveShortlistEntropyMbits`), preventing stale open-prose entropy from
   forcing conservative floors on closed-set enum shortlists while keeping
   `ZeroUlpExact` and `ArgmaxInvariant` strictly immune.
-/

namespace Kontinuum.Wavefront.HandoffShortlistSpineAndLookahead

/-- Pure law matching `overram-handoff-swap-admissible?` in
    `runtime/wavefront/expert-residency-handoff.ss`. -/
def overramHandoffSwapAdmissible
    (overRam : Bool) (shortlistLen liveN lcap totalPhvHits hits minHits : Nat) : Bool :=
  if !overRam then
    decide (hits >= minHits)
  else
    decide (shortlistLen == 0) &&
      (if liveN >= lcap then
        decide (totalPhvHits >= 512 && hits >= max 4 minHits)
      else
        decide (hits >= minHits))

/-- Pure law matching `RateDistortionContractMixin. effective-shortlist-entropy-mbits`
    in `std/contracts/rate-distortion.ss`.
    Note: `nd-shortlist-stride-padded-len` pads each candidate token to a 16-element
    stride (`2..64` enum tokens => `shortlistLen` in `32..1024`), while wide FR-Spec
    vocab shortlists have `shortlistLen > 1024`. -/
def effectiveShortlistEntropyMbits
    (rawFloorQ16 shortlistLen : Nat) (liveHMbits : Int) : Int :=
  if rawFloorQ16 < 52429 && shortlistLen > 0 && shortlistLen <= 1024 then
    0
  else
    liveHMbits

/-- Discrete entropy stratum matching `RateDistortionContractMixin. entropy-stratum`. -/
inductive EntropyStratum where
  | zeroUlpExact
  | argmaxInvariant
  | ultraCalm
  | calm
  | active
  deriving DecidableEq, Repr

def classifyStratum (rawFloorQ16 : Nat) (liveH : Int) : EntropyStratum :=
  if rawFloorQ16 >= 65536 then
    .zeroUlpExact
  else if rawFloorQ16 >= 52429 then
    .argmaxInvariant
  else if liveH < 0 || liveH > 1800 then
    .active
  else if liveH <= 600 then
    .ultraCalm
  else
    .calm

/-! ## Section 1: Over-RAM Handoff Swap Decoupling Safety -/

theorem overram_closed_set_shortlist_forbids_destructive_handoff_swap
    (shortlistLen liveN lcap totalPhvHits hits minHits : Nat)
    (hSl : shortlistLen > 0) :
    overramHandoffSwapAdmissible true shortlistLen liveN lcap totalPhvHits hits minHits = false := by
  unfold overramHandoffSwapAdmissible
  have hNe : (shortlistLen == 0) = false := by
    cases shortlistLen with
    | zero => omega
    | succ _ => rfl
  simp [hNe]

theorem overram_full_pool_short_prompt_noise_rejected
    (liveN lcap totalPhvHits hits minHits : Nat)
    (hFull : liveN >= lcap) (hShort : totalPhvHits < 512 ∨ hits < 4) :
    overramHandoffSwapAdmissible true 0 liveN lcap totalPhvHits hits minHits = false := by
  unfold overramHandoffSwapAdmissible
  have hGe : ¬ (totalPhvHits >= 512 ∧ hits >= max 4 minHits) := by omega
  simp [hFull, hGe]

theorem overram_long_prompt_topic_shift_admitted
    (liveN lcap totalPhvHits hits minHits : Nat)
    (hMass : totalPhvHits >= 512) (hHits : hits >= max 4 minHits) :
    overramHandoffSwapAdmissible true 0 liveN lcap totalPhvHits hits minHits = true := by
  unfold overramHandoffSwapAdmissible
  by_cases hFull : liveN >= lcap
  · simp [hFull, hMass, hHits]
  · have hMin : hits >= minHits := by omega
    simp [hFull, hMin]

theorem inram_handoff_swap_unaffected_by_shortlist
    (shortlistLen liveN lcap totalPhvHits hits minHits : Nat)
    (hHits : hits >= minHits) :
    overramHandoffSwapAdmissible false shortlistLen liveN lcap totalPhvHits hits minHits = true := by
  unfold overramHandoffSwapAdmissible
  simp [hHits]

/-! ## Section 2: Closed-Set Shortlist Shannon Entropy Bound & Certificate Immunity -/

theorem shortlist_entropy_zero_ulp_exact_immune
    (rawFloorQ16 shortlistLen : Nat) (liveH : Int)
    (hExact : rawFloorQ16 >= 65536) :
    effectiveShortlistEntropyMbits rawFloorQ16 shortlistLen liveH = liveH := by
  unfold effectiveShortlistEntropyMbits
  have hNotLt : ¬ (rawFloorQ16 < 52429) := by omega
  simp [hNotLt]

theorem shortlist_entropy_argmax_invariant_immune
    (rawFloorQ16 shortlistLen : Nat) (liveH : Int)
    (hArgmax : rawFloorQ16 >= 52429) :
    effectiveShortlistEntropyMbits rawFloorQ16 shortlistLen liveH = liveH := by
  unfold effectiveShortlistEntropyMbits
  have hNotLt : ¬ (rawFloorQ16 < 52429) := by omega
  simp [hNotLt]

theorem shortlist_bounded_kl_projects_to_ultra_calm
    (rawFloorQ16 shortlistLen : Nat) (liveH : Int)
    (hBkl : rawFloorQ16 < 52429)
    (hPos : shortlistLen > 0) (hLe : shortlistLen <= 1024) :
    classifyStratum rawFloorQ16 (effectiveShortlistEntropyMbits rawFloorQ16 shortlistLen liveH)
      = .ultraCalm := by
  unfold effectiveShortlistEntropyMbits classifyStratum
  have hNot65 : ¬ (rawFloorQ16 >= 65536) := by omega
  have hNot52 : ¬ (rawFloorQ16 >= 52429) := by omega
  simp [hBkl, hPos, hLe, hNot65, hNot52]

theorem wide_frspec_shortlist_never_projected_to_ultra_calm
    (rawFloorQ16 shortlistLen : Nat) (liveH : Int)
    (hWide : shortlistLen > 1024) :
    effectiveShortlistEntropyMbits rawFloorQ16 shortlistLen liveH = liveH := by
  unfold effectiveShortlistEntropyMbits
  have hNotLe : ¬ (shortlistLen <= 1024) := by omega
  simp [hNotLe]

/-! ## Positive Witnesses & Negative Refutations -/

theorem witness_sonicboom_shortlist_suppressed_and_ultra_calm :
    overramHandoffSwapAdmissible true 32 81 81 328 6 2 = false ∧
    classifyStratum 45430 (effectiveShortlistEntropyMbits 45430 32 (-1)) = .ultraCalm ∧
    classifyStratum 45430 (effectiveShortlistEntropyMbits 45430 48 1400) = .ultraCalm := by
  decide

theorem witness_short_json_open_full_pool_noise_suppressed :
    overramHandoffSwapAdmissible true 0 81 81 256 6 2 = false ∧
    overramHandoffSwapAdmissible true 0 81 81 328 5 2 = false := by
  decide

theorem witness_long_4k_prompt_topic_shift_preserved :
    overramHandoffSwapAdmissible true 0 81 81 1784 12 2 = true := by
  decide

theorem refutation_stale_open_prose_entropy_not_inherited_by_enum_shortlist :
    effectiveShortlistEntropyMbits 45430 32 (-1) ≠ (-1) ∧
    effectiveShortlistEntropyMbits 45430 4096 (-1) = (-1) := by
  decide

/-! ## Section 3: Zero-GPU Suffix-Tip Linear Spine Collapse Bounds -/

/-- Pure linear spine-tip suffix extension count matching `mtp-suffix-tip-extend-count`
    in `runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter.ss`.
    Strictly requires an active linear MTP spine (`curN >= 2`), exact backward context
    match `matchLen >= max 3 minMatchLen` covering the live MTP spine tip, and bounds
    total wave width strictly `<= min maxCap verifyCap` with zero tree branching. -/
def mtpSuffixTipExtendCount
    (curN matchLen minMatchLen availAfter maxCap verifyCap : Nat) : Nat :=
  let effCap := min maxCap verifyCap
  if curN >= 2 && curN < effCap && matchLen >= max 3 minMatchLen && availAfter > 0 then
    min availAfter (effCap - curN)
  else
    0

theorem mtp_suffix_tip_extend_never_exceeds_cap
    (curN matchLen minMatchLen availAfter maxCap verifyCap : Nat)
    (hCur : curN <= min maxCap verifyCap) :
    curN + mtpSuffixTipExtendCount curN matchLen minMatchLen availAfter maxCap verifyCap
      <= min maxCap verifyCap := by
  unfold mtpSuffixTipExtendCount
  dsimp only
  split <;> omega

theorem mtp_suffix_tip_extend_rejects_short_match
    (curN matchLen minMatchLen availAfter maxCap verifyCap : Nat)
    (hShort : matchLen < 3) :
    mtpSuffixTipExtendCount curN matchLen minMatchLen availAfter maxCap verifyCap = 0 := by
  unfold mtpSuffixTipExtendCount
  have hNot : ¬ (matchLen >= max 3 minMatchLen) := by omega
  simp [hNot]

theorem mtp_suffix_tip_extend_requires_active_mtp_spine
    (curN matchLen minMatchLen availAfter maxCap verifyCap : Nat)
    (hNoSpine : curN < 2) :
    mtpSuffixTipExtendCount curN matchLen minMatchLen availAfter maxCap verifyCap = 0 := by
  unfold mtpSuffixTipExtendCount
  have hNot : ¬ (curN >= 2) := by omega
  simp [hNot]

theorem witness_mtp_suffix_tip_extends_b3_to_b6_on_exact_match :
    mtpSuffixTipExtendCount 3 4 3 5 6 8 = 3 ∧
    3 + mtpSuffixTipExtendCount 3 4 3 5 6 8 = 6 := by
  decide

theorem refutation_noisy_2tok_suffix_never_inflates_overram_wave :
    mtpSuffixTipExtendCount 3 2 3 5 6 8 = 0 ∧
    mtpSuffixTipExtendCount 3 2 1 5 6 8 = 0 := by
  decide

/-! ## Section 4: h_40-Exact Multi-Hop Co-Router Piggyback Lookahead Bounds -/

/-- Pure law matching `overram-piggyback-lookahead-cap` in
    `std/lease/actor-staging-dispatch-law.ss`:
    bounds speculative `F_NOCACHE` lookahead slots co-batched with `missN` required
    layer misses inside ONE parallel NVMe queue batch (`missN + laCap <= 6`, `laCap <= 3`). -/
def overramPiggybackLookaheadCap (missN : Nat) : Nat :=
  if missN == 0 then 0
  else if missN <= 2 then 3
  else if missN <= 4 then 2
  else 0

/-- Pure law matching `two-hop-corouter-lookahead-admissible?` in
    `std/lease/actor-staging-dispatch-law.ss`:
    strictly requires Direct `F_NOCACHE`, non-resident in Tier-1/Tier-2, forward
    horizon `li < targetLi <= li + 2 < nLayers`, bounded miss burst `1 <= missN <= 4`,
    `laIssued < laCap <= 3`, and evidence `obsFreq >= max 2 minFreq`. -/
def twoHopCorouterLookaheadAdmissible
    (directNocache inT1 inT2 : Bool)
    (li targetLi nLayers missN laIssued laCap obsFreq minFreq : Nat) : Bool :=
  directNocache && !inT1 && !inT2 &&
    decide (li < targetLi) &&
    decide (targetLi <= li + 2) &&
    decide (targetLi < nLayers) &&
    decide (missN >= 1) &&
    decide (missN <= 4) &&
    decide (laIssued < laCap) &&
    decide (laCap <= 3) &&
    decide (obsFreq >= max 2 minFreq)

theorem piggyback_lookahead_total_batch_bounded
    (missN : Nat) (hPos : missN >= 1) (hLe4 : missN <= 4) :
    missN + overramPiggybackLookaheadCap missN <= 6 ∧
    overramPiggybackLookaheadCap missN <= 3 := by
  unfold overramPiggybackLookaheadCap
  have hNe0 : (missN == 0) = false := by
    cases missN with
    | zero => omega
    | succ _ => rfl
  simp only [hNe0, Bool.false_eq_true, ↓reduceIte]
  split <;> omega

theorem piggyback_lookahead_zero_on_heavy_burst
    (missN : Nat) (hHeavy : missN > 4) :
    overramPiggybackLookaheadCap missN = 0 := by
  unfold overramPiggybackLookaheadCap
  have hNe0 : (missN == 0) = false := by
    cases missN with
    | zero => omega
    | succ _ => rfl
  have hNot2 : ¬ (missN <= 2) := by omega
  have hNot4 : ¬ (missN <= 4) := by omega
  simp [hNe0, hNot2, hNot4]

theorem two_hop_lookahead_rejects_third_hop
    (directNocache inT1 inT2 : Bool)
    (li targetLi nLayers missN laIssued laCap obsFreq minFreq : Nat)
    (hFar : targetLi > li + 2) :
    twoHopCorouterLookaheadAdmissible
      directNocache inT1 inT2 li targetLi nLayers missN laIssued laCap obsFreq minFreq = false := by
  unfold twoHopCorouterLookaheadAdmissible
  have hNot : ¬ (targetLi <= li + 2) := by omega
  simp [hNot]

theorem two_hop_lookahead_never_duplicates_resident
    (directNocache inT1 inT2 : Bool)
    (li targetLi nLayers missN laIssued laCap obsFreq minFreq : Nat)
    (hRes : inT1 = true ∨ inT2 = true) :
    twoHopCorouterLookaheadAdmissible
      directNocache inT1 inT2 li targetLi nLayers missN laIssued laCap obsFreq minFreq = false := by
  unfold twoHopCorouterLookaheadAdmissible
  rcases hRes with h | h <;> simp [h]

theorem two_hop_lookahead_rejects_low_confidence
    (directNocache inT1 inT2 : Bool)
    (li targetLi nLayers missN laIssued laCap obsFreq minFreq : Nat)
    (hLow : obsFreq < 2) :
    twoHopCorouterLookaheadAdmissible
      directNocache inT1 inT2 li targetLi nLayers missN laIssued laCap obsFreq minFreq = false := by
  unfold twoHopCorouterLookaheadAdmissible
  have hNot : ¬ (obsFreq >= max 2 minFreq) := by omega
  simp [hNot]

theorem witness_two_hop_lookahead_admits_hop1_and_hop2_within_cap :
    overramPiggybackLookaheadCap 1 = 3 ∧
    overramPiggybackLookaheadCap 2 = 3 ∧
    overramPiggybackLookaheadCap 3 = 2 ∧
    twoHopCorouterLookaheadAdmissible true false false 5 6 40 1 0 3 2 2 = true ∧
    twoHopCorouterLookaheadAdmissible true false false 5 7 40 1 2 3 3 2 = true := by
  decide

theorem refutation_two_hop_lookahead_rejects_hop3_and_heavy_burst :
    twoHopCorouterLookaheadAdmissible true false false 5 8 40 1 0 3 5 2 = false ∧
    overramPiggybackLookaheadCap 5 = 0 ∧
    twoHopCorouterLookaheadAdmissible true false false 5 6 40 2 0 3 1 1 = false := by
  decide

end Kontinuum.Wavefront.HandoffShortlistSpineAndLookahead
