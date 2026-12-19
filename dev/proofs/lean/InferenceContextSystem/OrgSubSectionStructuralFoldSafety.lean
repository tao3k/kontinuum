/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Constitutional Law 35 — Lossless ORG-Element Structural Sub-Section Folding,
Zero-Silent-Omission Query-Driven Verbatim Unfold, Fold-Mask-Isolated Causal-Cut
LCP Delta Mounting & Epoch-Fenced Section Token Cache (`OrgSubSectionStructuralFoldSafety.lean`).

Proves (`0 sorry`, `0 axiom`, `-DwarningAsError=true`):
  - `SF-1a`: Lossless Structural Org-Element Partition, Full-Unfold Byte-Exact
    Bijection (`summaryLoss = 0`), Subset-Monotone Byte Contraction, and
    Prose-Starved Fail-Closed Content Preservation.
  - `SF-1b`: Zero-Silent-Omission Query-Driven Automatic Verbatim Unfold
    (any query term intersecting a folded child block unconditionally forces
    that block's unfold bit to `true`; `forceAll` recovers exact raw segments).
  - `SF-1c`: Fold-Mask-Isolated Prefix-Monotonic C4 Causal-Cut LCP Reuse
    (changing `foldMask`, `contentDigest`, `corpusEpoch`, or defeat/shadow status
    breaks LCP fail-closed at or before the diverging section).
  - `SF-1d`: Epoch-Fenced & Fold-Mask-Isolated Section Token-Encoding Cache
    Soundness (zero stale token bleed across epochs, fold masks, or defeats).
  - `SF-1e`: Defeat-Fenced Unfolded Drafter Parity & Zero-Leak GDN Prefix
    Slot Reclamation Conservation (`lcp + released = mounted.length`).
  - `[RED-NEG-SF-1..8]`: Eight constructive refutations matching the 8
    kernel-checked `LeanPoo.Quint` delta mutants in
    `IcsOrgSubSectionStructuralFoldSpec.lean`.
-/

namespace Kontinuum.InferenceContextSystem.OrgSubSectionStructuralFoldSafety

/-! ## 1. `SF-1a`: Lossless Structural Org-Element Partition & Contraction -/

inductive OrgBlockKind where
  | spine
  | drawer
  | plainList
  | srcBlock
  | table
  deriving DecidableEq, Repr

def isContentBlock : OrgBlockKind → Bool
  | .plainList => true
  | .srcBlock  => true
  | .table     => true
  | _          => false

structure OrgSegment where
  kind     : OrgBlockKind
  blockIdx : Nat
  byteLen  : Nat
  terms    : List Nat
  deriving DecidableEq, Repr

/-- Exact bit-membership predicate on a `Nat` bitmask (`bit b` is set iff `(mask / 2^b) % 2 = 1`). -/
def maskBit (mask b : Nat) : Bool :=
  (mask / (2 ^ b)) % 2 == 1

/-- Set bit `b` in a `Nat` bitmask via `Nat.lor`. -/
def setMaskBit (mask b : Nat) : Nat :=
  mask ||| (1 <<< b)

def maskSubset (m1 m2 : Nat) : Prop :=
  ∀ b, maskBit m1 b = true → maskBit m2 b = true

/-- Functional mask representation as a list of enabled block indices (decidable, induction-clean). -/
def idxEnabled (enabled : List Nat) (b : Nat) : Bool :=
  enabled.contains b

def enabledSubset (e1 e2 : List Nat) : Prop :=
  ∀ b, idxEnabled e1 b = true → idxEnabled e2 b = true

def keepSegment (enabled : List Nat) (s : OrgSegment) : Bool :=
  match s.kind with
  | .spine => true
  | _      => idxEnabled enabled s.blockIdx

def renderSegments (segs : List OrgSegment) (enabled : List Nat) : List OrgSegment :=
  segs.filter (keepSegment enabled)

def totalBytes : List OrgSegment → Nat
  | []      => 0
  | s :: xs => s.byteLen + totalBytes xs

def renderedBytes (segs : List OrgSegment) (enabled : List Nat) : Nat :=
  totalBytes (renderSegments segs enabled)

def allBlockIndices (segs : List OrgSegment) : List Nat :=
  segs.map (fun s => s.blockIdx)

theorem listContains_of_mem {α : Type} [BEq α] [LawfulBEq α] {x : α} {xs : List α}
    (h : x ∈ xs) : xs.contains x = true := by
  exact List.contains_iff_mem.mpr h

theorem sf1a_full_unfold_lossless_bijection (segs : List OrgSegment) (enabled : List Nat)
    (hall : ∀ s ∈ segs, s.kind ≠ .spine → idxEnabled enabled s.blockIdx = true) :
    renderSegments segs enabled = segs := by
  induction segs with
  | nil => simp [renderSegments]
  | cons s xs ih =>
      have hk : keepSegment enabled s = true := by
        cases hkd : s.kind with
        | spine => simp [keepSegment, hkd]
        | drawer =>
            have hne : s.kind ≠ .spine := by simp [hkd]
            have he := hall s (List.Mem.head xs) hne
            simp [keepSegment, hkd, he]
        | plainList =>
            have hne : s.kind ≠ .spine := by simp [hkd]
            have he := hall s (List.Mem.head xs) hne
            simp [keepSegment, hkd, he]
        | srcBlock =>
            have hne : s.kind ≠ .spine := by simp [hkd]
            have he := hall s (List.Mem.head xs) hne
            simp [keepSegment, hkd, he]
        | table =>
            have hne : s.kind ≠ .spine := by simp [hkd]
            have he := hall s (List.Mem.head xs) hne
            simp [keepSegment, hkd, he]
      have ih' := ih (fun t ht hne => hall t (List.Mem.tail s ht) hne)
      simp only [renderSegments, List.filter_cons, hk, ite_true]
      exact congrArg (s :: ·) ih'

theorem sf1a_all_indices_recovers_exact_raw (segs : List OrgSegment) :
    renderSegments segs (allBlockIndices segs) = segs := by
  apply sf1a_full_unfold_lossless_bijection
  intro s hs _
  unfold idxEnabled allBlockIndices
  exact listContains_of_mem (List.mem_map_of_mem hs)

theorem sf1a_monotone_byte_contraction (segs : List OrgSegment) (e1 e2 : List Nat)
    (hsub : enabledSubset e1 e2) :
    renderedBytes segs e1 ≤ renderedBytes segs e2 := by
  induction segs with
  | nil => simp [renderedBytes, renderSegments, totalBytes]
  | cons s xs ih =>
      simp only [renderedBytes, renderSegments, List.filter_cons]
      by_cases h1 : keepSegment e1 s = true
      · have h2 : keepSegment e2 s = true := by
          cases hkd : s.kind <;> simp [keepSegment, hkd] at h1 ⊢
          all_goals exact hsub s.blockIdx h1
        simp only [h1, h2, ite_true, totalBytes]
        exact Nat.add_le_add_left ih s.byteLen
      · simp only [h1, Bool.false_eq_true, ite_false]
        by_cases h2 : keepSegment e2 s = true
        · simp only [h2, ite_true, totalBytes]
          exact Nat.le_trans ih (Nat.le_add_left _ _)
        · simp only [h2, Bool.false_eq_true, ite_false]
          exact ih

theorem sf1a_rendered_bytes_le_total (segs : List OrgSegment) (enabled : List Nat) :
    renderedBytes segs enabled ≤ totalBytes segs := by
  induction segs with
  | nil => simp [renderedBytes, renderSegments, totalBytes]
  | cons s xs ih =>
      simp only [renderedBytes, renderSegments, List.filter_cons, totalBytes]
      by_cases hk : keepSegment enabled s = true
      · simp only [hk, ite_true, totalBytes]
        exact Nat.add_le_add_left ih s.byteLen
      · simp only [hk, Bool.false_eq_true, ite_false]
        exact Nat.le_trans ih (Nat.le_add_left _ _)

theorem sf1a_spine_never_dropped (segs : List OrgSegment) (enabled : List Nat)
    (s : OrgSegment) (hs : s ∈ segs) (hsp : s.kind = .spine) :
    s ∈ renderSegments segs enabled := by
  unfold renderSegments
  rw [List.mem_filter]
  exact ⟨hs, by simp [keepSegment, hsp]⟩

/-! ## 2. `SF-1b`: Zero-Silent-Omission Query-Driven Automatic Verbatim Unfold -/

def termsOverlap (qTerms bTerms : List Nat) : Bool :=
  qTerms.any (fun q => bTerms.contains q)

def blockTriggeredByQuery (s : OrgSegment) (qTerms : List Nat)
    (forceAll : Bool) (hasProse : Bool) : Bool :=
  forceAll ||
  ((!hasProse) && isContentBlock s.kind) ||
  termsOverlap qTerms s.terms

def computeEnabledBlocks (segs : List OrgSegment) (qTerms : List Nat)
    (forceAll : Bool) (hasProse : Bool) : List Nat :=
  (segs.filter (fun s => blockTriggeredByQuery s qTerms forceAll hasProse)).map (fun s => s.blockIdx)

theorem sf1b_zero_silent_omission (segs : List OrgSegment) (qTerms : List Nat)
    (forceAll hasProse : Bool) (s : OrgSegment) (q : Nat)
    (hs : s ∈ segs) (hq : q ∈ qTerms) (hb : q ∈ s.terms) :
    s ∈ renderSegments segs (computeEnabledBlocks segs qTerms forceAll hasProse) := by
  unfold renderSegments
  rw [List.mem_filter]
  refine ⟨hs, ?_⟩
  cases hkd : s.kind with
  | spine => simp [keepSegment, hkd]
  | drawer | plainList | srcBlock | table =>
      have hov : termsOverlap qTerms s.terms = true := by
        unfold termsOverlap
        rw [List.any_eq_true]
        exact ⟨q, hq, listContains_of_mem hb⟩
      have htrig : blockTriggeredByQuery s qTerms forceAll hasProse = true := by
        simp [blockTriggeredByQuery, hov]
      have hmemf : s ∈ segs.filter (fun x => blockTriggeredByQuery x qTerms forceAll hasProse) := by
        rw [List.mem_filter]
        exact ⟨hs, htrig⟩
      have hmemIdx : s.blockIdx ∈ computeEnabledBlocks segs qTerms forceAll hasProse := by
        unfold computeEnabledBlocks
        exact List.mem_map_of_mem hmemf
      simp [keepSegment, hkd, idxEnabled, hmemIdx]

theorem sf1b_prose_starved_fail_closed (segs : List OrgSegment) (qTerms : List Nat)
    (forceAll : Bool) (s : OrgSegment)
    (hs : s ∈ segs) (hc : isContentBlock s.kind = true) :
    s ∈ renderSegments segs (computeEnabledBlocks segs qTerms forceAll false) := by
  unfold renderSegments
  rw [List.mem_filter]
  refine ⟨hs, ?_⟩
  cases hkd : s.kind with
  | spine => simp [keepSegment, hkd]
  | drawer | plainList | srcBlock | table =>
      have htrig : blockTriggeredByQuery s qTerms forceAll false = true := by
        simp [blockTriggeredByQuery, hc]
      have hmemf : s ∈ segs.filter (fun x => blockTriggeredByQuery x qTerms forceAll false) := by
        rw [List.mem_filter]
        exact ⟨hs, htrig⟩
      have hmemIdx : s.blockIdx ∈ computeEnabledBlocks segs qTerms forceAll false := by
        unfold computeEnabledBlocks
        exact List.mem_map_of_mem hmemf
      simp [keepSegment, hkd, idxEnabled, hmemIdx]

theorem sf1b_force_unfold_recovers_exact_raw (segs : List OrgSegment) (qTerms : List Nat)
    (hasProse : Bool) :
    renderSegments segs (computeEnabledBlocks segs qTerms true hasProse) = segs := by
  apply sf1a_full_unfold_lossless_bijection
  intro s hs _
  have htrig : blockTriggeredByQuery s qTerms true hasProse = true := by
    simp [blockTriggeredByQuery]
  have hmemf : s ∈ segs.filter (fun x => blockTriggeredByQuery x qTerms true hasProse) := by
    rw [List.mem_filter]
    exact ⟨hs, htrig⟩
  have hmemIdx : s.blockIdx ∈ computeEnabledBlocks segs qTerms true hasProse := by
    unfold computeEnabledBlocks
    exact List.mem_map_of_mem hmemf
  unfold idxEnabled
  exact listContains_of_mem hmemIdx

/-! ## 3. `SF-1c`: Fold-Mask-Isolated Prefix-Monotonic C4 Causal-Cut LCP Reuse -/

structure FoldedCutEntry where
  sectionId     : Nat
  foldMask      : Nat
  contentDigest : Nat
  corpusEpoch   : Nat
  endTokPos     : Nat
  defeated      : Bool
  shadowed      : Bool
  deriving DecidableEq, Repr

def foldedEntryReusable (m t : FoldedCutEntry) : Bool :=
  (m.sectionId == t.sectionId) &&
  (m.foldMask == t.foldMask) &&
  (m.contentDigest == t.contentDigest) &&
  (m.corpusEpoch == t.corpusEpoch) &&
  (!m.defeated) && (!m.shadowed) &&
  (!t.defeated) && (!t.shadowed)

def computeFoldedLcp : List FoldedCutEntry → List FoldedCutEntry → Nat
  | m :: ms, t :: ts =>
      if foldedEntryReusable m t then 1 + computeFoldedLcp ms ts else 0
  | _, _ => 0

def releasedFoldedGdnSlots (mounted target : List FoldedCutEntry) : Nat :=
  mounted.length - computeFoldedLcp mounted target

theorem sf1c_lcp_le_mounted (mounted target : List FoldedCutEntry) :
    computeFoldedLcp mounted target ≤ mounted.length := by
  induction mounted generalizing target with
  | nil => simp [computeFoldedLcp]
  | cons m ms ih =>
      cases target with
      | nil => simp [computeFoldedLcp]
      | cons t ts =>
          simp only [computeFoldedLcp]
          split
          · have h := ih ts
            simp only [List.length_cons]
            omega
          · simp

theorem sf1c_lcp_le_target (mounted target : List FoldedCutEntry) :
    computeFoldedLcp mounted target ≤ target.length := by
  induction mounted generalizing target with
  | nil => simp [computeFoldedLcp]
  | cons m ms ih =>
      cases target with
      | nil => simp [computeFoldedLcp]
      | cons t ts =>
          simp only [computeFoldedLcp]
          split
          · have h := ih ts
            simp only [List.length_cons]
            omega
          · simp

theorem sf1c_lcp_zero_on_fold_mask_change (m t : FoldedCutEntry)
    (ms ts : List FoldedCutEntry) (hmask : m.foldMask ≠ t.foldMask) :
    computeFoldedLcp (m :: ms) (t :: ts) = 0 := by
  have hbeq : (m.foldMask == t.foldMask) = false := beq_false_of_ne hmask
  simp [computeFoldedLcp, foldedEntryReusable, hbeq]

theorem sf1c_lcp_zero_on_digest_or_epoch_change (m t : FoldedCutEntry)
    (ms ts : List FoldedCutEntry)
    (h : m.contentDigest ≠ t.contentDigest ∨ m.corpusEpoch ≠ t.corpusEpoch) :
    computeFoldedLcp (m :: ms) (t :: ts) = 0 := by
  rcases h with hd | he
  · have hbeq : (m.contentDigest == t.contentDigest) = false := beq_false_of_ne hd
    simp [computeFoldedLcp, foldedEntryReusable, hbeq]
  · have hbeq : (m.corpusEpoch == t.corpusEpoch) = false := beq_false_of_ne he
    simp [computeFoldedLcp, foldedEntryReusable, hbeq]

theorem sf1c_lcp_zero_on_defeated_or_shadowed (m t : FoldedCutEntry)
    (ms ts : List FoldedCutEntry)
    (h : t.defeated = true ∨ t.shadowed = true) :
    computeFoldedLcp (m :: ms) (t :: ts) = 0 := by
  rcases h with hd | hs
  · simp [computeFoldedLcp, foldedEntryReusable, hd]
  · simp [computeFoldedLcp, foldedEntryReusable, hs]

theorem sf1c_lcp_reuses_exact_prefix (pfx mTail tTail : List FoldedCutEntry)
    (hclean : ∀ e ∈ pfx, e.defeated = false ∧ e.shadowed = false) :
    computeFoldedLcp (pfx ++ mTail) (pfx ++ tTail) ≥ pfx.length := by
  induction pfx with
  | nil => simp
  | cons e es ih =>
      have he := hclean e (List.Mem.head es)
      have hre : foldedEntryReusable e e = true := by
        simp [foldedEntryReusable, he.1, he.2]
      have ih' := ih (fun x hx => hclean x (List.Mem.tail e hx))
      simp only [List.cons_append, computeFoldedLcp, hre, ite_true, List.length_cons]
      omega

/-! ## 4. `SF-1d`: Epoch-Fenced & Fold-Mask-Isolated Section Token Cache -/

structure TokCacheKey where
  sectionId     : Nat
  foldMask      : Nat
  contentDigest : Nat
  corpusEpoch   : Nat
  isFirst       : Bool
  deriving DecidableEq, Repr

def tokCacheHitAdmissible (cached target : TokCacheKey)
    (targetDefeated targetShadowed : Bool) : Bool :=
  (cached == target) && (!targetDefeated) && (!targetShadowed)

theorem sf1d_cache_rejects_epoch_mismatch (c t : TokCacheKey) (d s : Bool)
    (hne : c.corpusEpoch ≠ t.corpusEpoch) :
    tokCacheHitAdmissible c t d s = false := by
  have hneKey : c ≠ t := fun h => hne (congrArg TokCacheKey.corpusEpoch h)
  have hbeq : (c == t) = false := beq_false_of_ne hneKey
  simp [tokCacheHitAdmissible, hbeq]

theorem sf1d_cache_rejects_fold_mask_mismatch (c t : TokCacheKey) (d s : Bool)
    (hne : c.foldMask ≠ t.foldMask) :
    tokCacheHitAdmissible c t d s = false := by
  have hneKey : c ≠ t := fun h => hne (congrArg TokCacheKey.foldMask h)
  have hbeq : (c == t) = false := beq_false_of_ne hneKey
  simp [tokCacheHitAdmissible, hbeq]

theorem sf1d_cache_rejects_defeated_or_shadowed (c t : TokCacheKey) (d s : Bool)
    (h : d = true ∨ s = true) :
    tokCacheHitAdmissible c t d s = false := by
  rcases h with hd | hs
  · simp [tokCacheHitAdmissible, hd]
  · simp [tokCacheHitAdmissible, hs]

/-! ## 5. `SF-1e`: Defeat-Fenced Unfolded Drafter Parity & GDN Slot Conservation -/

def unfoldedSectionDrafterAdmissible (activeTenant nodeTenant : Nat)
    (focal defeated shadowed : Bool) (_foldMask : Nat) : Bool :=
  (activeTenant == nodeTenant) && focal && (!defeated) && (!shadowed)

theorem sf1e_defeated_or_foreign_rejected_for_all_masks (aTen nTen mask : Nat)
    (focal defeated shadowed : Bool)
    (h : aTen ≠ nTen ∨ defeated = true ∨ shadowed = true ∨ focal = false) :
    unfoldedSectionDrafterAdmissible aTen nTen focal defeated shadowed mask = false := by
  rcases h with ht | hd | hs | hf
  · have hbeq : (aTen == nTen) = false := beq_false_of_ne ht
    simp [unfoldedSectionDrafterAdmissible, hbeq]
  · simp [unfoldedSectionDrafterAdmissible, hd]
  · simp [unfoldedSectionDrafterAdmissible, hs]
  · simp [unfoldedSectionDrafterAdmissible, hf]

theorem sf1e_gdn_slot_reclamation_conservation (mounted target : List FoldedCutEntry) :
    computeFoldedLcp mounted target + releasedFoldedGdnSlots mounted target = mounted.length := by
  have hle := sf1c_lcp_le_mounted mounted target
  unfold releasedFoldedGdnSlots
  omega

/-! ## 6. `[RED-NEG-SF-1..8]`: Constructive Adversarial Refutations -/

/-- `[RED-NEG-SF-1]`: Dropping a spine segment violates lossless spine preservation. -/
theorem red_neg_sf1_dropping_spine_violates_lossless :
    ∃ (s : OrgSegment),
      s.kind = .spine ∧ s ∈ renderSegments [s] [] ∧ renderSegments [s] [] ≠ [] := by
  refine ⟨{ kind := .spine, blockIdx := 0, byteLen := 42, terms := [10] }, rfl, ?_, ?_⟩
  · simp [renderSegments, keepSegment]
  · simp [renderSegments, keepSegment]

/-- `[RED-NEG-SF-2]`: Silent omission when query term `q = 77` appears in folded plainList `b = 1` is refuted. -/
theorem red_neg_sf2_silent_omission_on_matching_query_refuted :
    ∃ (segs : List OrgSegment) (s : OrgSegment),
      s ∈ segs ∧ s.kind = .plainList ∧
      s ∈ renderSegments segs (computeEnabledBlocks segs [77] false true) ∧
      s ∉ renderSegments segs [] := by
  let s0 : OrgSegment := { kind := .spine, blockIdx := 0, byteLen := 40, terms := [1] }
  let s1 : OrgSegment := { kind := .plainList, blockIdx := 1, byteLen := 450, terms := [77, 88] }
  refine ⟨[s0, s1], s1, by simp, rfl, ?_, ?_⟩
  · have hmem : s1 ∈ [s0, s1] := by simp
    have hq : 77 ∈ ([77] : List Nat) := by simp
    have hb : 77 ∈ s1.terms := by simp [s1]
    exact sf1b_zero_silent_omission [s0, s1] [77] false true s1 77 hmem hq hb
  · simp [renderSegments, keepSegment, idxEnabled]

/-- `[RED-NEG-SF-3]`: Folding away the only content block of a prose-starved section is refuted. -/
theorem red_neg_sf3_prose_starved_empty_fold_refuted :
    ∃ (segs : List OrgSegment) (s : OrgSegment),
      s ∈ segs ∧ isContentBlock s.kind = true ∧
      s ∈ renderSegments segs (computeEnabledBlocks segs [] false false) ∧
      s ∉ renderSegments segs [] := by
  let s0 : OrgSegment := { kind := .table, blockIdx := 0, byteLen := 180, terms := [5] }
  refine ⟨[s0], s0, by simp, rfl, ?_, ?_⟩
  · exact sf1b_prose_starved_fail_closed [s0] [] false s0 (by simp) rfl
  · simp [renderSegments, keepSegment, idxEnabled]

/-- `[RED-NEG-SF-4]`: Reusing a folded KV section (`mask = 0`) for an unfolded query (`mask = 2`) is refuted. -/
theorem red_neg_sf4_lcp_reuse_across_fold_mask_refuted :
    ∃ (m t : FoldedCutEntry),
      m.sectionId = t.sectionId ∧ m.foldMask ≠ t.foldMask ∧
      computeFoldedLcp [m] [t] = 0 := by
  let m : FoldedCutEntry :=
    { sectionId := 1, foldMask := 0, contentDigest := 100, corpusEpoch := 1,
      endTokPos := 40, defeated := false, shadowed := false }
  let t : FoldedCutEntry :=
    { sectionId := 1, foldMask := 2, contentDigest := 200, corpusEpoch := 1,
      endTokPos := 500, defeated := false, shadowed := false }
  refine ⟨m, t, rfl, by decide, sf1c_lcp_zero_on_fold_mask_change m t [] [] (by decide)⟩

/-- `[RED-NEG-SF-5]`: Reusing a section across bumped `corpusEpoch` or mutated digest is refuted. -/
theorem red_neg_sf5_lcp_reuse_across_epoch_refuted :
    ∃ (m t : FoldedCutEntry),
      m.sectionId = t.sectionId ∧ m.foldMask = t.foldMask ∧ m.corpusEpoch ≠ t.corpusEpoch ∧
      computeFoldedLcp [m] [t] = 0 := by
  let m : FoldedCutEntry :=
    { sectionId := 1, foldMask := 0, contentDigest := 100, corpusEpoch := 1,
      endTokPos := 40, defeated := false, shadowed := false }
  let t : FoldedCutEntry :=
    { sectionId := 1, foldMask := 0, contentDigest := 100, corpusEpoch := 2,
      endTokPos := 40, defeated := false, shadowed := false }
  refine ⟨m, t, rfl, rfl, by decide,
          sf1c_lcp_zero_on_digest_or_epoch_change m t [] [] (Or.inr (by decide))⟩

/-- `[RED-NEG-SF-6]`: Token-encoding cache hit across stale epoch or mismatched foldMask is refuted. -/
theorem red_neg_sf6_tok_cache_stale_epoch_or_mask_refuted :
    ∃ (c t : TokCacheKey),
      c.sectionId = t.sectionId ∧ c.foldMask ≠ t.foldMask ∧
      tokCacheHitAdmissible c t false false = false := by
  let c : TokCacheKey :=
    { sectionId := 1, foldMask := 0, contentDigest := 100, corpusEpoch := 1, isFirst := true }
  let t : TokCacheKey :=
    { sectionId := 1, foldMask := 2, contentDigest := 200, corpusEpoch := 1, isFirst := true }
  refine ⟨c, t, rfl, by decide,
          sf1d_cache_rejects_fold_mask_mismatch c t false false (by decide)⟩

/-- `[RED-NEG-SF-7]`: Admitting a defeated or cross-tenant section to unfolded drafter is refuted. -/
theorem red_neg_sf7_defeated_or_foreign_unfolded_drafter_refuted :
    unfoldedSectionDrafterAdmissible 1 1 true true false 255 = false ∧
    unfoldedSectionDrafterAdmissible 1 2 true false false 255 = false := by
  exact ⟨sf1e_defeated_or_foreign_rejected_for_all_masks 1 1 255 true true false (Or.inr (Or.inl rfl)),
         sf1e_defeated_or_foreign_rejected_for_all_masks 1 2 255 true false false (Or.inl (by decide))⟩

/-- `[RED-NEG-SF-8]`: Retaining stale GDN slots (`released < mounted - lcp`) violates slot conservation. -/
theorem red_neg_sf8_gdn_slot_leak_on_fold_change_refuted :
    ∃ (mounted target : List FoldedCutEntry),
      mounted.length = 2 ∧ computeFoldedLcp mounted target = 1 ∧
      releasedFoldedGdnSlots mounted target = 1 := by
  let a : FoldedCutEntry :=
    { sectionId := 1, foldMask := 0, contentDigest := 10, corpusEpoch := 1,
      endTokPos := 40, defeated := false, shadowed := false }
  let bFold : FoldedCutEntry :=
    { sectionId := 2, foldMask := 0, contentDigest := 20, corpusEpoch := 1,
      endTokPos := 80, defeated := false, shadowed := false }
  let bUnfold : FoldedCutEntry :=
    { sectionId := 2, foldMask := 2, contentDigest := 21, corpusEpoch := 1,
      endTokPos := 540, defeated := false, shadowed := false }
  refine ⟨[a, bFold], [a, bUnfold], rfl, ?_, ?_⟩
  · decide
  · decide

end Kontinuum.InferenceContextSystem.OrgSubSectionStructuralFoldSafety
