// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package AscentParentRank {
    private import ScalarValues::*;
    calc def MayElideParentClosure {
        doc /* Exact whole-table parent rank after compaction or rebase. A
           proposal failing a guard falls through to the original bounded
           evaluator, including its cycle diagnostics and budget errors. */
        in sameSnapshot : Boolean; in wholeParentRank : Boolean; in onlyCycleConsumer : Boolean;
        in endpointCount : Integer; in inputRows : Integer; in otherDerivedUpper : Integer;
        return : Boolean;
        sameSnapshot and wholeParentRank and onlyCycleConsumer and
          endpointCount>=0 and inputRows>=0 and inputRows<=2048 and otherDerivedUpper>=0 and
          endpointCount*endpointCount+otherDerivedUpper<=16384 and
          inputRows+endpointCount*endpointCount+otherDerivedUpper<=65536
    }
    calc def StageIVParentAudit {
        return : Boolean;
        MayElideParentClosure(true,true,true,64,191,0) and
          not MayElideParentClosure(false,true,true,64,191,0) and
          not MayElideParentClosure(true,false,true,64,191,0) and
          not MayElideParentClosure(true,true,false,64,191,0) and
          not MayElideParentClosure(true,true,true,256,511,0)
    }
    calc def IndexedBudgetFits {
        doc /* U counts distinct endpoints in the union, C distinct children,
           P distinct parents. Every ranked positive path contributes at most
           one orientation of an unordered pair and belongs to C times P.
           With disjoint columns every path is one edge, including in a
           disjoint matching that exceeds both coarse bounds. */
        in u : Integer; in c : Integer; in p : Integer; in edges : Integer; in room : Integer;
        return : Boolean;
        room>=0 and c>=0 and p>=0 and c<=u and p<=u and u<=c+p and edges>=c and edges>=p and
          (if u==c+p ? edges<=room else (u*(u-1)<=2*room or c*p<=room))
    }
    calc def MayUseIndexedParent {
        doc /* The owner publishes degrees, endpoint counts, bad edge count
           and normalized facts together. A rank or ID namespace change
           starts a new scope. Remaining rules use the entire current input.
           On a rejected guard, call the ordinary evaluator on that input. */
        in ownerScope : Integer; in ownerEpoch : Integer;
        in readScope : Integer; in readEpoch : Integer;
        in completeRankAndSoleConsumer : Boolean; in badEdges : Integer;
        in u : Integer; in c : Integer; in p : Integer; in distinctEdges : Integer;
        in inputRows : Integer; in residualRows : Integer; return : Boolean;
        ownerScope==readScope and ownerEpoch==readEpoch and completeRankAndSoleConsumer and
          badEdges==0 and distinctEdges<=inputRows and inputRows>=0 and inputRows<=2048 and residualRows>=0 and
          IndexedBudgetFits(u,c,p,distinctEdges,16384-residualRows) and
          IndexedBudgetFits(u,c,p,distinctEdges,65536-inputRows-residualRows)
    }
    calc def IndexedParentAudit {
        return : Boolean;
        MayUseIndexedParent(9,2,9,2,true,0,512,511,1,511,1023,0) and
          MayUseIndexedParent(9,2,9,2,true,0,512,256,256,256,768,0) and
          MayUseIndexedParent(9,2,9,2,true,0,181,180,180,180,361,94) and
          not MayUseIndexedParent(9,2,9,2,true,0,181,180,180,180,361,95) and
          not MayUseIndexedParent(9,2,9,2,true,0,182,181,181,181,363,0) and
          not MayUseIndexedParent(9,2,9,1,true,0,3,2,2,2,6,0) and
          not MayUseIndexedParent(9,2,8,2,true,0,3,2,2,2,6,0) and
          not MayUseIndexedParent(9,2,9,2,true,1,3,2,2,2,6,0) and
          not MayUseIndexedParent(9,2,9,2,false,0,3,2,2,2,6,0) and
          not MayUseIndexedParent(9,2,9,2,true,0,3,2,2,2,2049,0)
    }
}
