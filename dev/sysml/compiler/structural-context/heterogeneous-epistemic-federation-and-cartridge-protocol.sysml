// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural, Cross-Plane & Adversarial Architecture Contract:
//   RFC-0019 (01.19) — Cross-Architecture Two-Sort Byzantine Epistemic Federation
//   Over `32 MiB` Universal Staging Ring (`48.02`).

package KontinuumHeterogeneousEpistemicFederationAndCartridgeProtocol {
    private import ScalarValues::*;

    requirement <'REQ-RFC-0019-1'> TwoSortEpistemicWireEnvelopeAlgebraReq {
        doc /* Every epistemic federation frame staged over the `32 MiB` 4-bucket
             * staging ring (`48.02`) SHALL begin with an exact `64-byte` header
             * separating `Universal` (`E_univ`, canonical UTF-8 / `ThoughtGraphAST` /
             * `ASCENT` / `L0` byte-DFA, strictly forbidding raw token IDs or KV tensors
             * across distinct vocabularies) from `Isomorphic` (`E_iso`, `Sigma_c^(4)`
             * takeover locked to matching `weightMerkleRoot` and `layoutDigest`). */
    }

    requirement <'REQ-RFC-0019-2'> ZeroTrustTwoTierByzantineAdmissionAndTakeoverReq {
        doc /* Receivers SHALL ignore sender-claimed LCB headers unless backed either by
             * `Tier-0` local `ASCENT` re-deduction (`0` GPU waves) or `Tier-1` batched
             * `Tier-C` logit margin re-anchoring (`margin > 2*epsHw` zero-wave mount,
             * `[-2*epsHw, 2*epsHw]` single-wave tie re-anchor with `0%` honest false
             * slashing, `< -2*epsHw` Byzantine rejection), and `Bucket 3` `2 x 8 MiB`
             * Ping-Pong writes SHALL always target `1 - activeSlot`. */
    }

    part def EpistemicFederationEnvelopeContract {
        attribute headerBytes : Integer;
        attribute payloadPlusHeaderFitsBucket : Boolean;
        attribute macValid : Boolean;
        attribute claimedRiskLcbMnats : Integer;
        attribute tauCertMnats : Integer;
        attribute isUniversalSort : Boolean;
        attribute sameVocabulary : Boolean;
        attribute carriesRawTokenIdOrKv : Boolean;
        attribute sameWeightMerkleAndLayout : Boolean;
        attribute hasTier0AscentProof : Boolean;
        attribute localAscentVerified : Boolean;
        attribute recvMarginMilli : Integer;
        attribute twoEpsHwMilli : Integer;
        attribute forgedPacketMounted : Boolean;
        attribute honestPeerSlashed : Boolean;
        attribute bucket3ActiveSlot : Integer;
        attribute bucket3WriteSlot : Integer;
        attribute closePendingCertMask : Integer;
        attribute requiredFullCertMask : Integer;
    }

    calc def FederationEnvelopeAdmitted {
        in e : EpistemicFederationEnvelopeContract;
        return ok : Boolean =
            (e.headerBytes == 64) and
            e.payloadPlusHeaderFitsBucket and
            e.macValid and
            (e.claimedRiskLcbMnats <= e.tauCertMnats) and
            ((not e.isUniversalSort) or (not e.carriesRawTokenIdOrKv) or e.sameVocabulary) and
            (e.isUniversalSort or e.sameWeightMerkleAndLayout) and
            (not e.forgedPacketMounted) and
            (not e.honestPeerSlashed) and
            ((not e.isUniversalSort) or
             (((not e.hasTier0AscentProof) or e.localAscentVerified) and
              (e.hasTier0AscentProof or (e.recvMarginMilli >= -e.twoEpsHwMilli)))) and
            ((e.bucket3ActiveSlot == 0) or (e.bucket3ActiveSlot == 1)) and
            (e.bucket3WriteSlot == (1 - e.bucket3ActiveSlot)) and
            (e.closePendingCertMask == e.requiredFullCertMask);
    }

    // Positive Witnesses (2)
    part admittedCrossArchUniversalLemmaCartridge : EpistemicFederationEnvelopeContract {
        attribute :>> headerBytes = 64;
        attribute :>> payloadPlusHeaderFitsBucket = true;
        attribute :>> macValid = true;
        attribute :>> claimedRiskLcbMnats = 76;
        attribute :>> tauCertMnats = 105;
        attribute :>> isUniversalSort = true;
        attribute :>> sameVocabulary = false;
        attribute :>> carriesRawTokenIdOrKv = false;
        attribute :>> sameWeightMerkleAndLayout = false;
        attribute :>> hasTier0AscentProof = true;
        attribute :>> localAscentVerified = true;
        attribute :>> recvMarginMilli = 0;
        attribute :>> twoEpsHwMilli = 30;
        attribute :>> forgedPacketMounted = false;
        attribute :>> honestPeerSlashed = false;
        attribute :>> bucket3ActiveSlot = 0;
        attribute :>> bucket3WriteSlot = 1;
        attribute :>> closePendingCertMask = 15;
        attribute :>> requiredFullCertMask = 15;
    }

    part admittedIsomorphicBucket3HotCutTakeover : EpistemicFederationEnvelopeContract {
        attribute :>> headerBytes = 64;
        attribute :>> payloadPlusHeaderFitsBucket = true;
        attribute :>> macValid = true;
        attribute :>> claimedRiskLcbMnats = 40;
        attribute :>> tauCertMnats = 105;
        attribute :>> isUniversalSort = false;
        attribute :>> sameVocabulary = true;
        attribute :>> carriesRawTokenIdOrKv = false;
        attribute :>> sameWeightMerkleAndLayout = true;
        attribute :>> hasTier0AscentProof = false;
        attribute :>> localAscentVerified = false;
        attribute :>> recvMarginMilli = 90;
        attribute :>> twoEpsHwMilli = 30;
        attribute :>> forgedPacketMounted = false;
        attribute :>> honestPeerSlashed = false;
        attribute :>> bucket3ActiveSlot = 1;
        attribute :>> bucket3WriteSlot = 0;
        attribute :>> closePendingCertMask = 15;
        attribute :>> requiredFullCertMask = 15;
    }

    // Red-Team Adversarial Negative Mutants (6)
    part rejectedM1CrossVocabRawTokenGossip : EpistemicFederationEnvelopeContract {
        attribute :>> headerBytes = 64;
        attribute :>> payloadPlusHeaderFitsBucket = true;
        attribute :>> macValid = true;
        attribute :>> claimedRiskLcbMnats = 50;
        attribute :>> tauCertMnats = 105;
        attribute :>> isUniversalSort = true;
        attribute :>> sameVocabulary = false;
        attribute :>> carriesRawTokenIdOrKv = true;
        attribute :>> sameWeightMerkleAndLayout = false;
        attribute :>> hasTier0AscentProof = false;
        attribute :>> localAscentVerified = false;
        attribute :>> recvMarginMilli = 80;
        attribute :>> twoEpsHwMilli = 30;
        attribute :>> forgedPacketMounted = false;
        attribute :>> honestPeerSlashed = false;
        attribute :>> bucket3ActiveSlot = 0;
        attribute :>> bucket3WriteSlot = 1;
        attribute :>> closePendingCertMask = 15;
        attribute :>> requiredFullCertMask = 15;
    }

    part rejectedM2SpoofedLowLcbHeaderMountedWithoutReanchor : EpistemicFederationEnvelopeContract {
        attribute :>> headerBytes = 64;
        attribute :>> payloadPlusHeaderFitsBucket = true;
        attribute :>> macValid = true;
        attribute :>> claimedRiskLcbMnats = 10;
        attribute :>> tauCertMnats = 105;
        attribute :>> isUniversalSort = true;
        attribute :>> sameVocabulary = false;
        attribute :>> carriesRawTokenIdOrKv = false;
        attribute :>> sameWeightMerkleAndLayout = false;
        attribute :>> hasTier0AscentProof = false;
        attribute :>> localAscentVerified = false;
        attribute :>> recvMarginMilli = -340;
        attribute :>> twoEpsHwMilli = 30;
        attribute :>> forgedPacketMounted = true;
        attribute :>> honestPeerSlashed = false;
        attribute :>> bucket3ActiveSlot = 0;
        attribute :>> bucket3WriteSlot = 1;
        attribute :>> closePendingCertMask = 15;
        attribute :>> requiredFullCertMask = 15;
    }

    part rejectedM3HonestCrossSiliconDriftFalselySlashed : EpistemicFederationEnvelopeContract {
        attribute :>> headerBytes = 64;
        attribute :>> payloadPlusHeaderFitsBucket = true;
        attribute :>> macValid = true;
        attribute :>> claimedRiskLcbMnats = 60;
        attribute :>> tauCertMnats = 105;
        attribute :>> isUniversalSort = true;
        attribute :>> sameVocabulary = false;
        attribute :>> carriesRawTokenIdOrKv = false;
        attribute :>> sameWeightMerkleAndLayout = false;
        attribute :>> hasTier0AscentProof = false;
        attribute :>> localAscentVerified = false;
        attribute :>> recvMarginMilli = -12;
        attribute :>> twoEpsHwMilli = 30;
        attribute :>> forgedPacketMounted = false;
        attribute :>> honestPeerSlashed = true;
        attribute :>> bucket3ActiveSlot = 0;
        attribute :>> bucket3WriteSlot = 1;
        attribute :>> closePendingCertMask = 15;
        attribute :>> requiredFullCertMask = 15;
    }

    part rejectedM4MismatchedMerkleIsomorphicTakeover : EpistemicFederationEnvelopeContract {
        attribute :>> headerBytes = 64;
        attribute :>> payloadPlusHeaderFitsBucket = true;
        attribute :>> macValid = true;
        attribute :>> claimedRiskLcbMnats = 40;
        attribute :>> tauCertMnats = 105;
        attribute :>> isUniversalSort = false;
        attribute :>> sameVocabulary = true;
        attribute :>> carriesRawTokenIdOrKv = false;
        attribute :>> sameWeightMerkleAndLayout = false;
        attribute :>> hasTier0AscentProof = false;
        attribute :>> localAscentVerified = false;
        attribute :>> recvMarginMilli = 90;
        attribute :>> twoEpsHwMilli = 30;
        attribute :>> forgedPacketMounted = false;
        attribute :>> honestPeerSlashed = false;
        attribute :>> bucket3ActiveSlot = 0;
        attribute :>> bucket3WriteSlot = 1;
        attribute :>> closePendingCertMask = 15;
        attribute :>> requiredFullCertMask = 15;
    }

    part rejectedM5OverwriteActiveBucket3PingPongSlot : EpistemicFederationEnvelopeContract {
        attribute :>> headerBytes = 64;
        attribute :>> payloadPlusHeaderFitsBucket = true;
        attribute :>> macValid = true;
        attribute :>> claimedRiskLcbMnats = 40;
        attribute :>> tauCertMnats = 105;
        attribute :>> isUniversalSort = false;
        attribute :>> sameVocabulary = true;
        attribute :>> carriesRawTokenIdOrKv = false;
        attribute :>> sameWeightMerkleAndLayout = true;
        attribute :>> hasTier0AscentProof = false;
        attribute :>> localAscentVerified = false;
        attribute :>> recvMarginMilli = 90;
        attribute :>> twoEpsHwMilli = 30;
        attribute :>> forgedPacketMounted = false;
        attribute :>> honestPeerSlashed = false;
        attribute :>> bucket3ActiveSlot = 1;
        attribute :>> bucket3WriteSlot = 1;
        attribute :>> closePendingCertMask = 15;
        attribute :>> requiredFullCertMask = 15;
    }

    part rejectedM6OverflowedBucketOrUndischargedClosePending : EpistemicFederationEnvelopeContract {
        attribute :>> headerBytes = 64;
        attribute :>> payloadPlusHeaderFitsBucket = false;
        attribute :>> macValid = true;
        attribute :>> claimedRiskLcbMnats = 40;
        attribute :>> tauCertMnats = 105;
        attribute :>> isUniversalSort = true;
        attribute :>> sameVocabulary = false;
        attribute :>> carriesRawTokenIdOrKv = false;
        attribute :>> sameWeightMerkleAndLayout = false;
        attribute :>> hasTier0AscentProof = true;
        attribute :>> localAscentVerified = true;
        attribute :>> recvMarginMilli = 90;
        attribute :>> twoEpsHwMilli = 30;
        attribute :>> forgedPacketMounted = false;
        attribute :>> honestPeerSlashed = false;
        attribute :>> bucket3ActiveSlot = 0;
        attribute :>> bucket3WriteSlot = 1;
        attribute :>> closePendingCertMask = 14;
        attribute :>> requiredFullCertMask = 15;
    }

    calc def Audit {
        return ok : Boolean =
            FederationEnvelopeAdmitted(admittedCrossArchUniversalLemmaCartridge) and
            FederationEnvelopeAdmitted(admittedIsomorphicBucket3HotCutTakeover) and
            not FederationEnvelopeAdmitted(rejectedM1CrossVocabRawTokenGossip) and
            not FederationEnvelopeAdmitted(rejectedM2SpoofedLowLcbHeaderMountedWithoutReanchor) and
            not FederationEnvelopeAdmitted(rejectedM3HonestCrossSiliconDriftFalselySlashed) and
            not FederationEnvelopeAdmitted(rejectedM4MismatchedMerkleIsomorphicTakeover) and
            not FederationEnvelopeAdmitted(rejectedM5OverwriteActiveBucket3PingPongSlot) and
            not FederationEnvelopeAdmitted(rejectedM6OverflowedBucketOrUndischargedClosePending);
    }
}
