// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package SharedOrgContext {
    private import ScalarValues::*;
    private import SequenceFunctions::includes;
    private import SequenceFunctions::size;

    item def ContextCut {
        doc /* One immutable project corpus shared by peer agents. */
        attribute contextId : Integer;
        attribute revision : Integer;
    }
    item def PeerView {
        ref item cut : ContextCut;
        attribute peer : Integer;
        attribute incarnation : Integer;
        attribute grantEpoch : Integer;
        attribute projection : Integer;
        attribute rights : Integer[0..*];
    }
    item def SubtreeCut {
        doc /* POO identifies the same moved ownership subtree at both cuts.
           Org supplies external ancestors from root through immediate parent.
           The bound view evaluates inherited hard denies on this path. */
        attribute ancestors : Integer[0..*];
        attribute pathPermitted : Boolean;
    }
    calc def MoveTouchesScope {
        doc /* For an inner anchor any changed gate nominates its live queries.
           An external scope observes the XOR of its governed membership. */
        in item oldCut : SubtreeCut; in item newCut : SubtreeCut;
        in scope : Integer; in insideSubtree : Boolean; return : Boolean;
        if insideSubtree ? (oldCut.pathPermitted != newCut.pathPermitted)
        else ((oldCut.pathPermitted and oldCut.ancestors->includes(scope)) !=
            (newCut.pathPermitted and newCut.ancestors->includes(scope)))
    }
    calc def ChangedPeerCount {
        doc /* Each peer is counted once per exact binding. The two bits
           describe requested AND authorized membership before/after its edit. */
        in count : Integer; in previous : Boolean; in fresh : Boolean; return : Integer;
        if count < 0 or (previous and count == 0) ? -1
        else if previous == fresh ? count else if fresh ? count+1 else count-1
    }
    calc def DocumentSpliceThreshold {
        doc /* Marlin supplies the certified ownership splice at the parent
           and child cuts. Counts refer to the same locally governed query.
           The before and after gate may differ at the moving edge.
           -2 needs projection refresh, -1 carries every subscribed limit.
           Other values count identical leading occurrences. */
        in certified : Boolean; in leading : Integer; in moved : Integer; in crossed : Integer;
        in wasVisible : Boolean; in nowVisible : Boolean; return : Integer;
        if not certified or leading<0 or moved<0 or crossed<0 ? -2
        else if moved==0 or not (wasVisible or nowVisible) ? -1
        else if wasVisible and nowVisible and crossed==0 ? -1
        else if wasVisible ? leading else leading+crossed
    }
    calc def DocumentScopeCandidate {
        doc /* Seek the union of permitted external ancestor postings for
           document order. Membership-only subscriptions use MoveTouchesScope.
           The internal preorder survives the move when the gate stays fixed. */
        in item oldCut : SubtreeCut; in item newCut : SubtreeCut;
        in scope : Integer; in insideSubtree : Boolean; return : Boolean;
        if insideSubtree ? (oldCut.pathPermitted != newCut.pathPermitted)
        else ((oldCut.pathPermitted and oldCut.ancestors->includes(scope)) or
            (newCut.pathPermitted and newCut.ancestors->includes(scope)))
    }
    calc def MayDeliver {
        doc /* The payload owner may serve several peers. The receiving actor
           rechecks its own grant and cut on adoption. The membership test uses
           governed projection IDs, including redaction bindings if needed. */
        in item issued : PeerView; in item current : PeerView;
        in projectionId : Integer; in selectedForThisRead : Boolean; return : Boolean;
        selectedForThisRead and issued.cut.contextId == current.cut.contextId and
            issued.cut.revision == current.cut.revision and issued.peer == current.peer and
            issued.incarnation == current.incarnation and issued.grantEpoch == current.grantEpoch and
            issued.projection == current.projection and
            issued.rights->includes(projectionId) and current.rights->includes(projectionId)
    }

    item def SyntaxProjection {
        doc /* A parser-bound, exact structural selector. The interned path contains
           the owner, ordered scope frames, kind, symbol and descendant segments.
           The source map in the named cut returns coordinates after resolution. */
        attribute parserBinding : Integer; attribute pathTerm : Integer;
        attribute selectedValue : Integer; attribute sourceCut : Integer; attribute byteStart : Integer;
    }
    calc def SameSyntaxProjection {
        in item a : SyntaxProjection; in item b : SyntaxProjection;
        in uniqueAtEachCut : Boolean; return : Boolean;
        uniqueAtEachCut and a.parserBinding == b.parserBinding and
            a.pathTerm == b.pathTerm and a.selectedValue == b.selectedValue
    }
    calc def RetainRankedView {
        doc /* Query order compares a semantic sort value then stable structural ID.
           ASCENT supplies old and new keys for every affected visible row,
           including writes to projected payload. The two lists travel together. */
        in requested : Integer; in savedRows : Integer; in lastScore : Integer; in lastId : Integer;
        in scores : Integer[0..*] ordered nonunique; in ids : Integer[0..*] ordered nonunique;
        in completeAtCut : Boolean; return : Boolean;
        completeAtCut and requested >= 0 and savedRows == requested and scores->size() == ids->size() and
            (requested == 0 or scores->size() == 0 or
                (1..scores->size())->ControlFunctions::forAll { in i : Integer;
                    scores#(i) > lastScore or (scores#(i) == lastScore and ids#(i) > lastId) })
    }

    requirement def GovernedDecisionObservation {
        doc /* Marlin binds a source cut, parser, ordered GQL result and grants.
           ASCENT may discharge a required choice when the consumer observes
           the same result for every permitted candidate. Include abstention,
           confidence, effects and downstream reads when the consumer sees them.
           POO binds a scored receipt to its question, producer and invocation. */
    }
    calc def DecisionGate {
        doc /* -2 withholds, -1 certifies empty, 0 resolves locally and 1
           requests an isolated score. The counts refer to a complete set
           of legal outcomes under the declared observation. */
        in authorized : Boolean; in closed : Boolean;
        in choices : Integer; in distinctOutcomes : Integer; return : Integer;
        if not authorized or not closed or choices<0 or distinctOutcomes<0
           or distinctOutcomes>choices or (choices>0 and distinctOutcomes==0) ? -2
        else if choices==0 ? -1 else if distinctOutcomes==1 ? 0 else 1
    }
    calc def MayShareDecisionPrefix {
        in currentGrants : Boolean; in sameGovernedInput : Boolean;
        in sameProducerAndPositions : Boolean; in independentHeads : Boolean;
        in isolatedNumericPlan : Boolean; return : Boolean;
        currentGrants and sameGovernedInput and sameProducerAndPositions and
            independentHeads and isolatedNumericPlan
    }
    calc def RetainedPrefixPanelCheaper {
        doc /* One cold build or first warm read is common. A retained solo
           prefix pays a marginal hit per subsequent question. */
        in heads : Integer; in hit : Integer; in panelOverhead : Integer; return : Boolean;
        heads>0 and hit>=0 and panelOverhead>=0 and panelOverhead<(heads-1)*hit
    }
}
