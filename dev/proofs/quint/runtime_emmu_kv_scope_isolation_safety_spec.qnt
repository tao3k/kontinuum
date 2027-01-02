// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module runtime_emmu_kv_scope_isolation_safety_spec {
  var domainId: int
  var principalId: int
  var restrictionId: int
  var producerId: int
  var delimClean: bool
  var admitted: bool
  var unsafeObserved: bool

  action init: bool = all {
    domainId' = 1,
    principalId' = 1,
    restrictionId' = 1,
    producerId' = 1,
    delimClean' = true,
    admitted' = true,
    unsafeObserved' = false,
  }

  action stepValid(d: int, p: int, r: int, pk: int, clean: bool): bool = all {
    d >= 1,
    p >= 1,
    r >= 1,
    pk >= 1,
    clean == true,
    domainId' = d,
    principalId' = p,
    restrictionId' = r,
    producerId' = pk,
    delimClean' = clean,
    admitted' = (d == 1 and p == 1 and r == 1 and pk == 1 and clean),
    unsafeObserved' = if (d < 1 or p < 1 or r < 1 or pk < 1 or not(clean)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(1, 1, 1, 1, true),
    stepValid(2, 1, 1, 1, true),
    stepValid(1, 2, 1, 1, true),
    stepValid(1, 1, 2, 1, true),
    stepValid(1, 1, 1, 2, true),
  }

  val invAll: bool =
    domainId >= 1 and
    principalId >= 1 and
    restrictionId >= 1 and
    producerId >= 1 and
    delimClean and
    (admitted == (domainId == 1 and principalId == 1 and restrictionId == 1 and producerId == 1)) and
    not(unsafeObserved)
}
