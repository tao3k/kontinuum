;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Test Suite for Constitutional Law 9:
;;;   - `reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock.ss`
;;;   - `reasoning/temporal-causality/epistemic-graph-search-index.ss`
;;; Strictly zero runtime/external-library imports.

(import :std/test
        :std/list/list
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index)

(export epistemic-mvcc-sexpr-interlock-pure-pbt-test)

(def (%mk-law9-node id pid sub lv strat title tags mode branch vs ve kt auth tenant raw l2 l1)
  (make-epistemic-org-node
    id pid sub lv strat title tags '() '() '() '() #t
    mode branch vs ve kt auth tenant raw l2 l1 '()))

(def (%build-law9-graph)
  (let* ((nodes
          (list
            (%mk-law9-node "anc-root" #f "anc-root" 1 0 "Charter Anchor" '("anchor")
                           +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 3 "tenant-a" 200 120 50)
            (%mk-law9-node "foc-1" "anc-root" "anc-root" 2 1 "Focal Query Node" '("focal" "critical")
                           +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 2 "tenant-a" 300 150 60)
            (%mk-law9-node "sub-foreign" #f "sub-foreign" 1 1 "Foreign Subtree Root" '("foreign")
                           +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 1 "tenant-a" 500 200 50)
            (%mk-law9-node "wit-contra" "sub-foreign" "sub-foreign" 2 1 "Foreign Lateral Contradiction" '("witness")
                           +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 2 "tenant-a" 400 160 40)
            (%mk-law9-node "sib-cold" "sub-foreign" "sub-foreign" 2 1 "Unrelated Foreign Sibling" '("cold")
                           +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 1 "tenant-a" 900 300 40)
            (%mk-law9-node "hypo-b2" "sub-foreign" "sub-foreign" 2 1 "Ephemeral What-If Branch 2" '("whatif")
                           +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ 2 1 1000 1 0 "tenant-a" 280 90 36)
            (%mk-law9-node "retracted-z" "sub-foreign" "sub-foreign" 2 1 "Retracted Zombie" '("stale")
                           +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 0 1 1000 1 1 "tenant-a" 250 80 30)
            (%mk-law9-node "other-tenant" #f "other-tenant" 1 1 "Other Tenant Node" '("focal")
                           +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 2 "tenant-b" 220 100 40)
            (%mk-law9-node "wave-mid" "anc-root" "anc-root" 2 1 "Wave Mid" '("wave")
                           +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 2 "tenant-a" 180 90 40)
            (%mk-law9-node "wave-end" "anc-root" "anc-root" 2 1 "Wave End" '("wave")
                           +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 2 "tenant-a" 180 90 40)))
         (edges
          (list
            (make-epistemic-lateral-edge "wit-contra" "foc-1" 'contradicts +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1)
            (make-epistemic-lateral-edge "retracted-z" "foc-1" 'contradicts +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 0 1 1000 1)
            (make-epistemic-lateral-edge "hypo-b2" "foc-1" 'supports +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ 2 1 1000 1)
            (make-epistemic-lateral-edge "foc-1" "wave-mid" 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1)
            (make-epistemic-lateral-edge "wave-mid" "wave-end" 'causes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1)))
         (nht (make-hash-table)))
    (for-each (lambda (n) (hash-put! nht (epistemic-org-node-id n) n)) nodes)
    (make-epistemic-org-graph nodes edges nht)))

(def epistemic-mvcc-sexpr-interlock-pure-pbt-test
  (test-suite "Constitutional Law 9 — Pure MVCC S-Expr Lateral Bridge & Graph Index PBT"

    (test-case "1. Tri-modal MVCC visibility, branch isolation, authority override & committed writeback guards"
      (let* ((g   (%build-law9-graph))
             (nht (epistemic-org-graph-nodes-by-id g))
             (hypo (hash-ref nht "hypo-b2"))
             (ret  (hash-ref nht "retracted-z"))
             (oth  (hash-ref nht "other-tenant"))
             (foc  (hash-ref nht "foc-1"))
             (ctx-comm (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
             (ctx-b2   (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-a" 4))
             (ctx-b3   (make-epistemic-mvcc-query-ctx 10 10 3 "tenant-a" 4))
             (ctx-late (make-epistemic-mvcc-query-ctx 2000 10 0 "tenant-a" 4)))
        (check (epistemic-mvcc-node-visible? foc ctx-comm) => #t)
        (check (epistemic-mvcc-node-visible? foc ctx-late) => #f)
        (check (epistemic-mvcc-node-visible? oth ctx-comm) => #f)
        (check (epistemic-mvcc-node-visible? ret ctx-comm) => #f)
        (check (epistemic-mvcc-node-visible? hypo ctx-comm) => #f)
        (check (epistemic-mvcc-node-visible? hypo ctx-b3) => #f)
        (check (epistemic-mvcc-node-visible? hypo ctx-b2) => #t)
        (check (epistemic-mvcc-committed-writeback-admitted? +EPISTEMIC-MODE-COMMITTED+ 0) => #t)
        (check (epistemic-mvcc-committed-writeback-admitted? +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ 2) => #f)
        (check (epistemic-mvcc-committed-writeback-admitted? +EPISTEMIC-MODE-COMMITTED+ 2) => #f)
        (check (epistemic-mvcc-authority-admits-override? 2 0) => #f)
        (check (epistemic-mvcc-authority-admits-override? 1 2) => #t)
        (check (epistemic-rel-requires-verbatim-l3? 'contradicts) => #t)
        (check (epistemic-rel-requires-verbatim-l3? 'supports) => #f)))

    (test-case "2. Surgical lateral bridge lifts critical witness to L3, keeps foreign sibling at L1, excises retracted/whatif"
      (let* ((g    (%build-law9-graph))
             (ctx  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
             (plan (epistemic-plan-surgical-lateral-bridge g ctx '(and (tag "focal") (level >= 2)) max-hops: 2))
             (tiers (epistemic-surgical-bridge-plan-tier-by-id plan)))
        (check (cdr (assoc "anc-root" tiers)) => 'L3)
        (check (cdr (assoc "foc-1" tiers)) => 'L3)
        (check (cdr (assoc "wit-contra" tiers)) => 'L3)
        (check (cdr (assoc "sib-cold" tiers)) => 'L1)
        (check (cdr (assoc "hypo-b2" tiers)) => 'excised)
        (check (cdr (assoc "retracted-z" tiers)) => 'excised)
        (check (<= (epistemic-surgical-bridge-plan-projected-bytes plan)
                   (epistemic-surgical-bridge-plan-raw-bytes plan))
               => #t)
        (check (epistemic-surgical-bridge-plan-whatif-zero-copy-base? plan) => #f)
        (check (epistemic-surgical-bridge-plan-committed-writeback-ok? plan) => #t)
        ;; Under ephemeral what-if branch 2, zero-copy base skip is active and committed writeback is blocked
        (let* ((ctx-b2  (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-a" 4))
               (plan-b2 (epistemic-plan-surgical-lateral-bridge g ctx-b2 '(tag "whatif") max-hops: 2)))
          (check (epistemic-surgical-bridge-plan-whatif-zero-copy-base? plan-b2) => #t)
          (check (epistemic-surgical-bridge-plan-committed-writeback-ok? plan-b2) => #f))
        (let-values (((ok? _st waves)
                      (epistemic-stratify-mcone-antichain-waves g ctx '("foc-1" "wave-mid" "wave-end"))))
          (check ok? => #t)
          (check (length waves) => 3))
        (let ((cone (epistemic-mvcc-unified-dred-cone g '("foc-1"))))
          (check (and (member "wave-mid" cone) #t) => #t)
          (check (and (member "wave-end" cone) #t) => #t))))

    (test-case "3. Graph search index sorted rank algebra, bitemporal range lookup & folded-subtree monoid pruning"
      (let* ((g   (%build-law9-graph))
             (idx (epistemic-build-org-graph-index g))
             (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4)))
        (check (index-sort-dedup-ranks '(5 2 5 1 3 2)) => '(1 2 3 5))
        (check (index-intersect-sorted-ranks '(1 2 4 6) '(2 3 4 7)) => '(2 4))
        (check (index-subtract-sorted-ranks '(1 2 4 6) '(2 6)) => '(1 4))
        (check (index-intersect-many-cardinality-ordered '((1 2 3 4) (2 4) (2 4 5))) => '(2 4))
        (let ((valid-at-10 (epistemic-index-bitemporal-valid-ranks idx 10))
              (valid-at-2000 (epistemic-index-bitemporal-valid-ranks idx 2000)))
          (check (fx> (length valid-at-10) 0) => #t)
          (check valid-at-2000 => '()))
        (let-values (((cands stats)
                      (epistemic-index-prune-folded-subtrees idx '(tag "focal") ctx)))
          (check (fx> (length cands) 0) => #t)
          (check (and (member "foc-1" (index-ranks->ids idx cands)) #t) => #t)
          (check (fx>= (folded-prune-stats-pruned-subtrees stats) 1) => #t))
        ;; What-if branch-2 monoid pruning MUST keep branch-2 subtree and return `hypo-b2`
        (let ((ctx-b2 (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-a" 4)))
          (let-values (((cands-b2 _stats-b2)
                        (epistemic-index-prune-folded-subtrees idx '(tag "whatif") ctx-b2)))
            (check (and (member "hypo-b2" (index-ranks->ids idx cands-b2)) #t) => #t)))))

    (test-case "4. S-expr title-contains, level <= boundary, and exact valid-at start boundary"
      (let* ((g   (%build-law9-graph))
             (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4)))
        ;; Short needle (nl < hl) matches; overlong needle (nl > hl) returns empty
        (check (epistemic-sexpr-select-node-ids '(title-contains "focal query") g ctx) => '("foc-1"))
        (check (epistemic-sexpr-select-node-ids
                 '(title-contains "overlong-needle-strictly-longer-than-any-node-title-in-graph") g ctx)
               => '())
        ;; Level <= 1 includes exact level-1 anchors and excludes level-2 children
        (let ((lv1 (epistemic-sexpr-select-node-ids '(level <= 1) g ctx)))
          (check (and (member "anc-root" lv1) #t) => #t)
          (check (not (member "foc-1" lv1)) => #t))
        ;; Exact inclusive valid-start boundary (valid-at 1) matches; valid-at 0 is empty
        (let ((at1 (epistemic-sexpr-select-node-ids '(valid-at 1) g ctx))
              (at0 (epistemic-sexpr-select-node-ids '(valid-at 0) g ctx)))
          (check (and (member "foc-1" at1) #t) => #t)
          (check at0 => '()))
        ;; Subtree monoid valid-min propagation (child starts earlier than parent) &
        ;; augmented bitemporal prefix-max valid-end early-stop monotonicity
        (let* ((p-nd (%mk-law9-node "parent-late" #f "parent-late" 1 0 "Late Parent" '("p")
                                    +EPISTEMIC-MODE-COMMITTED+ 0 50 80 1 2 "tenant-a" 100 50 20))
               (c-nd (%mk-law9-node "child-early" "parent-late" "parent-late" 2 1 "Early Long Child" '("c")
                                    +EPISTEMIC-MODE-COMMITTED+ 0 10 180 1 2 "tenant-a" 100 50 20))
               (ht   (make-hash-table)))
          (hash-put! ht "parent-late" p-nd)
          (hash-put! ht "child-early" c-nd)
          (let* ((ig   (make-epistemic-org-graph (list p-nd c-nd) '() ht))
                 (idx  (epistemic-build-org-graph-index ig))
                 (pmon (hash-ref (epistemic-org-graph-index-monoid-by-id idx) "parent-late"))
                 (r20  (epistemic-index-bitemporal-valid-ranks idx 20))
                 (r150 (epistemic-index-bitemporal-valid-ranks idx 150))
                 (id->rk (epistemic-org-graph-index-id->rank idx))
                 (c-rk (hash-ref id->rk "child-early")))
            (check (subtree-monoid-summary-valid-min pmon) => 10)
            (check (and (member c-rk r20) #t) => #t)
            (check (and (member c-rk r150) #t) => #t)))))))
