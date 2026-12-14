// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Verification for Total OS/VM Thread-Scheduler,
// Physical Socket-Handle, and Blind-GPU Caller Boundary Closure
// (`total_thread_socket_and_adapter_boundary_negative_mutants.qnt`).
//
// Positive model (`stepSafe`) verifies `InvSafe` across 3000 samples x 26 steps.
// 5 adversarial negative mutants (`stepMut1..5`) each violate a distinct safety
// invariant and MUST be caught (`[NEG-CAUGHT]`):
//   Mut1: Production code outside `std/contracts/` directly calls raw
//         `make-thread` / `thread-join!` / `thread-yield!` / `spawn`
//         (`rawThreadLifecycleHits > 0`).
//   Mut2: Production code outside `std/contracts/` directly invokes raw
//         `:std/io` `StreamSocket-reader` / `ServerSocket-accept` / `Closer-close`
//         (`rawSocketHandleHits > 0`).
//   Mut3: Production code outside `std/contracts/` directly invokes raw VM
//         `##object->serial-number` / `##eq?-hash` (`rawVmObjectHashHits > 0`).
//   Mut4: A third production module outside the exact 2-file allowlist imports
//         `runtime/substrate-bridge/blind-gpu-device-adapter`
//         (`blindGpuCallerViolations > 0`).
//   Mut5: Active 26-slice hermetic world spawns a real OS thread instead of a
//         deterministic virtual thread (`hermeticOsThreadsSpawned > 0`).

module total_thread_socket_and_adapter_boundary_negative_mutants {
  pure val TOTAL_SLICES = 26
  pure val PHYSICAL_SLICES = 16
  pure val SUBSTRATE_SLICES = 10
  pure val MAX_BLIND_GPU_CALLERS = 2
  pure val NUM_GATES = 45

  var totalSlicesBound: int
  var rawThreadLifecycleHits: int
  var rawSocketHandleHits: int
  var rawVmObjectHashHits: int
  var blindGpuCallerCount: int
  var blindGpuCallerViolations: int
  var sccCount: int
  var scopeDepth: int
  var virtualThreadsSpawned: int
  var hermeticOsThreadsSpawned: int
  var lastThreadId: int

  action init = all {
    totalSlicesBound' = TOTAL_SLICES,
    rawThreadLifecycleHits' = 0,
    rawSocketHandleHits' = 0,
    rawVmObjectHashHits' = 0,
    blindGpuCallerCount' = MAX_BLIND_GPU_CALLERS,
    blindGpuCallerViolations' = 0,
    sccCount' = 0,
    scopeDepth' = 0,
    virtualThreadsSpawned' = 0,
    hermeticOsThreadsSpawned' = 0,
    lastThreadId' = 1,
  }

  val InvSafe: bool = and {
    totalSlicesBound == TOTAL_SLICES,
    PHYSICAL_SLICES + SUBSTRATE_SLICES == TOTAL_SLICES,
    rawThreadLifecycleHits == 0,
    rawSocketHandleHits == 0,
    rawVmObjectHashHits == 0,
    blindGpuCallerCount == MAX_BLIND_GPU_CALLERS,
    blindGpuCallerViolations == 0,
    sccCount == 0,
    scopeDepth >= 0,
    hermeticOsThreadsSpawned == 0,
    lastThreadId >= 1,
    NUM_GATES == 45,
  }

  action enterHermeticWorld = all {
    scopeDepth < 8,
    scopeDepth' = scopeDepth + 1,
    totalSlicesBound' = TOTAL_SLICES,
    rawThreadLifecycleHits' = rawThreadLifecycleHits,
    rawSocketHandleHits' = rawSocketHandleHits,
    rawVmObjectHashHits' = rawVmObjectHashHits,
    blindGpuCallerCount' = blindGpuCallerCount,
    blindGpuCallerViolations' = blindGpuCallerViolations,
    sccCount' = sccCount,
    virtualThreadsSpawned' = virtualThreadsSpawned,
    hermeticOsThreadsSpawned' = hermeticOsThreadsSpawned,
    lastThreadId' = lastThreadId,
  }

  action exitHermeticWorld = all {
    scopeDepth > 0,
    scopeDepth' = scopeDepth - 1,
    totalSlicesBound' = totalSlicesBound,
    rawThreadLifecycleHits' = rawThreadLifecycleHits,
    rawSocketHandleHits' = rawSocketHandleHits,
    rawVmObjectHashHits' = rawVmObjectHashHits,
    blindGpuCallerCount' = blindGpuCallerCount,
    blindGpuCallerViolations' = blindGpuCallerViolations,
    sccCount' = sccCount,
    virtualThreadsSpawned' = virtualThreadsSpawned,
    hermeticOsThreadsSpawned' = hermeticOsThreadsSpawned,
    lastThreadId' = lastThreadId,
  }

  action spawnThroughHostThreadPort = all {
    scopeDepth > 0,
    virtualThreadsSpawned' = virtualThreadsSpawned + 1,
    lastThreadId' = lastThreadId + 1,
    hermeticOsThreadsSpawned' = 0,
    totalSlicesBound' = totalSlicesBound,
    rawThreadLifecycleHits' = rawThreadLifecycleHits,
    rawSocketHandleHits' = rawSocketHandleHits,
    rawVmObjectHashHits' = rawVmObjectHashHits,
    blindGpuCallerCount' = blindGpuCallerCount,
    blindGpuCallerViolations' = blindGpuCallerViolations,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
  }

  action useHostSocketPort = all {
    totalSlicesBound' = totalSlicesBound,
    rawThreadLifecycleHits' = rawThreadLifecycleHits,
    rawSocketHandleHits' = 0,
    rawVmObjectHashHits' = rawVmObjectHashHits,
    blindGpuCallerCount' = blindGpuCallerCount,
    blindGpuCallerViolations' = blindGpuCallerViolations,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    virtualThreadsSpawned' = virtualThreadsSpawned,
    hermeticOsThreadsSpawned' = hermeticOsThreadsSpawned,
    lastThreadId' = lastThreadId,
  }

  action stepSafe = any {
    enterHermeticWorld,
    exitHermeticWorld,
    spawnThroughHostThreadPort,
    useHostSocketPort,
  }

  // Adversarial Negative Mutants (every one MUST violate InvSafe)
  action stepMut1RawThreadEscape = all {
    rawThreadLifecycleHits' = rawThreadLifecycleHits + 1,
    totalSlicesBound' = totalSlicesBound,
    rawSocketHandleHits' = rawSocketHandleHits,
    rawVmObjectHashHits' = rawVmObjectHashHits,
    blindGpuCallerCount' = blindGpuCallerCount,
    blindGpuCallerViolations' = blindGpuCallerViolations,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    virtualThreadsSpawned' = virtualThreadsSpawned,
    hermeticOsThreadsSpawned' = hermeticOsThreadsSpawned,
    lastThreadId' = lastThreadId,
  }

  action stepMut2RawSocketEscape = all {
    rawSocketHandleHits' = rawSocketHandleHits + 1,
    totalSlicesBound' = totalSlicesBound,
    rawThreadLifecycleHits' = rawThreadLifecycleHits,
    rawVmObjectHashHits' = rawVmObjectHashHits,
    blindGpuCallerCount' = blindGpuCallerCount,
    blindGpuCallerViolations' = blindGpuCallerViolations,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    virtualThreadsSpawned' = virtualThreadsSpawned,
    hermeticOsThreadsSpawned' = hermeticOsThreadsSpawned,
    lastThreadId' = lastThreadId,
  }

  action stepMut3RawVmHashEscape = all {
    rawVmObjectHashHits' = rawVmObjectHashHits + 1,
    totalSlicesBound' = totalSlicesBound,
    rawThreadLifecycleHits' = rawThreadLifecycleHits,
    rawSocketHandleHits' = rawSocketHandleHits,
    blindGpuCallerCount' = blindGpuCallerCount,
    blindGpuCallerViolations' = blindGpuCallerViolations,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    virtualThreadsSpawned' = virtualThreadsSpawned,
    hermeticOsThreadsSpawned' = hermeticOsThreadsSpawned,
    lastThreadId' = lastThreadId,
  }

  action stepMut4UnauthorizedBlindGpuCaller = all {
    blindGpuCallerCount' = blindGpuCallerCount + 1,
    blindGpuCallerViolations' = blindGpuCallerViolations + 1,
    totalSlicesBound' = totalSlicesBound,
    rawThreadLifecycleHits' = rawThreadLifecycleHits,
    rawSocketHandleHits' = rawSocketHandleHits,
    rawVmObjectHashHits' = rawVmObjectHashHits,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    virtualThreadsSpawned' = virtualThreadsSpawned,
    hermeticOsThreadsSpawned' = hermeticOsThreadsSpawned,
    lastThreadId' = lastThreadId,
  }

  action stepMut5HermeticOsThreadLeak = all {
    hermeticOsThreadsSpawned' = hermeticOsThreadsSpawned + 1,
    totalSlicesBound' = totalSlicesBound,
    rawThreadLifecycleHits' = rawThreadLifecycleHits,
    rawSocketHandleHits' = rawSocketHandleHits,
    rawVmObjectHashHits' = rawVmObjectHashHits,
    blindGpuCallerCount' = blindGpuCallerCount,
    blindGpuCallerViolations' = blindGpuCallerViolations,
    sccCount' = sccCount,
    scopeDepth' = if (scopeDepth == 0) 1 else scopeDepth,
    virtualThreadsSpawned' = virtualThreadsSpawned,
    lastThreadId' = lastThreadId,
  }

  action stepMut1 = any { stepSafe, stepMut1RawThreadEscape }
  action stepMut2 = any { stepSafe, stepMut2RawSocketEscape }
  action stepMut3 = any { stepSafe, stepMut3RawVmHashEscape }
  action stepMut4 = any { stepSafe, stepMut4UnauthorizedBlindGpuCaller }
  action stepMut5 = any { stepSafe, stepMut5HermeticOsThreadLeak }
}
