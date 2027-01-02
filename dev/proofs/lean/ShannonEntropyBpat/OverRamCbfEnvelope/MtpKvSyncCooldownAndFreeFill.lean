-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 3/3 of `OverRamCbfEnvelopeAndSingleWavePrefillLaw`:
--   11. Exact Multi-Bonus MTP KV Closure & Zero-Hole Multi-Chunk Prompt Sync (`SMH-3a/3b`)
--   12. Zero-CB Cooldown Hidden-State Stash, Canary Catchup & Disjoint Premount (`SMH-4a/4b`)
--   13. Compressor-Guarded Overlay Credit & Mid-Decode Free-Slot Persistence (`SMH-6a`, `SMH-6c`, `SMH-10b`)

import ShannonEntropyBpat.OverRamCbfEnvelope.DirectNocacheGroupedGemmAndTier2Ring

namespace Kontinuum.ShannonEntropyBpat.OverRamCbfEnvelopeAndSingleWavePrefillLaw

-- ============================================================================
-- 11. Exact Multi-Bonus MTP KV Closure, Zero-Hole Multi-Chunk Prompt Sync,
--     and Split-Ind `M = 4` Tile-Quantum Width Unlock (`SMH-3a/3b/3c`)
-- ============================================================================

/-- `SMH-3a`: Exact multi-bonus batched `blk.N` KV sync count when an MTP wave
    with `dr > 0` drafts accepts `nAcc > dr` tokens (e.g. `Streaming-AST` spine-tail
    extension along a contiguous linear chain `lastSlot + 1 = nAcc`). -/
def mtpAdvanceBonusCount (nAcc lastDrafted lastSlot : Nat) : Nat :=
  if lastDrafted > 0 && nAcc > lastDrafted && nAcc >= 2 then
    let extra := nAcc - lastDrafted
    if lastSlot + 1 = nAcc then extra
    else if extra = 1 then 1
    else 0
  else 0

theorem smh3a_multi_bonus_preserves_kv_alignment_for_all_linear_accepts
    (basePos dr nAcc : Nat)
    (hDr : dr > 0) (hAcc : nAcc >= 1) :
    let mainPos0 := basePos + 1
    let mainPos1 := mainPos0 + nAcc
    let keep := min nAcc dr
    let bonus := mtpAdvanceBonusCount nAcc dr (nAcc - 1)
    let basePos1 := basePos + keep + bonus
    basePos1 + 1 = mainPos1 := by
  dsimp only [mtpAdvanceBonusCount]
  by_cases hGt : nAcc > dr
  · have hGe2 : nAcc >= 2 := by omega
    have hSlot : nAcc - 1 + 1 = nAcc := by omega
    have hCond : (decide (dr > 0) && decide (nAcc > dr) && decide (nAcc >= 2)) = true := by
      simp [hDr, hGt, hGe2]
    simp only [hCond, ↓reduceIte, hSlot]
    omega
  · have hCond : (decide (dr > 0) && decide (nAcc > dr) && decide (nAcc >= 2)) = false := by
      simp [hGt]
    simp only [hCond, Bool.false_eq_true, ↓reduceIte]
    omega

theorem ce_single_bonus_desyncs_spine_tail_extension :
    let basePos := 100
    let dr := 2
    let nAcc := 4
    let mainPos1 := (basePos + 1) + nAcc
    let singleBonusBase1 := basePos + min nAcc dr + 1
    let multiBonusBase1 := basePos + min nAcc dr + mtpAdvanceBonusCount nAcc dr (nAcc - 1)
    singleBonusBase1 + 1 ≠ mainPos1 ∧ multiBonusBase1 + 1 = mainPos1 := by
  decide

/-- `SMH-3b`: Per-chunk uncompacted `blk.N` prompt KV sync count for chunk `[c0, c0 + cb)`
    within an `n`-token prompt (`tot = n - 1` prefilled tokens, `mainPos = n - 1`). -/
def mtpChunkSyncCount (n c0 cb : Nat) : Nat :=
  if n >= 2 && c0 < n - 1 then min cb ((n - 2) - c0) else 0

theorem smh3b_per_chunk_uncompacted_sync_eliminates_kv_holes
    (n c0 cb : Nat) (hN : n >= 2) (hCb : cb >= 1) (hEnd : c0 + cb <= n - 1) :
    let mc := mtpChunkSyncCount n c0 cb
    (c0 + cb < n - 1 → mc = cb ∧ c0 + mc = c0 + cb) ∧
    (c0 + cb = n - 1 → c0 + mc + 1 = n - 1) := by
  unfold mtpChunkSyncCount
  have hC0 : c0 < n - 1 := by omega
  simp only [decide_eq_true hN, decide_eq_true hC0, Bool.and_self, ↓reduceIte]
  exact ⟨fun _ => by omega, fun _ => by omega⟩

theorem ce_tail_only_sync_leaves_3606_zero_kv_holes_on_4k :
    let n := 3864
    let tailCap := 256
    let tailSyncedStart := (n - 2) - tailCap
    let zeroKvHoles := tailSyncedStart
    let chunk0Mc := mtpChunkSyncCount n 0 512
    let finalChunkMc := mtpChunkSyncCount n 3584 279
    zeroKvHoles = 3606 ∧
    chunk0Mc = 512 ∧
    3584 + finalChunkMc + 1 = n - 1 := by
  decide

#print axioms smh3a_multi_bonus_preserves_kv_alignment_for_all_linear_accepts
#print axioms ce_single_bonus_desyncs_spine_tail_extension
#print axioms smh3b_per_chunk_uncompacted_sync_eliminates_kv_holes
#print axioms ce_tail_only_sync_leaves_3606_zero_kv_holes_on_4k

-- ============================================================================
-- 12. Zero-CB Cooldown Hidden-State Stash & Batched Canary Catchup (`SMH-4a`)
--     and Overlap-Free Topic-Sediment Premount Completeness (`SMH-4b`)
-- ============================================================================

/-- `SMH-4a`: Next contiguous cooldown stash length after CPU-only UMA hidden-state
    copy (`0` GPU CBs during cooldown). Fails closed to `0` on any gap or overflow. -/
def mtpCooldownStashNextLen (bp mp cdStart cdLen cap : Nat) : Nat :=
  if cap = 0 then 0
  else if cdLen = 0 then
    if bp + 1 = mp then 1 else 0
  else if cdStart = bp && bp + cdLen + 1 = mp && cdLen < cap then
    cdLen + 1
  else 0

/-- `SMH-4a`: Batched canary catchup admissibility once cooldown expires (`skipRem = 0`). -/
def mtpCooldownCatchupAdmissible (bp mp cdStart cdLen maxSeq : Nat) : Bool :=
  decide (cdLen >= 1) &&
  decide (cdStart = bp) &&
  decide (bp + cdLen + 1 = mp) &&
  decide (mp < maxSeq)

/-- `SMH-4a`: Exact inductive closure over `k` cooldown `B = 1` waves (`1 <= k <= cap`):
    (1) `0` `blk.N` GPU CBs execute during cooldown;
    (2) stashing each `(h, tok)` advances `cdLen = k` contiguously while `mainPos = bp + 1 + k`;
    (3) on canary wake, one batched catchup (`cb <= 64`) advances `bp' = bp + k` and restores
        exact `bp' + 1 = mainPos` (`0` permanent post-cooldown KV desync!). -/
theorem smh4a_cooldown_stash_catchup_restores_exact_kv_alignment
    (bp k cap maxSeq : Nat)
    (hK : 1 <= k) (hSeq : bp + k + 1 < maxSeq) :
    let mp := bp + 1 + k
    mtpCooldownCatchupAdmissible bp mp bp k maxSeq = true ∧
    (bp + k) + 1 = mp ∧
    (k < cap → mtpCooldownStashNextLen bp mp bp k cap = k + 1) := by
  dsimp only
  have hAdm : mtpCooldownCatchupAdmissible bp (bp + 1 + k) bp k maxSeq = true := by
    unfold mtpCooldownCatchupAdmissible
    simp only [Bool.and_eq_true, decide_eq_true_eq]
    exact ⟨⟨⟨hK, trivial⟩, by omega⟩, by omega⟩
  refine ⟨hAdm, by omega, ?_⟩
  intro hLt
  unfold mtpCooldownStashNextLen
  have hCapNe : ¬ (cap = 0) := by omega
  have hKNe : ¬ (k = 0) := by omega
  have hEq : bp + k + 1 = bp + 1 + k := by omega
  simp [hCapNe, hKNe, hEq, hLt]

/-- Counterexample (`4K+80` silicon trace): skipping `sync-b1-pre!` for `k = 16` cooldown
    waves without stashing leaves `bp + 1 ≠ mp` (`3863 + 1 ≠ 3880`) permanently after cooldown
    expires (`34` subsequent waves stuck in `B = 1`), whereas `SMH-4a` catchup restores exact
    `3879 + 1 = 3880` in `1` batched CB (`ceil(16/64) = 1`) with `0` GPU CBs during cooldown. -/
theorem ce_unstashed_cooldown_permanently_desyncs_mtp_kv :
    let bp := 3863
    let k := 16
    let mp := bp + 1 + k
    bp + 1 ≠ mp ∧
    mtpCooldownCatchupAdmissible bp mp bp k 8192 = true ∧
    (bp + k) + 1 = mp ∧
    (k + 63) / 64 = 1 := by
  decide

/-- `SMH-4b`: Overlap-free `nd13` topic-sediment candidate extraction fills strictly
    more authorized free slots than naive `want + 16` extraction whenever resident
    Base-Core overlap `hot0 > 16` (e.g. `nd11` `hot0 = 22`, `cap = 81`, `want = 43`). -/
def naiveOverlapPremountFills (want hot0 extraPad : Nat) : Nat :=
  min want ((want + extraPad) - hot0)

def disjointFilteredPremountFills (want nonResAvail : Nat) : Nat :=
  min want nonResAvail

theorem smh4b_disjoint_premount_strictly_dominates_overlap_padding
    (want hot0 extraPad nonResAvail : Nat)
    (hOverlap : hot0 > extraPad)
    (hWant : want > 0)
    (hAvail : nonResAvail >= want) :
    naiveOverlapPremountFills want hot0 extraPad <
      disjointFilteredPremountFills want nonResAvail ∧
    disjointFilteredPremountFills want nonResAvail = want := by
  unfold naiveOverlapPremountFills disjointFilteredPremountFills
  omega

theorem ce_nd11_22_overlap_loses_slots_without_resident_filter :
    naiveOverlapPremountFills 43 22 16 = 37 ∧
    disjointFilteredPremountFills 43 180 = 43 ∧
    43 - 37 = 6 := by
  decide

/-- `SMH-4a-fix`: Exact `sync-b1-pre` dispatch action when a non-MTP `B = 1` wave executes
    (including the final cooldown wave where `skipRem: 1 -> 0` before `sync-b1-pre` runs).
    When a contiguous cooldown stash is already pending (`cdLen >= 1`), extends the stash
    (`0` GPU CBs) instead of clearing it, preventing permanent post-cooldown KV desync! -/
inductive MtpSyncB1PreAction where
  | syncAligned
  | appendStash
  | clearDesync
  deriving DecidableEq, Repr

def mtpSyncB1PreAction (bp mp dr cdStart cdLen cap : Nat) : MtpSyncB1PreAction :=
  if cdLen >= 1 then
    if dr = 0 && mtpCooldownStashNextLen bp mp cdStart cdLen cap > 0 then
      .appendStash
    else
      .clearDesync
  else if dr = 0 && bp + 1 = mp then
    .syncAligned
  else
    .clearDesync

theorem smh4a_final_cooldown_wave_preserves_contiguous_stash
    (bp k cap maxSeq : Nat)
    (hK : 1 <= k) (hCap : k < cap) (hSeq : bp + k + 2 < maxSeq) :
    let mpLast := bp + 1 + k
    let mpWake := bp + 1 + (k + 1)
    mtpSyncB1PreAction bp mpLast 0 bp k cap = .appendStash ∧
    mtpCooldownStashNextLen bp mpLast bp k cap = k + 1 ∧
    mtpCooldownCatchupAdmissible bp mpWake bp (k + 1) maxSeq = true := by
  dsimp only
  have hCapNe : ¬ (cap = 0) := by omega
  have hKNe : ¬ (k = 0) := by omega
  have hEq : bp + k + 1 = bp + 1 + k := by omega
  have hNext : mtpCooldownStashNextLen bp (bp + 1 + k) bp k cap = k + 1 := by
    unfold mtpCooldownStashNextLen
    simp [hCapNe, hKNe, hEq, hCap]
  have hAct : mtpSyncB1PreAction bp (bp + 1 + k) 0 bp k cap = .appendStash := by
    unfold mtpSyncB1PreAction
    have hPos : k + 1 > 0 := by omega
    simp [hK, hNext, hPos]
  have hAdm : mtpCooldownCatchupAdmissible bp (bp + 1 + (k + 1)) bp (k + 1) maxSeq = true := by
    unfold mtpCooldownCatchupAdmissible
    simp only [Bool.and_eq_true, decide_eq_true_eq]
    exact ⟨⟨⟨by omega, trivial⟩, by omega⟩, by omega⟩
  exact ⟨hAct, hNext, hAdm⟩

theorem ce_clearing_stash_on_last_cooldown_wave_destroys_15_states :
    let bp := 3863
    let k := 15
    let mpLast := bp + 1 + k
    let mpWake := bp + 1 + 16
    mtpSyncB1PreAction bp mpLast 0 bp k 128 = .appendStash ∧
    mtpCooldownCatchupAdmissible bp mpWake bp 0 8192 = false ∧
    mtpCooldownCatchupAdmissible bp mpWake bp 16 8192 = true := by
  decide

#print axioms smh4a_cooldown_stash_catchup_restores_exact_kv_alignment
#print axioms ce_unstashed_cooldown_permanently_desyncs_mtp_kv
#print axioms smh4a_final_cooldown_wave_preserves_contiguous_stash
#print axioms ce_clearing_stash_on_last_cooldown_wave_destroys_15_states
#print axioms smh4b_disjoint_premount_strictly_dominates_overlap_padding
#print axioms ce_nd11_22_overlap_loses_slots_without_resident_filter

-- ============================================================================
-- 13. Bounded Compressor-Guarded Overlay Credit & Persistence-Gated Mid-Decode
--     Free-Slot Admission (`SMH-6a`, `SMH-6c`)
-- ============================================================================

/-- `SMH-6a`: Bounded (`<= 512 MiB`) calm-compressor companion overlay credit for
    THIS process's already-mounted Metal overlay (`overlayMib`) that `ps -o rss=`
    omits while `memory_pressure -Q` deducts it in `328 MiB` integer-percent steps.
    Fails closed to `0` whenever compressor or swap usage exceeds `12.5%` of RAM,
    or under any kernel pressure, active swapout, or non-direct path. -/
def directNocacheOverlayCreditMib
    (overlayMib compMib swapUsedMib totalRamMib press swp : Nat) (directNocache : Bool) : Nat :=
  if directNocache && press = 0 && swp = 0 && totalRamMib > 0 &&
     compMib * 8 <= totalRamMib && swapUsedMib * 8 <= totalRamMib then
    min 512 overlayMib
  else
    0

def directNocacheSessionCreditWithOverlayMib
    (baseMib selfRssMib overlayMib compMib swapUsedMib totalRamMib press swp : Nat)
    (directNocache : Bool) : Nat :=
  let ovlCred := directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache
  directNocacheSessionCreditMib baseMib (max selfRssMib (baseMib + ovlCred)) press swp directNocache

theorem smh6a_overlay_credit_preserves_or_cbf3_and_fails_closed
    (baseMib selfRssMib overlayMib compMib swapUsedMib totalRamMib press swp : Nat)
    (directNocache : Bool) :
    directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache <= 512 ∧
    directNocacheSessionCreditWithOverlayMib baseMib selfRssMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache <=
      baseMib + 1536 ∧
    ((press > 0 ∨ swp > 0 ∨ directNocache = false) →
      directNocacheSessionCreditWithOverlayMib baseMib selfRssMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache = baseMib) ∧
    ((compMib * 8 > totalRamMib ∨ swapUsedMib * 8 > totalRamMib) →
      directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache = 0) := by
  have hOvlLe : directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache <= 512 := by
    unfold directNocacheOverlayCreditMib
    split <;> omega
  have hOvlFail : (compMib * 8 > totalRamMib ∨ swapUsedMib * 8 > totalRamMib) →
      directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache = 0 := by
    intro hHot
    unfold directNocacheOverlayCreditMib
    have hF : (directNocache && decide (press = 0) && decide (swp = 0) && decide (totalRamMib > 0) &&
        decide (compMib * 8 <= totalRamMib) && decide (swapUsedMib * 8 <= totalRamMib)) = false := by
      rcases hHot with hC | hS
      · have hNC : decide (compMib * 8 <= totalRamMib) = false := by simp [Nat.not_le.mpr hC]
        simp [hNC]
      · have hNS : decide (swapUsedMib * 8 <= totalRamMib) = false := by simp [Nat.not_le.mpr hS]
        simp [hNS]
    simp [hF]
  unfold directNocacheSessionCreditWithOverlayMib
  dsimp only
  have h := or_cbf3_self_rss_credit_bounded_and_fail_closed
              baseMib (max selfRssMib (baseMib + directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache))
              press swp directNocache
  exact ⟨hOvlLe, h.2.1, h.2.2, hOvlFail⟩

theorem ce_cpu_only_rss_drops_32gb_budget_at_27pct_kfree :
    let baseMib := 4284
    let cpuRss := 4448
    let overlayMib := 1330
    let kAvail27 := 8847
    let reserve := 4070
    let ehcap := overramSafeHcapMib 21300 true
    let credCpu := directNocacheSessionCreditMib baseMib cpuRss 0 0 true
    let credClean := directNocacheSessionCreditWithOverlayMib baseMib cpuRss overlayMib 2000 1000 32768 0 0 true
    let credHotSwap := directNocacheSessionCreditWithOverlayMib baseMib cpuRss overlayMib 2800 8126 32768 0 0 true
    min ehcap (kAvail27 + credCpu - reserve) = 9225 ∧
    min ehcap (kAvail27 + credClean - reserve) = 9573 ∧
    credHotSwap = credCpu ∧
    credClean <= baseMib + 1536 := by
  decide

/-- `SMH-6c`: Persistence-gated mid-decode Tier-1 free-slot admission when GPU-direct
    Tier-2 is active (`t2DirectReady = true`): once Tier-1 reaches warm residency
    (`liveN * 2 >= cap`), 1-shot cold outliers (`wtc <= 1`) ride `0.6 ms` `F_NOCACHE`
    Tier-2 direct (`0` IOMMU page faults, `0` Tier-1 pollution, `la-spec` active),
    while recurring experts (`wtc >= 2`) cleanly claim free dynamic Tier-1 slots. -/
def midDecodeFreeFillAdmissible
    (t2DirectReady isPrefill : Bool) (liveN cap wtc : Nat) : Bool :=
  if isPrefill || !t2DirectReady || decide (liveN * 2 < cap) then true
  else decide (wtc >= 2)

theorem smh6c_warm_t2_direct_blocks_oneshot_pollution
    (liveN cap wtc : Nat)
    (hWarm : liveN * 2 >= cap)
    (hOnce : wtc <= 1) :
    midDecodeFreeFillAdmissible true false liveN cap wtc = false := by
  unfold midDecodeFreeFillAdmissible
  have hNotCold : ¬ (liveN * 2 < cap) := by omega
  have hNotRec : ¬ (wtc >= 2) := by omega
  simp [hNotCold, hNotRec]

theorem smh6c_recurring_or_cold_pool_admits_free_fill
    (t2DirectReady isPrefill : Bool) (liveN cap wtc : Nat)
    (hOk : isPrefill = true ∨ t2DirectReady = false ∨ liveN * 2 < cap ∨ wtc >= 2) :
    midDecodeFreeFillAdmissible t2DirectReady isPrefill liveN cap wtc = true := by
  unfold midDecodeFreeFillAdmissible
  rcases hOk with hP | hT | hC | hR
  · simp [hP]
  · simp [hT]
  · simp [hC]
  · by_cases hGate : (isPrefill || !t2DirectReady || decide (liveN * 2 < cap)) = true
    · simp [hGate]
    · simp [hGate, hR]

theorem ce_unconditional_free_fill_pollutes_tier1_with_oneshot_outliers :
    midDecodeFreeFillAdmissible true false 50 81 1 = false ∧
    midDecodeFreeFillAdmissible true false 50 81 2 = true ∧
    midDecodeFreeFillAdmissible true false 22 81 1 = true := by
  decide

/-- Pure prefill active free-fill gate (`slab-prefill-active-free-fill-admissible?`). -/
def slabPrefillActiveFreeFillAdmissible
    (isPrefill : Bool) (rawHits liveN cap reserveSlots layerFills maxFills : Nat) : Bool :=
  if isPrefill then
    decide (2 ≤ rawHits) && decide (liveN + reserveSlots < cap) && decide (layerFills < maxFills)
  else
    decide (liveN < cap) && decide (layerFills < maxFills)

/-- Pure active-wave free-fill gate (`slab-active-wave-free-fill-admissible?`). -/
def slabActiveWaveFreeFillAdmissible
    (isPrefill : Bool) (liveN cap layerFills maxFills : Nat) : Bool :=
  !isPrefill && decide (liveN < cap) && decide (layerFills < maxFills)

/-- Strict mutually-exclusive free-fill router (`slab-free-fill-route-admissible?`):
    dispatches `isPrefill = true` exclusively to the prefill hit-density gate and
    `isPrefill = false` exclusively to `midDecodeFreeFillAdmissible && activeWaveGate`,
    so the prefill helper's decode fallback can NEVER short-circuit `SMH-6c`! -/
def slabFreeFillRouteAdmissible
    (isPrefill t2DirectReady : Bool)
    (rawHits liveN cap reserveSlots layerFills maxFills wtc : Nat) : Bool :=
  if isPrefill then
    slabPrefillActiveFreeFillAdmissible true rawHits liveN cap reserveSlots layerFills maxFills
  else
    midDecodeFreeFillAdmissible t2DirectReady false liveN cap wtc &&
    slabActiveWaveFreeFillAdmissible false liveN cap layerFills maxFills

theorem smh10b_decode_route_strictly_enforces_mid_decode_persistence
    (rawHits liveN cap reserveSlots layerFills maxFills wtc : Nat)
    (hWarm : liveN * 2 >= cap) (hOnce : wtc <= 1) :
    slabFreeFillRouteAdmissible false true rawHits liveN cap reserveSlots layerFills maxFills wtc = false := by
  unfold slabFreeFillRouteAdmissible
  rw [smh6c_warm_t2_direct_blocks_oneshot_pollution liveN cap wtc hWarm hOnce]
  rfl

theorem smh10b_prefill_route_preserves_prefill_gate
    (t2DirectReady : Bool) (rawHits liveN cap reserveSlots layerFills maxFills wtc : Nat) :
    slabFreeFillRouteAdmissible true t2DirectReady rawHits liveN cap reserveSlots layerFills maxFills wtc =
      slabPrefillActiveFreeFillAdmissible true rawHits liveN cap reserveSlots layerFills maxFills := by
  rfl

/-- Counterexample: combining the prefill helper and `SMH-6c` with `||` bypassed `SMH-6c`
    on every 1-shot decode miss (`wtc = 1`), triggering synchronous `MADV_WILLNEED` +
    GPU IOMMU stalls and polluting free Tier-1 slots; `slabFreeFillRouteAdmissible` blocks it. -/
theorem ce_disjunctive_or_bypasses_smh6c_on_oneshot_decode_miss :
    (slabPrefillActiveFreeFillAdmissible false 1 60 81 4 0 4 ||
     (midDecodeFreeFillAdmissible true false 60 81 1 &&
      slabActiveWaveFreeFillAdmissible false 60 81 0 4)) = true ∧
    slabFreeFillRouteAdmissible false true 1 60 81 4 0 4 1 = false ∧
    slabFreeFillRouteAdmissible false true 1 60 81 4 0 4 2 = true ∧
    slabFreeFillRouteAdmissible true true 2 60 81 4 0 16 1 = true := by
  decide

#print axioms smh6a_overlay_credit_preserves_or_cbf3_and_fails_closed
#print axioms ce_cpu_only_rss_drops_32gb_budget_at_27pct_kfree
#print axioms smh6c_warm_t2_direct_blocks_oneshot_pollution
#print axioms smh6c_recurring_or_cold_pool_admits_free_fill
#print axioms ce_unconditional_free_fill_pollutes_tier1_with_oneshot_outliers
#print axioms smh10b_decode_route_strictly_enforces_mid_decode_persistence
#print axioms smh10b_prefill_route_preserves_prefill_gate
#print axioms ce_disjunctive_or_bypasses_smh6c_on_oneshot_decode_miss

end Kontinuum.ShannonEntropyBpat.OverRamCbfEnvelopeAndSingleWavePrefillLaw
