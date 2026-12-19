;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/selective-fallback-gate
;;;
;;; Wave D18A: Per-Layer Selective `strict_fs` Exact `0-ULP` Fallback Gate,
;;; Zero-Waste Budget Recycling, and Single-CB GPU Top-M Sentinel Contract
;;;   (Formally verified in `PerLayerStrictFallbackSafety.lean`,
;;;    Theorems 1-6 & `[RED-NEG 116..120]`):
;;;   - `ics-plan-selective-fallback-with-recycling`: runs iterative Cross-Layer
;;;     Water-Filling + per-layer `est-l1 <= tau-l1` verification. Any layer
;;;     violating `tau-l1` selectively falls back to exact `0-ULP` (`effective-l1 = 0`),
;;;     recycling its freed sparse slots into the remaining sparse layers
;;;     (`Theorem 3`, `[RED-NEG 117]`) and terminating strictly within `<= L`
;;;     rounds (`Theorem 4`, `[RED-NEG 118]`) without collapsing compliant
;;;     sibling sparse layers (`Theorem 2`, `[RED-NEG 116]`).
;;;   - `ics-gpu-topm-sentinel-kept-cnt`: exact fail-closed Wave D18B Metal 3
;;;     sentinel (`0` => exact `0-ULP` Super32 Maxwell annihilation; `1..nBlocks`
;;;     => direct Top-M sparse loop over `kept_blks`, `Theorem 5`, `[RED-NEG 119]`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO top-level mutable globals.

(import :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        "../../ics-types.ss"
        "pyramidal-index.ss"
        "thermodynamic-router.ss"
        "cross-layer-allocator.ss")

(export
  +ics-layer-mode-sparse-top-m+
  +ics-layer-mode-exact-zero-ulp+
  (struct-out ics-selective-fallback-plan)
  (struct-out ics-selective-fallback-audit)
  ics-gpu-topm-sentinel-kept-cnt
  ics-layer-est-l1-from-scores
  ics-plan-selective-fallback-with-recycling
  ics-eval-selective-fallback-over-snapshots)

(def +ics-layer-mode-sparse-top-m+   'sparse-top-m)
(def +ics-layer-mode-exact-zero-ulp+ 'exact-zero-ulp-fallback)

;; Per-Layer Selective Fallback + Zero-Waste Budget Recycling Plan Receipt.
(defstruct ics-selective-fallback-plan
  ((admitted?             : :boolean)
   (routing-track         : :symbol)
   (tau-l1                : :flonum)
   (total-sparse-budget   : :fixnum)
   (rounds-used           : :fixnum)
   (n-layers              : :fixnum)
   (sparse-layer-count    : :fixnum)
   (fallback-layer-count  : :fixnum)
   (layer-modes           : :list)   ;; list of `'sparse-top-m` / `'exact-zero-ulp-fallback`
   (layer-budgets         : :list)   ;; recycled `M_l'` for sparse layers, `cap_l` for fallback
   (layer-effective-l1    : :list)   ;; `<= tau-l1` for sparse layers, `0.0` for fallback
   (gpu-kept-sentinels    : :list)   ;; `0` for exact `0-ULP`, `M_l'` for sparse layers
   (effective-blocks-read : :fixnum)
   (total-blocks          : :fixnum)
   (kv-read-reduction     : :flonum)
   (reason                : :symbol))
  transparent: #t
  final: #t)

;; Live multi-layer Stage-2 certification summary with selective `0-ULP` fallback.
(defstruct ics-selective-fallback-audit
  ((label                 : :symbol)
   (tau-l1                : :flonum)
   (audited-layers        : :fixnum)
   (sparse-layers         : :fixnum)
   (fallback-layers       : :fixnum)
   (rounds-used           : :fixnum)
   (total-blocks          : :fixnum)
   (effective-blocks-read : :fixnum)
   (kv-read-reduction     : :flonum)
   (gqa-all-heads-amax    : :fixnum)
   (gqa-total-heads       : :fixnum)
   (gqa-mean-ret          : :flonum)
   (gqa-worst-ret         : :flonum)
   (gqa-mean-l1           : :flonum)
   (gqa-max-l1            : :flonum)
   (layer-modes           : :list)
   (layer-budgets         : :list))
  transparent: #t
  final: #t)

;; Theorem 5 & `[RED-NEG 119]`: exact fail-closed Wave D18B GPU sentinel resolver.
;;   - `0`           => GPU kernel executes exact `0-ULP` Super32 Maxwell annihilation.
;;   - `1..n-blocks` => GPU kernel loops ONLY over `kept_blks[0 .. kept-cnt - 1]`.
(def (ics-gpu-topm-sentinel-kept-cnt
       (routing-track : :symbol)
       (layer-mode : :symbol)
       (m-alloc : :fixnum)
       (n-blocks : :fixnum)) => :fixnum
  (if (and (eq? routing-track +ics-routing-star-causal-routed-top-m+)
           (eq? layer-mode +ics-layer-mode-sparse-top-m+)
           (fx>= m-alloc 1)
           (fx<= m-alloc n-blocks))
    m-alloc
    0))

;; Convert one layer's score vector into normalized probabilities `[0, 1]` summing to `1.0`.
(def (%scores->unit-probs (scores : :f64vector) (scores-are-probs? : :boolean)) => :f64vector
  (let* ((n0 (f64vector-length scores))
         (ws (make-f64vector n0 0.0))
         (z  0.0))
    (when (fx> n0 0)
      (if scores-are-probs?
        (do ((b 0 (fx+ b 1))) ((fx>= b n0))
          (let ((w (flmax 0.0 (f64vector-ref scores b))))
            (f64vector-set! ws b w)
            (set! z (fl+ z w))))
        (let ((rmax -1e30))
          (do ((b 0 (fx+ b 1))) ((fx>= b n0))
            (let ((s (f64vector-ref scores b)))
              (when (fl> s rmax) (set! rmax s))))
          (do ((b 0 (fx+ b 1))) ((fx>= b n0))
            (let ((w (flexp (fl- (f64vector-ref scores b) rmax))))
              (f64vector-set! ws b w)
              (set! z (fl+ z w))))))
      (let ((inv-z (if (fl> z 0.0) (fl/ 1.0 z) 0.0)))
        (do ((b 0 (fx+ b 1))) ((fx>= b n0))
          (f64vector-set! ws b (fl* (f64vector-ref ws b) inv-z)))))
    ws))

;; Compute `(values est-retained-mass est-l1)` for selecting `top-m` blocks
;; (pinned anchors + top remaining by Stage-1 proxy weight) from `scores`.
(def (ics-layer-est-l1-from-scores
       (scores : :f64vector)
       (top-m : :fixnum)
       scores-are-probs?: (scores-are-probs? #t)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)
       causal-blocks: (causal-blocks '()))
  (let ((n0 (f64vector-length scores)))
    (cond
      ((fx<= n0 0) (values 1.0 0.0))
      ((fx>= top-m n0) (values 1.0 0.0))
      ((fx<= top-m 0) (values 0.0 2.0))
      (else
       (let* ((ps   (%scores->unit-probs scores scores-are-probs?))
              (pins (ics-project-causal-span-blocks
                      n0 top-m
                      pin-sink?: pin-sink?
                      pin-recent?: pin-recent?
                      causal-blocks: causal-blocks))
              (pin-ht (make-hash-table))
              (ret    0.0))
         (for-each
           (lambda (b)
             (hash-put! pin-ht b #t)
             (set! ret (fl+ ret (f64vector-ref ps b))))
           pins)
         (let* ((rem (let loop ((b 0) (acc '()))
                       (if (fx>= b n0)
                         acc
                         (loop (fx+ b 1)
                               (if (hash-get pin-ht b)
                                 acc
                                 (cons (f64vector-ref ps b) acc))))))
                (sorted (c4-stable-sort rem (lambda (a b) (fl> a b))))
                (need   (fxmax 0 (fx- top-m (length pins)))))
           (let take-lp ((xs sorted) (k need))
             (when (and (pair? xs) (fx> k 0))
               (set! ret (fl+ ret (car xs)))
               (take-lp (cdr xs) (fx- k 1))))
           (let* ((clamped (flmax 0.0 (flmin 1.0 ret)))
                  (est-l1  (fl* 2.0 (fl- 1.0 clamped))))
             (values clamped est-l1))))))))

;; Theorems 2, 3, 4, 5 & `[RED-NEG 116..119]`:
;; Iterative Cross-Layer Water-Filling + Per-Layer Selective `strict_fs` Exact
;; `0-ULP` Fallback + Zero-Waste Budget Recycling.
;; Terminates strictly within `<= L` rounds (zero livelock), guarantees
;; `effective-l1 <= tau-l1` on EVERY layer (0.0 on fallback layers), never
;; collapses compliant sibling sparse layers, and recycles freed slots into
;; remaining sparse layers!
(def (ics-plan-selective-fallback-with-recycling
       (layer-score-vecs : :list)
       (total-budget : :fixnum)
       tau-l1: (tau-l1 0.85)
       m-min: (m-min 2)
       routing-track: (routing-track +ics-routing-star-causal-routed-top-m+)
       scores-are-probs?: (scores-are-probs? #t)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)
       causal-blocks: (causal-blocks '())
       recycle-budget?: (recycle-budget? #t)) => ics-selective-fallback-plan
  (let* ((nl   (length layer-score-vecs))
         (caps (map f64vector-length layer-score-vecs))
         (tot-blks (apply fx+ caps)))
    (cond
      ((fx<= nl 0)
       (make-ics-selective-fallback-plan
         #f routing-track tau-l1 total-budget 0 0 0 0 '() '() '() '() 0 0 1.0 'empty-layers))
      ((not (eq? routing-track +ics-routing-star-causal-routed-top-m+))
       ;; Fail-closed strict track (`[RED-NEG 119]`): ALL layers exact `0-ULP` (`sentinel = 0`).
       (make-ics-selective-fallback-plan
         #t routing-track tau-l1 total-budget 0 nl 0 nl
         (map (lambda (_) +ics-layer-mode-exact-zero-ulp+) caps)
         caps
         (map (lambda (_) 0.0) caps)
         (map (lambda (_) 0) caps)
         tot-blks tot-blks 1.0 'strict-track-all-zero-ulp))
      (else
       (let* ((score-vec (list->vector layer-score-vecs))
              (cap-vec   (list->vector caps))
              (fb-vec    (make-vector nl #f))
              (bgt-vec   (make-vector nl 0))
              (l1-vec    (make-vector nl 0.0)))
         (let round-lp ((round 1) (budget-pool total-budget))
           (let ((active-idxs
                   (let lp ((i (fx- nl 1)) (acc '()))
                     (if (fx< i 0)
                       acc
                       (lp (fx- i 1) (if (vector-ref fb-vec i) acc (cons i acc)))))))
             (if (null? active-idxs)
               ;; All layers fell back to exact `0-ULP`.
               (let* ((modes (make-list nl +ics-layer-mode-exact-zero-ulp+))
                      (l1s   (make-list nl 0.0))
                      (sents (make-list nl 0)))
                 (make-ics-selective-fallback-plan
                   #t routing-track tau-l1 total-budget (fx- round 1) nl 0 nl
                   modes caps l1s sents tot-blks tot-blks 1.0 'all-layers-exact-fallback))
               (let* ((act-scores (map (lambda (i) (vector-ref score-vec i)) active-idxs))
                      (act-caps   (map (lambda (i) (vector-ref cap-vec i)) active-idxs))
                      (act-cap-sum (apply fx+ act-caps))
                      (act-min-sum (apply fx+ (map (lambda (c) (fxmin (fxmax 1 m-min) c)) act-caps)))
                      (eff-bgt    (fxmax act-min-sum (fxmin budget-pool act-cap-sum)))
                      (wf         (ics-allocate-cross-layer-waterfilling
                                    act-scores eff-bgt
                                    m-min: m-min
                                    routing-track: routing-track
                                    pin-sink?: pin-sink?
                                    pin-recent?: pin-recent?
                                    causal-blocks: causal-blocks
                                    scores-are-probs?: scores-are-probs?))
                      (wf-bgts    (ics-cross-layer-allocation-layer-budgets wf))
                      (worst-idx  -1)
                      (worst-l1   -1.0)
                      (worst-ml   0)
                      (newly-fb   0)
                      (freed-sum  0))
                 ;; Evaluate per-layer `est-l1 <= tau-l1` gate (`Theorem 2`).
                 ;; When `recycle-budget?` is `#t`, fall back ONLY the single worst
                 ;; violating layer per round so its recycled slots can rescue borderline
                 ;; sibling layers in the next Water-Filling pass (`Theorem 3 & 4`).
                 (for-each
                   (lambda (idx m-l)
                     (let-values (((_ret est-l1)
                                   (ics-layer-est-l1-from-scores
                                     (vector-ref score-vec idx) m-l
                                     scores-are-probs?: scores-are-probs?
                                     pin-sink?: pin-sink?
                                     pin-recent?: pin-recent?
                                     causal-blocks: causal-blocks)))
                       (vector-set! bgt-vec idx m-l)
                       (vector-set! l1-vec idx est-l1)
                       (when (fl> est-l1 tau-l1)
                         (if recycle-budget?
                           (when (fl> est-l1 worst-l1)
                             (set! worst-idx idx)
                             (set! worst-l1 est-l1)
                             (set! worst-ml m-l))
                           (begin
                             (vector-set! fb-vec idx #t)
                             (vector-set! bgt-vec idx (vector-ref cap-vec idx))
                             (vector-set! l1-vec idx 0.0)
                             (set! newly-fb (fx+ newly-fb 1))
                             (set! freed-sum (fx+ freed-sum m-l)))))))
                   active-idxs wf-bgts)
                 (when (and recycle-budget? (fx>= worst-idx 0))
                   (vector-set! fb-vec worst-idx #t)
                   (vector-set! bgt-vec worst-idx (vector-ref cap-vec worst-idx))
                   (vector-set! l1-vec worst-idx 0.0)
                   (set! newly-fb 1)
                   (set! freed-sum worst-ml))
                 (if (and (fx> newly-fb 0) (fx<= round nl))
                   ;; Zero-Waste Budget Recycling (`Theorem 3`): when `recycle-budget?` is `#t`,
                   ;; keep `budget-pool` intact so freed slots automatically redistribute into
                   ;; the remaining active sparse layers! When `#f`, subtract `freed-sum`.
                   (round-lp (fx+ round 1)
                             (if recycle-budget? budget-pool (fxmax 0 (fx- budget-pool freed-sum))))
                   ;; Converged (`Theorem 4`: `round <= nl`)! Build final plan & GPU sentinels.
                   (let* ((modes (let lp ((i (fx- nl 1)) (acc '()))
                                   (if (fx< i 0) acc
                                       (lp (fx- i 1)
                                           (cons (if (vector-ref fb-vec i)
                                                   +ics-layer-mode-exact-zero-ulp+
                                                   +ics-layer-mode-sparse-top-m+)
                                                 acc)))))
                          (bgts  (vector->list bgt-vec))
                          (l1s   (vector->list l1-vec))
                          (sents (map (lambda (m b c)
                                        (ics-gpu-topm-sentinel-kept-cnt routing-track m b c))
                                      modes bgts caps))
                          (eff-read (apply fx+ bgts))
                          (fb-cnt   (let lp ((ms modes) (k 0))
                                      (if (null? ms) k
                                          (lp (cdr ms) (if (eq? (car ms) +ics-layer-mode-exact-zero-ulp+)
                                                         (fx+ k 1) k)))))
                          (sp-cnt   (fx- nl fb-cnt))
                          (red      (if (fx> eff-read 0)
                                      (fl/ (exact->inexact tot-blks) (exact->inexact eff-read))
                                      1.0)))
                     (make-ics-selective-fallback-plan
                       #t routing-track tau-l1 total-budget round nl sp-cnt fb-cnt
                       modes bgts l1s sents eff-read tot-blks red
                       (if (fx= fb-cnt 0)
                         'all-layers-sparse-compliant
                         'selective-per-layer-fallback-converged)))))))))))))

;; Live single-snapshot Stage-2 GQA evaluator for Selective Per-Layer `strict_fs`
;; Fallback + Zero-Waste Budget Recycling over `(vector idx keys q0 scale qgrp)` snaps.
(def (ics-eval-selective-fallback-over-snapshots
       (label : :symbol)
       (snaps : :list)
       (total-budget : :fixnum)
       tau-l1: (tau-l1 0.85)
       m-min: (m-min 2)
       score-mode: (score-mode +ics-stage-one-score-hybrid-ucb+)
       ucb-beta: (ucb-beta 0.15)
       gqa-agg-mode: (gqa-agg-mode +ics-gqa-agg-prob-sum+)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)
       recycle-budget?: (recycle-budget? #t)) => ics-selective-fallback-audit
  (let* ((nl     (length snaps))
         (prob?  (not (eq? gqa-agg-mode +ics-gqa-agg-raw-max+)))
         (svs    (map (lambda (sn)
                        (ics-gqa-group-shift-invariant-leaf-scores
                          (vector-ref sn 0) (vector-ref sn 4) (vector-ref sn 3)
                          agg-mode: gqa-agg-mode score-mode: score-mode ucb-beta: ucb-beta))
                      snaps))
         (plan   (ics-plan-selective-fallback-with-recycling
                   svs total-budget
                   tau-l1: tau-l1 m-min: m-min
                   scores-are-probs?: prob?
                   pin-sink?: pin-sink? pin-recent?: pin-recent?
                   recycle-budget?: recycle-budget?))
         (modes  (ics-selective-fallback-plan-layer-modes plan))
         (bgts   (ics-selective-fallback-plan-layer-budgets plan))
         (ga-amax 0) (ga-tot 0) (ga-sret 0.0) (ga-wret 1.0) (ga-sl1 0.0) (ga-ml1 0.0))
    (for-each
      (lambda (sn scv md ml)
        (let* ((idx  (vector-ref sn 0))
               (keys (vector-ref sn 1))
               (sc   (vector-ref sn 3))
               (qgrp (vector-ref sn 4))
               (g    (length qgrp)))
          (set! ga-tot (fx+ ga-tot g))
          (if (eq? md +ics-layer-mode-exact-zero-ulp+)
            ;; Exact `0-ULP` fallback layer: 100% Argmax, 1.0 retained mass, 0.0 L1 error!
            (begin
              (set! ga-amax (fx+ ga-amax g))
              (set! ga-sret (fl+ ga-sret 1.0)))
            (let* ((rt (ics-pyramidal-stage-one-route-gqa
                         idx qgrp sc ml
                         score-mode: score-mode ucb-beta: ucb-beta
                         gqa-agg-mode: gqa-agg-mode
                         pin-sink?: pin-sink? pin-recent?: pin-recent?
                         precomputed-scores: scv))
                   (gc (ics-certify-gqa-group-thermodynamic-route idx keys qgrp sc rt))
                   (mr (ics-gqa-group-thermo-cert-mean-retained-mass gc))
                   (wr (ics-gqa-group-thermo-cert-worst-retained-mass gc))
                   (ml1 (ics-gqa-group-thermo-cert-mean-l1-error-bound gc)))
              (set! ga-amax (fx+ ga-amax (ics-gqa-group-thermo-cert-heads-amax-count gc)))
              (set! ga-sret (fl+ ga-sret mr))
              (when (fl< wr ga-wret) (set! ga-wret wr))
              (set! ga-sl1 (fl+ ga-sl1 ml1))
              (when (fl> ml1 ga-ml1) (set! ga-ml1 ml1))))))
      snaps svs modes bgts)
    (let ((inv (if (fx> nl 0) (fl/ 1.0 (exact->inexact nl)) 0.0)))
      (make-ics-selective-fallback-audit
        label tau-l1 nl
        (ics-selective-fallback-plan-sparse-layer-count plan)
        (ics-selective-fallback-plan-fallback-layer-count plan)
        (ics-selective-fallback-plan-rounds-used plan)
        (ics-selective-fallback-plan-total-blocks plan)
        (ics-selective-fallback-plan-effective-blocks-read plan)
        (ics-selective-fallback-plan-kv-read-reduction plan)
        ga-amax ga-tot
        (fl* ga-sret inv) (if (fx> nl 0) ga-wret 0.0)
        (fl* ga-sl1 inv) ga-ml1
        modes bgts))))
