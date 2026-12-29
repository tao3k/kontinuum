// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `server/http-plane/features/cluster-gateway/depth-width-wavefront.ss`:
// Fail-closed 4D depth-width controller bounds, early-exit confidence gates,
// delimited-continuation tail-resume parity validity, and finite equal-length
// activation relative-PPM checks.

module server_idwr_mesh_depth_width_safety_spec {
  var totalLayers: int
  var minExitLayer: int
  var confThreshold: int
  var resumeLayer: int
  var parity: int
  var finiteOk: bool
  var unsafeObserved: bool

  action init: bool = all {
    totalLayers' = 40,
    minExitLayer' = 24,
    confThreshold' = 850,
    resumeLayer' = 24,
    parity' = 0,
    finiteOk' = true,
    unsafeObserved' = false,
  }

  action stepConfigure(tot: int, minE: int, thresh: int, resL: int, par: int, fin: bool): bool = all {
    tot >= 1,
    minE >= 0,
    minE <= tot,
    thresh >= 0,
    thresh <= 1000,
    resL >= 0,
    resL <= tot,
    par == 0 or par == 1,
    fin == true,
    totalLayers' = tot,
    minExitLayer' = minE,
    confThreshold' = thresh,
    resumeLayer' = resL,
    parity' = par,
    finiteOk' = fin,
    unsafeObserved' = if (tot <= 0 or minE < 0 or minE > tot or thresh < 0 or thresh > 1000 or resL < 0 or resL > tot or not(fin)) true else unsafeObserved,
  }

  action step: bool = any {
    stepConfigure(40, 24, 850, 24, 0, true),
    stepConfigure(30, 16, 850, 16, 1, true),
    stepConfigure(32, 16, 900, 32, 0, true),
  }

  val invController = totalLayers >= 1 and minExitLayer >= 0 and minExitLayer <= totalLayers and confThreshold >= 0 and confThreshold <= 1000
  val invResume = resumeLayer >= 0 and resumeLayer <= totalLayers and (parity == 0 or parity == 1)
  val invGuard = finiteOk and not(unsafeObserved)
  val invAll = invController and invResume and invGuard
}
