;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Test Suite for Constitutional Law 10:
;;;   - `reasoning/temporal-causality/epistemic-causal-cut.ss`
;;;   - `reasoning/temporal-causality/epistemic-causal-admission-gate.ss`
;;; Strictly zero runtime/external-library imports.

(import :std/test
        :std/list/list
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate)

(export epistemic-causal-cut-admission-pure-pbt-test)

(def (%build-million-token-causal-graph)
  (let* ((nodes '())
         (edges '())
         (nht   (make-hash-table))
         (push-n!
          (lambda (id pid sub lv strat title tags raw-b auth)
            (let ((nd (make-epistemic-org-node
                        id pid sub lv strat title tags '() '() '() '() #t
                        +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1 auth "tenant-alpha"
                        raw-b raw-b raw-b '())))
              (hash-put! nht id nd)
              (set! nodes (cons nd nodes)))))
         (push-e!
          (lambda (s d rel)
            (set! edges (cons (make-epistemic-lateral-edge
                                s d rel +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1)
                              edges)))))
    (push-n! "sec-anchor"      #f                "sec-anchor" 1 0 "Mission Charter"       '("anchor") 240  2)
    (push-n! "sec-shared-root" "sec-anchor"      "sec-anchor" 2 1 "Shared Telemetry Root" '("core")   320  2)
    (push-n! "sec-draft-v1"    "sec-shared-root" "sec-anchor" 3 1 "Obsolete Draft V1"     '("draft")  640  0)
    (push-n! "sec-override-v2" "sec-shared-root" "sec-anchor" 3 1 "Authoritative V2"      '("auth")   360  3)
    (push-n! "sec-branch-l"    "sec-shared-root" "sec-anchor" 3 1 "Left Causal Limb"      '("prop")   320  2)
    (push-n! "sec-branch-r"    "sec-shared-root" "sec-anchor" 3 1 "Right Causal Limb"     '("cryo")   320  2)
    (push-n! "sec-conclusion"  "sec-anchor"      "sec-anchor" 2 1 "Final Diamond Verdict" '("verdict") 360 3)
    (push-e! "sec-shared-root" "sec-branch-l"   'depends-on)
    (push-e! "sec-shared-root" "sec-branch-r"   'depends-on)
    (push-e! "sec-branch-l"    "sec-conclusion" 'causes)
    (push-e! "sec-branch-r"    "sec-conclusion" 'causes)
    (push-e! "sec-override-v2" "sec-conclusion" 'supports)
    (push-e! "sec-override-v2" "sec-draft-v1"   'supersedes)
    (push-e! "sec-draft-v1"    "sec-conclusion" 'supports)
    (do ((i 0 (fx+ i 1))) ((fx>= i 2500))
      (let ((id (string-append "sec-archive-" (number->string i))))
        (push-n! id #f id 1 1 "Cold Archive Log" '("archive") 1680 1)))
    (epistemic-build-org-graph-index
      (make-epistemic-org-graph (reverse nodes) (reverse edges) nht))))

(def epistemic-causal-cut-admission-pure-pbt-test
  (test-suite "Constitutional Law 10 — Pure Epistemic Causal Cut & Anti-Chatter Gate PBT"

    (test-case "1. 1M+ logical corpus -> O(|Cut|) lazy uncompressed cut, diamond Nodup, shadowing & exact premise order"
      (let* ((idx   (%build-million-token-causal-graph))
             (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 4))
             (evals '())
             (plan  (epistemic-resolve-causal-cut
                      idx ctx "MATCH (n:OrgHeadline) WHERE n.id = 'sec-conclusion' RETURN n.id"
                      max-hops: 4
                      materialize-fn: (lambda (uid _nd)
                                        (set! evals (cons uid evals))
                                        (cons uid "verbatim-uncompressed")))))
        (check (epistemic-causal-cut-plan-admitted? plan) => #t)
        (check (fx>= (epistemic-causal-cut-plan-logical-est-tokens plan) 1000000) => #t)
        (check evals => '())
        (check (fl> (epistemic-causal-cut-plan-skipped-logical-pct plan) 99.9) => #t)
        (check (fx< (epistemic-causal-cut-plan-active-cut-est-tokens plan) 1000) => #t)
        (check (epistemic-causal-cut-plan-summary-loss-tokens plan) => 0)
        (let ((mnt (epistemic-causal-cut-plan-mount-order-ids plan)))
          (check (length (filter (lambda (id) (string=? id "sec-shared-root")) mnt)) => 1)
          (check (and (member "sec-draft-v1" (epistemic-causal-cut-plan-shadowed-ids plan)) #t) => #t)
          (check (not (member "sec-draft-v1" mnt)) => #t)
          (check (and (member "sec-override-v2" mnt) #t) => #t)
          (check (and (member "sec-branch-l" mnt) #t) => #t)
          (check (and (member "sec-branch-r" mnt) #t) => #t)
          (check (and (member "sec-conclusion" mnt) #t) => #t)
          (check (epistemic-verify-causal-mount-order
                   mnt (epistemic-causal-cut-plan-causal-edges-in-cut plan)) => #t)
          ;; Out-of-order dependent-before-premise mount order MUST be rejected!
          (check (epistemic-verify-causal-mount-order
                   (reverse mnt) (epistemic-causal-cut-plan-causal-edges-in-cut plan)) => #f)
          ;; On-demand materialization runs at most once per active node and never touches shadowed/archive nodes
          (for-each (lambda (id) (epistemic-demand-causal-node-slab! plan id)) mnt)
          (for-each (lambda (id) (epistemic-demand-causal-node-slab! plan id)) mnt)
          (check (length evals) => (length mnt))
          (check (not (member "sec-draft-v1" evals)) => #t)
          (check (not (member "sec-archive-0" evals)) => #t))))

    (test-case "2. Tenant MVCC isolation & external defeat stripping in causal cut"
      (let* ((idx   (%build-million-token-causal-graph))
             (other (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-other" 4))
             (plan0 (epistemic-resolve-causal-cut
                      idx other "MATCH (n:OrgHeadline) WHERE n.id = 'sec-conclusion' RETURN n.id"
                      max-hops: 4))
             (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 4))
             (defp  (epistemic-resolve-causal-cut
                      idx ctx "MATCH (n:OrgHeadline) WHERE n.id = 'sec-conclusion' RETURN n.id"
                      max-hops: 4
                      external-defeats: '(("sec-branch-r" 3 "graduated-rule-defeat" "rule-r1")))))
        (check (epistemic-causal-cut-plan-mount-order-ids plan0) => '())
        (check (epistemic-causal-cut-plan-active-cut-est-tokens plan0) => 0)
        (check (not (member "sec-branch-r" (epistemic-causal-cut-plan-mount-order-ids defp))) => #t)
        (check (and (member "sec-branch-l" (epistemic-causal-cut-plan-mount-order-ids defp)) #t) => #t))
      ;; Transitive DRed retirement pulls upstream verified fix across `mitigates` edge
      ;; Use stratum 1 for `n-fix` and `max-hops: 0` so `n-fix` is ONLY reachable via `pull-challengers!`!
      (let* ((n-fix (make-epistemic-org-node
                      "sec-fix" #f "sec-fix" 1 1 "Upstream Fix" '("fix") '() '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1 3 "tenant-alpha" 120 120 120 '()))
             (n-bug (make-epistemic-org-node
                      "sec-bug" #f "sec-bug" 1 1 "Old Bug" '("bug") '() '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1 2 "tenant-alpha" 120 120 120 '()))
             (n-wa  (make-epistemic-org-node
                      "sec-wa" #f "sec-wa" 1 1 "Stale Workaround" '("wa") '() '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1 1 "tenant-alpha" 120 120 120 '()))
             (e1    (make-epistemic-lateral-edge "sec-fix" "sec-bug" 'resolves +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1))
             (e2    (make-epistemic-lateral-edge "sec-bug" "sec-wa" 'mitigates +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1))
             (nht   (make-hash-table)))
        (for-each (lambda (n) (hash-put! nht (epistemic-org-node-id n) n)) (list n-fix n-bug n-wa))
        (let* ((tidx  (epistemic-build-org-graph-index
                        (make-epistemic-org-graph (list n-fix n-bug n-wa) (list e1 e2) nht)))
               (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 4))
               (tplan (epistemic-resolve-causal-cut
                        tidx ctx "MATCH (n:OrgHeadline) WHERE n.id = 'sec-wa' RETURN n.id"
                        max-hops: 0)))
          (check (and (member "sec-fix" (epistemic-causal-cut-plan-mount-order-ids tplan)) #t) => #t)
          (check (not (member "sec-wa" (epistemic-causal-cut-plan-mount-order-ids tplan))) => #t))))

    (test-case "3. Output-side Anti-Chatter Causal Admission Gate over 50 noisy turns"
      (let* ((known (make-hash-table))
             (chatter-lines
               (string-append
                 "Sure! I would be happy to help you analyze this interesting question today.\n"
                 "Let me think carefully about all the different ways we might phrase this.\n"
                 "As mentioned earlier, everything looks generally reasonable at first glance.\n"
                 "Thank you for your patience while I organize my thoughts nicely.\n"))
             (causal-lines
               (string-append
                 "ENRICH EDGE sec-a1 -> sec-c2 SUPPORTS\n"
                 "causal-premise -> causal-effect\n"
                 "Measured cryo manifold sensor C2 temperature is 72.4 Kelvin at 4.1 bar.\n"
                 "#+BEGIN_SRC scheme\n(define (bus-margin v) (- 400 v))\n#+END_SRC\n"))
             (tot-admitted 0)
             (tot-evicted 0))
        (let ((r1 (epistemic-admit-turn-output-verbatim
                    (string-append chatter-lines causal-lines)
                    known-digests-ht: known
                    turn-section-id: "sec-turn-1"
                    parent-section-id: "sec-a1")))
          (check (length (causal-admission-receipt-admitted-segments r1)) => 4)
          (check (length (causal-admission-receipt-evicted-segments r1)) => 4)
          (check (causal-admission-receipt-chatter-in-gpu-kv-toks r1) => 0)
          (check (causal-admission-receipt-summary-loss-tokens r1) => 0)
          (check (string? (causal-admission-receipt-section-title r1)) => #t)
          (check (assoc "DEPENDS_ON" (causal-admission-receipt-section-properties r1)) => '("DEPENDS_ON" . "sec-a1"))
          (set! tot-admitted (fx+ tot-admitted (length (causal-admission-receipt-admitted-segments r1))))
          (set! tot-evicted (fx+ tot-evicted (length (causal-admission-receipt-evicted-segments r1)))))
        (do ((t 2 (fx+ t 1))) ((fx> t 50))
          (let ((rt (epistemic-admit-turn-output-verbatim
                      (string-append chatter-lines causal-lines)
                      known-digests-ht: known
                      turn-section-id: (string-append "sec-turn-" (number->string t)))))
            (check (length (causal-admission-receipt-admitted-segments rt)) => 0)
            (check (causal-admission-receipt-chatter-in-gpu-kv-toks rt) => 0)
            (set! tot-evicted (fx+ tot-evicted (length (causal-admission-receipt-evicted-segments rt))))))
        (check tot-admitted => 4)
        (check (fx> tot-evicted 300) => #t)))))
