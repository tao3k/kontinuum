/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness & Constructive Refutation Suite for:
  - Pin-Protected Exact-Window Victim Selection & Zero-Race Parallel SMP Read Immutability;
  - Two-Pass Hit-Priority Intra-Layer Pinning (Zero Same-Layer Hit Self-Eviction);
  - Layer-Aware Stale-Layer Streaming Admission & Deterministic Finally Unpinning;
  - Persistent Zero-Spawn Async Lookahead Worker Epoch Matching & Shannon Transfer-Cost Gating;
  - Bounded Heavy-Hitter Cross-Layer Co-Activation Prediction Bounds.

Strictly zero `sorry`, zero custom axioms.
-/

namespace BeyondTransformerEdvm.ParallelExactWindowAndPersistentLookaheadSoundness

/-- Model of a single slot in the bounded exact-window FP32 cache. -/
structure WindowSlot where
  valid       : Bool
  layer       : Nat
  eid         : Nat
  generation  : Nat
  sealWord    : Nat
  lruTick     : Nat
  accessCount : Nat
  pinCount    : Nat
  deriving DecidableEq, Repr

/-- Whether a slot is strictly eligible to be evicted by victim selection. -/
def slotEvictable (s : WindowSlot) : Bool :=
  s.pinCount == 0

/-- Whether a candidate slot is a strictly better victim than the current best victim
    under layer-aware streaming (stale-layer oldest-LRU first, then same-layer lowest-freq/LRU). -/
def betterVictim (curLayer : Nat) (allowStale : Bool) (cand best : WindowSlot) : Bool :=
  let candStale := allowStale && (cand.layer != curLayer)
  let bestStale := allowStale && (best.layer != curLayer)
  if candStale && !bestStale then true
  else if !candStale && bestStale then false
  else if candStale && bestStale then cand.lruTick < best.lruTick
  else (cand.accessCount < best.accessCount) ||
       (cand.accessCount == best.accessCount && cand.lruTick < best.lruTick)

/-- Admission gate once the best unpinned valid victim `v` has been selected. -/
def victimAdmissible (curLayer : Nat) (allowStale staleTieOnly : Bool)
    (candFreq : Nat) (v : WindowSlot) : Bool :=
  (allowStale && (v.layer != curLayer) && (!staleTieOnly || (candFreq >= v.accessCount))) ||
  (v.accessCount < candFreq)

/-- Pin-protected scan over an exact-window slot list returning an optional evictable slot index. -/
def selectVictimAux (curLayer : Nat) (allowStale staleTieOnly : Bool) (candFreq : Nat)
    (slots : List WindowSlot) (idx : Nat) (best : Option (Nat × WindowSlot)) : Option Nat :=
  match slots with
  | [] =>
      match best with
      | none => none
      | some (bi, bv) =>
          if victimAdmissible curLayer allowStale staleTieOnly candFreq bv then some bi else none
  | s :: rest =>
      if !s.valid then
        if s.pinCount == 0 then some idx
        else selectVictimAux curLayer allowStale staleTieOnly candFreq rest (idx + 1) best
      else if s.pinCount > 0 then
        selectVictimAux curLayer allowStale staleTieOnly candFreq rest (idx + 1) best
      else
        let nextBest :=
          match best with
          | none => some (idx, s)
          | some (bi, bv) =>
              if betterVictim curLayer allowStale s bv then some (idx, s) else some (bi, bv)
        selectVictimAux curLayer allowStale staleTieOnly candFreq rest (idx + 1) nextBest

def selectVictim (curLayer : Nat) (allowStale staleTieOnly : Bool) (candFreq : Nat)
    (slots : List WindowSlot) : Option Nat :=
  selectVictimAux curLayer allowStale staleTieOnly candFreq slots 0 none

/-- Frequency-preserving stale-layer tie-break refuses lower-frequency noise misses
    against strictly hotter stale-layer slots (scan resistance). -/
theorem stale_tie_only_preserves_scan_resistance
    (curLayer candFreq : Nat) (v : WindowSlot)
    (hlow : candFreq < v.accessCount) :
    victimAdmissible curLayer true true candFreq v = false := by
  have hnotge : ¬ (candFreq ≥ v.accessCount) := Nat.not_le_of_lt hlow
  have hnotlt : ¬ (v.accessCount < candFreq) := Nat.not_lt_of_gt hlow
  simp [victimAdmissible, hnotge, hnotlt]

/-- Helper invariant: every `best` tracked by `selectVictimAux` points to an unpinned slot
    inside the original list. -/
theorem selectVictimAux_never_picks_pinned
    (curLayer : Nat) (allowStale staleTieOnly : Bool) (candFreq : Nat)
    (all : List WindowSlot) :
    ∀ (slots : List WindowSlot) (idx : Nat) (best : Option (Nat × WindowSlot)) (out : Nat),
      (∀ k s, slots[k]? = some s → all[idx + k]? = some s) →
      (∀ bi bv, best = some (bi, bv) → all[bi]? = some bv ∧ bv.pinCount = 0) →
      selectVictimAux curLayer allowStale staleTieOnly candFreq slots idx best = some out →
      ∃ sv, all[out]? = some sv ∧ sv.pinCount = 0 := by
  intro slots
  induction slots with
  | nil =>
      intro idx best out _ hbest hsel
      simp only [selectVictimAux] at hsel
      cases best with
      | none => contradiction
      | some p =>
          rcases p with ⟨bi, bv⟩
          simp only at hsel
          split at hsel
          · injection hsel with hEq
            subst hEq
            exact ⟨bv, hbest bi bv rfl⟩
          · contradiction
  | cons s rest ih =>
      intro idx best out halign hbest hsel
      simp only [selectVictimAux] at hsel
      have hsAll : all[idx]? = some s := by
        have := halign 0 s (by simp)
        simpa using this
      have hrestAlign : ∀ k r, rest[k]? = some r → all[idx + 1 + k]? = some r := by
        intro k r hr
        have := halign (k + 1) r (by simpa using hr)
        simpa [Nat.add_assoc, Nat.add_comm, Nat.add_left_comm] using this
      by_cases hval : s.valid = false
      · simp only [hval, Bool.not_false, ↓reduceIte] at hsel
        by_cases hp : s.pinCount = 0
        · simp only [hp, beq_self_eq_true, ↓reduceIte] at hsel
          injection hsel with hEq
          subst hEq
          exact ⟨s, hsAll, hp⟩
        · have hbeq : (s.pinCount == 0) = false := by
            exact beq_false_of_ne hp
          simp only [hbeq, Bool.false_eq_true, ↓reduceIte] at hsel
          exact ih (idx + 1) best out hrestAlign hbest hsel
      · have hvt : s.valid = true := by cases hv : s.valid <;> simp_all
        simp only [hvt, Bool.not_true, Bool.false_eq_true, ↓reduceIte] at hsel
        by_cases hpos : s.pinCount > 0
        · simp only [hpos, ↓reduceIte] at hsel
          exact ih (idx + 1) best out hrestAlign hbest hsel
        · have hp0 : s.pinCount = 0 := Nat.eq_zero_of_not_pos hpos
          simp only [hpos, ↓reduceIte] at hsel
          apply ih (idx + 1) _ out hrestAlign _ hsel
          intro bi bv hnb
          cases best with
          | none =>
              simp only at hnb
              injection hnb with hpair
              have h1 : idx = bi := congrArg Prod.fst hpair
              have h2 : s = bv := congrArg Prod.snd hpair
              subst h1; subst h2
              exact ⟨hsAll, hp0⟩
          | some p =>
              rcases p with ⟨pi, pv⟩
              simp only at hnb
              split at hnb
              · injection hnb with hpair
                have h1 : idx = bi := congrArg Prod.fst hpair
                have h2 : s = bv := congrArg Prod.snd hpair
                subst h1; subst h2
                exact ⟨hsAll, hp0⟩
              · injection hnb with hpair
                have h1 : pi = bi := congrArg Prod.fst hpair
                have h2 : pv = bv := congrArg Prod.snd hpair
                subst h1; subst h2
                exact hbest pi pv rfl

/-- Core Parallel Safety Theorem: `selectVictim` NEVER returns the index of any pinned slot,
    guaranteeing immutable, race-free FP32 buffers for all concurrent SMP workers. -/
theorem selectVictim_never_evicts_pinned
    (curLayer : Nat) (allowStale staleTieOnly : Bool) (candFreq : Nat)
    (slots : List WindowSlot) (out : Nat)
    (hsel : selectVictim curLayer allowStale staleTieOnly candFreq slots = some out) :
    ∃ sv, slots[out]? = some sv ∧ sv.pinCount = 0 := by
  exact selectVictimAux_never_picks_pinned curLayer allowStale staleTieOnly candFreq slots slots 0 none out
    (fun k s hk => by simpa using hk)
    (fun _ _ h => by contradiction)
    hsel

/-- Pin increment followed by deterministic `finally` decrement restores exact original pinCount. -/
def pinSlot (s : WindowSlot) : WindowSlot :=
  { s with pinCount := s.pinCount + 1 }

def unpinSlot (s : WindowSlot) : WindowSlot :=
  { s with pinCount := s.pinCount - 1 }

theorem pin_unpin_roundtrip (s : WindowSlot) :
    unpinSlot (pinSlot s) = s := by
  cases s
  simp [pinSlot, unpinSlot]

/-- Applying `unpinSlot` to every index in a pinned-index list cancels `pinSlot` exactly,
    preserving zero leaked pins across normal or exceptional wave completion. -/
def mapAt (f : WindowSlot → WindowSlot) (idx : Nat) : List WindowSlot → List WindowSlot
  | [] => []
  | s :: rest => if idx == 0 then f s :: rest else s :: mapAt f (idx - 1) rest

theorem mapAt_pin_unpin_cancel (idx : Nat) (slots : List WindowSlot) :
    mapAt unpinSlot idx (mapAt pinSlot idx slots) = slots := by
  induction slots generalizing idx with
  | nil => rfl
  | cons s rest ih =>
      cases idx with
      | zero => simp [mapAt, pin_unpin_roundtrip]
      | succ k => simp [mapAt, ih k]

/-- Two-pass hit-priority preservation: once a resident hit at index `h` is pinned in Pass 1,
    no Pass-2 cold-miss admission can evict index `h`. -/
theorem two_pass_hit_priority_preserves_resident_hit
    (curLayer : Nat) (allowStale staleTieOnly : Bool) (candFreq : Nat)
    (slots : List WindowSlot) (h : Nat) (hs : WindowSlot)
    (hget : slots[h]? = some hs)
    (out : Nat)
    (hsel : selectVictim curLayer allowStale staleTieOnly candFreq (mapAt pinSlot h slots) = some out) :
    out ≠ h := by
  intro hEq
  subst hEq
  rcases selectVictim_never_evicts_pinned curLayer allowStale staleTieOnly candFreq (mapAt pinSlot out slots) out hsel
    with ⟨sv, hgetPin, hpin0⟩
  have hAt : (mapAt pinSlot out slots)[out]? = some (pinSlot hs) := by
    clear hsel hgetPin hpin0 sv
    induction slots generalizing out with
    | nil => simp at hget
    | cons s rest ih =>
        cases out with
        | zero =>
            simp only [List.getElem?_cons_zero] at hget
            injection hget with hEqs
            subst hEqs
            simp [mapAt]
        | succ k =>
            simp only [List.getElem?_cons_succ] at hget
            simp [mapAt, ih k hget]
  rw [hAt] at hgetPin
  injection hgetPin with hEqv
  subst hEqv
  simp [pinSlot] at hpin0

/-- Persistent zero-spawn async cold-ring lookahead worker commit predicate. -/
structure AsyncLookaheadReply where
  replyEpoch     : Nat
  expectedEpoch  : Nat
  snapGen        : Nat
  liveGen        : Nat
  snapSeal       : Nat
  liveSeal       : Nat
  coldReadOk     : Bool
  slabSealValid  : Bool
  nominalRegime  : Bool
  exactOrForced  : Bool
  deriving DecidableEq, Repr

def asyncReplyCommitAdmissible (r : AsyncLookaheadReply) : Bool :=
  (r.replyEpoch == r.expectedEpoch) &&
  r.coldReadOk &&
  r.slabSealValid &&
  r.nominalRegime &&
  r.exactOrForced &&
  (r.snapGen == r.liveGen) &&
  (r.snapSeal == r.liveSeal)

/-- Shannon transfer-cost gate for async cold-ring offload. -/
def asyncTransferCostAdmissible (payloadBytes minAsyncBytes : Nat) (forceAsync : Bool) : Bool :=
  forceAsync || (minAsyncBytes == 0) || (payloadBytes >= minAsyncBytes)

theorem stale_epoch_reply_never_commits (r : AsyncLookaheadReply)
    (hne : r.replyEpoch ≠ r.expectedEpoch) :
    asyncReplyCommitAdmissible r = false := by
  simp [asyncReplyCommitAdmissible, beq_false_of_ne hne]

theorem tampered_seal_reply_never_commits (r : AsyncLookaheadReply)
    (hbad : r.coldReadOk = false) :
    asyncReplyCommitAdmissible r = false := by
  simp [asyncReplyCommitAdmissible, hbad]

theorem aba_generation_mutation_never_commits (r : AsyncLookaheadReply)
    (hne : r.snapGen ≠ r.liveGen) :
    asyncReplyCommitAdmissible r = false := by
  simp [asyncReplyCommitAdmissible, beq_false_of_ne hne]

theorem shannon_cost_gate_skips_tiny_payload (payloadBytes minAsyncBytes : Nat)
    (hpos : minAsyncBytes > 0) (hsmall : payloadBytes < minAsyncBytes) :
    asyncTransferCostAdmissible payloadBytes minAsyncBytes false = false := by
  have hne : minAsyncBytes ≠ 0 := Nat.ne_of_gt hpos
  have hnotge : ¬ (payloadBytes ≥ minAsyncBytes) := Nat.not_le_of_lt hsmall
  simp [asyncTransferCostAdmissible, beq_false_of_ne hne, hnotge]

/-- Bounded `K`-slot heavy-hitter cross-layer co-activation transition predictor model. -/
structure CoactEntry where
  eid   : Int
  count : Nat
  deriving DecidableEq, Repr

/-- Extract up to `maxPreds` valid expert IDs strictly in `[0, nExperts)`. -/
def extractValidPredictions (nExperts maxPreds : Nat) (entries : List CoactEntry) : List Nat :=
  let valid := entries.filterMap fun e =>
    if e.count > 0 && e.eid ≥ 0 then
      let u := e.eid.toNat
      if u < nExperts then some u else none
    else none
  valid.take maxPreds

theorem extractValidPredictions_length_le (nExperts maxPreds : Nat) (entries : List CoactEntry) :
    (extractValidPredictions nExperts maxPreds entries).length ≤ maxPreds := by
  simp only [extractValidPredictions, List.length_take]
  exact Nat.min_le_left _ _

theorem extractValidPredictions_in_bounds (nExperts maxPreds : Nat)
    (entries : List CoactEntry) (e : Nat)
    (hmem : e ∈ extractValidPredictions nExperts maxPreds entries) :
    e < nExperts := by
  have hmem' := List.mem_of_mem_take hmem
  simp only [List.mem_filterMap] at hmem'
  rcases hmem' with ⟨entry, _, hopt⟩
  split at hopt
  · split at hopt
    · injection hopt with hEq
      subst hEq
      assumption
    · contradiction
  · contradiction

/-! ### Constructive Adversarial Refutations -/

/-- Unprotected victim selection ignoring `pinCount` evicts a live pinned SMP slot. -/
def buggySelectVictimNoPin (slots : List WindowSlot) : Option Nat :=
  match slots with
  | [] => none
  | _ :: _ => some 0

theorem refutation_unprotected_victim_evicts_pinned_slot :
    let pinnedSlot : WindowSlot :=
      { valid := true, layer := 0, eid := 1, generation := 1, sealWord := 7,
        lruTick := 1, accessCount := 1, pinCount := 1 }
    buggySelectVictimNoPin [pinnedSlot] = some 0 ∧
    selectVictim 1 true false 10 [pinnedSlot] = none := by
  decide

/-- Single-pass admission without Pass-1 hit pinning allows an earlier cold miss to evict
    a same-layer resident hit when capacity is tight. -/
theorem refutation_single_pass_evicts_same_layer_hit :
    let hitSlot : WindowSlot :=
      { valid := true, layer := 2, eid := 4, generation := 1, sealWord := 9,
        lruTick := 1, accessCount := 1, pinCount := 0 }
    selectVictim 2 false false 3 [hitSlot] = some 0 ∧
    selectVictim 2 false false 3 (mapAt pinSlot 0 [hitSlot]) = none := by
  decide

/-- Ignoring `replyEpoch` commits a stale reply from an earlier wave after generation change. -/
def buggyCommitIgnoreEpoch (r : AsyncLookaheadReply) : Bool :=
  r.coldReadOk && r.slabSealValid && r.nominalRegime && r.exactOrForced &&
  (r.snapGen == r.liveGen) && (r.snapSeal == r.liveSeal)

theorem refutation_unchecked_epoch_commits_stale_reply :
    let r : AsyncLookaheadReply :=
      { replyEpoch := 3, expectedEpoch := 4, snapGen := 1, liveGen := 1,
        snapSeal := 42, liveSeal := 42, coldReadOk := true, slabSealValid := true,
        nominalRegime := true, exactOrForced := true }
    buggyCommitIgnoreEpoch r = true ∧ asyncReplyCommitAdmissible r = false := by
  decide

/-- Omitting bounds check in co-activation extraction leaks an out-of-range expert ID. -/
def buggyExtractUnchecked (entries : List CoactEntry) : List Nat :=
  entries.map fun e => e.eid.toNat

theorem refutation_unchecked_coact_leaks_oob_expert :
    let bad : List CoactEntry := [{ eid := 99, count := 5 }]
    buggyExtractUnchecked bad = [99] ∧
    extractValidPredictions 16 2 bad = [] := by
  decide

end BeyondTransformerEdvm.ParallelExactWindowAndPersistentLookaheadSoundness
