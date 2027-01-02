// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-Thirteen Zero C Tokenizer, Legacy C Backend Excision,
// POO/MOP Std.Ops BPE Convergence & 37 Hardware-Only FFI Spec (ADR-0204).

module wave_thirteen_hardware_only_ffi {
  pure val MAX_FFI_V6: int = 37
  pure val GPU_FFI: int = 27
  pure val SHM_FFI: int = 9
  pure val RSS_FFI: int = 1
  pure val MAX_METAL_FILES: int = 4
  pure val ALLOWED_CSRC_SUBDIRS: int = 2
  pure val ALLOWED_BACKEND_SUBDIRS: int = 5
  pure val PLACEHOLDER_BACKEND_SLOTS: int = 4
  pure val MAX_CSRC_SS: int = 6
  pure val MAX_CSRC_INCLUDE: int = 5
  pure val TAPE_BYTES: int = 256
  pure val HEAP_PUSH_FACTOR: int = 3

  // Hardware-only boundary & POO/MOP tokenizer state
  var explicitFfi: int
  var csrcDotCFiles: int
  var csrcSubdirs: int
  var backendSubdirs: int
  var placeholderNativeFiles: int
  var csrcSsFiles: int
  var csrcIncludeFiles: int
  var metalFiles: int
  var kontAbiHeaders: int
  var stdFfiImports: int
  var emmuKvFfiImports: int

  // BPE tokenizer ref-counted cache & O(N log N) heap merge state
  var cacheRefCount: int
  var activeNodes: int
  var heapPushes: int
  var heapCap: int
  var emittedTokens: int
  var outCap: int
  var utf8ValidPrefix: int
  var utf8InputLen: int
  var bpeFaults: int

  action init = all {
    explicitFfi' = GPU_FFI + SHM_FFI + RSS_FFI,
    csrcDotCFiles' = 0,
    csrcSubdirs' = ALLOWED_CSRC_SUBDIRS,
    backendSubdirs' = ALLOWED_BACKEND_SUBDIRS,
    placeholderNativeFiles' = 0,
    csrcSsFiles' = MAX_CSRC_SS,
    csrcIncludeFiles' = MAX_CSRC_INCLUDE,
    metalFiles' = MAX_METAL_FILES,
    kontAbiHeaders' = 0,
    stdFfiImports' = 0,
    emmuKvFfiImports' = 0,
    cacheRefCount' = 0,
    activeNodes' = 0,
    heapPushes' = 0,
    heapCap' = 0,
    emittedTokens' = 0,
    outCap' = 64,
    utf8ValidPrefix' = 0,
    utf8InputLen' = 0,
    bpeFaults' = 0,
  }

  // Acquire cached still-object BPE tokenizer table (GGUF or HF JSON via MOP)
  action acquireTokenizer = all {
    cacheRefCount < 16,
    cacheRefCount' = cacheRefCount + 1,
    explicitFfi' = explicitFfi,
    csrcDotCFiles' = csrcDotCFiles,
    csrcSubdirs' = csrcSubdirs,
    backendSubdirs' = backendSubdirs,
    placeholderNativeFiles' = placeholderNativeFiles,
    csrcSsFiles' = csrcSsFiles,
    csrcIncludeFiles' = csrcIncludeFiles,
    metalFiles' = metalFiles,
    kontAbiHeaders' = kontAbiHeaders,
    stdFfiImports' = stdFfiImports,
    emmuKvFfiImports' = emmuKvFfiImports,
    activeNodes' = activeNodes,
    heapPushes' = heapPushes,
    heapCap' = heapCap,
    emittedTokens' = emittedTokens,
    outCap' = outCap,
    utf8ValidPrefix' = utf8ValidPrefix,
    utf8InputLen' = utf8InputLen,
    bpeFaults' = bpeFaults,
  }

  // Release tokenizer handle; reclaims still-object entry when refcount reaches 0
  action releaseTokenizer = all {
    cacheRefCount > 0,
    cacheRefCount' = cacheRefCount - 1,
    explicitFfi' = explicitFfi,
    csrcDotCFiles' = csrcDotCFiles,
    csrcSubdirs' = csrcSubdirs,
    backendSubdirs' = backendSubdirs,
    placeholderNativeFiles' = placeholderNativeFiles,
    csrcSsFiles' = csrcSsFiles,
    csrcIncludeFiles' = csrcIncludeFiles,
    metalFiles' = metalFiles,
    kontAbiHeaders' = kontAbiHeaders,
    stdFfiImports' = stdFfiImports,
    emmuKvFfiImports' = emmuKvFfiImports,
    activeNodes' = activeNodes,
    heapPushes' = heapPushes,
    heapCap' = heapCap,
    emittedTokens' = emittedTokens,
    outCap' = outCap,
    utf8ValidPrefix' = utf8ValidPrefix,
    utf8InputLen' = utf8InputLen,
    bpeFaults' = bpeFaults,
  }

  // Seed a new BPE chunk of length n in 1..64 with bounded heap capacity 3*(n-1)
  action startBpeChunk(n: int, cap: int): bool = all {
    cacheRefCount > 0,
    n >= 1,
    n <= 64,
    cap >= 0,
    cap <= 64,
    activeNodes' = n,
    heapCap' = HEAP_PUSH_FACTOR * (n - 1),
    heapPushes' = n - 1,
    outCap' = cap,
    emittedTokens' = 0,
    explicitFfi' = explicitFfi,
    csrcDotCFiles' = csrcDotCFiles,
    csrcSubdirs' = csrcSubdirs,
    backendSubdirs' = backendSubdirs,
    placeholderNativeFiles' = placeholderNativeFiles,
    csrcSsFiles' = csrcSsFiles,
    csrcIncludeFiles' = csrcIncludeFiles,
    metalFiles' = metalFiles,
    kontAbiHeaders' = kontAbiHeaders,
    stdFfiImports' = stdFfiImports,
    emmuKvFfiImports' = emmuKvFfiImports,
    cacheRefCount' = cacheRefCount,
    utf8ValidPrefix' = utf8ValidPrefix,
    utf8InputLen' = utf8InputLen,
    bpeFaults' = bpeFaults,
  }

  // Perform one live O(N log N) binary min-heap BPE pair merge (decreases activeNodes by 1, <= 2 neighbor pushes)
  action mergeBpePair(newNeighborPairs: int): bool = all {
    activeNodes >= 2,
    newNeighborPairs >= 0,
    newNeighborPairs <= 2,
    heapPushes + newNeighborPairs <= heapCap,
    activeNodes' = activeNodes - 1,
    heapPushes' = heapPushes + newNeighborPairs,
    explicitFfi' = explicitFfi,
    csrcDotCFiles' = csrcDotCFiles,
    csrcSubdirs' = csrcSubdirs,
    backendSubdirs' = backendSubdirs,
    placeholderNativeFiles' = placeholderNativeFiles,
    csrcSsFiles' = csrcSsFiles,
    csrcIncludeFiles' = csrcIncludeFiles,
    metalFiles' = metalFiles,
    kontAbiHeaders' = kontAbiHeaders,
    stdFfiImports' = stdFfiImports,
    emmuKvFfiImports' = emmuKvFfiImports,
    cacheRefCount' = cacheRefCount,
    heapCap' = heapCap,
    emittedTokens' = emittedTokens,
    outCap' = outCap,
    utf8ValidPrefix' = utf8ValidPrefix,
    utf8InputLen' = utf8InputLen,
    bpeFaults' = bpeFaults,
  }

  // Emit merged token IDs clamped strictly to caller outCap
  action emitMergedTokens = all {
    activeNodes >= 0,
    emittedTokens' = if (activeNodes <= outCap) activeNodes else outCap,
    activeNodes' = 0,
    explicitFfi' = explicitFfi,
    csrcDotCFiles' = csrcDotCFiles,
    csrcSubdirs' = csrcSubdirs,
    backendSubdirs' = backendSubdirs,
    placeholderNativeFiles' = placeholderNativeFiles,
    csrcSsFiles' = csrcSsFiles,
    csrcIncludeFiles' = csrcIncludeFiles,
    metalFiles' = metalFiles,
    kontAbiHeaders' = kontAbiHeaders,
    stdFfiImports' = stdFfiImports,
    emmuKvFfiImports' = emmuKvFfiImports,
    cacheRefCount' = cacheRefCount,
    heapPushes' = heapPushes,
    heapCap' = heapCap,
    outCap' = outCap,
    utf8ValidPrefix' = utf8ValidPrefix,
    utf8InputLen' = utf8InputLen,
    bpeFaults' = bpeFaults,
  }

  // Verify UTF-8 streaming prefix boundary (delegated to :std/encoding/utf8)
  action probeUtf8Prefix(totalBytes: int, trailingDebtBytes: int): bool = all {
    totalBytes >= 0,
    totalBytes <= 256,
    trailingDebtBytes >= 0,
    trailingDebtBytes <= 3,
    trailingDebtBytes <= totalBytes,
    utf8InputLen' = totalBytes,
    utf8ValidPrefix' = totalBytes - trailingDebtBytes,
    explicitFfi' = explicitFfi,
    csrcDotCFiles' = csrcDotCFiles,
    csrcSubdirs' = csrcSubdirs,
    backendSubdirs' = backendSubdirs,
    placeholderNativeFiles' = placeholderNativeFiles,
    csrcSsFiles' = csrcSsFiles,
    csrcIncludeFiles' = csrcIncludeFiles,
    metalFiles' = metalFiles,
    kontAbiHeaders' = kontAbiHeaders,
    stdFfiImports' = stdFfiImports,
    emmuKvFfiImports' = emmuKvFfiImports,
    cacheRefCount' = cacheRefCount,
    activeNodes' = activeNodes,
    heapPushes' = heapPushes,
    heapCap' = heapCap,
    emittedTokens' = emittedTokens,
    outCap' = outCap,
    bpeFaults' = bpeFaults,
  }

  // Reject out-of-bounds u8 span fail-closed (emits 0 tokens, zero corruption)
  action rejectOobSpan = all {
    emittedTokens' = 0,
    activeNodes' = 0,
    explicitFfi' = explicitFfi,
    csrcDotCFiles' = csrcDotCFiles,
    csrcSubdirs' = csrcSubdirs,
    backendSubdirs' = backendSubdirs,
    placeholderNativeFiles' = placeholderNativeFiles,
    csrcSsFiles' = csrcSsFiles,
    csrcIncludeFiles' = csrcIncludeFiles,
    metalFiles' = metalFiles,
    kontAbiHeaders' = kontAbiHeaders,
    stdFfiImports' = stdFfiImports,
    emmuKvFfiImports' = emmuKvFfiImports,
    cacheRefCount' = cacheRefCount,
    heapPushes' = heapPushes,
    heapCap' = heapCap,
    outCap' = outCap,
    utf8ValidPrefix' = utf8ValidPrefix,
    utf8InputLen' = utf8InputLen,
    bpeFaults' = bpeFaults,
  }

  action step = {
    nondet n = 1.to(64).oneOf()
    nondet cap = 0.to(64).oneOf()
    nondet nb = 0.to(2).oneOf()
    nondet tot = 0.to(64).oneOf()
    nondet debt = 0.to(3).oneOf()
    any {
      acquireTokenizer,
      releaseTokenizer,
      startBpeChunk(n, cap),
      mergeBpePair(nb),
      emitMergedTokens,
      probeUtf8Prefix(tot, debt),
      rejectOobSpan,
    }
  }

  val invHardwareOnlyBoundary: bool = and {
    explicitFfi == MAX_FFI_V6,
    explicitFfi == GPU_FFI + SHM_FFI + RSS_FFI,
    csrcDotCFiles == 0,
    csrcSubdirs == ALLOWED_CSRC_SUBDIRS,
    backendSubdirs == ALLOWED_BACKEND_SUBDIRS,
    backendSubdirs == 1 + PLACEHOLDER_BACKEND_SLOTS,
    placeholderNativeFiles == 0,
    csrcSsFiles <= MAX_CSRC_SS,
    csrcIncludeFiles <= MAX_CSRC_INCLUDE,
    metalFiles <= MAX_METAL_FILES,
    kontAbiHeaders == 0,
    stdFfiImports == 0,
    emmuKvFfiImports == 0,
  }

  val invBpeHeapAndSpanSafety: bool = and {
    cacheRefCount >= 0,
    activeNodes >= 0,
    heapPushes <= heapCap,
    emittedTokens >= 0,
    emittedTokens <= outCap,
    utf8ValidPrefix >= 0,
    utf8ValidPrefix <= utf8InputLen,
    utf8InputLen - utf8ValidPrefix <= 3,
    bpeFaults == 0,
  }

  val invAll: bool = invHardwareOnlyBoundary and invBpeHeapAndSpanSafety
}
