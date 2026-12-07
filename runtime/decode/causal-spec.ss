;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Causal Speculation x Temporal Causality `:gerbil-ascent` Bridge
;;; (`runtime/decode/causal-spec.ss`).
;;;
;;; Unifies speculative decoding with Kontinuum's two live `:gerbil-ascent`
;;; Semi-Naive Datalog engines:
;;;   1. Speculative Tree Causal Closure & Retraction Cone (`ascent-certify-spec-tree`):
;;;      - Proves DAG acyclicity (`cycle_node == '()`)
;;;      - Derives transitive `ancestor(child, anc)` closure -> 64-bit EMMU-KV
;;;        GPU attention bitmasks (`u64vector` of length `n_nodes`)
;;;      - Computes transitive `retracted_cone` when speculative branches are pruned
;;;   2. Temporal Causality Expert Budget Governor (`ascent-govern-decode-experts`):
;;;      - Calls `runtime/temporal-causality/expert-trigger.ss` (`ascent-analyze-causal-experts`,
;;;        Lean 4 Theorem 16: `safe_evict ∩ (must_pin ∪ causal_active) = ∅`)
;;;      - Packs `causal_active ∪ must_pin` into a 512-bit `u64vector` (8 words) for
;;;        EMMU-KV (`c-kont-mtl-graph-set-emmu-kv-causal-experts`).

(import :gerbil-ascent/program/api
        :tao3k/kontinuum/runtime/temporal-causality/expert-trigger)

(export
  (struct-out causal-spec-tree-cert)
  (struct-out causal-expert-budget-plan)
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
;; 1. Live `:gerbil-ascent` Speculative Tree Ancestor & Retraction Program
;; -------------------------------------------------------------------------

(def (%make-spec-tree-ascent-program)
  (relational-program
   (relation node_id (n) '())
   (relation parent_edge (child par) '())
   (relation retracted_seed (n) '())

   (relation ancestor (child anc))
   (relation cycle_node (n))
   (relation retracted_cone (n))
   (relation live_node (n))

   ;; Transitive causal ancestry (strictly upward along parent_edge)
   (rule (ancestor ?c ?p)
     (parent_edge ?c ?p))
   (rule (ancestor ?c ?a)
     (parent_edge ?c ?m)
     (ancestor ?m ?a))

   ;; Fail-closed cycle detection
   (rule (cycle_node ?n)
     (ancestor ?n ?n))

   ;; Bi-temporal / branch rejection retraction cone (downward pruning!)
   (rule (retracted_cone ?x)
     (retracted_seed ?x))
   (rule (retracted_cone ?c)
     (parent_edge ?c ?p)
     (retracted_cone ?p))

   ;; Stratified negation: live speculative nodes outside retracted cone
   (rule (live_node ?n)
     (node_id ?n)
     (not (retracted_cone ?n)))

   (limits 256 4096 16384)))

(def %spec-tree-ascent-mu (make-mutex 'kont-spec-tree-ascent))
(def %spec-tree-ascent-prog #f)
(def %spec-tree-cert-cache (make-hash-table))

(def (%get-spec-tree-ascent-prog)
  (or %spec-tree-ascent-prog
      (begin
        (mutex-lock! %spec-tree-ascent-mu)
        (let ((p (or %spec-tree-ascent-prog (%make-spec-tree-ascent-program))))
          (set! %spec-tree-ascent-prog p)
          (mutex-unlock! %spec-tree-ascent-mu)
          p))))

(def (%spec-tree-topo-key parents-s32 n retracted-list)
  (let lp ((i 0) (acc (list retracted-list)))
    (if (>= i n)
      acc
      (lp (+ i 1) (cons (s32vector-ref parents-s32 i) acc)))))

;; Certify a speculative tree (`parents-s32[0..n-1]`, optional `retracted-list`)
;; through live `:gerbil-ascent` Semi-Naive Datalog and emit EMMU-KV 64-bit masks!
;; Memoizes verified topology proofs by `(parents[0..n-1], retracted-list)` so
;; recurring tree shapes verify in ~2us instead of re-opening Datalog every wave.
(def (ascent-certify-spec-tree parents-s32 (n-nodes : :fixnum) (retracted-list '()))
  => causal-spec-tree-cert
  (let* ((n (min 64 (max 0 n-nodes)))
         (key (and (> n 0) (= (s32vector-ref parents-s32 0) -1)
                   (%spec-tree-topo-key parents-s32 n retracted-list)))
         (hit (and key
                   (begin
                     (mutex-lock! %spec-tree-ascent-mu)
                     (let ((v (hash-get %spec-tree-cert-cache key)))
                       (mutex-unlock! %spec-tree-ascent-mu)
                       v)))))
    (if hit
      hit
      (let* ((masks  (make-u64vector (max 1 n) 0))
             (depths (make-vector (max 1 n) 0)))
        (if (or (<= n 0) (not (= (s32vector-ref parents-s32 0) -1)))
          (make-causal-spec-tree-cert #f n '() retracted-list masks depths)
          (let* ((node-rows
                   (let lp ((i 0) (acc '()))
                     (if (>= i n) (reverse acc) (lp (+ i 1) (cons (list i) acc)))))
                 (edge-rows
                   (let lp ((i 1) (acc '()))
                     (if (>= i n) (reverse acc)
                         (lp (+ i 1) (cons (list i (s32vector-ref parents-s32 i)) acc)))))
                 (ret-rows (map list retracted-list))
                 (prog (%get-spec-tree-ascent-prog))
                 (sess (relational-open-program-session prog)))
            (relational-program-transaction!
              sess
              `((node_id        . ,node-rows)
                (parent_edge    . ,edge-rows)
                (retracted_seed . ,ret-rows)))
            (let* ((res       (relational-program-session-run sess))
                   (cycles    (map car (relational-program-query res 'cycle_node)))
                   (retracted (map car (relational-program-query res 'retracted_cone)))
                   (anc-pairs (relational-program-query res 'ancestor)))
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
              (let* ((topo-ok?
                       (let lp ((i 1))
                         (or (>= i n)
                             (let ((p (s32vector-ref parents-s32 i)))
                               (and (>= p 0) (< p i) (lp (+ i 1)))))))
                     (cert (make-causal-spec-tree-cert
                             (and (null? cycles) topo-ok?)
                             n cycles retracted masks depths)))
                (when (and key (causal-spec-tree-cert-ok? cert))
                  (mutex-lock! %spec-tree-ascent-mu)
                  (when (>= (hash-length %spec-tree-cert-cache) 512)
                    (hash-clear! %spec-tree-cert-cache))
                  (hash-put! %spec-tree-cert-cache key cert)
                  (mutex-unlock! %spec-tree-ascent-mu))
                cert))))))))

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

;; Invokes `runtime/temporal-causality/expert-trigger.ss` (`ascent-analyze-causal-experts`)
;; to derive Lean-4-Theorem-16-certified `causal_active ∪ must_pin` expert retention set
;; and `safe_evict` set across decode waves, packing a 512-bit mask for EMMU-KV!
(def (ascent-govern-decode-experts all-experts
                                   floor-experts
                                   pinned-experts
                                   causal-edges
                                   active-seeds
                                   retracted-seeds
                                   hot-stable
                                   (expert-budget : :fixnum := 0))
  => causal-expert-budget-plan
  (let* ((rep (ascent-analyze-causal-experts
                all-experts floor-experts pinned-experts
                causal-edges active-seeds retracted-seeds hot-stable))
         (c-act (causal-expert-trigger-report-causal-active rep))
         (m-pin (causal-expert-trigger-report-must-pin rep))
         (p-t1  (causal-expert-trigger-report-promote-tier1 rep))
         (s-ev  (causal-expert-trigger-report-safe-evict rep))
         (protected (append m-pin c-act))
         (mask8 (pack-experts->u64-mask8 protected)))
    (make-causal-expert-budget-plan
      expert-budget c-act m-pin p-t1 s-ev mask8)))
