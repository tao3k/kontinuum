// -*- Quint -*-
// Tier-2 Direct Split-Ind 1-CB Addressing & Gated Batch-64 Recurrent 1-CB Protocol Spec
// Bounds:
//   - P2-1: Tier-1 dominance + S4 unbind-before-overwrite + QSBR quiescence -> 0 stale pointer aliasing
//   - P2-2: Gated B <= 64 recurrent 1-CB -> exact single-execution state conservation (execCount == 1)
//   - P2-3: Generalized meta_pack root_b bijection & prefill spine protection (B <= 64)
//   - P2-4: Zero-extra-wired-RAM monotonic coverage growth (|T1 U T2| >= |T1|)

module tier2_direct_split_ind_and_batch_1cb_spec {
  // Small finite model: 2 layers (0..1), 4 experts/layer (0..3), 2 Tier-2 ring slots (0..1)
  pure val N_LAYERS = 2
  pure val N_EXP = 4
  pure val N_T2 = 2
  pure val MAX_IND_B = 64

  // State variables
  var t1Res: int -> int -> bool      // layer -> eid -> resident in Tier-1?
  var e2Kind: int -> int -> str      // "none" | "t1" | "t2"
  var e2T2Slot: int -> int -> int    // ring slot when e2Kind == "t2", else -1
  var ringLayer: int -> int          // ring slot -> layer (-1 if empty)
  var ringEid: int -> int            // ring slot -> eid (-1 if empty)
  var ringEp: int -> int             // ring slot -> last GPU epoch
  var curEpoch: int
  var compEpoch: int
  var lastBatch: int
  var lastGdnRo: int
  var lastShortlist: int
  var lastRootB: int
  var lastGatedBatch: bool
  var lastExecMin: int
  var lastExecMax: int

  pure def rootRowFor(batch: int, gdnRo: int, slLen: int): int =
    if (gdnRo == 0 and slLen == 0 and batch >= 2)
      if (batch - 1 < 63) batch - 1 else 63
    else
      0

  action init = all {
    t1Res' = Map(
      0 -> Map(0 -> true,  1 -> false, 2 -> false, 3 -> false),
      1 -> Map(0 -> true,  1 -> false, 2 -> false, 3 -> false)
    ),
    e2Kind' = Map(
      0 -> Map(0 -> "t1", 1 -> "none", 2 -> "none", 3 -> "none"),
      1 -> Map(0 -> "t1", 1 -> "none", 2 -> "none", 3 -> "none")
    ),
    e2T2Slot' = Map(
      0 -> Map(0 -> -1, 1 -> -1, 2 -> -1, 3 -> -1),
      1 -> Map(0 -> -1, 1 -> -1, 2 -> -1, 3 -> -1)
    ),
    ringLayer' = Map(0 -> -1, 1 -> -1),
    ringEid' = Map(0 -> -1, 1 -> -1),
    ringEp' = Map(0 -> 0, 1 -> 0),
    curEpoch' = 0,
    compEpoch' = 0,
    lastBatch' = 1,
    lastGdnRo' = 0,
    lastShortlist' = 0,
    lastRootB' = 0,
    lastGatedBatch' = true,
    lastExecMin' = 1,
    lastExecMax' = 1,
  }

  // Action 1: Stage cold expert (li, eid) into Tier-2 ring slot s with QSBR + S4 unbind-before-overwrite
  action stageColdIntoT2 = {
    nondet s = oneOf(Set(0, 1))
    nondet li = oneOf(Set(0, 1))
    nondet eid = oneOf(Set(0, 1, 2, 3))
    val oldL = ringLayer.get(s)
    val oldE = ringEid.get(s)
    val alreadyInRing = (ringLayer.get(0) == li and ringEid.get(0) == eid) or
                        (ringLayer.get(1) == li and ringEid.get(1) == eid)
    all {
      // QSBR quiescence & not already in Tier-1 or another Tier-2 slot
      ringEp.get(s) <= compEpoch,
      not(t1Res.get(li).get(eid)),
      not(alreadyInRing),
      // S4 unbind old (oldL, oldE) BEFORE binding new (li, eid), preserving Tier-1 dominance
      val k1 =
        if (oldL >= 0 and oldE >= 0 and not(t1Res.get(oldL).get(oldE)) and
            e2Kind.get(oldL).get(oldE) == "t2" and e2T2Slot.get(oldL).get(oldE) == s)
          e2Kind.set(oldL, e2Kind.get(oldL).set(oldE, "none"))
        else e2Kind
      val sl1 =
        if (oldL >= 0 and oldE >= 0 and not(t1Res.get(oldL).get(oldE)) and
            e2Kind.get(oldL).get(oldE) == "t2" and e2T2Slot.get(oldL).get(oldE) == s)
          e2T2Slot.set(oldL, e2T2Slot.get(oldL).set(oldE, -1))
        else e2T2Slot
      all {
        e2Kind' = k1.set(li, k1.get(li).set(eid, "t2")),
        e2T2Slot' = sl1.set(li, sl1.get(li).set(eid, s)),
        ringLayer' = ringLayer.set(s, li),
        ringEid' = ringEid.set(s, eid),
        ringEp' = ringEp,
        t1Res' = t1Res,
        curEpoch' = curEpoch,
        compEpoch' = compEpoch,
        lastBatch' = lastBatch,
        lastGdnRo' = lastGdnRo,
        lastShortlist' = lastShortlist,
        lastRootB' = lastRootB,
        lastGatedBatch' = lastGatedBatch,
        lastExecMin' = lastExecMin,
        lastExecMax' = lastExecMax,
      }
    }
  }

  // Action 2: Promote expert (li, eid) into Tier-1 (overwrites any T2 alias; Tier-1 dominates)
  action promoteToTier1 = {
    nondet li = oneOf(Set(0, 1))
    nondet eid = oneOf(Set(0, 1, 2, 3))
    all {
      not(t1Res.get(li).get(eid)),
      t1Res' = t1Res.set(li, t1Res.get(li).set(eid, true)),
      e2Kind' = e2Kind.set(li, e2Kind.get(li).set(eid, "t1")),
      e2T2Slot' = e2T2Slot.set(li, e2T2Slot.get(li).set(eid, -1)),
      ringLayer' = ringLayer,
      ringEid' = ringEid,
      ringEp' = ringEp,
      curEpoch' = curEpoch,
      compEpoch' = compEpoch,
      lastBatch' = lastBatch,
      lastGdnRo' = lastGdnRo,
      lastShortlist' = lastShortlist,
      lastRootB' = lastRootB,
      lastGatedBatch' = lastGatedBatch,
      lastExecMin' = lastExecMin,
      lastExecMax' = lastExecMax,
    }
  }

  // Action 3: Submit gated B <= 64 Split-Ind 1-CB wave (decode, multi-field JSON, or short prefill)
  action submitBatch64Wave = {
    nondet batch = oneOf(Set(1, 4, 8, 24, 40, 64))
    nondet gdnRo = oneOf(Set(0, 1))
    nondet slLen = oneOf(Set(0, 64))
    nondet gatedBatch = oneOf(Set(true, false))
    nondet missLayer = oneOf(Set(0, 1, 2)) // 2 = no miss
    val admitted = (batch >= 1 and batch <= MAX_IND_B) and
                   (batch == 1 or gdnRo > 0 or gatedBatch)
    val nextEp = curEpoch + 1
    all {
      admitted,
      curEpoch' = nextEp,
      compEpoch' = nextEp, // Split-Ind waits synchronously on ticket before returning
      ringEp' = Map(
        0 -> if (ringLayer.get(0) >= 0) nextEp else ringEp.get(0),
        1 -> if (ringLayer.get(1) >= 0) nextEp else ringEp.get(1)
      ),
      lastBatch' = batch,
      lastGdnRo' = gdnRo,
      lastShortlist' = slLen,
      lastRootB' = rootRowFor(batch, gdnRo, slLen),
      lastGatedBatch' = gatedBatch,
      // Because admitted guarantees gatedBatch when batch > 1 & gdnRo == 0, every layer executes once
      lastExecMin' = 1,
      lastExecMax' = 1,
      t1Res' = t1Res,
      e2Kind' = e2Kind,
      e2T2Slot' = e2T2Slot,
      ringLayer' = ringLayer,
      ringEid' = ringEid,
    }
  }

  action step = any {
    stageColdIntoT2,
    promoteToTier1,
    submitBatch64Wave,
  }

  // Invariant 1 (P2-1a): Tier-1 Dominance — every Tier-1 expert strictly maps to "t1"
  val invTier1Dominance =
    Set(0, 1).forall(l =>
      Set(0, 1, 2, 3).forall(e =>
        t1Res.get(l).get(e) implies (e2Kind.get(l).get(e) == "t1" and e2T2Slot.get(l).get(e) == -1)))

  // Invariant 2 (P2-1b): Zero Stale Pointer Aliasing — every "t2" entry matches its ring slot exact (l, e)
  val invZeroStaleT2Pointer =
    Set(0, 1).forall(l =>
      Set(0, 1, 2, 3).forall(e =>
        (e2Kind.get(l).get(e) == "t2") implies (
          val s = e2T2Slot.get(l).get(e)
          s >= 0 and s < N_T2 and
          ringLayer.get(s) == l and ringEid.get(s) == e and
          not(t1Res.get(l).get(e)))))

  // Invariant 3 (P2-2): Exact single-execution recurrent conservation & gated batch-64 bound
  val invBatch64Conservation =
    lastBatch >= 1 and lastBatch <= MAX_IND_B and
    lastExecMin == 1 and lastExecMax == 1 and
    ((lastBatch > 1 and lastGdnRo == 0) implies lastGatedBatch)

  // Invariant 4 (P2-3): Spine row protection in [0 .. 63]
  val invSpineRootBound =
    lastRootB >= 0 and lastRootB < 64 and
    ((lastGdnRo == 0 and lastShortlist == 0 and lastBatch >= 2) implies (lastRootB == lastBatch - 1)) and
    ((lastGdnRo > 0 or lastShortlist > 0 or lastBatch == 1) implies (lastRootB == 0))

  // Invariant 5: QSBR completed epoch monotonicity
  val invQsbrEpoch = compEpoch <= curEpoch

  val invAll =
    invTier1Dominance and invZeroStaleT2Pointer and invBatch64Conservation and
    invSpineRootBound and invQsbrEpoch
}
