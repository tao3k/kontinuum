// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for REQ-EMMU-52..53:
//   OOPP-1 AST-Protected Pyramidal Compaction + OOPP-3 GPU ExFold +
//   ATTN-1/3/4 Head-Role Epistemic Attention + B<=512 Single-TG Coalescer.

module epistemic_mmu_oopp_epistemic_attn {
  pure val MAX_BATCH = 512
  pure val MAX_LAYERS = 40
  pure val SINK_TOKS = 4
  pure val TAIL_TOKS = 16
  pure val PINNED_FLOOR = 20
  pure val MAX_FANIN = 4
  pure val COMPACT_SRAM = 6144
  pure val HALF_CORE_LIMIT = 16384

  var layer_idx: int
  var batch_init: int
  var active_tokens: int
  var spine_intact: bool
  var epistemic_mass_ready: bool
  var tau_fold_bps: int
  var folded_count: int
  var max_observed_fanin: int
  var gdn_step_corrupted: bool
  var host_syncs: int

  pure def is_gdn_layer(l: int): bool = (l % 4) != 3

  action init = all {
    layer_idx' = 0,
    batch_init' = 512,
    active_tokens' = 512,
    spine_intact' = true,
    epistemic_mass_ready' = false,
    tau_fold_bps' = 1500,
    folded_count' = 0,
    max_observed_fanin' = 0,
    gdn_step_corrupted' = false,
    host_syncs' = 0,
  }

  // Stage 0A: ATTN-1/3/4 Anchor-First Head-Role Attention emits epistemic mass
  action run_epistemic_attn = all {
    layer_idx < MAX_LAYERS,
    not(is_gdn_layer(layer_idx)),
    epistemic_mass_ready' = true,
    layer_idx' = layer_idx,
    batch_init' = batch_init,
    active_tokens' = active_tokens,
    spine_intact' = spine_intact,
    tau_fold_bps' = tau_fold_bps,
    folded_count' = folded_count,
    max_observed_fanin' = max_observed_fanin,
    gdn_step_corrupted' = gdn_step_corrupted,
    host_syncs' = host_syncs,
  }

  // Stage 0B: OOPP-1 AST-Protected Pyramidal Compaction ONLY on prunable layers
  action oopp_pyramid_compact = {
    nondet next_b = Set(128, 192, 256, 384, 512).oneOf()
    all {
      layer_idx < MAX_LAYERS,
      not(is_gdn_layer(layer_idx)),
      epistemic_mass_ready,
      next_b <= active_tokens,
      next_b >= PINNED_FLOOR,
      next_b * 10000 >= batch_init * 2500,
      active_tokens' = next_b,
      layer_idx' = layer_idx + 1,
      spine_intact' = true,
      epistemic_mass_ready' = false,
      batch_init' = batch_init,
      tau_fold_bps' = tau_fold_bps,
      folded_count' = folded_count,
      max_observed_fanin' = max_observed_fanin,
      gdn_step_corrupted' = false,
      host_syncs' = host_syncs,
    }
  }

  // Stage 0C: GDN Layer (non-prunable): preserves exact active_tokens cadence
  action advance_gdn_layer = all {
    layer_idx < MAX_LAYERS,
    is_gdn_layer(layer_idx),
    layer_idx' = layer_idx + 1,
    active_tokens' = active_tokens,
    spine_intact' = spine_intact,
    epistemic_mass_ready' = epistemic_mass_ready,
    batch_init' = batch_init,
    tau_fold_bps' = tau_fold_bps,
    folded_count' = folded_count,
    max_observed_fanin' = max_observed_fanin,
    gdn_step_corrupted' = false,
    host_syncs' = host_syncs,
  }

  // Stage 2: OOPP-3 GPU ExFold inside B<=512 Fused DynK-Coalescer
  action apply_gpu_exfold = {
    nondet is_prot = Set(true, false).oneOf()
    nondet loss_bps = Set(200, 900, 2000).oneOf()
    nondet cur_fanin = Set(0, 1, 2, 3, 4).oneOf()
    val admit = (not(is_prot)) and (tau_fold_bps > 0) and (loss_bps < tau_fold_bps) and (cur_fanin < MAX_FANIN)
    all {
      layer_idx < MAX_LAYERS,
      folded_count' = if (admit) folded_count + 1 else folded_count,
      max_observed_fanin' = if (admit and (cur_fanin + 1 > max_observed_fanin)) cur_fanin + 1 else max_observed_fanin,
      spine_intact' = (spine_intact and not(is_prot and admit)),
      layer_idx' = layer_idx,
      batch_init' = batch_init,
      active_tokens' = active_tokens,
      epistemic_mass_ready' = epistemic_mass_ready,
      tau_fold_bps' = tau_fold_bps,
      gdn_step_corrupted' = gdn_step_corrupted,
      host_syncs' = host_syncs,
    }
  }

  // Switch to strict Audit0ULP mode (tau_fold = 0)
  action toggle_audit_mode = all {
    tau_fold_bps' = if (tau_fold_bps == 0) 1500 else 0,
    folded_count' = 0,
    layer_idx' = layer_idx,
    batch_init' = batch_init,
    active_tokens' = active_tokens,
    spine_intact' = spine_intact,
    epistemic_mass_ready' = epistemic_mass_ready,
    max_observed_fanin' = max_observed_fanin,
    gdn_step_corrupted' = gdn_step_corrupted,
    host_syncs' = host_syncs,
  }

  // Start a new OOPP wave
  action reset_wave = {
    nondet b0 = Set(64, 128, 256, 384, 512).oneOf()
    all {
      layer_idx' = 0,
      batch_init' = b0,
      active_tokens' = b0,
      spine_intact' = true,
      epistemic_mass_ready' = false,
      tau_fold_bps' = tau_fold_bps,
      folded_count' = 0,
      max_observed_fanin' = 0,
      gdn_step_corrupted' = false,
      host_syncs' = 0,
    }
  }

  action step = any {
    run_epistemic_attn,
    oopp_pyramid_compact,
    advance_gdn_layer,
    apply_gpu_exfold,
    toggle_audit_mode,
    reset_wave,
  }

  val inv_retention_floor =
    (active_tokens >= PINNED_FLOOR) and
    (active_tokens <= batch_init) and
    (active_tokens * 10000 >= batch_init * 2500)

  val inv_spine_and_gdn_safe = spine_intact and not(gdn_step_corrupted)

  val inv_exfold_fanin_and_audit =
    (max_observed_fanin <= MAX_FANIN) and
    ((tau_fold_bps == 0) implies (folded_count == 0))

  val inv_sram_and_zero_sync =
    (COMPACT_SRAM <= HALF_CORE_LIMIT) and (host_syncs == 0)

  val inv_all =
    inv_retention_floor and
    inv_spine_and_gdn_safe and
    inv_exfold_fanin_and_audit and
    inv_sram_and_zero_sync
}
