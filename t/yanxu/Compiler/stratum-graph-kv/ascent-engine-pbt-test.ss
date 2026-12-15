;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases across 5
;;; properties) for Live Embedded `:gerbil-ascent` Semi-Naive Datalog C4
;;; Graph-KV Analyzer (`compiler/stratum-graph-kv/ascent-engine.ss`).

(import :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine)

(export ascent-live-pbt-test)

(def (%tuple-spec n)
  (pbt.make-specification
    (lambda (v) (and (list? v) (= (length v) n)))
    (lambda (v) (car v))))

;; Lightweight node vector: #(stratum suffix? parents deps supersedes)
(def (%mk-nd st suf ps ds sup) (vector st suf ps ds sup))
(def (%analyze tbl emit mut sh peers)
  (c4-ascent-analyze-table tbl emit mut sh peers
    (lambda (v) (vector-ref v 0))
    (lambda (v) (vector-ref v 1))
    (lambda (v) (vector-ref v 2))
    (lambda (v) (vector-ref v 3))
    (lambda (v) (vector-ref v 4))))

(def ascent-live-pbt-test
  (test-suite "PBT: Live Embedded :gerbil-ascent Datalog C4 Graph-KV Analysis"

    ;; Property 1 (40 cases): Transitive invalidation along arbitrary dep chains of length L
    ;; invalidates EVERY downstream node [mut_idx .. L-1] and ZERO upstream/sibling nodes.
    (test-case "PBT (40 cases): transitive causal invalidation cut completeness & precision"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 3 9)    ;; chain length L
                      (gen.generator-integer-range 0 8)    ;; raw mut idx
                      (gen.generator-integer-range 1 3)))) ;; independent sibling count
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((L (list-ref tc 0))
                         (midx (modulo (list-ref tc 1) L))
                         (nsib (list-ref tc 2))
                         (tbl (make-hash-table))
                         (emit '()))
                    (let lp ((i 0))
                      (when (< i L)
                        (let ((id (string-append "n" (number->string i)))
                              (prev (if (> i 0) (list (string-append "n" (number->string (- i 1)))) '())))
                          (hash-put! tbl id (%mk-nd (if (= i 0) 0 3) (= i 0) prev prev #f))
                          (set! emit (cons id emit))
                          (lp (+ i 1)))))
                    (let lp ((s 0))
                      (when (< s nsib)
                        (let ((sid (string-append "ind" (number->string s))))
                          (hash-put! tbl sid (%mk-nd 3 #f '("n0") '() #f))
                          (set! emit (cons sid emit))
                          (lp (+ s 1)))))
                    (let* ((m-id (string-append "n" (number->string midx)))
                           (rep (%analyze tbl emit (list m-id) 0 '()))
                           (invs (c4-ascent-analysis-invalidated-nodes rep)))
                      (and (null? (c4-ascent-analysis-cycle-nodes rep))
                           (= (length invs) (- L midx))
                           (let chk ((i 0))
                             (if (>= i L)
                               #t
                               (let* ((id (string-append "n" (number->string i)))
                                      (in? (and (member id invs) #t)))
                                 (and (eq? in? (>= i midx))
                                      (chk (+ i 1))))))
                           (let chk-s ((s 0))
                             (if (>= s nsib)
                               #t
                               (and (not (member (string-append "ind" (number->string s)) invs))
                                    (chk-s (+ s 1)))))))))
                (%tuple-spec 3) name: 'ascent-live-transitive-invalidation cases: 40 seed: 20261221)))
        (require-passed rep)))

    ;; Property 2 (40 cases): Stratified-negation Tier-2 PIC gate admits ONLY Stratum>=3,
    ;; non-suffix, uncoupled, non-invalidated view members.
    (test-case "PBT (40 cases): stratified-negation Tier-2 PIC causal-independence gate"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 4)    ;; candidate stratum
                      (gen.generator-integer-range 0 1)    ;; suffix?
                      (gen.generator-integer-range 0 1)    ;; has dep?
                      (gen.generator-integer-range 0 1)    ;; mutated?
                      (gen.generator-integer-range 0 1)))) ;; in-view?
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((st (list-ref tc 0))
                         (suf? (= (list-ref tc 1) 1))
                         (dep? (= (list-ref tc 2) 1))
                         (mut? (= (list-ref tc 3) 1))
                         (in-v? (= (list-ref tc 4) 1))
                         (tbl (make-hash-table)))
                    (hash-put! tbl "sp" (%mk-nd 0 #t '() '() #f))
                    (hash-put! tbl "cand" (%mk-nd st suf? '("sp") (if dep? '("sp") '()) #f))
                    (let* ((emit (if in-v? '("sp" "cand") '("sp")))
                           (muts (if mut? '("cand") '()))
                           (rep (%analyze tbl emit muts 0 '()))
                           (admitted? (and (member "cand" (c4-ascent-analysis-pic-eligible-nodes rep)) #t))
                           (expected? (and in-v? (not suf?) (>= st 3) (not dep?) (not mut?))))
                      (eq? admitted? expected?))))
                (%tuple-spec 5) name: 'ascent-live-pic-stratified-negation cases: 40 seed: 20261222)))
        (require-passed rep)))

    ;; Property 3 (40 cases): Cycle detection finds ALL members of arbitrary length-K directed cycles
    ;; and returns empty on all DAGs.
    (test-case "PBT (40 cases): transitive cycle_node detection completeness on K-cycles"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 7)    ;; cycle length K
                      (gen.generator-integer-range 0 1)))) ;; close cycle?
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((k (car tc))
                         (close? (= (cadr tc) 1))
                         (tbl (make-hash-table))
                         (emit '()))
                    (let lp ((i 0))
                      (when (< i k)
                        (let* ((id (string-append "c" (number->string i)))
                               (nxt (if (< (+ i 1) k)
                                      (list (string-append "c" (number->string (+ i 1))))
                                      (if close? '("c0") '()))))
                          (hash-put! tbl id (%mk-nd 3 #f nxt '() #f))
                          (set! emit (cons id emit))
                          (lp (+ i 1)))))
                    (let* ((rep (%analyze tbl emit '() 0 '()))
                           (cycs (c4-ascent-analysis-cycle-nodes rep)))
                      (if close?
                        (= (length cycs) k)
                        (null? cycs)))))
                (%tuple-spec 2) name: 'ascent-live-cycle-detection cases: 40 seed: 20261223)))
        (require-passed rep)))

    ;; Property 4 (40 cases): Dead override detection reports superseded node IFF both
    ;; `newer` and `older` remain present in the active view.
    (test-case "PBT (40 cases): active-view dead_override exactness"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 1)    ;; older in view?
                      (gen.generator-integer-range 0 1)    ;; newer in view?
                      (gen.generator-integer-range 1 50)))) ;; version tag
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((old-in? (= (list-ref tc 0) 1))
                         (new-in? (= (list-ref tc 1) 1))
                         (tbl (make-hash-table)))
                    (hash-put! tbl "old" (%mk-nd 3 #f '() '() #f))
                    (hash-put! tbl "new" (%mk-nd 3 #f '("old") '("old") "old"))
                    (let* ((emit (append (if old-in? '("old") '())
                                         (if new-in? '("new") '())))
                           (rep (%analyze tbl emit '() 0 '()))
                           (deads (c4-ascent-analysis-dead-overrides rep)))
                      (if (and old-in? new-in?)
                        (equal? deads '("old"))
                        (null? deads)))))
                (%tuple-spec 3) name: 'ascent-live-dead-override cases: 40 seed: 20261224)))
        (require-passed rep)))

    ;; Property 5 (40 cases): Cross-session shared_spine_peer discovers ONLY positive
    ;; matching Spine hashes and rejects zero/non-matching peer hashes.
    (test-case "PBT (40 cases): cross-session shared_spine_peer exactness & zero-hash guard"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 5)    ;; cur-hash (0 = unhashed)
                      (gen.generator-integer-range 1 5)    ;; peer-a hash
                      (gen.generator-integer-range 1 5)    ;; peer-b hash
                      (gen.generator-integer-range 1 5)))) ;; peer-c hash
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((ch (list-ref tc 0))
                         (pa (list-ref tc 1))
                         (pb (list-ref tc 2))
                         (pc (list-ref tc 3))
                         (tbl (make-hash-table)))
                    (hash-put! tbl "r" (%mk-nd 0 #t '() '() #f))
                    (let* ((peers (list (cons "peer-a" pa) (cons "peer-b" pb) (cons "peer-c" pc)))
                           (rep (%analyze tbl '("r") '() ch peers))
                           (found (c4-ascent-analysis-shared-spine-peers rep))
                           (exp (if (= ch 0)
                                  '()
                                  (append (if (= pa ch) '("peer-a") '())
                                          (if (= pb ch) '("peer-b") '())
                                          (if (= pc ch) '("peer-c") '())))))
                      (equal? found exp))))
                (%tuple-spec 4) name: 'ascent-live-shared-spine-peers cases: 40 seed: 20261225)))
        (require-passed rep)))))
