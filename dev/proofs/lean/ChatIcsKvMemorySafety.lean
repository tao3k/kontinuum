-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Safety & Regression Refutation Proofs for 1000M-Scale ICS Multi-Turn
-- KV Cache Preservation, Append-Only Delta Mounting, Clean Pre-Thinking SWA
-- Slab Spilling, Bounded LRU Branch Isolation & Cut-Sufficient Episodic Memory
-- (`ICM-1..6`, `[RED-NEG-ICM-1..6]`).
--
-- Mirrors `runtime/residency/features/idwr-context-folding/ics-kv-memory-policy.ss` and
-- `runtime/residency/features/idwr-context-folding/specs/ics-kv-memory-default.json` 1-to-1.
-- Zero `sorry`, zero `axiom`.

namespace ChatIcsKvMemorySafety

-- ---------------------------------------------------------------------------
-- 1. Core Algebraic Policy Functions (`runtime/residency/features/idwr-context-folding/ics-kv-memory-policy.ss`)
-- ---------------------------------------------------------------------------

def continueRingCap (maxSeq headroomPct : Nat) : Nat :=
  let ms := max 64 maxSeq
  let hp := max 5 (min 30 headroomPct)
  let res := max 64 ((ms * hp) / 100)
  max 64 (ms - res)

def deltaAppendAdmissible
    (hasCachedBase hasNewDefeats : Bool)
    (curPromptToks deltaToks maxGen maxSeq swaCeiling deltaSecCount maxDeltaSecs headroomPct : Nat) : Bool :=
  let cap := continueRingCap maxSeq headroomPct
  let need := curPromptToks + deltaToks + maxGen
  hasCachedBase &&
  !hasNewDefeats &&
  curPromptToks > 0 &&
  maxDeltaSecs > 0 &&
  deltaSecCount <= maxDeltaSecs &&
  need <= cap &&
  (swaCeiling == 0 || need <= swaCeiling)

inductive Turn0Mode where
  | exactPrefixReuse
  | appendOnlyDelta
  | atomicReprojectCompact
  deriving DecidableEq, Repr

def preserveTurn0Mode
    (hasCachedBase hasNewDefeats : Bool)
    (deltaSecCount curPromptToks deltaToks maxGen maxSeq swaCeiling maxDeltaSecs headroomPct : Nat) : Turn0Mode :=
  if !deltaAppendAdmissible hasCachedBase hasNewDefeats curPromptToks deltaToks maxGen maxSeq swaCeiling deltaSecCount maxDeltaSecs headroomPct then
    .atomicReprojectCompact
  else if deltaSecCount == 0 then
    .exactPrefixReuse
  else
    .appendOnlyDelta

def selectNewIdsAux (seen : List Nat) : List Nat → Nat → List Nat
  | [], _ => []
  | _, 0 => []
  | x :: xs, k + 1 =>
    if seen.contains x then
      selectNewIdsAux seen xs (k + 1)
    else
      x :: selectNewIdsAux (x :: seen) xs k

def selectNewIds (mounted candidates : List Nat) (maxDeltaSecs : Nat) : List Nat :=
  selectNewIdsAux mounted candidates maxDeltaSecs

def invertedTermIdfWeight (df totalSections termLen maxDfPct : Nat) : Nat :=
  if df == 0 || totalSections == 0 || termLen < 3 then
    0
  else if totalSections >= 4 && df * 100 > totalSections * (max 1 (min 100 maxDfPct)) then
    0
  else
    let rarity := max 1 ((totalSections * 10) / df)
    let lenBoost := if termLen >= 6 then 3 else 1
    rarity * lenBoost

def branchKeyMatch (sRoot sEpoch sTenant rRoot rEpoch rTenant : Nat) : Bool :=
  sRoot > 0 && sRoot == rRoot && sEpoch == rEpoch && sTenant == rTenant

def cleanSpillPrefixLen
    (hasRec : Bool)
    (liveKvLen cleanPfLen swaWin minTokens liveLcp minDiv : Nat) : Nat :=
  if !hasRec && swaWin > 0 && liveKvLen > swaWin + 1 &&
     cleanPfLen >= minTokens && cleanPfLen < liveKvLen &&
     cleanPfLen >= liveLcp + minDiv then
    cleanPfLen
  else
    liveKvLen

def slabRestoreAdmissible (hasRec rewindable : Bool) (slabLen lcpLen liveReuse totalToks minRestore : Nat) : Bool :=
  minRestore > 0 &&
  lcpLen >= minRestore &&
  lcpLen > liveReuse &&
  lcpLen < totalToks &&
  slabLen > 0 &&
  lcpLen <= slabLen &&
  (lcpLen == slabLen || (!hasRec && rewindable))

inductive EpisodicMode where
  | liveKvSufficient
  | cutSufficientSkip
  | anaphoricInject
  | novelOverlapInject
  deriving DecidableEq, Repr

def episodicMemoryDecision
    (turnsEvicted : Bool) (keptCount : Nat) (anaphoricCue : Bool) (novelOverlap maxInject : Nat)
    : EpisodicMode × Nat :=
  if !turnsEvicted then
    (.liveKvSufficient, 0)
  else
    let cap := min (min keptCount maxInject) 2
    if cap == 0 then
      (.cutSufficientSkip, 0)
    else if anaphoricCue then
      (.anaphoricInject, cap)
    else if novelOverlap > 0 then
      (.novelOverlapInject, cap)
    else
      (.cutSufficientSkip, 0)

def stratumRetokenizeNeeded (savedToks nt maxColdTurns : Nat) : Bool :=
  savedToks == 0 && nt >= 2 && nt <= max 2 maxColdTurns

def bklModeBMaxLayerMisses (nLayers capPerLayer nExperts floorQ16 defaultMaxMm : Nat) : Nat :=
  if nLayers > 0 && nExperts > 0 && floorQ16 <= 39322 && capPerLayer * 100 >= nExperts * 40 then
    max defaultMaxMm (min 8 (max 5 (nLayers / 5)))
  else
    defaultMaxMm

def specValid (maxDeltaSecs maxBranches maxEpTurns maxEpInject maxEpChars maxColdAnchors headroomPct maxSingleSlabMib maxPoolSlabMib : Nat) : Bool :=
  (1 <= maxDeltaSecs && maxDeltaSecs <= 4) &&
  (2 <= maxBranches && maxBranches <= 16) &&
  (2 <= maxEpTurns && maxEpTurns <= 16) &&
  (1 <= maxEpInject && maxEpInject <= 2) &&
  (32 <= maxEpChars && maxEpChars <= 256) &&
  (2 <= maxColdAnchors && maxColdAnchors <= 12) &&
  (5 <= headroomPct && headroomPct <= 30) &&
  (128 <= maxSingleSlabMib && maxSingleSlabMib <= 512) &&
  (maxSingleSlabMib <= maxPoolSlabMib && maxPoolSlabMib <= 1024)

-- ---------------------------------------------------------------------------
-- 2. ICM-1: Append-Only Delta Preserves 100% Prior KV LCP vs In-Place Refutation
-- ---------------------------------------------------------------------------

def lcpLen : List Nat → List Nat → Nat
  | [], _ => 0
  | _, [] => 0
  | a :: as, b :: bs => if a == b then 1 + lcpLen as bs else 0

theorem lcpLen_append_left (pfx tailA tailB : List Nat) :
    lcpLen (pfx ++ tailA) (pfx ++ tailB) >= pfx.length := by
  induction pfx with
  | nil => simp
  | cons h t ih =>
    simp [lcpLen]
    omega

theorem icm1_append_only_delta_preserves_lcp (priorKv oldTail deltaAndQ : List Nat) :
    lcpLen (priorKv ++ oldTail) (priorKv ++ deltaAndQ) >= priorKv.length :=
  lcpLen_append_left priorKv oldTail deltaAndQ

-- [RED-NEG-ICM-1]: Mutating Turn 0 in place at token `mutPos` destroys KV LCP!
theorem red_neg_icm1_inplace_turn0_mutation_destroys_lcp :
    let turn0Orig := [10, 20, 30, 40, 50]
    let turn0Mut  := [10, 20, 99, 40, 50]
    let reply1    := [60, 70, 80]
    let q2        := [90, 91]
    lcpLen (turn0Orig ++ reply1) (turn0Mut ++ reply1 ++ q2) = 2 ∧
    lcpLen (turn0Orig ++ reply1) (turn0Orig ++ reply1 ++ q2) = 8 := by
  decide

-- ---------------------------------------------------------------------------
-- 3. ICM-2: Deduplicated Monotone Delta Selection & Boilerplate Rejection
-- ---------------------------------------------------------------------------

theorem selectNewIdsAux_len_le (seen cands : List Nat) (k : Nat) :
    (selectNewIdsAux seen cands k).length <= k := by
  induction cands generalizing seen k with
  | nil => simp [selectNewIdsAux]
  | cons x xs ih =>
    cases k with
    | zero => simp [selectNewIdsAux]
    | succ k' =>
      simp only [selectNewIdsAux]
      split
      · exact ih seen (k' + 1)
      · have h := ih (x :: seen) k'
        simp only [List.length_cons]
        omega

theorem selectNewIdsAux_disjoint (seen cands : List Nat) (k : Nat) (x : Nat)
    (hseen : seen.contains x = true) :
    (selectNewIdsAux seen cands k).contains x = false := by
  induction cands generalizing seen k with
  | nil => simp [selectNewIdsAux]
  | cons y ys ih =>
    cases k with
    | zero => simp [selectNewIdsAux]
    | succ k' =>
      simp only [selectNewIdsAux]
      split
      · exact ih seen (k' + 1) hseen
      · rename_i hnot
        have hne : (x == y) = false := by
          cases h : (x == y) with
          | false => rfl
          | true =>
            have hxy : x = y := beq_iff_eq.mp h
            subst hxy
            exact absurd hseen hnot
        have hseen' : (y :: seen).contains x = true := by
          rw [List.contains_cons, hseen, Bool.or_true]
        rw [List.contains_cons, hne, Bool.false_or]
        exact ih (y :: seen) k' hseen'

theorem icm2_delta_select_bounded_and_fresh (mounted cands : List Nat) (maxDelta : Nat) :
    (selectNewIds mounted cands maxDelta).length <= maxDelta ∧
    ∀ x, mounted.contains x = true → (selectNewIds mounted cands maxDelta).contains x = false := by
  constructor
  · exact selectNewIdsAux_len_le mounted cands maxDelta
  · intro x hx
    exact selectNewIdsAux_disjoint mounted cands maxDelta x hx

-- [RED-NEG-ICM-2]: Re-injecting an already-mounted section is strictly rejected;
-- ubiquitous boilerplate (`df = 80/100`) gets IDF weight 0.
theorem red_neg_icm2_duplicate_and_boilerplate_rejected :
    selectNewIds [0, 32, 50] [32, 50, 77, 77, 88, 99] 2 = [77, 88] ∧
    invertedTermIdfWeight 80 100 7 60 = 0 ∧
    invertedTermIdfWeight 1 100 7 60 > 0 := by
  decide

-- ---------------------------------------------------------------------------
-- 4. ICM-3: Clean Pre-Thinking SWA Slab Spill & Branch Isolation
-- ---------------------------------------------------------------------------

theorem icm3_clean_swa_spill_enables_exact_restore
    (liveKvLen cleanPfLen swaWin minTokens liveLcp minDiv totalToks : Nat)
    (hswa : swaWin > 0)
    (hgt : liveKvLen > swaWin + 1)
    (hmin : cleanPfLen >= minTokens)
    (hlt : cleanPfLen < liveKvLen)
    (hdiv : cleanPfLen >= liveLcp + minDiv)
    (hminPos : minTokens > 0)
    (hlcpLt : cleanPfLen < totalToks) :
    let spillLen := cleanSpillPrefixLen false liveKvLen cleanPfLen swaWin minTokens liveLcp minDiv
    spillLen = cleanPfLen ∧
    slabRestoreAdmissible false false spillLen cleanPfLen 0 totalToks minTokens = true := by
  have hsp : cleanSpillPrefixLen false liveKvLen cleanPfLen swaWin minTokens liveLcp minDiv = cleanPfLen := by
    simp [cleanSpillPrefixLen, hswa, hgt, hmin, hlt, hdiv]
  refine ⟨hsp, ?_⟩
  rw [hsp]
  have hcpPos : cleanPfLen > 0 := by omega
  simp [slabRestoreAdmissible, hminPos, hmin, hcpPos, hlcpLt]

-- [RED-NEG-ICM-3]: Spilling raw post-thinking `liveKvLen = 1700` (> SWA 1024 + 1)
-- fails restore when Turn 6 strips `<|thought>` so `lcp = 1500 < 1700`,
-- whereas clean pre-thinking spill (`1500`) restores cleanly with `lcp == slabLen`!
theorem red_neg_icm3_thinking_tail_spill_breaks_nonrewindable_swa_restore :
    slabRestoreAdmissible false false 1700 1500 0 1650 64 = false ∧
    cleanSpillPrefixLen false 1700 1500 1024 96 2 32 = 1500 ∧
    slabRestoreAdmissible false false 1500 1500 0 1650 64 = true := by
  decide

-- [RED-NEG-ICM-6]: Cross-epoch or cross-tenant branch cache reuse is strictly rejected.
theorem red_neg_icm6_cross_epoch_or_tenant_branch_rejected :
    branchKeyMatch 42 1 0 42 2 0 = false ∧
    branchKeyMatch 42 1 0 42 1 7 = false ∧
    branchKeyMatch 42 1 0 42 1 0 = true := by
  decide

-- ---------------------------------------------------------------------------
-- 5. ICM-4: Cut-Sufficient Episodic Memory Gate (`EF-9`)
-- ---------------------------------------------------------------------------

theorem icm4_episodic_zero_bloat_when_live (kept novel maxInj : Nat) (ac : Bool) :
    (episodicMemoryDecision false kept ac novel maxInj) = (.liveKvSufficient, 0) := by
  simp [episodicMemoryDecision]

theorem icm4_episodic_inject_bounded (evicted anaph : Bool) (kept novel maxInj : Nat) :
    (episodicMemoryDecision evicted kept anaph novel maxInj).2 <= 2 := by
  unfold episodicMemoryDecision
  split
  · decide
  · dsimp only
    split
    · decide
    · split
      · exact Nat.min_le_right _ _
      · split
        · exact Nat.min_le_right _ _
        · decide

-- [RED-NEG-ICM-4]: Unbounded injection > 2 and live-KV prompt bloat are rejected.
theorem red_neg_icm4_episodic_bloat_and_overflow_rejected :
    episodicMemoryDecision false 8 true 5 8 = (.liveKvSufficient, 0) ∧
    episodicMemoryDecision true 8 true 0 8 = (.anaphoricInject, 2) ∧
    episodicMemoryDecision true 8 false 0 2 = (.cutSufficientSkip, 0) := by
  decide

-- ---------------------------------------------------------------------------
-- 6. ICM-5 & ICM-6: Ring Ceiling Compaction, 1000M Bounds, Warm Anchor Skip & Spec
-- ---------------------------------------------------------------------------

theorem icm5_delta_admissible_implies_within_ring
    (cur delta maxGen maxSeq swa dsec maxD hroom : Nat)
    (h : deltaAppendAdmissible true false cur delta maxGen maxSeq swa dsec maxD hroom = true) :
    cur + delta + maxGen <= continueRingCap maxSeq hroom := by
  unfold deltaAppendAdmissible at h
  simp only [Bool.not_false, Bool.true_and, Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.1.2

-- [RED-NEG-ICM-5]: Unbounded delta append exceeding `continueRingCap(8192, 15) = 6964`
-- forces atomic compaction instead of overflowing the physical KV ring.
theorem red_neg_icm5_ring_overflow_forces_compaction :
    continueRingCap 8192 15 = 6964 ∧
    preserveTurn0Mode true false 1 6800 200 128 8192 0 2 15 = .atomicReprojectCompact ∧
    preserveTurn0Mode true false 1 2000 200 128 8192 0 2 15 = .appendOnlyDelta ∧
    preserveTurn0Mode true false 0 2000 0 128 8192 0 2 15 = .exactPrefixReuse := by
  decide

theorem icm6_warm_anchor_skip_and_default_spec_valid :
    stratumRetokenizeNeeded 1200 6 6 = false ∧
    stratumRetokenizeNeeded 0 4 6 = true ∧
    bklModeBMaxLayerMisses 30 53 128 39322 3 = 6 ∧
    bklModeBMaxLayerMisses 30 53 128 52431 3 = 3 ∧
    specValid 2 8 8 2 96 6 15 384 768 = true := by
  decide

theorem icm7_bkl_mode_b_misses_bounded (nl cap e fl defMm : Nat) (hdef : defMm <= 8) :
    bklModeBMaxLayerMisses nl cap e fl defMm <= 8 := by
  unfold bklModeBMaxLayerMisses
  split <;> omega

end ChatIcsKvMemorySafety
