// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Single-Authority Compiler Epistemic Sync Governor
// (`compiler/stratum-graph-kv/compiler-sync-governor.ss`).

module compiler_sync_governor_safety_spec {
  pure val MEMO_CAP       = 4
  pure val PEER_RESERVE   = 2
  pure val MAX_FREE_CELLS = 8

  var lastAction        : str
  var curEpoch          : int
  var memoSize          : int
  var freeCells         : int
  var oracleBuilt       : bool
  var oraclePublished   : bool
  var healthy           : bool
  var staleMemoAdmits   : int
  var negativeEpochHits : int
  var tornOracleReads   : int

  action init = all {
    lastAction'        = "init",
    curEpoch'          = 0,
    memoSize'          = 0,
    freeCells'         = MAX_FREE_CELLS,
    oracleBuilt'       = false,
    oraclePublished'   = false,
    healthy'           = true,
    staleMemoAdmits'   = 0,
    negativeEpochHits' = 0,
    tornOracleReads'   = 0,
  }

  action publishEpoch(extraWs: int, peerProtected: bool): bool = all {
    healthy,
    curEpoch >= 0,
    curEpoch < 6,
    extraWs >= 0,
    extraWs <= 3,
    if (peerProtected) (freeCells - extraWs >= PEER_RESERVE) else (freeCells - extraWs >= 0),
    lastAction'        = "publish-epoch",
    curEpoch'          = curEpoch + 1,
    memoSize'          = 0,
    freeCells'         = freeCells - extraWs,
    oracleBuilt'       = oracleBuilt,
    oraclePublished'   = oraclePublished,
    healthy'           = healthy,
    staleMemoAdmits'   = staleMemoAdmits,
    negativeEpochHits' = if (curEpoch < 0) negativeEpochHits + 1 else negativeEpochHits,
    tornOracleReads'   = tornOracleReads,
  }

  action insertMemo(observedEpoch: int, alreadyPresent: bool): bool = all {
    observedEpoch >= 0,
    observedEpoch == curEpoch,
    lastAction'        = if (alreadyPresent) "memo-hit" else "memo-insert",
    curEpoch'          = curEpoch,
    memoSize'          = if (alreadyPresent) memoSize
                         else if (memoSize < MEMO_CAP) memoSize + 1
                         else MEMO_CAP,
    freeCells'         = freeCells,
    oracleBuilt'       = oracleBuilt,
    oraclePublished'   = oraclePublished,
    healthy'           = healthy,
    staleMemoAdmits'   = staleMemoAdmits,
    negativeEpochHits' = negativeEpochHits,
    tornOracleReads'   = tornOracleReads,
  }

  action buildAndPublishOracle = all {
    not(oraclePublished),
    lastAction'        = "publish-oracle",
    curEpoch'          = curEpoch,
    memoSize'          = memoSize,
    freeCells'         = freeCells,
    oracleBuilt'       = true,
    oraclePublished'   = true,
    healthy'           = healthy,
    staleMemoAdmits'   = staleMemoAdmits,
    negativeEpochHits' = negativeEpochHits,
    tornOracleReads'   = tornOracleReads,
  }

  action reclaimCells = all {
    freeCells < MAX_FREE_CELLS,
    lastAction'        = "reclaim-cells",
    curEpoch'          = curEpoch,
    memoSize'          = memoSize,
    freeCells'         = MAX_FREE_CELLS,
    oracleBuilt'       = oracleBuilt,
    oraclePublished'   = oraclePublished,
    healthy'           = healthy,
    staleMemoAdmits'   = staleMemoAdmits,
    negativeEpochHits' = negativeEpochHits,
    tornOracleReads'   = tornOracleReads,
  }

  action step = any {
    nondet ws = oneOf(Set(0, 1, 2))
    nondet prot = oneOf(Set(true, false))
    publishEpoch(ws, prot),
    nondet pres = oneOf(Set(true, false))
    insertMemo(curEpoch, pres),
    buildAndPublishOracle,
    reclaimCells,
  }

  val invAll =
    curEpoch >= 0 and memoSize >= 0 and memoSize <= MEMO_CAP and freeCells >= 0 and
    (not(oraclePublished) or oracleBuilt) and
    staleMemoAdmits == 0 and negativeEpochHits == 0 and tornOracleReads == 0
}
