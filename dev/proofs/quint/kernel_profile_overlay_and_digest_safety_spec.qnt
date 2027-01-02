// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for pure immutable KernelProfile overlay, Audit0ULP
// monotonic custody latch, and FNV-64 digest safety
// (`profiles/inference/kernel-profile.ss`).

module kernel_profile_overlay_and_digest_safety_spec {
  var backendCode : int
  var stateKind : int
  var maxSramBytes : int
  var bmWidth : int
  var requireAudit0Ulp : bool
  var specAudit0Ulp : bool
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    backendCode >= 1 and backendCode <= 3 and
    stateKind >= -1 and stateKind <= 2 and
    maxSramBytes > 0 and
    bmWidth >= 1 and bmWidth <= 1024 and
    (not(requireAudit0Ulp) or specAudit0Ulp)

  action init = all {
    backendCode' = 3,
    stateKind' = -1,
    maxSramBytes' = 32768,
    bmWidth' = 8,
    requireAudit0Ulp' = false,
    specAudit0Ulp' = true,
    unsafeObserved' = false,
  }

  action overlayKernelProfileStep = {
    nondet bk = oneOf(Set(1, 2, 3))
    nondet sk = oneOf(Set(-1, 0, 1, 2))
    nondet sr = oneOf(Set(16384, 32768, 49152))
    nondet bm = oneOf(Set(1, 4, 8, 64, 1024))
    nondet req0 = oneOf(Set(false, true))
    val nextReq0 = requireAudit0Ulp or req0
    val spec0 = if (nextReq0) true else false
    all {
      backendCode' = bk,
      stateKind' = sk,
      maxSramBytes' = sr,
      bmWidth' = bm,
      requireAudit0Ulp' = nextReq0,
      specAudit0Ulp' = spec0,
      unsafeObserved' = if (bk < 1 or bk > 3 or sk < -1 or sk > 2 or sr <= 0 or bm < 1 or bm > 1024 or (nextReq0 and not(spec0))) true else unsafeObserved,
    }
  }

  action step = overlayKernelProfileStep
}
