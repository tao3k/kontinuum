// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module profiles_config_types_and_domain_safety_spec {
  var kindCode: int
  var schemaVersion: int
  var selfAlias: bool
  var aliasHitsRetired: bool
  var concreteId: bool
  var unsafeObserved: bool

  action init = all {
    kindCode' = 0,
    schemaVersion' = 1,
    selfAlias' = false,
    aliasHitsRetired' = false,
    concreteId' = true,
    unsafeObserved' = false,
  }

  action stepDomain(kc: int, ver: int, sa: bool, ahr: bool, cid: bool): bool = all {
    kindCode' = kc,
    schemaVersion' = ver,
    selfAlias' = sa,
    aliasHitsRetired' = ahr,
    concreteId' = cid,
    unsafeObserved' = if (kc < 0 or kc > 2 or ver <= 0 or sa or ahr or not(cid)) true else unsafeObserved,
  }

  action step = any {
    stepDomain(0, 3, false, false, true),
    stepDomain(1, 1, false, false, true),
    stepDomain(2, 1, false, false, true),
  }

  val invKind = kindCode >= 0 and kindCode <= 2
  val invVersion = schemaVersion >= 1
  val invNoConflict = not(selfAlias) and not(aliasHitsRetired) and concreteId
  val invAll = invKind and invVersion and invNoConflict and not(unsafeObserved)
}
