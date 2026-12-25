// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Strict Structural Contract: `Std.Testing` Hygienic POO PBT +
// Asymptotic Complexity + Zero-Alloc Benchmark Framework and Complete
// Non-Fragmented Migration + Physical Deletion (`Std.Algorithms` 12 -> 14).

package StdTestingAndFullMigration {
  private import ScalarValues::*;

  item def VerificationSpecEntry {
    attribute specName : String;
    attribute inheritsPooBase : Boolean;
    attribute hygienicMacroExpanded : Boolean;
  }

  part def StdTestingPlane {
    attribute zeroFfiImports : Boolean = true;
    attribute deterministicSeededPbt : Boolean = true;
    attribute empiricalSlopeComplexityGate : Boolean = true;
    attribute negativeComplexityRejectionVerified : Boolean = true;
    attribute baselineCalibratedAllocProbe : Boolean = true;
    attribute verifiedStdAlgorithmSpecs : Integer = 14;
    attribute verifiedPooChildSpecs : Integer = 4;
  }

  part def FullMigrationDeletionPlane {
    attribute stdAlgorithmEngineCount : Integer = 14;
    attribute deletedRuntimeDecodeFiles : Integer = 3;
    attribute deletedDeadCFiles : Integer = 1;
    attribute remainingFragmentedShims : Integer = 0;
    attribute excisedEpochLedgerSymbols : Integer = 0;
  }

  requirement def StdTestingSoundnessReq {
    attribute allEnginesSpecCovered : Boolean;
    attribute zeroFfiInStd : Boolean;
    attribute negativeGuardsRejectViolations : Boolean;
    require constraint {
      allEnginesSpecCovered and zeroFfiInStd and negativeGuardsRejectViolations
    }
  }

  requirement def CompleteMigrationNoFragmentationReq {
    attribute zeroRemainingShims : Boolean;
    attribute zeroExcisedCSymbols : Boolean;
    attribute engineCountExact : Boolean;
    require constraint {
      zeroRemainingShims and zeroExcisedCSymbols and engineCountExact
    }
  }

  part def StdTestingFullMigrationSystem {
    part testing : StdTestingPlane;
    part migration : FullMigrationDeletionPlane;

    satisfy requirement soundness : StdTestingSoundnessReq;
    satisfy requirement completeness : CompleteMigrationNoFragmentationReq;

    calc def Audit {
      in t : StdTestingPlane;
      in m : FullMigrationDeletionPlane;
      return : Boolean =
        t.zeroFfiImports and
        t.deterministicSeededPbt and
        t.empiricalSlopeComplexityGate and
        t.negativeComplexityRejectionVerified and
        t.baselineCalibratedAllocProbe and
        (t.verifiedStdAlgorithmSpecs == 14) and
        (t.verifiedPooChildSpecs == 4) and
        (m.stdAlgorithmEngineCount == 14) and
        (m.deletedRuntimeDecodeFiles == 3) and
        (m.deletedDeadCFiles == 1) and
        (m.remainingFragmentedShims == 0) and
        (m.excisedEpochLedgerSymbols == 0);
    }
  }
}
