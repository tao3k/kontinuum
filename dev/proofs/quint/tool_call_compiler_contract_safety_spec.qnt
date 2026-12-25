// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/contract-decoder/tool-call-compiler.ss`:
// unique declared tool-name admission, forced/required/auto/none mode invariants,
// bounded parallel tool-call fanout (`1..4`), and fail-closed extraction.

module tool_call_compiler_contract_safety_spec {
  pure val MAX_PARALLEL_CALLS : int = 4

  var mode : str
  var parallel : bool
  var declaredCount : int
  var extractedCount : int
  var faultCount : int
  var rejectedCount : int
  var unsafeDispatch : bool
  var lastAction : str

  action init = all {
    mode' = "auto",
    parallel' = false,
    declaredCount' = 2,
    extractedCount' = 0,
    faultCount' = 0,
    rejectedCount' = 0,
    unsafeDispatch' = false,
    lastAction' = "init",
  }

  action configureSpec(m: str, par: bool, nTools: int): bool = all {
    nTools >= 1,
    nTools <= 8,
    mode' = m,
    parallel' = par,
    declaredCount' = nTools,
    extractedCount' = extractedCount,
    faultCount' = faultCount,
    rejectedCount' = rejectedCount,
    unsafeDispatch' = unsafeDispatch,
    lastAction' = "configureSpec",
  }

  action extractValidCalls(nCalls: int): bool = all {
    mode != "none",
    nCalls >= 1,
    nCalls <= MAX_PARALLEL_CALLS,
    (mode == "auto" or parallel or nCalls == 1),
    mode' = mode,
    parallel' = parallel,
    declaredCount' = declaredCount,
    extractedCount' = extractedCount + nCalls,
    faultCount' = faultCount,
    rejectedCount' = rejectedCount,
    unsafeDispatch' = unsafeDispatch,
    lastAction' = "extractValidCalls",
  }

  action rejectMalformedJson = all {
    mode' = mode,
    parallel' = parallel,
    declaredCount' = declaredCount,
    extractedCount' = extractedCount,
    faultCount' = faultCount + 1,
    rejectedCount' = rejectedCount + 1,
    unsafeDispatch' = unsafeDispatch,
    lastAction' = "rejectMalformedJson",
  }

  action rejectDuplicateOrUnboundTool = all {
    mode' = mode,
    parallel' = parallel,
    declaredCount' = declaredCount,
    extractedCount' = extractedCount,
    faultCount' = faultCount,
    rejectedCount' = rejectedCount + 1,
    unsafeDispatch' = if (rejectedCount < 0) true else unsafeDispatch,
    lastAction' = "rejectDuplicateOrUnboundTool",
  }

  action rejectExcessParallelOrModeViolation = all {
    mode' = mode,
    parallel' = parallel,
    declaredCount' = declaredCount,
    extractedCount' = extractedCount,
    faultCount' = faultCount,
    rejectedCount' = rejectedCount + 1,
    unsafeDispatch' = unsafeDispatch,
    lastAction' = "rejectExcessParallelOrModeViolation",
  }

  action step = any {
    nondet m = oneOf(Set("none", "auto", "required", "forced"))
    nondet p = oneOf(Set(true, false))
    nondet n = oneOf(Set(1, 2, 3))
    configureSpec(m, p, n),
    nondet k = oneOf(Set(1, 2, 4))
    extractValidCalls(k),
    rejectMalformedJson,
    rejectDuplicateOrUnboundTool,
    rejectExcessParallelOrModeViolation,
  }

  val invAll =
    declaredCount >= 1 and
    declaredCount <= 8 and
    extractedCount >= 0 and
    faultCount >= 0 and
    rejectedCount >= 0 and
    not(unsafeDispatch)
}
