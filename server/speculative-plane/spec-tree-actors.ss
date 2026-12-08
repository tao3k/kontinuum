;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XVIII-3 (ADR-0070): True-SMP Trinity (Gerbil `:std/actor` Parallel
;;; Sibling Branch Builders x SRFI-230 Wait-Free Atomic Tree Frontier CAS x
;;; SRFI-226 Delimited Algebraic Effect Verification) Depth-Parallel Zero-Clone
;;; Hybrid-SSM + GQA Speculative Tree Orchestrator (`server/speculative-plane/spec-tree-actors.ss`).
;;;
;;; Formal grounding:
;;;   - Lean 4: `dev/proofs/lean/TreeSpecHybridSsmSafety.lean` (5/5 theorems)
;;;   - Quint Apalache: `dev/proofs/quint/tree-spec-hybrid-ssm/` (NoError + 5 mutants)
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime :std/sync/atomic
        :std/sync/completion
        :std/actor
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/server/continuation-plane/effect-handlers)

(export +spec-tree-max-nodes+ +spec-tree-max-depth+
        spec-tree-frontier create-spec-tree-frontier
        spec-tree-frontier-parents
        spec-tree-frontier-tokens
        spec-tree-frontier-depths
        spec-tree-frontier-ancestor-mask
        spec-tree-frontier-level-buckets
        spec-tree-atomic-append!
        spec-tree-finalize!
        spec-tree-extract-winning-path
        spec-tree-verify-frontier!
        spec-tree-telemetry
        proto:/kontinuum-spec-tree
        spawn-spec-tree-actor-pool!
        stop-spec-tree-actor-pool!
        build-spec-tree-parallel!)

(def +spec-tree-max-nodes+ 32)
(def +spec-tree-max-depth+ 12)

(def *st-trees-built*             (make-atomic-fxbox 0))
(def *st-actor-branches-built*    (make-atomic-fxbox 0))
(def *st-bonus-tokens-vs-linear*  (make-atomic-fxbox 0))
(def *st-cas-frontier-retries*    (make-atomic-fxbox 0))

;; Wait-free SRFI-230 Speculative Tree Frontier (ZERO mutexes across SMP branch actors!).
(defstruct spec-tree-frontier
  ((max-nodes     : :fixnum)
   (next-idx      : :object)   ;; SRFI-230 atomic-fxbox cursor (starts at 1 after root 0)
   (committed     : :object)   ;; SRFI-230 atomic-fxbox count of fully initialized nodes
   (parents       : :vector)   ;; vector[max-nodes] of fixnum (-1 for root, 0..i-1 for child)
   (tokens        : :vector)   ;; vector[max-nodes] of fixnum
   (depths        : :vector)   ;; vector[max-nodes] of fixnum
   (ancestor-mask : :vector)   ;; vector[max-nodes] of exact integer bitmask
   (level-buckets : :vector))  ;; vector[max-depth+1] of list of node indices
  final: #t)

(def (create-spec-tree-frontier (root-tok : :fixnum) (max-nodes : :fixnum := 16)) => spec-tree-frontier
  (let* ((cap (fxmin +spec-tree-max-nodes+ (fxmax 1 max-nodes)))
         (ps  (make-vector cap -1))
         (ts  (make-vector cap 0))
         (ds  (make-vector cap 0))
         (am  (make-vector cap 0))
         (lb  (make-vector (fx+ +spec-tree-max-depth+ 1) '())))
    (vector-set! ps 0 -1)
    (vector-set! ts 0 root-tok)
    (vector-set! ds 0 0)
    (vector-set! am 0 1)
    (make-spec-tree-frontier cap (make-atomic-fxbox 1) (make-atomic-fxbox 1) ps ts ds am lb)))

;; Wait-free SRFI-230 CAS slot reservation enforcing topological causality `0 <= parent < idx`.
;; Multiple SMP Gerbil Actors append sibling branches concurrently with ZERO mutexes!
(def (spec-tree-atomic-append! (f : spec-tree-frontier) (parent-idx : :fixnum) (tok : :fixnum)) => :fixnum
  (let ((cap  (spec-tree-frontier-max-nodes f))
        (nbox (spec-tree-frontier-next-idx f))
        (ds   (spec-tree-frontier-depths f)))
    (if (fx< parent-idx 0)
      -1
      (let lp ()
        (let ((cur (atomic-fxbox-ref nbox (memory-order acquire))))
          (cond
           ((or (fx>= cur cap) (fx>= parent-idx cur)) -1)
           ((fx>= (:- (vector-ref ds parent-idx) :fixnum) +spec-tree-max-depth+) -1)
           ((fx= (atomic-fxbox-compare-and-swap! nbox cur (fx+ cur 1) (memory-order acquire-release)) cur)
            (let ((new-d (fx+ (:- (vector-ref ds parent-idx) :fixnum) 1)))
              (vector-set! (spec-tree-frontier-parents f) cur parent-idx)
              (vector-set! (spec-tree-frontier-tokens f)  cur tok)
              (vector-set! ds cur new-d)
              (atomic-fxbox-fetch-add! (spec-tree-frontier-committed f) 1 (memory-order release))
              cur))
           (else
            (atomic-fxbox-fetch-add! *st-cas-frontier-retries* 1 (memory-order relaxed))
            (lp))))))))

;; Finalize topological ancestor masks & depth-parallel level buckets (Lean Thms 1 & 2).
(def (spec-tree-finalize! (f : spec-tree-frontier)) => :fixnum
  (let* ((n  (atomic-fxbox-ref (spec-tree-frontier-next-idx f) (memory-order acquire)))
         (ps (spec-tree-frontier-parents f))
         (ds (spec-tree-frontier-depths f))
         (am (spec-tree-frontier-ancestor-mask f))
         (lb (spec-tree-frontier-level-buckets f))
         (max-d 0))
    (let clp ((d 0))
      (when (fx<= d +spec-tree-max-depth+)
        (vector-set! lb d '())
        (clp (fx+ d 1))))
    (vector-set! am 0 1)
    (vector-set! lb 0 '(0))
    (let lp ((i 1))
      (when (fx< i n)
        (let* ((p (:- (vector-ref ps i) :fixnum))
               (d (fx+ (:- (vector-ref ds p) :fixnum) 1)))
          (when (or (fx< p 0) (fx>= p i))
            (error "spec-tree causality violation" i p))
          (vector-set! ds i d)
          (vector-set! am i (bitwise-ior (vector-ref am p) (arithmetic-shift 1 i)))
          (vector-set! lb d (cons i (vector-ref lb d)))
          (when (fx> d max-d) (set! max-d d)))
        (lp (fx+ i 1))))
    ;; Reverse each depth bucket to canonical ascending node index order.
    (let rlp ((d 0))
      (when (fx<= d max-d)
        (vector-set! lb d (reverse (vector-ref lb d)))
        (rlp (fx+ d 1))))
    (atomic-fxbox-fetch-add! *st-trees-built* 1 (memory-order relaxed))
    max-d))

;; Exact winning-path extraction & strict dominance telemetry vs linear branch 0 (Lean Thm 5).
(def (spec-tree-extract-winning-path (f : spec-tree-frontier) (target-next : :vector))
  (let* ((n  (atomic-fxbox-ref (spec-tree-frontier-next-idx f) (memory-order acquire)))
         (ps (spec-tree-frontier-parents f))
         (ts (spec-tree-frontier-tokens f))
         ;; 1. Linear branch-0 baseline (always first child)
         (lin-acc
          (let llp ((cur 0) (acc 1))
            (let ((fc (let flp ((c (fx+ cur 1)))
                        (cond
                         ((fx>= c n) -1)
                         ((fx= (:- (vector-ref ps c) :fixnum) cur) c)
                         (else (flp (fx+ c 1)))))))
              (if (and (fx>= fc 0)
                       (fx= (:- (vector-ref ts fc) :fixnum)
                            (:- (vector-ref target-next cur) :fixnum)))
                (llp fc (fx+ acc 1))
                acc)))))
    ;; 2. Full tree winning path across ALL sibling branches
    (let tlp ((cur 0) (path '(0)) (toks '()))
      (let* ((want (:- (vector-ref target-next cur) :fixnum))
             (mc (let mlp ((c (fx+ cur 1)))
                   (cond
                    ((fx>= c n) -1)
                    ((and (fx= (:- (vector-ref ps c) :fixnum) cur)
                          (fx= (:- (vector-ref ts c) :fixnum) want))
                     c)
                    (else (mlp (fx+ c 1)))))))
        (if (fx< mc 0)
          (let* ((committed-toks (reverse (cons want toks)))
                 (acc (length committed-toks))
                 (gain (fxmax 0 (fx- acc lin-acc))))
            (when (fx> gain 0)
              (atomic-fxbox-fetch-add! *st-bonus-tokens-vs-linear* gain (memory-order relaxed)))
            (values cur (reverse path) committed-toks lin-acc))
          (tlp mc (cons mc path) (cons want toks)))))))

(def (spec-tree-telemetry)
  (hash ("trees_built" (atomic-fxbox-ref *st-trees-built* (memory-order acquire)))
        ("actor_branches_built" (atomic-fxbox-ref *st-actor-branches-built* (memory-order acquire)))
        ("bonus_tokens_over_linear" (atomic-fxbox-ref *st-bonus-tokens-vs-linear* (memory-order acquire)))
        ("cas_frontier_retries" (atomic-fxbox-ref *st-cas-frontier-retries* (memory-order acquire)))))

;;; ── Supervised Gerbil `:std/actor` Parallel Sibling Branch Builders ──────

(def proto:/kontinuum-spec-tree "/tao3k/kontinuum/spec-tree/v1")

(def (spawn-spec-tree-actor-pool! (n-workers : :fixnum := 4))
  (let ((pool (make-vector n-workers)))
    (let lp ((i 0))
      (when (fx< i n-workers)
        (let* ((ready (make-completion 'spec-tree-worker-ready))
               (th
                (spawn/name (string->symbol (string-append "kont-spec-tree-worker-" (number->string i)))
                  (lambda ()
                    (completion-try-post! ready #t)
                    (let wlp ()
                      (<- protocol: proto:/kontinuum-spec-tree
                          (['append-branch frontier start-parent branch-tokens]
                           (let blp ((p (:- start-parent :fixnum)) (xs branch-tokens) (added 0))
                             (if (null? xs)
                               (begin
                                 (atomic-fxbox-fetch-add! *st-actor-branches-built* 1 (memory-order relaxed))
                                 (--> added))
                               (let ((nid (spec-tree-atomic-append! (:- frontier spec-tree-frontier) p (:- (car xs) :fixnum))))
                                 (if (fx< nid 0)
                                   (begin
                                     (atomic-fxbox-fetch-add! *st-actor-branches-built* 1 (memory-order relaxed))
                                     (--> added))
                                   (blp nid (cdr xs) (fx+ added 1))))))
                           (wlp))
                          ('stop
                           (--> 'stopped))))))))
          (completion-wait! ready)
          (vector-set! pool i (LocalActor th)))
        (lp (fx+ i 1))))
    pool))

(def (stop-spec-tree-actor-pool! (pool : :vector))
  (let ((n (vector-length pool)))
    (let lp ((i 0))
      (when (fx< i n)
        (with-catch (lambda (_) 'stopped)
          (lambda () (actor-call (:- (vector-ref pool i) Peer) 'stop proto:/kontinuum-spec-tree timeout: 5.0)))
        (lp (fx+ i 1))))))

;; Fan out `K` sibling speculative branches in parallel across the True-SMP Actor Pool
;; into ONE lock-free SRFI-230 frontier, then finalize & emit SRFI-226 algebraic effect!
(def (build-spec-tree-parallel! (pool : :vector) (root-tok : :fixnum)
                                (branches : :list) (max-nodes : :fixnum := 16))
  (let* ((f (create-spec-tree-frontier root-tok max-nodes))
         (nw (vector-length pool))
         (comps
          (let lp ((bs branches) (i 0) (acc '()))
            (if (null? bs)
              (reverse acc)
              (let ((peer (:- (vector-ref pool (fxremainder i nw)) Peer)))
                (lp (cdr bs) (fx+ i 1)
                    (cons (actor-call-async peer ['append-branch f 0 (car bs)]
                                            proto:/kontinuum-spec-tree timeout: 5.0)
                          acc)))))))
    (for-each completion-wait! comps)
    (let ((max-d (spec-tree-finalize! f)))
      (try-perform! 'spec-tree-ready
                    (cons (atomic-fxbox-ref (spec-tree-frontier-next-idx f) (memory-order acquire)) max-d)
                    (lambda () #f))
      (values f max-d))))

;; Stage XIX-1B: Execute live C11/Metal Zero-Clone Depth-Parallel Parent-Indexed
;; Spec-Tree Verification directly from an SRFI-230 `spec-tree-frontier`.
;; Returns `(values n-accepted win-node lin-branch0-acc)` and records live telemetry.
(def (spec-tree-verify-frontier! eng bc seq (cur-pos : :fixnum)
                                 (f : spec-tree-frontier)
                                 (det : :fixnum)
                                 out-acc-s32)
  (let* ((n (atomic-fxbox-ref (spec-tree-frontier-next-idx f) (memory-order acquire)))
         (ts (spec-tree-frontier-tokens f))
         (ps (spec-tree-frontier-parents f))
         (tok-s32 (make-s32vector n 0))
         (par-s32 (make-s32vector n -1))
         (meta-s32 (make-s32vector 2 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (s32vector-set! tok-s32 i (:- (vector-ref ts i) :fixnum))
        (s32vector-set! par-s32 i (:- (vector-ref ps i) :fixnum))
        (lp (fx+ i 1))))
    (let* ((n-acc (engine-spec-tree-parent-verify-s32!
                    eng bc seq cur-pos tok-s32 par-s32 n det out-acc-s32 meta-s32))
           (win-n (s32vector-ref meta-s32 0))
           (lin-a (s32vector-ref meta-s32 1)))
      (when (and (fx> n-acc 0) (fx> n-acc lin-a))
        (atomic-fxbox-fetch-add! *st-bonus-tokens-vs-linear*
                                 (fx- n-acc lin-a) (memory-order relaxed)))
      (values n-acc win-n lin-a))))
