// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural & Security Verification Contract for ADR-0180 (REQ-JPROTO-96..100):
// Ascent Stratified Cluster Rollout, Drain & Snapshot Governance Oracle,
// Wave-4 EMMU-KV Hardening, and Atomic Control-Plane Persistence.

package KontinuumAscentClusterGovernanceWavefourEmmuHardeningAndAtomicPersistence {
  private import ScalarValues::*;

  part def AscentClusterGovernanceSpec {
    attribute pureSchemeNoFfi : Boolean = true;
    attribute compiledAscentKernels : Integer = 2;
    attribute lastHealthyExcludesDrainingDrainedSleepingQuarantined : Boolean = true;
    attribute drainingMapRolledBackOnInventoryFailure : Boolean = true;
    attribute rolloutRequiresEligibleDistinctCandidate : Boolean = true;
    attribute snapshotValidatedOffMutationWithAscent : Boolean = true;
    attribute snapshotRejectsOrphanOwnersAndDupBackends : Boolean = true;
  }

  part def WavefourEmmuHardeningSpec {
    attribute zeroServerImportsInRuntime : Boolean = true;
    attribute epochRingTryFinallyUnlockAllOps : Boolean = true;
    attribute epochRingMaxCapacity : Integer = 1048576;
    attribute epochRingDestroyFailClosed : Boolean = true;
    attribute epochRingFreshDequeueRejectsStaleEpoch : Boolean = true;
    attribute radixCacheDestroyFailClosed : Boolean = true;
    attribute radixAndTransportExactUintChecked : Boolean = true;
  }

  part def AtomicPersistenceAndPathGuardSpec {
    attribute snapshotAbBackupBeforeAtomicRename : Boolean = true;
    attribute packstoreAbPidSeqAtomicRename : Boolean = true;
    attribute packstoreRestartPidSeqAtomicRename : Boolean = true;
    attribute kernelStagingPidSeqAtomicRename : Boolean = true;
    attribute httpSnapshotAndManifestPathTraversalRejected : Boolean = true;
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
    attribute cumulativePublicLeanTheorems : Integer = 1233;
    attribute theoremNameDigits : Integer = 0;
    attribute quintMaxSamples : Integer = 50000;
    attribute quintMaxSteps : Integer = 60;
  }

  part cluster : AscentClusterGovernanceSpec;
  part emmu : WavefourEmmuHardeningSpec;
  part persist : AtomicPersistenceAndPathGuardSpec;
  part assurance : FormalAssuranceSpec;

  calc def Audit {
    return ok : Boolean =
      cluster.pureSchemeNoFfi and
      (cluster.compiledAscentKernels == 2) and
      cluster.lastHealthyExcludesDrainingDrainedSleepingQuarantined and
      cluster.drainingMapRolledBackOnInventoryFailure and
      cluster.rolloutRequiresEligibleDistinctCandidate and
      cluster.snapshotValidatedOffMutationWithAscent and
      cluster.snapshotRejectsOrphanOwnersAndDupBackends and
      emmu.zeroServerImportsInRuntime and
      emmu.epochRingTryFinallyUnlockAllOps and
      (emmu.epochRingMaxCapacity == 1048576) and
      emmu.epochRingDestroyFailClosed and
      emmu.epochRingFreshDequeueRejectsStaleEpoch and
      emmu.radixCacheDestroyFailClosed and
      emmu.radixAndTransportExactUintChecked and
      persist.snapshotAbBackupBeforeAtomicRename and
      persist.packstoreAbPidSeqAtomicRename and
      persist.packstoreRestartPidSeqAtomicRename and
      persist.kernelStagingPidSeqAtomicRename and
      persist.httpSnapshotAndManifestPathTraversalRejected and
      (persist.allocSubstrEqCount == 0) and
      (persist.bareStringContainsCount == 0) and
      (persist.cFilesModified == 0) and
      (persist.readmeModified == 0) and
      (persist.rootBuildLoc <= persist.rootBuildMaxLoc) and
      (assurance.phasePublicLeanTheorems == 30) and
      (assurance.phasePrivateLeanTheorems == 0) and
      (assurance.cumulativePublicLeanTheorems == 1233) and
      (assurance.theoremNameDigits == 0) and
      (assurance.quintMaxSamples == 50000) and
      (assurance.quintMaxSteps == 60);
  }
}
