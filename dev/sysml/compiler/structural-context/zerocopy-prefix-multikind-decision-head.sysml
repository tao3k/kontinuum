// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ZeroCopyPrefixMultiKindDecisionHead {
  doc /* Ceiling XXX (M22-M25): Zero-Copy GPU-to-GPU Hidden-State Handoff,
         LM-Head-Free Cross-Turn M15 Prefix-Anchor Reuse, Universal Multi-Kind
         DecisionHeadProfile Metal Execution, and Canonical Mode Closure. */

  private import ScalarValues::*;

  part def ZeroCopyHiddenHandoff {
    doc /* LM-head-free backbone forward (run_lmhead = 0) writing post-RMSNorm
           hidden states into b-h and copying directly to mounted decision-head
           act-buf via gpu-prog-copy-buf! with zero host f32vector round-trips. */
    attribute lmHeadVocabCallsOnHead : Integer;
    attribute hostHiddenRoundTrips : Integer;
    attribute gpuBlitHandoffs : Integer;
    attribute parityFlips : Integer;
  }

  part def PrefixAnchorCache {
    doc /* Multi-turn M15 GDN Pool prefix-anchor cache maintaining a dedicated
           prefix slot distinct from per-turn query slots so repeated system and
           cumulative state prefixes are restored rather than re-prefilled. */
    attribute poolCapacity : Integer;
    attribute prefixSlotId : Integer;
    attribute qSlotId : Integer;
    attribute prefixClobbers : Integer;
    attribute slotLeaks : Integer;
  }

  part def MultiKindDecisionHeadEngine {
    doc /* Profile-driven CPU and Metal UMA tape engine supporting all three
           DecisionHeadKindSymbol architectures (option-set-interactor-bilinear,
           linear-probe, mlp-verifier) and canonical decision-head mode. */
    attribute headKind : String;
    attribute activation : String;
    attribute weightBufKind : Integer;
    attribute weightResetClobbers : Integer;
    attribute weightReloads : Integer;
  }

  requirement <'REQ-ZPMD-1'> ZeroCopyHiddenStateAndLmHeadFreeReq {
    doc /* Decision-head query and option hidden-state extraction MUST execute
           backbone forward passes with run_lmhead = 0 (skipping full-vocabulary
           argmax) and copy hidden rows directly from backbone b-h to mounted
           decision-head act-buf in Metal UMA without host f32vector readback or
           re-upload (lmHeadVocabCallsOnHead == 0, hostHiddenRoundTrips == 0,
           parityFlips == 0). */
  }

  requirement <'REQ-ZPMD-2'> CrossTurnPrefixAnchorCacheSafetyReq {
    doc /* Multi-turn decision-head scoring MUST pin shared token prefixes in an
           M15 GDN Pool anchor slot distinct from the per-turn query fork slot,
           inject only delta tokens on prefix hit, reset cleanly on prefix
           mismatch, and release all per-turn query slots via unwind-protect
           (prefixClobbers == 0, slotLeaks == 0). */
  }

  requirement <'REQ-ZPMD-3'> UniversalMultiKindDecisionHeadProfileReq {
    doc /* Models.profile DecisionHeadProfile and Reasoning.temporal-causality
           CPU and Metal engines MUST execute all declared DecisionHeadKindSymbol
           variants (option-set-interactor-bilinear, linear-probe, mlp-verifier)
           with profile-driven activations (gelu-exact, silu, relu), sharedResident
           reset-immune weight buffers, and <= 1e-3 Metal-vs-CPU parity
           (weightResetClobbers == 0, parityFlips == 0). */
  }

  requirement <'REQ-ZPMD-4'> CanonicalFactProjectionModeClosureReq {
    doc /* Certified non-autoregressive decision-head projection MUST use the
           canonical fact-projection-mode symbol decision-head across Profiles.Config
           and Reasoning.temporal-causality with zero stale alias shims and zero
           weight reloads across hot policy switches (weightReloads == 0). */
  }
}
