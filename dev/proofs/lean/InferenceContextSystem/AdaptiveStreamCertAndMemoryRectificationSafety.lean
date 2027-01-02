-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Verification of Adaptive Stream Certificate Governance, Protected-Span
-- Guards, Epistemic Temporal-Causality Memory Rectification (Authority-Dominated
-- Anti-Zombie Tombstones + Global Watermark), and Bidirectional MRR-Data/DuckDB
-- Tabular Sediment Exchange (`AdaptiveStreamCertAndMemoryRectificationSafety.lean`).
--
-- Built directly on `tao3k/lean-poo` (`LeanPoo.C4.VerifiedOrder` +
-- `LeanPoo.Proof.Patch`) so live stream certificate relaxation, 0-wave thought/code
-- span snap-back, witnessed causal-defeat rectification, and long-horizon MRR-Data
-- imports preserve UMA residency caps, Base-Core anchors, immutable caller floors,
-- tenant/model/slot/epoch isolation, and zero zombie memory resurrection.
--
-- Strictly `0 sorry`, `0 axiom`, compiles cleanly under `-DwarningAsError=true`.

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch

namespace Kontinuum.InferenceContextSystem.AdaptiveStreamCertAndMemoryRectificationSafety
open LeanPoo.C4
open LeanPoo.Proof

def certRankBoundedKl          : Nat := 0
def certRankArgmax             : Nat := 1
def certRankZeroUlp            : Nat := 2
def certMorphHLoMbits          : Nat := 1000
def certMorphHHiMbits          : Nat := 3500
def certMorphHystMbits         : Nat := 250
def certMorphMinMarginMilli    : Nat := 250
def certMorphMinDwell          : Nat := 2
def sedimentSchemaVerV1        : Nat := 1
def sedimentSchemaVerV2        : Nat := 2
def defaultMaxTombstones       : Nat := 256
def maxRectificationEpoch      : Nat := 1000000000

/-! ## 1. Adaptive Stream Certificate Floor & Protected-Span 0-Wave Snap-Back -/

/-- Effective minimum certificate floor accounting for protected reasoning / structured
    spans (`<think>`, `<|channel>thought`, fenced code): never drops below `callerFloorRank`
    and immediately elevates to `max callerFloorRank spanGuardRank` inside protected spans. -/
def effectiveStreamCertFloor
    (callerFloorRank spanGuardRank : Nat) (inProtectedSpan : Bool) : Nat :=
  if inProtectedSpan then
    min 2 (max callerFloorRank spanGuardRank)
  else
    min 2 callerFloorRank

/-- Effective stream floor never weakens the caller's floor and stays in `{0, 1, 2}`. -/
theorem effective_floor_respects_caller
    (cf sg : Nat) (inSpan : Bool) :
    min 2 cf ≤ effectiveStreamCertFloor cf sg inSpan ∧
    effectiveStreamCertFloor cf sg inSpan ≤ 2 := by
  unfold effectiveStreamCertFloor
  cases inSpan <;> simp <;> omega

/-- Inside any protected span, effective floor is at least `min 2 sg`. -/
theorem protected_span_enforces_guard
    (cf sg : Nat) :
    min 2 sg ≤ effectiveStreamCertFloor cf sg true := by
  unfold effectiveStreamCertFloor
  simp
  omega

/-- Closed-loop per-wave certificate rank transition with `0`-wave protected-span guard,
    `0`-wave stale/spike/narrow-margin snap-back to `ZeroUlpExactCert.` (`rank 2`),
    anti-thrash hysteresis + dwell relaxation, and immutable caller floor.
    Returns `(nextGovRank, nextEffRank, nextDwell)`. -/
def streamNextCertState
    (curGovRank callerFloorRank spanGuardRank calmDwell : Nat)
    (inProtectedSpan fresh : Bool)
    (hMbits marginMilli : Nat) : Nat × Nat × Nat :=
  let c := min 2 curGovRank
  let f := min 2 callerFloorRank
  let g := min 2 spanGuardRank
  if inProtectedSpan then
    let snap := max f g
    (snap, snap, 0)
  else if !fresh || certMorphHHiMbits < hMbits || marginMilli < certMorphMinMarginMilli then
    (2, 2, 0)
  else if certMorphHLoMbits < hMbits then
    if c < 1 then
      (1, max f 1, 0)
    else if c = 2 && hMbits + certMorphHystMbits ≤ certMorphHHiMbits then
      if certMorphMinDwell ≤ calmDwell then
        (1, max f 1, 0)
      else
        (2, 2, calmDwell + 1)
    else
      (c, max f c, 0)
  else
    if c = 0 then
      (0, f, calmDwell + 1)
    else if hMbits + certMorphHystMbits ≤ certMorphHLoMbits then
      if certMorphMinDwell ≤ calmDwell then
        let nxt := c - 1
        (nxt, max f nxt, 0)
      else
        (c, max f c, calmDwell + 1)
    else
      (c, max f c, 0)

/-- Every wave transition strictly enforces `min 2 callerFloor ≤ effRank ≤ 2`. -/
theorem stream_next_cert_respects_floor
    (cg cf sg dw : Nat) (inSpan fresh : Bool) (hm mg : Nat) :
    let res := streamNextCertState cg cf sg dw inSpan fresh hm mg
    min 2 cf ≤ res.2.1 ∧ res.2.1 ≤ 2 := by
  unfold streamNextCertState
  dsimp only
  split
  · simp only; omega
  · split
    · simp only; omega
    · split
      · split
        · simp only; omega
        · split
          · split <;> (simp only; omega)
          · simp only; omega
      · split
        · simp only; omega
        · split
          · split <;> (simp only; omega)
          · simp only; omega

/-- Entering or remaining inside a protected span triggers an immediate `0`-wave snap
    to `max (min 2 cf) (min 2 sg)` and resets `dwell = 0`. -/
theorem protected_span_zero_wave_snap
    (cg cf sg dw : Nat) (fresh : Bool) (hm mg : Nat) :
    let res := streamNextCertState cg cf sg dw true fresh hm mg
    res.2.1 = max (min 2 cf) (min 2 sg) ∧ res.2.2 = 0 := by
  unfold streamNextCertState
  simp

/-- Outside protected spans, any stale reading, surprisal spike (`h > 3500`),
    or narrow top1-top2 margin (`margin < 250`) triggers an immediate `0`-wave snap to
    `ZeroUlpExactCert.` (`rank 2`) with `dwell = 0`. -/
theorem narrow_margin_or_stale_zero_wave_snap
    (cg cf sg dw hm mg : Nat) (fresh : Bool)
    (hAlert : fresh = false ∨ certMorphHHiMbits < hm ∨ mg < certMorphMinMarginMilli) :
    let res := streamNextCertState cg cf sg dw false fresh hm mg
    res.2.1 = 2 ∧ res.2.2 = 0 := by
  unfold streamNextCertState
  have hcond : (!fresh || decide (certMorphHHiMbits < hm) || decide (mg < certMorphMinMarginMilli)) = true := by
    rcases hAlert with h1 | h2 | h3
    · simp [h1]
    · simp [h2]
    · simp [h3]
  simp [hcond]

/-- Calm free prose (`cf = 0, inSpan = false, fresh = true, cg = 1, dw ≥ 2,
    hm ≤ 750, mg ≥ 250`) cleanly unlocks `BoundedKlCert.` (`rank 0`). -/
theorem calm_free_prose_unlocks_bounded_kl
    (sg dw hm mg : Nat)
    (hDw : certMorphMinDwell ≤ dw)
    (hCalm : hm + certMorphHystMbits ≤ certMorphHLoMbits)
    (hMg : certMorphMinMarginMilli ≤ mg) :
    (streamNextCertState 1 0 sg dw false true hm mg).2.1 = 0 := by
  unfold streamNextCertState certMorphHLoMbits certMorphHHiMbits certMorphHystMbits certMorphMinMarginMilli certMorphMinDwell at *
  have h1 : ¬ (3500 < hm) := by omega
  have h2 : ¬ (mg < 250) := by omega
  have h3 : ¬ (1000 < hm) := by omega
  have h4 : hm + 250 ≤ 1000 := by omega
  simp [h1, h2, h3, h4, hDw]

/-! ## 2. Epistemic Temporal-Causality Memory Rectification & MRR-Data Import -/

/-- Fail-closed causal-defeat rectification guard:
    enforces tenant/slot/epoch fence, verified fix witness, non-zero topic hash,
    authority dominance (`targetAuth ≤ challengerAuth`), monotonic defeat turn,
    and bounded tombstone capacity. -/
def memoryRectificationAdmissible
    (topicHash challengerAuth targetAuth
     turnNow prevDefeatedAtTurn
     curRectEpoch maxTombstones : Nat)
    (witnessValid tenantMatch slotMatch epochMatch : Bool) : Bool :=
  tenantMatch && slotMatch && epochMatch &&
  witnessValid &&
  decide (topicHash ≠ 0) &&
  decide (targetAuth ≤ challengerAuth) &&
  decide (prevDefeatedAtTurn ≤ turnNow) &&
  decide (0 < maxTombstones) &&
  decide (curRectEpoch < maxRectificationEpoch)

/-- Admitted rectification guarantees authority dominance, valid witness,
    monotonic defeat turn, and tenant/slot/epoch fence. -/
theorem memory_rectification_sound
    (th ca ta tn pd re mt : Nat) (wv tm sm em : Bool)
    (h : memoryRectificationAdmissible th ca ta tn pd re mt wv tm sm em = true) :
    tm = true ∧ sm = true ∧ em = true ∧ wv = true ∧
    th ≠ 0 ∧ ta ≤ ca ∧ pd ≤ tn ∧ 0 < mt ∧ re < maxRectificationEpoch := by
  unfold memoryRectificationAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩, h9⟩
  exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9⟩

/-- Fail-closed anti-zombie sediment admission guard for cold hydration and
    bidirectional `tao3k/mrr-data` / DuckDB tabular import. -/
def sedimentRecordAdmissible
    (schemaVer fileModelDigest reqModelDigest
     fileLayers reqLayers fileExperts reqExperts
     fileTenant reqTenant fileSlot reqSlot
     fileEpoch liveEpoch
     topicHash recordLastSeenTurn recordRectEpoch
     validUntilTurn turnClock
     peakDecayedScore minDecayedScore maxAgeTurns
     tombstoneDefeatedTurn tombstoneRectEpoch
     globalMinAdmissibleTurn : Nat)
    (hasTombstone : Bool) : Bool :=
  (decide (schemaVer = sedimentSchemaVerV1) || decide (schemaVer = sedimentSchemaVerV2)) &&
  decide (reqModelDigest ≠ 0) &&
  decide (fileModelDigest = reqModelDigest) &&
  decide (0 < reqLayers) && decide (fileLayers = reqLayers) &&
  decide (0 < reqExperts) && decide (fileExperts = reqExperts) &&
  decide (fileTenant = reqTenant) &&
  decide (fileSlot = reqSlot) &&
  decide (fileEpoch = liveEpoch) &&
  decide (topicHash ≠ 0) &&
  decide (recordLastSeenTurn ≤ turnClock) &&
  decide (turnClock - recordLastSeenTurn ≤ maxAgeTurns) &&
  decide (minDecayedScore ≤ peakDecayedScore) &&
  decide (globalMinAdmissibleTurn ≤ recordLastSeenTurn) &&
  (decide (validUntilTurn = 0) || decide (turnClock ≤ validUntilTurn)) &&
  (!hasTombstone ||
    (decide (tombstoneDefeatedTurn < recordLastSeenTurn) &&
     decide (tombstoneRectEpoch < recordRectEpoch)))

/-- Zero zombie memory resurrection: any tombstoned topic record whose
    `lastSeenTurn ≤ tombstoneDefeatedTurn` or `rectEpoch ≤ tombstoneRectEpoch`
    is unconditionally rejected on both cold restart and MRR-Data/DuckDB import. -/
theorem zombie_resurrection_impossible
    (sv fm rm fl rl fe re ft rt fs rs fep lep th ls rre vu clk pk mds ma tdt tre gmw : Nat)
    (hStale : ls ≤ tdt ∨ rre ≤ tre) :
    sedimentRecordAdmissible
      sv fm rm fl rl fe re ft rt fs rs fep lep th ls rre vu clk pk mds ma tdt tre gmw true = false := by
  unfold sedimentRecordAdmissible
  have hKill : (decide (tdt < ls) && decide (tre < rre)) = false := by
    rcases hStale with h1 | h2
    · have : ¬ (tdt < ls) := by omega
      simp [this]
    · have : ¬ (tre < rre) := by omega
      simp [this]
  simp [hKill]

/-- Any record past its explicit `validUntilTurn` (`> 0`) or older than the
    saturated-tombstone `globalMinAdmissibleTurn` watermark is rejected. -/
theorem expired_or_pre_watermark_rejected
    (sv fm rm fl rl fe re ft rt fs rs fep lep th ls rre vu clk pk mds ma tdt tre gmw : Nat)
    (hasT : Bool)
    (hExp : (0 < vu ∧ vu < clk) ∨ ls < gmw) :
    sedimentRecordAdmissible
      sv fm rm fl rl fe re ft rt fs rs fep lep th ls rre vu clk pk mds ma tdt tre gmw hasT = false := by
  unfold sedimentRecordAdmissible
  rcases hExp with ⟨hPos, hPast⟩ | hOld
  · have h1 : ¬ (vu = 0) := by omega
    have h2 : ¬ (clk ≤ vu) := by omega
    simp [h1, h2]
  · have h3 : ¬ (gmw ≤ ls) := by omega
    simp [h3]

/-- Fresh verified post-rectification evidence (`ls > tdt ∧ rre > tre`,
    within valid window & decay floor, matching tenant/digest/slot/epoch) is cleanly
    re-admitted so self-evolution recovers without permanent amnesia. -/
theorem fresh_post_rectification_admitted
    (rm rl re rt rs lep th ls rre vu clk pk mds ma tdt tre gmw : Nat)
    (hRm : rm ≠ 0) (hRl : 0 < rl) (hRe : 0 < re) (hTh : th ≠ 0)
    (hLs : ls ≤ clk) (hAge : clk - ls ≤ ma) (hPk : mds ≤ pk) (hGmw : gmw ≤ ls)
    (hVu : vu = 0 ∨ clk ≤ vu) (hNewTurn : tdt < ls) (hNewEp : tre < rre) :
    sedimentRecordAdmissible
      sedimentSchemaVerV2 rm rm rl rl re re rt rt rs rs lep lep
      th ls rre vu clk pk mds ma tdt tre gmw true = true := by
  unfold sedimentRecordAdmissible sedimentSchemaVerV2
  rcases hVu with h0 | hLe
  · simp [hRm, hRl, hRe, hTh, hLs, hAge, hPk, hGmw, h0, hNewTurn, hNewEp]
  · simp [hRm, hRl, hRe, hTh, hLs, hAge, hPk, hGmw, hLe, hNewTurn, hNewEp]

/-- Anti-zombie Markov next-topic transition guard:
    blocks any transition involving a tombstoned/rectified source or target topic. -/
def markovTransitionAdmissible
    (prevTh nextTh : Nat)
    (tenantMatch slotMatch epochMatch prevTombstoned nextTombstoned : Bool) : Bool :=
  tenantMatch && slotMatch && epochMatch &&
  !prevTombstoned && !nextTombstoned &&
  decide (prevTh ≠ 0) && decide (nextTh ≠ 0) && decide (prevTh ≠ nextTh)

/-- Tombstoned topics can never drive or receive Markov prefetch. -/
theorem tombstoned_markov_blocked
    (pth nth : Nat) (tm sm em pt nt : Bool)
    (hTomb : pt = true ∨ nt = true) :
    markovTransitionAdmissible pth nth tm sm em pt nt = false := by
  unfold markovTransitionAdmissible
  rcases hTomb with h1 | h2
  · simp [h1]
  · simp [h2]

/-! ## 3. `LeanPoo.C4.VerifiedOrder` Mixin Precedence & `LeanPoo.Proof.Patch` Frame -/

private def streamGovernanceGraph : Graph := ⟨[
  ⟨"StreamCertGovernanceBase", [], true⟩,
  ⟨"FreeProseAdaptiveMixin",   [["StreamCertGovernanceBase"]], false⟩,
  ⟨"ReasoningGuardMixin",      [["StreamCertGovernanceBase"]], false⟩,
  ⟨"StrictExactMixin",         [["StreamCertGovernanceBase"]], false⟩,
  ⟨"ComposedStrictAdaptive",   [["StrictExactMixin", "FreeProseAdaptiveMixin"]], false⟩
]⟩

private def streamGovernanceOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard streamGovernanceOrder streamGovernanceGraph "ComposedStrictAdaptive" ==
  some ["ComposedStrictAdaptive", "StrictExactMixin",
        "FreeProseAdaptiveMixin", "StreamCertGovernanceBase"]

/-- In any valid stream-certificate governance graph, `StreamCertGovernanceBase`
    (`suffix = true`) remains protected at the suffix of the verified C4 linearization. -/
theorem stream_governance_c4_suffix_protected (g : Graph) (root base : String) (node : Node)
    (rootOrder : VerifiedOrder g root) (baseOrder : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node)
    (flag : node.suffix = true) :
    baseOrder.output.reverse.IsPrefix rootOrder.output.reverse := by
  obtain ⟨output, _, trace, front, suffix⟩ := rootOrder.ancestor_suffix path found flag
  obtain ⟨_, checked⟩ := baseOrder.derivation
  obtain ⟨same, _⟩ := trace.unique checked
  exact ⟨front.reverse, by rw [← suffix, List.reverse_append, same]⟩

inductive StreamControlSlotKey where
  | capPerLayer
  | baseWiredSlots
  | liveCorpusEpoch
  | tenantHash
  | effCertRank
  | protectedSpan
  | rectEpoch
  | tombstoneCount
  deriving DecidableEq

def StreamControlSlotVal : StreamControlSlotKey → Type
  | .protectedSpan => Bool
  | _              => Nat

/-- Certificate morph + memory rectification patch touches only control/tombstone slots,
    never UMA cap, Base-Core wired slots, corpus epoch, or tenant hash. -/
def streamControlAndRectPatch
    (newEffRank newRectEpoch newTombCount : Nat) (newInSpan : Bool) :
    Patch StreamControlSlotKey StreamControlSlotVal :=
  Patch.then (Patch.set (Key := StreamControlSlotKey) (Value := StreamControlSlotVal) .effCertRank newEffRank)
    (Patch.then (Patch.set (Key := StreamControlSlotKey) (Value := StreamControlSlotVal) .protectedSpan newInSpan)
      (Patch.then (Patch.set (Key := StreamControlSlotKey) (Value := StreamControlSlotVal) .rectEpoch newRectEpoch)
                  (Patch.set (Key := StreamControlSlotKey) (Value := StreamControlSlotVal) .tombstoneCount newTombCount)))

/-- `LeanPoo.Proof.Patch.frame` guarantees live certificate morphing and memory
    rectification preserve UMA cap, wired Base-Core slots, corpus epoch, and tenant
    isolation with zero side-effect aliasing. -/
theorem stream_control_patch_frame_preserves_residency
    (st : (k : StreamControlSlotKey) → StreamControlSlotVal k)
    (newEff newRe newTc : Nat) (newSpan : Bool) :
    (streamControlAndRectPatch newEff newRe newTc newSpan).apply st .capPerLayer = st .capPerLayer ∧
    (streamControlAndRectPatch newEff newRe newTc newSpan).apply st .baseWiredSlots = st .baseWiredSlots ∧
    (streamControlAndRectPatch newEff newRe newTc newSpan).apply st .liveCorpusEpoch = st .liveCorpusEpoch ∧
    (streamControlAndRectPatch newEff newRe newTc newSpan).apply st .tenantHash = st .tenantHash := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · apply (streamControlAndRectPatch newEff newRe newTc newSpan).frame
    simp only [streamControlAndRectPatch, Patch.then, Patch.set, List.mem_append, List.mem_singleton, not_or]
    exact ⟨(by intro h; cases h), (by intro h; cases h), (by intro h; cases h), (by intro h; cases h)⟩
  · apply (streamControlAndRectPatch newEff newRe newTc newSpan).frame
    simp only [streamControlAndRectPatch, Patch.then, Patch.set, List.mem_append, List.mem_singleton, not_or]
    exact ⟨(by intro h; cases h), (by intro h; cases h), (by intro h; cases h), (by intro h; cases h)⟩
  · apply (streamControlAndRectPatch newEff newRe newTc newSpan).frame
    simp only [streamControlAndRectPatch, Patch.then, Patch.set, List.mem_append, List.mem_singleton, not_or]
    exact ⟨(by intro h; cases h), (by intro h; cases h), (by intro h; cases h), (by intro h; cases h)⟩
  · apply (streamControlAndRectPatch newEff newRe newTc newSpan).frame
    simp only [streamControlAndRectPatch, Patch.then, Patch.set, List.mem_append, List.mem_singleton, not_or]
    exact ⟨(by intro h; cases h), (by intro h; cases h), (by intro h; cases h), (by intro h; cases h)⟩

/-! ## 4. Constructive Adversarial Refutations -/

/-- Calm prose never weakens a caller-pinned `ZeroUlpExactCert.` (`cf = 2`). -/
theorem refute_caller_pin_cannot_weaken :
    (streamNextCertState 1 2 2 5 false true 400 800).2.1 ≠ 0 := by
  decide

/-- Protected reasoning / fenced-code span never relaxes below `spanGuardRank = 2`. -/
theorem refute_protected_span_cannot_relax :
    (streamNextCertState 0 0 2 10 true true 300 900).2.1 ≠ 0 := by
  decide

/-- Narrow logit margin (`120 < 250`) or stale sensor must 0-wave snap to `2`. -/
theorem refute_narrow_margin_and_stale_snap :
    (streamNextCertState 0 0 2 5 false true 500 120).2.1 = 2 ∧
    (streamNextCertState 0 0 2 5 false false 500 900).2.1 = 2 := by
  decide

/-- Unwitnessed or low-authority causal defeat claim is rejected. -/
theorem refute_unwitnessed_or_low_auth_rectification :
    memoryRectificationAdmissible 9001 5 5 20 10 1 256 false true true true = false ∧
    memoryRectificationAdmissible 9001 2 5 20 10 1 256 true true true true = false := by
  decide

/-- Zombie resurrection of a tombstoned topic on restart or MRR import is rejected. -/
theorem refute_zombie_resurrection :
    sedimentRecordAdmissible
      2 777 777 30 30 128 128 11 11 1 1 1 1
      9001 15 1 0 25 50 1 256 18 1 0 true = false ∧
    sedimentRecordAdmissible
      2 777 777 30 30 128 128 11 11 1 1 1 1
      9001 22 1 0 25 50 1 256 18 1 0 true = false := by
  decide

/-- Expired `validUntilTurn` or pre-watermark DuckDB/MRR row is rejected. -/
theorem refute_expired_valid_until_or_pre_watermark :
    sedimentRecordAdmissible
      2 777 777 30 30 128 128 11 11 1 1 1 1
      9001 20 2 24 25 50 1 256 0 0 0 false = false ∧
    sedimentRecordAdmissible
      2 777 777 30 30 128 128 11 11 1 1 1 1
      9001 12 2 0 25 50 1 256 0 0 15 false = false := by
  decide

/-- Cross-tenant or wrong-model-digest MRR-Data import is rejected. -/
theorem refute_cross_tenant_or_bad_digest_import :
    sedimentRecordAdmissible
      2 777 777 30 30 128 128 99 11 1 1 1 1
      9001 20 2 0 25 50 1 256 0 0 0 false = false ∧
    sedimentRecordAdmissible
      2 888 777 30 30 128 128 11 11 1 1 1 1
      9001 20 2 0 25 50 1 256 0 0 0 false = false := by
  decide

/-- Markov next-topic prefetch targeting a tombstoned cluster is rejected. -/
theorem refute_tombstoned_markov_prefetch :
    markovTransitionAdmissible 101 9001 true true true false true = false ∧
    markovTransitionAdmissible 9001 202 true true true true false = false := by
  decide

end Kontinuum.InferenceContextSystem.AdaptiveStreamCertAndMemoryRectificationSafety
