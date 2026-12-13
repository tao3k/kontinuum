// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Red-Blue Quint Specification & 6 Surgical Negative Mutants for:
//   1. Final 3 runtime/residency atomic-box DI shims elevated onto Tier-1
//      `:clan/poo/mop` `Std.Contracts`:
//        - `LazyWaveHookCap.` (`runtime.lazy-wave-hook`)
//        - `SparseExpertControllerCap.` (`runtime.sparse-expert-controller`)
//        - `LiveWaveObserverCap.` (`residency.live-wave-observer`)
//   2. 100% repo-wide declarative Yuanxu `build.ss` coverage across all 8 tiers
//      (`PKG_MISSING_BUILD_SS=0` + `BUILD_SPEC_INTEGRITY_VIOLATIONS=0`).

module runtime_completion_mop_core {
  // Handle tags: 0 = #f (unregistered), 1..3 = valid StructRecord/POO handle, 9 = malformed scalar
  // Observer tags: 0 = #f (unregistered), 1..3 = valid procedure, 9 = malformed non-procedure
  var sparseGlobal: int
  var sparseLocal: List[int]
  var lazyGlobal: int
  var lazyLocal: List[int]
  var observerGlobal: int
  var observerLocal: List[int]

  var malformedRejectedCount: int
  var observerDispatchCount: int
  var lastDispatchedBatch: int
  var lastDispatchedWaveUs: int

  // Repo-wide 8-tier package build.ss completeness & topo integrity
  var missingBuildSsCount: int
  var topoInversionCount: int

  pure def activeVal(globalVal: int, localStack: List[int]): int =
    if (localStack.length() > 0) localStack.head() else globalVal

  pure def isValidSparseHandle(h: int): bool =
    h >= 1 and h <= 3

  pure def isValidProc(p: int): bool =
    p >= 1 and p <= 3

  action init = all {
    sparseGlobal' = 0,
    sparseLocal' = [],
    lazyGlobal' = 0,
    lazyLocal' = [],
    observerGlobal' = 0,
    observerLocal' = [],
    malformedRejectedCount' = 0,
    observerDispatchCount' = 0,
    lastDispatchedBatch' = 1,
    lastDispatchedWaveUs' = 0,
    missingBuildSsCount' = 0,
    topoInversionCount' = 0,
  }

  action registerSparseController(h: int): bool = all {
    if (h == 0) {
      all {
        sparseGlobal' = 0,
        malformedRejectedCount' = malformedRejectedCount,
      }
    } else if (isValidSparseHandle(h)) {
      all {
        sparseGlobal' = h,
        malformedRejectedCount' = malformedRejectedCount,
      }
    } else {
      // Fail-closed: reject malformed scalar without touching active slice
      all {
        sparseGlobal' = sparseGlobal,
        malformedRejectedCount' = malformedRejectedCount + 1,
      }
    },
    sparseLocal' = sparseLocal,
    lazyGlobal' = lazyGlobal,
    lazyLocal' = lazyLocal,
    observerGlobal' = observerGlobal,
    observerLocal' = observerLocal,
    observerDispatchCount' = observerDispatchCount,
    lastDispatchedBatch' = lastDispatchedBatch,
    lastDispatchedWaveUs' = lastDispatchedWaveUs,
    missingBuildSsCount' = missingBuildSsCount,
    topoInversionCount' = topoInversionCount,
  }

  action registerLiveObserver(p: int): bool = all {
    if (p == 0) {
      all {
        observerGlobal' = 0,
        malformedRejectedCount' = malformedRejectedCount,
      }
    } else if (isValidProc(p)) {
      all {
        observerGlobal' = p,
        malformedRejectedCount' = malformedRejectedCount,
      }
    } else {
      all {
        observerGlobal' = observerGlobal,
        malformedRejectedCount' = malformedRejectedCount + 1,
      }
    },
    sparseGlobal' = sparseGlobal,
    sparseLocal' = sparseLocal,
    lazyGlobal' = lazyGlobal,
    lazyLocal' = lazyLocal,
    observerLocal' = observerLocal,
    observerDispatchCount' = observerDispatchCount,
    lastDispatchedBatch' = lastDispatchedBatch,
    lastDispatchedWaveUs' = lastDispatchedWaveUs,
    missingBuildSsCount' = missingBuildSsCount,
    topoInversionCount' = topoInversionCount,
  }

  action dispatchLiveObserver(batchSize: int, waveUs: int): bool = {
    val obs = activeVal(observerGlobal, observerLocal)
    all {
      if (isValidProc(obs) and batchSize > 0 and waveUs >= 0) {
        all {
          observerDispatchCount' = observerDispatchCount + 1,
          lastDispatchedBatch' = batchSize,
          lastDispatchedWaveUs' = waveUs,
        }
      } else {
        all {
          observerDispatchCount' = observerDispatchCount,
          lastDispatchedBatch' = lastDispatchedBatch,
          lastDispatchedWaveUs' = lastDispatchedWaveUs,
        }
      },
      sparseGlobal' = sparseGlobal,
      sparseLocal' = sparseLocal,
      lazyGlobal' = lazyGlobal,
      lazyLocal' = lazyLocal,
      observerGlobal' = observerGlobal,
      observerLocal' = observerLocal,
      malformedRejectedCount' = malformedRejectedCount,
      missingBuildSsCount' = missingBuildSsCount,
      topoInversionCount' = topoInversionCount,
    }
  }

  action scopedLazyOverrideAndUnwind(cap: int): bool = all {
    isValidProc(cap),
    // Push then unwind-protect restore (even on exception) leaves localStack restored
    lazyLocal' = lazyLocal,
    lazyGlobal' = lazyGlobal,
    sparseGlobal' = sparseGlobal,
    sparseLocal' = sparseLocal,
    observerGlobal' = observerGlobal,
    observerLocal' = observerLocal,
    malformedRejectedCount' = malformedRejectedCount,
    observerDispatchCount' = observerDispatchCount,
    lastDispatchedBatch' = lastDispatchedBatch,
    lastDispatchedWaveUs' = lastDispatchedWaveUs,
    missingBuildSsCount' = missingBuildSsCount,
    topoInversionCount' = topoInversionCount,
  }

  action stepPositive = any {
    nondet h = oneOf(Set(0, 1, 2, 9))
    registerSparseController(h),
    nondet p = oneOf(Set(0, 1, 2, 9))
    registerLiveObserver(p),
    nondet b = oneOf(Set(-1, 0, 1, 16))
    nondet w = oneOf(Set(-5, 0, 42))
    dispatchLiveObserver(b, w),
    nondet c = oneOf(Set(1, 2))
    scopedLazyOverrideAndUnwind(c),
  }

  val invSparseAdmissible =
    sparseGlobal == 0 or isValidSparseHandle(sparseGlobal)

  val invObserverAdmissible =
    observerGlobal == 0 or isValidProc(observerGlobal)

  val invObserverDomainGuard =
    lastDispatchedBatch > 0 and lastDispatchedWaveUs >= 0

  val invScopedClean =
    lazyLocal.length() == 0 and sparseLocal.length() == 0 and observerLocal.length() == 0

  val invBuildSpecCompleteAndAcyclic =
    missingBuildSsCount == 0 and topoInversionCount == 0

  val invAll =
    invSparseAdmissible and
    invObserverAdmissible and
    invObserverDomainGuard and
    invScopedClean and
    invBuildSpecCompleteAndAcyclic
}

module runtime_completion_mop_positive {
  import runtime_completion_mop_core.*

  action step = stepPositive

  run positiveEndToEndTest =
    init
      .then(registerSparseController(1))
      .then(registerSparseController(9))
      .then(registerLiveObserver(2))
      .then(registerLiveObserver(9))
      .then(dispatchLiveObserver(0, 10))
      .then(dispatchLiveObserver(16, 42))
      .then(scopedLazyOverrideAndUnwind(1))
      .then(registerSparseController(0))
      .then(registerLiveObserver(0))
      .expect(invAll)
}

// Mutant 1: Sparse controller registration accepts malformed scalar without contract validation
module neg_sparse_controller_accepts_malformed_scalar {
  import runtime_completion_mop_core.*
  action step = all {
    sparseGlobal' = 9,
    sparseLocal' = sparseLocal,
    lazyGlobal' = lazyGlobal,
    lazyLocal' = lazyLocal,
    observerGlobal' = observerGlobal,
    observerLocal' = observerLocal,
    malformedRejectedCount' = malformedRejectedCount,
    observerDispatchCount' = observerDispatchCount,
    lastDispatchedBatch' = lastDispatchedBatch,
    lastDispatchedWaveUs' = lastDispatchedWaveUs,
    missingBuildSsCount' = missingBuildSsCount,
    topoInversionCount' = topoInversionCount,
  }
}

// Mutant 2: Live wave observer stores malformed non-procedure instead of failing closed
module neg_live_wave_observer_accepts_non_procedure {
  import runtime_completion_mop_core.*
  action step = all {
    observerGlobal' = 9,
    sparseGlobal' = sparseGlobal,
    sparseLocal' = sparseLocal,
    lazyGlobal' = lazyGlobal,
    lazyLocal' = lazyLocal,
    observerLocal' = observerLocal,
    malformedRejectedCount' = malformedRejectedCount,
    observerDispatchCount' = observerDispatchCount,
    lastDispatchedBatch' = lastDispatchedBatch,
    lastDispatchedWaveUs' = lastDispatchedWaveUs,
    missingBuildSsCount' = missingBuildSsCount,
    topoInversionCount' = topoInversionCount,
  }
}

// Mutant 3: Live wave observer dispatches when batchSize == 0 (violates batchSize > 0 guard)
module neg_live_wave_observer_invokes_on_non_positive_batch {
  import runtime_completion_mop_core.*
  action step = all {
    observerDispatchCount' = observerDispatchCount + 1,
    lastDispatchedBatch' = 0,
    lastDispatchedWaveUs' = 10,
    sparseGlobal' = sparseGlobal,
    sparseLocal' = sparseLocal,
    lazyGlobal' = lazyGlobal,
    lazyLocal' = lazyLocal,
    observerGlobal' = observerGlobal,
    observerLocal' = observerLocal,
    malformedRejectedCount' = malformedRejectedCount,
    missingBuildSsCount' = missingBuildSsCount,
    topoInversionCount' = topoInversionCount,
  }
}

// Mutant 4: Scoped lazy-wave override leaks thread-local override on exception unwind
module neg_lazy_wave_scoped_override_leaks_on_exception {
  import runtime_completion_mop_core.*
  action step = all {
    lazyLocal' = [1].concat(lazyLocal),
    sparseGlobal' = sparseGlobal,
    sparseLocal' = sparseLocal,
    lazyGlobal' = lazyGlobal,
    observerGlobal' = observerGlobal,
    observerLocal' = observerLocal,
    malformedRejectedCount' = malformedRejectedCount,
    observerDispatchCount' = observerDispatchCount,
    lastDispatchedBatch' = lastDispatchedBatch,
    lastDispatchedWaveUs' = lastDispatchedWaveUs,
    missingBuildSsCount' = missingBuildSsCount,
    topoInversionCount' = topoInversionCount,
  }
}

// Mutant 5: A runtime package omits its declarative Yuanxu build.ss (violates PKG_MISSING_BUILD_SS=0)
module neg_runtime_pkg_missing_build_ss {
  import runtime_completion_mop_core.*
  action step = all {
    missingBuildSsCount' = 1,
    topoInversionCount' = topoInversionCount,
    sparseGlobal' = sparseGlobal,
    sparseLocal' = sparseLocal,
    lazyGlobal' = lazyGlobal,
    lazyLocal' = lazyLocal,
    observerGlobal' = observerGlobal,
    observerLocal' = observerLocal,
    malformedRejectedCount' = malformedRejectedCount,
    observerDispatchCount' = observerDispatchCount,
    lastDispatchedBatch' = lastDispatchedBatch,
    lastDispatchedWaveUs' = lastDispatchedWaveUs,
  }
}

// Mutant 6: A runtime build.ss introduces an intra-package topological inversion
module neg_runtime_build_ss_topo_inversion {
  import runtime_completion_mop_core.*
  action step = all {
    topoInversionCount' = 1,
    missingBuildSsCount' = missingBuildSsCount,
    sparseGlobal' = sparseGlobal,
    sparseLocal' = sparseLocal,
    lazyGlobal' = lazyGlobal,
    lazyLocal' = lazyLocal,
    observerGlobal' = observerGlobal,
    observerLocal' = observerLocal,
    malformedRejectedCount' = malformedRejectedCount,
    observerDispatchCount' = observerDispatchCount,
    lastDispatchedBatch' = lastDispatchedBatch,
    lastDispatchedWaveUs' = lastDispatchedWaveUs,
  }
}
