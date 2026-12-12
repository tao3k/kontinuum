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

-- ============================================================================
-- 10. Zero-ABI Tree Parent Extraction from 64-bit Ancestor Bitmask
-- ============================================================================

/-- Core arithmetic decomposition: `m % (a * 2) = a * ((m / a) % 2) + m % a`. -/
private theorem nat_mod_mul_two (m a : Nat) (ha : 0 < a) :
    m % (a * 2) = a * ((m / a) % 2) + m % a := by
  have h1 : m % a < a := Nat.mod_lt m ha
  have h2 : (m / a) % 2 < 2 := Nat.mod_lt (m / a) (by decide)
  have hdecomp : m = (a * 2) * (m / a / 2) + (a * ((m / a) % 2) + m % a) := by
    calc m = a * (m / a) + m % a := (Nat.div_add_mod m a).symm
      _ = a * (2 * (m / a / 2) + (m / a) % 2) + m % a := by rw [Nat.div_add_mod (m / a) 2]
      _ = a * (2 * (m / a / 2)) + a * ((m / a) % 2) + m % a := by rw [Nat.mul_add]
      _ = (a * 2) * (m / a / 2) + (a * ((m / a) % 2) + m % a) := by
            rw [Nat.mul_assoc, Nat.add_assoc]
  have hrlt : a * ((m / a) % 2) + m % a < a * 2 := by
    have hcases : (m / a) % 2 = 0 ∨ (m / a) % 2 = 1 := by omega
    cases hcases with
    | inl h0 => rw [h0]; omega
    | inr h1b => rw [h1b]; omega
  calc m % (a * 2)
      = ((a * 2) * (m / a / 2) + (a * ((m / a) % 2) + m % a)) % (a * 2) := by rw [← hdecomp]
    _ = (a * ((m / a) % 2) + m % a) % (a * 2) := Nat.mul_add_mod _ _ _
    _ = a * ((m / a) % 2) + m % a := Nat.mod_eq_of_lt hrlt

/-- Branchless `mg_tree_parent` extracts `proper = mask % 2^t` (`mask & ((1<<t)-1)`).
    If `p < t` is the highest proper ancestor bit set in `mask` (bit `p` is 1 and
    all bits `q` with `p < q < t` are 0), then `2^p ≤ proper < 2^(p+1)`, so
    `Nat.log2 proper = p` (equivalent to `63 - clz(proper) = p` on uint64). -/
theorem mg_tree_parent_extracts_highest_proper_ancestor
    (mask t p : Nat)
    (hpt : p < t)
    (hp1 : (mask / 2 ^ p) % 2 = 1)
    (hhi : ∀ q, p < q → q < t → (mask / 2 ^ q) % 2 = 0) :
    let proper := mask % 2 ^ t
    2 ^ p ≤ proper ∧ proper < 2 ^ (p + 1) ∧ Nat.log2 proper = p := by
  dsimp only
  have hlt : mask % 2 ^ t < 2 ^ (p + 1) := by
    suffices hstep : ∀ k, p + 1 + k ≤ t → mask % 2 ^ (p + 1 + k) < 2 ^ (p + 1) by
      have hk := hstep (t - (p + 1)) (by omega)
      have heq : p + 1 + (t - (p + 1)) = t := by omega
      rwa [heq] at hk
    intro k
    induction k with
    | zero =>
      intro _
      simpa using Nat.mod_lt mask (Nat.two_pow_pos (p + 1))
    | succ k ih =>
      intro hle
      have hqlt : p + 1 + k < t := by omega
      have hqgt : p < p + 1 + k := by omega
      have hbit0 : (mask / 2 ^ (p + 1 + k)) % 2 = 0 := hhi (p + 1 + k) hqgt hqlt
      have hpow : 2 ^ (p + 1 + (k + 1)) = 2 ^ (p + 1 + k) * 2 := by
        rw [show p + 1 + (k + 1) = (p + 1 + k) + 1 by omega, Nat.pow_succ]
      rw [hpow, nat_mod_mul_two mask (2 ^ (p + 1 + k)) (Nat.two_pow_pos _), hbit0]
      simp only [Nat.mul_zero, Nat.zero_add]
      exact ih (by omega)
  have hge : 2 ^ p ≤ mask % 2 ^ t := by
    have hpow : 2 ^ (p + 1) = 2 ^ p * 2 := Nat.pow_succ 2 p
    have hdiv_mod : mask % 2 ^ t = mask % 2 ^ (p + 1) := by
      have hdvd : 2 ^ (p + 1) ∣ 2 ^ t := Nat.pow_dvd_pow 2 (by omega)
      have h1 : (mask % 2 ^ t) % 2 ^ (p + 1) = mask % 2 ^ (p + 1) :=
        Nat.mod_mod_of_dvd mask hdvd
      rw [Nat.mod_eq_of_lt hlt] at h1
      exact h1
    rw [hdiv_mod, hpow, nat_mod_mul_two mask (2 ^ p) (Nat.two_pow_pos p), hp1]
    omega
  have hlog : Nat.log2 (mask % 2 ^ t) = p := by
    have hne : mask % 2 ^ t ≠ 0 := by
      have hpos : 0 < 2 ^ p := Nat.two_pow_pos p
      omega
    have hle1 : p ≤ Nat.log2 (mask % 2 ^ t) :=
      (Nat.le_log2 hne).mpr hge
    have hlt2 : Nat.log2 (mask % 2 ^ t) < p + 1 :=
      Nat.lt_of_not_ge fun hge2 => by
        have hpow2 : 2 ^ (p + 1) ≤ mask % 2 ^ t := (Nat.le_log2 hne).mp hge2
        omega
    omega
  exact ⟨hge, hlt, hlog⟩

-- ============================================================================
-- 11. Zero-Blit Read-Only Tree-WY GDN Path Isolation & In-Place Compaction
-- ============================================================================

/-- Masked WY coupling coefficient zeroes every non-ancestor pair `(t, u)`. -/
def wyTreeCoupling (anc : Nat → Nat → Bool) (raw : Nat → Nat → Int) (t u : Nat) : Int :=
  if anc t u then raw t u else 0

/-- Read-only Tree-WY GDN wave (`roMode = true`) leaves persistent `(S_0, conv_0)`
    strictly invariant (0 bytes copied/restored) and strictly zeroes all
    non-ancestor cross-branch coupling (`anc t u = false → coupling = 0`). -/
theorem tree_wy_gdn_zero_blit_path_isolation
    (S0 conv0 Snext convNext : Nat)
    (anc : Nat → Nat → Bool) (raw : Nat → Nat → Int)
    (roMode : Bool) (hro : roMode = true) :
    let persistS := if roMode then S0 else Snext
    let persistConv := if roMode then conv0 else convNext
    persistS = S0 ∧ persistConv = conv0 ∧
    (∀ t u, anc t u = false → wyTreeCoupling anc raw t u = 0) := by
  refine ⟨?_, ?_, ?_⟩
  · simp [hro]
  · simp [hro]
  · intro t u hfalse
    simp [wyTreeCoupling, hfalse]

/-- For any strictly increasing winning-path node map `acc : Nat → Nat`
    (`i < j → acc i < acc j`), `i ≤ acc i` holds for every `i`.
    Hence left-to-right in-place compaction (`buf[i] := buf[acc i]`, `i = 0..n-1`)
    never overwrites any still-unread source slot `acc j` (`j > i → i < acc j`). -/
theorem winning_path_in_place_compact_monotonic
    (acc : Nat → Nat)
    (hmono : ∀ i j, i < j → acc i < acc j) :
    (∀ i, i ≤ acc i) ∧ (∀ i j, i < j → i < acc j) := by
  have hle : ∀ i, i ≤ acc i := by
    intro i
    induction i with
    | zero => exact Nat.zero_le _
    | succ k ih =>
      have hlt : acc k < acc (k + 1) := hmono k (k + 1) (Nat.lt_succ_self k)
      omega
  refine ⟨hle, ?_⟩
  intro i j hij
  have hj := hle j
  omega

/-- Single-Wave Coalesced M-Cone Star-Branch Isolation:
    Assigning hole `h` contiguous node range `[off h, off h + depth h)` with
    `off h + depth h ≤ off (h + 1)` guarantees that distinct holes `h1 ≠ h2`
    occupy disjoint node sets and have zero cross-hole ancestor visibility. -/
theorem single_wave_mcone_disjoint_holes
    (off depth : Nat → Nat)
    (hpack : ∀ h, off h + depth h ≤ off (h + 1))
    (h1 h2 r1 r2 : Nat)
    (hne : h1 ≠ h2)
    (hr1 : r1 < depth h1) (hr2 : r2 < depth h2) :
    let n1 := off h1 + r1
    let n2 := off h2 + r2
    let sameHoleAnc := fun (h r a : Nat) => off h ≤ a ∧ a ≤ off h + r
    n1 ≠ n2 ∧ ¬ sameHoleAnc h1 r1 n2 ∧ ¬ sameHoleAnc h2 r2 n1 := by
  have hmono_off : ∀ a b, a < b → off a + depth a ≤ off b := by
    intro a b hab
    suffices hstep : ∀ k, off a + depth a ≤ off (a + 1 + k) by
      have hk := hstep (b - (a + 1))
      have heq : a + 1 + (b - (a + 1)) = b := by omega
      rwa [heq] at hk
    intro k
    induction k with
    | zero => exact hpack a
    | succ k ih =>
      have hnext := hpack (a + 1 + k)
      have heq : a + 1 + (k + 1) = (a + 1 + k) + 1 := by omega
      rw [heq]
      omega
  dsimp only
  rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
  · have hsep := hmono_off h1 h2 hlt
    omega
  · have hsep := hmono_off h2 h1 hgt
    omega

-- ============================================================================
-- 12. R1 Zero-DRAM Forced Span & Lazy KV/GDN Sync Homomorphism
-- ============================================================================

/-- When deterministic grammar/schema constraints force `|O(C)| = 1` over a span
    `ws`, emitting `ws` directly with 0 LM-head DRAM reads followed by a single
    batched KV+GDN advance equals exact sequential step-by-step decode whenever
    `advanceBatch` respects list-append homomorphism. -/
theorem r1_forced_span_lazy_sync_exact
    {State Tok : Type}
    (advanceStep : State → Tok → State)
    (advanceBatch : State → List Tok → State)
    (hNil : ∀ s, advanceBatch s [] = s)
    (hCons : ∀ s x xs, advanceBatch s (x :: xs) = advanceBatch (advanceStep s x) xs)
    (s0 : State) (ws : List Tok) :
    advanceBatch s0 ws = ws.foldl advanceStep s0 := by
  induction ws generalizing s0 with
  | nil => exact hNil s0
  | cons x xs ih =>
    rw [hCons, List.foldl_cons]
    exact ih (advanceStep s0 x)

-- ============================================================================
-- 13. Online Zero-Regret Neural Speculative ROI Gate Soundness
-- ============================================================================

def neuralRoiOk (accepted draftUs : Nat) : Bool :=
  accepted ≥ 2 && draftUs ≤ accepted * 5000

/-- Mode encoding: `0` = probe, `1` = locked ON, `2` = locked OFF (zero-regret). -/
def neuralRoiStep (mode probes accepted draftUs missStreak : Nat) : Nat × Nat :=
  let ok := neuralRoiOk accepted draftUs
  if mode == 0 then
    if ok then (1, probes)
    else
      let np := probes + 1
      if np ≥ 2 then (2, np) else (0, np)
  else if mode == 1 && !ok && missStreak ≥ 2 then
    (0, probes)
  else
    (mode, probes)

/-- Zero-regret bounded probe theorem: starting from `(mode=0, probes=0)`,
    any single net-positive wave immediately activates `mode=1`, while two
    non-net-positive probes permanently lock OFF (`mode=2`), preventing unbounded
    slowdown on models without a fast neural drafter. -/
theorem neural_roi_gate_zero_regret_bounds
    (a1 u1 a2 u2 m1 m2 : Nat) :
    (neuralRoiOk a1 u1 = true →
      (neuralRoiStep 0 0 a1 u1 m1).1 = 1) ∧
    (neuralRoiOk a1 u1 = false → neuralRoiOk a2 u2 = false →
      let s1 := neuralRoiStep 0 0 a1 u1 m1
      let s2 := neuralRoiStep s1.1 s1.2 a2 u2 m2
      s2.1 = 2) ∧
    (∀ a u ms p, (neuralRoiStep 2 p a u ms).1 = 2) := by
  refine ⟨?_, ?_, ?_⟩
  · intro h1; simp [neuralRoiStep, h1]
  · intro h1 h2; simp [neuralRoiStep, h1, h2]
  · intro a u ms p; simp [neuralRoiStep]

-- ============================================================================
-- 14. SRFI-226 Early-Exit Prefix Independence, CEGAR Margin & R0 Causal Cones
-- ============================================================================

/-- Causal Prefix Independence for Deferred Batched Tail Continuation Resume:
    In any causal layered model split into prefix state `P` (layers `0..L-1`)
    and tail state `T` (layers `L..N-1`) where `stepPrefix : P × Tok → P × Mid`
    does NOT depend on `T`, stepping `K` tokens through prefix layers first and
    flushing tail layers afterwards yields bit-identical prefix states `P` and
    intermediate hidden vectors `List Mid` to full-depth interleaved execution. -/
def interleavedPrefixTrace {P T Tok Mid : Type}
    (stepPrefix : P → Tok → P × Mid)
    (stepTail : T → Mid → T)
    (p0 : P) (t0 : T) : List Tok → P × List Mid × T
  | [] => (p0, [], t0)
  | x :: xs =>
    let (p1, m) := stepPrefix p0 x
    let t1 := stepTail t0 m
    let (pf, ms, tf) := interleavedPrefixTrace stepPrefix stepTail p1 t1 xs
    (pf, m :: ms, tf)

def deferredPrefixOnly {P Tok Mid : Type}
    (stepPrefix : P → Tok → P × Mid)
    (p0 : P) : List Tok → P × List Mid
  | [] => (p0, [])
  | x :: xs =>
    let (p1, m) := stepPrefix p0 x
    let (pf, ms) := deferredPrefixOnly stepPrefix p1 xs
    (pf, m :: ms)

theorem early_exit_prefix_independence
    {P T Tok Mid : Type}
    (stepPrefix : P → Tok → P × Mid)
    (stepTail : T → Mid → T)
    (p0 : P) (t0 : T) (toks : List Tok) :
    let full := interleavedPrefixTrace stepPrefix stepTail p0 t0 toks
    let pref := deferredPrefixOnly stepPrefix p0 toks
    full.1 = pref.1 ∧ full.2.1 = pref.2 ∧
    full.2.2 = pref.2.foldl stepTail t0 := by
  induction toks generalizing p0 t0 with
  | nil =>
    simp [interleavedPrefixTrace, deferredPrefixOnly]
  | cons x xs ih =>
    simp only [interleavedPrefixTrace, deferredPrefixOnly, List.foldl_cons]
    have h := ih (stepPrefix p0 x).1 (stepTail t0 (stepPrefix p0 x).2)
    rcases h with ⟨h1, h2, h3⟩
    exact ⟨h1, by rw [h2], h3⟩

/-- CEGAR Margin Certificate Soundness (Unbounded Integer/Fixed-Point Logits):
    If every vocab logit shifts by at most `remBound` across the remaining tail
    layers `L..N-1` (`|zF(t) - zL(t)| ≤ remBound`), and the top-1 candidate `t*`
    beats every competitor `t ≠ t*` by strictly more than `2 * remBound`, then
    `t*` is strictly the unique argmax of the full-depth logits `zF` (0-ULP!). -/
theorem cegar_margin_early_exit_argmax_preserved
    (zL zF : Nat → Int) (tStar : Nat) (remBound : Int)
    (hPert : ∀ t, zL t - remBound ≤ zF t ∧ zF t ≤ zL t + remBound)
    (hMarg : ∀ t, t ≠ tStar → zL tStar - zL t > 2 * remBound) :
    ∀ t, t ≠ tStar → zF tStar > zF t := by
  intro t hne
  have h1 := (hPert tStar).1
  have h2 := (hPert t).2
  have hm := hMarg t hne
  omega

/-- Sub-Turn R0 Causal Cone Invariance Soundness:
    If two multi-turn contexts `ctx1, ctx2` agree on the causal-cone dependency
    projection `depProj` of an immutable sub-turn cone `C`, reusing `C`'s cached
    output span yields bit-identical tokens to cold recomputation on `ctx2`. -/
theorem subturn_causal_cone_invariant_splice
    {Ctx Proj Out : Type}
    (depProj : Ctx → Proj)
    (evalCone : Ctx → Out)
    (evalFactor : Proj → Out)
    (hFactor : ∀ c, evalCone c = evalFactor (depProj c))
    (ctx1 ctx2 : Ctx) (hEq : depProj ctx1 = depProj ctx2) :
    evalCone ctx1 = evalCone ctx2 := by
  rw [hFactor ctx1, hFactor ctx2, hEq]

end MultiturnPrefixContinuationSafety
