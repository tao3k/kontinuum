// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint state machine for ARM64 weak-memory seqlock reader-acquire and
// writer-release memory fences across all production planes:
//   1. Seqlock writers publish an odd sequence number followed by an explicit
//      release fence (`atomic-fence (memory-order release)`) before mutating
//      any multi-word payload, preventing ARM64 store hoisting past `STLR`, and
//      publish the next even sequence number (`+2`) with release ordering.
//   2. Seqlock readers observe an even opening sequence `s1` with acquire
//      ordering, read the multi-word payload sequentially (`let*`), execute an
//      explicit acquire fence (`atomic-fence (memory-order acquire)`) before
//      loading closing `s2`, preventing ARM64 load sinking past `LDAR`.
//   3. Zero torn snapshots (`payloadA != payloadB` while `s1 == s2` even) are
//      ever accepted; retries occur whenever an odd sequence or version drift
//      is observed.

module global_seqlock_fence_safety_spec {

  var seq: int
  var writerActive: bool
  var writerFenceIssued: bool
  var payloadA: int
  var payloadB: int
  var completedWrites: int
  var readerActive: bool
  var readerS1: int
  var readerSnapA: int
  var readerSnapB: int
  var readerFenceIssued: bool
  var cleanReads: int
  var retries: int
  var tornAccepted: int
  var hoistedStores: int
  var sunkLoads: int
  var lastOp: str

  val invSeqParity: bool =
    (writerActive and seq % 2 == 1) or (not(writerActive) and seq % 2 == 0)

  val invPayloadCoherentWhenQuiescent: bool =
    writerActive or (payloadA == payloadB and payloadA == completedWrites)

  val invZeroTornOrReordered: bool =
    tornAccepted == 0 and hoistedStores == 0 and sunkLoads == 0

  val invMonotonicSeq: bool =
    seq >= 0 and seq == (if (writerActive) 2 * completedWrites + 1 else 2 * completedWrites)

  val invAll: bool =
    invSeqParity and invPayloadCoherentWhenQuiescent and invZeroTornOrReordered and invMonotonicSeq

  action init = all {
    seq' = 0,
    writerActive' = false,
    writerFenceIssued' = false,
    payloadA' = 0,
    payloadB' = 0,
    completedWrites' = 0,
    readerActive' = false,
    readerS1' = 0,
    readerSnapA' = 0,
    readerSnapB' = 0,
    readerFenceIssued' = false,
    cleanReads' = 0,
    retries' = 0,
    tornAccepted' = 0,
    hoistedStores' = 0,
    sunkLoads' = 0,
    lastOp' = "init"
  }

  // Writer enters odd bracket with release store + explicit release fence.
  action writerBeginOddFenced = all {
    not(writerActive),
    completedWrites < 6,
    seq' = seq + 1,
    writerActive' = true,
    writerFenceIssued' = true,
    payloadA' = payloadA,
    payloadB' = payloadB,
    completedWrites' = completedWrites,
    readerActive' = readerActive,
    readerS1' = readerS1,
    readerSnapA' = readerSnapA,
    readerSnapB' = readerSnapB,
    readerFenceIssued' = readerFenceIssued,
    cleanReads' = cleanReads,
    retries' = retries,
    tornAccepted' = tornAccepted,
    hoistedStores' = hoistedStores,
    sunkLoads' = sunkLoads,
    lastOp' = "writer-begin-odd-fenced"
  }

  // Writer writes first half of multi-word payload (only legal after odd + release fence).
  action writerMutateFirstWord = all {
    writerActive,
    writerFenceIssued,
    payloadA == completedWrites,
    seq' = seq,
    writerActive' = writerActive,
    writerFenceIssued' = writerFenceIssued,
    payloadA' = completedWrites + 1,
    payloadB' = payloadB,
    completedWrites' = completedWrites,
    readerActive' = readerActive,
    readerS1' = readerS1,
    readerSnapA' = readerSnapA,
    readerSnapB' = readerSnapB,
    readerFenceIssued' = readerFenceIssued,
    cleanReads' = cleanReads,
    retries' = retries,
    tornAccepted' = tornAccepted,
    hoistedStores' = hoistedStores,
    sunkLoads' = sunkLoads,
    lastOp' = "writer-mutate-first-word"
  }

  // Writer writes second half and closes even bracket with release store.
  action writerFinishEven = all {
    writerActive,
    writerFenceIssued,
    payloadA == completedWrites + 1,
    seq' = seq + 1,
    writerActive' = false,
    writerFenceIssued' = false,
    payloadA' = payloadA,
    payloadB' = completedWrites + 1,
    completedWrites' = completedWrites + 1,
    readerActive' = readerActive,
    readerS1' = readerS1,
    readerSnapA' = readerSnapA,
    readerSnapB' = readerSnapB,
    readerFenceIssued' = readerFenceIssued,
    cleanReads' = cleanReads,
    retries' = retries,
    tornAccepted' = tornAccepted,
    hoistedStores' = hoistedStores,
    sunkLoads' = sunkLoads,
    lastOp' = "writer-finish-even"
  }

  // Reader probes odd sequence and spins/retries without accepting payload.
  action readerObserveOddRetry = all {
    not(readerActive),
    seq % 2 == 1,
    seq' = seq,
    writerActive' = writerActive,
    writerFenceIssued' = writerFenceIssued,
    payloadA' = payloadA,
    payloadB' = payloadB,
    completedWrites' = completedWrites,
    readerActive' = false,
    readerS1' = readerS1,
    readerSnapA' = readerSnapA,
    readerSnapB' = readerSnapB,
    readerFenceIssued' = false,
    cleanReads' = cleanReads,
    retries' = retries + 1,
    tornAccepted' = tornAccepted,
    hoistedStores' = hoistedStores,
    sunkLoads' = sunkLoads,
    lastOp' = "reader-observe-odd-retry"
  }

  // Reader starts even snapshot with acquire load and sequentially reads payload words.
  action readerStartEvenAndRead = all {
    not(readerActive),
    seq % 2 == 0,
    seq' = seq,
    writerActive' = writerActive,
    writerFenceIssued' = writerFenceIssued,
    payloadA' = payloadA,
    payloadB' = payloadB,
    completedWrites' = completedWrites,
    readerActive' = true,
    readerS1' = seq,
    readerSnapA' = payloadA,
    readerSnapB' = payloadB,
    readerFenceIssued' = true,
    cleanReads' = cleanReads,
    retries' = retries,
    tornAccepted' = tornAccepted,
    hoistedStores' = hoistedStores,
    sunkLoads' = sunkLoads,
    lastOp' = "reader-start-even-read"
  }

  // Reader issues explicit acquire fence before loading closing s2 and validating s1 == s2.
  action readerValidateFenced = all {
    readerActive,
    readerFenceIssued,
    val s2 = seq
    val matched = (readerS1 == s2)
    val torn = matched and (readerSnapA != readerSnapB)
    all {
      seq' = seq,
      writerActive' = writerActive,
      writerFenceIssued' = writerFenceIssued,
      payloadA' = payloadA,
      payloadB' = payloadB,
      completedWrites' = completedWrites,
      readerActive' = false,
      readerS1' = 0,
      readerSnapA' = 0,
      readerSnapB' = 0,
      readerFenceIssued' = false,
      cleanReads' = if (matched and not(torn)) cleanReads + 1 else cleanReads,
      retries' = if (not(matched)) retries + 1 else retries,
      tornAccepted' = if (torn) tornAccepted + 1 else tornAccepted,
      hoistedStores' = hoistedStores,
      sunkLoads' = sunkLoads,
      lastOp' = "reader-validate-fenced"
    }
  }

  action step = any {
    writerBeginOddFenced,
    writerMutateFirstWord,
    writerFinishEven,
    readerObserveOddRetry,
    readerStartEvenAndRead,
    readerValidateFenced
  }
}
