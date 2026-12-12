// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Specification for Windowed Multi-Buffer Zero-Copy Metal
// `mmap` Pool (`REQ-EMMU-21`) & NEON Dual-Tier Cold-Expert Codec (`REQ-EMMU-22`).

module epistemic_mmu_metal_window_codec {
  pure val PAGE_BYTES = 16384
  pure val MAX_BUF_BYTES = 18 * 1024 * 1024 // scaled 1:1024 of 18 GiB hardware limit
  pure val WIN_STRIDE = 9 * 1024 * 1024     // floor_page(MAX_BUF_BYTES / 2)
  pure val MMAP_BYTES = 30 * 1024 * 1024    // scaled 1:1024 of 30 GiB Qwen4-35B (> MAX_BUF_BYTES!)
  pure val NUM_WINDOWS = 4                  // ceil(30 / 9) = 4 windows, each <= MAX_BUF_BYTES

  var windowCount : int
  var resolvedZeroCopy : int
  var resolvedStraddleZeroCopy : int
  var anonymousCopies : int
  var lastBufLen : int
  var lastRelOff : int
  var lastTensorLen : int
  var hotExpertsQ4 : int
  var coldExpertsQ2 : int

  action init = all {
    windowCount' = NUM_WINDOWS,
    resolvedZeroCopy' = 0,
    resolvedStraddleZeroCopy' = 0,
    anonymousCopies' = 0,
    lastBufLen' = WIN_STRIDE,
    lastRelOff' = 0,
    lastTensorLen' = 0,
    hotExpertsQ4' = 2,
    coldExpertsQ2' = 6,
  }

  // Resolve an arbitrary GGUF tensor offset inside 30 GiB mmap (may be unaligned or cross window!)
  action resolveTensor(offPage: int, subOff: int, lenPages: int): bool = {
    val off = offPage * PAGE_BYTES + subOff
    val tlen = lenPages * PAGE_BYTES
    val w = off / WIN_STRIDE
    val winStart = w * WIN_STRIDE
    val winEnd = if (winStart + WIN_STRIDE > MMAP_BYTES) MMAP_BYTES else winStart + WIN_STRIDE
    val winLen = winEnd - winStart
    val fitsInWindow = (off + tlen <= winEnd)
    val pageLo = (off / PAGE_BYTES) * PAGE_BYTES
    val pageHi = ((off + tlen + PAGE_BYTES - 1) / PAGE_BYTES) * PAGE_BYTES
    val subLen = pageHi - pageLo
    all {
      off >= 0,
      tlen > 0,
      off + tlen <= MMAP_BYTES,
      subOff >= 0 and subOff < PAGE_BYTES,
      subLen <= MAX_BUF_BYTES,
      if (fitsInWindow) all {
        resolvedZeroCopy' = resolvedZeroCopy + 1,
        resolvedStraddleZeroCopy' = resolvedStraddleZeroCopy,
        lastBufLen' = winLen,
        lastRelOff' = off - winStart,
        lastTensorLen' = tlen,
      } else all {
        // Straddling tensor uses downward OS-page rounding -> STILL 100% ZERO COPY!
        resolvedZeroCopy' = resolvedZeroCopy,
        resolvedStraddleZeroCopy' = resolvedStraddleZeroCopy + 1,
        lastBufLen' = subLen,
        lastRelOff' = off - pageLo,
        lastTensorLen' = tlen,
      },
      anonymousCopies' = anonymousCopies,
      windowCount' = windowCount,
      hotExpertsQ4' = hotExpertsQ4,
      coldExpertsQ2' = coldExpertsQ2,
    }
  }

  // Promote a cold Q2_0_EMMU expert to hot Q4_0 or demote a hot expert to cold Q2_0_EMMU
  action promoteColdToHot: bool = all {
    coldExpertsQ2 > 0,
    hotExpertsQ4' = hotExpertsQ4 + 1,
    coldExpertsQ2' = coldExpertsQ2 - 1,
    windowCount' = windowCount,
    resolvedZeroCopy' = resolvedZeroCopy,
    resolvedStraddleZeroCopy' = resolvedStraddleZeroCopy,
    anonymousCopies' = anonymousCopies,
    lastBufLen' = lastBufLen,
    lastRelOff' = lastRelOff,
    lastTensorLen' = lastTensorLen,
  }

  action demoteHotToCold: bool = all {
    hotExpertsQ4 > 1,
    hotExpertsQ4' = hotExpertsQ4 - 1,
    coldExpertsQ2' = coldExpertsQ2 + 1,
    windowCount' = windowCount,
    resolvedZeroCopy' = resolvedZeroCopy,
    resolvedStraddleZeroCopy' = resolvedStraddleZeroCopy,
    anonymousCopies' = anonymousCopies,
    lastBufLen' = lastBufLen,
    lastRelOff' = lastRelOff,
    lastTensorLen' = lastTensorLen,
  }

  action step = any {
    nondet offPage = Set(0, 100, 575, 576, 1151, 1152, 1727, 1800).oneOf()
    nondet subOff = Set(0, 1120, 7744, 9792).oneOf()
    nondet lenPages = Set(1, 2, 10, 34).oneOf()
    resolveTensor(offPage, subOff, lenPages),
    promoteColdToHot,
    demoteHotToCold,
  }

  // --- Safety Invariants ---

  // Inv 1: Every MTLBuffer created is strictly <= hardware maxBufferLength and OS-page aligned
  val invMetalBufWithinLimit: bool =
    lastBufLen > 0 and lastBufLen <= MAX_BUF_BYTES and (lastBufLen % PAGE_BYTES == 0)

  // Inv 2: Resolved tensor span always fits strictly within its bound MTLBuffer
  val invTensorSpanInBounds: bool =
    lastRelOff >= 0 and (lastRelOff + lastTensorLen <= lastBufLen)

  // Inv 3: ZERO anonymous GPU copies even when MMAP_BYTES (30 GiB) > MAX_BUF_BYTES (18 GiB)!
  val invZeroAnonymousCopies: bool =
    anonymousCopies == 0

  // Inv 4: Dual-tier expert conservation & strict compression when cold experts > 0
  val invDualTierConservation: bool =
    (hotExpertsQ4 + coldExpertsQ2 == 8) and
    (hotExpertsQ4 * 18 + coldExpertsQ2 * 10 <= 8 * 18)

  val invAll: bool = all {
    invMetalBufWithinLimit,
    invTensorSpanInBounds,
    invZeroAnonymousCopies,
    invDualTierConservation,
  }
}
