// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for L1 `json-proto` Four-Dimensional Epistemic
// Annihilation Dynamic Configuration Domain (`profiles/config/epistemic-annihilation.ss`).

module epistemic_annihilation_config_safety_spec {
  pure val Q_OFF              = 0
  pure val Q_WHITESPACE_PUNCT = 1
  pure val Q_STRICT_ALNUM     = 2

  var lastAction         : str
  var super32Enabled     : bool
  var super32CutoffMilli : int
  var super32CapBlocks   : int
  var cpsSramBytes       : int
  var mimoMaxStreams     : int
  var mimoFreezeEos      : bool
  var quotientPolicy     : int
  var quotientKlMilli    : int
  var traceJitAnchor     : int
  var traceJitKAnon      : int
  var requireZeroUlp     : bool
  var requireIdempotent  : bool
  var unsafeAdmits       : int

  action init = all {
    lastAction'         = "init",
    super32Enabled'     = false,
    super32CutoffMilli' = 18020,
    super32CapBlocks'   = 512,
    cpsSramBytes'       = 24576,
    mimoMaxStreams'     = 8,
    mimoFreezeEos'      = true,
    quotientPolicy'     = Q_OFF,
    quotientKlMilli'    = 50,
    traceJitAnchor'     = 6,
    traceJitKAnon'      = 2,
    requireZeroUlp'     = true,
    requireIdempotent'  = true,
    unsafeAdmits'       = 0,
  }

  action composeValidLayer(
    s32En: bool, cutoff: int, sram: int, streams: int,
    qPol: int, qKl: int, kAnon: int
  ): bool = all {
    cutoff >= 18020 and cutoff <= 60000,
    sram >= 8192 and sram <= 65536,
    streams >= 1 and streams <= 32,
    qPol >= Q_OFF and qPol <= Q_STRICT_ALNUM,
    qKl >= 0 and qKl <= 250,
    kAnon >= 2 and kAnon <= 64,
    lastAction'         = "compose-layer",
    super32Enabled'     = s32En,
    super32CutoffMilli' = cutoff,
    super32CapBlocks'   = super32CapBlocks,
    cpsSramBytes'       = sram,
    mimoMaxStreams'     = streams,
    mimoFreezeEos'      = true,
    quotientPolicy'     = qPol,
    quotientKlMilli'    = qKl,
    traceJitAnchor'     = traceJitAnchor,
    traceJitKAnon'      = kAnon,
    requireZeroUlp'     = true,
    requireIdempotent'  = true,
    unsafeAdmits'       = if (cutoff < 18020) unsafeAdmits + 1 else unsafeAdmits,
  }

  action step = {
    nondet s32En = oneOf(Set(false, true))
    nondet cutoff = oneOf(Set(18020, 24000, 60000))
    nondet sram = oneOf(Set(8192, 24576, 65536))
    nondet streams = oneOf(Set(1, 8, 32))
    nondet qPol = oneOf(Set(Q_OFF, Q_WHITESPACE_PUNCT, Q_STRICT_ALNUM))
    nondet qKl = oneOf(Set(0, 50, 250))
    nondet kAnon = oneOf(Set(2, 8, 64))
    composeValidLayer(s32En, cutoff, sram, streams, qPol, qKl, kAnon)
  }

  val invAll =
    super32CutoffMilli >= 18020 and super32CutoffMilli <= 60000 and
    super32CapBlocks >= 32 and super32CapBlocks <= 16384 and
    cpsSramBytes >= 8192 and cpsSramBytes <= 65536 and
    mimoMaxStreams >= 1 and mimoMaxStreams <= 32 and
    quotientPolicy >= Q_OFF and quotientPolicy <= Q_STRICT_ALNUM and
    quotientKlMilli >= 0 and quotientKlMilli <= 250 and
    traceJitAnchor >= 4 and traceJitAnchor <= 16 and
    traceJitKAnon >= 2 and traceJitKAnon <= 64 and
    mimoFreezeEos and requireZeroUlp and requireIdempotent and
    unsafeAdmits == 0
}
