/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Challenge C9b (Expected Architectural Gains, Break-Even Crossovers &
  Negative-ROI Refutations — `ArchitecturalGainBounds.lean`).

  Safety alone proves an architecture does not corrupt state; this suite formally
  verifies *and adversarially attacks* the claimed performance/cost/leverage gains
  across Kontinuum's dual thesis, deriving tight break-even thresholds AND explicit
  negative-ROI counterexamples where naive activation loses to simpler baselines.

  Zero-import standalone Lean 4 suite (auto-discovered by FunFlow DAG,
  verified with `-DwarningAsError=true`, zero `sorry`, zero custom axioms).

  IMPORTANT EPISTEMIC BOUNDARY:
    These theorems prove *exact algebraic envelopes* conditioned on workload/hardware
    parameters (`bS, bE, U, A, tL, tM, cIdx, B_dirty, p_min, |A|, |E|, t1..t3`).
    Real hardware parameters (DRAM GB/s, routing Zipf skew, draft acceptance rate,
    indexer cost `cIdx`) MUST still be measured empirically on real weights.

  Seven gain & crossover theorems:
    1. MoE Forced-Decode (`A = L`) unconditional win + speculative break-even & MTP loss.
    2. `C4-Tile` `S=2` pipeline exact saving `(K-1)*min(tL,tM)`, strict `< 2x` cap,
       memory-bound refutation (`<5%`), AND `16 KiB` SRAM occupancy-cliff theorem.
    3. QSA `1M` sparse attention exact crossover `N > selected + cIdx` (`512x` at 1M vs
       short-context loss at `N = 1024`).
    4. Multi-branch surgical rewind `p_min` vs stateless full replay (`>15x` witness vs
       root-retraction / `topUnknown` loss `B*N + cDred > B*N`).
    5. Incremental DRed vs batch `lfp` exact crossover `2*|A| + cTrack < |E|` (refutes
       high-churn `|A| > |E|/2` up to `2x` slower -> adaptive DRed->batch fallback!).
    6. CALM `2-of-3` straggler tail saving `t3 - t2` + SRFI-226 COW fork traffic ratio.
    7. Five-term additive latency budget (`T_bw + T_amx + T_ipc + T_sync + T_redundant`):
       Red-Line C metric-conflation refutation, Amdahl IPC ceiling, and dual dominance.
-/

namespace Kontinuum.Challenge.C9GainBounds

/-! ### 1. MoE Forced-Decode vs Speculative DRAM Amortization Gain -/

def waveBytes (bS bE U bDraft : Nat) : Nat := bS + U * bE + bDraft
def serialBytes (bS bE k A : Nat) : Nat := A * (bS + k * bE)

/-- Theorem 1 (Forced-Decode Unconditional Win & Speculative Break-Even / Negative ROI):
      1. Unconditional forced-decode win (`C2`, `A = L`, `bDraft = 0`, `U ≤ L * k`):
         whenever `L ≥ 2` and shared dense footprint `bS ≥ 1`, batching `L` forced tokens
         STRICTLY beats `L` serial `B=1` steps — even under ZERO expert overlap (`U = L * k`),
         saving at least `(L - 1) * bS` bytes!
      2. Exact speculative break-even condition (arbitrary `bS, bE, k, U, A, bDraft`).
      3. Calibrated `Qwen4-35B-A3B Q4_0` witnesses (`bS=1426, bE=68, k=8`, `B=1 = 1970 MB/tok`):
         - Clustered `W=6, U=16, A=4, bDraft=0`: `2514 MB` vs `7880 MB` (**> 3.1x** DRAM saving!).
         - Chunked forced-decode `L_c=4, U=24, A=4, bDraft=0`: `3058 MB` vs `7880 MB` (**> 2.5x**!).
         - Refutation #1 (unclustered `W=63, U=221, A=8, bDraft=0`): `16454 > 15760 MB` (**LOSS**).
         - Refutation #2 (MTP `2B Q4` `W=6, U=44, A=2, bDraft=1125`): `5543 > 3940 MB` (**LOSS**). -/
theorem gain_forced_decode_unconditional_and_spec_breakeven :
    (∀ (bS bE k U L : Nat),
        bS ≥ 1 → L ≥ 2 → U ≤ L * k →
        waveBytes bS bE U 0 + (L - 1) * bS ≤ serialBytes bS bE k L ∧
        waveBytes bS bE U 0 < serialBytes bS bE k L) ∧
    (∀ (bS bE k U A bDraft : Nat),
        waveBytes bS bE U bDraft < serialBytes bS bE k A ↔
        bS + U * bE + bDraft < A * bS + A * k * bE) ∧
    (waveBytes 1426 68 16 0 * 3 < serialBytes 1426 68 8 4 ∧
     waveBytes 1426 68 24 0 * 25 < serialBytes 1426 68 8 4 * 10 ∧
     waveBytes 1426 68 221 0 > serialBytes 1426 68 8 8 ∧
     waveBytes 1426 68 44 1125 > serialBytes 1426 68 8 2) := by
  refine ⟨?_, ?_, by decide⟩
  · intro bS bE k U L hbS hL hU
    unfold waveBytes serialBytes
    have hmulU : U * bE ≤ L * k * bE := Nat.mul_le_mul_right bE hU
    have hdist : L * (bS + k * bE) = L * bS + L * (k * bE) := Nat.mul_add L bS (k * bE)
    have hassoc : L * (k * bE) = L * k * bE := (Nat.mul_assoc L k bE).symm
    have hsub : bS + (L - 1) * bS = L * bS := by
      have : L = 1 + (L - 1) := by omega
      calc bS + (L - 1) * bS = 1 * bS + (L - 1) * bS := by rw [Nat.one_mul]
        _ = (1 + (L - 1)) * bS := (Nat.add_mul 1 (L - 1) bS).symm
        _ = L * bS := by rw [← this]
    have hpos : (L - 1) * bS ≥ 1 := Nat.mul_pos (by omega) (by omega)
    omega
  · intro bS bE k U A bDraft
    unfold waveBytes serialBytes
    rw [Nat.mul_add, ← Nat.mul_assoc]

/-! ### 2. `C4-Tile` Software Pipeline Makespan & 16 KiB SRAM Occupancy Cliff -/

def serialMakespan (K tL tM : Nat) : Nat := K * (tL + tM)
def doubleBufMakespan (K tL tM : Nat) : Nat :=
  if K = 0 then 0 else tL + (K - 1) * max tL tM + tM

def sramDoubleBufBytes (tileBytes : Nat) : Nat := 2 * tileBytes

/-- Theorem 2 (`C4-Tile` Exact Pipeline Saving, `< 2x` Cap, Memory-Bound Refutation & SRAM Cliff):
      1. Exact saving identity: `∀ K ≥ 1`, `serial - doubleBuf = (K - 1) * min(tL, tM)`.
      2. Strict `< 2x` ceiling: `∀ K ≥ 1, tL ≥ 1, tM ≥ 1`, `2 * doubleBuf > serial` (never `≥ 2x`!).
      3. Memory-bound negative-hype refutation: when `tL = 100, tM = 5, K = 64`, `S=2` saves only
         `315` of `6,720` cycles (`< 5%`! `315 * 20 < 6720`).
      4. Balanced compute/load witness: when `tL = 100, tM = 100, K = 64`, `S=2` cuts `12,800 -> 6,500`
         (`1.969x` speedup, `> 1.9x`).
      5. `16 KiB` SRAM occupancy-cliff theorem: `64x64` FP16 double-buffered tile with XOR swizzle
         (`8,192 B/tile`) fits `2 * 8,192 = 16,384 B ≤ 16,384 B` (admitting 2 resident TGs in 32 KiB!),
         whereas scalar padding `+8` elems (`9,216 B/tile`) spills to `18,432 B > 16,384 B` (only 1 TG!). -/
theorem gain_c4_tile_pipeline_makespan_and_sram_cliff :
    (∀ (K tL tM : Nat), K ≥ 1 →
        doubleBufMakespan K tL tM + (K - 1) * min tL tM = serialMakespan K tL tM) ∧
    (∀ (K tL tM : Nat), K ≥ 1 → tL ≥ 1 → tM ≥ 1 →
        2 * doubleBufMakespan K tL tM > serialMakespan K tL tM) ∧
    (let ser := serialMakespan 64 100 5
     let pip := doubleBufMakespan 64 100 5
     (ser - pip) * 20 < ser ∧
     doubleBufMakespan 64 100 100 * 19 < serialMakespan 64 100 100 * 10) ∧
    (let xorTile := 64 * 64 * 2
     let padTile := 64 * (64 + 8) * 2
     sramDoubleBufBytes xorTile ≤ 16384 ∧
     sramDoubleBufBytes padTile > 16384 ∧
     32768 / sramDoubleBufBytes xorTile = 2 ∧
     32768 / sramDoubleBufBytes padTile = 1) := by
  refine ⟨?_, ?_, by decide, by decide⟩
  · intro K tL tM hK
    unfold doubleBufMakespan serialMakespan
    have hne : K ≠ 0 := by omega
    simp only [hne, ↓reduceIte]
    have hmm : max tL tM + min tL tM = tL + tM := by
      by_cases h : tL ≤ tM
      · simp [Nat.max_eq_right h, Nat.min_eq_left h, Nat.add_comm]
      · simp [Nat.max_eq_left (by omega : tM ≤ tL), Nat.min_eq_right (by omega : tM ≤ tL)]
    have h1 : (K - 1) * max tL tM + (K - 1) * min tL tM = (K - 1) * (tL + tM) := by
      rw [← Nat.mul_add, hmm]
    have h2 : (tL + tM) + (K - 1) * (tL + tM) = K * (tL + tM) := by
      have : K = 1 + (K - 1) := by omega
      calc (tL + tM) + (K - 1) * (tL + tM)
          = 1 * (tL + tM) + (K - 1) * (tL + tM) := by rw [Nat.one_mul]
        _ = (1 + (K - 1)) * (tL + tM) := (Nat.add_mul 1 (K - 1) _).symm
        _ = K * (tL + tM) := by rw [← this]
    omega
  · intro K tL tM hK htL htM
    unfold doubleBufMakespan serialMakespan
    have hne : K ≠ 0 := by omega
    simp only [hne, ↓reduceIte]
    have hmax : tL + tM ≤ 2 * max tL tM := by
      have h1 := Nat.le_max_left tL tM
      have h2 := Nat.le_max_right tL tM
      omega
    have hm := Nat.mul_le_mul_left (K - 1) hmax
    have h2 : (tL + tM) + (K - 1) * (tL + tM) = K * (tL + tM) := by
      have : K = 1 + (K - 1) := by omega
      calc (tL + tM) + (K - 1) * (tL + tM)
          = 1 * (tL + tM) + (K - 1) * (tL + tM) := by rw [Nat.one_mul]
        _ = (1 + (K - 1)) * (tL + tM) := (Nat.add_mul 1 (K - 1) _).symm
        _ = K * (tL + tM) := by rw [← this]
    have hassoc : (K - 1) * (2 * max tL tM) = 2 * ((K - 1) * max tL tM) := by
      rw [← Nat.mul_assoc, Nat.mul_comm (K - 1) 2, Nat.mul_assoc]
    omega

/-! ### 3. QSA 1M Sparse Attention Exact Crossover vs Short-Context Indexer Loss -/

def qsaCost (ctxLen budget cIdx : Nat) : Nat := min ctxLen budget + cIdx

/-- Theorem 3 (QSA Sparse Attention Crossover Iff & Short-Context Refutation):
      1. Exact crossover: `qsaCost N budget cIdx < N ↔ N > budget + cIdx`.
      2. 1M witness (`N = 1,048,576, budget = 2048`): `512x` raw KV scan reduction (`1048576 / 2048 = 512`),
         and even with `cIdx = 256` token-equivalents, still `> 455x` cheaper!
      3. Short-context negative-ROI refutation: for ANY `N ≤ budget` and `cIdx ≥ 1`, QSA is
         STRICTLY SLOWER than dense attention (`qsaCost N budget cIdx = N + cIdx > N`) —
         mandating dense bypass below `budget + cIdx`! -/
theorem gain_qsa_sparse_crossover_iff :
    (∀ (N budget cIdx : Nat), qsaCost N budget cIdx < N ↔ N > budget + cIdx) ∧
    (1048576 / 2048 = 512 ∧ qsaCost 1048576 2048 256 * 455 < 1048576) ∧
    (∀ (N budget cIdx : Nat), N ≤ budget → cIdx ≥ 1 → qsaCost N budget cIdx > N) := by
  refine ⟨?_, by decide, ?_⟩
  · intro N budget cIdx
    unfold qsaCost
    by_cases h : N ≤ budget
    · simp [Nat.min_eq_left h]; omega
    · simp [Nat.min_eq_right (by omega : budget ≤ N)]
  · intro N budget cIdx hN hc
    unfold qsaCost
    simp [Nat.min_eq_left hN]
    omega

/-! ### 4. Bi-Temporal Surgical Rewind `p_min` vs Stateless Full-Context Replay -/

def statelessReplayWork (B N : Nat) : Nat := B * N
def surgicalRewindWork (BDirty N pMin cDred : Nat) : Nat :=
  BDirty * (N - pMin) + cDred

/-- Theorem 4 (Surgical Rewind Exact Savings & Root-Retraction / `topUnknown` Loss):
      1. Exact decomposition: for `BDirty ≤ B` and `pMin ≤ N`,
         `surgicalRewindWork + savedTokens = statelessReplayWork + cDred` where
         `savedTokens = (B - BDirty) * N + BDirty * pMin`.
      2. Exact break-even: `surgical < stateless ↔ cDred < (B - BDirty) * N + BDirty * pMin`.
      3. High-leverage witness (`B=4, BDirty=1, N=8192, pMin=6144, cDred=16`):
         `2,064` vs `32,768` token-units (**> 15.8x** replay reduction!).
      4. Negative-ROI refutation (root retraction `pMin = 0` AND all branches dirty `BDirty = B`,
         e.g. when opaque `C5` `topUnknown` widens every sibling into `cone(f)`):
         for ANY `cDred ≥ 1`, `surgicalRewindWork B N 0 cDred > statelessReplayWork B N`! -/
theorem gain_surgical_rewind_vs_stateless_replay :
    (∀ (B BDirty N pMin cDred : Nat),
        BDirty ≤ B → pMin ≤ N →
        surgicalRewindWork BDirty N pMin cDred + ((B - BDirty) * N + BDirty * pMin) =
        statelessReplayWork B N + cDred) ∧
    (∀ (B BDirty N pMin cDred : Nat),
        BDirty ≤ B → pMin ≤ N →
        (surgicalRewindWork BDirty N pMin cDred < statelessReplayWork B N ↔
         cDred < (B - BDirty) * N + BDirty * pMin)) ∧
    (surgicalRewindWork 1 8192 6144 16 * 158 < statelessReplayWork 4 8192 * 10) ∧
    (∀ (B N cDred : Nat), cDred ≥ 1 →
        surgicalRewindWork B N 0 cDred > statelessReplayWork B N) := by
  have hdecomp : ∀ (B BDirty N pMin cDred : Nat), BDirty ≤ B → pMin ≤ N →
      surgicalRewindWork BDirty N pMin cDred + ((B - BDirty) * N + BDirty * pMin) =
      statelessReplayWork B N + cDred := by
    intro B BDirty N pMin cDred hB hp
    unfold surgicalRewindWork statelessReplayWork
    have h1 : BDirty * (N - pMin) + BDirty * pMin = BDirty * N := by
      rw [← Nat.mul_add]
      congr 1; omega
    have h2 : BDirty * N + (B - BDirty) * N = B * N := by
      rw [← Nat.add_mul]
      congr 1; omega
    omega
  refine ⟨hdecomp, ?_, by decide, ?_⟩
  · intro B BDirty N pMin cDred hB hp
    have h := hdecomp B BDirty N pMin cDred hB hp
    omega
  · intro B N cDred hc
    unfold surgicalRewindWork statelessReplayWork
    simp only [Nat.sub_zero]
    omega

/-! ### 5. Incremental DRed ASCENT vs Full-Batch Recomputation Crossover -/

/-- Two-pass DRed cost (over-delete + monotone re-derive) on affected subgraph size `affected`. -/
def dredWork (affected cTrack : Nat) : Nat := 2 * affected + cTrack

/-- Theorem 5 (DRed Incremental vs Batch Crossover & Adaptive Fallback Law):
      1. Exact iff: `dredWork affected cTrack < totalEdges ↔ 2 * affected + cTrack < totalEdges`.
      2. Sparse-delta witness (`affected = 8, cTrack = 4, totalEdges = 1000`): `20` vs `1000` (**50x**!).
      3. High-churn refutation (`2 * affected ≥ totalEdges`): DRed's two-pass over-delete +
         re-derive is NEVER faster than batch (`≥ totalEdges`, and strictly `2x` slower when
         `affected = totalEdges`) — mandating adaptive fallback to fresh batch `lfp`! -/
theorem gain_dred_vs_batch_crossover_and_fallback :
    (∀ (affected cTrack totalEdges : Nat),
        dredWork affected cTrack < totalEdges ↔ 2 * affected + cTrack < totalEdges) ∧
    (dredWork 8 4 * 50 = 1000) ∧
    (∀ (affected cTrack totalEdges : Nat),
        2 * affected ≥ totalEdges →
        dredWork affected cTrack ≥ totalEdges) ∧
    (∀ (E : Nat), E ≥ 1 → dredWork E 0 = 2 * E ∧ dredWork E 0 > E) := by
  refine ⟨?_, by decide, ?_, ?_⟩
  · intro _ _ _; unfold dredWork; exact Iff.rfl
  · intro affected cTrack totalEdges h; unfold dredWork; omega
  · intro E hE; unfold dredWork; omega

/-! ### 6. CALM `2-of-3` Straggler Tail-Latency Gain & SRFI-226 COW Fork Ratio -/

def barrierWait3 (t1 t2 t3 : Nat) : Nat := max t1 (max t2 t3)
def cowForkBytes (numHandles handleEntryBytes : Nat) : Nat := numHandles * handleEntryBytes
def deepCopyForkBytes (numPages pageBytes : Nat) : Nat := numPages * pageBytes

/-- Theorem 6 (CALM Straggler Saving & SRFI-226 COW Fork Gain):
      1. For any sorted latencies `t1 ≤ t2 ≤ t3`, `barrierWait3 = t3`, so CALM `2-of-3` saves
         exact `t3 - t2` (`0` when `t2 = t3` — zero gain without straggler variance!).
      2. Straggler witness (`20, 30, 500 ms`): saves `470 ms` (**> 16.6x** wakeup speedup!).
      3. COW multi-shot fork (`512` pages x `65,536 B` = `32 MiB` vs `512` refcnt bumps x `8 B`
         = `4 KiB`): exact **`8,192x`** fork-time memory-traffic reduction! -/
theorem gain_calm_quorum_straggler_tail_and_cow_fork :
    (∀ (t1 t2 t3 : Nat), t1 ≤ t2 → t2 ≤ t3 →
        barrierWait3 t1 t2 t3 = t3 ∧
        t2 + (t3 - t2) = barrierWait3 t1 t2 t3) ∧
    (barrierWait3 20 30 500 - 30 = 470 ∧ 30 * 16 < barrierWait3 20 30 500) ∧
    (∀ (t1 t2 : Nat), t1 ≤ t2 → barrierWait3 t1 t2 t2 - t2 = 0) ∧
    (deepCopyForkBytes 512 65536 / cowForkBytes 512 8 = 8192) := by
  refine ⟨?_, by decide, ?_, by decide⟩
  · intro t1 t2 t3 h12 h23
    unfold barrierWait3
    have hm1 : max t2 t3 = t3 := Nat.max_eq_right h23
    have hm2 : max t1 t3 = t3 := Nat.max_eq_right (Nat.le_trans h12 h23)
    rw [hm1, hm2]; omega
  · intro t1 t2 h12
    unfold barrierWait3
    have hm1 : max t2 t2 = t2 := Nat.max_self t2
    have hm2 : max t1 t2 = t2 := Nat.max_eq_right h12
    rw [hm1, hm2]; omega

/-! ### 7. Five-Term Additive Latency Budget, Red-Line C & Amdahl Ceiling -/

structure FiveTermBudget where
  tBw        : Nat  -- weight + KV + PLE DRAM transfer time (us)
  tAmx       : Nat  -- AMX / ALU compute time beyond hidden overlap (us)
  tIpc       : Nat  -- dispatch / HTTP / Python / FFI IPC overhead (us)
  tSync      : Nat  -- barriers / locks / safepoint / fence stalls (us)
  tRedundant : Nat  -- wasted tokens (`<think>` over-generation / full replay) (us)
  deriving DecidableEq, Repr

/-- Metric class 1 (`raw_emitted_tok_s` apples-to-apples vs `llama.cpp` / `SGLang`). -/
def FiveTermBudget.tRaw (b : FiveTermBudget) : Nat :=
  b.tBw + b.tAmx + b.tIpc + b.tSync

/-- Metric class 2 (`effective_task_tok_s` including symbolic bypass & rewind savings). -/
def FiveTermBudget.tTotal (b : FiveTermBudget) : Nat :=
  b.tRaw + b.tRedundant

/-- Theorem 7 (Red-Line C Metric-Conflation Refutation, Amdahl IPC Ceiling & Dual Dominance):
      1. Red-Line C refutation: beating baseline `H0` on `tTotal` (`effective_task_tok_s`)
         does **NOT** imply beating `H0` on `tRaw` (`raw_emitted_tok_s`)! Witness: `k` has
         `tRaw = 1100 > 1000` (10% SLOWER raw decode!) yet `tTotal = 1400 < 2000` (30% faster task!).
      2. Amdahl IPC/Sync ceiling: if `k.tBw ≥ h0.tRaw`, then even reducing `k.tIpc = 0` AND
         `k.tSync = 0` AND `k.tAmx = 0` CANNOT beat `h0` on `raw_emitted_tok_s` (`k.tRaw ≥ h0.tRaw`)!
         Compiler sovereignty alone cannot repeal DRAM bandwidth physics.
      3. Dual-dominance sufficiency: beating `H0` on `tRaw` AND having `k.tRedundant ≤ h0.tRedundant`
         guarantees beating `H0` strictly on **BOTH** `raw_emitted_tok_s` AND `effective_task_tok_s`! -/
theorem five_term_latency_dual_dominance_amdahl_and_conflation :
    (∃ (k h0 : FiveTermBudget), k.tTotal < h0.tTotal ∧ k.tRaw > h0.tRaw) ∧
    (∀ (k h0 : FiveTermBudget), k.tBw ≥ h0.tRaw → k.tRaw ≥ h0.tRaw) ∧
    (∀ (k h0 : FiveTermBudget),
        k.tRaw < h0.tRaw → k.tRedundant ≤ h0.tRedundant →
        k.tRaw < h0.tRaw ∧ k.tTotal < h0.tTotal) := by
  refine ⟨?_, ?_, ?_⟩
  · refine ⟨⟨950, 100, 20, 30, 300⟩, ⟨800, 50, 100, 50, 1000⟩, by decide, by decide⟩
  · intro k h0 hbw
    unfold FiveTermBudget.tRaw at *
    omega
  · intro k h0 hraw hred
    unfold FiveTermBudget.tTotal at *
    omega

end Kontinuum.Challenge.C9GainBounds
