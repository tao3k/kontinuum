/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Dynamic Config 10M-1000M Logical Context Horizon,
  Mainstream OpenAI/Anthropic Completion Token Envelope, and Adaptive Physical
  GPU KV Ring Sizing (`DynamicContextHorizonAndServingEnvelopeSafety.lean`).

  Proves 14 zero-sorry theorems across 5 pillars:
    C1. Dynamic Config Serving Context & Completion Envelope Admissibility
        (`10M <= context-max-tokens <= 1000M`, mainstream `max-completion-tokens`
        & `default-completion-tokens`, and bounded physical `kv-ring-*`).
    C2. HTTP SSE Wait-Free Completion Token Resolution (zero hardcoded 2048/8192).
    C3. RAM-Adaptive Physical GPU KV Ring Decoupling from 10M Logical Horizon.
    C4. Zero-Overrun Single-Turn Decode Bound & Hybrid Sparse-MoE UMA KV Sizing.
    C5. Default Canonical Serving Profile Witness (10M logical, 64K max output,
        16K default output, 32K/8K physical KV ring).
-/

namespace ShannonEntropyBpat.DynamicContextHorizon

abbrev minLogicalContextTokens : Nat := 10000000      -- 10M minimum ICS/EMUU-KV horizon
abbrev maxLogicalContextTokens : Nat := 1000000000    -- 1000M maximum ICS/EMUU-KV horizon
abbrev minCompletionCapTokens  : Nat := 1024
abbrev maxCompletionCapTokens  : Nat := 1048576       -- 1M max configurable single-turn output
abbrev minDefaultCompletion    : Nat := 256
abbrev minPhysicalKvRing       : Nat := 2048
abbrev maxPhysicalKvRing       : Nat := 131072        -- 128K physical GPU KV ring ceiling

-- Canonical Dynamic Config defaults (OpenAI / Anthropic aligned + 10M ICS)
abbrev defaultContextMaxTokens        : Nat := 10000000
abbrev defaultMaxCompletionTokens     : Nat := 65536
abbrev defaultDefaultCompletionTokens : Nat := 16384
abbrev defaultKvRingMaxTokens         : Nat := 32768
abbrev defaultKvRingLowRamTokens      : Nat := 8192
abbrev defaultHighRamMiB              : Nat := 10240

structure ServingContextEnvelope where
  contextMaxTokens        : Nat
  maxCompletionTokens     : Nat
  defaultCompletionTokens : Nat
  kvRingMaxTokens         : Nat
  kvRingLowRamTokens      : Nat
  deriving Repr, DecidableEq

def servingContextEnvelopeValid (e : ServingContextEnvelope) : Bool :=
  decide (minLogicalContextTokens <= e.contextMaxTokens) &&
  decide (e.contextMaxTokens <= maxLogicalContextTokens) &&
  decide (minCompletionCapTokens <= e.maxCompletionTokens) &&
  decide (e.maxCompletionTokens <= maxCompletionCapTokens) &&
  decide (e.maxCompletionTokens <= e.contextMaxTokens) &&
  decide (minDefaultCompletion <= e.defaultCompletionTokens) &&
  decide (e.defaultCompletionTokens <= e.maxCompletionTokens) &&
  decide (minPhysicalKvRing <= e.kvRingLowRamTokens) &&
  decide (e.kvRingLowRamTokens <= e.kvRingMaxTokens) &&
  decide (e.kvRingMaxTokens <= maxPhysicalKvRing) &&
  decide (e.kvRingMaxTokens <= e.contextMaxTokens)

def defaultServingContextEnvelope : ServingContextEnvelope :=
  { contextMaxTokens        := defaultContextMaxTokens
    maxCompletionTokens     := defaultMaxCompletionTokens
    defaultCompletionTokens := defaultDefaultCompletionTokens
    kvRingMaxTokens         := defaultKvRingMaxTokens
    kvRingLowRamTokens      := defaultKvRingLowRamTokens }

-- C2: HTTP SSE effective completion token resolution (`optReq = 0` means omitted)
def resolveEffectiveHttpMaxTokens (optReq defComp maxComp : Nat) : Nat :=
  let raw := if optReq = 0 then defComp else optReq
  max 1 (min maxComp raw)

-- C3: RAM-adaptive physical GPU KV ring resolution (strictly decoupled from 10M logical horizon)
def resolveDynamicPhysicalKvRing (availRamMiB highRamMiB kvMax kvLow : Nat) : Nat :=
  let hi := min maxPhysicalKvRing (max minPhysicalKvRing kvMax)
  let lo := min hi (max minPhysicalKvRing kvLow)
  if availRamMiB >= highRamMiB then hi else lo

-- C4a: Physical KV ring overrun-free single-turn decode cap
def effectiveDecodeCapWithinRing (reqMax physMaxSeq pos : Nat) : Nat :=
  let kvRem := if pos + 1 < physMaxSeq then physMaxSeq - pos - 1 else 1
  max 1 (min reqMax kvRem)

-- C4b: Hybrid SWA/GDN sparse-MoE conservative UMA KV projection (MiB)
def hybridSparseMoeKvMiB (maxSeq : Nat) : Nat :=
  max 256 ((max 512 maxSeq) / 32 + 384)

-- ===========================================================================
-- Theorems 1-14 (ZERO sorry, ZERO axiom, ZERO native_decide)
-- ===========================================================================

/-- Theorem 1: Canonical default serving envelope satisfies all 10M + mainstream bounds. -/
theorem default_envelope_valid :
    servingContextEnvelopeValid defaultServingContextEnvelope = true := by
  decide

/-- Theorem 2: Any valid envelope guarantees at least 10M logical context tokens. -/
theorem valid_envelope_guarantees_10m_context (e : ServingContextEnvelope)
    (h : servingContextEnvelopeValid e = true) :
    e.contextMaxTokens >= 10000000 := by
  unfold servingContextEnvelopeValid minLogicalContextTokens at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

/-- Theorem 3: Any valid envelope bounds physical KV ring strictly inside [2K, 128K] <= logical context. -/
theorem valid_envelope_decouples_physical_ring (e : ServingContextEnvelope)
    (h : servingContextEnvelopeValid e = true) :
    2048 <= e.kvRingLowRamTokens ∧
    e.kvRingLowRamTokens <= e.kvRingMaxTokens ∧
    e.kvRingMaxTokens <= 131072 ∧
    e.kvRingMaxTokens <= e.contextMaxTokens := by
  unfold servingContextEnvelopeValid minPhysicalKvRing maxPhysicalKvRing at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

/-- Theorem 4: Any valid envelope rejects sub-10M logical context horizons fail-closed. -/
theorem sub_10m_context_rejected (e : ServingContextEnvelope)
    (hsmall : e.contextMaxTokens < 10000000) :
    servingContextEnvelopeValid e = false := by
  unfold servingContextEnvelopeValid
  have h1 : decide (minLogicalContextTokens <= e.contextMaxTokens) = false := by
    simp [decide_eq_false_iff_not]
    omega
  simp [h1]

/-- Theorem 5: Omitting HTTP `max_tokens` resolves to Dynamic Config `defaultCompletionTokens` (not legacy 2048). -/
theorem http_omitted_uses_dynamic_default (e : ServingContextEnvelope)
    (h : servingContextEnvelopeValid e = true) :
    resolveEffectiveHttpMaxTokens 0 e.defaultCompletionTokens e.maxCompletionTokens =
      e.defaultCompletionTokens := by
  unfold servingContextEnvelopeValid minDefaultCompletion at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  unfold resolveEffectiveHttpMaxTokens
  simp only [↓reduceIte]
  omega

/-- Theorem 6: Explicit HTTP `max_tokens` within [1, maxCompletionTokens] is preserved verbatim. -/
theorem http_explicit_within_cap_preserved (req defComp maxComp : Nat)
    (hpos : 1 <= req) (hle : req <= maxComp) :
    resolveEffectiveHttpMaxTokens req defComp maxComp = req := by
  unfold resolveEffectiveHttpMaxTokens
  dsimp only
  split <;> omega

/-- Theorem 7: HTTP effective max tokens never exceeds Dynamic Config `maxCompletionTokens` (for maxComp >= 1). -/
theorem http_effective_bounded_by_cap (optReq defComp maxComp : Nat)
    (hcap : 1 <= maxComp) :
    resolveEffectiveHttpMaxTokens optReq defComp maxComp <= maxComp := by
  unfold resolveEffectiveHttpMaxTokens
  dsimp only
  split <;> omega

/-- Theorem 8: HTTP effective max tokens is always strictly positive (>= 1). -/
theorem http_effective_always_positive (optReq defComp maxComp : Nat) :
    1 <= resolveEffectiveHttpMaxTokens optReq defComp maxComp := by
  unfold resolveEffectiveHttpMaxTokens
  dsimp only
  split <;> omega

/-- Theorem 9: Dynamic physical KV ring is always strictly inside [2048, 131072] (never allocates 10M dense GPU KV). -/
theorem dynamic_kv_ring_strictly_bounded (availRamMiB highRamMiB kvMax kvLow : Nat) :
    2048 <= resolveDynamicPhysicalKvRing availRamMiB highRamMiB kvMax kvLow ∧
    resolveDynamicPhysicalKvRing availRamMiB highRamMiB kvMax kvLow <= 131072 := by
  unfold resolveDynamicPhysicalKvRing minPhysicalKvRing maxPhysicalKvRing
  dsimp only
  split <;> omega

/-- Theorem 10: Dynamic physical KV ring is monotonic in available host RAM. -/
theorem dynamic_kv_ring_monotonic_in_ram (r1 r2 highRamMiB kvMax kvLow : Nat)
    (hle : r1 <= r2) :
    resolveDynamicPhysicalKvRing r1 highRamMiB kvMax kvLow <=
      resolveDynamicPhysicalKvRing r2 highRamMiB kvMax kvLow := by
  unfold resolveDynamicPhysicalKvRing
  dsimp only
  split <;> split <;> omega

/-- Theorem 11: Under healthy RAM, default profile unlocks 32K physical KV ring (4x legacy 8192). -/
theorem default_profile_unlocks_32k_ring (availRamMiB : Nat)
    (hram : availRamMiB >= defaultHighRamMiB) :
    resolveDynamicPhysicalKvRing availRamMiB defaultHighRamMiB
      defaultKvRingMaxTokens defaultKvRingLowRamTokens = 32768 := by
  unfold resolveDynamicPhysicalKvRing defaultHighRamMiB defaultKvRingMaxTokens
    defaultKvRingLowRamTokens minPhysicalKvRing maxPhysicalKvRing
  dsimp only
  split <;> omega

/-- Theorem 12: Decode step cap prevents physical KV ring buffer overrun whenever pos + 1 < physMaxSeq. -/
theorem decode_cap_prevents_kv_ring_overrun (reqMax physMaxSeq pos : Nat)
    (hroom : pos + 1 < physMaxSeq) :
    pos + effectiveDecodeCapWithinRing reqMax physMaxSeq pos < physMaxSeq := by
  unfold effectiveDecodeCapWithinRing
  dsimp only
  split <;> omega

/-- Theorem 13: On 32K ring with <= 4096 focal prompt tokens, single-turn decode admits >= 28671 tokens. -/
theorem ring_32k_supports_large_single_turn_generation (pos : Nat) (hpos : pos <= 4096) :
    effectiveDecodeCapWithinRing 65536 32768 pos >= 28671 := by
  unfold effectiveDecodeCapWithinRing
  dsimp only
  split <;> omega

/-- Theorem 14: Hybrid sparse-MoE UMA KV projection stays <= 1408 MiB at 32K and <= 4480 MiB at 128K. -/
theorem hybrid_sparse_moe_kv_projection_bounded :
    hybridSparseMoeKvMiB 32768 <= 1408 ∧
    hybridSparseMoeKvMiB 65536 <= 2432 ∧
    hybridSparseMoeKvMiB 131072 <= 4480 := by
  decide

end ShannonEntropyBpat.DynamicContextHorizon
