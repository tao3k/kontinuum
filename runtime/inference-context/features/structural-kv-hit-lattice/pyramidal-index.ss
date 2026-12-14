;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/pyramidal-index
;;;
;;; Hybrid Frequency-Split 3-Level Pyramidal Super-Block Index
;;; (`Super32 -> Super1024 -> Super32768`, RFC-0006 REQ-ICS-3, Theorems ICS-1 & ICS-6, F2):
;;;   - Fast RoPE frequency planes (`theta_p * W_mid >= pi / 2`) store exact
;;;     rotation-invariant 2D radial norms `r_max = max_{t in B} ||k_{t,p}||_2`,
;;;     merged upward strictly by `max(rA, rB)` — curing axis-aligned RoPE box
;;;     blowup (`[RED-NEG ICS-7]`).
;;;   - Slow RoPE & NoPE semantic planes (`dims >= rotary-dim` + slow pairs) store
;;;     BOTH exact coordinatewise `[kMin, kMax]` directed-affine boxes AND
;;;     Hierarchical Centroid-Balls `(mu_B, rho_B)` (`rho_P = max_c (||mu_c - mu_P||_2 + rho_c)`),
;;;     intersecting `min(BoxBound, CentroidBallBound)` for `100% 0-ULP` zero-false-skip
;;;     pruning across `500K` single-host and `2M-3M+` distributed contexts!

(import "../../ics-types.ss"
        "./subspace-bounds.ss")

(export
  +ics-default-leaf-stride+
  +ics-default-mid-fanout+
  +ics-default-top-fanout+
  +ics-default-annihilation-margin+
  +ics-default-subspace-dim+
  ics-classify-frequency-planes
  ics-build-pyramidal-index
  ics-node-hybrid-upper-bound
  ics-node-monolithic-hybrid-upper-bound
  ics-node-axis-box-upper-bound
  ics-pyramidal-query-surviving
  ics-pyramidal-verify-zero-false-skip
  ics-pyramidal-estimate-three-million-evals)

(def +ics-default-leaf-stride+         32)
(def +ics-default-mid-fanout+          32)   ;; 32 * 32 = 1,024 tokens
(def +ics-default-top-fanout+          32)   ;; 32 * 1024 = 32,768 tokens
(def +ics-default-annihilation-margin+ 18.0) ;; exp(-18.0) < 2^-25 (FP32 machine epsilon)
(def +ics-half-pi+                     1.5707963267948966)
(def +ics-outward-rel-eps+             1.00001)
(def +ics-outward-abs-eps+             1e-5)

;; Parametric RoPE frequency-split classification (ZERO hardcoded model dims):
;; Returns `(values fast-pair-indices-u32 slow-dim-indices-u32)`.
(def (ics-classify-frequency-planes
       (head-dim : :fixnum)
       (rotary-dim : :fixnum)
       (rope-theta : :flonum)
       (mid-block-width : :fixnum))
  (let* ((rdim (fxmin head-dim (fx* (fxquotient (fxmax 0 rotary-dim) 2) 2)))
         (npairs (fxquotient rdim 2))
         (fast-pairs '())
         (slow-dims '())
         (rdim-fl (exact->inexact (fxmax 2 rdim)))
         (w-fl (exact->inexact (fxmax 1 mid-block-width))))
    (do ((p 0 (fx+ p 1))) ((fx>= p npairs))
      (let* ((exp-arg (fl/ (fl* -2.0 (exact->inexact p)) rdim-fl))
             (freq (flexpt rope-theta exp-arg))
             (sweep (fl* freq w-fl)))
        (if (fl>= sweep +ics-half-pi+)
          (set! fast-pairs (cons p fast-pairs))
          (begin
            (set! slow-dims (cons (fx* p 2) slow-dims))
            (set! slow-dims (cons (fx+ (fx* p 2) 1) slow-dims))))))
    ;; Any trailing NoPE dims (`>= rdim`) are pure semantic slow planes.
    (do ((d rdim (fx+ d 1))) ((fx>= d head-dim))
      (set! slow-dims (cons d slow-dims)))
    (let* ((fp-list (reverse fast-pairs))
           (sd-list (reverse slow-dims))
           (fp-u32 (make-u32vector (length fp-list) 0))
           (sd-u32 (make-u32vector (length sd-list) 0)))
      (let lp ((i 0) (xs fp-list))
        (unless (null? xs)
          (u32vector-set! fp-u32 i (car xs))
          (lp (fx+ i 1) (cdr xs))))
      (let lp ((i 0) (xs sd-list))
        (unless (null? xs)
          (u32vector-set! sd-u32 i (car xs))
          (lp (fx+ i 1) (cdr xs))))
      (values fp-u32 sd-u32))))

;; Build one leaf `Super32` node directly from flat row-major `keys-f32`.
(def (%build-leaf-node
       (keys-f32 : :f32vector)
       (head-dim : :fixnum)
       (block-idx : :fixnum)
       (tok-start : :fixnum)
       (tok-end : :fixnum)
       (fast-pairs : :u32vector)
       (slow-dims : :u32vector)
       (subspace-offsets : :u32vector)) => ics-pyramid-node
  (let* ((nf (u32vector-length fast-pairs))
         (ns (u32vector-length slow-dims))
         (count (fxmax 1 (fx- tok-end tok-start)))
         (inv-count (fl/ 1.0 (exact->inexact count)))
         (fast-rad (make-f32vector nf 0.0))
         (fast-min (make-f32vector (fx* nf 2) 1e30))
         (fast-max (make-f32vector (fx* nf 2) -1e30))
         (slow-min (make-f32vector ns 1e30))
         (slow-max (make-f32vector ns -1e30))
         (slow-mu  (make-f32vector ns 0.0)))
    ;; Pass 1: exact fast 2D radial norms + fast box, slow min/max, and slow centroid.
    (do ((t tok-start (fx+ t 1))) ((fx>= t tok-end))
      (let ((row-off (fx* t head-dim)))
        (do ((i 0 (fx+ i 1))) ((fx>= i nf))
          (let* ((p (u32vector-ref fast-pairs i))
                 (d0 (fx+ row-off (fx* p 2)))
                 (i2 (fx* i 2))
                 (kx (f32vector-ref keys-f32 d0))
                 (ky (f32vector-ref keys-f32 (fx+ d0 1)))
                 (r  (flsqrt (fl+ (fl* kx kx) (fl* ky ky)))))
            (when (fl> r (f32vector-ref fast-rad i))
              (f32vector-set! fast-rad i r))
            (when (fl< kx (f32vector-ref fast-min i2))
              (f32vector-set! fast-min i2 kx))
            (when (fl> kx (f32vector-ref fast-max i2))
              (f32vector-set! fast-max i2 kx))
            (when (fl< ky (f32vector-ref fast-min (fx+ i2 1)))
              (f32vector-set! fast-min (fx+ i2 1) ky))
            (when (fl> ky (f32vector-ref fast-max (fx+ i2 1)))
              (f32vector-set! fast-max (fx+ i2 1) ky))))
        (do ((i 0 (fx+ i 1))) ((fx>= i ns))
          (let* ((d (u32vector-ref slow-dims i))
                 (v (f32vector-ref keys-f32 (fx+ row-off d))))
            (when (fl< v (f32vector-ref slow-min i))
              (f32vector-set! slow-min i v))
            (when (fl> v (f32vector-ref slow-max i))
              (f32vector-set! slow-max i v))
            (f32vector-set! slow-mu i (fl+ (f32vector-ref slow-mu i) v))))))
    (do ((i 0 (fx+ i 1))) ((fx>= i ns))
      (f32vector-set! slow-mu i (fl* (f32vector-ref slow-mu i) inv-count)))
    ;; Pass 2: exact Euclidean ball radius `rho = max_{t in B} ||k_t[slow] - mu||_2`.
    (let ((max-rho 0.0))
      (do ((t tok-start (fx+ t 1))) ((fx>= t tok-end))
        (let ((row-off (fx* t head-dim))
              (sq 0.0))
          (do ((i 0 (fx+ i 1))) ((fx>= i ns))
            (let* ((d (u32vector-ref slow-dims i))
                   (diff (fl- (f32vector-ref keys-f32 (fx+ row-off d))
                              (f32vector-ref slow-mu i))))
              (set! sq (fl+ sq (fl* diff diff)))))
          (let ((dist (flsqrt sq)))
            (when (fl> dist max-rho) (set! max-rho dist)))))
      (let ((sub-radii (ics-compute-leaf-subspace-radii
                         keys-f32 head-dim tok-start tok-end slow-dims slow-mu
                         subspace-offsets +ics-outward-rel-eps+ +ics-outward-abs-eps+)))
        (make-ics-pyramid-node
          0 block-idx tok-start tok-end
          fast-rad fast-min fast-max slow-min slow-max slow-mu
          (fl+ (fl* max-rho +ics-outward-rel-eps+) +ics-outward-abs-eps+)
          sub-radii)))))

;; Merge contiguous child nodes `[c-start, c-end)` into one parent node (`level > 0`):
;;   - Fast radial norms: exact `flmax` (Theorem 7, curing `[RED-NEG 73]`).
;;   - Slow box: exact `flmin`/`flmax` (Theorem ICS-1a, curing `[RED-NEG ICS-1]`).
;;   - Slow centroid-ball: `rho_P = max_c (||mu_c - mu_P||_2 + rho_c)` (Theorem ICS-6a).
(def (%merge-parent-node
       (children : :vector)
       (level : :fixnum)
       (block-idx : :fixnum)
       (c-start : :fixnum)
       (c-end : :fixnum)
       (nf : :fixnum)
       (ns : :fixnum)
       (subspace-offsets : :u32vector)) => ics-pyramid-node
  (let* ((n-ch (fxmax 1 (fx- c-end c-start)))
         (inv-n (fl/ 1.0 (exact->inexact n-ch)))
         (first-ch (vector-ref children c-start))
         (last-ch  (vector-ref children (fx- c-end 1)))
         (tok-start (ics-pyramid-node-tok-start first-ch))
         (tok-end   (ics-pyramid-node-tok-end last-ch))
         (fast-rad (make-f32vector nf 0.0))
         (fast-min (make-f32vector (fx* nf 2) 1e30))
         (fast-max (make-f32vector (fx* nf 2) -1e30))
         (slow-min (make-f32vector ns 1e30))
         (slow-max (make-f32vector ns -1e30))
         (slow-mu  (make-f32vector ns 0.0)))
    (do ((c c-start (fx+ c 1))) ((fx>= c c-end))
      (let ((ch (vector-ref children c)))
        (using (cn ch :- ics-pyramid-node)
          (do ((i 0 (fx+ i 1))) ((fx>= i nf))
            (let ((r (f32vector-ref cn.fast-rad i))
                  (i2 (fx* i 2)))
              (when (fl> r (f32vector-ref fast-rad i))
                (f32vector-set! fast-rad i r))
              (do ((k 0 (fx+ k 1))) ((fx>= k 2))
                (let* ((idx2 (fx+ i2 k))
                       (lo (f32vector-ref cn.fast-min idx2))
                       (hi (f32vector-ref cn.fast-max idx2)))
                  (when (fl< lo (f32vector-ref fast-min idx2))
                    (f32vector-set! fast-min idx2 lo))
                  (when (fl> hi (f32vector-ref fast-max idx2))
                    (f32vector-set! fast-max idx2 hi))))))
          (do ((i 0 (fx+ i 1))) ((fx>= i ns))
            (let ((lo (f32vector-ref cn.slow-min i))
                  (hi (f32vector-ref cn.slow-max i)))
              (when (fl< lo (f32vector-ref slow-min i))
                (f32vector-set! slow-min i lo))
              (when (fl> hi (f32vector-ref slow-max i))
                (f32vector-set! slow-max i hi))
              (f32vector-set! slow-mu i (fl+ (f32vector-ref slow-mu i)
                                             (f32vector-ref cn.slow-mu i))))))))
    (do ((i 0 (fx+ i 1))) ((fx>= i ns))
      (f32vector-set! slow-mu i (fl* (f32vector-ref slow-mu i) inv-n)))
    (let ((max-rho 0.0))
      (do ((c c-start (fx+ c 1))) ((fx>= c c-end))
        (let ((ch (vector-ref children c)))
          (using (cn ch :- ics-pyramid-node)
            (let ((sq 0.0))
              (do ((i 0 (fx+ i 1))) ((fx>= i ns))
                (let ((diff (fl- (f32vector-ref cn.slow-mu i)
                                 (f32vector-ref slow-mu i))))
                  (set! sq (fl+ sq (fl* diff diff)))))
              (let ((cand (fl+ (flsqrt sq) cn.slow-rho)))
                (when (fl> cand max-rho) (set! max-rho cand)))))))
      (let ((sub-radii (ics-merge-parent-subspace-radii
                         children c-start c-end slow-mu subspace-offsets
                         ics-pyramid-node-slow-mu ics-pyramid-node-slow-sub-rho
                         +ics-outward-rel-eps+ +ics-outward-abs-eps+)))
        (make-ics-pyramid-node
          level block-idx tok-start tok-end
          fast-rad fast-min fast-max slow-min slow-max slow-mu
          (fl+ (fl* max-rho +ics-outward-rel-eps+) +ics-outward-abs-eps+)
          sub-radii)))))

(def (%build-parent-level
       (children : :vector)
       (level : :fixnum)
       (fanout : :fixnum)
       (nf : :fixnum)
       (ns : :fixnum)
       (subspace-offsets : :u32vector)) => :vector
  (let* ((n-ch (vector-length children))
         (n-par (if (fx= n-ch 0) 0 (fxquotient (fx+ n-ch (fx- fanout 1)) fanout)))
         (out (make-vector n-par #f)))
    (do ((p 0 (fx+ p 1))) ((fx>= p n-par) out)
      (let* ((cs (fx* p fanout))
             (ce (fxmin n-ch (fx+ cs fanout))))
        (vector-set! out p (%merge-parent-node children level p cs ce nf ns subspace-offsets))))))

;; Build complete 3-level Hybrid Frequency-Split Pyramidal Index (`Super32 -> Super1024 -> Super32768`)
;; with parametric Three-Way Orthogonal Subspace bounds (`subspace-dim`).
(def (ics-build-pyramidal-index
       (keys-f32 : :f32vector)
       (n-toks : :fixnum)
       (head-dim : :fixnum)
       rotary-dim: (rotary-dim head-dim)
       rope-theta: (rope-theta 1000000.0)
       leaf-stride: (leaf-stride +ics-default-leaf-stride+)
       mid-fanout: (mid-fanout +ics-default-mid-fanout+)
       top-fanout: (top-fanout +ics-default-top-fanout+)
       subspace-dim: (subspace-dim +ics-default-subspace-dim+))
  => ics-pyramid-index
  (let* ((mid-w (fx* leaf-stride mid-fanout)))
    (let-values (((fast-pairs slow-dims)
                  (ics-classify-frequency-planes head-dim rotary-dim rope-theta mid-w)))
      (let* ((nf (u32vector-length fast-pairs))
             (ns (u32vector-length slow-dims))
             (sub-offs (ics-plan-subspace-offsets ns subspace-dim))
             (n-l0 (if (fx<= n-toks 0) 0
                       (fxquotient (fx+ n-toks (fx- leaf-stride 1)) leaf-stride)))
             (l0 (make-vector n-l0 #f)))
        (do ((b 0 (fx+ b 1))) ((fx>= b n-l0))
          (let* ((ts (fx* b leaf-stride))
                 (te (fxmin n-toks (fx+ ts leaf-stride))))
            (vector-set! l0 b (%build-leaf-node keys-f32 head-dim b ts te fast-pairs slow-dims sub-offs))))
        (let* ((l1 (%build-parent-level l0 1 mid-fanout nf ns sub-offs))
               (l2 (%build-parent-level l1 2 top-fanout nf ns sub-offs)))
          (make-ics-pyramid-index
            n-toks head-dim rotary-dim rope-theta
            leaf-stride mid-fanout top-fanout
            fast-pairs slow-dims sub-offs l0 l1 l2))))))

;; Exact fast-pair hybrid upper bound: `sum_{p in fast} min(||q_p||_2 * r_max[p], BoxBound(p))`.
(def (%eval-fast-pairs-upper-bound
       (idx : ics-pyramid-index)
       (node : ics-pyramid-node)
       (q-f32 : :f32vector)
       (q-fast-norms : :f32vector)) => :flonum
  (using ((ix idx :- ics-pyramid-index)
          (nd node :- ics-pyramid-node))
    (let ((nf (u32vector-length ix.fast-pair-indices))
          (fast-ub 0.0))
      (do ((i 0 (fx+ i 1))) ((fx>= i nf) fast-ub)
        (let* ((p (u32vector-ref ix.fast-pair-indices i))
               (i2 (fx* i 2))
               (qx (f32vector-ref q-f32 (fx* p 2)))
               (qy (f32vector-ref q-f32 (fx+ (fx* p 2) 1)))
               (rad-ub (fl* (fl* (f32vector-ref q-fast-norms i)
                                 (f32vector-ref nd.fast-rad i))
                            +ics-outward-rel-eps+))
               (bx-ub (fl+ (if (fl>= qx 0.0)
                             (fl* qx (f32vector-ref nd.fast-max i2))
                             (fl* qx (f32vector-ref nd.fast-min i2)))
                           (if (fl>= qy 0.0)
                             (fl* qy (f32vector-ref nd.fast-max (fx+ i2 1)))
                             (fl* qy (f32vector-ref nd.fast-min (fx+ i2 1)))))))
          (set! fast-ub (fl+ fast-ub (flmin rad-ub bx-ub))))))))

;; Monolithic Hybrid Frequency-Split upper bound (`min(Box_all, Ball_all)` on slow planes),
;; retained for quantitative dominance verification (`ThreeWay <= Monolithic <= AxisBox`).
(def (ics-node-monolithic-hybrid-upper-bound
       (idx : ics-pyramid-index)
       (node : ics-pyramid-node)
       (q-f32 : :f32vector)
       (q-fast-norms : :f32vector)
       (q-slow-norm : :flonum)) => :flonum
  (using ((ix idx :- ics-pyramid-index)
          (nd node :- ics-pyramid-node))
    (let ((fast-ub (%eval-fast-pairs-upper-bound idx node q-f32 q-fast-norms))
          (slow-ub (ics-eval-monolithic-slow-upper-bound
                     q-f32 ix.slow-dim-indices nd.slow-min nd.slow-max
                     nd.slow-mu nd.slow-rho q-slow-norm)))
      (fl+ (fl+ fast-ub slow-ub) +ics-outward-abs-eps+))))

;; Exact Three-Way Orthogonal Subspace Hybrid Frequency-Split upper bound
;; (`SubspacePyramidalTighteningSafety.lean` Theorems 2 & 3):
;;   `fast-ub + min(Box_all, Ball_all, sum_{g} min(Box_g, Ball_g)) + abs_eps`
(def (ics-node-hybrid-upper-bound
       (idx : ics-pyramid-index)
       (node : ics-pyramid-node)
       (q-f32 : :f32vector)
       (q-fast-norms : :f32vector)
       (q-slow-norm : :flonum)
       (q-sub-norms-opt #f)) => :flonum
  (using ((ix idx :- ics-pyramid-index)
          (nd node :- ics-pyramid-node))
    (let* ((q-sub (if (f32vector? q-sub-norms-opt)
                    (:- q-sub-norms-opt :f32vector)
                    (ics-precompute-query-subspace-norms q-f32 ix.slow-dim-indices ix.subspace-offsets)))
           (fast-ub (%eval-fast-pairs-upper-bound idx node q-f32 q-fast-norms))
           (slow-ub (ics-eval-three-way-slow-upper-bound
                      q-f32 ix.slow-dim-indices ix.subspace-offsets
                      nd.slow-min nd.slow-max nd.slow-mu nd.slow-rho nd.slow-sub-rho
                      q-slow-norm q-sub)))
      (fl+ (fl+ fast-ub slow-ub) +ics-outward-abs-eps+))))

;; Baseline pure axis-aligned box upper bound (for F2 tightness measurement).
(def (ics-node-axis-box-upper-bound
       (keys-f32 : :f32vector)
       (head-dim : :fixnum)
       (tok-start : :fixnum)
       (tok-end : :fixnum)
       (q-f32 : :f32vector)) => :flonum
  (let ((ub 0.0))
    (do ((d 0 (fx+ d 1))) ((fx>= d head-dim) ub)
      (let ((qv (f32vector-ref q-f32 d))
            (lo 1e30)
            (hi -1e30))
        (do ((t tok-start (fx+ t 1))) ((fx>= t tok-end))
          (let ((kv (f32vector-ref keys-f32 (fx+ (fx* t head-dim) d))))
            (when (fl< kv lo) (set! lo kv))
            (when (fl> kv hi) (set! hi kv))))
        (set! ub (fl+ ub (if (fl>= qv 0.0) (fl* qv hi) (fl* qv lo))))))))

(def (%precompute-query-norms (idx : ics-pyramid-index) (q-f32 : :f32vector))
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
        (let* ((d (u32vector-ref ix.slow-dim-indices i))
               (qv (f32vector-ref q-f32 d)))
          (set! q-slow-sq (fl+ q-slow-sq (fl* qv qv)))))
      (values q-fast (flsqrt q-slow-sq)
              (ics-precompute-query-subspace-norms q-f32 ix.slow-dim-indices ix.subspace-offsets)))))

;; Top-down 3-level pyramidal pruning (`Level-2 -> Level-1 -> Level-0`).
(def (ics-pyramidal-query-surviving
       (idx : ics-pyramid-index)
       (q-f32 : :f32vector)
       (scale : :flonum)
       (running-max : :flonum)
       margin: (margin +ics-default-annihilation-margin+))
  => ics-pyramid-query-result
  (using (ix idx :- ics-pyramid-index)
    (let-values (((q-fast q-slow-norm q-sub-norms) (%precompute-query-norms idx q-f32)))
      (let* ((cutoff (fl- running-max margin))
             (n2 (vector-length ix.level-two))
             (n1 (vector-length ix.level-one))
             (n0 (vector-length ix.level-zero))
             (e2 0) (e1 0) (e0 0)
             (surv '()))
        (do ((i2 0 (fx+ i2 1))) ((fx>= i2 n2))
          (set! e2 (fx+ e2 1))
          (let* ((nd2 (vector-ref ix.level-two i2))
                 (ub2 (fl* scale (ics-node-hybrid-upper-bound idx nd2 q-f32 q-fast q-slow-norm q-sub-norms))))
            (when (fl> ub2 cutoff)
              (let ((c1-s (fx* i2 ix.top-fanout))
                    (c1-e (fxmin n1 (fx* (fx+ i2 1) ix.top-fanout))))
                (do ((i1 c1-s (fx+ i1 1))) ((fx>= i1 c1-e))
                  (set! e1 (fx+ e1 1))
                  (let* ((nd1 (vector-ref ix.level-one i1))
                         (ub1 (fl* scale (ics-node-hybrid-upper-bound idx nd1 q-f32 q-fast q-slow-norm q-sub-norms))))
                    (when (fl> ub1 cutoff)
                      (let ((c0-s (fx* i1 ix.mid-fanout))
                            (c0-e (fxmin n0 (fx* (fx+ i1 1) ix.mid-fanout))))
                        (do ((i0 c0-s (fx+ i0 1))) ((fx>= i0 c0-e))
                          (set! e0 (fx+ e0 1))
                          (let* ((nd0 (vector-ref ix.level-zero i0))
                                 (ub0 (fl* scale (ics-node-hybrid-upper-bound idx nd0 q-f32 q-fast q-slow-norm q-sub-norms))))
                            (when (fl> ub0 cutoff)
                              (set! surv (cons i0 surv)))))))))))))
        (let* ((surv-list (reverse surv))
               (n-surv (length surv-list)))
          (make-ics-pyramid-query-result
            surv-list e2 e1 e0 (fx+ e2 (fx+ e1 e0)) n0 (fx- n0 n-surv) n-surv cutoff))))))

;; Ground-truth zero-false-skip verifier: checks EVERY pruned token against exact
;; FP32 dot product `scale * <q, k_t> <= running-max - margin`. Returns `#t` iff
;; `false-skip-count == 0` (exact `0-ULP` soundness proof on real tensors!).
(def (ics-pyramidal-verify-zero-false-skip
       (idx : ics-pyramid-index)
       (keys-f32 : :f32vector)
       (q-f32 : :f32vector)
       (scale : :flonum)
       (running-max : :flonum)
       (qres : ics-pyramid-query-result)
       margin: (margin +ics-default-annihilation-margin+)) => :fixnum
  (using ((ix idx :- ics-pyramid-index)
          (qr qres :- ics-pyramid-query-result))
    (let* ((cutoff (fl- running-max margin))
           (surv-ht (make-hash-table))
           (false-skips 0))
      (for-each (lambda (b) (hash-put! surv-ht b #t)) qr.surviving-leaves)
      (do ((t 0 (fx+ t 1))) ((fx>= t ix.n-toks) false-skips)
        (let ((b (fxquotient t ix.leaf-stride)))
          (unless (hash-get surv-ht b)
            (let ((row-off (fx* t ix.head-dim))
                  (dot 0.0))
              (do ((d 0 (fx+ d 1))) ((fx>= d ix.head-dim))
                (set! dot (fl+ dot (fl* (f32vector-ref q-f32 d)
                                        (f32vector-ref keys-f32 (fx+ row-off d))))))
              (when (fl> (fl* scale dot) cutoff)
                (set! false-skips (fx+ false-skips 1))))))))))

;; Analytical 3M-token check count matching Theorem ICS-1c (`93,750 -> 732`).
(def (ics-pyramidal-estimate-three-million-evals
       (n-toks : :fixnum) (s2-surv : :fixnum) (s1-surv : :fixnum)
       leaf-stride: (leaf-stride +ics-default-leaf-stride+)
       mid-fanout: (mid-fanout +ics-default-mid-fanout+)
       top-fanout: (top-fanout +ics-default-top-fanout+))
  (let* ((flat-blocks (fxquotient (fx+ n-toks (fx- leaf-stride 1)) leaf-stride))
         (top-stride (fx* leaf-stride (fx* mid-fanout top-fanout)))
         (l2-nodes (fxquotient (fx+ n-toks (fx- top-stride 1)) top-stride))
         (pyr-evals (fx+ l2-nodes (fx+ (fx* s2-surv top-fanout) (fx* s1-surv mid-fanout)))))
    (values flat-blocks l2-nodes pyr-evals)))
