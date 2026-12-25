/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Phase 68 Unified OOPP / EMMU Safety Properties
  (ADR-0081 x ADR-0097 x ADR-0099 x ADR-0105 x ADR-0106 x REQ-EMMU-57):
    1. Sub-layer pre-KV vs post-KV (MLP / o_proj) causal prefix seal sharing &
       unknown-target fail-closed isolation.
    2. Partition-equivalence radix phys_slot_map reuse soundness & C11 call bound.
    3. ATTN-2 zero-mask Euler-tour DFS interval ancestry equivalence & 2-bit Dusa mutex.
    4. ADR-0106 policy-sealed Q8_0 GDN speculative tree u32 collision immunity &
       SSE-abort 0-ULP readonly state preservation.
    5. REQ-EMMU-57 OS VM pressure quad-tier antitonicity & cross-tenant prune 403 guard.
-/

namespace UnifiedOoppSpecTreeAndSublayerSafety

/-! ### Section 1: Sub-Layer Pre-KV vs Post-KV Causal Prefix Sealing -/

inductive DeltaTarget where
  | oProj | outProj | gateProj | upProj | downProj | gateUpProj
  | w1 | w2 | w3 | fc1 | fc2
  | qProj | kProj | vProj | qkvProj | inProj | conv1d
  | unknown (code : Nat)
  deriving DecidableEq, Repr

def isPostKvTarget : DeltaTarget → Bool
  | .oProj | .outProj | .gateProj | .upProj | .downProj | .gateUpProj
  | .w1 | .w2 | .w3 | .fc1 | .fc2 => true
  | _ => false

theorem unknown_target_fails_closed_pre_kv (c : Nat) :
    isPostKvTarget (.unknown c) = false := rfl

section SublayerChain

variable {H S : Type}
variable (mixKv : Nat → H → S → H)
variable (mixEx : Nat → H → S → H)

def exitSeal (preSeal : H) (preKv postKv : Nat → S) : Nat → H
  | 0     => preSeal
  | l + 1 => mixEx l (mixKv l (exitSeal preSeal preKv postKv l) (preKv l)) (postKv l)

def kvSeal (preSeal : H) (preKv postKv : Nat → S) (l : Nat) : H :=
  mixKv l (exitSeal mixKv mixEx preSeal preKv postKv l) (preKv l)

private theorem exitSeal_eq_prefix
    (pA pB : H) (preA preB postA postB : Nat → S)
    (hPre : pA = pB)
    (k : Nat)
    (hPreK : ∀ j < k, preA j = preB j)
    (hPostK : ∀ j < k, postA j = postB j) :
    exitSeal mixKv mixEx pA preA postA k = exitSeal mixKv mixEx pB preB postB k := by
  induction k with
  | zero => exact hPre
  | succ m ih =>
    simp only [exitSeal]
    have hPrev := ih (fun j hj => hPreK j (by omega)) (fun j hj => hPostK j (by omega))
    have h1 := hPreK m (by omega)
    have h2 := hPostK m (by omega)
    rw [hPrev, h1, h2]

theorem post_kv_at_layer_k_shares_kv_through_k
    (pA pB : H) (preA preB postA postB : Nat → S) (k : Nat)
    (hPre : pA = pB)
    (hPreEq : ∀ j ≤ k, preA j = preB j)
    (hPostEq : ∀ j < k, postA j = postB j) :
    ∀ j ≤ k, kvSeal mixKv mixEx pA preA postA j = kvSeal mixKv mixEx pB preB postB j := by
  intro j hj
  simp only [kvSeal]
  have hEx := exitSeal_eq_prefix mixKv mixEx pA pB preA preB postA postB hPre j
    (fun i hi => hPreEq i (by omega))
    (fun i hi => hPostEq i (by omega))
  rw [hEx, hPreEq j hj]

theorem final_layer_post_kv_shares_all_backbone_kv
    (pA pB : H) (preA preB postA postB : Nat → S) (n : Nat) (hn : n ≥ 1)
    (hPre : pA = pB)
    (hPreAll : ∀ j < n, preA j = preB j)
    (hPostInit : ∀ j < n - 1, postA j = postB j) :
    ∀ j < n, kvSeal mixKv mixEx pA preA postA j = kvSeal mixKv mixEx pB preB postB j := by
  intro j hj
  exact post_kv_at_layer_k_shares_kv_through_k mixKv mixEx pA pB preA preB postA postB (n - 1)
    hPre (fun i hi => hPreAll i (by omega)) hPostInit j (by omega)

private theorem exitSeal_ne_propagate
    (hInjKv : ∀ l h1 h2 s1 s2, mixKv l h1 s1 = mixKv l h2 s2 → h1 = h2 ∧ s1 = s2)
    (hInjEx : ∀ l h1 h2 s1 s2, mixEx l h1 s1 = mixEx l h2 s2 → h1 = h2 ∧ s1 = s2)
    (pA pB : H) (preA preB postA postB : Nat → S) (k : Nat)
    (hNe : exitSeal mixKv mixEx pA preA postA k ≠ exitSeal mixKv mixEx pB preB postB k) :
    ∀ d, exitSeal mixKv mixEx pA preA postA (k + d) ≠
         exitSeal mixKv mixEx pB preB postB (k + d) := by
  intro d
  induction d with
  | zero => simpa using hNe
  | succ m ih =>
    have hStep : k + (m + 1) = (k + m) + 1 := by omega
    rw [hStep]
    simp only [exitSeal]
    intro hEq
    have ⟨hKvEq, _⟩ := hInjEx (k + m) _ _ _ _ hEq
    have ⟨hExEq, _⟩ := hInjKv (k + m) _ _ _ _ hKvEq
    exact ih hExEq

theorem post_kv_at_layer_k_diverges_exit_and_deeper_kv
    (hInjKv : ∀ l h1 h2 s1 s2, mixKv l h1 s1 = mixKv l h2 s2 → h1 = h2 ∧ s1 = s2)
    (hInjEx : ∀ l h1 h2 s1 s2, mixEx l h1 s1 = mixEx l h2 s2 → h1 = h2 ∧ s1 = s2)
    (pA pB : H) (preA preB postA postB : Nat → S) (k : Nat)
    (hPostNe : postA k ≠ postB k) :
    exitSeal mixKv mixEx pA preA postA (k + 1) ≠ exitSeal mixKv mixEx pB preB postB (k + 1) ∧
    ∀ j > k, kvSeal mixKv mixEx pA preA postA j ≠ kvSeal mixKv mixEx pB preB postB j := by
  have hEx1 : exitSeal mixKv mixEx pA preA postA (k + 1) ≠
              exitSeal mixKv mixEx pB preB postB (k + 1) := by
    simp only [exitSeal]
    intro hEq
    have ⟨_, hSEq⟩ := hInjEx k _ _ _ _ hEq
    exact hPostNe hSEq
  refine ⟨hEx1, ?_⟩
  intro j hj
  have ⟨d, hd⟩ : ∃ d, j = (k + 1) + d := ⟨j - (k + 1), by omega⟩
  rw [hd]
  simp only [kvSeal]
  intro hKvEq
  have ⟨hExEq, _⟩ := hInjKv ((k + 1) + d) _ _ _ _ hKvEq
  exact exitSeal_ne_propagate mixKv mixEx hInjKv hInjEx pA pB preA preB postA postB (k + 1) hEx1 d hExEq

theorem pre_kv_at_layer_k_isolates_from_k_onward
    (hInjKv : ∀ l h1 h2 s1 s2, mixKv l h1 s1 = mixKv l h2 s2 → h1 = h2 ∧ s1 = s2)
    (hInjEx : ∀ l h1 h2 s1 s2, mixEx l h1 s1 = mixEx l h2 s2 → h1 = h2 ∧ s1 = s2)
    (pA pB : H) (preA preB postA postB : Nat → S) (k : Nat)
    (hPreNe : preA k ≠ preB k) :
    ∀ j ≥ k, kvSeal mixKv mixEx pA preA postA j ≠ kvSeal mixKv mixEx pB preB postB j := by
  have hKvK : kvSeal mixKv mixEx pA preA postA k ≠ kvSeal mixKv mixEx pB preB postB k := by
    simp only [kvSeal]
    intro hEq
    have ⟨_, hSEq⟩ := hInjKv k _ _ _ _ hEq
    exact hPreNe hSEq
  have hEx1 : exitSeal mixKv mixEx pA preA postA (k + 1) ≠
              exitSeal mixKv mixEx pB preB postB (k + 1) := by
    simp only [exitSeal]
    intro hEq
    have ⟨hK, _⟩ := hInjEx k _ _ _ _ hEq
    exact hKvK hK
  intro j hj
  by_cases hjk : j = k
  · subst hjk; exact hKvK
  · have ⟨d, hd⟩ : ∃ d, j = (k + 1) + d := ⟨j - (k + 1), by omega⟩
    rw [hd]
    simp only [kvSeal]
    intro hEq
    have ⟨hExEq, _⟩ := hInjKv ((k + 1) + d) _ _ _ _ hEq
    exact exitSeal_ne_propagate mixKv mixEx hInjKv hInjEx pA pB preA preB postA postB (k + 1) hEx1 d hExEq

end SublayerChain

/-! ### Section 2: Partition-Equivalence Radix Reuse Soundness -/

def SamePartition {α β : Type} (B : Nat) (f : Nat → α) (g : Nat → β) : Prop :=
  ∀ b1 b2, b1 < B → b2 < B → (f b1 = f b2 ↔ g b1 = g b2)

def RadixEligible {α : Type} (key : Nat → α) (tokEqPrefix : Nat → Nat → Nat → Prop)
    (b1 b2 blk : Nat) : Prop :=
  key b1 = key b2 ∧ tokEqPrefix b1 b2 blk

theorem same_partition_implies_same_radix_sharing
    {α β : Type} (B : Nat) (k1 : Nat → α) (k2 : Nat → β)
    (tokEq : Nat → Nat → Nat → Prop)
    (hPart : SamePartition B k1 k2)
    (b1 b2 blk : Nat) (hb1 : b1 < B) (hb2 : b2 < B) :
    RadixEligible k1 tokEq b1 b2 blk ↔ RadixEligible k2 tokEq b1 b2 blk := by
  simp only [RadixEligible, hPart b1 b2 hb1 hb2]

theorem partition_reuse_preserves_cross_tenant_isolation
    {α β : Type} (B nBlk : Nat) (k1 : Nat → α) (k2 : Nat → β)
    (slotMap : Nat → Nat → Nat)
    (hIso1 : ∀ b1 b2 l1 l2, b1 < B → b2 < B → l1 < nBlk → l2 < nBlk →
      slotMap b1 l1 = slotMap b2 l2 → k1 b1 = k1 b2 ∧ l1 = l2)
    (hPart : SamePartition B k1 k2) :
    ∀ b1 b2 l1 l2, b1 < B → b2 < B → l1 < nBlk → l2 < nBlk →
      slotMap b1 l1 = slotMap b2 l2 → k2 b1 = k2 b2 ∧ l1 = l2 := by
  intro b1 b2 l1 l2 hb1 hb2 hl1 hl2 hSlot
  have ⟨hk1, hlEq⟩ := hIso1 b1 b2 l1 l2 hb1 hb2 hl1 hl2 hSlot
  exact ⟨(hPart b1 b2 hb1 hb2).mp hk1, hlEq⟩

theorem partition_reuse_c11_calls_bounded
    (nLayers distinctPairs c11Calls reusedLayers : Nat)
    (hDist : distinctPairs ≤ nLayers)
    (hCalls : c11Calls = distinctPairs)
    (hSum : c11Calls + reusedLayers = nLayers) :
    c11Calls ≤ nLayers ∧ reusedLayers = nLayers - distinctPairs := by
  omega

/-! ### Section 3: ATTN-2 Zero-Mask Euler-Tour DFS Interval Predicate -/

def attn2Visible (qIn qOut qDusa kIn kOut kDusa : Nat) : Bool :=
  decide (qIn ≤ qOut ∧ kIn ≤ kOut ∧ qDusa ≤ 3 ∧ kDusa ≤ 3 ∧
          kIn ≤ qIn ∧ qOut ≤ kOut ∧ (qDusa &&& kDusa) = 0)

theorem attn2_reflexive_when_dusa_zero (tIn tOut : Nat) (hValid : tIn ≤ tOut) :
    attn2Visible tIn tOut 0 tIn tOut 0 = true := by
  simp [attn2Visible, hValid]

theorem attn2_transitive_when_dusa_zero
    (aIn aOut bIn bOut cIn cOut : Nat)
    (hab : attn2Visible bIn bOut 0 aIn aOut 0 = true)
    (hbc : attn2Visible cIn cOut 0 bIn bOut 0 = true) :
    attn2Visible cIn cOut 0 aIn aOut 0 = true := by
  simp only [attn2Visible, decide_eq_true_eq] at hab hbc ⊢
  omega

theorem attn2_antisymmetric_intervals
    (aIn aOut bIn bOut : Nat)
    (hab : attn2Visible bIn bOut 0 aIn aOut 0 = true)
    (hba : attn2Visible aIn aOut 0 bIn bOut 0 = true) :
    aIn = bIn ∧ aOut = bOut := by
  simp only [attn2Visible, decide_eq_true_eq] at hab hba
  omega

theorem attn2_dusa_conflict_blocks_even_ancestor
    (qIn qOut qDusa kIn kOut kDusa : Nat)
    (hConflict : (qDusa &&& kDusa) ≠ 0) :
    attn2Visible qIn qOut qDusa kIn kOut kDusa = false := by
  simp only [attn2Visible, decide_eq_false_iff_not]
  intro h
  exact hConflict h.2.2.2.2.2.2

theorem attn2_equiv_ancestor_iff_interval
    (dfsIn dfsOut dusa : Nat → Nat)
    (anc : Nat → Nat → Bool)
    (q k : Nat)
    (hValidQ : dfsIn q ≤ dfsOut q)
    (hValidK : dfsIn k ≤ dfsOut k)
    (hDusaQ : dusa q ≤ 3)
    (hDusaK : dusa k ≤ 3)
    (hEuler : anc q k = true ↔ (dfsIn k ≤ dfsIn q ∧ dfsOut q ≤ dfsOut k)) :
    attn2Visible (dfsIn q) (dfsOut q) (dusa q) (dfsIn k) (dfsOut k) (dusa k) = true ↔
      (anc q k = true ∧ (dusa q &&& dusa k) = 0) := by
  simp only [attn2Visible, decide_eq_true_eq, hEuler]
  constructor
  · intro h
    exact ⟨⟨h.2.2.2.2.1, h.2.2.2.2.2.1⟩, h.2.2.2.2.2.2⟩
  · intro ⟨⟨h1, h2⟩, h3⟩
    exact ⟨hValidQ, hValidK, hDusaQ, hDusaK, h1, h2, h3⟩

/-! ### Section 4: ADR-0106 Policy-Sealed Q8_0 Spec-Tree Guards -/

def policyGuardOk (reqDom expDom : Nat) (reqSeal expSeal : String) : Bool :=
  decide (reqDom > 0 ∧ expDom > 0 ∧ reqDom = expDom ∧ reqSeal = expSeal)

def effectiveCommitLen (guardOk commitFlag : Bool) (accLen : Nat) : Nat :=
  if guardOk && commitFlag then accLen else 0

def applyStateStep {St : Type} (commitLen : Nat) (s0 sNext : St) : St :=
  if commitLen > 0 then sNext else s0

theorem spec_tree_u32_collision_rejected
    {St : Type}
    (effDom : Nat → String → Nat)
    (d1 d2 : Nat) (p1 p2 : String) (commitFlag : Bool) (accLen : Nat) (s0 sNext : St)
    (_hCollide : effDom d1 p1 = effDom d2 p2)
    (hDiff : d1 ≠ d2 ∨ p1 ≠ p2) :
    policyGuardOk d1 d2 p1 p2 = false ∧
    effectiveCommitLen (policyGuardOk d1 d2 p1 p2) commitFlag accLen = 0 ∧
    applyStateStep (effectiveCommitLen (policyGuardOk d1 d2 p1 p2) commitFlag accLen) s0 sNext = s0 := by
  have hG : policyGuardOk d1 d2 p1 p2 = false := by
    simp only [policyGuardOk, decide_eq_false_iff_not]
    intro ⟨_, _, hd, hp⟩
    rcases hDiff with hdn | hpn
    · exact hdn hd
    · exact hpn hp
  simp [hG, effectiveCommitLen, applyStateStep]

theorem spec_tree_sse_abort_preserves_state
    {St : Type} (guardOk : Bool) (accLen : Nat) (s0 sNext : St) :
    effectiveCommitLen guardOk false accLen = 0 ∧
    applyStateStep (effectiveCommitLen guardOk false accLen) s0 sNext = s0 := by
  simp [effectiveCommitLen, applyStateStep]

theorem spec_tree_commit_bounded_by_accept_and_k
    (guardOk commitFlag : Bool) (accLen K : Nat) (hAcc : accLen ≤ K) :
    effectiveCommitLen guardOk commitFlag accLen ≤ accLen ∧
    effectiveCommitLen guardOk commitFlag accLen ≤ K := by
  unfold effectiveCommitLen
  cases guardOk <;> cases commitFlag <;> simp <;> omega

/-! ### Section 5: REQ-EMMU-57 OS VM Pressure Monotonicity & Cross-Tenant Prune Guard -/

def osAvailToPressure (extPct availPct : Nat) : Nat :=
  let ec := min 15 extPct
  if availPct ≥ 25 then 0
  else if availPct ≥ 15 then 1
  else if availPct < ec then 3
  else 2

theorem os_pressure_antitone_in_avail_pct
    (extPct p1 p2 : Nat) (hle : p1 ≤ p2) :
    osAvailToPressure extPct p1 ≥ osAvailToPressure extPct p2 := by
  unfold osAvailToPressure
  dsimp only
  by_cases h1 : p1 ≥ 25 <;> by_cases h2 : p2 ≥ 25 <;>
  by_cases h3 : p1 ≥ 15 <;> by_cases h4 : p2 ≥ 15 <;>
  by_cases h5 : p1 < min 15 extPct <;> by_cases h6 : p2 < min 15 extPct <;>
  simp [h1, h2, h3, h4, h5, h6] <;> omega

theorem os_pressure_bounded_quad_tier (extPct availPct : Nat) :
    osAvailToPressure extPct availPct ≤ 3 := by
  unfold osAvailToPressure
  dsimp only
  by_cases h1 : availPct ≥ 25 <;> by_cases h2 : availPct ≥ 15 <;>
  by_cases h3 : availPct < min 15 extPct <;>
  simp [h1, h2, h3]

def guardedPruneResult (reqDom wDom fDom prevCount : Nat) : Nat × Nat :=
  if reqDom > 0 ∧ wDom = reqDom ∧ fDom = reqDom then
    (200, prevCount + 1)
  else
    (403, prevCount)

theorem cross_tenant_prune_rejected_zero_mutation
    (reqDom wDom fDom prevCount : Nat)
    (hBad : reqDom = 0 ∨ wDom ≠ reqDom ∨ fDom ≠ reqDom) :
    guardedPruneResult reqDom wDom fDom prevCount = (403, prevCount) := by
  have hNot : ¬ (reqDom > 0 ∧ wDom = reqDom ∧ fDom = reqDom) := by
    intro ⟨hPos, hw, hf⟩
    rcases hBad with hz | hwn | hfn
    · omega
    · exact hwn hw
    · exact hfn hf
  simp [guardedPruneResult, hNot]

end UnifiedOoppSpecTreeAndSublayerSafety
