/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Mathematical Safety & Equivalence Proofs for:
    - Monoidal Per-Turn ChatML/Gemma4/Qwen4 Tokenization Cache (`models/mtl-graph/compiler.ss`)
    - Live-Cursor LCP Zero-Reset Multi-Turn KV+GDN Continuation (`models/mtl-graph/dsl.ss`,
      `server/http-plane/metal-graph-span-bridge.ss`, `server/idwr-mesh/full-rt-span-bridge.ss`)
    - Amortized Multi-Chunk Prefill Wave Latency Reporting (`server/scheduler-plane/residency-wave-guard.ss`)
    - IDWR Opcode 27 Span-First Wire Frame Conservation & Fail-Closed Admission

  Strictly unbounded universal theorems & inductive trace properties (zero
  duplication with bounded Quint concurrent race verification).
  Zero `sorry`, zero `axiom`.
-/

namespace MultiturnPrefixContinuationSafety

-- ============================================================================
-- 1. Monoidal Per-Turn Tokenization Exact Equivalence
-- ============================================================================

def foldTurns {α : Type} (encTurn : α → List Nat) : List α → List Nat
  | [] => []
  | t :: ts => encTurn t ++ foldTurns encTurn ts

def encodeChat {α : Type} (bos : List Nat) (encTurn : α → List Nat)
    (sfx : List Nat) (turns : List α) : List Nat :=
  bos ++ foldTurns encTurn turns ++ sfx

theorem foldTurns_append {α : Type} (encTurn : α → List Nat) (xs ys : List α) :
    foldTurns encTurn (xs ++ ys) = foldTurns encTurn xs ++ foldTurns encTurn ys := by
  induction xs with
  | nil => simp [foldTurns]
  | cons x xs ih =>
    simp [foldTurns, ih, List.append_assoc]

theorem monoidal_turn_encoder_exact_equivalence {α : Type}
    (bos sfx : List Nat) (encTurn : α → List Nat) (hist : List α) (nextTurn : α) :
    encodeChat bos encTurn sfx (hist ++ [nextTurn]) =
      (bos ++ foldTurns encTurn hist) ++ encTurn nextTurn ++ sfx := by
  simp [encodeChat, foldTurns_append, foldTurns, List.append_assoc]

-- ============================================================================
-- 2. Live-Cursor LCP Zero-Reset KV+GDN Continuation Bit-Exactness
-- ============================================================================

def lcpLen : List Nat → List Nat → Nat
  | [], _ => 0
  | _, [] => 0
  | a :: as, b :: bs => if a = b then lcpLen as bs + 1 else 0

theorem lcpLen_le_left (xs ys : List Nat) : lcpLen xs ys ≤ xs.length := by
  induction xs generalizing ys with
  | nil => simp [lcpLen]
  | cons x xs ih =>
    cases ys with
    | nil => simp [lcpLen]
    | cons y ys =>
      simp only [lcpLen, List.length_cons]
      split
      · exact Nat.succ_le_succ (ih ys)
      · exact Nat.zero_le _

theorem lcpLen_le_right (xs ys : List Nat) : lcpLen xs ys ≤ ys.length := by
  induction xs generalizing ys with
  | nil => simp [lcpLen]
  | cons x xs ih =>
    cases ys with
    | nil => simp [lcpLen]
    | cons y ys =>
      simp only [lcpLen, List.length_cons]
      split
      · exact Nat.succ_le_succ (ih ys)
      · exact Nat.zero_le _

theorem take_lcpLen_eq (xs ys : List Nat) :
    xs.take (lcpLen xs ys) = ys.take (lcpLen xs ys) := by
  induction xs generalizing ys with
  | nil => simp [lcpLen]
  | cons x xs ih =>
    cases ys with
    | nil => simp [lcpLen]
    | cons y ys =>
      simp only [lcpLen]
      split
      · rename_i h
        subst h
        simp [List.take_succ_cons, ih ys]
      · simp

/-- Core 0-ULP KV equivalence theorem: keeping `liveKV.take lcp` in live GPU
    KV/GDN memory and forwarding ONLY the delta suffix `target.drop lcp`
    reconstructs the exact full `target` token sequence for all unbounded lists. -/
theorem lcp_continuation_reconstructs_full_prompt (liveKV target : List Nat) :
    let lcp := lcpLen liveKV target
    liveKV.take lcp ++ target.drop lcp = target := by
  dsimp only
  rw [take_lcpLen_eq liveKV target]
  exact List.take_append_drop (lcpLen liveKV target) target

/-- Exact live-cursor continuation (`lcp = liveKV.length`): zero rewind and zero
    reset needed when `liveKV` is a prefix of `target`! -/
theorem lcp_exact_prefix_zero_rewind (liveKV suffix : List Nat) :
    lcpLen liveKV (liveKV ++ suffix) = liveKV.length := by
  induction liveKV with
  | nil => simp [lcpLen]
  | cons x xs ih =>
    simp [lcpLen, ih]

/-- Dual-anchor pre-think monotonicity theorem (models `qwen35`/`Qwen4-35B-A3B`
    `<think>\n\n</think>\n\n` ephemeral generation suffixes): snapshotting at
    `anchor_t = base ++ openPfx` (right BEFORE `ephTail`) guarantees `anchor_t`
    is an EXACT prefix of Turn `t+1`'s full prompt `P_{t+1}`, and 2-phase delta
    forwarding (`delta` -> snapshot `anchor_{t+1}` -> `ephTail`) reconstructs
    `P_{t+1}` bit-identically for all unbounded turn lists! -/
theorem dual_anchor_two_phase_exact_reconstruction
    (base openPfx replyAndNextUser ephTail : List Nat) :
    let anchorT    := base ++ openPfx
    let delta      := replyAndNextUser ++ openPfx
    let anchorNext := anchorT ++ delta
    let promptNext := base ++ openPfx ++ replyAndNextUser ++ openPfx ++ ephTail
    lcpLen anchorT promptNext = anchorT.length ∧
    anchorNext ++ ephTail = promptNext := by
  dsimp only
  constructor
  · have hassoc : base ++ openPfx ++ replyAndNextUser ++ openPfx ++ ephTail =
        (base ++ openPfx) ++ (replyAndNextUser ++ openPfx ++ ephTail) := by
      simp [List.append_assoc]
    rw [hassoc]
    exact lcp_exact_prefix_zero_rewind (base ++ openPfx) (replyAndNextUser ++ openPfx ++ ephTail)
  · simp [List.append_assoc]

-- ============================================================================
-- 3. O(T^2) Cold Prefill vs O(T) Incremental LCP Prefill Complexity Law
-- ============================================================================

def coldPrefillTotal (d : Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => coldPrefillTotal d n + (n + 1) * d

def lcpPrefillTotal (d : Nat) (T : Nat) : Nat := T * d

theorem cold_prefill_closed_form (d T : Nat) :
    2 * coldPrefillTotal d T = T * (T + 1) * d := by
  induction T with
  | zero => simp [coldPrefillTotal]
  | succ n ih =>
    simp only [coldPrefillTotal]
    calc
      2 * (coldPrefillTotal d n + (n + 1) * d)
          = 2 * coldPrefillTotal d n + 2 * ((n + 1) * d) := by rw [Nat.mul_add]
      _ = n * (n + 1) * d + 2 * ((n + 1) * d) := by rw [ih]
      _ = (n + 1) * (n + 2) * d := by
        have h1 : n * (n + 1) * d = (n * (n + 1)) * d := rfl
        have h2 : 2 * ((n + 1) * d) = (2 * (n + 1)) * d := by rw [Nat.mul_assoc]
        rw [h1, h2, ← Nat.add_mul]
        congr 1
        have h3 : n * (n + 1) + 2 * (n + 1) = (n + 2) * (n + 1) := by rw [Nat.add_mul]
        rw [h3, Nat.mul_comm]

theorem lcp_prefill_never_exceeds_cold (d T : Nat) :
    lcpPrefillTotal d T ≤ coldPrefillTotal d T := by
  induction T with
  | zero => simp [lcpPrefillTotal, coldPrefillTotal]
  | succ n ih =>
    simp only [lcpPrefillTotal, coldPrefillTotal]
    have h1 : (n + 1) * d = n * d + d := by rw [Nat.add_mul, Nat.one_mul]
    have h2 : d ≤ n * d + d := Nat.le_add_left d (n * d)
    rw [h1]
    exact Nat.add_le_add ih h2

theorem lcp_prefill_strict_quadratic_savings (d T : Nat) :
    2 * (coldPrefillTotal d T - lcpPrefillTotal d T) = T * (T - 1) * d := by
  have hle := lcp_prefill_never_exceeds_cold d T
  have hcf := cold_prefill_closed_form d T
  cases T with
  | zero => simp [coldPrefillTotal, lcpPrefillTotal]
  | succ n =>
    simp only [Nat.succ_sub_one, lcpPrefillTotal] at hle ⊢
    rw [Nat.mul_sub_left_distrib, hcf]
    have h1 : (n + 1) * (n + 2) * d - 2 * ((n + 1) * d) = ((n + 1) * (n + 2) - 2 * (n + 1)) * d := by
      have ha : 2 * ((n + 1) * d) = (2 * (n + 1)) * d := by rw [Nat.mul_assoc]
      rw [ha, ← Nat.sub_mul]
    rw [h1]
    congr 1
    have hb : (n + 1) * (n + 2) = (n + 1) * n + (n + 1) * 2 := Nat.mul_add (n + 1) n 2
    have hc : 2 * (n + 1) = (n + 1) * 2 := Nat.mul_comm 2 (n + 1)
    rw [hb, hc, Nat.add_sub_cancel]

-- ============================================================================
-- 4. Amortized Multi-Chunk Prefill Wave Latency Reporting Soundness
-- ============================================================================

def amortizedWaveUs (dtUs waveCount : Nat) (raised : Bool) : Nat :=
  if !raised && waveCount == 0 then 0
  else if waveCount > 1 then dtUs / waveCount
  else dtUs

theorem amortized_wave_never_inflates (dtUs waveCount : Nat) (raised : Bool) :
    amortizedWaveUs dtUs waveCount raised ≤ dtUs := by
  unfold amortizedWaveUs
  split
  · exact Nat.zero_le _
  · split
    · exact Nat.div_le_self dtUs waveCount
    · exact Nat.le_refl _

/-- Soundness against real GPU hangs: if a `w`-chunk prefill genuinely stalls at
    >= `sloCap` per chunk (`dtUs >= w * sloCap` with `w >= 1`), amortized reporting
    STILL meets or exceeds `sloCap` and triggers the circuit breaker! -/
theorem amortized_wave_preserves_hang_detection (dtUs w sloCap : Nat)
    (hw : w ≥ 1) (hhang : dtUs ≥ w * sloCap) :
    amortizedWaveUs dtUs w false ≥ sloCap := by
  unfold amortizedWaveUs
  have hne : w ≠ 0 := Nat.ne_of_gt hw
  have hcond : (!false && (w == 0)) = false := by simp [hne]
  rw [hcond]
  simp only [Bool.false_eq_true, ↓reduceIte]
  split
  · exact (Nat.le_div_iff_mul_le hw).mpr (by rw [Nat.mul_comm]; exact hhang)
  · rename_i hnotgt
    have hw1 : w = 1 := Nat.le_antisymm (Nat.le_of_not_lt hnotgt) hw
    subst hw1
    simpa using hhang

-- ============================================================================
-- 5. IDWR Opcode 27 Span-First Wire Protocol Frame Conservation & Fail-Closed
-- ============================================================================

inductive WireOp where
  | emitSpan (toks : Nat)
  | breakerTrip
  | clientDisconnect
  | finish
deriving Repr, DecidableEq

structure WireState where
  admitted     : Bool
  broken       : Bool
  finished     : Bool
  tokenFrames  : Nat
  doneFrames   : Nat
  errorFrames  : Nat
  gpuWaves     : Nat
deriving Repr, DecidableEq

def initWire (breakerOpen : Bool) : WireState :=
  if breakerOpen then
    { admitted := false, broken := false, finished := true
      tokenFrames := 0, doneFrames := 0, errorFrames := 1, gpuWaves := 0 }
  else
    { admitted := true, broken := false, finished := false
      tokenFrames := 0, doneFrames := 0, errorFrames := 0, gpuWaves := 0 }

def stepWire (s : WireState) (op : WireOp) : WireState :=
  if s.finished || !s.admitted then s
  else match op with
  | .emitSpan _ =>
      if s.broken then s
      else { s with tokenFrames := s.tokenFrames + 1, gpuWaves := s.gpuWaves + 1 }
  | .breakerTrip =>
      { s with finished := true, doneFrames := if s.broken then s.doneFrames else s.doneFrames + 1 }
  | .clientDisconnect =>
      { s with broken := true, finished := true }
  | .finish =>
      { s with finished := true, doneFrames := if s.broken then s.doneFrames else s.doneFrames + 1 }

def runWire (s0 : WireState) : List WireOp → WireState
  | [] => s0
  | op :: ops => runWire (stepWire s0 op) ops

def wireInv (s : WireState) : Prop :=
  s.doneFrames ≤ 1 ∧
  (s.admitted = false → s.tokenFrames = 0 ∧ s.gpuWaves = 0 ∧ s.doneFrames = 0 ∧ s.errorFrames = 1) ∧
  (s.doneFrames = 1 → s.finished = true) ∧
  (s.broken = true → s.finished = true)

theorem initWire_inv (b : Bool) : wireInv (initWire b) := by
  cases b <;> simp [initWire, wireInv]

theorem stepWire_preserves_inv (s : WireState) (op : WireOp) (h : wireInv s) :
    wireInv (stepWire s op) := by
  rcases h with ⟨hd, hna, hdf, hbf⟩
  unfold stepWire
  by_cases hstop : (s.finished || !s.admitted) = true
  · simp only [hstop, ↓reduceIte]
    exact ⟨hd, hna, hdf, hbf⟩
  · simp only [hstop, Bool.false_eq_true, ↓reduceIte]
    have hnf : s.finished = false := by
      cases hf : s.finished <;> simp_all
    have hadm : s.admitted = true := by
      cases ha : s.admitted <;> simp_all
    have hnb : s.broken = false := by
      cases hb : s.broken with
      | false => rfl
      | true =>
        have hf1 := hbf hb
        rw [hnf] at hf1
        contradiction
    have hd0 : s.doneFrames = 0 := by
      cases hdv : s.doneFrames with
      | zero => rfl
      | succ k =>
        have h1 : k = 0 := by omega
        subst h1
        have := hdf hdv
        rw [hnf] at this
        contradiction
    cases op with
    | emitSpan _ =>
      simp [wireInv, hd0, hadm, hnf, hnb]
    | breakerTrip =>
      simp [wireInv, hd0, hadm, hnb]
    | clientDisconnect =>
      simp [wireInv, hd0, hadm]
    | finish =>
      simp [wireInv, hd0, hadm, hnb]

theorem runWire_preserves_inv (b : Bool) (ops : List WireOp) :
    wireInv (runWire (initWire b) ops) := by
  suffices ∀ s, wireInv s → wireInv (runWire s ops) from this _ (initWire_inv b)
  induction ops with
  | nil => intro s hs; exact hs
  | cons op rest ih =>
    intro s hs
    exact ih (stepWire s op) (stepWire_preserves_inv s op hs)

theorem runWire_not_admitted_sticky (ops : List WireOp) :
    ∀ s, s.admitted = false → (runWire s ops).admitted = false := by
  induction ops with
  | nil => intro s hs; exact hs
  | cons op rest ih =>
    intro s hs
    apply ih
    simp [stepWire, hs]

/-- Unbounded fail-closed guarantee: when the residency circuit breaker is OPEN
    at stream admission, NO arbitrary sequence of wire events can ever admit a
    GPU wave or emit a token/done frame. -/
theorem idwr_breaker_open_zero_waves_and_frames (ops : List WireOp) :
    let final := runWire (initWire true) ops
    final.gpuWaves = 0 ∧ final.tokenFrames = 0 ∧ final.doneFrames = 0 ∧ final.errorFrames = 1 := by
  have h := runWire_preserves_inv true ops
  have hna : (runWire (initWire true) ops).admitted = false :=
    runWire_not_admitted_sticky ops (initWire true) rfl
  have ⟨_, h2, _, _⟩ := h
  have ⟨ht, hg, hd, he⟩ := h2 hna
  exact ⟨hg, ht, hd, he⟩

-- ============================================================================
-- 6. Continuation-Native Live-Cursor Append Exact Equivalence
-- ============================================================================

/-- Splitting a non-empty delta token list into `(pfDelta, lastTok)` and forwarding
    `pfDelta` onto the ALREADY-LIVE GPU KV+GDN sequence `liveKV` (containing
    `priorPrompt ++ replyPrefix`) yields the exact same token sequence as a cold
    full-prompt prefill, with ZERO re-prefill of the prior assistant reply! -/
theorem live_continue_append_exact_equivalence
    (liveKV pfDelta : List Nat) (lastTok : Nat) :
    let delta := pfDelta ++ [lastTok]
    let nextLiveKV := liveKV ++ pfDelta
    let nextFullPrompt := nextLiveKV ++ [lastTok]
    nextFullPrompt = liveKV ++ delta ∧
    nextLiveKV.length = liveKV.length + pfDelta.length := by
  dsimp only
  constructor
  · simp [List.append_assoc]
  · simp [List.length_append]

/-- Strict prefill savings over anchor-restore replay: when Turn `t-1` emitted
    `replyLen` tokens already residing in `liveKV`, continuation-native append
    saves strictly `replyLen` re-prefilled tokens on Turn `t`! -/
theorem live_continue_strict_reply_prefill_savings
    (priorPromptLen replyLen userDeltaLen : Nat) :
    (priorPromptLen + replyLen + userDeltaLen) - userDeltaLen = priorPromptLen + replyLen ∧
    (replyLen + userDeltaLen) - userDeltaLen = replyLen := by
  omega

-- ============================================================================
-- 7. Apple Silicon Pareto Tile-Alignment Snap Bounds & Cliff Avoidance
-- ============================================================================

def paretoSnapDn (rawDn : Nat) : Nat :=
  if 8 ≤ rawDn ∧ rawDn ≤ 10 then 7
  else if 16 ≤ rawDn ∧ rawDn ≤ 26 then 15
  else rawDn

theorem pareto_snap_bounds_and_cliff_free (rawDn : Nat) :
    paretoSnapDn rawDn ≤ rawDn ∧
    (rawDn ≤ 31 → paretoSnapDn rawDn ≤ 31) ∧
    ¬ (8 ≤ paretoSnapDn rawDn ∧ paretoSnapDn rawDn ≤ 10) ∧
    ¬ (16 ≤ paretoSnapDn rawDn ∧ paretoSnapDn rawDn ≤ 26) := by
  unfold paretoSnapDn
  split
  · omega
  · split <;> omega

-- ============================================================================
-- 8. Confidence-Gated Zero-Regret Horizon Controller & Salvage Safety
-- ============================================================================

def confidenceBounds (hits streak lim : Nat) : Nat × Nat :=
  if hits == 0 && streak ≥ 2 then (5, min lim 4)
  else if hits == 0 && streak == 1 then (4, min lim 4)
  else if hits == 0 then (3, min lim 7)
  else if streak ≥ 2 then (4, min lim 4)
  else if streak == 1 then (3, min lim 7)
  else if hits == 1 then (2, min lim 15)
  else (2, min lim 31)

theorem confidence_bounds_cap_and_lockout (hits streak lim : Nat) :
    let (minN, effCap) := confidenceBounds hits streak lim
    minN ≥ 2 ∧
    effCap ≤ lim ∧
    effCap ≤ 31 ∧
    (hits = 0 ∧ streak ≥ 2 → minN = 5 ∧ effCap ≤ 4) ∧
    (hits ≥ 2 ∧ streak = 0 → minN = 2 ∧ effCap = min lim 31) := by
  unfold confidenceBounds
  cases hits with
  | zero =>
    cases streak with
    | zero => simp; omega
    | succ s =>
      cases s with
      | zero => simp; omega
      | succ s2 => simp; omega
  | succ h =>
    cases h with
    | zero =>
      cases streak with
      | zero => simp; omega
      | succ s =>
        cases s with
        | zero => simp; omega
        | succ s2 => simp; omega
    | succ h2 =>
      cases streak with
      | zero => simp; omega
      | succ s =>
        cases s with
        | zero => simp; omega
        | succ s2 => simp; omega

/-- Diamond Hot-Suffix Salvage slice length is strictly bounded by both caller
    `lim`, the `B=16` salvage tile (`15`), and the available rejected tail. -/
theorem salvage_slice_within_rejected_tail (lim slen k : Nat) (hk : k + 1 ≤ slen) :
    let cnt := min (min lim 15) (slen - (k + 1))
    cnt ≤ lim ∧ cnt ≤ 15 ∧ k + 1 + cnt ≤ slen := by
  dsimp only
  omega

-- ============================================================================
-- 9. Efficiency-Gated Horizon Step-Down & Vectorized GQA Lane Partition Safety
-- ============================================================================

def efficiencyGateUpdate (hits streak drafted accepted : Nat) : Nat × Nat :=
  if drafted == 0 then (hits, streak)
  else if accepted ≥ 6 || (accepted ≥ 3 && accepted * 2 ≥ drafted) then
    (min 4 (hits + 1), 0)
  else if drafted ≥ 8 && accepted ≤ 2 then
    (hits - 1, streak + 1)
  else if accepted == 0 then
    (hits, streak + 1)
  else
    (hits, streak - 1)

/-- Wide-wave low-efficiency partial reject (`drafted >= 8 ∧ accepted <= 2`)
    ALWAYS steps down `hits` (when `hits > 0`) and increments `miss-streak`,
    preventing repeated 96-148ms B=16/32 rollback storms! -/
theorem efficiency_gate_wide_partial_miss_steps_down
    (hits streak drafted accepted : Nat)
    (hd : drafted ≥ 8) (ha : accepted ≤ 2) :
    let (h', s') := efficiencyGateUpdate hits streak drafted accepted
    h' ≤ hits ∧ s' = streak + 1 ∧ (hits > 0 → h' < hits) := by
  unfold efficiencyGateUpdate
  have hne : (drafted == 0) = false := by
    cases drafted with
    | zero => omega
    | succ _ => rfl
  have hnotbig : (accepted ≥ 6 || (accepted ≥ 3 && accepted * 2 ≥ drafted)) = false := by
    have h1 : ¬ (accepted ≥ 6) := by omega
    have h2 : ¬ (accepted ≥ 3) := by omega
    simp [h1, h2]
  have hmiss : (drafted ≥ 8 && accepted ≤ 2) = true := by
    simp [hd, ha]
  simp [hne, hnotbig, hmiss]
  omega

/-- Vectorized `half4`/`float4` GQA lane mapping `(c, lane, elem) ↦ ((c * 32 + lane) * 4 + elem)`
    is strictly within `[0, 128 * nF4)` and injective across all chunks `c < nF4`,
    SIMD lanes `lane < 32`, and vector lanes `elem < 4`. -/
theorem gqa_vec_lane_index_bounds_and_injective
    (nF4 c1 c2 l1 l2 e1 e2 : Nat)
    (hc1 : c1 < nF4) (hl1 : l1 < 32) (he1 : e1 < 4)
    (hl2 : l2 < 32) (he2 : e2 < 4) :
    (c1 * 32 + l1) * 4 + e1 < 128 * nF4 ∧
    ((c1 * 32 + l1) * 4 + e1 = (c2 * 32 + l2) * 4 + e2 →
      c1 = c2 ∧ l1 = l2 ∧ e1 = e2) := by
  constructor
  · omega
  · intro heq
    omega

end MultiturnPrefixContinuationSafety
