// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team Adversarial Falsification Suite (10/10 Mutants Killed) for RFC-0010 (01.10):
// Cross-Architecture Two-Sort Byzantine Epistemic Federation Over `32 MiB` Staging Ring.

module heterogeneous_epistemic_federation_adversarial {
  import heterogeneous_epistemic_federation_spec.* from "./heterogeneous_epistemic_federation_spec"

  // Mutant 1: Admitting raw token IDs across distinct model vocabularies
  action faultCrossVocabRawTokenLeak: bool = all {
    crossVocabRawTokenLeaked' = true,
    mountedUniversalLemmas' = mountedUniversalLemmas, forgeriesAccepted' = forgeriesAccepted,
    honestNodesSlashed' = honestNodesSlashed, isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3ActiveSlot' = bucket3ActiveSlot, bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucket3Gen' = bucket3Gen, bucketOverflowed' = bucketOverflowed,
    ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape, certMask' = certMask,
  }

  // Mutant 2: Trusting sender-claimed `risk_lcb_mnats <= 105` header without Tier-0/Tier-1 verification
  action faultAcceptHeaderSpoofedForgery: bool = all {
    forgeriesAccepted' = 1,
    mountedUniversalLemmas' = mountedUniversalLemmas, crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    honestNodesSlashed' = honestNodesSlashed, isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3ActiveSlot' = bucket3ActiveSlot, bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucket3Gen' = bucket3Gen, bucketOverflowed' = bucketOverflowed,
    ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape, certMask' = certMask,
  }

  // Mutant 3: Bit-hash Byzantine check falsely slashing honest cross-silicon FP16/BF16 drift
  action faultFalseSlashHonestCrossSiliconPeer: bool = all {
    honestNodesSlashed' = 1,
    mountedUniversalLemmas' = mountedUniversalLemmas, crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    forgeriesAccepted' = forgeriesAccepted, isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3ActiveSlot' = bucket3ActiveSlot, bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucket3Gen' = bucket3Gen, bucketOverflowed' = bucketOverflowed,
    ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape, certMask' = certMask,
  }

  // Mutant 4: Mounting isomorphic `Sigma_c^(4)` cut across mismatched `weight_merkle_root`
  action faultMountMismatchedWeightMerkleCut: bool = all {
    isoMismatchedMerkleMounted' = true,
    mountedUniversalLemmas' = mountedUniversalLemmas, crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    forgeriesAccepted' = forgeriesAccepted, honestNodesSlashed' = honestNodesSlashed,
    bucket3ActiveSlot' = bucket3ActiveSlot, bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucket3Gen' = bucket3Gen, bucketOverflowed' = bucketOverflowed,
    ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape, certMask' = certMask,
  }

  // Mutant 5: Overwriting active Ping-Pong slot in `Bucket 3` during `SIGKILL`-vulnerable write
  action faultOverwriteActiveBucket3PingPongSlot: bool = all {
    bucket3LastWriteSlot' = bucket3ActiveSlot,
    bucket3Gen' = 2,
    mountedUniversalLemmas' = mountedUniversalLemmas, crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    forgeriesAccepted' = forgeriesAccepted, honestNodesSlashed' = honestNodesSlashed,
    isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted, bucket3ActiveSlot' = bucket3ActiveSlot,
    bucketOverflowed' = bucketOverflowed, ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape,
    certMask' = certMask,
  }

  // Mutant 6: Out-of-range Ping-Pong slot index (`>= 2`)
  action faultInvalidPingPongSlotIndex: bool = all {
    bucket3ActiveSlot' = 2,
    mountedUniversalLemmas' = mountedUniversalLemmas, crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    forgeriesAccepted' = forgeriesAccepted, honestNodesSlashed' = honestNodesSlashed,
    isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3LastWriteSlot' = bucket3LastWriteSlot, bucket3Gen' = bucket3Gen,
    bucketOverflowed' = bucketOverflowed, ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape,
    certMask' = certMask,
  }

  // Mutant 7: Payload overflow past `48.02` staging ring bucket ceiling
  action faultStagingBucketBoundsOverflow: bool = all {
    bucketOverflowed' = true,
    mountedUniversalLemmas' = mountedUniversalLemmas, crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    forgeriesAccepted' = forgeriesAccepted, honestNodesSlashed' = honestNodesSlashed,
    isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3ActiveSlot' = bucket3ActiveSlot, bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucket3Gen' = bucket3Gen, ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape,
    certMask' = certMask,
  }

  // Mutant 8: Generation rollback on dead-worker resurrection
  action faultDeadWorkerGenerationUnderflow: bool = all {
    bucket3Gen' = -1,
    mountedUniversalLemmas' = mountedUniversalLemmas, crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    forgeriesAccepted' = forgeriesAccepted, honestNodesSlashed' = honestNodesSlashed,
    isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3ActiveSlot' = bucket3ActiveSlot, bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucketOverflowed' = bucketOverflowed, ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape,
    certMask' = certMask,
  }

  // Mutant 9: Negative lemma counter corruption
  action faultLemmaCounterUnderflow: bool = all {
    mountedUniversalLemmas' = -1,
    crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked, forgeriesAccepted' = forgeriesAccepted,
    honestNodesSlashed' = honestNodesSlashed, isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3ActiveSlot' = bucket3ActiveSlot, bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucket3Gen' = bucket3Gen, bucketOverflowed' = bucketOverflowed,
    ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape, certMask' = certMask,
  }

  // Mutant 10: Undischarged `closePending` obligation bit on remote cartridge mount
  action faultUndischargedFederationClosePending: bool = all {
    certMask' = 14,
    mountedUniversalLemmas' = mountedUniversalLemmas, crossVocabRawTokenLeaked' = crossVocabRawTokenLeaked,
    forgeriesAccepted' = forgeriesAccepted, honestNodesSlashed' = honestNodesSlashed,
    isoMismatchedMerkleMounted' = isoMismatchedMerkleMounted,
    bucket3ActiveSlot' = bucket3ActiveSlot, bucket3LastWriteSlot' = bucket3LastWriteSlot,
    bucket3Gen' = bucket3Gen, bucketOverflowed' = bucketOverflowed,
    ucDropDeflectedToIpEscape' = ucDropDeflectedToIpEscape,
  }

  run heterogeneousFederationFullConvergenceTest =
    init
      .then(receiveUniversalEnvelope(false, true, 72, true, true, 0, true))
      .then(receiveUniversalEnvelope(false, true, 88, false, false, 18, true))
      .then(receiveUniversalEnvelope(false, true, 10, false, false, -340, true))
      .then(deflectLossyUcDropToIpEscape)
      .then(sigkillTakeoverBucket3(true))
      .expect(and {
        invAll,
        (mountedUniversalLemmas == 2),
        (forgeriesAccepted == 0),
        (honestNodesSlashed == 0),
        (ucDropDeflectedToIpEscape == 1),
        (bucket3Gen == 2)
      })

  run faultCrossVocabRawTokenLeakRefutedTest =
    init.then(faultCrossVocabRawTokenLeak).expect(not(invAll))

  run faultAcceptHeaderSpoofedForgeryRefutedTest =
    init.then(faultAcceptHeaderSpoofedForgery).expect(not(invAll))

  run faultFalseSlashHonestCrossSiliconPeerRefutedTest =
    init.then(faultFalseSlashHonestCrossSiliconPeer).expect(not(invAll))

  run faultMountMismatchedWeightMerkleCutRefutedTest =
    init.then(faultMountMismatchedWeightMerkleCut).expect(not(invAll))

  run faultOverwriteActiveBucket3PingPongSlotRefutedTest =
    init.then(faultOverwriteActiveBucket3PingPongSlot).expect(not(invAll))

  run faultInvalidPingPongSlotIndexRefutedTest =
    init.then(faultInvalidPingPongSlotIndex).expect(not(invAll))

  run faultStagingBucketBoundsOverflowRefutedTest =
    init.then(faultStagingBucketBoundsOverflow).expect(not(invAll))

  run faultDeadWorkerGenerationUnderflowRefutedTest =
    init.then(faultDeadWorkerGenerationUnderflow).expect(not(invAll))

  run faultLemmaCounterUnderflowRefutedTest =
    init.then(faultLemmaCounterUnderflow).expect(not(invAll))

  run faultUndischargedFederationClosePendingRefutedTest =
    init.then(faultUndischargedFederationClosePending).expect(not(invAll))
}
