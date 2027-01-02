// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/platform-catalog-port-capability.ss`
// (Target: `platform-catalog-port-geometry-and-det-safety`).

module platform_catalog_port_geometry_and_det_safety_spec {
  var kvDim: int
  var kvDtype: int
  var formatKind: int
  var detFlag: int
  var slotBytes: int
  var unsafeObserved: bool

  action init = all {
    kvDim' = 128,
    kvDtype' = 0,
    formatKind' = 1,
    detFlag' = 1,
    slotBytes' = 1024,
    unsafeObserved' = false,
  }

  action queryCatalogGeometry(nextDim: int, nextDtype: int, nextFmt: int, nextDet: int): bool = all {
    nextDim >= 32,
    nextDim % 32 == 0,
    nextDtype >= 0,
    nextDtype <= 6,
    nextFmt >= 0,
    nextFmt <= 2,
    nextDet >= -1,
    nextDet <= 1,
    kvDim' = nextDim,
    kvDtype' = nextDtype,
    formatKind' = nextFmt,
    detFlag' = nextDet,
    slotBytes' = if (nextDtype == 6) 2 * nextDim + 4 * (nextDim / 32)
                 else if (nextDtype == 0) 8 * nextDim
                 else 4 * nextDim,
    unsafeObserved' = if (nextFmt < 0 or nextFmt > 2 or nextDet < -1 or nextDet > 1) true else unsafeObserved,
  }

  action step = any {
    nondet d = oneOf(Set(64, 128, 256))
    nondet dt = oneOf(Set(0, 1, 6))
    nondet fm = oneOf(Set(0, 1, 2))
    nondet df = oneOf(Set(-1, 0, 1))
    queryCatalogGeometry(d, dt, fm, df),
  }

  val invAll =
    kvDim >= 32 and kvDim % 32 == 0 and
    kvDtype >= 0 and kvDtype <= 15 and
    formatKind >= 0 and formatKind <= 2 and
    detFlag >= -1 and detFlag <= 1 and
    slotBytes > 0 and
    not(unsafeObserved)
}
