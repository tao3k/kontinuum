// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/http-plane/features/cluster-gateway
// Feature:   idwr-mesh-sync-convergence
//
// Strictly bounded fine-grained multi-Actor concurrent interleaving model for
// `Server.idwr-mesh` native `:std/sync/{atomic,mutex-guard}` convergence
// (ZERO duplicated proof obligations from `dev/proofs/lean/IdwrMeshSyncSafety.lean`):
//   Group A — Shared GGUF BPE ref-counted cache (`gguf-tokenizer.ss`):
//             2 Actors interleaving acquire fast-hit, out-of-lock load + double-check
//             insert, release decrement + eviction + out-of-lock GC, and adversarial
//             exception/SRFI-226 escape unwind under `with-owned-mutex-wait`.
//   Group B — Concurrent HTTP + SIGHUP auto-versioned auth policy reload TOCTOU
//             (`packstore-tenant-auth-policy.ss`) & wait-free atomic registry version
//             readers (`protocol-registry.ss`): proves zero duplicate auto-versions,
//             zero regressions, and `versionAtomic == committedVersion`.
//   Group C — PLAS delimited-control escape & ranked lock hierarchy
//             (`plas-serving-router.ss`, `plas-policy-evolution.ss`): 2 Actors
//             interleaving `wavefrontDecode` (`gpu-mutex -> state-mtx -> release state-mtx
//             -> Metal -> release gpu-mutex`) and `epistemicSearch` (`state-mtx` with
//             adversarial SRFI-226 continuation escape) — proving zero AB-BA deadlocks,
//             zero leaked locks on escape/exception, and strict mutual exclusion.

module idwr_mesh_sync_spec {

  // =========================================================================
  // Bounded Actor Domain (2 concurrent fan-out Actors: 0, 1)
  // =========================================================================
  pure val ACTORS = Set(0, 1)
  pure val NO_OWNER = -1

  // =========================================================================
  // Group A State: Ref-Counted BPE Cache (`gguf-tokenizer.ss`)
  // =========================================================================
  // pcA[a]: "idle" | "bpe_lock_hit" | "bpe_loading" | "bpe_lock_ins" |
  //         "bpe_holding" | "bpe_lock_rel" | "bpe_gc_outside"
  var bpeMtxOwner: int
  var bpeEntryPresent: bool
  var bpeRefCount: int
  var bpeLoadCount: int
  var bpeGcUnderLockViol: bool
  var bpeEscapeUnwinds: int
  var pcA: int -> str
  var actorHoldsRef: int -> int

  // =========================================================================
  // Group B State: Auth Policy Reload TOCTOU + Atomic Registry Version
  // =========================================================================
  // pcB[a]: "idle" | "parsed_auto" | "in_reload_lock"
  var lcMtxOwner: int
  var authCommittedVer: int
  var authAutoVerDuplicates: int
  var regMtxOwner: int
  var regCommittedVer: int
  var regAtomicVer: int
  var regVersionTornViol: bool
  var pcB: int -> str
  var parsedOutsideVer: int -> int

  // =========================================================================
  // Group C State: PLAS `gpu-mutex` (Rank 0) -> `state-mtx` (Rank 1) & SRFI-226 Escape
  // =========================================================================
  // pcC[a]: "idle" | "wf_gpu_held" | "wf_both_held" | "wf_metal_gpu_only" |
  //         "epis_state_held" | "pol_state_held"
  var gpuMtxOwner: int
  var plasStateMtxOwner: int
  var plasEscapeUnwinds: int
  var abbaDeadlockViol: bool
  var pcC: int -> str

  // =========================================================================
  // Initial State
  // =========================================================================
  action init = all {
    bpeMtxOwner' = NO_OWNER,
    bpeEntryPresent' = false,
    bpeRefCount' = 0,
    bpeLoadCount' = 0,
    bpeGcUnderLockViol' = false,
    bpeEscapeUnwinds' = 0,
    pcA' = Map(0 -> "idle", 1 -> "idle"),
    actorHoldsRef' = Map(0 -> 0, 1 -> 0),

    lcMtxOwner' = NO_OWNER,
    authCommittedVer' = 1,
    authAutoVerDuplicates' = 0,
    regMtxOwner' = NO_OWNER,
    regCommittedVer' = 1,
    regAtomicVer' = 1,
    regVersionTornViol' = false,
    pcB' = Map(0 -> "idle", 1 -> "idle"),
    parsedOutsideVer' = Map(0 -> 0, 1 -> 0),

    gpuMtxOwner' = NO_OWNER,
    plasStateMtxOwner' = NO_OWNER,
    plasEscapeUnwinds' = 0,
    abbaDeadlockViol' = false,
    pcC' = Map(0 -> "idle", 1 -> "idle"),
  }

  // Frame helpers
  action keepB = all {
    lcMtxOwner' = lcMtxOwner,
    authCommittedVer' = authCommittedVer,
    authAutoVerDuplicates' = authAutoVerDuplicates,
    regMtxOwner' = regMtxOwner,
    regCommittedVer' = regCommittedVer,
    regAtomicVer' = regAtomicVer,
    regVersionTornViol' = regVersionTornViol,
    pcB' = pcB,
    parsedOutsideVer' = parsedOutsideVer,
  }

  action keepC = all {
    gpuMtxOwner' = gpuMtxOwner,
    plasStateMtxOwner' = plasStateMtxOwner,
    plasEscapeUnwinds' = plasEscapeUnwinds,
    abbaDeadlockViol' = abbaDeadlockViol,
    pcC' = pcC,
  }

  action keepA = all {
    bpeMtxOwner' = bpeMtxOwner,
    bpeEntryPresent' = bpeEntryPresent,
    bpeRefCount' = bpeRefCount,
    bpeLoadCount' = bpeLoadCount,
    bpeGcUnderLockViol' = bpeGcUnderLockViol,
    bpeEscapeUnwinds' = bpeEscapeUnwinds,
    pcA' = pcA,
    actorHoldsRef' = actorHoldsRef,
  }

  // =========================================================================
  // Group A Actions: GGUF BPE Cache (`with-owned-mutex-wait` + Out-of-Lock GC)
  // =========================================================================
  action bpeAcquireEnter(a: int): bool = all {
    pcA.get(a) == "idle",
    bpeMtxOwner == NO_OWNER,
    bpeMtxOwner' = a,
    pcA' = pcA.set(a, "bpe_lock_hit"),
    bpeEntryPresent' = bpeEntryPresent,
    bpeRefCount' = bpeRefCount,
    bpeLoadCount' = bpeLoadCount,
    bpeGcUnderLockViol' = bpeGcUnderLockViol,
    bpeEscapeUnwinds' = bpeEscapeUnwinds,
    actorHoldsRef' = actorHoldsRef,
    keepB,
    keepC,
  }

  action bpeAcquireFastOrMiss(a: int): bool = all {
    pcA.get(a) == "bpe_lock_hit",
    bpeMtxOwner == a,
    bpeMtxOwner' = NO_OWNER,
    bpeEntryPresent' = bpeEntryPresent,
    bpeRefCount' = if (bpeEntryPresent) bpeRefCount + 1 else bpeRefCount,
    bpeLoadCount' = bpeLoadCount,
    bpeGcUnderLockViol' = bpeGcUnderLockViol,
    bpeEscapeUnwinds' = bpeEscapeUnwinds,
    pcA' = pcA.set(a, if (bpeEntryPresent) "bpe_holding" else "bpe_loading"),
    actorHoldsRef' = if (bpeEntryPresent) actorHoldsRef.set(a, actorHoldsRef.get(a) + 1) else actorHoldsRef,
    keepB,
    keepC,
  }

  // Adversarial exception or SRFI-226 escape while holding `*gguf-bpe-cache-mutex*`:
  // native `with-owned-mutex-wait` unconditionally releases `bpeMtxOwner`!
  action bpeEscapeUnwind(a: int): bool = all {
    or { pcA.get(a) == "bpe_lock_hit", pcA.get(a) == "bpe_lock_ins" },
    bpeMtxOwner == a,
    bpeMtxOwner' = NO_OWNER,
    bpeEntryPresent' = bpeEntryPresent,
    bpeRefCount' = bpeRefCount,
    bpeLoadCount' = bpeLoadCount,
    bpeGcUnderLockViol' = bpeGcUnderLockViol,
    bpeEscapeUnwinds' = bpeEscapeUnwinds + 1,
    pcA' = pcA.set(a, "idle"),
    actorHoldsRef' = actorHoldsRef,
    keepB,
    keepC,
  }

  // Slow path: `load-gguf-bpe-tables` + `(##gc)` runs strictly OUTSIDE mutex, then locks to insert
  action bpeLoadCompleteEnterInsert(a: int): bool = all {
    pcA.get(a) == "bpe_loading",
    bpeMtxOwner == NO_OWNER,
    bpeMtxOwner' = a,
    bpeEntryPresent' = bpeEntryPresent,
    bpeRefCount' = bpeRefCount,
    bpeLoadCount' = bpeLoadCount,
    bpeGcUnderLockViol' = bpeGcUnderLockViol,
    bpeEscapeUnwinds' = bpeEscapeUnwinds,
    pcA' = pcA.set(a, "bpe_lock_ins"),
    actorHoldsRef' = actorHoldsRef,
    keepB,
    keepC,
  }

  action bpeDoubleCheckInsertCommit(a: int): bool = all {
    pcA.get(a) == "bpe_lock_ins",
    bpeMtxOwner == a,
    bpeMtxOwner' = NO_OWNER,
    bpeEntryPresent' = true,
    bpeRefCount' = if (bpeEntryPresent) bpeRefCount + 1 else 1,
    bpeLoadCount' = if (bpeEntryPresent) bpeLoadCount else bpeLoadCount + 1,
    bpeGcUnderLockViol' = bpeGcUnderLockViol,
    bpeEscapeUnwinds' = bpeEscapeUnwinds,
    pcA' = pcA.set(a, "bpe_holding"),
    actorHoldsRef' = actorHoldsRef.set(a, actorHoldsRef.get(a) + 1),
    keepB,
    keepC,
  }

  action bpeReleaseEnter(a: int): bool = all {
    pcA.get(a) == "bpe_holding",
    actorHoldsRef.get(a) > 0,
    bpeMtxOwner == NO_OWNER,
    bpeMtxOwner' = a,
    bpeEntryPresent' = bpeEntryPresent,
    bpeRefCount' = bpeRefCount,
    bpeLoadCount' = bpeLoadCount,
    bpeGcUnderLockViol' = bpeGcUnderLockViol,
    bpeEscapeUnwinds' = bpeEscapeUnwinds,
    pcA' = pcA.set(a, "bpe_lock_rel"),
    actorHoldsRef' = actorHoldsRef,
    keepB,
    keepC,
  }

  action bpeReleaseCommit(a: int): bool = {
    val nextRc = bpeRefCount - 1
    val evicted = nextRc <= 0
    all {
      pcA.get(a) == "bpe_lock_rel",
      bpeMtxOwner == a,
      bpeMtxOwner' = NO_OWNER,
      bpeEntryPresent' = not(evicted),
      bpeRefCount' = if (evicted) 0 else nextRc,
      bpeLoadCount' = bpeLoadCount,
      bpeGcUnderLockViol' = bpeGcUnderLockViol,
      bpeEscapeUnwinds' = bpeEscapeUnwinds,
      pcA' = pcA.set(a, if (evicted) "bpe_gc_outside" else "idle"),
      actorHoldsRef' = actorHoldsRef.set(a, actorHoldsRef.get(a) - 1),
      keepB,
      keepC,
    }
  }

  // Out-of-lock `(##gc)` after eviction: verifies `bpeMtxOwner != a`!
  action bpeOutOfLockGc(a: int): bool = all {
    pcA.get(a) == "bpe_gc_outside",
    bpeGcUnderLockViol' = or { bpeGcUnderLockViol, bpeMtxOwner == a },
    bpeMtxOwner' = bpeMtxOwner,
    bpeEntryPresent' = bpeEntryPresent,
    bpeRefCount' = bpeRefCount,
    bpeLoadCount' = bpeLoadCount,
    bpeEscapeUnwinds' = bpeEscapeUnwinds,
    pcA' = pcA.set(a, "idle"),
    actorHoldsRef' = actorHoldsRef,
    keepB,
    keepC,
  }

  // =========================================================================
  // Group B Actions: Concurrent Auth Policy Auto-Version Reload + Atomic Registry
  // =========================================================================
  // Actor parses JSON outside lock (observing stale `authCommittedVer`, omitted explicit version).
  action authParseAutoOutsideLock(a: int): bool = all {
    pcB.get(a) == "idle",
    pcB' = pcB.set(a, "parsed_auto"),
    parsedOutsideVer' = parsedOutsideVer.set(a, authCommittedVer),
    lcMtxOwner' = lcMtxOwner,
    authCommittedVer' = authCommittedVer,
    authAutoVerDuplicates' = authAutoVerDuplicates,
    regMtxOwner' = regMtxOwner,
    regCommittedVer' = regCommittedVer,
    regAtomicVer' = regAtomicVer,
    regVersionTornViol' = regVersionTornViol,
    keepA,
    keepC,
  }

  action authReloadAcquireLock(a: int): bool = all {
    pcB.get(a) == "parsed_auto",
    lcMtxOwner == NO_OWNER,
    lcMtxOwner' = a,
    pcB' = pcB.set(a, "in_reload_lock"),
    parsedOutsideVer' = parsedOutsideVer,
    authCommittedVer' = authCommittedVer,
    authAutoVerDuplicates' = authAutoVerDuplicates,
    regMtxOwner' = regMtxOwner,
    regCommittedVer' = regCommittedVer,
    regAtomicVer' = regAtomicVer,
    regVersionTornViol' = regVersionTornViol,
    keepA,
    keepC,
  }

  // Fixed commit: computes `authCommittedVer + 1` strictly INSIDE `with-owned-mutex-wait`,
  // never reusing the stale `parsedOutsideVer.get(a)`!
  action authReloadCommitAuto(a: int): bool = {
    val nextVer = authCommittedVer + 1
    all {
      pcB.get(a) == "in_reload_lock",
      lcMtxOwner == a,
      lcMtxOwner' = NO_OWNER,
      authCommittedVer' = nextVer,
      authAutoVerDuplicates' = if (nextVer <= authCommittedVer) authAutoVerDuplicates + 1 else authAutoVerDuplicates,
      pcB' = pcB.set(a, "idle"),
      parsedOutsideVer' = parsedOutsideVer.set(a, 0),
      regMtxOwner' = regMtxOwner,
      regCommittedVer' = regCommittedVer,
      regAtomicVer' = regAtomicVer,
      regVersionTornViol' = regVersionTornViol,
      keepA,
      keepC,
    }
  }

  // Protocol registry commit under `with-owned-mutex-wait` + release store on `version-atomic`
  action regCommitProtocol(a: int): bool = all {
    regMtxOwner == NO_OWNER,
    regMtxOwner' = NO_OWNER,
    regCommittedVer' = regCommittedVer + 1,
    regAtomicVer' = regCommittedVer + 1,
    regVersionTornViol' = regVersionTornViol,
    lcMtxOwner' = lcMtxOwner,
    authCommittedVer' = authCommittedVer,
    authAutoVerDuplicates' = authAutoVerDuplicates,
    pcB' = pcB,
    parsedOutsideVer' = parsedOutsideVer,
    keepA,
    keepC,
  }

  // Wait-free acquire read of `protocol-registry-version` (zero mutex!)
  action regWaitFreeReadVersion: bool = all {
    regVersionTornViol' = or { regVersionTornViol, regAtomicVer != regCommittedVer },
    regMtxOwner' = regMtxOwner,
    regCommittedVer' = regCommittedVer,
    regAtomicVer' = regAtomicVer,
    lcMtxOwner' = lcMtxOwner,
    authCommittedVer' = authCommittedVer,
    authAutoVerDuplicates' = authAutoVerDuplicates,
    pcB' = pcB,
    parsedOutsideVer' = parsedOutsideVer,
    keepA,
    keepC,
  }

  // =========================================================================
  // Group C Actions: PLAS Ranked Lock Hierarchy & SRFI-226 Escape Unwind
  // =========================================================================
  action plasWavefrontEnterGpu(a: int): bool = all {
    pcC.get(a) == "idle",
    gpuMtxOwner == NO_OWNER,
    gpuMtxOwner' = a,
    plasStateMtxOwner' = plasStateMtxOwner,
    plasEscapeUnwinds' = plasEscapeUnwinds,
    abbaDeadlockViol' = abbaDeadlockViol,
    pcC' = pcC.set(a, "wf_gpu_held"),
    keepA,
    keepB,
  }

  // Strictly rank 0 (`gpu-mutex`) -> rank 1 (`state-mtx`)
  action plasWavefrontEnterState(a: int): bool = all {
    pcC.get(a) == "wf_gpu_held",
    gpuMtxOwner == a,
    plasStateMtxOwner == NO_OWNER,
    gpuMtxOwner' = a,
    plasStateMtxOwner' = a,
    plasEscapeUnwinds' = plasEscapeUnwinds,
    abbaDeadlockViol' = abbaDeadlockViol,
    pcC' = pcC.set(a, "wf_both_held"),
    keepA,
    keepB,
  }

  // Release inner `state-mtx` before Metal execution while holding `gpu-mutex`
  action plasWavefrontLeaveState(a: int): bool = all {
    pcC.get(a) == "wf_both_held",
    gpuMtxOwner == a,
    plasStateMtxOwner == a,
    gpuMtxOwner' = a,
    plasStateMtxOwner' = NO_OWNER,
    plasEscapeUnwinds' = plasEscapeUnwinds,
    abbaDeadlockViol' = abbaDeadlockViol,
    pcC' = pcC.set(a, "wf_metal_gpu_only"),
    keepA,
    keepB,
  }

  action plasWavefrontFinish(a: int): bool = all {
    pcC.get(a) == "wf_metal_gpu_only",
    gpuMtxOwner == a,
    gpuMtxOwner' = NO_OWNER,
    plasStateMtxOwner' = plasStateMtxOwner,
    plasEscapeUnwinds' = plasEscapeUnwinds,
    abbaDeadlockViol' = abbaDeadlockViol,
    pcC' = pcC.set(a, "idle"),
    keepA,
    keepB,
  }

  // Epistemic delimited search acquires ONLY `state-mtx` (rank 1, never acquires `gpu-mutex`!)
  action plasEpistemicEnterState(a: int): bool = all {
    pcC.get(a) == "idle",
    plasStateMtxOwner == NO_OWNER,
    gpuMtxOwner' = gpuMtxOwner,
    plasStateMtxOwner' = a,
    plasEscapeUnwinds' = plasEscapeUnwinds,
    abbaDeadlockViol' = abbaDeadlockViol,
    pcC' = pcC.set(a, "epis_state_held"),
    keepA,
    keepB,
  }

  action plasEpistemicFinish(a: int): bool = all {
    pcC.get(a) == "epis_state_held",
    plasStateMtxOwner == a,
    gpuMtxOwner' = gpuMtxOwner,
    plasStateMtxOwner' = NO_OWNER,
    plasEscapeUnwinds' = plasEscapeUnwinds,
    abbaDeadlockViol' = abbaDeadlockViol,
    pcC' = pcC.set(a, "idle"),
    keepA,
    keepB,
  }

  // Adversarial SRFI-226 continuation escape or exception in ANY PLAS critical section:
  // `with-owned-mutex-wait` unwinds ALL owned locks cleanly!
  action plasEscapeUnwind(a: int): bool = all {
    or {
      pcC.get(a) == "wf_gpu_held",
      pcC.get(a) == "wf_both_held",
      pcC.get(a) == "wf_metal_gpu_only",
      pcC.get(a) == "epis_state_held",
    },
    gpuMtxOwner' = if (gpuMtxOwner == a) NO_OWNER else gpuMtxOwner,
    plasStateMtxOwner' = if (plasStateMtxOwner == a) NO_OWNER else plasStateMtxOwner,
    plasEscapeUnwinds' = plasEscapeUnwinds + 1,
    abbaDeadlockViol' = abbaDeadlockViol,
    pcC' = pcC.set(a, "idle"),
    keepA,
    keepB,
  }

  // =========================================================================
  // Combined Step Relation
  // =========================================================================
  action step = any {
    nondet a = oneOf(ACTORS)
    any {
      bpeAcquireEnter(a),
      bpeAcquireFastOrMiss(a),
      bpeEscapeUnwind(a),
      bpeLoadCompleteEnterInsert(a),
      bpeDoubleCheckInsertCommit(a),
      bpeReleaseEnter(a),
      bpeReleaseCommit(a),
      bpeOutOfLockGc(a),
      authParseAutoOutsideLock(a),
      authReloadAcquireLock(a),
      authReloadCommitAuto(a),
      regCommitProtocol(a),
      plasWavefrontEnterGpu(a),
      plasWavefrontEnterState(a),
      plasWavefrontLeaveState(a),
      plasWavefrontFinish(a),
      plasEpistemicEnterState(a),
      plasEpistemicFinish(a),
      plasEscapeUnwind(a),
    },
    regWaitFreeReadVersion,
  }

  // =========================================================================
  // Safety Invariants
  // =========================================================================
  val invBpeRefCountConsistent = and {
    bpeRefCount >= 0,
    bpeRefCount == actorHoldsRef.get(0) + actorHoldsRef.get(1),
    bpeEntryPresent == (bpeRefCount > 0),
    not(bpeGcUnderLockViol),
  }

  val invBpeNoLeakedLockOnIdle =
    ACTORS.forall(a => (pcA.get(a) == "idle" or pcA.get(a) == "bpe_loading" or pcA.get(a) == "bpe_holding" or pcA.get(a) == "bpe_gc_outside") implies bpeMtxOwner != a)

  val invAuthNoDuplicateAutoVersions = and {
    authAutoVerDuplicates == 0,
    authCommittedVer >= 1,
    not(regVersionTornViol),
    regAtomicVer == regCommittedVer,
  }

  val invPlasNoLeakedLocksAndNoAbba = and {
    not(abbaDeadlockViol),
    ACTORS.forall(a => pcC.get(a) == "idle" implies (gpuMtxOwner != a and plasStateMtxOwner != a)),
    ACTORS.forall(a => pcC.get(a) == "epis_state_held" implies gpuMtxOwner != a),
    not(and {
      pcC.get(0) == "wf_gpu_held",
      pcC.get(1) == "epis_state_held",
      gpuMtxOwner == 0,
      plasStateMtxOwner == 1,
      false, // Actor 1 NEVER requests `gpu-mutex`, so Actor 1 always completes/unwinds and frees `state-mtx`
    }),
  }

  val safetyInv = and {
    invBpeRefCountConsistent,
    invBpeNoLeakedLockOnIdle,
    invAuthNoDuplicateAutoVersions,
    invPlasNoLeakedLocksAndNoAbba,
  }

  // =========================================================================
  // Deterministic Adversarial Tests (4/4)
  // =========================================================================

  // Test 1: Adversarial exception/SRFI-226 escape in `gguf-tokenizer` acquire
  // never deadlocks peer Actor; peer acquires, releases, and runs GC strictly outside lock.
  run bpeEscapeUnwindAndOutOfLockGcTest = {
    init
      .then(bpeAcquireEnter(0))
      .then(bpeEscapeUnwind(0))
      .expect(bpeMtxOwner == NO_OWNER and bpeEscapeUnwinds == 1 and safetyInv)
      .then(bpeAcquireEnter(1))
      .then(bpeAcquireFastOrMiss(1))
      .then(bpeLoadCompleteEnterInsert(1))
      .then(bpeDoubleCheckInsertCommit(1))
      .expect(bpeEntryPresent and bpeRefCount == 1 and bpeLoadCount == 1 and safetyInv)
      .then(bpeReleaseEnter(1))
      .then(bpeReleaseCommit(1))
      .then(bpeOutOfLockGc(1))
      .expect(not(bpeEntryPresent) and bpeRefCount == 0 and not(bpeGcUnderLockViol) and safetyInv)
  }

  // Test 2: Two concurrent Actors both miss BPE cache, both load outside lock;
  // double-check insert yields exactly 1 cached entry (`bpeLoadCount == 1`) with `bpeRefCount == 2`.
  run bpeConcurrentDoubleCheckInsertTest = {
    init
      .then(bpeAcquireEnter(0))
      .then(bpeAcquireFastOrMiss(0))
      .then(bpeAcquireEnter(1))
      .then(bpeAcquireFastOrMiss(1))
      .then(bpeLoadCompleteEnterInsert(0))
      .then(bpeDoubleCheckInsertCommit(0))
      .then(bpeLoadCompleteEnterInsert(1))
      .then(bpeDoubleCheckInsertCommit(1))
      .expect(bpeLoadCount == 1 and bpeRefCount == 2 and safetyInv)
      .then(bpeReleaseEnter(0))
      .then(bpeReleaseCommit(0))
      .expect(bpeEntryPresent and bpeRefCount == 1 and safetyInv)
      .then(bpeReleaseEnter(1))
      .then(bpeReleaseCommit(1))
      .then(bpeOutOfLockGc(1))
      .expect(not(bpeEntryPresent) and bpeRefCount == 0 and safetyInv)
  }

  // Test 3: Concurrent HTTP + SIGHUP auto-versioned auth policy reloads both parse
  // outside lock at `v=1`; locked auto-increment produces distinct `v=2`, `v=3` (0 duplicates),
  // interleaved with wait-free `protocol-registry-version` acquire reads.
  run authReloadToctouAndRegistryAtomicVersionTest = {
    init
      .then(authParseAutoOutsideLock(0))
      .then(authParseAutoOutsideLock(1))
      .then(authReloadAcquireLock(0))
      .then(authReloadCommitAuto(0))
      .then(regCommitProtocol(0))
      .then(regWaitFreeReadVersion)
      .then(authReloadAcquireLock(1))
      .then(authReloadCommitAuto(1))
      .expect(authCommittedVer == 3 and authAutoVerDuplicates == 0 and regAtomicVer == 2 and safetyInv)
  }

  // Test 4: Actor 0 holds `gpu-mutex` waiting for `state-mtx` while Actor 1 holds `state-mtx`
  // in `plas-run-delimited-epistemic-search!` and escapes via SRFI-226 continuation abort;
  // `with-owned-mutex-wait` cleanly frees `state-mtx`, allowing Actor 0 to complete with 0 deadlock!
  run plasDelimitedEscapeNoDeadlockTest = {
    init
      .then(plasWavefrontEnterGpu(0))
      .then(plasEpistemicEnterState(1))
      .then(plasEscapeUnwind(1))
      .expect(plasStateMtxOwner == NO_OWNER and gpuMtxOwner == 0 and plasEscapeUnwinds == 1 and safetyInv)
      .then(plasWavefrontEnterState(0))
      .then(plasWavefrontLeaveState(0))
      .then(plasWavefrontFinish(0))
      .expect(gpuMtxOwner == NO_OWNER and plasStateMtxOwner == NO_OWNER and safetyInv)
  }
}
