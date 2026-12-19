// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumWaveBoundaryDriftSafety {
  private import ScalarValues::*;

  part def WaveBoundaryVerifier {
    attribute sourceModule : String = "kernel/tile-crucible/wave-boundary.ss";
    attribute maxLnZDriftMilli : Integer = 20;
    attribute tauCertMilliNats : Integer = 105;
    attribute maxSramBytes : Integer = 32768;
    attribute maxIcacheOps : Integer = 64;
    attribute forbidSilentCrossTier : Boolean = true;
    attribute forbidSpoofedBooleans : Boolean = true;
    attribute forbidNonFiniteTiming : Boolean = true;
  }

  requirement def WaveBoundaryDriftSafetyReq {
    doc /* Three-horizon Shannon boundary verifier must fail closed on non-finite
           timing/metrics, spoofed non-boolean flags, negative SRAM/icache,
           silent cross-tier edges, and distortion-risk ceiling breaches. */
  }
}
