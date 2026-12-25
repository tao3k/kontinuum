// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module ordered_egraph_cps_mimo_zero_ulp_safety_spec {
  var phaseCode: int         // 1=dense-projection, 2=attention-or-gdn, 3=routed-moe
  var primaryRows: int       // 1..8
  var totalRows: int         // 1..8
  var alienKvRows: int       // 0
  var launchedTgs: int       // 1..maxResident
  var maxResident: int       // gpuCores * kResident
  var sliceUs: int           // 0..1500
  var fenceOk: bool
  var cartridgeBytes: int    // 1..256
  var kAnon: int             // >= 8
  var unsafeObserved: bool

  action init = all {
    phaseCode' = 1,
    primaryRows' = 1,
    totalRows' = 4,
    alienKvRows' = 0,
    launchedTgs' = 16,
    maxResident' = 32,
    sliceUs' = 600,
    fenceOk' = true,
    cartridgeBytes' = 128,
    kAnon' = 8,
    unsafeObserved' = false,
  }

  action scheduleAndAdmitStep = {
    nondet ph = oneOf(Set(1, 2, 3))
    nondet pr = oneOf(Set(1, 2, 4))
    nondet tot = oneOf(Set(4, 6, 8))
    nondet tgs = oneOf(Set(8, 16, 32))
    nondet sl = oneOf(Set(200, 900, 1500))
    nondet cb = oneOf(Set(64, 192, 256))
    nondet ka = oneOf(Set(8, 16, 32))
    all {
      tot >= pr,
      phaseCode' = ph,
      primaryRows' = pr,
      totalRows' = tot,
      alienKvRows' = 0,
      launchedTgs' = tgs,
      maxResident' = 32,
      sliceUs' = sl,
      fenceOk' = true,
      cartridgeBytes' = cb,
      kAnon' = ka,
      unsafeObserved' = if (ph < 1 or ph > 3 or pr < 1 or tot > 8 or tgs <= 0 or tgs > 32 or sl < 0 or sl > 1500 or cb <= 0 or cb > 256 or ka < 8) true else unsafeObserved,
    }
  }

  action step = scheduleAndAdmitStep

  val invAll =
    not(unsafeObserved) and
    phaseCode >= 1 and phaseCode <= 3 and
    primaryRows >= 1 and totalRows >= primaryRows and totalRows <= 8 and
    alienKvRows == 0 and
    launchedTgs >= 1 and launchedTgs <= maxResident and
    sliceUs >= 0 and sliceUs <= 1500 and
    fenceOk and
    cartridgeBytes >= 1 and cartridgeBytes <= 256 and
    kAnon >= 8
}
