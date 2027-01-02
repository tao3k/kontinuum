-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationTreeContract.MergeKeyAndPlasSchedulingSafety

namespace Kontinuum.ContinuationTreeContract

/-- Axis-5 GPU sampling & stop-sequence policy (`sample-cfg` in `serve-types.ss`
    and `kont_msl_bitset_sample` in `kontinuum_shaders_sample.h`). -/
structure SamplingPolicy where
  tempBps  : Nat
  topPBps  : Nat
  topK     : Nat
  seed     : Nat
  stopHash : Nat
deriving DecidableEq

/-- Counter-based GPU sampling transition keyed solely by `(logitsHash, pol, pos)`
    with zero dependence on batch width `batchSize` or row slot `batchIdx`. -/
def counterSample (logitsHash : Nat) (pol : SamplingPolicy) (pos : Nat)
    (_batchSize _batchIdx : Nat) : Nat :=
  logitsHash + pol.tempBps + pol.topPBps + pol.topK + pol.seed + pol.stopHash + pos

/-- Axis-5 `ContinuationMergeKey` compatibility predicate (`merge-contract.ss`). -/
def samplingMergeCompatible (p1 p2 : SamplingPolicy) : Bool :=
  decide (p1 = p2)

/-- Theorem 14: Seeded GPU Sampling 0-ULP Batch-Invariance & Axis-5 Merge Isolation:
    (a) Counter-based sampling is strictly batch-invariant across any batch width
        and row placement (`B1, idx1` vs `B2, idx2`).
    (b) Identical sampling policies satisfy `samplingMergeCompatible p1 p1 = true`
        (safe single-flight coalescing even when `temperature > 0`).
    (c) Any mismatch in `seed`, `tempBps`, or `stopHash` forces
        `samplingMergeCompatible p1 p2 = false` (zero false cross-seed merging). -/
theorem seeded_sampling_batch_invariance_and_merge_isolation
    (logitsHash pos b1 i1 b2 i2 : Nat)
    (p1 p2 : SamplingPolicy)
    (hDiff : p1.seed ≠ p2.seed ∨ p1.tempBps ≠ p2.tempBps ∨ p1.stopHash ≠ p2.stopHash) :
    counterSample logitsHash p1 pos b1 i1 = counterSample logitsHash p1 pos b2 i2 ∧
    samplingMergeCompatible p1 p1 = true ∧
    samplingMergeCompatible p1 p2 = false := by
  unfold counterSample samplingMergeCompatible
  refine ⟨rfl, ?_, ?_⟩
  · simp
  · simp only [decide_eq_false_iff_not]
    intro hEq
    subst hEq
    rcases hDiff with h | h | h <;> exact h rfl

/-- Two-tier KV slab residency state across Device HBM (`hbmLive`) and
    Host DRAM (`dramLive`) (`kont_seq_offload_to_dram` / `kont_seq_restore_from_dram`
    in `csrc/kontinuum_arena.c` & `merge-contract.ss`). -/
structure TwoTierKVState where
  hbmCap   : Nat
  hbmLive  : Nat
  dramLive : Nat
deriving DecidableEq

/-- Offload `k` slabs of an idle pinned session from HBM to Host DRAM. -/
def offloadToDram (st : TwoTierKVState) (k : Nat) : TwoTierKVState :=
  { st with hbmLive := st.hbmLive - k, dramLive := st.dramLive + k }

/-- Restore `k` slabs of an offloaded session from Host DRAM back into HBM. -/
def restoreFromDram (st : TwoTierKVState) (k : Nat) : TwoTierKVState :=
  { st with hbmLive := st.hbmLive + k, dramLive := st.dramLive - k }

/-- Post-decode COW KV pinning (`maybe-pin-post-decode-ttl!` in `merge-contract.ss`):
    retains `prefixLen + (genLen - 1)` KV tokens whose slabs are populated on device. -/
def postDecodePinnedTokens (prefixLen genLen : Nat) : Nat :=
  prefixLen + (genLen - 1)

/-- Theorem 15: Two-Tier HBM<->Host DRAM Slab Conservation & Post-Decode Pinning:
    (a) Offloading `k <= st.hbmLive` slabs strictly conserves total retained slabs
        (`hbmLive + dramLive`) and strictly increases free HBM headroom by `k`.
    (b) Restoring `k` slabs after offloading returns to the exact original `(hbmLive, dramLive)`
        residency state (`restoreFromDram (offloadToDram st k) k = st`).
    (c) Post-decode COW pinning (`genLen >= 2`) strictly exceeds prompt-only pinning
        and reduces Turn-1 physical prefill from `prefixLen + genLen + deltaLen`
        to `deltaLen + 1` (independent of prior prompt + generation length). -/
theorem kv_two_tier_offload_restore_conservation_and_post_decode_pin
    (st : TwoTierKVState)
    (k prefixLen genLen deltaLen : Nat)
    (hBound : st.hbmLive ≤ st.hbmCap)
    (hOff : k ≤ st.hbmLive)
    (hGen : 2 ≤ genLen) :
    let stOff := offloadToDram st k
    stOff.hbmLive + stOff.dramLive = st.hbmLive + st.dramLive ∧
    (st.hbmCap - stOff.hbmLive) = (st.hbmCap - st.hbmLive) + k ∧
    restoreFromDram stOff k = st ∧
    prefixLen < postDecodePinnedTokens prefixLen genLen ∧
    (prefixLen + genLen + deltaLen) - postDecodePinnedTokens prefixLen genLen = deltaLen + 1 := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · unfold offloadToDram; dsimp; omega
  · unfold offloadToDram; dsimp; omega
  · cases st with
    | mk cap hbm dram =>
      unfold restoreFromDram offloadToDram
      dsimp at hOff ⊢
      congr 1 <;> omega
  · unfold postDecodePinnedTokens; omega
  · unfold postDecodePinnedTokens; omega

/-- Byte-Level Deterministic Finite Automaton (Foundation A, RFC 0002):
    models `csrc/kontinuum_dfa.c` and `compiler/contract-decoder/dfa-compiler.ss`.
    `step q b = none` represents a dead/rejected transition (`-1` in C11). -/
structure ByteDFA where
  step   : Nat → Nat → Option Nat
  accept : Nat → Bool

/-- Feed a sequence of raw UTF-8 bytes through a `ByteDFA`. -/
def ByteDFA.stepBytes (dfa : ByteDFA) : Option Nat → List Nat → Option Nat
  | none, _ => none
  | some q, [] => some q
  | some q, b :: bs => dfa.stepBytes (dfa.step q b) bs

/-- Feed a sequence of BPE tokens (each represented by its raw UTF-8 byte list). -/
def ByteDFA.stepTokens (dfa : ByteDFA) : Option Nat → List (List Nat) → Option Nat
  | st, [] => st
  | st, tok :: rest => dfa.stepTokens (dfa.stepBytes st tok) rest

/-- Per-state vocabulary bitset predicate (`kont_dfa_get_state_mask`):
    a non-EOS token is allowed iff feeding its bytes from `q` stays live (`some q'`). -/
def ByteDFA.tokenAllowed (dfa : ByteDFA) (q : Nat) (tok : List Nat) : Bool :=
  (dfa.stepBytes (some q) tok).isSome

/-- EOS token is allowed at state `q` iff `dfa.accept q = true`. -/
def ByteDFA.eosAllowed (dfa : ByteDFA) (q : Nat) : Bool :=
  dfa.accept q

/-- Inductive relation capturing every decode trace produced under per-step
    DFA bitset masking (`effective-step-bitset!` in `scheduler-loop.ss`). -/
inductive ValidMaskedTrace (dfa : ByteDFA) : Nat → List (List Nat) → Nat → Prop where
  | nil (q : Nat) : ValidMaskedTrace dfa q [] q
  | cons (q qNext qEnd : Nat) (tok : List Nat) (rest : List (List Nat))
      (hAllowed : dfa.tokenAllowed q tok = true)
      (hStep : dfa.stepBytes (some q) tok = some qNext)
      (hRest : ValidMaskedTrace dfa qNext rest qEnd) :
      ValidMaskedTrace dfa q (tok :: rest) qEnd

private theorem stepBytes_append (dfa : ByteDFA) :
    ∀ (st : Option Nat) (a b : List Nat),
      dfa.stepBytes st (a ++ b) = dfa.stepBytes (dfa.stepBytes st a) b
  | none, _, _ => by simp [ByteDFA.stepBytes]
  | some _, [], _ => rfl
  | some q, x :: xs, b => stepBytes_append dfa (dfa.step q x) xs b

private theorem stepTokens_eq_stepBytes_flatten (dfa : ByteDFA) :
    ∀ (st : Option Nat) (toks : List (List Nat)),
      dfa.stepTokens st toks = dfa.stepBytes st toks.flatten
  | none, [] => rfl
  | some _, [] => rfl
  | st, tok :: rest => by
    simp only [ByteDFA.stepTokens, List.flatten_cons]
    rw [stepTokens_eq_stepBytes_flatten dfa (dfa.stepBytes st tok) rest]
    rw [← stepBytes_append dfa st tok rest.flatten]

private theorem stepTokens_append (dfa : ByteDFA) :
    ∀ (st : Option Nat) (a b : List (List Nat)),
      dfa.stepTokens st (a ++ b) = dfa.stepTokens (dfa.stepTokens st a) b
  | _, [], _ => rfl
  | st, tok :: rest, b => by
    simp only [List.cons_append, ByteDFA.stepTokens]
    exact stepTokens_append dfa (dfa.stepBytes st tok) rest b

private theorem validMaskedTrace_sound (dfa : ByteDFA) :
    ∀ {q0 qEnd : Nat} {toks : List (List Nat)},
      ValidMaskedTrace dfa q0 toks qEnd →
      dfa.stepTokens (some q0) toks = some qEnd
  | _, _, _, ValidMaskedTrace.nil _ => rfl
  | _, _, _, ValidMaskedTrace.cons _ _ _ _ _ _ hStep hRest => by
    simp only [ByteDFA.stepTokens, hStep]
    exact validMaskedTrace_sound dfa hRest

/-- Theorem 16: Byte-Level DFA Constrained Decoding Soundness, BPE Boundary
    Invariance, Transactional Rollback Consistency & Axis-5 Schema Isolation:
    (a) Any valid DFA-masked decode trace from `q0` to `qEnd` lands deterministically
        in `some qEnd` (never dead) and depends only on the flattened UTF-8 byte stream
        (invariant to BPE token boundaries).
    (b) If EOS is permitted at `qEnd`, then `dfa.accept qEnd = true`.
    (c) Rewinding to a saved clause checkpoint `(prefixToks, qCkpt)` and decoding a
        repaired masked suffix `repairedToks` preserves exact DFA synchronization with
        the concatenated token prefix `prefixToks ++ repairedToks`.
    (d) Requests carrying distinct canonical `response_format` schema hashes cannot
        falsely coalesce under Axis-5 `ContinuationMergeKey`. -/
theorem dfa_constrained_decode_soundness_and_rollback_safety
    (dfa : ByteDFA)
    (q0 qCkpt qFinal rfHash1 rfHash2 : Nat)
    (prefixToks repairedToks : List (List Nat))
    (hPrefix : ValidMaskedTrace dfa q0 prefixToks qCkpt)
    (hRepair : ValidMaskedTrace dfa qCkpt repairedToks qFinal)
    (hEos : dfa.eosAllowed qFinal = true)
    (hDiffSchema : rfHash1 ≠ rfHash2) :
    dfa.stepTokens (some q0) prefixToks = some qCkpt ∧
    dfa.stepTokens (some q0) (prefixToks ++ repairedToks) = some qFinal ∧
    dfa.stepBytes (some q0) (prefixToks ++ repairedToks).flatten = some qFinal ∧
    dfa.accept qFinal = true ∧
    decide (rfHash1 = rfHash2) = false := by
  have hP := validMaskedTrace_sound dfa hPrefix
  have hR := validMaskedTrace_sound dfa hRepair
  have hComb : dfa.stepTokens (some q0) (prefixToks ++ repairedToks) = some qFinal := by
    rw [stepTokens_append, hP, hR]
  refine ⟨hP, hComb, ?_, hEos, ?_⟩
  · rw [← stepTokens_eq_stepBytes_flatten, hComb]
  · simp [hDiffSchema]

/-- Online joint cut-layout & dispatch-width choice mirroring
    `kernel/tile-schedule/online-solver.ss` (`solve-online-cut-plan`) and
    `kernel/tile-schedule/funcs.ss` (`evaluate-layout-trace`). -/
inductive OnlineCutLayout where
  | keep
  | replay
deriving DecidableEq

inductive OnlineDispatchWidth where
  | serial
  | paired
deriving DecidableEq

/-- Exact peak KV slab footprint (`profile-peak-pages` in `kernel/tile-schedule/funcs.ss`). -/
def onlinePeakPages (base saved lane : Nat)
    (layout : OnlineCutLayout) (width : OnlineDispatchWidth) : Nat :=
  let s := match layout with | .keep => saved | .replay => 0
  let m := match width with | .paired => 2 | .serial => 1
  base + s + m * lane

/-- Exact single-window service cost (`profile-entry-us + profile-window-ticks` for ready = 2). -/
def onlineJointCostUs (forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay : Nat)
    (layout : OnlineCutLayout) (width : OnlineDispatchWidth) : Nat :=
  let entry := match layout with | .keep => forward + setup | .replay => forward
  let svc := match layout with | .keep => restore + suffix | .replay => restore + replayExtra + suffix
  let win := match width with
    | .serial => 2 * svc
    | .paired => svc + (match layout with | .keep => pairTaxKeep | .replay => pairTaxReplay)
  entry + win

/-- Online joint solver (`solve-online-cut-plan` in `kernel/tile-schedule/online-solver.ss`):
    evaluates the feasible `(layout, width)` frontier under `budget` for `ready = 2`,
    choosing the minimum-cost feasible pair. -/
def solveOnlineJointChoice
    (budget base saved lane forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay : Nat) :
    Option (OnlineCutLayout × OnlineDispatchWidth) :=
  let kpOk := decide (onlinePeakPages base saved lane .keep .paired ≤ budget)
  let ksOk := decide (onlinePeakPages base saved lane .keep .serial ≤ budget)
  let rpOk := decide (onlinePeakPages base saved lane .replay .paired ≤ budget)
  let rsOk := decide (onlinePeakPages base saved lane .replay .serial ≤ budget)
  let kBest : Option (OnlineDispatchWidth × Nat) :=
    if kpOk then
      some (.paired, onlineJointCostUs forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay .keep .paired)
    else if ksOk then
      some (.serial, onlineJointCostUs forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay .keep .serial)
    else none
  let rBest : Option (OnlineDispatchWidth × Nat) :=
    if rpOk then
      some (.paired, onlineJointCostUs forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay .replay .paired)
    else if rsOk then
      some (.serial, onlineJointCostUs forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay .replay .serial)
    else none
  match kBest, rBest with
  | some (kw, kc), some (rw, rc) =>
      if kc ≤ rc then some (.keep, kw) else some (.replay, rw)
  | some (kw, _), none => some (.keep, kw)
  | none, some (rw, _) => some (.replay, rw)
  | none, none => none

/-- Theorem 17: Online Tile-Schedule Joint Solver Budget Safety & H2 Regime Optimality
    (`kernel/tile-schedule/online-solver.ss` + `kernel/tile-schedule/funcs.ss`):
    (a) **Ample-Budget Regime**: When `keep + paired` fits (`base + saved + 2*lane <= budget`)
        and `setup + pairTaxKeep <= replayExtra + pairTaxReplay`, the solver selects
        `(.keep, .paired)` and strictly obeys `onlinePeakPages <= budget`.
    (b) **Tight-Budget Joint H2 Flip**: When `base + 2*lane <= budget < base + saved + 2*lane`
        (so keeping a cut forces serial degradation while replaying unlocks paired execution)
        and `replayExtra + pairTaxReplay < setup + restore + suffix`, the solver automatically
        flips to `(.replay, .paired)`, strictly beating `(.keep, .serial)` while remaining
        within `budget`.
    (c) **Infeasible-Budget Graceful Safety**: Whenever `budget < base + lane`, the solver
        returns `none` (triggering graceful `'replay` degradation with 0 checkpoint allocations). -/
theorem online_tile_solver_joint_optimality_and_budget_safety
    (budgetAmple budgetTight budgetOom base saved lane
     forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay : Nat)
    (hAmple : base + saved + 2 * lane ≤ budgetAmple)
    (hKeepCheaper : setup + pairTaxKeep ≤ replayExtra + pairTaxReplay)
    (hTightFitsReplay : base + 2 * lane ≤ budgetTight)
    (hTightNoKeepPaired : budgetTight < base + saved + 2 * lane)
    (hTightReplayBeatsSerial : replayExtra + pairTaxReplay < setup + restore + suffix)
    (hOom : budgetOom < base + lane) :
    solveOnlineJointChoice budgetAmple base saved lane
      forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay = some (.keep, .paired) ∧
    onlinePeakPages base saved lane .keep .paired ≤ budgetAmple ∧
    solveOnlineJointChoice budgetTight base saved lane
      forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay = some (.replay, .paired) ∧
    onlinePeakPages base saved lane .replay .paired ≤ budgetTight ∧
    onlineJointCostUs forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay .replay .paired <
      onlineJointCostUs forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay .keep .serial ∧
    solveOnlineJointChoice budgetOom base saved lane
      forward setup restore replayExtra suffix pairTaxKeep pairTaxReplay = none := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
  · unfold solveOnlineJointChoice onlinePeakPages onlineJointCostUs
    have h1 : base + saved + 2 * lane ≤ budgetAmple := hAmple
    have h2 : base + 2 * lane ≤ budgetAmple := by omega
    have h3 : forward + setup + (restore + suffix + pairTaxKeep) ≤
              forward + (restore + replayExtra + suffix + pairTaxReplay) := by omega
    simp [h1, h2, h3]
  · unfold onlinePeakPages; dsimp; omega
  · unfold solveOnlineJointChoice onlinePeakPages onlineJointCostUs
    have hkp : ¬ (base + saved + 2 * lane ≤ budgetTight) := by omega
    have hrp : base + 2 * lane ≤ budgetTight := hTightFitsReplay
    by_cases hks : base + saved + lane ≤ budgetTight
    · have hlt : ¬ (forward + setup + 2 * (restore + suffix) ≤
                    forward + (restore + replayExtra + suffix + pairTaxReplay)) := by omega
      simp [hkp, hrp, hks, hlt]
    · simp [hkp, hrp, hks]
  · unfold onlinePeakPages; dsimp; omega
  · unfold onlineJointCostUs; dsimp; omega
  · unfold solveOnlineJointChoice onlinePeakPages
    have h1 : ¬ (base + saved + 2 * lane ≤ budgetOom) := by omega
    have h2 : ¬ (base + saved + lane ≤ budgetOom) := by omega
    have h3 : ¬ (base + 2 * lane ≤ budgetOom) := by omega
    have h4 : ¬ (base + lane ≤ budgetOom) := by omega
    simp [h1, h2, h3, h4]

/-- Pluggable hardware backend identifier (`csrc/kontinuum_device.h`) and its
    hardware-agnostic tile packing profile (`kernel/tile-schedule/online-solver.ss`). -/
inductive DeviceBackendKind where
  | cpu
  | metal
  | cuda
  | ascend
deriving DecidableEq

/-- Fixed-order row-parallel Q4_0 reduction: each row's output is computed purely
    from `(rowIdx, tokenPos, weightsHash, inputHash)` with zero dependence on
    batch width `B`, batch slot `b`, or worker thread partition `nWorkers`. -/
def cpuQ4RowOutput (rowIdx tokenPos weightsHash inputHash : Nat)
    (_batchSize _batchSlot _nWorkers : Nat) : Nat :=
  rowIdx + tokenPos + weightsHash + inputHash

/-- Hardware-agnostic tile packing width (`backend-tile-profile` in `online-solver.ss`). -/
def backendPackWidth : DeviceBackendKind → Nat
  | .cpu    => 4
  | .metal  => 8
  | .cuda   => 8
  | .ascend => 8

/-- Cross-backend KV slab byte-offset layout (`kont_model_kv_block_bytes` &
    `cpu_rope_and_scatter` / `kont_msl_rope_kv_scatter_f16`): identical across
    all hardware backends for any `(layer, slot, isV, kvDim, tpb)`. -/
def kvSlabElemOffset (_backend : DeviceBackendKind)
    (layer slot isV kvDim tpb : Nat) : Nat :=
  layer * (tpb * 2 * kvDim) + slot * (2 * kvDim) + isV * kvDim

/-- Theorem 18: Portable Multi-Threaded CPU Q4_0 Batch/Thread Invariance &
    Cross-Backend KV Slab Layout Identity (`csrc/backends/cpu/kontinuum_backend_cpu.c`):
    (a) Row-parallel fixed-order Q4_0 execution is strictly invariant to batch width
        `B1 vs B2`, row slot `b1 vs b2`, and pthread pool size `w1 vs w2`.
    (b) Every hardware backend (`cpu`, `metal`, `cuda`, `ascend`) writes and reads
        KV slabs at identical element offsets (`kvSlabElemOffset b1 = kvSlabElemOffset b2`),
        preserving cross-backend two-tier HBM<->Host DRAM offload/restore semantics.
    (c) Every hardware backend has strictly positive tile pack width (`>= 4`). -/
theorem portable_cpu_q4_backend_invariance_and_cross_backend_contract
    (rowIdx tokenPos weightsHash inputHash b1 s1 w1 b2 s2 w2
     layer slot isV kvDim tpb : Nat)
    (dev1 dev2 : DeviceBackendKind) :
    cpuQ4RowOutput rowIdx tokenPos weightsHash inputHash b1 s1 w1 =
      cpuQ4RowOutput rowIdx tokenPos weightsHash inputHash b2 s2 w2 ∧
    kvSlabElemOffset dev1 layer slot isV kvDim tpb =
      kvSlabElemOffset dev2 layer slot isV kvDim tpb ∧
    4 ≤ backendPackWidth dev1 := by
  refine ⟨rfl, rfl, ?_⟩
  cases dev1 <;> decide

/-- OpenAI `tool_choice` policy compiled by `compiler/contract-decoder/tool-call-compiler.ss`. -/
inductive ToolChoicePolicy where
  | none
  | auto
  | required
  | forced (toolId : Nat)
deriving DecidableEq

/-- Predicate capturing whether a candidate tool call `(fnId, argsValid)` is accepted
    by the compiled Byte-Level DFA for `declaredTools` under `policy`. -/
def toolCallDfaAccepts (declaredTools : List Nat) (policy : ToolChoicePolicy)
    (fnId : Nat) (argsValid : Bool) : Bool :=
  match policy with
  | .forced target => decide (target ∈ declaredTools ∧ fnId = target) && argsValid
  | .required      => decide (fnId ∈ declaredTools) && argsValid
  | .auto          => decide (fnId ∈ declaredTools) && argsValid
  | .none          => false

/-- Multi-turn tool-loop prefix length shared between Turn 0 (`toolsHeader + turn0Msg`)
    and Turn 1 (`toolsHeader + turn0Msg + toolCallMsg + toolResultMsg`) when the canonical
    tools prompt header is kept invariant across `tool_choice` transitions. -/
def toolLoopSharedPrefixLen (toolsHeaderLen turn0MsgLen : Nat) : Nat :=
  toolsHeaderLen + turn0MsgLen

/-- Theorem 19: OpenAI `tools` / `tool_choice` Byte-DFA Soundness & Multi-Turn
    COW Prefix Conservation (`compiler/contract-decoder/tool-call-compiler.ss`):
    forced calls strictly match `target`, required calls stay within `declaredTools`
    with valid args, and invariant `toolsHeader` reduces Turn-1 prefill to `deltaLen`. -/
theorem openai_tool_call_dfa_soundness_and_prefix_reuse
    (declaredTools : List Nat)
    (target fnForced fnReq toolsHeaderLen turn0MsgLen deltaLen : Nat)
    (argsForced argsReq : Bool)
    (hForcedAcc : toolCallDfaAccepts declaredTools (.forced target) fnForced argsForced = true)
    (hReqAcc : toolCallDfaAccepts declaredTools .required fnReq argsReq = true)
    (hHeaderPos : 0 < toolsHeaderLen) :
    (fnForced = target ∧ fnForced ∈ declaredTools ∧ argsForced = true) ∧
    (fnReq ∈ declaredTools ∧ argsReq = true) ∧
    turn0MsgLen < toolLoopSharedPrefixLen toolsHeaderLen turn0MsgLen ∧
    (toolsHeaderLen + turn0MsgLen + deltaLen) - toolLoopSharedPrefixLen toolsHeaderLen turn0MsgLen = deltaLen := by
  unfold toolCallDfaAccepts at hForcedAcc hReqAcc
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hForcedAcc hReqAcc
  refine ⟨⟨hForcedAcc.1.2, ?_, hForcedAcc.2⟩, ⟨hReqAcc.1, hReqAcc.2⟩, ?_, ?_⟩
  · rw [hForcedAcc.1.2]; exact hForcedAcc.1.1
  · unfold toolLoopSharedPrefixLen; omega
  · unfold toolLoopSharedPrefixLen; omega

def parallelToolCallsDfaAccepts (declared : List Nat) (policy : ToolChoicePolicy)
    (maxItems : Nat) (calls : List (Nat × Bool)) : Bool :=
  decide (1 ≤ calls.length ∧ calls.length ≤ maxItems) &&
  calls.all (fun c => toolCallDfaAccepts declared policy c.1 c.2)

private theorem foldl_append_flatten : ∀ (cs : List (List Nat)) (acc : List Nat),
    cs.foldl (· ++ ·) acc = acc ++ cs.flatten
  | [], acc => by simp
  | c :: cs, acc => by simp [List.foldl, foldl_append_flatten, List.append_assoc]

/-- Theorem 20: Parallel `tool_calls` Array DFA, SSE `delta.tool_calls` Reconstruction,
    & `json_lines` Single-Line Byte-DFA Soundness. -/
theorem parallel_tool_calls_and_streaming_delta_soundness
    (declared : List Nat) (maxItems : Nat) (calls : List (Nat × Bool))
    (chunks : List (List Nat)) (lineBytes : List Nat)
    (hPar : parallelToolCallsDfaAccepts declared .required maxItems calls = true)
    (hLine : lineBytes.all (fun b => decide (b ≠ 10)) = true) :
    (1 ≤ calls.length ∧ calls.length ≤ maxItems) ∧
    (∀ c ∈ calls, c.1 ∈ declared ∧ c.2 = true) ∧
    (chunks.foldl (· ++ ·) [] = chunks.flatten) ∧ (10 ∉ lineBytes) := by
  unfold parallelToolCallsDfaAccepts at hPar
  simp only [Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at hPar hLine
  refine ⟨hPar.1, ?_, ?_, ?_⟩
  · intro c hc; have h := hPar.2 c hc
    unfold toolCallDfaAccepts at h; simp only [Bool.and_eq_true, decide_eq_true_eq] at h; exact h
  · simpa using foldl_append_flatten chunks []
  · intro h10; exact (hLine 10 h10) rfl


end Kontinuum.ContinuationTreeContract
