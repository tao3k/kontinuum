// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package EpistemicAnnihilationConfigSafety {
  private import ScalarValues::*;

  part def EpistemicAnnihilationConfigDomain {
    attribute minCutoffMilli : Integer = 18020;
    attribute maxCutoffMilli : Integer = 60000;
    attribute minCpsSramBytes : Integer = 8192;
    attribute maxCpsSramBytes : Integer = 65536;
    attribute requireZeroUlp : Boolean = true;
    attribute requireIdempotentQuotient : Boolean = true;
    attribute mimoFreezeEosSlots : Boolean = true;
  }

  requirement def ZeroUnsafeAnnihilationConfig {
    doc /* Four-dimensional epistemic annihilation configuration fails closed
           on sub-floor cutoffs, out-of-envelope SRAM or stream bounds,
           invalid quotient policies, insufficient Trace-JIT k-anonymity, or
           disabled 0-ULP / idempotent-quotient / EOS-freeze safety flags. */
  }
}
