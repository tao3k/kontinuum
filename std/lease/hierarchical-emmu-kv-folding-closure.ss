;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
;;;
;;; Pure algebraic gates for 1000M-scale hierarchical Org/GQL KV folding
;;; (`L0`/`L1`/`L2`/`L3`), composite fold-mask stratum isolation,
;;; certificate-monotone cut-KV reuse (`ZeroUlp >= Argmax >= BoundedKl`),
;;; and cross-session hydrated sediment pre-mount warming.
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/InferenceContextSystem/Hierarchical1000mKvFoldingAndMonotoneCertSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsHierarchical1000mKvFoldingSpec.lean`
;;;
;;; Strictly pure `Std.Lease`: ZERO higher-layer imports, ZERO C/FFI, ZERO I/O.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-cut-cache-key
                 ef-cut-cache-key?
                 ef-cut-cache-key-cut-key
                 ef-cut-cache-key-content-digest
                 ef-cut-cache-key-corpus-epoch
                 ef-cut-cache-key-tenant-tag
                 ef-cut-cache-key-cert-digest))

(export
  +hf-stratum-unmounted+
  +hf-stratum-spine-l1+
  +hf-stratum-query-l2+
  +hf-stratum-full-l3+
  +hf-cert-rank-bounded-kl+
  +hf-cert-rank-argmax+
  +hf-cert-rank-zero-ulp+
  +hf-stratum-shift+
  +hf-sub-mask-mod+
  +hf-sub-mask-bits+
  hf-select-section-stratum
  hf-compose-fold-mask
  hf-extract-stratum
  hf-extract-sub-mask
  hf-governed-cut-phys-toks
  hf-plan-cut-strata-under-budget
  hf-cert-monotone-admissible?
  hf-cut-key-monotone-match?
  hf-sediment-pre-mount-admissible?
  HierarchicalEmmuKvFoldingClosure.)

(declare (block) (standard-bindings) (extended-bindings))

;; Canonical hierarchical Org/GQL KV folding strata (`0..3`).
(def +hf-stratum-unmounted+ 0)
(def +hf-stratum-spine-l1+  1)
(def +hf-stratum-query-l2+  2)
(def +hf-stratum-full-l3+   3)

;; Canonical `InformationCertificate.` strictness ranks (`0..2`).
(def +hf-cert-rank-bounded-kl+ 0)
(def +hf-cert-rank-argmax+     1)
(def +hf-cert-rank-zero-ulp+   2)

;; Bit layout separating 28-bit intra-section block unfold mask (`0..27`)
;; from 2-bit hierarchical stratum (`28..29`).
(def +hf-stratum-shift+ 28)
(def +hf-sub-mask-mod+  268435456) ;; 2^28
(def +hf-sub-mask-bits+ 268435455) ;; 2^28 - 1

;; Exact Lean `hfSelectSectionStratum`: lossless role-stratified stratum choice.
(def (hf-select-section-stratum
       (defeated? : :boolean)
       (shadowed? : :boolean)
       (enable-folding? : :boolean)
       (force-full-unfold? : :boolean)
       (focal? : :boolean)
       (query-term-hits : :fixnum)) => :fixnum
  (cond
    ((or defeated? shadowed?) +hf-stratum-unmounted+)
    ((or (not enable-folding?) force-full-unfold?) +hf-stratum-full-l3+)
    ((or focal? (fx> query-term-hits 0)) +hf-stratum-query-l2+)
    (else +hf-stratum-spine-l1+)))

;; Exact Lean `hfComposeFoldMask` / `hfExtractStratum` / `hfExtractSubMask`:
;; guarantees `L1 <-> L2 <-> L3` progressive unfold strictly changes fold-mask!
(def (hf-compose-fold-mask (stratum : :fixnum) (sub-mask : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left (fxand stratum 3) +hf-stratum-shift+)
         (fxand sub-mask +hf-sub-mask-bits+)))

(def (hf-extract-stratum (composite-mask : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right composite-mask +hf-stratum-shift+) 3))

(def (hf-extract-sub-mask (composite-mask : :fixnum)) => :fixnum
  (fxand composite-mask +hf-sub-mask-bits+))

;; Exact Lean `hfGovernedCutPhysToks`: bounded physical KV ceiling governor.
(def (hf-governed-cut-phys-toks
       (context-l1-toks : :fixnum)
       (context-l2-toks : :fixnum)
       (focal-toks : :fixnum)
       (max-cut-phys-toks : :fixnum)) => :fixnum
  (let ((l2-sum (fx+ context-l2-toks focal-toks))
        (l1-sum (fx+ context-l1-toks focal-toks)))
    (cond
      ((fx<= l2-sum max-cut-phys-toks) l2-sum)
      ((fx<= l1-sum max-cut-phys-toks) l1-sum)
      (else (fxmin l1-sum max-cut-phys-toks)))))

;; Deterministic physical KV ceiling planner over an ordered vector of section
;; descriptors `#(focal? init-stratum spine-est-toks init-est-toks query-hits)`.
;; When the sum of `init-est-toks` exceeds `max-cut-phys-toks`:
;;   Pass 1: demote non-focal `L2/L3` sections with `query-hits == 0` -> `L1`.
;;   Pass 2: if still over budget, demote non-focal `L2/L3` sections with lowest
;;           `query-hits` (reverse order = earliest ancestor first) -> `L1`.
;; Returns `(values strata-vec governed-est-toks demoted-count)`.
(def (hf-plan-cut-strata-under-budget
       (sec-descs : :vector)
       (max-cut-phys-toks : :fixnum))
  (let* ((n (vector-length sec-descs))
         (strata (make-vector n +hf-stratum-spine-l1+))
         (costs  (make-vector n 0))
         (tot    0)
         (dem    0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((d  (:- (vector-ref sec-descs i) :vector))
             (st (:- (vector-ref d 1) :fixnum))
             (c  (fxmax 0 (:- (vector-ref d 3) :fixnum))))
        (vector-set! strata i st)
        (vector-set! costs i c)
        (set! tot (fx+ tot c))))
    (when (and (fx> max-cut-phys-toks 0) (fx> tot max-cut-phys-toks))
      ;; Pass 1: demote non-focal unmatched sections (`query-hits == 0`) first.
      (do ((i 0 (fx+ i 1))) ((or (fx>= i n) (fx<= tot max-cut-phys-toks)))
        (let* ((d   (:- (vector-ref sec-descs i) :vector))
               (foc (:- (vector-ref d 0) :boolean))
               (st  (:- (vector-ref strata i) :fixnum))
               (sp  (fxmax 0 (:- (vector-ref d 2) :fixnum)))
               (cur (:- (vector-ref costs i) :fixnum))
               (qh  (:- (vector-ref d 4) :fixnum)))
          (when (and (not foc) (fx= qh 0) (fx> st +hf-stratum-spine-l1+) (fx< sp cur))
            (vector-set! strata i +hf-stratum-spine-l1+)
            (vector-set! costs i sp)
            (set! tot (fx- tot (fx- cur sp)))
            (set! dem (fx+ dem 1)))))
      ;; Pass 2: if still over ceiling, demote non-focal matched ancestors (`L2/L3 -> L1`)
      ;; in strictly ascending `query-hits` order (lowest relevance first, preserving drill-down targets!).
      (let lp-dem ()
        (when (fx> tot max-cut-phys-toks)
          (let ((best-i -1) (best-qh 1000000000))
            (do ((i 0 (fx+ i 1))) ((fx>= i n))
              (let* ((d   (:- (vector-ref sec-descs i) :vector))
                     (foc (:- (vector-ref d 0) :boolean))
                     (st  (:- (vector-ref strata i) :fixnum))
                     (sp  (fxmax 0 (:- (vector-ref d 2) :fixnum)))
                     (cur (:- (vector-ref costs i) :fixnum))
                     (qh  (:- (vector-ref d 4) :fixnum)))
                (when (and (not foc) (fx> st +hf-stratum-spine-l1+) (fx< sp cur) (fx< qh best-qh))
                  (set! best-i i)
                  (set! best-qh qh))))
            (when (fx>= best-i 0)
              (let* ((d   (:- (vector-ref sec-descs best-i) :vector))
                     (sp  (fxmax 0 (:- (vector-ref d 2) :fixnum)))
                     (cur (:- (vector-ref costs best-i) :fixnum)))
                (vector-set! strata best-i +hf-stratum-spine-l1+)
                (vector-set! costs best-i sp)
                (set! tot (fx- tot (fx- cur sp)))
                (set! dem (fx+ dem 1))
                (lp-dem)))))))
    (values strata tot dem)))

;; Exact Lean `hfCertMonotoneAdmissible`:
;; `ZeroUlpExact (2) >= ArgmaxInvariant (1) >= BoundedKl (0)`.
(def (hf-cert-monotone-admissible?
       (stored-cert-rank : :fixnum)
       (req-cert-rank : :fixnum)) => :boolean
  (and (fx>= stored-cert-rank 0)
       (fx>= req-cert-rank 0)
       (fx>= stored-cert-rank req-cert-rank)))

;; Exact Lean `hfCutKeyMonotoneMatch`:
;; 5-axis active-cut admission with certificate-monotone reuse (`stored >= req`).
(def (hf-cut-key-monotone-match?
       stored-opt
       (req : ef-cut-cache-key)
       (live-epoch : :fixnum)
       (stored-tok-len : :fixnum)) => :boolean
  (and (ef-cut-cache-key? stored-opt)
       (fx> stored-tok-len 0)
       (let ((st (:- stored-opt ef-cut-cache-key)))
         (and (fx= (ef-cut-cache-key-corpus-epoch st) live-epoch)
              (fx= (ef-cut-cache-key-corpus-epoch req) live-epoch)
              (= (ef-cut-cache-key-cut-key st) (ef-cut-cache-key-cut-key req))
              (= (ef-cut-cache-key-content-digest st) (ef-cut-cache-key-content-digest req))
              (fx= (ef-cut-cache-key-tenant-tag st) (ef-cut-cache-key-tenant-tag req))
              (hf-cert-monotone-admissible?
                (ef-cut-cache-key-cert-digest st)
                (ef-cut-cache-key-cert-digest req))))))

;; Exact Lean `hfSedimentPreMountAdmissible`:
;; Cross-session hydrated sediment zero-eviction pre-mount fill gate.
(def (hf-sediment-pre-mount-admissible?
       (model-match? : :boolean)
       (tenant-match? : :boolean)
       (epoch-match? : :boolean)
       (not-tombstoned? : :boolean)
       (has-sediment-entry? : :boolean)
       (stale-in-cut : :fixnum)
       (base-core-cap : :fixnum)
       (cap-per-layer : :fixnum)
       (live-hot-before : :fixnum)
       (fill-count : :fixnum)) => :boolean
  (and model-match?
       tenant-match?
       epoch-match?
       not-tombstoned?
       has-sediment-entry?
       (fx= stale-in-cut 0)
       (fx>= base-core-cap 0)
       (fx<= base-core-cap cap-per-layer)
       (fx>= live-hot-before 0)
       (fx<= live-hot-before cap-per-layer)
       (fx>= fill-count 0)
       (fx<= (fx+ live-hot-before fill-count) cap-per-layer)))

(.def HierarchicalEmmuKvFoldingClosure.
  feature-name:                  'hierarchical-1000m-emmu-kv-folding-and-monotone-cert-closure
  implementation-name:           'four-stratum-lossless-org-fold-monotone-cert-and-sediment-premount
  zero-lossy-summary?:           #t
  select-section-stratum:        hf-select-section-stratum
  compose-fold-mask:             hf-compose-fold-mask
  extract-stratum:               hf-extract-stratum
  extract-sub-mask:              hf-extract-sub-mask
  governed-cut-phys-toks:        hf-governed-cut-phys-toks
  plan-cut-strata-under-budget:  hf-plan-cut-strata-under-budget
  cert-monotone-admissible?:     hf-cert-monotone-admissible?
  cut-key-monotone-match?:       hf-cut-key-monotone-match?
  sediment-pre-mount-admissible?: hf-sediment-pre-mount-admissible?)
