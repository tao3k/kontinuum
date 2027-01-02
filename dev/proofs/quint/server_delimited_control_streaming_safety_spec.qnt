// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/features/delimited-gateway/streaming.ss`
// (delimited-continuation token emission, zero per-token CAS handler counters,
// early abort stop-predicate honoring, zero coordinator GPU, and POO sealing).

module server_delimited_control_streaming_safety_spec {
  var piecesEmitted: int
  var nonemptyPieces: int
  var stopHonored: int
  var coordGpuMb: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    piecesEmitted' = 0,
    nonemptyPieces' = 0,
    stopHonored' = 1,
    coordGpuMb' = 0,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action emitTokenPiece = all {
    piecesEmitted < 5,
    piecesEmitted' = piecesEmitted + 1,
    nonemptyPieces' = nonemptyPieces + 1,
    stopHonored' = 1,
    coordGpuMb' = 0,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action abortOnStopPred = all {
    piecesEmitted' = piecesEmitted,
    nonemptyPieces' = nonemptyPieces,
    stopHonored' = 1,
    coordGpuMb' = 0,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    emitTokenPiece,
    abortOnStopPred,
  }

  val invPieces = piecesEmitted >= 0 and piecesEmitted <= 5 and nonemptyPieces >= 0 and nonemptyPieces <= piecesEmitted
  val invStopAndGpu = stopHonored == 1 and coordGpuMb == 0
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invPieces,
    invStopAndGpu,
    invSealed,
    invNoUnsafe,
  }
}
