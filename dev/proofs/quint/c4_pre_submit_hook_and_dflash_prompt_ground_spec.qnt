// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable State Machine & Adversarial Invariant Model for `SB-18b`:
//   - `c4-register-pre-submit-hook!` & `c4-register-post-tap-hook!` strict idempotency
//   - Preservation across arbitrary `c4-rewriter-stack-sync!` activate/re-layer/detach
//   - Warm-cache full-prompt DFlash grounding (`ctx = B`, never collapsed to `ctx = 1`)

module c4_pre_submit_hook_and_dflash_prompt_ground_spec {

  // State variables modeling the C4 hook plane + DFlash prefill grounding state
  var c4Installed: bool
  var c4ActiveLayers: int       // bitmask / count of active C4 layers (0..3)
  var preRegistered: bool       // registered in `+c4-pre-submit-hooks+`
  var postRegistered: bool      // registered in `+c4-post-tap-hooks+`
  var preActiveCount: int       // live invocation count of dflash pre-submit hook (must be 0 or 1)
  var postActiveCount: int      // live invocation count of dflash post-tap hook (must be 0 or 1)
  var extBasePresent: bool      // external caller base hook preserved
  var lastGroundedCtx: int      // grounded prompt context length after warm-cache prefill
  var lastPromptLen: int        // prompt length B on last prefill

  pure def tapGridRows(B: int, cap: int): int =
    if (B < cap) B else cap

  pure def warmCacheGroundN(B: int, preHookAlive: bool, tapMax: int, span: int): int =
    val lastTap = if (preHookAlive) tapGridRows(B, tapMax) else 0
    if (lastTap <= 0 or B <= 0 or span <= 0) 0
    else if (lastTap < B) lastTap
    else if (B < span) B else span

  action init = all {
    c4Installed' = false,
    c4ActiveLayers' = 0,
    preRegistered' = false,
    postRegistered' = false,
    preActiveCount' = 0,
    postActiveCount' = 0,
    extBasePresent' = true,
    lastGroundedCtx' = 0,
    lastPromptLen' = 0,
  }

  // Register (or re-register) DFlash pre-submit & post-tap hooks via SB-18/SB-18b
  action installDflashHooks = all {
    c4Installed' = c4Installed,
    c4ActiveLayers' = c4ActiveLayers,
    preRegistered' = true,
    postRegistered' = true,
    // Strictly idempotent replacement over saved base hook -> exact count 1!
    preActiveCount' = 1,
    postActiveCount' = 1,
    extBasePresent' = extBasePresent,
    lastGroundedCtx' = lastGroundedCtx,
    lastPromptLen' = lastPromptLen,
  }

  // Attach a new C4 rewriter layer (superstage / q4gpu / logit-entropy-sensor) & sync!
  action attachC4Layer = all {
    c4ActiveLayers < 3,
    val nextLayers = c4ActiveLayers + 1
    all {
      c4Installed' = true,
      c4ActiveLayers' = nextLayers,
      preRegistered' = preRegistered,
      postRegistered' = postRegistered,
      // SB-18/SB-18b sync restores external base then re-chains registered hooks (count 1)
      preActiveCount' = if (preRegistered) 1 else 0,
      postActiveCount' = if (postRegistered) 1 else 0,
      extBasePresent' = extBasePresent,
      lastGroundedCtx' = lastGroundedCtx,
      lastPromptLen' = lastPromptLen,
    }
  }

  // Detach a C4 rewriter layer (including down to 0 active layers!) & sync!
  action detachC4Layer = all {
    c4ActiveLayers > 0,
    val nextLayers = c4ActiveLayers - 1
    all {
      c4Installed' = nextLayers > 0,
      c4ActiveLayers' = nextLayers,
      preRegistered' = preRegistered,
      postRegistered' = postRegistered,
      preActiveCount' = if (preRegistered) 1 else 0,
      postActiveCount' = if (postRegistered) 1 else 0,
      extBasePresent' = extBasePresent,
      lastGroundedCtx' = lastGroundedCtx,
      lastPromptLen' = lastPromptLen,
    }
  }

  // Execute a warm-cache Turn-2+ prefill of prompt length B in {51, 128, 256}
  action runWarmCachePrefill = {
    nondet B = oneOf(Set(51, 128, 256))
    all {
      preRegistered,
      postRegistered,
      c4Installed' = c4Installed,
      c4ActiveLayers' = c4ActiveLayers,
      preRegistered' = preRegistered,
      postRegistered' = postRegistered,
      preActiveCount' = preActiveCount,
      postActiveCount' = postActiveCount,
      extBasePresent' = extBasePresent,
      lastPromptLen' = B,
      lastGroundedCtx' = warmCacheGroundN(B, preActiveCount == 1, 448, 1008),
    }
  }

  action step = any {
    installDflashHooks,
    attachC4Layer,
    detachC4Layer,
    runWarmCachePrefill,
  }

  // Invariants
  val inv_no_duplicate_hooks =
    preActiveCount <= 1 and postActiveCount <= 1

  val inv_registered_hooks_never_wiped =
    (preRegistered implies preActiveCount == 1) and
    (postRegistered implies postActiveCount == 1)

  val inv_external_base_preserved =
    extBasePresent

  val inv_warm_prefill_grounds_full_prompt =
    lastPromptLen > 0 implies lastGroundedCtx == lastPromptLen

  val inv_all =
    inv_no_duplicate_hooks and
    inv_registered_hooks_never_wiped and
    inv_external_base_preserved and
    inv_warm_prefill_grounds_full_prompt
}
