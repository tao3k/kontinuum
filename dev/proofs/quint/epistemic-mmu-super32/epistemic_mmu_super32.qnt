// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint 0.33.0 State-Machine Model for EMMU Columnar Super32 Exact Interval
// Attention Pruner & Canonical 6-Field 3-Repo Frame Contract (REQ-EMMU-10..11).

module epistemic_mmu_super32 {
  type BlockRec = {
    domain: int,
    seqVer: int,
    upperMilli: int,
    trueMaxMilli: int
  }

  pure val BLOCK_IDS: Set[int] = Set(0, 1, 2, 3, 4, 5)
  pure val N_BLOCKS: int = 6
  pure val N_SINK: int = 1
  pure val N_LOCAL: int = 2

  var blocks: int -> BlockRec
  var lastKept: Set[int]
  var lastPruned: Set[int]
  var lastReqDomain: int
  var lastThreshMilli: int
  var lastFrameDomain: int
  var lastFrameRole: int
  var lastFrameValid: bool

  action init = all {
    blocks' = BLOCK_IDS.mapBy(b => {
      domain: 1, seqVer: 0, upperMilli: 100, trueMaxMilli: 50
    }),
    lastKept' = Set(),
    lastPruned' = Set(),
    lastReqDomain' = 1,
    lastThreshMilli' = -9210,
    lastFrameDomain' = 0,
    lastFrameRole' = 0,
    lastFrameValid' = false
  }

  action updateBlock(b: int, dom: int, dredDead: bool, writing: bool, tMax: int, slack: int): bool =
    val sv = (if (dredDead) 2 else 0) + (if (writing) 1 else 0)
    all {
      blocks' = blocks.set(b, {
        domain: dom, seqVer: sv,
        trueMaxMilli: tMax,
        upperMilli: tMax + slack // outward-rounded upper bound >= trueMax
      }),
      lastKept' = Set(), lastPruned' = Set(),
      lastReqDomain' = lastReqDomain, lastThreshMilli' = lastThreshMilli,
      lastFrameDomain' = lastFrameDomain, lastFrameRole' = lastFrameRole,
      lastFrameValid' = lastFrameValid
    }

  action pruneQuery(reqDom: int, thresh: int): bool =
    val eligible = BLOCK_IDS.filter(b =>
      val r = blocks.get(b)
      reqDom > 0 and r.domain == reqDom and (r.seqVer % 4 == 0)
    )
    val pruned = eligible.filter(b =>
      val r = blocks.get(b)
      (b >= N_SINK) and (b + N_LOCAL < N_BLOCKS) and (r.upperMilli < thresh)
    )
    val kept = eligible.exclude(pruned)
    all {
      blocks' = blocks,
      lastKept' = kept,
      lastPruned' = pruned,
      lastReqDomain' = reqDom,
      lastThreshMilli' = thresh,
      lastFrameDomain' = lastFrameDomain, lastFrameRole' = lastFrameRole,
      lastFrameValid' = lastFrameValid
    }

  action admitFrame(dom: int, role: int, spanCnt: int, ordered: bool, digOk: bool): bool =
    val ok = dom > 0 and role >= 0 and role <= 3 and spanCnt >= 0 and spanCnt <= 64 and ordered and digOk
    all {
      blocks' = blocks,
      lastKept' = lastKept, lastPruned' = lastPruned,
      lastReqDomain' = lastReqDomain, lastThreshMilli' = lastThreshMilli,
      lastFrameDomain' = if (ok) dom else lastFrameDomain,
      lastFrameRole' = if (ok) role else lastFrameRole,
      lastFrameValid' = if (ok) true else lastFrameValid
    }

  action step = any {
    nondet b = oneOf(BLOCK_IDS)
    nondet dom = oneOf(Set(0, 1, 2))
    nondet dead = oneOf(Set(true, false))
    nondet wr = oneOf(Set(true, false))
    nondet tMax = oneOf(Set(-15000, -10000, -5000, 0, 5000))
    nondet slack = oneOf(Set(0, 50, 500))
    updateBlock(b, dom, dead, wr, tMax, slack),

    nondet reqDom = oneOf(Set(0, 1, 2))
    nondet thresh = oneOf(Set(-12000, -9210, -2000))
    pruneQuery(reqDom, thresh),

    nondet dom = oneOf(Set(0, 1, 2))
    nondet role = oneOf(Set(0, 1, 2, 3, 9))
    nondet sc = oneOf(Set(0, 4, 64, 99))
    nondet ord = oneOf(Set(true, false))
    nondet dig = oneOf(Set(true, false))
    admitFrame(dom, role, sc, ord, dig)
  }

  // --- Safety Invariants (REQ-EMMU-10 & REQ-EMMU-11) ---

  val invSinkAndLocalNeverPruned = lastPruned.forall(b =>
    (b >= N_SINK) and (b + N_LOCAL < N_BLOCKS)
  )

  val invZeroFalseNegativePrune = lastPruned.forall(b =>
    blocks.get(b).trueMaxMilli < lastThreshMilli
  )

  val invKeptTenantAndDredClean = lastKept.forall(b =>
    val r = blocks.get(b)
    lastReqDomain > 0 and r.domain == lastReqDomain and (r.seqVer % 4 == 0)
  )

  val invFrameSound =
    (not(lastFrameValid)) or (lastFrameDomain > 0 and lastFrameRole >= 0 and lastFrameRole <= 3)

  val invAll =
    invSinkAndLocalNeverPruned and invZeroFalseNegativePrune and
    invKeptTenantAndDredClean and invFrameSound
}
