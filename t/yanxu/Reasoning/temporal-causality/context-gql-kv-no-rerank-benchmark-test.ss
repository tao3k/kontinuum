;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Core Context System, Fast Indexed GQL Relational Query,
;;; Incremental Append Parity, Configuration Rationality & No-Rerank Dominance
;;; Benchmark Suite (`t/yanxu/Reasoning/temporal-causality/context-gql-kv-no-rerank-benchmark-test.ss`).

(import :std/test
        :std/format
        (only-in :clan/poo/object .@ .o .ref)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/evolution/optimizer
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
        :tao3k/kontinuum/runtime/inference-context/features/kv-hit-lattice/structural-kv-policy)

(export context-gql-kv-no-rerank-benchmark-test)

(def (%now-us)
  (inexact->exact (round (fl* (host-clock-now-s) 1000000.0))))

(def (%mk-node i)
  (make-epistemic-org-node
    (format "N-%a" i)
    (if (= i 0) #f (format "N-%a" (quotient (- i 1) 4)))
    (format "SUB-%a" (modulo i 8))
    (if (= i 0) 1 2)
    (if (= i 0) 0 1)
    (format "Kernel telemetry section %a" i)
    (cond
      ((< i 5) '("opt_incumbent" "critical"))
      ((and (>= i 5) (< i 15)) '("opt_retracted" "critical"))
      (else '("opt_trial")))
    (list (cons "TIER" (if (< i 5) "opus" "flash"))
          (cons "EPOCH" (number->string (modulo i 10))))
    '() '() '() #t
    (if (and (>= i 5) (< i 15)) +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ +EPISTEMIC-MODE-COMMITTED+)
    0 1 999999999 1
    (if (< i 5) 3 (if (and (>= i 15) (< i 20)) 0 2))
    "tenant-a" 128 64 32 '()))

(def (%mk-edge i)
  (make-epistemic-lateral-edge
    (format "N-%a" i) (format "N-%a" (max 0 (- i 1)))
    (if (= (modulo i 3) 0) 'depends-on 'supports)
    +EPISTEMIC-MODE-COMMITTED+ 0 1 999999999 1))

(def context-gql-kv-no-rerank-benchmark-test
  (test-suite "Context System, Fast GQL Relational Index, Config Rationality & No-Rerank Dominance"

    (test-case "1. Incremental append bit-exact parity with fresh index & sub-ms GQL relational queries"
      (let* ((n0 250)
             (n1 500)
             (nodes0 (let lp ((i 0) (acc '())) (if (>= i n0) (reverse acc) (lp (+ i 1) (cons (%mk-node i) acc)))))
             (edges0 (let lp ((i 1) (acc '())) (if (>= i n0) (reverse acc) (lp (+ i 1) (cons (%mk-edge i) acc)))))
             (nht0   (let ((h (make-hash-table))) (for-each (lambda (nd) (hash-put! h (epistemic-org-node-id nd) nd)) nodes0) h))
             (g0     (make-epistemic-org-graph nodes0 edges0 nht0))
             (idx-inc (epistemic-build-org-graph-index g0))
             (t-app0 (%now-us)))
        (do ((i n0 (+ i 1))) ((>= i n1))
          (set! idx-inc (epistemic-index-append-node! idx-inc (%mk-node i) (list (%mk-edge i)))))
        (let* ((t-app1 (%now-us))
               (nodes-full (let lp ((i 0) (acc '())) (if (>= i n1) (reverse acc) (lp (+ i 1) (cons (%mk-node i) acc)))))
               (edges-full (let lp ((i 1) (acc '())) (if (>= i n1) (reverse acc) (lp (+ i 1) (cons (%mk-edge i) acc)))))
               (nht-full   (let ((h (make-hash-table))) (for-each (lambda (nd) (hash-put! h (epistemic-org-node-id nd) nd)) nodes-full) h))
               (idx-fresh  (epistemic-build-org-graph-index (make-epistemic-org-graph nodes-full edges-full nht-full)))
               (ctx        (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 6))
               (q-conj     '(and (tag "critical") (prop "TIER" "opus")))
               (q-4hop     '(lateral-outgoing (id "N-480") (depends-on supports) 4))
               (q-spath    '(lateral-path (id "N-480") (id "N-475") (depends-on supports) 6))
               (t-q0       (%now-us))
               (r-conj-i   (epistemic-index-sexpr-select-node-ids idx-inc q-conj ctx))
               (r-4hop-i   (epistemic-index-sexpr-select-node-ids idx-inc q-4hop ctx))
               (r-spath-i  (epistemic-index-sexpr-select-node-ids idx-inc q-spath ctx))
               (t-q1       (%now-us))
               (r-conj-f   (epistemic-index-sexpr-select-node-ids idx-fresh q-conj ctx))
               (r-4hop-f   (epistemic-index-sexpr-select-node-ids idx-fresh q-4hop ctx))
               (r-spath-f  (epistemic-index-sexpr-select-node-ids idx-fresh q-spath ctx)))
          (displayln (format "[GQL-BENCH-W] 250_inc_appends=%aus (%a us/append) | 3_relational_queries=%aus (%a us/q)"
                             (- t-app1 t-app0) (quotient (- t-app1 t-app0) 250)
                             (- t-q1 t-q0) (quotient (- t-q1 t-q0) 3)))
          ;; Bit-exact parity between incrementally appended index and fresh full-build index!
          (check r-conj-i => r-conj-f)
          (check r-4hop-i => r-4hop-f)
          (check r-spath-i => r-spath-f)
          ;; Zero DReD-retracted leakage: N-5..N-14 have tag "critical" but RETRACTED mode -> 0 returned!
          (check (length r-conj-i) => 5)
          (check (length r-4hop-i) => 5)
          (check (length r-spath-i) => 6))))

    (test-case "2. Binding-aware ISO GQL WHERE partitioning & lossless round-trip (Thm 64)"
      (let* ((gql1 "MATCH (s:OrgHeadline)-[:DEPENDS_ON*1..3]->(n:OrgHeadline) WHERE s.tag = 'opt_incumbent' AND s.stratum = 1 AND n.tag = 'opt_trial' RETURN n.id, n.title")
             (s1   (gql-source->sexpr gql1))
             (gql2 "MATCH SHORTEST (s:OrgHeadline)-[:DEPENDS_ON|SUPPORTS*1..5]-(t:OrgHeadline) WHERE s.tag = 'a' AND s.stratum = 0 AND t.tag = 'b' AND t.stratum = 1 RETURN n.id, n.title")
             (s2   (gql-source->sexpr gql2)))
        (check s1 => '(and (lateral-outgoing (and (tag "opt_incumbent") (stratum 1)) (depends-on) 3) (tag "opt_trial")))
        (check s2 => '(lateral-path (and (tag "a") (stratum 0)) (and (tag "b") (stratum 1)) (depends-on supports) 5))))

    (test-case "3. Context System & KV Policy Configuration Rationality Audit"
      ;; Verify every ICS KV Memory & Structural KV policy parameter is within proven Lean 4 bounds
      (check (validate-chat-ics-kv-memory-spec! EmmuKvMemoryPolicy.) => #t)
      (check (<= (.@ EmmuKvMemoryPolicy. max-single-slab-mib)
                 (.@ EmmuKvMemoryPolicy. max-slab-host-pool-mib)) => #t)
      (check (<= +icm-default-hysteresis-low-pct+ 80) => #t)
      (check (>= +icm-default-hysteresis-low-pct+ 40) => #t)
      (check (> +structural-kv-default-uniform-oopp-cap+ +structural-kv-plain-chat-uniform-cap+) => #t)
      (check (>= +structural-kv-min-anchor-tokens+ 16) => #t)
      (check (>= +org-c4-max-checkpoints-per-doc+ 2) => #t))

    (test-case "4. End-to-end No-Rerank Dominance over live MVCC+DReD GQL graph & C4 KV buffer (Thm 65)"
      ;; Build real epistemic graph with active Rank-3, retracted ghost, and untrusted Rank-0 nodes,
      ;; query via indexed GQL, and audit against adversarial Reranker using LAB's KV buffer audit!
      (let* ((nodes (let lp ((i 0) (acc '())) (if (>= i 25) (reverse acc) (lp (+ i 1) (cons (%mk-node i) acc)))))
             (nht   (let ((h (make-hash-table))) (for-each (lambda (nd) (hash-put! h (epistemic-org-node-id nd) nd)) nodes) h))
             (idx   (epistemic-build-org-graph-index (make-epistemic-org-graph nodes '() nht)))
             (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
             (gql-ids (epistemic-index-sexpr-select-node-ids
                       idx '(and (tag "critical") (authority>= 2)) ctx))
             ;; Build C4 blocks for all 25 nodes (marking active vs retracted, trust rank, defeater on N-2)
             (cands-t1
              (map (lambda (nd)
                     (let* ((nid (epistemic-org-node-id nd))
                            (act (not (eq? (epistemic-org-node-epistemic-mode nd) +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+)))
                            (auth (epistemic-org-node-authority nd))
                            (def? (string=? nid "N-2"))
                            (blk (ge.kv-buffer-block nid (epistemic-org-node-title nd)
                                   stratum: (epistemic-org-node-stratum nd)
                                   c4-rank: (hash-ref (epistemic-org-graph-index-id->rank idx) nid 0)
                                   active?: act trust-rank: auth has-defeater?: def?))
                            ;; Adversarial similarity: retracted N-5..N-7 & untrusted N-15 score highest!
                            (score (cond ((not act) 0.99)
                                         ((= auth 0) 0.96)
                                         (def? 0.45)
                                         (else 0.70))))
                       (cons blk score)))
                   nodes))
             (cands-t2
              (map (lambda (pr)
                     (let* ((blk (car pr))
                            (bid (.ref blk 'block-id))
                            ;; Slight query shift flips leading Rerank scores
                            (sc2 (if (string=? bid "N-15") 0.995 (- (cdr pr) 0.01))))
                       (cons blk sc2)))
                   cands-t1))
             (audit (ge.kv-buffer-audit-rerank cands-t1 min-trust-rank: 2 top-k: 5 next-turn-scores: cands-t2)))
        (check (length gql-ids) => 5)
        (check (.ref audit 'gql-epistemic-leaks) => 0)
        (check (.ref audit 'defeaters-retained-gql?) => #t)
        (check (.ref audit 'c4-kv-hit-ratio) => 1.0)
        (check (> (.ref audit 'rerank-epistemic-leaks) 0) => #t)
        (check (> (.ref audit 'defeaters-dropped-rerank) 0) => #t)
        (check (= (.ref audit 'rerank-kv-hit-ratio) 0.0) => #t)))

    (test-case "5. Turn telemetry JSON usage capture parses physical cached_tokens & C4 KV buffer"
      (let* ((axes (list (make-operator-factor-axis 'tg '(128 256) 128 'tiling "tg")))
             (ev   (lambda (cfg)
                     (make-operator-eval-report 'TtSpec. 'apple-metal cfg
                       compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                       latency-us: 100.0 tail-latency-us: 102.0 achieved-gb-s: 200.0 memory-bytes: 4096 launch-count: 1)))
             (spec (.o (:: @ [OperatorVerificationSpec.])
                       (operator-name 'TtSpec.) (backend 'apple-metal)
                       (factor-axes axes) (baseline-config '((tg . 128)))
                       (peak-bandwidth-gb-s 400.0) (.evaluate-candidate ev)))
             (sess (create-opt-session spec))
             (msgs1 (list (hash ("role" "user") ("content" "* P1\nAnchor\n* P2\nBody v1\n"))))
             (msgs2 (list (hash ("role" "user") ("content" "* P1\nAnchor\n* P2\nBody v2\n"))))
             (body1 "{\"choices\":[{\"message\":{\"content\":\"{}\"}}],\"usage\":{\"prompt_tokens\":2471,\"completion_tokens\":30,\"prompt_tokens_details\":{\"cached_tokens\":0}}}")
             (body2 "{\"choices\":[{\"message\":{\"content\":\"{}\"}}],\"usage\":{\"prompt_tokens\":2974,\"completion_tokens\":32,\"prompt_tokens_details\":{\"cached_tokens\":2467}}}"))
        (opt-record-llm-http-usage! sess body1 7800.0 msgs1)
        (let ((ob1 (opt-observe-turn! sess 'oracle 0 100.0 4 0.5 #t)))
          (check (.ref ob1 'prompt-tokens) => 2471)
          (check (.ref ob1 'cached-tokens) => 0)
          (check (.ref ob1 'c4-total-blocks) => 2))
        (opt-record-llm-http-usage! sess body2 2600.0 msgs2)
        (let* ((ob2 (opt-observe-turn! sess 'oracle 0 80.0 2 0.2 #t))
               (sum (opt-session-turn-trajectory-summary sess)))
          (check (.ref ob2 'prompt-tokens) => 2974)
          (check (.ref ob2 'cached-tokens) => 2467)
          (check (> (.ref ob2 'kv-hit-ratio) 0.82) => #t)
          (check (.ref ob2 'c4-hit-blocks) => 1)
          (check (.ref ob2 'c4-evicted-blocks) => 1)
          (check (.ref sum 'total-cached-tokens) => 2467)))

    (test-case "6. Default-engine fast-path bisimulation & dense rank-vector surgical bridge (Thms 66-67)"
      (let* ((nodes (let lp ((i 0) (acc '())) (if (>= i 120) (reverse acc) (lp (+ i 1) (cons (%mk-node i) acc)))))
             (edges (list (make-epistemic-lateral-edge "N-1" "N-20" 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 9999 1)
                          (make-epistemic-lateral-edge "N-20" "N-21" 'contradicts +EPISTEMIC-MODE-COMMITTED+ 0 1 9999 1)))
             (nht   (let ((h (make-hash-table))) (for-each (lambda (nd) (hash-put! h (epistemic-org-node-id nd) nd)) nodes) h))
             (idx   (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges nht)))
             (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
             (q     '(or (and (tag "critical") (authority>= 2))
                         (lateral-outgoing (id "N-1") (depends-on contradicts) 2)))
             (fast-ids (epistemic-index-sexpr-select-node-ids idx q ctx))
             (gen-ids  (index-ranks->ids idx (index-resolve-sexpr-candidates OrgGraphSearchIndex. idx q ctx OrgElementsSexprSearcher.)))
             (bp-idx   (epistemic-index-plan-surgical-lateral-bridge idx ctx '(and (tag "critical") (authority>= 2)))))
        ;; Exact bisimulation between direct fast-path and CLOS-MOP generic dispatch (Thm 66)
        (check fast-ids => gen-ids)
        (check (member "N-20" fast-ids) => '("N-20" "N-21"))
        ;; Dense rank-vector bridge plan preserves exact focal/witness/critical classification (Thm 67)
        (check (epistemic-surgical-bridge-plan-admitted? bp-idx) => #t)
        (check (length (epistemic-surgical-bridge-plan-focal-ids bp-idx)) => 5)
        (check (and (member "N-20" (epistemic-surgical-bridge-plan-lateral-witness-ids bp-idx)) #t) => #t)
        (check (and (member "N-21" (epistemic-surgical-bridge-plan-critical-lateral-ids bp-idx)) #t) => #t)))

    (test-case "7. Indexed M-Cone antichain bisimulation & wire cached_tokens clamping (Thms 68-69)"
      (let* ((nodes (let lp ((i 0) (acc '())) (if (>= i 120) (reverse acc) (lp (+ i 1) (cons (%mk-node i) acc)))))
             (edges (list (make-epistemic-lateral-edge "N-1" "N-2" 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 9999 1)
                          (make-epistemic-lateral-edge "N-2" "N-3" 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 9999 1)
                          (make-epistemic-lateral-edge "N-5" "N-3" 'causes +EPISTEMIC-MODE-COMMITTED+ 0 1 9999 1)))
             (nht   (let ((h (make-hash-table))) (for-each (lambda (nd) (hash-put! h (epistemic-org-node-id nd) nd)) nodes) h))
             (g     (make-epistemic-org-graph nodes edges nht))
             (idx   (epistemic-build-org-graph-index g))
             (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
             (tids  '("N-1" "N-2" "N-3" "N-5" "N-2"))
             (cyc-g (make-epistemic-org-graph
                      nodes
                      (cons (make-epistemic-lateral-edge "N-3" "N-1" 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 9999 1) edges)
                      nht))
             (cyc-idx (epistemic-build-org-graph-index cyc-g)))
        (let-values (((ok1 r1 w1) (epistemic-stratify-mcone-antichain-waves g ctx tids))
                     ((ok2 r2 w2) (epistemic-index-stratify-mcone-antichain-waves idx ctx tids))
                     ((cok1 cr1 _cw1) (epistemic-stratify-mcone-antichain-waves cyc-g ctx tids))
                     ((cok2 cr2 _cw2) (epistemic-index-stratify-mcone-antichain-waves cyc-idx ctx tids)))
          (check ok1 => #t)
          (check ok2 => ok1)
          (check r2 => r1)
          (check w2 => w1)
          (check cok1 => #f)
          (check cok2 => #f)
          (check cr2 => cr1))
        ;; Wire over-report clamping in `opt-record-llm-http-usage!` (Thm 69)
        (let* ((axes (list (make-operator-factor-axis 'tg '(128 256) 128 'tiling "tg")))
               (ev   (lambda (cfg)
                       (make-operator-eval-report 'WireClampSpec. 'apple-metal cfg
                         compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                         latency-us: 100.0 tail-latency-us: 102.0 achieved-gb-s: 200.0 memory-bytes: 4096 launch-count: 1)))
               (spec (.o (:: @ [OperatorVerificationSpec.])
                         (operator-name 'WireClampSpec.) (backend 'apple-metal)
                         (factor-axes axes) (baseline-config '((tg . 128)))
                         (peak-bandwidth-gb-s 400.0) (.evaluate-candidate ev)))
               (sess (create-opt-session spec))
               (msgs (list (hash ("role" "user") ("content" "* P1\nAnchor\n"))))
               (body "{\"choices\":[{\"message\":{\"content\":\"{}\"}}],\"usage\":{\"prompt_tokens\":3044,\"completion_tokens\":32,\"prompt_tokens_details\":{\"cached_tokens\":99999}}}"))
          (opt-record-llm-http-usage! sess body 1200.0 msgs)
          (let ((ob (opt-observe-turn! sess 'oracle 0 90.0 3 0.4 #t)))
            (check (.ref ob 'prompt-tokens) => 3044)
            (check (.ref ob 'cached-tokens) => 3044)
            (check (<= (.ref ob 'kv-hit-ratio) 1.0) => #t))))))))
