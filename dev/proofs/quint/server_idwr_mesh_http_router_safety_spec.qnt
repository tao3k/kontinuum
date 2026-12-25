// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module server_idwr_mesh_http_router_safety_spec {
  var contentLen: int
  var utf8Bytes: int
  var tenantId: int
  var crlfSafe: bool
  var unsafeObserved: bool

  action init: bool = all {
    contentLen' = 0,
    utf8Bytes' = 0,
    tenantId' = 1001,
    crlfSafe' = true,
    unsafeObserved' = false,
  }

  action stepValid(cl: int, ub: int, tid: int, safe: bool): bool = all {
    cl >= 0,
    cl <= 67108864,
    ub >= 0,
    tid >= 1,
    tid <= 4294967295,
    safe == true,
    contentLen' = cl,
    utf8Bytes' = ub,
    tenantId' = tid,
    crlfSafe' = safe,
    unsafeObserved' = if (cl < 0 or cl > 67108864 or ub < 0 or tid < 1 or not(safe)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(0, 0, 1001, true),
    stepValid(128, 128, 2002, true),
    stepValid(65536, 65536, 4096, true),
    stepValid(67108864, 67108864, 1001, true),
  }

  val invAll: bool =
    contentLen >= 0 and
    contentLen <= 67108864 and
    utf8Bytes >= 0 and
    tenantId >= 1 and
    crlfSafe and
    not(unsafeObserved)
}
