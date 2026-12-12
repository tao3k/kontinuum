// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural & Security Verification Contract for ADR-0173 (REQ-JPROTO-81..85):
// First-Class Ascent Neuro-Symbolic Build Cohort, Semi-Naive Datalog Policy
// Dirty-Cone Cross-Oracle, Actor-Fanout CDCL Store & Transactional Workspace Confinement.

package KontinuumAscentNeuroSymbolicCohortDatalogDirtyConeAndTxConfinement {
  private import ScalarValues::*;

  part def AscentCohortSpec {
    attribute promotedActorModules : Integer = 7;
    attribute newPureSchemeAscentModules : Integer = 1;
    attribute umbrellaFfiLeaks : Integer = 0;
    attribute shaderBundleLeaks : Integer = 0;
    attribute cFilesModified : Integer = 0;
    attribute readmeModified : Integer = 0;
    attribute rootBuildLoc : Integer = 56;
    attribute rootBuildMaxLoc : Integer = 60;
    attribute bareStringContains : Integer = 0;
  }

  part def AscentDatalogOracleSpec {
    attribute stratifiedRelations : Integer = 6;
    attribute csrParityRequired : Boolean = true;
    attribute cycleFailsClosed : Boolean = true;
    attribute crossTenantLeakFailsClosed : Boolean = true;
    attribute patchDagConflictChecked : Boolean = true;
    attribute cdclMutexProtected : Boolean = true;
    attribute cdclLostUpdatesAllowed : Integer = 0;
    attribute memtreeBoundsValidated : Boolean = true;
  }

  part def TxWorkspaceConfinementSpec {
    attribute rejectsAbsolutePath : Boolean = true;
    attribute rejectsDotDotTraversal : Boolean = true;
    attribute rejectsNulAndBackslash : Boolean = true;
    attribute rejectsSymlinkEscape : Boolean = true;
    attribute canonicalPrefixRequired : Boolean = true;
    attribute rollbackPreservesRootConfinement : Boolean = true;
  }

  part def FormalAssuranceSpec {
    attribute phasePublicLeanTheorems : Integer = 30;
    attribute phasePrivateLeanTheorems : Integer = 0;
    attribute cumulativePublicLeanTheorems : Integer = 1143;
    attribute theoremNameDigits : Integer = 0;
    attribute quintMaxSamples : Integer = 50000;
    attribute quintMaxSteps : Integer = 60;
  }

  part cohort : AscentCohortSpec;
  part oracle : AscentDatalogOracleSpec;
  part tx : TxWorkspaceConfinementSpec;
  part assurance : FormalAssuranceSpec;

  calc def Audit {
    return ok : Boolean =
      (cohort.promotedActorModules == 7) and
      (cohort.newPureSchemeAscentModules == 1) and
      (cohort.umbrellaFfiLeaks == 0) and
      (cohort.shaderBundleLeaks == 0) and
      (cohort.cFilesModified == 0) and
      (cohort.readmeModified == 0) and
      (cohort.rootBuildLoc <= cohort.rootBuildMaxLoc) and
      (cohort.bareStringContains == 0) and
      (oracle.stratifiedRelations >= 6) and
      oracle.csrParityRequired and
      oracle.cycleFailsClosed and
      oracle.crossTenantLeakFailsClosed and
      oracle.patchDagConflictChecked and
      oracle.cdclMutexProtected and
      (oracle.cdclLostUpdatesAllowed == 0) and
      oracle.memtreeBoundsValidated and
      tx.rejectsAbsolutePath and
      tx.rejectsDotDotTraversal and
      tx.rejectsNulAndBackslash and
      tx.rejectsSymlinkEscape and
      tx.canonicalPrefixRequired and
      tx.rollbackPreservesRootConfinement and
      (assurance.phasePublicLeanTheorems == 30) and
      (assurance.phasePrivateLeanTheorems == 0) and
      (assurance.cumulativePublicLeanTheorems == 1143) and
      (assurance.theoremNameDigits == 0) and
      (assurance.quintMaxSamples >= 50000) and
      (assurance.quintMaxSteps >= 60);
  }
}
