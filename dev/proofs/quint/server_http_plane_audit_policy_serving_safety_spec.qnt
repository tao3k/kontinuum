// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module server_http_plane_audit_policy_serving_safety_spec {
  var routeTag: int
  var eventKindTag: int
  var detailLen: int
  var detailClean: bool
  var httpStatus: int
  var unsafeObserved: bool

  action init: bool = all {
    routeTag' = 1,
    eventKindTag' = 6,
    detailLen' = 11,
    detailClean' = true,
    httpStatus' = 200,
    unsafeObserved' = false,
  }

  action stepValid(rt: int, ek: int, dl: int, clean: bool, hs: int): bool = all {
    rt >= 1,
    rt <= 4,
    ek >= 1,
    ek <= 6,
    dl >= 1,
    dl <= 1024,
    clean == true,
    hs >= 100,
    hs <= 599,
    routeTag' = rt,
    eventKindTag' = ek,
    detailLen' = dl,
    detailClean' = clean,
    httpStatus' = hs,
    unsafeObserved' = if (rt < 1 or rt > 4 or ek < 1 or ek > 6 or dl < 1 or dl > 1024 or not(clean) or hs < 100 or hs > 599) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(1, 6, 11, true, 200),
    stepValid(2, 3, 24, true, 200),
    stepValid(3, 1, 64, true, 201),
    stepValid(4, 4, 1024, true, 200),
  }

  val invAll: bool =
    routeTag >= 1 and routeTag <= 4 and
    eventKindTag >= 1 and eventKindTag <= 6 and
    detailLen >= 1 and detailLen <= 1024 and
    detailClean and
    httpStatus >= 100 and httpStatus <= 599 and
    not(unsafeObserved)
}
