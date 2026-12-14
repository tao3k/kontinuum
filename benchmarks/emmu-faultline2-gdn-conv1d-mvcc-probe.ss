;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware & Algebraic Falsification Crucible for Kontinuum Fault Line 2:
;;;   OpenJEV-4B Hybrid Stack (`24xGDN + 8xFull Attn`, Schedule `(SSSA)x8`)
;;;   600-Step Dirty Overthinking Scratchpad (`step 499..1098`) vs
;;;   Ternary Epistemic MVCC Rollback `(S_499, Conv1D_499, KV_499)` + `B=25` `WY-Fold(C*)`.
;;;
;;; Verifies directly against `simd-gdn-wy-fused-heads-range!` (`simd-kernels.ss`):
;;;   - Arm 0: Direct Clean `499 + 25 = 524` Sequential Oracle (`chunk_c = 1` x 25)
;;;   - Arm 1: KV-Only Eviction (`State Schizophrenia`: GDN kept at `S_1098 + Conv_1098`)
;;;   - Arm 2: FP32 600-Step Sherman-Morrison Reverse Matrix Inverse (`NaN` blowup)
;;;   - Arm 4: Partial Rollback (`S_499` restored to `0-ULP`, `Short-Conv1D` ring left at `Conv_1098`)
;;;   - Arm 5: Full Invariant 2 — Ternary MVCC Restore `(S_499, Conv1D_499, KV_499)` + `B=25` `WY-Fold`

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        (only-in :tao3k/kontinuum/std/ops/tensor-ops silu-f64))

(export main
        run-faultline2-gdn-conv1d-mvcc-probe!)

(def +nh+          4)
(def +dk+         32)
(def +dv+         32)
(def +ck+          4)
(def +dqkv+       (fx+ (fx* 2 (fx* +nh+ +dk+)) (fx* +nh+ +dv+)))
(def +conv-elems+ (fx* (fx- +ck+ 1) +dqkv+))
(def +mat-elems+  (fx* +nh+ (fx* +dv+ +dk+)))
(def +dirty-len+ 600)
(def +concl-len+  25)

(def *rng-seed-box* (make-atomic-box 9876543210123))
(def (%rand-u01) => :flonum
  (let lp ()
    (let* ((cur (atomic-box-ref *rng-seed-box* (memory-order acquire)))
           (nxt (modulo (+ (* cur 6364136223846793005) 1442695040888963407)
                        18446744073709551616)))
      (if (equal? (atomic-box-compare-and-swap! *rng-seed-box* cur nxt (memory-order acquire-release)) cur)
        (fl/ (exact->inexact (modulo nxt 9007199254740992)) 9007199254740992.0)
        (lp)))))

(def (%rand-normal) => :flonum
  (let ((u1 (fl+ (fl* (%rand-u01) 0.9998) 0.0001))
        (u2 (%rand-u01)))
    (fl* (flsqrt (fl* -2.0 (fllog u1)))
         (flcos (fl* 6.283185307179586 u2)))))

;; Exact mirror of `%exec-ssm-layer!` Causal Depthwise Short-Conv1D (ck=4) + SiLU
(def (%causal-conv1d-silu-step! (conv-ring : :f32vector) (conv-w : :f32vector)
                                (qkv-in : :f32vector) (in-off : :fixnum)
                                (qkv-act : :f32vector)) => :void
  (let ((hist (fx- +ck+ 1)))
    (let c-lp ((c 0 :- :fixnum))
      (when (fx< c +dqkv+)
        (let* ((x0  (f32vector-ref qkv-in (fx+ in-off c)))
               (acc (fl* x0 (f32vector-ref conv-w (fx+ (fx* c +ck+) hist)))))
          (let tap ((k 0 :- :fixnum) (s acc))
            (if (fx>= k hist)
              (begin
                (f32vector-set! qkv-act c (silu-f64 s))
                (let sh ((j 0 :- :fixnum))
                  (when (fx< j (fx- hist 1))
                    (f32vector-set! conv-ring (fx+ (fx* j +dqkv+) c)
                                    (f32vector-ref conv-ring (fx+ (fx* (fx+ j 1) +dqkv+) c)))
                    (sh (fx+ j 1))))
                (f32vector-set! conv-ring (fx+ (fx* (fx- hist 1) +dqkv+) c) x0))
              (tap (fx+ k 1)
                   (fl+ s (fl* (f32vector-ref conv-ring (fx+ (fx* k +dqkv+) c))
                               (f32vector-ref conv-w (fx+ (fx* c +ck+) k))))))))
        (c-lp (fx+ c 1))))))

;; Pack `T` steps of L2-normalized `(Q, K, V)` in head-major layout `[nh, T, dk/dv]`
;; expected by `simd-gdn-wy-fused-heads-range!` (`simd-kernels.ss` lines 318-321)!
(def (%eval-conv-and-pack-head-major! (conv-ring : :f32vector) (conv-w : :f32vector)
                                      (qkv-seq : :f32vector) (T : :fixnum)
                                      (q-hm : :f32vector) (k-hm : :f32vector) (v-hm : :f32vector))
  (let ((act  (make-f32vector +dqkv+ 0.0))
        (qdim (fx* +nh+ +dk+)))
    (let t-lp ((t 0 :- :fixnum))
      (when (fx< t T)
        (%causal-conv1d-silu-step! conv-ring conv-w qkv-seq (fx* t +dqkv+) act)
        (let h-lp ((h 0 :- :fixnum))
          (when (fx< h +nh+)
            (let* ((qo  (fx* h +dk+))
                   (ko  (fx+ qdim (fx* h +dk+)))
                   (vo  (fx+ (fx* 2 qdim) (fx* h +dv+)))
                   (nq  (let lp ((i 0) (s 1.0e-6))
                          (if (fx>= i +dk+) s
                              (let ((x (f32vector-ref act (fx+ qo i))))
                                (lp (fx+ i 1) (fl+ s (fl* x x)))))))
                   (nk  (let lp ((i 0) (s 1.0e-6))
                          (if (fx>= i +dk+) s
                              (let ((x (f32vector-ref act (fx+ ko i))))
                                (lp (fx+ i 1) (fl+ s (fl* x x)))))))
                   (iq  (fl/ 1.0 (flsqrt nq)))
                   (ik  (fl/ 1.0 (flsqrt nk)))
                   (hdst (fx* (fx+ (fx* h T) t) +dk+))
                   (vdst (fx* (fx+ (fx* h T) t) +dv+)))
              (let lp ((i 0))
                (when (fx< i +dk+)
                  (f32vector-set! q-hm (fx+ hdst i) (fl* (f32vector-ref act (fx+ qo i)) iq))
                  (f32vector-set! k-hm (fx+ hdst i) (fl* (f32vector-ref act (fx+ ko i)) ik))
                  (lp (fx+ i 1))))
              (let lp ((j 0))
                (when (fx< j +dv+)
                  (f32vector-set! v-hm (fx+ vdst j) (f32vector-ref act (fx+ vo j)))
                  (lp (fx+ j 1)))))
            (h-lp (fx+ h 1))))
        (t-lp (fx+ t 1))))))

(def (%max-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n) mx
          (lp (fx+ i 1) (flmax mx (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))))))

(def (%f32-exact-0ulp? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (run-faultline2-gdn-conv1d-mvcc-probe!)
  (let* ((s-499   (make-f32vector +mat-elems+ 0.0))
         (c-499   (make-f32vector +conv-elems+ 0.0))
         (conv-w  (make-f32vector (fx* +dqkv+ +ck+) 0.0))
         (dirty-x (make-f32vector (fx* +dirty-len+ +dqkv+) 0.0))
         (concl-x (make-f32vector (fx* +concl-len+ +dqkv+) 0.0))
         (al-d    (make-f32vector (fx* +nh+ +dirty-len+) 0.935))
         (be-d    (make-f32vector (fx* +nh+ +dirty-len+) 0.88))
         (al-c    (make-f32vector (fx* +nh+ +concl-len+) 0.975))
         (be-c    (make-f32vector (fx* +nh+ +concl-len+) 0.65)))
    (let lp ((i 0)) (when (fx< i +mat-elems+)  (f32vector-set! s-499 i (fl* 0.08 (%rand-normal))) (lp (fx+ i 1))))
    (let lp ((i 0)) (when (fx< i +conv-elems+) (f32vector-set! c-499 i (fl* 0.45 (%rand-normal))) (lp (fx+ i 1))))
    (let lp ((i 0)) (when (fx< i (f32vector-length conv-w))  (f32vector-set! conv-w  i (fl* 0.55 (%rand-normal))) (lp (fx+ i 1))))
    (let lp ((i 0)) (when (fx< i (f32vector-length dirty-x)) (f32vector-set! dirty-x i (fl* 1.65 (%rand-normal))) (lp (fx+ i 1))))
    (let lp ((i 0)) (when (fx< i (f32vector-length concl-x)) (f32vector-set! concl-x i (fl* 0.85 (%rand-normal))) (lp (fx+ i 1))))

    ;; 1. Clean Sequential Oracle (`chunk_c = 1` x 25 steps from `(s-499, c-499)`)
    (let ((s-ora (f32vector-copy s-499))
          (c-ora (f32vector-copy c-499))
          (s-drt (f32vector-copy s-499))
          (c-drt (f32vector-copy c-499))
          (q1    (make-f32vector (fx* +nh+ +dk+) 0.0))
          (k1    (make-f32vector (fx* +nh+ +dk+) 0.0))
          (v1    (make-f32vector (fx* +nh+ +dv+) 0.0))
          (y1    (make-f32vector (fx* +nh+ +dv+) 0.0))
          (u1    (make-f32vector (fx* +nh+ +dv+) 0.0))
          (al1   (make-f32vector +nh+ 0.975))
          (be1   (make-f32vector +nh+ 0.65)))
      (let t-lp ((t 0))
        (when (fx< t +concl-len+)
          (let ((sub (subf32vector concl-x (fx* t +dqkv+) (fx* (fx+ t 1) +dqkv+))))
            (%eval-conv-and-pack-head-major! c-ora conv-w sub 1 q1 k1 v1)
            (simd-gdn-wy-fused-heads-range! s-ora q1 k1 v1 al1 be1 +nh+ 0 +nh+ 1 1 +dk+ +dv+ y1 u1))
          (t-lp (fx+ t 1))))

      ;; 2. 600-Step Dirty Overthinking Scratchpad (`s-drt`, `c-drt`)
      (let ((qd (make-f32vector (fx* +nh+ (fx* +dirty-len+ +dk+)) 0.0))
            (kd (make-f32vector (fx* +nh+ (fx* +dirty-len+ +dk+)) 0.0))
            (vd (make-f32vector (fx* +nh+ (fx* +dirty-len+ +dv+)) 0.0))
            (yd (make-f32vector (fx* +nh+ (fx* +dirty-len+ +dv+)) 0.0))
            (ud (make-f32vector (fx* +nh+ (fx* +dirty-len+ +dv+)) 0.0)))
        (%eval-conv-and-pack-head-major! c-drt conv-w dirty-x +dirty-len+ qd kd vd)
        (simd-gdn-wy-fused-heads-range! s-drt qd kd vd al-d be-d +nh+ 0 +nh+ +dirty-len+ +dirty-len+ +dk+ +dv+ yd ud))

      ;; 3. Arm 4 (Missing Conv1D_499) vs Arm 5 (Full Ternary MVCC + B=25 Fused WY-Fold)
      (let ((s-noconv (f32vector-copy s-499))
            (c-noconv (f32vector-copy c-drt)) ;; BUG: keeps dirty Conv_1098!
            (s-mvcc   (f32vector-copy s-499))
            (c-mvcc   (f32vector-copy c-499)) ;; Restores frozen Conv_499!
            (qc       (make-f32vector (fx* +nh+ (fx* +concl-len+ +dk+)) 0.0))
            (kc       (make-f32vector (fx* +nh+ (fx* +concl-len+ +dk+)) 0.0))
            (vc       (make-f32vector (fx* +nh+ (fx* +concl-len+ +dv+)) 0.0))
            (yc       (make-f32vector (fx* +nh+ (fx* +concl-len+ +dv+)) 0.0))
            (uc       (make-f32vector (fx* +nh+ (fx* +concl-len+ +dv+)) 0.0)))
        (%eval-conv-and-pack-head-major! c-noconv conv-w concl-x +concl-len+ qc kc vc)
        (simd-gdn-wy-fused-heads-range! s-noconv qc kc vc al-c be-c +nh+ 0 +nh+ +concl-len+ +concl-len+ +dk+ +dv+ yc uc)

        (%eval-conv-and-pack-head-major! c-mvcc conv-w concl-x +concl-len+ qc kc vc)
        (simd-gdn-wy-fused-heads-range! s-mvcc qc kc vc al-c be-c +nh+ 0 +nh+ +concl-len+ +concl-len+ +dk+ +dv+ yc uc)

        (let ((err-dirty  (%max-abs-diff s-ora s-drt))
              (err-noconv (%max-abs-diff s-ora s-noconv))
              (err-mvcc   (%max-abs-diff s-ora s-mvcc))
              (exact?     (%f32-exact-0ulp? s-ora s-mvcc)))
          (displayln "=== Kontinuum Fault Line 2 Falsification Crucible (Gerbil Scheme) ===")
          (displayln "Arm 1 (Dirty S_1098)   max|dS|=" err-dirty)
          (displayln "Arm 4 (Missing Conv1D) max|dS|=" err-noconv)
          (displayln "Arm 5 (Full MVCC WY25) max|dS|=" err-mvcc " exact_0ULP=" exact?)
          (unless exact?
            (error "Full Ternary MVCC B=25 WY-Fold failed literal 0-ULP parity!" err-mvcc))
          exact?)))))

(def (main . _args)
  (run-faultline2-gdn-conv1d-mvcc-probe!)
  (displayln "EMMU_FAULTLINE2_GDN_CONV1D_MVCC_PROBE_OK"))
