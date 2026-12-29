#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Benchmark for ADR-0055 (Stage V):
;;; Compares cold semi-naive `:gerbil-ascent` Datalog evaluation vs bounded
;;; exact-EDB CAS memoization (`compiler/stratum-graph-kv/ascent-engine.ss`) inside
;;; `runtime/emmu-kv/features/kv-tiering-projection/graph-kv-serve.ss` across 16 / 32 / 64-node Coding Agent C4 DAGs.

(import :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session)

(export main)

(def (round-2 x) (/ (round (* x 100.0)) 100.0))

(def (build-dag-nodes (n-extra : :fixnum))
  (let* ((base
          (list
            (hash ("id" "s0_sys") ("version" 1) ("stratum" 0) ("suffix" #t)
                  ("parents" '()) ("deps" '()) ("payload" "System policy spine"))
            (hash ("id" "s1_repo") ("version" 1) ("stratum" 1) ("suffix" #t)
                  ("parents" '("s0_sys")) ("deps" '()) ("payload" "Repository rules"))))
         (chain
          (let lp ((i 0) (prev "s1_repo") (acc '()))
            (if (fx>= i n-extra)
              (reverse acc)
              (let* ((nid (string-append "n_" (number->string i)))
                     (coupled? (fx= (fxmodulo i 2) 0))
                     (deps (if (and coupled? (fx> i 0))
                             (list (string-append "n_" (number->string (fx- i 2))))
                             '())))
                (lp (fx+ i 1)
                    nid
                    (cons (hash ("id" nid) ("version" 1) ("stratum" 3) ("suffix" #f)
                                ("parents" (list prev)) ("deps" deps)
                                ("payload" (string-append "Artifact node " (number->string i))))
                          acc)))))))
    (append base chain)))

(def (main . _args)
  (displayln "ADR-0055 STAGE V: LIVE ASCENT DATALOG COLD SEMI-NAIVE VS EXACT-EDB CAS MEMO:")
  (let ((scope (default-kv-scope)))
    (for-each
      (lambda (n-extra)
        (let* ((store (create-graph-kv-store))
               (nodes (build-dag-nodes n-extra))
               (root  (string-append "n_" (number->string (fx- n-extra 1))))
               (warm-iters 50))
          ;; Populate 4 sibling sessions sharing Stratum 0..1 Spine
          (for-each
            (lambda (sid)
              (graph-kv-compile-request!
                store
                (hash ("session_id" sid) ("root_id" root) ("wire_format" "compact-canonical")
                      ("nodes" nodes) ("mutated_ids" '()))
                1 "1:0:1:16" #t '() scope))
            '("peer-0" "peer-1" "peer-2" "peer-3"))
          ;; Cold semi-naive Datalog pass (fresh cache)
          (c4-ascent-memo-reset!)
          (let* ((req (hash ("session_id" "peer-0") ("root_id" root)
                            ("wire_format" "compact-canonical")
                            ("nodes" '()) ("mutated_ids" '("n_0"))))
                 (t0 (now-s)))
            (let-values (((_p r-cold) (graph-kv-compile-request! store req 1 "1:0:1:16" #t '() scope)))
              (let* ((cold-ms (* (- (now-s) t0) 1000.0))
                     (t1 (now-s))
                     (ok-exact? #t))
                ;; Warm CAS-memoized passes (exact same EDB signature)
                (let lp ((k 0))
                  (when (fx< k warm-iters)
                    (let-values (((_pw rw) (graph-kv-compile-request! store req 1 "1:0:1:16" #t '() scope)))
                      (unless (and (equal? (hash-get rw "invalidated_nodes") (hash-get r-cold "invalidated_nodes"))
                                   (equal? (hash-get rw "pic_eligible_nodes") (hash-get r-cold "pic_eligible_nodes")))
                        (set! ok-exact? #f)))
                    (lp (fx+ k 1))))
                (let* ((warm-ms (/ (* (- (now-s) t1) 1000.0) warm-iters))
                       (speedup (/ cold-ms (max 0.001 warm-ms)))
                       (ms (c4-ascent-memo-stats)))
                  (unless (and ok-exact?
                               (= (hash-get ms "memo_misses") 1)
                               (= (hash-get ms "memo_hits") warm-iters))
                    (error "CAS memo parity/count mismatch" ok-exact? ms))
                  (displayln "  [ascent-cas] nodes=" (fx+ n-extra 2)
                             " cold_ms=" (round-2 cold-ms)
                             " warm_ms=" (round-2 warm-ms)
                             " speedup=" (round-2 speedup) "x"
                             " hits=" (hash-get ms "memo_hits") "/" warm-iters
                             " exact=#t")))))))
      '(14 30 62)))
  (displayln "ASCENT_CAS_MEMO_BENCH_OK"))
