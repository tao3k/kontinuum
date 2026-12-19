;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Unit & Red-Team Adversarial PBT Suite for Standalone
;;; `Runtime.InferenceContext` (RFC-0006, Laws 5 & 6, F1-F12):
;;;   Exercises the standalone `runtime/inference-context/` core package AND all
;;;   three outward-extensible features (`+dynamic-parser-plugins`,
;;;   `+structural-kv-hit-lattice`, `+org-gql-jump-materializer`) across:
;;;     - Scale-Free unbounded lossless OrgContext (Code/Org/MD/Tabular/Prose)
;;;       decoupled from hardware-adaptive budgets (LowSpecWorkstation vs HighSpecCluster)
;;;     - F1-F6: 5-Mode StructuralKvHitLattice, Hybrid Pyramidal Envelopes, GDN Affine
;;;       Monoid non-commutativity, lossless strict cold tier, sealed-epoch canonical
;;;       C4 distributed reduction, and Two-Stage Thermodynamic Top-M anti-dilution
;;;     - F7-F8: C4 Causal Answer-Feedback Branching (`Root->Q->A->{B1,B2}`), global
;;;       SCC=0, Multi-Agent Copy-on-Write MVCC zero-bleed, QSBR safe reclaim, open
;;;       POO dynamic parser plugins, contiguous lossless spans, BPE merge-free seam,
;;;       and epoch-fenced ASCENT closure
;;;     - F9-F12: Dual-Channel OrgGqlJumpMaterializer + RESONATED_WITH writeback,
;;;       Six-Guard Numerical KV Witness, Discourse-Subtree co-ref, Zero-LLM Maxwell
;;;       observer bound, and Hot-Turn R1/AST Trigger Endorsement (`Proposer != Endorser`)

(import :std/test
        (only-in :clan/poo/object .@ .def)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        :tao3k/kontinuum/runtime/inference-context/types
        :tao3k/kontinuum/runtime/inference-context/objects
        :tao3k/kontinuum/runtime/inference-context/features/dynamic-parser-plugins/plugins
        :tao3k/kontinuum/runtime/inference-context/features/dynamic-parser-plugins/types
        :tao3k/kontinuum/runtime/inference-context/features/dynamic-parser-plugins/objects
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/lattice
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/types
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/objects
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/materializer
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/types
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects)

(export inference-context-system-pbt-test)

(def (%make-root-atom (id : :string) (txt : :string))
  (org-context-atom
    id 0 0 '() 0 (string-length txt) txt (c4-fnv1a-64-string txt)
    #t #t 'anchor (string-append "slab:" id ":e1") 1 1
    '(0.0 0.0) '(0.0 0.0) '(0.0 0.0) 0.0 0.0))

(def (%make-semantic-atom (id : :string) (parent : :string) (rank : :fixnum)
                          (txt : :string) (mu : :list) (rho : :real) (rmax : :real))
  (org-context-atom
    id 1 rank (list parent) 0 (string-length txt) txt (c4-fnv1a-64-string txt)
    #t #t 'streaming-prose-discourse (string-append "slab:" id ":e1") 1 1
    (map (lambda (x) (- x rho)) mu)
    (map (lambda (x) (+ x rho)) mu)
    mu rho rmax))

(def inference-context-system-pbt-test
  (test-suite "Runtime.InferenceContext Standalone Package & Features (RFC-0006 F1-F12)"

    (test-case "Sealed POO feature contracts & open zero-hardcoding custom parser plugin (F8a/F8c)"
      (check (element? DynamicParserPluginsFeatureRecord dynamic-parser-plugins-feature) => #t)
      (check (element? StructuralKvHitLatticeFeatureRecord structural-kv-hit-lattice-feature) => #t)
      (check (element? OrgGqlJumpMaterializerFeatureRecord org-gql-jump-materializer-feature) => #t)
      ;; Dynamically define a brand-new user POO parser plugin (ZERO hardcoded format whitelist!)
      (.def (CustomSexprChunkPlugin. @ [OrgStructuralPluginBase.])
        plugin-id: 'custom-sexpr-chunk
        parse-spans: (lambda ((text : :string))
                       (let ((n (string-length text)))
                         (if (fx<= n 12)
                           (list (org-span-descriptor "fn-0" 0 n #t 'CONTAINS))
                           (list (org-span-descriptor "fn-0" 0 12 #t 'CONTAINS)
                                 (org-span-descriptor "fn-1" 12 n #t 'CONTAINS))))))
      (.def (BuggyGappedPlugin. @ [OrgStructuralPluginBase.])
        plugin-id: 'buggy-gap
        parse-spans: (lambda ((text : :string))
                       (list (org-span-descriptor "a" 0 5 #t 'CONTAINS)
                             (org-span-descriptor "b" 7 (string-length text) #t 'CONTAINS))))
      (let*-values (((s0) (make-empty-org-context-snapshot "cut-plugin-1"))
                    ((ok0 _ s1) (org-context-add-atom s0 (%make-root-atom "root" "ANCHOR\n")))
                    ((src) "(def a 1)\n\n\n(def b 2)\n"))
        (check ok0 => #t)
        (let ((res (org-context-ingest-with-plugin
                     s1 "root" "code" 1 CustomSexprChunkPlugin. src
                     org-bpe-seam-default-merge-free? '())))
          (check (org-ingest-outcome-ok? res) => #t)
          (check (org-ingest-outcome-total-bytes res) => (string-length src))
          (check (org-snapshot-scc-zero? (org-ingest-outcome-snapshot res)) => #t))
        ;; [RED-NEG ICS-13a]: gapped plugin rejected fail-closed
        (let ((bad-gap (org-context-ingest-with-plugin
                         s1 "root" "bad" 1 BuggyGappedPlugin. src
                         org-bpe-seam-default-merge-free? '())))
          (check (org-ingest-outcome-ok? bad-gap) => #f)
          (check (org-ingest-outcome-reason bad-gap) => 'lossy-or-overlapping-parser-spans))
        ;; [RED-NEG ICS-13c]: BPE cross-seam merge rejected fail-closed
        (let ((bad-bpe (org-context-ingest-with-plugin
                         s1 "root" "bpe" 1 CustomSexprChunkPlugin. "abcdef123456xyz789"
                         (lambda (_l _r) #f) '())))
          (check (org-ingest-outcome-ok? bad-bpe) => #f)
          (check (org-ingest-outcome-reason bad-bpe) => 'bpe-seam-merge-violation))))

    (test-case "Universal lossless OrgContext ingestion (Org, Markdown, Tabular, Streaming Prose + F10b)"
      (let*-values (((s0) (make-empty-org-context-snapshot "cut-universal"))
                    ((_ok0 _w0 s1) (org-context-add-atom s0 (%make-root-atom "root" "SYS\n"))))
        (let* ((org-txt "* Sec A\nalpha\n* Sec B\nbeta\n")
               (md-txt "# Head 1\none\n# Head 2\ntwo\n")
               (csv-txt "col1,col2\n10,20\n30,40\n")
               (prose-txt "Alice chose Plan Alpha for latency.\n\nShe later verified it passed all proofs.\n")
               (r1 (org-context-ingest-with-plugin s1 "root" "org" 1 OrgOutlineStructuralPlugin. org-txt
                                                   org-bpe-seam-default-merge-free? '()))
               (r2 (org-context-ingest-with-plugin (org-ingest-outcome-snapshot r1) "root" "md" 1
                                                   MarkdownStructuralPlugin. md-txt
                                                   org-bpe-seam-default-merge-free? '()))
               (r3 (org-context-ingest-with-plugin (org-ingest-outcome-snapshot r2) "root" "csv" 1
                                                   TabularLineStructuralPlugin. csv-txt
                                                   org-bpe-seam-default-merge-free? '()))
               (r4 (org-context-ingest-with-plugin (org-ingest-outcome-snapshot r3) "root" "prose" 1
                                                   StreamingProseDiscoursePlugin. prose-txt
                                                   org-bpe-seam-default-merge-free?
                                                   '((0 . 30) (37 . 70)))))
          (check (org-ingest-outcome-ok? r1) => #t)
          (check (org-ingest-outcome-ok? r2) => #t)
          (check (org-ingest-outcome-ok? r3) => #t)
          (check (org-ingest-outcome-ok? r4) => #t)
          (check (org-snapshot-scc-zero? (org-ingest-outcome-snapshot r4)) => #t)
          (check (org-snapshot-has-edge? (org-ingest-outcome-snapshot r4)
                                         "prose/para-0" "prose/para-1" 'FOLLOWS) => #t)
          ;; [RED-NEG ICS-15b]: cutting mid-paragraph across intra-block co-ref fails closed
          (let ((bad-coref (org-context-ingest-with-plugin
                             s1 "root" "bad-prose" 1 StreamingProseDiscoursePlugin. prose-txt
                             org-bpe-seam-default-merge-free? '((10 . 50)))))
            (check (org-ingest-outcome-ok? bad-coref) => #f)
            (check (org-ingest-outcome-reason bad-coref) => 'discourse-coref-cut-violation)))))

    (test-case "F7 + F8b: C4 Causal Answer-Feedback Branching (Root->Q->A->{B1,B2}), Multi-Agent MVCC & QSBR"
      (let*-values (((s0) (make-empty-org-context-snapshot "cut-causal"))
                    ((_ok0 _w0 s1) (org-context-add-atom s0 (%make-root-atom "root" "SYS")))
                    ((okq _wq s2) (org-context-extend-causal-branch s1 "root" "q1" 1 "Question?" 'DEPENDS_ON))
                    ((oka _wa s3) (org-context-extend-causal-branch s2 "q1" "a1" 1 "Settled Answer." 'ANSWERS))
                    ((okb1 _wb1 s4) (org-context-extend-causal-branch s3 "a1" "branch1" 1 "Fork 1" 'DEPENDS_ON))
                    ((okb2 _wb2 s5) (org-context-extend-causal-branch s4 "a1" "branch2" 1 "Fork 2" 'DEPENDS_ON)))
        (check (and okq oka okb1 okb2) => #t)
        (check (org-snapshot-scc-zero? s5) => #t)
        ;; [RED-NEG ICS-12a]: cycle edge rejected fail-closed
        (let-values (((ok-cyc why-cyc _) (org-context-add-certified-edge s5 "a1" "root" 'DEPENDS_ON 1 'ascent-derived)))
          (check ok-cyc => #f)
          (check why-cyc => 'scc-cycle-rejected))
        (let*-values (((s5-pinned) (org-context-pin-reader-epoch s5 1))
                      ((ok-m0 why-m0 _sm0) (org-context-mvcc-commit s5-pinned "root" "HACK"))
                      ((ok-a1 _wa1 snap-agent1) (org-context-mvcc-commit s5-pinned "branch1" "Fork 1 v2"))
                      ((ok-a2 _wa2 snap-agent2) (org-context-mvcc-commit s5-pinned "branch2" "Fork 2 v2")))
          (check ok-m0 => #f)
          (check why-m0 => 'stratum-zero-anchor-immutable)
          (check (and ok-a1 ok-a2) => #t)
          (check (org-context-atom-raw-text (org-snapshot-find-atom snap-agent1 "branch1")) => "Fork 1 v2")
          (check (org-context-atom-raw-text (org-snapshot-find-atom snap-agent1 "branch2")) => "Fork 2")
          (check (org-context-atom-raw-text (org-snapshot-find-atom snap-agent2 "branch1")) => "Fork 1")
          (check (org-context-atom-raw-text (org-snapshot-find-atom snap-agent2 "branch2")) => "Fork 2 v2")
          ;; [RED-NEG ICS-12b]: QSBR blocks premature slab reclaim while reader pins epoch 1
          (let-values (((ok-early why-early _) (org-context-qsbr-reclaim-slab snap-agent1 "slab:branch1:e1")))
            (check ok-early => #f)
            (check why-early => 'qsbr-active-reader-pins-epoch))
          (let*-values (((s-adv) (org-context-pin-reader-epoch
                                   (org-context-release-reader-epoch snap-agent1 1) 2))
                        ((ok-safe why-safe s-rec) (org-context-qsbr-reclaim-slab s-adv "slab:branch1:e1")))
            (check ok-safe => #t)
            (check why-safe => 'slab-reclaimed)
            (check (and (member "slab:branch1:e1" (org-context-snapshot-reclaimed-slabs s-rec)) #t) => #t))
          ;; [RED-NEG ICS-13b]: stale zombie ASCENT fact below min-valid-epoch rejected
          (let*-values (((s-ret) (org-context-retract-epoch snap-agent1))
                        ((ok-z why-z _) (org-context-add-certified-edge s-ret "root" "branch1" 'DEPENDS_ON 1 'ascent-derived)))
            (check ok-z => #f)
            (check why-z => 'stale-epoch-zombie-fact)))))

    (test-case "F1-F6: 5-Mode StructuralKvHitLattice, Pyramidal Envelope, GDN Monoid, Canonical C4 & Top-M"
      (let ((m2 (classify-structural-kv-hit 'strict-bit-zero-ulp #t #f #t #t #f #f #t 300000 0))
            (bad-gdn (classify-structural-kv-hit 'strict-bit-zero-ulp #t #f #t #t #t #f #t 300000 0))
            (bad-q (classify-structural-kv-hit 'strict-bit-zero-ulp #t #f #t #f #f #t #t 300000 0))
            (bad-anc (classify-structural-kv-hit 'strict-bit-zero-ulp #f #t #f #f #f #f #t 300000 0))
            (m3 (classify-structural-kv-hit 'measure-conserving-splice #t #f #f #f #f #f #t 300000 4096)))
        (check (structural-kv-hit-decision-admitted? m2) => #t)
        (check (structural-kv-hit-decision-hit-mode m2) => 'mode-2-sibling)
        (check (structural-kv-hit-decision-admitted? bad-gdn) => #f)
        (check (structural-kv-hit-decision-admitted? bad-q) => #f)
        (check (structural-kv-hit-decision-admitted? bad-anc) => #f)
        (check (structural-kv-hit-decision-admitted? m3) => #t)
        (check (structural-kv-hit-decision-hit-mode m3) => 'mode-3-diff)
        (check (structural-kv-hit-decision-hit-tokens m3) => 295904))
      (let* ((e1 (pyramidal-envelope '(1.0 -2.0) '(3.0 0.0) '(2.0 -1.0) 1.5 4.0))
             (e2 (pyramidal-envelope '(-1.0 2.0) '(1.0 4.0) '(0.0 3.0) 1.5 6.0))
             (ep (pyramidal-envelope-merge e1 e2))
             (q '(2.0 -1.0)))
        (check (>= (pyramidal-envelope-upper-bound ep q 3.0)
                   (pyramidal-envelope-upper-bound e1 q 3.0)) => #t)
        (check (>= (pyramidal-envelope-upper-bound ep q 3.0)
                   (pyramidal-envelope-upper-bound e2 q 3.0)) => #t))
      (let* ((a (gdn-affine-monoid 2.0 3.0))
             (b (gdn-affine-monoid 5.0 7.0))
             (c (gdn-affine-monoid 11.0 13.0))
             (ab-c (gdn-monoid-compose (gdn-monoid-compose a b) c))
             (a-bc (gdn-monoid-compose a (gdn-monoid-compose b c)))
             (ab (gdn-monoid-compose a b))
             (ba (gdn-monoid-compose b a)))
        (check (= (gdn-monoid-apply ab-c 4.0) (gdn-monoid-apply a-bc 4.0)) => #t)
        (check (not (= (gdn-monoid-apply ab 4.0) (gdn-monoid-apply ba 4.0))) => #t))
      (let-values (((ok1 _w1 r1) (distributed-reduce-canonical-c4
                                   "rootA" 7 '((2 7 "rootA" 20) (0 7 "rootA" 1) (1 7 "rootA" 10))
                                   (lambda (acc x) (+ (* acc 10) x)) 0))
                   ((ok2 _w2 r2) (distributed-reduce-canonical-c4
                                   "rootA" 7 '((1 7 "rootA" 10) (2 7 "rootA" 20) (0 7 "rootA" 1))
                                   (lambda (acc x) (+ (* acc 10) x)) 0))
                   ((ok3 why3 _r3) (distributed-reduce-canonical-c4
                                     "rootA" 7 '((0 7 "rootA" 1) (1 6 "rootA" 10))
                                     (lambda (acc x) (+ acc x)) 0)))
        (check (and ok1 ok2 (= r1 r2)) => #t)
        (check ok3 => #f)
        (check why3 => 'split-brain-stale-shard))
      (check (thermodynamic-routing-drop-admissible? 'flat-strict-zero-ulp 0.05 0.001) => #f)
      (check (thermodynamic-routing-drop-admissible? 'flat-strict-zero-ulp 0.0005 0.001) => #t)
      (check (thermodynamic-routing-drop-admissible? 'star-causal-routed-top-m 0.50 0.001) => #t))

    (test-case "Scale-Free F9-F12: Dual-Channel OrgGqlJumpMaterializer, Six-Guard KV, Maxwell & Hot R1/AST Trigger"
      (let*-values (((s0) (make-empty-org-context-snapshot "cut-scalefree"))
                    ((_ok0 _w0 s1) (org-context-add-atom s0 (%make-root-atom "root" "ANCHOR")))
                    ((_ok1 _w1 s2) (org-context-add-atom
                                     s1 (%make-semantic-atom "implicit-needle" "root" 50
                                                             "Implicit prose decision about Plan Z"
                                                             '(10.0 10.0) 0.5 1.0))))
        (let* ((s-big
                (let lp ((i 1) (cur s2))
                  (if (fx> i 38)
                    cur
                    (let-values (((_oki _wi nxt)
                                  (org-context-add-atom
                                    cur (%make-semantic-atom
                                          (string-append "bg-" (number->string i))
                                          "root" i "Background note"
                                          '(-5.0 -5.0) 0.2 0.1))))
                      (lp (fx+ i 1) nxt)))))
               (sym-only (org-gql-symbolic-hop-reachable s-big '("bg-1") 'DEPENDS_ON 1))
               (q (gql-jump-query '("bg-1") 'DEPENDS_ON 1 '(1.0 1.0) 0.0 15.0 'star-causal-routed-top-m))
               (low-b (.@ LowSpecWorkstationBudget. budget))
               (high-b (.@ HighSpecClusterBudget. budget))
               (plan-low (org-gql-execute-dual-channel-jump s-big q low-b))
               (plan-high (org-gql-execute-dual-channel-jump s-big q high-b)))
          (check (org-snapshot-atom-count s-big) => 40)
          ;; Same algorithm scales cleanly across LowSpec (cap 8) and HighSpec (cap 64) budgets!
          (check (member "implicit-needle" sym-only) => #f)
          (check (and (member "implicit-needle" (gql-jump-plan-semantic-wake-ids plan-low)) #t) => #t)
          (check (and (member "implicit-needle" (gql-jump-plan-mounted-ids plan-low)) #t) => #t)
          (check (fx<= (length (gql-jump-plan-mounted-ids plan-low))
                       (hardware-context-budget-top-m-cap low-b)) => #t)
          (check (fx<= (length (gql-jump-plan-mounted-ids plan-high))
                       (hardware-context-budget-top-m-cap high-b)) => #t)
          (check (org-snapshot-has-edge? (gql-jump-plan-updated-snapshot plan-low)
                                         "bg-1" "implicit-needle" 'RESONATED_WITH) => #t)
          (check (org-snapshot-scc-zero? (gql-jump-plan-updated-snapshot plan-low)) => #t)
          ;; F10: Six-Guard Numerical EMUU-KV Witness
          (check (org-gql-certify-kv-witness (kv-numerical-witness #t #t #t #t #t #t)) => #t)
          (check (org-gql-certify-kv-witness (kv-numerical-witness #t #t #t #f #t #t)) => #f)
          (check (org-gql-certify-kv-witness (kv-numerical-witness #t #t #t #t #t #f)) => #f)
          ;; F11: Zero-LLM Maxwell observer bound
          (check (org-indexing-satisfies-maxwell? 0 15 20 30 1000) => #t)
          (check (org-indexing-satisfies-maxwell? 1 15 20 30 1000) => #f)
          (check (org-indexing-satisfies-maxwell? 0 600 500 100 1000) => #f)
          ;; F12: Hot-turn R1/AST Trigger Proposal Endorsement (`Proposer != Endorser`)
          (let* ((s-upd (gql-jump-plan-updated-snapshot plan-low))
                 (p-unique-repair (hot-r1-trigger-proposal #t 1 "bg-2" "implicit-needle" 'HOT_R1_TRIGGER #t #t 20 1000))
                 (p-ambiguous     (hot-r1-trigger-proposal #t 2 "bg-3" "implicit-needle" 'HOT_R1_TRIGGER #t #t 20 1000))
                 (p-hallucinated  (hot-r1-trigger-proposal #t 0 "bg-3" "ghost-id"        'HOT_R1_TRIGGER #t #t 20 1000))
                 (p-cycle         (hot-r1-trigger-proposal #t 0 "implicit-needle" "bg-2" 'HOT_R1_TRIGGER #t #t 20 1000))
                 (p-leak-primary  (hot-r1-trigger-proposal #t 0 "bg-3" "implicit-needle" 'HOT_R1_TRIGGER #t #f 20 1000)))
            (let-values (((ok1 _w1 s-end) (org-gql-endorse-hot-trigger-proposal s-upd p-unique-repair))
                         ((ok2 w2 _s2)    (org-gql-endorse-hot-trigger-proposal s-upd p-ambiguous))
                         ((ok3 w3 _s3)    (org-gql-endorse-hot-trigger-proposal s-upd p-hallucinated))
                         ((ok4 w4 _s4)    (org-gql-endorse-hot-trigger-proposal s-upd p-cycle))
                         ((ok5 w5 _s5)    (org-gql-endorse-hot-trigger-proposal s-upd p-leak-primary)))
              (check ok1 => #t)
              (check (org-snapshot-has-edge? s-end "bg-2" "implicit-needle" 'HOT_R1_TRIGGER) => #t)
              (check (org-snapshot-scc-zero? s-end) => #t)
              (check ok2 => #f) (check w2 => 'ambiguous-ast-repair-rejected)
              (check ok3 => #f) (check w3 => 'nonexistent-endpoint)
              (check ok4 => #f) (check w4 => 'scc-cycle-rejected)
              (check ok5 => #f) (check w5 => 'primary-stream-contamination-rejected)))
          ;; ICS-4: Deadband hysteresis
          (check (org-ics-resonance-step 2 0.50 0.20 0.80) => 2)
          (check (org-ics-resonance-step 2 0.85 0.20 0.80) => 1)
          (check (org-ics-resonance-step 2 0.15 0.20 0.80) => 3))))))
