// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package GraphKvCachePolicy {
    private import ScalarValues::*;
    item def CacheEvidenceCut {
        doc /* Interned scope binds the receiver, model, tokenizer, numeric and position
           policies. The temporal cut binds the admitted lens, source generation,
           explicit parent closure and as-of boundary. */
        attribute scope : Integer; attribute ruleId : Integer;
        attribute revision : Integer; attribute temporalCut : Integer;
        attribute ownerEpoch : Integer;
    }
    calc def SameEvidenceCut {
        in item a : CacheEvidenceCut; in item b : CacheEvidenceCut; return : Boolean;
        a.scope == b.scope and a.ruleId == b.ruleId and a.revision == b.revision and
            a.temporalCut == b.temporalCut and a.ownerEpoch == b.ownerEpoch
    }
    item def RenderJournal {
        doc /* Authoritative complete writes to the renderer's immutable input cells.
           A legend scoped to binding gives 0 for ordered ancestors, 1 for N's
           opening literal, 2 for the version and remainder of the rendering. */
        attribute bindingId : Integer; attribute parentId : Integer; attribute currentId : Integer;
        attribute complete : Boolean; attribute writes : Integer[0..*] ordered;
    }
    calc def MayRetainStateRegion {
        in item region : InheritedQuery::StateRegionReads; in producerBinding : Integer;
        in qualifiedCompleteDelta : Boolean; in writes : Integer[0..*] ordered;
        return : Boolean;
        qualifiedCompleteDelta and region.localityCertified and region.producerBinding == producerBinding and
            writes->ControlFunctions::forAll { in k : Integer;
                not region.readKeys->SequenceFunctions::includes(k) }
    }
    calc def RetainedTokenCut {
        in item journal : RenderJournal;
        in bindingId : Integer; in parentId : Integer; in currentId : Integer;
        in hasStemRow : Boolean; in hasAncestorRow : Boolean; return : Integer;
        doc /* Rows bind the old target and donor, exact token count, sealed tokenizer
           state, and an addressable donor suffix. Counts specialize the Lean fixture.
           The new target cursor is supplied by its structural render slice. */
        if not journal.complete or journal.bindingId != bindingId or journal.parentId != parentId or
            journal.currentId != currentId or journal.writes->SequenceFunctions::includes(0) ? 0
        else if hasStemRow and not journal.writes->SequenceFunctions::includes(1) ? 53
        else if hasAncestorRow ? 50 else 0
    }
    calc def DonorAllowed {
        doc /* Single closed choice: 0 cold, 1 A, 2 old B. A positive offer
           requires complete supporting facts, a current cut and owner admission
           for that donor. Multiple feasible choices may have distinct costs. */
        in candidate : Integer; in item observed : CacheEvidenceCut; in item current : CacheEvidenceCut;
        in closedSupport : Boolean; in aLive : Boolean; in bLive : Boolean; return : Boolean;
        candidate == 0 or (closedSupport and SameEvidenceCut(observed,current) and
            ((candidate == 1 and aLive) or (candidate == 2 and bLive)))
    }
    calc def MarlinEvidenceKvAdmitted {
        doc /* Bridges Marlin's dual-digest evidence chain (`evidence-chain.ss`)
           into Kontinuum Graph-KV: M1 structural claims ignore content-only
           comment/whitespace drift when `structuralClean` holds, while DE01
           negative-domain expansion, ATMS total-justification loss, stale
           fencing epoch, or untrusted taint reject KV reuse fail-closed. */
        in isM1 : Boolean; in structuralClean : Boolean;
        in contentSensitive : Boolean; in contentClean : Boolean;
        in negDomainExpanded : Boolean; in atmsSurviving : Boolean;
        in sameEpoch : Boolean; in untrustedTainted : Boolean; return : Boolean;
        isM1 and structuralClean and (not contentSensitive or contentClean) and
            not negDomainExpanded and atmsSurviving and sameEpoch and not untrustedTainted
    }
    calc def NonPrefixKvAdmitted {
        doc /* Explicitly gates non-prefix KV reuse after an earlier edit at
           `editPos < segPos` by the loaded ModelSpec attention contract:
           contract 0 = denseCausal (forbidden), 1 = localWindow (`lookback`),
           2 = certified dagCertified (`ancestorsClean`, Tree-RoPE + DAG mask). */
        in contractKind : Integer; in ancestorsClean : Boolean;
        in lookback : Integer; in editPos : Integer; in segPos : Integer;
        in sameTokensAndBinding : Boolean; in liveAuthorized : Boolean; return : Boolean;
        sameTokensAndBinding and liveAuthorized and
            (if segPos < editPos ? true
             else if segPos == editPos ? false
             else if contractKind == 0 ? false
             else if contractKind == 1 ? (editPos + lookback < segPos)
             else if contractKind == 2 ? ancestorsClean
             else false)
    }

    item def EventParent {
        doc /* Source-issued edge in the finite temporal lens. Ranks certify
           acyclicity. The edge supplies the actual parent relationship. */
        attribute scope : Integer; attribute childId : Integer; attribute parentId : Integer;
        attribute childRank : Integer; attribute parentRank : Integer;
    }
    calc def TwoEditSupport {
        doc /* Specialization of the Lean closed-cut/path test to the two
           edges required for an origin donor and two ordered publications.
           The caller supplies rows projected through the current lens. */
        in item current : CacheEvidenceCut; in previousId : Integer; in origin : Integer;
        in item recent : EventParent; in item prior : EventParent; return : Boolean;
        recent.scope == current.scope and prior.scope == current.scope and
            recent.childId == current.temporalCut and recent.parentId == previousId and
            prior.childId == previousId and prior.parentId == origin and
            recent.childRank > recent.parentRank and recent.parentRank == prior.childRank and
            prior.childRank > prior.parentRank
    }
    item def ChoiceProjection {
        doc /* One immutable projection issued for this cut. The offer producer
           publishes one route per donor ID. The budget producer publishes
           the IDs allowed by the current resource policy. */
        item atCut : CacheEvidenceCut;
        attribute version : Integer;
        attribute ids : Integer[0..*] ordered;
    }
    item def DonorRoute {
        attribute donorId : Integer; attribute backing : Integer;
        attribute generation : Integer; attribute tokenCount : Integer;
    }
    calc def DusaMaySelect {
        in item current : CacheEvidenceCut; in item offers : ChoiceProjection;
        in item budget : ChoiceProjection; in donorId : Integer; return : Boolean;
        SameEvidenceCut(current,offers.atCut) and SameEvidenceCut(current,budget.atCut) and
            offers.ids->SequenceFunctions::includes(donorId) and budget.ids->SequenceFunctions::includes(donorId)
    }
    calc def AdoptChoice {
        doc /* Live route is the owner's current row for this ID, supplied under
           the same custody operation as pin/adoption. An old proposal alone
           cannot grant access to a backing. */
        in item current : CacheEvidenceCut; in item offers : ChoiceProjection;
        in item budget : ChoiceProjection; in item decisionCut : CacheEvidenceCut;
        in seenOffers : Integer; in seenBudget : Integer;
        in item picked : DonorRoute; in item live : DonorRoute; return : Boolean;
        SameEvidenceCut(current,decisionCut) and seenOffers == offers.version and
            seenBudget == budget.version and DusaMaySelect(current,offers,budget,picked.donorId) and
            picked.donorId == live.donorId and picked.backing == live.backing and
            picked.generation == live.generation and picked.tokenCount == live.tokenCount
    }
}
