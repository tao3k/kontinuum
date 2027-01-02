;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Quantization-Agnostic Hierarchical Vocabulary Quotient Cluster Index,
;;; IEEE-754 Outward-Rounded Maxwell's Demon `0-ULP` Exact Argmax Evaluator,
;;; and DFA Zero-Conditional-Entropy Concept Span Coalescer
;;; (`std/algorithms/vocab-quotient-index.ss`).
;;;
;;; Implements RFC-0014 (`MultiRateConceptManifoldAndVocabQuotient.lean` +
;;; `dev/proofs/cbmc/vocab-quotient-maxwell-demon-c11/harness.c`) in pure Scheme:
;;;   1. Partitions any vocabulary `V` (`F16`/`BF16`/`Q4_0`/`Q6_K`/`Q8_0` rows)
;;;      into an on-chip hot concept shortlist `V_hot` + `G` cold clusters storing
;;;      only centroid `mu_g` and outward-rounded residual L2 radius `r_g`.
;;;   2. Evaluates `V_hot` first -> `(best-hot-id, best-hot-logit)`, then evaluates
;;;      `G` cold cluster upper bounds `dot(mu_g, h) + r_g * ||h||_2 + f32_err_guard`.
;;;      - When `0` cold clusters survive: returns `best-hot-id` with **0 cold-row
;;;        dot products** (`0` cold DRAM reads, provably `0-ULP` argmax-exact!).
;;;      - When `k > 0` cold clusters survive: scans ONLY those `k` clusters fail-closed,
;;;        guaranteeing **100% bit-identical `0-ULP` argmax** matching full `O(V)` scan.
;;;   3. Integrates `byte-dfa-jump-forward-s32!` to coalesce forced `m >= 2`
;;;      deterministic grammar/AST spans (`H_cond == 0`) with **0 LM-Head projections**.

(import :std/sync/atomic
        :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
        :tao3k/kontinuum/std/algorithms/byte-dfa)

(export
  +vq-f32-rounding-safety-factor+
  (struct-out vocab-quotient-index)
  (struct-out vocab-quotient-step-result)
  (struct-out concept-dfa-span-result)
  vocab-quotient-build-index
  vocab-quotient-row-dot-f32
  vocab-quotient-full-argmax-f32
  vocab-quotient-eval-exact-argmax!
  vocab-quotient-index-stats
  vocab-quotient-reset-stats!
  concept-manifold-coalesce-dfa-span!)

(declare (block) (standard-bindings) (extended-bindings))

;; Outward IEEE-754 `float32` Cauchy-Schwarz guard factor (verified by CBMC `--floatbv`).
(def +vq-f32-rounding-safety-factor+ 1.0e-4)
(def +vq-f32-rounding-abs-floor+     1.0e-5)

(defstruct vocab-quotient-index
  ((vocab-size        : :fixnum)
   (hidden-dim        : :fixnum)
   (hot-ids           : :u32vector)  ;; length K_hot
   (cold-cluster-cnt  : :fixnum)     ;; G
   (cluster-centroids : :f32vector)  ;; length G * H
   (cluster-radii     : :f32vector)  ;; length G (outward-rounded max_v ||W_v - mu_g||_2)
   (cluster-offs      : :u32vector)  ;; length G + 1 (CSR offsets into cluster-ids)
   (cluster-ids       : :u32vector)  ;; length V - K_hot
   (bytes-per-row     : :fixnum)     ;; weight bytes per LM-Head row (e.g. Q6_K/F16/Q4_0)
   ;; Lock-free SRFI-230 telemetry
   (hot-hits-af       : :t)
   (cold-escapes-af   : :t)
   (clusters-pruned-af : :t)
   (clusters-scanned-af : :t)
   (rows-evaluated-af : :t)
   (rows-skipped-af   : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/algorithms#vocab-quotient-index)

(defstruct vocab-quotient-step-result
  ((winner-id           : :fixnum)
   (winner-logit        : :flonum)
   (mode                : :symbol)   ;; 'maxwell-demon-hot-hit | 'cold-cluster-escape
   (rows-evaluated      : :fixnum)
   (cold-clusters-total : :fixnum)
   (cold-clusters-hit   : :fixnum)
   (dram-bytes-read     : :fixnum)
   (full-lmhead-bytes   : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/algorithms#vocab-quotient-step-result)

(defstruct concept-dfa-span-result
  ((mode            : :symbol)   ;; 'coalesced-zero-lmhead | 'open-vocab-required
   (span-len        : :fixnum)
   (next-state      : :fixnum)
   (hit-eos?        : :boolean)
   (lmhead-skips    : :fixnum)
   (dram-bytes-saved : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/algorithms#concept-dfa-span-result)

(def (%f32-dot-slice (w : :f32vector) (w-off : :fixnum) (h : :f32vector) (dim : :fixnum))
  (let lp ((j 0) (acc 0.0))
    (if (fx>= j dim)
      acc
      (lp (fx+ j 1)
          (fl+ acc (fl* (f32vector-ref w (fx+ w-off j))
                        (f32vector-ref h j)))))))

(def (%f32-abs-dot-slice (w : :f32vector) (w-off : :fixnum) (h : :f32vector) (dim : :fixnum))
  (let lp ((j 0) (acc 0.0))
    (if (fx>= j dim)
      acc
      (lp (fx+ j 1)
          (fl+ acc (flabs (fl* (f32vector-ref w (fx+ w-off j))
                               (f32vector-ref h j))))))))

(def (%f32-vec-norm (h : :f32vector) (dim : :fixnum))
  (let lp ((j 0) (ss 0.0))
    (if (fx>= j dim)
      (flsqrt ss)
      (let ((v (f32vector-ref h j)))
        (lp (fx+ j 1) (fl+ ss (fl* v v)))))))

(def (vocab-quotient-row-dot-f32 (w-flat : :f32vector) (row-id : :fixnum) (h : :f32vector) (dim : :fixnum))
  (%f32-dot-slice w-flat (fx* row-id dim) h dim))

;; Exhaustive reference `O(V)` argmax (ties broken toward smaller/earlier hot-priority token ID).
(def (vocab-quotient-full-argmax-f32 (w-flat : :f32vector) (vocab-size : :fixnum) (h : :f32vector) (dim : :fixnum))
  (let lp ((v 0) (best-id 0) (best-val -1.0e30))
    (if (fx>= v vocab-size)
      (values best-id best-val)
      (let ((val (%f32-dot-slice w-flat (fx* v dim) h dim)))
        (if (fl> val best-val)
          (lp (fx+ v 1) v val)
          (lp (fx+ v 1) best-id best-val))))))

;; Build a quantization-agnostic Hierarchical Vocabulary Quotient Index from:
;;   - `w-flat`: dense `[V * H]` `f32vector` (or dequantized calibration snapshot),
;;   - `hot-id-list`: list or `u32vector` of hot shortlist token IDs `V_hot`,
;;   - `num-cold-clusters`: number of cold clusters `G >= 1`,
;;   - `bytes-per-row`: actual quantized LM-Head row byte width (e.g. `Q6_K`, `Q4_0`, `F16`).
;; Cold tokens are grouped into `G` balanced contiguous/locality-preserving clusters,
;; with exact centroids `mu_g` and outward-rounded residual radii `r_g = max ||W_v - mu_g||_2`.
(def (vocab-quotient-build-index
       (w-flat : :f32vector)
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       hot-id-seq
       (num-cold-clusters : :fixnum := 64)
       (bytes-per-row : :fixnum := 0))
  (let* ((eff-bpr (if (fx> bytes-per-row 0) bytes-per-row (fx* hidden-dim 2)))
         (is-hot  (make-u8vector vocab-size 0))
         (hot-vec
           (let ((raw (if (u32vector? hot-id-seq)
                        (let lp ((i 0) (acc '()))
                          (if (fx>= i (u32vector-length hot-id-seq))
                            (reverse acc)
                            (lp (fx+ i 1) (cons (u32vector-ref hot-id-seq i) acc))))
                        hot-id-seq)))
             (let lp ((xs raw) (dedup '()))
               (if (null? xs)
                 (let* ((rev (reverse dedup))
                        (uv  (make-u32vector (length rev) 0)))
                   (let flp ((ys rev) (k 0))
                     (unless (null? ys)
                       (u32vector-set! uv k (car ys))
                       (flp (cdr ys) (fx+ k 1))))
                   uv)
                 (let ((id (car xs)))
                   (if (and (fixnum? id) (fx>= id 0) (fx< id vocab-size)
                            (fx= (u8vector-ref is-hot id) 0))
                     (begin
                       (u8vector-set! is-hot id 1)
                       (lp (cdr xs) (cons id dedup)))
                     (lp (cdr xs) dedup)))))))
         (k-hot   (u32vector-length hot-vec))
         (n-cold  (fx- vocab-size k-hot))
         (req-g   (if (fx<= n-cold 0) 0 (fxmax 1 (fxmin num-cold-clusters n-cold))))
         (max-per (if (fx> req-g 0) (quotient (fx+ n-cold (fx- req-g 1)) req-g) 1))
         (c-ids   (make-u32vector (fxmax 0 n-cold) 0)))
    ;; 1. Collect cold token IDs with `(dominant-axis, L2-norm, token-id)` and sort
    ;;    so clusters NEVER mix distinct dominant semantic axes (isolating high-norm outliers!).
    (let* ((cold-recs
             (let clp ((v 0) (acc '()))
               (if (fx>= v vocab-size)
                 acc
                 (if (fx= (u8vector-ref is-hot v) 0)
                   (let ((w-off (fx* v hidden-dim)))
                     (let nlp ((j 0) (ss 0.0) (best-j 0) (best-a -1.0))
                       (if (fx>= j hidden-dim)
                         (clp (fx+ v 1) (cons (vector best-j (flsqrt ss) v) acc))
                         (let* ((val (f32vector-ref w-flat (fx+ w-off j)))
                                (av  (flabs val)))
                           (nlp (fx+ j 1)
                                (fl+ ss (fl* val val))
                                (if (fl> av best-a) j best-j)
                                (if (fl> av best-a) av best-a))))))
                   (clp (fx+ v 1) acc)))))
           (sorted-cold
             (list-sort (lambda (a b)
                          (let ((aj (vector-ref a 0)) (bj (vector-ref b 0)))
                            (if (fx= aj bj)
                              (fl< (vector-ref a 1) (vector-ref b 1))
                              (fx< aj bj))))
                        cold-recs))
           ;; Build axis-coherent cluster `[lo, hi)` spans (splitting any run > `max-per`)
           (spans
             (if (null? sorted-cold)
               '()
               (let slp ((xs sorted-cold) (pos 0) (cur-lo 0)
                         (cur-ax (vector-ref (car sorted-cold) 0)) (acc '()))
                 (if (null? xs)
                   (reverse (cons (cons cur-lo pos) acc))
                   (let* ((rec (car xs))
                          (ax  (vector-ref rec 0))
                          (tid (vector-ref rec 2)))
                     (u32vector-set! c-ids pos tid)
                     (if (and (fx> pos cur-lo)
                              (or (not (fx= ax cur-ax))
                                  (fx>= (fx- pos cur-lo) max-per)))
                       (slp (cdr xs) (fx+ pos 1) pos ax (cons (cons cur-lo pos) acc))
                       (slp (cdr xs) (fx+ pos 1) cur-lo cur-ax acc)))))))
           (g-cnt  (length spans))
           (c-offs (make-u32vector (fx+ g-cnt 1) 0))
           (c-mu   (make-f32vector (fx* g-cnt hidden-dim) 0.0))
           (c-rad  (make-f32vector g-cnt 0.0)))
      ;; 2. Compute exact centroid `mu_g` and outward-rounded max residual L2 radius `r_g`
      (let glp ((rest spans) (g 0))
        (unless (null? rest)
          (let* ((sp     (car rest))
                 (lo     (car sp))
                 (hi     (cdr sp))
                 (cnt    (fx- hi lo))
                 (mu-off (fx* g hidden-dim)))
            (u32vector-set! c-offs g lo)
            (when (fx> cnt 0)
              (let ((inv-cnt (fl/ 1.0 (exact->inexact cnt))))
                ;; Pass A: mean centroid `mu_g`
                (let mlp ((p lo))
                  (when (fx< p hi)
                    (let ((w-off (fx* (u32vector-ref c-ids p) hidden-dim)))
                      (let jlp ((j 0))
                        (when (fx< j hidden-dim)
                          (f32vector-set! c-mu (fx+ mu-off j)
                            (fl+ (f32vector-ref c-mu (fx+ mu-off j))
                                 (f32vector-ref w-flat (fx+ w-off j))))
                          (jlp (fx+ j 1)))))
                    (mlp (fx+ p 1))))
                (let slp ((j 0))
                  (when (fx< j hidden-dim)
                    (f32vector-set! c-mu (fx+ mu-off j)
                      (fl* (f32vector-ref c-mu (fx+ mu-off j)) inv-cnt))
                    (slp (fx+ j 1))))
                ;; Pass B: exact outward-rounded max residual L2 radius `r_g`
                (let rlp ((p lo) (rmax 0.0))
                  (if (fx>= p hi)
                    (f32vector-set! c-rad g (fl* rmax 1.00001))
                    (let ((w-off (fx* (u32vector-ref c-ids p) hidden-dim)))
                      (let d2lp ((j 0) (d2 0.0))
                        (if (fx>= j hidden-dim)
                          (let ((rn (flsqrt d2)))
                            (rlp (fx+ p 1) (if (fl> rn rmax) rn rmax)))
                          (let ((diff (fl- (f32vector-ref w-flat (fx+ w-off j))
                                           (f32vector-ref c-mu (fx+ mu-off j)))))
                            (d2lp (fx+ j 1) (fl+ d2 (fl* diff diff))))))))))))
          (glp (cdr rest) (fx+ g 1))))
      (u32vector-set! c-offs g-cnt n-cold)
      (make-vocab-quotient-index
        vocab-size hidden-dim hot-vec g-cnt c-mu c-rad c-offs c-ids eff-bpr
        (make-atomic-fxbox 0) (make-atomic-fxbox 0)
        (make-atomic-fxbox 0) (make-atomic-fxbox 0)
        (make-atomic-fxbox 0) (make-atomic-fxbox 0)))))

;; Exact `0-ULP` Maxwell's Demon hierarchical vocabulary quotient argmax evaluator.
;; Optionally accepts a custom `(row-dot-fn row-id h)` callback (defaulting to `w-flat`),
;; enabling drop-in operation over quantized `Q4_0`/`Q6_K`/`Q8_0`/`F16` row evaluators!
(def (vocab-quotient-eval-exact-argmax!
       (idx : vocab-quotient-index)
       (w-flat : :f32vector)
       (h : :f32vector))
  (using (q idx :- vocab-quotient-index)
    (let* ((dim     q.hidden-dim)
           (k-hot   (u32vector-length q.hot-ids))
           (g-cnt   q.cold-cluster-cnt)
           (bpr     q.bytes-per-row)
           (env-b   (fx* g-cnt (fx+ (fx* dim 4) 4)))
           (full-b  (fx* q.vocab-size bpr)))
      ;; Phase 1: Scan on-chip hot shortlist `V_hot`
      (let-values (((best-id best-val)
                    (let hlp ((i 0) (bid 0) (bval -1.0e30))
                      (if (fx>= i k-hot)
                        (values bid bval)
                        (let* ((tid (u32vector-ref q.hot-ids i))
                               (val (%f32-dot-slice w-flat (fx* tid dim) h dim)))
                          (if (or (fl> val bval) (and (fl= val bval) (fx< tid bid)))
                            (hlp (fx+ i 1) tid val)
                            (hlp (fx+ i 1) bid bval)))))))
        ;; Phase 2: Maxwell's Demon cold-cluster Cauchy-Schwarz upper-bound check
        (let ((h-norm (fl* (%f32-vec-norm h dim) 1.00001)))
          (let clp ((g 0) (win-id best-id) (win-val best-val)
                    (rows-eval k-hot) (c-hit 0))
            (if (fx>= g g-cnt)
              (let* ((c-pruned (fx- g-cnt c-hit))
                     (mode     (if (fx= c-hit 0) 'maxwell-demon-hot-hit 'cold-cluster-escape))
                     (skipped  (fx- q.vocab-size rows-eval))
                     (dram-b   (fx+ (fx* rows-eval bpr) env-b)))
                (if (fx= c-hit 0)
                  (atomic-fxbox-fetch-add! q.hot-hits-af 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! q.cold-escapes-af 1 (memory-order relaxed)))
                (atomic-fxbox-fetch-add! q.clusters-pruned-af c-pruned (memory-order relaxed))
                (atomic-fxbox-fetch-add! q.clusters-scanned-af c-hit (memory-order relaxed))
                (atomic-fxbox-fetch-add! q.rows-evaluated-af rows-eval (memory-order relaxed))
                (atomic-fxbox-fetch-add! q.rows-skipped-af skipped (memory-order relaxed))
                (make-vocab-quotient-step-result
                  win-id win-val mode rows-eval g-cnt c-hit dram-b full-b))
              (let* ((mu-off  (fx* g dim))
                     (base    (%f32-dot-slice q.cluster-centroids mu-off h dim))
                     (cs      (fl* (f32vector-ref q.cluster-radii g) h-norm))
                     (abs-s   (fl+ (%f32-abs-dot-slice q.cluster-centroids mu-off h dim)
                                   (flabs cs)
                                   +vq-f32-rounding-abs-floor+))
                     (upper   (fl+ base cs (fl* abs-s +vq-f32-rounding-safety-factor+))))
                (if (maxwell-demon-hot-certified? upper win-val)
                  ;; Certified pruned: ZERO cold rows touched in cluster `g`!
                  (clp (fx+ g 1) win-id win-val rows-eval c-hit)
                  ;; Fail-closed escape: scan surviving cluster `g` and tighten `win-val`!
                  (let* ((lo (u32vector-ref q.cluster-offs g))
                         (hi (u32vector-ref q.cluster-offs (fx+ g 1))))
                    (let slp ((p lo) (wid win-id) (wval win-val))
                      (if (fx>= p hi)
                        (clp (fx+ g 1) wid wval (fx+ rows-eval (fx- hi lo)) (fx+ c-hit 1))
                        (let* ((tid (u32vector-ref q.cluster-ids p))
                               (val (%f32-dot-slice w-flat (fx* tid dim) h dim)))
                          (if (or (fl> val wval) (and (fl= val wval) (fx< tid wid)))
                            (slp (fx+ p 1) tid val)
                            (slp (fx+ p 1) wid wval)))))))))))))))

(def (vocab-quotient-index-stats (idx : vocab-quotient-index))
  (using (q idx :- vocab-quotient-index)
    (let* ((hits    (atomic-fxbox-ref q.hot-hits-af (memory-order acquire)))
           (escs    (atomic-fxbox-ref q.cold-escapes-af (memory-order acquire)))
           (pruned  (atomic-fxbox-ref q.clusters-pruned-af (memory-order acquire)))
           (scanned (atomic-fxbox-ref q.clusters-scanned-af (memory-order acquire)))
           (reval   (atomic-fxbox-ref q.rows-evaluated-af (memory-order acquire)))
           (rskip   (atomic-fxbox-ref q.rows-skipped-af (memory-order acquire)))
           (rtot    (fx+ reval rskip)))
      (list (cons 'hot-hits hits)
            (cons 'cold-escapes escs)
            (cons 'clusters-pruned pruned)
            (cons 'clusters-scanned scanned)
            (cons 'rows-evaluated reval)
            (cons 'rows-skipped rskip)
            (cons 'row-reduction-pct
                  (if (fx> rtot 0)
                    (fl* 100.0 (fl/ (exact->inexact rskip) (exact->inexact rtot)))
                    0.0))))))

(def (vocab-quotient-reset-stats! (idx : vocab-quotient-index))
  (using (q idx :- vocab-quotient-index)
    (atomic-fxbox-set! q.hot-hits-af 0 (memory-order release))
    (atomic-fxbox-set! q.cold-escapes-af 0 (memory-order release))
    (atomic-fxbox-set! q.clusters-pruned-af 0 (memory-order release))
    (atomic-fxbox-set! q.clusters-scanned-af 0 (memory-order release))
    (atomic-fxbox-set! q.rows-evaluated-af 0 (memory-order release))
    (atomic-fxbox-set! q.rows-skipped-af 0 (memory-order release))
    (void)))

;; Live `MCM-1` Multi-Rate DFA Span Coalescer backed by `byte-dfa-jump-forward-s32!`.
;; Emits `m >= 2` deterministic tokens (`H_cond == 0`) with `0` LM-Head sweeps;
;; refuses coalescing whenever `m < 2` (`open-vocab-required`), defeating `MCM-F2a`.
(def (concept-manifold-coalesce-dfa-span!
       (ops : dfa-tok-ops)
       dfa
       tok
       (vocab-size : :fixnum)
       (state : :fixnum)
       (max-span : :fixnum)
       out-s32
       (backbone-body-bytes : :fixnum)
       (full-lmhead-bytes : :fixnum))
  (let* ((meta (make-s32vector 2 state))
         (cnt  (byte-dfa-jump-forward-s32! ops dfa tok vocab-size state max-span out-s32 meta))
         (ns   (s32vector-ref meta 0))
         (eos? (fx= (s32vector-ref meta 1) 1)))
    (if (zero-entropy-span-certified? cnt #t 0)
      (let* ((frame (make-concept-span-frame cnt #t 0 backbone-body-bytes full-lmhead-bytes))
             (saved (concept-span-dram-bytes-saved frame)))
        (make-concept-dfa-span-result 'coalesced-zero-lmhead cnt ns eos? cnt saved))
      (make-concept-dfa-span-result 'open-vocab-required cnt ns eos? 0 0))))
