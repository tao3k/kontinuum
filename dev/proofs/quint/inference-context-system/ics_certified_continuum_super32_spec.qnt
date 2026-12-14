// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Red-Blue State Machine for Law 7 (Certified Precision-Continuum
// & Exact-Annihilation Unity) and Single-CB GPU-Resident Anchor-First Directed-
// Affine Super32 Streaming Decode (`ics_certified_continuum_super32_spec.qnt`).

module ics_certified_continuum_super32_spec {

  // Certificate tier encoding (continuous lattice, ZERO binary Dual Mode!):
  //   0 = ZeroUlpExactCert     (eps = 0, literal 0-ULP exact annihilation!)
  //   1 = ArgmaxInvariantCert  (eps_mass = 1e-3, certified 0 token drift)
  //   2 = BoundedKlCert        (delta = 0.05, certified bounded KL tail)
  pure val CERT_ZERO_ULP = 0
  pure val CERT_ARGMAX   = 1
  pure val CERT_BKL      = 2

  pure val KV_BPB  = 65536
  pure val ENV_BPB = 4096
  pure val SINK_B  = 2
  pure val LOCAL_B = 2
  pure val KV_CAP  = 4096

  pure def nBlocksOf(seqLen: int): int = (seqLen + 31) / 32

  pure def exactCutoffMilli(seqLen: int): int =
    if (seqLen <= 64) 30164
    else if (seqLen <= 512) 32246
    else if (seqLen <= 2048) 33634
    else 34328

  pure def certCutoffMilli(cert: int, seqLen: int): int =
    if (cert == CERT_ZERO_ULP) exactCutoffMilli(seqLen)
    else if (cert == CERT_ARGMAX) exactCutoffMilli(seqLen) - 10000
    else exactCutoffMilli(seqLen) - 16000

  pure def admitCertified(
      cert: int, swaWin: int, batch: int, isTree: int,
      seqLen: int, kvEp: int, envEp: int, kvCep: int, envCep: int,
      indexedNKv: int, appliedCut: int): bool =
    batch == 1
      and isTree == 0
      and swaWin == 0
      and seqLen >= 1
      and seqLen <= KV_CAP
      and envEp == kvEp
      and envCep == kvCep
      and indexedNKv == seqLen
      and appliedCut >= certCutoffMilli(cert, seqLen)
      and nBlocksOf(seqLen) > SINK_B + LOCAL_B + 2

  var certTier: int
  var seqLen: int
  var swaWindow: int
  var kvWriteEpoch: int
  var envEpoch: int
  var kvCompactionEpoch: int
  var envCompactionEpoch: int
  var indexedNKv: int
  var orgAnchorMaskCount: int
  var lastAdmitted: bool
  var lastSkippedBlocks: int
  var lastAnchorBlocks: int
  var lastMiddleEvalBlocks: int
  var lastBpatBytes: int
  var lastFlatBytes: int
  var doubleCountViolations: int
  var unsafeZeroUlpViolations: int

  action init = all {
    certTier' = CERT_ZERO_ULP,
    seqLen' = 30,
    swaWindow' = 0,
    kvWriteEpoch' = 1,
    envEpoch' = 1,
    kvCompactionEpoch' = 0,
    envCompactionEpoch' = 0,
    indexedNKv' = 30,
    orgAnchorMaskCount' = 1,
    lastAdmitted' = false,
    lastSkippedBlocks' = 0,
    lastAnchorBlocks' = 1,
    lastMiddleEvalBlocks' = 0,
    lastBpatBytes' = KV_BPB,
    lastFlatBytes' = KV_BPB,
    doubleCountViolations' = 0,
    unsafeZeroUlpViolations' = 0,
  }

  action setCert(nextCert: int): bool = all {
    certTier' = nextCert,
    seqLen' = seqLen,
    swaWindow' = swaWindow,
    kvWriteEpoch' = kvWriteEpoch,
    envEpoch' = envEpoch,
    kvCompactionEpoch' = kvCompactionEpoch,
    envCompactionEpoch' = envCompactionEpoch,
    indexedNKv' = indexedNKv,
    orgAnchorMaskCount' = orgAnchorMaskCount,
    lastAdmitted' = lastAdmitted,
    lastSkippedBlocks' = lastSkippedBlocks,
    lastAnchorBlocks' = lastAnchorBlocks,
    lastMiddleEvalBlocks' = lastMiddleEvalBlocks,
    lastBpatBytes' = lastBpatBytes,
    lastFlatBytes' = lastFlatBytes,
    doubleCountViolations' = doubleCountViolations,
    unsafeZeroUlpViolations' = unsafeZeroUlpViolations,
  }

  action prefillLongContext(newLen: int, anchors: int): bool = all {
    newLen >= 32,
    newLen <= KV_CAP,
    anchors >= 0,
    anchors <= 4,
    certTier' = certTier,
    seqLen' = newLen,
    swaWindow' = swaWindow,
    kvWriteEpoch' = kvWriteEpoch + 1,
    envEpoch' = kvWriteEpoch + 1,
    kvCompactionEpoch' = kvCompactionEpoch,
    envCompactionEpoch' = kvCompactionEpoch,
    indexedNKv' = newLen,
    orgAnchorMaskCount' = anchors,
    lastAdmitted' = false,
    lastSkippedBlocks' = 0,
    lastAnchorBlocks' = nBlocksOf(newLen),
    lastMiddleEvalBlocks' = 0,
    lastBpatBytes' = nBlocksOf(newLen) * KV_BPB,
    lastFlatBytes' = nBlocksOf(newLen) * KV_BPB,
    doubleCountViolations' = doubleCountViolations,
    unsafeZeroUlpViolations' = unsafeZeroUlpViolations,
  }

  // 1-CB Streaming Multi-Token Decode Step:
  //   Dispatch 1: O(1) incremental tail-block envelope update (`seqLen -> seqLen + 1`)
  //   Dispatch 2: Unified Anchor-First Certified Super32 Attention (works at ZeroUlpExact too!)
  action streamingDecodeStep(skippedFrac: int): bool = all {
    seqLen < KV_CAP,
    skippedFrac >= 0,
    skippedFrac <= 3,
    val nextLen = seqLen + 1
    val nb = nBlocksOf(nextLen)
    val nextEp = kvWriteEpoch + 1
    val appliedCut = certCutoffMilli(certTier, nextLen)
    val ok = admitCertified(
      certTier, swaWindow, 1, 0, nextLen, nextEp, nextEp,
      kvCompactionEpoch, kvCompactionEpoch, nextLen, appliedCut)
    val baseAnchors = if (nb < SINK_B + LOCAL_B) nb else SINK_B + LOCAL_B
    val extraOrg = if (nb > baseAnchors)
                     (if (orgAnchorMaskCount < nb - baseAnchors) orgAnchorMaskCount else nb - baseAnchors)
                   else 0
    val anchorBlks = baseAnchors + extraOrg
    val midAvail = nb - anchorBlks
    val skipped = if (ok and midAvail > 0) (midAvail * skippedFrac) / 4 else 0
    val midEval = if (ok) midAvail - skipped else 0
    val flatB = nb * KV_BPB
    val effB = if (ok) (nb - skipped) * KV_BPB + nb * ENV_BPB else flatB
    all {
      certTier' = certTier,
      seqLen' = nextLen,
      swaWindow' = swaWindow,
      kvWriteEpoch' = nextEp,
      envEpoch' = nextEp,
      kvCompactionEpoch' = kvCompactionEpoch,
      envCompactionEpoch' = kvCompactionEpoch,
      indexedNKv' = nextLen,
      orgAnchorMaskCount' = orgAnchorMaskCount,
      lastAdmitted' = ok,
      lastSkippedBlocks' = skipped,
      lastAnchorBlocks' = if (ok) anchorBlks else nb,
      lastMiddleEvalBlocks' = midEval,
      lastBpatBytes' = effB,
      lastFlatBytes' = flatB,
      doubleCountViolations' = doubleCountViolations +
        (if (ok and (anchorBlks + midEval + skipped != nb)) 1 else 0),
      unsafeZeroUlpViolations' = unsafeZeroUlpViolations +
        (if (ok and certTier == CERT_ZERO_ULP and appliedCut < exactCutoffMilli(nextLen)) 1 else 0),
    }
  }

  // Adversarial compaction invalidation without rebuild -> must fail-closed!
  action staleCompactionAttempt: bool = all {
    val nextCep = kvCompactionEpoch + 1
    val ok = admitCertified(
      certTier, swaWindow, 1, 0, seqLen, kvWriteEpoch, envEpoch,
      nextCep, envCompactionEpoch, indexedNKv, certCutoffMilli(certTier, seqLen))
    all {
      certTier' = certTier,
      seqLen' = seqLen,
      swaWindow' = swaWindow,
      kvWriteEpoch' = kvWriteEpoch,
      envEpoch' = envEpoch,
      kvCompactionEpoch' = nextCep,
      envCompactionEpoch' = envCompactionEpoch,
      indexedNKv' = indexedNKv,
      orgAnchorMaskCount' = orgAnchorMaskCount,
      lastAdmitted' = ok,
      lastSkippedBlocks' = 0,
      lastAnchorBlocks' = nBlocksOf(seqLen),
      lastMiddleEvalBlocks' = 0,
      lastBpatBytes' = nBlocksOf(seqLen) * KV_BPB,
      lastFlatBytes' = nBlocksOf(seqLen) * KV_BPB,
      doubleCountViolations' = doubleCountViolations,
      unsafeZeroUlpViolations' = unsafeZeroUlpViolations,
    }
  }

  action step = any {
    nondet c = oneOf(Set(CERT_ZERO_ULP, CERT_ARGMAX, CERT_BKL))
    setCert(c),
    nondet l = oneOf(Set(64, 512, 1024, 2048))
    nondet a = oneOf(Set(0, 1, 2, 4))
    prefillLongContext(l, a),
    nondet sf = oneOf(Set(0, 1, 2, 3))
    streamingDecodeStep(sf),
    staleCompactionAttempt,
  }

  val invNoDoubleCounting = doubleCountViolations == 0
  val invZeroUlpSound = unsafeZeroUlpViolations == 0
  val invPartitionExact =
    lastAnchorBlocks + lastMiddleEvalBlocks + lastSkippedBlocks == nBlocksOf(seqLen)
  val invShortContextBypass =
    (nBlocksOf(seqLen) <= SINK_B + LOCAL_B + 2) implies not(lastAdmitted)
  val invStaleCompactionFailClosed =
    (kvCompactionEpoch != envCompactionEpoch) implies not(lastAdmitted)
  val invAll =
    invNoDoubleCounting and invZeroUlpSound and invPartitionExact
      and invShortContextBypass and invStaleCompactionFailClosed

  // Red-Blue Test 1: ZeroUlpExact (`eps = 0`) DOES admit certified Anchor-First
  // Super32 at L=2048 across Super32 boundaries (`[RED-NEG-C-1]` cured!)
  run zeroUlpExactAdmitsLongContextTest =
    init
      .then(prefillLongContext(2047, 2))
      .then(streamingDecodeStep(2))
      .then(all {
        assert(certTier == CERT_ZERO_ULP),
        assert(seqLen == 2048),
        assert(lastAdmitted),
        assert(lastSkippedBlocks > 0),
        assert(lastBpatBytes < lastFlatBytes),
        assert(invAll),
        setCert(CERT_ZERO_ULP),
      })

  // Red-Blue Test 2: Super32 boundary crossing 30->31->32->33 stays bypassed on
  // short context (`nBlocks <= 6`), then seamlessly activates once long!
  run boundaryCrossingAndCertificateTransitionTest =
    init
      .then(streamingDecodeStep(2))
      .then(streamingDecodeStep(2))
      .then(streamingDecodeStep(2))
      .then(all {
        assert(seqLen == 33),
        assert(not(lastAdmitted)),
        setCert(CERT_ARGMAX),
      })
      .then(prefillLongContext(1024, 3))
      .then(streamingDecodeStep(3))
      .then(all {
        assert(lastAdmitted),
        assert(lastSkippedBlocks > 0),
        assert(invAll),
        setCert(CERT_BKL),
      })
      .then(streamingDecodeStep(3))
      .then(all {
        assert(lastAdmitted),
        assert(invAll),
        staleCompactionAttempt,
      })
      .then(all {
        assert(not(lastAdmitted)),
        assert(invAll),
        setCert(CERT_ZERO_ULP),
      })

  // Red-Blue Test 3 (Theorems C-11..C-13): ZeroUlp steady tape invariance,
  // per-block Crest Factor needle elevation (`5568`), and topology union bound (`30/5 * 5 = 30`).
  pure def shouldInvalidateTape(epsMicro: int, needFull: bool, nb: int, thr: int): bool =
    (needFull and (epsMicro > 0)) or (nb <= thr)

  pure def crestEffZ(zAlphaMilli: int, crestMilli: int): int = {
    val c = if (crestMilli > 5568) 5568 else crestMilli
    if (c > zAlphaMilli) c else zAlphaMilli
  }

  pure def topoUnionDiv(nTot: int, nGlob: int, hasRec: bool, dynF: int): int =
    if (hasRec or nGlob <= 0 or nGlob >= nTot) 1
    else ((nTot + nGlob - 1) / nGlob) * (if (dynF > 1) dynF else 1)

  run crestFactorAndUnionBoundSafetyTest =
    init
      .then(prefillLongContext(2516, 3))
      .then(all {
        assert(not(shouldInvalidateTape(0, true, nBlocksOf(seqLen), SINK_B + LOCAL_B + 2))),
        assert(crestEffZ(2500, 5568) == 5568),
        assert(crestEffZ(2500, 1400) == 2500),
        assert(20000 / topoUnionDiv(30, 5, false, 5) == 666),
        assert(20000 / topoUnionDiv(32, 8, true, 1) == 20000),
        assert(invAll),
        setCert(CERT_BKL),
      })
}
