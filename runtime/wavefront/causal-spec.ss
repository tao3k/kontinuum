;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Causal Speculation x Temporal Causality `:gerbil-ascent` Bridge
;;; (`runtime/wavefront/causal-spec.ss`).
;;;
;;; Unifies speculative decoding with Kontinuum's two live `:gerbil-ascent`
;;; Semi-Naive Datalog engines:
;;;   1. Speculative Tree Causal Closure & Retraction Cone (`ascent-certify-spec-tree`):
;;;      - Proves DAG acyclicity (`cycle_node == '()`)
;;;      - Derives transitive `ancestor(child, anc)` closure -> 64-bit EMMU-KV
;;;        GPU attention bitmasks (`u64vector` of length `n_nodes`)
;;;      - Computes transitive `retracted_cone` when speculative branches are pruned
;;;   2. Temporal Causality Expert Budget Governor (`ascent-govern-decode-experts`):
;;;      - Calls `reasoning/temporal-causality/expert-trigger.ss` (`ascent-analyze-causal-experts`,
;;;        Lean 4 Theorem 16: `safe_evict ∩ (must_pin ∪ causal_active) = ∅`)
;;;      - Packs `causal_active ∪ must_pin` into a 512-bit `u64vector` (8 words) for
;;;        EMMU-KV GPU dispatch plans.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 spec-tree-topological-fast-path-admissible?)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/causal-expert-analyzer-capability
                 make-causal-expert-analyzer-capability
                 register-causal-expert-analyzer-capability!
                 unregister-causal-expert-analyzer-capability!
                 invoke-causal-expert-analyzer-cap!))

(export
  (struct-out causal-spec-tree-cert)
  (struct-out causal-expert-budget-plan)
  register-spec-tree-ascent-runner!
  register-causal-expert-analyzer!
  ascent-certify-spec-tree
  ascent-govern-decode-experts
  pack-experts->u64-mask8)

(defstruct causal-spec-tree-cert
  ((ok?             : :boolean)
   (n-nodes         : :fixnum)
   (cycle-nodes     : :list)
   (retracted-nodes : :list)
   ancestor-masks   ; u64vector[n-nodes] for EMMU-KV GPU tree attention
   depths)          ; vector[n-nodes]
  transparent: #t
  final: #t
  id: tao3k/kontinuum#causal-spec-tree-cert)

(defstruct causal-expert-budget-plan
  ((expert-budget : :fixnum)
   (causal-active : :list)
   (must-pin      : :list)
   (promote-tier1 : :list)
   (safe-evict    : :list)
   mask-u64-8)      ; u64vector[8] (512 bits) for EMMU-KV GPU MoE coalescer
  transparent: #t
  final: #t
  id: tao3k/kontinuum#causal-expert-budget-plan)

;; -------------------------------------------------------------------------
;; 1. Speculative Tree Ancestor & Retraction Closure (IoC Capability Bridge)
;; -------------------------------------------------------------------------
;; Zero `eval` / zero `load-module`: `runtime/epistemic-collapse/causal-spec-ascent.ss`
;; docks `:gerbil-ascent` Datalog via `register-spec-tree-ascent-runner!` on load.
;; When `runtime/wavefront` runs standalone without Datalog loaded, the exact
;; stratified fixed-point closure below provides bit-for-bit identical semantics.

(def %spec-tree-ascent-mu (make-completion-fifo-gate 'kont-spec-tree-ascent))
(def %spec-tree-ascent-fn-box (make-atomic-box #f))
(def %spec-tree-cert-cache (make-hash-table))

(def (register-spec-tree-ascent-runner! fn)
  (atomic-box-set! %spec-tree-ascent-fn-box
                   (if (procedure? fn) fn #f)
                   (memory-order release))
  (void))

(def (%fallback-run-spec-tree-fixpoint node-rows edge-rows ret-rows)
  (let ((nodes   (map car node-rows))
        (node-ok (make-hash-table-eq))
        (anc-ht  (make-hash-table))
        (ret-ht  (make-hash-table-eq)))
    (for-each (lambda (n) (hash-put! node-ok n #t)) nodes)
    (for-each (lambda (e) (hash-put! anc-ht e #t)) edge-rows)
    (let fix-anc ()
      (let ((chg? #f)
            (cur  (hash-keys anc-ht)))
        (for-each
          (lambda (e)
            (let ((c (car e)) (m (cadr e)))
              (for-each
                (lambda (p)
                  (when (= (car p) m)
                    (let ((k (list c (cadr p))))
                      (unless (hash-key? anc-ht k)
                        (hash-put! anc-ht k #t)
                        (set! chg? #t)))))
                cur)))
          edge-rows)
        (when chg? (fix-anc))))
    (for-each
      (lambda (r)
        (let ((x (car r)))
          (when (hash-key? node-ok x) (hash-put! ret-ht x #t))))
      ret-rows)
    (let fix-ret ()
      (let ((chg? #f))
        (for-each
          (lambda (e)
            (let ((c (car e)) (p (cadr e)))
              (when (and (hash-key? ret-ht p) (not (hash-key? ret-ht c)))
                (hash-put! ret-ht c #t)
                (set! chg? #t))))
          edge-rows)
        (when chg? (fix-ret))))
    (let ((cycles (filter (lambda (n) (hash-key? anc-ht (list n n))) nodes))
          (retracted (filter (lambda (n) (hash-key? ret-ht n)) nodes))
          (live (map list (filter (lambda (n) (not (hash-key? ret-ht n))) nodes)))
          (anc-pairs (hash-keys anc-ht)))
      (values cycles retracted live anc-pairs))))

(def (%get-spec-tree-ascent-runner)
  (or (atomic-box-ref %spec-tree-ascent-fn-box (memory-order acquire))
      %fallback-run-spec-tree-fixpoint))

(def (%spec-tree-topo-key parents-s32 n retracted-list)
  (let lp ((i 0) (acc (list retracted-list)))
    (if (>= i n)
      acc
      (lp (+ i 1) (cons (s32vector-ref parents-s32 i) acc)))))

;; O(n) single-pass topological bitmask certification proved bit-for-bit equivalent
;; to `:gerbil-ascent` Semi-Naive Datalog in `LiveServingDecodeEfficiencySafety.lean`
;; (`SAC-41`, Theorems LDE-12..15): `0` locks, `0` hash allocations, `0` Datalog cold stall.
(def (%certify-spec-tree-topological-fast parents-s32 (n : :fixnum) retracted-list)
  => causal-spec-tree-cert
  (let ((masks  (make-u64vector n 0))
        (depths (make-vector n 0)))
    (u64vector-set! masks 0 1)
    (let lp ((i 1 :- :fixnum))
      (when (fx< i n)
        (let ((p (:- (s32vector-ref parents-s32 i) :fixnum)))
          (u64vector-set! masks i
            (bitwise-ior (arithmetic-shift 1 i) (u64vector-ref masks p)))
          (vector-set! depths i (fx+ (:- (vector-ref depths p) :fixnum) 1))
          (lp (fx+ i 1)))))
    (let ((retracted
            (if (null? retracted-list)
              '()
              (let ((rmask 0))
                (for-each
                  (lambda (r)
                    (set! rmask (bitwise-ior rmask (arithmetic-shift 1 (:- r :fixnum)))))
                  retracted-list)
                (let lp ((i 1 :- :fixnum))
                  (when (fx< i n)
                    (let ((p (:- (s32vector-ref parents-s32 i) :fixnum)))
                      (when (not (= 0 (bitwise-and rmask (arithmetic-shift 1 p))))
                        (set! rmask (bitwise-ior rmask (arithmetic-shift 1 i)))))
                    (lp (fx+ i 1))))
                (let lp ((i (fx- n 1) :- :fixnum) (acc '()))
                  (if (fx< i 0)
                    acc
                    (lp (fx- i 1)
                        (if (not (= 0 (bitwise-and rmask (arithmetic-shift 1 i))))
                          (cons i acc)
                          acc))))))))
      (make-causal-spec-tree-cert #t n '() retracted masks depths))))

;; Certify a speculative tree (`parents-s32[0..n-1]`, optional `retracted-list`):
;;   - Strictly backward-topological trees (`SAC-41`, `0 <= parents[i] < i`) take
;;     the Lean-4-proved equivalent O(n) bitmask fast path (`< 2 us`, zero cold stall);
;;   - Any cyclic, forward-edge, or malformed graph fails closed to live
;;     `:gerbil-ascent` Semi-Naive Datalog for exact cycle/retraction diagnostics.
(def (ascent-certify-spec-tree parents-s32 (n-nodes : :fixnum) (retracted-list '()))
  => causal-spec-tree-cert
  (let* ((n   (fxmin 64 (fxmax 0 n-nodes)))
         (p0  (if (fx> n 0) (:- (s32vector-ref parents-s32 0) :fixnum) 0))
         (key (and (fx> n 0) (fx= p0 -1)
                   (%spec-tree-topo-key parents-s32 n retracted-list)))
         (hit (and key
                   (with-completion-fifo-gate %spec-tree-ascent-mu
                     (hash-get %spec-tree-cert-cache key)))))
    (if hit
      hit
      (let* ((bw-ok?
               (and (fx> n 0)
                    (let lp ((i 1 :- :fixnum))
                      (or (fx>= i n)
                          (let ((p (:- (s32vector-ref parents-s32 i) :fixnum)))
                            (and (fx>= p 0) (fx< p i) (lp (fx+ i 1))))))))
             (ret-ok?
               (let lp ((rs retracted-list))
                 (or (null? rs)
                     (let ((r (car rs)))
                       (and (fixnum? r) (fx>= (:- r :fixnum) 0) (fx< (:- r :fixnum) n)
                            (lp (cdr rs))))))))
        (if (spec-tree-topological-fast-path-admissible? n p0 bw-ok? ret-ok?)
          (let ((cert (%certify-spec-tree-topological-fast parents-s32 n retracted-list)))
            (when key
              (with-completion-fifo-gate %spec-tree-ascent-mu
                (when (>= (hash-length %spec-tree-cert-cache) 512)
                  (hash-clear! %spec-tree-cert-cache))
                (hash-put! %spec-tree-cert-cache key cert)))
            cert)
          (let* ((masks  (make-u64vector (fxmax 1 n) 0))
                 (depths (make-vector (fxmax 1 n) 0)))
            (if (or (fx<= n 0) (not (fx= p0 -1)))
              (make-causal-spec-tree-cert #f n '() retracted-list masks depths)
              (let* ((node-rows
                       (let lp ((i 0) (acc '()))
                         (if (>= i n) (reverse acc) (lp (+ i 1) (cons (list i) acc)))))
                     (edge-rows
                       (let lp ((i 1) (acc '()))
                         (if (>= i n) (reverse acc)
                             (lp (+ i 1) (cons (list i (s32vector-ref parents-s32 i)) acc)))))
                     (ret-rows (map list retracted-list))
                     (run-fn   (%get-spec-tree-ascent-runner)))
                (let-values (((cycles retracted live anc-pairs)
                              (run-fn node-rows edge-rows ret-rows)))
                  ;; Initialize self-bit (1 << i) for every node i
                  (let lp ((i 0))
                    (when (< i n)
                      (u64vector-set! masks i (arithmetic-shift 1 i))
                      (lp (+ i 1))))
                  ;; Fold all Ascent-derived `(child anc)` pairs into exact 64-bit EMMU-KV masks
                  (for-each
                    (lambda (pair)
                      (let ((c (car pair)) (a (cadr pair)))
                        (when (and (>= c 0) (< c n) (>= a 0) (< a n))
                          (u64vector-set! masks c
                            (bitwise-ior (u64vector-ref masks c) (arithmetic-shift 1 a))))))
                    anc-pairs)
                  ;; Derive exact depths for RoPE
                  (let lp ((i 1))
                    (when (< i n)
                      (let ((p (s32vector-ref parents-s32 i)))
                        (when (and (>= p 0) (< p i))
                          (vector-set! depths i (+ (vector-ref depths p) 1))))
                      (lp (+ i 1))))
                  (let* ((partition-ok? (= (+ (length live) (length retracted)) n))
                         (cert (make-causal-spec-tree-cert
                                 (and (null? cycles) bw-ok? partition-ok?)
                                 n cycles retracted masks depths)))
                    (when (and key (causal-spec-tree-cert-ok? cert))
                      (with-completion-fifo-gate %spec-tree-ascent-mu
                        (when (>= (hash-length %spec-tree-cert-cache) 512)
                          (hash-clear! %spec-tree-cert-cache))
                        (hash-put! %spec-tree-cert-cache key cert)))
                    cert))))))))))

;; -------------------------------------------------------------------------
;; 2. Temporal Causality `:gerbil-ascent` MoE Expert Budget Governor
;; -------------------------------------------------------------------------

(def (pack-experts->u64-mask8 expert-ids)
  (let ((v (make-u64vector 8 0)))
    (for-each
      (lambda (e)
        (when (and (fixnum? e) (>= e 0) (< e 512))
          (let ((w (fxarithmetic-shift-right e 6))
                (b (fxand e 63)))
            (u64vector-set! v w
              (bitwise-ior (u64vector-ref v w) (arithmetic-shift 1 b))))))
      expert-ids)
    v))

;; Tier-1 POO CLOS-MOP docking facade for `CausalExpertAnalyzerCap.`
;; (registered by `runtime/wavefront/expert-trigger.ss` on load).
(def (register-causal-expert-analyzer! fn)
  (if (procedure? fn)
    (register-causal-expert-analyzer-capability!
      (make-causal-expert-analyzer-capability 'expert-trigger-causal-analyzer fn))
    (unregister-causal-expert-analyzer-capability!))
  (void))

;; Pure fixed-point stratified fallback (exact Lean 4 Theorem 16 semantics when
;; `Runtime.decode` is evaluated standalone without `Reasoning.temporal-causality`).
(def (%fallback-analyze-causal-experts all-experts floor-experts pinned-experts
                                       causal-edges active-seeds retracted-seeds hot-stable)
  (let ((ret (make-hash-table-eq))
        (act (make-hash-table-eq))
        (pin (make-hash-table-eq))
        (hot (make-hash-table-eq))
        (dedup (lambda (xs)
                 (let ((seen (make-hash-table-eq)))
                   (let lp ((r xs) (acc '()))
                     (if (null? r) (reverse acc)
                       (let ((x (car r)))
                         (if (hash-key? seen x) (lp (cdr r) acc)
                           (begin (hash-put! seen x #t) (lp (cdr r) (cons x acc)))))))))))
    (for-each (lambda (x) (hash-put! ret x #t)) retracted-seeds)
    (let fix-r ()
      (let ((chg? #f))
        (for-each (lambda (e)
                    (when (and (hash-key? ret (car e)) (not (hash-key? ret (cdr e))))
                      (hash-put! ret (cdr e) #t) (set! chg? #t)))
                  causal-edges)
        (when chg? (fix-r))))
    (for-each (lambda (x) (unless (hash-key? ret x) (hash-put! act x #t))) active-seeds)
    (let fix-a ()
      (let ((chg? #f))
        (for-each (lambda (e)
                    (when (and (hash-key? act (car e))
                               (not (hash-key? ret (cdr e)))
                               (not (hash-key? act (cdr e))))
                      (hash-put! act (cdr e) #t) (set! chg? #t)))
                  causal-edges)
        (when chg? (fix-a))))
    (for-each (lambda (x) (hash-put! pin x #t)) floor-experts)
    (for-each (lambda (x) (hash-put! pin x #t)) pinned-experts)
    (for-each (lambda (x) (hash-put! hot x #t)) hot-stable)
    (let* ((nodes (dedup all-experts))
           (c-act (filter (lambda (x) (hash-key? act x)) nodes))
           (m-pin (filter (lambda (x) (hash-key? pin x)) nodes))
           (p-t1  (filter (lambda (x) (and (hash-key? act x) (hash-key? hot x) (not (hash-key? pin x)))) nodes))
           (s-ev  (filter (lambda (x) (and (not (hash-key? pin x)) (not (hash-key? act x)))) nodes)))
      (values c-act m-pin p-t1 s-ev))))

;; Invokes registered `:gerbil-ascent` analyzer (`expert-trigger.ss`) or built-in
;; stratified fallback to derive Lean-4-Theorem-16-certified `causal_active ∪ must_pin`
;; expert retention set and `safe_evict` set across decode waves.
(def (ascent-govern-decode-experts all-experts
                                   floor-experts
                                   pinned-experts
                                   causal-edges
                                   active-seeds
                                   retracted-seeds
                                   hot-stable
                                   (expert-budget : :fixnum := 0))
  => causal-expert-budget-plan
  (let-values (((c-act m-pin p-t1 s-ev)
                (invoke-causal-expert-analyzer-cap!
                  all-experts floor-experts pinned-experts
                  causal-edges active-seeds retracted-seeds hot-stable
                  %fallback-analyze-causal-experts)))
    (let* ((protected (append m-pin c-act))
           (mask8 (pack-experts->u64-mask8 protected)))
      (make-causal-expert-budget-plan
        expert-budget c-act m-pin p-t1 s-ev mask8))))
