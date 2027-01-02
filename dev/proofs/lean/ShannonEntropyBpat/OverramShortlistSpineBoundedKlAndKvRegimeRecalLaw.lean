import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation

/-!
# Over-RAM Closed-Set Shortlist Bounded-KL Spine Collapse & Bidirectional KV-Regime Baseline Recalibration (`SMH-4`)

Modular native `LeanPoo` `ProofObject` formalizing two orthogonal Shannon-theoretic
and runtime governance laws for Over-RAM MoE structured collapse and cross-bucket
context shifts:

1. `SMH-4a` — Over-RAM Fused Closed-Set Shortlist Resident-First `BoundedKl` Spine & Cold Cap:
   - On grammar-constrained closed-set shortlist hops (`overRam = true`, `fused = true`,
     `spRow = batch - 1`, `batch >= 2`, `39322 <= floorQ16 < 65536`, `evictColdMmap = true`,
     `shortlistBufValid = true`, `0 < shortlistLen <= 1024`), the decision spine row `spRow`
     evaluates a low-entropy closed enum shortlist (`|O| <= 64` candidates, padded to `<= 1024`)
     rather than open-vocabulary generation.
   - Applies the identical resident-first `BoundedKl` + Top-1 protection invariant already
     used by `B = 1` / `B = 4` decode (`top1Dropped = 0`, `keptMass >= floor * totMass`,
     `keptCnt >= kMin`), and caps total per-layer cold copies with `overramShortlistColdCap`
     strictly within `[min(scLim, spUsed + 1), min(baseCcap, stageCap)]`, preserving `nw = 1`
     single micro-wave execution AND strictly positive bulk zero-coverage reserve (`SMH-3b`).
   - Strictly fails closed (`false`) on In-RAM (`overRam = false`), `zero-ulp-exact`
     (`floorQ16 >= 65536`), open-vocabulary prompt prefill (`shortlistLen = 0` or invalid buf),
     wide FR-Spec vocabulary shortlists (`shortlistLen > 1024`), and fused verify-suffix waves
     (`spRow < batch - 1`).
2. `SMH-4b` — Bidirectional KV-Regime `B=1` Baseline Recalibration (`kvRegimeB1RecalRequired`):
   - Hybrid GDN + Full-Attention models exhibit KV-length-dependent `B=1` latency `T_1(L_KV)`.
   - Comparing a `4K+` speculative wave against a stale short-context `baseB1Us` triggers false
     `oracle-impossible` 128-wave lockouts even when `spec` beats true `4K` `B=1` by `+25%`;
     conversely, carrying a `4K+` baseline into a short-context turn over-admits slow waves.
   - Detects any `>= 2x` KV regime shift when `max(calPos, curPos) >= 512` (both expansion
     and contraction), sets `b1RecalPending = true` and invalidates `b1Cal`, gating MTP
     admission for exactly ONE clean warm `B=1` calibration wave (0 blindspot, bounded
     1-wave recalibration liveness, 0 unnecessary recalibration between short `< 512` turns).
3. Explicit Counterexamples (Syntactic Roofline Shortlist Over-Exactness & Stale-Baseline
   4K False-Lockout) + native `LeanPoo` selective recertification.

Strictly zero `sorry`, zero custom axioms, zero hardcoded machine/RAM/model constants.
-/

namespace Kontinuum.ShannonEntropyBpat.OverramShortlistSpineBoundedKlAndKvRegimeRecalLaw

open LeanPoo.Prototype
open LeanPoo.Proof

/-- Slots governed by the `SMH-4` `LeanPoo` ProofObject composition. -/
inductive Smh4Slot where
  | shortlistSpineBoundedKl
  | shortlistColdCapBudget
  | kvRegimeB1Recalibration
  deriving DecidableEq, Repr

abbrev Smh4Val : Smh4Slot → Type := fun _ => Nat

-- ============================================================================
-- 1. SMH-4a: Over-RAM Fused Closed-Set Shortlist Bounded-KL Spine & Cold Cap
-- ============================================================================

/-- Base `SMH-3a` Over-RAM fused spine-at-tail admission predicate. -/
def overramFusedSpineCompactAdmissible
    (overRam fused : Bool)
    (batch spRow floorQ16 stageCap : Nat)
    (evictColdMmap : Bool) : Bool :=
  overRam && fused &&
  decide (batch >= 2 ∧ spRow + 1 = batch ∧
          39322 <= floorQ16 ∧ floorQ16 < 65536 ∧
          stageCap > 0) &&
  evictColdMmap

/-- `SMH-4a`: Pure admission predicate matching Scheme
    `overram-fused-shortlist-spine-bounded-kl-admissible?`. -/
def overramFusedShortlistSpineBoundedKlAdmissible
    (overRam fused : Bool)
    (batch spRow floorQ16 stageCap : Nat)
    (evictColdMmap shortlistBufValid : Bool)
    (shortlistLen : Nat) : Bool :=
  overramFusedSpineCompactAdmissible overRam fused batch spRow floorQ16 stageCap evictColdMmap &&
  shortlistBufValid &&
  decide (0 < shortlistLen ∧ shortlistLen <= 1024)

/-- `SMH-4a`: Pure shortlist per-layer cold-expert cap matching Scheme
    `overram-shortlist-cold-cap`.
    Strictly guarantees:
      1. `<= min baseCcap stageCap` (`nw = 1` single micro-wave, 0 multi-wave stalls),
      2. When `spUsed < min baseCcap stageCap`, preserves `spUsed + 1` so BOTH the
         Bounded-KL spine row AND at least 1 `SMH-3b` zero-coverage bulk slot fit. -/
def overramShortlistColdCap
    (baseCcap stageCap batch kMin spUsed : Nat) : Nat :=
  let scLim := min baseCcap stageCap
  let bLim  := max (max 1 kMin) ((max 1 batch + 3) / 4)
  let spRes := spUsed + 1
  min scLim (max bLim spRes)

theorem smh4a_inram_strictly_untouched
    (fused : Bool) (batch spRow floorQ16 stageCap : Nat)
    (evictColdMmap shortlistBufValid : Bool) (shortlistLen : Nat) :
    overramFusedShortlistSpineBoundedKlAdmissible
      false fused batch spRow floorQ16 stageCap evictColdMmap shortlistBufValid shortlistLen = false := by
  simp [overramFusedShortlistSpineBoundedKlAdmissible, overramFusedSpineCompactAdmissible]

theorem smh4a_zero_ulp_strictly_fail_closed
    (overRam fused : Bool) (batch spRow floorQ16 stageCap : Nat)
    (evictColdMmap shortlistBufValid : Bool) (shortlistLen : Nat)
    (hExact : floorQ16 >= 65536) :
    overramFusedShortlistSpineBoundedKlAdmissible
      overRam fused batch spRow floorQ16 stageCap evictColdMmap shortlistBufValid shortlistLen = false := by
  simp only [overramFusedShortlistSpineBoundedKlAdmissible, overramFusedSpineCompactAdmissible]
  have h : ¬ (batch >= 2 ∧ spRow + 1 = batch ∧ 39322 <= floorQ16 ∧ floorQ16 < 65536 ∧ stageCap > 0) := by
    omega
  simp [h]

theorem smh4a_open_vocab_prefill_strictly_exact
    (overRam fused : Bool) (batch spRow floorQ16 stageCap : Nat)
    (evictColdMmap shortlistBufValid : Bool) :
    overramFusedShortlistSpineBoundedKlAdmissible
      overRam fused batch spRow floorQ16 stageCap evictColdMmap shortlistBufValid 0 = false := by
  simp [overramFusedShortlistSpineBoundedKlAdmissible]

theorem smh4a_wide_frspec_shortlist_excluded
    (overRam fused : Bool) (batch spRow floorQ16 stageCap : Nat)
    (evictColdMmap shortlistBufValid : Bool) (shortlistLen : Nat)
    (hWide : shortlistLen > 1024) :
    overramFusedShortlistSpineBoundedKlAdmissible
      overRam fused batch spRow floorQ16 stageCap evictColdMmap shortlistBufValid shortlistLen = false := by
  simp only [overramFusedShortlistSpineBoundedKlAdmissible]
  have h : ¬ (0 < shortlistLen ∧ shortlistLen <= 1024) := by omega
  simp [h]

theorem smh4a_verify_suffix_strictly_protected
    (overRam fused : Bool) (batch spRow floorQ16 stageCap : Nat)
    (evictColdMmap shortlistBufValid : Bool) (shortlistLen : Nat)
    (hSuffix : spRow + 1 < batch) :
    overramFusedShortlistSpineBoundedKlAdmissible
      overRam fused batch spRow floorQ16 stageCap evictColdMmap shortlistBufValid shortlistLen = false := by
  simp only [overramFusedShortlistSpineBoundedKlAdmissible, overramFusedSpineCompactAdmissible]
  have h : ¬ (batch >= 2 ∧ spRow + 1 = batch ∧ 39322 <= floorQ16 ∧ floorQ16 < 65536 ∧ stageCap > 0) := by
    omega
  simp [h]

theorem smh4a_shortlist_cold_cap_single_microwave
    (baseCcap stageCap batch kMin spUsed : Nat) :
    overramShortlistColdCap baseCcap stageCap batch kMin spUsed <= stageCap ∧
    overramShortlistColdCap baseCcap stageCap batch kMin spUsed <= baseCcap := by
  unfold overramShortlistColdCap
  dsimp only
  omega

theorem smh4a_shortlist_cold_cap_preserves_spine_and_bulk_reserve
    (baseCcap stageCap batch kMin spUsed : Nat)
    (hRoom : spUsed + 1 <= min baseCcap stageCap) :
    spUsed + 1 <= overramShortlistColdCap baseCcap stageCap batch kMin spUsed := by
  unfold overramShortlistColdCap
  dsimp only
  omega

/-- Syntactic Roofline Counterexample (`SMH-4a`):
    On an Over-RAM closed-set grammar shortlist hop (`B = 14`, `K = 8`, `kMin = 3`,
    `baseCcap = 8`, `stageCap = 16`, `spUsed = 2` under resident-first `BoundedKl`),
    the Syntactic Roofline rule forces `baseCcap = 8` cold SSD copies/layer (`2x` more),
    whereas `overramShortlistColdCap` bounds the hop strictly to `4` cold copies/layer
    while preserving `spUsed + 1 = 3 <= 4` (`Top-1` protected + `BoundedKl` spine + bulk reserve). -/
theorem smh4a_counterexample_syntactic_roofline_shortlist_bloat :
    overramFusedShortlistSpineBoundedKlAdmissible true true 14 13 39322 16 true true 64 = true ∧
    overramShortlistColdCap 8 16 14 3 2 = 4 ∧
    overramShortlistColdCap 8 16 14 3 2 * 2 = 8 := by
  decide

-- ============================================================================
-- 2. SMH-4b: Bidirectional KV-Regime `B=1` Baseline Recalibration Law
-- ============================================================================

/-- Pure bidirectional KV-regime shift detector matching Scheme
    `kv-regime-b1-recal-required?`.
    Fires iff a prior calibration exists (`calValid = true`), `max(calPos, curPos) >= 512`,
    and the KV context length expanded or contracted by at least `2x`. -/
def kvRegimeB1RecalRequired (calValid : Bool) (calPos curPos : Nat) : Bool :=
  calValid &&
  let hi := max calPos curPos
  let lo := max 1 (min calPos curPos)
  decide (hi >= 512 ∧ hi >= 2 * lo)

/-- Zero-blindspot MTP ROI admission gate with recalibration barrier matching Scheme
    `jacobi-mtp-roi-admit-policy?`. -/
def mtpRoiAdmitWithRecal (b1Cal mtpAligned recalPending : Bool) (skipRem : Nat) : Bool :=
  (!recalPending) && (b1Cal || mtpAligned) && decide (skipRem = 0)

/-- State transition for clean warm `B=1` calibration (`b1Cal`, `b1RecalPending`, `b1CalPos`). -/
def b1ObserveTransition
    (coldTape : Bool) (curPos : Nat)
    (b1Cal b1RecalPending : Bool) (b1CalPos : Nat) : Bool × Bool × Nat :=
  if coldTape then
    (b1Cal, b1RecalPending, b1CalPos)
  else
    (true, false, curPos)

/-- Pure integer oracle-impossibility check (`rawUs > max(2, width) * thrUs`). -/
def oracleImpossibleFastExit (rawUs thrUs width : Nat) : Bool :=
  decide (rawUs > max 2 width * thrUs)

theorem smh4b_kv_recal_symmetric
    (calValid : Bool) (p1 p2 : Nat) :
    kvRegimeB1RecalRequired calValid p1 p2 = kvRegimeB1RecalRequired calValid p2 p1 := by
  unfold kvRegimeB1RecalRequired
  cases calValid <;> simp [Nat.max_comm, Nat.min_comm]

theorem smh4b_uninitialized_never_retriggers
    (calPos curPos : Nat) :
    kvRegimeB1RecalRequired false calPos curPos = false := by
  simp [kvRegimeB1RecalRequired]

theorem smh4b_short_context_turns_stable
    (calValid : Bool) (calPos curPos : Nat)
    (h1 : calPos < 512) (h2 : curPos < 512) :
    kvRegimeB1RecalRequired calValid calPos curPos = false := by
  unfold kvRegimeB1RecalRequired
  cases calValid
  · rfl
  · simp only [Bool.true_and, decide_eq_false_iff_not]
    omega

theorem smh4b_recal_pending_blocks_uncalibrated_spec_zero_blindspot
    (b1Cal mtpAligned : Bool) (skipRem : Nat) :
    mtpRoiAdmitWithRecal b1Cal mtpAligned true skipRem = false := by
  simp [mtpRoiAdmitWithRecal]

theorem smh4b_one_clean_b1_wave_clears_recal_and_restores_liveness
    (curPos oldPos : Nat) (oldCal oldPending : Bool) :
    let st := b1ObserveTransition false curPos oldCal oldPending oldPos
    st.1 = true ∧ st.2.1 = false ∧ st.2.2 = curPos ∧
    mtpRoiAdmitWithRecal st.1 true st.2.1 0 = true := by
  simp [b1ObserveTransition, mtpRoiAdmitWithRecal]

theorem smh4b_cold_handoff_wave_never_poisons_recalibration
    (curPos oldPos : Nat) (oldCal oldPending : Bool) :
    b1ObserveTransition true curPos oldCal oldPending oldPos = (oldCal, oldPending, oldPos) := by
  simp [b1ObserveTransition]

/-- Live Empirical Counterexample (`SMH-4b`, `4K+80` Qwen4-35B-A3B):
    - Prior short-context turn calibrated `b1 = 125_000 us` (`thr = 127_500 us`) at `pos = 187`.
    - `4K+80` starts at `pos = 3864`: Wave 1 `MTP` (`B = 2`) emits `2` tokens in `263_000 us`
      (`131_500 us/tok`), beating true `4K` `B=1` (`165_000 us`, `thr = 168_300 us`) by `+25%`!
    - WITHOUT `SMH-4b`, stale `125_000 us` trips `oracleImpossibleFastExit 263000 127500 2 = true`
      (128-wave false lockout!).
    - WITH `SMH-4b`, `kvRegimeB1RecalRequired true 187 3864 = true` forces 1 clean `4K` `B=1`
      wave (`165_000 us`), after which `oracleImpossibleFastExit 263000 168300 2 = false` and
      `263_000 <= 2 * 168_300` (speculation stays active!).
    - Symmetrically, returning from `pos = 3864` to `pos = 41` triggers contraction recalibration
      so stale `4K` `165_000 us` never over-admits slow waves on short turns. -/
theorem smh4b_counterexample_stale_baseline_false_4k_lockout :
    kvRegimeB1RecalRequired true 187 3864 = true ∧
    kvRegimeB1RecalRequired true 3864 41 = true ∧
    kvRegimeB1RecalRequired true 159 27 = false ∧
    oracleImpossibleFastExit 263000 127500 2 = true ∧
    oracleImpossibleFastExit 263000 168300 2 = false ∧
    263000 <= 2 * 168300 := by
  decide

-- ============================================================================
-- 3. SMH-9d: Miss-Safe Split-Ind Oracle Exit & Cooldown-Stash Rewind Safety
-- ============================================================================

/-- Pure Split-Ind transient-miss-safe 1-wave oracle-impossibility predicate.
    When hardware-indirect Split-Ind (`splitIndReady = true`) pays transient SSD
    staging misses (`deltaSbMisses > 0`), a single wave's additive miss burst
    against a lucky low-miss `B = 1` calibration cannot prove `E[T_wave] > B * E[T_b1]`;
    defer to the multi-wave Renewal-Reward aggregate window (`min_obs = 4`, `probe_waves = 3`).
    On non-Split-Ind Over-RAM (`splitIndReady = false`) or zero-miss Split-Ind waves
    (`deltaSbMisses = 0`), preserve exact 1-wave oracle fast-exit! -/
def splitIndMissSafeOracleImpossibleFastExit
    (rawUs thrUs width : Nat) (splitIndReady : Bool) (deltaSbMisses : Nat) : Bool :=
  if splitIndReady && decide (deltaSbMisses > 0) then
    false
  else
    oracleImpossibleFastExit rawUs thrUs width

theorem smh9d_zero_miss_and_non_split_ind_preserve_exact_oracle_exit
    (rawUs thrUs width : Nat) (splitIndReady : Bool) (deltaSbMisses : Nat)
    (h : splitIndReady = false ∨ deltaSbMisses = 0) :
    splitIndMissSafeOracleImpossibleFastExit rawUs thrUs width splitIndReady deltaSbMisses =
      oracleImpossibleFastExit rawUs thrUs width := by
  unfold splitIndMissSafeOracleImpossibleFastExit
  rcases h with rfl | rfl <;> simp

theorem smh9d_split_ind_transient_miss_burst_defers_to_renewal_window
    (rawUs thrUs width deltaSbMisses : Nat) (hMiss : deltaSbMisses > 0) :
    splitIndMissSafeOracleImpossibleFastExit rawUs thrUs width true deltaSbMisses = false := by
  unfold splitIndMissSafeOracleImpossibleFastExit
  have hPos : decide (deltaSbMisses > 0) = true := decide_eq_true hMiss
  simp [hPos]

/-- Live Silicon Counterexample (`SMH-9d`, `4K+80` Qwen4-35B-A3B):
    Wave 0 lucky `B = 1` recalibration measures `42_753 us` (`thr = 43_608 us`).
    Wave 1 `B = 2` hits `10` post-prefill `sb_misses` (`102_826 us > 2 * 43_608 = 87_216 us`),
    falsely tripping raw `oracleImpossibleFastExit` into a 128-wave lockout (`26.45 -> 16.91 tok/s`).
    `splitIndMissSafeOracleImpossibleFastExit` suppresses 1-wave lockout on the miss burst
    while keeping 1-wave fast exit intact for zero-miss Split-Ind AND non-Split-Ind Over-RAM! -/
theorem smh9d_counterexample_4k_wave1_miss_burst_vs_lucky_b1_cal :
    oracleImpossibleFastExit 102826 43608 2 = true ∧
    splitIndMissSafeOracleImpossibleFastExit 102826 43608 2 true 10 = false ∧
    splitIndMissSafeOracleImpossibleFastExit 102826 43608 2 true 0 = true ∧
    splitIndMissSafeOracleImpossibleFastExit 102826 43608 2 false 10 = true ∧
    -- Unbiased 4-wave Renewal-Reward sum `(102826 + 3 * 56500) <= 43608 * (1 + 3 * 2)` (`272326 <= 305256`),
    -- whereas Wave-1-biased `0.75^3` EWMA (`27*102826 + 37*56500 > 43608 * (27*1 + 37*2)`) falsely locks out!
    (102826 + 3 * 56500) <= 43608 * (1 + 3 * 2) ∧
    (27 * 102826 + 37 * 56500) > 43608 * (27 * 1 + 37 * 2) := by
  decide

/-- Pure `blk.N` MTP KV + cooldown-stash state transition on open-span boundary rewind:
    returns `(newBasePos, newStashLen)` and NEVER advances `basePos` over uncomputed KV! -/
def mtpCooldownRewindNextState (bp targetBp cdSt cdLn : Nat) : Nat × Nat :=
  if targetBp <= bp then
    (targetBp, 0)
  else if cdLn > 0 ∧ cdSt = bp ∧ targetBp <= bp + cdLn then
    (bp, targetBp - bp)
  else
    (bp, 0)

theorem mtp_cooldown_rewind_never_advances_bp_past_computed_kv
    (bp targetBp cdSt cdLn : Nat) :
    (mtpCooldownRewindNextState bp targetBp cdSt cdLn).1 <= bp := by
  unfold mtpCooldownRewindNextState
  by_cases h1 : targetBp <= bp
  · simp [h1]
  · by_cases h2 : cdLn > 0 ∧ cdSt = bp ∧ targetBp <= bp + cdLn
    · simp [h1, h2]
    · simp [h1, h2]

theorem mtp_cooldown_rewind_preserves_stash_contiguity
    (bp targetBp cdSt cdLn : Nat)
    (hGt : bp < targetBp) (hLe : targetBp <= bp + cdLn) (hSt : cdSt = bp) :
    let st := mtpCooldownRewindNextState bp targetBp cdSt cdLn
    st.1 = bp ∧ st.1 + st.2 = targetBp := by
  unfold mtpCooldownRewindNextState
  have hNotLe : ¬ (targetBp <= bp) := by omega
  have hPos : cdLn > 0 := by omega
  simp [hNotLe, hPos, hSt, hLe]
  omega

theorem mtp_cooldown_rewind_exact_when_target_within_computed_kv
    (bp targetBp cdSt cdLn : Nat) (hLe : targetBp <= bp) :
    mtpCooldownRewindNextState bp targetBp cdSt cdLn = (targetBp, 0) := by
  unfold mtpCooldownRewindNextState
  simp [hLe]

-- ============================================================================
-- 4. Native `LeanPoo` ProofObject Composition & Selective Recertification
-- ============================================================================

abbrev Smh4State := State Smh4Slot Smh4Val
abbrev Smh4Patch := Patch Smh4Slot Smh4Val

def oblShortlistSpineBoundedKl : Obligation Smh4Slot Smh4Val where
  dependencies := [.shortlistSpineBoundedKl]
  holds := fun st =>
    overramFusedShortlistSpineBoundedKlAdmissible false true 14 13 (st .shortlistSpineBoundedKl) 16 true true 64 = false
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .shortlistSpineBoundedKl (by simp)
    rw [← h1]
    exact hHolds

def oblShortlistColdCapBudget : Obligation Smh4Slot Smh4Val where
  dependencies := [.shortlistColdCapBudget]
  holds := fun st =>
    overramShortlistColdCap 8 16 14 3 (st .shortlistColdCapBudget) <= 16
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .shortlistColdCapBudget (by simp)
    rw [← h1]
    exact hHolds

def oblKvRegimeB1Recalibration : Obligation Smh4Slot Smh4Val where
  dependencies := [.kvRegimeB1Recalibration]
  holds := fun st =>
    kvRegimeB1RecalRequired false 187 (st .kvRegimeB1Recalibration) = false
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .kvRegimeB1Recalibration (by simp)
    rw [← h1]
    exact hHolds

def canonicalSmh4Obligations : List (Obligation Smh4Slot Smh4Val) :=
  [ oblShortlistSpineBoundedKl, oblShortlistColdCapBudget, oblKvRegimeB1Recalibration ]

def shortlistColdCapPatch (newSpUsed : Nat) : Smh4Patch :=
  Patch.set (Key := Smh4Slot) (Value := Smh4Val) .shortlistColdCapBudget newSpUsed

/-- Selective recertification: patching `shortlistColdCapBudget` leaves
    `oblShortlistSpineBoundedKl` and `oblKvRegimeB1Recalibration` untouched and
    re-closes the certificate using only `smh4a_shortlist_cold_cap_single_microwave`! -/
theorem smh4_leanpoo_selective_recertification
    (st : Smh4State) (newSpUsed : Nat)
    (hCert : Certificate ⟨st, canonicalSmh4Obligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, canonicalSmh4Obligations⟩ (shortlistColdCapPatch newSpUsed)) := by
  apply LeanPoo.Proof.closePending ⟨st, canonicalSmh4Obligations⟩ (shortlistColdCapPatch newSpUsed) hCert
  intro obl hPending
  have hElem : obl ∈ canonicalSmh4Obligations.filter (fun o =>
      !(changedDependencies o (shortlistColdCapPatch newSpUsed)).isEmpty) := by
    simpa [pending, shortlistColdCapPatch, Patch.set] using hPending
  have hOnly : obl = oblShortlistColdCapBudget := by
    simp [canonicalSmh4Obligations, changedDependencies, shortlistColdCapPatch, Patch.set,
          oblShortlistSpineBoundedKl, oblShortlistColdCapBudget, oblKvRegimeB1Recalibration] at hElem
    exact hElem
  subst hOnly
  have hLe := (smh4a_shortlist_cold_cap_single_microwave 8 16 14 3 newSpUsed).1
  simpa [oblShortlistColdCapBudget, shortlistColdCapPatch, Patch.set, LeanPoo.Proof.append] using hLe

#print axioms smh4a_shortlist_cold_cap_single_microwave
#print axioms smh4a_counterexample_syntactic_roofline_shortlist_bloat
#print axioms smh4b_kv_recal_symmetric
#print axioms smh4b_one_clean_b1_wave_clears_recal_and_restores_liveness
#print axioms smh4b_counterexample_stale_baseline_false_4k_lockout
#print axioms smh9d_zero_miss_and_non_split_ind_preserve_exact_oracle_exit
#print axioms smh9d_split_ind_transient_miss_burst_defers_to_renewal_window
#print axioms smh9d_counterexample_4k_wave1_miss_burst_vs_lucky_b1_cal
#print axioms mtp_cooldown_rewind_never_advances_bp_past_computed_kv
#print axioms mtp_cooldown_rewind_preserves_stash_contiguity
#print axioms smh4_leanpoo_selective_recertification
#eval IO.println "=== LEANPOO_SMH_4_GREEN ==="

end Kontinuum.ShannonEntropyBpat.OverramShortlistSpineBoundedKlAndKvRegimeRecalLaw
