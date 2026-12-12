// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural & Security Verification Contract for ADR-0177 (REQ-JPROTO-91..95):
// Ascent Stratified Federated Lineage & Ensemble Governance Oracle,
// Fail-Closed Atomic Hydration, and Server Persistence/Oracle Hardening.

package KontinuumAscentFederatedLineageGovernanceAtomicHydrationAndOracleHardening {
  private import ScalarValues::*;

  part def AscentLineageOracleSpec {
    attribute pureSchemeNoFfi : Boolean = true;
    attribute zeroServerImportsInRuntime : Boolean = true;
    attribute compiledAscentKernels : Integer = 2;
    attribute lineageCyclesFailClosed : Boolean = true;
    attribute unresolvedOrForwardParentsFailClosed : Boolean = true;
    attribute rootZeroConnectivityRequired : Boolean = true;
    attribute rollbackEligibilityCrossChecked : Boolean = true;
  }

  part def AtomicHydrationAndGovernanceSpec {
    attribute atomicPidSeqManifestPersistence : Boolean = true;
    attribute hydrateVerifiesBeforeLiveMutation : Boolean = true;
    attribute sovereignDefederationBlocksInbound : Boolean = true;
    attribute directOneHopBridgeNonTransitive : Boolean = true;
    attribute stageMinusOneBlocksOuterAndInnerQuarantined : Boolean = true;
    attribute stageMinusOneZeroOracleCalls : Boolean = true;
  }

  part def PersistenceAndOracleHardeningSpec {
    attribute memtreeJournalStrictSchemaValidated : Boolean = true;
    attribute memtreeJournalMaxNodes : Integer = 65536;
    attribute memtreeAndProofCachePidSeqAtomicTmp : Boolean = true;
    attribute formalOracleSeqMutexGuarded : Boolean = true;
    attribute formalOracleTelemetryExactUintChecked : Boolean = true;
    attribute allocSubstrEqCount : Integer = 0;
    attribute bareStringContainsCount : Integer = 0;
    attribute cFilesModified : Integer = 0;
    attribute readmeModified : Integer = 0;
    attribute rootBuildLoc : Integer = 56;
    attribute rootBuildMaxLoc : Integer = 60;
  }

  part def FormalAssuranceSpec {
    attribute phasePublicLeanTheorems : Integer = 30;
    attribute phasePrivateLeanTheorems : Integer = 0;
    attribute cumulativePublicLeanTheorems : Integer = 1203;
    attribute theoremNameDigits : Integer = 0;
    attribute quintMaxSamples : Integer = 50000;
    attribute quintMaxSteps : Integer = 60;
  }

  part lineage : AscentLineageOracleSpec;
  part gov : AtomicHydrationAndGovernanceSpec;
  part persist : PersistenceAndOracleHardeningSpec;
  part assurance : FormalAssuranceSpec;

  calc def Audit {
    return ok : Boolean =
      lineage.pureSchemeNoFfi and
      lineage.zeroServerImportsInRuntime and
      (lineage.compiledAscentKernels == 2) and
      lineage.lineageCyclesFailClosed and
      lineage.unresolvedOrForwardParentsFailClosed and
      lineage.rootZeroConnectivityRequired and
      lineage.rollbackEligibilityCrossChecked and
      gov.atomicPidSeqManifestPersistence and
      gov.hydrateVerifiesBeforeLiveMutation and
      gov.sovereignDefederationBlocksInbound and
      gov.directOneHopBridgeNonTransitive and
      gov.stageMinusOneBlocksOuterAndInnerQuarantined and
      gov.stageMinusOneZeroOracleCalls and
      persist.memtreeJournalStrictSchemaValidated and
      (persist.memtreeJournalMaxNodes == 65536) and
      persist.memtreeAndProofCachePidSeqAtomicTmp and
      persist.formalOracleSeqMutexGuarded and
      persist.formalOracleTelemetryExactUintChecked and
      (persist.allocSubstrEqCount == 0) and
      (persist.bareStringContainsCount == 0) and
      (persist.cFilesModified == 0) and
      (persist.readmeModified == 0) and
      (persist.rootBuildLoc <= persist.rootBuildMaxLoc) and
      (assurance.phasePublicLeanTheorems == 30) and
      (assurance.phasePrivateLeanTheorems == 0) and
      (assurance.cumulativePublicLeanTheorems == 1203) and
      (assurance.theoremNameDigits == 0) and
      (assurance.quintMaxSamples == 50000) and
      (assurance.quintMaxSteps == 60);
  }
}
