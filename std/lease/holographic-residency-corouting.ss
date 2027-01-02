;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 33: Cache-Aware Holographic Co-Routing, Zero-Weight
;;; Co-Router Elimination & Entropy-Certified Resident-First Cold-Miss Mass
;;; Pruning (`std/lease/holographic-residency-corouting.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `dev/proofs/lean/InferenceContextSystem/HolographicResidencyCoRoutingSafety.lean`
;;;     (Theorems `HR-1a..1e` & `[RED-NEG-HR-1..7]`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsHolographicResidencyCoRoutingSpec.lean`
;;;     -> `ics_holographic_residency_corouting_spec.qnt` (`7/7` mutants).
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, zero FFI, zero raw sync):
;;;   - `HR-1a`: Zero-weight co-router elimination (`top_w <= 0.0` skipped identically).
;;;   - `HR-1b`: Fail-closed `ZeroUlpExactCert.` (`alpha-q16 = 0 => floor = 65536`)
;;;     AND Prefill (`B > 16` or `is-prefill? = #t => floor = 65536`) sanctity.
;;;   - `HR-1c`: Monotone continuous Q16 residency mass floor (`[39322..64225]`,
;;;     `[60%..98%]`), unconditional resident Hot-Core/Probation retention, descending
;;;     cold-miss admission until `survMass >= floor * origMass` AND `kept >= kMin`.
;;;   - `HR-1d`: Exact L1 router-mass conservation (`w'_k = w_k * origMass / survMass`).
;;;   - `HR-1e`: Bounded-pool composition preserving Law 32 (`PW-1a..1e`).

(import (only-in :clan/poo/object .def)
        "pre-wired-expert-slab-pool.ss")

(export
  +hr-q16-one+
  +hr-floor-min-q16+
  +hr-floor-max-q16+
  +hr-floor-span-q16+
  +hr-max-corouted-batch+
  +hr-b1-prune-max-alpha-q16+
  hr-res-mass-floor-q16
  hr-b1-mass-floor-q16
  hr-default-k-min
  hr-effective-wave-floor-q16
  hr-effective-row-floor-q16
  hr-clamp-floor-q16
  hr-prune-row-resident-first
  hr-prune-batch-resident-first!
  hr-row-compliant?
  HolographicResidencyCoRoutingPolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +hr-q16-one+            65536)
(def +hr-floor-min-q16+      39322) ;; 0.6000 * 65536
(def +hr-floor-max-q16+      64225) ;; 0.9800 * 65536
(def +hr-floor-span-q16+       24903) ;; 64225 - 39322
(def +hr-max-corouted-batch+      16) ;; Prefill (B > 16) is always 100% exact
(def +hr-b1-prune-max-alpha-q16+ 26214) ;; alpha < 0.40 (BoundedKlCert.) unlocks B=1; ArgmaxCert keeps B=1 0-ULP exact!

;; Bit-identical to Lean 4 `resMassFloorQ16`:
;;   - `alpha-q16 <= 0` (`ZeroUlpExactCert.`) -> `65536` (`1.000`, literal 0-ULP).
;;   - `alpha-q16 > 0` -> `39322 + floor(24903 * min(alpha, 65536) / 65536)` clamped to `[39322, 64225]`.
(def (hr-res-mass-floor-q16 (alpha-q16 : :fixnum)) => :fixnum
  (if (fx<= alpha-q16 0)
    +hr-q16-one+
    (let* ((a   (fxmin alpha-q16 +hr-q16-one+))
           (raw (fx+ +hr-floor-min-q16+
                     (quotient (* +hr-floor-span-q16+ a) +hr-q16-one+))))
      (fxmax +hr-floor-min-q16+ (fxmin +hr-floor-max-q16+ raw)))))

;; Bit-identical to Lean 4 `defaultKMin`: `max(1, min(K, floor(K / 2)))`.
(def (hr-default-k-min (top-k : :fixnum)) => :fixnum
  (if (fx<= top-k 0) 0 (fxmax 1 (fxmin top-k (fxquotient top-k 2)))))

;; Clamp any explicit Q16 floor strictly to `[39322, 65536]` (`65536` = exact).
(def (hr-clamp-floor-q16 (floor-q16 : :fixnum)) => :fixnum
  (cond
    ((fx>= floor-q16 +hr-q16-one+) +hr-q16-one+)
    ((fx<= floor-q16 +hr-floor-min-q16+) +hr-floor-min-q16+)
    (else floor-q16)))

;; Bit-identical to Lean 4 `effectiveWaveFloorQ16`:
;; Prefill (`is-prefill?` OR `batch > 16`) ALWAYS fails closed to `65536` (`100%` exact).
(def (hr-effective-wave-floor-q16
       (floor-q16 : :fixnum)
       (batch : :fixnum)
       (is-prefill? : :boolean := #f)) => :fixnum
  (if (or is-prefill? (fx> batch +hr-max-corouted-batch+))
    +hr-q16-one+
    (hr-clamp-floor-q16 floor-q16)))

;; `B = 1` single-stream spine floor: `ArgmaxInvariantCert.` (`alpha >= 26214`) fails
;; closed to `65536` (`0-ULP` argmax sanctity!); `BoundedKlCert.` (`0 < alpha < 26214`)
;; unlocks `B = 1` Resident-First pruning (`HR-1b`/`HR-1c`).
(def (hr-b1-mass-floor-q16 (alpha-q16 : :fixnum) (floor-q16 : :fixnum)) => :fixnum
  (if (or (fx<= alpha-q16 0) (fx>= alpha-q16 +hr-b1-prune-max-alpha-q16+))
    +hr-q16-one+
    (hr-clamp-floor-q16 floor-q16)))

;; Bit-identical to Lean 4 `effectiveRowFloorQ16`:
;; Preserves Law 1 × Law 8 `Theorem HM-2` Root-Exact Spine Sanctity on `B >= 2`
;; speculative verification waves (`row-idx < spine-rows => 65536`) AND `ArgmaxInvariantCert.`
;; `B = 1` exactness (`alpha-q16 >= 26214 => 65536`, literal `0-ULP`!).
(def (hr-effective-row-floor-q16
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (row-idx : :fixnum)
       (spine-rows : :fixnum := 1)
       (is-prefill? : :boolean := #f)) => :fixnum
  (if (or is-prefill?
          (fx> batch +hr-max-corouted-batch+)
          (and (fx>= batch 2) (fx< row-idx spine-rows))
          (and (fx= batch 1) (fx>= alpha-q16 +hr-b1-prune-max-alpha-q16+)))
    +hr-q16-one+
    (hr-res-mass-floor-q16 alpha-q16)))

;; Sort cold-miss entries `((slot-k eid . w) ...)` strictly descending by `(w, -eid)`.
(def (%sort-cold-desc (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((p (car r)) (ys acc))
            (if (or (null? ys)
                    (fl> (cddr p) (cddr (car ys)))
                    (and (fl= (cddr p) (cddr (car ys)))
                         (fx<= (cadr p) (cadr (car ys)))))
              (cons p ys)
              (cons (car ys) (ins p (cdr ys)))))))))

;; Pure `B = 1` Resident-First Cold-Miss Mass Pruning (`HR-1a..1d`).
;; Given `pool`, layer `li`, expert-id list `eids`, weight list `ws`, `floor-q16`, and `k-min`:
;;   1. `HR-1a`: strips any non-finite or `w <= 0.0` slots (`zero-w-skipped`).
;;   2. `HR-1b`: if `floor-q16 >= 65536` or `orig-sum <= 1e-12`, returns all positive-weight
;;      slots untouched (`cold-dropped = 0`, `renorm? = (zero-w-skipped > 0)`).
;;   3. `HR-1c`: retains EVERY positive-weight resident expert (`lookup-slot >= 0`)
;;      unconditionally (`0` resident drops!), then admits sorted cold misses descending
;;      by weight ONLY while `surv-sum < target-mass` OR `kept-cnt < k-min`.
;;   4. `HR-1d`: when `cold-dropped > 0`, rescales surviving weights by `orig-sum / surv-sum`
;;      to conserve exact total router mass (`sum w'_k == orig-sum`).
;; Returns `(values kept-eids kept-ws zero-w-skipped cold-dropped renorm?)`.
(def (hr-prune-row-resident-first
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (eids : :list)
       (ws : :list)
       (floor-q16 : :fixnum)
       (k-min : :fixnum := 4))
  (let* ((eff-floor (hr-clamp-floor-q16 floor-q16))
         (orig-sum  (let lp ((r ws) (s 0.0))
                      (if (null? r) s
                        (let ((w (:- (car r) :flonum)))
                          (lp (cdr r) (if (and (flfinite? w) (fl> w 0.0)) (fl+ s w) s)))))))
    (if (or (fx>= eff-floor +hr-q16-one+) (fl<= orig-sum 1e-12))
      ;; HR-1a + HR-1b: strip zero/non-finite weights only, zero cold drops
      (let lp ((es eids) (ww ws) (ke '()) (kw '()) (zw 0))
        (if (or (null? es) (null? ww))
          (values (reverse ke) (reverse kw) zw 0 (fx> zw 0))
          (let ((e (:- (car es) :fixnum))
                (w (:- (car ww) :flonum)))
            (if (and (flfinite? w) (fl> w 0.0))
              (lp (cdr es) (cdr ww) (cons e ke) (cons w kw) zw)
              (lp (cdr es) (cdr ww) ke kw (fx+ zw 1))))))
      ;; HR-1c + HR-1d: resident-first split + descending cold-miss admission + renorm
      (let split ((es eids) (ww ws) (k 0) (res '()) (cold '()) (res-s 0.0) (res-c 0) (zw 0))
        (if (or (null? es) (null? ww))
          (let* ((floor-f (fl/ (exact->inexact eff-floor) 65536.0))
                 (target  (fl* floor-f orig-sum))
                 (scold   (%sort-cold-desc cold)))
            (let admit ((r scold) (acc (reverse res)) (cs res-s) (cc res-c) (cd 0))
              (cond
                ((null? r)
                 (let* ((ren?  (or (fx> cd 0) (fx> zw 0)))
                        (scale (if (and (fx> cd 0) (fl> cs 1e-12)) (fl/ orig-sum cs) 1.0))
                        (ke    (map cadr acc))
                        (kw    (map (lambda (p) (fl* (cddr p) scale)) acc)))
                   (values ke kw zw cd ren?)))
                ((and (fl>= cs target) (fx>= cc k-min))
                 (admit (cdr r) acc cs cc (fx+ cd 1)))
                (else
                 (let ((p (car r)))
                   (admit (cdr r) (cons p acc) (fl+ cs (cddr p)) (fx+ cc 1) cd))))))
          (let ((e (:- (car es) :fixnum))
                (w (:- (car ww) :flonum)))
            (cond
              ((not (and (flfinite? w) (fl> w 0.0)))
               (split (cdr es) (cdr ww) (fx+ k 1) res cold res-s res-c (fx+ zw 1)))
              ((fx>= (pre-wired-pool-lookup-slot pool li e) 0)
               (split (cdr es) (cdr ww) (fx+ k 1)
                      (cons (cons k (cons e w)) res) cold
                      (fl+ res-s w) (fx+ res-c 1) zw))
              (else
               (split (cdr es) (cdr ww) (fx+ k 1)
                      res (cons (cons k (cons e w)) cold)
                      res-s res-c zw)))))))))

;; In-place Batched (`B >= 1`) Law 33 Co-Routing Planner (`HR-1a..1e`).
;; Operates directly on `ids-u32` (`[0 .. B*K)`) and `ws-f32` (`[0 .. B*K)`):
;;   - `HR-1a`: ANY `(b, k)` with `w <= 0.0` (including experts pruned by GPU
;;     `kont_holo_moe_coroute_b`) gets `ids-u32[b*K + k] = n-experts` sentinel ->
;;     ZERO materialization, ZERO `bit 62` bind, ZERO SSD page fault!
;;   - `HR-1b`/`HR-1e`: Prefill (`B > 16` or `is-prefill?`) forces `eff-floor = 65536`
;;     (100% exact on positive weights!).
;;   - `HR-1c`/`HR-1d`: For `B <= 16` under non-exact certificates, applies Resident-First
;;     Cold-Miss Mass Pruning per row `b`, marking dropped cold slots with `ids-u32[idx] = n-experts`
;;     and `ws-f32[idx] = 0.0` while renormalizing surviving weights in-place so `sum w'_k == orig_sum`!
;; Returns `(values zero-w-skipped cold-dropped rows-pruned rows-exact any-renorm?)`.
(def (hr-prune-batch-resident-first!
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (B : :fixnum)
       (K : :fixnum)
       (n-experts : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (floor-q16 : :fixnum)
       (k-min : :fixnum := 4)
       (is-prefill? : :boolean := #f)
       (spine-rows : :fixnum := 1))
  (let* ((eff-floor (hr-effective-wave-floor-q16 floor-q16 B is-prefill?))
         (exact?    (fx>= eff-floor +hr-q16-one+))
         (floor-f   (fl/ (exact->inexact eff-floor) 65536.0))
         (tot-zw    0)
         (tot-cd    0)
         (r-pruned  0)
         (r-exact   0)
         (any-ren?  #f))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (let* ((base (fx* b K))
             (orig-s 0.0)
             (row-zw 0)
             (spine-exact? (and (fx>= B 2) (fx< b spine-rows))))
        ;; Pass 1: HR-1a zero-weight sentinel marking + row original mass
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let* ((idx (fx+ base k))
                 (eid (u32vector-ref ids-u32 idx))
                 (w   (f32vector-ref ws-f32 idx)))
            (if (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
              (set! orig-s (fl+ orig-s w))
              (begin
                (u32vector-set! ids-u32 idx n-experts)
                (set! row-zw (fx+ row-zw 1))))))
        (set! tot-zw (fx+ tot-zw row-zw))
        (if (or exact? spine-exact? (fl<= orig-s 1e-12))
          (set! r-exact (fx+ r-exact 1))
          ;; Pass 2: Resident-First split + descending cold-miss admission
          (let split ((k 0) (res '()) (cold '()) (res-s 0.0) (res-c 0))
            (if (fx>= k K)
              (let* ((target (fl* floor-f orig-s))
                     (scold  (%sort-cold-desc cold)))
                (let admit ((r scold) (kept res) (drop '()) (cs res-s) (cc res-c))
                  (cond
                    ((null? r)
                     (let ((nd (length drop)))
                       (if (fx= nd 0)
                         (set! r-exact (fx+ r-exact 1))
                         (let ((scale (if (fl> cs 1e-12) (fl/ orig-s cs) 1.0)))
                           (set! tot-cd (fx+ tot-cd nd))
                           (set! r-pruned (fx+ r-pruned 1))
                           (set! any-ren? #t)
                           (for-each
                             (lambda (dp)
                               (let ((idx (fx+ base (car dp))))
                                 (u32vector-set! ids-u32 idx n-experts)
                                 (f32vector-set! ws-f32 idx 0.0)))
                             drop)
                           (for-each
                             (lambda (kp)
                               (let ((idx (fx+ base (car kp))))
                                 (f32vector-set! ws-f32 idx (fl* (cddr kp) scale))))
                             kept)))))
                    ((and (fl>= cs target) (fx>= cc k-min))
                     (admit (cdr r) kept (cons (car r) drop) cs cc))
                    (else
                     (let ((p (car r)))
                       (admit (cdr r) (cons p kept) drop (fl+ cs (cddr p)) (fx+ cc 1)))))))
              (let* ((idx (fx+ base k))
                     (eid (u32vector-ref ids-u32 idx)))
                (if (fx>= eid n-experts)
                  (split (fx+ k 1) res cold res-s res-c)
                  (let ((w (f32vector-ref ws-f32 idx)))
                    (if (fx>= (pre-wired-pool-lookup-slot pool li eid) 0)
                      (split (fx+ k 1) (cons (cons k (cons eid w)) res) cold
                             (fl+ res-s w) (fx+ res-c 1))
                      (split (fx+ k 1) res (cons (cons k (cons eid w)) cold)
                             res-s res-c))))))))))
    (values tot-zw tot-cd r-pruned r-exact any-ren?)))

;; Executable Law 33 Row Compliance Oracle (`HR-1a..1d`), matching Lean 4 `hrRowCompliant`.
(def (hr-row-compliant?
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (k-min : :fixnum)
       (pos-count : :fixnum)
       (orig-cold : :fixnum)
       (kept-count : :fixnum)
       (dropped-cold : :fixnum)
       (dropped-res : :fixnum)
       (zero-w-materialized : :fixnum)
       (orig-mass : :integer)
       (surv-mass : :integer)
       (renorm-applied? : :boolean)
       (is-prefill? : :boolean := #f)) => :boolean
  (let ((fl (hr-effective-wave-floor-q16 (hr-res-mass-floor-q16 alpha-q16) batch is-prefill?)))
    (and (fx= zero-w-materialized 0)
         (fx= dropped-res 0)
         (or (not (fx= fl +hr-q16-one+)) (fx= dropped-cold 0))
         (or (not is-prefill?) (fx= dropped-cold 0))
         (>= (* surv-mass +hr-q16-one+) (* orig-mass fl))
         (fx>= kept-count (fxmin pos-count k-min))
         (or (not (and (fx> dropped-cold 0) (< surv-mass orig-mass))) renorm-applied?)
         (fx<= dropped-cold orig-cold))))

(.def (HolographicResidencyCoRoutingPolicy. self [])
  role:                   'law-thirty-three-holographic-residency-corouting-policy
  q16-one:                +hr-q16-one+
  floor-min-q16:          +hr-floor-min-q16+
  floor-max-q16:          +hr-floor-max-q16+
  max-corouted-batch:     +hr-max-corouted-batch+
  res-mass-floor-q16:     hr-res-mass-floor-q16
  default-k-min:          hr-default-k-min
  effective-wave-floor:   hr-effective-wave-floor-q16
  prune-row!:             hr-prune-row-resident-first
  prune-batch!:           hr-prune-batch-resident-first!
  row-compliant?:         hr-row-compliant?)
