// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Multi-Turn Ultra-Long Context & OOPP Prefill Ticket Safety State Machine
// Bound to:
//   - JSON-Prototype: runtime/residency/features/idwr-context-folding/specs/prefill-folding-default.json
//   - Feature SSOT:   runtime/residency/features/idwr-context-folding/prefill-folding-policy.ss
//   - Lean 4 Proofs:  dev/proofs/lean/ChatContextAndPrefillSafety.lean (LCP-1..11b)
//   - Runtime:        runtime/wavefront/oopp-wave-planner.ss
//                     runtime/residency/features/idwr-context-folding/context-folding.ss
//                     runtime/residency/features/idwr-span-stream/span-stream.ss

module chat_context_and_prefill_safety_spec {
  pure val MAX_SEQ: int = 8192
  pure val DECODE_HEADROOM: int = 64
  pure val RING_CAP: int = MAX_SEQ - DECODE_HEADROOM
  pure val TICKET_CAP: int = 256
  pure val N_LAYERS: int = 30
  pure val MAX_L3_SEEDS: int = 3
  pure val MAX_CONTIG_STUBS: int = 2
  pure val CHUNK_CAP: int = 256

  var turn_idx: int
  var kv_pos: int
  var oopp_compacted: bool
  var peak_tickets: int
  var emitted_stubs: int
  var encoded_toks: int
  var reused_compacted_kv: bool
  var http500_faults: int
  var gql_root_epoch: int

  pure def peak_tickets_for_chunks(n_chunks: int, reap_per_layer: bool): int =
    if (n_chunks <= 0) 0
    else if (reap_per_layer) 3
    else n_chunks * (2 * N_LAYERS - 1)

  pure def chunks_for_tokens(n_toks: int): int =
    if (n_toks <= 0) 0
    else (n_toks + CHUNK_CAP - 1) / CHUNK_CAP

  pure def clamp_to_ring(raw_toks: int): int =
    if (raw_toks > RING_CAP) RING_CAP else if (raw_toks < 1) 1 else raw_toks

  action init = all {
    turn_idx' = 0,
    kv_pos' = 0,
    oopp_compacted' = false,
    peak_tickets' = 0,
    emitted_stubs' = 0,
    encoded_toks' = 1,
    reused_compacted_kv' = false,
    http500_faults' = 0,
    gql_root_epoch' = 1,
  }

  // Turn type A: Short follow-up on uncompacted KV (zero-reset LCP reuse admitted)
  action step_short_followup = {
    nondet delta = oneOf(Set(8, 24, 64, 128))
    val next_toks = clamp_to_ring(kv_pos + delta)
    val can_reuse = (not(oopp_compacted)) and (next_toks <= RING_CAP) and (kv_pos > 0) and (kv_pos < next_toks)
    val pf_toks = if (can_reuse) (next_toks - kv_pos) else next_toks
    val n_chunks = chunks_for_tokens(pf_toks)
    val pt = peak_tickets_for_chunks(n_chunks, true)
    val will_compact = pf_toks >= 256
    all {
      turn_idx' = turn_idx + 1,
      encoded_toks' = next_toks,
      kv_pos' = if (next_toks + 32 <= RING_CAP) next_toks + 32 else next_toks,
      oopp_compacted' = if (can_reuse) (oopp_compacted or will_compact) else will_compact,
      peak_tickets' = if (pt > peak_tickets) pt else peak_tickets,
      emitted_stubs' = 0,
      reused_compacted_kv' = (reused_compacted_kv or (can_reuse and oopp_compacted)),
      http500_faults' = http500_faults + (if (pt > TICKET_CAP or next_toks > RING_CAP) 1 else 0),
      gql_root_epoch' = gql_root_epoch,
    }
  }

  // Turn type B: Ultra-long paste (10k-100k words) folded via Star-Topology ICS + O(1) stub coalescing
  action step_huge_paste_folded = {
    nondet doc_sections = oneOf(Set(40, 153, 500, 2000))
    // Coalesced stubs strictly O(max_l3_seeds) independent of doc_sections (LCP-10)
    val coal_stubs = if (doc_sections > MAX_CONTIG_STUBS) 2 else doc_sections
    val folded_toks = clamp_to_ring(640 + coal_stubs * 32)
    val can_reuse = (not(oopp_compacted)) and (folded_toks <= RING_CAP) and false
    val n_chunks = chunks_for_tokens(folded_toks)
    val pt = peak_tickets_for_chunks(n_chunks, true)
    all {
      turn_idx' = turn_idx + 1,
      encoded_toks' = folded_toks,
      kv_pos' = folded_toks + 48,
      oopp_compacted' = true,
      peak_tickets' = if (pt > peak_tickets) pt else peak_tickets,
      emitted_stubs' = coal_stubs,
      reused_compacted_kv' = (reused_compacted_kv or (can_reuse and oopp_compacted)),
      http500_faults' = http500_faults + (if (pt > TICKET_CAP or folded_toks > RING_CAP) 1 else 0),
      gql_root_epoch' = gql_root_epoch,
    }
  }

  // Turn type C: Turn 2+ follow-up right after a huge compacted paste (EXACT user crash trigger!)
  action step_followup_after_huge_paste = {
    nondet extra_toks = oneOf(Set(64, 512, 1600, 4800))
    val next_toks = clamp_to_ring(800 + extra_toks)
    // LCP-11a: when oopp_compacted is true, MUST fail closed to clean reset (st = 0)
    val can_reuse = (not(oopp_compacted)) and (next_toks <= RING_CAP) and (kv_pos > 0) and (kv_pos < next_toks)
    val pf_toks = if (can_reuse) (next_toks - kv_pos) else next_toks
    val n_chunks = chunks_for_tokens(pf_toks)
    val pt = peak_tickets_for_chunks(n_chunks, true)
    all {
      turn_idx' = turn_idx + 1,
      encoded_toks' = next_toks,
      kv_pos' = next_toks,
      oopp_compacted' = (pf_toks >= 256),
      peak_tickets' = if (pt > peak_tickets) pt else peak_tickets,
      emitted_stubs' = 2,
      reused_compacted_kv' = (reused_compacted_kv or (can_reuse and oopp_compacted)),
      http500_faults' = http500_faults + (if (pt > TICKET_CAP or next_toks > RING_CAP) 1 else 0),
      gql_root_epoch' = gql_root_epoch,
    }
  }

  // Turn type D: Adversarial 1:1 CJK/hex BPE expansion exceeding max_seq before hard cap
  action step_adversarial_bpe_expansion = {
    nondet raw_bpe = oneOf(Set(8150, 12000, 45000))
    val eff_toks = clamp_to_ring(raw_bpe)
    val n_chunks = chunks_for_tokens(eff_toks)
    val pt = peak_tickets_for_chunks(n_chunks, true)
    all {
      turn_idx' = turn_idx + 1,
      encoded_toks' = eff_toks,
      kv_pos' = eff_toks,
      oopp_compacted' = true,
      peak_tickets' = if (pt > peak_tickets) pt else peak_tickets,
      emitted_stubs' = 2,
      reused_compacted_kv' = reused_compacted_kv,
      http500_faults' = http500_faults + (if (pt > TICKET_CAP or eff_toks > RING_CAP) 1 else 0),
      gql_root_epoch' = gql_root_epoch,
    }
  }

  // Turn type E: Fresh conversation reset on same worker
  action step_new_conversation_reset = all {
    turn_idx' = 1,
    kv_pos' = 32,
    oopp_compacted' = false,
    peak_tickets' = peak_tickets,
    emitted_stubs' = 0,
    encoded_toks' = 32,
    reused_compacted_kv' = reused_compacted_kv,
    http500_faults' = http500_faults,
    gql_root_epoch' = gql_root_epoch + 1,
  }

  action step = any {
    step_short_followup,
    step_huge_paste_folded,
    step_followup_after_huge_paste,
    step_adversarial_bpe_expansion,
    step_new_conversation_reset,
  }

  // Universal safety invariants (LCP-6, LCP-9, LCP-10, LCP-11a, LCP-11b)
  val inv_tickets_bounded = peak_tickets <= TICKET_CAP
  val inv_encoded_within_ring = encoded_toks > 0 and (encoded_toks + DECODE_HEADROOM <= MAX_SEQ)
  val inv_stubs_constant = emitted_stubs <= (MAX_L3_SEEDS + 2) * MAX_CONTIG_STUBS
  val inv_no_compacted_reuse = not(reused_compacted_kv)
  val inv_zero_http500 = http500_faults == 0
  val inv_all =
    inv_tickets_bounded
      and inv_encoded_within_ring
      and inv_stubs_constant
      and inv_no_compacted_reuse
      and inv_zero_http500

  // Concrete negative-mutant witness (RED-NEG-LCP-7): unreaped 30L hook overflows 256 at Chunk 5
  run red_neg_lcp7_unreaped_overflow_test =
    init
      .then(all {
        assert(peak_tickets_for_chunks(4, false) == 236),
        assert(peak_tickets_for_chunks(5, false) == 295),
        assert(peak_tickets_for_chunks(5, false) > TICKET_CAP),
        assert(peak_tickets_for_chunks(5, true) <= TICKET_CAP),
        assert(peak_tickets_for_chunks(40000, true) <= TICKET_CAP),
        step_huge_paste_folded,
      })
      .then(step_followup_after_huge_paste)
      .then(step_adversarial_bpe_expansion)
      .expect(inv_all)
}
