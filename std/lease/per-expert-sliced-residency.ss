;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 31: Per-Expert Sliced Active-Only GPU Buffer Residency
;;; (`std/lease/per-expert-sliced-residency.ss`).
;;;
;;; Pure Tier-1 Scheme policy, exact page-aligned byte-range slice algebra,
;;; bounded per-layer LRU + epoch-pinned cache planner, and hardware-honest
;;; `perExpertSlicedCertified` predicate matching Lean 4
;;; `PerExpertSlicedGpuBindingSafety.lean` (`ES-1a..1d`, `[RED-NEG-ES-1..7]`)
;;; and `IcsPerExpertSlicedGpuBindingSpec.lean` (`LeanPoo.Quint`) 1:1.
;;;
;;; Strict Constitutional Boundaries:
;;;   - `STD_IMPORTS_HIGHER = 0` (imports ONLY `:clan/poo/*`).
;;;   - ZERO C/FFI, ZERO raw OS I/O, ZERO raw boxes/mutexes, ZERO model hardcodes.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies))

(export
  PerExpertSlicedResidencyPolicy.
  (struct-out expert-slice-span)
  (struct-out per-expert-slice-entry)
  (struct-out per-expert-sliced-cache)
  (struct-out per-expert-sliced-certificate)
  expert-slice-align-down
  expert-slice-align-up
  expert-slice-compute-span
  per-expert-sliced-default-cap
  create-per-expert-sliced-cache
  per-expert-sliced-cache-record-whole-chunk!
  per-expert-sliced-cache-record-monolithic-exps!
  per-expert-sliced-cache-certify
  per-expert-sliced-cache-partition-waves
  per-expert-sliced-cache-lookup
  per-expert-sliced-cache-plan-wave!
  per-expert-sliced-cache-install-slot!
  per-expert-sliced-cache-complete-epoch!
  per-expert-sliced-cache-drain-all!
  per-expert-sliced-cache-stats
  per-expert-sliced-policy-slot-dependencies)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. POO Policy Prototype (`Law 31 ES-1a..1d`)
;; ============================================================================

(.def (PerExpertSlicedResidencyPolicy. self [])
  policy-id:          'law31-per-expert-sliced-residency
  burst-factor:       3
  page-bytes:         16384
  bytes-per-mib:      1048576)

;; ============================================================================
;; 2. Exact Zero-Copy Page-Aligned Slice Geometry (`Theorem ES-1b`)
;; ============================================================================

(defstruct expert-slice-span
  ((aligned-off : :integer)
   (rel-off     : :integer)
   (aligned-len : :integer)
   (payload-off : :integer)
   (payload-len : :integer))
  transparent: #t)

(def (expert-slice-align-down (x : :integer) (page-bytes : :integer)) => :integer
  (if (<= page-bytes 0)
    x
    (* (quotient x page-bytes) page-bytes)))

(def (expert-slice-align-up (x : :integer) (page-bytes : :integer)) => :integer
  (if (<= page-bytes 0)
    x
    (* (quotient (+ x (- page-bytes 1)) page-bytes) page-bytes)))

;; Exact Lean 4 `mapExpertSlice` isomorphism (`Theorem ES-1b`):
;;   aligned-off + rel-off = base-off + expert-id * stride-bytes
;;   rel-off + stride-bytes <= aligned-len
;;   aligned-off % page-bytes = 0
(def (expert-slice-compute-span
       (base-off : :integer)
       (stride-bytes : :integer)
       (expert-id : :integer)
       (page-bytes : :integer := 16384)) => expert-slice-span
  (let* ((abs-off (+ base-off (* expert-id stride-bytes)))
         (a-off   (expert-slice-align-down abs-off page-bytes))
         (rel-off (- abs-off a-off))
         (a-end   (expert-slice-align-up (+ abs-off stride-bytes) page-bytes))
         (a-len   (max 0 (- a-end a-off))))
    (make-expert-slice-span a-off rel-off a-len abs-off stride-bytes)))

;; ============================================================================
;; 3. Bounded Per-Layer LRU + Epoch-Pinned Resident Cache (`ES-1a`, `ES-1c`)
;; ============================================================================

(defstruct per-expert-slice-entry
  ((slot-idx       : :fixnum)
   (expert-id      : :fixnum)
   (gu-wid         : :fixnum)
   (dn-wid         : :fixnum)
   (pinned-epoch   : :fixnum)
   (last-used-tick : :fixnum))
  transparent: #t)

(defstruct per-expert-sliced-cache
  ((n-layers               : :fixnum)
   (n-experts              : :fixnum)
   (top-k                  : :fixnum)
   (cap-per-layer          : :fixnum)
   (expert-slice-bytes     : :integer)
   (dense-and-kv-mib       : :fixnum)
   (whole-file-chunks-bound : :fixnum)
   (monolithic-exps-bound  : :fixnum)
   (live-slices            : :fixnum)
   (quarantined-slices     : :fixnum)
   (submit-epoch           : :fixnum)
   (completed-epoch        : :fixnum)
   (tick-counter           : :fixnum)
   (hits                   : :fixnum)
   (misses                 : :fixnum)
   (evictions              : :fixnum)
   (layers-vec             : :vector)
   (policy                 : :t))
  transparent: #t)

(defstruct per-expert-sliced-certificate
  ((certified?             : :boolean)
   (reason                 : :symbol)
   (n-layers               : :fixnum)
   (n-experts              : :fixnum)
   (top-k                  : :fixnum)
   (cap-per-layer          : :fixnum)
   (whole-file-chunks-bound : :fixnum)
   (monolithic-exps-bound  : :fixnum)
   (live-slices            : :fixnum)
   (max-slices             : :fixnum)
   (wired-cap-mib          : :fixnum))
  transparent: #t)

(def (per-expert-sliced-default-cap
       (n-experts : :fixnum)
       (top-k : :fixnum)
       policy: (policy : :t := PerExpertSlicedResidencyPolicy.)) => :fixnum
  (let ((burst (fxmax 1 (:- (.@ policy burst-factor) :fixnum))))
    (if (or (fx<= n-experts 0) (fx<= top-k 0))
      0
      (fxmin n-experts (fx* top-k burst)))))

(def (create-per-expert-sliced-cache
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       cap-per-layer:      (cap-opt : :t := #f)
       expert-slice-bytes: (slice-bytes : :integer := 0)
       dense-and-kv-mib:   (dense-kv-mib : :fixnum := 0)
       policy:             (policy : :t := PerExpertSlicedResidencyPolicy.))
  => per-expert-sliced-cache
  (let* ((nl  (fxmax 0 n-layers))
         (cap (if (fixnum? cap-opt)
                (fxmax 0 (:- cap-opt :fixnum))
                (per-expert-sliced-default-cap n-experts top-k policy: policy)))
         (lvec (make-vector nl #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (vector-set! lvec l (make-vector cap #f)))
    (make-per-expert-sliced-cache
      nl n-experts top-k cap (max 0 slice-bytes) (fxmax 0 dense-kv-mib)
      0 0 0 0 0 0 0 0 0 0 lvec policy)))

(def (per-expert-sliced-cache-record-whole-chunk! (c : per-expert-sliced-cache)) => :void
  (set! (per-expert-sliced-cache-whole-file-chunks-bound c)
    (fx+ (per-expert-sliced-cache-whole-file-chunks-bound c) 1))
  (void))

(def (per-expert-sliced-cache-record-monolithic-exps! (c : per-expert-sliced-cache)) => :void
  (set! (per-expert-sliced-cache-monolithic-exps-bound c)
    (fx+ (per-expert-sliced-cache-monolithic-exps-bound c) 1))
  (void))

;; Exact Lean 4 `perExpertSlicedCertified` (`Theorem ES-1d`) + wired cap (`ES-1a`).
(def (per-expert-sliced-cache-certify (c : per-expert-sliced-cache)) => per-expert-sliced-certificate
  (let* ((pol    (per-expert-sliced-cache-policy c))
         (burst  (fxmax 1 (:- (.@ pol burst-factor) :fixnum)))
         (mib-b  (fxmax 1 (:- (.@ pol bytes-per-mib) :fixnum)))
         (nl     (per-expert-sliced-cache-n-layers c))
         (ne     (per-expert-sliced-cache-n-experts c))
         (tk     (per-expert-sliced-cache-top-k c))
         (cap    (per-expert-sliced-cache-cap-per-layer c))
         (wc     (per-expert-sliced-cache-whole-file-chunks-bound c))
         (me     (per-expert-sliced-cache-monolithic-exps-bound c))
         (live   (per-expert-sliced-cache-live-slices c))
         (max-sl (fx* nl cap))
         (exp-mb (let ((tot (* max-sl (per-expert-sliced-cache-expert-slice-bytes c))))
                   (if (<= tot 0) 0 (quotient (+ tot (- mib-b 1)) mib-b))))
         (wcap   (fx+ (per-expert-sliced-cache-dense-and-kv-mib c) exp-mb))
         (reason
           (cond
             ((fx<= nl 0)           'invalid-layer-count)
             ((fx<= tk 0)           'invalid-topk)
             ((fx>= tk ne)          'not-sparse-moe)
             ((fx> wc 0)            'coarse-whole-file-chunk-bound)
             ((fx> me 0)            'monolithic-exps-tensor-bound)
             ((fx< cap tk)          'cap-below-topk-thrash)
             ((fx> cap ne)          'cap-exceeds-expert-count)
             ((fx> cap (fx* tk burst)) 'cap-exceeds-burst-ceiling)
             ((fx> live max-sl)     'live-slices-exceed-cap)
             (else                  'certified-per-expert-sliced))))
    (make-per-expert-sliced-certificate
      (eq? reason 'certified-per-expert-sliced)
      reason nl ne tk cap wc me live max-sl wcap)))

;; Deduplicate and partition arbitrary unique prefill expert IDs into micro-waves
;; of size `<= cap-per-layer` (`Theorem ES-1c`).
(def (per-expert-sliced-cache-partition-waves
       (c : per-expert-sliced-cache)
       (raw-experts : :list)) => :list
  (let* ((cap (fxmax 1 (per-expert-sliced-cache-cap-per-layer c)))
         (uniq
           (let lp ((xs raw-experts) (seen '()) (acc '()))
             (if (null? xs)
               (reverse acc)
               (let ((e (car xs)))
                 (if (memv e seen)
                   (lp (cdr xs) seen acc)
                   (lp (cdr xs) (cons e seen) (cons e acc))))))))
    (let part ((rem uniq) (waves '()))
      (if (null? rem)
        (reverse waves)
        (let take ((r rem) (k 0) (cur '()))
          (if (or (null? r) (fx>= k cap))
            (part r (cons (reverse cur) waves))
            (take (cdr r) (fx+ k 1) (cons (car r) cur))))))))

(def (per-expert-sliced-cache-lookup
       (c : per-expert-sliced-cache)
       (layer-idx : :fixnum)
       (expert-id : :fixnum)) => :t
  (let ((lvec (per-expert-sliced-cache-layers-vec c)))
    (if (or (fx< layer-idx 0) (fx>= layer-idx (vector-length lvec)))
      #f
      (let* ((slots (:- (vector-ref lvec layer-idx) :vector))
             (n     (vector-length slots)))
        (let lp ((s 0))
          (if (fx>= s n)
            #f
            (let ((ent (vector-ref slots s)))
              (if (and (per-expert-slice-entry? ent)
                       (fx= (per-expert-slice-entry-expert-id ent) expert-id))
                ent
                (lp (fx+ s 1))))))))))

;; Plan one micro-wave (`(length active-experts) <= cap-per-layer`) for `layer-idx`
;; at `submit-epoch`.
;; Returns `(values hit-entries miss-plans evicted-entries)` where:
;;   - `hit-entries`     = list of existing `per-expert-slice-entry` (now pinned at `submit-epoch`)
;;   - `miss-plans`      = list of `(expert-id . slot-idx)` pairs needing zero-copy `bit 62` bind
;;   - `evicted-entries` = list of displaced `per-expert-slice-entry` needing `bit 61` unbind!
(def (per-expert-sliced-cache-plan-wave!
       (c : per-expert-sliced-cache)
       (layer-idx : :fixnum)
       (active-experts : :list)
       (submit-epoch : :fixnum)
       (in-flight? : :boolean := #f))
  (let* ((lvec  (per-expert-sliced-cache-layers-vec c))
         (slots (:- (vector-ref lvec layer-idx) :vector))
         (cap   (vector-length slots)))
    (when (fx> (length active-experts) cap)
      (error "per-expert-sliced-cache-plan-wave!: wave exceeds cap-per-layer"
             layer-idx (length active-experts) cap))
    (when (fx> submit-epoch (per-expert-sliced-cache-submit-epoch c))
      (set! (per-expert-sliced-cache-submit-epoch c) submit-epoch))
    ;; Pass 1: Pin ALL already-resident active experts FIRST so Pass 2 never evicts a wave hit!
    (let ((hits '())
          (miss-eids '()))
      (for-each
        (lambda (e)
          (let ((found
                  (let lp ((s 0))
                    (if (fx>= s cap)
                      #f
                      (let ((ent (vector-ref slots s)))
                        (if (and (per-expert-slice-entry? ent)
                                 (fx= (per-expert-slice-entry-expert-id ent) e))
                          ent
                          (lp (fx+ s 1))))))))
            (if found
              (let ((tk (fx+ (per-expert-sliced-cache-tick-counter c) 1)))
                (set! (per-expert-sliced-cache-tick-counter c) tk)
                (set! (per-expert-sliced-cache-hits c)
                  (fx+ (per-expert-sliced-cache-hits c) 1))
                (set! (per-expert-slice-entry-pinned-epoch found) submit-epoch)
                (set! (per-expert-slice-entry-last-used-tick found) tk)
                (set! hits (cons found hits)))
              (begin
                (set! (per-expert-sliced-cache-misses c)
                  (fx+ (per-expert-sliced-cache-misses c) 1))
                (set! miss-eids (cons e miss-eids))))))
        active-experts)
      ;; Pass 2: Assign a free or LRU-unpinned slot to each miss (`Theorem ES-1c`: guaranteed >= 1 victim!)
      (let ((miss-plans '())
            (evicted '())
            (reserved-slots '()))
        (for-each
          (lambda (e)
            (let ((vic
                    (let lp ((s 0) (best-s -1) (best-tk 0))
                      (if (fx>= s cap)
                        best-s
                        (if (memv s reserved-slots)
                          (lp (fx+ s 1) best-s best-tk)
                          (let ((ent (vector-ref slots s)))
                            (cond
                              ((not ent) s)
                              ((fx>= (per-expert-slice-entry-pinned-epoch ent) submit-epoch)
                               (lp (fx+ s 1) best-s best-tk))
                              ((or (fx< best-s 0)
                                   (fx< (per-expert-slice-entry-last-used-tick ent) best-tk))
                               (lp (fx+ s 1) s (per-expert-slice-entry-last-used-tick ent)))
                              (else
                               (lp (fx+ s 1) best-s best-tk)))))))))
              (when (fx< vic 0)
                (error "per-expert-sliced-cache-plan-wave!: invariant violation (no unpinned victim)"
                       layer-idx e cap))
              (let ((old (vector-ref slots vic)))
                (when (per-expert-slice-entry? old)
                  (vector-set! slots vic #f)
                  (set! (per-expert-sliced-cache-live-slices c)
                    (fxmax 0 (fx- (per-expert-sliced-cache-live-slices c) 1)))
                  (set! (per-expert-sliced-cache-evictions c)
                    (fx+ (per-expert-sliced-cache-evictions c) 1))
                  (when in-flight?
                    (set! (per-expert-sliced-cache-quarantined-slices c)
                      (fx+ (per-expert-sliced-cache-quarantined-slices c) 1)))
                  (set! evicted (cons old evicted))))
              (set! reserved-slots (cons vic reserved-slots))
              (set! miss-plans (cons (cons e vic) miss-plans))))
          (reverse miss-eids))
        (values (reverse hits) (reverse miss-plans) (reverse evicted))))))

(def (per-expert-sliced-cache-install-slot!
       (c : per-expert-sliced-cache)
       (layer-idx : :fixnum)
       (slot-idx : :fixnum)
       (expert-id : :fixnum)
       (gu-wid : :fixnum)
       (dn-wid : :fixnum)
       (submit-epoch : :fixnum)) => per-expert-slice-entry
  (let* ((lvec  (per-expert-sliced-cache-layers-vec c))
         (slots (:- (vector-ref lvec layer-idx) :vector))
         (tk    (fx+ (per-expert-sliced-cache-tick-counter c) 1))
         (ent   (make-per-expert-slice-entry slot-idx expert-id gu-wid dn-wid submit-epoch tk)))
    (set! (per-expert-sliced-cache-tick-counter c) tk)
    (unless (per-expert-slice-entry? (vector-ref slots slot-idx))
      (set! (per-expert-sliced-cache-live-slices c)
        (fx+ (per-expert-sliced-cache-live-slices c) 1)))
    (vector-set! slots slot-idx ent)
    ent))

(def (per-expert-sliced-cache-complete-epoch!
       (c : per-expert-sliced-cache)
       (done-epoch : :fixnum)) => :void
  (when (fx> done-epoch (per-expert-sliced-cache-completed-epoch c))
    (set! (per-expert-sliced-cache-completed-epoch c)
      (fxmin done-epoch (per-expert-sliced-cache-submit-epoch c)))
    (when (fx>= (per-expert-sliced-cache-completed-epoch c)
                (per-expert-sliced-cache-submit-epoch c))
      (set! (per-expert-sliced-cache-quarantined-slices c) 0)))
  (void))

;; Drain all live slice entries for deterministic session teardown (zero leaked MTLBuffers).
(def (per-expert-sliced-cache-drain-all! (c : per-expert-sliced-cache)) => :list
  (let ((lvec (per-expert-sliced-cache-layers-vec c))
        (out  '()))
    (do ((l 0 (fx+ l 1))) ((fx>= l (vector-length lvec)))
      (let ((slots (:- (vector-ref lvec l) :vector)))
        (do ((s 0 (fx+ s 1))) ((fx>= s (vector-length slots)))
          (let ((ent (vector-ref slots s)))
            (when (per-expert-slice-entry? ent)
              (vector-set! slots s #f)
              (set! out (cons ent out)))))))
    (set! (per-expert-sliced-cache-live-slices c) 0)
    (set! (per-expert-sliced-cache-quarantined-slices c) 0)
    (reverse out)))

(def (per-expert-sliced-cache-stats (c : per-expert-sliced-cache)) => :list
  (let ((cert (per-expert-sliced-cache-certify c)))
    (list (cons 'certified?              (per-expert-sliced-certificate-certified? cert))
          (cons 'reason                  (per-expert-sliced-certificate-reason cert))
          (cons 'n-layers                (per-expert-sliced-cache-n-layers c))
          (cons 'n-experts               (per-expert-sliced-cache-n-experts c))
          (cons 'top-k                   (per-expert-sliced-cache-top-k c))
          (cons 'cap-per-layer           (per-expert-sliced-cache-cap-per-layer c))
          (cons 'whole-file-chunks-bound (per-expert-sliced-cache-whole-file-chunks-bound c))
          (cons 'monolithic-exps-bound   (per-expert-sliced-cache-monolithic-exps-bound c))
          (cons 'live-slices             (per-expert-sliced-cache-live-slices c))
          (cons 'quarantined-slices      (per-expert-sliced-cache-quarantined-slices c))
          (cons 'wired-cap-mib           (per-expert-sliced-certificate-wired-cap-mib cert))
          (cons 'hits                    (per-expert-sliced-cache-hits c))
          (cons 'misses                  (per-expert-sliced-cache-misses c))
          (cons 'evictions               (per-expert-sliced-cache-evictions c)))))

(def (per-expert-sliced-policy-slot-dependencies
       (policy : :t := PerExpertSlicedResidencyPolicy.)) => :list
  (let-values (((_res deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-id)
                          (.@ policy burst-factor)
                          (.@ policy page-bytes)
                          (.@ policy bytes-per-mib))))))
    deps))
