-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Lean 4 Formalization for Composable Gerbil-POO EMMU Policy
-- Projection (`REQ-EMMU-14`): Qwen4-35B-A3B, Gemma-4-26B/31B, DeepSeek-V3,
-- Llama-4-MoE, and arbitrary profile-inherited extensions.
-- Zero `sorry`, zero custom axioms, zero external imports.

namespace Kontinuum.EmmuPooPolicySafety

/-- Exact global layer count derived from `(nLayers, globalEvery)`. -/
def globalLayerCount (nLayers globalEvery : Nat) : Nat :=
  if globalEvery ≤ 1 then nLayers
  else max 1 (nLayers / globalEvery)

/-- Exact sliding / recurrent non-global layer count. -/
def elidedLayerCount (nLayers globalEvery : Nat) : Nat :=
  nLayers - globalLayerCount nLayers globalEvery

/-- Exact Tier-3 long-context KV retention in basis points (0..10000). -/
def tier3KvRetainBps (nLayers globalEvery : Nat) (kEqV : Bool) : Nat :=
  if nLayers = 0 then 0
  else
    let g := globalLayerCount nLayers globalEvery
    let denom := if kEqV then nLayers * 2 else nLayers
    (10000 * g) / denom

/-- Theorem 1 (Exact Layer Partition Conservation):
    For every model with `nLayers >= 1` and `globalEvery >= 1`,
    `globalLayerCount + elidedLayerCount == nLayers`. -/
theorem layer_partition_conserved (nLayers globalEvery : Nat)
    (hL : nLayers ≥ 1) :
    globalLayerCount nLayers globalEvery + elidedLayerCount nLayers globalEvery = nLayers := by
  unfold elidedLayerCount globalLayerCount
  split
  · omega
  · have hdiv : nLayers / globalEvery ≤ nLayers := Nat.div_le_self nLayers globalEvery
    omega

/-- Theorem 2 (Gemma-4 Sliding + Global K=V Exact 91.67% Tier-3 KV Elision):
    Both Gemma-4-26B (30L, globalEvery=6, K=V) and Gemma-4-31B (60L, globalEvery=6, K=V)
    retain exactly 833 bps (8.33%) of Tier-3 long-context KV before Super32 pruning. -/
theorem gemma4_exact_tier3_retention :
    tier3KvRetainBps 30 6 true = 833 ∧
    tier3KvRetainBps 60 6 true = 833 ∧
    tier3KvRetainBps 40 4 false = 2500 := by
  decide

/-- Theorem 3 (K=V Halving Monotonicity):
    Enabling `kEqV = true` NEVER increases Tier-3 retained KV bytes for any
    layer count and any global interval. -/
theorem keqv_halving_monotone (nLayers globalEvery : Nat) :
    tier3KvRetainBps nLayers globalEvery true ≤ tier3KvRetainBps nLayers globalEvery false := by
  unfold tier3KvRetainBps
  split
  · omega
  · simp only [ite_true]
    have hle : nLayers ≤ nLayers * 2 := by omega
    have hpos : 0 < nLayers := by omega
    exact Nat.div_le_div_left hle hpos

/-- Theorem 4 (Tier-3 Retention Strictly Bounded Within [0, 10000] bps):
    No valid model profile ever produces a retention ratio exceeding 100%. -/
theorem tier3_retention_le_10000 (nLayers globalEvery : Nat) (kEqV : Bool)
    (hL : nLayers ≥ 1) :
    tier3KvRetainBps nLayers globalEvery kEqV ≤ 10000 := by
  unfold tier3KvRetainBps globalLayerCount
  have hne : nLayers ≠ 0 := by omega
  simp only [hne, ite_false]
  have hdiv : nLayers / globalEvery ≤ nLayers := Nat.div_le_self nLayers globalEvery
  have hg : (if globalEvery ≤ 1 then nLayers else max 1 (nLayers / globalEvery)) ≤ nLayers := by
    split <;> omega
  cases kEqV
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hmul : 10000 * (if globalEvery ≤ 1 then nLayers else max 1 (nLayers / globalEvery)) ≤ 10000 * nLayers :=
      Nat.mul_le_mul_left 10000 hg
    have h1 : (10000 * (if globalEvery ≤ 1 then nLayers else max 1 (nLayers / globalEvery))) / nLayers ≤ (10000 * nLayers) / nLayers :=
      Nat.div_le_div_right hmul
    have h2 : (10000 * nLayers) / nLayers = 10000 := Nat.mul_div_cancel 10000 (by omega)
    omega
  · simp only [ite_true]
    have hmul : 10000 * (if globalEvery ≤ 1 then nLayers else max 1 (nLayers / globalEvery)) ≤ 10000 * (nLayers * 2) := by
      have : nLayers ≤ nLayers * 2 := by omega
      exact Nat.mul_le_mul_left 10000 (Nat.le_trans hg this)
    have h1 : (10000 * (if globalEvery ≤ 1 then nLayers else max 1 (nLayers / globalEvery))) / (nLayers * 2) ≤ (10000 * (nLayers * 2)) / (nLayers * 2) :=
      Nat.div_le_div_right hmul
    have h2 : (10000 * (nLayers * 2)) / (nLayers * 2) = 10000 := Nat.mul_div_cancel 10000 (by omega)
    omega

/-- Theorem 5 (Super32 Head-Dim Alignment for Qwen4 & Gemma-4):
    Aligning `super32HeadDim` to an 8-element NEON lane boundary preserves
    `d > 0 ∧ d % 8 = 0` for Qwen4 (`256`), Gemma-4 (`512`), and arbitrary profiles. -/
def alignHeadDim8 (rawDim : Nat) : Nat :=
  if rawDim = 0 then 128
  else ((rawDim + 7) / 8) * 8

theorem align_head_dim_neon_valid (rawDim : Nat) :
    alignHeadDim8 rawDim ≥ 8 ∧ alignHeadDim8 rawDim % 8 = 0 := by
  unfold alignHeadDim8
  split
  · decide
  · constructor
    · omega
    · exact Nat.mul_mod_left ((rawDim + 7) / 8) 8

end Kontinuum.EmmuPooPolicySafety
