;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for Constitutional Law 19 Delta-Chain Compaction & Causal Focal
;;; Isolation Policy (`reasoning/temporal-causality/epistemic-compaction-focal-policy.ss`).
;;; Zero runtime/FFI/disk I/O dependencies.

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-compaction-focal-policy)

(export epistemic-compaction-focal-pure-pbt-test)

(def (%mk-node id parent-id stratum auth body (defeated? #f))
  (let ((rb (string-length body)))
    (make-epistemic-org-node
      id parent-id (or parent-id id) (if (fx= stratum 0) 1 2) stratum
      (string-append "Heading " id) '("pbt") '() '() '() '() #t
      (if defeated? +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ +EPISTEMIC-MODE-COMMITTED+)
      0 0 999999999999 100 auth "dom-law19" rb rb rb '())))

(def epistemic-compaction-focal-pure-pbt-test
  (test-suite "Constitutional Law 19 Delta Compaction & Causal Focal Policy Pure PBT"

    (test-case "Compaction verdict enforces all 10 fail-closed guards and threshold trigger"
      ;; Happy-path admitted O(K) -> O(1) compaction
      (let ((ok-v (delta-compaction-evaluate
                    DeltaChainCompactionPolicy.
                    8 1 #t 0 12 12 0 3 4 0 2 2 #t #t #t)))
        (check (delta-compaction-verdict-admitted? ok-v) => #t)
        (check (delta-compaction-verdict-reason ok-v) => 'delta-chain-compacted-o1-admitted)
        (check (delta-compaction-verdict-chain-depth-before ok-v) => 8)
        (check (delta-compaction-verdict-chain-depth-after ok-v) => 1)
        (check (delta-compaction-verdict-historical-base-rewritten ok-v) => 0)
        (check (pair? (delta-compaction-verdict-observed-slots ok-v)) => #t))
      ;; All 10 fail-closed rejection branches
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 1 1 #t 0 5 5 0 0 0 0 1 1 #t #t #t))
             => 'chain-depth-below-compaction-minimum)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 2 #t 0 5 5 0 0 0 0 1 1 #t #t #t))
             => 'compacted-depth-not-one)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #f 0 5 5 0 0 0 0 1 1 #t #t #t))
             => 'compacted-parent-not-base-cid)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #t 64 5 5 0 0 0 0 1 1 #t #t #t))
             => 'historical-base-mutated-on-compaction)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #t 0 5 5 0 0 0 1 1 1 #t #t #t))
             => 'zombie-revived-in-compacted-chunk)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #t 0 5 4 0 0 0 0 1 1 #t #t #t))
             => 'verbatim-summary-loss-on-compaction)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #t 0 5 5 16 0 0 0 1 1 #t #t #t))
             => 'verbatim-summary-loss-on-compaction)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #t 0 5 5 0 0 0 0 2 1 #t #t #t))
             => 'verified-law12-rule-dropped-on-compaction)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #t 0 5 5 0 0 0 0 1 1 #f #t #t))
             => 'monotonic-defeat-set-broken)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #t 0 5 5 0 0 0 0 1 1 #t #f #t))
             => 'ref-swapped-before-child-commit)
      (check (delta-compaction-verdict-reason
               (delta-compaction-check-verdict 8 1 #t 0 5 5 0 0 0 0 1 1 #t #t #f))
             => 'atomic-delta-ref-swap-failed)
      ;; Trigger threshold boundary & fallback to default threshold (8) when opt < 2 or #f
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 7 8) => #f)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 8 8) => #t)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 2 2) => #t)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 1 2) => #f)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 7 1) => #f)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 8 1) => #t)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 7 #f) => #f)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 9 #f) => #t))

    (test-case "Causal focal partitioner isolates siblings without destruction and bounds hops"
      (let* ((n-grand   (%mk-node "sec-grandparent" #f 1 3 "Grandparent root premise."))
             (n-parent  (%mk-node "sec-injector-parent" "sec-grandparent" 1 2 "Plasma bus lineage."))
             (n-inject  (%mk-node "sec-delta-injector" "sec-injector-parent" 0 2 "515 Volts 31.2 mg/s."))
             (n-reactor (%mk-node "sec-reactor-spec" #f 0 3 "340 Volts 14.5 mg/s."))
             (n-optical (%mk-node "sec-delta-optical" #f 0 2 "880 nm 12.4 GHz."))
             (n-dead    (%mk-node "sec-defeated-old" #f 1 1 "Obsolete 110 Volts." #t))
             (nodes     (list n-grand n-parent n-inject n-reactor n-optical n-dead))
             (nht       (let ((h (make-hash-table)))
                          (for-each (lambda (n) (hash-put! h (epistemic-org-node-id n) n)) nodes)
                          h))
             (edges     (list (make-epistemic-lateral-edge
                                "sec-injector-parent" "sec-delta-injector" 'supports
                                +EPISTEMIC-MODE-COMMITTED+ 0 0 999999999999 100)
                              (make-epistemic-lateral-edge
                                "sec-defeated-old" "sec-delta-injector" 'defeats
                                +EPISTEMIC-MODE-COMMITTED+ 0 0 999999999999 100)))
             (idx       (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges nht)))
             (ctx       (make-epistemic-mvcc-query-ctx 200 200 0 "dom-law19" 4))
             (plan-full (causal-focal-compute-isolation-plan
                          CausalFocalIsolationPolicy. idx ctx '(id "sec-delta-injector") '() 4 5 0))
             (plan-hop1 (causal-focal-compute-isolation-plan
                          CausalFocalIsolationPolicy. idx ctx '(id "sec-delta-injector") '() 1 5 0))
             (plan-rx   (causal-focal-compute-isolation-plan
                          CausalFocalIsolationPolicy. idx ctx '(id "sec-reactor-spec") '() 4 5 0))
             (plan-bad  (causal-focal-compute-isolation-plan
                          CausalFocalIsolationPolicy. idx ctx '(id "sec-nonexistent") '() 4 5 0)))
        ;; Full 4-hop causal spine includes grandparent + parent + target, excludes defeated & siblings
        (check (causal-focal-isolation-plan-admitted? plan-full) => #t)
        (check (causal-focal-isolation-plan-focal-causal-spine-ids plan-full)
               => '("sec-grandparent" "sec-injector-parent" "sec-delta-injector"))
        (check (and (member "sec-reactor-spec" (causal-focal-isolation-plan-isolated-non-causal-ids plan-full)) #t) => #t)
        (check (and (member "sec-delta-optical" (causal-focal-isolation-plan-isolated-non-causal-ids plan-full)) #t) => #t)
        (check (causal-focal-isolation-plan-focal-sibling-overlap plan-full) => 0)
        (check (causal-focal-isolation-plan-defeated-in-focal plan-full) => 0)
        (check (causal-focal-isolation-plan-sibling-bleed-tokens plan-full) => 0)
        (check (causal-focal-isolation-plan-sibling-persistent-destruction plan-full) => 0)
        (check (causal-focal-isolation-plan-prompt-injected? plan-full) => #f)
        (check (fx>= (causal-focal-isolation-plan-effective-cert-floor-rank plan-full) 1) => #t)
        ;; max-hops=1 truncates grandparent out of focal spine
        (check (causal-focal-isolation-plan-admitted? plan-hop1) => #t)
        (check (causal-focal-isolation-plan-focal-causal-spine-ids plan-hop1)
               => '("sec-injector-parent" "sec-delta-injector"))
        ;; Non-destructive ephemeral isolation: sibling sec-reactor-spec remains intact
        (check (causal-focal-isolation-plan-admitted? plan-rx) => #t)
        (check (causal-focal-isolation-plan-focal-causal-spine-ids plan-rx) => '("sec-reactor-spec"))
        ;; Higher caller floor strictly above MoE global union-bound floor remains admitted
        (let ((plan-hi (causal-focal-compute-isolation-plan
                         CausalFocalIsolationPolicy. idx ctx '(id "sec-delta-injector") '() 4 5 2)))
          (check (causal-focal-isolation-plan-admitted? plan-hi) => #t)
          (check (causal-focal-isolation-plan-effective-cert-floor-rank plan-hi) => 2))
        ;; Unmatched query rejects cleanly
        (check (causal-focal-isolation-plan-admitted? plan-bad) => #f)))

    (test-case "Super32 disjoint block mask protects spine block 0 and focal overlaps with zero reprefill"
      (let* ((spans '(("sec-reactor-spec"   0   70)
                      ("sec-delta-injector" 64 128)
                      ("sec-delta-optical" 128 192)
                      ("sec-empty-span"     96  96)
                      ("sec-neg-span"       -4  32)))
             (mplan (super32-focal-compute-mask-plan
                      CausalFocalIsolationPolicy. spans
                      '("sec-delta-injector")
                      '("sec-reactor-spec" "sec-delta-optical" "sec-empty-span" "sec-neg-span")
                      5 0)))
        (check (super32-focal-mask-plan-admitted? mplan) => #t)
        (check (super32-focal-mask-plan-reason mplan) => 'super32-focal-mask-admitted)
        (check (super32-focal-mask-plan-spine-block0-excluded? mplan) => #f)
        (check (super32-focal-mask-plan-focal-exclude-overlap mplan) => 0)
        (check (super32-focal-mask-plan-reprefill-tokens mplan) => 0)
        (check (super32-focal-mask-plan-cpu-tape-recompiles mplan) => 0)
        (check (super32-focal-mask-plan-focal-anchor-blocks mplan) => '(0 2 3))
        (check (super32-focal-mask-plan-exclude-sibling-blocks mplan) => '(1 4 5))
        (check (pair? (super32-focal-mask-plan-observed-slots mplan)) => #t)))))
