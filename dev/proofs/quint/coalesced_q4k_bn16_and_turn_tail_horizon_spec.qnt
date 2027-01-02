// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for High-Occupancy 16-Lane Coalesced `BN=16, BK=128`
// `Q4_K` Dense Verify Tiling & Turn-Tail `room`-Invariant Diffusion Horizon
// Conservation.

module coalesced_q4k_bn16_and_turn_tail_horizon_spec {

  pure def pairedKBk128SramBytes(bn: int): int =
    (8 + bn) * 132 * 2

  pure def residentTgs(sram: int): int =
    if (sram <= 0) 0 else 32768 / sram

  pure def horizonCommitVerifyCap(dfVcap: int, dfHw: int): int =
    if (dfVcap <= dfHw) dfVcap else dfHw

  pure def deadTokenHorizonCap(cfgBlk: int, maxCap: int): int = {
    val raw = if (maxCap > 0 and maxCap < cfgBlk) maxCap else cfgBlk
    if (raw >= 16) 16 else if (raw >= 8) 8 else 4
  }

  pure def turnHorizonPreserved(curBlk: int, maxBlk: int): int =
    if (curBlk <= 0) (if (maxBlk > 4) maxBlk else 4)
    else if (maxBlk >= 8) {
      val floored = if (curBlk < 8) 8 else curBlk
      if (floored > maxBlk) maxBlk else floored
    } else {
      if (curBlk > maxBlk) maxBlk else curBlk
    }

  var bn: int
  var cfgBlk: int
  var curBlk: int
  var dfVcap: int
  var dfHw: int
  var room: int
  var turnId: int

  action init = all {
    bn' = 16,
    cfgBlk' = 16,
    curBlk' = 8,
    dfVcap' = 16,
    dfHw' = 16,
    room' = 64,
    turnId' = 1,
  }

  action stepWave = {
    nondet nextRoom = oneOf(Set(1, 2, 3, 4, 5, 7, 8, 16, 32, 64))
    nondet nextCap = oneOf(Set(8, 16))
    val hwCap = horizonCommitVerifyCap(nextCap, dfHw)
    val top = deadTokenHorizonCap(cfgBlk, hwCap)
    all {
      bn' = bn,
      cfgBlk' = cfgBlk,
      dfVcap' = nextCap,
      dfHw' = dfHw,
      room' = nextRoom,
      curBlk' = if (curBlk > top) top else curBlk,
      turnId' = turnId,
    }
  }

  action stepGrowHorizon = {
    val hwCap = horizonCommitVerifyCap(dfVcap, dfHw)
    val top = deadTokenHorizonCap(cfgBlk, hwCap)
    all {
      bn' = bn,
      cfgBlk' = cfgBlk,
      dfVcap' = dfVcap,
      dfHw' = dfHw,
      room' = room,
      curBlk' = if (top >= 16) 16 else 8,
      turnId' = turnId,
    }
  }

  action stepNewTurn = {
    nondet nextRoom = oneOf(Set(16, 64, 512))
    all {
      bn' = bn,
      cfgBlk' = cfgBlk,
      dfVcap' = dfVcap,
      dfHw' = dfHw,
      room' = nextRoom,
      curBlk' = turnHorizonPreserved(curBlk, cfgBlk),
      turnId' = turnId + 1,
    }
  }

  action step = any {
    stepWave,
    stepGrowHorizon,
    stepNewTurn,
  }

  // Invariants
  val invBn16Occupancy =
    pairedKBk128SramBytes(bn) == 6336 and residentTgs(pairedKBk128SramBytes(bn)) == 5

  val invHorizonNeverCollapsesTo4 =
    curBlk >= 8 and curBlk <= cfgBlk

  val invCommitCapIgnoresTailRoom =
    horizonCommitVerifyCap(dfVcap, dfHw) >= 8

  val invEpilogueFitsSram =
    4 * 8 * bn <= 8 * 132 and 4 * 8 * bn * 4 <= bn * 132 * 2

  val invAll = all {
    invBn16Occupancy,
    invHorizonNeverCollapsesTo4,
    invCommitCapIgnoresTailRoom,
    invEpilogueFitsSram,
  }
}
