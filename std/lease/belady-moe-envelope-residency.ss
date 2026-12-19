;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 36: Belady-Safe UMA Working-Set Envelope, Zero-Eviction
;;; Two-Tier Pinned Hot-Core / Pre-Wired Transient Staging Ring & Prefill/Decode
;;; Envelope Co-Routing (`std/lease/belady-moe-envelope-residency.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `dev/proofs/lean/InferenceContextSystem/BeladyMoeEnvelopeResidencySafety.lean`
;;;     (Theorems `BE-1a..1e` & `[RED-NEG-BE-1..8]`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsBeladyMoeEnvelopeResidencySpec.lean`
;;;     -> `ics_belady_moe_envelope_residency_spec.qnt` (`9/9` Quint, `8` delta mutants).
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, zero FFI, zero raw sync):
;;;   - `BE-1a`: Hardware-derived Belady-Safe UMA Working-Set Envelope `C_env`
;;;     strictly inside Law 29 WindowServer anti-swap headroom (`ΔSwapouts = 0`),
;;;     fail-closed under critical kernel pressure or active swapout.
;;;   - `BE-1b`: Zero-Eviction Tier-1 Pinned Hot-Core × Tier-2 Shared Pre-Wired
;;;     Transient Staging Ring (`S_cap = 16`, `~51 MiB` total across all layers):
;;;     single-use cold misses NEVER evict Hot-Core and trigger ZERO `bit-62` IOMMU
;;;     binds; hysteresis-gated promotion strictly requires `PW-1c` epoch quiescence.
;;;   - `BE-1c`: Certificate-gated Belady Prefill & Decode Envelope Co-Routing:
;;;     `ZeroUlpExactCert.` (`alpha = 0`) fails closed to literal `0-ULP` everywhere;
;;;     cold-fill prefill (`live < 75% * C_env`) is `100%` exact; warm prefill uses
;;;     `max(prefillMinFloor, resMassFloor(alpha))`; speculative verify spine `b = 0`
;;;     remains `0-ULP` exact (`Law 1 × Law 8 Theorem HM-2`).
;;;   - `BE-1d`: Unconditional Top-1 Dominant Needle Expert Sanctity (`top1Dropped = 0`),
;;;     unconditional resident Hot-Core preservation (`droppedRes = 0`), `kept >= k_min`,
;;;     and exact L1 router-mass conservation (`sum w'_k == orig_sum`).
;;;   - `BE-1e`: Bounded non-evicting `L -> L+1` `MADV_WILLNEED` co-router pre-advising.

(import (only-in :clan/poo/object .def .@ force-object)
        "pre-wired-expert-slab-pool.ss"
        "holographic-residency-corouting.ss")

(export
  +be-prefill-min-floor-q16+
  +be-max-belady-burst-factor+
  +be-default-promote-hysteresis+
  +be-default-staging-slots+
  +be-default-corouter-prefetch-k+
  belady-burst-factor
  belady-safe-budget-mib
  belady-total-envelope-mib
  belady-safe-envelope-cap
  belady-classify-cold-miss
  belady-staging-write-safe?
  belady-two-tier-microwave-count
  belady-effective-row-floor-q16
  belady-prune-envelope-row
  belady-prune-envelope-batch!
  belady-row-compliant?
  belady-corouter-prefetch-safe?
  belady-envelope-system-certified?
  BeladyPreWiredPoolPolicy.
  BeladyMoeEnvelopePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +be-prefill-min-floor-q16+       49152) ;; 0.7500 * 65536 (warm prefill envelope floor)
(def +be-max-belady-burst-factor+         6) ;; up to 6 * K (48 on K=8, 97.8% mass) + 16 staging = 64 in nw=1!
(def +be-default-promote-hysteresis+      2) ;; repeat cold hits above coldest hot slot to promote
(def +be-default-staging-slots+          16) ;; 16 shared pre-wired transient slots (~51 MiB total)
(def +be-default-corouter-prefetch-k+     4) ;; bounded non-blocking MADV_WILLNEED per layer

;; ============================================================================
;; 1. `BE-1a`: Hardware-Derived Belady-Safe UMA Working-Set Envelope Cap
;; ============================================================================

(def (belady-burst-factor
       (kernel-pressure : :fixnum)
       (swapout-rate : :fixnum)
       policy: (policy : :t := BeladyMoeEnvelopePolicy.)) => :fixnum
  (if (or (fx>= kernel-pressure 2) (fx> swapout-rate 0))
    1
    (fxmax 1 (:- (.@ policy max-belady-burst-factor) :fixnum))))

;; Bit-identical to Lean 4 `beladySafeBudgetMiB` (`BE-1a`):
;; Bounded strictly by `host-uma-cap-mib` AND `effective-avail-mib - anti-swap-margin-mib`.
(def (belady-safe-budget-mib
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)) => :fixnum
  (if (or (fx>= kernel-pressure 2) (fx> swapout-rate 0))
    (fxmin (fxmax 0 host-uma-cap-mib) (fxmax 0 um2a-floor-mib))
    (let* ((clean  (fxmax 0 (fx- effective-avail-mib anti-swap-margin-mib)))
           (pct75  (quotient (* clean 75) 100))
           (target (fxmax (fxmax 0 um2a-floor-mib) (:- pct75 :fixnum))))
      (fxmin (fxmax 0 host-uma-cap-mib) (fxmin clean target)))))

(def (belady-total-envelope-mib
       (n-layers : :fixnum)
       (cap-per-layer : :fixnum)
       (slice-bytes : :integer)
       (dense-kv-mib : :fixnum)
       (staging-mib : :fixnum)) => :fixnum
  (fx+ (fx+ (fxmax 0 dense-kv-mib) (fxmax 0 staging-mib))
       (:- (pre-wired-pool-ceil-mib (* (max 0 n-layers) (max 0 cap-per-layer) (max 0 slice-bytes))) :fixnum)))

;; Bit-identical to Lean 4 `beladySafeEnvelopeCap` (`BE-1a`):
;; Automatically scales `C_env` up to `min(E, 8*K)` when host UMA cleanly admits it,
;; and fails closed to `<= K` under critical pressure or active swapout!
(def (belady-safe-envelope-cap
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (slice-bytes : :integer)
       (dense-kv-mib : :fixnum)
       (staging-mib : :fixnum)
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)
       policy: (policy : :t := BeladyMoeEnvelopePolicy.)) => :fixnum
  (let* ((budget   (belady-safe-budget-mib
                     effective-avail-mib anti-swap-margin-mib
                     host-uma-cap-mib um2a-floor-mib kernel-pressure swapout-rate))
         (base-mib (fx+ (fxmax 0 dense-kv-mib) (fxmax 0 staging-mib))))
    (cond
      ((or (fx<= n-layers 0) (fx<= top-k 0) (<= slice-bytes 0) (fx>= top-k n-experts)) 0)
      ((fx<= budget base-mib) 0)
      (else
       (let* ((rem-mib    (fx- budget base-mib))
              (layer-cost (* n-layers slice-bytes))
              (budget-cap (quotient (* rem-mib 1048576) layer-cost))
              (burst      (belady-burst-factor kernel-pressure swapout-rate policy: policy))
              (upper      (fxmin n-experts (fx* top-k burst)))
              (clamped    (min upper budget-cap)))
         (if (< clamped top-k) 0 (:- clamped :fixnum)))))))

;; ============================================================================
;; 2. `BE-1b`: Zero-Eviction Tier-1 Hot-Core × Tier-2 Pre-Wired Staging Gate
;; ============================================================================

;; Bit-identical to Lean 4 `classifyColdMissPlacement` (`BE-1b`):
;;   - `'fill-free-hot-core`: Tier-1 has an empty slot (`0` evictions!).
;;   - `'promote-hot-core`:   Tier-1 is full, candidate beats coldest Hot-Core slot by
;;                            `>= promote-hyst`, slot GPU epoch is quiesced (`<= completed`),
;;                            and slot is not pinned by the current wave.
;;   - `'stage-transient-bypass`: ALL other cold misses stream through the shared
;;                            pre-wired staging slab (`0` Hot-Core evictions, `0` IOMMU churn!).
(def (belady-classify-cold-miss
       (free-hot-slots : :fixnum)
       (cand-freq : :fixnum)
       (coldest-hot-freq : :fixnum)
       (promote-hyst : :fixnum)
       (coldest-slot-gpu-epoch : :fixnum)
       (completed-epoch : :fixnum)
       (coldest-pinned? : :boolean)) => :symbol
  (cond
    ((fx> free-hot-slots 0) 'fill-free-hot-core)
    ((and (fx>= cand-freq (fx+ coldest-hot-freq (fxmax 1 promote-hyst)))
          (fx<= coldest-slot-gpu-epoch completed-epoch)
          (not coldest-pinned?))
     'promote-hot-core)
    (else 'stage-transient-bypass)))

;; Bit-identical to Lean 4 `stagingWriteSafe` (`BE-1b`).
(def (belady-staging-write-safe?
       (stage-slots-used : :fixnum)
       (stage-cap : :fixnum)
       (last-stage-gpu-epoch : :fixnum)
       (completed-epoch : :fixnum)) => :boolean
  (and (fx>= stage-slots-used 0)
       (fx<= stage-slots-used stage-cap)
       (fx<= last-stage-gpu-epoch completed-epoch)))

;; Bit-identical to Lean 4 `twoTierMicroWaveCount` (`BE-1b`).
(def (belady-two-tier-microwave-count
       (cold-stage-count : :fixnum)
       (stage-cap : :fixnum)) => :fixnum
  (cond
    ((fx<= stage-cap 0) 0)
    ((fx<= cold-stage-count stage-cap) 1)
    (else (fxquotient (fx+ cold-stage-count (fx- stage-cap 1)) stage-cap))))

;; ============================================================================
;; 3. `BE-1c` & `BE-1d`: Prefill/Decode Envelope Co-Routing + Top-1 Sanctity
;; ============================================================================

;; Bit-identical to Lean 4 `beladyEffectiveRowFloorQ16` (`BE-1c`):
;;   - `alpha == 0` (`ZeroUlpExactCert.`) -> `65536` EVERYWHERE.
;;   - Prefill (`is-prefill?` or `B > 16`):
;;       * Cold fill (`live * 4 < env-cap * 3`) -> `65536` (`100%` exact Zipfian learning!)
;;       * Warm envelope (`live * 4 >= env-cap * 3`) -> `max(49152, resMassFloorQ16(alpha))`
;;   - Speculative verify (`2 <= B <= 16`) spine row (`row-idx < spine-rows`) -> `65536`!
;;   - Single-stream `B = 1` with `alpha >= 26214` (`ArgmaxInvariantCert.`) -> `65536`!
(def (belady-effective-row-floor-q16
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (row-idx : :fixnum)
       (spine-rows : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (is-prefill? : :boolean := #f)) => :fixnum
  (cond
    ((fx<= alpha-q16 0) +hr-q16-one+)
    ((or is-prefill? (fx> batch +hr-max-corouted-batch+))
     (if (fx< (fx* live-hot-slots 4) (fx* env-cap 3))
       +hr-q16-one+
       (fxmax +be-prefill-min-floor-q16+ (hr-res-mass-floor-q16 alpha-q16))))
    ((and (fx>= batch 2) (fx< row-idx spine-rows)) +hr-q16-one+)
    ((and (fx= batch 1) (fx>= alpha-q16 +hr-b1-prune-max-alpha-q16+)) +hr-q16-one+)
    (else (hr-res-mass-floor-q16 alpha-q16))))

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

;; Pure `B = 1` Envelope Co-Routing with Unconditional Top-1 Dominant Needle Sanctity
;; (`BE-1c` + `BE-1d`). Single-pass `orig-sum` + `top1-k` discovery; fail-closed on negative `k-min`.
;; Returns `(values kept-eids kept-ws zero-w-skipped cold-dropped renorm?)`.
(def (belady-prune-envelope-row
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (eids : :list)
       (ws : :list)
       (alpha-q16 : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (k-min : :fixnum := 4)
       floor-override-q16: (floor-ovr : :t := #f))
  (when (fx< k-min 0)
    (error "belady-prune-envelope-row: k-min must be non-negative" k-min))
  (let* ((base-fl   (belady-effective-row-floor-q16 alpha-q16 1 0 1 live-hot-slots env-cap #f))
         (eff-floor (if (and (fixnum? floor-ovr) (fx> alpha-q16 0) (fx< (:- floor-ovr :fixnum) +hr-q16-one+))
                      (hr-clamp-floor-q16 (:- floor-ovr :fixnum))
                      base-fl)))
    ;; Single pass over `ws` computes BOTH `orig-sum` and `top1-k` (eliminating a full linear scan).
    (let-values (((orig-sum top1-k)
                  (let lp ((r ws) (k 0) (s 0.0) (bk -1) (bw -1.0))
                    (if (null? r)
                      (values s bk)
                      (let ((w (:- (car r) :flonum)))
                        (if (and (flfinite? w) (fl> w 0.0))
                          (if (fl> w bw)
                            (lp (cdr r) (fx+ k 1) (fl+ s w) k w)
                            (lp (cdr r) (fx+ k 1) (fl+ s w) bk bw))
                          (lp (cdr r) (fx+ k 1) s bk bw)))))))
      (if (or (fx>= eff-floor +hr-q16-one+) (fl<= orig-sum 1e-12))
        (let lp ((es eids) (ww ws) (ke '()) (kw '()) (zw 0))
          (if (or (null? es) (null? ww))
            (values (reverse ke) (reverse kw) zw 0 (fx> zw 0))
            (let ((e (:- (car es) :fixnum)) (w (:- (car ww) :flonum)))
              (if (and (flfinite? w) (fl> w 0.0))
                (lp (cdr es) (cdr ww) (cons e ke) (cons w kw) zw)
                (lp (cdr es) (cdr ww) ke kw (fx+ zw 1))))))
        (let split ((es eids) (ww ws) (k 0) (kept '()) (cold '()) (ks 0.0) (kc 0) (zw 0))
          (if (or (null? es) (null? ww))
            (let* ((floor-f (fl/ (exact->inexact eff-floor) 65536.0))
                   (target  (fl* floor-f orig-sum))
                   (scold   (%sort-cold-desc cold)))
              (let admit ((r scold) (acc (reverse kept)) (cs ks) (cc kc) (cd 0))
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
            (let ((e (:- (car es) :fixnum)) (w (:- (car ww) :flonum)))
              (cond
                ((not (and (flfinite? w) (fl> w 0.0)))
                 (split (cdr es) (cdr ww) (fx+ k 1) kept cold ks kc (fx+ zw 1)))
                ((or (fx= k top1-k) (fx>= (pre-wired-pool-lookup-slot pool li e) 0))
                 (split (cdr es) (cdr ww) (fx+ k 1)
                        (cons (cons k (cons e w)) kept) cold
                        (fl+ ks w) (fx+ kc 1) zw))
                (else
                 (split (cdr es) (cdr ww) (fx+ k 1)
                        kept (cons (cons k (cons e w)) cold)
                        ks kc zw))))))))))

;; In-place descending insertion sort on parallel K-sized scratch vectors `(ks, es, ws)`
;; by `(w desc, eid asc)`. Zero cons-cell allocations per row!
(def (%sort-cold-scratch-desc! (ks : :vector) (es : :vector) (ws : :f64vector) (n : :fixnum))
  (do ((i 1 (fx+ i 1))) ((fx>= i n))
    (let ((ki (vector-ref ks i))
          (ei (:- (vector-ref es i) :fixnum))
          (wi (f64vector-ref ws i)))
      (let shift ((j (fx- i 1)))
        (if (and (fx>= j 0)
                 (let ((wj (f64vector-ref ws j)))
                   (or (fl> wi wj)
                       (and (fl= wi wj)
                            (fx< ei (:- (vector-ref es j) :fixnum))))))
          (begin
            (vector-set! ks (fx+ j 1) (vector-ref ks j))
            (vector-set! es (fx+ j 1) (vector-ref es j))
            (f64vector-set! ws (fx+ j 1) (f64vector-ref ws j))
            (shift (fx- j 1)))
          (begin
            (vector-set! ks (fx+ j 1) ki)
            (vector-set! es (fx+ j 1) ei)
            (f64vector-set! ws (fx+ j 1) wi)))))))

;; In-place Batched (`B >= 1`) Law 36 Belady Envelope Co-Router (`BE-1c` + `BE-1d`).
;; Hardened with fail-closed buffer/dimension bounds and optimized for hot-path throughput:
;;   - Hoists wave-invariant floor calculation out of the `B`-row loop.
;;   - Zero heap allocations on exact (`ZeroUlpExactCert.` / cold-fill) waves.
;;   - Reusable `K`-sized scratch vectors eliminate `O(B*K)` cons-cell churn per batch.
;; Returns `(values zero-w-skipped cold-dropped rows-pruned rows-exact any-renorm? prefill-pruned)`.
(def (belady-prune-envelope-batch!
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (B : :fixnum)
       (K : :fixnum)
       (n-experts : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (alpha-q16 : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (k-min : :fixnum := 4)
       (is-prefill? : :boolean := #f)
       (spine-rows : :fixnum := 1))
  (when (or (fx< B 0) (fx<= K 0) (fx<= n-experts 0) (fx< k-min 0))
    (error "belady-prune-envelope-batch!: invalid dimensions" B K n-experts k-min))
  (let ((needed (fx* B K)))
    (when (or (fx< (u32vector-length ids-u32) needed)
              (fx< (f32vector-length ws-f32) needed))
      (error "belady-prune-envelope-batch!: buffer shorter than B*K"
             needed (u32vector-length ids-u32) (f32vector-length ws-f32))))
  (let* ((tot-zw    0)
         (tot-cd    0)
         (r-pruned  0)
         (r-exact   0)
         (pf-prun   0)
         (any-ren?  #f)
         (pf-wave?  (or is-prefill? (fx> B +hr-max-corouted-batch+)))
         ;; Hoist constant wave floor once for prefill / zero-alpha waves
         (const-fl  (if (or pf-wave? (fx<= alpha-q16 0))
                      (belady-effective-row-floor-q16
                        alpha-q16 B 0 spine-rows live-hot-slots env-cap is-prefill?)
                      -1))
         ;; Lazily allocated K-sized scratch buffers (zero allocations on exact waves!)
         (kept-ks   #f)
         (kept-ws   #f)
         (cold-ks   #f)
         (cold-es   #f)
         (cold-ws   #f))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (let* ((base   (fx* b K))
             (eff-fl (if (fx>= const-fl 0)
                       const-fl
                       (belady-effective-row-floor-q16
                         alpha-q16 B b spine-rows live-hot-slots env-cap is-prefill?)))
             (orig-s 0.0)
             (row-zw 0)
             (top1-k -1)
             (top1-w -1.0))
        ;; Pass 1: HR-1a zero-weight sentinel + row mass + Top-1 dominant slot discovery
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let* ((idx (fx+ base k))
                 (eid (u32vector-ref ids-u32 idx))
                 (w   (f32vector-ref ws-f32 idx)))
            (if (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
              (begin
                (set! orig-s (fl+ orig-s w))
                (when (fl> w top1-w) (set! top1-w w) (set! top1-k k)))
              (begin
                (u32vector-set! ids-u32 idx n-experts)
                (set! row-zw (fx+ row-zw 1))))))
        (set! tot-zw (fx+ tot-zw row-zw))
        (if (or (fx>= eff-fl +hr-q16-one+) (fl<= orig-s 1e-12))
          (set! r-exact (fx+ r-exact 1))
          ;; Pass 2: Zero-cons scratch-vector Top-1 + Resident-First split & in-place cold-tail admission
          (begin
            (unless kept-ks
              (set! kept-ks (make-vector K 0))
              (set! kept-ws (make-f64vector K 0.0))
              (set! cold-ks (make-vector K 0))
              (set! cold-es (make-vector K 0))
              (set! cold-ws (make-f64vector K 0.0)))
            (let ((kc 0) (cc 0) (ks 0.0)
                  (kks (:- kept-ks :vector))
                  (kws (:- kept-ws :f64vector))
                  (cks (:- cold-ks :vector))
                  (ces (:- cold-es :vector))
                  (cws (:- cold-ws :f64vector)))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let* ((idx (fx+ base k))
                       (eid (u32vector-ref ids-u32 idx)))
                  (when (fx< eid n-experts)
                    (let ((w (f32vector-ref ws-f32 idx)))
                      (if (or (fx= k top1-k) (fx>= (pre-wired-pool-lookup-slot pool li eid) 0))
                        (begin
                          (vector-set! kks kc k)
                          (f64vector-set! kws kc w)
                          (set! kc (fx+ kc 1))
                          (set! ks (fl+ ks w)))
                        (begin
                          (vector-set! cks cc k)
                          (vector-set! ces cc eid)
                          (f64vector-set! cws cc w)
                          (set! cc (fx+ cc 1))))))))
              (when (fx> cc 1)
                (%sort-cold-scratch-desc! cks ces cws cc))
              (let* ((floor-f (fl/ (exact->inexact eff-fl) 65536.0))
                     (target  (fl* floor-f orig-s))
                     (admitted-c 0)
                     (cs ks))
                ;; Admit descending cold experts until BOTH mass floor and k-min are satisfied
                (let lp ((i 0))
                  (when (fx< i cc)
                    (if (and (fl>= cs target) (fx>= (fx+ kc admitted-c) k-min))
                      (void)
                      (begin
                        (set! cs (fl+ cs (f64vector-ref cws i)))
                        (set! admitted-c (fx+ admitted-c 1))
                        (lp (fx+ i 1))))))
                (let ((nd (fx- cc admitted-c)))
                  (if (fx= nd 0)
                    (set! r-exact (fx+ r-exact 1))
                    (let ((scale (if (fl> cs 1e-12) (fl/ orig-s cs) 1.0)))
                      (set! tot-cd (fx+ tot-cd nd))
                      (set! r-pruned (fx+ r-pruned 1))
                      (when pf-wave? (set! pf-prun (fx+ pf-prun nd)))
                      (set! any-ren? #t)
                      ;; Mark dropped cold tail slots with sentinel `n-experts` & zero weight
                      (do ((i admitted-c (fx+ i 1))) ((fx>= i cc))
                        (let ((idx (fx+ base (:- (vector-ref cks i) :fixnum))))
                          (u32vector-set! ids-u32 idx n-experts)
                          (f32vector-set! ws-f32 idx 0.0)))
                      ;; Rescale kept resident + Top-1 slots
                      (do ((i 0 (fx+ i 1))) ((fx>= i kc))
                        (let ((idx (fx+ base (:- (vector-ref kks i) :fixnum))))
                          (f32vector-set! ws-f32 idx (fl* (f64vector-ref kws i) scale))))
                      ;; Rescale admitted cold slots
                      (do ((i 0 (fx+ i 1))) ((fx>= i admitted-c))
                        (let ((idx (fx+ base (:- (vector-ref cks i) :fixnum))))
                          (f32vector-set! ws-f32 idx (fl* (f64vector-ref cws i) scale)))))))))))))
    (values tot-zw tot-cd r-pruned r-exact any-ren? pf-prun)))

;; ============================================================================
;; 4. Executable Compliance & Certification Oracles (`BE-1a..1e`)
;; ============================================================================

;; Bit-identical to Lean 4 `beladyRowCompliant`.
(def (belady-row-compliant?
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (row-idx : :fixnum)
       (spine-rows : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (is-prefill? : :boolean)
       (k-min : :fixnum)
       (pos-count : :fixnum)
       (orig-cold : :fixnum)
       (kept-count : :fixnum)
       (dropped-cold : :fixnum)
       (dropped-res : :fixnum)
       (top1-dropped : :fixnum)
       (zero-w-materialized : :fixnum)
       (orig-mass : :integer)
       (surv-mass : :integer)
       (renorm-applied? : :boolean)) => :boolean
  (let ((fl (belady-effective-row-floor-q16
              alpha-q16 batch row-idx spine-rows live-hot-slots env-cap is-prefill?)))
    (and (fx= zero-w-materialized 0)
         (fx= dropped-res 0)
         (fx= top1-dropped 0)
         (or (not (fx= fl +hr-q16-one+)) (fx= dropped-cold 0))
         (>= (* surv-mass +hr-q16-one+) (* orig-mass fl))
         (fx>= kept-count (fxmin pos-count k-min))
         (or (not (and (fx> dropped-cold 0) (< surv-mass orig-mass))) renorm-applied?)
         (fx<= dropped-cold orig-cold))))

;; Bit-identical to Lean 4 `corouterPrefetchSafe` (`BE-1e`).
(def (belady-corouter-prefetch-safe?
       (requested-count : :fixnum)
       (issued-count : :fixnum)
       (max-prefetch-k : :fixnum)
       (evictions-triggered : :fixnum)
       (blocking-waits : :fixnum)) => :boolean
  (and (fx>= issued-count 0)
       (fx<= issued-count max-prefetch-k)
       (fx<= issued-count requested-count)
       (fx= evictions-triggered 0)
       (fx= blocking-waits 0)))

;; Bit-identical to Lean 4 `beladyEnvelopeSystemCertified` (`BE-1a..1e`).
(def (belady-envelope-system-certified?
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (slice-bytes : :integer)
       (dense-kv-mib : :fixnum)
       (staging-mib : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (kernel-pressure : :fixnum)
       (swapout-rate : :fixnum)
       (hot-core-evicts-on-single-cold : :fixnum)
       (dynamic-staging-buf-creates : :fixnum)
       (stage-slots-used : :fixnum)
       (last-stage-gpu-epoch : :fixnum)
       (completed-epoch : :fixnum)
       (row-ok? : :boolean)
       (prefetch-ok? : :boolean)) => :boolean
  (let ((max-cap (belady-safe-envelope-cap
                   n-layers n-experts top-k slice-bytes dense-kv-mib staging-mib
                   effective-avail-mib anti-swap-margin-mib host-uma-cap-mib
                   um2a-floor-mib kernel-pressure swapout-rate))
        (budget  (belady-safe-budget-mib
                   effective-avail-mib anti-swap-margin-mib host-uma-cap-mib
                   um2a-floor-mib kernel-pressure swapout-rate)))
    (and (fx<= env-cap max-cap)
         (fx<= (belady-total-envelope-mib n-layers env-cap slice-bytes dense-kv-mib staging-mib) budget)
         (fx= hot-core-evicts-on-single-cold 0)
         (fx= dynamic-staging-buf-creates 0)
         (belady-staging-write-safe? stage-slots-used stage-cap last-stage-gpu-epoch completed-epoch)
         row-ok?
         prefetch-ok?)))

(.def (BeladyPreWiredPoolPolicy. self [PreWiredExpertSlabPoolPolicy.])
  policy-id:        'law36-belady-pre-wired-pool-policy
  max-burst-factor: +be-max-belady-burst-factor+)

(.def (BeladyMoeEnvelopePolicy. self [])
  role:                       'law-thirty-six-belady-moe-envelope-residency-policy
  prefill-min-floor-q16:      +be-prefill-min-floor-q16+
  max-belady-burst-factor:    +be-max-belady-burst-factor+
  default-promote-hysteresis: +be-default-promote-hysteresis+
  default-staging-slots:      +be-default-staging-slots+
  default-corouter-prefetch-k: +be-default-corouter-prefetch-k+
  safe-budget-mib:            belady-safe-budget-mib
  safe-envelope-cap:          belady-safe-envelope-cap
  classify-cold-miss:         belady-classify-cold-miss
  staging-write-safe?:        belady-staging-write-safe?
  effective-row-floor-q16:    belady-effective-row-floor-q16
  prune-envelope-row:         belady-prune-envelope-row
  prune-envelope-batch!:      belady-prune-envelope-batch!
  row-compliant?:             belady-row-compliant?
  corouter-prefetch-safe?:    belady-corouter-prefetch-safe?
  system-certified?:          belady-envelope-system-certified?)

(for-each force-object
  (list BeladyPreWiredPoolPolicy.
        BeladyMoeEnvelopePolicy.))
