// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module std_contracts_epistemic_sediment_port_safety_spec {
  var globalSedId: int
  var overrideKind: int
  var activeSedId: int
  var casWins: int
  var remoteRegId: int
  var unsafeObserved: bool

  action init = all {
    globalSedId' = 0,
    overrideKind' = 0,
    activeSedId' = 0,
    casWins' = 0,
    remoteRegId' = 0,
    unsafeObserved' = false,
  }

  action casRegisterGlobal(expectedId: int, newId: int): bool = all {
    newId >= 1,
    newId <= 2,
    expectedId == globalSedId,
    val nextActive = if (overrideKind == 0) newId else if (overrideKind == 1) 0 else 3
    all {
      globalSedId' = newId,
      overrideKind' = overrideKind,
      activeSedId' = nextActive,
      casWins' = casWins + 1,
      remoteRegId' = remoteRegId,
      unsafeObserved' = if ((overrideKind == 1 and nextActive != 0) or (overrideKind == 0 and nextActive != newId)) true else unsafeObserved,
    }
  }

  action setOverride(kind: int): bool = all {
    kind >= 0,
    kind <= 2,
    val nextActive = if (kind == 0) globalSedId else if (kind == 1) 0 else 3
    all {
      globalSedId' = globalSedId,
      overrideKind' = kind,
      activeSedId' = nextActive,
      casWins' = casWins,
      remoteRegId' = remoteRegId,
      unsafeObserved' = if ((kind == 1 and nextActive != 0) or (kind == 2 and nextActive != 3)) true else unsafeObserved,
    }
  }

  action registerRemote(rid: int): bool = all {
    rid >= 0,
    rid <= 2,
    globalSedId' = globalSedId,
    overrideKind' = overrideKind,
    activeSedId' = activeSedId,
    casWins' = casWins,
    remoteRegId' = rid,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    casRegisterGlobal(0, 1),
    casRegisterGlobal(1, 2),
    setOverride(0),
    setOverride(1),
    setOverride(2),
    registerRemote(1),
    registerRemote(0),
  }

  val invScopedDisableNoLeak = (overrideKind == 1) implies (activeSedId == 0)
  val invNoOverrideReflectsGlobal = (overrideKind == 0) implies (activeSedId == globalSedId)
  val invScopedCapWins = (overrideKind == 2) implies (activeSedId == 3)
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invScopedDisableNoLeak and invNoOverrideReflectsGlobal and invScopedCapWins and invNoUnsafe
}
