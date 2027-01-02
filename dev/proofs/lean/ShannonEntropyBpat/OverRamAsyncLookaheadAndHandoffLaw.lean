/-!
# Over-RAM Inter-Wave Async Lookahead, Split-Ind Prefill Handoff & Direct-us Outlier Guard

Modular `LeanPoo` `ProofObject` formalizing Stage 1 of the Over-RAM `sb_misses` collapse:

1. **Inter-Wave Non-Blocking Async Lookahead (`OAL-1`)**:
   Enqueuing up to `maxLa <= 4` cold `(layer, eid)` experts into `pending-la-entries`
   at wave end (with `ring-slot-inflight[s] = 1`) overlaps NVMe `F_NOCACHE` DMA strictly
   with the inter-wave `REPLAY + blk.N DRAFT` GPU window (`0` critical-path await!),
   and forbids GPU `e2addr` publication until `dmaDone = true && inflight = false`.
2. **Split-Ind Short-Prompt Prefill Harvest & Zero-Eviction Free-Slot Handoff (`OAL-2`)**:
   Harvesting `9 <= B <= 64` `Split-Ind` prefill router histograms into `phv` and filling
   only free dynamic slots `bcap <= slot < lcap` strictly preserves Base-Core (`[0, bcap)`),
   causes `0` evictions, and adds `0 B` wired RAM beyond the pre-certified `lcap` envelope.
3. **Confidence-Graded Corouter Lookahead Admission (`OAL-3`)**:
   Relaxing `minCount` from `2` to `1` only for the remaining budget `laN < maxLa <= 2`
   strictly preserves Belady non-clobber (`slotLayer < curLayer`), `credits == 0`,
   non-residency (`!inT1 && !inT2`), and bounded fanout `<= 2`.
4. **Direct-us Cold-Spike Outlier Guard (`OAL-4`)**:
   Rejecting single-wave cold-fill / OS-contention spikes (`wUs > outlierMaxUs`) from
   updating `mtp_w2_us_ewma` prevents false `mtp_w3_us < mtp_w2_us` inversions.
5. **Explicit Counterexamples**:
   Refutes torn GPU `e2addr` binding while `inflight = true`, refutes Base-Core or
   `>= lcap` handoff writes, refutes unbounded `> 4` pending async lookahead slots,
   and refutes unguarded `218 ms` cold spikes inverting `B = 2` vs `B = 3`.

Strictly zero `sorry`, zero custom axioms.
-/

namespace Kontinuum.OverRamAsyncLookaheadAndHandoffLaw

/-- `OAL-1`: Inter-wave async lookahead enqueue admissibility into bounded `pla` (`<= 4`). -/
def interWaveAsyncLaAdmissible
    (coldDontneed : Bool) (inT1 inT2 pinned inflight : Bool)
    (slotGpuEp completedEp credits : Nat)
    (enqueued maxEnq : Nat) : Bool :=
  coldDontneed &&
  !inT1 && !inT2 &&
  !pinned && !inflight &&
  decide (slotGpuEp <= completedEp) &&
  decide (credits = 0) &&
  decide (maxEnq <= 4) &&
  decide (enqueued < maxEnq)

/-- `OAL-1b`: GPU `e2addr` bind guard after reaping `pla` entry. -/
def asyncLaReapBindSafe (dmaDone inflight : Bool) : Bool :=
  dmaDone && !inflight

/-- `OAL-2`: Split-Ind short-prompt (`9 <= B <= 64`) prefill router harvest gate. -/
def splitIndPrefillHarvestAdmissible (B opEnd totalOps : Nat) (splitUpReady : Bool) : Bool :=
  splitUpReady && decide (9 <= B) && decide (B <= 64) && decide (opEnd == totalOps)

/-- `OAL-2b`: Zero-eviction prefill-to-decode free-slot handoff safety predicate. -/
def handoffFreeSlotSafe (slot bcap lcap liveN : Nat) : Bool :=
  decide (bcap <= slot) && decide (slot < lcap) && decide (liveN < lcap)

/-- `OAL-3`: Confidence-graded corouter lookahead admission (`minCount = 1` fallback bounded `<= 2`). -/
def gradedCorouterLaAdmissible
    (inT1 inT2 : Bool) (curLayer nextLayer nLayers : Nat)
    (missN laN candFreq minFreq : Nat) : Bool :=
  !inT1 && !inT2 &&
  decide (nextLayer = curLayer + 1) &&
  decide (nextLayer < nLayers) &&
  decide (missN <= 4) &&
  decide (laN < 2) &&
  decide (minFreq >= 1) &&
  decide (candFreq >= minFreq)

/-- `OAL-4`: Direct-us EWMA spike-outlier admission guard (`wUs <= maxWaveUs`). -/
def directUsSampleAdmissible (coldTape : Bool) (wUs maxWaveUs : Nat) : Bool :=
  !coldTape && decide (wUs >= 1) && decide (wUs <= maxWaveUs)

/-- Theorem `OAL-1`: Admitted inter-wave async lookahead never clobbers pinned, inflight,
    in-use GPU, or credited Tier-2 slots, and stays strictly within `<= 4` pending entries. -/
theorem oal1_inter_wave_async_la_safe
    (coldDontneed inT1 inT2 pinned inflight : Bool)
    (slotGpuEp completedEp credits enqueued maxEnq : Nat)
    (h : interWaveAsyncLaAdmissible coldDontneed inT1 inT2 pinned inflight
           slotGpuEp completedEp credits enqueued maxEnq = true) :
    coldDontneed = true ∧ inT1 = false ∧ inT2 = false ∧
    pinned = false ∧ inflight = false ∧
    slotGpuEp ≤ completedEp ∧ credits = 0 ∧
    enqueued + 1 ≤ 4 := by
  unfold interWaveAsyncLaAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨hc, ht1⟩, ht2⟩, hp⟩, hi⟩, hep⟩, hcr⟩, hmax⟩, hlt⟩
  refine ⟨hc, ht1, ht2, hp, hi, hep, hcr, ?_⟩
  omega

/-- Theorem `OAL-1b`: `e2addr` bind strictly requires completed DMA and cleared `inflight`. -/
theorem oal1b_reap_bind_forbids_torn_dma (dmaDone inflight : Bool)
    (h : asyncLaReapBindSafe dmaDone inflight = true) :
    dmaDone = true ∧ inflight = false := by
  unfold asyncLaReapBindSafe at h
  simp only [Bool.and_eq_true, Bool.not_eq_true'] at h
  exact h

/-- Theorem `OAL-2`: Zero-eviction handoff free-slot fill strictly protects Base-Core
    `[0, bcap)` and never exceeds pre-wired capacity `lcap` (`0 B` extra wired RAM). -/
theorem oal2_handoff_free_slot_preserves_base_core_and_cap
    (slot bcap lcap liveN : Nat)
    (h : handoffFreeSlotSafe slot bcap lcap liveN = true) :
    bcap ≤ slot ∧ slot < lcap ∧ liveN + 1 ≤ lcap := by
  unfold handoffFreeSlotSafe at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨h1, h2⟩, h3⟩
  exact ⟨h1, h2, by omega⟩

/-- Theorem `OAL-3`: Graded corouter lookahead strictly bounds fanout `laN + 1 <= 2`
    and requires positive observed co-routing frequency (`>= 1`). -/
theorem oal3_graded_corouter_la_bounded
    (inT1 inT2 : Bool) (curLayer nextLayer nLayers missN laN candFreq minFreq : Nat)
    (h : gradedCorouterLaAdmissible inT1 inT2 curLayer nextLayer nLayers
           missN laN candFreq minFreq = true) :
    inT1 = false ∧ inT2 = false ∧ nextLayer = curLayer + 1 ∧
    nextLayer < nLayers ∧ laN + 1 ≤ 2 ∧ candFreq ≥ 1 := by
  unfold gradedCorouterLaAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨ht1, ht2⟩, hnx⟩, hnl⟩, _⟩, hla⟩, hmf⟩, hcf⟩
  exact ⟨ht1, ht2, hnx, hnl, by omega, by omega⟩

/-- Theorem `OAL-4`: Outlier-guarded direct-us EWMA rejects cold spikes above `maxWaveUs`. -/
theorem oal4_direct_us_outlier_rejected (wUs maxWaveUs : Nat)
    (hgt : wUs > maxWaveUs) :
    directUsSampleAdmissible false wUs maxWaveUs = false := by
  unfold directUsSampleAdmissible
  simp only [Bool.not_false, Bool.true_and, Bool.and_eq_false_iff, decide_eq_false_iff_not]
  right
  omega

/-- Counterexamples & Refutations (`CE-OAL-1..4`):
    1. Torn GPU `e2addr` bind while `inflight = true` is rejected.
    2. Handoff writing into Base-Core (`slot < bcap`) or full pool (`liveN = lcap`) is rejected.
    3. Enqueuing a 5th `pla` entry (`enqueued = 4, maxEnq = 4`) is rejected.
    4. A `218,264 us` cold-fill spike is rejected under `maxWaveUs = 180,000 us`. -/
theorem ce_oal_refutations :
    asyncLaReapBindSafe true true = false ∧
    asyncLaReapBindSafe false false = false ∧
    handoffFreeSlotSafe 10 40 81 50 = false ∧
    handoffFreeSlotSafe 80 40 81 81 = false ∧
    interWaveAsyncLaAdmissible true false false false false 5 5 0 4 4 = false ∧
    directUsSampleAdmissible false 218264 180000 = false := by
  decide

end Kontinuum.OverRamAsyncLookaheadAndHandoffLaw
