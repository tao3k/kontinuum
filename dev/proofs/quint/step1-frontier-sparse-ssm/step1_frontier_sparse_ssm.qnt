// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XXI-1 (ADR-0071 Step 1): Deep Adversarial State-Machine Model.
// Models exact physical invariants that hunt real production bugs:
//   - BUG A: Read-only decoupled-SSM Spec-Tree vs in-place causal-chain `is_tail` fast path
//   - BUG B: Unconditional post-commit / post-error `spec_ssm_ring` idle advise (zero stranded RAM)
//   - BUG C: Fail-closed `-2` after partial KV or SSM mutation (never retryable `-1`)
//   - BUG D: Dual-Slot `retire-slot` pre-state check + exception unwind (no stuck slots)
//   - Layout: `[Prelude | Core0 | Coda | Core1..Core(alloc_passes-1)]` invariant Coda + live-arena OOB guard
//   - Sparse Ring: Per-chain prefix-summed `ckpt_base[cid] + step/S` collision-free across mixed lengths

module step1_frontier_sparse_ssm {
  pure val N_LAYERS = 64
  pure val CORE_START = 24
  pure val CORE_END = 40
  pure val N_CORE = 16
  pure val MAX_PASSES = 4
  pure val STRIDE = 4

  // Dual-slot states: 0=IDLE, 1=PREP, 2=READY, 3=GPU_EXEC, 4=RETIRE
  var slot_st : int -> int
  var slot_req_mask : int -> int   // bitmask of requests owned by slot (disjoint when both active)

  // Compact looped layout + live-arena guard
  var alloc_passes : int
  var active_passes : int
  var live_arenas : int
  var coda_slot_start : int        // MUST stay == CORE_END (40) across ALL alloc_passes!

  // 2-request heterogeneous chain lengths & prefix-summed sparse checkpoints
  var len0 : int
  var len1 : int
  var tail_skip : bool
  var ckpt_base0 : int
  var ckpt_base1 : int
  var total_ckpts : int

  // Active wave execution & state consistency (BUG A / B / C)
  // mode: 0 = IDLE, 1 = LINEAR_INPLACE, 2 = TREE_READONLY, 3 = FATAL
  var wave_mode : int
  var seq_mutated_inplace : bool
  var kv_mutated : bool
  var ring_dirty : bool
  var last_rc : int
  var committed_ssm_val : int
  var expected_ssm_val : int
  var win_replay_steps : int

  pure def calcCkpts(len: int, skip: bool): int = {
    val eff = if (skip) (len - 1) else len
    if (eff <= 0) 0 else (eff + STRIDE - 1) / STRIDE
  }

  action init = all {
    slot_st' = Map(0 -> 0, 1 -> 0),
    slot_req_mask' = Map(0 -> 0, 1 -> 0),
    alloc_passes' = 3,
    active_passes' = 3,
    live_arenas' = 1,
    coda_slot_start' = CORE_END,
    len0' = 5,
    len1' = 8,
    tail_skip' = true,
    ckpt_base0' = 0,
    ckpt_base1' = 1,
    total_ckpts' = 3,
    wave_mode' = 0,
    seq_mutated_inplace' = false,
    kv_mutated' = false,
    ring_dirty' = false,
    last_rc' = 0,
    committed_ssm_val' = 10,
    expected_ssm_val' = 10,
    win_replay_steps' = 0,
  }

  action setLoopPasses(tp: int): bool = all {
    wave_mode == 0,
    tp >= 1, tp <= MAX_PASSES,
    (tp <= alloc_passes or live_arenas == 0),
    active_passes' = tp,
    alloc_passes' = if (tp > alloc_passes) tp else alloc_passes,
    coda_slot_start' = CORE_END,   // identity-prefix keeps Coda strictly invariant!
    live_arenas' = live_arenas,
    slot_st' = slot_st,
    slot_req_mask' = slot_req_mask,
    len0' = len0, len1' = len1, tail_skip' = tail_skip,
    ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
    wave_mode' = wave_mode,
    seq_mutated_inplace' = seq_mutated_inplace,
    kv_mutated' = kv_mutated,
    ring_dirty' = ring_dirty,
    last_rc' = last_rc,
    committed_ssm_val' = committed_ssm_val,
    expected_ssm_val' = expected_ssm_val,
    win_replay_steps' = win_replay_steps,
  }

  action setArenaCount(na: int): bool = all {
    wave_mode == 0,
    na >= 0, na <= 2,
    live_arenas' = na,
    alloc_passes' = alloc_passes,
    active_passes' = active_passes,
    coda_slot_start' = coda_slot_start,
    slot_st' = slot_st,
    slot_req_mask' = slot_req_mask,
    len0' = len0, len1' = len1, tail_skip' = tail_skip,
    ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
    wave_mode' = wave_mode,
    seq_mutated_inplace' = seq_mutated_inplace,
    kv_mutated' = kv_mutated,
    ring_dirty' = ring_dirty,
    last_rc' = last_rc,
    committed_ssm_val' = committed_ssm_val,
    expected_ssm_val' = expected_ssm_val,
    win_replay_steps' = win_replay_steps,
  }

  action launchWave(is_tree: bool, l0: int, l1: int, skip: bool): bool = {
    val eff_skip = if (is_tree) false else skip
    val c0 = calcCkpts(l0, eff_skip)
    val c1 = calcCkpts(l1, eff_skip)
    all {
      wave_mode == 0,
      l0 >= 1, l0 <= 12,
      l1 >= 1, l1 <= 12,
      len0' = l0,
      len1' = l1,
      tail_skip' = eff_skip,
      ckpt_base0' = 0,
      ckpt_base1' = c0,
      total_ckpts' = c0 + c1,
      wave_mode' = if (is_tree) 2 else 1,
      // Read-only Spec-Tree does NOT mutate live seq SSM slot in place!
      seq_mutated_inplace' = not(is_tree),
      kv_mutated' = not(is_tree),
      ring_dirty' = (c0 + c1 > 0),
      last_rc' = 0,
      slot_st' = slot_st,
      slot_req_mask' = slot_req_mask,
      alloc_passes' = alloc_passes,
      active_passes' = active_passes,
      live_arenas' = live_arenas,
      coda_slot_start' = coda_slot_start,
      committed_ssm_val' = committed_ssm_val,
      expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }
  }

  // Exact commit with BUG A fix (`skip_copy` allowed ONLY if `seq_mutated_inplace and is_tail`)
  // and BUG B fix (unconditional `ring_dirty' = false` post-commit advise).
  action commitWave(k: int, win_val: int): bool = {
    val is_tail = (k + 1 == len0)
    val skip_copy = (seq_mutated_inplace and tail_skip and is_tail)
    val live_after = if (seq_mutated_inplace and is_tail) win_val else committed_ssm_val
    val final_ssm = if (skip_copy) live_after else win_val
    val replay = if (skip_copy) 0 else (k - (k / STRIDE) * STRIDE)
    all {
      wave_mode == 1 or wave_mode == 2,
      k >= 0, k < len0,
      win_val >= 1, win_val <= 99,
      committed_ssm_val' = final_ssm,
      expected_ssm_val' = win_val,
      win_replay_steps' = replay,
      ring_dirty' = false,           // unconditional post-commit idle advise!
      seq_mutated_inplace' = false,
      kv_mutated' = false,
      wave_mode' = 0,
      last_rc' = 0,
      slot_st' = slot_st,
      slot_req_mask' = slot_req_mask,
      alloc_passes' = alloc_passes,
      active_passes' = active_passes,
      live_arenas' = live_arenas,
      coda_slot_start' = coda_slot_start,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
    }
  }

  // Commit fault (BUG C fix: if KV already written during tree/linear commit -> fatal -2!)
  action failDuringCommit(kv_written_first: bool): bool = {
    val dirty_any = (seq_mutated_inplace or kv_mutated or kv_written_first)
    all {
      wave_mode == 1 or wave_mode == 2,
      kv_mutated' = (kv_mutated or kv_written_first),
      ring_dirty' = false,           // unconditional error-path idle advise!
      last_rc' = if (dirty_any) -2 else -1,
      wave_mode' = if (dirty_any) 3 else 0,
      seq_mutated_inplace' = seq_mutated_inplace,
      slot_st' = slot_st,
      slot_req_mask' = slot_req_mask,
      alloc_passes' = alloc_passes,
      active_passes' = active_passes,
      live_arenas' = live_arenas,
      coda_slot_start' = coda_slot_start,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      committed_ssm_val' = committed_ssm_val,
      expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }
  }

  // Dual-slot transitions with BUG D fix (strict pre-state + disjoint req mask + unwind)
  action dsPrep(s: int, rmask: int): bool = {
    val peer = 1 - s
    all {
      s == 0 or s == 1,
      rmask == 1 or rmask == 2,
      slot_st.get(s) == 0,
      (slot_st.get(peer) == 0 or slot_req_mask.get(peer) != rmask),
      slot_st' = slot_st.set(s, 2),  // IDLE -> PREP -> READY (atomic with unwind on fault)
      slot_req_mask' = slot_req_mask.set(s, rmask),
      alloc_passes' = alloc_passes, active_passes' = active_passes, live_arenas' = live_arenas,
      coda_slot_start' = coda_slot_start, len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace, kv_mutated' = kv_mutated,
      ring_dirty' = ring_dirty, last_rc' = last_rc, committed_ssm_val' = committed_ssm_val,
      expected_ssm_val' = expected_ssm_val, win_replay_steps' = win_replay_steps,
    }
  }

  action dsGpuExec(s: int, throws_err: bool): bool = {
    val peer = 1 - s
    all {
      s == 0 or s == 1,
      slot_st.get(s) == 2,
      slot_st.get(peer) != 3,
      // dynamic-wind unwind resets to IDLE on exception, else RETIRE (4)
      slot_st' = slot_st.set(s, if (throws_err) 0 else 4),
      slot_req_mask' = if (throws_err) slot_req_mask.set(s, 0) else slot_req_mask,
      alloc_passes' = alloc_passes, active_passes' = active_passes, live_arenas' = live_arenas,
      coda_slot_start' = coda_slot_start, len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace, kv_mutated' = kv_mutated,
      ring_dirty' = ring_dirty, last_rc' = last_rc, committed_ssm_val' = committed_ssm_val,
      expected_ssm_val' = expected_ssm_val, win_replay_steps' = win_replay_steps,
    }
  }

  action dsRetire(s: int): bool = all {
    s == 0 or s == 1,
    slot_st.get(s) == 4,             // BUG D fix: strict RETIRE pre-state check!
    slot_st' = slot_st.set(s, 0),
    slot_req_mask' = slot_req_mask.set(s, 0),
    alloc_passes' = alloc_passes, active_passes' = active_passes, live_arenas' = live_arenas,
    coda_slot_start' = coda_slot_start, len0' = len0, len1' = len1, tail_skip' = tail_skip,
    ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
    wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace, kv_mutated' = kv_mutated,
    ring_dirty' = ring_dirty, last_rc' = last_rc, committed_ssm_val' = committed_ssm_val,
    expected_ssm_val' = expected_ssm_val, win_replay_steps' = win_replay_steps,
  }

  action step = any {
    { nondet tp = 1.to(MAX_PASSES).oneOf(); setLoopPasses(tp) },
    { nondet na = 0.to(2).oneOf(); setArenaCount(na) },
    {
      nondet is_tree = Bool.oneOf()
      nondet l0 = Set(1, 3, 5, 8, 12).oneOf()
      nondet l1 = Set(1, 4, 5, 8).oneOf()
      nondet skip = Bool.oneOf()
      launchWave(is_tree, l0, l1, skip)
    },
    {
      nondet k = Set(0, 1, 2, 3, 4, 7, 11).oneOf()
      nondet v = Set(10, 42, 77).oneOf()
      commitWave(k, v)
    },
    { nondet kvw = Bool.oneOf(); failDuringCommit(kvw) },
    { nondet s = Set(0, 1).oneOf(); nondet rm = Set(1, 2).oneOf(); dsPrep(s, rm) },
    { nondet s = Set(0, 1).oneOf(); nondet te = Bool.oneOf(); dsGpuExec(s, te) },
    { nondet s = Set(0, 1).oneOf(); dsRetire(s) },
  }

  val invIdentityPrefixAndPassBounds =
    alloc_passes >= 1 and alloc_passes <= MAX_PASSES and
    active_passes >= 1 and active_passes <= alloc_passes and
    coda_slot_start == CORE_END

  val invSparseCkptDisjointAndExact =
    ckpt_base0 == 0 and
    ckpt_base1 == calcCkpts(len0, tail_skip) and
    total_ckpts == ckpt_base1 + calcCkpts(len1, tail_skip) and
    win_replay_steps >= 0 and win_replay_steps < STRIDE

  val invCommittedSsmExact =
    (wave_mode == 3) or (committed_ssm_val == expected_ssm_val)

  val invQuiescentRingAdvised =
    (wave_mode == 1 or wave_mode == 2) or not(ring_dirty)

  val invFailClosedCustody =
    (not(seq_mutated_inplace or kv_mutated) or last_rc != -1) and
    (wave_mode != 3 or last_rc == -2)

  val invDualSlotSafety =
    not(slot_st.get(0) == 3 and slot_st.get(1) == 3) and
    (slot_st.get(0) == 0 or slot_st.get(1) == 0 or slot_req_mask.get(0) != slot_req_mask.get(1)) and
    (slot_st.get(0) != 0 or slot_req_mask.get(0) == 0) and
    (slot_st.get(1) != 0 or slot_req_mask.get(1) == 0)

  val invAll =
    invIdentityPrefixAndPassBounds and
    invSparseCkptDisjointAndExact and
    invCommittedSsmExact and
    invQuiescentRingAdvised and
    invFailClosedCustody and
    invDualSlotSafety
}
