;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Columnar Exact Outward-Rounded FP16 Interval Upper-Bound Pruner
;;; (`std/algorithms/interval-pruner.ss`).
;;;
;;; Formal Feature Name:        'interval-pruner
;;; Formal Implementation Name: 'outward-rounded-fp16-super32-interval-pruner
;;;
;;; Guarantees 0 false negatives via directed outward rounding `[K_min, K_max]`
;;; from `StratifiedQuantCodec.`, caching exact decoded `f32vector` bounds on
;;; build so hot pruning scans execute purely with unboxed Gambit flonum ops.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        "stratified-quant.ss")

(export
  (struct-out interval-pruner-slab)
  interval-block-eligible?
  interval-block-prunable?
  interval-pruner-create
  interval-pruner-close!
  interval-pruner-build-block!
  interval-pruner-prune!
  margin-safe-attention-certify
  IntervalBoundPruner.)

(defstruct interval-pruner-slab
  ((capacity-blocks : :fixnum)
   (head-dim        : :fixnum)
   (k-min-fp16      : :u16vector)
   (k-max-fp16      : :u16vector)
   (k-min-f32       : :f32vector)
   (k-max-f32       : :f32vector)
   (block-domain    : :u32vector)
   (block-seq-ver   : :u32vector)
   (closed-box      : :t))
  transparent: #t
  final: #t)

;; Fail-closed block eligibility: non-zero tenant equality AND clean 2-bit seqlock/DRed.
(def (interval-block-eligible? (block-domain : :fixnum)
                               (wave-domain : :fixnum)
                               (seq-ver : :fixnum)) => :boolean
  (and (fx> wave-domain 0)
       (fx= block-domain wave-domain)
       (fx= (fxand seq-ver 3) 0)))

;; Unconditional sink/local retention; prunable iff strict upper bound < threshold.
(def (interval-block-prunable? (blk-idx : :fixnum)
                               (n-blocks : :fixnum)
                               (n-sink : :fixnum)
                               (n-local : :fixnum)
                               (ub-milli : :fixnum)
                               (thresh-milli : :fixnum)) => :boolean
  (and (fx>= blk-idx n-sink)
       (fx< (fx+ blk-idx n-local) n-blocks)
       (fx< ub-milli thresh-milli)))

(def (interval-pruner-create (capacity-blocks : :fixnum) (head-dim : :fixnum))
  (if (or (fx<= capacity-blocks 0) (fx<= head-dim 0) (not (fx= (fxmodulo head-dim 8) 0)))
    #f
    (let ((box-elems (fx* capacity-blocks head-dim)))
      (make-interval-pruner-slab
       capacity-blocks
       head-dim
       (make-u16vector box-elems 0)
       (make-u16vector box-elems 0)
       (make-f32vector box-elems 0.0)
       (make-f32vector box-elems 0.0)
       (make-u32vector capacity-blocks 0)
       (make-u32vector capacity-blocks 0)
       (make-atomic-fxbox 0)))))

(def (interval-pruner-close! (slab : interval-pruner-slab))
  (atomic-fxbox-swap! (interval-pruner-slab-closed-box slab) 1 (memory-order acquire-release))
  (void))

;; Build one columnar outward-rounded FP16 [K_min, K_max] bounding box for `block-idx`.
;; Returns 1 on success, 0 on fail-closed validation error.
(def (interval-pruner-build-block! (slab : interval-pruner-slab)
                                   (block-idx : :fixnum)
                                   (keys-f32 : :f32vector)
                                   (n-tokens : :fixnum)
                                   (weaver-domain-tag : :fixnum)
                                   (seq-ver : :fixnum)) => :fixnum
  (let ((cap (interval-pruner-slab-capacity-blocks slab))
        (d   (interval-pruner-slab-head-dim slab)))
    (if (or (not (fx= (atomic-fxbox-ref (interval-pruner-slab-closed-box slab) (memory-order acquire)) 0))
            (fx< block-idx 0)
            (fx>= block-idx cap)
            (fx<= n-tokens 0)
            (fx< (f32vector-length keys-f32) (fx* n-tokens d))
            ;; Fail closed if any key element is NaN or +/-Inf (prevents silent NaN drop)
            (let ((total (fx* n-tokens d)))
              (let chk ((i 0))
                (cond
                  ((fx>= i total) #f)
                  ((not (flfinite? (f32vector-ref keys-f32 i))) #t)
                  (else (chk (fx+ i 1)))))))
      0
      (let ((kmin-u16 (interval-pruner-slab-k-min-fp16 slab))
            (kmax-u16 (interval-pruner-slab-k-max-fp16 slab))
            (kmin-f32 (interval-pruner-slab-k-min-f32 slab))
            (kmax-f32 (interval-pruner-slab-k-max-f32 slab))
            (base     (fx* block-idx d)))
        ;; Initialize per-dim min/max from token 0 directly into block slice
        (let lp0 ((j 0))
          (when (fx< j d)
            (let ((v (f32vector-ref keys-f32 j)))
              (f32vector-set! kmin-f32 (fx+ base j) v)
              (f32vector-set! kmax-f32 (fx+ base j) v))
            (lp0 (fx+ j 1))))
        ;; Reduce across tokens 1 .. n-tokens - 1
        (let lp-t ((t 1))
          (when (fx< t n-tokens)
            (let ((row (fx* t d)))
              (let lp-j ((j 0))
                (when (fx< j d)
                  (let* ((v   (f32vector-ref keys-f32 (fx+ row j)))
                         (idx (fx+ base j)))
                    (when (fl< v (f32vector-ref kmin-f32 idx))
                      (f32vector-set! kmin-f32 idx v))
                    (when (fl> v (f32vector-ref kmax-f32 idx))
                      (f32vector-set! kmax-f32 idx v)))
                  (lp-j (fx+ j 1)))))
            (lp-t (fx+ t 1))))
        ;; Outward-round to exact binary16 and cache decoded f32 bounds (0-ULP match)
        (let lp-r ((j 0))
          (when (fx< j d)
            (let* ((idx (fx+ base j))
                   (hlo (f32->f16-down (f32vector-ref kmin-f32 idx)))
                   (hhi (f32->f16-up   (f32vector-ref kmax-f32 idx))))
              (u16vector-set! kmin-u16 idx hlo)
              (u16vector-set! kmax-u16 idx hhi)
              (f32vector-set! kmin-f32 idx (f16->f32 hlo))
              (f32vector-set! kmax-f32 idx (f16->f32 hhi)))
            (lp-r (fx+ j 1))))
        (u32vector-set! (interval-pruner-slab-block-domain slab) block-idx weaver-domain-tag)
        (u32vector-set! (interval-pruner-slab-block-seq-ver slab) block-idx seq-ver)
        1))))

;; Compute exact interval upper bound `sum_j max(q_j * lo_j, q_j * hi_j) + 1e-5 * sum_j |max(...)|`.
(def (%block-upper-bound (q : :f32vector) (kmin : :f32vector) (kmax : :f32vector)
                         (base : :fixnum) (d : :fixnum)) => :flonum
  (let lp ((j 0) (sum 0.0) (abs-sum 0.0))
    (if (fx>= j d)
      (fl+ sum (fl* 1e-5 abs-sum))
      (let* ((qj  (f32vector-ref q j))
             (idx (fx+ base j))
             (p0  (fl* qj (f32vector-ref kmin idx)))
             (p1  (fl* qj (f32vector-ref kmax idx)))
             (mx  (if (fl>= p0 p1) p0 p1)))
        (lp (fx+ j 1) (fl+ sum mx) (fl+ abs-sum (flabs mx)))))))

;; Prune `0 .. n-blocks - 1` writing surviving block indices to `out-kept-u32`
;; and 5 summary counters `[scanned, eligible, kept, pruned, sink-or-local]` to `out-stats-u32`.
;; Returns 1 on success, 0 on fail-closed validation error.
(def (interval-pruner-prune! (slab : interval-pruner-slab)
                             (query-f32 : :f32vector)
                             (n-blocks : :fixnum)
                             (req-weaver-domain : :fixnum)
                             (n-sink-blocks : :fixnum)
                             (n-local-blocks : :fixnum)
                             (threshold : :flonum)
                             (out-kept-u32 : :u32vector)
                             (out-stats-u32 : :u32vector)) => :fixnum
  (let ((cap (interval-pruner-slab-capacity-blocks slab))
        (d   (interval-pruner-slab-head-dim slab)))
    (if (or (not (fx= (atomic-fxbox-ref (interval-pruner-slab-closed-box slab) (memory-order acquire)) 0))
            (fx<= n-blocks 0)
            (fx> n-blocks cap)
            (fx<= req-weaver-domain 0)
            (fx< n-sink-blocks 0)
            (fx< n-local-blocks 0)
            (not (flfinite? threshold))
            (fx< (f32vector-length query-f32) d)
            (let chk-q ((j 0))
              (cond
                ((fx>= j d) #f)
                ((not (flfinite? (f32vector-ref query-f32 j))) #t)
                (else (chk-q (fx+ j 1)))))
            (fx< (u32vector-length out-kept-u32) n-blocks)
            (fx< (u32vector-length out-stats-u32) 5))
      0
      (let ((kmin-f32  (interval-pruner-slab-k-min-f32 slab))
            (kmax-f32  (interval-pruner-slab-k-max-f32 slab))
            (bdom      (interval-pruner-slab-block-domain slab))
            (bseq      (interval-pruner-slab-block-seq-ver slab))
            (th-milli  (inexact->exact (flround (fl* threshold 1000.0)))))
        (let lp ((b 0) (n-elig 0) (n-kept 0) (n-pruned 0) (n-prot 0))
          (if (fx>= b n-blocks)
            (begin
              (u32vector-set! out-stats-u32 0 n-blocks)
              (u32vector-set! out-stats-u32 1 n-elig)
              (u32vector-set! out-stats-u32 2 n-kept)
              (u32vector-set! out-stats-u32 3 n-pruned)
              (u32vector-set! out-stats-u32 4 n-prot)
              1)
            (if (not (interval-block-eligible? (u32vector-ref bdom b)
                                               req-weaver-domain
                                               (u32vector-ref bseq b)))
              (lp (fx+ b 1) n-elig n-kept n-pruned n-prot)
              (if (or (fx< b n-sink-blocks)
                      (fx>= (fx+ b n-local-blocks) n-blocks))
                (begin
                  (u32vector-set! out-kept-u32 n-kept b)
                  (lp (fx+ b 1) (fx+ n-elig 1) (fx+ n-kept 1) n-pruned (fx+ n-prot 1)))
                (let* ((ub (let ((base (fx* b d)))
                             (%block-upper-bound query-f32 kmin-f32 kmax-f32 base d))))
                  (if (and (flfinite? ub)
                           (interval-block-prunable?
                             b n-blocks n-sink-blocks n-local-blocks
                             (inexact->exact (flround (fl* ub 1000.0))) th-milli))
                    (lp (fx+ b 1) (fx+ n-elig 1) n-kept (fx+ n-pruned 1) n-prot)
                    (begin
                      (u32vector-set! out-kept-u32 n-kept b)
                      (lp (fx+ b 1) (fx+ n-elig 1) (fx+ n-kept 1) n-pruned n-prot))))))))))))

;; Epistemic Margin-Safe Interval Attention Certificate:
;; Certifies `0` argmax flips iff `logit-top - logit-second > 2.0 * max-perturb`.
;; Whenever margin narrows (`<= 2.0 * max-perturb`), fails closed to exact full-page audit.
(def (margin-safe-attention-certify (logit-top : :flonum)
                                    (logit-second : :flonum)
                                    (max-perturb : :flonum)) => :symbol
  (if (and (fl>= max-perturb 0.0)
           (fl> (fl- logit-top logit-second) (fl* 2.0 max-perturb)))
    'skip-safe
    'audit-full-ulp))

(.def (IntervalBoundPruner. self [AlgorithmEngineBase.])
  feature-name: 'interval-pruner
  implementation-name: 'outward-rounded-fp16-super32-interval-pruner
  zero-ulp-exact?: #t
  codec: StratifiedQuantCodec.
  create: (lambda (cap-blocks head-dim) (interval-pruner-create cap-blocks head-dim))
  close!: (lambda (slab) (interval-pruner-close! slab))
  build-block!: (lambda (slab idx keys nt dom seq-ver)
                  (interval-pruner-build-block! slab idx keys nt dom seq-ver))
  prune!: (lambda (slab q nb dom ns nl thresh out-idx out-stats)
            (interval-pruner-prune! slab q nb dom ns nl thresh out-idx out-stats))
  certify-margin: margin-safe-attention-certify)
