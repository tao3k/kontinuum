;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Percentage-Quota Arithmetic, Weight Lookup, & Eviction-Priority
;;; Predicates (`std/lease/temporal-scope-expert-quota-math.ss`).
;;;
;;; Extracted per Vyzo `26.02` modularization rules; keeps all `defstruct`s,
;;; POO prototypes, and CLOS-MOP generics in `temporal-scope-expert-quota.ss`.
;;; Strictly pure Tier-1 Std: ZERO higher-layer imports, ZERO C/FFI, ZERO I/O.

(declare (block) (standard-bindings) (extended-bindings))

(export
  +temporal-quota-q16-scale+
  +default-persistent-scope-pct-q16+
  +default-scheduled-prewarm-lead-vt+
  +default-scheduled-prewarm-max-experts+
  +default-max-active-dynamic-scopes+
  +default-org-authority-weights+
  +default-gql-hop-weights+
  +default-lineage-c4-rank-weights+
  +default-temporal-recency-weights+
  %positive-weight-vector?
  %weight-vec-lookup
  %insert-rem-sorted
  compute-default-scope-cap
  compute-dynamic-scope-envelope
  temporal-scope-dynamic-victim-admissible?
  temporal-scope-evict-priority-before?
  compute-demand-backed-trim-budget
  temporal-scope-rehome-admissible?
  live-decode-slot-victim-priority
  live-decode-victim-admissible?)

(def +temporal-quota-q16-scale+              65536)
(def +default-persistent-scope-pct-q16+      24576)
(def +default-scheduled-prewarm-lead-vt+     100)
(def +default-scheduled-prewarm-max-experts+ 6)
(def +default-max-active-dynamic-scopes+     16)
(def +default-org-authority-weights+         #(2 3 5 8))
(def +default-gql-hop-weights+               #(8 4 2))
(def +default-lineage-c4-rank-weights+       #(5 4 3 2 1))
(def +default-temporal-recency-weights+      #(4 2 1))

(def (%positive-weight-vector? x)
  (and (vector? x)
       (let ((n (vector-length (:- x :vector))))
         (and (fx> n 0)
              (let lp ((i 0))
                (cond
                  ((fx>= i n) #t)
                  ((let ((v (vector-ref (:- x :vector) i)))
                     (and (fixnum? v) (fx> (:- v :fixnum) 0)))
                   (lp (fx+ i 1)))
                  (else #f)))))))

(def (%weight-vec-lookup (wvec : :vector) (idx : :fixnum)) => :fixnum
  (let* ((n (vector-length wvec))
         (k (fxmax 0 (fxmin (fx- n 1) idx))))
    (fxmax 1 (:- (vector-ref wvec k) :fixnum))))

(def (%insert-rem-sorted item sorted)
  (if (null? sorted)
    (list item)
    (let* ((hd  (car sorted))
           (r1  (vector-ref item 0)) (w1 (vector-ref item 1)) (id1 (vector-ref item 2))
           (r2  (vector-ref hd 0))   (w2 (vector-ref hd 1))   (id2 (vector-ref hd 2)))
      (if (or (fx> r1 r2)
              (and (fx= r1 r2) (fx> w1 w2))
              (and (fx= r1 r2) (fx= w1 w2) (string<? id1 id2)))
        (cons item sorted)
        (cons hd (%insert-rem-sorted item (cdr sorted)))))))

(def (compute-default-scope-cap (cap-per-layer : :fixnum)
                                (floor-count : :fixnum)
                                (default-pct-q16 : :fixnum)) => :fixnum
  (let* ((cap (fxmax 0 cap-per-layer))
         (flr (fxmax 0 (fxmin cap floor-count)))
         (pct (fxmax 0 (fxmin +temporal-quota-q16-scale+ default-pct-q16)))
         (raw (fxquotient (fx* pct cap) +temporal-quota-q16-scale+)))
    (fxmin cap (fxmax flr raw))))

(def (compute-dynamic-scope-envelope (cap-per-layer : :fixnum)
                                     (floor-count : :fixnum)
                                     (default-pct-q16 : :fixnum)) => :fixnum
  (let ((cap (fxmax 0 cap-per-layer)))
    (fx- cap (compute-default-scope-cap cap floor-count default-pct-q16))))

(def (temporal-scope-dynamic-victim-admissible?
       (slot-idx : :fixnum) (default-cap : :fixnum) (cap : :fixnum) (live-slots : :fixnum)
       (is-floor? : :boolean) (is-pinned? : :boolean) (is-protected-active? : :boolean)
       (last-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (pin-wave-ep : :fixnum) (next-wave-ep : :fixnum)) => :boolean
  (and (fx>= slot-idx default-cap)
       (fx< slot-idx cap)
       (fx> live-slots 0)
       (not is-floor?)
       (not is-pinned?)
       (not is-protected-active?)
       (fx<= last-gpu-ep comp-ep)
       (fx< pin-wave-ep next-wave-ep)))

(def (temporal-scope-evict-priority-before?
       (tier-a : :fixnum) (owner-w-a : :fixnum) (freq-a : :fixnum) (tick-a : :fixnum)
       (tier-b : :fixnum) (owner-w-b : :fixnum) (freq-b : :fixnum) (tick-b : :fixnum)) => :boolean
  (or (fx< tier-a tier-b)
      (and (fx= tier-a tier-b)
           (or (fx< owner-w-a owner-w-b)
               (and (fx= owner-w-a owner-w-b)
                    (or (fx< freq-a freq-b)
                        (and (fx= freq-a freq-b) (fx< tick-a tick-b))))))))

(def (compute-demand-backed-trim-budget
       (over-quota-excess : :fixnum) (incoming-need : :fixnum)
       (free-dyn-slots : :fixnum) (lazy-demotion? : :boolean)) => :fixnum
  (let ((exc (fxmax 0 over-quota-excess)))
    (if lazy-demotion?
      (fxmin exc (fxmax 0 (fx- (fxmax 0 incoming-need) (fxmax 0 free-dyn-slots))))
      exc)))

(def (temporal-scope-rehome-admissible?
       (retired-owner? : :boolean) (active-supporter-weight : :fixnum)
       (supporter-quota : :fixnum) (supporter-live-owned : :fixnum)
       (rehome-enabled? : :boolean)) => :boolean
  (and retired-owner?
       rehome-enabled?
       (fx> active-supporter-weight 0)
       (fx< supporter-live-owned supporter-quota)))

(def (live-decode-slot-victim-priority
       (owner-retired? : :boolean) (owner-over-quota? : :boolean)
       (owner-weight : :fixnum) (in-desired? : :boolean)) => :fixnum
  (cond
    ((or owner-retired? (fx<= owner-weight 0)) 0)
    (owner-over-quota? 1)
    ((not in-desired?) 2)
    (else (fx+ 3 owner-weight))))

(def (live-decode-victim-admissible?
       (slot-idx : :fixnum) (default-cap : :fixnum) (cap : :fixnum)
       (owner-retired? : :boolean) (owner-over-quota? : :boolean) (in-desired? : :boolean)
       (owner-weight : :fixnum) (focal-weight : :fixnum)
       (last-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (pin-wave-ep : :fixnum) (next-wave-ep : :fixnum)) => :boolean
  (and (fx>= slot-idx default-cap)
       (fx< slot-idx cap)
       (fx<= last-gpu-ep comp-ep)
       (fx< pin-wave-ep next-wave-ep)
       (not (and (not owner-retired?)
                 (not owner-over-quota?)
                 in-desired?
                 (fx< focal-weight owner-weight)))))
