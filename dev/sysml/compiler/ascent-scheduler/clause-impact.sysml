// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package AscentClauseSelection {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import BranchIdentity::*;
    private import GraphIrSnapshots::*;
    private import ClauseReads::*;
    private import Kontinuum::KontinuumInvariant;

    item def ClauseObservationQuery :> BranchInstanceKey {
        attribute cutId : Integer;
        attribute generation : Integer;
        item certifiedAt : GraphSnapshot;
        item boundReads : DependencyFootprint;
        assert constraint { SameSnapshot(certifiedAt, boundReads.sourceVersion) }
    }

    enum def ObservationChange { enum unchanged; enum changed; enum incomplete; }
    item def ClauseImpact :> BranchInstanceKey {
        attribute branchGeneration : Integer;
        attribute cutId : Integer;
        attribute observation : ObservationChange;
        item evaluatedFrom : GraphSnapshot;
        item evaluatedAt : GraphSnapshot;
        item refreshedReads : DependencyFootprint[0..1];
    }

    action def SelectClauseObservations {
        doc /* Compiler.ascent-scheduler queries the retained session and graph index from the certified base to the published head. The latest delta alone may omit earlier changes. Incomplete coverage requests full evaluation. */
        in item query : ClauseObservationQuery;
        in item published : GraphChange;
        out item impact : ClauseImpact;
        bind query.certifiedAt = impact.evaluatedFrom;
        bind published.newHead = impact.evaluatedAt;
        assert constraint {
            SameBranchInstance(query.branchId, query.incarnation, impact.branchId, impact.incarnation)
                and query.cutId == impact.cutId and query.generation == impact.branchGeneration
                and (impact.observation == ObservationChange::incomplete or impact.refreshedReads->size() == 1)
        }
        assert constraint {
            impact.refreshedReads->size() == 0 or SameSnapshot(impact.refreshedReads.sourceVersion, impact.evaluatedAt)
        }
        assert constraint {
            impact.observation != ObservationChange::unchanged or
                (impact.evaluatedFrom.scopeId == impact.evaluatedAt.scopeId
                 and impact.evaluatedFrom.ruleProgramId == impact.evaluatedAt.ruleProgramId)
        }
    }

    calc def CertifiesUnchangedObservations {
        in completeFootprint : Boolean;
        in sameScopeAndProgram : Boolean;
        in checkedAtCurrentRevision : Boolean;
        in sameCutAndGeneration : Boolean;
        in sameObservableInputs : Boolean;
        return : Boolean;
        completeFootprint and sameScopeAndProgram and checkedAtCurrentRevision
            and sameCutAndGeneration and sameObservableInputs
    }
    requirement <'REQ-GRAPH-REUSE'> residentGraphSelection : 'KontinuumInvariant' {
        doc /* Indexed selection must cover every cut whose observations may change. Retaining a cut requires a current decision equivalent to reevaluating its declared observations. Incomplete coverage takes the full evaluation path. */
    }

    item impactReport : ClauseImpact[0..*];
    dependency graphSelectionUsesObservations from residentGraphSelection to CertifiesUnchangedObservations;
    dependency unchangedReportRequiresEvidence from SelectClauseObservations to CertifiesUnchangedObservations;
}
