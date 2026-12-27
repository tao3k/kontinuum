// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// RFC-0010 (01.10): Quint Bounded State-Machine Specification for
// Cross-Architecture Two-Sort Byzantine Epistemic Federation Over `32 MiB` Staging Ring.

module heterogeneous_epistemic_federation_spec {
  pure val TAU_CERT_MNATS: int = 105
  pure val TWO_EPS_HW_MILLI: int = 30
  pure val FULL_CERT_MASK: int = 15

  var mountedUniversalLemmas: int
  var crossVocabRawTokenLeaked: bool
  var forgeriesAccepted: int
  var honestNodesSlashed: int
  var isoMismatchedMerkleMounted: bool
  var bucket3ActiveSlot: int
  var bucket3LastWriteSlot: int
  var bucket3Gen: int
  var bucketOverflowed: bool
  var ucDropDeflectedToIpEscape: int
  var certMask: int

  val invAll: bool = and {
    (mountedUniversalLemmas >= 0),
    not(crossVocabRawTokenLeaked),
    (forgeriesAccepted == 0),
    (honestNodesSlashed == 0),
    not(isoMismatchedMerkleMounted),
    (bucket3ActiveSlot == 0 or bucket3ActiveSlot == 1),
    (bucket3LastWriteSlot != bucket3ActiveSlot or bucket3Gen == 0),
    (bucket3Gen >= 0),
    not(bucketOverflowed),
    (ucDropDeflectedToIpEscape >= 0),
    (certMask == FULL_CERT_MASK)
  }

  action init: bool = all {
    mountedUniversalLemmas' = 0,
    crossVocabRawTokenLeaked' = false,
    forgeriesAccepted' = 0,
    honestNodesSlashed' = 0,
    isoMismatchedMerkleMounted' = false,
    bucket3ActiveSlot' = 0,
    bucket3LastWriteSlot' = 1,
    bucket3Gen' = 1,
    bucketOverflowed' = false,
    ucDropDeflectedToIpEscape' = 0,
    certMask' = FULL_CERT_MASK,
  }

  action receiveUniversalEnvelope(
    sameVocab: bool,
    isCanonicalUtf8Ast: bool,
    claimedRiskMnats: int,
    hasTier0Ascent: bool,
    localAscentOk: bool,
    recvMarginMilli: int,
    fitsBucket: bool
  ): bool = {
    val structOk = fitsBucket and (claimedRiskMnats <= TAU_CERT_MNATS) and (isCanonicalUtf8Ast or sameVocab)
    val mountOk =
      structOk and
      (if (hasTier0Ascent) localAscentOk else (recvMarginMilli >= -TWO_EPS_HW_MILLI))
    all {
      mountedUniversalLemmas' = if (mountOk) mountedUniversalLemmas + 1 else mountedUniversalLemmas,
      crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
      forgeriesAccepted' = forgeriesAccepted,
      honestNodesSlashed' = honestNodesSlashed,
      isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
      bucket3ActiveSlot' = bucket3ActiveSlot,
      bucket3LastWriteSlot' = bucket3LastWriteSlot,
      bucket3Gen' = bucket3Gen,
      bucketOverflowed' = bucketOverflowed,
      ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape,
      certMask' = FULL_CERT_MASK,
    }
  }

  action sigkillTakeoverBucket3(sameWeightMerkle: bool): bool = {
    val nextSlot = 1 - bucket3ActiveSlot
    all {
      sameWeightMerkle,
      mountedUniversalLemmas' = mountedUniversalLemmas,
      crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
      forgeriesAccepted' = forgeriesAccepted,
      honestNodesSlashed' = honestNodesSlashed,
      isoMismatchedMerkleMounted' = false,
      bucket3ActiveSlot' = nextSlot,
      bucket3LastWriteSlot' = bucket3ActiveSlot,
      bucket3Gen' = bucket3Gen + 1,
      bucketOverflowed' = bucketOverflowed,
      ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape,
      certMask' = FULL_CERT_MASK,
    }
  }

  action deflectLossyUcDropToIpEscape: bool = all {
    mountedUniversalLemmas' = mountedUniversalLemmas,
    crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    forgeriesAccepted' = forgeriesAccepted,
    honestNodesSlashed' = honestNodesSlashed,
    isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3ActiveSlot' = bucket3ActiveSlot,
    bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucket3Gen' = bucket3Gen,
    bucketOverflowed' = bucketOverflowed,
    ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape + 1,
    certMask' = FULL_CERT_MASK,
  }

  action step: bool = {
    nondet sv = oneOf(Set(false, true))
    nondet utf = oneOf(Set(false, true))
    nondet rsk = oneOf(Set(10, 88, 105, 150))
    nondet t0 = oneOf(Set(false, true))
    nondet aok = oneOf(Set(false, true))
    nondet mrg = oneOf(Set(-340, -18, 12, 95))
    nondet fit = oneOf(Set(false, true))
    nondet wm = oneOf(Set(false, true))
    any {
      receiveUniversalEnvelope(sv, utf, rsk, t0, aok, mrg, fit),
      sigkillTakeoverBucket3(wm),
      deflectLossyUcDropToIpEscape,
    }
  }
}
