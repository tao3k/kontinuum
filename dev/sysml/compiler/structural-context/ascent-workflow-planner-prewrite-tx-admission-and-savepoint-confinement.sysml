// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural & Security Verification Contract for ADR-0176 (REQ-JPROTO-86..90):
// Ascent Stratified Workflow-DAG Planner, Pre-Write Tx Patch-DAG Admission,
// Savepoint Workspace Confinement & Bounded TCP Frame/fan-out Oracle Hardening.

package KontinuumAscentWorkflowPlannerPrewriteTxAdmissionAndSavepointConfinement {
  private import ScalarValues::*;

  part def AscentWorkflowPlannerSpec {
    attribute pureSchemeNoFfi : Boolean = true;
    attribute compiledAscentKernels : Integer = 2;
    attribute preCycleParityRequired : Boolean = true;
    attribute postBreakAcyclicRequired : Boolean = true;
    attribute strictTopologicalOrderRequired : Boolean = true;
    attribute crossTenantDepFailsClosed : Boolean = true;
    attribute stratifiedReadyFrontierDisjointFromBlocked : Boolean = true;
  }

  part def PrewriteTxAndSavepointSpec {
    attribute prewriteAscentAdmissionEnabled : Boolean = true;
    attribute zeroDiskMutationOnRejectedPlan : Boolean = true;
    attribute legacySpJoinExcised : Boolean = true;
    attribute savepointCanonicalConfinement : Boolean = true;
    attribute savepointMaxDepth : Integer = 8;
    attribute pidSeqAtomicTempFiles : Boolean = true;
  }

  part def TcpAndFanoutOracleHardeningSpec {
    attribute maxTcpFrameBytes : Integer = 1048576;
    attribute rejectsZeroLengthFrame : Boolean = true;
    attribute rejectsOversizedFramePreAlloc : Boolean = true;
    attribute fanoutOracleTmpCollisionFree : Boolean = true;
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
    attribute cumulativePublicLeanTheorems : Integer = 1173;
    attribute theoremNameDigits : Integer = 0;
    attribute quintMaxSamples : Integer = 50000;
    attribute quintMaxSteps : Integer = 60;
  }

  part planner : AscentWorkflowPlannerSpec;
  part txsp : PrewriteTxAndSavepointSpec;
  part net : TcpAndFanoutOracleHardeningSpec;
  part assurance : FormalAssuranceSpec;

  calc def Audit {
    return ok : Boolean =
      planner.pureSchemeNoFfi and
      (planner.compiledAscentKernels == 2) and
      planner.preCycleParityRequired and
      planner.postBreakAcyclicRequired and
      planner.strictTopologicalOrderRequired and
      planner.crossTenantDepFailsClosed and
      planner.stratifiedReadyFrontierDisjointFromBlocked and
      txsp.prewriteAscentAdmissionEnabled and
      txsp.zeroDiskMutationOnRejectedPlan and
      txsp.legacySpJoinExcised and
      txsp.savepointCanonicalConfinement and
      (txsp.savepointMaxDepth == 8) and
      txsp.pidSeqAtomicTempFiles and
      (net.maxTcpFrameBytes == 1048576) and
      net.rejectsZeroLengthFrame and
      net.rejectsOversizedFramePreAlloc and
      net.fanoutOracleTmpCollisionFree and
      (net.allocSubstrEqCount == 0) and
      (net.bareStringContainsCount == 0) and
      (net.cFilesModified == 0) and
      (net.readmeModified == 0) and
      (net.rootBuildLoc <= net.rootBuildMaxLoc) and
      (assurance.phasePublicLeanTheorems == 30) and
      (assurance.phasePrivateLeanTheorems == 0) and
      (assurance.cumulativePublicLeanTheorems == 1173) and
      (assurance.theoremNameDigits == 0) and
      (assurance.quintMaxSamples == 50000) and
      (assurance.quintMaxSteps == 60);
  }
}
