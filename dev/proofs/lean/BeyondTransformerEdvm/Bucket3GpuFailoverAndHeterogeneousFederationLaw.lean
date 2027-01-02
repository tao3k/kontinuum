import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Live GPU `Σ_c^(4)` Split-Merkle `Bucket-3` Ping-Pong
`SIGKILL` Hot Takeover and Cross-Architecture `Bucket-1` Heterogeneous Lemma
Cartridge Federation with Zero-Trust `Tier-C` Byzantine Re-Anchoring
(`dev/proofs/lean/BeyondTransformerEdvm/Bucket3GpuFailoverAndHeterogeneousFederationLaw.lean`).

Covers four mechanized invariants (`B3G-1 .. B3G-4`) plus constructive
refutation of both naive header-only risk trust and active-slot in-place
overwrite via `LeanPoo.Verification.AlgorithmicRefutation.refuteOptimization_disproves`.
Zero `sorry`, zero custom `axiom`.
-/

namespace BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw

open LeanPoo.Verification

def BUCKET1_MAX_PAYLOAD : Nat := 65472
def BUCKET3_MAX_PAYLOAD : Nat := 8388544
def MARGIN_BIAS         : Nat := 1000000
def TAIL_REPLAY_CEIL    : Nat := 256

def inactivePingPongSlot (activeSlot : Nat) : Nat :=
  if activeSlot % 2 = 0 then 1 else 0

/-! ## `B3G-1`: Split-Merkle `Bucket-3` Ping-Pong Cut-Set & Torn-Slot Recovery Law -/

/-- Admission predicate for a live GPU `Σ_c^(4)` Split-Merkle slab staged into
    an inactive `Bucket-3` (`8 MiB`) Ping-Pong slot. -/
def bucket3SplitMerkleSlabAdmitted
    (weightOk layoutOk fnvOk spineOk : Bool)
    (activeSlot stagedSlot slabIdx totalSlabs payloadBytes riskMnats tauCertMnats : Nat) : Bool :=
  weightOk &&
  layoutOk &&
  fnvOk &&
  spineOk &&
  (stagedSlot == inactivePingPongSlot activeSlot) &&
  (0 < totalSlabs) &&
  (slabIdx < totalSlabs) &&
  (0 < payloadBytes) &&
  (payloadBytes <= BUCKET3_MAX_PAYLOAD) &&
  (riskMnats <= tauCertMnats)

/-- Zero-tear `Bucket-3` Ping-Pong slot selector after `SIGKILL`:
    `0` = no valid cut, `1` = recover slot 0, `2` = recover slot 1.
    Always prefers the highest untorn generation and NEVER picks a torn slot. -/
def bucket3PingPongTakeoverSelect
    (slot0Ok slot1Ok : Bool) (gen0 gen1 : Nat) : Nat :=
  let v0 := slot0Ok && decide (0 < gen0)
  let v1 := slot1Ok && decide (0 < gen1)
  if v0 && v1 then
    if gen0 <= gen1 then 2 else 1
  else if v1 then 2
  else if v0 then 1
  else 0

/-- `B3G-1a`: Inactive Ping-Pong slot is strictly disjoint from `activeSlot % 2`. -/
theorem bucket3_inactive_slot_disjoint (activeSlot : Nat) :
    inactivePingPongSlot activeSlot ≠ activeSlot % 2 := by
  unfold inactivePingPongSlot
  by_cases h : activeSlot % 2 = 0 <;> simp [h] <;> omega

/-- `B3G-1b`: Writing into the currently active Ping-Pong slot is rejected fail-closed. -/
theorem bucket3_slab_rejects_active_slot_overwrite
    (weightOk layoutOk fnvOk spineOk : Bool)
    (activeSlot slabIdx totalSlabs payloadBytes riskMnats tauCertMnats : Nat) :
    bucket3SplitMerkleSlabAdmitted
      weightOk layoutOk fnvOk spineOk
      activeSlot (activeSlot % 2) slabIdx totalSlabs payloadBytes riskMnats tauCertMnats = false := by
  unfold bucket3SplitMerkleSlabAdmitted
  have hNe : activeSlot % 2 ≠ inactivePingPongSlot activeSlot :=
    (bucket3_inactive_slot_disjoint activeSlot).symm
  have hBeq : (activeSlot % 2 == inactivePingPongSlot activeSlot) = false := beq_false_of_ne hNe
  simp [hBeq]

/-- `B3G-1c`: Oversized slabs exceeding `8,388,544 B` (`8 MiB - 64 B`) are rejected. -/
theorem bucket3_slab_rejects_oversize
    (weightOk layoutOk fnvOk spineOk : Bool)
    (activeSlot stagedSlot slabIdx totalSlabs payloadBytes riskMnats tauCertMnats : Nat)
    (hOver : BUCKET3_MAX_PAYLOAD < payloadBytes) :
    bucket3SplitMerkleSlabAdmitted
      weightOk layoutOk fnvOk spineOk
      activeSlot stagedSlot slabIdx totalSlabs payloadBytes riskMnats tauCertMnats = false := by
  unfold bucket3SplitMerkleSlabAdmitted
  have hLe : decide (payloadBytes <= BUCKET3_MAX_PAYLOAD) = false :=
    decide_eq_false (Nat.not_le.mpr hOver)
  simp [hLe]

/-- `B3G-1d`: If slot 1 is torn mid-`SIGKILL` (`slot1Ok = false`) while slot 0 holds
    a valid committed generation, takeover deterministically selects slot 0 (`0` torn reads). -/
theorem bucket3_takeover_falls_back_to_untorn_slot0
    (gen0 gen1 : Nat) (hPos : 0 < gen0) :
    bucket3PingPongTakeoverSelect true false gen0 gen1 = 1 := by
  unfold bucket3PingPongTakeoverSelect
  have hDec : decide (0 < gen0) = true := decide_eq_true hPos
  simp [hDec]

/-- `B3G-1e`: Selected takeover slot is ALWAYS untorn and carries positive commit generation. -/
theorem bucket3_takeover_zero_torn_reads
    (slot0Ok slot1Ok : Bool) (gen0 gen1 : Nat) :
    (bucket3PingPongTakeoverSelect slot0Ok slot1Ok gen0 gen1 = 1 → slot0Ok = true ∧ 0 < gen0) ∧
    (bucket3PingPongTakeoverSelect slot0Ok slot1Ok gen0 gen1 = 2 → slot1Ok = true ∧ 0 < gen1) := by
  unfold bucket3PingPongTakeoverSelect
  constructor <;> intro h
  · cases slot0Ok <;> cases slot1Ok <;> by_cases h0 : 0 < gen0 <;> by_cases h1 : 0 < gen1 <;>
      simp [h0, h1] at h ⊢
  · cases slot0Ok <;> cases slot1Ok <;> by_cases h0 : 0 < gen0 <;> by_cases h1 : 0 < gen1 <;>
      simp [h0, h1] at h ⊢

/-! ## `B3G-2`: Zero-Reprefill Bounded Tail-Replay & Monotonic Tombstone Epoch Law -/

/-- Packed `SIGKILL` failover replay plan:
    - Returns `0` (fail-closed reject) if cut-set is incomplete, checkpoint/layout
      mismatches, `targetPos < cutPos`, or uncheckpointed tail `>= tailCap`.
    - Otherwise returns `1 + max(snapDred, tombDred) * 256 + (targetPos - cutPos)`,
      guaranteeing `reprefillTokens == 0`, `tailReplayTokens < tailCap`, and
      monotonic `effDredEpoch >= max(snapDred, tombDred)`. -/
def bucket3FailoverReplayPlan
    (cutComplete weightOk layoutOk : Bool)
    (cutPos targetPos snapDred tombDred tailCap : Nat) : Nat :=
  if cutComplete && weightOk && layoutOk &&
     decide (cutPos <= targetPos) &&
     decide (targetPos - cutPos < tailCap) &&
     decide (tailCap <= TAIL_REPLAY_CEIL) then
    1 + (max snapDred tombDred) * 256 + (targetPos - cutPos)
  else
    0

/-- `B3G-2a`: Uncheckpointed tail `>= tailCap` (`16`) is rejected fail-closed. -/
theorem bucket3_replay_rejects_excess_tail
    (cutComplete weightOk layoutOk : Bool)
    (cutPos targetPos snapDred tombDred tailCap : Nat)
    (hTail : tailCap <= targetPos - cutPos) :
    bucket3FailoverReplayPlan cutComplete weightOk layoutOk cutPos targetPos snapDred tombDred tailCap = 0 := by
  unfold bucket3FailoverReplayPlan
  have hNotLt : decide (targetPos - cutPos < tailCap) = false :=
    decide_eq_false (Nat.not_lt.mpr hTail)
  simp [hNotLt]

/-- `B3G-2b`: Admitted failover plan decodes strictly to `tailTokens < tailCap`
    and `effDredEpoch >= max(snapDred, tombDred)` (zero tombstone resurrection). -/
theorem bucket3_replay_preserves_tail_bound_and_tombstone_monotonicity
    (cutPos targetPos snapDred tombDred tailCap : Nat)
    (hLe : cutPos <= targetPos)
    (hLt : targetPos - cutPos < tailCap)
    (hCap : tailCap <= TAIL_REPLAY_CEIL) :
    let code := bucket3FailoverReplayPlan true true true cutPos targetPos snapDred tombDred tailCap
    0 < code ∧
    (code - 1) % 256 < tailCap ∧
    snapDred <= (code - 1) / 256 ∧
    tombDred <= (code - 1) / 256 := by
  have hDLe : decide (cutPos <= targetPos) = true := decide_eq_true hLe
  have hDLt : decide (targetPos - cutPos < tailCap) = true := decide_eq_true hLt
  have hDCap : decide (tailCap <= TAIL_REPLAY_CEIL) = true := decide_eq_true hCap
  have hSmall : targetPos - cutPos < 256 := Nat.lt_of_lt_of_le hLt hCap
  simp only [bucket3FailoverReplayPlan, hDLe, hDLt, hDCap, Bool.and_true, ↓reduceIte]
  refine ⟨by omega, ?_, ?_, ?_⟩
  · have hMod : (max snapDred tombDred * 256 + (targetPos - cutPos)) % 256 = targetPos - cutPos := by
      omega
    omega
  · have hDiv : (max snapDred tombDred * 256 + (targetPos - cutPos)) / 256 = max snapDred tombDred := by
      omega
    have hL := Nat.le_max_left snapDred tombDred
    omega
  · have hDiv : (max snapDred tombDred * 256 + (targetPos - cutPos)) / 256 = max snapDred tombDred := by
      omega
    have hR := Nat.le_max_right snapDred tombDred
    omega

/-! ## `B3G-3`: `Bucket-1` Two-Sort Heterogeneous Lemma Firewall & `Tier-C` Margin Re-Anchor -/

/-- Exact Zero-Trust Two-Sort `Bucket-1` (`<= 65,472 B`) receiver verdict:
    - `0` = `'reject-drop` (structural / MAC / bounds / cross-vocab / iso-mismatch)
    - `1` = `'mount-zero-gpu` (verified `Tier-0` `:gerbil-ascent` or `Tier-1` `margin > +2*eps_hw`)
    - `2` = `'tie-reanchor-one-wave` (honest cross-arch FP16 reduction drift `|margin| <= 2*eps_hw`)
    - `3` = `'slash-byzantine` (invalid `Tier-0` proof or `Tier-1` `margin < -2*eps_hw`).
    Signed receiver margin is encoded without underflow as `biasedRecvMargin = MARGIN_BIAS + margin`. -/
def bucket1HeterogeneousCartridgeVerdict
    (isUniversal : Bool) (encodingKind payloadBytes : Nat)
    (macOk : Bool) (claimedRisk tauCert : Nat)
    (sameVocab sameWeightLayout hasTier0Ascent ascentVerified : Bool)
    (biasedRecvMargin epsHwMilli : Nat) : Nat :=
  let structOk :=
    macOk &&
    decide (payloadBytes <= BUCKET1_MAX_PAYLOAD) &&
    decide (claimedRisk <= tauCert) &&
    (if isUniversal then
       (encodingKind == 0) || ((encodingKind == 1) && sameVocab)
     else
       (encodingKind == 2) && sameWeightLayout)
  if !structOk then
    0
  else if !isUniversal then
    1
  else if hasTier0Ascent then
    if ascentVerified then 1 else 3
  else
    let twoEps := 2 * epsHwMilli
    if MARGIN_BIAS + twoEps < biasedRecvMargin then
      1
    else if MARGIN_BIAS <= biasedRecvMargin + twoEps then
      2
    else
      3

/-- `B3G-3a`: Cross-vocabulary raw token-ID / KV payloads (`encodingKind = 1, sameVocab = false`)
    are ALWAYS rejected fail-closed (`0`). -/
theorem bucket1_blocks_cross_vocab_raw_tokens
    (payloadBytes claimedRisk tauCert biasedRecvMargin epsHwMilli : Nat)
    (macOk sameWeightLayout hasTier0Ascent ascentVerified : Bool) :
    bucket1HeterogeneousCartridgeVerdict
      true 1 payloadBytes macOk claimedRisk tauCert false sameWeightLayout
      hasTier0Ascent ascentVerified biasedRecvMargin epsHwMilli = 0 := by
  simp [bucket1HeterogeneousCartridgeVerdict]

/-- `B3G-3b`: Cross-architecture isomorphic cut with mismatched weight/layout is ALWAYS rejected (`0`). -/
theorem bucket1_blocks_heterogeneous_isomorphic_mismatch
    (encodingKind payloadBytes claimedRisk tauCert biasedRecvMargin epsHwMilli : Nat)
    (macOk sameVocab hasTier0Ascent ascentVerified : Bool) :
    bucket1HeterogeneousCartridgeVerdict
      false encodingKind payloadBytes macOk claimedRisk tauCert sameVocab false
      hasTier0Ascent ascentVerified biasedRecvMargin epsHwMilli = 0 := by
  simp [bucket1HeterogeneousCartridgeVerdict]

/-- `B3G-3c`: Any spoofed low-risk header (`claimedRisk <= tauCert`) wrapping a hallucinated
    `Tier-1` lemma whose receiver margin satisfies `biasedRecvMargin + 2*epsHwMilli < MARGIN_BIAS`
    is 100% rejected and slashed (`3`). -/
theorem bucket1_slashes_spoofed_low_risk_hallucination
    (payloadBytes claimedRisk tauCert biasedRecvMargin epsHwMilli : Nat)
    (sameVocab sameWeightLayout ascentVerified : Bool)
    (hPay : payloadBytes <= BUCKET1_MAX_PAYLOAD)
    (hRisk : claimedRisk <= tauCert)
    (hNeg : biasedRecvMargin + 2 * epsHwMilli < MARGIN_BIAS) :
    bucket1HeterogeneousCartridgeVerdict
      true 0 payloadBytes true claimedRisk tauCert sameVocab sameWeightLayout
      false ascentVerified biasedRecvMargin epsHwMilli = 3 := by
  unfold bucket1HeterogeneousCartridgeVerdict
  have hP : decide (payloadBytes <= BUCKET1_MAX_PAYLOAD) = true := decide_eq_true hPay
  have hR : decide (claimedRisk <= tauCert) = true := decide_eq_true hRisk
  have hNotPos : ¬ (MARGIN_BIAS + 2 * epsHwMilli < biasedRecvMargin) := by omega
  have hNotTie : ¬ (MARGIN_BIAS <= biasedRecvMargin + 2 * epsHwMilli) := by omega
  simp [hP, hR, hNotPos, hNotTie]

/-- `B3G-3d`: Honest cross-architecture FP16 reduction variance inside `[-2*eps_hw, +2*eps_hw]`
    is NEVER slashed (`verdict == 2`, `0.00%` honest false-kill rate). -/
theorem bucket1_zero_false_kill_on_honest_fp16_tie_band
    (payloadBytes claimedRisk tauCert biasedRecvMargin epsHwMilli : Nat)
    (sameVocab sameWeightLayout ascentVerified : Bool)
    (hPay : payloadBytes <= BUCKET1_MAX_PAYLOAD)
    (hRisk : claimedRisk <= tauCert)
    (hLo : MARGIN_BIAS <= biasedRecvMargin + 2 * epsHwMilli)
    (hHi : biasedRecvMargin <= MARGIN_BIAS + 2 * epsHwMilli) :
    bucket1HeterogeneousCartridgeVerdict
      true 0 payloadBytes true claimedRisk tauCert sameVocab sameWeightLayout
      false ascentVerified biasedRecvMargin epsHwMilli = 2 := by
  unfold bucket1HeterogeneousCartridgeVerdict
  have hP : decide (payloadBytes <= BUCKET1_MAX_PAYLOAD) = true := decide_eq_true hPay
  have hR : decide (claimedRisk <= tauCert) = true := decide_eq_true hRisk
  have hNotPos : ¬ (MARGIN_BIAS + 2 * epsHwMilli < biasedRecvMargin) := by omega
  simp [hP, hR, hNotPos, hLo]

/-! ## `B3G-4`: Constructive Refutations via `LeanPoo.Verification.refuteOptimization_disproves` -/

structure SpoofedHeaderWitness where
  claimedRisk      : Nat
  tauCert          : Nat
  biasedRecvMargin : Nat
  epsHwMilli       : Nat
  deriving DecidableEq, Repr

def strictTierCVerdict (w : SpoofedHeaderWitness) : Nat :=
  bucket1HeterogeneousCartridgeVerdict
    true 0 512 true w.claimedRisk w.tauCert false false false false
    w.biasedRecvMargin w.epsHwMilli

def naiveHeaderOnlyVerdict (w : SpoofedHeaderWitness) : Nat :=
  if w.claimedRisk <= w.tauCert then 1 else 0

def spoofedHallucinationWitness : SpoofedHeaderWitness :=
  { claimedRisk := 8, tauCert := 105, biasedRecvMargin := 999500, epsHwMilli := 15 }

/-- `B3G-4a`: Constructive refutation proving header-only risk trust admits spoofed Byzantine lemmas. -/
theorem naive_header_only_risk_trust_refuted :
    ¬ (∀ w : SpoofedHeaderWitness,
        decide (strictTierCVerdict w = naiveHeaderOnlyVerdict w) = true) := by
  refine refuteOptimization_disproves [spoofedHallucinationWitness]
    strictTierCVerdict naiveHeaderOnlyVerdict
    (fun _ a b => decide (a = b)) spoofedHallucinationWitness ?_
  decide

structure PingPongSlotWitness where
  activeSlot : Nat
  stagedSlot : Nat
  deriving DecidableEq, Repr

def strictPingPongAdmit (w : PingPongSlotWitness) : Bool :=
  bucket3SplitMerkleSlabAdmitted true true true true w.activeSlot w.stagedSlot 0 4 4096 10 105

def naiveInPlaceOverwriteAdmit (w : PingPongSlotWitness) : Bool :=
  decide (w.stagedSlot < 2)

def activeSlotOverwriteWitness : PingPongSlotWitness :=
  { activeSlot := 0, stagedSlot := 0 }

/-- `B3G-4b`: Constructive refutation proving active-slot in-place overwrite violates zero-tear failover. -/
theorem naive_active_slot_overwrite_refuted :
    ¬ (∀ w : PingPongSlotWitness,
        decide (strictPingPongAdmit w = naiveInPlaceOverwriteAdmit w) = true) := by
  refine refuteOptimization_disproves [activeSlotOverwriteWitness]
    strictPingPongAdmit naiveInPlaceOverwriteAdmit
    (fun _ a b => decide (a = b)) activeSlotOverwriteWitness ?_
  decide

end BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw
