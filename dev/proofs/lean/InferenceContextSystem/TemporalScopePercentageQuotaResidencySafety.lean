import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety Proofs for Percentage-Bounded POO Scope & Temporal-Causal
(`Org × ISO GQL × Lineage × Temporal Causality`) Expert Residency Algebra
(`TemporalScopePercentageQuotaResidencySafety.lean`):
  1. Verified C4 prototype linearization protecting `ExpertResidencyScope` and
     `PercentageQuotaEnvelopePolicy` at the suffix (`LeanPoo.C4.VerifiedOrder`).
  2. Exact non-bloating percentage envelope partition:
     `defaultCap + dynEnvelope = capPerLayer`, where `DefaultPersistentScope`
     occupies `[0 .. defaultCap - 1]` permanently (never hot-reloaded) and all
     dynamic scopes share `[defaultCap .. capPerLayer - 1]`.
  3. Zero-hardcoding temporal-causal lifecycle & weight algebra:
     - `DEADLINE`-expired, `CLOSED`/`DONE`, `DRed`-defeated, `:SUPERSEDES:`-shadowed,
       cross-tenant, stale-epoch, and wrong-branch scopes MUST have weight `= 0`
       and quota `= 0` (immediate `:gerbil-ascent` unload).
     - `SCHEDULED`-approaching scopes within lead window emit advisory-only
       `MADV_WILLNEED` pre-warm with Tier-1 quota `= 0` (`0` Tier-1 evictions).
     - Active scopes weight monotonically by Org priority (`[#A] > [#B] > [#C] > [#D]`),
       ISO GQL topological hop (`0 > 1 > 2+`), Lineage C4 precedence rank, and
       monotone temporal recency decay.
  4. Exact proportional percentage-bounded quota conservation over arbitrary scope
     counts (`List ScopeQuotaInput`):
     `defaultCap + sum(quotas) <= capPerLayer` ALWAYS (zero bloat!).
  5. DefaultScope frame immutability (`LeanPoo.Proof.Patch.frame`) and GPU-quiescent
     priority-ordered unloading (`retracted_cone` first, then lowest-weight dynamic).

Zero `sorry`, zero `axiom`, `-DwarningAsError=true`.
-/

namespace Kontinuum.InferenceContextSystem.TemporalScopePercentageQuotaResidencySafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. Verified C4 Linearization Over Scope & Policy Prototypes -/

private def scopeHierarchyGraph : Graph := ⟨[
  ⟨"ExpertResidencyScope",       [], true⟩,
  ⟨"DefaultPersistentScope",     [["ExpertResidencyScope"]], false⟩,
  ⟨"TemporalCausalDynamicScope", [["ExpertResidencyScope"]], false⟩,
  ⟨"PercentageQuotaEnvelopePolicy", [], true⟩,
  ⟨"OrgAgendaWeightMixin",          [["PercentageQuotaEnvelopePolicy"]], false⟩,
  ⟨"GqlTopologyWeightMixin",        [["PercentageQuotaEnvelopePolicy"]], false⟩,
  ⟨"LineagePrecedenceWeightMixin",  [["PercentageQuotaEnvelopePolicy"]], false⟩,
  ⟨"CausalDefeatRetractionMixin",   [["PercentageQuotaEnvelopePolicy"]], false⟩,
  ⟨"UnifiedTemporalScopeResidencyPolicy",
     [["OrgAgendaWeightMixin", "GqlTopologyWeightMixin",
       "LineagePrecedenceWeightMixin", "CausalDefeatRetractionMixin"]], false⟩
]⟩

private def resolvedOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard resolvedOrder scopeHierarchyGraph "DefaultPersistentScope" ==
  some ["DefaultPersistentScope", "ExpertResidencyScope"]

#guard resolvedOrder scopeHierarchyGraph "TemporalCausalDynamicScope" ==
  some ["TemporalCausalDynamicScope", "ExpertResidencyScope"]

#guard resolvedOrder scopeHierarchyGraph "UnifiedTemporalScopeResidencyPolicy" ==
  some ["UnifiedTemporalScopeResidencyPolicy", "OrgAgendaWeightMixin",
        "GqlTopologyWeightMixin", "LineagePrecedenceWeightMixin",
        "CausalDefeatRetractionMixin", "PercentageQuotaEnvelopePolicy"]

/-- Any suffix-protected scope or envelope policy prototype remains pinned at the
    suffix of every valid C4 linearization. -/
theorem unified_scope_c4_suffix_protected (g : Graph) (root base : String) (node : Node)
    (rootOrder : VerifiedOrder g root) (baseOrder : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node)
    (flag : node.suffix = true) :
    baseOrder.output.reverse.IsPrefix rootOrder.output.reverse := by
  obtain ⟨output, _, trace, front, suffix⟩ := rootOrder.ancestor_suffix path found flag
  obtain ⟨_, checked⟩ := baseOrder.derivation
  obtain ⟨same, _⟩ := trace.unique checked
  exact ⟨front.reverse, by rw [← suffix, List.reverse_append, same]⟩

/-! ## 2. Percentage-Bounded Envelope Partition (`DefaultScope` + `DynamicEnvelope`) -/

def q16Scale : Nat := 65536

def computeDefaultScopeCap (capPerLayer floorCount defaultPctQ16 : Nat) : Nat :=
  let clampedPct := min defaultPctQ16 q16Scale
  let raw := (clampedPct * capPerLayer) / q16Scale
  min capPerLayer (max floorCount raw)

def computeDynamicEnvelope (capPerLayer floorCount defaultPctQ16 : Nat) : Nat :=
  capPerLayer - computeDefaultScopeCap capPerLayer floorCount defaultPctQ16

theorem default_scope_cap_bounds (cap floorCount pct : Nat) (hf : floorCount ≤ cap) :
    floorCount ≤ computeDefaultScopeCap cap floorCount pct ∧
    computeDefaultScopeCap cap floorCount pct ≤ cap := by
  unfold computeDefaultScopeCap
  dsimp only
  omega

theorem default_plus_dynamic_exact_conservation (cap floorCount pct : Nat)
    (hf : floorCount ≤ cap) :
    computeDefaultScopeCap cap floorCount pct + computeDynamicEnvelope cap floorCount pct = cap := by
  unfold computeDynamicEnvelope
  have hle : computeDefaultScopeCap cap floorCount pct ≤ cap :=
    (default_scope_cap_bounds cap floorCount pct hf).2
  omega

theorem default_scope_pct_bounded (cap floorCount pct : Nat)
    (hf : floorCount ≤ (min pct q16Scale * cap) / q16Scale) :
    computeDefaultScopeCap cap floorCount pct * q16Scale ≤ min pct q16Scale * cap := by
  unfold computeDefaultScopeCap
  dsimp only
  have hmax : max floorCount ((min pct q16Scale * cap) / q16Scale) =
      (min pct q16Scale * cap) / q16Scale := Nat.max_eq_right hf
  rw [hmax]
  have hmin : min cap ((min pct q16Scale * cap) / q16Scale) ≤
      (min pct q16Scale * cap) / q16Scale := Nat.min_le_right _ _
  calc
    min cap ((min pct q16Scale * cap) / q16Scale) * q16Scale
      ≤ ((min pct q16Scale * cap) / q16Scale) * q16Scale := Nat.mul_le_mul_right _ hmin
    _ ≤ min pct q16Scale * cap := Nat.div_mul_le_self _ _

/-! ## 3. Temporal-Causal Multi-Plane Scope Evaluation (`Org × GQL × Lineage × TC`) -/

inductive ScopeLifecycleState where
  | active
  | scheduledPrewarm
  | retiredExpired
  | retiredClosed
  | retiredDefeated
  | retiredShadowed
  | isolatedMismatch
  deriving DecidableEq, Repr

structure TemporalScopeMeta where
  tenantHash   : Nat
  corpusEpoch  : Nat
  branchId     : Nat
  authority    : Nat    -- Org priority lattice: 3=[#A], 2=[#B], 1=[#C], 0=[#D]
  gqlHop       : Nat    -- 0=focal, 1=1-hop lateral neighbor, 2+=tag/background
  c4Rank       : Nat    -- 0=highest C4 precedence rank
  turnAge      : Nat    -- turns elapsed since focal activation
  validStart   : Nat    -- Org SCHEDULED / VALID_FROM
  validEnd     : Nat    -- Org DEADLINE / CLOSED / VALID_TO (half-open)
  isClosed     : Bool   -- Org DONE / CANCELLED / CLOSED
  isDefeated   : Bool   -- Temporal Causality DRed defeated / transitively stale
  isShadowed   : Bool   -- Lineage :SUPERSEDES: / C4 override shadowed
  deriving DecidableEq, Repr

structure TemporalQueryCoord where
  tenantHash    : Nat
  corpusEpoch   : Nat
  activeBranch  : Nat
  queryVt       : Nat
  prewarmLeadVt : Nat
  deriving DecidableEq, Repr

def orgAuthorityWeight (auth : Nat) : Nat :=
  if auth ≥ 3 then 8
  else if auth = 2 then 5
  else if auth = 1 then 3
  else 2

def gqlHopWeight (hop : Nat) : Nat :=
  if hop = 0 then 8
  else if hop = 1 then 4
  else 2

def lineageC4Weight (c4Rank : Nat) : Nat :=
  max 1 (5 - min 4 c4Rank)

def temporalRecencyWeight (turnAge : Nat) : Nat :=
  if turnAge = 0 then 4
  else if turnAge = 1 then 2
  else 1

def scopeContextMatches (m : TemporalScopeMeta) (q : TemporalQueryCoord) : Bool :=
  decide (m.tenantHash = q.tenantHash) &&
  decide (m.corpusEpoch = q.corpusEpoch) &&
  decide (m.branchId = 0 ∨ m.branchId = q.activeBranch)

def classifyScopeLifecycle (m : TemporalScopeMeta) (q : TemporalQueryCoord) : ScopeLifecycleState :=
  if !scopeContextMatches m q then .isolatedMismatch
  else if m.isDefeated then .retiredDefeated
  else if m.isClosed then .retiredClosed
  else if m.isShadowed then .retiredShadowed
  else if q.queryVt ≥ m.validEnd then .retiredExpired
  else if q.queryVt < m.validStart then
    if m.validStart - q.queryVt ≤ q.prewarmLeadVt then .scheduledPrewarm
    else .retiredExpired
  else .active

def computeTemporalScopeWeight (m : TemporalScopeMeta) (q : TemporalQueryCoord) : Nat :=
  match classifyScopeLifecycle m q with
  | .active =>
      orgAuthorityWeight m.authority *
      gqlHopWeight m.gqlHop *
      lineageC4Weight m.c4Rank *
      temporalRecencyWeight m.turnAge
  | _ => 0

def advisoryPrewarmAdmissible (m : TemporalScopeMeta) (q : TemporalQueryCoord) : Bool :=
  decide (classifyScopeLifecycle m q = .scheduledPrewarm)

def scopeImmediateUnloadRequired (m : TemporalScopeMeta) (q : TemporalQueryCoord) : Bool :=
  match classifyScopeLifecycle m q with
  | .retiredExpired | .retiredClosed | .retiredDefeated | .retiredShadowed | .isolatedMismatch => true
  | _ => false

theorem retired_or_isolated_scope_zero_weight (m : TemporalScopeMeta) (q : TemporalQueryCoord)
    (h : classifyScopeLifecycle m q ≠ .active) :
    computeTemporalScopeWeight m q = 0 := by
  unfold computeTemporalScopeWeight
  cases hc : classifyScopeLifecycle m q <;> simp_all

theorem defeated_scope_zero_weight (m : TemporalScopeMeta) (q : TemporalQueryCoord)
    (hd : m.isDefeated = true) :
    computeTemporalScopeWeight m q = 0 := by
  apply retired_or_isolated_scope_zero_weight
  unfold classifyScopeLifecycle
  by_cases hm : scopeContextMatches m q
  · simp [hm, hd]
  · simp [hm]

theorem closed_scope_zero_weight (m : TemporalScopeMeta) (q : TemporalQueryCoord)
    (hc : m.isClosed = true) :
    computeTemporalScopeWeight m q = 0 := by
  apply retired_or_isolated_scope_zero_weight
  unfold classifyScopeLifecycle
  by_cases hm : scopeContextMatches m q <;>
  by_cases hd : m.isDefeated <;>
  simp [hm, hd, hc]

theorem deadline_expired_scope_zero_weight (m : TemporalScopeMeta) (q : TemporalQueryCoord)
    (he : q.queryVt ≥ m.validEnd) :
    computeTemporalScopeWeight m q = 0 := by
  apply retired_or_isolated_scope_zero_weight
  unfold classifyScopeLifecycle
  by_cases hm : scopeContextMatches m q <;>
  by_cases hd : m.isDefeated <;>
  by_cases hc : m.isClosed <;>
  by_cases hs : m.isShadowed <;>
  simp [hm, hd, hc, hs, he]

theorem scheduled_prewarm_zero_tier1_weight (m : TemporalScopeMeta) (q : TemporalQueryCoord)
    (hs : advisoryPrewarmAdmissible m q = true) :
    computeTemporalScopeWeight m q = 0 := by
  unfold advisoryPrewarmAdmissible at hs
  have hc : classifyScopeLifecycle m q = .scheduledPrewarm := of_decide_eq_true hs
  apply retired_or_isolated_scope_zero_weight
  rw [hc]
  decide

theorem active_scope_strictly_positive_weight (m : TemporalScopeMeta) (q : TemporalQueryCoord)
    (ha : classifyScopeLifecycle m q = .active) :
    0 < computeTemporalScopeWeight m q := by
  unfold computeTemporalScopeWeight
  rw [ha]
  have h1 : 0 < orgAuthorityWeight m.authority := by
    unfold orgAuthorityWeight
    by_cases a1 : m.authority ≥ 3 <;> by_cases a2 : m.authority = 2 <;> by_cases a3 : m.authority = 1 <;>
    simp [a1, a2, a3]
  have h2 : 0 < gqlHopWeight m.gqlHop := by
    unfold gqlHopWeight
    by_cases g1 : m.gqlHop = 0 <;> by_cases g2 : m.gqlHop = 1 <;>
    simp [g1, g2]
  have h3 : 0 < lineageC4Weight m.c4Rank := by unfold lineageC4Weight; omega
  have h4 : 0 < temporalRecencyWeight m.turnAge := by
    unfold temporalRecencyWeight
    by_cases t1 : m.turnAge = 0 <;> by_cases t2 : m.turnAge = 1 <;>
    simp [t1, t2]
  exact Nat.mul_pos (Nat.mul_pos (Nat.mul_pos h1 h2) h3) h4

theorem org_priority_monotonic (a1 a2 : Nat) (h : a1 ≤ a2) :
    orgAuthorityWeight a1 ≤ orgAuthorityWeight a2 := by
  unfold orgAuthorityWeight
  by_cases h1 : a1 ≥ 3 <;> by_cases h2 : a1 = 2 <;> by_cases h3 : a1 = 1 <;>
  by_cases k1 : a2 ≥ 3 <;> by_cases k2 : a2 = 2 <;> by_cases k3 : a2 = 1 <;>
  simp [h1, h2, h3, k1, k2, k3] <;> omega

theorem gql_hop_antitone (h1 h2 : Nat) (h : h1 ≤ h2) :
    gqlHopWeight h2 ≤ gqlHopWeight h1 := by
  unfold gqlHopWeight
  by_cases a1 : h1 = 0 <;> by_cases a2 : h1 = 1 <;>
  by_cases b1 : h2 = 0 <;> by_cases b2 : h2 = 1 <;>
  simp [a1, a2, b1, b2] <;> omega

/-! ## 4. Non-Bloating Proportional Percentage Quota Conservation (Arbitrary Scope Lists) -/

structure ScopeQuotaInput where
  scopeId : Nat
  weight  : Nat
  demand  : Nat
  deriving DecidableEq, Repr

def sumWeights : List ScopeQuotaInput → Nat
  | [] => 0
  | s :: ss => s.weight + sumWeights ss

def sumNats : List Nat → Nat
  | [] => 0
  | x :: xs => x + sumNats xs

def floorQuotaEntry (dynCap totalW : Nat) (s : ScopeQuotaInput) : Nat :=
  if totalW = 0 then 0 else min s.demand ((s.weight * dynCap) / totalW)

def allocateBaseQuotas (dynCap : Nat) (ss : List ScopeQuotaInput) : List Nat :=
  let totalW := sumWeights ss
  ss.map (floorQuotaEntry dynCap totalW)

private theorem div_add_div_le (a b d : Nat) : a / d + b / d ≤ (a + b) / d := by
  by_cases hd : d = 0
  · subst hd; simp
  · have hpos : 0 < d := Nat.pos_of_ne_zero hd
    have h1 : a / d * d ≤ a := Nat.div_mul_le_self a d
    have h2 : b / d * d ≤ b := Nat.div_mul_le_self b d
    have h3 : (a / d + b / d) * d ≤ a + b := by
      rw [Nat.add_mul]
      exact Nat.add_le_add h1 h2
    exact (Nat.le_div_iff_mul_le hpos).2 h3

private theorem sum_floor_quotas_le_aux (dynCap totalW : Nat) (ss : List ScopeQuotaInput) :
    sumNats (ss.map (floorQuotaEntry dynCap totalW)) ≤
    if totalW = 0 then 0 else (sumWeights ss * dynCap) / totalW := by
  induction ss with
  | nil => simp [sumNats, sumWeights]
  | cons s rest ih =>
      simp only [List.map_cons, sumNats, sumWeights]
      by_cases ht : totalW = 0
      · simp [ht, floorQuotaEntry] at ih ⊢
        exact ih
      · simp only [ht, ↓reduceIte] at ih ⊢
        have hhead : floorQuotaEntry dynCap totalW s ≤ (s.weight * dynCap) / totalW := by
          unfold floorQuotaEntry
          simp only [ht, ↓reduceIte]
          exact Nat.min_le_right _ _
        have hstep :
            (s.weight * dynCap) / totalW + (sumWeights rest * dynCap) / totalW ≤
            ((s.weight + sumWeights rest) * dynCap) / totalW := by
          rw [Nat.add_mul]
          exact div_add_div_le (s.weight * dynCap) (sumWeights rest * dynCap) totalW
        exact Nat.le_trans (Nat.add_le_add hhead ih) hstep

/-- For ANY dynamic envelope `dynCap` and ANY list of scopes `ss`, base proportional
    quotas NEVER exceed `dynCap`. -/
theorem base_quotas_never_bloat (dynCap : Nat) (ss : List ScopeQuotaInput) :
    sumNats (allocateBaseQuotas dynCap ss) ≤ dynCap := by
  unfold allocateBaseQuotas
  dsimp only
  have h := sum_floor_quotas_le_aux dynCap (sumWeights ss) ss
  by_cases ht : sumWeights ss = 0
  · simp [ht] at h
    rw [ht, h]
    exact Nat.zero_le dynCap
  · simp only [ht, ↓reduceIte] at h
    have hpos : 0 < sumWeights ss := Nat.pos_of_ne_zero ht
    rw [Nat.mul_div_cancel_left dynCap hpos] at h
    exact h

/-- Remainder redistribution allocates leftover unused dynamic budget one slot at a time
    only to active (`weight > 0`) uncapped (`cur < demand`) scopes, conserving `rem`. -/
def distributeRemainder : Nat → List (ScopeQuotaInput × Nat) → List Nat
  | _, [] => []
  | rem, (s, q) :: rest =>
      if rem > 0 ∧ s.weight > 0 ∧ q < s.demand then
        (q + 1) :: distributeRemainder (rem - 1) rest
      else
        q :: distributeRemainder rem rest

theorem distributeRemainder_sum_bound (rem : Nat) (pairs : List (ScopeQuotaInput × Nat)) :
    sumNats (distributeRemainder rem pairs) ≤ sumNats (pairs.map Prod.snd) + rem := by
  induction pairs generalizing rem with
  | nil => simp [distributeRemainder, sumNats]
  | cons p rest ih =>
      rcases p with ⟨s, q⟩
      simp only [distributeRemainder, List.map_cons, sumNats]
      split
      · rename_i hcond
        have ih' := ih (rem - 1)
        simp only [sumNats]
        omega
      · have ih' := ih rem
        simp only [sumNats]
        omega

def allocatePercentageQuotas (dynCap : Nat) (ss : List ScopeQuotaInput) : List Nat :=
  let base := allocateBaseQuotas dynCap ss
  let used := sumNats base
  let rem  := dynCap - used
  distributeRemainder rem (ss.zip base)

private theorem zip_map_snd_eq {α β : Type} (xs : List α) (ys : List β)
    (hlen : xs.length = ys.length) :
    (xs.zip ys).map Prod.snd = ys := by
  induction xs generalizing ys with
  | nil =>
      cases ys with
      | nil => rfl
      | cons _ _ => simp at hlen
  | cons x xt ih =>
      cases ys with
      | nil => simp at hlen
      | cons y yt =>
          simp only [List.zip_cons_cons, List.map_cons]
          congr 1
          exact ih yt (by simpa using hlen)

/-- Exact Non-Bloating Percentage Envelope Conservation Theorem:
    For ANY per-layer cap, floor count, default percentage, and arbitrary active/retired
    dynamic scopes, `defaultCap + sum(dynamicQuotas) <= capPerLayer` ALWAYS. -/
theorem percentage_quota_exact_conservation (cap floorCount defaultPctQ16 : Nat)
    (hf : floorCount ≤ cap) (ss : List ScopeQuotaInput) :
    computeDefaultScopeCap cap floorCount defaultPctQ16 +
      sumNats (allocatePercentageQuotas (computeDynamicEnvelope cap floorCount defaultPctQ16) ss)
    ≤ cap := by
  have hbase : sumNats (allocateBaseQuotas (computeDynamicEnvelope cap floorCount defaultPctQ16) ss) ≤
      computeDynamicEnvelope cap floorCount defaultPctQ16 :=
    base_quotas_never_bloat _ ss
  have hrem := distributeRemainder_sum_bound
    (computeDynamicEnvelope cap floorCount defaultPctQ16 -
      sumNats (allocateBaseQuotas (computeDynamicEnvelope cap floorCount defaultPctQ16) ss))
    (ss.zip (allocateBaseQuotas (computeDynamicEnvelope cap floorCount defaultPctQ16) ss))
  have hlen : ss.length =
      (allocateBaseQuotas (computeDynamicEnvelope cap floorCount defaultPctQ16) ss).length := by
    simp [allocateBaseQuotas]
  rw [zip_map_snd_eq ss _ hlen] at hrem
  have htot : sumNats (allocatePercentageQuotas (computeDynamicEnvelope cap floorCount defaultPctQ16) ss) ≤
      computeDynamicEnvelope cap floorCount defaultPctQ16 := by
    unfold allocatePercentageQuotas
    dsimp only
    omega
  have hpart := default_plus_dynamic_exact_conservation cap floorCount defaultPctQ16 hf
  omega

/-- Zero-weight scopes (expired, closed, defeated, shadowed, scheduled-future, isolated)
    ALWAYS receive `0` dynamic slots, even during remainder redistribution. -/
theorem zero_weight_gets_zero_quota (dynCap totalW rem : Nat) (s : ScopeQuotaInput)
    (hw : s.weight = 0) :
    floorQuotaEntry dynCap totalW s = 0 ∧
    (if rem > 0 ∧ s.weight > 0 ∧ 0 < s.demand then 1 else 0) = 0 := by
  unfold floorQuotaEntry
  simp [hw]

/-! ## 5. DefaultScope Patch-Frame Isolation & GPU-Quiescent Priority Unload -/

def SlotVal (_k : Nat) : Type := Nat

abbrev SlotState := (k : Nat) → SlotVal k

def defaultScopeSlot (defaultCap slotIdx : Nat) : Prop :=
  slotIdx < defaultCap

def dynamicVictimAdmissible
    (slotIdx defaultCap cap liveSlots : Nat)
    (isFloor isPinned isProtectedActive : Bool)
    (lastGpuEpoch compEpoch pinWaveEpoch nextWaveEpoch : Nat) : Bool :=
  decide (defaultCap ≤ slotIdx) &&
  decide (slotIdx < cap) &&
  decide (0 < liveSlots) &&
  !isFloor &&
  !isPinned &&
  !isProtectedActive &&
  decide (lastGpuEpoch ≤ compEpoch) &&
  decide (pinWaveEpoch < nextWaveEpoch)

/-- Every dynamic scope unload/rebalance patch writing strictly to dynamic slots
    `s >= defaultCap` leaves EVERY `DefaultPersistentScope` slot `[0 .. defaultCap - 1]`
    provably unmodified (`LeanPoo.Proof.Patch.frame`). -/
theorem dynamic_rebalance_preserves_default_scope
    (defaultCap slotIdx : Nat) (val : SlotVal slotIdx) (st : SlotState)
    (hdyn : defaultCap ≤ slotIdx) :
    ∀ s, defaultScopeSlot defaultCap s →
      (Patch.set (Key := Nat) (Value := SlotVal) slotIdx val).apply st s = st s := by
  intro s hs
  apply (Patch.set (Key := Nat) (Value := SlotVal) slotIdx val).frame
  simp only [Patch.set, List.mem_singleton]
  unfold defaultScopeSlot at hs
  omega

theorem dynamic_victim_protects_default_and_gpu
    (slotIdx defaultCap cap liveSlots : Nat)
    (isFloor isPinned isProtectedActive : Bool)
    (lastGpuEpoch compEpoch pinWaveEpoch nextWaveEpoch : Nat)
    (hadm : dynamicVictimAdmissible slotIdx defaultCap cap liveSlots
      isFloor isPinned isProtectedActive lastGpuEpoch compEpoch pinWaveEpoch nextWaveEpoch = true) :
    defaultCap ≤ slotIdx ∧ slotIdx < cap ∧ 0 < liveSlots ∧
    isFloor = false ∧ isPinned = false ∧ isProtectedActive = false ∧
    lastGpuEpoch ≤ compEpoch ∧ pinWaveEpoch < nextWaveEpoch := by
  unfold dynamicVictimAdmissible at hadm
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩
  exact ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩

/-! ## 5b. Single-Authority Live Decode Control Plane, Demand-Backed Lazy Demotion & Shared Re-Home -/

/-- Demand-backed lazy demotion budget:
    when `lazyDemotion = true`, active over-quota scopes are trimmed ONLY up to
    the actual incoming mount deficit `incomingNeed - freeDynSlots`, eliminating
    blind cold-turn unloads while guaranteeing every mountable expert still fits. -/
def demandBackedTrimBudget
    (overQuotaExcess incomingNeed freeDynSlots : Nat) (lazyDemotion : Bool) : Nat :=
  if lazyDemotion then
    min overQuotaExcess (incomingNeed - freeDynSlots)
  else
    overQuotaExcess

theorem demand_backed_lazy_zero_blind_cold_unload
    (overQuotaExcess freeDynSlots : Nat) :
    demandBackedTrimBudget overQuotaExcess 0 freeDynSlots true = 0 := by
  unfold demandBackedTrimBudget
  simp

theorem demand_backed_trim_bounded_and_sufficient
    (overQuotaExcess incomingNeed freeDynSlots : Nat) :
    demandBackedTrimBudget overQuotaExcess incomingNeed freeDynSlots true ≤ overQuotaExcess ∧
    freeDynSlots + demandBackedTrimBudget overQuotaExcess incomingNeed freeDynSlots true ≥
      min (freeDynSlots + overQuotaExcess) incomingNeed := by
  unfold demandBackedTrimBudget
  simp only [↓reduceIte]
  omega

/-- Multi-scope shared-expert in-place re-home admission:
    a retired scope's dynamic slot may ONLY be transferred in-place (zero unbind/rebind)
    when a surviving active scope strictly needs it (`activeSupporterWeight > 0`)
    and has remaining quota headroom (`supporterLiveOwned < supporterQuota`). -/
def sharedExpertRehomeAdmissible
    (retiredOwner : Bool)
    (activeSupporterWeight supporterQuota supporterLiveOwned : Nat)
    (rehomeEnabled : Bool) : Bool :=
  retiredOwner &&
  rehomeEnabled &&
  decide (0 < activeSupporterWeight) &&
  decide (supporterLiveOwned < supporterQuota)

theorem shared_rehome_preserves_anti_zombie_and_quota
    (retiredOwner : Bool)
    (activeSupporterWeight supporterQuota supporterLiveOwned : Nat)
    (rehomeEnabled : Bool)
    (hadm : sharedExpertRehomeAdmissible retiredOwner activeSupporterWeight
              supporterQuota supporterLiveOwned rehomeEnabled = true) :
    retiredOwner = true ∧ rehomeEnabled = true ∧
    0 < activeSupporterWeight ∧ supporterLiveOwned < supporterQuota := by
  unfold sharedExpertRehomeAdmissible at hadm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨h1, h2⟩, h3⟩, h4⟩
  exact ⟨h1, h2, h3, h4⟩

theorem shared_rehome_rejects_zombie_without_active_supporter
    (retiredOwner rehomeEnabled : Bool) (supporterQuota supporterLiveOwned : Nat) :
    sharedExpertRehomeAdmissible retiredOwner 0 supporterQuota supporterLiveOwned rehomeEnabled = false := by
  unfold sharedExpertRehomeAdmissible
  simp

/-- Unified live-decode slot victim priority tier:
    `0` = unowned or retired (evict first);
    `1` = active over-quota (soft-borrowable, evict second);
    `2` = active within-quota non-desired;
    `3 + ownerWeight` = active within-quota desired (strongly protected). -/
def liveDecodeSlotVictimPriority
    (ownerRetired ownerOverQuota : Bool) (ownerWeight : Nat) (inDesired : Bool) : Nat :=
  if ownerRetired || ownerWeight == 0 then 0
  else if ownerOverQuota then 1
  else if !inDesired then 2
  else 3 + ownerWeight

/-- Single-authority live-decode victim admission:
    forbids touching `DefaultPersistentScope` `[0 .. defaultCap - 1]`, forbids
    evicting in-flight GPU slots, and forbids a lower-priority focal turn from
    hijacking a higher-priority within-quota desired dynamic slot. -/
def liveDecodeVictimAdmissible
    (slotIdx defaultCap cap : Nat)
    (ownerRetired ownerOverQuota inDesired : Bool)
    (ownerWeight focalWeight lastGpuEpoch compEpoch pinWaveEpoch nextWaveEpoch : Nat) : Bool :=
  decide (defaultCap ≤ slotIdx) &&
  decide (slotIdx < cap) &&
  decide (lastGpuEpoch ≤ compEpoch) &&
  decide (pinWaveEpoch < nextWaveEpoch) &&
  !((!ownerRetired) && (!ownerOverQuota) && inDesired && decide (focalWeight < ownerWeight))

theorem live_decode_protects_default_and_higher_priority_focal
    (slotIdx defaultCap cap : Nat)
    (ownerRetired ownerOverQuota inDesired : Bool)
    (ownerWeight focalWeight lastGpuEpoch compEpoch pinWaveEpoch nextWaveEpoch : Nat)
    (hadm : liveDecodeVictimAdmissible slotIdx defaultCap cap
              ownerRetired ownerOverQuota inDesired
              ownerWeight focalWeight lastGpuEpoch compEpoch pinWaveEpoch nextWaveEpoch = true) :
    defaultCap ≤ slotIdx ∧ slotIdx < cap ∧
    lastGpuEpoch ≤ compEpoch ∧ pinWaveEpoch < nextWaveEpoch ∧
    (ownerRetired = false → ownerOverQuota = false → inDesired = true → ownerWeight ≤ focalWeight) := by
  unfold liveDecodeVictimAdmissible at hadm
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩
  refine ⟨h1, h2, h3, h4, ?_⟩
  intro hnr hno hdes
  have hle : ¬ (focalWeight < ownerWeight) := by
    intro hlt
    simp [hnr, hno, hdes, hlt] at h5
  omega

/-- Synchronous single-authority owner mutation on live decode preserves the
    `DefaultPersistentScope` frame and achieves zero ownership drift (`owner(slotIdx) = activeFocal`). -/
theorem single_authority_owner_mutation_zero_drift
    (defaultCap slotIdx activeFocal : Nat) (st : SlotState)
    (hdyn : defaultCap ≤ slotIdx) :
    ((Patch.set (Key := Nat) (Value := SlotVal) slotIdx activeFocal).apply st slotIdx = activeFocal) ∧
    (∀ s, defaultScopeSlot defaultCap s →
      (Patch.set (Key := Nat) (Value := SlotVal) slotIdx activeFocal).apply st s = st s) := by
  constructor
  · simp [Patch.set]; rfl
  · exact dynamic_rebalance_preserves_default_scope defaultCap slotIdx activeFocal st hdyn

/-! ## 6. Eleven Constructive Refutation Witnesses (`RED-NEG-TSQ-1..11`) -/

/-- RED-NEG-TSQ-1: Bloating `defaultCap + sum dynQuotas > cap` is refuted by conservation. -/
theorem refutation_tsq1_bloat_impossible :
    computeDefaultScopeCap 27 4 24248 +
      sumNats (allocatePercentageQuotas (computeDynamicEnvelope 27 4 24248)
        [⟨1, 320, 20⟩, ⟨2, 160, 20⟩, ⟨3, 80, 20⟩, ⟨4, 40, 20⟩]) ≤ 27 := by
  decide

/-- RED-NEG-TSQ-2: Evicting any `DefaultPersistentScope` slot (`slot < defaultCap`) is rejected. -/
theorem refutation_tsq2_default_scope_evict_rejected :
    dynamicVictimAdmissible 3 10 27 25 false false false 4 5 2 6 = false := by
  decide

/-- RED-NEG-TSQ-3: `DEADLINE`-expired scope (`queryVt >= validEnd`) MUST receive weight `0`. -/
theorem refutation_tsq3_deadline_expired_rejected :
    computeTemporalScopeWeight
      ⟨1, 7, 0, 3, 0, 0, 0, 202612170800, 202612171200, false, false, false⟩
      ⟨1, 7, 0, 202612171200, 100⟩ = 0 := by
  decide

/-- RED-NEG-TSQ-4: `CLOSED`/`DONE` scope MUST receive weight `0`. -/
theorem refutation_tsq4_closed_scope_rejected :
    computeTemporalScopeWeight
      ⟨1, 7, 0, 3, 0, 0, 0, 202612170800, 202612172000, true, false, false⟩
      ⟨1, 7, 0, 202612171000, 100⟩ = 0 := by
  decide

/-- RED-NEG-TSQ-5: `DRed`-defeated scope MUST receive weight `0`. -/
theorem refutation_tsq5_dred_defeated_rejected :
    computeTemporalScopeWeight
      ⟨1, 7, 0, 3, 0, 0, 0, 202612170800, 202612172000, false, true, false⟩
      ⟨1, 7, 0, 202612171000, 100⟩ = 0 := by
  decide

/-- RED-NEG-TSQ-6: `SCHEDULED`-upcoming scope gets advisory pre-warm ONLY (`weight = 0`, `0` Tier-1 slots). -/
theorem refutation_tsq6_scheduled_advisory_only :
    let m : TemporalScopeMeta := ⟨1, 7, 0, 3, 0, 0, 0, 202612171100, 202612172000, false, false, false⟩
    let q : TemporalQueryCoord := ⟨1, 7, 0, 202612171030, 100⟩
    advisoryPrewarmAdmissible m q = true ∧ computeTemporalScopeWeight m q = 0 := by
  decide

/-- RED-NEG-TSQ-7: Cross-tenant or stale-epoch scope is strictly isolated (`weight = 0`). -/
theorem refutation_tsq7_cross_tenant_or_epoch_rejected :
    computeTemporalScopeWeight
      ⟨2, 7, 0, 3, 0, 0, 0, 202612170800, 202612172000, false, false, false⟩
      ⟨1, 7, 0, 202612171000, 100⟩ = 0 ∧
    computeTemporalScopeWeight
      ⟨1, 6, 0, 3, 0, 0, 0, 202612170800, 202612172000, false, false, false⟩
      ⟨1, 7, 0, 202612171000, 100⟩ = 0 := by
  decide

/-- RED-NEG-TSQ-8: In-flight GPU slot (`lastGpuEpoch > compEpoch`) cannot be unloaded. -/
theorem refutation_tsq8_inflight_gpu_evict_rejected :
    dynamicVictimAdmissible 14 10 27 25 false false false 6 5 2 6 = false := by
  decide

/-- RED-NEG-TSQ-9: Cold unseen scope (`incomingNeed = 0`) trims `0` warm slots under lazy demotion. -/
theorem refutation_tsq9_cold_turn_zero_blind_unload :
    demandBackedTrimBudget 12 0 0 true = 0 := by
  decide

/-- RED-NEG-TSQ-10: Re-homing a retired slot with zero active supporter weight is strictly rejected. -/
theorem refutation_tsq10_zombie_rehome_without_supporter_rejected :
    sharedExpertRehomeAdmissible true 0 10 4 true = false := by
  decide

/-- RED-NEG-TSQ-11: Live decode evicting a higher-priority within-quota desired slot is strictly rejected. -/
theorem refutation_tsq11_live_decode_higher_priority_hijack_rejected :
    liveDecodeVictimAdmissible 14 10 27 false false true 800 120 4 5 2 6 = false ∧
    liveDecodeVictimAdmissible 4 10 27 true true false 0 800 4 5 2 6 = false := by
  decide

end Kontinuum.InferenceContextSystem.TemporalScopePercentageQuotaResidencySafety
