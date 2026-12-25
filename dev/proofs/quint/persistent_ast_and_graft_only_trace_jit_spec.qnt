// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for:
//   1. Cached wave-session Trace-JIT attachment + graft-only preemption admission
//   2. Cross-turn persistent Streaming-AST boundary transition (lexical reset + bounded symbols)

module persistent_ast_and_graft_only_trace_jit_spec {
  pure val MAX_AST_ENTRIES: int = 2048

  var wsTraceJitAttached: bool
  var lastAttachMissedLiveTjb: bool
  var astInFence: bool
  var astDelimDepth: int
  var astRingLen: int
  var astContEntries: int
  var astSymEntries: int
  var lastHealthyDfPreempted: bool
  var lastLexicalLeaked: bool
  var lastFreshResetLeaked: bool

  pure def tjPreemptAdmissible(fedIsTj: bool, dfOn: bool, dfNotCd: bool, auxCand: bool): bool =
    if (not(auxCand)) false
    else if (not(fedIsTj)) false
    else (not(dfOn) or not(dfNotCd))

  action init = all {
    wsTraceJitAttached' = false,
    lastAttachMissedLiveTjb' = false,
    astInFence' = false,
    astDelimDepth' = 0,
    astRingLen' = 0,
    astContEntries' = 0,
    astSymEntries' = 0,
    lastHealthyDfPreempted' = false,
    lastLexicalLeaked' = false,
    lastFreshResetLeaked' = false,
  }

  action beginTurn = {
    nondet sameConv = oneOf(Set(true, false))
    nondet hasTjb = oneOf(Set(true, false))
    val nextAttached = if (hasTjb) true else wsTraceJitAttached
    val nextFence = false
    val nextDepth = 0
    val nextRing = 0
    val nextCont = if (sameConv) astContEntries else 0
    val nextSym = if (sameConv) astSymEntries else 0
    all {
      wsTraceJitAttached' = nextAttached,
      lastAttachMissedLiveTjb' = (hasTjb and not(nextAttached)),
      astInFence' = nextFence,
      astDelimDepth' = nextDepth,
      astRingLen' = nextRing,
      astContEntries' = nextCont,
      astSymEntries' = nextSym,
      lastHealthyDfPreempted' = false,
      lastLexicalLeaked' = (nextFence or nextDepth > 0 or nextRing > 0),
      lastFreshResetLeaked' = (not(sameConv) and (nextCont > 0 or nextSym > 0)),
    }
  }

  action observeAstCode = {
    nondet addC = oneOf(Set(1, 5, 20))
    nondet addS = oneOf(Set(1, 4, 12))
    val nc = if (astContEntries + addC > MAX_AST_ENTRIES) MAX_AST_ENTRIES else astContEntries + addC
    val ns = if (astSymEntries + addS > MAX_AST_ENTRIES) MAX_AST_ENTRIES else astSymEntries + addS
    all {
      astInFence' = true,
      astDelimDepth' = if (astDelimDepth < 8) astDelimDepth + 1 else 8,
      astRingLen' = if (astRingLen < 16) astRingLen + 1 else 16,
      astContEntries' = nc,
      astSymEntries' = ns,
      wsTraceJitAttached' = wsTraceJitAttached,
      lastAttachMissedLiveTjb' = false,
      lastHealthyDfPreempted' = false,
      lastLexicalLeaked' = false,
      lastFreshResetLeaked' = false,
    }
  }

  action decodeWave = {
    nondet dfOn = oneOf(Set(true, false))
    nondet dfNotCd = oneOf(Set(true, false))
    nondet fedIsTj = oneOf(Set(true, false))
    val tjPre = tjPreemptAdmissible(fedIsTj, dfOn, dfNotCd, true)
    all {
      lastHealthyDfPreempted' = (tjPre and dfOn and dfNotCd),
      lastAttachMissedLiveTjb' = false,
      lastLexicalLeaked' = false,
      lastFreshResetLeaked' = false,
      wsTraceJitAttached' = wsTraceJitAttached,
      astInFence' = astInFence,
      astDelimDepth' = astDelimDepth,
      astRingLen' = astRingLen,
      astContEntries' = astContEntries,
      astSymEntries' = astSymEntries,
    }
  }

  action step = any {
    beginTurn,
    observeAstCode,
    decodeWave,
  }

  val invNoHealthyDfPreempt = not(lastHealthyDfPreempted)
  val invLiveTjbAttachedOnHit = not(lastAttachMissedLiveTjb)
  val invAstBounded = astContEntries <= MAX_AST_ENTRIES and astSymEntries <= MAX_AST_ENTRIES
  val invNoTurnLexicalLeak = not(lastLexicalLeaked)
  val invFreshResetClean = not(lastFreshResetLeaked)

  val invAll =
    invNoHealthyDfPreempt and
    invLiveTjbAttachedOnHit and
    invAstBounded and
    invNoTurnLexicalLeak and
    invFreshResetClean
}
