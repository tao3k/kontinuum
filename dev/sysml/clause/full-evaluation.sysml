// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ClauseFullEvaluation {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import BranchIdentity::*;
    private import GraphIrSnapshots::*;
    private import AscentClauseSelection::*;
    private import InferenceBranch::*;

    item def FullEvaluation {
        doc /* Value captured at reservation. Its immutable query retains the original observed reads and both snapshot identities through evaluation. */
        item query : ClauseObservationQuery;
        item target : GraphSnapshot;
    }
    calc def MatchesEvaluation {
        in work : FullEvaluation;
        in report : ClauseImpact;
        return : Boolean;
        SameBranchInstance(work.query.branchId, work.query.incarnation, report.branchId, report.incarnation)
            and work.query.cutId == report.cutId and work.query.generation == report.branchGeneration
            and SameSnapshot(work.query.certifiedAt, report.evaluatedFrom) and SameSnapshot(work.target, report.evaluatedAt)
    }

    item def ImpactNotice {
        item report : ClauseImpact;
        attribute fromFullEvaluation : Boolean;
    }
    action def EvaluateClauseFully {
        doc /* Ascent reevaluates all declared observations for the captured query against the specified immutable POO versions. A successful reply carries the original binding and the refreshed target reads. */
        in item work : FullEvaluation;
        out item reply : ImpactNotice;
        assert constraint {
            reply.fromFullEvaluation and MatchesEvaluation(work, reply.report)
                and reply.report.observation != ObservationChange::incomplete and reply.report.refreshedReads->size() == 1
                and SameSnapshot(reply.report.refreshedReads.sourceVersion, work.target)
                and (reply.report.observation != ObservationChange::unchanged or
                    (work.query.certifiedAt.scopeId == work.target.scopeId and work.query.certifiedAt.ruleProgramId == work.target.ruleProgramId))
        }
    }

    enum def EvaluationRoute { enum ignore; enum joinPending; enum dispatch; enum install; }
    calc def RouteEvaluation {
        in currentInterval : Boolean;
        in fromFullEvaluation : Boolean;
        in matchesPending : Boolean;
        in observation : ObservationChange;
        return : EvaluationRoute;
        if not currentInterval or (fromFullEvaluation and (not matchesPending or observation == ObservationChange::incomplete))
            ? EvaluationRoute::ignore
        else if DecideClauseImpact(currentInterval, observation) != ClauseDecision::evaluateFully ? EvaluationRoute::install
        else if matchesPending ? EvaluationRoute::joinPending
        else EvaluationRoute::dispatch
    }

    action def RouteClauseImpact {
        doc /* One serialized inference-engine actor turn per delivery. Read the POO head in the publication order. Reserve and enqueue together, or consume the matching work in the same operation as InstallClauseDecision. A rejected delivery preserves the current reservation. */
        in item owner : BranchAuthority;
        in item notice : ImpactNotice;
        in item cursor : ClauseRevisionCursor;
        in item head : GraphSnapshot;
        in item pending : FullEvaluation[0..1];
        out item pendingAfter : FullEvaluation[0..1];
        out item dispatch : FullEvaluation[0..1];
        out item installable : ClauseImpact[0..1];
        attribute currentInterval : Boolean = MatchesPendingInterval(notice.report.evaluatedFrom.revision,
            cursor.certifiedAt.revision, notice.report.evaluatedAt.revision, head.revision,
            SameBranchInstance(owner.branchId, owner.incarnation, cursor.branchId, cursor.incarnation)
            and SameBranchInstance(notice.report.branchId, notice.report.incarnation, cursor.branchId, cursor.incarnation)
            and notice.report.cutId == cursor.cutId and notice.report.branchGeneration == cursor.generation
            and SameSnapshot(notice.report.evaluatedFrom, cursor.certifiedAt) and SameSnapshot(notice.report.evaluatedAt, head),
            cursor.branchLive);
        attribute matchesPending : Boolean = pending->size() == 1 and MatchesEvaluation(pending, notice.report);
        attribute route : EvaluationRoute = RouteEvaluation(currentInterval, notice.fromFullEvaluation, matchesPending, notice.report.observation);
        assert constraint { (dispatch->size() == 1) == (route == EvaluationRoute::dispatch) }
        assert constraint { (installable->size() == 1) == (route == EvaluationRoute::install) }
        assert constraint { installable->size() == 0 or installable == notice.report }
        assert constraint {
            route != EvaluationRoute::dispatch or (pendingAfter == dispatch and dispatch.query.boundReads == cursor.boundReads
                and SameSnapshot(dispatch.target, head) and MatchesEvaluation(dispatch, notice.report))
        }
        assert constraint { route != EvaluationRoute::install or pendingAfter->size() == 0 }
        assert constraint {
            (route != EvaluationRoute::ignore and route != EvaluationRoute::joinPending) or pendingAfter == pending
        }
    }
}
