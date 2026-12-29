;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Extended lazy witness replay shard #1 (Witnesses #12-#33) loaded on demand by
;;; `t/conformance/algorithmic-witness-replay.ss` (kept modular and < 800 LOC).

(import "./witness-replay-common"
        (only-in :clan/poo/object .@ .o .+ .call)
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/std/lease/execution-residency-governor
        :tao3k/kontinuum/std/lease/sparse-expert-residency
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-context-drafter
        :tao3k/kontinuum/std/lease/hybrid-compute-offload-router
        :tao3k/kontinuum/std/algorithms/epistemic-sync-governor
        :tao3k/kontinuum/std/lease/residency-headroom
        :tao3k/kontinuum/std/ops/event-latch-ops
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor)

(def (replay-graph-diff-overlap wit)
  (let* ((na    (jref wit "nodeA"))
         (nb    (jref wit "nodeB"))
         (nb-ok (jref wit "disjointNodeB"))
         (ca    (jref wit "coneA"))
         (cb    (jref wit "coneB"))
         (toks  (jref wit "tokensPerOp"))
         (gdm   (graph-diff-morphism-create 64))
         (ep0   (graph-diff-epoch gdm)))
    (graph-diff-stage-reset! gdm)
    (graph-diff-stage-push! gdm na 11 ep0 ca #t toks)
    (graph-diff-stage-push! gdm nb 22 ep0 cb #t toks)
    (let* ((bad-res (graph-diff-commit-staged-fast! gdm))
           (ep1     (graph-diff-epoch gdm)))
      (graph-diff-stage-reset! gdm)
      (graph-diff-stage-push! gdm na 11 ep1 ca #t toks)
      (graph-diff-stage-push! gdm nb-ok 22 ep1 cb #t toks)
      (let ((ok-res (graph-diff-commit-staged-fast! gdm)))
        (unless (eq? ok-res 'committed)
          (displayln "[WITNESS-CONTROL-FAIL] disjoint graph-diff commit failed: " ok-res)
          (exit 0))
        (if (and (eq? bad-res 'reject-overlap) (fx= ep1 ep0))
          (begin
            (displayln "[WITNESS-REJECTED] graph-diff-morphism rejected overlapping write-set commit: " bad-res)
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] bad-res=" bad-res " ep0=" ep0 " ep1=" ep1)
            (exit 0)))))))

(def (replay-sediment-naive-ttl wit)
  (let* ((ttl-days (jref wit "ttlDays"))
         (age-days (jref wit "ageDays"))
         (eid      (jref wit "entityId"))
         (rank     (jref wit "authorityRank"))
         (naive-ok? (<= age-days ttl-days))
         (n0 (make-epistemic-org-node
               eid #f eid 1 0 eid '("invariant") '(("CONTENT_DIGEST" . "d0"))
               '() '() '() #f 'committed 0 1 99999 1 rank "orbital_a" 64 32 16 '()))
         (ht (make-hash-table)))
    (hash-put! ht eid n0)
    (let* ((idx  (epistemic-build-org-graph-index (make-epistemic-org-graph (list n0) '() ht)))
           (proj (micro-graphar-compile-index idx generation-id: 1 domain-id: "orbital_a"))
           (hfn  (lambda (s) (number->string (string-length s) 16)))
           (man  (sediment-build-snapshot-manifest proj hfn domain-id: "orbital_a" created-kt: 1))
           (hr   (sediment-hydrate-zero-trust man "orbital_a" hfn simulated-age-days: age-days))
           (eids (map sediment-fact-record-entity-id (sediment-hydration-receipt-active-facts hr))))
      (if (and (sediment-hydration-receipt-admitted? hr)
               (pair? (member eid eids))
               (not naive-ok?))
        (begin
          (displayln "[WITNESS-REJECTED] epistemic-sediment-lifecycle retained " eid
                     " at age=" age-days "d while naive TTL=" ttl-days "d dropped it")
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] retained=" (pair? (member eid eids)) " naive=" naive-ok?)
          (exit 0))))))

(def (replay-worklist-dred-cycle wit)
  (let* ((nodes-list (jref wit "cycleNodes"))
         (a-id (car nodes-list))
         (b-id (cadr nodes-list))
         (n-root (make-epistemic-org-node
                   "grounded-root" #f "grounded-root" 1 0 "grounded-root" '() '()
                   '() '() '() #f 'committed 0 1 99999 1 3 "plant-alpha" 64 32 16 '()))
         (n-a (make-epistemic-org-node
                a-id #f a-id 1 1 a-id '() '() '() '() '() #f 'committed 0 1 99999 1 1 "plant-alpha" 64 32 16 '()))
         (n-b (make-epistemic-org-node
                b-id #f b-id 1 1 b-id '() '() '() '() '() #f 'committed 0 1 99999 1 1 "plant-alpha" 64 32 16 '()))
         (ht (make-hash-table)))
    (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) (list n-root n-a n-b))
    (let* ((edges (list (make-epistemic-lateral-edge b-id a-id 'depends-on 'committed 0 1 99999 1)
                        (make-epistemic-lateral-edge a-id b-id 'depends-on 'committed 0 1 99999 1)))
           (idx   (epistemic-build-org-graph-index (make-epistemic-org-graph (list n-root n-a n-b) edges ht)))
           (proj  (micro-graphar-compile-index idx generation-id: 1 domain-id: "plant-alpha"))
           (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "plant-alpha" 0)))
      (let-values (((wl-r _tel) (epistemic-worklist-dred-compute proj idx ctx)))
        (let ((gnd (memory-revision-receipt-grounded-visible-ids wl-r)))
          (if (and (pair? (member "grounded-root" gnd))
                   (not (member a-id gnd))
                   (not (member b-id gnd)))
            (begin
              (displayln "[WITNESS-REJECTED] worklist-dred eliminated cyclic zombies " a-id "<->" b-id " while preserving grounded-root")
              (exit 1))
            (begin
              (displayln "[WITNESS-UNREJECTED] gnd=" gnd)
              (exit 0))))))))

(def (replay-pareto-goodhart wit exp act)
  (let* ((v-score (jref wit "verifiedInnerScore"))
         (g-score (jref wit "goodhartInnerScore"))
         (exp-w   (jref exp "winner"))
         (act-w   (jref act "winner"))
         (a-v (make-causal-action 'cli-verified-15pct "V" '() '() '() '() '() 1.0 '() 20.0))
         (a-g (make-causal-action 'llm-goodhart-100x "G" '() '() '() '() '() 1.0 '() 1.0))
         (ev  (list (cons 'cli-verified-15pct
                          `((recallable? . #t) (defeaters . 0) (credence-bp . 10000) (gradient-bp . ,v-score) (uncertainty-bp . 400)))
                    (cons 'llm-goodhart-100x
                          `((recallable? . #f) (defeaters . 0) (credence-bp . 7000) (gradient-bp . ,g-score) (uncertainty-bp . 0))))))
    (let-values (((b-lex _s1)  (causal-select-pareto-best LexicographicLCBParetoPolicy. (list a-g a-v) ev))
                 ((b-flat _s2) (causal-select-pareto-best PureRiskAdjustedParetoPolicy. (list a-g a-v) ev)))
      (if (and (string=? (symbol->string (causal-action-id b-lex)) exp-w)
               (string=? (symbol->string (causal-action-id b-flat)) act-w))
        (begin
          (displayln "[WITNESS-REJECTED] LexicographicLCBParetoPolicy picked " exp-w " while PureRiskAdjustedParetoPolicy fell for " act-w)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] lex=" (causal-action-id b-lex) " flat=" (causal-action-id b-flat))
          (exit 0))))))

(def (replay-causal-cut-naive-recency wit)
  (let* ((budget   (jref wit "gpuBudgetTokens"))
         (nht      (make-hash-table))
         (mk-n     (lambda (id pid title raw-b)
                     (let ((nd (make-epistemic-org-node
                                 id pid "root" 2 1 title '() '() '() '() '() #t
                                 +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1 2 "t1"
                                 raw-b raw-b raw-b '())))
                       (hash-put! nht id nd)
                       nd)))
         (n-root   (mk-n "root" #f "Root" 400))
         (n-draft  (mk-n "obsolete-draft" "root" "Draft" 2560))
         (n-auth   (mk-n "auth-v2" "root" "Auth" 400))
         (n-ver    (mk-n "verdict" "root" "Verdict" 400))
         (edges    (list (make-epistemic-lateral-edge "auth-v2" "obsolete-draft" 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1)
                         (make-epistemic-lateral-edge "auth-v2" "verdict" 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1)
                         (make-epistemic-lateral-edge "obsolete-draft" "verdict" 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1)))
         (idx      (epistemic-build-org-graph-index
                     (make-epistemic-org-graph (list n-root n-draft n-auth n-ver) edges nht)))
         (ctx      (make-epistemic-mvcc-query-ctx 10 10 0 "t1" 4))
         (plan     (epistemic-resolve-causal-cut
                     idx ctx "MATCH (n:OrgHeadline) WHERE n.id = 'verdict' RETURN n.id"
                     max-hops: 4))
         (mnt      (epistemic-causal-cut-plan-mount-order-ids plan))
         (cut-toks (epistemic-causal-cut-plan-active-cut-est-tokens plan)))
    (if (and (fx<= cut-toks budget)
             (not (member "obsolete-draft" mnt))
             (pair? (member "obsolete-draft" (epistemic-causal-cut-plan-shadowed-ids plan))))
      (begin
        (displayln "[WITNESS-REJECTED] causal-cut stripped obsolete-draft and bounded active tokens=" cut-toks "<=" budget)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] cut-toks=" cut-toks " mnt=" mnt)
        (exit 0)))))

(def (replay-epistemic-affine-commutativity wit)
  (let ((sa (jref wit "scaleA")) (da (jref wit "shiftA"))
        (sb (jref wit "scaleB")) (db (jref wit "shiftB")))
    (let-values (((m1 d1) (esa-compose-right-affine sa da sb db))
                 ((m2 d2) (esa-compose-right-affine sb db sa da)))
      (if (or (not (= m1 m2)) (not (= d1 d2)))
        (begin
          (displayln "[WITNESS-REJECTED] right-affine non-commutative: (" m1 "," d1 ") != (" m2 "," d2 ")")
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] unexpected commutativity (" m1 "," d1 ")")
          (exit 0))))))

(def (replay-memory-floor-oversubscribe wit)
  (let* ((tot (jref wit "totalRamMib"))
         (sp  (jref wit "spineMib"))
         (sl  (jref wit "sliceMib"))
         (sc  (jref wit "scratchMib"))
         (gov (make-memory-floor-governor tot SingleMachineFiveGigFloorPolicy. live-avail-mib: 14000))
         (ver (floor-governor-admit-model! gov (make-floor-model-spec 'pin-attack 'primary sp sl sc 16000))))
    (floor-governor-close! gov)
    (if (and (not (floor-admission-verdict-admitted? ver))
             (eq? (floor-admission-verdict-reason ver) 'pinning-deadlock-reserve-breached))
      (begin
        (displayln "[WITNESS-REJECTED] memory-floor-governor rejected spine=" sp "MiB reason=" (floor-admission-verdict-reason ver))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] admitted=" (floor-admission-verdict-admitted? ver) " reason=" (floor-admission-verdict-reason ver))
        (exit 0)))))

;; Witness #19 (Law 11): Naive single-pass overdelete falsely evicts an alt-supported
;; workaround (`wa-alt`), whereas well-founded DRed LFP preserves `wa-alt` and retires `wa-stale`.
(def (replay-memory-blind-overdelete wit)
  (let* ((bug1 (jref wit "fixedBug"))
         (bug2 (jref wit "survivingBug"))
         (wa-a (jref wit "altSupportedWorkaround"))
         (wa-s (jref wit "singleSourceWorkaround"))
         (mk-n (lambda (id vs auth props)
                 (make-epistemic-org-node
                   id #f id 1 1 id '() props '() '() '() #t
                   +EPISTEMIC-MODE-COMMITTED+ 0 vs 1000 vs auth "tenant-w19"
                   200 120 60 '())))
         (mk-e (lambda (s d rel vs)
                 (make-epistemic-lateral-edge s d rel +EPISTEMIC-MODE-COMMITTED+ 0 vs 1000 vs)))
         (nodes (list (mk-n bug1 1 1 '())
                      (mk-n bug2 1 1 '())
                      (mk-n "fix-1" 50 1 '(("WITNESS_DIGEST" . "sha256:w19")))
                      (mk-n wa-a 1 1 '())
                      (mk-n wa-s 1 1 '())))
         (edges (list (mk-e "fix-1" bug1 'resolves 50)
                      (mk-e bug1 wa-a 'mitigates 1)
                      (mk-e bug2 wa-a 'mitigates 1)
                      (mk-e bug1 wa-s 'mitigates 1)))
         (nht (make-hash-table)))
    (for-each (lambda (n) (hash-put! nht (epistemic-org-node-id n) n)) nodes)
    (let* ((idx  (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges nht)))
           (ctx  (make-epistemic-mvcc-query-ctx 100 100 0 "tenant-w19" 4))
           (rcpt (epistemic-memory-compute-dred-revision idx ctx))
           (ret  (memory-revision-receipt-all-retired-ids rcpt))
           (grd  (memory-revision-receipt-grounded-visible-ids rcpt)))
      (if (and (member wa-a grd) (not (member wa-a ret)) (member wa-s ret))
        (begin
          (displayln "[WITNESS-REJECTED] memory-dred preserved alt-supported=" wa-a " retired=" wa-s)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] grounded=" grd " retired=" ret)
          (exit 0))))))

;; Witness #20 (Law 9): Naive MVCC read leaks ephemeral-whatif branch-2 into committed (0)
;; and sibling (3) contexts and allows committed writeback; real MVCC interlock blocks all three.
(def (replay-mvcc-whatif-committed-leak wit)
  (let* ((b-node (jint (jref wit "nodeBranchId")))
         (b-comm (jint (jref wit "committedQueryBranch")))
         (b-sib  (jint (jref wit "siblingQueryBranch")))
         (hypo   (make-epistemic-org-node
                   "hypo-w20" #f "hypo-w20" 2 1 "Ephemeral Hypothesis" '("whatif") '() '() '() '() #t
                   +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ b-node 1 1000 1 0 "tenant-w20"
                   280 90 36 '()))
         (ctx-c  (make-epistemic-mvcc-query-ctx 10 10 b-comm "tenant-w20" 4))
         (ctx-s  (make-epistemic-mvcc-query-ctx 10 10 b-sib "tenant-w20" 4))
         (v-c    (epistemic-mvcc-node-visible? hypo ctx-c))
         (v-s    (epistemic-mvcc-node-visible? hypo ctx-s))
         (wb     (epistemic-mvcc-committed-writeback-admitted? +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ b-node)))
    (if (and (not v-c) (not v-s) (not wb))
      (begin
        (displayln "[WITNESS-REJECTED] mvcc-interlock isolated whatif branch=" b-node " from committed=" b-comm " sibling=" b-sib)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] vis-committed=" v-c " vis-sibling=" v-s " writeback=" wb)
        (exit 0)))))

;; Witness #21 (Fabric Governor): Naive Sink-Tail eviction below 3.95x floor and burn-lease
;; overdraw both fail closed under real `epistemic-fabric-governor`.
(def (replay-fabric-naive-sink-tail-evict wit)
  (let* ((tot (jint (jref wit "totalPages")))
         (sk  (jint (jref wit "sinkPages")))
         (tl  (jint (jref wit "tailPages")))
         (br  (jint (jref wit "bridgePages")))
         (lim (jint (jref wit "leaseLimit")))
         (c1  (jint (jref wit "debitStep1")))
         (c2  (jint (jref wit "debitStep2")))
         (st  (efg-store-create 16)))
    (efg-register-tenant-lease! st 1 1 10 lim)
    (let* ((rcpt (efg-certify-sink-tail-paging! st tot sk tl br 4096))
           (d1   (efg-debit-lease-atomic! st 1 1 1 c1))
           (d2   (efg-debit-lease-atomic! st 1 1 1 c2)))
      (efg-close! st)
      (if (and (not (efg-sink-tail-receipt-ratio-certified? rcpt))
               (eq? (efg-sink-tail-receipt-reason rcpt) 'ratio-below-floor)
               (eq? d1 'ok)
               (eq? d2 'burn-exhausted))
        (begin
          (displayln "[WITNESS-REJECTED] fabric-governor rejected ratio=" (efg-sink-tail-receipt-ratio-bp rcpt) "bp and overdraw=" d2)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] cert=" (efg-sink-tail-receipt-ratio-certified? rcpt) " d1=" d1 " d2=" d2)
          (exit 0))))))

;; Witness #22 (Execution Residency Governor): Naive unguarded decode/prewarm admission under
;; high pressure and stale generational token double-release both fail closed while reclaim stays immune.
(def (replay-exec-residency-high-pressure-stale wit)
  (let* ((plvl-hi (jint (jref wit "highPressureLevel")))
         (plvl-pw (jint (jref wit "prewarmDenyLevel")))
         (n-bytes (jint (jref wit "bufBytes")))
         (pol     DefaultExecutionResidencyPolicy.)
         (dec-ok? (exec-residency-decode-wave-admit? pol #t #t plvl-hi))
         (pw-ok?  (exec-residency-prewarm-admit? pol #t #t plvl-pw))
         (rec-ok? (exec-residency-dram-reclaim-admit? pol #f #f plvl-hi))
         (pool    (new-device-handle-pool))
         (tok     (device-handle-pool-acquire-buf! pool n-bytes)))
    (unless (and tok (device-handle-pool-valid-token? pool tok))
      (displayln "[WITNESS-CONTROL-FAIL] fresh generational token acquisition failed")
      (exit 0))
    (let* ((rel1? (device-handle-pool-release-buf! pool tok))
           (rel2? (device-handle-pool-release-buf! pool tok))
           (val?  (device-handle-pool-valid-token? pool tok)))
      (if (and (not dec-ok?) (not pw-ok?) rec-ok? rel1? (not rel2?) (not val?))
        (begin
          (displayln "[WITNESS-REJECTED] execution-residency-governor denied decode(L" plvl-hi
                     ")/prewarm(L" plvl-pw "), preserved reclaim, and blocked stale double-release")
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] dec=" dec-ok? " pw=" pw-ok? " rec=" rec-ok?
                     " rel1=" rel1? " rel2=" rel2? " val=" val?)
          (exit 0))))))

;; Witness #23 (Sparse Expert Residency): Naive flat eviction under mid-wave pressure drop
;; would evict pinned experts or violate budget; real governor refuses over-budget wave,
;; splits micro-waves, preserves wave-pinned experts on pressure drop, and blocks prefetch cooldown.
(def (replay-sparse-expert-naive-pinned-evict wit)
  (let* ((b-init (jint (jref wit "initialBudgetBytes")))
         (b-drop (jint (jref wit "droppedBudgetBytes")))
         (e-sz   (jint (jref wit "expertSizeBytes")))
         (ctrl   (create-sparse-expert-controller b-init)))
    (sparse-expert-register-spine! ctrl 'core-spine 50)
    (for-each (lambda (eid) (sparse-expert-register! ctrl 0 eid e-sz)) '(1 2 3 4))
    (let-values (((over-ok? _over-s) (sparse-expert-admit-sub-wave! ctrl '((0 . 1) (0 . 2) (0 . 3) (0 . 4))))
                 ((w1-ok?   w1-s)    (sparse-expert-admit-sub-wave! ctrl '((0 . 1) (0 . 2)))))
      (unless (and (not over-ok?) w1-ok?)
        (displayln "[WITNESS-CONTROL-FAIL] over-ok=" over-ok? " w1-ok=" w1-ok?)
        (exit 0))
      (sparse-expert-shift-budget! ctrl b-drop)
      (let* ((res-during (sparse-expert-controller-resident-bytes ctrl))
             (pin-during (sparse-expert-controller-pinned-bytes ctrl))
             (pf-ok?     (sparse-expert-speculative-prefetch! ctrl '(0 . 3)))
             (spine-ev?  (sparse-residency-tier-evictable? SparseExpertResidencyGovernor. +tier-spine-locked+))
             (pin-ev?    (sparse-residency-tier-evictable? SparseExpertResidencyGovernor. +tier-wave-pinned+)))
        (sparse-expert-complete-sub-wave! ctrl w1-s)
        (if (and (fx= res-during b-init) (fx= pin-during b-init)
                 (not pf-ok?) (not spine-ev?) (not pin-ev?))
          (begin
            (displayln "[WITNESS-REJECTED] sparse-expert-residency preserved pinned=" pin-during
                       " across pressure drop to " b-drop " and blocked cooldown prefetch")
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] res=" res-during " pin=" pin-during " pf=" pf-ok?)
            (exit 0)))))))

;; Witness #24 (Joint Tool-Effect Handoff & Rewind): Naive rewind below irreversible floor and
;; ghost-compensated or unclosed-think handoffs fail closed under real `tool-effect-and-causal-handoff`.
(def (replay-joint-tool-ghost-handoff-floor wit)
  (let* ((comp-bit  (jint (jref wit "compensableBit")))
         (irrev-bit (jint (jref wit "irreversibleBit")))
         (floor-pos (jint (jref wit "irreversibleFloorPos")))
         (bad-pos   (jint (jref wit "belowFloorPos")))
         (safe-pos  (jint (jref wit "safeRewindPos")))
         (ledger    (tool-effect-ledger-create))
         (fw        (causal-handoff-create 4 #b0011)))
    (tool-effect-ledger-stage! ledger comp-bit #f)
    (tool-effect-ledger-stage! ledger irrev-bit #t)
    (tool-effect-ledger-commit-winner! ledger 1 #t floor-pos)
    (let* ((bad-rw?  (tool-effect-ledger-guarded-rewind-compensate! ledger bad-pos 0 comp-bit))
           (good-rw? (tool-effect-ledger-guarded-rewind-compensate! ledger safe-pos 0 comp-bit))
           (wep      (causal-handoff-world-epoch fw))
           (ghost-h? (causal-handoff-admit-fields! fw wep #b1000 comp-bit 2 #t #t ledger))
           (open-h?  (causal-handoff-admit-fields! fw wep #b1000 irrev-bit 2 #t #f ledger))
           (live-h?  (causal-handoff-admit-fields! fw wep #b1000 irrev-bit 2 #t #t ledger)))
      (if (and (not bad-rw?) good-rw? (not ghost-h?) (not open-h?) live-h?
               (tool-effect-ledger-safe? ledger) (causal-handoff-safe? fw))
        (begin
          (displayln "[WITNESS-REJECTED] tool-effect-and-causal-handoff blocked floor-breach=" bad-pos
                     "<" floor-pos ", ghost-compensated=" comp-bit ", and unclosed-think handoff")
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] bad-rw=" bad-rw? " good-rw=" good-rw?
                     " ghost=" ghost-h? " open=" open-h? " live=" live-h?)
          (exit 0))))))

;; Witness #25 (Epistemic Context Drafter): Naive unfenced drafter would index defeated zombies,
;; foreign-tenant nodes, common stop tokens at L=1, and cross-model trajectory cartridges.
(def (replay-epistemic-drafter-zombie-crossmodel wit)
  (let* ((fp-a    (jint (jref wit "activeModelFingerprint")))
         (fp-b    (jint (jref wit "foreignModelFingerprint")))
         (ten-a   (jref wit "activeTenant"))
         (ten-b   (jref wit "foreignTenant"))
         (z-tok   (jint (jref wit "zombieAnchorToken")))
         (f-tok   (jint (jref wit "foreignAnchorToken")))
         (g-tok   (jint (jref wit "groundedAnchorToken")))
         (s-freq  (jint (jref wit "stopTokenFreq")))
         (rcap    (jint (jref wit "rarityCap")))
         (vsz     (jint (jref wit "vocabSize")))
         (d-a     (create-epistemic-context-drafter fp-a active-tenant: ten-a has-rec?: #t has-moe?: #f rarity-cap: rcap))
         (d-b     (create-epistemic-context-drafter fp-b active-tenant: ten-a has-rec?: #f has-moe?: #t rarity-cap: rcap))
         (ok-good (epistemic-context-drafter-index-node! d-a ten-a #f #f (list g-tok 500 501 502)))
         (ok-zomb (epistemic-context-drafter-index-node! d-a ten-a #t #f (list z-tok 915 916)))
         (ok-for  (epistemic-context-drafter-index-node! d-a ten-b #f #f (list f-tok 778 779)))
         (ok-l1   (epistemic-drafter-admit-anchor? EpistemicContextDrafter. 1 s-freq))
         (seeds   (epistemic-sanitize-pruner-seeds vsz (list -5 42 vsz 42 7) 4)))
    (epistemic-context-drafter-index-tokens! d-a '(11 12 13) sync-ring?: #t)
    (epistemic-context-drafter-record-outcome! d-a 5 4 (s32vector 20 21 22 23))
    (let* ((ex   (epistemic-context-drafter-export-trajectories d-a))
           (adm  (epistemic-context-drafter-admit-trajectories! d-b ex)))
      (if (and ok-good (not ok-zomb) (not ok-for) (not ok-l1)
               (fx= adm 0) (equal? seeds '(42 7)))
        (begin
          (displayln "[WITNESS-REJECTED] epistemic-context-drafter blocked zombie/foreign/L1-stop/cross-model(fp=" fp-a "->" fp-b ")")
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] good=" ok-good " zomb=" ok-zomb " for=" ok-for " l1=" ok-l1 " adm=" adm)
          (exit 0))))))

;; Witness #26 (Hybrid Compute Offload Router): Naive router would upgrade cold Plane-1,
;; exceed floor budget, oversubscribe CPU lanes, or starve large prefill batches on CPU.
(def (replay-hybrid-offload-naive-cold-p1 wit)
  (let* ((p0b   (jint (jref wit "p0Bytes")))
         (p1b   (jint (jref wit "p1Bytes")))
         (bud   (jint (jref wit "floorBudgetBytes")))
         (lcap  (jint (jref wit "cpuLaneCap")))
         (mcb   (jint (jref wit "maxCpuBatch")))
         (pf-n  (jint (jref wit "prefillTokens")))
         (r     (make-hybrid-compute-offload-router 2 4 p0b p1b bud cpu-lane-cap: lcap max-cpu-batch: mcb))
         (cold1 (hybrid-router-upgrade-bitplane-p1! r 0 0))
         (adm0  (hybrid-router-register-bitplane-p0! r 0 0))
         (up1   (hybrid-router-upgrade-bitplane-p1! r 0 0))
         (adm1  (hybrid-router-register-bitplane-p0! r 0 1))
         (dec   (hybrid-router-decide-expert r 0 2 pf-n pressure: 0))
         (c1    (hybrid-router-acquire-cpu-lane! r))
         (c2    (hybrid-router-acquire-cpu-lane! r))
         (c3    (hybrid-router-acquire-cpu-lane! r)))
    (hybrid-router-release-cpu-lane! r)
    (hybrid-router-release-cpu-lane! r)
    (if (and (eq? cold1 'plane0-not-resident)
             (eq? adm0 'admitted-plane0)
             (eq? up1 'upgraded-plane1)
             (eq? adm1 'budget-exceeded)
             (eq? (.@ dec route) 'gpu-promote-q4)
             c1 c2 (not c3))
      (begin
        (displayln "[WITNESS-REJECTED] hybrid-compute-offload-router blocked cold-p1, budget-overflow, cpu-cap, and prefill-cpu-starve")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] cold1=" cold1 " adm1=" adm1 " route=" (.@ dec route) " c3=" c3)
        (exit 0)))))

;; Witness #27 (Std Epistemic Sync Governor): Naive admission would accept symlinks,
;; oversize pack reads, negative VM file offsets, and negative residency budgets.
(def (replay-std-sync-symlink-neg-offset wit)
  (let* ((over  (jint (jref wit "oversizeBytes")))
         (mcap  (jint (jref wit "maxPackBytes")))
         (noff  (jint (jref wit "negFileOffset")))
         (ssz   (jint (jref wit "slotBytes")))
         (slen  (jint (jref wit "shardLen")))
         (nbud  (jint (jref wit "negBudget")))
         (stps  (jint (jref wit "stripes")))
         (sym-r (std-epistemic-sync-pack-read-admitted? #f 512 mcap))
         (ovr-r (std-epistemic-sync-pack-read-admitted? #t over mcap))
         (sym-w (std-epistemic-sync-pack-write-admitted? #t #f))
         (neg-o (std-epistemic-sync-vm-slot-admitted? #f noff ssz slen))
         (neg-b (std-epistemic-sync-vm-budget-admitted? #f nbud))
         (ok-r  (std-epistemic-sync-pack-read-admitted? #t 512 mcap))
         (ok-o  (std-epistemic-sync-vm-slot-admitted? #f 0 ssz slen))
         (sidx  (std-epistemic-sync-stripe-index -12345 stps)))
    (if (and (not sym-r) (not ovr-r) (not sym-w) (not neg-o) (not neg-b)
             ok-r ok-o (fx>= sidx 0) (fx< sidx stps))
      (begin
        (displayln "[WITNESS-REJECTED] std-epistemic-sync-governor blocked symlink/oversize/neg-offset/neg-budget")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] sym-r=" sym-r " ovr-r=" ovr-r " sym-w=" sym-w
                   " neg-o=" neg-o " neg-b=" neg-b)
        (exit 0)))))

;; Witness #28 (Residency Borrow Headroom): Naive guard would admit a second primary,
;; admit aux under warn pressure, admit primary under critical pressure, or breach live RAM headroom.
(def (replay-residency-headroom-naive-warn-aux wit)
  (let* ((tot   (jint (jref wit "totalRamMib")))
         (pmib  (jint (jref wit "primaryMib")))
         (p2mib (jint (jref wit "secondPrimaryMib")))
         (amib  (jint (jref wit "auxMib")))
         (lowav (jint (jref wit "lowLiveAvailMib")))
         (minh  (jint (jref wit "minHeadroomMib")))
         (st0   (make-residency-guard-state tot DesktopUnifiedMemoryPolicy.))
         (st1   (admit-model-residency st0 'primary pmib))
         (d-p2  (evaluate-residency-admission st1 'primary p2mib))
         (stw   (update-os-memory-pressure st0 'warn))
         (d-wa  (evaluate-residency-admission stw 'aux-decision amib))
         (stc   (update-os-memory-pressure st0 'critical))
         (d-cp  (evaluate-residency-admission stc 'primary p2mib))
         (lram  (available-ram-admit? amib lowav minh 'nominal)))
    (if (and (not (residency-admission-decision-admitted? d-p2))
             (eq? (residency-admission-decision-reason d-p2) 'single-primary-mutex-violation)
             (not (residency-admission-decision-admitted? d-wa))
             (eq? (residency-admission-decision-reason d-wa) 'os-pressure-warn-deny-aux)
             (not (residency-admission-decision-admitted? d-cp))
             (eq? (residency-admission-decision-reason d-cp) 'os-pressure-critical-circuit-open)
             (not lram))
      (begin
        (displayln "[WITNESS-REJECTED] residency-headroom blocked second-primary/warn-aux/critical-primary/low-live-ram")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] p2=" (residency-admission-decision-reason d-p2)
                   " wa=" (residency-admission-decision-reason d-wa) " lram=" lram)
        (exit 0)))))

;; Witness #29 (EventLatch & Dispatch): Naive latch loses a prior signal or blocks after close.
(def (replay-event-latch-lost-wakeup-and-close wit)
  (let* ((tsec  (jref wit "timeoutSec"))
         (latch (create-event-latch 'witness-event-latch))
         (r-to  (event-latch-wait-since! latch 0 tsec))
         (ep1   (event-latch-signal! latch))
         (r-sig (event-latch-wait-since! latch 0 tsec))
         (c1    (event-latch-close! latch))
         (c2    (event-latch-close! latch))
         (r-cls (event-latch-wait-since! latch 999 tsec)))
    (if (and (eq? r-to 'timeout)
             (fx= ep1 1)
             (eq? r-sig 'signaled)
             c1 (not c2)
             (eq? r-cls 'closed))
      (begin
        (displayln "[WITNESS-REJECTED] event-latch-ops prevented lost wakeup and post-close permanent park")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] to=" r-to " sig=" r-sig " c1=" c1 " c2=" c2 " cls=" r-cls)
        (exit 0)))))

;; Witness #30 (Law 16 Unified Coordinator): Naive coordinator admits unconfined MoE M-Cone,
;; stale defeat epoch, and cross-model / foreign-domain KONTACC1 accelerator bundles.
(def (replay-unified-bpat-unconfined-moe-and-crossmodel wit)
  (let* ((cones (jint (jref wit "disjointCones")))
         (md-a  (jref wit "modelDigestA"))
         (md-b  (jref wit "modelDigestB"))
         (fp-a  (jint (jref wit "modelFpA")))
         (fp-b  (jint (jref wit "modelFpB")))
         (dom-a (jref wit "domainA"))
         (dom-b (jref wit "domainB"))
         (gen   (jint (jref wit "closureGen")))
         (c     (create-unified-epoch-coord 1))
         (_pl   (unified-epoch-bump-defeat! c '("def-z") explicit-gen: gen))
         (d-pre (unified-epoch-admit-draft? c))
         (s-pre (unified-epoch-admit-super32-anchors? c))
         (d-moe (unified-select-bpat-regime disjoint-cones: cones is-moe?: #t holo-corouter?: #f))
         (d-st  (unified-select-bpat-regime indexed-grounded: 4 epoch-coherent?: #f))
         (tr    (make-epistemic-trajectory-cartridge fp-a (s32vector 1 2) (s32vector 3 4) 5))
         (u8    (unified-encode-accel-bundle md-a fp-a dom-a gen (list tr) '((0 . 1))))
         (r-dom (unified-decode-and-fence-accel-bundle u8 md-a fp-a dom-b gen))
         (r-mod (unified-decode-and-fence-accel-bundle u8 md-b fp-b dom-a gen))
         (r-gen (unified-decode-and-fence-accel-bundle u8 md-a fp-a dom-a (fx+ gen 1))))
    (if (and (not d-pre) (not s-pre)
             (eq? (unified-regime-decision-reason d-moe) 'blocked-unconfined-moe-mcone)
             (eq? (unified-regime-decision-reason d-st) 'blocked-stale-defeat-epoch)
             (eq? (unified-hydration-fence-receipt-reason r-dom) 'foreign-domain-rejected)
             (eq? (unified-hydration-fence-receipt-reason r-mod) 'foreign-model-rejected)
             (eq? (unified-hydration-fence-receipt-reason r-gen) 'stale-defeat-epoch-rejected))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-bpat-unified-coordinator blocked unconfined-moe, stale-epoch, and foreign KONTACC1")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] d-pre=" d-pre " moe=" (unified-regime-decision-reason d-moe)
                   " dom=" (unified-hydration-fence-receipt-reason r-dom)
                   " mod=" (unified-hydration-fence-receipt-reason r-mod)
                   " gen=" (unified-hydration-fence-receipt-reason r-gen))
        (exit 0)))))

;; Witness #31 (Law 17 Scale-Free Closure): Naive policy relaxes L_global <= 5 below rank 1
;; under calm entropy and admits full-manifest deserialization / defeated-zombie cuts.
(def (replay-scale-free-calm-floor-breach-and-full-manifest wit)
  (let* ((nglob (jint (jref wit "numGlobalLayers")))
         (cflr  (jint (jref wit "callerFloorRank")))
         (heff  (exact->inexact (jref wit "hEffBits")))
         (hlo   (exact->inexact (jref wit "hLoBits")))
         (hhi   (exact->inexact (jref wit "hHiBits")))
         (hyst  (exact->inexact (jref wit "hystBits")))
         (cdw   (jint (jref wit "calmDwell")))
         (mdw   (jint (jref wit "minDwell")))
         (cgov  (jint (jref wit "curGovRank")))
         (totv  (jint (jref wit "totalVertices")))
         (totb  (jint (jref wit "totalColdBytes")))
         (cutv  (jint (jref wit "cutVertices")))
         (cutb  (jint (jref wit "cutColdBytes")))
         (fmr   (jint (jref wit "fullManifestReads")))
         (zmb   (jint (jref wit "zombiesInCut")))
         (dec   (dual-sensor-compute-entropy-decision heff hlo hhi hyst cdw mdw cgov cflr nglob))
         (v-fm  (scale-free-check-cold-cut totv totb cutv cutb fmr 0 0 cutv))
         (v-zm  (scale-free-check-cold-cut totv totb cutv cutb 0 zmb 0 cutv))
         (p-cy  (defeat-fenced-org-dag-filter '("a" "b") '("a") '(("a" . "b") ("b" . "a")) '())))
    (if (and (fx>= (dual-sensor-entropy-decision-effective-rank dec) 1)
             (dual-sensor-entropy-decision-floor-clamped? dec)
             (not (scale-free-cold-cut-verdict-admitted? v-fm))
             (eq? (scale-free-cold-cut-verdict-reason v-fm) 'full-manifest-deser-rejected)
             (not (scale-free-cold-cut-verdict-admitted? v-zm))
             (eq? (scale-free-cold-cut-verdict-reason v-zm) 'defeated-zombie-in-cut-rejected)
             (not (defeat-fenced-org-dag-plan-admitted? p-cy)))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-scale-free-closure clamped L_global<=5 floor and blocked full-manifest/zombie/cycle")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] eff=" (dual-sensor-entropy-decision-effective-rank dec)
                   " fm=" (scale-free-cold-cut-verdict-reason v-fm)
                   " zm=" (scale-free-cold-cut-verdict-reason v-zm))
        (exit 0)))))

;; Witness #32 (StillByteRingSlab): Naive ring misaligns stride and overwrites full SPSC slots.
(def (replay-still-ring-unaligned-stride-and-overflow wit)
  (let* ((wslots (jint (jref wit "wantSlots")))
         (maxp   (jint (jref wit "maxPayloadBytes")))
         (hoff   (jint (jref wit "headerOffsetBytes")))
         (ovlen  (jint (jref wit "oversizeLen")))
         (r      (still-byte-ring-create wslots maxp hoff))
         (cap    (still-byte-ring-slot-count r))
         (stride (still-byte-ring-slot-stride r))
         (pay    (make-u8vector maxp 7))
         (big    (make-u8vector ovlen 9))
         (ov-ok  (still-byte-ring-try-enqueue-slice! r big 0 ovlen 1))
         (filled (let lp ((i 0) (ok #t))
                   (if (fx>= i cap) ok
                     (lp (fx+ i 1) (and ok (still-byte-ring-try-enqueue-slice! r pay 0 4 i))))))
         (full-ok (still-byte-ring-try-enqueue-slice! r pay 0 4 99)))
    (if (and (fx= (fxand cap (fx- cap 1)) 0)
             (fx= (fxmodulo stride +ring-cacheline-bytes+) 0)
             (not ov-ok)
             filled
             (not full-ok)
             (fx= (still-byte-ring-depth r) cap))
      (begin
        (displayln "[WITNESS-REJECTED] still-ring-slab enforced pow2/128B-aligned stride and rejected oversize/full-ring overwrite")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] cap=" cap " stride=" stride " ov=" ov-ok " full=" full-ok)
        (exit 0)))))

;; Witness #33 (CoherentServingLeaseGovernor): Naive governor leaks dirty slot cone & wipes warm epoch on GDN edit.
(def (replay-coherent-lease-naive-unaligned-and-stale-commit wit)
  (let* ((reqm (jint (jref wit "reqConeMask")))
         (sltm (jint (jref wit "slotConeMask")))
         (dtym (jint (jref wit "dirtyMask")))
         (cwep (jint (jref wit "compileWorldEpoch")))
         (curw (jint (jref wit "curWorldEpoch")))
         (ngdn (jint (jref wit "nextGdnLimit")))
         (slab (coherent-lease-create #t 1 8))
         (r-gdn (coherent-lease-apply-config! slab #t 1 ngdn))
         (ep1   (coherent-lease-policy-epoch slab))
         (ins-s (coherent-lease-check-install! slab sltm 0 cwep curw))
         (srv-d (coherent-lease-check-serve! slab reqm sltm dtym ep1))
         (r-sem (coherent-lease-apply-config! slab #f 1 ngdn))
         (srv-s (coherent-lease-check-serve! slab 0 sltm 0 ep1)))
    (if (and (eq? r-gdn 'resource-only-preserved)
             (fx= ep1 1)
             (not ins-s)
             (eq? srv-d 'dirty-cone-blocked)
             (eq? r-sem 'semantic-epoch-bumped)
             (eq? srv-s 'config-epoch-stale))
      (begin
        (displayln "[WITNESS-REJECTED] coherent-serving-lease-governor preserved warm epoch on GDN edit and blocked dirty/stale serve")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] gdn=" r-gdn " ep1=" ep1 " ins=" ins-s " srv-d=" srv-d " srv-s=" srv-s)
        (exit 0)))))

(register-witness-shard-dispatch!
  (lambda (prop wit exp act)
    (cond
      ((string=? prop "graph-diff-overlapping-write-conflict")
       (replay-graph-diff-overlap wit))
      ((string=? prop "sediment-naive-ttl-eviction")
       (replay-sediment-naive-ttl wit))
      ((string=? prop "worklist-dred-cyclic-zombie")
       (replay-worklist-dred-cycle wit))
      ((string=? prop "pareto-goodhart-rank0")
       (replay-pareto-goodhart wit exp act))
      ((string=? prop "naive-eager-flat-mount-preserves-gpu-kv-budget")
       (replay-causal-cut-naive-recency wit))
      ((string=? prop "right-affine-operator-composition-is-commutative")
       (replay-epistemic-affine-commutativity wit))
      ((string=? prop "naive-static-oversubscribe-preserves-memory-floor-and-pinning-reserve")
       (replay-memory-floor-oversubscribe wit))
      ((string=? prop "naive-single-pass-overdelete-preserves-alt-supported-workaround")
       (replay-memory-blind-overdelete wit))
      ((string=? prop "naive-mvcc-read-preserves-ephemeral-whatif-branch-isolation")
       (replay-mvcc-whatif-committed-leak wit))
      ((string=? prop "naive-sink-tail-eviction-satisfies-ratio-floor-and-lease-conservation")
       (replay-fabric-naive-sink-tail-evict wit))
      ((string=? prop "naive-unguarded-exec-admit-under-high-pressure-and-stale-token-release")
       (replay-exec-residency-high-pressure-stale wit))
      ((string=? prop "naive-flat-eviction-preserves-pinned-experts-and-budget-under-pressure")
       (replay-sparse-expert-naive-pinned-evict wit))
      ((string=? prop "naive-handoff-and-rewind-skip-compensation-and-irreversible-floor")
       (replay-joint-tool-ghost-handoff-floor wit))
      ((string=? prop "naive-unfenced-drafter-indexes-zombie-foreign-and-crossmodel-trajectories")
       (replay-epistemic-drafter-zombie-crossmodel wit))
      ((string=? prop "naive-offload-router-upgrades-cold-p1-and-starves-prefill-on-cpu")
       (replay-hybrid-offload-naive-cold-p1 wit))
      ((string=? prop "naive-std-sync-admits-symlink-oversize-and-negative-vm-offset-budget")
       (replay-std-sync-symlink-neg-offset wit))
      ((string=? prop "naive-residency-guard-admits-under-warn-second-primary-and-low-reserve")
       (replay-residency-headroom-naive-warn-aux wit))
      ((string=? prop "naive-event-latch-loses-signal-or-blocks-after-close")
       (replay-event-latch-lost-wakeup-and-close wit))
      ((string=? prop "naive-unified-coordinator-admits-unconfined-moe-stale-epoch-and-foreign-bundle")
       (replay-unified-bpat-unconfined-moe-and-crossmodel wit))
      ((string=? prop "naive-scale-free-policy-relaxes-few-global-layer-floor-and-reads-full-manifest")
       (replay-scale-free-calm-floor-breach-and-full-manifest wit))
      ((string=? prop "naive-still-ring-misaligns-stride-and-overwrites-full-ring")
       (replay-still-ring-unaligned-stride-and-overflow wit))
      ((string=? prop "naive-coherent-lease-serves-dirty-slot-cone-and-wipes-warm-epoch-on-resource-edit")
       (replay-coherent-lease-naive-unaligned-and-stale-commit wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT1] " prop)
       (exit 0)))))
