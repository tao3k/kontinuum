;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Test (`ND-11a..11e`):
;;; POO Base-Profile Expert Core Partition, Targeted `/v1/models/warm`
;;; Base-Core Pre-Binding, Stratified `:gerbil-ascent` x ISO GQL Dynamic POO
;;; Overlay Expand/Remove, Miss-Density Adaptive Swaps, and Signed Sediment
;;; (`t/yanxu/Std/expert-base-core-and-ascent-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .o .mix)
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/profiles/inference/gemma-family
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/runtime/wavefront/expert-trigger
        :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader)

(export expert-base-core-and-ascent-pbt-test)

(def expert-base-core-and-ascent-pbt-test
  (test-suite "ND-11a..11e Base-Core, Ascent Expand/Remove & Semantic Neighbor PBT"

    (test-case "ND-11a: Two-zone POO Base-Core partition conserves UMA cap & never starves dynamic pool"
      (for-each
        (lambda (cap)
          (let* ((part (nd11-resolve-base-partition Gemma4Moe26BExpertResidencyProfile. cap))
                 (bc   (nd11-base-partition-base-core-cap part))
                 (dc   (nd11-base-partition-dynamic-pool-cap part))
                 (fl   (nd11-base-partition-floor-anchor-count part)))
            (check (<= bc cap) => #t)
            (check (= (+ bc dc) cap) => #t)
            (check (<= fl bc) => #t)
            (when (>= cap 12)
              (check (>= dc 12) => #t))))
        '(0 4 12 20 29 54 64 128))
      ;; RED-NEG-ND11-1: adversarial 100% base-ratio POO override cannot starve `min-dynamic-slots`!
      (let* ((evil (.mix (.o base-core-ratio-q16: 65536 min-dynamic-slots: 12)
                         Gemma4Moe26BExpertResidencyProfile.))
             (p29  (nd11-resolve-base-partition evil 29)))
        (check (nd11-base-partition-base-core-cap p29) => 17)
        (check (nd11-base-partition-dynamic-pool-cap p29) => 12)))

    (test-case "ND-11b: Targeted Base-Core warm rejects blind whole-file linear wiring (RED-NEG-ND11-8)"
      (check (nd11-warm-base-core-admissible? 30 54 22 22 1320 #f) => #t)
      (check (nd11-warm-base-core-admissible? 30 54 22 22 1320 #t) => #f)
      (check (nd11-warm-base-core-admissible? 30 29 12 13 780 #f) => #f)
      (check (nd11-warm-base-core-admissible? 30 29 12 12 721 #f) => #f))

    (test-case "ND-11c: Live :gerbil-ascent stratified Datalog disjointness & explicit POO Remove guards"
      (let ((rep (ascent-analyze-causal-experts
                   '(e1 e2 e3 e4 e5 e6)
                   '(e1 e2)          ;; Base-Core immutable floor anchors
                   '(e3)             ;; Base-Core pinned
                   '()
                   '(e4 e5)          ;; active dynamic overlay
                   '(e5 e6)          ;; retracted overlay -> e5 is retracted, e6 is safe_evict!
                   '(e4))))
        (check (and (memq 'e1 (causal-expert-trigger-report-must-pin rep)) #t) => #t)
        (check (and (memq 'e4 (causal-expert-trigger-report-causal-active rep)) #t) => #t)
        (check (and (memq 'e5 (causal-expert-trigger-report-retracted-cone rep)) #t) => #t)
        ;; Lean Theorem 16: `safe_evict` strictly disjoint from `must_pin ∪ causal_active`!
        (for-each
          (lambda (e)
            (check (memq e (causal-expert-trigger-report-must-pin rep)) => #f)
            (check (memq e (causal-expert-trigger-report-causal-active rep)) => #f))
          (causal-expert-trigger-report-safe-evict rep))
        (check (and (memq 'e5 (causal-expert-trigger-report-safe-evict rep)) #t) => #t)
        (check (and (memq 'e6 (causal-expert-trigger-report-safe-evict rep)) #t) => #t))
      ;; RED-NEG-ND11-2 & RED-NEG-ND11-3: floor slot, Base-Core slot, and in-flight GPU slot rejected!
      (check (nd11-explicit-remove-admissible? 14 12 29 20 #f #f #f #t 5 10 4 11) => #t)
      (check (nd11-explicit-remove-admissible? 14 12 29 20 #t #f #f #t 5 10 4 11) => #f)
      (check (nd11-explicit-remove-admissible? 10 12 29 20 #f #f #f #t 5 10 4 11) => #f)
      (check (nd11-explicit-remove-admissible? 15 12 29 20 #f #f #f #t 11 10 4 11) => #f)
      (check (nd11-post-remove-live-slots 20 #t) => 19))

    (test-case "ND-11c: Cold-start ISO GQL semantic neighbor extractor blocks SUPERSEDES/CONTRADICTS/shadowed (RED-NEG-ND11-4)"
      (let* ((n1 (make-epistemic-org-node "sec-a" #f "sec-a" 1 1 "A" '("reactor" "coolant") '() '() '() '() #f
                                          +EPISTEMIC-MODE-COMMITTED+ 0 1 999 10 1 "t1" 10 10 10 '()))
             (n2 (make-epistemic-org-node "sec-b" #f "sec-b" 1 1 "B" '("optical") '() '() '() '() #f
                                          +EPISTEMIC-MODE-COMMITTED+ 0 1 999 10 1 "t1" 10 10 10 '()))
             (n3 (make-epistemic-org-node "sec-c" #f "sec-c" 1 1 "C" '("reactor") '() '() '() '() #f
                                          +EPISTEMIC-MODE-COMMITTED+ 0 1 999 10 1 "t1" 10 10 10 '()))
             (n4 (make-epistemic-org-node "sec-bad-sup" #f "sec-bad-sup" 1 1 "Sup" '() '() '() '() '() #f
                                          +EPISTEMIC-MODE-COMMITTED+ 0 1 999 10 1 "t1" 10 10 10 '()))
             (n5 (make-epistemic-org-node "sec-bad-ten" #f "sec-bad-ten" 1 1 "OtherTenant" '("reactor") '() '() '() '() #f
                                          +EPISTEMIC-MODE-COMMITTED+ 0 1 999 10 1 "t2" 10 10 10 '()))
             (e1 (make-epistemic-lateral-edge "sec-a" "sec-b" 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 999 10))
             (e2 (make-epistemic-lateral-edge "sec-a" "sec-bad-sup" 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 1 999 10))
             (nht (let ((t (make-hash-table)))
                    (for-each (lambda (n) (hash-put! t (epistemic-org-node-id n) n)) (list n1 n2 n3 n4 n5))
                    t))
             (idx (epistemic-build-org-graph-index (make-epistemic-org-graph (list n1 n2 n3 n4 n5) (list e1 e2) nht)))
             (th  (expert-fnv64-string "t1"))
             (nbr (expert-extract-semantic-neighbors idx '("sec-a") '() '() '() th 1 0 20480))
             (ids (map car nbr)))
        (check (and (member "sec-b" ids) #t) => #t)
        (check (and (member "sec-c" ids) #t) => #t)
        (check (member "sec-bad-sup" ids) => #f)
        (check (member "sec-bad-ten" ids) => #f)))

    (test-case "ND-11d & ND-11e: Adaptive swap cap, same-cut hysteresis, sediment fence & 0-ULP offsets (RED-NEG-ND11-5..7)"
      ;; Adaptive layer cap
      (check (nd11-adaptive-layer-swap-cap 0 100 48 4) => 0)
      (check (nd11-adaptive-layer-swap-cap 90 100 2 4) => 2)
      (check (<= (nd11-adaptive-layer-swap-cap 50 100 48 4) 4) => #t)
      ;; Same-cut hysteresis
      (check (nd11-same-cut-noop-skip? 42 42 1 1 0 0 2 1 1 1 3 3) => #t)
      (check (nd11-same-cut-noop-skip? 42 42 1 1 0 0 2 3 1 1 3 3) => #f)
      (check (nd11-same-cut-noop-skip? 42 42 1 1 0 0 2 1 1 1 3 4) => #f)
      ;; Signed sediment fail-closed isolation
      (check (nd11-sediment-load-admissible? 1 1001 1001 30 30 128 128 #t 0 99 0 5 0 2) => #t)
      (check (nd11-sediment-load-admissible? 1 1001 2002 30 30 128 128 #t 7 7 1 1 0 0) => #f)
      (check (nd11-sediment-load-admissible? 1 1001 1001 30 30 128 128 #f 7 8 1 1 0 0) => #f)
      (check (nd11-sediment-load-admissible? 1 1001 1001 30 30 128 128 #f 7 7 1 2 0 0) => #f)
      ;; 0-ULP disjoint byte offsets
      (check (< (+ (nd11-slice-byte-off 4096 5 1048576) 1048576)
                (nd11-slice-byte-off 4096 7 1048576)) => #t))))
