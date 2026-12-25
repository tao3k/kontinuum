;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import (only-in :clan/poo/object .o .@)
        (only-in :std/misc/process run-process)
        (only-in :std/string/misc string-trim)
        (only-in :std/list/list find))
(export ideas verify-idea paper-report)

(def (reference file anchors) (.o path: file declarations: anchors))
(def (contract file . anchors) (reference (string-append "dev/sysml/" file ".sysml") anchors))
(def (proof file . names)
  (reference (string-append "dev/proofs/lean/" file ".lean")
             (map (lambda (n) (string-append "theorem " n)) names)))
(def (model file . names)
  (reference (string-append "dev/proofs/quint/" file ".qnt")
             (map (lambda (n) (string-append "run " n)) names)))
(def (rollback file . names)
  (apply model (string-append "transactional-plan-rollback/" file) names))
(def (device file . names)
  (apply model (string-append "async-metal-pipeline/" file) names))
(def (check-command command expected) (.o argv: command markers: expected))
(def (milestone name paths gates) (.o stage: name artifacts: paths checks: gates))

;; The package graph resolves imported types in the existing SysML contracts.
(def (modeled sys package expr)
  (def sources ["project.sysml" "dev/sysml"])
  (def validate (check-command (append ["sysml" "-strict" "-no-record-cache" "-validate"] sources)
                               [(string-append "package " package) "no errors"]))
  (milestone 'modeled [(.@ sys path)]
    (if expr [validate (check-command (append ["sysml" "-strict" "-no-record-cache" "-e" expr] sources) ["= true"])]
        [validate])))
(def (formal l q ns)
  (def ls (if (list? l) l [l]))
  (def qs (if (list? q) q [q]))
  (def (declared-name decl) (cadr (string-split decl #\space)))
  (milestone 'formally-verified
    (append (map (lambda (r) (.@ r path)) ls)
            (map (lambda (r) (.@ r path)) qs))
    (append
      (map (lambda (r)
             (check-command ["lean" "+v4.36.0" "-DwarningAsError=true" (.@ r path)]
               (map (lambda (decl) (string-append "'Kontinuum." ns "." (declared-name decl) "'"))
                    (.@ r declarations))))
           ls)
      (apply append
        (map (lambda (r)
               (let (qp (.@ r path))
                 [(check-command ["quint" "typecheck" qp] [])
                  (check-command ["quint" "test" "--backend=typescript" qp]
                    (map (lambda (decl) (string-append (declared-name decl) " passed"))
                         (.@ r declarations)))]))
             qs)))))
(def (study key name url question scope pending sys l q package expr (ns #f))
  (.o id: key title: name source: url claim: question coverage: scope next: pending
      sysml: sys lean: l quint: q
      milestones: (cons (modeled sys package expr) (if ns [(formal l q ns)] []))))
(def (obligation requirement predicate)
  (contract "clause/paper-obligations" (string-append "requirement def " requirement)
            (string-append "calc def " predicate)))

(def ideas
  (list
   (study 'graph-kv-structural-wake
     "Which structural changes wake a continuation on a cross-repository Org read?"
     "https://arxiv.org/abs/2303.08583"
     "For the Marlin related-to-binding query, when does a private stage have its operands, which observers must be refreshed, and what can an equally informed native scheduler do?"
     "See dev/paper/graph-kv-structural-wake.org. A directory contradiction fixes the private Boolean projection. A native predicate sees it at the same cut. Stable scoped Boolean subscriptions change only in the old and new key buckets. In the priced sparse cohort a dedicated index first beats flat words at wave 25, occupied-word directories at 95 or 2073, and loses to existing subscriber postings."
     "At the owner, price first usable service opportunities, declared observations, live IDs per occupied word, rekeys, missed cursors and resident native indices on whole tasks."
     (contract "compiler/ascent-scheduler/graph-kv-cache" "requirement def StructuralObserverDelta"
               "calc def MayPrepareCrossRepoRejection" "calc def UseChangedKeySubscriptions" "calc def BuySubscriberPostings")
     (proof "GraphKvStructuralWake" "early_negative" "complete_match" "alias_counterexample" "split_slots"
            "useful_lead" "native_tie" "least_wakes" "changed_buckets" "membership_lower"
            "receipt_counterexample" "delivery_cut" "sparse_threshold" "directory_thresholds" "repair_threshold"
            "existing_postings" "dense_control")
     (rollback "graph_kv_structural_wake" "pairTest" "subscribersTest" "scopeTest" "serviceTest" "custodyTest"
               "gapTest" "priceTest" "directoryTest")
     "GraphKvCachePolicy"
     (string-append "GraphKvCachePolicy::MayPrepareCrossRepoRejection(true,true,true,true)"
                    " and not GraphKvCachePolicy::MayPrepareCrossRepoRejection(true,false,true,true)"
                    " and not GraphKvCachePolicy::MayPrepareCrossRepoRejection(true,true,true,false)"
                    " and GraphKvCachePolicy::UseChangedKeySubscriptions(true,true,true,true)"
                    " and not GraphKvCachePolicy::UseChangedKeySubscriptions(false,true,true,true)"
                    " and not GraphKvCachePolicy::UseChangedKeySubscriptions(true,true,false,true)"
                    " and GraphKvCachePolicy::BuySubscriberPostings(2172,250,2500,2500)"
                    " and not GraphKvCachePolicy::BuySubscriberPostings(2172,250,2500,250)")
     "GraphKvStructuralWake")
   (study 'graph-kv-conditional-resume
     "Preparing a pure continuation before its tool selects an address"
     "https://simonmar.github.io/bib/nofork-2014_abstract.html"
     "Which pure prefix is necessary across unresolved tool outcomes, and when is it worth learning early that several outcomes select the same work?"
     "See dev/paper/graph-kv-conditional-resume.org. Lean proves the least required union of prefixes, the late-certificate hedging bound and distinct maintenance states. In the 12-wave constructed ledger blind preparation costs 630, a dedicated count 628, and an existing packed classification 564. Native dataflow with the same certified facts ties."
     "Identify bound pure stages shared across different tool outcomes, their legal checkpoints, the earliest qualified family snapshot and the best native future or table on paired traces."
     (contract "compiler/ascent-scheduler/graph-kv-cache" "requirement def ConditionalResumePreparation"
               "calc def MayUseUniformStage" "calc def MayAwaitClass" "calc def UniformInterval" "calc def BuyConditionalIndex")
     (proof "GraphKvConditionalResume" "early_value" "least_preparation" "minimax_hedge" "clear_prefix"
            "maintenance_lower" "count_update" "mixed_bit_insufficient" "changing_family_lower"
            "interval_uniform" "unaffected_edge" "interval_price"
            "resume_same" "buy_iff" "index_beats_both" "witness" "wire_accounts")
     (rollback "graph_kv_conditional_resume" "cutTest" "hedgeTest" "editsTest" "replyTest" "intervalTest" "versionTest"
               "observationTest" "ledgerTest" "wireTest")
     "GraphKvCachePolicy"
     (string-append "GraphKvCachePolicy::MayUseUniformStage(true,true,true,64,0)"
                    " and not GraphKvCachePolicy::MayUseUniformStage(true,true,true,64,1)"
                    " and not GraphKvCachePolicy::MayUseUniformStage(true,false,true,64,64)"
                    " and GraphKvCachePolicy::MayAwaitClass(3,2,2,2)"
                    " and not GraphKvCachePolicy::MayAwaitClass(3,2,1,2)"
                    " and GraphKvCachePolicy::UniformInterval(true,1,3,3)"
                    " and not GraphKvCachePolicy::UniformInterval(true,1,3,2)"
                    " and not GraphKvCachePolicy::UniformInterval(false,1,3,-1)"
                    " and GraphKvCachePolicy::BuyConditionalIndex(12,5,6,8)"
                    " and not GraphKvCachePolicy::BuyConditionalIndex(12,5,6,2)"
                    " and not GraphKvCachePolicy::BuyConditionalIndex(12,4,6,8)")
     "GraphKvConditionalResume")
   (study 'graph-kv-coded-delivery
     "Index coding with side information at a continuation boundary"
     "https://research.ibm.com/publications/index-coding-with-side-information"
     "When can distinct exact pages share one physical transfer, and when can a continuation observe a smaller reply at the page owner?"
     "See dev/paper/graph-kv-coded-delivery.org. Complementary leases attain one shared payload. Losing one reverse lease requires two independent pages. A directed k-cycle attains k-1 payloads. A known pure projection may travel to the owner. A premature reply supporting all bit reads must distinguish the full page."
     "Establish directed demand/holding overlap, multicast topology, observer mobility, actual lease windows and net marginal cost against native directory and peer routes on the same episodes."
     (contract "compiler/ascent-scheduler/graph-kv-cache" "requirement def CodedContinuationDelivery"
               "calc def AdmitCodedDelivery" "calc def BuyDeliveryIndex")
     (proof "GraphKvCodedDelivery" "recover" "wrong_side" "payload_lower" "broken_edge_lower"
            "cycle_lower" "cycle_delivery" "reply_iff" "late_projection_lower" "early_projection" "observer_threshold"
            "trunk_threshold" "duplicate_trunk" "placement_threshold" "index_threshold"
            "index_vs_lookup" "lookup_vs_raw" "deadlines" "invoices")
     (rollback "graph_kv_coded_delivery" "pairTest" "cycleTest" "priorCutTest" "observerTest"
               "custodyTest" "priceTest" "timeTest")
     "GraphKvCachePolicy"
     (string-append "GraphKvCachePolicy::AdmitCodedDelivery(true,true,true,true,44,50)"
                    " and not GraphKvCachePolicy::AdmitCodedDelivery(true,true,true,true,44,34)"
                    " and not GraphKvCachePolicy::AdmitCodedDelivery(false,true,true,true,44,50)"
                    " and not GraphKvCachePolicy::AdmitCodedDelivery(true,false,true,true,44,50)"
                    " and not GraphKvCachePolicy::AdmitCodedDelivery(true,true,false,true,44,50)"
                    " and not GraphKvCachePolicy::AdmitCodedDelivery(true,true,true,false,44,50)"
                    " and GraphKvCachePolicy::BuyDeliveryIndex(12,6,4)"
                    " and not GraphKvCachePolicy::BuyDeliveryIndex(12,5,4)"
                    " and not GraphKvCachePolicy::BuyDeliveryIndex(12,6,3)")
     "GraphKvCodedDelivery")
   (study 'graph-kv-early-signal
     "Early information for continuation-dependent reads"
     "https://github.com/vllm-project/vllm/issues/57103"
     "Which obtainable fact allows exact, timely recovery before the tool returns, and who can reuse that fact?"
     "See dev/paper/graph-kv-early-signal.org. An early message selects a row of reader actions. In a three-future example, one route bit suffices even across many subscribers with the same sealed mode. Zero waste with a possible abort requires advance knowledge of cancellation or another feasible schedule. At the stated prices the 12-resume ledger is 300 blind, 294 dedicated and 264 with an existing router event."
     "Determine the earliest authoritative projection and current grants on real traces, give native routing the same signal and measure marginal publication, queue, lifetime and opportunity costs."
     (contract "compiler/ascent-scheduler/graph-kv-cache" "requirement def EarlyContinuationSignal"
               "calc def FitsEarlySignalOutcome" "calc def PreferEarlySignal")
     (proof "GraphKvEarlySignal" "menu_iff" "impossible_from_view" "matching_certificate" "matching_bit_bound" "higher_order_conflict"
            "one_bit" "dispatch_source" "skip_needs_three" "unresolved_abort" "local_receipt_bit"
            "unknown_abort_one_waste" "shared_class" "independent_classes" "blind_actions"
            "boundary_controls" "time_and_pins" "buy_threshold" "accounts" "rent_threshold"
            "fanout_threshold" "blind_conditional_bound")
     (rollback "graph_kv_early_signal" "matchingTest" "menuTest" "cancellationTest" "fanoutTest" "schedulingTest"
               "residencyTest" "invoiceTest" "custodyTest")
     "GraphKvCachePolicy"
     (string-append "GraphKvCachePolicy::FitsEarlySignalOutcome(1,2,1,0,1,2,3,1,0,2)"
                    " and not GraphKvCachePolicy::FitsEarlySignalOutcome(1,2,1,0,2,2,3,1,0,2)"
                    " and not GraphKvCachePolicy::FitsEarlySignalOutcome(1,2,1,0,1,2,3,1,1,2)"
                    " and not GraphKvCachePolicy::FitsEarlySignalOutcome(1,0,0,0,1,2,3,1,0,2)"
                    " and GraphKvCachePolicy::FitsEarlySignalOutcome(1,0,0,1,1,2,3,1,0,2)"
                    " and GraphKvCachePolicy::PreferEarlySignal(12,6,3,6,8,24,0)"
                    " and not GraphKvCachePolicy::PreferEarlySignal(12,6,4,6,8,24,0)"
                    " and GraphKvCachePolicy::PreferEarlySignal(12,6,4,6,8,24,1)")
     "GraphKvEarlySignal")
   (study 'graph-kv-lookahead
     "MiniMax M4: model-native block selection and storage lookahead"
     "https://github.com/MiniMax-AI/MiniMax-M4/blob/8ec83a291b93a335f62850d78fb46895af75c4b7/docs/MiniMax_M4_Technical_Report.pdf"
     "Which exact physical reads can begin before a continuation resolves, and when can they meet the consumer deadline with zero wasted transfers?"
     "See dev/paper/graph-kv-lookahead.org. Across a closed nonempty future, the common missing physical pages are the largest universally useful early read set. A single-lane two-window slot bound is necessary and sufficient under the stated capacity and residency assumptions. An equally informed native planner ties."
     "Obtain actual selector-ready times, a complete successor family, generation-bound page identities, reserved HBM space and I/O completion tails. Figure 6 in the M4 report measures attention kernels."
     (contract "compiler/ascent-scheduler/graph-kv-cache" "requirement def EarlyPhysicalReadSet" "calc def MeetsReadDeadline")
     (proof "GraphKvLookahead" "largest_safe_prefetch" "deadline_iff" "ordered_reads" "empty_world" "witness")
     (rollback "graph_kv_lookahead" "deadlineTest" "skipAndVersionTest" "bindingTest")
     "GraphKvCachePolicy"
     (string-append "GraphKvCachePolicy::MeetsReadDeadline(2,4,2,2)"
                    " and not GraphKvCachePolicy::MeetsReadDeadline(0,4,2,2)"
                    " and not GraphKvCachePolicy::MeetsReadDeadline(2,4,1,2)")
     "GraphKvLookahead")
   (study 'graph-kv-residual-dispatch
     "Set reconciliation before numerical dispatch"
     "https://ecommons.cornell.edu/entities/publication/082e1fef-66c7-48a3-b03e-8b950d1a3842"
     "Which addressed results still need a model after tool and guard receipts arrive, and who should maintain that difference?"
     "See dev/paper/graph-kv-residual-dispatch.org. Two exact moments and cardinality recover up to two missing IDs under a sealed subset contract. Delta replay and a native residual index tie the numerical work. The 64-cut invoice is 9210 for full bitmaps, 8746 for moments, 3666 for intact deltas and 3802 for a fresh owner handoff. Waiting for the first irreparable gap attains worst regret 134 in the one-handoff decision class."
     "Identify eligible addressed discharges, actual journal continuity and index costs on independently sampled traces. Qualify the owner CAS, effect recovery and numeric bindings."
     (contract "compiler/ascent-scheduler/graph-kv-cache" "requirement def ResidualDispatch"
               "calc def ResidualEvidenceRoute" "calc def InstallResidual" "calc def ResidualOwnerCheaper")
     (proof "GraphKvResidualDispatch" "merge" "order_independent" "residual_summary" "two_ids" "unique_short"
            "square_gap" "word_roundtrip" "short_boundary" "false_subset" "dispatch_exact" "advance_seed"
            "zero_message_impossible" "seed_threshold" "moment_threshold" "overflow_threshold" "accounts" "worst_exact" "online_minimax")
     (rollback "graph_kv_residual_dispatch" "exactSetsTest" "corruptedBasisTest" "capacityTest" "ownerUpdateTest"
               "lostLineageTest" "effectTest" "pricedTest" "onlineTest")
     "GraphKvCachePolicy"
     (string-append "GraphKvCachePolicy::ResidualEvidenceRoute(true,true,true,true,2)==1"
                    " and GraphKvCachePolicy::ResidualEvidenceRoute(true,true,true,true,3)==2"
                    " and GraphKvCachePolicy::ResidualEvidenceRoute(true,false,true,true,1)==0"
                    " and GraphKvCachePolicy::InstallResidual(true,true,true,7,7)"
                    " and not GraphKvCachePolicy::InstallResidual(true,true,true,7,8)"
                    " and GraphKvCachePolicy::ResidualOwnerCheaper(63,2)"
                    " and not GraphKvCachePolicy::ResidualOwnerCheaper(63,1)")
     "GraphKvResidualDispatch")
   (study 'graph-kv-recovery-demand
     "Revision, outstanding device reads and agent tool pauses"
     "https://github.com/vllm-project/vllm/issues/57103"
     "For a demanded observer, which primitives, physical holds and prospective cache purchases survive a revision and a tool wait?"
     "Issue evidence and tariffs are recorded in dev/paper/graph-kv-recovery-demand.org. Lean proves the least mandatory primitive slice and the investment thresholds. Quint enumerates all cuts of a diamond and all twelve event orders. On twelve synthetic episodes, eager cold costs 348, demand-only cold 222, on-read reuse 192, advance pin 194, and last-reader handoff 190. A native reverse lookup at the same price also costs 190."
     "Measure effective observer discharges, actual dependency provenance, atomic transfer of authorized reads, scratch capacity, paid callback/index costs and the joint timing distribution on a real trajectory."
     (contract "compiler/ascent-scheduler/graph-kv-cache" "requirement def RevisionRecoveryCut"
               "calc def MayAdoptRecoveryMaterial" "calc def MayDropRecoveryPages" "calc def KeepAtLastRead")
     (proof "GraphKvRecoveryDemand" "least_work" "observed_exact" "release_cut" "recovery_capacity"
            "eliminated_work" "beats_independent" "pin_pending" "best_in_menu" "competing_hook" "public_shape_insufficient" "fixture_accounts")
     (rollback "graph_kv_recovery_demand" "leastCutTest" "editOrHoleTest" "interleavingsTest" "physicalCutTest"
               "lateTicketTest" "outstandingWriteTest" "handoffTest" "recipeCutTest" "observationTest" "commonBudgetTest")
     "GraphKvCachePolicy"
     (string-append "GraphKvCachePolicy::MayAdoptRecoveryMaterial(true,true,true,true,true)"
                    " and not GraphKvCachePolicy::MayAdoptRecoveryMaterial(true,true,true,true,false)"
                    " and GraphKvCachePolicy::MayDropRecoveryPages(false,true,3,2,5)"
                    " and not GraphKvCachePolicy::MayDropRecoveryPages(true,true,3,2,5)"
                    " and not GraphKvCachePolicy::MayDropRecoveryPages(false,true,5,2,5)"
                    " and GraphKvCachePolicy::KeepAtLastRead(3,4,12,2,4)"
                    " and not GraphKvCachePolicy::KeepAtLastRead(2,5,12,2,4)")
     "GraphKvRecoveryDemand")
   (study 'continuation-decision-demand
     "Coalgebraic logic and synthesis of Mealy machines"
     "https://ir.cwi.nl/pub/11925"
     "When may ASCENT eliminate a model choice across resumes, and how long may a branch defer a choice that a later event can distinguish?"
     "Lean proves trace preservation, exact forcing, stable relations across uniform output changes and ordered numerical repair. Quint checks cyclic continuations, addressed effects, original-input custody and guarded dispatch. With zero prefix hits and 3 forces the constructed cold costs are 372 eager, 288 with permanent elimination, 196 with deferral and 188 with a compiled guard. Eager wins the hot control at 84. A separate fixed-tree scorer costs 304 with deferral and 301 including prospective sibling capture."
     "Establish the simulation of a concrete Scheme continuation, the complete event and effect alphabet, the scorer's replay contract and all-in prices for extraction, edits, holding and compiled dispatch."
     (contract "clause/suffix-rejoin" "requirement def DeferredDecisionObservation" "calc def ResumeChoice" "calc def MayRepairDemandedReduction")
     (proof "ContinuationDecisionDemand" "equivalent_unfold" "stable_relation" "transport_relation" "delayed_exact"
            "unforced_iff" "must_resolve" "demand_threshold" "demand_accounts" "dispatch_threshold" "repair_path" "joint_accounts")
     (rollback "continuation_decision_demand" "partitionTest" "replayTest" "compiledGuardTest" "custodyTest" "revisionTest"
               "zeroPrefixAccountsTest" "originalTreeTest" "jointWorkTest")
     "ClauseSuffixReuse"
     (string-append "ClauseSuffixReuse::ResumeChoice(true,true,true,true,true,false,false)==0"
                    " and ClauseSuffixReuse::ResumeChoice(true,true,true,false,true,true,false)==1"
                    " and ClauseSuffixReuse::ResumeChoice(true,true,true,false,false,true,true)==2"
                    " and ClauseSuffixReuse::ResumeChoice(true,true,true,false,false,true,false)==-1"
                    " and ClauseSuffixReuse::ResumeChoice(false,true,true,true,true,true,true)==-1"
                    " and ClauseSuffixReuse::ResumeChoice(true,false,true,true,true,true,true)==-1"
                    " and ClauseSuffixReuse::MayRepairDemandedReduction(true,true,true,true,true)"
                    " and not ClauseSuffixReuse::MayRepairDemandedReduction(true,true,true,false,true)")
     "ContinuationDecisionDemand")
   (study 'structural-decision-panel
     "Gemini Decision 1 and the Decisions API (product documentation)"
     "https://aistudio.google.com/docs/decisions-api"
     "Which code-research decisions follow from a closed governed GQL projection, and which residual questions can share one encoded input?"
     "Lean characterizes observer-equivalent choices and prices independent families. Quint compares addressed answers with solo scoring and checks graph edits, grants, question isolation and retained KV. In the 12-question fixture exact target reads leave five scores on two prefixes. A queue-only consumer in one scope leaves three on one prefix."
     "Open evidence includes real consumer observables, complete parser and query journals, calibrated local scores, an isolated numeric producer and comparative costs of retaining or re-reading the prefix."
     (contract "compiler/structural-context/shared-context" "requirement def GovernedDecisionObservation" "calc def DecisionGate"
               "calc def MayShareDecisionPrefix" "calc def RetainedPrefixPanelCheaper")
     (proof "StructuralDecisionPanel" "uniform_choices" "can_omit_iff" "isolated_panel" "carry_answer" "unread_head" "family_optimum"
            "independent_optimum" "panel_threshold" "partial_filter_threshold" "memo_panel_threshold" "campaign_invoices"
            "memo_comparator" "queue_consumer_invoices")
     (rollback "structural_decision_panel" "panelEquivalenceTest" "panelIsolationTest" "panelRevisionTest" "observableBoundaryTest"
               "panelCostTest" "retainedPrefixTest" "queueConsumerTest")
     "SharedOrgContext"
     (string-append "SharedOrgContext::DecisionGate(true,true,2,1)==0 and SharedOrgContext::DecisionGate(true,true,2,2)==1"
                    " and SharedOrgContext::DecisionGate(true,true,0,0)==-1 and SharedOrgContext::DecisionGate(true,false,0,0)==-2"
                    " and SharedOrgContext::DecisionGate(false,true,1,1)==-2"
                    " and SharedOrgContext::MayShareDecisionPrefix(true,true,true,true,true)"
                    " and not SharedOrgContext::MayShareDecisionPrefix(true,true,true,false,true)"
                    " and SharedOrgContext::RetainedPrefixPanelCheaper(3,2,2) and not SharedOrgContext::RetainedPrefixPanelCheaper(3,1,2)")
     "StructuralDecisionPanel")
   (study 'suffix-rejoin
     "C3: Lightweight Incrementalized MCMC for Probabilistic Programs using Continuations and Callsite Caching"
     "https://proceedings.mlr.press/v51/ritchie16.html"
     "After a fact edit, find the earliest reached cut where a certified old suffix can rejoin."
     "Lean proves splice and its terminal-verdict consequence at a reached comparator cut, including an absorbing refusal. Quint checks missing dependencies, hidden state and receipts."
     "Relate a live branch owner and its observed dependencies to the certified suffix."
     (contract "clause/suffix-rejoin" "requirement def EarliestCertifiedSuffix" "calc def CanAttach")
     (proof "ClauseSuffixRejoin" "splice" "minimal_view" "sufficient_encoding" "text_cannot_certify" "earliest" "profitable" "amortized"
            "offer_terminal_splice" "offer_absorbing_prefix" "offer_open_prefix")
     (rollback "clause_suffix_rejoin" "spliceTest" "earliestTest" "insufficientTextTest" "ownershipTest" "costTest")
     "ClauseSuffixReuse" "ClauseSuffixReuse::CanAttach(true,true,false,false,true) and not ClauseSuffixReuse::CanAttach(true,true,true,false,true) and not ClauseSuffixReuse::CanAttach(true,true,false,true,true)" "ClauseSuffixRejoin")
   (study 'entropy-gated-branching
     "Entropy-Gated Branching for Efficient Test-Time Reasoning"
     "https://aclanthology.org/2026.eacl-long.235/"
     "Can ASCENT compile the repayment query down to one comparator and repartition the 75 scalar checks under the same 950-unit caps?"
     "On complete bound cap covers the later exclusions imply keep exclusions. The smaller set gives the exact worst-loss decision. The exact 61/60 pair projects to a 60/60 lower bound. Against the 55752-unit two-column review, six original readers cost 55545 with L19 at 936. Five readers including prospectively authorized L18 cost 55500 with L19 at 930. This saves 252 units and funds ten empty-read/reread pairs on L19. A separate direct-root family experiment targets 13920 units. Four exceptions per root and at most 86 units of all-in qualification would save at least 10000 if the original shared program and complete exception domain qualify. A permanently missing final stripe can reduce the dense result to 49/49."
     "Open evidence includes authorization for L18, the single-check tariff and incremental compile/dispatch costs, original direct-root template and override custody, actual setup price, immutable scalar path semantics, comparable future service and timely funded demand. Present records still warrant 0/0. Exact-column reporting, changing guards and unsupported scopes need their own qualified plans."
     (contract "compiler/ascent-scheduler/entropy-governor" "requirement def BudgetedVerifiedSuccess" "calc def MayFork" "calc def Fits"
               "requirement def ChosenOutcomeEvidence" "calc def MayUsePanel" "calc def ArmBand" "calc def HistoryFits"
               "requirement def CommissionBeforeAssignment" "calc def CommissionPanel"
               "requirement def IndependentForecastHistory" "calc def ForecastBounds" "calc def JointForecast" "calc def FundForecast"
               "requirement def NoisyChosenReceipts" "calc def ReceiptFits" "calc def MayCondition"
               "requirement def PartiallyVerifiedCalibration" "calc def CompatibleReferenceCounts" "calc def ReferenceFits"
               "requirement def CrossReviewedCalibration" "calc def PossibleTrueCount" "calc def ReviewFits"
               "requirement def SampledReferenceAudit" "calc def SpotTailWarrant" "calc def SpotFits"
               "requirement def RoutedChosenAudit" "calc def RoutedAuditFits" "calc def MayUseRoutedComparison"
               "requirement def JointDirectComparison" "calc def JointRouteFits" "calc def JointRouteGrant"
               "requirement def CrossCampaignCommission" "calc def CrossCampaignStart"
               "requirement def CounterfactualOfferBound" "calc def MayProjectOffer" "calc def OfferArchiveFits" "calc def OfferExpiryRepays"
               "requirement def PrepaidStudyReview" "calc def MayCreditPrepaid" "calc def PrepaidReviewFits" "calc def PrepaidStudyRepays"
               "requirement def IndexedStudySettlement" "calc def SettlementSourceFits" "calc def SettlementReaderFits"
               "requirement def ConcentratedSettlementSummary" "calc def OriginalSettlementFits" "calc def MayUseConcentratedSummary" "calc def SummaryReaderFits"
               "requirement def ScalarReceiptHorizon" "calc def ScalarEvidenceAvailable" "calc def ScalarReviewFits"
               "requirement def RegisteredScalarReaders" "calc def ShardMayRead" "calc def ShardBookFits"
               "requirement def AddressedVerifierReturns" "calc def ReturnCutComplete" "calc def ReturnWriterFits" "calc def ReturnPullFits"
               "requirement def ProjectedComparatorReview" "calc def MayProjectComparator" "calc def ProjectedWorkerFits" "calc def ProjectedCollectorFits"
               "requirement def DirectFamilyAlignment" "calc def DirectFamilyCheaper")
     (list
       (proof "EntropyBranchGovernor/EntropyGateAndLedger"
              "entropy_edges" "paid_within_cap" "strict_gain_iff" "overlap_threshold" "worth_iff"
              "conservative_admission" "admitted_improves" "identical_entropy_opposite_choice" "selected_history_ambiguous" "unpaired_overlap_unidentified"
              "streaming_band" "sealed_minimal" "pending_membership_necessary" "selected_tail_exact" "one_tail_risk" "chosen_history_coverage"
              "chosen_discordance" "high_beats_low" "budget_after_history"
              "strict_reuse_cutoff" "no_reuse_gain" "deployment_within_cap" "fully_funded_visits" "direct_keep_capacity" "direct_frontier"
              "direct_defer_capacity" "campaign_funded_value")
       (proof "EntropyBranchGovernor/NoisyReceiptPolicy"
              "no_unconditional_purchase" "first_paid_reuse"
              "constrained_reversal" "prior_floor" "reuse_sensitivity"
              "external_tail_risk" "forecast_test_nulls" "external_family_coverage" "archive_capital_counts"
              "factual_forecast_side" "external_history_witness" "joined_counts_exact" "paired_window_margin"
              "qualified_window_purchase" "before_expiry_floor" "marginals_hide_purchase" "forecast_can_lose_before_read" "value_of_direct_receipt"
              "direct_receipt_reverses" "authorized_direct_dominates" "authorized_single_probe_dominates" "forecast_path_budget"
              "chosen_factorization" "chosen_order_irrelevant" "noisy_query_minimum" "receipt_policy_bound"
              "receipt_policy_attains" "noisy_policy_scale" "noisy_value_scale" "noisy_first_fork"
              "likelihood_envelope" "weak_posterior_ceiling" "weak_history_cap"
              "adaptive_wait_envelope" "weak_wait_step" "weak_wait_leaf" "weak_first_action_bound"
              "weak_panel_strict_margin" "shadow_panel_cost")
       (proof "EntropyBranchGovernor/PartialAuditAndPairedPanel"
              "partial_factual_bounds" "partial_corners_attained" "unresolved_polarity_matters"
              "binomial_calibration_moment" "cell_error_control" "partial_joint_coverage" "population_defer_floor"
              "unread_order" "one_followup_read" "partial_keep_guarantee" "partial_first_reversal"
              "long_indistinguishable" "one_label_panel_ceiling" "paired_error_balance" "bounded_ref_projection"
              "paired_receipt_rates" "paired_margin_parity" "disagreement_only_ambiguity"
              "paired_short_reversal" "paired_defer_floor" "paired_population_floor" "paired_panel_separation"
              "audit_uniform_mass" "audit_exact_coverage" "audit_zero_mass" "audit_reference_bridge" "audit_short_cold"
              "audit_short_pivot" "audit_long_one_root" "audit_margin_transport" "audit_fixed_minima" "audit_two_looks"
              "audit_split_priority" "audit_purchase_frontier")
       (proof "EntropyBranchGovernor/RoutedCampaignAndOffers"
              "routed_capacity" "routed_short_loss"
              "routed_exact_cell" "routed_fill" "routed_adverse_completion" "routed_campaign_loss" "routed_opposite_worlds"
              "routed_rare_positions" "routed_first_cost" "routed_clean_bound" "routed_joint_risk"
              "routed_screen_risks" "routed_screen_rates" "routed_screen_margin"
              "joint_oracle_null" "joint_direct_step" "joint_cover" "joint_rate_floor" "joint_fork_cell" "joint_direct_cell"
              "joint_risk_table" "joint_product_cap" "joint_false_grant" "joint_first_frame" "joint_ledger" "joint_commission"
              "commission_randomized_pair" "commission_transport" "commission_missing" "commission_stopping"
              "commission_false_launch" "commission_selection_witness" "commission_paid_looks" "commission_budget"
              "commission_acquisition_loss" "commission_archive_reuse"
              "offer_pointwise_max" "offer_score_envelope" "offer_count_bound" "offer_counts_attained" "offer_archive_loss"
              "offer_archive_fold" "offer_direct_binding" "offer_budget_frontier" "offer_expiry_target" "offer_reuse_frontier"
              "offer_expiring_reservations" "offer_study_residual" "offer_expiry_cost")
       (proof "EntropyBranchGovernor/PrepaidSettlementAndShards"
              "prepaid_possible" "prepaid_forced_failure" "prepaid_same_archive" "prepaid_no_credit" "prepaid_duplicate"
              "prepaid_credit_bound" "prepaid_reader_capacity" "prepaid_reader_ledger" "prepaid_payback" "prepaid_border"
              "settlement_post_exact" "settlement_post_update" "settlement_guard_index" "settlement_blind_transcript"
              "settlement_blind_floor" "settlement_blind_frontier"
              "settlement_source_frontier" "settlement_source_quotes" "settlement_reserved_prefix" "settlement_reader_frontier" "settlement_comparison"
              "summary_original_budget" "summary_shared_freshness" "summary_word_verdict" "summary_count_exact"
              "summary_slot_bijection" "summary_reader_limit" "summary_joint_warrant" "summary_concentrated_ledger"
              "scalar_receipt_query_floor" "scalar_last_pivot" "scalar_custody_boundary" "scalar_separate_ledgers"
              "scalar_pin_units" "scalar_concentrated_min" "scalar_frontiers" "scalar_audit_prices"
              "shard_authority" "shard_closed" "shard_spend" "shard_merge_exact" "shard_delivery_count"
              "shard_replay_flag" "shard_per_book" "shard_sensitivity" "shard_repayment")
       (proof "EntropyBranchGovernor/ReturnCollectionAndDecisionTariff"
              "return_first_wins" "return_distinct_commute" "return_schedule" "return_collection_exact" "return_unseen"
              "return_observed_sound" "return_late_transcript" "return_writer_budget" "return_pull_budget" "return_ingress_budget" "return_campaign_prices"
              "decision_path_peak" "decision_compile_cover" "decision_count_subset" "decision_project_loss" "decision_guard_example"
              "decision_projection_limits" "decision_capacity_limits" "decision_minimum_roster" "decision_campaign_tariff"
              "decision_shared_suffix" "decision_class_histogram" "decision_hidden_offer" "decision_family_price" "decision_ablation"))
     (list
       (rollback "entropy_branch_budget_forecast" "entropyGateTest" "certificateTest" "fixedBudgetTest" "correlationTest"
                 "overlapThresholdTest" "upkeepTest" "admissionTest" "chosenOnlyAmbiguityTest" "chosenConfidenceTest"
                 "chosenCustodyTest" "chosenMinimumTest" "chosenBudgetTest" "acquisitionLawTest"
                 "acquisitionThresholdTest" "acquisitionAlternativesTest" "acquisitionProvenanceTest"
                 "independentWindowTest" "jointWindowPriceTest" "paidForecastFallbackTest" "ordinaryReceiptValueTest"
                 "authorizedDirectTest" "forecastTailOracleTest" "forecastBeforeReadTest")
       (rollback "entropy_branch_noisy_paired" "noisyStoppingTest"
                 "noisyHistoryTest" "noisyChannelTest" "noisyCountMinimumTest" "noisyCalibrationTest" "noisyPanelTest" "noisyPanelShadowTest"
                 "partialCustodyTest" "partialBandTest" "threeMissRobustTest" "partialPanelReversalTest"
                 "pairedReviewCustodyTest" "pairedReferenceTest" "pairedThreeMissTest" "pairedPanelBudgetTest")
       (rollback "entropy_branch_spot_routed"
                 "spotFrameTest" "spotRiskTest" "spotStoppingTest" "spotShortTest" "spotCampaignTest"
                 "routedCustodyTest" "routedShortTest" "routedNineTest" "routedBlindPathTest" "routedBoundTest"
                 "jointRouteTest" "jointRiskTest" "jointCampaignTest")
       (rollback "entropy_branch_commission_offer"
                 "commissionArchiveTest" "commissionAssignmentTest" "commissionStoppingTest" "commissionServiceTest"
                 "offerTerminalTest" "offerEnvelopeTest" "offerAccountingTest" "offerCampaignReplayTest" "offerExpiryTest")
       (rollback "entropy_branch_prepaid_settlement"
                 "prepaidIndistinguishableTest" "prepaidCustodyTest" "prepaidArchiveWorldsTest" "prepaidRepaymentTest"
                 "settlementIndexCustodyTest" "settlementBlindSearchTest" "settlementIndexedRepaymentTest"
                 "summaryPaidOperationsTest" "summaryConcentratedTest" "summarySubstitutionTest"
                 "scalarReceiptCustodyTest" "scalarReceiptInvoiceTest")
       (rollback "entropy_branch_shard_decision"
                 "shardLeaseTest" "shardScalarReplayTest" "shardConcentratedRepaymentTest"
                 "returnSlotAuthorityTest" "returnSlotDeliveryTest" "returnSlotDeadlineTest" "decisionDominanceTest" "decisionPartitionTest" "decisionArchiveTest" "decisionDirectFamilyTest"))
     "EntropyBranchGovernor"
     (string-append "EntropyBranchGovernor::MayFork(true,true,true,EntropyBranchGovernor::Fits(12,2,2,8,4,2,2),4,2,4,1) and not EntropyBranchGovernor::MayFork(true,true,true,true,2,2,4,1) and not EntropyBranchGovernor::Fits(12,2,2,8,4,3,2)"
                    " and EntropyBranchGovernor::MayUsePanel(true,true,true,75,true) and not EntropyBranchGovernor::MayUsePanel(true,true,true,74,true)"
                    " and not EntropyBranchGovernor::MayUsePanel(true,false,true,75,true) and EntropyBranchGovernor::ArmBand(true,2,1)==2 and EntropyBranchGovernor::ArmBand(true,1,2)==0 and EntropyBranchGovernor::ArmBand(true,2,2)==1"
                    " and EntropyBranchGovernor::HistoryFits(586,575,0,2,1,8) and not EntropyBranchGovernor::HistoryFits(585,575,0,2,1,8)"
                    " and EntropyBranchGovernor::CommissionPanel(true,true,true,true,true,101,100)"
                    " and not EntropyBranchGovernor::CommissionPanel(true,true,true,true,true,100,100)"
                    " and not EntropyBranchGovernor::CommissionPanel(true,false,true,true,true,101,100)"
                    " and EntropyBranchGovernor::ForecastBounds(true,true,100,14,100,14) and EntropyBranchGovernor::ForecastBounds(true,true,100,16,100,16)"
                    " and not EntropyBranchGovernor::ForecastBounds(false,true,100,16,100,16) and not EntropyBranchGovernor::ForecastBounds(true,true,100,14,99,14)"
                    " and not EntropyBranchGovernor::ForecastBounds(true,true,100,13,100,13) and not EntropyBranchGovernor::ForecastBounds(true,true,100,17,100,17)"
                    " and EntropyBranchGovernor::JointForecast(true,true,100,30,70,20) and not EntropyBranchGovernor::ForecastBounds(true,true,100,30,70,20)"
                    " and EntropyBranchGovernor::FundForecast(true,true,947,1,2) and not EntropyBranchGovernor::FundForecast(true,true,946,1,2)"
                    " and not EntropyBranchGovernor::FundForecast(true,false,950,1,2)"
                    " and EntropyBranchGovernor::ReceiptFits(8,8,1,false) and not EntropyBranchGovernor::ReceiptFits(8,8,1,true)"
                    " and EntropyBranchGovernor::MayCondition(true,true,true,6,12) and not EntropyBranchGovernor::MayCondition(false,true,true,6,12)"
                    " and not EntropyBranchGovernor::MayCondition(true,false,true,6,12) and not EntropyBranchGovernor::MayCondition(true,true,true,0,0)"
                    " and EntropyBranchGovernor::CompatibleReferenceCounts(20,20,20,0) and not EntropyBranchGovernor::CompatibleReferenceCounts(20,20,21,0)"
                    " and EntropyBranchGovernor::ReferenceFits(950,575,2,1,1,3,369) and not EntropyBranchGovernor::ReferenceFits(950,575,2,1,2,3,369)"
                    " and EntropyBranchGovernor::ReferenceFits(34,18,2,1,1,3,10) and not EntropyBranchGovernor::ReferenceFits(34,18,2,1,1,3,11)"
                    " and EntropyBranchGovernor::PossibleTrueCount(2,1,1,true,1,1) and not EntropyBranchGovernor::PossibleTrueCount(2,1,1,true,0,1)"
                    " and EntropyBranchGovernor::PossibleTrueCount(2,1,1,false,0,0) and not EntropyBranchGovernor::PossibleTrueCount(2,1,1,false,0,5)"
                    " and EntropyBranchGovernor::ReviewFits(34,18,2,1,1,1,1,8) and not EntropyBranchGovernor::ReviewFits(34,18,2,1,1,1,2,8)"
                    " and EntropyBranchGovernor::ReviewFits(950,575,2,1,0,1,41,328) and not EntropyBranchGovernor::ReviewFits(950,575,2,1,1,1,41,328)"
                    " and EntropyBranchGovernor::SpotTailWarrant(true,true,true,749,15504,20) and not EntropyBranchGovernor::SpotTailWarrant(true,true,false,749,15504,20)"
                    " and not EntropyBranchGovernor::SpotTailWarrant(true,false,true,0,100,20) and not EntropyBranchGovernor::SpotTailWarrant(true,true,true,6,100,20)"
                    " and EntropyBranchGovernor::SpotFits(34,18,2,1,1,0,8) and not EntropyBranchGovernor::SpotFits(34,18,2,1,2,0,8)"
                    " and not EntropyBranchGovernor::SpotFits(950,575,2,1,1,41,328) and EntropyBranchGovernor::SpotFits(950,0,2,1,9,0,464)"
                    " and EntropyBranchGovernor::RoutedAuditFits(34,18,2,1,0,0,1,8) and not EntropyBranchGovernor::RoutedAuditFits(34,18,2,1,0,2,1,8)"
                    " and EntropyBranchGovernor::RoutedAuditFits(950,575,2,1,3,96,48,81) and not EntropyBranchGovernor::RoutedAuditFits(950,575,2,1,4,96,48,81)"
                    " and EntropyBranchGovernor::MayUseRoutedComparison(true,true,true,true,true,1) and not EntropyBranchGovernor::MayUseRoutedComparison(true,true,true,false,true,1)"
                    " and EntropyBranchGovernor::JointRouteFits(950,7) and not EntropyBranchGovernor::JointRouteFits(950,8)"
                    " and EntropyBranchGovernor::JointRouteGrant(true,true,true,true,true,48,4,2,2,2,2)"
                    " and not EntropyBranchGovernor::JointRouteGrant(true,true,true,true,true,47,4,2,2,2,2)"
                    " and not EntropyBranchGovernor::JointRouteGrant(true,false,true,true,true,48,4,2,2,2,2)"
                    " and EntropyBranchGovernor::CrossCampaignStart(true,true,true,true,950,3,20,20,1)"
                    " and not EntropyBranchGovernor::CrossCampaignStart(true,true,true,true,950,3,21,19,1)"
                    " and not EntropyBranchGovernor::CrossCampaignStart(true,false,true,true,950,3,20,20,1)"
                    " and not EntropyBranchGovernor::CrossCampaignStart(true,true,true,true,950,4,20,20,1)"
                    " and EntropyBranchGovernor::MayProjectOffer(true,true,true,false,true) and EntropyBranchGovernor::MayProjectOffer(true,true,true,true,false)"
                    " and not EntropyBranchGovernor::MayProjectOffer(true,true,true,false,false) and not EntropyBranchGovernor::MayProjectOffer(true,false,true,false,true)"
                    " and EntropyBranchGovernor::OfferArchiveFits(950,585,116,0) and not EntropyBranchGovernor::OfferArchiveFits(950,585,59,59)"
                    " and EntropyBranchGovernor::OfferExpiryRepays(true,true,10000,272,2140,220) and not EntropyBranchGovernor::OfferExpiryRepays(true,true,10000,273,2140,220)"
                    " and not EntropyBranchGovernor::OfferExpiryRepays(false,true,10000,0,2140,220)"
                    " and EntropyBranchGovernor::MayCreditPrepaid(true,true,true,true,true) and not EntropyBranchGovernor::MayCreditPrepaid(true,true,true,false,true)"
                    " and not EntropyBranchGovernor::MayCreditPrepaid(true,true,true,true,false) and not EntropyBranchGovernor::MayCreditPrepaid(true,false,true,true,true)"
                    " and not EntropyBranchGovernor::PrepaidReviewFits(true,950,950,0,0) and not EntropyBranchGovernor::PrepaidReviewFits(true,950,946,0,0)"
                    " and EntropyBranchGovernor::PrepaidReviewFits(true,950,830,19,0) and not EntropyBranchGovernor::PrepaidReviewFits(true,950,830,20,0)"
                    " and EntropyBranchGovernor::PrepaidReviewFits(true,950,830,8,62) and not EntropyBranchGovernor::PrepaidReviewFits(false,950,830,4,61)"
                    " and not EntropyBranchGovernor::PrepaidStudyRepays(true,8000,0,0) and not EntropyBranchGovernor::PrepaidStudyRepays(true,8000,61,60)"
                    " and EntropyBranchGovernor::PrepaidStudyRepays(true,8000,61,61) and not EntropyBranchGovernor::PrepaidStudyRepays(false,8000,61,61)"
                    " and EntropyBranchGovernor::SettlementSourceFits(true,100,96,100,100,0) and not EntropyBranchGovernor::SettlementSourceFits(true,100,96,100,100,1)"
                    " and not EntropyBranchGovernor::SettlementSourceFits(true,100,300,100,100,0) and not EntropyBranchGovernor::SettlementSourceFits(false,100,96,100,100,0)"
                    " and EntropyBranchGovernor::SettlementReaderFits(true,0,0) and EntropyBranchGovernor::SettlementReaderFits(true,16,0) and not EntropyBranchGovernor::SettlementReaderFits(true,17,0)"
                    " and EntropyBranchGovernor::SettlementReaderFits(true,7,61) and not EntropyBranchGovernor::SettlementReaderFits(true,8,61)"
                    " and EntropyBranchGovernor::OriginalSettlementFits(true,0) and not EntropyBranchGovernor::OriginalSettlementFits(true,1)"
                    " and EntropyBranchGovernor::MayUseConcentratedSummary(true,true,true,true,true) and not EntropyBranchGovernor::MayUseConcentratedSummary(true,false,true,true,true)"
                    " and not EntropyBranchGovernor::MayUseConcentratedSummary(true,true,true,false,true) and not EntropyBranchGovernor::MayUseConcentratedSummary(true,true,false,true,true)"
                    " and EntropyBranchGovernor::SummaryReaderFits(25,61) and not EntropyBranchGovernor::SummaryReaderFits(26,61)"
                    " and EntropyBranchGovernor::ScalarEvidenceAvailable(true,true,false,false) and EntropyBranchGovernor::ScalarEvidenceAvailable(true,false,true,false)"
                    " and not EntropyBranchGovernor::ScalarEvidenceAvailable(false,true,true,true) and not EntropyBranchGovernor::ScalarEvidenceAvailable(true,false,false,false)"
                    " and EntropyBranchGovernor::ScalarReviewFits(0,8,61,0) and not EntropyBranchGovernor::ScalarReviewFits(0,9,61,0)"
                    " and not EntropyBranchGovernor::ScalarReviewFits(1,8,61,0) and not EntropyBranchGovernor::ScalarReviewFits(0,61,0,0)"
                    " and EntropyBranchGovernor::ShardMayRead(true,21,22,39,39,40,40,40)"
                    " and not EntropyBranchGovernor::ShardMayRead(true,21,22,39,39,40,22,40)"
                    " and not EntropyBranchGovernor::ShardMayRead(false,21,22,39,39,40,40,40)"
                    " and EntropyBranchGovernor::ShardBookFits(836,9,19,10,8) and EntropyBranchGovernor::ShardBookFits(897,2,0,8,6)"
                    " and not EntropyBranchGovernor::ShardBookFits(897,2,0,9,6) and not EntropyBranchGovernor::ShardBookFits(950,1,0,0,0)"
                    " and EntropyBranchGovernor::ReturnCutComplete(true,true,255) and not EntropyBranchGovernor::ReturnCutComplete(true,true,127)"
                    " and not EntropyBranchGovernor::ReturnCutComplete(true,false,255) and not EntropyBranchGovernor::ReturnCutComplete(false,true,255)"
                    " and EntropyBranchGovernor::ReturnWriterFits(944,1,0) and not EntropyBranchGovernor::ReturnWriterFits(944,2,0)"
                    " and EntropyBranchGovernor::ReturnWriterFits(944,0,1) and not EntropyBranchGovernor::ReturnWriterFits(944,1,1)"
                    " and EntropyBranchGovernor::ReturnPullFits(1,1,0) and not EntropyBranchGovernor::ReturnPullFits(2,2,0)"
                    " and not EntropyBranchGovernor::ReturnPullFits(1,1,1)"
                    " and EntropyBranchGovernor::MayProjectComparator(true,true,true,6,5) and not EntropyBranchGovernor::MayProjectComparator(true,false,true,6,5)"
                    " and not EntropyBranchGovernor::MayProjectComparator(true,true,true,5,6) and not EntropyBranchGovernor::MayProjectComparator(true,true,false,6,5)"
                    " and EntropyBranchGovernor::ProjectedWorkerFits(29,14) and not EntropyBranchGovernor::ProjectedWorkerFits(29,15)"
                    " and EntropyBranchGovernor::ProjectedCollectorFits(5,10) and not EntropyBranchGovernor::ProjectedCollectorFits(5,11)"
                    " and EntropyBranchGovernor::DirectFamilyCheaper(true,true,86,4) and not EntropyBranchGovernor::DirectFamilyCheaper(true,false,0,0)"
                    " and not EntropyBranchGovernor::DirectFamilyCheaper(true,true,336,4)")
     "EntropyBranchGovernor")
   (study 'nested-stores
     "Probabilistic programming using first-class stores and first-class continuations"
     "https://homes.luddy.indiana.edu/ccshan/rational/hansei.pdf"
     "Does forcing a branch-local lazy value after nested resume preserve sibling observations?"
     "Lean covers COW write isolation. Quint checks nested multi-shot checkpoints."
     "Extend both to force-before-fork versus force-after-fork with memoized values and branch-local effects."
     (obligation "NestedStoreIsolation" "SiblingPreserved")
     (proof "ContinuationTreeContract/MergeKeyAndPlasSchedulingSafety" "cow_write_isolation_safety")
     (rollback "execution_checkpoint" "nestedMultiShotRefinementTest")
     "ContinuationPaperObligations" "ContinuationPaperObligations::SiblingPreserved(3,3) and not ContinuationPaperObligations::SiblingPreserved(3,4)")
   (study 'multi-resumption-state
     "Multiple Resumptions and Local Mutable State, Directly"
     "https://icfp25.sigplan.org/details/icfp-2025-papers/25/Multiple-Resumptions-and-Local-Mutable-State-Directly"
     "When can an exclusive one-shot stack move and when must a repeated resumption isolate mutable locals?"
     "Lean covers authority after promotion. Quint checks one-shot owner handoff."
     "Prove mutable-local isolation on repeated resumes and price each stack transfer or copy."
     (obligation "LocalStateResumption" "MayMoveStack")
     (proof "GambitActorHandoff" "promoted_replay_has_no_branch_authority")
     (rollback "clause_checkpoint_handoff" "handoffSafetyTest")
     "ContinuationPaperObligations" "ContinuationPaperObligations::MayMoveStack(true,false) and not ContinuationPaperObligations::MayMoveStack(true,true)")
   (study 'smc-steering
     "Syntactic and Semantic Control of Large Language Models via Sequential Monte Carlo"
     "https://proceedings.iclr.cc/paper_files/paper/2025/hash/a2d537e69a6c6638a3630eef835f07de-Abstract-Conference.html"
     "Does particle resampling preserve the target weights and the ancestry of each restored RNG stream?"
     "Lean covers the mass interval for a single draw. Quint checks a single sampled word."
     "Model a weighted population and prove expected offspring counts and ancestor-conditioned transitions."
     (obligation "WeightedParticleResampling" "CorrectExpectedCount")
     (proof "BranchSampling" "mass_interval")
     (device "branch_sampling" "sampledWordLawTest")
     "ContinuationPaperObligations" "ContinuationPaperObligations::CorrectExpectedCount(2,1,4,1,2) and not ContinuationPaperObligations::CorrectExpectedCount(2,1,4,1,1)")
   (study 'arbor-kv
     "ArborKV: Structure-Aware KV Cache Management for Scaling Tree-based LLM Reasoning"
     "https://proceedings.mlr.press/v306/chen26cd.html"
     "Which shared tree pages may be evicted while all live prefixes remain exactly reconstructible?"
     "Lean identifies necessary ticket-page incidence. Quint retires individual tickets and checks budget choices."
     "Prove reconstruction after eviction under a declared numeric contract and account for reload work."
     (obligation "RecoverableTreeEviction" "MayRecycle")
     (proof "UnorderedGraphKV" "minimal_incidence")
     (rollback "unordered_graph_kv" "independentReleaseTest" "budgetsTest")
     "ContinuationPaperObligations" "ContinuationPaperObligations::MayRecycle(0,0,true,true) and not ContinuationPaperObligations::MayRecycle(0,1,true,true)")
   (study 'sequential-vs-parallel
     "To Backtrack or Not to Backtrack: When Sequential Search Limits Model Reasoning"
     "https://arxiv.org/abs/2504.07052"
     "When does serial backtracking beat breadth under matched information, validation and work?"
     "Lean attains the value of a narrower online scheduling game. Quint checks its minimax budget decisions."
     "Add backtrack depth and sibling correlation to a common task model and compare both fully costed policies."
     (obligation "MatchedSearchPolicies" "Comparable")
     (proof "OnlineContinuationSchedule" "value_attained")
     (rollback "online_continuation_schedule" "minimaxTest")
     "ContinuationPaperObligations" "ContinuationPaperObligations::Comparable(12,12,true) and not ContinuationPaperObligations::Comparable(12,13,true)")
   (study 'cypress
     "Task-Based Tensor Computations on Modern GPUs"
     "https://arxiv.org/abs/2504.07004"
     "Which tile-task dependencies can static lowering discharge while preserving the next host decision?"
     "Lean refines a packed causal chunk. Quint varies physical update order and aliasing."
     "Prove dependency and synchronization insertion across adjacent lowered tasks and a capture boundary."
     (contract "kernel/tile-pipeline/capture-replay" "calc def CanReplay")
     (proof "CausalChunk" "packed_refines")
     (device "causal_chunk" "mixedChunkOrdersTest")
     "CaptureReplay" #f)
   (study 'legion
     "Legion: Expressing Locality and Independence with Logical Regions"
     "https://cs.stanford.edu/~sjt/pubs/sc12.pdf"
     "When do logical region privileges suffice to run two tasks concurrently over mapped physical pages?"
     "Lean and Quint cover logical-to-physical isolation of paged KV writes and reads."
     "Extend the isolation argument to overlapping region privileges, reductions and cancelled writers."
     (contract "kernel/tile-pipeline/causal-chunk" "calc def SafeWriterAtRead")
     (proof "CausalChunk" "paged_cell")
     (device "causal_chunk" "physicalIsolationTest")
     "CausalChunkLowering" #f)
   (study 'regent
     "Regent: A High-Productivity Programming Language for HPC with Logical Regions"
     "https://cs.stanford.edu/~sjt/pubs/sc15.pdf"
     "Which runtime alias checks can a region-privilege proof discharge before submission?"
     "Lean covers a qualified plan partition. Quint checks physical isolation at a causal chunk."
     "Relate static privilege inference to the runtime guard it replaces, including writes through aliases."
     (contract "kernel/tile-pipeline/causal-chunk" "calc def LayerReadyForQueries")
     (proof "EngineRefinement" "admits_partition_iff")
     (device "causal_chunk" "physicalIsolationTest")
     "CausalChunkLowering" #f)
   (study 'exo2
     "Exo 2: Growing a Scheduling Language"
     "https://arxiv.org/abs/2411.07211"
     "Can independently admitted scheduling transforms compose across named recovery points?"
     "Lean composes covered regions. Quint tests target and recovery boundaries on finite plans."
     "Track transformed cut identity through two rewrites and prove effect and numeric preservation."
     (contract "compiler/extension-registry/region-selection" "calc def CoversPartition")
     (proof "EngineRefinement" "covered_graph_refines")
     (rollback "execution_checkpoint" "targetAndBoundaryTest")
     "RegionSelection" #f)
   (study 'terra
     "Terra: A Multi-Stage Language for High-Performance Computing"
     "https://terralang.org/pldi071-devito.pdf"
     "Which generator inputs may be baked into a device recipe that a new process can safely bind?"
     "Lean identifies the exact rebind set. Quint varies binding identities across processes."
     "Prove a staged generator emits the qualified recipe across parameter changes."
     (contract "kernel/tile-pipeline/capture-replay" "calc def CanReplay")
     (proof "NativePlanHandoff" "exact_rebind")
     (rollback "native_plan_handoff" "bindingMatrixTest")
     "CaptureReplay" #f)
   (study 'delimited-control
     "A Monadic Framework for Delimited Continuations"
     "https://www.microsoft.com/en-us/research/publication/a-monadic-framework-for-delimited-continuations/"
     "Which prompt and dynamic environment does repeated delimited resumption reinstate?"
     "Lean checks barrier rejection before one-shot consumption. Quint checks nested multi-shot checkpoints."
     "Relate nested distinct prompts and composition to an explicit operational semantics."
     (contract "runtime/continuation/resumption" "calc def PrevalidatedOneShotMayJump")
     (proof "GambitActorHandoff" "prevalidated_barrier_reject_preserves_wait_cell")
     (rollback "execution_checkpoint" "nestedMultiShotRefinementTest")
     "ClauseResumption" #f)
   (study 'effect-handlers
     "Handlers of Algebraic Effects"
     "https://www.pure.ed.ac.uk/ws/portalfiles/portal/17909848/Plotkin_Pretnar_2009_Handlers_of_Algebraic_Effects.pdf"
     "Across handler unwinding and resumption, when may a claimed branch publish an external effect?"
     "Lean covers abort after claim. Quint checks rejected handoff edges."
     "Prove handler composition respects the committed-effect horizon and qualified receipts."
     (contract "runtime/continuation/resumption" "calc def CanAdoptAfterResume")
     (proof "GambitActorHandoff" "abort_after_claim_cannot_adopt_or_retry")
     (rollback "clause_checkpoint_handoff" "rejectedEdgesTest")
     "ClauseResumption" #f)
   (study 'tilelang
     "TileLang: A Composable Tiled Programming Model for AI Systems"
     "https://arxiv.org/abs/2504.17577"
     "Does a composed tile layout and pipeline preserve the admitted operand image at a recoverable cut?"
     "Lean proves a phase reads serial words. Quint checks the tiled physical read oracle."
     "Compose layout, tiling and pipeline rewrites while preserving effects and the numeric contract."
     (contract "kernel/tile-pipeline/flash-row-packing" "calc def HoldsFlashTiles")
     (proof "FlashTileVersions" "phase_reads_serial")
     (device "flash_tile_versions" "tilePhysicalOracleTest")
     "FlashRowPacking" #f)
   (study 'mlir
     "MLIR: Scaling Compiler Infrastructure for Domain Specific Computation"
     "https://research.google/pubs/mlir-scaling-compiler-infrastructure-for-domain-specific-computation/"
     "Can every lowering preserve source effects, execution cuts and device qualification through to the selected plan?"
     "Lean covers an admitted source adapter and region composition. Quint checks finite source and target bindings."
     "Connect each actual intermediate lowering to its semantic refinement law."
     (contract "compiler/graph-ir/inference-region" "calc def SourceLoweringChecked")
     (proof "EngineRefinement" "admitted_source_graph")
     (rollback "execution_checkpoint" "modelBindingTest")
     "InferenceRegion" #f)
   (study 'sglang
     "SGLang: Efficient Execution of Structured Language Model Programs"
     "https://arxiv.org/abs/2312.07104"
     "Which shared-prefix resources may fork/join release when a sibling is cancelled or a program revision arrives?"
     "Lean proves guarded radix release preserves peer pins. Quint exercises cancellation with a shared prefix."
     "Relate program-level fork/join across a revision to the retained prefix, output and tool receipts."
     (contract "compiler/ascent-scheduler/graph-kv-cache" "calc def MayRetainStateRegion")
     (proof "TreeCancelRadixRefinement" "guarded_radix_release_preserves_invariants")
     (model "continuation-kv-lifecycle/tree_cancel_radix_release" "concurrentSharedPrefixGuardTest")
     "GraphKvCachePolicy" #f)))

(def (lookup-idea id)
  (or (find (lambda (idea) (eq? id (.@ idea id))) ideas)
      (error "Unknown research idea" id)))

(def (verify-reference id ref)
  (def path (.@ ref path))
  (unless (file-exists? path) (error "Missing research reference" id path))
  (def source (call-with-input-file path (lambda (p) (read-line p #f))))
  (def lines (if (string? source) (map string-trim (string-split source #\newline)) []))
  (for-each (lambda (decl)
              (unless (ormap (lambda (line)
                               (or (equal? line decl)
                                   (ormap (lambda (end) (string-prefix? (string-append decl end) line))
                                          [" " "\t" ":"])))
                             lines)
                (error "Missing research declaration" id path decl)))
            (.@ ref declarations)))

(def (verify-idea id)
  (def item (lookup-idea id))
  (for-each (lambda (ref)
              (if (list? ref)
                (for-each (lambda (r) (verify-reference id r)) ref)
                (verify-reference id ref)))
            [(.@ item sysml) (.@ item lean) (.@ item quint)])
  (let loop ((stages (.@ item milestones)) (allowed '(modeled formally-verified implemented)) (status 'proposed))
    (if (null? stages) status
      (let (step (car stages))
        (unless (and (pair? allowed) (eq? (.@ step stage) (car allowed)))
          (error "Research milestone out of order" id (.@ step stage) status))
        (when (or (null? (.@ step artifacts)) (null? (.@ step checks)))
          (error "Research milestone requires sources and a check" id (.@ step stage)))
        (for-each (lambda (path) (unless (file-exists? path) (error "Missing research artifact" id path)))
                  (.@ step artifacts))
        (for-each
         (lambda (check)
           (def argv (.@ check argv))
           (def output (run-process argv))
           (for-each (lambda (marker)
                       (unless (string-contains output marker)
                         (error "Research check did not exercise the registered evidence" id argv marker output)))
                     (.@ check markers)))
         (.@ step checks))
        (loop (cdr stages) (cdr allowed) (.@ step stage))))))

(def (show-reference out label ref)
  (display "\n  " out) (display label out) (display "  " out)
  (display (.@ ref path) out) (display "  " out) (write (.@ ref declarations) out))
(def (show-study out item)
  (display (.@ item id) out) (display " | " out) (display (.@ item title) out)
  (display "\n  Registered stages  " out)
  (write (cons 'proposed (map (lambda (s) (.@ s stage)) (.@ item milestones))) out)
  (display "\n  Source  " out) (display (.@ item source) out)
  (display "\n  Claim   " out) (display (.@ item claim) out)
  (show-reference out "SysML" (.@ item sysml))
  (if (list? (.@ item lean))
    (for-each (lambda (r) (show-reference out "Lean " r)) (.@ item lean))
    (show-reference out "Lean " (.@ item lean)))
  (if (list? (.@ item quint))
    (for-each (lambda (r) (show-reference out "Quint" r)) (.@ item quint))
    (show-reference out "Quint" (.@ item quint)))
  (display "\n  Evidence scope  " out) (display (.@ item coverage) out)
  (display "\n  Next  " out) (display (.@ item next) out) (newline out))
(def (paper-report selection)
  (call-with-output-string
   (lambda (out)
     (if (equal? selection "")
       (for-each (lambda (item) (show-study out item)) ideas)
       (let* ((key (string->symbol selection)) (status (verify-idea key)))
         (display selection out) (display " " out) (display status out) (newline out)
         (show-study out (lookup-idea key)))))))
