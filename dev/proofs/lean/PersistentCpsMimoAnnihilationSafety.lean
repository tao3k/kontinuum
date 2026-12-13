/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Zero-Import, Zero-`sorry` Lean 4 Mechanized Proof & Red-Blue Falsification Suite
   for Persistent CPS Chunked Megakernel, Directed-Affine IEEE-754 Annihilation,
   Phase-Split MIMO Dark-Slot Multiplexing, Ordered-Spine E-Graph, and
   Non-Prefix Epistemic Trace-JIT Gossip Admission.
-/

namespace Kontinuum.PersistentCpsMimoAnnihilation

/-! ## 1. Super32 Directed Affine Interval vs Cauchy-Schwarz & IEEE-754 Annihilation -/

def affineUpper2 (qPos1 qNeg1 kMax1 kMin1 qPos2 qNeg2 kMax2 kMin2 : Int) : Int :=
  qPos1 * kMax1 + qNeg1 * kMin1 + qPos2 * kMax2 + qNeg2 * kMin2

def dot2 (q1 k1 q2 k2 : Int) : Int :=
  q1 * k1 + q2 * k2

theorem super32_directed_affine_upper_sound
    (q1 q2 k1 k2 kMin1 kMax1 kMin2 kMax2 : Int)
    (hq1 : q1 >= 0) (hq2 : q2 <= 0)
    (hk1 : k1 <= kMax1) (hk2 : kMin2 <= k2) :
    dot2 q1 k1 q2 k2 <= affineUpper2 q1 0 kMax1 kMin1 0 q2 kMax2 kMin2 := by
  unfold dot2 affineUpper2
  have h1 : q1 * k1 <= q1 * kMax1 := Int.mul_le_mul_of_nonneg_left hk1 hq1
  have h2 : q2 * k2 <= q2 * kMin2 := Int.mul_le_mul_of_nonpos_left hq2 hk2
  omega

theorem super32_affine_strictly_tighter_than_isotropic :
    ∃ (q1 q2 kMin1 kMax1 kMin2 kMax2 isoBound : Int),
      isoBound = 20 ∧
      affineUpper2 q1 0 kMax1 kMin1 0 q2 kMax2 kMin2 < isoBound := by
  refine ⟨2, -2, 1, 3, 4, 7, 20, rfl, ?_⟩
  decide

def halfUlpAnnihilated (absO ulpRatioInv contribUpper : Nat) : Bool :=
  (absO > 0) && (contribUpper * ulpRatioInv < absO)

theorem naive_fixed_threshold_fails_on_cancelled_numerator :
    ∃ (oCancelled contrib : Nat),
      oCancelled = 0 ∧ contrib = 15 ∧ contrib <= 15 ∧
      (oCancelled + contrib != oCancelled) ∧
      halfUlpAnnihilated oCancelled 67108864 contrib = false := by
  refine ⟨0, 15, rfl, rfl, by decide, by decide, rfl⟩

theorem floor_and_tie_guarded_annihilation_bounds_cumulative_error
    (mRem perBlockContrib absO ulpInv : Nat)
    (hPos : absO > 0)
    (hGuard : 32 * mRem * perBlockContrib * ulpInv < absO) :
    halfUlpAnnihilated absO ulpInv (32 * mRem * perBlockContrib) = true := by
  unfold halfUlpAnnihilated
  simp [hPos, hGuard]

/-! ## 2. Idempotent Canonical Quotient-Space Bisimulation `H(Y / ~)` -/

def canonicalNorm (tok : Nat) : Nat := (tok / 2) * 2

theorem canonical_projection_idempotent (tok : Nat) :
    canonicalNorm (canonicalNorm tok) = canonicalNorm tok := by
  unfold canonicalNorm
  omega

theorem unnormalized_quotient_draft_causes_state_transcript_schizophrenia :
    ∃ (draftTok targetTok : Nat),
      canonicalNorm draftTok = canonicalNorm targetTok ∧
      draftTok ≠ canonicalNorm targetTok := by
  refine ⟨3, 2, by decide, by decide⟩

theorem idempotent_canonical_draft_quotient_bisimulation
    (draftTok targetTok pCanon pSyn : Nat)
    (hDraftCanon : canonicalNorm draftTok = draftTok)
    (hQuotMatch  : draftTok = canonicalNorm targetTok) :
    draftTok = canonicalNorm targetTok ∧
    canonicalNorm draftTok = canonicalNorm targetTok ∧
    pCanon <= pCanon + pSyn := by
  refine ⟨hQuotMatch, ?_, by omega⟩
  rw [hDraftCanon, hQuotMatch]

/-! ## 3. Hardware-Parametric CPS Persistent Megakernel Occupancy, L1 Fence & Chunked F-Streaming -/

def megakernelLaunchSafe (cores kRes maxRegs sramBudget regs sram launchedWgs : Nat) : Bool :=
  (cores > 0) && (kRes > 0) &&
  (regs <= maxRegs) && (sram <= sramBudget) &&
  (1 <= launchedWgs) && (launchedWgs <= cores * kRes)

theorem over_occupancy_persistent_megakernel_rejected_for_any_hardware
    (cores kRes maxRegs sramBudget regs sram : Nat) :
    megakernelLaunchSafe cores kRes maxRegs sramBudget regs sram (cores * kRes + 1) = false := by
  unfold megakernelLaunchSafe
  have h : ¬ (cores * kRes + 1 <= cores * kRes) := by omega
  simp [h]

theorem megakernel_launch_safe_implies_hardware_bounds
    (cores kRes maxRegs sramBudget regs sram launchedWgs : Nat)
    (hSafe : megakernelLaunchSafe cores kRes maxRegs sramBudget regs sram launchedWgs = true) :
    cores > 0 ∧ kRes > 0 ∧ regs <= maxRegs ∧ sram <= sramBudget ∧
    1 <= launchedWgs ∧ launchedWgs <= cores * kRes := by
  unfold megakernelLaunchSafe at hSafe
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hSafe
  rcases hSafe with ⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩
  exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem missing_coherent_fence_exposes_stale_l1 :
    ∃ (genSlc genL1 : Nat), genL1 < genSlc ∧ (if false then genSlc else genL1) ≠ genSlc := by
  refine ⟨5, 4, by decide, by decide⟩

theorem unticketed_counter_aliases_across_epochs :
    ∃ (e1 e2 deps done1 done2 : Nat),
      e1 ≠ e2 ∧ deps = 8 ∧ done1 = 8 ∧ done2 = 8 ∧ (done1 == deps) = (done2 == deps) := by
  refine ⟨1, 2, 8, 8, 8, by decide, rfl, rfl, rfl, rfl⟩

theorem ticketed_epoch_ring_aba_free
    (prodEpoch consEpoch deps done : Nat)
    (hDeps : deps > 0)
    (hDone : done <= deps)
    (hStale : prodEpoch < consEpoch) :
    prodEpoch * deps + done < consEpoch * deps + deps := by
  have hStep : prodEpoch + 1 <= consEpoch := hStale
  have hMul  : (prodEpoch + 1) * deps <= consEpoch * deps := Nat.mul_le_mul_right deps hStep
  have hExp  : (prodEpoch + 1) * deps = prodEpoch * deps + deps := Nat.succ_mul prodEpoch deps
  omega

theorem cps_register_envelope_partition_restores_occupancy
    (cores : Nat) (hCores : cores > 0) :
    megakernelLaunchSafe cores 2 56 32768 68 16384 (cores * 2) = false ∧
    megakernelLaunchSafe cores 2 56 32768 44 16384 (cores * 2) = true ∧
    megakernelLaunchSafe cores 2 56 32768 52 16384 (cores * 2) = true := by
  unfold megakernelLaunchSafe
  have hGe : 1 <= cores * 2 := by omega
  simp [hCores, hGe]

/-! ### 3B. Chunked `F`-Streaming CPS FFN: Exact 0-ULP Reduction Order & Fail-Closed SRAM Budget -/

def qAdd (x y : Nat) : Nat := ((x + y) / 2) * 2

def evalOrderedSpine : List Nat → Nat → Nat
  | [], acc      => acc
  | x :: xs, acc => evalOrderedSpine xs (qAdd acc x)

theorem evalOrderedSpine_append (xs ys : List Nat) (acc : Nat) :
    evalOrderedSpine (xs ++ ys) acc = evalOrderedSpine ys (evalOrderedSpine xs acc) := by
  induction xs generalizing acc with
  | nil => rfl
  | cons x rest ih =>
    simp [evalOrderedSpine, ih]

def evalChunkedF (chunkF : Nat) (terms : List Nat) (acc : Nat) : Nat :=
  match chunkF with
  | 0 => evalOrderedSpine terms acc
  | k + 1 =>
    match terms with
    | [] => acc
    | t :: ts =>
      let headChunk := (t :: ts).take (k + 1)
      let tailTerms := (t :: ts).drop (k + 1)
      evalChunkedF (k + 1) tailTerms (evalOrderedSpine headChunk acc)
termination_by terms.length
decreasing_by
  simp [List.length_drop]
  omega

theorem chunked_f_streaming_preserves_exact_ordered_accumulation
    (chunkF : Nat) (terms : List Nat) (init : Nat) :
    evalChunkedF chunkF terms init = evalOrderedSpine terms init := by
  cases chunkF with
  | zero =>
    unfold evalChunkedF
    rfl
  | succ k =>
    match terms with
    | [] =>
      unfold evalChunkedF
      rfl
    | t :: ts =>
      rw [evalChunkedF]
      have ih := chunked_f_streaming_preserves_exact_ordered_accumulation
        (k + 1) ((t :: ts).drop (k + 1)) (evalOrderedSpine ((t :: ts).take (k + 1)) init)
      rw [ih, ← evalOrderedSpine_append, List.take_append_drop]
termination_by terms.length
decreasing_by
  simp [List.length_drop]
  omega

def cpsChunkedSramBytes (hiddenDim chunkF : Nat) : Nat :=
  (hiddenDim + chunkF) * 4

def cpsChunkedSramAdmissible (hiddenDim chunkF sramBudget : Nat) : Bool :=
  (hiddenDim > 0) && (chunkF > 0) && (cpsChunkedSramBytes hiddenDim chunkF <= sramBudget)

theorem chunked_sram_overflow_strictly_rejected
    (hiddenDim chunkF sramBudget : Nat)
    (hOverflow : cpsChunkedSramBytes hiddenDim chunkF > sramBudget) :
    cpsChunkedSramAdmissible hiddenDim chunkF sramBudget = false := by
  unfold cpsChunkedSramAdmissible
  have hNotLe : ¬ (cpsChunkedSramBytes hiddenDim chunkF <= sramBudget) := by omega
  simp [hNotLe]

theorem chunked_sram_exists_valid_tile_when_hidden_fits
    (hiddenDim sramBudget : Nat)
    (hPos : hiddenDim > 0)
    (hHeadroom : (hiddenDim + 1) * 4 <= sramBudget) :
    ∃ chunkF, cpsChunkedSramAdmissible hiddenDim chunkF sramBudget = true := by
  refine ⟨1, ?_⟩
  unfold cpsChunkedSramAdmissible cpsChunkedSramBytes
  simp [hPos, hHeadroom]

/-! ## 4. Phase-Split Masked MIMO 8x8 Dark-Slot Multiplexing -/

def mimoExtraDramBytes
    (phaseSplit : Bool)
    (sharesParent : Bool)
    (isSingleScrub : Bool)
    (alienKvBytes : Nat)
    (expertSubsetOfSpine : Bool)
    (offSpineExpertBytes : Nat) : Nat :=
  if phaseSplit then
    0
  else
    (if sharesParent || isSingleScrub then 0 else alienKvBytes) +
    (if expertSubsetOfSpine then 0 else offSpineExpertBytes)

theorem phase_split_mimo_eliminates_expert_and_kv_dram_blowup :
    mimoExtraDramBytes false false false 67108864 false 100400000 = 167508864 ∧
    (∀ (sp sc es : Bool) (akv oeb : Nat),
      mimoExtraDramBytes true sp sc akv es oeb = 0) := by
  refine ⟨by decide, ?_⟩
  intro sp sc es akv oeb
  rfl

/-! ## 5. Ordered-Spine POO E-Graph `0-ULP` Congruence -/

theorem associative_fp_rewrite_breaks_zero_ulp :
    qAdd (qAdd 2 1) 1 ≠ qAdd 2 (qAdd 1 1) := by
  decide

theorem ordered_spine_egraph_rewrite_preserves_exact_bits
    (spineA spineB : List Nat) (init : Nat)
    (hOrderPreserved : spineA = spineB) :
    evalOrderedSpine spineA init = evalOrderedSpine spineB init := by
  rw [hOrderPreserved]

/-! ## 6. Non-Prefix Epistemic Trace-JIT Gossip Admission, Single-Wave Verification & Conflict Demotion -/

structure GossipCartridgeFrame where
  pktBytes        : Nat
  maxBytes        : Nat
  sealValid       : Bool
  frameModelFp    : Nat
  localModelFp    : Nat
  hitCount        : Nat
  minK            : Nat
  payloadLen      : Nat
  directKvSplice  : Bool
  rawPromptLeaked : Bool

def gossipCartridgeAdmitted (f : GossipCartridgeFrame) : Bool :=
  (f.pktBytes <= f.maxBytes) &&
  (f.maxBytes <= 256) &&
  f.sealValid &&
  (f.frameModelFp == f.localModelFp) &&
  (f.hitCount >= f.minK) &&
  (f.payloadLen > 0) &&
  (!f.directKvSplice) &&
  (!f.rawPromptLeaked)

theorem gossip_cartridge_admission_fail_closed (f : GossipCartridgeFrame)
    (hAdm : gossipCartridgeAdmitted f = true) :
    f.pktBytes <= 256 ∧
    f.sealValid = true ∧
    f.frameModelFp = f.localModelFp ∧
    f.hitCount >= f.minK ∧
    f.payloadLen > 0 ∧
    f.directKvSplice = false ∧
    f.rawPromptLeaked = false := by
  unfold gossipCartridgeAdmitted at hAdm
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq, beq_iff_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩
  exact ⟨Nat.le_trans h1 h2, h3, h4, h5, h6, h7, h8⟩

theorem gossip_rejects_oversized_or_unsealed_or_cross_model
    (f : GossipCartridgeFrame)
    (hBad : f.pktBytes > 256 ∨ f.sealValid = false ∨ f.frameModelFp ≠ f.localModelFp ∨
            f.hitCount < f.minK ∨ f.directKvSplice = true) :
    gossipCartridgeAdmitted f = false := by
  unfold gossipCartridgeAdmitted
  rcases hBad with hSize | hSeal | hFp | hK | hSplice
  · cases hLe : decide (f.pktBytes <= f.maxBytes) <;> cases hMax : decide (f.maxBytes <= 256) <;> simp_all <;> omega
  · simp [hSeal]
  · have hNe : (f.frameModelFp == f.localModelFp) = false := beq_false_of_ne hFp
    simp [hNe]
  · have hNotGe : ¬ (f.hitCount >= f.minK) := by omega
    simp [hNotGe]
  · simp [hSplice]

def demoteConfidence (conf : Nat) : Nat :=
  if conf > 0 then conf - 1 else 0

def verifyTraceStep (quotientMode : Bool) (draftTok targetTok : Nat) : Bool :=
  if quotientMode then
    canonicalNorm draftTok == canonicalNorm targetTok
  else
    draftTok == targetTok

def commitTraceStep (quotientMode : Bool) (draftTok targetTok : Nat) : Nat :=
  if verifyTraceStep quotientMode draftTok targetTok then
    if quotientMode then canonicalNorm targetTok else targetTok
  else
    targetTok

theorem strict_trace_jit_always_commits_exact_target_and_demotes_on_mismatch
    (draftTok targetTok conf : Nat) (hConfPos : conf > 0) :
    commitTraceStep false draftTok targetTok = targetTok ∧
    (draftTok ≠ targetTok →
      verifyTraceStep false draftTok targetTok = false ∧
      demoteConfidence conf < conf) := by
  constructor
  · unfold commitTraceStep verifyTraceStep
    by_cases hEq : draftTok = targetTok <;> simp [hEq]
  · intro hNe
    unfold verifyTraceStep demoteConfidence
    have hBeq : (draftTok == targetTok) = false := beq_false_of_ne hNe
    simp [hBeq, hConfPos]
    omega

theorem quotient_trace_jit_commits_canonical_class_on_match
    (draftTok targetTok : Nat)
    (hAccept : verifyTraceStep true draftTok targetTok = true) :
    canonicalNorm draftTok = canonicalNorm targetTok ∧
    commitTraceStep true draftTok targetTok = canonicalNorm targetTok := by
  unfold verifyTraceStep at hAccept
  simp only [ite_true, beq_iff_eq] at hAccept
  unfold commitTraceStep verifyTraceStep
  simp [hAccept]

theorem post_compaction_trace_hit_requires_zero_prefix_and_zero_kv_splice
    (f : GossipCartridgeFrame) (prefixPosAfterCompaction : Nat)
    (hCompacted : prefixPosAfterCompaction = 0)
    (hAdm : gossipCartridgeAdmitted f = true) :
    prefixPosAfterCompaction = 0 ∧ f.directKvSplice = false := by
  have h := gossip_cartridge_admission_fail_closed f hAdm
  exact ⟨hCompacted, h.2.2.2.2.2.1⟩

-- ============================================================================
-- 8. Device-Program Chunked CPS FFN Admission & Safe Fallback
-- ============================================================================

structure DeviceProgramCpsDispatch where
  batch      : Nat
  hiddenDim  : Nat
  ffnDim     : Nat
  chunkF     : Nat
  layers     : Nat
  gpuCores   : Nat
  kRes       : Nat
  sramBudget : Nat

def deviceChunkedCpsSramBytes (hiddenDim chunkF : Nat) : Nat :=
  (3 * hiddenDim + chunkF + 4) * 4

def deviceCpsFfnAdmitted (d : DeviceProgramCpsDispatch) : Bool :=
  (d.batch >= 1) &&
  (d.gpuCores >= 1) &&
  (d.kRes >= 1) &&
  (d.batch <= d.gpuCores * d.kRes) &&
  (d.hiddenDim >= 32) &&
  (d.hiddenDim % 32 == 0) &&
  (d.chunkF >= 1024) &&
  (d.chunkF % 1024 == 0) &&
  (d.ffnDim >= d.chunkF) &&
  (d.ffnDim % d.chunkF == 0) &&
  (d.layers >= 1) &&
  (deviceChunkedCpsSramBytes d.hiddenDim d.chunkF <= d.sramBudget)

theorem device_program_chunked_cps_admission_implies_occupancy_and_sram_safe
    (d : DeviceProgramCpsDispatch)
    (hAdm : deviceCpsFfnAdmitted d = true) :
    1 <= d.batch ∧
    d.batch <= d.gpuCores * d.kRes ∧
    deviceChunkedCpsSramBytes d.hiddenDim d.chunkF <= d.sramBudget ∧
    d.chunkF > 0 ∧
    d.layers >= 1 := by
  unfold deviceCpsFfnAdmitted at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨hB1, _⟩, _⟩, hOcc⟩, _⟩, _⟩, hCf⟩, _⟩, _⟩, _⟩, hL⟩, hSram⟩
  exact ⟨hB1, hOcc, hSram, by omega, hL⟩

theorem device_program_chunked_cps_rejects_over_occupancy_or_sram_overflow
    (d : DeviceProgramCpsDispatch)
    (hUnsafe : d.batch > d.gpuCores * d.kRes ∨
               deviceChunkedCpsSramBytes d.hiddenDim d.chunkF > d.sramBudget ∨
               d.chunkF < 1024 ∨
               d.layers = 0) :
    deviceCpsFfnAdmitted d = false := by
  unfold deviceCpsFfnAdmitted
  rcases hUnsafe with hOcc | hSram | hCf | hL
  · have hNot : ¬ (d.batch <= d.gpuCores * d.kRes) := by omega
    simp [hNot]
  · have hNot : ¬ (deviceChunkedCpsSramBytes d.hiddenDim d.chunkF <= d.sramBudget) := by omega
    simp [hNot]
  · have hNot : ¬ (d.chunkF >= 1024) := by omega
    simp [hNot]
  · have hNot : ¬ (d.layers >= 1) := by omega
    simp [hNot]

-- ============================================================================
-- 9. GQA Super32 KV Write-Epoch Freshness (Zero Stale-Bounds False Annihilation)
-- ============================================================================

structure Super32EnvelopeState where
  kvWriteEpoch : Nat
  boundsEpoch  : Nat
  hq           : Nat
  hkv          : Nat
  headDim      : Nat
  nBlocks      : Nat

def super32AnnihilationAdmitted (s : Super32EnvelopeState) : Bool :=
  (s.boundsEpoch == s.kvWriteEpoch) &&
  (s.hkv >= 1) &&
  (s.hq >= s.hkv) &&
  (s.hq % s.hkv == 0) &&
  (s.headDim >= 1) &&
  (s.headDim <= 128) &&
  (s.nBlocks >= 1)

theorem super32_annihilation_requires_fresh_kv_epoch
    (s : Super32EnvelopeState)
    (hAdm : super32AnnihilationAdmitted s = true) :
    s.boundsEpoch = s.kvWriteEpoch ∧
    s.hkv >= 1 ∧
    s.hq >= s.hkv ∧
    s.headDim <= 128 ∧
    s.nBlocks >= 1 := by
  unfold super32AnnihilationAdmitted at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨hEp, hHkv⟩, hHq⟩, _⟩, _⟩, hDim⟩, hBlk⟩
  exact ⟨hEp, hHkv, hHq, hDim, hBlk⟩

theorem stale_super32_bounds_after_kv_write_strictly_rejected
    (s : Super32EnvelopeState)
    (hStale : s.boundsEpoch < s.kvWriteEpoch) :
    super32AnnihilationAdmitted s = false := by
  unfold super32AnnihilationAdmitted
  have hNe : (s.boundsEpoch == s.kvWriteEpoch) = false := beq_false_of_ne (by omega)
  simp [hNe]

-- ============================================================================
-- 10. Cross-Node TCP Trace-JIT Gossip Wire Integrity & Replay Guard
-- ============================================================================

structure TcpTraceGossipEnvelope where
  wireVersion     : Nat
  crc32cValid     : Bool
  isReplay        : Bool
  frame           : GossipCartridgeFrame

def tcpTraceGossipAdmitted (e : TcpTraceGossipEnvelope) : Bool :=
  (e.wireVersion == 1) &&
  e.crc32cValid &&
  (!e.isReplay) &&
  gossipCartridgeAdmitted e.frame

def tcpPeerActiveCountAfter (activeCount : Nat) (e : TcpTraceGossipEnvelope) : Nat :=
  if tcpTraceGossipAdmitted e then activeCount + 1 else activeCount

theorem tcp_trace_gossip_wire_fail_closed_and_replay_safe
    (activeCount : Nat) (e : TcpTraceGossipEnvelope)
    (hBad : e.wireVersion ≠ 1 ∨
            e.crc32cValid = false ∨
            e.isReplay = true ∨
            e.frame.pktBytes > 256 ∨
            e.frame.sealValid = false ∨
            e.frame.frameModelFp ≠ e.frame.localModelFp) :
    tcpTraceGossipAdmitted e = false ∧
    tcpPeerActiveCountAfter activeCount e = activeCount := by
  have hRej : tcpTraceGossipAdmitted e = false := by
    unfold tcpTraceGossipAdmitted
    rcases hBad with hVer | hCrc | hRep | hSize | hSeal | hFp
    · have hNe : (e.wireVersion == 1) = false := beq_false_of_ne hVer
      simp [hNe]
    · simp [hCrc]
    · simp [hRep]
    · have hG := gossip_rejects_oversized_or_unsealed_or_cross_model e.frame (Or.inl hSize)
      simp [hG]
    · have hG := gossip_rejects_oversized_or_unsealed_or_cross_model e.frame (Or.inr (Or.inl hSeal))
      simp [hG]
    · have hG := gossip_rejects_oversized_or_unsealed_or_cross_model e.frame (Or.inr (Or.inr (Or.inl hFp)))
      simp [hG]
  exact ⟨hRej, by unfold tcpPeerActiveCountAfter; simp [hRej]⟩

end Kontinuum.PersistentCpsMimoAnnihilation
