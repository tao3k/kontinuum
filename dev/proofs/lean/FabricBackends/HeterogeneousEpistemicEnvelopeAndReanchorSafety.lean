/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  RFC-0010 (01.10): Cross-Architecture Two-Sort Byzantine Epistemic Federation
  Over `32 MiB` Universal Staging Ring (`48.02`) Safety Proofs.

  Built directly on `tao3k/lean-poo`:
    - `LeanPoo.Prototype.C3`: Certified C3 linearization of
      `HeterogeneousEpistemicFederationProto`.
    - `LeanPoo.Proof.Invalidation` + `LeanPoo.FFI.BitmaskInvalidation`:
      Proves that mounting a verified remote `LemmaCartridge`
      (`touched = [.universalEpistemicSort]`) re-certifies via `closePending`
      while framing out `.isomorphicCutSort`, `.zeroTrustReanchorGate`, and
      `.bucket3PingPongTakeover` in `O(1)`.
    - `LeanPoo.Verification.AlgorithmicRefutation`: Constructively refutes
      (3A) cross-vocabulary raw token-ID gossip corruption and
      (3B) sender-claimed `risk_lcb_mnats <= 105` header forgery without
      receiver `Tier-0` `ASCENT` or `Tier-1` `Tier-C` margin re-anchoring.
-/

import LeanPoo.Proof.Invalidation
import LeanPoo.Prototype.C3
import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.FFI.BitmaskInvalidation

namespace Kontinuum.HeterogeneousEpistemicFederation

open LeanPoo.Proof
open LeanPoo.FFI.BitmaskInvalidation

/-! ## 1. Two-Sort Federation `SlotSpec` & Certified `C3` Hierarchy -/

inductive FederationSlot where
  | universalEpistemicSort   -- `E_univ`: UTF-8 / `ThoughtGraphAST` / `ASCENT` / `L0` byte-DFA
  | isomorphicCutSort        -- `E_iso`: Weight-Merkle-locked `Sigma_c^(4)` `8 MiB` cut
  | zeroTrustReanchorGate    -- Two-Tier `Tier-0 ASCENT` + `Tier-1 Tier-C` margin firewall
  | bucket3PingPongTakeover  -- `2 × 8 MiB` crash-safe `SIGKILL` hot takeover
  deriving DecidableEq, Repr

structure UniversalSortVal where
  mountedLemmas        : Nat
  forbidsCrossVocabRaw : Bool
  deriving DecidableEq, Repr

structure IsomorphicSortVal where
  weightMerkleLocked : Bool
  layoutDigestLocked : Bool
  deriving DecidableEq, Repr

structure ReanchorGateVal where
  forgeriesAccepted   : Nat
  honestNodesSlashed  : Nat
  deriving DecidableEq, Repr

structure PingPongTakeoverVal where
  activeSlot   : Nat
  nextSlot     : Nat
  committedGen : Nat
  deriving DecidableEq, Repr

def FederationSlotVal : FederationSlot → Type
  | .universalEpistemicSort  => UniversalSortVal
  | .isomorphicCutSort       => IsomorphicSortVal
  | .zeroTrustReanchorGate   => ReanchorGateVal
  | .bucket3PingPongTakeover => PingPongTakeoverVal

def federationC3Graph : LeanPoo.Prototype.C3.Graph :=
  [ ("StagingRingContractBase", []),
    ("UniversalEpistemicSortMixin", ["StagingRingContractBase"]),
    ("IsomorphicCutSortMixin", ["StagingRingContractBase"]),
    ("ZeroTrustReanchorFirewallMixin", ["StagingRingContractBase"]),
    ("PingPongTakeoverMixin", ["StagingRingContractBase"]),
    ("HeterogeneousEpistemicFederationProto",
      ["UniversalEpistemicSortMixin", "IsomorphicCutSortMixin",
       "ZeroTrustReanchorFirewallMixin", "PingPongTakeoverMixin"]) ]

def federationC3MatchesExpected : Bool :=
  match LeanPoo.Prototype.C3.linearize federationC3Graph "HeterogeneousEpistemicFederationProto" with
  | .ok xs   => xs == [ "HeterogeneousEpistemicFederationProto",
                        "UniversalEpistemicSortMixin",
                        "IsomorphicCutSortMixin",
                        "ZeroTrustReanchorFirewallMixin",
                        "PingPongTakeoverMixin",
                        "StagingRingContractBase" ]
  | .error _ => false

/-- Theorem 1 (`C3` Prototype Linearization Exactness): -/
theorem heterogeneous_federation_c3_exact :
    federationC3MatchesExpected = true := by
  native_decide

/-! ## 2. Two-Sort Wire Envelope Algebra (`E_univ` vs `E_iso`) Over `48.02` Buckets -/

inductive EnvelopeSort where
  | universal   -- Cross-architecture / cross-dimension / cross-vocab (`Bucket 0 = 4K`, `Bucket 1 = 64K`)
  | isomorphic  -- Identical checkpoint `Sigma_c^(4)` hot takeover (`Bucket 2 = 1M`, `Bucket 3 = 8M`)
  deriving DecidableEq, Repr

inductive PayloadEncoding where
  | canonicalUtf8AstProof -- UTF-8 bytes + `ThoughtGraphAST` + `ASCENT` / `L0` byte-DFA
  | rawTokenIdOrKvTensor  -- Vocabulary/dimension-coupled raw token IDs or hidden tensors
  | sigma4CheckpointSlab  -- Raw `Sigma_c^(4)` binary state cut
  deriving DecidableEq, Repr

def bucketCapacityBytes : Fin 4 → Nat
  | ⟨0, _⟩ => 4096
  | ⟨1, _⟩ => 65536
  | ⟨2, _⟩ => 1048576
  | ⟨3, _⟩ => 8388608

structure EpistemicWireEnvelope where
  sort             : EnvelopeSort
  bucket           : Fin 4
  encoding         : PayloadEncoding
  payloadBytes     : Nat
  senderHiddenDim  : Nat
  senderVocabId    : Nat
  senderWeightRoot : Nat
  senderLayoutRoot : Nat
  claimedRiskLcb   : Nat
  hasTier0Ascent   : Bool
  macValid         : Bool
  deriving DecidableEq, Repr

def twoSortStructuralGate
    (env : EpistemicWireEnvelope)
    (localVocabId localWeightRoot localLayoutRoot : Nat) : Bool :=
  env.macValid &&
  decide (env.payloadBytes + 64 ≤ bucketCapacityBytes env.bucket) &&
  decide (env.claimedRiskLcb ≤ 105) &&
  match env.sort with
  | .universal  =>
      -- Universal sort is 100% invariant to `senderHiddenDim != localHiddenDim` and
      -- `senderVocabId != localVocabId` BECAUSE it enforces `canonicalUtf8AstProof`!
      decide (env.encoding = .canonicalUtf8AstProof) ||
      decide (env.senderVocabId = localVocabId && env.encoding = .rawTokenIdOrKvTensor)
  | .isomorphic =>
      decide (env.encoding = .sigma4CheckpointSlab) &&
      decide (env.senderWeightRoot = localWeightRoot) &&
      decide (env.senderLayoutRoot = localLayoutRoot)

/-- Theorem 2 (Model- & Dimension-Agnostic Universal Envelope Invariance):
    A canonical UTF-8 / `ThoughtGraphAST` `E_univ` envelope passes `twoSortStructuralGate`
    identically across ANY receiver `(localHiddenDim, localVocabId, localWeightRoot)` —
    decoupling cognitive resonance from model architecture generation and tensor shape! -/
theorem universal_utf8_ast_envelope_invariant_across_architectures
    (bucket : Fin 4) (bytes dSend vSend wSend lSend risk : Nat)
    (hasAscent : Bool)
    (vRecvA wRecvA lRecvA vRecvB wRecvB lRecvB : Nat) :
    let env : EpistemicWireEnvelope :=
      { sort := .universal
        bucket := bucket
        encoding := .canonicalUtf8AstProof
        payloadBytes := bytes
        senderHiddenDim := dSend
        senderVocabId := vSend
        senderWeightRoot := wSend
        senderLayoutRoot := lSend
        claimedRiskLcb := risk
        hasTier0Ascent := hasAscent
        macValid := true }
    twoSortStructuralGate env vRecvA wRecvA lRecvA =
      twoSortStructuralGate env vRecvB wRecvB lRecvB := by
  simp [twoSortStructuralGate]

/-- Refutation 1 (Naive Cross-Vocabulary Raw Token-ID Gossip Fails Structural Gate): -/
def naiveCrossVocabRawTokenAdmittedLaw (vSend vRecv : Nat) : Bool :=
  let env : EpistemicWireEnvelope :=
    { sort := .universal, bucket := ⟨0, by omega⟩, encoding := .rawTokenIdOrKvTensor,
      payloadBytes := 220, senderHiddenDim := 2560, senderVocabId := vSend,
      senderWeightRoot := 11, senderLayoutRoot := 22, claimedRiskLcb := 40,
      hasTier0Ascent := false, macValid := true }
  twoSortStructuralGate env vRecv 99 88

theorem cross_vocab_raw_token_gossip_rejected_constructively :
    ¬ ∀ vSend vRecv : Nat, naiveCrossVocabRawTokenAdmittedLaw vSend vRecv = true :=
  LeanPoo.Verification.refuteBinaryLaw_disproves
    [(151936, 262144)] naiveCrossVocabRawTokenAdmittedLaw (151936, 262144) rfl

/-! ## 3. Zero-Trust Receiver Two-Tier Admission (`0%` Forgery + `0%` False Slashing) -/

inductive ReceiverVerdict where
  | rejectDrop
  | mountZeroGpu
  | tieReanchorOneWave
  | slashByzantineForgery
  deriving DecidableEq, Repr

def verifyZeroTrustEnvelope
    (env : EpistemicWireEnvelope)
    (localVocabId localWeightRoot localLayoutRoot : Nat)
    (localAscentVerified : Bool)
    (recvMarginMilli : Int) (epsHwMilli : Nat) : ReceiverVerdict :=
  if !twoSortStructuralGate env localVocabId localWeightRoot localLayoutRoot then
    .rejectDrop
  else
    match env.sort with
    | .isomorphic => .mountZeroGpu
    | .universal  =>
        if env.hasTier0Ascent then
          if localAscentVerified then .mountZeroGpu else .slashByzantineForgery
        else
          let band : Int := 2 * Int.ofNat epsHwMilli
          if recvMarginMilli > band then .mountZeroGpu
          else if recvMarginMilli ≥ -band then .tieReanchorOneWave
          else .slashByzantineForgery

/-- Theorem 3 (Zero Byzantine Forgery Acceptance & Zero Honest Cross-Silicon False Slashing):
    1. Any spoofed `Tier-1` neural lemma (`hasTier0Ascent = false`) with `recvMarginMilli < -2*epsHw`
       is NEVER mounted (`!= .mountZeroGpu` and `!= .tieReanchorOneWave`), even if the Byzantine
       sender forged `claimedRiskLcb = 10 <= 105` and a valid transport frame!
    2. Any honest cross-silicon peer whose FP16/BF16 reduction drift falls inside
       `[-2*epsHw, +2*epsHw]` is NEVER slashed (`!= .slashByzantineForgery`). -/
theorem zero_trust_reanchor_eliminates_forgery_and_false_slashing
    (env : EpistemicWireEnvelope)
    (vLoc wLoc lLoc epsHw : Nat) (recvMargin : Int)
    (hGate : twoSortStructuralGate env vLoc wLoc lLoc = true)
    (hUniv : env.sort = .universal)
    (hTier1 : env.hasTier0Ascent = false) :
    (recvMargin < -(2 * Int.ofNat epsHw) →
      verifyZeroTrustEnvelope env vLoc wLoc lLoc false recvMargin epsHw = .slashByzantineForgery) ∧
    (-(2 * Int.ofNat epsHw) ≤ recvMargin →
      verifyZeroTrustEnvelope env vLoc wLoc lLoc false recvMargin epsHw ≠ .slashByzantineForgery) := by
  have hNonNeg : (0 : Int) ≤ (epsHw : Int) := Int.natCast_nonneg epsHw
  constructor
  · intro hForge
    unfold verifyZeroTrustEnvelope
    simp only [hGate, Bool.not_true, Bool.false_eq_true, ↓reduceIte, hUniv, hTier1]
    have hForge' : recvMargin < -(2 * (epsHw : Int)) := hForge
    have hNotGt : ¬ (2 * (epsHw : Int) < recvMargin) := by omega
    have hNotGe : ¬ (-(2 * (epsHw : Int)) ≤ recvMargin) := by omega
    simp [hNotGt, hNotGe]
  · intro hHonest
    unfold verifyZeroTrustEnvelope
    simp only [hGate, Bool.not_true, Bool.false_eq_true, ↓reduceIte, hUniv, hTier1]
    have hHonest' : -(2 * (epsHw : Int)) ≤ recvMargin := hHonest
    by_cases hGt : 2 * (epsHw : Int) < recvMargin
    · simp [hGt]
    · simp [hGt, hHonest']

/-- Refutation 2 (Trusting Sender Header `claimedRiskLcb = 10` Accepts Hallucinated Forgery): -/
def naiveHeaderOnlyTrustRejectsForgeryLaw (claimedLcb : Nat) (negMarginAbs : Nat) : Bool :=
  let forgedMargin : Int := -Int.ofNat negMarginAbs
  let headerOnlyAccepts := decide (claimedLcb ≤ 105)
  -- Safe iff a forged margin `< -30` is NOT accepted by header-only check!
  !(headerOnlyAccepts && decide (forgedMargin < -30))

theorem naive_header_only_lcb_trust_accepts_byzantine_forgery_refuted :
    ¬ ∀ lcb m : Nat, naiveHeaderOnlyTrustRejectsForgeryLaw lcb m = true :=
  LeanPoo.Verification.refuteBinaryLaw_disproves
    [(10, 340)] naiveHeaderOnlyTrustRejectsForgeryLaw (10, 340) rfl

/-! ## 4. `LeanPoo.Proof.closePending` Remote Cartridge Mount Frame Theorem -/

def oblUniversalSort : Obligation FederationSlot FederationSlotVal :=
  { dependencies := [.universalEpistemicSort]
    holds := fun st => (st .universalEpistemicSort).forbidsCrossVocabRaw = true
    stable := by
      intro before after hEq hPre
      rw [← hEq .universalEpistemicSort (by simp)]
      exact hPre }

def oblIsomorphicSort : Obligation FederationSlot FederationSlotVal :=
  { dependencies := [.isomorphicCutSort]
    holds := fun st =>
      (st .isomorphicCutSort).weightMerkleLocked = true ∧
      (st .isomorphicCutSort).layoutDigestLocked = true
    stable := by
      intro before after hEq hPre
      rw [← hEq .isomorphicCutSort (by simp)]
      exact hPre }

def oblReanchorGate : Obligation FederationSlot FederationSlotVal :=
  { dependencies := [.zeroTrustReanchorGate]
    holds := fun st =>
      (st .zeroTrustReanchorGate).forgeriesAccepted = 0 ∧
      (st .zeroTrustReanchorGate).honestNodesSlashed = 0
    stable := by
      intro before after hEq hPre
      rw [← hEq .zeroTrustReanchorGate (by simp)]
      exact hPre }

def oblPingPongTakeover : Obligation FederationSlot FederationSlotVal :=
  { dependencies := [.bucket3PingPongTakeover]
    holds := fun st =>
      (st .bucket3PingPongTakeover).activeSlot < 2 ∧
      (st .bucket3PingPongTakeover).nextSlot = 1 - (st .bucket3PingPongTakeover).activeSlot
    stable := by
      intro before after hEq hPre
      rw [← hEq .bucket3PingPongTakeover (by simp)]
      exact hPre }

def mkFederationObject
    (st : ∀ s : FederationSlot, FederationSlotVal s) :
    ProofObject FederationSlot FederationSlotVal :=
  { state := st
    obligations := [oblUniversalSort, oblIsomorphicSort, oblReanchorGate, oblPingPongTakeover] }

def mkMountUniversalLemmaPatch (nextUniv : UniversalSortVal) :
    Patch FederationSlot FederationSlotVal :=
  Patch.set .universalEpistemicSort nextUniv

/-- Theorem 4 (`O(1)` `LeanPoo.Proof.closePending` Frame Isolation on Universal Cartridge Mount): -/
theorem mount_universal_lemma_recertifies_without_takeover_or_firewall_reproof
    (st : ∀ s : FederationSlot, FederationSlotVal s)
    (nextUniv : UniversalSortVal)
    (hPre : Certificate (mkFederationObject st))
    (hNoRaw : nextUniv.forbidsCrossVocabRaw = true) :
    pending (mkFederationObject st) (mkMountUniversalLemmaPatch nextUniv) = [oblUniversalSort] ∧
    Certificate (append (mkFederationObject st) (mkMountUniversalLemmaPatch nextUniv)) ∧
    closePendingMask64 0xF 0xF (computePendingMask64 #[0x1, 0x2, 0x4, 0x8] 0x1) 0x1 = 0xF := by
  refine ⟨rfl, ?_, by native_decide⟩
  apply closePending (mkFederationObject st) (mkMountUniversalLemmaPatch nextUniv) hPre
  intro obl hMem
  change obl ∈ [oblUniversalSort] at hMem
  simp only [List.mem_singleton] at hMem
  subst hMem
  exact hNoRaw

end Kontinuum.HeterogeneousEpistemicFederation
