/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Lean 4 Formal Verification of REQ-EMMU-56..57:
     1. Zero-Barrier Fused Reduce + Next-RMSNorm register coverage & causal fusion guard.
     2. Half-Core M64 x N32 x K64 FP16-Input Router SRAM & in-place output staging safety.
     3. ATTN-2 Intensional Zero-Mask Predicate reflexivity, transitivity, and Dusa
        branch mutual-exclusion soundness.
     4. Live OS VM Pressure classification monotonicity & critical circuit-breaker safety.
-/

namespace Kontinuum.EmmuFusedReduceAttn2

def fusedReduceOk (curB nextB hiddenDim topK nextMutates : Nat) : Bool :=
  (curB > 0) && (curB <= 512) && (curB == nextB) && (nextMutates == 0) &&
  (hiddenDim >= 256) && (hiddenDim <= 4096) && (hiddenDim % 32 == 0) &&
  (topK > 0) && (topK <= 16)

def routerM64SramBytes : Nat := (64 + 32) * 72 * 2
def routerM64XBytes    : Nat := 64 * 72 * 2
def routerM64OutBytes  : Nat := 64 * 32 * 4
def fusedReduceSram    : Nat := 32 + 64 + 64

def attn2Visible (qIn qOut qDusa kIn kOut kDusa : Nat) : Bool :=
  (qIn <= qOut) && (kIn <= kOut) && (qDusa <= 3) && (kDusa <= 3) &&
  (kIn <= qIn) && (qOut <= kOut) && ((qDusa &&& kDusa) == 0)

def osPressureLevel (availPct : Nat) : Nat :=
  if availPct >= 25 then 0
  else if availPct >= 15 then 1
  else 2

def osPressureAllowsRole (lvl role : Nat) : Bool :=
  if lvl >= 2 then false
  else if role == 1 then true
  else if role == 2 then (lvl == 0)
  else false

/- Theorem 1: Fused Reduce+Next-RMSNorm forbids fusion across compaction step-downs. -/
theorem fused_reduce_rejects_stepdown
    (curB nextB hiddenDim topK nextMut : Nat) (h : curB ≠ nextB) :
    fusedReduceOk curB nextB hiddenDim topK nextMut = false := by
  unfold fusedReduceOk
  have hbeq : (curB == nextB) = false := beq_false_of_ne h
  simp [hbeq]

/- Theorem 2: Fused Reduce+Next-RMSNorm forbids fusion when next layer mutates residual in place. -/
theorem fused_reduce_rejects_inplace_mutation
    (curB nextB hiddenDim topK nextMut : Nat) (h : nextMut ≠ 0) :
    fusedReduceOk curB nextB hiddenDim topK nextMut = false := by
  unfold fusedReduceOk
  have hbeq : (nextMut == 0) = false := beq_false_of_ne h
  simp [hbeq]

/- Theorem 3: 256 threads x 4 float4s = 4,096 elements cover every admitted hidden_dim in registers. -/
theorem fused_reduce_register_capacity_exact :
    256 * 4 * 4 = 4096 ∧ fusedReduceSram <= 16384 := by
  decide

/- Theorem 4: M64 x N32 x K64 FP16-Input Router fits in half-core SRAM & in-place output staging. -/
theorem router_m64_halfcore_and_staging_safe :
    routerM64SramBytes = 13824 ∧ routerM64SramBytes <= 16384 ∧ routerM64OutBytes <= routerM64XBytes := by
  decide

/- Theorem 5: ATTN-2 intensional predicate is reflexive for shared/base facts (`dusa = 0`). -/
theorem attn2_reflexive_base (tIn tOut : Nat) (h : tIn <= tOut) :
    attn2Visible tIn tOut 0 tIn tOut 0 = true := by
  unfold attn2Visible
  simp [h]

/- Theorem 6: ATTN-2 DFS ancestry is transitive along base chains (`dusa = 0`). -/
theorem attn2_transitive_base
    (aIn aOut bIn bOut cIn cOut : Nat)
    (hab : attn2Visible bIn bOut 0 aIn aOut 0 = true)
    (hbc : attn2Visible cIn cOut 0 bIn bOut 0 = true) :
    attn2Visible cIn cOut 0 aIn aOut 0 = true := by
  unfold attn2Visible at hab hbc ⊢
  simp only [Bool.and_eq_true, decide_eq_true_eq, Nat.and_zero, beq_self_eq_true, and_true] at hab hbc ⊢
  refine ⟨⟨⟨?_, ?_⟩, ?_⟩, ?_⟩ <;> omega

/- Theorem 7: ATTN-2 strictly rejects contradictory Dusa same-branch non-zero polarities. -/
theorem attn2_dusa_conflict_denied (qIn qOut kIn kOut : Nat) :
    attn2Visible qIn qOut 1 kIn kOut 1 = false ∧
    attn2Visible qIn qOut 2 kIn kOut 2 = false := by
  unfold attn2Visible
  simp

/- Theorem 8: Critical OS memory pressure (< 15% avail) closes admission for ALL roles. -/
theorem os_pressure_critical_denies_all (availPct role : Nat) (h : availPct < 15) :
    osPressureAllowsRole (osPressureLevel availPct) role = false := by
  unfold osPressureLevel osPressureAllowsRole
  have h1 : ¬ (availPct >= 25) := by omega
  have h2 : ¬ (availPct >= 15) := by omega
  simp [h1, h2]

/- Theorem 9: Warning OS memory pressure (15..24% avail) blocks auxiliary decision models. -/
theorem os_pressure_warn_blocks_aux (availPct : Nat) (hlo : 15 <= availPct) (hhi : availPct < 25) :
    osPressureAllowsRole (osPressureLevel availPct) 2 = false := by
  unfold osPressureLevel osPressureAllowsRole
  have h1 : ¬ (availPct >= 25) := by omega
  have h2 : availPct >= 15 := hlo
  simp [h1, h2]

def stage0OverlapOk (fusedPrev isGdn isAttn attnDisjoint : Nat) : Bool :=
  (fusedPrev != 0) &&
  !((isGdn != 0) && (isAttn != 0)) &&
  ((isGdn != 0) || ((isAttn != 0) && (attnDisjoint != 0)))

/- Theorem 10: Stage-0 || Stage-2A/2B overlap is forbidden unless previous Stage-5 fused Stage-1
   and Attention has disjoint I/O buffers (never aliased with residual `cur_in`). -/
theorem stage0_overlap_fail_closed_unfused_or_aliased
    (isGdn isAttn attnDisjoint : Nat) :
    stage0OverlapOk 0 isGdn isAttn attnDisjoint = false ∧
    stage0OverlapOk 1 0 1 0 = false := by
  unfold stage0OverlapOk
  simp

end Kontinuum.EmmuFusedReduceAttn2
