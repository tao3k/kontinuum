// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package AscendDavinciUbCubeRouterSafety {
  private import ScalarValues::*;

  requirement def PingPongBankDisjointnessReq {
    doc /* ascend-ping-pong-ub-banks assigns disjoint cube and vector banks in {0, 1} for every stage index. */
  }

  requirement def GqaDivisibilityAndFinitePhysicsReq {
    doc /* solve-ascend-davinci-attn-island fails closed on indivisible folded GQA ratios, non-positive geometry, or invalid physics. */
  }

  requirement def UbAndTdpParetoGateReq {
    doc /* Cube dispatch activates iff M_eff >= 16, UB <= 256 KiB, power <= 35000 mW TDP, and Cube beats Vector on both us and uJ. */
  }

  part def AscendDavinciUbCubeRouterModule {
    attribute sourcePath : String = "kernel/tile-schedule/ascend-davinci-ub-cube-router.ss";
    attribute ubCapacityKib : Integer = 256;
    attribute tdpCapMw : Integer = 35000;
    attribute cubeFractalM : Integer = 16;
  }
}
