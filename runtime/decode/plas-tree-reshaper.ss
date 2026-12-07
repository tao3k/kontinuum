;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Continuous Tenant-Regime DSpark Tree Reshaper, PLAS Expert Affinity
;;; Sketch Utilities & Batch-Invariant Canonical Slot Ordering (`0-ULP`)
;;; (`runtime/decode/plas-tree-reshaper.ss`, ADR-0154, REQ-MPLAT-7).
;;;
;;; Zero upward imports into `server/`: expert sketches are plain unboxed
;;; `u32vector[words]` (default `words = 8` -> 256 experts, wire-compatible
;;; with `server/idwr-mesh/plas-epistemic-wavefront.ss` Pillar 3, extensible
;;; to 512+ experts via `AcceleratorProfileContract.expert-sketch-words`).
;;;
;;; Unifying Multi-Platform Regime Law (no vendor `#ifdef`!):
;;;   - `active-tenants * wave-budget <= ridge-batch` -> `'spare-reshape`
;;;     (INVERTS DeepInfer: keeps constant wave budget `W`, warps width x depth)
;;;   - `active-tenants * wave-budget >  ridge-batch` -> `'saturated-truncate`
;;;     (DeepInfer cloud mode: trims low-survival tail slots for waiting tenants)
;;;
;;; Formal Grounding:
;;;   - Lean 4: `dev/proofs/lean/PlasCjkMultiPlatformSafety.lean` (Thms 17-25, 31)
;;;   - Quint:  `dev/proofs/quint/plas-cjk-multiplatform/` (inv8-inv10, inv13, inv15)

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        "platform-profile.ss"
        "utf8-bpe-normalizer.ss")

(export
  ;; Wire-compatible PLAS Pillar 3 unboxed Expert Affinity Sketch ops
  make-plas-sketch
  plas-sketch-set!
  plas-sketch-popcnt
  plas-sketch-marginal-popcnt
  plas-sketch-union-into!
  plas-sketch-union-copy
  plas-sketch-hamming
  ;; Continuous Tenant-Regime Classifier & Data Structures
  select-tenant-regime
  compute-bw-amortized-score
  (struct-out draft-candidate)
  (struct-out predraft-bundle)
  predraft-bundle-fresh?
  ;; Batch-Invariant Deterministic Canonical Slot Sorting (`0-ULP`)
  canonical-sort-tree-nodes
  pack-bundle-to-tree-vectors
  ;; Genuine POO Reshaper Hierarchy (base + `.+` incremental subclasses)
  PlasTreeReshaper.
  SingleUserConstantBudgetReshaper.
  CloudConfidenceTruncateReshaper.
  reshape-speculative-wave)

;; -------------------------------------------------------------------------
;; 1. Wire-Compatible Unboxed Expert Affinity Sketch (`u32vector[words]`)
;; -------------------------------------------------------------------------

(def (make-plas-sketch (words : :fixnum := 8))
  (make-u32vector (max 1 words) 0))

(def (plas-sketch-set! (sk : :u32vector) (eid : :fixnum))
  (let* ((nbits (fxarithmetic-shift (u32vector-length sk) 5))
         (e     (modulo (max 0 eid) nbits))
         (word  (fxarithmetic-shift-right e 5))
         (bit   (fxand e 31)))
    (u32vector-set! sk word (fxior (u32vector-ref sk word) (fxarithmetic-shift 1 bit)))))

(def (plas-sketch-popcnt (sk : :u32vector))
  (let ((n (u32vector-length sk)))
    (let lp ((w 0) (acc 0))
      (if (fx>= w n)
        acc
        (lp (fx+ w 1) (fx+ acc (fxbit-count (u32vector-ref sk w))))))))

(def (plas-sketch-marginal-popcnt (cand-sk : :u32vector) (hot-sk : :u32vector))
  (let ((n (fxmin (u32vector-length cand-sk) (u32vector-length hot-sk))))
    (let lp ((w 0) (acc 0))
      (if (fx>= w n)
        acc
        (let ((nw (fxand (u32vector-ref cand-sk w) (fxnot (u32vector-ref hot-sk w)))))
          (lp (fx+ w 1) (fx+ acc (fxbit-count nw))))))))

(def (plas-sketch-union-into! (dst : :u32vector) (src : :u32vector))
  (let ((n (fxmin (u32vector-length dst) (u32vector-length src))))
    (let lp ((w 0))
      (when (fx< w n)
        (u32vector-set! dst w (fxior (u32vector-ref dst w) (u32vector-ref src w)))
        (lp (fx+ w 1))))))

(def (plas-sketch-union-copy (a : :u32vector) (b : :u32vector))
  (let* ((na  (u32vector-length a))
         (nb  (u32vector-length b))
         (out (make-u32vector (fxmax na nb) 0)))
    (plas-sketch-union-into! out a)
    (plas-sketch-union-into! out b)
    out))

(def (plas-sketch-hamming (a : :u32vector) (b : :u32vector))
  (let ((n (fxmin (u32vector-length a) (u32vector-length b))))
    (let lp ((w 0) (acc 0))
      (if (fx>= w n)
        acc
        (lp (fx+ w 1)
            (fx+ acc (fxbit-count (fxxor (u32vector-ref a w) (u32vector-ref b w)))))))))

;; -------------------------------------------------------------------------
;; 2. Continuous Tenant-Regime Law & Bandwidth-Amortized Gain Score
;; -------------------------------------------------------------------------

(def (select-tenant-regime profile (active-tenants : :fixnum) (wave-budget : :fixnum))
  (let ((load (* (max 1 active-tenants) (max 1 wave-budget)))
        (ridge (max 1 (.@ profile ridge-batch))))
    (if (<= load ridge)
      'spare-reshape
      'saturated-truncate)))

;; Exact bandwidth-amortized survival score (Lean Thm 22):
;;   `survival_milli * base_mb / (base_mb + expert_mb * marginal_popcnt)`
;; Zero-marginal Free-Rider siblings (`marg == 0`) strictly dominate equal-survival
;; candidates that pull cold routed MoE experts across memory bandwidth!
(def (compute-bw-amortized-score (survival-milli : :fixnum)
                                 (marginal-experts : :fixnum)
                                 (base-mb : :flonum := 667.0)
                                 (expert-mb : :flonum := 85.0))
  (let* ((s (exact->inexact (max 0 survival-milli)))
         (b (max 1.0 base-mb))
         (e (max 0.0 expert-mb))
         (m (exact->inexact (max 0 marginal-experts))))
    (/ (* s b) (+ b (* e m)))))

;; -------------------------------------------------------------------------
;; 3. Candidate & Epoch-Fenced Pre-Draft Bundle Records
;; -------------------------------------------------------------------------

(defstruct draft-candidate
  (token-id       ; fixnum target vocabulary id
   orig-idx       ; fixnum unique id within candidate pool
   parent-orig    ; fixnum `-1` for root or parent's `orig-idx`
   depth          ; fixnum `0` for root, `parent.depth + 1`
   survival-milli ; fixnum `0..1000` calibrated survival probability
   utf8-bytes     ; u8vector raw token bytes (for canonical 0-ULP sorting)
   sketch         ; #f or u32vector[words] expert affinity sketch
   source-tag)    ; symbol: 'root | 'mtp | 'engram | 'suffix | 'bpe-split | 'dspark
  transparent: #t)

(defstruct predraft-bundle
  (wave-epoch        ; fixnum epoch when prepared (fenced against stale launch!)
   backend-id        ; string originating backend id
   regime            ; symbol: 'spare-reshape | 'saturated-truncate
   nodes             ; list of `draft-candidate` in canonical 0-ULP slot order
   parent-slots      ; s32vector remapped canonical parent slot index per node (`-1` for root)
   hot-sketch        ; u32vector initial hot expert sketch
   union-sketch      ; u32vector final union expert sketch across selected nodes
   union-popcnt      ; fixnum `popcnt(union-sketch)`
   freed-slots       ; fixnum reclaimed from BPE coalescing
   truncated-count   ; fixnum dropped low-survival candidates (0 unless saturated/over-budget)
   canonical-sorted?); boolean `#t` after `canonical-sort-tree-nodes`
  transparent: #t)

(def (predraft-bundle-fresh? (b : predraft-bundle) (current-epoch : :fixnum) (expected-backend : :string))
  (and (= (predraft-bundle-wave-epoch b) current-epoch)
       (string=? (predraft-bundle-backend-id b) expected-backend)
       (predraft-bundle-canonical-sorted? b)))

;; -------------------------------------------------------------------------
;; 4. Batch-Invariant Deterministic Canonical Slot Sorting (`0-ULP`)
;;    Total order: `(depth, canonical-parent-slot, utf8-bytes-lex, token-id)`
;;    Uses built-in O(n log n) `list-sort` (zero hand-rolled sort!).
;; -------------------------------------------------------------------------

(def (%node-canon<? a pa b pb)
  (let ((da (draft-candidate-depth a))
        (db (draft-candidate-depth b)))
    (cond
     ((fx< da db) #t)
     ((fx> da db) #f)
     ((fx< pa pb) #t)
     ((fx> pa pb) #f)
     (else
      (let ((ba (draft-candidate-utf8-bytes a))
            (bb (draft-candidate-utf8-bytes b)))
        (cond
         ((u8vector-lex<? ba bb) #t)
         ((u8vector-lex<? bb ba) #f)
         (else (fx< (draft-candidate-token-id a) (draft-candidate-token-id b)))))))))

;; Assigns permutation-invariant canonical slot indices breadth-first by depth.
;; Returns `(values sorted-nodes parent-slots-s32)`.
(def (canonical-sort-tree-nodes nodes)
  (let ((max-d (let lp ((xs nodes) (m -1))
                 (if (null? xs) m (lp (cdr xs) (max m (draft-candidate-depth (car xs)))))))
        (orig->slot (make-hash-table))
        (ordered '())
        (pars    '())
        (next-slot 0))
    (do ((d 0 (fx+ d 1))) ((fx> d max-d))
      (let* ((level (let flp ((xs nodes) (acc '()))
                      (if (null? xs)
                        acc
                        (let ((nd (car xs)))
                          (if (fx= (draft-candidate-depth nd) d)
                            (let ((p (if (fx< (draft-candidate-parent-orig nd) 0)
                                       -1
                                       (or (hash-get orig->slot (draft-candidate-parent-orig nd)) -1))))
                              ;; Include only roots (`d=0`) or nodes whose parent is already placed!
                              (if (or (fx= d 0) (fx>= p 0))
                                (flp (cdr xs) (cons (cons nd p) acc))
                                (flp (cdr xs) acc)))
                            (flp (cdr xs) acc))))))
             (slevel (list-sort (lambda (x y) (%node-canon<? (car x) (cdr x) (car y) (cdr y))) level)))
        (for-each (lambda (pair)
                    (let ((nd (car pair))
                          (ps (cdr pair)))
                      (hash-put! orig->slot (draft-candidate-orig-idx nd) next-slot)
                      (set! ordered (cons nd ordered))
                      (set! pars (cons ps pars))
                      (set! next-slot (fx+ next-slot 1))))
                  slevel)))
    (let* ((final-nodes (reverse ordered))
           (final-pars  (reverse pars))
           (pvec        (make-s32vector next-slot -1)))
      (let plp ((xs final-pars) (i 0))
        (when (pair? xs)
          (s32vector-set! pvec i (car xs))
          (plp (cdr xs) (fx+ i 1))))
      (values final-nodes pvec))))

(def (pack-bundle-to-tree-vectors (b : predraft-bundle))
  (let* ((nodes (predraft-bundle-nodes b))
         (n     (length nodes))
         (toks  (make-s32vector n 0))
         (pars  (predraft-bundle-parent-slots b)))
    (let lp ((xs nodes) (i 0))
      (when (pair? xs)
        (s32vector-set! toks i (draft-candidate-token-id (car xs)))
        (lp (cdr xs) (fx+ i 1))))
    (values toks pars n)))

;; -------------------------------------------------------------------------
;; 5. Genuine POO Reshaper Hierarchy (Base + `.+` Incremental Subclasses)
;; -------------------------------------------------------------------------

(def (%greedy-select-tree candidates wave-budget hot-sketch base-mb exp-mb min-surv)
  (let* ((words    (u32vector-length hot-sketch))
         (union-sk (make-plas-sketch words))
         (chosen-ht (make-hash-table))
         (chosen   '())
         (n-chosen 0))
    (plas-sketch-union-into! union-sk hot-sketch)
    ;; Always admit roots (`depth == 0`, `parent-orig < 0`) first (canonical order)
    (let* ((roots (list-sort
                    (lambda (a b) (%node-canon<? a -1 b -1))
                    (let rlp ((xs candidates) (acc '()))
                      (if (null? xs) acc
                          (if (and (fx= (draft-candidate-depth (car xs)) 0)
                                   (fx< (draft-candidate-parent-orig (car xs)) 0))
                            (rlp (cdr xs) (cons (car xs) acc))
                            (rlp (cdr xs) acc)))))))
      (for-each (lambda (r)
                  (when (fx< n-chosen wave-budget)
                    (hash-put! chosen-ht (draft-candidate-orig-idx r) #t)
                    (when (draft-candidate-sketch r)
                      (plas-sketch-union-into! union-sk (draft-candidate-sketch r)))
                    (set! chosen (cons r chosen))
                    (set! n-chosen (fx+ n-chosen 1))))
                roots))
    ;; Iteratively pick frontier node maximizing bandwidth-amortized survival gain!
    (let grow ()
      (when (fx< n-chosen wave-budget)
        (let ((best-nd #f)
              (best-sc -1.0))
          (for-each
            (lambda (c)
              (let ((oid (draft-candidate-orig-idx c))
                    (pid (draft-candidate-parent-orig c))
                    (sv  (draft-candidate-survival-milli c)))
                (when (and (not (hash-get chosen-ht oid))
                           (or (fx< pid 0) (hash-get chosen-ht pid))
                           (fx>= sv min-surv))
                  (let* ((sk   (draft-candidate-sketch c))
                         (marg (if sk (plas-sketch-marginal-popcnt sk union-sk) 0))
                         (sc   (compute-bw-amortized-score sv marg base-mb exp-mb)))
                    (when (or (not best-nd)
                              (> sc best-sc)
                              (and (= sc best-sc)
                                   (%node-canon<? c pid best-nd (draft-candidate-parent-orig best-nd))))
                      (set! best-nd c)
                      (set! best-sc sc))))))
            candidates)
          (when best-nd
            (hash-put! chosen-ht (draft-candidate-orig-idx best-nd) #t)
            (when (draft-candidate-sketch best-nd)
              (plas-sketch-union-into! union-sk (draft-candidate-sketch best-nd)))
            (set! chosen (cons best-nd chosen))
            (set! n-chosen (fx+ n-chosen 1))
            (grow)))))
    (values (reverse chosen) union-sk (- (length candidates) n-chosen))))

(.def (PlasTreeReshaper. self)
  regime-name:         'spare-reshape
  base-weight-mb:      667.0
  expert-weight-mb:    85.0
  min-survival-milli:  0
  contention-slope:    0
  .effective-threshold:
  (lambda (_profile _active-tenants _wave-budget)
    (.@ self min-survival-milli))
  .reshape:
  (lambda (profile candidates wave-budget active-tenants wave-epoch
                   (hot-sketch-opt #f) (freed-slots 0))
    (let* ((words  (max 1 (.@ profile expert-sketch-words)))
           (hot-sk (or hot-sketch-opt (make-plas-sketch words)))
           (thresh (.call self .effective-threshold profile active-tenants wave-budget)))
      (let-values (((picked union-sk dropped)
                    (%greedy-select-tree
                      candidates (max 1 wave-budget) hot-sk
                      (.@ self base-weight-mb) (.@ self expert-weight-mb) thresh)))
        (let-values (((sorted-nodes parent-slots) (canonical-sort-tree-nodes picked)))
          (make-predraft-bundle
            wave-epoch
            (.@ profile backend-id)
            (.@ self regime-name)
            sorted-nodes
            parent-slots
            hot-sk
            union-sk
            (plas-sketch-popcnt union-sk)
            (max 0 freed-slots)
            (max 0 dropped)
            #t))))))

;; Spare-slot regime (Apple/Edge/single-tenant workstation GPU/NPU):
;; INVERTS DeepInfer — NEVER truncates below constant budget `W` (`min-survival-milli: 0`)!
(def SingleUserConstantBudgetReshaper.
  (.+ PlasTreeReshaper.
      (.o regime-name:        'spare-reshape
          min-survival-milli: 0)))

;; Saturated multi-tenant regime (cloud NVIDIA/ROCm/Ascend cluster):
;; DeepInfer confidence-scheduled suffix truncation scaled continuously by load/ridge ratio!
(def CloudConfidenceTruncateReshaper.
  (.+ PlasTreeReshaper.
      (.o regime-name:        'saturated-truncate
          min-survival-milli: 350
          contention-slope:   120
          .effective-threshold:
          (lambda (profile active-tenants wave-budget)
            (let* ((load  (* (max 1 active-tenants) (max 1 wave-budget)))
                   (ridge (max 1 (.@ profile ridge-batch)))
                   (ratio (/ (exact->inexact load) (exact->inexact ridge)))
                   (extra (inexact->exact (floor (* 120.0 (max 0.0 (- ratio 1.0)))))))
              (min 850 (+ 350 extra)))))))

;; Unified continuous dispatcher selecting reshaper solely from `active-tenants * W` vs `ridge-batch`.
(def (reshape-speculative-wave profile candidates wave-budget active-tenants wave-epoch
                               (hot-sketch-opt #f) (freed-slots 0)
                               (base-mb #f) (exp-mb #f))
  (let* ((reg  (select-tenant-regime profile active-tenants wave-budget))
         (base (if (eq? reg 'spare-reshape)
                 SingleUserConstantBudgetReshaper.
                 CloudConfidenceTruncateReshaper.))
         (rshp (if (or base-mb exp-mb)
                 (.+ base (.o base-weight-mb:   (or base-mb (.@ base base-weight-mb))
                              expert-weight-mb: (or exp-mb (.@ base expert-weight-mb))))
                 base)))
    (.call rshp .reshape profile candidates wave-budget active-tenants wave-epoch
           hot-sketch-opt freed-slots)))
