;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/thermodynamic-router
;;;
;;; Wave D14: Live Two-Stage Pyramidal-to-Thermodynamic Silicon Router
;;;   (Formally verified in `TwoStageThermodynamicSiliconRoutingSafety.lean`,
;;;    Theorems 1-7 & `[RED-NEG 96..100]`):
;;;   - Stage-1 (`ics-pyramidal-stage-one-route`): selects `top-m` `Super32` leaf
;;;     blocks strictly from the Three-Way Orthogonal Subspace Pyramidal Index
;;;     (ZERO raw `K`/`V` reads for unselected blocks!), with budget-capped sink
;;;     and most-recent anchor pinning (`Theorem 6`, `[RED-NEG 99]`) and strict
;;;     track separation (`flat-strict-zero-ulp` vs `star-causal-routed-top-m`,
;;;     `[RED-NEG 98]`).
;;;   - Stage-2 (`ics-pyramidal-certify-thermodynamic-route`): certifies exact
;;;     softmax retained probability mass, `2 * dropped_mass` L1 output error
;;;     bound (`Theorem 5`), monotone anti-dilution concentration gain
;;;     (`Theorem 3`), scale-free `O(M)` background denominator ceiling
;;;     (`Theorem 4`), and global argmax preservation (`Theorem 2`), delegating
;;;     track admissibility to SSOT `ics-routing-drop-admissible?`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO top-level mutable globals.

(import :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        "subspace-bounds.ss"
        "pyramidal-index.ss")

(export
  +ics-stage-one-score-upper-bound+
  +ics-stage-one-score-centroid-proxy+
  +ics-stage-one-score-hybrid-ucb+
  (struct-out ics-silicon-thermo-route)
  (struct-out ics-silicon-thermo-cert)
  ics-stage-one-mode-admissible?
  ics-node-centroid-proxy-score
  ics-node-hybrid-ucb-score
  ics-budgeted-anchor-pins
  ics-pyramidal-stage-one-route
  ics-pyramidal-certify-thermodynamic-route)

(def +ics-stage-one-score-upper-bound+    'upper-bound)
(def +ics-stage-one-score-centroid-proxy+ 'centroid-proxy)
(def +ics-stage-one-score-hybrid-ucb+     'hybrid-ucb)

;; Stage-1 Pyramidal-to-Thermodynamic Silicon Selection Receipt.
(defstruct ics-silicon-thermo-route
  ((routing-track      : :symbol)
   (score-mode         : :symbol)
   (ucb-beta           : :flonum)
   (admitted?          : :boolean)
   (total-blocks       : :fixnum)
   (top-m-budget       : :fixnum)
   (selected-leaves    : :list)   ;; ascending leaf indices in `S_1`
   (pinned-leaves      : :list)   ;; budget-capped anchor pins included in `S_1`
   (dropped-leaves     : :list)   ;; ascending leaf indices omitted from `S_1`
   (evals-total        : :fixnum) ;; pyramidal nodes evaluated in Stage-1
   (kv-block-reduction : :flonum) ;; `total-blocks / max(1, |S_1|)`
   (reason             : :symbol))
  transparent: #t
  final: #t)

;; Stage-2 Exact Softmax Mass-Conservation & Anti-Dilution Audit Certificate.
(defstruct ics-silicon-thermo-cert
  ((route                    : ics-silicon-thermo-route)
   (argmax-token             : :fixnum)
   (argmax-block             : :fixnum)
   (argmax-preserved?        : :boolean)
   (retained-mass            : :flonum) ;; `Z_kept / Z_all in [0, 1]`
   (dropped-mass             : :flonum) ;; `Z_drop / Z_all = 1 - retained-mass`
   (l1-error-bound           : :flonum) ;; exact `2.0 * dropped-mass`
   (flat-peak-share          : :flonum) ;; `w_peak / Z_all`
   (routed-peak-share        : :flonum) ;; `w_peak / Z_kept`
   (concentration-gain       : :flonum) ;; `Z_all / Z_kept >= 1.0`
   (routed-bg-mass           : :flonum) ;; `Z_kept - w_peak` (in peak-normalized units)
   (anti-dilution-ceiling    : :flonum) ;; `(|S_1| * stride) * max_bg_w` (`O(M)` bound)
   (strict-track-admissible? : :boolean))
  transparent: #t
  final: #t)

;; SSOT Stage-1 score-mode admissibility (`CentroidProxyStageOneRankingSafety.lean`
;; Theorem 4 & `[RED-NEG 102..103]`):
;;   - `flat-strict-zero-ulp` MUST lock strictly to `'upper-bound` (`0-ULP` fail-closed!).
;;   - `star-causal-routed-top-m` admits `'upper-bound`, `'centroid-proxy`, and
;;     `'hybrid-ucb` with finite `0.0 <= ucb-beta <= 1.0`.
(def (ics-stage-one-mode-admissible?
       (routing-track : :symbol)
       (score-mode : :symbol)
       (ucb-beta : :flonum)) => :boolean
  (cond
    ((eq? routing-track +ics-routing-flat-strict-zero-ulp+)
     (eq? score-mode +ics-stage-one-score-upper-bound+))
    ((eq? routing-track +ics-routing-star-causal-routed-top-m+)
     (cond
       ((or (eq? score-mode +ics-stage-one-score-upper-bound+)
            (eq? score-mode +ics-stage-one-score-centroid-proxy+))
        #t)
       ((eq? score-mode +ics-stage-one-score-hybrid-ucb+)
        (and (flfinite? ucb-beta) (fl>= ucb-beta 0.0) (fl<= ucb-beta 1.0)))
       (else #f)))
    (else #f)))

;; Zero-Extra-Byte Centroid-Proxy score (`CentroidProxyStageOneRankingSafety.lean`
;; Theorems 2-3 & `[RED-NEG 101]`):
;;   Uses ONLY existing `ics-pyramid-node` summaries (`slow-mu` + `fast-min`/`fast-max`
;;   midpoints), clamped at `<= ub-raw` to preserve the Convex Sandwich Invariant
;;   `centroid <= hybrid-ucb(beta) <= ub-raw` with ZERO extra K/V DRAM reads!
(def (ics-node-centroid-proxy-score
       (idx : ics-pyramid-index)
       (node : ics-pyramid-node)
       (q-f32 : :f32vector)
       (ub-raw : :flonum)) => :flonum
  (using ((ix idx :- ics-pyramid-index)
          (nd node :- ics-pyramid-node))
    (let* ((nf (u32vector-length ix.fast-pair-indices))
           (ns (u32vector-length ix.slow-dim-indices))
           (fast-mid-dot 0.0)
           (slow-mu-dot 0.0))
      (do ((i 0 (fx+ i 1))) ((fx>= i nf))
        (let* ((p  (u32vector-ref ix.fast-pair-indices i))
               (i2 (fx* i 2))
               (qx (f32vector-ref q-f32 (fx* p 2)))
               (qy (f32vector-ref q-f32 (fx+ (fx* p 2) 1)))
               (mx (fl* 0.5 (fl+ (f32vector-ref nd.fast-min i2)
                                 (f32vector-ref nd.fast-max i2))))
               (my (fl* 0.5 (fl+ (f32vector-ref nd.fast-min (fx+ i2 1))
                                 (f32vector-ref nd.fast-max (fx+ i2 1))))))
          (set! fast-mid-dot (fl+ fast-mid-dot (fl+ (fl* qx mx) (fl* qy my))))))
      (do ((i 0 (fx+ i 1))) ((fx>= i ns))
        (let ((qv (f32vector-ref q-f32 (u32vector-ref ix.slow-dim-indices i)))
              (mv (f32vector-ref nd.slow-mu i)))
          (set! slow-mu-dot (fl+ slow-mu-dot (fl* qv mv)))))
      (flmin ub-raw (fl+ fast-mid-dot slow-mu-dot)))))

;; Parametric Hybrid-UCB convex combination (`centroid + beta * (ub - centroid)`),
;; unifying `'centroid-proxy` (`beta = 0.0`) and `'upper-bound` (`beta = 1.0`).
(def (ics-node-hybrid-ucb-score
       (centroid-raw : :flonum)
       (ub-raw : :flonum)
       (ucb-beta : :flonum)) => :flonum
  (let ((c (flmin centroid-raw ub-raw)))
    (fl+ c (fl* ucb-beta (fl- ub-raw c)))))

;; Theorem 6 & `[RED-NEG 99]`: budget-capped sink (`0`) & recent (`n-blocks - 1`) pinning.
;; Strictly guarantees `(length pins) <= top-m` even when `top-m = 1`!
(def (ics-budgeted-anchor-pins
       (n-blocks : :fixnum)
       (top-m : :fixnum)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)) => :list
  (if (or (fx<= n-blocks 0) (fx<= top-m 0))
    '()
    (let* ((after-sink (if pin-sink? (list 0) '()))
           (last-blk   (fx- n-blocks 1)))
      (if (and pin-recent?
               (fx< (length after-sink) top-m)
               (not (memv last-blk after-sink)))
        (append after-sink (list last-blk))
        after-sink))))

(def (%precompute-query-vectors (idx : ics-pyramid-index) (q-f32 : :f32vector))
  (using (ix idx :- ics-pyramid-index)
    (let* ((nf (u32vector-length ix.fast-pair-indices))
           (ns (u32vector-length ix.slow-dim-indices))
           (q-fast (make-f32vector nf 0.0))
           (q-slow-sq 0.0))
      (do ((i 0 (fx+ i 1))) ((fx>= i nf))
        (let* ((p (u32vector-ref ix.fast-pair-indices i))
               (qx (f32vector-ref q-f32 (fx* p 2)))
               (qy (f32vector-ref q-f32 (fx+ (fx* p 2) 1))))
          (f32vector-set! q-fast i (flsqrt (fl+ (fl* qx qx) (fl* qy qy))))))
      (do ((i 0 (fx+ i 1))) ((fx>= i ns))
        (let ((qv (f32vector-ref q-f32 (u32vector-ref ix.slow-dim-indices i))))
          (set! q-slow-sq (fl+ q-slow-sq (fl* qv qv)))))
      (values q-fast (flsqrt q-slow-sq)
              (ics-precompute-query-subspace-norms q-f32 ix.slow-dim-indices ix.subspace-offsets)))))

(def (%make-all-indices (n : :fixnum)) => :list
  (let loop ((i (fx- n 1)) (acc '()))
    (if (fx< i 0) acc (loop (fx- i 1) (cons i acc)))))

(def (%complement-indices (n : :fixnum) (selected-ht :~ hash-table?)) => :list
  (let loop ((i (fx- n 1)) (acc '()))
    (if (fx< i 0)
      acc
      (loop (fx- i 1)
            (if (hash-get selected-ht i) acc (cons i acc))))))

;; Stage-1 Pyramidal-to-Thermodynamic Top-M Selection (ZERO raw K/V tensor reads!).
;;   - Under `flat-strict-zero-ulp`: fail-closed locked to `score-mode = 'upper-bound`
;;     (`[RED-NEG 102]`); delegates strictly to exact `0-ULP` pyramidal pruning when
;;     `running-max` is supplied, or retains all `n0` blocks safely.
;;   - Under `star-causal-routed-top-m`: validates `1 <= top-m <= n0` (`[RED-NEG 98]`)
;;     and score-mode/beta admissibility (`[RED-NEG 103]`), pins budget-capped
;;     sink/recent anchors (`Theorem 6`), and ranks remaining leaves by `'upper-bound`,
;;     `'centroid-proxy` (`[RED-NEG 101]`), or `'hybrid-ucb` (`beta in [0, 1]`).
(def (ics-pyramidal-stage-one-route
       (idx : ics-pyramid-index)
       (q-f32 : :f32vector)
       (scale : :flonum)
       (top-m : :fixnum)
       routing-track: (routing-track +ics-routing-star-causal-routed-top-m+)
       score-mode: (score-mode +ics-stage-one-score-upper-bound+)
       ucb-beta: (ucb-beta 0.15)
       running-max: (running-max-opt #f)
       margin: (margin +ics-default-annihilation-margin+)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)) => ics-silicon-thermo-route
  (using (ix idx :- ics-pyramid-index)
    (let* ((n0 (vector-length ix.level-zero))
           (eff-beta (cond
                       ((eq? score-mode +ics-stage-one-score-upper-bound+) 1.0)
                       ((eq? score-mode +ics-stage-one-score-centroid-proxy+) 0.0)
                       (else ucb-beta))))
      (cond
        ((fx<= n0 0)
         (make-ics-silicon-thermo-route
           routing-track score-mode eff-beta #f 0 top-m '() '() '() 0 1.0 'empty-pyramid))
        ((not (or (eq? routing-track +ics-routing-flat-strict-zero-ulp+)
                  (eq? routing-track +ics-routing-star-causal-routed-top-m+)))
         (make-ics-silicon-thermo-route
           routing-track score-mode eff-beta #f n0 top-m '() '() (%make-all-indices n0)
           0 1.0 'unsupported-routing-track))
        ((not (ics-stage-one-mode-admissible? routing-track score-mode eff-beta))
         (let ((why (cond
                      ((eq? routing-track +ics-routing-flat-strict-zero-ulp+)
                       'strict-track-requires-upper-bound)
                      ((eq? score-mode +ics-stage-one-score-hybrid-ucb+)
                       'invalid-ucb-beta)
                      (else 'unsupported-score-mode))))
           (make-ics-silicon-thermo-route
             routing-track score-mode eff-beta #f n0 top-m '() '() (%make-all-indices n0)
             0 1.0 why)))
        ((eq? routing-track +ics-routing-flat-strict-zero-ulp+)
         (if (flonum? running-max-opt)
           (let* ((qres  (ics-pyramidal-query-surviving
                           idx q-f32 scale (:- running-max-opt :flonum) margin: margin))
                  (surv  (ics-pyramid-query-result-surviving-leaves qres))
                  (ht    (make-hash-table))
                  (_     (for-each (lambda (b) (hash-put! ht b #t)) surv))
                  (drops (%complement-indices n0 ht))
                  (ns    (fxmax 1 (length surv))))
             (make-ics-silicon-thermo-route
               routing-track score-mode 1.0 #t n0 n0 surv '() drops
               (ics-pyramid-query-result-total-evals qres)
               (fl/ (exact->inexact n0) (exact->inexact ns))
               'flat-strict-zero-ulp-pyramidal))
           (make-ics-silicon-thermo-route
             routing-track score-mode 1.0 #t n0 n0 (%make-all-indices n0) '() '()
             0 1.0 'flat-strict-zero-ulp-all-retained)))
        ((or (fx< top-m 1) (fx> top-m n0))
         (make-ics-silicon-thermo-route
           routing-track score-mode eff-beta #f n0 top-m '() '() (%make-all-indices n0)
           0 1.0 'invalid-top-m))
        (else
         (let-values (((q-fast q-slow q-sub) (%precompute-query-vectors idx q-f32)))
           (let* ((pins   (ics-budgeted-anchor-pins n0 top-m
                                                    pin-sink?: pin-sink?
                                                    pin-recent?: pin-recent?))
                  (sel-ht (make-hash-table))
                  (_      (for-each (lambda (b) (hash-put! sel-ht b #t)) pins))
                  (cands  (let loop ((b 0) (acc '()))
                            (if (fx>= b n0)
                              acc
                              (if (hash-get sel-ht b)
                                (loop (fx+ b 1) acc)
                                (let* ((nd     (vector-ref ix.level-zero b))
                                       (ub-raw (ics-node-hybrid-upper-bound
                                                 idx nd q-f32 q-fast q-slow q-sub))
                                       (raw-sc
                                         (cond
                                           ((eq? score-mode +ics-stage-one-score-upper-bound+)
                                            ub-raw)
                                           ((eq? score-mode +ics-stage-one-score-centroid-proxy+)
                                            (ics-node-centroid-proxy-score idx nd q-f32 ub-raw))
                                           (else
                                            (ics-node-hybrid-ucb-score
                                              (ics-node-centroid-proxy-score idx nd q-f32 ub-raw)
                                              ub-raw eff-beta))))
                                       (sc     (fl* scale raw-sc)))
                                  (loop (fx+ b 1) (cons (cons b sc) acc)))))))
                  (ranked (c4-stable-sort
                            cands
                            (lambda (a b)
                              (or (fl> (cdr a) (cdr b))
                                  (and (fl= (cdr a) (cdr b))
                                       (fx< (car a) (car b)))))))
                  (need   (fxmax 0 (fx- top-m (length pins)))))
             (let fill ((rem ranked) (k need))
               (when (and (pair? rem) (fx> k 0))
                 (hash-put! sel-ht (car (car rem)) #t)
                 (fill (cdr rem) (fx- k 1))))
             (let* ((sel-list (let loop ((b (fx- n0 1)) (acc '()))
                                (if (fx< b 0)
                                  acc
                                  (loop (fx- b 1)
                                        (if (hash-get sel-ht b) (cons b acc) acc)))))
                    (drp-list (%complement-indices n0 sel-ht))
                    (evals    (fx- n0 (length pins)))
                    (nsel     (fxmax 1 (length sel-list))))
               (make-ics-silicon-thermo-route
                 routing-track score-mode eff-beta #t n0 top-m sel-list pins drp-list evals
                 (fl/ (exact->inexact n0) (exact->inexact nsel))
                 (cond
                   ((eq? score-mode +ics-stage-one-score-centroid-proxy+)
                    'stage-one-centroid-proxy-top-m-routed)
                   ((eq? score-mode +ics-stage-one-score-hybrid-ucb+)
                    'stage-one-hybrid-ucb-top-m-routed)
                   (else 'stage-one-pyramidal-top-m-routed)))))))))))

;; Stage-2 Exact Softmax Mass-Conservation & Anti-Dilution Audit Certificate
;; (Theorems 2, 3, 4, 5 & SSOT `ics-routing-drop-admissible?`).
;; Read-only verification over exact FP32 keys — NEVER alters primary `0-ULP` decode!
(def (ics-pyramidal-certify-thermodynamic-route
       (idx : ics-pyramid-index)
       (keys-f32 : :f32vector)
       (q-f32 : :f32vector)
       (scale : :flonum)
       (route : ics-silicon-thermo-route)
       quarter-ulp-floor: (quarter-ulp-floor 1e-7)) => ics-silicon-thermo-cert
  (using ((ix idx :- ics-pyramid-index)
          (rt route :- ics-silicon-thermo-route))
    (let* ((nt     ix.n-toks)
           (d      ix.head-dim)
           (stride ix.leaf-stride)
           (scores (make-f64vector nt 0.0))
           (sel-ht (make-hash-table))
           (_      (for-each (lambda (b) (hash-put! sel-ht b #t)) rt.selected-leaves)))
      (if (fx<= nt 0)
        (make-ics-silicon-thermo-cert
          route -1 -1 #f 0.0 1.0 2.0 0.0 0.0 1.0 0.0 0.0 #f)
        (let ((rmax -1e30)
              (amax 0))
          ;; Pass 1: exact logits & global argmax token in full IEEE-754 f64.
          (do ((t 0 (fx+ t 1))) ((fx>= t nt))
            (let ((off (fx* t d))
                  (dot 0.0))
              (do ((j 0 (fx+ j 1))) ((fx>= j d))
                (set! dot (fl+ dot (fl* (f32vector-ref q-f32 j)
                                        (f32vector-ref keys-f32 (fx+ off j))))))
              (let ((sc (fl* scale dot)))
                (f64vector-set! scores t sc)
                (when (fl> sc rmax)
                  (set! rmax sc)
                  (set! amax t)))))
          ;; Pass 2: peak-normalized exact softmax partition `Z_all = Z_kept + Z_drop`
          ;; and exact background accumulation (`z-bg-kept`, zero catastrophic cancellation!).
          (let ((z-kept 0.0)
                (z-bg-kept 0.0)
                (z-drop 0.0)
                (max-bg-w 0.0))
            (do ((t 0 (fx+ t 1))) ((fx>= t nt))
              (let ((w (flexp (fl- (f64vector-ref scores t) rmax)))
                    (b (fxquotient t stride)))
                (if (hash-get sel-ht b)
                  (begin
                    (set! z-kept (fl+ z-kept w))
                    (unless (fx= t amax)
                      (set! z-bg-kept (fl+ z-bg-kept w))
                      (when (fl> w max-bg-w)
                        (set! max-bg-w w))))
                  (set! z-drop (fl+ z-drop w)))))
            (let* ((z-all      (fl+ z-kept z-drop))
                   (amax-blk   (fxquotient amax stride))
                   (amax-kept? (not (not (hash-get sel-ht amax-blk))))
                   (ret-mass   (if (fl> z-all 0.0) (fl/ z-kept z-all) 0.0))
                   (drp-mass   (if (fl> z-all 0.0) (fl/ z-drop z-all) 1.0))
                   (l1-bnd     (fl* 2.0 drp-mass))
                   ;; Peak weight in peak-normalized units is identically `exp(0) = 1.0`.
                   (flat-pk    (if (fl> z-all 0.0) (fl/ 1.0 z-all) 0.0))
                   (rtd-pk     (if (and amax-kept? (fl> z-kept 0.0)) (fl/ 1.0 z-kept) 0.0))
                   (gain       (if (and (fl> flat-pk 0.0) (fl> rtd-pk 0.0))
                                 (fl/ rtd-pk flat-pk)
                                 1.0))
                   (rtd-bg     z-bg-kept)
                   (ceil-bg    (fl* (exact->inexact (fx* (length rt.selected-leaves) stride))
                                    max-bg-w))
                   (admit?     (and rt.admitted?
                                    (ics-routing-drop-admissible?
                                      rt.routing-track drp-mass quarter-ulp-floor))))
              (make-ics-silicon-thermo-cert
                route amax amax-blk amax-kept?
                ret-mass drp-mass l1-bnd
                flat-pk rtd-pk gain rtd-bg ceil-bg admit?))))))))
