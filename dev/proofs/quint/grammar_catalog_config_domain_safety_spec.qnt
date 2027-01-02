// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `profiles/config/grammar-catalog.ss`:
//   - Canonical traversal-free profile-id and active grammar IDs (unique, <= 64, default included).
//   - Bounded LR automaton ceilings: maxLrStates in [16, 4096], maxProductions in [8, 2048],
//     maxCompileMs in [1, 50], minSeen in [2, 64], cachedStepUs in [1, 50].
//   - Fail-closed R1-hard promotion firewall, BPE roundtrip, turn-pin, and zero-hot-path-IPC flags.

module grammar_catalog_config_domain_safety_spec {
  var validatedCount: int
  var rejectedCount: int
  var maxLrStates: int
  var maxProductions: int
  var unsafeCatalog: bool

  pure def catalogValid(lrStates: int, prods: int, compileMs: int,
                        minSeen: int, stepUs: int,
                        safeIds: bool, defInActive: bool, uniqueIds: bool,
                        reqSc: bool, reqBpe: bool, pin: bool, noIpc: bool): bool =
    lrStates >= 16 and lrStates <= 4096 and
    prods >= 8 and prods <= 2048 and
    compileMs >= 1 and compileMs <= 50 and
    minSeen >= 2 and minSeen <= 64 and
    stepUs >= 1 and stepUs <= 50 and
    safeIds and defInActive and uniqueIds and
    reqSc and reqBpe and pin and noIpc

  action init = all {
    validatedCount' = 0,
    rejectedCount' = 0,
    maxLrStates' = 4096,
    maxProductions' = 1024,
    unsafeCatalog' = false,
  }

  action applyValidCatalog(lrStates: int, prods: int, compileMs: int,
                           minSeen: int, stepUs: int): bool = all {
    catalogValid(lrStates, prods, compileMs, minSeen, stepUs,
                 true, true, true, true, true, true, true),
    validatedCount' = validatedCount + 1,
    rejectedCount' = rejectedCount,
    maxLrStates' = lrStates,
    maxProductions' = prods,
    unsafeCatalog' = if (rejectedCount < 0) true else unsafeCatalog,
  }

  action rejectUnsafeCatalog(lrStates: int, prods: int, compileMs: int,
                             minSeen: int, stepUs: int,
                             safeIds: bool, defInActive: bool, uniqueIds: bool,
                             reqSc: bool, reqBpe: bool, pin: bool, noIpc: bool): bool = all {
    not(catalogValid(lrStates, prods, compileMs, minSeen, stepUs,
                     safeIds, defInActive, uniqueIds, reqSc, reqBpe, pin, noIpc)),
    validatedCount' = validatedCount,
    rejectedCount' = rejectedCount + 1,
    maxLrStates' = maxLrStates,
    maxProductions' = maxProductions,
    unsafeCatalog' = unsafeCatalog,
  }

  action step = any {
    nondet lr = oneOf(Set(16, 512, 4096))
    nondet pr = oneOf(Set(8, 256, 2048))
    nondet ms = oneOf(Set(1, 25, 50))
    nondet seen = oneOf(Set(2, 8, 64))
    nondet us = oneOf(Set(1, 20, 50))
    applyValidCatalog(lr, pr, ms, seen, us),
    nondet lr = oneOf(Set(15, 4096, 4097))
    nondet pr = oneOf(Set(7, 1024, 2049))
    nondet ms = oneOf(Set(0, 50, 51))
    nondet seen = oneOf(Set(1, 2, 65))
    nondet us = oneOf(Set(0, 50, 51))
    nondet sids = oneOf(Set(true, false))
    nondet defIn = oneOf(Set(true, false))
    nondet uniq = oneOf(Set(true, false))
    nondet rsc = oneOf(Set(true, false))
    nondet rbpe = oneOf(Set(true, false))
    nondet pin = oneOf(Set(true, false))
    nondet nipc = oneOf(Set(true, false))
    rejectUnsafeCatalog(lr, pr, ms, seen, us, sids, defIn, uniq, rsc, rbpe, pin, nipc),
  }

  val invLrBounds = maxLrStates >= 16 and maxLrStates <= 4096
  val invProdBounds = maxProductions >= 8 and maxProductions <= 2048
  val invCounters = validatedCount >= 0 and rejectedCount >= 0
  val invNoUnsafeCatalog = not(unsafeCatalog)

  val invAll = invLrBounds and invProdBounds and invCounters and invNoUnsafeCatalog
}
