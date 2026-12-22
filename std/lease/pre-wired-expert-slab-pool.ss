;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 32: Pre-Wired Contiguous Expert-Slab Pool, Zero-Churn
;;; Staging & Dual-Regime Hot-Core/Probation Residency Policy
;;; (`std/lease/pre-wired-expert-slab-pool.ss`).
;;;
;;; Pure Tier-1 Scheme policy mirroring Lean 4 `PreWiredExpertSlabPoolSafety.lean`
;;; (`PW-1a..1e`, `[RED-NEG-PW-1..7]`) and `IcsPreWiredExpertSlabPoolSpec.lean`
;;; (`LeanPoo.Quint`) 1:1:
;;;   - `PW-1a`: UM-2a-bounded adaptive pool cap (`dense+kv + ceil(L*C*slice) <= budget`)
;;;     with ZERO dynamic decode `MTLBuffer` create/destroy IOMMU churn.
;;;   - `PW-1b`: Exact contiguous slot byte-range algebra (`slot * stride`, disjoint).
;;;   - `PW-1c`: Strict epoch-quiesced copy guard (`slotGpuEpoch <= completedEpoch`).
;;;   - `PW-1d`: Dual-regime Hot-Core (`cap - K`) + Probation (`K`) decaying LFU-Recency
;;;     eviction + Right-Aligned Frequency-Ascending prefill micro-wave partitioning.
;;;   - `PW-1e`: Hardware-honest `poolCertified` gate + `L -> L+1` Holographic Co-Routing
;;;     predictor for non-blocking `MADV_WILLNEED` pre-advising.
;;;
;;; Strict Constitutional Boundaries:
;;;   - `STD_IMPORTS_HIGHER = 0` (imports ONLY `:clan/poo/object` + `std/contracts/objects`).
;;;   - ZERO C/FFI, ZERO raw OS I/O, ZERO raw boxes/mutexes, ZERO model hardcodes.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies))

(export
  PreWiredExpertSlabPoolPolicy.
  (struct-out pre-wired-pool-slot)
  (struct-out pre-wired-pool-state)
  (struct-out pre-wired-pool-certificate)
  pre-wired-pool-ceil-mib
  pre-wired-pool-total-wired-mib
  pre-wired-pool-adaptive-cap
  pre-wired-pool-hot-core-cap
  pre-wired-pool-probation-cap
  pre-wired-pool-partition-prefill-waves
  create-pre-wired-pool-state
  pre-wired-pool-record-whole-chunk!
  pre-wired-pool-record-monolithic-exps!
  pre-wired-pool-record-decode-buf-create!
  pre-wired-pool-record-decode-buf-destroy!
  pre-wired-pool-activate-pools!
  pre-wired-pool-layer-cap
  pre-wired-pool-lookup-slot
  pre-wired-pool-plan-wave!
  pre-wired-pool-mark-wave-submitted!
  pre-wired-pool-complete-epoch!
  pre-wired-pool-drain-all!
  pre-wired-pool-corouter-observe!
  pre-wired-pool-corouter-predict
  pre-wired-pool-corouter-predict-confident
  pre-wired-pool-certify
  pre-wired-pool-stats
  pre-wired-pool-policy-slot-dependencies)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. POO Policy Prototype (`Law 32 PW-1a..1e`)
;; ============================================================================

(.def (PreWiredExpertSlabPoolPolicy. self [])
  policy-id:          'law32-pre-wired-expert-slab-pool
  max-burst-factor:   4
  age-period-waves:   32
  corouter-prefetch-k: 4
  bytes-per-mib:      1048576)

;; ============================================================================
;; 2. UM-2a-Bounded Adaptive Cap & Dual-Regime Algebra (`PW-1a`, `PW-1d`)
;; ============================================================================

(def (pre-wired-pool-ceil-mib
       (total-bytes : :integer)
       (bytes-per-mib : :integer := 1048576)) => :integer
  (if (or (<= total-bytes 0) (<= bytes-per-mib 0))
    0
    (quotient (+ total-bytes (- bytes-per-mib 1)) bytes-per-mib)))

(def (pre-wired-pool-total-wired-mib
       (n-layers : :fixnum)
       (cap-per-layer : :fixnum)
       (slice-bytes : :integer)
       (dense-and-kv-mib : :fixnum)
       policy: (policy : :t := PreWiredExpertSlabPoolPolicy.)) => :fixnum
  (let* ((mib-b (max 1 (:- (.@ policy bytes-per-mib) :integer)))
         (tot   (* (max 0 n-layers) (max 0 cap-per-layer) (max 0 slice-bytes))))
    (fx+ (fxmax 0 dense-and-kv-mib) (:- (pre-wired-pool-ceil-mib tot mib-b) :fixnum))))

;; Exact Lean 4 `adaptivePoolCap` isomorphism (`Theorem PW-1a`):
;; Fail-closed to `0` if even `top-k` slices breach `um2a-wired-budget-mib`.
(def (pre-wired-pool-adaptive-cap
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (slice-bytes : :integer)
       (dense-and-kv-mib : :fixnum)
       (um2a-wired-budget-mib : :fixnum)
       policy: (policy : :t := PreWiredExpertSlabPoolPolicy.)) => :fixnum
  (let ((max-burst (fxmax 1 (:- (.@ policy max-burst-factor) :fixnum)))
        (mib-b     (max 1 (:- (.@ policy bytes-per-mib) :integer))))
    (cond
      ((or (fx<= n-layers 0) (fx<= top-k 0) (<= slice-bytes 0) (fx>= top-k n-experts)) 0)
      ((fx<= um2a-wired-budget-mib dense-and-kv-mib) 0)
      (else
       (let* ((rem-mib    (fx- um2a-wired-budget-mib dense-and-kv-mib))
              (layer-cost (* n-layers slice-bytes))
              (budget-cap (quotient (* rem-mib mib-b) layer-cost))
              (upper      (fxmin n-experts (fx* top-k max-burst)))
              (clamped    (min upper budget-cap)))
         (if (< clamped top-k) 0 (:- clamped :fixnum)))))))

(def (pre-wired-pool-hot-core-cap (cap : :fixnum) (top-k : :fixnum)) => :fixnum
  (if (fx> cap top-k) (fx- cap top-k) 0))

(def (pre-wired-pool-probation-cap (cap : :fixnum) (top-k : :fixnum)) => :fixnum
  (fxmin (fxmax 0 cap) (fxmax 0 top-k)))

;; ============================================================================
;; 3. Right-Aligned Frequency-Ascending Prefill Wave Partitioner (`PW-1d`)
;; ============================================================================

;; Simple deterministic merge-sort on `(eid . freq)` pairs:
;; ascending by `freq`, tie-broken ascending by `eid`.
(def (%sort-expert-freqs (pairs : :list)) => :list
  (def (%merge a b)
    (let lp ((x a) (y b) (acc '()))
      (cond
        ((null? x) (append (reverse acc) y))
        ((null? y) (append (reverse acc) x))
        (else
         (let* ((px (car x)) (py (car y))
                (fx (cdr px)) (fy (cdr py)))
           (if (or (fx< fx fy) (and (fx= fx fy) (fx<= (car px) (car py))))
             (lp (cdr x) y (cons px acc))
             (lp x (cdr y) (cons py acc))))))))
  (def (%msort lst n)
    (if (fx<= n 1)
      lst
      (let* ((mid (fxquotient n 2))
             (left (let take ((r lst) (k 0) (acc '()))
                     (if (fx>= k mid) (cons (reverse acc) r)
                       (take (cdr r) (fx+ k 1) (cons (car r) acc))))))
        (%merge (%msort (car left) mid) (%msort (cdr left) (fx- n mid))))))
  (%msort pairs (length pairs)))

;; Partition `(eid . freq)` alist into micro-waves of size `<= cap` such that:
;;   - Wave 0 absorbs the cold-tail remainder `m % cap` (if `m > cap` and `m % cap > 0`);
;;   - Every subsequent wave has FULL size `cap`, so the FINAL wave holds the exact
;;     `min(m, cap)` highest-frequency prompt experts (`Theorem PW-1d`)!
(def (pre-wired-pool-partition-prefill-waves
       (expert-freq-alist : :list)
       (cap-per-layer : :fixnum)) => :list
  (let* ((cap  (fxmax 1 cap-per-layer))
         (ord  (map car (%sort-expert-freqs expert-freq-alist)))
         (m    (length ord)))
    (cond
      ((fx<= m 0) '())
      ((fx<= m cap) (list ord))
      (else
       (let* ((rem   (fxmodulo m cap))
              (first-sz (if (fx= rem 0) cap rem)))
         (let split-k ((xs ord) (k first-sz) (waves '()))
           (if (null? xs)
             (reverse waves)
             (let take ((r xs) (i 0) (cur '()))
               (if (or (null? r) (fx>= i k))
                 (split-k r cap (cons (reverse cur) waves))
                 (take (cdr r) (fx+ i 1) (cons (car r) cur)))))))))))

;; ============================================================================
;; 4. Dual-Regime Hot-Core/Probation Slot State & Race-Free Planner (`PW-1c`)
;; ============================================================================

(defstruct pre-wired-pool-slot
  ((slot-idx          : :fixnum)
   (expert-id         : :fixnum) ;; `-1` = free
   (freq              : :fixnum)
   (last-used-tick    : :fixnum)
   (last-gpu-epoch    : :fixnum)
   (pinned-wave-epoch : :fixnum)
   (hot?              : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/lease#pre-wired-pool-slot)

(defstruct pre-wired-pool-state
  ((n-layers                  : :fixnum)
   (n-experts                 : :fixnum)
   (top-k                     : :fixnum)
   (cap-per-layer             : :fixnum)
   (hot-core-cap              : :fixnum)
   (slice-bytes               : :integer)
   (dense-and-kv-mib          : :fixnum)
   (um2a-wired-budget-mib     : :fixnum)
   (whole-file-chunks-bound   : :fixnum)
   (monolithic-exps-bound     : :fixnum)
   (dynamic-decode-buf-creates  : :fixnum)
   (dynamic-decode-buf-destroys : :fixnum)
   (live-resident-slots       : :fixnum)
   (max-active-wave-size      : :fixnum)
   (slot-alias-count          : :fixnum)
   (submit-epoch              : :fixnum)
   (completed-epoch           : :fixnum)
   (max-copied-slot-gpu-epoch : :fixnum)
   (tick-counter              : :fixnum)
   (wave-counter              : :fixnum)
   (hits                      : :fixnum)
   (misses                    : :fixnum)
   (evictions                 : :fixnum)
   (hot-hits                  : :fixnum)
   (prob-hits                 : :fixnum)
   (layers-vec                : :vector) ;; vector of vector of `pre-wired-pool-slot`
   (e2s-vec                   : :vector) ;; vector of `s32vector(E)` (`-1` = absent, `0..cap-1` = slot)
   (hot-counts                : :s32vector)
   (corouter-vec              : :vector) ;; `L-1` vectors of `E` alists `((next-eid . cnt) ...)`
   (policy                    : :t))
  transparent: #t)

(defstruct pre-wired-pool-certificate
  ((certified?                : :boolean)
   (reason                    : :symbol)
   (n-layers                  : :fixnum)
   (n-experts                 : :fixnum)
   (top-k                     : :fixnum)
   (cap-per-layer             : :fixnum)
   (hot-core-cap              : :fixnum)
   (whole-file-chunks-bound   : :fixnum)
   (monolithic-exps-bound     : :fixnum)
   (dynamic-decode-buf-creates  : :fixnum)
   (dynamic-decode-buf-destroys : :fixnum)
   (live-resident-slots       : :fixnum)
   (max-slots                 : :fixnum)
   (wired-total-mib           : :fixnum)
   (um2a-wired-budget-mib     : :fixnum))
  transparent: #t)

(def (create-pre-wired-pool-state
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       slice-bytes:           (slice-bytes : :integer := 0)
       dense-and-kv-mib:      (dense-kv-mib : :fixnum := 0)
       um2a-wired-budget-mib: (budget-mib : :fixnum := 4901)
       cap-per-layer:         (cap-opt : :t := #f)
       layer-caps-vec:        (layer-caps-opt : :t := #f)
       policy:                (policy : :t := PreWiredExpertSlabPoolPolicy.))
  => pre-wired-pool-state
  (let* ((nl  (fxmax 0 n-layers))
         (ne  (fxmax 0 n-experts))
         (tk  (fxmax 0 top-k))
         (base-cap (if (fixnum? cap-opt)
                     (fxmax 0 (:- cap-opt :fixnum))
                     (pre-wired-pool-adaptive-cap
                       nl ne tk slice-bytes dense-kv-mib budget-mib policy: policy)))
         (use-lcv? (and (vector? layer-caps-opt) (fx= (vector-length layer-caps-opt) nl) (fx> nl 0)))
         ;; Guarantee `cap-per-layer <= lcap[l]` for every layer so uniform consumers remain strictly in-bounds,
         ;; while `(pre-wired-pool-layer-cap pool l)` exposes exact Fisher per-layer slot counts.
         (cap (if (not use-lcv?)
                base-cap
                (let lp ((l 0) (mn ne))
                  (if (fx>= l nl)
                    (fxmax 0 mn)
                    (let ((lc (fxmin ne (fxmax tk (:- (vector-ref layer-caps-opt l) :fixnum)))))
                      (lp (fx+ l 1) (fxmin mn lc)))))))
         (hcap (pre-wired-pool-hot-core-cap cap tk))
         (lvec (make-vector nl #f))
         (e2sv (make-vector nl #f))
         (hcnt (make-s32vector nl 0))
         (crv  (make-vector (fxmax 0 (fx- nl 1)) #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let* ((lcap (if use-lcv?
                     (fxmin ne (fxmax tk (:- (vector-ref layer-caps-opt l) :fixnum)))
                     cap))
             (sv   (make-vector lcap #f))
             (e2   (make-s32vector ne -1)))
        (do ((s 0 (fx+ s 1))) ((fx>= s lcap))
          (vector-set! sv s (make-pre-wired-pool-slot s -1 0 0 0 0 #f)))
        (vector-set! lvec l sv)
        (vector-set! e2sv l e2)))
    (do ((l 0 (fx+ l 1))) ((fx>= l (vector-length crv)))
      (vector-set! crv l (make-vector ne '())))
    (make-pre-wired-pool-state
      nl ne tk cap hcap (max 0 slice-bytes) (fxmax 0 dense-kv-mib) (fxmax 0 budget-mib)
      0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 lvec e2sv hcnt crv policy)))

(def (pre-wired-pool-record-whole-chunk! (p : pre-wired-pool-state)) => :void
  (set! (pre-wired-pool-state-whole-file-chunks-bound p)
    (fx+ (pre-wired-pool-state-whole-file-chunks-bound p) 1)) (void))

(def (pre-wired-pool-record-monolithic-exps! (p : pre-wired-pool-state)) => :void
  (set! (pre-wired-pool-state-monolithic-exps-bound p)
    (fx+ (pre-wired-pool-state-monolithic-exps-bound p) 1)) (void))

(def (pre-wired-pool-record-decode-buf-create! (p : pre-wired-pool-state)) => :void
  (set! (pre-wired-pool-state-dynamic-decode-buf-creates p)
    (fx+ (pre-wired-pool-state-dynamic-decode-buf-creates p) 1)) (void))

(def (pre-wired-pool-record-decode-buf-destroy! (p : pre-wired-pool-state)) => :void
  (set! (pre-wired-pool-state-dynamic-decode-buf-destroys p)
    (fx+ (pre-wired-pool-state-dynamic-decode-buf-destroys p) 1)) (void))

(def (pre-wired-pool-activate-pools! (p : pre-wired-pool-state)) => :void
  (let* ((lv (pre-wired-pool-state-layers-vec p))
         (nl (vector-length lv))
         (tot (let lp ((l 0) (acc 0))
                (if (fx>= l nl) acc
                  (lp (fx+ l 1) (fx+ acc (vector-length (:- (vector-ref lv l) :vector))))))))
    (set! (pre-wired-pool-state-live-resident-slots p)
      (if (fx> tot 0) tot (fx* (pre-wired-pool-state-n-layers p) (pre-wired-pool-state-cap-per-layer p)))))
  (void))

;; `O(1)` slot lookup (`-1` if expert is not resident in `layer-idx`).
(def (pre-wired-pool-layer-cap (p : pre-wired-pool-state) (layer-idx : :fixnum)) => :fixnum
  (let ((lv (pre-wired-pool-state-layers-vec p)))
    (if (and (fx>= layer-idx 0) (fx< layer-idx (vector-length lv)))
      (vector-length (:- (vector-ref lv layer-idx) :vector))
      (pre-wired-pool-state-cap-per-layer p))))

(def (pre-wired-pool-lookup-slot
       (p : pre-wired-pool-state)
       (layer-idx : :fixnum)
       (expert-id : :fixnum)) => :fixnum
  (let ((e2sv (pre-wired-pool-state-e2s-vec p)))
    (if (or (fx< layer-idx 0) (fx>= layer-idx (vector-length e2sv))
            (fx< expert-id 0) (fx>= expert-id (pre-wired-pool-state-n-experts p)))
      -1
      (s32vector-ref (:- (vector-ref e2sv layer-idx) :s32vector) expert-id))))

(def (%age-layer-freqs! (slots : :vector)) => :void
  (let ((n (vector-length slots)))
    (do ((s 0 (fx+ s 1))) ((fx>= s n))
      (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
             (f  (pre-wired-pool-slot-freq sl)))
        (when (fx> f 1)
          (set! (pre-wired-pool-slot-freq sl) (fxarithmetic-shift-right f 1)))))))

;; Plan one wave (`(length active-experts) <= cap-per-layer`) for `layer-idx`:
;;   - Pass 1: `O(K)` pin hits + increment frequency + promote `probation -> hot-core`
;;     when `freq >= 2` (respecting `hot-core-cap`, demoting coldest hot slot if full).
;;   - Pass 2: Assign free or quiesced (`last-gpu-epoch <= completed-epoch`) victim slots,
;;     preferring `probation` (`not hot?`) lowest `(freq, last-used-tick)` BEFORE touching
;;     Protected Hot Core (`Theorem PW-1c` + `PW-1d`)!
;; Returns `(values hits-count miss-plans)` where `miss-plans` = `((eid . slot-idx) ...)`.
(def (pre-wired-pool-plan-wave!
       (p : pre-wired-pool-state)
       (layer-idx : :fixnum)
       (active-experts : :list)
       (wave-epoch : :fixnum)
       (prefill-freq-alist : :t := #f))
  (let* ((slots  (:- (vector-ref (pre-wired-pool-state-layers-vec p) layer-idx) :vector))
         (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec p) layer-idx) :s32vector))
         (hcnts  (pre-wired-pool-state-hot-counts p))
         (cap    (vector-length slots))
         (hcap   (pre-wired-pool-state-hot-core-cap p))
         (comp   (pre-wired-pool-state-completed-epoch p))
         (wlen   (length active-experts))
         (pol    (pre-wired-pool-state-policy p))
         (age-p  (fxmax 8 (:- (.@ pol age-period-waves) :fixnum))))
    (when (fx> wlen cap)
      (error "pre-wired-pool-plan-wave!: wave exceeds cap-per-layer" layer-idx wlen cap))
    (when (fx> wlen (pre-wired-pool-state-max-active-wave-size p))
      (set! (pre-wired-pool-state-max-active-wave-size p) wlen))
    (let* ((nl (fxmax 1 (pre-wired-pool-state-n-layers p)))
           (wc (fx+ (pre-wired-pool-state-wave-counter p) 1)))
      (set! (pre-wired-pool-state-wave-counter p) wc)
      ;; All-layer periodic aging (`UnifiedDecodeParityAndGovernanceSafety.lean`):
      ;; decay frequencies across EVERY layer `0 .. nl-1` (refuting single-layer
      ;; aging that left layers `0 .. nl-2` frozen at freq=255 across topic shifts).
      (when (fx= (fxmodulo wc (fx* age-p nl)) 0)
        (let ((lvec (pre-wired-pool-state-layers-vec p)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (%age-layer-freqs! (:- (vector-ref lvec l) :vector))))))
    (let ((hits 0)
          (miss-eids '()))
      ;; Pass 1: Pin ALL hits in `O(1)` per expert BEFORE picking any eviction victim!
      (for-each
        (lambda (e)
          (let ((s (s32vector-ref e2s e)))
            (if (fx>= s 0)
              (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                     (tk (fx+ (pre-wired-pool-state-tick-counter p) 1))
                     (nf (fxmin 255 (fx+ (pre-wired-pool-slot-freq sl)
                                         (if (pair? prefill-freq-alist)
                                           (let ((pr (assv e prefill-freq-alist)))
                                             (if pr (fxmax 1 (cdr pr)) 1))
                                           1)))))
                (set! (pre-wired-pool-state-tick-counter p) tk)
                (set! (pre-wired-pool-state-hits p) (fx+ (pre-wired-pool-state-hits p) 1))
                (if (pre-wired-pool-slot-hot? sl)
                  (set! (pre-wired-pool-state-hot-hits p) (fx+ (pre-wired-pool-state-hot-hits p) 1))
                  (set! (pre-wired-pool-state-prob-hits p) (fx+ (pre-wired-pool-state-prob-hits p) 1)))
                (set! (pre-wired-pool-slot-freq sl) nf)
                (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                (set! (pre-wired-pool-slot-pinned-wave-epoch sl) wave-epoch)
                ;; Promote probation -> Protected Hot Core on repeat hit (`freq >= 2`)!
                (when (and (not (pre-wired-pool-slot-hot? sl)) (fx>= nf 2) (fx> hcap 0))
                  (let ((hc (s32vector-ref hcnts layer-idx)))
                    (if (fx< hc hcap)
                      (begin
                        (set! (pre-wired-pool-slot-hot? sl) #t)
                        (s32vector-set! hcnts layer-idx (fx+ hc 1)))
                      ;; Demote coldest unpinned hot-core slot if strictly colder than `nf`
                      (let lp ((i 0) (cold-s -1) (cold-f 999) (cold-tk 0))
                        (if (fx>= i cap)
                          (when (and (fx>= cold-s 0) (fx< cold-f nf))
                            (let ((csl (:- (vector-ref slots cold-s) pre-wired-pool-slot)))
                              (set! (pre-wired-pool-slot-hot? csl) #f)
                              (set! (pre-wired-pool-slot-hot? sl) #t)))
                          (let ((csl (:- (vector-ref slots i) pre-wired-pool-slot)))
                            (if (and (pre-wired-pool-slot-hot? csl)
                                     (fx< (pre-wired-pool-slot-pinned-wave-epoch csl) wave-epoch)
                                     (or (fx< cold-s 0)
                                         (fx< (pre-wired-pool-slot-freq csl) cold-f)
                                         (and (fx= (pre-wired-pool-slot-freq csl) cold-f)
                                              (fx< (pre-wired-pool-slot-last-used-tick csl) cold-tk))))
                              (lp (fx+ i 1) i (pre-wired-pool-slot-freq csl) (pre-wired-pool-slot-last-used-tick csl))
                              (lp (fx+ i 1) cold-s cold-f cold-tk))))))))
                (set! hits (fx+ hits 1)))
              (begin
                (set! (pre-wired-pool-state-misses p) (fx+ (pre-wired-pool-state-misses p) 1))
                (set! miss-eids (cons e miss-eids))))))
        active-experts)
      ;; Pass 2 (Atomic): Select a distinct free or quiesced (`last-gpu-epoch <= completed-epoch`)
      ;; victim slot for EVERY miss BEFORE mutating any slot (`Theorem PW-1c` + `PW-1d`)!
      (let ((miss-plans '())
            (reserved   '()))
        (for-each
          (lambda (e)
            (let ((vic
                    (let lp ((s 0) (best-p -1) (bp-f 999) (bp-tk 0)
                                   (best-h -1) (bh-f 999) (bh-tk 0))
                      (if (fx>= s cap)
                        (if (fx>= best-p 0) best-p best-h)
                        (if (memv s reserved)
                          (lp (fx+ s 1) best-p bp-f bp-tk best-h bh-f bh-tk)
                          (let ((sl (:- (vector-ref slots s) pre-wired-pool-slot)))
                            (cond
                              ((fx>= (pre-wired-pool-slot-pinned-wave-epoch sl) wave-epoch)
                               (lp (fx+ s 1) best-p bp-f bp-tk best-h bh-f bh-tk))
                              ;; Strict `Theorem PW-1c` WAR race guard!
                              ((fx> (pre-wired-pool-slot-last-gpu-epoch sl) comp)
                               (lp (fx+ s 1) best-p bp-f bp-tk best-h bh-f bh-tk))
                              ((fx< (pre-wired-pool-slot-expert-id sl) 0) s)
                              ((not (pre-wired-pool-slot-hot? sl))
                               (let ((f (pre-wired-pool-slot-freq sl))
                                     (t (pre-wired-pool-slot-last-used-tick sl)))
                                 (if (or (fx< best-p 0) (fx< f bp-f) (and (fx= f bp-f) (fx< t bp-tk)))
                                   (lp (fx+ s 1) s f t best-h bh-f bh-tk)
                                   (lp (fx+ s 1) best-p bp-f bp-tk best-h bh-f bh-tk))))
                              (else
                               (let ((f (pre-wired-pool-slot-freq sl))
                                     (t (pre-wired-pool-slot-last-used-tick sl)))
                                 (if (or (fx< best-h 0) (fx< f bh-f) (and (fx= f bh-f) (fx< t bh-tk)))
                                   (lp (fx+ s 1) best-p bp-f bp-tk s f t)
                                   (lp (fx+ s 1) best-p bp-f bp-tk best-h bh-f bh-tk)))))))))))
              (when (fx< vic 0)
                (error "pre-wired-pool-plan-wave!: PW-1c violation (no quiesced unpinned slot)"
                       layer-idx e cap comp))
              (set! reserved (cons vic reserved))
              (set! miss-plans (cons (cons e vic) miss-plans))))
          (reverse miss-eids))
        ;; All victims verified quiesced & distinct: now atomically commit slot transitions!
        (let ((ord-plans (reverse miss-plans)))
          (for-each
            (lambda (mp)
              (let* ((e     (car mp))
                     (vic   (cdr mp))
                     (sl    (:- (vector-ref slots vic) pre-wired-pool-slot))
                     (old-e (pre-wired-pool-slot-expert-id sl))
                     (ogpu  (pre-wired-pool-slot-last-gpu-epoch sl))
                     (tk    (fx+ (pre-wired-pool-state-tick-counter p) 1))
                     (initf (if (pair? prefill-freq-alist)
                              (let ((pr (assv e prefill-freq-alist)))
                                (if pr (fxmin 255 (fxmax 1 (cdr pr))) 1))
                              1)))
                (set! (pre-wired-pool-state-tick-counter p) tk)
                (when (fx> ogpu (pre-wired-pool-state-max-copied-slot-gpu-epoch p))
                  (set! (pre-wired-pool-state-max-copied-slot-gpu-epoch p) ogpu))
                (when (fx>= old-e 0)
                  (s32vector-set! e2s old-e -1)
                  (set! (pre-wired-pool-state-evictions p)
                    (fx+ (pre-wired-pool-state-evictions p) 1))
                  (when (pre-wired-pool-slot-hot? sl)
                    (set! (pre-wired-pool-slot-hot? sl) #f)
                    (s32vector-set! hcnts layer-idx
                      (fxmax 0 (fx- (s32vector-ref hcnts layer-idx) 1)))))
                (set! (pre-wired-pool-slot-expert-id sl) e)
                (set! (pre-wired-pool-slot-freq sl) initf)
                (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                (set! (pre-wired-pool-slot-pinned-wave-epoch sl) wave-epoch)
                (when (and (fx>= initf 2) (fx< (s32vector-ref hcnts layer-idx) hcap))
                  (set! (pre-wired-pool-slot-hot? sl) #t)
                  (s32vector-set! hcnts layer-idx (fx+ (s32vector-ref hcnts layer-idx) 1)))
                (s32vector-set! e2s e vic)))
            ord-plans)
          (values hits ord-plans))))))

(def (pre-wired-pool-mark-wave-submitted!
       (p : pre-wired-pool-state)
       (layer-idx : :fixnum)
       (active-experts : :list)
       (submit-ep : :fixnum)) => :void
  (when (fx> submit-ep (pre-wired-pool-state-submit-epoch p))
    (set! (pre-wired-pool-state-submit-epoch p) submit-ep))
  (let ((slots (:- (vector-ref (pre-wired-pool-state-layers-vec p) layer-idx) :vector))
        (e2s   (:- (vector-ref (pre-wired-pool-state-e2s-vec p) layer-idx) :s32vector)))
    (for-each
      (lambda (e)
        (let ((s (s32vector-ref e2s e)))
          (when (fx>= s 0)
            (set! (pre-wired-pool-slot-last-gpu-epoch
                    (:- (vector-ref slots s) pre-wired-pool-slot))
                  submit-ep))))
      active-experts))
  (void))

(def (pre-wired-pool-complete-epoch! (p : pre-wired-pool-state) (done-ep : :fixnum)) => :void
  (when (fx> done-ep (pre-wired-pool-state-completed-epoch p))
    (set! (pre-wired-pool-state-completed-epoch p)
      (fxmin done-ep (pre-wired-pool-state-submit-epoch p))))
  (void))

(def (pre-wired-pool-drain-all! (p : pre-wired-pool-state)) => :void
  (let ((lvec  (pre-wired-pool-state-layers-vec p))
        (e2sv  (pre-wired-pool-state-e2s-vec p))
        (hcnts (pre-wired-pool-state-hot-counts p))
        (ne    (pre-wired-pool-state-n-experts p)))
    (do ((l 0 (fx+ l 1))) ((fx>= l (vector-length lvec)))
      (let ((slots (:- (vector-ref lvec l) :vector))
            (e2s   (:- (vector-ref e2sv l) :s32vector)))
        (do ((s 0 (fx+ s 1))) ((fx>= s (vector-length slots)))
          (let ((sl (:- (vector-ref slots s) pre-wired-pool-slot)))
            (set! (pre-wired-pool-slot-expert-id sl) -1)
            (set! (pre-wired-pool-slot-freq sl) 0)
            (set! (pre-wired-pool-slot-hot? sl) #f)))
        (do ((e 0 (fx+ e 1))) ((fx>= e ne)) (s32vector-set! e2s e -1))
        (s32vector-set! hcnts l 0)))
    (set! (pre-wired-pool-state-live-resident-slots p) 0)
    (void)))

;; ============================================================================
;; 5. Cross-Layer `L -> L+1` Holographic Co-Routing Predictor (`MADV_WILLNEED`)
;; ============================================================================

;; Record `(top1_L -> active_experts_{L+1})` transition with bounded top-12 entries
;; per `(L, top1_L)` for `O(1)` lookup and zero memory blowup!
(def (pre-wired-pool-corouter-observe!
       (p : pre-wired-pool-state)
       (prev-layer : :fixnum)
       (prev-top1 : :fixnum)
       (cur-experts : :list)) => :void
  (let ((crv (pre-wired-pool-state-corouter-vec p)))
    (when (and (fx>= prev-layer 0) (fx< prev-layer (vector-length crv))
               (fx>= prev-top1 0) (fx< prev-top1 (pre-wired-pool-state-n-experts p)))
      (let* ((lrow (:- (vector-ref crv prev-layer) :vector))
             (al   (vector-ref lrow prev-top1)))
        (for-each
          (lambda (e)
            (let ((pr (assv e al)))
              (if pr
                (set-cdr! pr (fxmin 255 (fx+ (cdr pr) 1)))
                (set! al (cons (cons e 1) al)))))
          cur-experts)
        ;; Keep bounded top-12 transitions to keep lookup strictly O(1)
        (when (fx> (length al) 12)
          (let* ((sorted (reverse (%sort-expert-freqs al))))
            (set! al (let take ((r sorted) (k 0) (acc '()))
                       (if (or (null? r) (fx>= k 12)) (reverse acc)
                         (take (cdr r) (fx+ k 1) (cons (car r) acc)))))))
        (vector-set! lrow prev-top1 al))))
  (void))

;; Predict up to `k` non-resident experts at `layer-idx + 1` given `top1` at `layer-idx`
;; for non-blocking `bit 63` `MADV_WILLNEED` page-cache pre-advising!
(def (pre-wired-pool-corouter-predict
       (p : pre-wired-pool-state)
       (layer-idx : :fixnum)
       (top1-eid : :fixnum)) => :list
  (let ((crv (pre-wired-pool-state-corouter-vec p))
        (nl  (pre-wired-pool-state-n-layers p))
        (k   (fxmax 1 (:- (.@ (pre-wired-pool-state-policy p) corouter-prefetch-k) :fixnum))))
    (if (or (fx< layer-idx 0) (fx>= layer-idx (vector-length crv))
            (fx>= (fx+ layer-idx 1) nl)
            (fx< top1-eid 0) (fx>= top1-eid (pre-wired-pool-state-n-experts p)))
      '()
      (let* ((al   (vector-ref (:- (vector-ref crv layer-idx) :vector) top1-eid))
             (e2s  (:- (vector-ref (pre-wired-pool-state-e2s-vec p) (fx+ layer-idx 1)) :s32vector))
             (desc (reverse (%sort-expert-freqs al))))
        (let lp ((xs desc) (cnt 0) (acc '()))
          (if (or (null? xs) (fx>= cnt k))
            (reverse acc)
            (let ((eid (caar xs)))
              (if (fx< (s32vector-ref e2s eid) 0)
                (lp (cdr xs) (fx+ cnt 1) (cons eid acc))
                (lp (cdr xs) cnt acc)))))))))

;; Predict up to `max-k` evidence-gated `(eid . freq)` non-Tier-1 experts at
;; `layer-idx + 1` given `top1` at `layer-idx` with observed transition count
;; `freq >= min-freq` (sorted by descending frequency, `O(1)` over top-12 table).
(def (pre-wired-pool-corouter-predict-confident
       (p : pre-wired-pool-state)
       (layer-idx : :fixnum)
       (top1-eid : :fixnum)
       (min-freq : :fixnum := 2)
       (max-k : :fixnum := 2)) => :list
  (let ((crv (pre-wired-pool-state-corouter-vec p))
        (nl  (pre-wired-pool-state-n-layers p))
        (k   (fxmax 0 max-k))
        (mf  (fxmax 1 min-freq)))
    (if (or (fx<= k 0)
            (fx< layer-idx 0) (fx>= layer-idx (vector-length crv))
            (fx>= (fx+ layer-idx 1) nl)
            (fx< top1-eid 0) (fx>= top1-eid (pre-wired-pool-state-n-experts p)))
      '()
      (let* ((al   (vector-ref (:- (vector-ref crv layer-idx) :vector) top1-eid))
             (e2s  (:- (vector-ref (pre-wired-pool-state-e2s-vec p) (fx+ layer-idx 1)) :s32vector))
             (desc (reverse (%sort-expert-freqs al))))
        (let lp ((xs desc) (cnt 0) (acc '()))
          (if (or (null? xs) (fx>= cnt k))
            (reverse acc)
            (let* ((pr   (car xs))
                   (eid  (:- (car pr) :fixnum))
                   (freq (:- (cdr pr) :fixnum)))
              (if (and (fx>= freq mf) (fx< (s32vector-ref e2s eid) 0))
                (lp (cdr xs) (fx+ cnt 1) (cons pr acc))
                (lp (cdr xs) cnt acc)))))))))

;; ============================================================================
;; 6. Hardware-Honest Law 32 Certificate (`Theorem PW-1e`)
;; ============================================================================

(def (pre-wired-pool-certify (p : pre-wired-pool-state)) => pre-wired-pool-certificate
  (let* ((pol    (pre-wired-pool-state-policy p))
         (burst  (fxmax 1 (:- (.@ pol max-burst-factor) :fixnum)))
         (nl     (pre-wired-pool-state-n-layers p))
         (ne     (pre-wired-pool-state-n-experts p))
         (tk     (pre-wired-pool-state-top-k p))
         (cap    (pre-wired-pool-state-cap-per-layer p))
         (hcap   (pre-wired-pool-state-hot-core-cap p))
         (wc     (pre-wired-pool-state-whole-file-chunks-bound p))
         (me     (pre-wired-pool-state-monolithic-exps-bound p))
         (dc     (pre-wired-pool-state-dynamic-decode-buf-creates p))
         (dd     (pre-wired-pool-state-dynamic-decode-buf-destroys p))
         (live   (pre-wired-pool-state-live-resident-slots p))
         (max-sl (let ((lv (pre-wired-pool-state-layers-vec p)))
                   (let lp ((l 0) (acc 0))
                     (if (fx>= l (vector-length lv))
                       (if (fx> acc 0) acc (fx* nl cap))
                       (lp (fx+ l 1) (fx+ acc (vector-length (:- (vector-ref lv l) :vector))))))))
         (max-w  (pre-wired-pool-state-max-active-wave-size p))
         (alias  (pre-wired-pool-state-slot-alias-count p))
         (mcopy  (pre-wired-pool-state-max-copied-slot-gpu-epoch p))
         (comp   (pre-wired-pool-state-completed-epoch p))
         (budget (pre-wired-pool-state-um2a-wired-budget-mib p))
         (wtot   (let* ((mib-b (max 1 (:- (.@ pol bytes-per-mib) :integer)))
                        (tot   (* (max 0 max-sl) (max 0 (pre-wired-pool-state-slice-bytes p)))))
                   (fx+ (fxmax 0 (pre-wired-pool-state-dense-and-kv-mib p))
                        (:- (pre-wired-pool-ceil-mib tot mib-b) :fixnum))))
         (reason
           (cond
             ((fx<= nl 0)               'invalid-layer-count)
             ((fx<= tk 0)               'invalid-topk)
             ((fx>= tk ne)              'not-sparse-moe)
             ((fx> wc 0)                'coarse-whole-file-chunk-bound)
             ((fx> me 0)                'monolithic-exps-tensor-bound)
             ((or (fx> dc 0) (fx> dd 0)) 'dynamic-decode-buffer-churn)
             ((fx< cap tk)              'cap-below-topk-thrash)
             ((fx> cap ne)              'cap-exceeds-expert-count)
             ((fx> cap (fx* tk burst))  'cap-exceeds-burst-ceiling)
             ((fx> wtot budget)         'wired-pool-exceeds-um2a-budget)
             ((fx> live max-sl)         'live-slots-exceed-cap)
             ((fx> max-w cap)           'microwave-exceeds-cap)
             ((fx> alias 0)             'resident-slot-alias)
             ((fx> mcopy comp)          'inflight-slot-copy-war-race)
             (else                      'certified-pre-wired-slab-pool))))
    (make-pre-wired-pool-certificate
      (eq? reason 'certified-pre-wired-slab-pool)
      reason nl ne tk cap hcap wc me dc dd live max-sl wtot budget)))

(def (pre-wired-pool-stats (p : pre-wired-pool-state)) => :list
  (let ((cert (pre-wired-pool-certify p)))
    (list (cons 'certified?                  (pre-wired-pool-certificate-certified? cert))
          (cons 'reason                      (pre-wired-pool-certificate-reason cert))
          (cons 'n-layers                    (pre-wired-pool-state-n-layers p))
          (cons 'n-experts                   (pre-wired-pool-state-n-experts p))
          (cons 'top-k                       (pre-wired-pool-state-top-k p))
          (cons 'cap-per-layer               (pre-wired-pool-state-cap-per-layer p))
          (cons 'hot-core-cap                (pre-wired-pool-state-hot-core-cap p))
          (cons 'whole-file-chunks-bound     (pre-wired-pool-state-whole-file-chunks-bound p))
          (cons 'monolithic-exps-bound       (pre-wired-pool-state-monolithic-exps-bound p))
          (cons 'dynamic-decode-buf-creates  (pre-wired-pool-state-dynamic-decode-buf-creates p))
          (cons 'dynamic-decode-buf-destroys (pre-wired-pool-state-dynamic-decode-buf-destroys p))
          (cons 'live-resident-slots         (pre-wired-pool-state-live-resident-slots p))
          (cons 'wired-total-mib             (pre-wired-pool-certificate-wired-total-mib cert))
          (cons 'um2a-wired-budget-mib       (pre-wired-pool-state-um2a-wired-budget-mib p))
          (cons 'hits                        (pre-wired-pool-state-hits p))
          (cons 'misses                      (pre-wired-pool-state-misses p))
          (cons 'hot-hits                    (pre-wired-pool-state-hot-hits p))
          (cons 'prob-hits                   (pre-wired-pool-state-prob-hits p))
          (cons 'evictions                   (pre-wired-pool-state-evictions p)))))

(def (pre-wired-pool-policy-slot-dependencies
       (policy : :t := PreWiredExpertSlabPoolPolicy.)) => :list
  (let-values (((_res deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-id)
                          (.@ policy max-burst-factor)
                          (.@ policy age-period-waves)
                          (.@ policy corouter-prefetch-k)
                          (.@ policy bytes-per-mib))))))
    deps))
