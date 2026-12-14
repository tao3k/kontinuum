;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite: Three-Way Orthogonal Subspace Pyramidal Tightening
;;; (`SubspacePyramidalTighteningSafety.lean`, Theorems 1–5, `[RED-NEG 91..95]`).

(import :std/test
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/types
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/subspace-bounds
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/pyramidal-index)

(export subspace-pyramidal-tightening-pbt-test)

(def (%lcg-next s)
  (modulo (+ (* s 1103515245) 12345) 2147483648))

(def (%exact-range-max-dot keys-f32 d ts te q-f32)
  (let lp ((t ts) (m -1e30))
    (if (fx>= t te)
      m
      (let ((off (fx* t d))
            (dot 0.0))
        (do ((j 0 (fx+ j 1))) ((fx>= j d))
          (set! dot (fl+ dot (fl* (f32vector-ref q-f32 j)
                                  (f32vector-ref keys-f32 (fx+ off j))))))
        (lp (fx+ t 1) (flmax m dot))))))

(def (%query-fast-and-slow-norms idx q-f32)
  (let* ((fp (ics-pyramid-index-fast-pair-indices idx))
         (sd (ics-pyramid-index-slow-dim-indices idx))
         (nf (u32vector-length fp))
         (ns (u32vector-length sd))
         (qf (make-f32vector nf 0.0))
         (sq 0.0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nf))
      (let* ((p  (u32vector-ref fp i))
             (qx (f32vector-ref q-f32 (fx* p 2)))
             (qy (f32vector-ref q-f32 (fx+ (fx* p 2) 1))))
        (f32vector-set! qf i (flsqrt (fl+ (fl* qx qx) (fl* qy qy))))))
    (do ((i 0 (fx+ i 1))) ((fx>= i ns))
      (let ((qv (f32vector-ref q-f32 (u32vector-ref sd i))))
        (set! sq (fl+ sq (fl* qv qv)))))
    (values qf (flsqrt sq))))

(def subspace-pyramidal-tightening-pbt-test
  (test-suite "Three-Way Orthogonal Subspace Pyramidal Tightening PBT"

    (test-case "Three-way dominance & 0 false skips across all 3 pyramid levels (2,048 tokens)"
      (let* ((n-toks 2048)
             (d 128)
             (rdim 64)
             (keys (make-f32vector (* n-toks d) 0.0))
             (q    (make-f32vector d 0.0))
             (seed 42))
        ;; Construct heterogeneous orthogonal subspaces:
        ;;   - fast RoPE pairs rotate at high frequency
        ;;   - slow subspace A (dims 64..95): tight cluster aligned with q (small ball, wider box)
        ;;   - slow subspace B (dims 96..127): sparse axis-aligned spikes orthogonal to q
        (do ((j 0 (+ j 1))) ((>= j d))
          (set! seed (%lcg-next seed))
          (let ((u (- (/ (exact->inexact (modulo seed 2001)) 1000.0) 1.0)))
            (f32vector-set! q j (if (and (>= j 64) (< j 96)) (+ 2.5 (* 0.4 u)) (* u 0.4)))))
        (do ((t 0 (+ t 1))) ((>= t n-toks))
          (let ((off (* t d))
                (blk (quotient t 32)))
            (do ((j 0 (+ j 1))) ((>= j d))
              (set! seed (%lcg-next seed))
              (let* ((u (- (/ (exact->inexact (modulo seed 2001)) 1000.0) 1.0))
                     (val (cond
                           ((< j 32) (* 0.5 (flcos (+ (* (exact->inexact t) 0.37) (exact->inexact j)))))
                           ((and (>= j 64) (< j 96))
                            ;; Block 0 is hot semantic match; other blocks sit in negative cone
                            (+ (if (= blk 0) 2.2 -1.2) (* 0.15 u)))
                           (else (* (if (= (modulo (+ t j) 17) 0) 3.5 0.1) u)))))
                (f32vector-set! keys (+ off j) val)))))
        (let* ((idx (ics-build-pyramidal-index keys n-toks d
                                               rotary-dim: rdim
                                               rope-theta: 1000000.0
                                               subspace-dim: 16))
               (offs (ics-pyramid-index-subspace-offsets idx))
               (ns   (u32vector-length (ics-pyramid-index-slow-dim-indices idx)))
               (scale (/ 1.0 (flsqrt (exact->inexact d)))))
          ;; Verify monotonic complete partition of slow dims
          (check (u32vector-ref offs 0) => 0)
          (check (u32vector-ref offs (- (u32vector-length offs) 1)) => ns)
          (let-values (((qf qsn) (%query-fast-and-slow-norms idx q)))
            (let ((qsub (ics-precompute-query-subspace-norms
                          q (ics-pyramid-index-slow-dim-indices idx) offs))
                  (strict-wins 0))
              ;; Check EVERY node across ALL 3 levels (`Level 0`, `Level 1`, `Level 2`)
              (for-each
                (lambda (lvl-vec)
                  (do ((i 0 (+ i 1))) ((>= i (vector-length lvl-vec)))
                    (let* ((nd (vector-ref lvl-vec i))
                           (ts (ics-pyramid-node-tok-start nd))
                           (te (ics-pyramid-node-tok-end nd))
                           (em (%exact-range-max-dot keys d ts te q))
                           (tw (ics-node-hybrid-upper-bound idx nd q qf qsn qsub))
                           (mo (ics-node-monolithic-hybrid-upper-bound idx nd q qf qsn))
                           (bx (ics-node-axis-box-upper-bound keys d ts te q)))
                      ;; Soundness (`0` false skips)
                      (check (fl>= (fl+ tw 1e-4) em) => #t)
                      ;; Three-way dominance (`tw <= mo` AND `tw <= bx`)
                      (check (fl<= tw (fl+ mo 1e-4)) => #t)
                      (check (fl<= tw (fl+ bx 1e-4)) => #t)
                      (when (fl< tw (fl- mo 1e-3))
                        (set! strict-wins (+ strict-wins 1))))))
                (list (ics-pyramid-index-level-zero idx)
                      (ics-pyramid-index-level-one idx)
                      (ics-pyramid-index-level-two idx)))
              ;; `[RED-NEG 92]` empirical proof: strictly tighter than monolithic ball!
              (check (> strict-wins 0) => #t)
              ;; End-to-end 3-level query with ground-truth verifier (`0` false skips)
              (let* ((rmax (* scale (%exact-range-max-dot keys d 0 n-toks q)))
                     (qres (ics-pyramidal-query-surviving idx q scale rmax margin: 18.0))
                     (fs   (ics-pyramidal-verify-zero-false-skip
                             idx keys q scale rmax qres margin: 18.0)))
                (check fs => 0)
                (check (> (ics-pyramid-query-result-pruned-leaf-count qres) 0) => #t)))))))

    (test-case "[RED-NEG 91] Adversarial cross-token subspace outliers never regress vs monolithic ball"
      (let* ((n-toks 32)
             (d 64)
             (keys (make-f32vector (* n-toks d) 0.0))
             (q    (make-f32vector d 1.0)))
        ;; Token 0 has a spike in dims 0..15; Token 1 has a spike in dims 16..31;
        ;; Token 2 in dims 32..47; Token 3 in dims 48..63 -> standalone subspace sum
        ;; is looser than monolithic ball, yet three-way intersection clamps cleanly!
        (do ((g 0 (+ g 1))) ((>= g 4))
          (let ((off (* g d)))
            (do ((j (* g 16) (+ j 1))) ((>= j (* (+ g 1) 16)))
              (f32vector-set! keys (+ off j) 4.0))))
        (let* ((idx (ics-build-pyramidal-index keys n-toks d
                                               rotary-dim: 0
                                               subspace-dim: 16))
               (nd0 (vector-ref (ics-pyramid-index-level-zero idx) 0)))
          (let-values (((qf qsn) (%query-fast-and-slow-norms idx q)))
            (let* ((tw (ics-node-hybrid-upper-bound idx nd0 q qf qsn))
                   (mo (ics-node-monolithic-hybrid-upper-bound idx nd0 q qf qsn))
                   (em (%exact-range-max-dot keys d 0 n-toks q)))
              (check (fl>= (fl+ tw 1e-4) em) => #t)
              (check (fl<= tw (fl+ mo 1e-4)) => #t))))))

    (test-case "Parametric subspace-dim sweep (zero hardcoded dims) keeps 0 false skips"
      (let* ((n-toks 128)
             (d 96)
             (keys (make-f32vector (* n-toks d) 0.0))
             (q    (make-f32vector d 0.0))
             (seed 777))
        (do ((j 0 (+ j 1))) ((>= j d))
          (set! seed (%lcg-next seed))
          (f32vector-set! q j (- (/ (exact->inexact (modulo seed 1001)) 500.0) 1.0)))
        (do ((i 0 (+ i 1))) ((>= i (* n-toks d)))
          (set! seed (%lcg-next seed))
          (f32vector-set! keys i (- (/ (exact->inexact (modulo seed 1001)) 500.0) 1.0)))
        (let ((scale (/ 1.0 (flsqrt (exact->inexact d)))))
          (for-each
            (lambda (sdim)
              (let* ((idx  (ics-build-pyramidal-index keys n-toks d rotary-dim: 32 subspace-dim: sdim))
                     (rmax (* scale (%exact-range-max-dot keys d 0 n-toks q)))
                     (qres (ics-pyramidal-query-surviving idx q scale rmax margin: 18.0))
                     (fs   (ics-pyramidal-verify-zero-false-skip
                             idx keys q scale rmax qres margin: 18.0)))
                (check fs => 0)))
            '(8 16 24 32 64 256)))))))
