// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module server_idwr_mesh_cluster_router_policy_safety_spec {
  var portNum: int
  var httpStatus: int
  var maxFailover: int
  var hopByHopFiltered: bool
  var emmuNativeOnly: bool
  var unsafeObserved: bool

  action init = all {
    portNum' = 8080,
    httpStatus' = 200,
    maxFailover' = 2,
    hopByHopFiltered' = true,
    emmuNativeOnly' = true,
    unsafeObserved' = false,
  }

  action stepRoute(pn: int, st: int, mf: int, hbf: bool, eno: bool): bool = all {
    portNum' = pn,
    httpStatus' = st,
    maxFailover' = mf,
    hopByHopFiltered' = hbf,
    emmuNativeOnly' = eno,
    unsafeObserved' = if (pn < 1 or pn > 65535 or st < 100 or st > 599 or mf < 0 or mf > 16 or not(hbf) or not(eno)) true else unsafeObserved,
  }

  action step = any {
    stepRoute(8080, 200, 2, true, true),
    stepRoute(80, 503, 3, true, true),
    stepRoute(65535, 502, 0, true, true),
  }

  val invPort = portNum >= 1 and portNum <= 65535
  val invStatus = httpStatus >= 100 and httpStatus <= 599
  val invPolicy = maxFailover >= 0 and maxFailover <= 16 and hopByHopFiltered and emmuNativeOnly
  val invAll = invPort and invStatus and invPolicy and not(unsafeObserved)
}
