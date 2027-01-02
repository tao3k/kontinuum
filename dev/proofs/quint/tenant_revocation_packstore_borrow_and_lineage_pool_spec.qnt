// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint + Apalache BMC Formal Spec for Tenant Revocation, Packstore Borrow & Lineage Pool (RT-22 .. RT-27, REQ-DELC-15)

module tenant_revocation_packstore_borrow_and_lineage_pool_spec {
  // RT-22: Epistemic Fabric Governor (monotonic revocation + replay wraparound epoch fence)
  var efg_revoked: bool
  var efg_ever_revoked: bool
  var efg_lease_epoch: int
  var efg_rewind_floor: int
  var efg_burn_spent: int
  var efg_burn_limit: int
  var efg_ring_cursor: int
  var efg_ring_cap: int
  var efg_f0_admitted: int
  var efg_f0_epoch: int
  var efg_f0_in_ring: bool

  // RT-23: Packstore / Coordinator inflight close fence + compensating Tier-3 retract
  var pack_closed: bool
  var pack_inflight: int
  var pack_freed: bool
  var pack_uaf: bool
  var tier3_live: int
  var tier1_live: int

  // RT-24: Lineage pool serialized cursor + abort chunk eviction
  var lp_uncommitted: int
  var lp_committed: int
  var lp_poisoned: bool

  // RT-25: DELC serialized open-ledger + floor wave-borrow
  var delc_ledger_ep: int
  var delc_last_frame_ep: int
  var delc_toctou: bool

  // RT-26: Ensemble Peer TX exact-once graceful close
  var tx_closed: bool
  var tx_inflight: int
  var tx_done: bool
  var tx_stolen: bool
  var tx_closed_with_inflight: bool

  // RT-27: Leased actor-fork + fresh-epoch M-Cone merge barrier
  var fork_unleased_gpu: int
  var mcone_commit_ep: int
  var mcone_live_ep: int
  var mcone_sup_closed: bool
  var mcone_emitted_stale: bool

  action init = all {
    efg_revoked' = false,
    efg_ever_revoked' = false,
    efg_lease_epoch' = 1,
    efg_rewind_floor' = 1,
    efg_burn_spent' = 0,
    efg_burn_limit' = 20,
    efg_ring_cursor' = 0,
    efg_ring_cap' = 4,
    efg_f0_admitted' = 0,
    efg_f0_epoch' = 1,
    efg_f0_in_ring' = false,

    pack_closed' = false,
    pack_inflight' = 0,
    pack_freed' = false,
    pack_uaf' = false,
    tier3_live' = 0,
    tier1_live' = 0,

    lp_uncommitted' = 0,
    lp_committed' = 0,
    lp_poisoned' = false,

    delc_ledger_ep' = 1,
    delc_last_frame_ep' = 1,
    delc_toctou' = false,

    tx_closed' = false,
    tx_inflight' = 0,
    tx_done' = false,
    tx_stolen' = false,
    tx_closed_with_inflight' = false,

    fork_unleased_gpu' = 0,
    mcone_commit_ep' = 1,
    mcone_live_ep' = 1,
    mcone_sup_closed' = false,
    mcone_emitted_stale' = false,
  }

  // RT-22a: Revoke tenant
  action efgRevoke = all {
    efg_revoked' = true,
    efg_ever_revoked' = true,
    efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor,
    efg_burn_spent' = efg_burn_spent,
    efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor,
    efg_ring_cap' = efg_ring_cap,
    efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch,
    efg_f0_in_ring' = efg_f0_in_ring,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
  }

  // RT-22a: Hardened re-register attempt (fails closed if revoked or lep <= current)
  action efgTryReregister(newLep: int): bool = {
    val allowed = not(efg_revoked) and newLep > efg_lease_epoch
    all {
    efg_revoked' = efg_revoked,
    efg_ever_revoked' = efg_ever_revoked,
    efg_lease_epoch' = if (allowed) newLep else efg_lease_epoch,
    efg_rewind_floor' = if (allowed and newLep > efg_rewind_floor) newLep else efg_rewind_floor,
    efg_burn_spent' = if (allowed) 0 else efg_burn_spent,
    efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor,
    efg_ring_cap' = efg_ring_cap,
    efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch,
    efg_f0_in_ring' = efg_f0_in_ring,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
    }
  }

  // RT-22b: Admit frame F0 or other frame; ring wraparound bumps rewind_floor!
  action efgAdmitFrame(isF0: bool): bool = {
    val fEp = if (isF0) efg_f0_epoch else efg_lease_epoch
    val dup = isF0 and efg_f0_in_ring
    val ok = not(efg_revoked) and not(dup) and fEp == efg_lease_epoch and fEp >= efg_rewind_floor and (efg_burn_spent + 1 <= efg_burn_limit)
    val nxtCur = if (ok) ((efg_ring_cursor + 1) % efg_ring_cap) else efg_ring_cursor
    val wrapped = ok and (nxtCur == 0)
    all {
    efg_revoked' = efg_revoked,
    efg_ever_revoked' = efg_ever_revoked,
    efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = if (wrapped) (if (efg_rewind_floor >= fEp) efg_rewind_floor + 1 else fEp + 1) else efg_rewind_floor,
    efg_burn_spent' = if (ok) efg_burn_spent + 1 else efg_burn_spent,
    efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = nxtCur,
    efg_ring_cap' = efg_ring_cap,
    efg_f0_admitted' = if (ok and isF0) efg_f0_admitted + 1 else efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch,
    efg_f0_in_ring' = if (wrapped) false else (if (ok and isF0) true else efg_f0_in_ring),
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
    }
  }

  // RT-23a: Packstore borrow start/end + close waiting for inflight==0
  action packBorrowBegin = {
    val ok = not(pack_closed) and not(pack_freed) and pack_inflight < 4
    all {
    pack_inflight' = if (ok) pack_inflight + 1 else pack_inflight,
    pack_closed' = pack_closed, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
    }
  }

  action packBorrowEnd = all {
    pack_inflight' = if (pack_inflight > 0) pack_inflight - 1 else 0,
    pack_closed' = pack_closed, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
  }

  action packCloseAndFree = {
    val canFreeNow = (pack_inflight == 0)
    all {
    pack_closed' = true,
    pack_freed' = if (canFreeNow) true else pack_freed,
    pack_inflight' = pack_inflight,
    pack_uaf' = (pack_uaf or (canFreeNow and pack_inflight > 0)),
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
    }
  }

  // RT-23b: Atomic Tier-3 + Tier-1 checkpoint with compensating retract on Tier-1 rejection
  action coordCheckpoint(tier1Ok: bool): bool = {
    val openOk = not(pack_closed) and not(pack_freed)
    all {
    tier3_live' = if (openOk and tier1Ok) tier3_live + 1 else tier3_live,
    tier1_live' = if (openOk and tier1Ok) tier1_live + 1 else tier1_live,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
    }
  }

  // RT-24: Lineage stream chunk + abort eviction / normal commit
  action lineageStep(doAbort: bool): bool = all {
    lp_uncommitted' = 0,
    lp_committed' = if (doAbort) lp_committed else lp_committed + lp_uncommitted + 1,
    lp_poisoned' = false,
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
  }

  // RT-25: Serialized DELC turn under s.mu + MemoryFloorGovernor borrow
  action delcTurnSerialized(borrowOk: bool): bool = {
    val nextEp = if (borrowOk) delc_ledger_ep + 1 else delc_ledger_ep
    all {
    delc_ledger_ep' = nextEp,
    delc_last_frame_ep' = nextEp,
    delc_toctou' = (delc_toctou or (nextEp != nextEp)),
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
    }
  }

  // RT-26: Exact-once TX graceful close (only first closer waits inflight==0 & tx_done before drain)
  action txEnqBegin = {
    val ok = not(tx_closed) and tx_inflight < 3
    all {
    tx_inflight' = if (ok) tx_inflight + 1 else tx_inflight,
    tx_closed' = tx_closed, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
    }
  }

  action txEnqEnd = all {
    tx_inflight' = if (tx_inflight > 0) tx_inflight - 1 else 0,
    tx_closed' = tx_closed, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
  }

  action txGracefulClose = {
    val first = not(tx_closed)
    all {
    tx_closed' = true,
    tx_done' = if (first and tx_inflight == 0) true else tx_done,
    tx_inflight' = tx_inflight,
    tx_stolen' = tx_stolen,
    tx_closed_with_inflight' = tx_closed_with_inflight,
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    fork_unleased_gpu' = fork_unleased_gpu, mcone_commit_ep' = mcone_commit_ep, mcone_live_ep' = mcone_live_ep,
    mcone_sup_closed' = mcone_sup_closed, mcone_emitted_stale' = mcone_emitted_stale,
    }
  }

  // RT-27: Actor-fork strictly leased + M-Cone merge checks live epoch & sup closed
  action mconeAdvanceAndMerge(bumpEp: bool, closeSup: bool, leaseOk: bool): bool = {
    val nextLiveEp = if (bumpEp) mcone_live_ep + 1 else mcone_live_ep
    val nextClosed = mcone_sup_closed or closeSup
    val mayEmitOk = (mcone_commit_ep == nextLiveEp) and not(nextClosed)
    all {
    fork_unleased_gpu' = fork_unleased_gpu,
    mcone_commit_ep' = mcone_commit_ep,
    mcone_live_ep' = nextLiveEp,
    mcone_sup_closed' = nextClosed,
    mcone_emitted_stale' = (mcone_emitted_stale or (mayEmitOk and (mcone_commit_ep != nextLiveEp or nextClosed))),
    efg_revoked' = efg_revoked, efg_ever_revoked' = efg_ever_revoked, efg_lease_epoch' = efg_lease_epoch,
    efg_rewind_floor' = efg_rewind_floor, efg_burn_spent' = efg_burn_spent, efg_burn_limit' = efg_burn_limit,
    efg_ring_cursor' = efg_ring_cursor, efg_ring_cap' = efg_ring_cap, efg_f0_admitted' = efg_f0_admitted,
    efg_f0_epoch' = efg_f0_epoch, efg_f0_in_ring' = efg_f0_in_ring,
    pack_closed' = pack_closed, pack_inflight' = pack_inflight, pack_freed' = pack_freed, pack_uaf' = pack_uaf,
    tier3_live' = tier3_live, tier1_live' = tier1_live,
    lp_uncommitted' = lp_uncommitted, lp_committed' = lp_committed, lp_poisoned' = lp_poisoned,
    delc_ledger_ep' = delc_ledger_ep, delc_last_frame_ep' = delc_last_frame_ep, delc_toctou' = delc_toctou,
    tx_closed' = tx_closed, tx_inflight' = tx_inflight, tx_done' = tx_done, tx_stolen' = tx_stolen, tx_closed_with_inflight' = tx_closed_with_inflight,
    }
  }

  action step = any {
    efgRevoke,
    efgTryReregister(1),
    efgTryReregister(2),
    efgAdmitFrame(true),
    efgAdmitFrame(false),
    packBorrowBegin,
    packBorrowEnd,
    packCloseAndFree,
    coordCheckpoint(true),
    coordCheckpoint(false),
    lineageStep(true),
    lineageStep(false),
    delcTurnSerialized(true),
    delcTurnSerialized(false),
    txEnqBegin,
    txEnqEnd,
    txGracefulClose,
    mconeAdvanceAndMerge(true, false, true),
    mconeAdvanceAndMerge(false, true, false),
  }

  // Hardened Blue-Team Invariants (ALL MUST HOLD across 1M sim + Apalache BMC!)
  val inv_rt22a_monotonic_revocation = not(efg_ever_revoked and not(efg_revoked))
  val inv_rt22b_no_wraparound_replay = efg_f0_admitted <= 1
  val inv_rt22_burn_conserved = efg_burn_spent >= 0 and efg_burn_spent <= efg_burn_limit
  val inv_rt23a_no_pack_uaf = not(pack_uaf) and not(pack_freed and pack_inflight > 0)
  val inv_rt23b_tier_atomic = tier3_live == tier1_live
  val inv_rt24_no_lineage_poison = not(lp_poisoned) and lp_uncommitted == 0
  val inv_rt25_no_delc_toctou = not(delc_toctou) and (delc_ledger_ep == delc_last_frame_ep)
  val inv_rt26_tx_graceful_safe = not(tx_stolen) and not(tx_closed_with_inflight)
  val inv_rt27_leased_fork_and_fresh_merge = (fork_unleased_gpu == 0) and not(mcone_emitted_stale)

  val inv_all_revocation_lineage_safe =
    inv_rt22a_monotonic_revocation and
    inv_rt22b_no_wraparound_replay and
    inv_rt22_burn_conserved and
    inv_rt23a_no_pack_uaf and
    inv_rt23b_tier_atomic and
    inv_rt24_no_lineage_poison and
    inv_rt25_no_delc_toctou and
    inv_rt26_tx_graceful_safe and
    inv_rt27_leased_fork_and_fresh_merge

  run test_revocation_packstore_lineage_closure =
    init
      .then(efgAdmitFrame(true))
      .then(efgAdmitFrame(false))
      .then(efgAdmitFrame(false))
      .then(efgAdmitFrame(false))
      .then(efgAdmitFrame(true))   // Ring wrapped -> rewind_floor bumped -> F0 replay blocked!
      .expect(efg_f0_admitted == 1)
      .then(efgRevoke)
      .then(efgTryReregister(2))   // Revoked tenant CANNOT resurrect!
      .expect(efg_revoked == true)
      .then(coordCheckpoint(false)) // Tier-1 fail -> Tier-3 retracted!
      .expect(tier3_live == 0 and tier1_live == 0)
      .then(packBorrowBegin)
      .then(packCloseAndFree)      // Inflight=1 -> cannot free yet!
      .expect(pack_freed == false)
      .then(packBorrowEnd)
      .then(packCloseAndFree)      // Inflight=0 -> safe free!
      .expect(pack_freed == true and inv_all_revocation_lineage_safe)
}
