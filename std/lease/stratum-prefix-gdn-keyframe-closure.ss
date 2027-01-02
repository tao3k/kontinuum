;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/stratum-prefix-gdn-keyframe-closure
;;;
;;; Tier-1 Pure Single-Source-of-Truth (SSOT) Closure for Stratum-Partitioned
;;; Invariant `L1`-Spine Mounting, Bounded `<= 3`-Wave `L1`-Boundary GDN Keyframes,
;;; and Fail-Closed Partial `L1`-Spine Base Cache/PackStore Reuse (`GK-1..3`).
;;;
;;; Bit-identical to:
;;;   - `dev/proofs/lean/InferenceContextSystem/StratumPrefixGdnKeyframeAndDrilldownLcpSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsStratumPrefixGdnKeyframeSpec.lean`
;;;
;;; Strictly pure `Std.Lease`: ZERO runtime imports, ZERO FFI, ZERO I/O.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
                 +hf-stratum-spine-l1+
                 hf-extract-stratum
                 hf-cert-monotone-admissible?))

(export
  +gk-detail-suffix+
  (struct-out gk-gdn-keyframe-plan)
  gk-stratum-overlay-admissible?
  gk-overlay-section-id
  gk-overlay-section-id?
  gk-base-section-id
  gk-prefix-l1-count
  gk-plan-gdn-keyframe-waves
  gk-l1-base-hydration-admissible?
  StratumPrefixGdnKeyframePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +gk-detail-suffix+ "#detail")

(defstruct gk-gdn-keyframe-plan
  ((waves            : :fixnum)
   (anchor-keyframed? : :boolean)
   (l1-keyframed?    : :boolean)
   (tip-keyframed?   : :boolean)
   (gdn-slots-alloc  : :fixnum)
   (capture-l1-base? : :boolean))
  transparent: #t
  final: #t)

;; `GK-1a`: Enable invariant `L1`-spine prefix + append-only `L2`/`L3` detail overlays
;; whenever hierarchical folding is enabled on a multi-section cut with >= 1 non-empty detail.
(def (gk-stratum-overlay-admissible?
       (enable-folding? : :boolean)
       (total-sections : :fixnum)
       (detail-count : :fixnum)) => :boolean
  (and enable-folding?
       (fx>= total-sections 2)
       (fx>= detail-count 1)))

(def (gk-overlay-section-id (sid : :string)) => :string
  (string-append sid +gk-detail-suffix+))

(def (gk-overlay-section-id? (sid : :string)) => :boolean
  (let ((n (string-length sid))
        (m (string-length +gk-detail-suffix+)))
    (and (fx> n m)
         (string=? (substring sid (fx- n m) n) +gk-detail-suffix+))))

(def (gk-base-section-id (sid : :string)) => :string
  (if (gk-overlay-section-id? sid)
    (substring sid 0 (fx- (string-length sid) (string-length +gk-detail-suffix+)))
    sid))

;; Count the leading invariant `L1`-spine prefix entries in `sec-data`.
;; Each entry is `#(sid fold-mask digest ...)` where prefix entries are non-overlay
;; sections with stratum `<= L1`.
(def (gk-prefix-l1-count (sec-data : :list)) => :fixnum
  (let lp ((xs sec-data) (k 0))
    (if (null? xs)
      k
      (let* ((v    (:- (car xs) :vector))
             (sid  (:- (vector-ref v 0) :string))
             (fmsk (:- (vector-ref v 1) :fixnum))
             (st   (hf-extract-stratum fmsk)))
        (if (and (not (gk-overlay-section-id? sid))
                 (fx<= st +hf-stratum-spine-l1+))
          (lp (cdr xs) (fx+ k 1))
          k)))))

;; `GK-2`: Exact bit-identical bounded `<= 3`-wave `L1`-boundary GDN keyframe planner.
(def (gk-plan-gdn-keyframe-waves
       (has-gdn? : :boolean)
       (lcp : :fixnum)
       (rem-n : :fixnum)
       (l1-prefix-n : :fixnum)) => gk-gdn-keyframe-plan
  (if (fx<= rem-n 0)
    (make-gk-gdn-keyframe-plan 0 #f #f #f 0 #f)
    (let* ((rem-l1  (fxmin rem-n (fxmax 0 (fx- l1-prefix-n lcp))))
           (rem-det (fxmax 0 (fx- rem-n rem-l1))))
      (cond
        ((not has-gdn?)
         (make-gk-gdn-keyframe-plan 1 #f #f #f 0 (and (fx> rem-l1 0) (fx> rem-det 0))))
        ((and (fx> rem-l1 0) (fx> rem-det 0))
         (if (and (fx= lcp 0) (fx>= rem-l1 2))
           (make-gk-gdn-keyframe-plan 3 #t #t #t 3 #t)
           (make-gk-gdn-keyframe-plan 2 (fx= lcp 0) #t #t 2 #t)))
        ((and (fx= lcp 0) (fx>= rem-n 2))
         (make-gk-gdn-keyframe-plan 2 #t (fx= rem-det 0) #t 2 #f))
        (else
         (make-gk-gdn-keyframe-plan 1 (fx= lcp 0) (fx= rem-det 0) #t 1 #f))))))

;; `GK-3`: Fail-closed partial `L1`-spine base Tier-1/Tier-2 hydration admissibility.
(def (gk-l1-base-hydration-admissible?
       (l1-prefix-n : :fixnum)
       (total-n : :fixnum)
       (live-lcp : :fixnum)
       (stored-epoch : :fixnum)
       (live-epoch : :fixnum)
       (stored-tenant : :fixnum)
       (req-tenant : :fixnum)
       (stored-cert-rank : :fixnum)
       (req-cert-rank : :fixnum)) => :boolean
  (and (fx>= l1-prefix-n 1)
       (fx< l1-prefix-n total-n)
       (fx< live-lcp l1-prefix-n)
       (fx= stored-epoch live-epoch)
       (fx= stored-tenant req-tenant)
       (hf-cert-monotone-admissible? stored-cert-rank req-cert-rank)))

(.def StratumPrefixGdnKeyframePolicy.
  policy-name:             'stratum-prefix-l1-spine-and-bounded-gdn-keyframes
  max-prefill-waves:       3
  max-gdn-slots-per-mount: 3
  detail-suffix:           +gk-detail-suffix+
  overlay-admissible?:     gk-stratum-overlay-admissible?
  prefix-l1-count:         gk-prefix-l1-count
  plan-gdn-waves:          gk-plan-gdn-keyframe-waves
  l1-base-admissible?:     gk-l1-base-hydration-admissible?)
