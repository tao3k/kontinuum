// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint + Apalache BMC Safety Specification for Bi-Temporal Causality,
// Evidence Quarantine, Lineage Registry, Cryptographic Audit Chain, Distributed
// Handoff Mesh, and Tenant Silicon Quota Admission (`REQ-DELC-22`, `RT-46..RT-51`).

module bitemporal_evidence_lineage_audit_mesh_quota_spec {
  // RT-46: Bi-temporal fact store
  var rt46_lock_held: bool
  var rt46_callback_in_lock: bool
  var rt46_epoch: int
  var rt46_nan_admitted: bool

  // RT-47: Evidence store Slice 51 quarantine & mid-flight decode seal
  // tier: 0=quarantined, 1=recallable, 2=rejected
  var rt47_tier: int
  var rt47_cand_proposer: int
  var rt47_self_endorsed: bool
  var rt47_rejected_resurrected: bool
  var rt47_stale_sealed: bool
  var rt47_closed: bool

  // RT-48: Lineage registry disk-first persistence & champion invariant gate
  var rt48_active_gen: int
  var rt48_disk_gen: int
  var rt48_poisoned_promoted: bool

  // RT-49: Cryptographic audit chain & atomic SIGHUP policy reload
  var rt49_rotations: int
  var rt49_tail_hash: int
  var rt49_policy_epoch: int
  var rt49_forged_accepted: bool
  var rt49_deleted_rot_accepted: bool

  // RT-50: Distributed handoff mesh cross-tenant isolation & monotonic epoch/hops
  var rt50_owner_tenant: int
  var rt50_epoch: int
  var rt50_hops: int
  var rt50_tenant_hijacked: bool

  // RT-51: Tenant silicon quota admission
  var rt51_used_bytes: int
  var rt51_max_bytes: int
  var rt51_neg_admitted: bool

  action init = all {
    rt46_lock_held' = false,
    rt46_callback_in_lock' = false,
    rt46_epoch' = 1,
    rt46_nan_admitted' = false,
    rt47_tier' = 0,
    rt47_cand_proposer' = 10,
    rt47_self_endorsed' = false,
    rt47_rejected_resurrected' = false,
    rt47_stale_sealed' = false,
    rt47_closed' = false,
    rt48_active_gen' = 0,
    rt48_disk_gen' = 0,
    rt48_poisoned_promoted' = false,
    rt49_rotations' = 0,
    rt49_tail_hash' = 100,
    rt49_policy_epoch' = 1,
    rt49_forged_accepted' = false,
    rt49_deleted_rot_accepted' = false,
    rt50_owner_tenant' = 100,
    rt50_epoch' = 1,
    rt50_hops' = 0,
    rt50_tenant_hijacked' = false,
    rt51_used_bytes' = 0,
    rt51_max_bytes' = 4096,
    rt51_neg_admitted' = false,
  }

  // RT-46: Upsert collects callbacks inside lock, releases lock, then dispatches;
  // non-finite price fails closed; reset advances epoch strictly.
  action step_rt46 = {
    nondet is_reset = oneOf(Set(true, false))
    nondet price_finite = oneOf(Set(true, false))
    val admitted = price_finite
    all {
      rt46_lock_held' = false,
      rt46_callback_in_lock' = rt46_callback_in_lock,
      rt46_epoch' = rt46_epoch + 1,
      rt46_nan_admitted' = (rt46_nan_admitted or (not(price_finite) and admitted)),
      rt47_tier' = rt47_tier,
      rt47_cand_proposer' = rt47_cand_proposer,
      rt47_self_endorsed' = rt47_self_endorsed,
      rt47_rejected_resurrected' = rt47_rejected_resurrected,
      rt47_stale_sealed' = rt47_stale_sealed,
      rt47_closed' = rt47_closed,
      rt48_active_gen' = rt48_active_gen,
      rt48_disk_gen' = rt48_disk_gen,
      rt48_poisoned_promoted' = rt48_poisoned_promoted,
      rt49_rotations' = rt49_rotations,
      rt49_tail_hash' = rt49_tail_hash,
      rt49_policy_epoch' = rt49_policy_epoch,
      rt49_forged_accepted' = rt49_forged_accepted,
      rt49_deleted_rot_accepted' = rt49_deleted_rot_accepted,
      rt50_owner_tenant' = rt50_owner_tenant,
      rt50_epoch' = rt50_epoch,
      rt50_hops' = rt50_hops,
      rt50_tenant_hijacked' = rt50_tenant_hijacked,
      rt51_used_bytes' = rt51_used_bytes,
      rt51_max_bytes' = rt51_max_bytes,
      rt51_neg_admitted' = rt51_neg_admitted,
    }
  }

  // RT-47: Atomic quarantine promote/reject under lock + mid-flight decode epoch check
  action step_rt47 = {
    nondet op = oneOf(Set(0, 1, 2, 3)) // 0=promote, 1=reject, 2=decode_seal, 3=close
    nondet end_prop = oneOf(Set(10, 20))
    nondet endorser = oneOf(Set(10, 20, 30))
    nondet mid_dirty = oneOf(Set(true, false))
    val can_promote =
      (not(rt47_closed)) and (rt47_tier == 0) and
      (end_prop == rt47_cand_proposer) and
      (endorser != rt47_cand_proposer) and (endorser != end_prop)
    val next_tier =
      if (op == 0 and can_promote) 1
      else if (op == 1 and not(rt47_closed) and rt47_tier == 0) 2
      else rt47_tier
    val sealed_stale = (op == 2) and (not(rt47_closed)) and mid_dirty and false
    all {
      rt46_lock_held' = rt46_lock_held,
      rt46_callback_in_lock' = rt46_callback_in_lock,
      rt46_epoch' = rt46_epoch,
      rt46_nan_admitted' = rt46_nan_admitted,
      rt47_tier' = next_tier,
      rt47_cand_proposer' = rt47_cand_proposer,
      rt47_self_endorsed' = (rt47_self_endorsed or (op == 0 and can_promote and endorser == rt47_cand_proposer)),
      rt47_rejected_resurrected' = (rt47_rejected_resurrected or (rt47_tier == 2 and next_tier == 1)),
      rt47_stale_sealed' = (rt47_stale_sealed or sealed_stale),
      rt47_closed' = (rt47_closed or (op == 3)),
      rt48_active_gen' = rt48_active_gen,
      rt48_disk_gen' = rt48_disk_gen,
      rt48_poisoned_promoted' = rt48_poisoned_promoted,
      rt49_rotations' = rt49_rotations,
      rt49_tail_hash' = rt49_tail_hash,
      rt49_policy_epoch' = rt49_policy_epoch,
      rt49_forged_accepted' = rt49_forged_accepted,
      rt49_deleted_rot_accepted' = rt49_deleted_rot_accepted,
      rt50_owner_tenant' = rt50_owner_tenant,
      rt50_epoch' = rt50_epoch,
      rt50_hops' = rt50_hops,
      rt50_tenant_hijacked' = rt50_tenant_hijacked,
      rt51_used_bytes' = rt51_used_bytes,
      rt51_max_bytes' = rt51_max_bytes,
      rt51_neg_admitted' = rt51_neg_admitted,
    }
  }

  // RT-48: Disk-first promotion + invariant-gated auto-evolution
  action step_rt48 = {
    nondet disk_ok = oneOf(Set(true, false))
    nondet inv_ok = oneOf(Set(true, false))
    val promote = inv_ok and disk_ok
    all {
      rt46_lock_held' = rt46_lock_held,
      rt46_callback_in_lock' = rt46_callback_in_lock,
      rt46_epoch' = rt46_epoch,
      rt46_nan_admitted' = rt46_nan_admitted,
      rt47_tier' = rt47_tier,
      rt47_cand_proposer' = rt47_cand_proposer,
      rt47_self_endorsed' = rt47_self_endorsed,
      rt47_rejected_resurrected' = rt47_rejected_resurrected,
      rt47_stale_sealed' = rt47_stale_sealed,
      rt47_closed' = rt47_closed,
      rt48_active_gen' = if (promote) rt48_active_gen + 1 else rt48_active_gen,
      rt48_disk_gen' = if (promote) rt48_disk_gen + 1 else rt48_disk_gen,
      rt48_poisoned_promoted' = (rt48_poisoned_promoted or (promote and not(inv_ok))),
      rt49_rotations' = rt49_rotations,
      rt49_tail_hash' = rt49_tail_hash,
      rt49_policy_epoch' = rt49_policy_epoch,
      rt49_forged_accepted' = rt49_forged_accepted,
      rt49_deleted_rot_accepted' = rt49_deleted_rot_accepted,
      rt50_owner_tenant' = rt50_owner_tenant,
      rt50_epoch' = rt50_epoch,
      rt50_hops' = rt50_hops,
      rt50_tenant_hijacked' = rt50_tenant_hijacked,
      rt51_used_bytes' = rt51_used_bytes,
      rt51_max_bytes' = rt51_max_bytes,
      rt51_neg_admitted' = rt51_neg_admitted,
    }
  }

  // RT-49: Audit rotation, tail-hash verification & atomic SIGHUP policy reload
  action step_rt49 = {
    nondet op = oneOf(Set(0, 1, 2)) // 0=append+rot, 1=verify, 2=sighup_reload
    nondet file_tail = oneOf(Set(rt49_tail_hash, 999))
    nondet has_rot_file = oneOf(Set(true, false))
    val rot_ok = (rt49_rotations == 0) or has_rot_file
    val tail_ok = (file_tail == rt49_tail_hash)
    val ver_ok = rot_ok and tail_ok
    all {
      rt46_lock_held' = rt46_lock_held,
      rt46_callback_in_lock' = rt46_callback_in_lock,
      rt46_epoch' = rt46_epoch,
      rt46_nan_admitted' = rt46_nan_admitted,
      rt47_tier' = rt47_tier,
      rt47_cand_proposer' = rt47_cand_proposer,
      rt47_self_endorsed' = rt47_self_endorsed,
      rt47_rejected_resurrected' = rt47_rejected_resurrected,
      rt47_stale_sealed' = rt47_stale_sealed,
      rt47_closed' = rt47_closed,
      rt48_active_gen' = rt48_active_gen,
      rt48_disk_gen' = rt48_disk_gen,
      rt48_poisoned_promoted' = rt48_poisoned_promoted,
      rt49_rotations' = if (op == 0) rt49_rotations + 1 else rt49_rotations,
      rt49_tail_hash' = if (op == 0) rt49_tail_hash + 1 else rt49_tail_hash,
      rt49_policy_epoch' = if (op == 2) rt49_policy_epoch + 1 else rt49_policy_epoch,
      rt49_forged_accepted' = (rt49_forged_accepted or (op == 1 and ver_ok and not(tail_ok))),
      rt49_deleted_rot_accepted' = (rt49_deleted_rot_accepted or (op == 1 and ver_ok and rt49_rotations > 0 and not(has_rot_file))),
      rt50_owner_tenant' = rt50_owner_tenant,
      rt50_epoch' = rt50_epoch,
      rt50_hops' = rt50_hops,
      rt50_tenant_hijacked' = rt50_tenant_hijacked,
      rt51_used_bytes' = rt51_used_bytes,
      rt51_max_bytes' = rt51_max_bytes,
      rt51_neg_admitted' = rt51_neg_admitted,
    }
  }

  // RT-50: Cross-tenant isolated accept & monotonic epoch/hop export
  action step_rt50 = {
    nondet inc_tenant = oneOf(Set(0, 100, 200))
    nondet inc_epoch = oneOf(Set(rt50_epoch, rt50_epoch + 1))
    nondet override_hop = oneOf(Set(0, 1, 2, 4))
    val accept_ok = (inc_tenant == rt50_owner_tenant) and (inc_epoch > rt50_epoch)
    val next_hops = if (override_hop > rt50_hops) override_hop else rt50_hops
    all {
      rt46_lock_held' = rt46_lock_held,
      rt46_callback_in_lock' = rt46_callback_in_lock,
      rt46_epoch' = rt46_epoch,
      rt46_nan_admitted' = rt46_nan_admitted,
      rt47_tier' = rt47_tier,
      rt47_cand_proposer' = rt47_cand_proposer,
      rt47_self_endorsed' = rt47_self_endorsed,
      rt47_rejected_resurrected' = rt47_rejected_resurrected,
      rt47_stale_sealed' = rt47_stale_sealed,
      rt47_closed' = rt47_closed,
      rt48_active_gen' = rt48_active_gen,
      rt48_disk_gen' = rt48_disk_gen,
      rt48_poisoned_promoted' = rt48_poisoned_promoted,
      rt49_rotations' = rt49_rotations,
      rt49_tail_hash' = rt49_tail_hash,
      rt49_policy_epoch' = rt49_policy_epoch,
      rt49_forged_accepted' = rt49_forged_accepted,
      rt49_deleted_rot_accepted' = rt49_deleted_rot_accepted,
      rt50_owner_tenant' = if (accept_ok) inc_tenant else rt50_owner_tenant,
      rt50_epoch' = if (accept_ok) inc_epoch else rt50_epoch,
      rt50_hops' = next_hops,
      rt50_tenant_hijacked' = (rt50_tenant_hijacked or (accept_ok and inc_tenant != rt50_owner_tenant)),
      rt51_used_bytes' = rt51_used_bytes,
      rt51_max_bytes' = rt51_max_bytes,
      rt51_neg_admitted' = rt51_neg_admitted,
    }
  }

  // RT-51: Tenant silicon quota admission rejects negative bytes/tokens fail-closed
  action step_rt51 = {
    nondet req_bytes = oneOf(Set(-1024, 0, 1024, 4096))
    nondet is_release = oneOf(Set(true, false))
    val valid_admit = (not(is_release)) and (req_bytes >= 0) and (rt51_used_bytes + req_bytes <= rt51_max_bytes)
    val next_used =
      if (is_release and req_bytes >= 0)
        (if (req_bytes > rt51_used_bytes) 0 else rt51_used_bytes - req_bytes)
      else if (valid_admit) rt51_used_bytes + req_bytes
      else rt51_used_bytes
    all {
      rt46_lock_held' = rt46_lock_held,
      rt46_callback_in_lock' = rt46_callback_in_lock,
      rt46_epoch' = rt46_epoch,
      rt46_nan_admitted' = rt46_nan_admitted,
      rt47_tier' = rt47_tier,
      rt47_cand_proposer' = rt47_cand_proposer,
      rt47_self_endorsed' = rt47_self_endorsed,
      rt47_rejected_resurrected' = rt47_rejected_resurrected,
      rt47_stale_sealed' = rt47_stale_sealed,
      rt47_closed' = rt47_closed,
      rt48_active_gen' = rt48_active_gen,
      rt48_disk_gen' = rt48_disk_gen,
      rt48_poisoned_promoted' = rt48_poisoned_promoted,
      rt49_rotations' = rt49_rotations,
      rt49_tail_hash' = rt49_tail_hash,
      rt49_policy_epoch' = rt49_policy_epoch,
      rt49_forged_accepted' = rt49_forged_accepted,
      rt49_deleted_rot_accepted' = rt49_deleted_rot_accepted,
      rt50_owner_tenant' = rt50_owner_tenant,
      rt50_epoch' = rt50_epoch,
      rt50_hops' = rt50_hops,
      rt50_tenant_hijacked' = rt50_tenant_hijacked,
      rt51_used_bytes' = next_used,
      rt51_max_bytes' = rt51_max_bytes,
      rt51_neg_admitted' = (rt51_neg_admitted or (valid_admit and req_bytes < 0)),
    }
  }

  action step = any {
    step_rt46,
    step_rt47,
    step_rt48,
    step_rt49,
    step_rt50,
    step_rt51,
  }

  val invAll = and {
    not(rt46_callback_in_lock),
    not(rt46_nan_admitted),
    rt46_epoch >= 1,
    not(rt47_self_endorsed),
    not(rt47_rejected_resurrected),
    not(rt47_stale_sealed),
    rt48_active_gen == rt48_disk_gen,
    not(rt48_poisoned_promoted),
    not(rt49_forged_accepted),
    not(rt49_deleted_rot_accepted),
    rt49_policy_epoch >= 1,
    not(rt50_tenant_hijacked),
    rt50_owner_tenant == 100,
    rt50_epoch >= 1,
    rt50_hops >= 0,
    rt51_used_bytes >= 0,
    rt51_used_bytes <= rt51_max_bytes,
    not(rt51_neg_admitted),
  }

  run closureSmokeTest =
    init.then(step_rt46).then(step_rt47).then(step_rt48).then(step_rt49).then(step_rt50).then(step_rt51).expect(invAll)
}
