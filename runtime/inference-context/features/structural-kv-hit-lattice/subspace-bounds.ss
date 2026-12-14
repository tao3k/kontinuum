;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/subspace-bounds
;;;
;;; Three-Way Orthogonal Subspace Pyramidal Upper-Bound Tightening
;;; (`SubspacePyramidalTighteningSafety.lean`, Theorems 1–4, `[RED-NEG 91..94]`):
;;;   Partitions slow RoPE + NoPE semantic dimensions into `G` disjoint
;;;   orthogonal subspaces of parametric width `subspace-dim` (ZERO hardcoded
;;;   model dims), maintaining per-subspace Euclidean radii `rho_g` at every
;;;   level (`Super32 -> Super1024 -> Super32768`) via exact triangle-inequality
;;;   parent merging:
;;;     `rho_{P,g} = max_{c in P} (||mu_{c,g} - mu_{P,g}||_2 + rho_{c,g})`
;;;   and intersecting ALL THREE sound upper bounds in a single allocation-free
;;;   pass over `slow-dims`:
;;;     `ThreeWaySlowUB = min(Box_all, Ball_all, sum_{g=0..G-1} min(Box_g, Ball_g))`
;;;   Guarantees:
;;;     - `0` false skips (100% sound upper bound for every token `k in B`)
;;;     - Strict dominance `ThreeWaySlowUB <= min(Box_all, Ball_all)` (zero
;;;       regression against monolithic ball even when distinct tokens attain
;;;       per-subspace maxima, curing `[RED-NEG 91]` & capturing `[RED-NEG 92]`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO raw mutexes, ZERO top-level mutable globals.

(export
  +ics-default-subspace-dim+
  ics-plan-subspace-offsets
  ics-compute-leaf-subspace-radii
  ics-merge-parent-subspace-radii
  ics-precompute-query-subspace-norms
  ics-eval-monolithic-slow-upper-bound
  ics-eval-three-way-slow-upper-bound)

(def +ics-default-subspace-dim+ 24)

;; Partition `ns` slow dimensions into `G` balanced contiguous orthogonal subspaces.
;; Returns a monotonic `u32vector` of length `G + 1` with `offsets[0] = 0`, `offsets[G] = ns`.
(def (ics-plan-subspace-offsets (ns : :fixnum) (subspace-dim : :fixnum)) => :u32vector
  (if (fx<= ns 0)
    (make-u32vector 1 0)
    (let* ((target-w (fxmax 1 subspace-dim))
           (g-raw    (fxquotient (fx+ ns (fx- target-w 1)) target-w))
           (g-cnt    (fxmax 1 (fxmin ns g-raw)))
           (base-w   (fxquotient ns g-cnt))
           (rem-w    (fxremainder ns g-cnt))
           (offs     (make-u32vector (fx+ g-cnt 1) 0)))
      (let lp ((g 0) (pos 0))
        (when (fx< g g-cnt)
          (let ((nxt (fx+ pos (fx+ base-w (if (fx< g rem-w) 1 0)))))
            (u32vector-set! offs (fx+ g 1) nxt)
            (lp (fx+ g 1) nxt))))
      offs)))

;; Compute outward-rounded per-subspace Euclidean leaf radii `rho_g` for one `Super32` leaf.
(def (ics-compute-leaf-subspace-radii
       (keys-f32 : :f32vector)
       (head-dim : :fixnum)
       (tok-start : :fixnum)
       (tok-end : :fixnum)
       (slow-dims : :u32vector)
       (slow-mu : :f32vector)
       (offsets : :u32vector)
       (rel-eps : :flonum)
       (abs-eps : :flonum)) => :f32vector
  (let* ((g-cnt (fxmax 0 (fx- (u32vector-length offsets) 1)))
         (radii (make-f32vector g-cnt 0.0)))
    (do ((g 0 (fx+ g 1))) ((fx>= g g-cnt) radii)
      (let ((s (u32vector-ref offsets g))
            (e (u32vector-ref offsets (fx+ g 1)))
            (max-r 0.0))
        (do ((t tok-start (fx+ t 1))) ((fx>= t tok-end))
          (let ((row-off (fx* t head-dim))
                (sq 0.0))
            (do ((i s (fx+ i 1))) ((fx>= i e))
              (let* ((d (u32vector-ref slow-dims i))
                     (diff (fl- (f32vector-ref keys-f32 (fx+ row-off d))
                                (f32vector-ref slow-mu i))))
                (set! sq (fl+ sq (fl* diff diff)))))
            (let ((dist (flsqrt sq)))
              (when (fl> dist max-r) (set! max-r dist)))))
        (f32vector-set! radii g (fl+ (fl* max-r rel-eps) abs-eps))))))

;; Merge per-subspace radii upward via exact triangle inequality (`Theorem 4`):
;;   `rho_{P,g} = max_{c in [c-start, c-end)} (||mu_{c,g} - mu_{P,g}||_2 + rho_{c,g})`
;; Cures both `[RED-NEG 93]` (average radius) and `[RED-NEG 94]` (omitted centroid shift).
(def (ics-merge-parent-subspace-radii
       (children : :vector)
       (c-start : :fixnum)
       (c-end : :fixnum)
       (slow-mu : :f32vector)
       (offsets : :u32vector)
       (child-mu-fn : :procedure)
       (child-radii-fn : :procedure)
       (rel-eps : :flonum)
       (abs-eps : :flonum)) => :f32vector
  (let* ((g-cnt (fxmax 0 (fx- (u32vector-length offsets) 1)))
         (radii (make-f32vector g-cnt 0.0)))
    (do ((g 0 (fx+ g 1))) ((fx>= g g-cnt) radii)
      (let ((s (u32vector-ref offsets g))
            (e (u32vector-ref offsets (fx+ g 1)))
            (max-r 0.0))
        (do ((c c-start (fx+ c 1))) ((fx>= c c-end))
          (let* ((ch    (vector-ref children c))
                 (ch-mu (:- (child-mu-fn ch) :f32vector))
                 (ch-rg (f32vector-ref (:- (child-radii-fn ch) :f32vector) g))
                 (sq    0.0))
            (do ((i s (fx+ i 1))) ((fx>= i e))
              (let ((diff (fl- (f32vector-ref ch-mu i) (f32vector-ref slow-mu i))))
                (set! sq (fl+ sq (fl* diff diff)))))
            (let ((cand (fl+ (flsqrt sq) ch-rg)))
              (when (fl> cand max-r) (set! max-r cand)))))
        (f32vector-set! radii g (fl+ (fl* max-r rel-eps) abs-eps))))))

;; Precompute per-subspace Euclidean query norms `||q_g||_2` once per query.
(def (ics-precompute-query-subspace-norms
       (q-f32 : :f32vector)
       (slow-dims : :u32vector)
       (offsets : :u32vector)) => :f32vector
  (let* ((g-cnt (fxmax 0 (fx- (u32vector-length offsets) 1)))
         (q-norms (make-f32vector g-cnt 0.0)))
    (do ((g 0 (fx+ g 1))) ((fx>= g g-cnt) q-norms)
      (let ((s (u32vector-ref offsets g))
            (e (u32vector-ref offsets (fx+ g 1)))
            (sq 0.0))
        (do ((i s (fx+ i 1))) ((fx>= i e))
          (let ((qv (f32vector-ref q-f32 (u32vector-ref slow-dims i))))
            (set! sq (fl+ sq (fl* qv qv)))))
        (f32vector-set! q-norms g (flsqrt sq))))))

;; Baseline monolithic slow-plane bound `min(Box_all, Ball_all)` (for dominance verification).
(def (ics-eval-monolithic-slow-upper-bound
       (q-f32 : :f32vector)
       (slow-dims : :u32vector)
       (slow-min : :f32vector)
       (slow-max : :f32vector)
       (slow-mu : :f32vector)
       (slow-rho : :flonum)
       (q-slow-norm : :flonum)) => :flonum
  (let ((ns (u32vector-length slow-dims))
        (slow-box 0.0)
        (slow-dot-mu 0.0))
    (do ((i 0 (fx+ i 1))) ((fx>= i ns))
      (let* ((d  (u32vector-ref slow-dims i))
             (qv (f32vector-ref q-f32 d)))
        (set! slow-box
              (fl+ slow-box
                   (if (fl>= qv 0.0)
                     (fl* qv (f32vector-ref slow-max i))
                     (fl* qv (f32vector-ref slow-min i)))))
        (set! slow-dot-mu
              (fl+ slow-dot-mu (fl* qv (f32vector-ref slow-mu i))))))
    (flmin slow-box (fl+ slow-dot-mu (fl* q-slow-norm slow-rho)))))

;; Single-pass allocation-free Three-Way Orthogonal Subspace Intersection:
;;   `min(Box_all, Ball_all, sum_{g=0..G-1} min(Box_g, Ball_g))`
;; Strictly `<=` Box_all, `<=` Ball_all, AND `<=` standalone subspace sum
;; (`SubspacePyramidalTighteningSafety.lean` Theorems 2 & 3).
(def (ics-eval-three-way-slow-upper-bound
       (q-f32 : :f32vector)
       (slow-dims : :u32vector)
       (offsets : :u32vector)
       (slow-min : :f32vector)
       (slow-max : :f32vector)
       (slow-mu : :f32vector)
       (slow-rho : :flonum)
       (sub-radii : :f32vector)
       (q-slow-norm : :flonum)
       (q-sub-norms : :f32vector)) => :flonum
  (let ((g-cnt (fxmax 0 (fx- (u32vector-length offsets) 1)))
        (slow-box 0.0)
        (slow-dot-mu 0.0)
        (subspace-sum 0.0))
    (do ((g 0 (fx+ g 1))) ((fx>= g g-cnt))
      (let ((s (u32vector-ref offsets g))
            (e (u32vector-ref offsets (fx+ g 1)))
            (box-g 0.0)
            (dot-mu-g 0.0))
        (do ((i s (fx+ i 1))) ((fx>= i e))
          (let* ((d  (u32vector-ref slow-dims i))
                 (qv (f32vector-ref q-f32 d)))
            (set! box-g
                  (fl+ box-g
                       (if (fl>= qv 0.0)
                         (fl* qv (f32vector-ref slow-max i))
                         (fl* qv (f32vector-ref slow-min i)))))
            (set! dot-mu-g
                  (fl+ dot-mu-g (fl* qv (f32vector-ref slow-mu i))))))
        (let ((ball-g (fl+ dot-mu-g
                           (fl* (f32vector-ref q-sub-norms g)
                                (f32vector-ref sub-radii g)))))
          (set! slow-box (fl+ slow-box box-g))
          (set! slow-dot-mu (fl+ slow-dot-mu dot-mu-g))
          (set! subspace-sum (fl+ subspace-sum (flmin box-g ball-g))))))
    (let ((slow-ball (fl+ slow-dot-mu (fl* q-slow-norm slow-rho))))
      (flmin (flmin slow-box slow-ball) subspace-sum))))
