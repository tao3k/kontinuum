;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-direct-mount-fanout-policy
;;;
;;; Constitutional Law 24 — Direct-to-Live 1-CB Zero-Duplicate-Snapshot Mount &
;;; Bounded Top-K Multi-Branch `Org/GQL` Causal Diamond Fan-Out GPU-Zero Pool
;;; Pure Policy (`DirectFusedMountPolicy.`, `CausalDiamondFanoutPolicy.`).
;;;
;;; Formally verified in:
;;;   - `DirectLiveFusedMountAndCausalFanoutPoolSafety.lean` (`DL-1a..1e`, `CF-2a..2f`, `[RED-NEG-DL-1..7]`)
;;;   - `IcsDirectLiveFusedMountCausalFanoutSpec.lean` (`36/36`, `0 sorry`, `0 axiom`)
;;;
;;; Strictly pure Reasoning layer (`REASONING_IMPORTS_RUNTIME=0`): ZERO Runtime,
;;; ZERO Metal/GPU, ZERO I/O, ZERO raw `box`, pure POO/CLOS-MOP `.defgeneric`/`.defmethod`
;;; + `trace-slot-dependencies`.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        "epistemic-prefix-floor-tiered-disk-policy.ss"
        "epistemic-causal-lookahead-prefetch-policy.ss")

(export
  +direct-live-default-max-fanout-k+
  (struct-out direct-live-mount-decision)
  (struct-out causal-fanout-pool-item-desc)
  (struct-out causal-fanout-batch-plan)
  (struct-out causal-fanout-pool-promote-plan)
  DirectFusedMountPolicy.
  CausalDiamondFanoutPolicy.
  direct-live-choose-mount-plan
  direct-live-can-reuse-without-remount?
  causal-fanout-plan-batch
  causal-fanout-evaluate-pool-promote
  causal-fanout-policy-slot-dependencies)

(def +direct-live-default-max-fanout-k+ 3)

;; ============================================================================
;; 1. Declarative Value Records (`DL-1a..1e`, `CF-2a..2f`)
;; ============================================================================

(defstruct direct-live-mount-decision
  ((strategy               : :symbol)   ;; 'direct-live-zero-dup | 'dual-target-fused-1cb | 'reject-fail-closed
   (command-buffers-used   : :fixnum)   ;; 1 on admit, 0 on reject
   (extra-private-gpu-bytes : :integer) ;; 0 on direct-live-zero-dup, slab-bytes on dual-target-fused-1cb
   (pf1c-invalidated?      : :boolean)
   (gdn-restored?          : :boolean)
   (reason                 : :symbol))
  transparent: #t
  final: #t)

(defstruct causal-fanout-pool-item-desc
  ((entity-id  : :string)
   (host-bytes : :integer)
   (ready-seq  : :fixnum))
  transparent: #t
  final: #t)

(defstruct causal-fanout-batch-plan
  ((selected-targets        : :list)    ;; ordered list of `(entity-id . est-bytes)` to stream sequentially
   (evict-pool-ids          : :list)    ;; stale/non-successor pooled IDs to reclaim before launch
   (retained-pool-ids       : :list)    ;; already-pooled successor IDs kept intact (`0` re-read!)
   (total-planned-host-bytes : :integer)
   (speculative-gpu-bytes   : :integer) ;; ALWAYS 0 (`CF-2b`, `[RED-NEG-DL-4]`)
   (reason                  : :symbol))
  transparent: #t
  final: #t)

(defstruct causal-fanout-pool-promote-plan
  ((decision          : :symbol)   ;; 'promote-direct-live-zero-fg-io | 'promote-dual-target-zero-fg-io | 'reject-stale-or-defeated | 'pool-miss
   (target-entity-id  : :string)
   (fg-disk-read-bytes : :integer) ;; 0 on any verified pool hit (`CF-2e`)
   (mount-decision    : :t)        ;; `#f` or `direct-live-mount-decision`
   (reason            : :symbol))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure POO Prototypes (C4 Precedence Inheritance, ZERO Runtime Imports)
;; ============================================================================

(.def DirectFusedMountPolicy.
  policy-name:                     'constitutional-law-direct-live-fused-1cb-mount
  reusable-shared-stage-enabled?:  #t
  offset-metalen-oneshot-write?:   #t
  direct-live-zero-dup-enabled?:   #t
  dual-target-1cb-enabled?:        #t
  enforce-pf1c-invalidation?:      #t
  dirty-live-forbids-silent-reuse?: #t
  requires-disk-backing-for-direct-live?: #t)

(.def (CausalDiamondFanoutPolicy. @ [CausalLookaheadPrefetchPolicy. DirectFusedMountPolicy.])
  policy-name:                  'constitutional-law-causal-diamond-fanout-direct-live
  max-fanout-k:                 +direct-live-default-max-fanout-k+
  surgical-dred-eviction?:      #t
  preserve-diamond-siblings?:   #t
  speculative-gpu-bytes-cap:    0
  enforce-commit-7axis-recheck?: #t)

;; ============================================================================
;; 3. Pure Helpers
;; ============================================================================

(def (%dedup-strings (xs : :list)) => :list
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      (reverse acc)
      (let ((x (:- (car rem) :string)))
        (if (member x acc)
          (lp (cdr rem) acc)
          (lp (cdr rem) (cons x acc)))))))

(def (%assoc-bytes (alist : :list) (id : :string)) => :integer
  (let lp ((xs alist))
    (cond
      ((null? xs) 0)
      ((string=? (:- (caar xs) :string) id) (:- (cdar xs) :integer))
      (else (lp (cdr xs))))))

(def (%pool-item-find (items : :list) (id : :string))
  (let lp ((xs items))
    (cond
      ((null? xs) #f)
      ((string=? (causal-fanout-pool-item-desc-entity-id (:- (car xs) causal-fanout-pool-item-desc)) id)
       (car xs))
      (else (lp (cdr xs))))))

(def (%sort-pool-oldest-first (items : :list)) => :list
  (let lp ((xs items) (sorted '()))
    (if (null? xs)
      sorted
      (let ((cur (:- (car xs) causal-fanout-pool-item-desc)))
        (lp (cdr xs)
            (let ins ((ys sorted))
              (cond
                ((null? ys) (list cur))
                ((fx<= (causal-fanout-pool-item-desc-ready-seq cur)
                       (causal-fanout-pool-item-desc-ready-seq (:- (car ys) causal-fanout-pool-item-desc)))
                 (cons cur ys))
                (else (cons (car ys) (ins (cdr ys)))))))))))

;; ============================================================================
;; 4. CLOS-MOP Generics & Methods (`DL-1b..1e`, `CF-2a..2f`, `[RED-NEG-DL-1..6]`)
;; ============================================================================

(.defgeneric direct-live-choose-mount-plan
  (policy cpu-valid? disk-backed? retain-tier1? active-uma-bytes slab-bytes max-uma-bytes))

(.defgeneric direct-live-can-reuse-without-remount?
  (policy live-mounted-id-opt target-entity-id live-dirty?))

(.defgeneric causal-fanout-plan-batch
  (policy focal-entity-id causal-edges resident-ids defeated-ids pooled-items
          entity-byte-sizes max-fanout-k max-host-bytes))

(.defgeneric causal-fanout-evaluate-pool-promote
  (policy pool-fence-opt live-query target-defeated? cpu-valid? disk-backed?
          retain-tier1? active-uma-bytes slab-bytes max-uma-bytes))

(without-observation
  (lambda ()
    ;; `DL-1b..1d` & `[RED-NEG-DL-1]`: Choose Direct-to-Live 1-CB (`0 B` Private dup) vs
    ;; Dual-Target 1-CB (`stage -> {Live, Tier-1}` in 1 CB) vs Fail-Closed Reject.
    (.defmethod (direct-live-choose-mount-plan
                  (policy (prototype DirectFusedMountPolicy.))
                  cpu-valid? disk-backed? retain-tier1?
                  active-uma-bytes slab-bytes max-uma-bytes)
      (let ((dl-on?  (.@ policy direct-live-zero-dup-enabled?))
            (dt-on?  (.@ policy dual-target-1cb-enabled?))
            (req-dk? (.@ policy requires-disk-backing-for-direct-live?))
            (pf1c?   (.@ policy enforce-pf1c-invalidation?)))
        (cond
          ((or (not cpu-valid?) (<= slab-bytes 0))
           (make-direct-live-mount-decision
             'reject-fail-closed 0 0 #f #f 'emkv2-cpu-validation-failed))
          ((and retain-tier1? dt-on? (<= (+ active-uma-bytes slab-bytes) max-uma-bytes))
           (make-direct-live-mount-decision
             'dual-target-fused-1cb 1 slab-bytes pf1c? #t 'dual-target-fused-1cb-tier1-fit))
          ((and dl-on? (or disk-backed? (not req-dk?)))
           (make-direct-live-mount-decision
             'direct-live-zero-dup 1 0 pf1c? #t 'direct-live-zero-dup-1cb-disk-backed))
          (else
           (make-direct-live-mount-decision
             'reject-fail-closed 0 0 #f #f 'direct-live-requires-kontslb-backing)))))

    ;; `DL-1e` & `[RED-NEG-DL-3]`: Dirty live GDN/SWA state after decode forbids silent reuse.
    (.defmethod (direct-live-can-reuse-without-remount?
                  (policy (prototype DirectFusedMountPolicy.))
                  live-mounted-id-opt target-entity-id live-dirty?)
      (let ((forbid-dirty? (.@ policy dirty-live-forbids-silent-reuse?)))
        (and (string? live-mounted-id-opt)
             (string=? (:- live-mounted-id-opt :string) target-entity-id)
             (or (not forbid-dirty?) (not live-dirty?)))))

    ;; `CF-2a..2b` & `[RED-NEG-DL-4]`: Bounded Top-K multi-branch `Org/GQL` causal diamond
    ;; fan-out admission with LRU eviction of stale non-successor pool entries & `spec_gpu = 0`.
    (.defmethod (causal-fanout-plan-batch
                  (policy (prototype CausalDiamondFanoutPolicy.))
                  focal-entity-id causal-edges resident-ids defeated-ids
                  pooled-items entity-byte-sizes max-fanout-k max-host-bytes)
      (let* ((k-lim (fxmin (fxmax 0 max-fanout-k) (:- (.@ policy max-fanout-k) :fixnum)))
             (succs (%dedup-strings
                      (let lp ((es causal-edges) (acc '()))
                        (if (null? es)
                          (reverse acc)
                          (let ((e (car es)))
                            (if (and (pair? e)
                                     (string? (car e)) (string? (cdr e))
                                     (string=? (:- (car e) :string) focal-entity-id))
                              (lp (cdr es) (cons (:- (cdr e) :string) acc))
                              (lp (cdr es) acc)))))))
             (eligible
               (let lp ((xs succs) (acc '()))
                 (if (null? xs)
                   (reverse acc)
                   (let* ((cid (:- (car xs) :string))
                          (sz  (%assoc-bytes entity-byte-sizes cid)))
                     (if (and (not (string=? cid focal-entity-id))
                              (not (member cid resident-ids))
                              (not (member cid defeated-ids))
                              (> sz 0)
                              (<= sz max-host-bytes))
                       (lp (cdr xs) (cons (cons cid sz) acc))
                       (lp (cdr xs) acc))))))
             ;; Cap eligible causal successors to Top-K (`k-lim`)
             (top-k
               (let lp ((xs eligible) (i 0) (acc '()))
                 (if (or (null? xs) (fx>= i k-lim))
                   (reverse acc)
                   (lp (cdr xs) (fx+ i 1) (cons (car xs) acc)))))
             (top-k-ids (map car top-k))
             ;; Separate pooled items into: already-wanted successors vs defeated/non-successor candidates
             (evict-defeated '())
             (kept-succs     '())
             (other-pooled   '()))
        (for-each
          (lambda (it)
            (using (p it :- causal-fanout-pool-item-desc)
              (cond
                ((member p.entity-id defeated-ids)
                 (set! evict-defeated (cons p.entity-id evict-defeated)))
                ((member p.entity-id top-k-ids)
                 (set! kept-succs (cons p kept-succs)))
                (else
                 (set! other-pooled (cons p other-pooled))))))
          pooled-items)
        ;; Keep already-pooled successors (`0` re-read!) and select missing Top-K targets
        ;; while reclaiming oldest non-successor pool entries whenever host cap or K cap requires!
        (let* ((kept-ids   (map causal-fanout-pool-item-desc-entity-id kept-succs))
               (kept-bytes (let lp ((xs kept-succs) (s 0))
                             (if (null? xs) s
                               (lp (cdr xs) (+ s (causal-fanout-pool-item-desc-host-bytes (:- (car xs) causal-fanout-pool-item-desc)))))))
               (other-old  (%sort-pool-oldest-first other-pooled))
               (other-b    (let lp ((xs other-old) (s 0))
                             (if (null? xs) s
                               (lp (cdr xs) (+ s (causal-fanout-pool-item-desc-host-bytes (:- (car xs) causal-fanout-pool-item-desc)))))))
               (evict-ids  (reverse evict-defeated))
               (rem-other  other-old)
               (rem-other-b other-b)
               (rem-other-n (length other-old))
               (cur-kept-n (length kept-succs))
               (to-fetch   '())
               (fetch-b    0)
               (fetch-n    0))
          ;; Preserve diamond siblings when budget allows, evicting oldest non-successors first!
          (for-each
            (lambda (pr)
              (let ((cid (:- (car pr) :string))
                    (sz  (:- (cdr pr) :integer)))
                (unless (member cid kept-ids)
                  ;; Evict oldest non-successor pooled entries until both host cap AND k-lim permit `cid`
                  (let evlp ()
                    (when (and (pair? rem-other)
                               (or (> (+ kept-bytes rem-other-b fetch-b sz) max-host-bytes)
                                   (> (+ cur-kept-n rem-other-n fetch-n 1) k-lim)))
                      (let ((v (:- (car rem-other) causal-fanout-pool-item-desc)))
                        (set! evict-ids (cons (causal-fanout-pool-item-desc-entity-id v) evict-ids))
                        (set! rem-other-b (- rem-other-b (causal-fanout-pool-item-desc-host-bytes v)))
                        (set! rem-other-n (fx- rem-other-n 1))
                        (set! rem-other (cdr rem-other))
                        (evlp))))
                  (when (and (<= (+ kept-bytes rem-other-b fetch-b sz) max-host-bytes)
                             (<= (+ cur-kept-n rem-other-n fetch-n 1) k-lim))
                    (set! to-fetch (cons pr to-fetch))
                    (set! fetch-b (+ fetch-b sz))
                    (set! fetch-n (fx+ fetch-n 1))))))
            top-k)
          (let ((tot-b (+ kept-bytes rem-other-b fetch-b))
                (sel   (reverse to-fetch)))
            (make-causal-fanout-batch-plan
              sel (reverse evict-ids) kept-ids tot-b 0
              (cond
                ((pair? sel) 'admit-causal-diamond-fanout-batch)
                ((pair? kept-ids) 'all-causal-diamond-branches-already-pooled)
                (else 'no-eligible-causal-diamond-branch)))))))

    ;; `CF-2e` & `[RED-NEG-DL-5..6]`: Commit-time 7-axis + `graph_epoch` + `!defeated`
    ;; re-verification before Direct-to-Live 1-CB or Dual-Target 1-CB promotion.
    (.defmethod (causal-fanout-evaluate-pool-promote
                  (policy (prototype CausalDiamondFanoutPolicy.))
                  pool-fence-opt live-query target-defeated? cpu-valid?
                  disk-backed? retain-tier1? active-uma-bytes slab-bytes max-uma-bytes)
      (using (q live-query :- tier-disk-live-query)
        (if (not (causal-prefetch-fence-record? pool-fence-opt))
          (make-causal-fanout-pool-promote-plan
            'pool-miss q.entity-id 0 #f 'fanout-pool-miss)
          (using (f (:- pool-fence-opt causal-prefetch-fence-record) :- causal-prefetch-fence-record)
            (cond
              (target-defeated?
               (make-causal-fanout-pool-promote-plan
                 'reject-stale-or-defeated q.entity-id 0 #f 'fanout-target-defeated-dred))
              ((not (string=? f.entity-id q.entity-id))
               (make-causal-fanout-pool-promote-plan
                 'reject-stale-or-defeated q.entity-id 0 #f 'fanout-entity-mismatch))
              ((not (and (string=? f.model-digest q.model-digest)
                         (fx= f.arch-fp q.arch-fp)
                         (string=? f.kv-dtype q.kv-dtype)
                         (string=? f.tenant-id q.tenant-id)))
               (make-causal-fanout-pool-promote-plan
                 'reject-stale-or-defeated q.entity-id 0 #f 'fanout-foreign-model-or-tenant))
              ((not (fx= f.graph-epoch q.graph-epoch))
               (make-causal-fanout-pool-promote-plan
                 'reject-stale-or-defeated q.entity-id 0 #f 'fanout-stale-graph-epoch))
              ((not (string=? f.tokens-sha256 q.tokens-sha256))
               (make-causal-fanout-pool-promote-plan
                 'reject-stale-or-defeated q.entity-id 0 #f 'fanout-tokens-sha-mismatch))
              ((not (and f.sha256-verified? f.emkv-header-valid? cpu-valid? (= f.speculative-gpu-bytes 0)))
               (make-causal-fanout-pool-promote-plan
                 'reject-stale-or-defeated q.entity-id 0 #f 'fanout-unverified-payload))
              ((and q.has-gdn? (not (fx= f.recur-buf-count q.expected-recur-bufs)))
               (make-causal-fanout-pool-promote-plan
                 'reject-stale-or-defeated q.entity-id 0 #f 'fanout-gdn-recur-count-mismatch))
              (else
               (let ((md (direct-live-choose-mount-plan
                           policy #t disk-backed? retain-tier1?
                           active-uma-bytes slab-bytes max-uma-bytes)))
                 (using (m (:- md direct-live-mount-decision) :- direct-live-mount-decision)
                   (cond
                     ((eq? m.strategy 'direct-live-zero-dup)
                      (make-causal-fanout-pool-promote-plan
                        'promote-direct-live-zero-fg-io q.entity-id 0 m m.reason))
                     ((eq? m.strategy 'dual-target-fused-1cb)
                      (make-causal-fanout-pool-promote-plan
                        'promote-dual-target-zero-fg-io q.entity-id 0 m m.reason))
                     (else
                      (make-causal-fanout-pool-promote-plan
                        'reject-stale-or-defeated q.entity-id 0 m m.reason)))))))))))
    (void)))

(def (causal-fanout-policy-slot-dependencies (policy CausalDiamondFanoutPolicy.)) => :list
  (let-values (((_val deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy max-fanout-k)
                          (.@ policy direct-live-zero-dup-enabled?)
                          (.@ policy dual-target-1cb-enabled?)
                          (.@ policy speculative-gpu-bytes-cap)
                          (.@ policy surgical-dred-eviction?))))))
    deps))
