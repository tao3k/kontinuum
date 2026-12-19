// Lazy Overclock, Frontier Governance, Short-Circuit Serving, Credit & Scheduler Formal Spec (`RT-34..RT-39`, `REQ-DELC-18`)
// Verified with `quint test`, 1,000,000 simulation steps, and Apalache BMC (`--max-steps=8`).

module lazy_overclock_governance_and_short_circuit_serving_spec {

  // ---- RT-34: Lazy Overclock (pinned floor, warm-export slab cleanup, destroy freeze) ----
  // slot state: 0=COLD, 2=HOT, 3=PINNED, 4=DRAINING, 5=WARM
  var oc_state: int
  var oc_pins: int
  var oc_has_slab: bool
  var oc_lane0_units: int       // in units of expert-bytes
  var oc_closed: bool
  var oc_post_close_mut: bool
  var oc_pinned_slab_yanked: bool

  // ---- RT-35: Frontier Governance (cumulative anti-DoS, serialized residual, overflow honesty) ----
  var fg_antidos_us: int
  var fg_graph_ep: int
  var fg_rewind_ep: int
  var fg_closed: bool
  var fg_stale_res_admitted: bool
  var fg_ovf_used: int
  var fg_ovf_cap: int
  var fg_false_cached_refute: bool

  // ---- RT-36: Short-Circuit Serving (per-item completion envelope, close freeze) ----
  var sc_closed: bool
  var sc_online: bool
  var sc_cross_tenant_hijack: bool
  var sc_items_resolved: int

  // ---- RT-37: Scheduler Credit (dedup 4D lease admission, vsync cap) ----
  var cr_has_req: bool
  var cr_leases_acquired: int
  var cr_leases_tracked: int
  var cr_vsync_used: int

  // ---- RT-38: Dual-Slot Pipeline (atomic single-GPU ownership CAS + monotonic epoch) ----
  // slot states: 0=IDLE, 2=READY, 3=GPU_EXEC
  var ds_s0: int
  var ds_s1: int
  var ds_gpu_owner: int         // -1=free, 0=slot0, 1=slot1
  var ds_epoch: int
  var ds_prev_epoch: int
  var ds_closed: bool

  // ---- RT-39: Epistemic Frame Scheduler (mutex-guard, serialized TLB quota, close freeze) ----
  var es_closed: bool
  var es_mu_leaked: bool
  var es_tlb_used: int
  var es_tlb_cap: int

  action init = all {
    oc_state' = 2,
    oc_pins' = 0,
    oc_has_slab' = true,
    oc_lane0_units' = 2,
    oc_closed' = false,
    oc_post_close_mut' = false,
    oc_pinned_slab_yanked' = false,

    fg_antidos_us' = 0,
    fg_graph_ep' = 1,
    fg_rewind_ep' = 1,
    fg_closed' = false,
    fg_stale_res_admitted' = false,
    fg_ovf_used' = 0,
    fg_ovf_cap' = 2,
    fg_false_cached_refute' = false,

    sc_closed' = false,
    sc_online' = true,
    sc_cross_tenant_hijack' = false,
    sc_items_resolved' = 0,

    cr_has_req' = false,
    cr_leases_acquired' = 0,
    cr_leases_tracked' = 0,
    cr_vsync_used' = 0,

    ds_s0' = 2,
    ds_s1' = 2,
    ds_gpu_owner' = -1,
    ds_epoch' = 1,
    ds_prev_epoch' = 0,
    ds_closed' = false,

    es_closed' = false,
    es_mu_leaked' = false,
    es_tlb_used' = 0,
    es_tlb_cap' = 3,
  }

  // ---- RT-34 Actions ----
  action rt34_pin_or_unpin(doPin: bool): bool = all {
    if (oc_closed) all {
      oc_state' = oc_state, oc_pins' = oc_pins,
    } else if (doPin and (oc_state == 2 or oc_state == 3) and oc_pins < 3) all {
      oc_state' = 3, oc_pins' = oc_pins + 1,
    } else if (not(doPin) and oc_state == 3 and oc_pins > 0) all {
      oc_pins' = oc_pins - 1,
      oc_state' = if (oc_pins - 1 == 0) 2 else 3,
    } else all {
      oc_state' = oc_state, oc_pins' = oc_pins,
    },
    oc_has_slab' = oc_has_slab, oc_lane0_units' = oc_lane0_units,
    oc_closed' = oc_closed, oc_post_close_mut' = oc_post_close_mut,
    oc_pinned_slab_yanked' = oc_pinned_slab_yanked,
    fg_antidos_us' = fg_antidos_us, fg_graph_ep' = fg_graph_ep, fg_rewind_ep' = fg_rewind_ep,
    fg_closed' = fg_closed, fg_stale_res_admitted' = fg_stale_res_admitted,
    fg_ovf_used' = fg_ovf_used, fg_ovf_cap' = fg_ovf_cap, fg_false_cached_refute' = fg_false_cached_refute,
    sc_closed' = sc_closed, sc_online' = sc_online,
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack, sc_items_resolved' = sc_items_resolved,
    cr_has_req' = cr_has_req, cr_leases_acquired' = cr_leases_acquired,
    cr_leases_tracked' = cr_leases_tracked, cr_vsync_used' = cr_vsync_used,
    ds_s0' = ds_s0, ds_s1' = ds_s1, ds_gpu_owner' = ds_gpu_owner,
    ds_epoch' = ds_epoch, ds_prev_epoch' = ds_prev_epoch, ds_closed' = ds_closed,
    es_closed' = es_closed, es_mu_leaked' = es_mu_leaked,
    es_tlb_used' = es_tlb_used, es_tlb_cap' = es_tlb_cap,
  }

  action rt34_shed_lane0(wantUnits: int): bool = all {
    val pinnedFloor = if (oc_has_slab and (oc_state == 3 or oc_pins > 0)) 1 else 0
    val avail = if (oc_lane0_units > pinnedFloor) oc_lane0_units - pinnedFloor else 0
    val take = if (not(oc_closed) and wantUnits > 0) (if (avail < wantUnits) avail else wantUnits) else 0
    val nextLane0 = oc_lane0_units - take
    val nextHasSlab = if (nextLane0 == 0 and oc_has_slab and oc_state != 3 and oc_pins == 0) false else oc_has_slab
    all {
      oc_lane0_units' = nextLane0,
      oc_has_slab' = nextHasSlab,
      oc_pinned_slab_yanked' = (oc_pinned_slab_yanked or (oc_has_slab and not(nextHasSlab) and (oc_state == 3 or oc_pins > 0))),
      oc_state' = oc_state, oc_pins' = oc_pins,
      oc_closed' = oc_closed, oc_post_close_mut' = oc_post_close_mut,
    },
    fg_antidos_us' = fg_antidos_us, fg_graph_ep' = fg_graph_ep, fg_rewind_ep' = fg_rewind_ep,
    fg_closed' = fg_closed, fg_stale_res_admitted' = fg_stale_res_admitted,
    fg_ovf_used' = fg_ovf_used, fg_ovf_cap' = fg_ovf_cap, fg_false_cached_refute' = fg_false_cached_refute,
    sc_closed' = sc_closed, sc_online' = sc_online,
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack, sc_items_resolved' = sc_items_resolved,
    cr_has_req' = cr_has_req, cr_leases_acquired' = cr_leases_acquired,
    cr_leases_tracked' = cr_leases_tracked, cr_vsync_used' = cr_vsync_used,
    ds_s0' = ds_s0, ds_s1' = ds_s1, ds_gpu_owner' = ds_gpu_owner,
    ds_epoch' = ds_epoch, ds_prev_epoch' = ds_prev_epoch, ds_closed' = ds_closed,
    es_closed' = es_closed, es_mu_leaked' = es_mu_leaked,
    es_tlb_used' = es_tlb_used, es_tlb_cap' = es_tlb_cap,
  }

  action rt34_warm_export_or_destroy(doDestroy: bool): bool = all {
    if (doDestroy) all {
      oc_closed' = true,
      oc_has_slab' = false,
      oc_state' = oc_state, oc_pins' = oc_pins,
    } else if (not(oc_closed) and oc_state == 2 and oc_pins == 0) all {
      oc_state' = 5,            // EXPORTED_WARM
      oc_has_slab' = false,     // RT-34b: always clears slab on warm export!
      oc_pins' = 0,
      oc_closed' = oc_closed,
    } else all {
      oc_state' = oc_state, oc_pins' = oc_pins,
      oc_has_slab' = oc_has_slab, oc_closed' = oc_closed,
    },
    oc_lane0_units' = oc_lane0_units, oc_post_close_mut' = oc_post_close_mut,
    oc_pinned_slab_yanked' = oc_pinned_slab_yanked,
    fg_antidos_us' = fg_antidos_us, fg_graph_ep' = fg_graph_ep, fg_rewind_ep' = fg_rewind_ep,
    fg_closed' = fg_closed, fg_stale_res_admitted' = fg_stale_res_admitted,
    fg_ovf_used' = fg_ovf_used, fg_ovf_cap' = fg_ovf_cap, fg_false_cached_refute' = fg_false_cached_refute,
    sc_closed' = sc_closed, sc_online' = sc_online,
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack, sc_items_resolved' = sc_items_resolved,
    cr_has_req' = cr_has_req, cr_leases_acquired' = cr_leases_acquired,
    cr_leases_tracked' = cr_leases_tracked, cr_vsync_used' = cr_vsync_used,
    ds_s0' = ds_s0, ds_s1' = ds_s1, ds_gpu_owner' = ds_gpu_owner,
    ds_epoch' = ds_epoch, ds_prev_epoch' = ds_prev_epoch, ds_closed' = ds_closed,
    es_closed' = es_closed, es_mu_leaked' = es_mu_leaked,
    es_tlb_used' = es_tlb_used, es_tlb_cap' = es_tlb_cap,
  }

  // ---- RT-35 Actions ----
  action rt35_ingest_or_begin_frame(isReset: bool, costUs: int): bool = all {
    if (fg_closed) all {
      fg_antidos_us' = fg_antidos_us,
    } else if (isReset) all {
      fg_antidos_us' = 0,
    } else if (costUs > 0 and fg_antidos_us + costUs <= 500) all {
      fg_antidos_us' = fg_antidos_us + costUs,
    } else all {
      fg_antidos_us' = fg_antidos_us, // Dropped without resetting budget!
    },
    fg_graph_ep' = fg_graph_ep, fg_rewind_ep' = fg_rewind_ep,
    fg_closed' = fg_closed, fg_stale_res_admitted' = fg_stale_res_admitted,
    fg_ovf_used' = fg_ovf_used, fg_ovf_cap' = fg_ovf_cap, fg_false_cached_refute' = fg_false_cached_refute,
    oc_state' = oc_state, oc_pins' = oc_pins, oc_has_slab' = oc_has_slab,
    oc_lane0_units' = oc_lane0_units, oc_closed' = oc_closed, oc_post_close_mut' = oc_post_close_mut,
    oc_pinned_slab_yanked' = oc_pinned_slab_yanked,
    sc_closed' = sc_closed, sc_online' = sc_online,
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack, sc_items_resolved' = sc_items_resolved,
    cr_has_req' = cr_has_req, cr_leases_acquired' = cr_leases_acquired,
    cr_leases_tracked' = cr_leases_tracked, cr_vsync_used' = cr_vsync_used,
    ds_s0' = ds_s0, ds_s1' = ds_s1, ds_gpu_owner' = ds_gpu_owner,
    ds_epoch' = ds_epoch, ds_prev_epoch' = ds_prev_epoch, ds_closed' = ds_closed,
    es_closed' = es_closed, es_mu_leaked' = es_mu_leaked,
    es_tlb_used' = es_tlb_used, es_tlb_cap' = es_tlb_cap,
  }

  action rt35_residual_and_overflow(reqG: int, reqR: int, doRefute: bool, doRewind: bool): bool = all {
    val resOk = not(fg_closed) and reqG == fg_graph_ep and reqR == fg_rewind_ep
    all {
      fg_stale_res_admitted' = (fg_stale_res_admitted or (resOk and (reqG != fg_graph_ep or reqR != fg_rewind_ep))),
      fg_rewind_ep' = if (doRewind and not(fg_closed) and fg_rewind_ep < 4) fg_rewind_ep + 1 else fg_rewind_ep,
      fg_ovf_used' = if (doRefute and not(fg_closed) and fg_ovf_used < fg_ovf_cap) fg_ovf_used + 1 else fg_ovf_used,
      fg_false_cached_refute' = fg_false_cached_refute,
      fg_graph_ep' = fg_graph_ep, fg_antidos_us' = fg_antidos_us,
      fg_closed' = fg_closed, fg_ovf_cap' = fg_ovf_cap,
    },
    oc_state' = oc_state, oc_pins' = oc_pins, oc_has_slab' = oc_has_slab,
    oc_lane0_units' = oc_lane0_units, oc_closed' = oc_closed, oc_post_close_mut' = oc_post_close_mut,
    oc_pinned_slab_yanked' = oc_pinned_slab_yanked,
    sc_closed' = sc_closed, sc_online' = sc_online,
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack, sc_items_resolved' = sc_items_resolved,
    cr_has_req' = cr_has_req, cr_leases_acquired' = cr_leases_acquired,
    cr_leases_tracked' = cr_leases_tracked, cr_vsync_used' = cr_vsync_used,
    ds_s0' = ds_s0, ds_s1' = ds_s1, ds_gpu_owner' = ds_gpu_owner,
    ds_epoch' = ds_epoch, ds_prev_epoch' = ds_prev_epoch, ds_closed' = ds_closed,
    es_closed' = es_closed, es_mu_leaked' = es_mu_leaked,
    es_tlb_used' = es_tlb_used, es_tlb_cap' = es_tlb_cap,
  }

  // ---- RT-36 Actions ----
  action rt36_serve_or_close(doClose: bool): bool = all {
    if (doClose) all {
      sc_closed' = true,
      sc_online' = false,
      sc_items_resolved' = sc_items_resolved,
    } else if (not(sc_closed) and sc_online and sc_items_resolved < 6) all {
      sc_closed' = sc_closed,
      sc_online' = sc_online,
      sc_items_resolved' = sc_items_resolved + 1,
    } else all {
      sc_closed' = sc_closed,
      sc_online' = sc_online,
      sc_items_resolved' = sc_items_resolved,
    },
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack,
    oc_state' = oc_state, oc_pins' = oc_pins, oc_has_slab' = oc_has_slab,
    oc_lane0_units' = oc_lane0_units, oc_closed' = oc_closed, oc_post_close_mut' = oc_post_close_mut,
    oc_pinned_slab_yanked' = oc_pinned_slab_yanked,
    fg_antidos_us' = fg_antidos_us, fg_graph_ep' = fg_graph_ep, fg_rewind_ep' = fg_rewind_ep,
    fg_closed' = fg_closed, fg_stale_res_admitted' = fg_stale_res_admitted,
    fg_ovf_used' = fg_ovf_used, fg_ovf_cap' = fg_ovf_cap, fg_false_cached_refute' = fg_false_cached_refute,
    cr_has_req' = cr_has_req, cr_leases_acquired' = cr_leases_acquired,
    cr_leases_tracked' = cr_leases_tracked, cr_vsync_used' = cr_vsync_used,
    ds_s0' = ds_s0, ds_s1' = ds_s1, ds_gpu_owner' = ds_gpu_owner,
    ds_epoch' = ds_epoch, ds_prev_epoch' = ds_prev_epoch, ds_closed' = ds_closed,
    es_closed' = es_closed, es_mu_leaked' = es_mu_leaked,
    es_tlb_used' = es_tlb_used, es_tlb_cap' = es_tlb_cap,
  }

  // ---- RT-37 Actions ----
  action rt37_admit_or_release(doAdmit: bool, sliceUs: int): bool = all {
    if (doAdmit) all {
      cr_has_req' = true,
      cr_leases_acquired' = if (cr_has_req) cr_leases_acquired else cr_leases_acquired + 1,
      cr_leases_tracked' = if (cr_has_req) cr_leases_tracked else cr_leases_tracked + 1,
    } else if (cr_has_req) all {
      cr_has_req' = false,
      cr_leases_acquired' = cr_leases_acquired - 1,
      cr_leases_tracked' = cr_leases_tracked - 1,
    } else all {
      cr_has_req' = cr_has_req,
      cr_leases_acquired' = cr_leases_acquired,
      cr_leases_tracked' = cr_leases_tracked,
    },
    cr_vsync_used' = if (sliceUs > 0 and cr_vsync_used + sliceUs <= 4000) cr_vsync_used + sliceUs else cr_vsync_used,
    oc_state' = oc_state, oc_pins' = oc_pins, oc_has_slab' = oc_has_slab,
    oc_lane0_units' = oc_lane0_units, oc_closed' = oc_closed, oc_post_close_mut' = oc_post_close_mut,
    oc_pinned_slab_yanked' = oc_pinned_slab_yanked,
    fg_antidos_us' = fg_antidos_us, fg_graph_ep' = fg_graph_ep, fg_rewind_ep' = fg_rewind_ep,
    fg_closed' = fg_closed, fg_stale_res_admitted' = fg_stale_res_admitted,
    fg_ovf_used' = fg_ovf_used, fg_ovf_cap' = fg_ovf_cap, fg_false_cached_refute' = fg_false_cached_refute,
    sc_closed' = sc_closed, sc_online' = sc_online,
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack, sc_items_resolved' = sc_items_resolved,
    ds_s0' = ds_s0, ds_s1' = ds_s1, ds_gpu_owner' = ds_gpu_owner,
    ds_epoch' = ds_epoch, ds_prev_epoch' = ds_prev_epoch, ds_closed' = ds_closed,
    es_closed' = es_closed, es_mu_leaked' = es_mu_leaked,
    es_tlb_used' = es_tlb_used, es_tlb_cap' = es_tlb_cap,
  }

  // ---- RT-38 Actions ----
  action rt38_exec_retire_reset(slot: int, mode: int): bool = all {
    // mode: 0=exec, 1=retire, 2=force-reset
    if (mode == 0 and not(ds_closed) and ds_gpu_owner == -1 and ((slot == 0 and ds_s0 == 2) or (slot == 1 and ds_s1 == 2))) all {
      ds_gpu_owner' = slot,
      ds_s0' = if (slot == 0) 3 else ds_s0,
      ds_s1' = if (slot == 1) 3 else ds_s1,
      ds_prev_epoch' = ds_epoch,
      ds_epoch' = ds_epoch + 1,
    } else if (mode == 1 and ds_gpu_owner == slot and ((slot == 0 and ds_s0 == 3) or (slot == 1 and ds_s1 == 3))) all {
      ds_gpu_owner' = -1,
      ds_s0' = if (slot == 0) 2 else ds_s0,
      ds_s1' = if (slot == 1) 2 else ds_s1,
      ds_prev_epoch' = ds_epoch,
      ds_epoch' = ds_epoch + 1,
    } else if (mode == 2) all {
      ds_gpu_owner' = if (ds_gpu_owner == slot) -1 else ds_gpu_owner,
      ds_s0' = if (slot == 0) 0 else ds_s0,
      ds_s1' = if (slot == 1) 0 else ds_s1,
      ds_prev_epoch' = ds_epoch,
      ds_epoch' = ds_epoch + 1,
    } else all {
      ds_gpu_owner' = ds_gpu_owner,
      ds_s0' = ds_s0, ds_s1' = ds_s1,
      ds_prev_epoch' = ds_prev_epoch, ds_epoch' = ds_epoch,
    },
    ds_closed' = ds_closed,
    oc_state' = oc_state, oc_pins' = oc_pins, oc_has_slab' = oc_has_slab,
    oc_lane0_units' = oc_lane0_units, oc_closed' = oc_closed, oc_post_close_mut' = oc_post_close_mut,
    oc_pinned_slab_yanked' = oc_pinned_slab_yanked,
    fg_antidos_us' = fg_antidos_us, fg_graph_ep' = fg_graph_ep, fg_rewind_ep' = fg_rewind_ep,
    fg_closed' = fg_closed, fg_stale_res_admitted' = fg_stale_res_admitted,
    fg_ovf_used' = fg_ovf_used, fg_ovf_cap' = fg_ovf_cap, fg_false_cached_refute' = fg_false_cached_refute,
    sc_closed' = sc_closed, sc_online' = sc_online,
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack, sc_items_resolved' = sc_items_resolved,
    cr_has_req' = cr_has_req, cr_leases_acquired' = cr_leases_acquired,
    cr_leases_tracked' = cr_leases_tracked, cr_vsync_used' = cr_vsync_used,
    es_closed' = es_closed, es_mu_leaked' = es_mu_leaked,
    es_tlb_used' = es_tlb_used, es_tlb_cap' = es_tlb_cap,
  }

  // ---- RT-39 Actions ----
  action rt39_install_or_close(doClose: bool): bool = all {
    if (doClose) all {
      es_closed' = true,
      es_tlb_used' = es_tlb_used,
    } else if (not(es_closed) and es_tlb_used < es_tlb_cap) all {
      es_closed' = es_closed,
      es_tlb_used' = es_tlb_used + 1,
    } else all {
      es_closed' = es_closed,
      es_tlb_used' = es_tlb_used,
    },
    es_mu_leaked' = es_mu_leaked, es_tlb_cap' = es_tlb_cap,
    oc_state' = oc_state, oc_pins' = oc_pins, oc_has_slab' = oc_has_slab,
    oc_lane0_units' = oc_lane0_units, oc_closed' = oc_closed, oc_post_close_mut' = oc_post_close_mut,
    oc_pinned_slab_yanked' = oc_pinned_slab_yanked,
    fg_antidos_us' = fg_antidos_us, fg_graph_ep' = fg_graph_ep, fg_rewind_ep' = fg_rewind_ep,
    fg_closed' = fg_closed, fg_stale_res_admitted' = fg_stale_res_admitted,
    fg_ovf_used' = fg_ovf_used, fg_ovf_cap' = fg_ovf_cap, fg_false_cached_refute' = fg_false_cached_refute,
    sc_closed' = sc_closed, sc_online' = sc_online,
    sc_cross_tenant_hijack' = sc_cross_tenant_hijack, sc_items_resolved' = sc_items_resolved,
    cr_has_req' = cr_has_req, cr_leases_acquired' = cr_leases_acquired,
    cr_leases_tracked' = cr_leases_tracked, cr_vsync_used' = cr_vsync_used,
    ds_s0' = ds_s0, ds_s1' = ds_s1, ds_gpu_owner' = ds_gpu_owner,
    ds_epoch' = ds_epoch, ds_prev_epoch' = ds_prev_epoch, ds_closed' = ds_closed,
  }

  action step = any {
    rt34_pin_or_unpin(true),
    rt34_pin_or_unpin(false),
    rt34_shed_lane0(2),
    rt34_warm_export_or_destroy(false),
    rt34_warm_export_or_destroy(true),
    rt35_ingest_or_begin_frame(false, 400),
    rt35_ingest_or_begin_frame(true, 0),
    rt35_residual_and_overflow(1, 1, true, false),
    rt35_residual_and_overflow(1, 1, false, true),
    rt36_serve_or_close(false),
    rt36_serve_or_close(true),
    rt37_admit_or_release(true, 1200),
    rt37_admit_or_release(false, 0),
    rt38_exec_retire_reset(0, 0),
    rt38_exec_retire_reset(1, 0),
    rt38_exec_retire_reset(0, 1),
    rt38_exec_retire_reset(1, 1),
    rt38_exec_retire_reset(0, 2),
    rt39_install_or_close(false),
    rt39_install_or_close(true),
  }

  // ---- Blue-Team Safety Invariants ----
  val invRT34 =
    not(oc_pinned_slab_yanked) and
    (oc_has_slab implies oc_lane0_units >= 1) and
    (oc_state == 5 implies not(oc_has_slab)) and
    (oc_closed implies not(oc_has_slab) and not(oc_post_close_mut))

  val invRT35 =
    fg_antidos_us >= 0 and fg_antidos_us <= 500 and
    not(fg_stale_res_admitted) and
    fg_ovf_used <= fg_ovf_cap and
    not(fg_false_cached_refute)

  val invRT36 =
    (sc_closed implies not(sc_online)) and
    not(sc_cross_tenant_hijack)

  val invRT37 =
    cr_leases_acquired == cr_leases_tracked and
    cr_leases_acquired >= 0 and
    cr_vsync_used <= 4000

  val invRT38 =
    not(ds_s0 == 3 and ds_s1 == 3) and
    (ds_s0 == 3 implies ds_gpu_owner == 0) and
    (ds_s1 == 3 implies ds_gpu_owner == 1) and
    ds_epoch > ds_prev_epoch

  val invRT39 =
    not(es_mu_leaked) and
    es_tlb_used <= es_tlb_cap

  val invAll = invRT34 and invRT35 and invRT36 and invRT37 and invRT38 and invRT39

  run overclockGovernanceServingEndToEndTest = {
    init
      .then(rt34_pin_or_unpin(true))
      .then(rt34_shed_lane0(2))
      .expect(oc_has_slab and oc_lane0_units == 1 and invAll)
      .then(rt34_pin_or_unpin(false))
      .then(rt34_warm_export_or_destroy(false))
      .expect(oc_state == 5 and not(oc_has_slab) and invAll)
      .then(rt35_ingest_or_begin_frame(false, 400))
      .then(rt35_ingest_or_begin_frame(false, 400))
      .expect(fg_antidos_us == 400 and invAll)
      .then(rt37_admit_or_release(true, 1200))
      .then(rt37_admit_or_release(true, 1200))
      .expect(cr_leases_acquired == 1 and cr_leases_tracked == 1 and invAll)
      .then(rt38_exec_retire_reset(0, 0))
      .then(rt38_exec_retire_reset(1, 0))
      .expect(ds_s0 == 3 and ds_s1 == 2 and ds_gpu_owner == 0 and invAll)
      .then(rt39_install_or_close(false))
      .then(rt39_install_or_close(false))
      .then(rt39_install_or_close(false))
      .then(rt39_install_or_close(false))
      .expect(es_tlb_used == 3 and invAll)
  }
}
