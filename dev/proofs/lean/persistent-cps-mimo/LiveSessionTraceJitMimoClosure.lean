/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Formal Red-Blue Safety Proofs built directly on `tao3k/lean-poo`
   (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`,
   `LeanPoo.Proof.Invalidation`) for Live Multi-Turn GPU Session Integration of
   Non-Prefix Relocatable `EpistemicTraceJit.` + `< 256 B` Byzantine Gossip +
   Dual-Syscall `0-ULP` Target Wave Verification (`TraceJitWaveBridge.`).

   Proves:
   1. `LeanPoo.C4.VerifiedOrder` duplicate-free draft-federation precedence:
      `R1GrammarOracle > SuffixTreeDrafter > EpistemicTraceJitBridge > NeuralDrafter > TargetB1`.
   2. `LeanPoo.Proof.Patch` / `Batch` / `Invalidation`: live cartridge learning,
      context reset across compaction/disjoint turns, and `< 256 B` gossip
      admission NEVER mutate frozen weights, KV cache epochs, or GDN lineage;
      switching frozen models invalidates Trace-JIT gossip certificates.
   3. Position-independent local-anchor invariance: disjoint prefixes `p1 != p2`
      (`0%` prefix-cache overlap) sharing trailing anchor `a` of width `W` yield
      the exact same anchor suffix and cartridge hit.
   4. Target-verified `0-ULP` soundness:
      - `Strict-Bit-0-ULP`: every committed token matches the frozen target's
        exact greedy output even on a 100% cartridge miss.
      - Opt-in `Canonical-Quotient-0-ULP` (`N (N t) = N t`): every committed
        token lies in `V_N` (`N c = c`) and is equivalent to target (`N c = N t`).
   5. Linear macro-draft DAG validity, hardware wave-cap bounds (GDN `<= 16`
      zero-replay chain, MoE cold `<= 8` / hot `<= 16`, dense `<= 32`), and
      strict BPAT amplification when `acceptedDraft >= 1`.
   6. Five Red-Team adversarial counterexamples `[RED-NEG 46..50]` fail-closed.

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.PersistentCpsMimo.LiveSessionTraceJitMimoClosure

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. `tao3k/lean-poo` C4 Live Session Draft-Federation Precedence -/

private def liveDraftFederationGraph : Graph := ⟨[
  ⟨"TargetB1Fallback",         [],                                 true⟩,
  ⟨"ExternalNeuralDrafter",    [["TargetB1Fallback"]],             false⟩,
  ⟨"EpistemicTraceJitBridge",  [["ExternalNeuralDrafter"]],        false⟩,
  ⟨"SuffixTreeDrafter",        [["EpistemicTraceJitBridge"]],      false⟩,
  ⟨"R1GrammarOracle",          [["SuffixTreeDrafter"]],            false⟩,
  ⟨"LiveSessionDraftStack",    [["R1GrammarOracle"]],              false⟩
]⟩

private def liveDraftOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard liveDraftOrder liveDraftFederationGraph "LiveSessionDraftStack" ==
  some ["LiveSessionDraftStack", "R1GrammarOracle", "SuffixTreeDrafter",
        "EpistemicTraceJitBridge", "ExternalNeuralDrafter", "TargetB1Fallback"]

/-- Theorem 1 (`LeanPoo.C4.VerifiedOrder`): Any verified C4 linearization of the
    live GPU session draft-federation lattice is strictly duplicate-free. -/
theorem live_draft_federation_c4_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

/-! ## 2. `LeanPoo.Proof` Frame Invariance & Cross-Model Certificate Invalidation -/

inductive SessionSlot where
  | frozenModelDigest
  | kvCacheEpoch
  | gdnLineageEpoch
  | activeCartridgeCount
  | rollingWindowCursor
  | gossipAdmittedCount
  | verifyModeTag
  deriving DecidableEq

def sessionSlotType : SessionSlot → Type
  | .frozenModelDigest    => Nat
  | .kvCacheEpoch         => Nat
  | .gdnLineageEpoch      => Nat
  | .activeCartridgeCount => Nat
  | .rollingWindowCursor  => Nat
  | .gossipAdmittedCount  => Nat
  | .verifyModeTag        => Nat

/-- Learning a verified span from GPU-committed output updates only the
    cartridge count and rolling cursor; frozen weights, KV, and GDN are untouched. -/
def traceLearnPatch (nextCarts nextCursor : Nat) :
    Patch SessionSlot sessionSlotType :=
  Patch.setMany [
    ⟨.activeCartridgeCount, nextCarts⟩,
    ⟨.rollingWindowCursor, nextCursor⟩
  ]

/-- Admitting a `< 256 B` Byzantine gossip frame updates only the cartridge
    count and gossip admission counter; frozen weights, KV, and GDN are untouched. -/
def gossipAdmitPatch (nextCarts nextGossip : Nat) :
    Patch SessionSlot sessionSlotType :=
  Patch.setMany [
    ⟨.activeCartridgeCount, nextCarts⟩,
    ⟨.gossipAdmittedCount, nextGossip⟩
  ]

/-- Resetting a session's context window (context compaction or disjoint turn)
    clears ONLY `rollingWindowCursor`, preserving all learned L2 cartridges! -/
def sessionResetContextPatch (zeroCursor : Nat := 0) :
    Patch SessionSlot sessionSlotType :=
  Patch.setMany [⟨.rollingWindowCursor, zeroCursor⟩]

/-- Switching the loaded frozen model updates `frozenModelDigest`. -/
def switchFrozenModelPatch (nextDigest : Nat) :
    Patch SessionSlot sessionSlotType :=
  Patch.setMany [⟨.frozenModelDigest, nextDigest⟩]

/-- Theorem 2 (`LeanPoo.Proof.Patch.frame`): Learning a Trace-JIT cartridge
    preserves frozen model weights, KV cache epoch, and GDN lineage epoch. -/
theorem trace_learn_preserves_frozen_kv_gdn
    (s : State SessionSlot sessionSlotType) (nc cur : Nat) :
    (traceLearnPatch nc cur).apply s .frozenModelDigest = s .frozenModelDigest ∧
    (traceLearnPatch nc cur).apply s .kvCacheEpoch = s .kvCacheEpoch ∧
    (traceLearnPatch nc cur).apply s .gdnLineageEpoch = s .gdnLineageEpoch := by
  have ht := Patch.setMany_touched
    (updates := ([⟨SessionSlot.activeCartridgeCount, nc⟩,
                  ⟨SessionSlot.rollingWindowCursor, cur⟩] :
                  List (Sigma sessionSlotType)))
  refine ⟨?_, ?_, ?_⟩
  · apply (traceLearnPatch nc cur).frame; unfold traceLearnPatch; rw [ht]; simp
  · apply (traceLearnPatch nc cur).frame; unfold traceLearnPatch; rw [ht]; simp
  · apply (traceLearnPatch nc cur).frame; unfold traceLearnPatch; rw [ht]; simp

/-- Theorem 3 (`LeanPoo.Proof.Patch.frame`): Resetting context across
    compaction or disjoint sessions preserves all learned L2 cartridges and
    frozen model weights. -/
theorem context_reset_preserves_cartridges_and_model
    (s : State SessionSlot sessionSlotType) :
    (sessionResetContextPatch 0).apply s .activeCartridgeCount = s .activeCartridgeCount ∧
    (sessionResetContextPatch 0).apply s .frozenModelDigest = s .frozenModelDigest ∧
    (sessionResetContextPatch 0).apply s .gossipAdmittedCount = s .gossipAdmittedCount := by
  have ht := Patch.setMany_touched
    (updates := ([⟨SessionSlot.rollingWindowCursor, (0 : Nat)⟩] :
                  List (Sigma sessionSlotType)))
  refine ⟨?_, ?_, ?_⟩
  · apply (sessionResetContextPatch 0).frame; unfold sessionResetContextPatch; rw [ht]; simp
  · apply (sessionResetContextPatch 0).frame; unfold sessionResetContextPatch; rw [ht]; simp
  · apply (sessionResetContextPatch 0).frame; unfold sessionResetContextPatch; rw [ht]; simp

/-- Theorem 4 (`LeanPoo.Proof.Batch`): Fusing multi-turn Trace-JIT lifecycle
    patches (`gossip -> context reset -> local learn`) via `Patch.composeAll`
    yields the identical `ProofObject` as sequential execution (`foldl append`). -/
theorem multi_turn_trace_jit_batch_composeAll_eq_foldl
    (obj : ProofObject SessionSlot sessionSlotType)
    (stages : List (Patch SessionSlot sessionSlotType)) :
    append obj (Patch.composeAll stages) = stages.foldl append obj :=
  append_composeAll obj stages

/-- Gossip-certificate obligation bound strictly to `frozenModelDigest`. -/
def gossipCertObligation (expectedDigest : Nat) :
    Obligation SessionSlot sessionSlotType where
  dependencies := [.frozenModelDigest]
  holds        := fun st => st .frozenModelDigest = expectedDigest
  stable       := by
    intro before after hAgree hHolds
    have h := hAgree .frozenModelDigest (by simp)
    rw [← h]
    exact hHolds

/-- Theorem 5 (`LeanPoo.Proof.Invalidation`): Learning cartridges and admitting
    gossip produce zero invalidation of the model-bound Trace-JIT gossip
    certificate, while switching the frozen model flags `.frozenModelDigest`
    in `changedDependencies`! -/
theorem gossip_cert_invalidation_exact
    (obj : ProofObject SessionSlot sessionSlotType)
    (expectedDigest nc cur nextDigest : Nat) :
    changedDependencies (gossipCertObligation expectedDigest)
      (traceLearnPatch nc cur) = [] ∧
    gossipCertObligation expectedDigest ∉
      pending obj (traceLearnPatch nc cur) ∧
    SessionSlot.frozenModelDigest ∈
      changedDependencies (gossipCertObligation expectedDigest)
        (switchFrozenModelPatch nextDigest) := by
  have htLearn := Patch.setMany_touched
    (updates := ([⟨SessionSlot.activeCartridgeCount, nc⟩,
                  ⟨SessionSlot.rollingWindowCursor, cur⟩] :
                  List (Sigma sessionSlotType)))
  have htSwitch := Patch.setMany_touched
    (updates := ([⟨SessionSlot.frozenModelDigest, nextDigest⟩] :
                  List (Sigma sessionSlotType)))
  have hEmpty : changedDependencies (gossipCertObligation expectedDigest)
      (traceLearnPatch nc cur) = [] := by
    unfold changedDependencies gossipCertObligation traceLearnPatch
    rw [htLearn]
    simp
  refine ⟨hEmpty, ?_, ?_⟩
  · intro hMem
    have hIff := (mem_pending_iff obj (traceLearnPatch nc cur)
      (gossipCertObligation expectedDigest)).mp hMem
    rcases hIff with ⟨_, hAff⟩ | hInPatch
    · apply hAff
      intro k hDep hTouch
      have hIn : k ∈ changedDependencies (gossipCertObligation expectedDigest)
          (traceLearnPatch nc cur) := by
        simp [changedDependencies, hDep, hTouch]
      simp [hEmpty] at hIn
    · unfold traceLearnPatch Patch.setMany at hInPatch
      simp at hInPatch
  · unfold changedDependencies gossipCertObligation switchFrozenModelPatch
    rw [htSwitch]
    simp

/-! ## 3. Position-Independent Relocatable Anchor Invariance (0% Prefix Overlap) -/

/-- Extract the trailing `W` tokens of a token history (the local anchor window). -/
def localAnchorSuffix (hist : List Nat) (W : Nat) : List Nat :=
  hist.drop (hist.length - W)

/-- Theorem 6: For ANY two completely disjoint prompt prefixes `p1` and `p2`
    (`0%` prefix-cache overlap) followed by the same local anchor `a` of length
    `W`, `localAnchorSuffix (p1 ++ a) W = localAnchorSuffix (p2 ++ a) W = a`. -/
theorem disjoint_prefix_anchor_suffix_invariant
    (p1 p2 a : List Nat) (W : Nat) (hLen : a.length = W) :
    localAnchorSuffix (p1 ++ a) W = a ∧
    localAnchorSuffix (p2 ++ a) W = a ∧
    localAnchorSuffix (p1 ++ a) W = localAnchorSuffix (p2 ++ a) W := by
  have hdrop : ∀ p : List Nat, localAnchorSuffix (p ++ a) W = a := by
    intro p
    unfold localAnchorSuffix
    rw [List.length_append, hLen, Nat.add_sub_cancel]
    exact List.drop_left
  rw [hdrop p1, hdrop p2]
  exact ⟨rfl, rfl, rfl⟩

/-! ## 4. Target-Verified `0-ULP` Soundness (Strict & Canonical Quotient) -/

/-- Pure functional model of live GPU speculative linear-chain verification:
    walks drafted tokens `ds` against frozen target greedy predictions `ts`
    under admission predicate `admit`, emitting the matched prefix plus the
    single target correction/bonus token on first mismatch or full accept. -/
def verifyMacroWave (admit : Nat → Nat → Bool) (norm : Nat → Nat)
    (ds ts : List Nat) : List Nat :=
  match ds, ts with
  | [], [] => []
  | [], t :: _ => [norm t]
  | _ :: _, [] => []
  | d :: ds', t :: ts' =>
    if admit d t then
      d :: verifyMacroWave admit norm ds' ts'
    else
      [norm t]

/-- Theorem 7 (Strict-Bit-0-ULP Exactness): Under default `strict-bit-zero-ulp`
    (`admit = (· == ·)`, `norm = id`), every token committed by a Trace-JIT
    speculative wave equals the exact prefix of the frozen target's `B = 1`
    greedy output `ts` — even when the draft diverges immediately (`0` hits)! -/
theorem strict_verify_macro_wave_is_exact_target_prefix :
    ∀ (ds ts : List Nat),
      verifyMacroWave (fun d t => decide (d = t)) id ds ts <+: ts
  | [], [] => ⟨[], rfl⟩
  | [], t :: ts' => ⟨ts', rfl⟩
  | _ :: _, [] => ⟨[], rfl⟩
  | d :: ds', t :: ts' => by
    unfold verifyMacroWave
    by_cases h : d = t
    · simp only [h, decide_true, ↓reduceIte]
      rcases strict_verify_macro_wave_is_exact_target_prefix ds' ts' with ⟨rest, hrest⟩
      exact ⟨rest, by simp [hrest]⟩
    · simp only [h, decide_false, Bool.false_eq_true, ↓reduceIte, id_eq]
      exact ⟨ts', rfl⟩

/-- Theorem 8 (Zero-Draft-Accept Liveness): Even on a 100% cartridge miss
    (`ds = d :: ds'`, `ts = t :: ts'`, `d != t`), live verification still commits
    the exact target token `[t]` (`length = 1`), guaranteeing forward progress
    and strict `0-ULP` parity. -/
theorem strict_verify_full_miss_commits_exact_target
    (d t : Nat) (ds' ts' : List Nat) (hne : d ≠ t) :
    verifyMacroWave (fun a b => decide (a = b)) id (d :: ds') (t :: ts') = [t] := by
  unfold verifyMacroWave
  simp [hne]

/-- Theorem 9 (Opt-In `Canonical-Quotient-0-ULP` Soundness): When the opt-in
    canonical normalizer `N` is idempotent (`∀ x, N (N x) = N x`), EVERY token
    committed by `verifyMacroWave (fun d t => decide (N d = d ∧ d = N t)) N ds ts`
    lies in `V_N` (`N c = c`) AND matches the normalized target prefix `ts.map N`! -/
theorem quotient_verify_macro_wave_canonical_and_prefix
    (N : Nat → Nat) (hIdem : ∀ x, N (N x) = N x) :
    ∀ (ds ts : List Nat),
      let out := verifyMacroWave (fun d t => decide (N d = d ∧ d = N t)) N ds ts
      (∀ c ∈ out, N c = c) ∧ out <+: ts.map N
  | [], [] => ⟨(by intro _ h; cases h), ⟨[], rfl⟩⟩
  | [], t :: ts' => by
    constructor
    · intro c hc
      have hc' : c = N t := by simpa [verifyMacroWave] using hc
      rw [hc']
      exact hIdem t
    · exact ⟨ts'.map N, rfl⟩
  | _ :: _, [] => ⟨(by intro _ h; cases h), ⟨[], rfl⟩⟩
  | d :: ds', t :: ts' => by
    dsimp only
    unfold verifyMacroWave
    by_cases h : N d = d ∧ d = N t
    · have hdec : decide (N d = d ∧ d = N t) = true := decide_eq_true h
      rw [hdec]
      simp only [↓reduceIte]
      have ih := quotient_verify_macro_wave_canonical_and_prefix N hIdem ds' ts'
      constructor
      · intro c hc
        rcases List.mem_cons.1 hc with rfl | hc'
        · exact h.1
        · exact ih.1 c hc'
      · rcases ih.2 with ⟨rest, hrest⟩
        refine ⟨rest, ?_⟩
        simp only [List.map_cons, List.cons_append, List.cons.injEq]
        exact ⟨h.2, hrest⟩
    · have hdec : decide (N d = d ∧ d = N t) = false := decide_eq_false h
      rw [hdec]
      simp only [Bool.false_eq_true, ↓reduceIte]
      constructor
      · intro c hc
        have hc' : c = N t := by simpa using hc
        rw [hc']
        exact hIdem t
      · exact ⟨ts'.map N, rfl⟩

/-! ## 5. Linear Macro-Draft DAG Validity, Hardware Wave-Cap & BPAT Law -/

/-- Hardware wave-cap for a promoted linear Trace-JIT macro-draft chain:
    - MoE cold (`hasMoe = true`, `hot = false`): `<= 8` (prevents Coupon-Collector blowup)
    - MoE hot (`hasMoe = true`, `hot = true`): `<= 16`
    - GDN recurrent (`hasRec = true`, `hasMoe = false`): `<= 16` (linear `save-rec = 1`, zero replay on full accept)
    - Pure-attention dense: `<= 32` -/
def traceJitLinearWaveCap (hasRec hasMoe hot : Bool) (room : Nat) : Nat :=
  let hwCap :=
    if hasMoe then
      (if hot then 16 else 8)
    else if hasRec then
      16
    else
      32
  min hwCap room

/-- Effective chain node count staged for `curTok` + up to `draftLen` cartridge tokens. -/
def traceJitStagedNodes (draftLen cap : Nat) : Nat :=
  if cap ≤ 1 then 1 else min (1 + draftLen) cap

/-- Theorem 10: A Trace-JIT linear chain (`parent[0] = -1, parent[i] = i - 1`
    for `1 <= i < n`) satisfies strict topological DAG ordering `parent[i] < i`
    and never exceeds hardware wave-cap or remaining sequence room. -/
theorem trace_jit_linear_chain_dag_and_cap_safe
    (hasRec hasMoe hot : Bool) (draftLen room : Nat) (hRoom : 1 ≤ room) :
    let cap := traceJitLinearWaveCap hasRec hasMoe hot room
    let n   := traceJitStagedNodes draftLen cap
    1 ≤ n ∧ n ≤ cap ∧ n ≤ room ∧ (∀ i, 1 ≤ i → i < n → i - 1 < i) := by
  dsimp only
  have hCapPos : 1 ≤ traceJitLinearWaveCap hasRec hasMoe hot room := by
    unfold traceJitLinearWaveCap
    cases hasMoe <;> cases hasRec <;> cases hot <;> simp <;> omega
  have hCapRoom : traceJitLinearWaveCap hasRec hasMoe hot room ≤ room := by
    unfold traceJitLinearWaveCap
    exact Nat.min_le_right _ _
  unfold traceJitStagedNodes
  by_cases hle : traceJitLinearWaveCap hasRec hasMoe hot room ≤ 1
  · simp only [hle, ↓reduceIte]
    refine ⟨Nat.le_refl 1, hCapPos, hRoom, ?_⟩
    intro i hi1 hilt
    omega
  · simp only [hle, ↓reduceIte]
    refine ⟨?_, Nat.min_le_right _ _, Nat.le_trans (Nat.min_le_right _ _) hCapRoom, ?_⟩
    · omega
    · intro i hi1 _
      omega

/-- Theorem 11 (Exact Hardware Ceiling Isolation):
    - On MoE cold waves, staged nodes NEVER exceed `8`.
    - On GDN recurrent linear chains, staged nodes NEVER exceed `16`.
    - On pure-attention dense waves, staged nodes NEVER exceed `32`. -/
theorem trace_jit_hw_ceilings (draftLen room : Nat) :
    traceJitStagedNodes draftLen (traceJitLinearWaveCap false true false room) ≤ 8 ∧
    traceJitStagedNodes draftLen (traceJitLinearWaveCap true false false room) ≤ 16 ∧
    traceJitStagedNodes draftLen (traceJitLinearWaveCap false false false room) ≤ 32 := by
  unfold traceJitStagedNodes traceJitLinearWaveCap
  refine ⟨?_, ?_, ?_⟩
  · simp only [↓reduceIte, Bool.false_eq_true]
    by_cases h : min 8 room ≤ 1 <;> simp [h] <;> omega
  · simp only [↓reduceIte, Bool.false_eq_true]
    by_cases h : min 16 room ≤ 1 <;> simp [h] <;> omega
  · simp only [↓reduceIte, Bool.false_eq_true]
    by_cases h : min 32 room ≤ 1 <;> simp [h] <;> omega

/-- Theorem 12 (Multiplicative BPAT Reduction Law): With `B1` single-wave
    weight bytes and `acceptedDraft >= 1` verified draft tokens (total
    committed = `1 + acceptedDraft >= 2` in ONE GPU wave), the effective
    weight bytes per accepted token (`b1Bytes / (1 + acceptedDraft)`) is
    strictly less than `b1Bytes` (for `b1Bytes >= 2`). -/
theorem trace_jit_hit_strictly_reduces_bpat
    (b1Bytes acceptedDraft : Nat) (hB1 : 2 ≤ b1Bytes) (hHit : 1 ≤ acceptedDraft) :
    b1Bytes / (1 + acceptedDraft) < b1Bytes := by
  exact Nat.div_lt_self (by omega) (by omega)

/-! ## 6. Fail-Closed `< 256 B` Byzantine Gossip Admission Gate & `[RED-NEG 46..50]` -/

structure GossipFrameCheck where
  frameBytes    : Nat
  modelDigest   : Nat
  expectedModel : Nat
  sealWord      : Nat
  expectedSeal  : Nat
  kAnonymity    : Nat
  deriving DecidableEq

def admitTraceJitGossip (g : GossipFrameCheck) : Bool :=
  decide (g.frameBytes ≤ 256 ∧
          g.modelDigest = g.expectedModel ∧
          g.sealWord = g.expectedSeal ∧
          g.kAnonymity ≥ 8)

/-- Theorem 13 (Byzantine Gossip Admission Soundness): Any admitted frame
    strictly satisfies `<= 256 B`, exact model fingerprint match, exact FNV-63
    seal integrity, and `k-anonymity >= 8`. -/
theorem gossip_admission_sound (g : GossipFrameCheck)
    (hAdmit : admitTraceJitGossip g = true) :
    g.frameBytes ≤ 256 ∧
    g.modelDigest = g.expectedModel ∧
    g.sealWord = g.expectedSeal ∧
    g.kAnonymity ≥ 8 := by
  unfold admitTraceJitGossip at hAdmit
  simpa using hAdmit

/-- `[RED-NEG 46]`: Cross-model gossip replay (`modelDigest != expectedModel`)
    is rejected fail-closed. -/
theorem red_neg_46_cross_model_gossip_rejected (g : GossipFrameCheck)
    (hAlien : g.modelDigest ≠ g.expectedModel) :
    admitTraceJitGossip g = false := by
  unfold admitTraceJitGossip
  simp [hAlien]

/-- `[RED-NEG 47]`: Tampered FNV-63 integrity seal (`sealWord != expectedSeal`)
    is rejected fail-closed. -/
theorem red_neg_47_tampered_seal_rejected (g : GossipFrameCheck)
    (hBadSeal : g.sealWord ≠ g.expectedSeal) :
    admitTraceJitGossip g = false := by
  unfold admitTraceJitGossip
  simp [hBadSeal]

/-- `[RED-NEG 48]`: Under-anonymized (`k < 8`) OR oversized (`bytes > 256`)
    gossip frame is rejected fail-closed. -/
theorem red_neg_48_low_k_or_oversized_gossip_rejected (g : GossipFrameCheck)
    (hBad : g.kAnonymity < 8 ∨ g.frameBytes > 256) :
    admitTraceJitGossip g = false := by
  unfold admitTraceJitGossip
  rcases hBad with hk | hb
  · have hk' : ¬ (g.kAnonymity ≥ 8) := by omega
    simp [hk']
  · have hb' : ¬ (g.frameBytes ≤ 256) := by omega
    simp [hb']

/-- `[RED-NEG 49]`: Direct unverified KV splice (returning raw draft `[d]`
    without target verification) violates `0-ULP` parity when `d != t`, whereas
    target-verified `verifyMacroWave` returns `[t]`. -/
theorem red_neg_49_unverified_splice_violates_zero_ulp (d t : Nat) (hne : d ≠ t) :
    [d] ≠ [t] ∧
    verifyMacroWave (fun a b => decide (a = b)) id [d] [t] = [t] := by
  constructor
  · intro h
    injection h with hdt
    exact hne hdt
  · exact strict_verify_full_miss_commits_exact_target d t [] [] hne

/-- `[RED-NEG 50]`: Adversarial oversized draft (`draftLen = 40`) on GDN or
    cold MoE is strictly clamped to `<= 16` (GDN) / `<= 8` (MoE cold), never
    overflowing hardware wave-cap. -/
theorem red_neg_50_adversarial_oversized_draft_clamped :
    traceJitStagedNodes 40 (traceJitLinearWaveCap true false false 1024) = 16 ∧
    traceJitStagedNodes 40 (traceJitLinearWaveCap false true false 1024) = 8 ∧
    traceJitStagedNodes 40 (traceJitLinearWaveCap false true true 1024) = 16 := by
  decide

end Kontinuum.PersistentCpsMimo.LiveSessionTraceJitMimoClosure
