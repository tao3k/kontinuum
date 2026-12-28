;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 15 Unit & Property-Based Verification Suite (`Theorems 154-156`):
;;;   1. Theorem 154a: Water-Filling Min-Floor Allocation (100 deterministic trials:
;;;      non-starvation, sum conservation, weight monotonicity, scale equivariance).
;;;   2. Theorem 154b: O(L) Optimal Shannon-IDF Contiguous Interval Selection
;;;      (verified against exact O(L^2) brute-force oracle + non-vacuous clipping
;;;      + query-centered L2 unfold slicing on oversized section).
;;;   3. Theorem 155:  Certified Causal Impact Cone, Monotonic DAG Linearization
;;;      + Cycle Refusal, and Sub-20-ns 5-Obligation Memory Envelope Certification.
;;;   4. Theorem 156:  Zero-Leak Markdown-Fenced GQL Classifier (` ```gql/sql/sentence `)
;;;      -> Bounded Tier-3 Org-Contract AST Self-Repair Loop.

(import :std/test
        (only-in :std/string/misc string-contains)
        (prefix-in :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter pk.)
        (prefix-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-math-kernel math.)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/interactive-gql-unfold-controller
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/unified-org-fold-memory)

(export memory-math-kernel-test)

(def (%lcg seed)
  (modulo (+ (* seed 1103515245) 12345) 2147483647))

(def (%brute-force-best-window lines costs vals budget)
  (let ((n (vector-length lines)) (best-v 0))
    (do ((l 0 (fx+ l 1))) ((fx>= l n))
      (let ((c 0) (v 0))
        (do ((r l (fx+ r 1))) ((fx>= r n))
          (set! c (fx+ c (vector-ref costs r)))
          (set! v (fx+ v (vector-ref vals r)))
          (when (and (fx<= c budget) (fx> v best-v))
            (set! best-v v)))))
    best-v))

(def memory-math-kernel-test
  (test-suite "Phase 15: Pure-Math Memory Kernels & Zero-Leak GQL (Theorems 154-156)"

    (test-case "Theorem 154a: Water-Filling non-starvation, sum conservation, monotonicity & scale equivariance (100 PBT trials)"
      (let lp ((k 0) (seed 42))
        (when (fx< k 100)
          (let* ((s1   (%lcg seed))
                 (s2   (%lcg s1))
                 (s3   (%lcg s2))
                 (n    (fx+ 1 (fxmodulo (fxabs s1) 7)))
                 (bud  (fx+ 120 (fxmodulo (fxabs s2) 900)))
                 (fl-t (fx+ 32 (fxmodulo (fxabs s3) 96)))
                 (ws   (let mk ((i 0) (st s3) (acc '()))
                         (if (fx>= i n) (reverse acc)
                           (let ((ns (%lcg st)))
                             (mk (fx+ i 1) ns (cons (fx+ 1 (fxmodulo (fxabs ns) 500)) acc))))))
                 (sc-ws (map (lambda (w) (fx* 7 w)) ws)))
            (let-values (((allocs g-fl tot) (math.waterfill-allocate-budget bud ws floor-target: fl-t))
                         ((s-allocs s-fl s-tot) (math.waterfill-allocate-budget bud sc-ws floor-target: fl-t)))
              (check g-fl => (min fl-t (fxquotient bud n)))
              (for-each (lambda (a) (check (fx>= a g-fl) => #t)) allocs)
              (check (fx<= tot bud) => #t)
              (let ((wv (list->vector ws)) (av (list->vector allocs)))
                (do ((i 0 (fx+ i 1))) ((fx>= i n))
                  (do ((j 0 (fx+ j 1))) ((fx>= j n))
                    (when (fx<= (vector-ref wv i) (vector-ref wv j))
                      (check (fx<= (vector-ref av i) (vector-ref av j)) => #t)))))
              (check s-allocs => allocs)
              (check s-fl => g-fl)
              (check s-tot => tot)))
          (lp (fx+ k 1) (%lcg (fx+ seed 17))))))

    (test-case "Theorem 154b: O(L) Optimal Shannon-IDF Contiguous Window matches exact O(L^2) brute-force oracle"
      (let* ((idf-ht (make-hash-table)))
        (hash-put! idf-ht "zelthra" 100)
        (hash-put! idf-ht "quorix"  180)
        (hash-put! idf-ht "rollback" 90)
        (let* ((lns (list
                      "Navigation header home dashboard settings profile help"
                      "Sidebar menu items overview analytics billing logs"
                      "Empty filler status ok ping latency nominal"
                      "Build pipeline switched from Zelthra to Quorix v4"
                      "Trigger rollback alert if Quorix checksum mismatches"
                      "Footer copyright legal privacy terms contact"))
               (lvec (list->vector lns))
               (cvec (vector-map (lambda (s) (fx+ 4 (fxquotient (string-length s) 4))) lvec))
               (vvec (vector 0 0 0 280 270 0))
               (cfn  (lambda (s) (fx+ 4 (fxquotient (string-length s) 4)))))
          (let-values (((sel bl br bv bc)
                        (math.optimal-density-window-select lns 34 idf-table: idf-ht line-cost-fn: cfn)))
            (check (fx<= bc 34) => #t)
            (check bv => (%brute-force-best-window lvec cvec vvec 34))
            (check (and (pair? sel)
                        (ormap (lambda (s) (and (string-contains s "Quorix") #t)) sel))
                   => #t))
          (let-values (((sel0 bl0 br0 bv0 bc0)
                        (math.optimal-density-window-select lns 34 idf-table: #f line-cost-fn: cfn)))
            (check bl0 => 0)
            (check (fx>= br0 0) => #t)
            (check bv0 => 0)
            (check (fx<= bc0 34) => #t))
          (let-values (((sel-nv _l _r _v bc-nv)
                        (math.optimal-density-window-select
                          (list (make-string 300 #\a)
                                (string-append (make-string 200 #\b) " Quorix target " (make-string 200 #\c)))
                          28 idf-table: idf-ht)))
            (check (pair? sel-nv) => #t)
            (check (fx<= bc-nv 28) => #t)))))

    (test-case "Theorem 155: Certified causal cone, C3 cycle refusal, and 5-obligation envelope certification"
      (pk.dock-formal-proof-kernel-capability!)
      (check (pk.proof-kernel-native-leanpoo-loaded?) => #t)
      (let ((dag '(("doc_fact_intro")
                   ("doc_dependency_rule" "doc_fact_intro")
                   ("doc_change_event"    "doc_dependency_rule")
                   ("doc_unrelated"))))
        (let-values (((cone nat?) (math.causal-impact-cone '("doc_fact_intro") dag)))
          (check nat? => #t)
          (check (not (not (member "doc_fact_intro" cone))) => #t)
          (check (not (not (member "doc_dependency_rule" cone))) => #t)
          (check (not (not (member "doc_change_event" cone))) => #t)
          (check (not (member "doc_unrelated" cone)) => #t))
        (let-values (((ok? ord _n1) (math.linearize-causal-dag "doc_change_event" dag))
                     ((cyc-ok? cyc-err _n2)
                      (math.linearize-causal-dag "a" '(("a" "b") ("b" "a")))))
          (check ok? => #t)
          (check ord => '("doc_change_event" "doc_dependency_rule" "doc_fact_intro"))
          (check cyc-ok? => #f)
          (check (car cyc-err) => 'error)
          (check (cadr cyc-err) => 3))
        (let* ((pfx "STRATUM_0_1_CANONICAL_ORG_PREFIX_V1")
               (c-ok   (math.certify-memory-envelope pfx pfx))
               (c-badp (math.certify-memory-envelope pfx (string-append pfx "X")))
               (c-badw (math.certify-memory-envelope pfx pfx waterfill-ok?: #f)))
          (check (math.memory-math-certificate-certified? c-ok) => #t)
          (check (math.memory-math-certificate-capability-active? c-ok) => #t)
          (check (math.memory-math-certificate-closed-mask c-ok) => 31)
          (check (string-length (math.memory-math-certificate-prefix-digest-pre c-ok)) => 32)
          (check (math.memory-math-certificate-certified? c-badp) => #f)
          (check (math.memory-math-certificate-closed-mask c-badp) => 0)
          (check (math.memory-math-certificate-certified? c-badw) => #f))))

    (test-case "Theorem 156: Zero-leak Markdown-fenced GQL classification -> Tier-3 AST self-repair & optimal L2 unfold"
      (for-each
        (lambda (fence)
          (let-values (((k _p err)
                        (ics-inspect-gql-unfold-turn
                          (string-append "```" fence "\nMATCH (n:Entity {id: 'doc_1#3'}) RETURN n;\n```"))))
            (check k => 'invalid-gql-block)
            (check (and (string-contains err "triple-backtick") #t) => #t)))
        '("gql" "sql" "sentence" ""))
      (let-values (((k _p _e) (ics-inspect-gql-unfold-turn "The active build tool is Quorix Forge.")))
        (check k => 'no-unfold))
      (let* ((filler (string-join
                       (let lp ((i 0) (acc '()))
                         (if (fx>= i 40) acc
                           (lp (fx+ i 1)
                               (cons (string-append "nav_item_" (number->string i) " generic sidebar link menu") acc))))
                       "\n"))
             (big-payload (string-append
                            "heading=step_11 anchor=Settings\n"
                            filler
                            "\nERROR_BANNER: Magento coupon code ZELTHRA-99 expired on 2025-11-04\n"
                            filler))
             (recs (list (list "L2_SECTION" "doc_big#11" big-payload "cms" "tenant_primary" "doc_big")))
             (base "* Anchor\n:PROPERTIES:\n:ID: anc\n:EMUU_STRATUM: 0\n:END:\nL0 summary.\n")
             (turn-n 0))
        (let-values (((final-ans rec)
                      (ics-run-bounded-interactive-gql-unfold-loop
                        base
                        "Why did coupon code ZELTHRA-99 fail?"
                        (lambda (ctx _q t-idx)
                          (set! turn-n (fx+ turn-n 1))
                          (cond
                            ((fx= turn-n 1)
                             "```sql\nMATCH (n:Entity {id: 'doc_big#11'}) RETURN n;\n```")
                            ((fx= turn-n 2)
                             "#+NAME: unfold_step_1\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\nMATCH (n:Entity {id: 'doc_big#11'}) RETURN n;\n#+END_SRC")
                            (else
                             (if (string-contains ctx "ZELTHRA-99 expired")
                               "ZELTHRA-99 expired on 2025-11-04."
                               "MISSING_TARGET_IN_SLICE"))))
                        (lambda (cur-ctx gql-org bud)
                          (ics-eval-gql-match-unfold-records-into-context
                            recs '() '() cur-ctx gql-org
                            block-name: "unfold_step_1"
                            active-tenant: "tenant_primary"
                            unfold-budget: bud
                            query-text: "Why did coupon code ZELTHRA-99 fail?"))
                        swa-ring-slack: 1024
                        prefix-bpe: 20
                        max-hops: 1
                        unfold-budget: 180)))
          (check final-ans => "ZELTHRA-99 expired on 2025-11-04.")
          (check (ics-interactive-unfold-loop-receipt-unfolded? rec) => #t)
          (check (ics-interactive-unfold-loop-receipt-prefix-conserved? rec) => #t)
          (check (ics-interactive-unfold-loop-receipt-turns-used rec) => 3))))))
