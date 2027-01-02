// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KdaStabilityAndReplayGateSafety {
  private import ScalarValues::*;

  requirement def CausalClampedLogDecayReq {
    doc /* gdn-safe-chunk-decay-weight fails closed on non-finite inputs and clamps log-diff into [-87.0, 0.0] so weights stay in [0.0, 1.0]. */
  }

  requirement def ZeroNan600BitDecayReq {
    doc /* verify-600bit-log-decay-stability rejects non-positive chunk lengths and non-finite decay bits while achieving zero NaN across 600 and 1200 bits. */
  }

  requirement def TwoReplayFreshInputAntiCheatReq {
    doc /* verify-tape-replay-fresh-input rejects empty buffers, oracle length mismatches, indistinguishable inputs, frozen caches, and overfit runners. */
  }

  part def KdaStabilityGateModule {
    attribute sourcePath : String = "kernel/tile-crucible/kda-stability-and-replay-gate.ss";
    attribute safeFloorNats : Real = -87.0;
    attribute p99DecayBits : Real = 600.0;
  }
}
