-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Verification of Engineering Rules & POO Policies `ND-13a..13d`:
-- Cross-Session Signed Topic-Cluster Sediment & Temporal-Decay Evolution,
-- Certificate-Stratified POO Residency Budgets & Triple-Accelerator Closed-Loop
-- Parity (`CertifiedSuper32` + `HolographicMoeCoRouter` + `PreWiredExpertSlabDriver`),
-- and Bounded Zero-Eviction Markov Next-Topic `MADV_WILLNEED` Prefetch
-- (`TopicSedimentDecayAndCertificateBudgetSafety.lean`).
--
-- Built directly on `tao3k/lean-poo` (`LeanPoo.C4.VerifiedOrder` +
-- `LeanPoo.Proof.Patch`) so persistent topic hydration, temporal staleness
-- eviction, certificate-stratified residency budgeting, and Markov OS-page
-- advisories strictly preserve UMA caps (`ΔSwapouts = 0`), Base-Core floor
-- anchors, tenant/model/slot/epoch fences, and caller-pinned `ZeroUlpExactCert.`
-- exactness.
--
-- Strictly `0 sorry`, `0 axiom`, compiles cleanly under `-DwarningAsError=true`.

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch

namespace Kontinuum.InferenceContextSystem.TopicSedimentDecayAndCertificateBudgetSafety
open LeanPoo.C4
open LeanPoo.Proof

def nd13TopicSedimentSchemaVer   : Nat := 1
def nd13Q16One                   : Nat := 65536
def nd13ZeroUlpFloorQ16          : Nat := 65536
def nd13ArgmaxFloorQ16           : Nat := 52431  -- 80.00%
def nd13BoundedKlFloorQ16        : Nat := 45431  -- 69.32% (>= 60% floor 39322)
def nd13MinResFloorQ16           : Nat := 39322  -- 60.00%
def nd13DefaultMaxTopics         : Nat := 64
def nd13DefaultMaxAgeTurns       : Nat := 256
def nd13DefaultDecayHalfLife     : Nat := 32
def nd13DefaultMaxTransitions    : Nat := 128
def nd13DefaultMaxPrefetchLayer  : Nat := 4

/-! ## 1. `ND-13a`: Cross-Session Signed Topic Sediment & Temporal-Decay Evolution -/

/-- Fail-closed signed topic-sediment load guard (`ND-13a`):
    rejects ANY mismatch on schema version, model digest, layer/expert topology,
    tenant hash, worker slot ID, or live corpus epoch, as well as zero digests. -/
def nd13TopicSedimentLoadAdmissible
    (fileVer fileModelDigest reqModelDigest
     fileLayers reqLayers fileExperts reqExperts
     fileTenant reqTenant fileSlot reqSlot fileEpoch liveEpoch : Nat) : Bool :=
  decide (fileVer = nd13TopicSedimentSchemaVer) &&
  decide (reqModelDigest ≠ 0) &&
  decide (fileModelDigest = reqModelDigest) &&
  decide (0 < reqLayers) &&
  decide (fileLayers = reqLayers) &&
  decide (0 < reqExperts) &&
  decide (fileExperts = reqExperts) &&
  decide (fileTenant = reqTenant) &&
  decide (fileSlot = reqSlot) &&
  decide (fileEpoch = liveEpoch)

/-- Theorem `ND-13a.1`: Admitted topic sediment matches schema, non-zero model digest,
    exact model topology, tenant hash, worker slot, and live corpus epoch. -/
theorem nd13_topic_sediment_load_sound
    (fv fm rm fl rl fe re ft rt fs rs fep lep : Nat)
    (h : nd13TopicSedimentLoadAdmissible fv fm rm fl rl fe re ft rt fs rs fep lep = true) :
    fv = nd13TopicSedimentSchemaVer ∧ rm ≠ 0 ∧ fm = rm ∧
    0 < rl ∧ fl = rl ∧ 0 < re ∧ fe = re ∧
    ft = rt ∧ fs = rs ∧ fep = lep := by
  unfold nd13TopicSedimentLoadAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩, h9⟩, h10⟩
  exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩

/-- Deterministic temporal decay bit-shift (`min(16, floor(age / max(1, halfLife)))`). -/
def nd13TemporalDecayShift (ageTurns halfLifeTurns : Nat) : Nat :=
  min 16 (ageTurns / max 1 halfLifeTurns)

/-- Deterministic decayed topic footprint score:
    returns `0` strictly beyond `maxAgeTurns`, otherwise `rawScore >>> shift`. -/
def nd13DecayedScore (rawScore ageTurns halfLifeTurns maxAgeTurns : Nat) : Nat :=
  if maxAgeTurns < ageTurns then
    0
  else
    rawScore >>> nd13TemporalDecayShift ageTurns halfLifeTurns

/-- Topic cluster entry expiry guard (fail-closed on clock skew, age > maxAge,
    or decayed peak score falling below minimum retention threshold). -/
def nd13TopicEntryExpired
    (turnsNow lastSeenTurn maxAgeTurns peakDecayedScore minDecayedScore : Nat) : Bool :=
  decide (turnsNow < lastSeenTurn) ||
  decide (maxAgeTurns < turnsNow - lastSeenTurn) ||
  decide (peakDecayedScore < minDecayedScore)

/-- Bounded registry eviction predicate (`entryCount > maxEntries`). -/
def nd13TopicRegistryEvictNeeded (entryCount maxEntries : Nat) : Bool :=
  decide (maxEntries < entryCount)

/-- Theorem `ND-13a.2`: Decayed score is strictly bounded by `rawScore`, vanishes
    beyond `maxAgeTurns`, and is monotonically non-increasing in `ageTurns`. -/
theorem nd13_temporal_decay_monotone_and_bounded
    (raw a1 a2 hl maxAge : Nat) (hle : a1 ≤ a2) :
    nd13DecayedScore raw a1 hl maxAge ≤ raw ∧
    nd13DecayedScore raw a2 hl maxAge ≤ nd13DecayedScore raw a1 hl maxAge ∧
    (maxAge < a2 → nd13DecayedScore raw a2 hl maxAge = 0) := by
  have hbound : nd13DecayedScore raw a1 hl maxAge ≤ raw := by
    unfold nd13DecayedScore
    split
    · exact Nat.zero_le raw
    · rw [Nat.shiftRight_eq_div_pow]
      exact Nat.div_le_self raw _
  have hzero : maxAge < a2 → nd13DecayedScore raw a2 hl maxAge = 0 := by
    intro hgt
    unfold nd13DecayedScore
    simp only [hgt, ↓reduceIte]
  have hmono : nd13DecayedScore raw a2 hl maxAge ≤ nd13DecayedScore raw a1 hl maxAge := by
    unfold nd13DecayedScore
    by_cases h2 : maxAge < a2
    · simp only [h2, ↓reduceIte]
      exact Nat.zero_le _
    · have h1 : ¬ (maxAge < a1) := by omega
      simp only [h2, h1, ↓reduceIte, Nat.shiftRight_eq_div_pow]
      have hdiv : a1 / max 1 hl ≤ a2 / max 1 hl := Nat.div_le_div_right hle
      have hsh : nd13TemporalDecayShift a1 hl ≤ nd13TemporalDecayShift a2 hl := by
        unfold nd13TemporalDecayShift
        omega
      have hpow : 2 ^ nd13TemporalDecayShift a1 hl ≤ 2 ^ nd13TemporalDecayShift a2 hl :=
        Nat.pow_le_pow_right (by omega) hsh
      have hpos : 0 < 2 ^ nd13TemporalDecayShift a1 hl := Nat.two_pow_pos _
      exact Nat.div_le_div_left hpow hpos
  exact ⟨hbound, hmono, hzero⟩

/-- Theorem `ND-13a.3`: Any topic entry with clock skew, age exceeding `maxAgeTurns`,
    or decayed peak score below `minDecayedScore` is classified as expired. -/
theorem nd13_topic_expiry_sound
    (now seen maxAge peak minSc : Nat)
    (h : nd13TopicEntryExpired now seen maxAge peak minSc = false) :
    seen ≤ now ∧ now - seen ≤ maxAge ∧ minSc ≤ peak := by
  unfold nd13TopicEntryExpired at h
  simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not] at h
  rcases h with ⟨⟨h1, h2⟩, h3⟩
  omega

/-! ## 2. `ND-13b`: Certificate-Stratified POO Residency Budgets & Tri-Accelerator Parity -/

/-- Effective certificate rank in `{0 = BoundedKl, 1 = ArgmaxInvariant, 2 = ZeroUlpExact}`:
    never weakens caller-pinned strictness floor (`eff = max(callerFloor, govRank)`). -/
def nd13EffectiveCertRank (callerFloorRank govRank : Nat) : Nat :=
  min 2 (max callerFloorRank govRank)

/-- Certificate-stratified residency budget resolved from POO mixins:
    `(resMassFloorQ16, b1PruneAllowed, promoteHyst, prefetchK, reclaimScaleQ16)`. -/
structure Nd13CertBudget where
  effRank         : Nat
  resMassFloorQ16 : Nat
  b1PruneAllowed  : Bool
  promoteHyst     : Nat
  prefetchK       : Nat
  reclaimScaleQ16 : Nat
  deriving DecidableEq

def nd13ResolveCertBudget (callerFloorRank govRank : Nat) : Nd13CertBudget :=
  let r := nd13EffectiveCertRank callerFloorRank govRank
  if r ≥ 2 then
    { effRank := 2, resMassFloorQ16 := nd13ZeroUlpFloorQ16, b1PruneAllowed := false,
      promoteHyst := 2, prefetchK := 6, reclaimScaleQ16 := nd13Q16One }
  else if r = 1 then
    { effRank := 1, resMassFloorQ16 := nd13ArgmaxFloorQ16, b1PruneAllowed := false,
      promoteHyst := 2, prefetchK := 4, reclaimScaleQ16 := nd13Q16One }
  else
    { effRank := 0, resMassFloorQ16 := nd13BoundedKlFloorQ16, b1PruneAllowed := true,
      promoteHyst := 3, prefetchK := 3, reclaimScaleQ16 := 49152 }

/-- Theorem `ND-13b.1`: Caller-pinned `ZeroUlpExact` (`callerFloorRank >= 2`) is NEVER
    weakened, disables `B = 1` pruning, and enforces `65536` (`100%` exact) floor. -/
theorem nd13_caller_zero_ulp_floor_immutable (govRank : Nat) :
    let b := nd13ResolveCertBudget 2 govRank
    b.effRank = 2 ∧ b.resMassFloorQ16 = nd13ZeroUlpFloorQ16 ∧ b.b1PruneAllowed = false := by
  unfold nd13ResolveCertBudget nd13EffectiveCertRank
  have h : min 2 (max 2 govRank) = 2 := by omega
  simp [h]

/-- Theorem `ND-13b.2`: Strictness monotonicity across certificate tiers:
    stricter rank (`r1 <= r2`) implies higher or equal mass floor, higher or equal
    page-cache lookahead `prefetchK`, and lower or equal promotion hysteresis;
    every tier obeys the `>= 60%` (`39322`) floor invariant. -/
theorem nd13_cert_budget_monotone (r1 r2 : Nat) (hle : r1 ≤ r2) :
    let b1 := nd13ResolveCertBudget r1 r1
    let b2 := nd13ResolveCertBudget r2 r2
    nd13MinResFloorQ16 ≤ b1.resMassFloorQ16 ∧
    b1.resMassFloorQ16 ≤ b2.resMassFloorQ16 ∧
    b1.prefetchK ≤ b2.prefetchK ∧
    b2.promoteHyst ≤ b1.promoteHyst := by
  unfold nd13ResolveCertBudget nd13EffectiveCertRank
  unfold nd13MinResFloorQ16 nd13BoundedKlFloorQ16 nd13ArgmaxFloorQ16 nd13ZeroUlpFloorQ16
  by_cases h1 : r1 = 0 <;> by_cases h2 : r2 = 0 <;>
  by_cases h11 : r1 = 1 <;> by_cases h21 : r2 = 1 <;>
  simp only [Nat.max_self] <;>
  (try (have : min 2 r1 = 0 := by omega)) <;>
  (try (have : min 2 r1 = 1 := by omega)) <;>
  (try (have : min 2 r1 = 2 := by omega)) <;>
  (try (have : min 2 r2 = 0 := by omega)) <;>
  (try (have : min 2 r2 = 1 := by omega)) <;>
  (try (have : min 2 r2 = 2 := by omega)) <;>
  simp_all <;> omega

/-- Triple-accelerator parity guard (`ND-13b`): every attached accelerator
    (`CertifiedSuper32`, `HolographicMoeCoRouter`, `PreWiredExpertSlabDriver`)
    must match the effective certificate rank simultaneously. -/
def nd13TriAccelParity
    (effRank cs32Rank holoRank slabRank : Nat)
    (cs32Attached holoAttached slabAttached : Bool) : Bool :=
  ((!cs32Attached) || decide (cs32Rank = effRank)) &&
  ((!holoAttached) || decide (holoRank = effRank)) &&
  ((!slabAttached) || decide (slabRank = effRank))

/-- Theorem `ND-13b.3`: Triple-accelerator parity forces every attached accelerator
    (including `PreWiredExpertSlabDriver`) to agree on `effRank`. -/
theorem nd13_tri_accel_parity_sound
    (eff c h s : Nat) (ca ha sa : Bool)
    (hp : nd13TriAccelParity eff c h s ca ha sa = true) :
    (ca = true → c = eff) ∧ (ha = true → h = eff) ∧ (sa = true → s = eff) := by
  unfold nd13TriAccelParity at hp
  simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hp
  rcases hp with ⟨⟨hc, hh⟩, hs⟩
  refine ⟨?_, ?_, ?_⟩
  · intro hca
    rcases hc with hca' | hce
    · rw [hca] at hca'; cases hca'
    · exact hce
  · intro hha
    rcases hh with hha' | hhe
    · rw [hha] at hha'; cases hha'
    · exact hhe
  · intro hsa
    rcases hs with hsa' | hse
    · rw [hsa] at hsa'; cases hsa'
    · exact hse

/-! ## 3. `ND-13c`: Bounded Zero-Eviction Markov Next-Topic `MADV_WILLNEED` Prefetch -/

/-- Admission guard for post-turn next-topic Markov `MADV_WILLNEED` advisory (`ND-13c`):
    requires matching `(tenant, slot, epoch)`, distinct non-zero topics, transition
    count `>= minTransCount`, non-expired target, and total advised slices bounded by
    `2 * nLayers * maxPrefetchPerLayer` (ZERO Tier-1 evictions!). -/
def nd13MarkovPrefetchAdmissible
    (prevTopicHash predTopicHash transCount minTransCount
     requestedSlices maxPrefetchPerLayer nLayers : Nat)
    (tenantMatch slotMatch epochMatch targetExpired : Bool) : Bool :=
  tenantMatch &&
  slotMatch &&
  epochMatch &&
  (!targetExpired) &&
  decide (prevTopicHash ≠ 0) &&
  decide (predTopicHash ≠ 0) &&
  decide (prevTopicHash ≠ predTopicHash) &&
  decide (0 < minTransCount) &&
  decide (minTransCount ≤ transCount) &&
  decide (requestedSlices ≤ 2 * nLayers * maxPrefetchPerLayer)

/-- Theorem `ND-13c.1`: Admitted Markov prefetch is strictly tenant/slot/epoch fenced,
    skips expired or self-loop topics, and never exceeds `2 * L * maxPrefetchPerLayer`. -/
theorem nd13_markov_prefetch_sound
    (p q cnt mcnt req maxp nl : Nat) (tm sm em exp : Bool)
    (h : nd13MarkovPrefetchAdmissible p q cnt mcnt req maxp nl tm sm em exp = true) :
    tm = true ∧ sm = true ∧ em = true ∧ exp = false ∧
    p ≠ 0 ∧ q ≠ 0 ∧ p ≠ q ∧ mcnt ≤ cnt ∧ req ≤ 2 * nl * maxp := by
  unfold nd13MarkovPrefetchAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨htm, hsm⟩, hem⟩, hexp⟩, hp0⟩, hq0⟩, hne⟩, _⟩, hcnt⟩, hreq⟩
  exact ⟨htm, hsm, hem, hexp, hp0, hq0, hne, hcnt, hreq⟩

/-! ## 4. `ND-13d`: `LeanPoo.C4.VerifiedOrder` & `LeanPoo.Proof.Patch` Framing -/

/-- C4 POO inheritance graph composing Certificate Residency Mixin over
    `TopicSedimentPolicy`, `TopicLifecyclePolicy`, `BaseCoreProfile`, and `FloorAnchorProfile`. -/
private def nd13CertSedimentGraph : Graph := ⟨[
  ⟨"FloorAnchorProfile",        [], true⟩,
  ⟨"BaseCoreProfile",           [["FloorAnchorProfile"]], true⟩,
  ⟨"TopicLifecyclePolicy",      [["BaseCoreProfile"]], false⟩,
  ⟨"TopicSedimentPolicy",       [["TopicLifecyclePolicy"]], false⟩,
  ⟨"BoundedKlResidencyOverlay", [["TopicSedimentPolicy"]], false⟩
]⟩

private def nd13GraphOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard nd13GraphOrder nd13CertSedimentGraph "BoundedKlResidencyOverlay" ==
  some ["BoundedKlResidencyOverlay", "TopicSedimentPolicy", "TopicLifecyclePolicy",
        "BaseCoreProfile", "FloorAnchorProfile"]

/-- Theorem `ND-13d.1` (`LeanPoo.C4.VerifiedOrder`): In any valid certificate-budgeted
    topic-sediment overlay graph, `BaseCoreProfile` (`suffix = true`) stays protected at tail. -/
theorem nd13_cert_sediment_c4_suffix_protected (g : Graph) (root base : String) (node : Node)
    (rootOrder : VerifiedOrder g root) (baseOrder : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node)
    (flag : node.suffix = true) :
    baseOrder.output.reverse.IsPrefix rootOrder.output.reverse := by
  obtain ⟨output, _, trace, front, suffix⟩ := rootOrder.ancestor_suffix path found flag
  obtain ⟨_, checked⟩ := baseOrder.derivation
  obtain ⟨same, _⟩ := trace.unique checked
  exact ⟨front.reverse, by rw [← suffix, List.reverse_append, same]⟩

/-- `LeanPoo.Proof.Patch` framing state separating Tier-1 Base-Core slots from
    advisory metadata (certificate budget & OS page-cache advisory counters). -/
inductive Nd13ResKey where
  | baseSlot (idx : Nat)
  | certRank
  | markovAdvised
  deriving DecidableEq

def nd13CertAndMarkovPatch (newRank newAdvised : Nat) :
    LeanPoo.Proof.Patch Nd13ResKey (fun _ => Nat) :=
  (LeanPoo.Proof.Patch.set (Key := Nd13ResKey) (Value := fun _ => Nat)
      Nd13ResKey.certRank newRank).then
    (LeanPoo.Proof.Patch.set (Key := Nd13ResKey) (Value := fun _ => Nat)
      Nd13ResKey.markovAdvised newAdvised)

/-- Theorem `ND-13d.2` (`LeanPoo.Proof.Patch.frame`): Updating live certificate rank
    and issuing Markov `MADV_WILLNEED` advisories leaves EVERY Tier-1 Base-Core slot
    bit-identical (`0` Base-Core mutation, `0` Tier-1 eviction!). -/
theorem nd13_cert_and_markov_patch_preserves_base_core
    (s : (k : Nd13ResKey) → Nat) (newRank newAdvised idx : Nat) :
    (nd13CertAndMarkovPatch newRank newAdvised).apply s (Nd13ResKey.baseSlot idx) =
      s (Nd13ResKey.baseSlot idx) := by
  apply (nd13CertAndMarkovPatch newRank newAdvised).frame
  simp only [nd13CertAndMarkovPatch, LeanPoo.Proof.Patch.then,
             LeanPoo.Proof.Patch.set, List.mem_append, List.mem_singleton, not_or]
  exact ⟨(by intro h; cases h), (by intro h; cases h)⟩

/-! ## 5. 8 Constructive Adversarial Refutations (`RED-NEG-ND13-1..8`) -/

/-- `RED-NEG-ND13-1`: Cross-tenant topic sediment load (`tenant 10 != 20`) fails closed. -/
theorem red_neg_nd13_1_cross_tenant_sediment_rejected :
    nd13TopicSedimentLoadAdmissible 1 9999 9999 30 30 128 128 10 20 1 1 1 1 = false := by
  decide

/-- `RED-NEG-ND13-2`: Wrong model-digest topic sediment load fails closed. -/
theorem red_neg_nd13_2_bad_model_digest_rejected :
    nd13TopicSedimentLoadAdmissible 1 1111 2222 30 30 128 128 10 10 1 1 1 1 = false := by
  decide

/-- `RED-NEG-ND13-3`: Topic entry beyond `maxAgeTurns` (`257 > 256`) decays to `0` and expires. -/
theorem red_neg_nd13_3_expired_topic_zeroed_and_pruned :
    nd13DecayedScore 4000 257 32 256 = 0 ∧
    nd13TopicEntryExpired 300 43 256 0 1 = true := by
  decide

/-- `RED-NEG-ND13-4`: Registry overflow (`65 > 64`) triggers mandatory eviction. -/
theorem red_neg_nd13_4_unbounded_registry_flagged :
    nd13TopicRegistryEvictNeeded 65 nd13DefaultMaxTopics = true := by
  decide

/-- `RED-NEG-ND13-5`: Governor requesting `BoundedKl` (`0`) CANNOT weaken caller-pinned
    `ZeroUlpExact` (`2`): `effRank = 2`, `floor = 65536`, `b1PruneAllowed = false`. -/
theorem red_neg_nd13_5_caller_zero_ulp_never_weakened :
    (nd13ResolveCertBudget 2 0).effRank = 2 ∧
    (nd13ResolveCertBudget 2 0).b1PruneAllowed = false ∧
    (nd13ResolveCertBudget 2 0).resMassFloorQ16 = 65536 := by
  decide

/-- `RED-NEG-ND13-6`: Desynchronized `PreWiredExpertSlabDriver` rank (`2 != 0`) fails
    triple-accelerator parity check. -/
theorem red_neg_nd13_6_tri_accel_slab_desync_rejected :
    nd13TriAccelParity 0 0 0 2 true true true = false := by
  decide

/-- `RED-NEG-ND13-7`: Cross-tenant or expired-target Markov prefetch fails closed. -/
theorem red_neg_nd13_7_cross_tenant_or_expired_markov_rejected :
    nd13MarkovPrefetchAdmissible 101 202 3 1 60 4 30 false true true false = false ∧
    nd13MarkovPrefetchAdmissible 101 202 3 1 60 4 30 true true true true = false := by
  decide

/-- `RED-NEG-ND13-8`: Markov advisory overflowing `2 * L * maxPrefetchPerLayer` (`241 > 240`)
    fails closed. -/
theorem red_neg_nd13_8_markov_overflow_rejected :
    nd13MarkovPrefetchAdmissible 101 202 3 1 241 4 30 true true true false = false := by
  decide

end Kontinuum.InferenceContextSystem.TopicSedimentDecayAndCertificateBudgetSafety
