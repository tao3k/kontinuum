// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ContinuationDemandEvidence {
    private import ScalarValues::*;
    calc def CoveredAtExit {
        in mayStayCovered : Boolean; in mayReadOutside : Boolean; return : Boolean;
        mayStayCovered and not mayReadOutside
    }
    calc def ExcludeCheaperPlans {
        doc /* Quantification covers every cheaper portfolio, every allowed
               valuation and every possible terminal cut, including stop. */
        in sourceTracesIncluded : Boolean; in candidateCatalogComplete : Boolean;
        in valuationAndExitCoverageComplete : Boolean; in anyCheapClean : Boolean; return : Boolean;
        sourceTracesIncluded and candidateCatalogComplete and valuationAndExitCoverageComplete and not anyCheapClean
    }
    calc def CarryEvaluation {
        in sameCircuitAndExit : Boolean; in governedViewCompatible : Boolean;
        in completeSupportIndex : Boolean; in supportedInputsAgree : Boolean; return : Boolean;
        sameCircuitAndExit and governedViewCompatible and completeSupportIndex and supportedInputsAgree
    }
    calc def CohortPays {
        in scalarWork : Integer; in wordWork : Integer; in extra : Integer; return : Boolean;
        scalarWork >= 0 and wordWork >= 0 and extra >= 0 and wordWork + extra < scalarWork
    }
    calc def MeetsTenfoldWorkTarget {
        in scalarWork : Integer; in wordWork : Integer; in extra : Integer; return : Boolean;
        scalarWork > 0 and wordWork > 0 and extra >= 0 and 10 * (wordWork + extra) <= scalarWork
    }
}
