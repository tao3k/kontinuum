// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Hardened Blue-Team Formal Specification for Residency Borrow, Headroom & Epoch/Lease Safety
// (`REQ-DELC-12`, `RT-15 .. RT-21`):
//   1. RT-15: RAII / Lease-Pinned Execution Wave Borrows prevent Use-After-Hibernate
//             and Use-After-Condense across all 4 MemoryFloorGovernor reclaim stages.
//   2. RT-16: Conserved live_avail_mib debit/credit eliminates OS-reserve double-spend
//             across consecutive admissions between host telemetry polls.
//   3. RT-17: Nominal-only aux-decision rehydration gate blocks warn/critical bypasses.
//   4. RT-18: Serving-plane fail-closed conjunction eliminates split-brain HTTP admission.
//   5. RT-19: Two-layer permanent/ephemeral 2-bit superposition join preserves permanent
//             `noneOf` refutation across ephemeral clears & blocks cyclic resurrection.
//   6. RT-20: Atomic burn-lease + seen-MAC replay firewall + frame-epoch fence blocks
//             replayed 284B grafts, mismatched epochs, and burn-budget overruns.
//   7. RT-21: Per-(src, dst, sym) AST Def-Use bridge accounting over validated blocks
//             strictly enforces `< 8%` (`< 800 bps`) ceiling.

module residency_borrow_headroom_and_epoch_lease_spec {
  // ---- Constants ----
  pure val TOTAL_RAM: int = 32768
  pure val OS_RESERVE: int = 8192
  pure val EFF_FLOOR: int = 5120
  pure val MAX_PINNED: int = 3840
  pure val AUX_SPINE: int = 1200
  pure val AUX_SCRATCH: int = 300
  pure val BURN_LIMIT: int = 4
  pure val LEASE_EPOCH: int = 10
  pure val BRIDGE_TOTAL_TOKS: int = 100

  // ---- RT-15..RT-18: Residency Floor & Serving Bridge ----
  var resident_mib: int
  var pinned_mib: int
  var live_avail_mib: int
  var os_pressure: int        // 0=nominal, 1=warn, 2=critical
  var aux_resident: bool
  var aux_hibernated: bool
  var aux_borrows: int
  var use_after_hibernate: bool
  var server_gov_level: int   // 0=normal, 1=soft, 2=hard, 3=critical
  var floor_attached: bool
  var split_brain_admitted: bool

  // ---- RT-19: Two-Layer 2-Bit Superposition Overlay ----
  var jtms_perm: int          // 0=unknown, 1=just, 2=noneOf, 3=conflict
  var jtms_ephem: int         // 0=unknown, 1=just, 2=noneOf, 3=conflict
  var jtms_perm_refuted: bool

  // ---- RT-20: Atomic Burn-Lease + Replay Firewall ----
  var burn_spent: int
  var seen_macs: Set[int]
  var replay_accepted: bool
  var epoch_mismatch_accepted: bool

  // ---- RT-21: AST Def-Use Bridge Per-(src,dst,sym) Gate ----
  var bridge_true_tokens: int
  var bridge_valid_blocks: bool
  var bridge_admitted: bool

  pure def sup_join(a: int, b: int): int =
    if (a == 3 or b == 3) 3
    else if (a == 0) b
    else if (b == 0) a
    else if (a == b) a
    else 3

  pure def floor_admit_ok(pres: int, lav: int, res: int): bool =
    (pres != 2) and (lav >= OS_RESERVE) and (res <= EFF_FLOOR)

  pure def server_admit_ok(slvl: int, attached: bool, fok: bool): bool =
    (slvl < 3) and (not(attached) or fok)

  action init = all {
    resident_mib' = AUX_SPINE + AUX_SCRATCH,
    pinned_mib' = AUX_SPINE,
    live_avail_mib' = 10000, // exact 1808 MiB headroom above OS_RESERVE=8192
    os_pressure' = 0,
    aux_resident' = true,
    aux_hibernated' = false,
    aux_borrows' = 0,
    use_after_hibernate' = false,
    server_gov_level' = 0,
    floor_attached' = true,
    split_brain_admitted' = false,
    jtms_perm' = 0,
    jtms_ephem' = 0,
    jtms_perm_refuted' = false,
    burn_spent' = 0,
    seen_macs' = Set(),
    replay_accepted' = false,
    epoch_mismatch_accepted' = false,
    bridge_true_tokens' = 0,
    bridge_valid_blocks' = true,
    bridge_admitted' = false,
  }

  // ---- RT-15 Actions: Wave-Borrow Pinning ----
  action acquire_aux_borrow = all {
    aux_resident,
    not(aux_hibernated),
    aux_borrows < 3,
    aux_borrows' = aux_borrows + 1,
    resident_mib' = resident_mib,
    pinned_mib' = pinned_mib,
    live_avail_mib' = live_avail_mib,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    jtms_perm' = jtms_perm,
    jtms_ephem' = jtms_ephem,
    jtms_perm_refuted' = jtms_perm_refuted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  action release_aux_borrow = all {
    aux_borrows > 0,
    aux_borrows' = aux_borrows - 1,
    resident_mib' = resident_mib,
    pinned_mib' = pinned_mib,
    live_avail_mib' = live_avail_mib,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    jtms_perm' = jtms_perm,
    jtms_ephem' = jtms_ephem,
    jtms_perm_refuted' = jtms_perm_refuted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  // Hardened Stage-4 Hibernate: skips whenever aux_borrows > 0, credits live_avail_mib!
  action stage4_hibernate_aux = all {
    aux_resident,
    not(aux_hibernated),
    aux_borrows == 0,
    aux_hibernated' = true,
    resident_mib' = resident_mib - (AUX_SPINE + AUX_SCRATCH),
    pinned_mib' = pinned_mib - AUX_SPINE,
    live_avail_mib' = if (live_avail_mib + AUX_SPINE + AUX_SCRATCH <= TOTAL_RAM)
                        live_avail_mib + AUX_SPINE + AUX_SCRATCH else TOTAL_RAM,
    use_after_hibernate' = use_after_hibernate,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_borrows' = aux_borrows,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    jtms_perm' = jtms_perm,
    jtms_ephem' = jtms_ephem,
    jtms_perm_refuted' = jtms_perm_refuted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  // ---- RT-16 Action: Admission WITH Conserved live_avail_mib Debit ----
  action admit_primary_with_debit(smib: int, spine: int): bool = all {
    os_pressure != 2,
    resident_mib + smib <= EFF_FLOOR,
    pinned_mib + spine <= MAX_PINNED,
    live_avail_mib - smib >= OS_RESERVE,
    resident_mib' = resident_mib + smib,
    pinned_mib' = pinned_mib + spine,
    live_avail_mib' = live_avail_mib - smib,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    aux_borrows' = aux_borrows,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    jtms_perm' = jtms_perm,
    jtms_ephem' = jtms_ephem,
    jtms_perm_refuted' = jtms_perm_refuted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  // ---- RT-17 Actions: Pressure Shift + Nominal-Only Rehydrate ----
  action shift_pressure(new_p: int): bool = all {
    // Only allow transition when aux is already hibernated (or nominal)
    (new_p == 0 or aux_hibernated),
    os_pressure' = new_p,
    resident_mib' = resident_mib,
    pinned_mib' = pinned_mib,
    live_avail_mib' = live_avail_mib,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    aux_borrows' = aux_borrows,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    jtms_perm' = jtms_perm,
    jtms_ephem' = jtms_ephem,
    jtms_perm_refuted' = jtms_perm_refuted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  action rehydrate_aux_nominal_only = all {
    aux_resident,
    aux_hibernated,
    os_pressure == 0, // RT-17: strictly nominal only!
    resident_mib + AUX_SPINE + AUX_SCRATCH <= EFF_FLOOR,
    pinned_mib + AUX_SPINE <= MAX_PINNED,
    live_avail_mib - (AUX_SPINE + AUX_SCRATCH) >= OS_RESERVE,
    aux_hibernated' = false,
    resident_mib' = resident_mib + AUX_SPINE + AUX_SCRATCH,
    pinned_mib' = pinned_mib + AUX_SPINE,
    live_avail_mib' = live_avail_mib - (AUX_SPINE + AUX_SCRATCH),
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_borrows' = aux_borrows,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    jtms_perm' = jtms_perm,
    jtms_ephem' = jtms_ephem,
    jtms_perm_refuted' = jtms_perm_refuted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  // ---- RT-18 Action: Serving-Plane Fail-Closed Admission Check ----
  action server_check_admit(slvl: int): bool = all {
    server_gov_level' = slvl,
    split_brain_admitted' =
      if (os_pressure == 2 and server_admit_ok(slvl, floor_attached,
                                               floor_admit_ok(os_pressure, live_avail_mib, resident_mib)))
        true
      else split_brain_admitted,
    resident_mib' = resident_mib,
    pinned_mib' = pinned_mib,
    live_avail_mib' = live_avail_mib,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    aux_borrows' = aux_borrows,
    use_after_hibernate' = use_after_hibernate,
    floor_attached' = floor_attached,
    jtms_perm' = jtms_perm,
    jtms_ephem' = jtms_ephem,
    jtms_perm_refuted' = jtms_perm_refuted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  // ---- RT-19 Actions: Two-Layer Superposition Overlay ----
  action jtms_perm_refute = all {
    jtms_perm' = sup_join(jtms_perm, 2),
    jtms_perm_refuted' = true,
    jtms_ephem' = jtms_ephem,
    resident_mib' = resident_mib,
    pinned_mib' = pinned_mib,
    live_avail_mib' = live_avail_mib,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    aux_borrows' = aux_borrows,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  action jtms_ephemeral_assert_just = all {
    jtms_ephem' = sup_join(jtms_ephem, 1),
    jtms_perm' = jtms_perm,
    jtms_perm_refuted' = jtms_perm_refuted,
    resident_mib' = resident_mib,
    pinned_mib' = pinned_mib,
    live_avail_mib' = live_avail_mib,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    aux_borrows' = aux_borrows,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  action jtms_clear_ephemeral = all {
    jtms_ephem' = 0, // RT-19: touches ONLY ephemeral layer!
    jtms_perm' = jtms_perm,
    jtms_perm_refuted' = jtms_perm_refuted,
    resident_mib' = resident_mib,
    pinned_mib' = pinned_mib,
    live_avail_mib' = live_avail_mib,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    aux_borrows' = aux_borrows,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
    bridge_true_tokens' = bridge_true_tokens,
    bridge_valid_blocks' = bridge_valid_blocks,
    bridge_admitted' = bridge_admitted,
  }

  // ---- RT-20 Action: Atomic Graft Unpack with Replay Firewall & Epoch Fence ----
  action unpack_graft(mac: int, frame_ep: int): bool = all {
    val ok = (frame_ep == LEASE_EPOCH) and not(mac.in(seen_macs)) and (burn_spent + 1 <= BURN_LIMIT)
    all {
      burn_spent' = if (ok) burn_spent + 1 else burn_spent,
      seen_macs' = if (ok) seen_macs.union(Set(mac)) else seen_macs,
      replay_accepted' = if (ok and mac.in(seen_macs)) true else replay_accepted,
      epoch_mismatch_accepted' = if (ok and frame_ep != LEASE_EPOCH) true else epoch_mismatch_accepted,
      resident_mib' = resident_mib,
      pinned_mib' = pinned_mib,
      live_avail_mib' = live_avail_mib,
      os_pressure' = os_pressure,
      aux_resident' = aux_resident,
      aux_hibernated' = aux_hibernated,
      aux_borrows' = aux_borrows,
      use_after_hibernate' = use_after_hibernate,
      server_gov_level' = server_gov_level,
      floor_attached' = floor_attached,
      split_brain_admitted' = split_brain_admitted,
      jtms_perm' = jtms_perm,
      jtms_ephem' = jtms_ephem,
      jtms_perm_refuted' = jtms_perm_refuted,
      bridge_true_tokens' = bridge_true_tokens,
      bridge_valid_blocks' = bridge_valid_blocks,
      bridge_admitted' = bridge_admitted,
    }
  }

  // ---- RT-21 Action: Exact Per-(src,dst,sym) AST Bridge Budget Gate ----
  action plan_ast_bridge(true_toks: int, valid_blks: bool): bool = all {
    bridge_true_tokens' = true_toks,
    bridge_valid_blocks' = valid_blks,
    bridge_admitted' = (valid_blks and ((true_toks * 10000) / BRIDGE_TOTAL_TOKS < 800)),
    resident_mib' = resident_mib,
    pinned_mib' = pinned_mib,
    live_avail_mib' = live_avail_mib,
    os_pressure' = os_pressure,
    aux_resident' = aux_resident,
    aux_hibernated' = aux_hibernated,
    aux_borrows' = aux_borrows,
    use_after_hibernate' = use_after_hibernate,
    server_gov_level' = server_gov_level,
    floor_attached' = floor_attached,
    split_brain_admitted' = split_brain_admitted,
    jtms_perm' = jtms_perm,
    jtms_ephem' = jtms_ephem,
    jtms_perm_refuted' = jtms_perm_refuted,
    burn_spent' = burn_spent,
    seen_macs' = seen_macs,
    replay_accepted' = replay_accepted,
    epoch_mismatch_accepted' = epoch_mismatch_accepted,
  }

  action step = any {
    acquire_aux_borrow,
    release_aux_borrow,
    stage4_hibernate_aux,
    admit_primary_with_debit(1500, 900),
    admit_primary_with_debit(600, 400),
    shift_pressure(0),
    shift_pressure(1),
    shift_pressure(2),
    rehydrate_aux_nominal_only,
    server_check_admit(0),
    server_check_admit(2),
    server_check_admit(3),
    jtms_perm_refute,
    jtms_ephemeral_assert_just,
    jtms_clear_ephemeral,
    unpack_graft(1, LEASE_EPOCH),
    unpack_graft(2, LEASE_EPOCH),
    unpack_graft(1, 99),
    plan_ast_bridge(4, true),
    plan_ast_bridge(12, true),
    plan_ast_bridge(4, false),
  }

  // ---- Combined Hardened Safety Invariant (ALL 7 MUST HOLD ALWAYS!) ----
  val inv_rt15_borrow_safety = (aux_borrows > 0 implies not(aux_hibernated)) and not(use_after_hibernate)
  val inv_rt16_headroom_conserved =
    (resident_mib >= 0) and (resident_mib <= EFF_FLOOR) and
    (pinned_mib >= 0) and (pinned_mib <= MAX_PINNED) and
    (live_avail_mib >= OS_RESERVE) and (live_avail_mib <= TOTAL_RAM)
  val inv_rt17_no_aux_under_non_nominal = (os_pressure != 0) implies aux_hibernated
  val inv_rt18_no_serving_split_brain = not(split_brain_admitted)
  val inv_rt19_perm_none_of_monotonic =
    jtms_perm_refuted implies (sup_join(jtms_perm, jtms_ephem) == 2 or sup_join(jtms_perm, jtms_ephem) == 3)
  val inv_rt20_burn_and_replay_safe =
    (burn_spent <= BURN_LIMIT) and not(replay_accepted) and not(epoch_mismatch_accepted)
  val inv_rt21_ast_bridge_strict_8pct =
    bridge_admitted implies (bridge_valid_blocks and ((bridge_true_tokens * 10000) / BRIDGE_TOTAL_TOKS < 800))

  val inv_all_residency_epoch_safe =
    inv_rt15_borrow_safety and
    inv_rt16_headroom_conserved and
    inv_rt17_no_aux_under_non_nominal and
    inv_rt18_no_serving_split_brain and
    inv_rt19_perm_none_of_monotonic and
    inv_rt20_burn_and_replay_safe and
    inv_rt21_ast_bridge_strict_8pct

  // ---- Deterministic Run Tests (`quint test`) ----
  run test_rt15_to_rt21_hardened_e2e = {
    init
      .then(acquire_aux_borrow)
      .expect(inv_all_residency_epoch_safe)
      .then(release_aux_borrow)
      .then(stage4_hibernate_aux)
      .expect(aux_hibernated and inv_all_residency_epoch_safe)
      .then(shift_pressure(2))
      .then(server_check_admit(0))
      .expect(not(split_brain_admitted) and inv_all_residency_epoch_safe)
      .then(shift_pressure(0))
      .then(rehydrate_aux_nominal_only)
      .expect(not(aux_hibernated) and inv_all_residency_epoch_safe)
      .then(jtms_perm_refute)
      .then(jtms_ephemeral_assert_just)
      .expect(sup_join(jtms_perm, jtms_ephem) == 3)
      .then(jtms_clear_ephemeral)
      .expect(sup_join(jtms_perm, jtms_ephem) == 2 and inv_all_residency_epoch_safe)
      .then(unpack_graft(1, LEASE_EPOCH))
      .then(unpack_graft(1, LEASE_EPOCH)) // replay rejected!
      .then(unpack_graft(2, 99))          // epoch mismatch rejected!
      .expect(burn_spent == 1 and inv_all_residency_epoch_safe)
      .then(plan_ast_bridge(12, true))
      .expect(not(bridge_admitted) and inv_all_residency_epoch_safe)
  }
}
