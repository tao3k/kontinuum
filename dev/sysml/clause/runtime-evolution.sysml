// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerEvolution {
    private import ScalarValues::*;

    enum def TrustDomain {
        enum managedLogic;
        enum nativeProd;
        enum nativeEval;
    }

    enum def EvolutionRoute {
        enum decline;
        enum liveReuseKv;
        enum liveRecomputeKv;
        enum quiescentReuseKv;
        enum isolatedEval;
    }

    item def ProducerDigest {
        attribute weightsId : Integer;
        attribute prefixLayer : Integer;
        attribute numericMode : Integer;
        attribute kvLayout : Integer;
    }

    item def CandidateEnvelope {
        doc /* Minimal contract-gated delivery envelope from Marlin Agent CORE (marlin-agent-core). */
        attribute artifactSha256 : Integer;
        attribute targetEpoch : Integer;
        attribute domain : TrustDomain;
        attribute certified : Boolean;
        attribute extraWorkspaceCells : Integer;
        item producer : ProducerDigest;
    }

    calc def SameProducerDigest {
        in item a : ProducerDigest;
        in item b : ProducerDigest;
        return : Boolean;
        a.weightsId == b.weightsId and
            a.prefixLayer == b.prefixLayer and
            a.numericMode == b.numericMode and
            a.kvLayout == b.kvLayout
    }

    calc def ProdDomainAdmissible {
        in domain : TrustDomain;
        in certified : Boolean;
        return : Boolean;
        domain == TrustDomain::managedLogic or
            (domain == TrustDomain::nativeProd and certified)
    }

    calc def KvPrefixReusable {
        in rootReadable : Boolean;
        in rootTokens : Integer;
        in item rootProducer : ProducerDigest;
        in item targetProducer : ProducerDigest;
        return : Boolean;
        rootReadable and rootTokens > 0 and SameProducerDigest(rootProducer, targetProducer)
    }

    calc def LiveRolloutFitsPeerB {
        in freeCells : Integer;
        in extraWorkspaceCells : Integer;
        in peerBReserve : Integer;
        in peerBProtected : Boolean;
        return : Boolean;
        extraWorkspaceCells >= 0 and
            (if peerBProtected ? (freeCells - extraWorkspaceCells >= peerBReserve)
             else (freeCells - extraWorkspaceCells >= 0))
    }

    calc def CutMigratableAcrossEpoch {
        in replyEpoch : Integer;
        in activeEpoch : Integer;
        in replyParserRev : Integer;
        in activeParserRev : Integer;
        in ascentCertifiedMigratable : Boolean;
        in workerBroken : Boolean;
        return : Boolean;
        not workerBroken and
            ((replyEpoch == activeEpoch and replyParserRev == activeParserRev) or
             ascentCertifiedMigratable)
    }

    calc def SelectEvolutionRoute {
        doc /* Executable counterpart to ASCENT Dusa finite-choice evolution route selection. */
        in domain : TrustDomain;
        in certified : Boolean;
        in workerHealthy : Boolean;
        in kvReusable : Boolean;
        in peerBudgetOk : Boolean;
        in quiescent : Boolean;
        return : EvolutionRoute;
        if not workerHealthy ? EvolutionRoute::decline
        else if domain == TrustDomain::nativeEval ? EvolutionRoute::isolatedEval
        else if not ProdDomainAdmissible(domain, certified) ? EvolutionRoute::decline
        else if quiescent and kvReusable ? EvolutionRoute::quiescentReuseKv
        else if peerBudgetOk and kvReusable ? EvolutionRoute::liveReuseKv
        else if peerBudgetOk ? EvolutionRoute::liveRecomputeKv
        else EvolutionRoute::decline
    }

    calc def LiveEvolutionBoundary {
        item p100 : ProducerDigest {
            attribute :>> weightsId = 1;
            attribute :>> prefixLayer = 0;
            attribute :>> numericMode = 1;
            attribute :>> kvLayout = 16;
        }
        item p200 : ProducerDigest {
            attribute :>> weightsId = 1;
            attribute :>> prefixLayer = 12;
            attribute :>> numericMode = 1;
            attribute :>> kvLayout = 16;
        }
        return : Boolean;
        // 1. Trust domain isolation: unverified native never enters prod
        ProdDomainAdmissible(TrustDomain::managedLogic, false) and
        ProdDomainAdmissible(TrustDomain::nativeProd, true) and
        not ProdDomainAdmissible(TrustDomain::nativeProd, false) and
        not ProdDomainAdmissible(TrustDomain::nativeEval, true) and
        // 2. Graph-KV ProducerDigest contamination guard
        KvPrefixReusable(true, 4096, p100, p100) and
        not KvPrefixReusable(true, 4096, p100, p200) and
        not KvPrefixReusable(false, 4096, p100, p100) and
        // 3. Peer-B budget protection under dual-revision rollout
        LiveRolloutFitsPeerB(4, 1, 3, true) and
        not LiveRolloutFitsPeerB(3, 1, 3, true) and
        // 4. Cross-epoch ClauseCut migration & fail-closed hardware latch
        CutMigratableAcrossEpoch(2, 2, 1, 1, false, false) and
        not CutMigratableAcrossEpoch(1, 2, 1, 2, false, false) and
        CutMigratableAcrossEpoch(1, 2, 1, 2, true, false) and
        not CutMigratableAcrossEpoch(2, 2, 1, 1, true, true) and
        // 5. ASCENT Dusa route selection boundaries
        SelectEvolutionRoute(TrustDomain::nativeEval, false, true, true, true, false) == EvolutionRoute::isolatedEval and
        SelectEvolutionRoute(TrustDomain::nativeProd, false, true, true, true, false) == EvolutionRoute::decline and
        SelectEvolutionRoute(TrustDomain::managedLogic, true, false, true, true, false) == EvolutionRoute::decline and
        SelectEvolutionRoute(TrustDomain::nativeProd, true, true, false, true, false) == EvolutionRoute::liveRecomputeKv and
        SelectEvolutionRoute(TrustDomain::nativeProd, true, true, true, true, false) == EvolutionRoute::liveReuseKv and
        SelectEvolutionRoute(TrustDomain::nativeProd, true, true, true, false, true) == EvolutionRoute::quiescentReuseKv
    }
}
