// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package SelfEvolutionEval {
    private import ScalarValues::*;

    enum def EvalVerdict {
        enum decline;
        enum calibratedReject;
        enum promote;
    }

    calc def GroundTruthVerified {
        in shaMatches : Boolean;
        in producerMatches : Boolean;
        in cmdOk : Boolean;
        in hwOk : Boolean;
        in specOk : Boolean;
        in biTemporalClean : Boolean;
        in taintClean : Boolean;
        return : Boolean;
        shaMatches and producerMatches and cmdOk and hwOk and
            specOk and biTemporalClean and taintClean
    }

    calc def CalibrateVerdict {
        doc /* LLM self-claim has zero promotion authority; Context Graph ground truth governs. */
        in llmClaimedPass : Boolean;
        in shaMatches : Boolean;
        in producerMatches : Boolean;
        in cmdOk : Boolean;
        in hwOk : Boolean;
        in specOk : Boolean;
        in biTemporalClean : Boolean;
        in taintClean : Boolean;
        return : EvalVerdict;
        if not taintClean ? EvalVerdict::decline
        else if GroundTruthVerified(shaMatches, producerMatches, cmdOk, hwOk, specOk, biTemporalClean, taintClean) ?
            EvalVerdict::promote
        else EvalVerdict::calibratedReject
    }

    calc def BrokenEdgeCount {
        in shaMatches : Boolean;
        in producerMatches : Boolean;
        in cmdOk : Boolean;
        in hwOk : Boolean;
        in specOk : Boolean;
        in biTemporalClean : Boolean;
        in taintClean : Boolean;
        return : Integer;
        (if shaMatches ? 0 else 1) +
        (if producerMatches ? 0 else 1) +
        (if cmdOk ? 0 else 1) +
        (if hwOk ? 0 else 1) +
        (if specOk ? 0 else 1) +
        (if biTemporalClean ? 0 else 1) +
        (if taintClean ? 0 else 1)
    }

    calc def EffectiveWeightedScore {
        in verified : Boolean;
        in wTok : Integer; in mTok : Integer;
        in wLat : Integer; in mLat : Integer;
        in wKv : Integer;  in mKv : Integer;
        in wPeer : Integer; in mPeer : Integer;
        return : Integer;
        if verified ? (wTok * mTok + wLat * mLat + wKv * mKv + wPeer * mPeer) else 0
    }

    calc def SelfEvolutionEvalBoundary {
        attribute hallucinatedScore : Integer =
            EffectiveWeightedScore(false, 10, 1000000, 10, 1000000, 5, 1000, 5, 1000);
        attribute verifiedScoreA : Integer =
            EffectiveWeightedScore(true, 10, 512, 2, 10, 5, 100, 3, 20);
        attribute verifiedScoreB : Integer =
            EffectiveWeightedScore(true, 10, 48, 200, 50, 5, 100, 3, 20);
        return : Boolean;
        // 1. LLM self-claim is invariant and never grants promotion
        CalibrateVerdict(true, true, true, true, false, true, true, true) == EvalVerdict::calibratedReject and
        CalibrateVerdict(false, true, true, true, false, true, true, true) == EvalVerdict::calibratedReject and
        // 2. Broken-edge count is 0 iff verified, >= 1 whenever falsified
        BrokenEdgeCount(true, true, true, true, true, true, true) == 0 and
        BrokenEdgeCount(true, true, true, false, true, false, true) == 2 and
        // 3. Tainted evidence fails closed uniquely to decline
        CalibrateVerdict(true, true, true, true, true, true, true, false) == EvalVerdict::decline and
        // 4. Full ground-truth promotes
        CalibrateVerdict(false, true, true, true, true, true, true, true) == EvalVerdict::promote and
        // 5. Admissibility dominance: 1M fake metric hallucination scores 0 < verified candidates
        hallucinatedScore == 0 and
        hallucinatedScore < verifiedScoreA and
        hallucinatedScore < verifiedScoreB and
        verifiedScoreB > verifiedScoreA
    }
}
