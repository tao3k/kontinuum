;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/stratum-graph-kv/ascent-engine.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine)

(include "conformance-funflow-runner.ss")

;; Node descriptor: #(stratum suffix? parents deps supersedes)
(def (mk-nd st suf ps ds sup) (vector st suf ps ds sup))

(def (run-analyze tbl emit mut sh peers)
  (c4-ascent-analyze-table tbl emit mut sh peers
    (lambda (v) (vector-ref v 0))
    (lambda (v) (vector-ref v 1))
    (lambda (v) (vector-ref v 2))
    (lambda (v) (vector-ref v 3))
    (lambda (v) (vector-ref v 4))))

(.def (AscentEngineConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "stratum-ascent-engine-fixpoint-and-guard-safety"
  source-path:          "compiler/stratum-graph-kv/ascent-engine.ss"
  boundary-probe-id:    "stratum-ascent-engine-fixpoint-and-guard-safety:cycle-invalidation-pic-dedup-and-epoch-bounds"
  concurrency-probe-id: "stratum-ascent-engine-fixpoint-and-guard-safety:concurrent-8thread-analyze-and-memo-reset-storm"
  attack-probe-id:      "stratum-ascent-engine-fixpoint-and-guard-safety:attack:stale-post-reset-memo-or-negative-spine-hash-bypass"
  worker-threads:       8
  worker-iters:         6

  replay-state!:
  (lambda (st)
    (let ((nn (cf-jint (cf-jref st "activeNodes")))
          (ni (cf-jint (cf-jref st "invalidatedNodes")))
          (np (cf-jint (cf-jref st "picEligible")))
          (sh (cf-jint (cf-jref st "spineHash"))))
      (cf-assert-true! "trace-nonneg-sh" (fx>= sh 0))
      (when (fx> nn 0)
        (let ((tbl (make-hash-table)) (emit '()) (muts '()))
          (let lp ((i 0))
            (when (fx< i nn)
              (let ((id (string-append "n" (number->string i))))
                (hash-put! tbl id (mk-nd (if (fx< i (fx+ ni np)) 3 1) #f '() '() #f))
                (set! emit (cons id emit))
                (when (fx< i ni) (set! muts (cons id muts)))
                (lp (fx+ i 1)))))
          (let ((ans (run-analyze tbl emit muts sh (if (fx> sh 0) (list (cons "p1" sh)) '()))))
            (cf-assert-eq! "trace-invs" (length (c4-ascent-analysis-invalidated-nodes ans)) ni)
            (cf-assert-eq! "trace-pics" (length (c4-ascent-analysis-pic-eligible-nodes ans)) np))))))

  boundary-check!:
  (lambda ()
    (c4-ascent-memo-reset!)
    (let ((st0 (c4-ascent-memo-stats)))
      (cf-assert-eq! "reset-hits-0" (hash-ref st0 "memo_hits") 0)
      (cf-assert-eq! "reset-misses-0" (hash-ref st0 "memo_misses") 0))
    ;; 5-rule Datalog fixpoint + deduplicated canonical EDB key memo hit
    (let ((tbl (make-hash-table)))
      (hash-put! tbl "root" (mk-nd 0 #t '() '() #f))
      (hash-put! tbl "a"    (mk-nd 3 #f '("root") '("root") #f))
      (hash-put! tbl "b"    (mk-nd 3 #f '("a") '("a") #f))
      (hash-put! tbl "pic"  (mk-nd 3 #f '("root") '() #f))
      (hash-put! tbl "low"  (mk-nd 2 #f '("root") '() #f))
      (hash-put! tbl "v1"   (mk-nd 3 #f '("root") '() #f))
      (hash-put! tbl "v2"   (mk-nd 3 #f '("root") '() "v1"))
      (hash-put! tbl "v3"   (mk-nd 3 #f '("root") '() "v2"))
      (let* ((peers '(("peer-match" . 777) ("peer-other" . 888) ("peer-zero" . 0) ("" . 777)))
             (ans1 (run-analyze tbl '("root" "a" "b" "pic" "low" "v1" "v3" "pic") '("a" "a") 777 peers))
             (ans2 (run-analyze tbl '("root" "a" "b" "pic" "low" "v1" "v3") '("a") 777 peers)))
        (cf-assert-true! "ans1-struct" (c4-ascent-analysis? ans1))
        (cf-assert-eq! "dag-no-cycles" (c4-ascent-analysis-cycle-nodes ans1) '())
        (cf-assert-eq! "invs-a-b" (c4-ascent-analysis-invalidated-nodes ans1) '("a" "b"))
        (cf-assert-eq! "pic-only-pic" (c4-ascent-analysis-pic-eligible-nodes ans1) '("pic"))
        (cf-assert-eq! "dead-v1" (c4-ascent-analysis-dead-overrides ans1) '("v1"))
        (cf-assert-eq! "peer-match" (c4-ascent-analysis-shared-spine-peers ans1) '("peer-match"))
        (cf-assert-eq! "dedup-edb-count-eq"
          (c4-ascent-analysis-edb-fact-count ans1)
          (c4-ascent-analysis-edb-fact-count ans2))
        (cf-assert-true! "memo-hit-inc" (fx>= (hash-ref (c4-ascent-memo-stats) "memo_hits") 1))))
    ;; Cycle detection across parent, dep, supersedes
    (let ((ctbl (make-hash-table)))
      (hash-put! ctbl "c1" (mk-nd 3 #f '("c2") '() #f))
      (hash-put! ctbl "c2" (mk-nd 3 #f '() '("c3") #f))
      (hash-put! ctbl "c3" (mk-nd 3 #f '() '() "c1"))
      (let ((cans (run-analyze ctbl '("c1" "c2" "c3") '() 0 '())))
        (cf-assert-eq! "cycle-3" (c4-ascent-analysis-cycle-nodes cans) '("c1" "c2" "c3"))))
    ;; FIFO retention (< 64 must retain prior entries -> cache hits!) & eviction (> 64 evicts oldest)
    (c4-ascent-memo-reset!)
    (let ((t-fifo (make-hash-table)))
      (hash-put! t-fifo "n0" (mk-nd 3 #f '() '() #f))
      (do ((k 0 (fx+ k 1))) ((fx>= k 5))
        (run-analyze t-fifo '("n0") '() (fx+ k 1) '()))
      ;; Re-querying keys 1 and 2 while table size < 64 MUST be memo hits (kills premature eviction mutant!)
      (run-analyze t-fifo '("n0") '() 1 '())
      (run-analyze t-fifo '("n0") '() 2 '())
      (cf-assert-eq! "fifo-retain-hits-2" (hash-ref (c4-ascent-memo-stats) "memo_hits") 2)
      (cf-assert-eq! "fifo-retain-misses-5" (hash-ref (c4-ascent-memo-stats) "memo_misses") 5)
      ;; Fill past 64-entry cap so key 1 is evicted while key 68 remains cached
      (do ((k 5 (fx+ k 1))) ((fx>= k 68))
        (cf-assert-eq! "fifo-pic"
          (c4-ascent-analysis-pic-eligible-nodes (run-analyze t-fifo '("n0") '() (fx+ k 1) '()))
          '("n0")))
      (cf-assert-eq! "fifo-misses-68" (hash-ref (c4-ascent-memo-stats) "memo_misses") 68)
      (run-analyze t-fifo '("n0") '() 68 '())
      (cf-assert-eq! "fifo-recent-hit-3" (hash-ref (c4-ascent-memo-stats) "memo_hits") 3)
      (run-analyze t-fifo '("n0") '() 1 '())
      (cf-assert-eq! "fifo-evicted-oldest-miss-69" (hash-ref (c4-ascent-memo-stats) "memo_misses") 69))
    ;; Memo cache key must distinguish supersedes field AND active-session-spines peers
    (c4-ascent-memo-reset!)
    (let ((t-plain (make-hash-table))
          (t-super (make-hash-table)))
      (hash-put! t-plain "n0" (mk-nd 3 #f '() '() #f))
      (hash-put! t-plain "n1" (mk-nd 3 #f '() '() #f))
      (hash-put! t-super "n0" (mk-nd 3 #f '() '() #f))
      (hash-put! t-super "n1" (mk-nd 3 #f '() '() "n0"))
      (let* ((a0 (run-analyze t-plain '("n0" "n1") '() 77 '()))
             (a1 (run-analyze t-super '("n0" "n1") '() 77 '()))
             (a2 (run-analyze t-plain '("n0" "n1") '() 77 '(("peer-z" . 77)))))
        (cf-assert-eq! "memo-plain-dead" (c4-ascent-analysis-dead-overrides a0) '())
        (cf-assert-eq! "memo-super-dead" (c4-ascent-analysis-dead-overrides a1) '("n0"))
        (cf-assert-eq! "memo-nopeer-shared" (c4-ascent-analysis-shared-spine-peers a0) '())
        (cf-assert-eq! "memo-peer-shared" (c4-ascent-analysis-shared-spine-peers a2) '("peer-z"))))
    ;; Fail-closed boundary rejections
    (let ((ok-tbl (make-hash-table)))
      (hash-put! ok-tbl "n0" (mk-nd 3 #f '() '() #f))
      (cf-assert-true! "reject-neg-spine" (cf-rejects-error? (lambda () (run-analyze ok-tbl '("n0") '() -1 '()))))
      (cf-assert-true! "reject-empty-emit" (cf-rejects-error? (lambda () (run-analyze ok-tbl '("") '() 0 '()))))
      (cf-assert-true! "reject-empty-mut" (cf-rejects-error? (lambda () (run-analyze ok-tbl '("n0") '("") 0 '())))))
    (let ((bad-nid (make-hash-table)) (bad-st (make-hash-table)) (bad-ps (make-hash-table)) (bad-ds (make-hash-table)))
      (hash-put! bad-nid "" (mk-nd 3 #f '() '() #f))
      (hash-put! bad-st "n0" (mk-nd -1 #f '() '() #f))
      (hash-put! bad-ps "n0" (mk-nd 3 #f 'bad '() #f))
      (hash-put! bad-ds "n0" (mk-nd 3 #f '() 'bad #f))
      (cf-assert-true! "reject-empty-nid" (cf-rejects-error? (lambda () (run-analyze bad-nid '() '() 0 '()))))
      (cf-assert-true! "reject-neg-st" (cf-rejects-error? (lambda () (run-analyze bad-st '("n0") '() 0 '()))))
      (cf-assert-true! "reject-bad-ps" (cf-rejects-error? (lambda () (run-analyze bad-ps '("n0") '() 0 '()))))
      (cf-assert-true! "reject-bad-ds" (cf-rejects-error? (lambda () (run-analyze bad-ds '("n0") '() 0 '()))))))

  properties:
  (list
    (cf-property 'ascent-pbt-chain-invalidation-and-pic-disjointness
      (gen-fixnum-range 2 7)
      (lambda (_spec chain-len)
        (let ((tbl (make-hash-table)) (emit '()))
          (do ((i 0 (fx+ i 1))) ((fx>= i chain-len))
            (let ((id (string-append "c" (number->string i)))
                  (dep (if (fx> i 0) (list (string-append "c" (number->string (fx- i 1)))) '())))
              (hash-put! tbl id (mk-nd 3 #f dep dep #f))
              (set! emit (cons id emit))))
          (hash-put! tbl "iso" (mk-nd 3 #f '() '() #f))
          (let* ((ans (run-analyze tbl (cons "iso" emit) '("c1") (fx+ chain-len 10) '()))
                 (invs (c4-ascent-analysis-invalidated-nodes ans))
                 (pics (c4-ascent-analysis-pic-eligible-nodes ans)))
            (and (null? (c4-ascent-analysis-cycle-nodes ans))
                 (fx= (length invs) (fx- chain-len 1))
                 (equal? pics '("iso"))))))
      trials: 20 seed: 29001))

  worker-setup: (lambda () (c4-ascent-memo-reset!) #t)
  worker-step!:
  (lambda (_ctx tid k)
    (when (and (fx= tid 0) (fx= (fxmodulo k 2) 0))
      (c4-ascent-memo-reset!))
    (let ((tbl (make-hash-table)))
      (hash-put! tbl "sp" (mk-nd 0 #t '() '() #f))
      (hash-put! tbl "p1" (mk-nd 3 #f '("sp") '() #f))
      (hash-put! tbl "m1" (mk-nd 3 #f '("sp") '("sp") #f))
      (let* ((sh (fx+ 10 (fxmodulo (fx+ tid k) 4)))
             (ans (run-analyze tbl '("sp" "p1" "m1") '("m1") sh (list (cons "peer-a" sh)))))
        (unless (and (null? (c4-ascent-analysis-cycle-nodes ans))
                     (equal? (c4-ascent-analysis-invalidated-nodes ans) '("m1"))
                     (equal? (c4-ascent-analysis-pic-eligible-nodes ans) '("p1"))
                     (equal? (c4-ascent-analysis-shared-spine-peers ans) '("peer-a")))
          (error "concurrent ascent-engine invariant failed" tid k ans)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((tbl (make-hash-table)))
      (hash-put! tbl "n0" (mk-nd 3 #f '() '() #f))
      (cf-assert-true! "attack-neg-spine-blocked"
        (cf-rejects-error? (lambda () (run-analyze tbl '("n0") '() (cf-jint (cf-jref final-st "spineHash")) '()))))
      (c4-ascent-memo-reset!)
      (cf-assert-eq! "attack-reset-clears-hits" (hash-ref (c4-ascent-memo-stats) "memo_hits") 0))))

(def (main . args)
  (conformance-funflow-main! AscentEngineConformanceSpec. args))
