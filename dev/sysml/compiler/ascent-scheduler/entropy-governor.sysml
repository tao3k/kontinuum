// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package EntropyBranchGovernor {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement def BudgetedVerifiedSuccess :> KontinuumInvariant {
        doc /* At a legal continuation cut, maximize the conditional probability
        of at least one verifier-accepted answer by a common horizon. Nominate
        on strict next-token Shannon entropy above the policy threshold. POO
        supplies a certificate scoped to the current cohort, generation,
        budget, validator and alternative policies. Distinct proposals survive
        deduplication. The owner reserves all costs against the live ledger.
        A tie or missing evidence leaves the alternative available. */
    }
    calc def Fits {
        in cap : Integer; in charged : Integer; in reserve : Integer; in quote : Integer;
        in pageCap : Integer; in held : Integer; in extra : Integer; return : Boolean;
        charged >= 0 and reserve >= 0 and quote >= 0 and charged + reserve + quote <= cap
            and held >= 0 and extra >= 0 and held + extra <= pageCap
    }
    calc def PositiveMargin {
        doc /* Bounds are conditional verified-outcome masses on one common
        normalization. Gain is fork-only success. Loss is alternative-only success. */
        in gainLower : Integer; in lossUpper : Integer; return : Boolean;
        lossUpper >= 0 and gainLower > lossUpper
    }
    calc def MayFork {
        doc /* Current and deferred allocations are both feasible in this
        instance. For an extended policy family, compare every feasible member. */
        in above : Boolean; in distinctChild : Boolean; in qualifiedCut : Boolean; in affordable : Boolean;
        in keepGain : Integer; in keepLoss : Integer; in laterGain : Integer; in laterLoss : Integer;
        return : Boolean;
        above and distinctChild and qualifiedCut and affordable and
            PositiveMargin(keepGain,keepLoss) and PositiveMargin(laterGain,laterLoss)
    }
    requirement def ChosenOutcomeEvidence :> KontinuumInvariant {
        doc /* Before outcomes, fix the eligible population, the priced fork,
        keep and deferred policies, terminal verifier, horizon, assignment,
        arm quotas and one look. Each unique slot issues one policy and
        contributes its selected terminal result once. Missing results hold
        the panel open. A new decision uses the same conditional population
        and policy versions. Work spent on collection, settlement and the
        evidence lookup is charged to the common campaign cap. */
    }
    calc def MayUsePanel {
        in sameScope : Boolean; in exogenousAssignment : Boolean; in stablePopulation : Boolean;
        in distinctTerminalSlots : Integer; in fixedBalancedDesign : Boolean; return : Boolean;
        sameScope and exogenousAssignment and stablePopulation and fixedBalancedDesign and
            distinctTerminalSlots == 75
    }
    calc def ArmBand {
        doc /* For one sealed arm, encode low, wide and high as 0, 1, 2.
        Counters saturate at two. -1 means unavailable. Under the qualified
        sampling law low bounds success above by 1/4 and high below by 3/4. */
        in sealedArm : Boolean; in cappedHits : Integer; in cappedMisses : Integer; return : Integer;
        if not sealedArm or cappedHits < 0 or cappedHits > 2 or cappedMisses < 0 or cappedMisses > 2
            or (cappedHits < 2 and cappedMisses < 2) ? -1
        else if cappedMisses < 2 ? 2 else if cappedHits < 2 ? 0 else 1
    }
    calc def HistoryFits {
        in cap : Integer; in paid : Integer; in pendingSettlement : Integer; in protectedWork : Integer;
        in lookup : Integer; in actionQuote : Integer; return : Boolean;
        cap >= 0 and paid >= 0 and pendingSettlement >= 0 and protectedWork >= 0 and lookup >= 0 and
            actionQuote >= 0 and paid + pendingSettlement + protectedWork + lookup + actionQuote <= cap
    }
    requirement def CommissionBeforeAssignment :> KontinuumInvariant {
        doc /* Before the first dispatch, bind an independent predictive law
        or a justified set of laws, eligible future demand, protected budget,
        page availability, tariff, terminal verifier and comparable alternatives.
        Score verified successes during acquisition and deployment on the same
        arrivals. Weight each possible sealed panel including inconclusive
        results, then spend query and action fees against the cap on that path.
        Direct policies may spend the saved work on those same arrivals. */
    }
    calc def CommissionPanel {
        doc /* Scores are on one common positive probability scale. The
        comparison must hold for each admitted forecast if a set is supplied. */
        in beforeDispatch : Boolean; in forecastQualified : Boolean; in matchedDemand : Boolean;
        in pathBudgetsChecked : Boolean; in directAlternativesCovered : Boolean;
        in studyScore : Integer; in bestDirectScore : Integer; return : Boolean;
        beforeDispatch and forecastQualified and matchedDemand and pathBudgetsChecked and
            directAlternativesCovered and bestDirectScore >= 0 and studyScore > bestDirectScore
    }
    requirement def IndependentForecastHistory :> KontinuumInvariant {
        doc /* Before dispatch, freeze a versioned design, distinct external
        cluster manifest, fixed look and decision cutoff. Each enrolled unit
        joins a qualified factual diagnostic to a closed ingress window under
        the same policy, verifier, anchor and expiry rules. Include zero windows
        and offered requests that the selected policy did not serve. POO can
        seal N, useful, long and useful-and-long after uniqueness and closure
        checks. Reuse requires justified transport of these cluster laws,
        including the direct receipt channel and the conditional panel law. */
    }
    calc def JointForecast {
        doc /* This one joint side suffices for the fully funded rare-law
        payoff. The other sides are available for reporting prevalence and demand. */
        in matchedAndClosed : Boolean; in admittedDesign : Boolean;
        in units : Integer; in useful : Integer; in longWindows : Integer; in joint : Integer;
        return : Boolean;
        matchedAndClosed and admittedDesign and units == 100 and joint >= 14 and
            joint <= useful and joint <= longWindows and useful + longWindows - joint <= units
    }
    calc def ForecastBounds {
        doc /* At the fixed look of 100, exact integer capital tests cross
        120 at 14 joint hits, 84 non-useful units and 100 long windows.
        These cutoffs belong to the registered design. */
        in matchedAndClosed : Boolean; in admittedDesign : Boolean;
        in units : Integer; in useful : Integer; in longWindows : Integer; in joint : Integer;
        return : Boolean;
        JointForecast(matchedAndClosed,admittedDesign,units,useful,longWindows,joint)
            and longWindows == 100 and units - useful >= 84
    }
    calc def FundForecast {
        doc /* Quote from the manifest before inspecting outcomes. Reserve
        two units and cover every realized path over the same 75+41 offers.
        Keep/defer receipts are observable at their quoted price. A separate
        conditioning operation costs one. The rare-law calculation applies
        when the direct receipts have the same law in both cohort types and
        dispensing the panel is the only authorized way to grant a fork. */
        in beforeStart : Boolean; in comparableLaw : Boolean; in cap : Integer;
        in fee : Integer; in pages : Integer; return : Boolean;
        beforeStart and comparableLaw and fee >= 0 and pages >= 2
            and HistoryFits(cap,fee,0,2,0,580) and HistoryFits(cap,fee,0,2,575,369)
    }
    requirement def NoisyChosenReceipts :> KontinuumInvariant {
        doc /* Bind a cohort prior, per-type likelihood of each selected-arm
        receipt, verified reward, tariff, horizon and cut authorization to one
        scope. A read is chosen and paid before the bit is available. Only the
        matching issued slot can update the posterior once. Bypass leaves
        the posterior unchanged. The posterior, outstanding custody, available
        work and remaining eligible offers determine the next feasible menu.
        A new 75-slot campaign uses disjoint future offers and includes its
        prefix successes. At each cut compare the full expected values of
        fork, keep, defer, their paid feedback and funded collection. */
    }
    calc def ReceiptFits {
        in cash : Integer; in quote : Integer; in readFee : Integer; in useReceipt : Boolean;
        return : Boolean;
        cash >= 0 and quote >= 0 and readFee >= 0 and cash >= quote + (if useReceipt ? readFee else 0)
    }
    calc def MayCondition {
        in matchingSlot : Boolean; in pending : Boolean; in paidRead : Boolean;
        in goodMass : Integer; in otherMass : Integer; return : Boolean;
        matchingSlot and pending and paidRead and goodMass >= 0 and otherMass >= 0 and goodMass + otherMass > 0
    }
    requirement def PartiallyVerifiedCalibration :> KontinuumInvariant {
        doc /* Freeze the eligible roots, selected-arm assignments, factual
        outcomes, independent reference source, sampling design and cutoff.
        Preserve pending, failed and unrequested references in the unresolved
        positive or negative column. Each root has one reference value across
        all joins. POO binds the calibration and label tariffs to the live
        ledger. ASCENT compares one observable policy under all admitted laws.
        A population confidence claim also requires representative factual
        sampling within each arm and type, overlap and transport to the cut. */
    }
    calc def CompatibleReferenceCounts {
        in unknownHits : Integer; in unknownMisses : Integer;
        in goodHits : Integer; in goodMisses : Integer; return : Boolean;
        goodHits >= 0 and goodHits <= unknownHits and goodMisses >= 0 and goodMisses <= unknownMisses
    }
    calc def ReferenceFits {
        in cap : Integer; in paid : Integer; in protectedWork : Integer; in lookup : Integer;
        in newLabels : Integer; in labelFee : Integer; in serviceWork : Integer; return : Boolean;
        newLabels >= 0 and labelFee >= 0 and serviceWork >= 0 and
            HistoryFits(cap,paid,0,protectedWork,lookup,newLabels * labelFee + serviceWork)
    }
    requirement def CrossReviewedCalibration :> KontinuumInvariant {
        doc /* POO joins the factual chosen arm and bit to a root, scope,
        ordered reader versions, both votes or missing states, issue and
        close times, acquisition design, cutoff and paid tickets. Keep the
        original votes when an adjudication arrives. Freeze the arbiter
        source, covered cells and warranted error allowance separately.
        On disjoint sealed roots, counts by arm, bit, both votes and
        reference status suffice for the finite completion query. Shared
        roots and pooled error allowances constrain one common assignment.
        ASCENT compares common feasible policies under these assignments.
        A third vote alone leaves agreement errors unidentified. */
    }
    calc def PossibleTrueCount {
        in reportedG : Integer; in reportedB : Integer; in unresolved : Integer;
        in matchedWarrant : Boolean; in errorCap : Integer; in trueG : Integer; return : Boolean;
        reportedG >= 0 and reportedB >= 0 and unresolved >= 0 and trueG >= 0
            and trueG <= reportedG + reportedB + unresolved
            and (not matchedWarrant or (errorCap >= 0
                and reportedG <= trueG + errorCap and trueG <= reportedG + unresolved + errorCap))
    }
    calc def ReviewFits {
        in cap : Integer; in paid : Integer; in held : Integer; in lookup : Integer;
        in secondReviews : Integer; in arbitrations : Integer; in liveReads : Integer;
        in serviceWork : Integer; return : Boolean;
        secondReviews >= 0 and arbitrations >= 0 and liveReads >= 0 and serviceWork >= 0
            and HistoryFits(cap,paid,0,held,lookup,secondReviews + 3 * arbitrations + liveReads + serviceWork)
    }
    requirement def SampledReferenceAudit :> KontinuumInvariant {
        doc /* Freeze the complete scope, action, factual bit, reader versions,
        ordered vote pair, arbitral votes, root inventory and sampling design
        before inspecting references. Retain the randomization provenance,
        ordered distinct draws, allowed looks, family error budget, stopping
        rule and each funded ticket and disposition. Replay compares both the
        arbiter and the consensus to a qualified blinded reference. Charge its
        own possible errors to the sample bound. Carry missing replies as
        possible discrepancies. Shared type margins or earlier warrants must
        come from separately qualified evidence. ASCENT prices deployment
        again after the audit and values a contingent policy before purchase. */
    }
    calc def SpotTailWarrant {
        in matchedDesign : Boolean; in qualifiedReference : Boolean; in authorizedLook : Boolean;
        in falseGrantWays : Integer; in allWays : Integer; in inverseRisk : Integer;
        return : Boolean;
        matchedDesign and qualifiedReference and authorizedLook and inverseRisk >= 1
            and falseGrantWays >= 0 and allWays > 0 and falseGrantWays * inverseRisk <= allWays
    }
    calc def SpotFits {
        in cap : Integer; in paid : Integer; in held : Integer; in lookup : Integer;
        in draws : Integer; in liveReads : Integer; in services : Integer; return : Boolean;
        draws >= 0 and liveReads >= 0 and services >= 0
            and HistoryFits(cap,paid,0,held,lookup,4 * draws + liveReads + services)
    }
    requirement def RoutedChosenAudit :> KontinuumInvariant {
        doc /* Freeze the chosen arm/receipt inventory, cross-group root
        identity, versions, target prior, transfer scope and eligible offers.
        Leave the latent hit and miss counts free in each frame. The same root
        keeps its type across every query and both policy scores. Charge
        enrollment, new ballots, external checks, reads and outstanding work
        in one ledger. An adaptive screen binds the permutations, route,
        terminal decisions and whole-policy false grant allowance before the
        first reference. Retain failed screens and unanswered tickets.
        Admission records the comparator, paid payoff and surviving laws. */
    }
    calc def RoutedAuditFits {
        in cap : Integer; in paid : Integer; in reserve : Integer; in lookup : Integer;
        in setup : Integer; in ballots : Integer; in checks : Integer; in serviceAndReads : Integer;
        return : Boolean;
        setup >= 0 and ballots >= 0 and checks >= 0 and serviceAndReads >= 0 and
            HistoryFits(cap,paid,0,reserve,lookup,setup + ballots + 4 * checks + serviceAndReads)
    }
    calc def MayUseRoutedComparison {
        in commonFrame : Boolean; in registeredStop : Boolean; in repliesQualified : Boolean;
        in comparatorMatched : Boolean; in funded : Boolean; in lowerPairedGain : Integer;
        return : Boolean;
        commonFrame and registeredStop and repliesQualified and comparatorMatched and funded and lowerPairedGain > 0
    }
    requirement def JointDirectComparison :> KontinuumInvariant {
        doc /* Register a fresh six-frame design before seeing labels. Bind the
        complete chosen receipt inventories, independent frame permutations,
        exact reference, fixed type weights, transfer law, both direct actions,
        116 offers and a single test of the paired margin. This test uses
        one terminal look. Every expected ballot pair and reference must
        match on each distinct prepaid root. Retain pending and failed draws.
        The B-best direct action is fixed by the hidden law for the risk
        proof. The Governor never needs its identity as an input. Record
        evidence for commissioning separately from a terminal purchase. */
    }
    calc def JointRouteFits {
        in cap : Integer; in setup : Integer;
        return : Boolean;
        RoutedAuditFits(cap,575,2,1,setup,120,60,0) and
            RoutedAuditFits(cap,0,2,1,setup,120,60,580)
    }
    calc def JointRouteGrant {
        in registered : Boolean; in independentFrames : Boolean;
        in qualified : Boolean; in oracleComparator : Boolean; in funded : Boolean;
        in forkMiss : Integer; in forkHit : Integer; in keepHit : Integer; in keepMiss : Integer;
        in deferHit : Integer; in deferMiss : Integer;
        return : Boolean;
        registered and independentFrames and qualified and oracleComparator and funded and
            forkMiss == 48 and forkHit == 4 and keepHit == 2 and keepMiss == 2 and
            deferHit == 2 and deferMiss == 2
    }
    requirement def CrossCampaignCommission :> KontinuumInvariant {
        doc /* Register three complete policies at matched tariffs for 116
        offers: start the six-frame audit and keep on rejection, always keep,
        always defer. Enroll disjoint campaign triples independently of future
        scores, assigning the three policies by a fresh uniform permutation.
        Record only the assigned total. Include all rejection and fallback
        successes. Seal every assigned campaign at its horizon with conservative
        endpoints for missing outcomes. Maintain ordered block membership,
        policy and verifier versions, actual costs, audit dispositions, the
        two comparison products and their common scale in one versioned prefix.
        A read before the next campaign tests both comparisons on that prefix.
        Bind risk to a fixed transport scope and conditional mean target.
        Changing fees, population, fallback or reuse policy requires a matching
        warrant. Trial enrollment funds the chosen policy independently of its
        outer warrant so that randomized history can be collected. */
    }
    calc def CrossCampaignStart {
        in registered : Boolean; in representative : Boolean; in closedPrefix : Boolean;
        in matched : Boolean; in cap : Integer; in metaCharge : Integer;
        in keepProduct : Integer; in deferProduct : Integer; in scale : Integer;
        return : Boolean;
        registered and representative and closedPrefix and matched and metaCharge == 3 and
            JointRouteFits(cap,metaCharge) and scale > 0 and
            keepProduct >= 20 * scale and deferProduct >= 20 * scale
    }
    requirement def CounterfactualOfferBound :> KontinuumInvariant {
        doc /* Project a chosen receipt only to the same campaign and offer.
        Bind both complete policies, verifier, deadline, tariff, plan and
        exogenous inputs. Require that the comparator reaches the licensed
        boundary within its own schedule, or prove an absorbing outcome over
        its legal futures. A checkpoint match with open terminal dependencies
        leaves the missing outcome unknown. Aggregate distinct offers per
        comparator, giving a forced zero precedence over a transfer on the
        same offer. Pay capture, maintenance, validation and lookup on the
        originating ledger. Preserve the registered service, assignments
        and chosen campaign totals when attaching evidence after service.
        A claim before expiry additionally requires funded distinct future
        uses and a comparable gain law on the served population. */
    }
    calc def MayProjectOffer {
        in scoped : Boolean; in reached : Boolean; in sealed : Boolean;
        in absorbsFailure : Boolean; in terminalImplication : Boolean;
        return : Boolean;
        scoped and reached and sealed and (absorbsFailure or terminalImplication)
    }
    calc def OfferArchiveFits {
        in cap : Integer; in previouslyFunded : Integer; in attempted : Integer;
        in newEdges : Integer; return : Boolean;
        previouslyFunded >= 0 and attempted >= 0 and newEdges >= 0 and
            previouslyFunded + 1 + 3 * (4 + attempted + newEdges) <= cap
    }
    calc def OfferExpiryRepays {
        in qualified : Boolean; in funded : Boolean; in booked : Integer; in lostUpper : Integer;
        in debtUpper : Integer; in gainMilli : Integer; return : Boolean;
        qualified and funded and booked >= lostUpper and lostUpper >= 0 and
            debtUpper >= 0 and gainMilli > 0 and gainMilli * (booked - lostUpper) > 1000 * debtUpper
    }
    requirement def PrepaidStudyReview :> KontinuumInvariant {
        doc /* A settled selected trial or a replayed write identifies a factual
        event. Credit one distinct enrolled (study root, offer) per fixed
        comparator only if its original terminal contract rejects every
        admissible completion on the bound immutable inputs. Verify the clause
        cut, committed tool, arguments, identity, revision and horizon.
        A saturated source can do zero additional work. The separate reader
        quote applies only to an independently accessible, already retained
        snapshot under pre-existing read rights, after service and before expiry.
        Debit membership, validation and failed attempts on that reader.
        Sealing and combining the twenty roots also require a funded reader.
        Evidence collection leaves chosen scores and live pricing fixed. */
    }
    calc def MayCreditPrepaid {
        in enrolled : Boolean; in boundRows : Boolean; in fixedPolicy : Boolean;
        in allPathsReject : Boolean; in firstOfferForPolicy : Boolean;
        return : Boolean;
        enrolled and boundRows and fixedPolicy and allPathsReject and firstOfferForPolicy
    }
    calc def PrepaidReviewFits {
        in localArchive : Boolean; in cap : Integer; in spent : Integer;
        in attempts : Integer; in reserved : Integer; return : Boolean;
        localArchive and spent >= 0 and attempts >= 0 and reserved >= 0 and
            spent + 6 + 6 * attempts + reserved <= cap
    }
    calc def PrepaidStudyRepays {
        in qualified : Boolean; in fundedUses : Integer; in keepZeros : Integer;
        in laterZeros : Integer; return : Boolean;
        qualified and fundedUses > 0 and keepZeros >= 0 and laterZeros >= 0 and
            keepZeros <= 2320 and laterZeros <= 2320 and
            220 * fundedUses > 1000 * (1820 - keepZeros) and
            220 * fundedUses > 1000 * (1820 - laterZeros)
    }
    requirement def IndexedStudySettlement :> KontinuumInvariant {
        doc /* Keep the original campaign, chosen history, timing, admitted
        service and reserves. The source pays for creation, authenticated
        settlement, membership, posting updates, sealing and retention until
        the reader is finished. A candidate posting covers settled panel slots
        only. Bind the root, scope, immutable cut/write version and index
        predicate. Qualify each original comparator on each returned offer.
        Check resource limits separately for every source and reader. Bill an
        empty directory and its termination check, visited entries and rejected
        joins. An incomplete cursor can certify only visited valid offers. */
    }
    calc def SettlementSourceFits {
        in equivalent : Boolean; in setupTicks : Integer; in rowTicks : Integer;
        in sealTicks : Integer; in retainTicks : Integer; in extraTicks : Integer;
        return : Boolean;
        equivalent and setupTicks >= 0 and rowTicks >= 0 and sealTicks >= 0 and
            retainTicks >= 0 and extraTicks >= 0 and
            setupTicks + 75 * rowTicks + sealTicks + retainTicks + extraTicks <= 7500
    }
    calc def SettlementReaderFits {
        in qualified : Boolean; in visited : Integer; in reserve : Integer; return : Boolean;
        qualified and visited >= 0 and reserve >= 0 and 830 + 6 + 2 + 7 * visited + reserve <= 950
    }
    requirement def ConcentratedSettlementSummary :> KontinuumInvariant {
        doc /* Preserve the original 75 indivisible chosen settlement charges.
        Reuse a completed operation only within its owner, revision, slot,
        effect and paid lifetime. One atomic first admission can guard both
        counters. Settled membership and capped chosen tallies alone do not
        certify counterfactual counts. Bind the original two policies and the
        enrolled slot map to independently retained authority for the inputs.
        The worked summary consumes two disjoint groups of 64 and 11 valid
        lanes at the reader. Count valid lanes once per comparator. A missing
        index, conversion, new seal, pin or source lookup needs its own price.
        The study source has no headroom. Reserve the final reduction on its
        designated reader even when all qualifying offers are on that root. */
    }
    calc def OriginalSettlementFits {
        in preservesService : Boolean; in unfulfilledCost : Integer; return : Boolean;
        preservesService and unfulfilledCost >= 0 and 875 + 75 + unfulfilledCost <= 950
    }
    calc def MayUseConcentratedSummary {
        in originalPolicies : Boolean; in authorityBound : Boolean; in distinctCoverage : Boolean;
        in retainedAndReadable : Boolean; in representationChecked : Boolean; return : Boolean;
        originalPolicies and authorityBound and distinctCoverage and retainedAndReadable and representationChecked
    }
    calc def SummaryReaderFits {
        in groupFee : Integer; in finalReserve : Integer; return : Boolean;
        groupFee >= 0 and finalReserve >= 0 and 830 + 9 + 2 * groupFee + finalReserve <= 950
    }
    requirement def ScalarReceiptHorizon :> KontinuumInvariant {
        doc /* Bind the enrolled root and distinct slot, original policy pair,
        verifier, clause revision, tool, write identity and arguments. Read
        the published row with its embedded receipt, a live journal entry
        with an independent scoped binding, or a qualified retained copy.
        A commit timestamp gives no paid lifetime. An observed successful
        final read warrants that observation; a promise in advance requires
        custody and reader rights through the deadline. Plan close and
        journal clearing retire different objects. Each uncovered capture
        or retention operation charges its originating source before loss.
        The dense root's reader pays for every scalar inspection, including
        misses and repeat deliveries, and its own archive reduction. */
    }
    calc def ScalarEvidenceAvailable {
        in enrollmentAndGuards : Boolean; in boundPublishedRow : Boolean;
        in boundJournalAndLink : Boolean; in readableScopedCopy : Boolean; return : Boolean;
        enrollmentAndGuards and (boundPublishedRow or boundJournalAndLink or readableScopedCopy)
    }
    calc def ScalarReviewFits {
        in sourceExtra : Integer; in attempts : Integer; in reduction : Integer;
        in readerExtra : Integer; return : Boolean;
        sourceExtra >= 0 and attempts >= 0 and reduction >= 0 and readerExtra >= 0 and
            950 + sourceExtra <= 950 and 830 + 6 + 6 * attempts + reduction + readerExtra <= 950
    }
    requirement def RegisteredScalarReaders :> KontinuumInvariant {
        doc /* During enrollment bind the source block and chosen role, original policies,
        slot partition, authorized subscriber, dispatch authority and destination reducer.
        At its own open book each participant reserves a bounded job. Its right to
        read and its right to debit have independent deadlines. Resolve the source
        role at publication. Charge capture, routing, transport, duplicate checks,
        scalar validation and authenticated return to the named account. A worker
        can issue a result only on its assigned original slots. Count each slot
        once per comparator and insert exactly one contribution for its source.
        Closing a scoring block retains only the original study obligations. */
    }
    calc def ShardMayRead {
        in scopedGrant : Boolean; in registered : Integer; in localClose : Integer;
        in arrived : Integer; in delivered : Integer; in reviewed : Integer;
        in moneyThrough : Integer; in readThrough : Integer; return : Boolean;
        scopedGrant and registered < localClose and registered < arrived and
          arrived <= delivered and delivered <= reviewed and reviewed <= moneyThrough and reviewed <= readThrough
    }
    calc def ShardBookFits {
        in base : Integer; in fixedFee : Integer; in ticks : Integer;
        in attempts : Integer; in unitFee : Integer; return : Boolean;
        base >= 0 and fixedFee >= 0 and ticks >= 0 and attempts >= 0 and unitFee >= 0 and
          base + fixedFee + ticks + attempts * unitFee <= 950
    }
    requirement def AddressedVerifierReturns :> KontinuumInvariant {
        doc /* Before settlement each registered reader reserves its own scoped
        return cell, spending authority and retention through the decision cut.
        Bind the study, generation, source role and revision, eligible verifier
        and L19 destination. A paid attempt can atomically publish the writer's
        immutable seal into its empty cell. Each later attempt pays its owner.
        L19 reads named addresses, validates the original stripe and records a
        consumed bit only on acceptance. Empty cells and late commits add no bit.
        Closing the generation freezes the conservative per-policy union.
        Require all eight distinct accepted bits to certify receipt of the roster.
        Keep separate prices for storage, attempted writes, empty probes, retries
        and the final comparison. A bounded budget funds a bounded number of retries. */
    }
    calc def ReturnCutComplete {
        in scopedDesk : Boolean; in withinCut : Boolean; in acceptedMask : Integer; return : Boolean;
        scopedDesk and withinCut and acceptedMask == 255
    }
    calc def ReturnWriterFits {
        in prior : Integer; in retries : Integer; in copies : Integer; return : Boolean;
        prior >= 0 and retries >= 0 and copies >= 0 and prior + 3 + 3 * retries + 2 * copies <= 950
    }
    calc def ReturnPullFits {
        in emptyReads : Integer; in retryPulls : Integer; in repeatedKeys : Integer; return : Boolean;
        emptyReads >= 0 and retryPulls >= 0 and repeatedKeys >= 0 and
          947 + 1 + emptyReads + retryPulls + repeatedKeys <= 950
    }
    requirement def ProjectedComparatorReview :> KontinuumInvariant {
        doc /* Freeze the consumer, both original policy covers, scalar representation,
        source and generation. For the symmetric worst-loss consumer the smaller
        exclusion set suffices when inclusion holds for every qualified scalar.
        Validate the individual checkpoint and write on every distinct slot. Return
        their common lower bound with its scope. An exact pair requires both columns.
        Pre-enroll a disjoint, exhaustive partition of the 75 offers. Each verifier
        must fit its own hold through the cut, including one physical retry. */
    }
    calc def MayProjectComparator {
        in qualified : Boolean; in worstLoss : Boolean; in equalDebt : Boolean;
        in keepFloor : Integer; in laterFloor : Integer; return : Boolean;
        qualified and worstLoss and equalDebt and laterFloor >= 0 and keepFloor >= laterFloor
    }
    calc def ProjectedWorkerFits {
        in registeredAt : Integer; in width : Integer; return : Boolean;
        registeredAt >= 0 and registeredAt < 39 and width > 0 and
          836 + 9 + (40 - registeredAt) + 6 * width + 3 + 3 <= 950
    }
    calc def ProjectedCollectorFits {
        in workers : Integer; in emptyRetryPairs : Integer; return : Boolean;
        workers > 0 and emptyRetryPairs >= 0 and 900 + 6 * workers + 2 * emptyRetryPairs <= 950
    }
    requirement def DirectFamilyAlignment :> KontinuumInvariant {
        doc /* An authoritative original plan may bind every direct offer to the
        same implication proof at its own input and enumerate its entire override
        domain. Validate owner, generation, inputs, enrollment, unique addresses,
        completeness and lifetime. Charge obtaining and maintaining that evidence
        to the corresponding root. Reclassify each override. A dense array or an
        unqualified sparse cache supplies no closed-domain proof. */
    }
    calc def DirectFamilyCheaper {
        in originalSyntax : Boolean; in closedDomain : Boolean; in setup : Integer; in overrides : Integer; return : Boolean;
        originalSyntax and closedDomain and setup >= 0 and overrides >= 0 and overrides <= 116 and setup + 3 * overrides < 348
    }
    dependency catalogsDirectFamily from kontinuumEngine::verificationPlane::paper to DirectFamilyAlignment;
    dependency pricesDirectFamily from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to DirectFamilyCheaper;
    dependency catalogsProjectedReview from kontinuumEngine::verificationPlane::paper to ProjectedComparatorReview;
    dependency checksProjectedQuery from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to MayProjectComparator;
    dependency pricesProjectedWorker from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ProjectedWorkerFits;
    dependency pricesProjectedCollector from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ProjectedCollectorFits;
    dependency catalogsAddressedReturns from kontinuumEngine::verificationPlane::paper to AddressedVerifierReturns;
    dependency checksCompleteReturns from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ReturnCutComplete;
    dependency pricesReturnWrites from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ReturnWriterFits;
    dependency pricesReturnReads from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ReturnPullFits;
    dependency catalogsRegisteredReaders from kontinuumEngine::verificationPlane::paper to RegisteredScalarReaders;
    dependency checksDelegatedRead from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ShardMayRead;
    dependency pricesDelegatedRead from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ShardBookFits;
    dependency catalogsScalarCustody from kontinuumEngine::verificationPlane::paper to ScalarReceiptHorizon;
    dependency verifiesScalarReach from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ScalarEvidenceAvailable;
    dependency pricesScalarArchive from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ScalarReviewFits;
    dependency catalogsPaidSummary from kontinuumEngine::verificationPlane::paper to ConcentratedSettlementSummary;
    dependency checksSummarySource from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to OriginalSettlementFits;
    dependency checksSummaryAuthority from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to MayUseConcentratedSummary;
    dependency checksSummaryReader from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to SummaryReaderFits;
    dependency indexesSettlements from kontinuumEngine::verificationPlane::paper to IndexedStudySettlement;
    dependency pricesSettlementIndex from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to SettlementSourceFits;
    dependency pricesIndexTraversal from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to SettlementReaderFits;
    dependency reviewsPaidStudy from kontinuumEngine::verificationPlane::paper to PrepaidStudyReview;
    dependency checksPrepaidCredit from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to MayCreditPrepaid;
    dependency pricesPaidStudy from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to PrepaidReviewFits;
    dependency settlesPaidStudy from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to PrepaidStudyRepays;
    dependency alignsReceipts from kontinuumEngine::verificationPlane::paper to CounterfactualOfferBound;
    dependency checksOfferEvidence from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to MayProjectOffer;
    dependency pricesOfferHistory from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to OfferArchiveFits;
    dependency checksPayback from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to OfferExpiryRepays;
    dependency recordsCampaigns from kontinuumEngine::verificationPlane::paper to CrossCampaignCommission;
    dependency commissionsAudit from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to CrossCampaignStart;
    dependency comparesDirectPolicies from kontinuumEngine::verificationPlane::paper to JointDirectComparison;
    dependency checksJointRoute from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to JointRouteGrant;
    dependency routesAudits from kontinuumEngine::verificationPlane::paper to RoutedChosenAudit;
    dependency comparesAudits from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to MayUseRoutedComparison;
    dependency audits from kontinuumEngine::verificationPlane::paper to SampledReferenceAudit;
    dependency certifiesSample from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to SpotTailWarrant;
    dependency pricesDraws from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to SpotFits;
    dependency crossReviews from kontinuumEngine::verificationPlane::paper to CrossReviewedCalibration;
    dependency boundsReferences from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to PossibleTrueCount;
    dependency pricesReviews from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ReviewFits;
    dependency calibrates from kontinuumEngine::verificationPlane::paper to PartiallyVerifiedCalibration;
    dependency pricesLabels from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ReferenceFits;
    dependency observes from kontinuumEngine::verificationPlane::paper to NoisyChosenReceipts;
    dependency conditions from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to MayCondition;
    dependency forecasts from kontinuumEngine::verificationPlane::paper to IndependentForecastHistory;
    dependency bounds from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to ForecastBounds;
    dependency budgets from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to FundForecast;
    dependency tracks from kontinuumEngine::verificationPlane::paper to BudgetedVerifiedSuccess;
    dependency prices from kontinuumEngine::verificationPlane::paper to CommissionBeforeAssignment;
    dependency values from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to CommissionPanel;
    dependency studies from kontinuumEngine::verificationPlane::paper to ChosenOutcomeEvidence;
    dependency qualifies from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to MayUsePanel;
    dependency verifies from kontinuumEngine::verificationPlane::entropyBranchGovernorProof to MayFork;
    dependency admits from kontinuumEngine::compilerPlane::ascentScheduler to MayFork;
}
