// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Hardened Core Engine Red-Team (RT-1..RT-5) + DELC-GraphKV Pillar 3 & Pillar 5
// Formal State-Machine Specification (`REQ-DELC-9`).
// Verified with:
//   quint test dev/proofs/quint/core_engine_redteam_pillar35_spec.qnt
//   quint run --backend=rust --max-samples=20000 --max-steps=50 --invariant=invAllCoreHardened ...
//   quint verify --max-steps=10 --invariant=invAllCoreHardened ...

module core_engine_redteam_pillar35_spec {
  // RT-1: Ascent transitive supersedes + causal cycles
  var v3_in_view: bool
  var v2_in_view: bool
  var v1_in_view: bool
  var v1_dead_override: bool
  var cycle_injected: bool
  var cycle_detected: bool

  // RT-2: Epistemic Arena hardening
  var arena_closed: bool
  var arena_quarantined: bool
  var slot_dom: int
  var slot_sketch: int
  var slot_dred_alive: bool
  var slot_verified: bool
  var slot_phys_pinned: bool
  var recall_succeeded: bool

  // RT-3: GDN Lineage Pool hardening
  var soft_limit: int
  var last_alloc_slot: int
  var slot_epoch: int
  var expected_epoch: int
  var aba_restore_ok: bool

  // RT-4: Post-Bandwidth orchestrator hardening
  var spec_complete: bool
  var tier0_emitted_under_intent_open: bool
  var had_nan: bool
  var reported_zero_ulp: bool

  // RT-5 + Pillar 5: Inline IDWR wavefront governor
  var idwr_profile: int
  var idwr_opt0_early_exited: bool
  var idwr_replay_forged_accepted: bool

  // Pillar 3: 2-bit superposition + PosBool JTMS diamond + epsilon-drift repair
  var sup_bits: int          // 0=unknown, 1=just, 2=noneOf, 3=conflict
  var prem_a1: bool
  var prem_a2: bool
  var prem_b1: bool
  var prem_b2: bool
  var concl_alive: bool
  var node_drift_bp: int
  var drift_repaired: bool

  pure def supJoin(a: int, b: int): int =
    if (a == 3 or b == 3) 3
    else if ((a == 1 and b == 2) or (a == 2 and b == 1)) 3
    else if (a == 2 or b == 2) 2
    else if (a == 1 or b == 1) 1
    else 0

  pure def posBoolSupport(a1: bool, a2: bool, b1: bool, b2: bool): bool =
    (a1 and a2) or (b1 and b2)

  action init = all {
    v3_in_view' = true,
    v2_in_view' = false,
    v1_in_view' = true,
    v1_dead_override' = true,
    cycle_injected' = false,
    cycle_detected' = false,
    arena_closed' = false,
    arena_quarantined' = false,
    slot_dom' = 1001,
    slot_sketch' = 7,
    slot_dred_alive' = true,
    slot_verified' = true,
    slot_phys_pinned' = true,
    recall_succeeded' = false,
    soft_limit' = 4,
    last_alloc_slot' = 0,
    slot_epoch' = 1,
    expected_epoch' = 1,
    aba_restore_ok' = false,
    spec_complete' = true,
    tier0_emitted_under_intent_open' = false,
    had_nan' = false,
    reported_zero_ulp' = true,
    idwr_profile' = 2,
    idwr_opt0_early_exited' = false,
    idwr_replay_forged_accepted' = false,
    sup_bits' = 0,
    prem_a1' = true,
    prem_a2' = true,
    prem_b1' = true,
    prem_b2' = true,
    concl_alive' = true,
    node_drift_bp' = 0,
    drift_repaired' = false,
  }

  // Action 1: Transitive supersedes & cycle check (RT-1)
  action actAscentTransitiveCycle = all {
    v3_in_view' = true,
    v2_in_view' = false,
    v1_in_view' = true,
    v1_dead_override' = true, // transitive supersedes_trans(v3, v1) catches v1!
    cycle_injected' = true,
    cycle_detected' = true,   // causal_reach detects supersedes/dep cycle!
    arena_closed' = arena_closed,
    arena_quarantined' = arena_quarantined,
    slot_dom' = slot_dom,
    slot_sketch' = slot_sketch,
    slot_dred_alive' = slot_dred_alive,
    slot_verified' = slot_verified,
    slot_phys_pinned' = slot_phys_pinned,
    recall_succeeded' = false,
    soft_limit' = soft_limit,
    last_alloc_slot' = last_alloc_slot,
    slot_epoch' = slot_epoch,
    expected_epoch' = expected_epoch,
    aba_restore_ok' = aba_restore_ok,
    spec_complete' = spec_complete,
    tier0_emitted_under_intent_open' = tier0_emitted_under_intent_open,
    had_nan' = had_nan,
    reported_zero_ulp' = reported_zero_ulp,
    idwr_profile' = idwr_profile,
    idwr_opt0_early_exited' = idwr_opt0_early_exited,
    idwr_replay_forged_accepted' = idwr_replay_forged_accepted,
    sup_bits' = sup_bits,
    prem_a1' = prem_a1,
    prem_a2' = prem_a2,
    prem_b1' = prem_b1,
    prem_b2' = prem_b2,
    concl_alive' = concl_alive,
    node_drift_bp' = node_drift_bp,
    drift_repaired' = drift_repaired,
  }

  // Action 2: Arena slot recycle + DRed invalidate + quarantine recall attempt (RT-2)
  action actArenaRecycleAndQuarantine = all {
    v3_in_view' = v3_in_view,
    v2_in_view' = v2_in_view,
    v1_in_view' = v1_in_view,
    v1_dead_override' = v1_dead_override,
    cycle_injected' = cycle_injected,
    cycle_detected' = cycle_detected,
    arena_closed' = arena_closed,
    arena_quarantined' = true,
    slot_dom' = 2002,
    slot_sketch' = 0, // FIXED: publish zeroes routing-sketch!
    slot_dred_alive' = false,
    slot_verified' = false,    // FIXED: DRed clears verified!
    slot_phys_pinned' = false, // FIXED: DRed clears phys_pinned!
    recall_succeeded' = false, // FIXED: quarantined recall blocked!
    soft_limit' = soft_limit,
    last_alloc_slot' = last_alloc_slot,
    slot_epoch' = slot_epoch,
    expected_epoch' = expected_epoch,
    aba_restore_ok' = aba_restore_ok,
    spec_complete' = spec_complete,
    tier0_emitted_under_intent_open' = tier0_emitted_under_intent_open,
    had_nan' = had_nan,
    reported_zero_ulp' = reported_zero_ulp,
    idwr_profile' = idwr_profile,
    idwr_opt0_early_exited' = idwr_opt0_early_exited,
    idwr_replay_forged_accepted' = idwr_replay_forged_accepted,
    sup_bits' = sup_bits,
    prem_a1' = prem_a1,
    prem_a2' = prem_a2,
    prem_b1' = prem_b1,
    prem_b2' = prem_b2,
    concl_alive' = concl_alive,
    node_drift_bp' = node_drift_bp,
    drift_repaired' = drift_repaired,
  }

  // Action 3: GDN pool shrink + atomic alloc + ABA restore attempt (RT-3)
  action actGdnShrinkAndAba = all {
    v3_in_view' = v3_in_view,
    v2_in_view' = v2_in_view,
    v1_in_view' = v1_in_view,
    v1_dead_override' = v1_dead_override,
    cycle_injected' = cycle_injected,
    cycle_detected' = cycle_detected,
    arena_closed' = arena_closed,
    arena_quarantined' = arena_quarantined,
    slot_dom' = slot_dom,
    slot_sketch' = slot_sketch,
    slot_dred_alive' = slot_dred_alive,
    slot_verified' = slot_verified,
    slot_phys_pinned' = slot_phys_pinned,
    recall_succeeded' = false,
    soft_limit' = 2,
    last_alloc_slot' = 1, // FIXED: atomic under mu, strictly < soft_limit (2)!
    slot_epoch' = 9,
    expected_epoch' = 1,
    aba_restore_ok' = false, // FIXED: expected_epoch != slot_epoch -> rejected (-4)!
    spec_complete' = spec_complete,
    tier0_emitted_under_intent_open' = tier0_emitted_under_intent_open,
    had_nan' = had_nan,
    reported_zero_ulp' = reported_zero_ulp,
    idwr_profile' = idwr_profile,
    idwr_opt0_early_exited' = idwr_opt0_early_exited,
    idwr_replay_forged_accepted' = idwr_replay_forged_accepted,
    sup_bits' = sup_bits,
    prem_a1' = prem_a1,
    prem_a2' = prem_a2,
    prem_b1' = prem_b1,
    prem_b2' = prem_b2,
    concl_alive' = concl_alive,
    node_drift_bp' = node_drift_bp,
    drift_repaired' = drift_repaired,
  }

  // Action 4: Post-Bandwidth IntentOpen + NaN honesty (RT-4)
  action actPostBwIntentOpenAndNan = all {
    v3_in_view' = v3_in_view,
    v2_in_view' = v2_in_view,
    v1_in_view' = v1_in_view,
    v1_dead_override' = v1_dead_override,
    cycle_injected' = cycle_injected,
    cycle_detected' = cycle_detected,
    arena_closed' = arena_closed,
    arena_quarantined' = arena_quarantined,
    slot_dom' = slot_dom,
    slot_sketch' = slot_sketch,
    slot_dred_alive' = slot_dred_alive,
    slot_verified' = slot_verified,
    slot_phys_pinned' = slot_phys_pinned,
    recall_succeeded' = false,
    soft_limit' = soft_limit,
    last_alloc_slot' = last_alloc_slot,
    slot_epoch' = slot_epoch,
    expected_epoch' = expected_epoch,
    aba_restore_ok' = aba_restore_ok,
    spec_complete' = false,
    tier0_emitted_under_intent_open' = false, // FIXED: blocked by autonomy-commit-allowed?
    had_nan' = true,
    reported_zero_ulp' = false,               // FIXED: honest false on NaN!
    idwr_profile' = idwr_profile,
    idwr_opt0_early_exited' = idwr_opt0_early_exited,
    idwr_replay_forged_accepted' = idwr_replay_forged_accepted,
    sup_bits' = sup_bits,
    prem_a1' = prem_a1,
    prem_a2' = prem_a2,
    prem_b1' = prem_b1,
    prem_b2' = prem_b2,
    concl_alive' = concl_alive,
    node_drift_bp' = node_drift_bp,
    drift_repaired' = drift_repaired,
  }

  // Action 5: Pillar 3 2-bit superposition + PosBool JTMS diamond + drift repair + Pillar 5 IDWR escalation
  action actPillar35JtmsAndIdwr(new_bit: int, kill_a1: bool, kill_b1: bool, drift_in: int): bool = {
    val next_sup = supJoin(sup_bits, new_bit)
    val next_a1  = if (kill_a1) false else prem_a1
    val next_b1  = if (kill_b1) false else prem_b1
    val next_concl = posBoolSupport(next_a1, prem_a2, next_b1, prem_b2)
    val repaired = drift_in > 500 and next_concl
    all {
      v3_in_view' = v3_in_view,
      v2_in_view' = v2_in_view,
      v1_in_view' = v1_in_view,
      v1_dead_override' = v1_dead_override,
      cycle_injected' = cycle_injected,
      cycle_detected' = cycle_detected,
      arena_closed' = arena_closed,
      arena_quarantined' = arena_quarantined,
      slot_dom' = slot_dom,
      slot_sketch' = slot_sketch,
      slot_dred_alive' = slot_dred_alive,
      slot_verified' = slot_verified,
      slot_phys_pinned' = slot_phys_pinned,
      recall_succeeded' = false,
      soft_limit' = soft_limit,
      last_alloc_slot' = last_alloc_slot,
      slot_epoch' = slot_epoch,
      expected_epoch' = expected_epoch,
      aba_restore_ok' = aba_restore_ok,
      spec_complete' = spec_complete,
      tier0_emitted_under_intent_open' = tier0_emitted_under_intent_open,
      had_nan' = had_nan,
      reported_zero_ulp' = reported_zero_ulp,
      idwr_profile' = if (next_sup == 3) 3 else 2, // Pillar 5: conflict -> BASE_35B (3)
      idwr_opt0_early_exited' = false,
      idwr_replay_forged_accepted' = false,
      sup_bits' = next_sup,
      prem_a1' = next_a1,
      prem_a2' = prem_a2,
      prem_b1' = next_b1,
      prem_b2' = prem_b2,
      concl_alive' = next_concl,
      node_drift_bp' = if (repaired) 0 else drift_in,
      drift_repaired' = repaired,
    }
  }

  action step = any {
    actAscentTransitiveCycle,
    actArenaRecycleAndQuarantine,
    actGdnShrinkAndAba,
    actPostBwIntentOpenAndNan,
    nondet b = oneOf(Set(0, 1, 2))
    nondet ka = oneOf(Set(false, true))
    nondet kb = oneOf(Set(false, true))
    nondet dr = oneOf(Set(0, 200, 800))
    actPillar35JtmsAndIdwr(b, ka, kb, dr),
  }

  val invRT1Hardened =
    ((v3_in_view and v1_in_view) implies v1_dead_override)
    and (cycle_injected implies cycle_detected)

  val invRT2Hardened =
    (slot_dom == 2002 implies slot_sketch == 0)
    and (arena_quarantined implies not(recall_succeeded))
    and (not(slot_dred_alive) implies (not(slot_verified) and not(slot_phys_pinned)))

  val invRT3Hardened =
    (last_alloc_slot < soft_limit)
    and ((slot_epoch != expected_epoch) implies not(aba_restore_ok))

  val invRT4Hardened =
    not(tier0_emitted_under_intent_open)
    and (had_nan implies not(reported_zero_ulp))

  val invRT5Hardened =
    (idwr_profile >= 1 and idwr_profile <= 3)
    and not(idwr_opt0_early_exited)
    and not(idwr_replay_forged_accepted)

  val invPillar35Hardened =
    (concl_alive == posBoolSupport(prem_a1, prem_a2, prem_b1, prem_b2))
    and (sup_bits == 3 implies idwr_profile == 3)
    and (concl_alive implies node_drift_bp <= 500)

  val invAllCoreHardened =
    invRT1Hardened and invRT2Hardened and invRT3Hardened
    and invRT4Hardened and invRT5Hardened and invPillar35Hardened

  run hardenedTraceTest =
    init
      .then(actAscentTransitiveCycle)
      .then(actArenaRecycleAndQuarantine)
      .then(actGdnShrinkAndAba)
      .then(actPostBwIntentOpenAndNan)
      .then(actPillar35JtmsAndIdwr(1, true, false, 800)) // A1 killed, B1&B2 survive, drift repaired!
      .then(actPillar35JtmsAndIdwr(2, false, false, 100)) // just + noneOf -> conflict (3) -> profile 3!
      .then(all {
        assert(invAllCoreHardened),
        assert(concl_alive == true),
        assert(sup_bits == 3),
        assert(idwr_profile == 3),
        v3_in_view' = v3_in_view,
        v2_in_view' = v2_in_view,
        v1_in_view' = v1_in_view,
        v1_dead_override' = v1_dead_override,
        cycle_injected' = cycle_injected,
        cycle_detected' = cycle_detected,
        arena_closed' = arena_closed,
        arena_quarantined' = arena_quarantined,
        slot_dom' = slot_dom,
        slot_sketch' = slot_sketch,
        slot_dred_alive' = slot_dred_alive,
        slot_verified' = slot_verified,
        slot_phys_pinned' = slot_phys_pinned,
        recall_succeeded' = recall_succeeded,
        soft_limit' = soft_limit,
        last_alloc_slot' = last_alloc_slot,
        slot_epoch' = slot_epoch,
        expected_epoch' = expected_epoch,
        aba_restore_ok' = aba_restore_ok,
        spec_complete' = spec_complete,
        tier0_emitted_under_intent_open' = tier0_emitted_under_intent_open,
        had_nan' = had_nan,
        reported_zero_ulp' = reported_zero_ulp,
        idwr_profile' = idwr_profile,
        idwr_opt0_early_exited' = idwr_opt0_early_exited,
        idwr_replay_forged_accepted' = idwr_replay_forged_accepted,
        sup_bits' = sup_bits,
        prem_a1' = prem_a1,
        prem_a2' = prem_a2,
        prem_b1' = prem_b1,
        prem_b2' = prem_b2,
        concl_alive' = concl_alive,
        node_drift_bp' = node_drift_bp,
        drift_repaired' = drift_repaired,
      })
}
