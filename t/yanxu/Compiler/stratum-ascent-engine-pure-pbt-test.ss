;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Mutation-Killing Test Suite for
;;; `compiler/stratum-graph-kv/ascent-engine.ss`
;;; (Target: `stratum-ascent-engine`).

(import :std/test
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine)

(export stratum-ascent-engine-pure-pbt-test)

(def (%analyze tbl emits muts sh peers)
  (c4-ascent-analyze-table
    tbl emits muts sh peers
    (lambda (n) (vector-ref n 0))
    (lambda (n) (vector-ref n 1))
    (lambda (n) (vector-ref n 2))
    (lambda (n) (vector-ref n 3))
    (lambda (n) (vector-ref n 4))))

(def stratum-ascent-engine-pure-pbt-test
  (test-suite "stratum-ascent-engine pure PBT"
    (test-case "semi-naive Datalog computes exact cycles, transitive invalidation, PIC gate, 2-hop dead overrides, and COW peers"
      (c4-ascent-memo-reset!)
      (let ((tbl (make-hash-table)))
        ;; Node tuple: #(stratum suffix? parents deps supersedes)
        (hash-put! tbl "cyc-a" (vector 2 #f '("cyc-b") '() #f))
        (hash-put! tbl "cyc-b" (vector 2 #f '("cyc-a") '() #f))
        (hash-put! tbl "m-root" (vector 2 #f '() '() #f))
        (hash-put! tbl "m-mid"  (vector 2 #f '() '() "m-root"))
        (hash-put! tbl "m-leaf" (vector 3 #f '() '("m-mid") #f))
        (hash-put! tbl "v1"     (vector 2 #f '() '() #f))
        (hash-put! tbl "v2"     (vector 2 #f '() '() "v1"))
        (hash-put! tbl "v3"     (vector 2 #f '() '() "v2"))
        (hash-put! tbl "pic-ok"      (vector 3 #f '() '() #f))
        (hash-put! tbl "pic-s2"      (vector 2 #f '() '() #f))
        (hash-put! tbl "pic-suffix"  (vector 3 #t '() '() #f))
        (hash-put! tbl "pic-coupled" (vector 3 #f '() '("pic-s2") #f))
        (let ((ans (%analyze tbl
                             '("cyc-a" "m-root" "m-leaf" "v1" "v3" "pic-ok" "pic-s2" "pic-suffix" "pic-coupled")
                             '("m-root")
                             9001
                             '(("peer-match" . 9001) ("peer-diff" . 9002) ("peer-zero" . 0) ("" . 9001)))))
          (check (c4-ascent-analysis-cycle-nodes ans) => '("cyc-a" "cyc-b"))
          (check (c4-ascent-analysis-invalidated-nodes ans) => '("m-leaf" "m-mid" "m-root"))
          (check (c4-ascent-analysis-dead-overrides ans) => '("v1"))
          (check (c4-ascent-analysis-pic-eligible-nodes ans) => '("pic-ok"))
          (check (c4-ascent-analysis-shared-spine-peers ans) => '("peer-match"))
          (check (> (c4-ascent-analysis-edb-fact-count ans) 20) => #t)
          ;; Memo stats: 1 miss, then exact second call hits cache
          (let ((st1 (c4-ascent-memo-stats)))
            (check (hash-get st1 "memo_misses") => 1)
            (check (hash-get st1 "memo_hits") => 0))
          (let ((ans2 (%analyze tbl
                                '("pic-coupled" "pic-suffix" "pic-s2" "pic-ok" "v3" "v1" "m-leaf" "m-root" "cyc-a")
                                '("m-root")
                                9001
                                '(("peer-diff" . 9002) ("peer-match" . 9001)))))
            ;; Canonical order-independent EDB key yields exact memo hit!
            (check (c4-ascent-analysis-pic-eligible-nodes ans2) => '("pic-ok"))
            (let ((st2 (c4-ascent-memo-stats)))
              (check (hash-get st2 "memo_misses") => 1)
              (check (hash-get st2 "memo_hits") => 1))))))

    (test-case "bounded 64-entry FIFO memo eviction and memo-reset! epoch fencing"
      (c4-ascent-memo-reset!)
      (let ((mk-tbl (lambda (k)
                      (let ((t (make-hash-table)))
                        (hash-put! t (string-append "n" (number->string k))
                                   (vector 3 #f '() '() #f))
                        t))))
        ;; Fill 65 distinct graphs -> entry 0 evicted by single-entry FIFO at cap=64
        (do ((k 0 (fx+ k 1))) ((fx>= k 65))
          (let ((id (string-append "n" (number->string k))))
            (let ((a (%analyze (mk-tbl k) (list id) '() 0 '())))
              (check (c4-ascent-analysis-pic-eligible-nodes a) => (list id)))))
        (let ((st-fill (c4-ascent-memo-stats)))
          (check (hash-get st-fill "memo_misses") => 65)
          (check (hash-get st-fill "memo_hits") => 0))
        ;; Entry 1 and Entry 64 are BOTH still resident (proves cap=64, not cap=1!) -> 2 hits
        (%analyze (mk-tbl 1) '("n1") '() 0 '())
        (%analyze (mk-tbl 64) '("n64") '() 0 '())
        (check (hash-get (c4-ascent-memo-stats) "memo_hits") => 2)
        (check (hash-get (c4-ascent-memo-stats) "memo_misses") => 65)
        ;; Entry 0 was evicted -> miss (66)
        (%analyze (mk-tbl 0) '("n0") '() 0 '())
        (check (hash-get (c4-ascent-memo-stats) "memo_misses") => 66)
        ;; Canonical EDB memo key MUST distinguish supersedes field AND active-session-spines!
        (c4-ascent-memo-reset!)
        (let ((t-nosup (make-hash-table))
              (t-sup   (make-hash-table)))
          (hash-put! t-nosup "a" (vector 2 #f '() '() #f))
          (hash-put! t-nosup "b" (vector 2 #f '() '() #f))
          (hash-put! t-sup   "a" (vector 2 #f '() '() #f))
          (hash-put! t-sup   "b" (vector 2 #f '() '() "a"))
          (let* ((r1 (%analyze t-nosup '("a" "b") '() 555 '()))
                 (r2 (%analyze t-sup   '("a" "b") '() 555 '()))
                 (r3 (%analyze t-nosup '("a" "b") '() 555 '(("peer-x" . 555)))))
            (check (c4-ascent-analysis-dead-overrides r1) => '())
            (check (c4-ascent-analysis-dead-overrides r2) => '("a"))
            (check (c4-ascent-analysis-shared-spine-peers r1) => '())
            (check (c4-ascent-analysis-shared-spine-peers r3) => '("peer-x"))
            (check (hash-get (c4-ascent-memo-stats) "memo_misses") => 3)
            (check (hash-get (c4-ascent-memo-stats) "memo_hits") => 0)))
        ;; Reset clears hits, misses, and cached snapshots
        (c4-ascent-memo-reset!)
        (let ((st-rst (c4-ascent-memo-stats)))
          (check (hash-get st-rst "memo_hits") => 0)
          (check (hash-get st-rst "memo_misses") => 0))
        (%analyze (mk-tbl 0) '("n0") '() 0 '())
        (check (hash-get (c4-ascent-memo-stats) "memo_misses") => 1)))))
