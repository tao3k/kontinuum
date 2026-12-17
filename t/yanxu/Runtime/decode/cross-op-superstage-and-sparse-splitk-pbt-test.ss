;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon PBT Verification Suite for Cross-Op Super-Stage Fusion
;;; (`GDN Conv1D+L2Norm`, `RMSNorm+MergeNormScale`, Wide-Wave `RMSNorm+Dual-Proj QK`)
;;; and Sparse-Aware Dyadic-Stable MIMO Split-K + `MOE_GU`/`MOE_DOWN` Class-4 Alignment
;;; (`t/yanxu/Runtime/decode/cross-op-superstage-and-sparse-splitk-pbt-test.ss`).
;;;
;;; Grounded in Lean 4 `CrossOpSuperstageAndSparseSplitKSafety.lean`
;;; (`LeanPoo.C4.VerifiedOrder` + 17 theorems + `[RED-NEG-CS-1..6]`):
;;;   1. Bit-exact `0-ULP` Metal 3 parity of `mg_gdn_conv1d_silu_l2norm_b` vs
;;;      standalone `mg_gdn_conv1d_silu_b + mg_gdn_l2norm_qk_b` across linear
;;;      `B in {1, 8}` (`ro_flag=0`), read-only linear `B=5` (`ro_flag=1`), and
;;;      Tree-WY `B=6` (`ro_flag=3`), verifying `Q`, `K`, unmodified `V`, AND
;;;      exact `conv_state` write/preserve semantics (`[RED-NEG-CS-1..2]`).
;;;   2. Bit-exact `0-ULP` Metal 3 parity of `mg_rmsnorm_merge_norm_scale_b` vs
;;;      standalone `mg_rmsnorm_b + mg_merge_norm_scale_b` across BOTH register-
;;;      resident `H = 2816` (`has_ls in {0,1}`, `B in {1,3,4,8}`) AND streaming
;;;      `H = 4608 > 4096` (`B = 3`).
;;;   3. Bit-exact `0-ULP` Metal 3 parity of wide-wave `RMSNorm + Dual-Proj QK`
;;;      (`has-v? = #f`, `Nv = 0`, `Ov = Ok`) across `B in {3,4,8,12}` verifying
;;;      static unreachability of the `V` branch (`[RED-NEG-CS-5]`).
;;;   4. Negative admissibility guards (`[RED-NEG-CS-1,3,4]`) & `save-r != 0`
;;;      snapshot-blit preservation in `SuperstageFusionRewriter.` + `pvm-match-wide-rmsnorm-qk-at`.
;;;   5. Sparse-aware dyadic-stable `mimo-sparse-topm-select-splits` + `MOE_GU` /
;;;      `MOE_DOWN_ACC` (`Q4_0`) 100% dyadic class-4 (`B = 4 -> 3`) tape cache hits
;;;      (`[RED-NEG-CS-6]`).

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-vm-ast
                 emit-persistent-megakernel-vm-msl)
        (only-in :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
                 crucible-seed-q4-0-weights-u8 crucible-seed-f32-vec)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-matcher
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/wavefront/mimo-sparse-topm-driver
        :std/sync/atomic)

(export cross-op-superstage-and-sparse-splitk-pbt-test)

(def +eps-f32-bits+ #x358637BD) ;; 1e-6f

(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))
(def (%cdiv a b) (quotient (+ a (- b 1)) b))

(def (%read-f32 prog bid n)
  (let ((out (make-f32vector n 0.0)))
    (gpu-prog-read-f32! prog bid 0 out n)
    out))

(def (%write-f32! prog bid v)
  (gpu-prog-write-f32! prog bid 0 v (f32vector-length v)))

(def (%all-0ulp? a b)
  (and (fx= (f32vector-length a) (f32vector-length b))
       (f32-bit-equal? a b)))

(def (%submit-and-wait! prog tape n-disps)
  (let ((tk (gpu-prog-submit-tape! prog tape n-disps)))
    (gpu-prog-wait-ticket! prog tk)
    (gpu-prog-release-tickets! prog)))

(def (%pack-q4-on-gpu! prog p-pack N K seed-box)
  (let* ((raw-u8 (crucible-seed-q4-0-weights-u8 N K 0.08 seed-box))
         (nt32   (%cdiv N 32))
         (nk64   (quotient K 64))
         (b-raw  (gpu-prog-alloc-raw-buf! prog (u8vector-length raw-u8) 0))
         (b-gpu  (gpu-prog-alloc-raw-buf! prog (* nt32 nk64 +q4gpu-tile-bytes+) 0))
         (tape   (make-u8vector +dev-disp-bytes+ 0)))
    (gpu-prog-write-u8! prog b-raw 0 raw-u8 (u8vector-length raw-u8))
    (pack-gpu-dispatch-256b!
      tape 0 +dev-disp-tg+ p-pack nt32 nk64 1 128 1 1
      `((0 ,(%h-dev b-raw)) (1 ,(%h-dev b-gpu)))
      `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
    (%submit-and-wait! prog tape 1)
    (gpu-prog-free-buf! prog b-raw)
    b-gpu))

;; Build a valid 40-u32 op record for synthetic matcher & encoder tests.
(def (%mk-op kind b1 b2 b3 w0 w1 dt0 p0 p1 p2 (p3 0) (f0 +eps-f32-bits+) (s0 0))
  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
    (u32vector-set! v 0 kind)
    (u32vector-set! v 1 b1)
    (u32vector-set! v 2 b2)
    (u32vector-set! v 3 b3)
    (u32vector-set! v 4 #xFFFFFFFF)
    (u32vector-set! v 5 #xFFFFFFFF)
    (u32vector-set! v 6 #xFFFFFFFF)
    (u32vector-set! v 9 w0)
    (u32vector-set! v 10 w1)
    (u32vector-set! v 17 dt0)
    (u32vector-set! v 25 p0)
    (u32vector-set! v 26 p1)
    (u32vector-set! v 27 p2)
    (u32vector-set! v 28 p3)
    (u32vector-set! v 33 f0)
    (u32vector-set! v 37 s0)
    v))

;; Build a synthetic `MgEmmuKvPlan` u32 buffer with branching tree ancestor masks.
;; Layout: `ancestor_mask[64]` = 128 u32s (64 u64s LE).
;; Nodes: 0 (root), 1<-0, 2<-1, 3<-0, 4<-3, 5<-4.
(def (%make-tree-plan-u32)
  (let ((v (make-u32vector 272 0)))
    (u32vector-set! v (* 0 2) #b000001)
    (u32vector-set! v (* 1 2) #b000011)
    (u32vector-set! v (* 2 2) #b000111)
    (u32vector-set! v (* 3 2) #b001001)
    (u32vector-set! v (* 4 2) #b011001)
    (u32vector-set! v (* 5 2) #b111001)
    v))

(def cross-op-superstage-and-sparse-splitk-pbt-test
  (test-suite "Cross-Op Super-Stage Fusion (`GDN Conv1D+L2`, `RMSNorm+Merge`, Wide `Dual-QK`) & Sparse Split-K PBT"

    ;; ========================================================================
    ;; Case 1: Live Metal 3 `0-ULP` Parity — `mg_gdn_conv1d_silu_l2norm_b`
    ;; ========================================================================
    (test-case "Live Metal 3 0-ULP parity: mg_gdn_conv1d_silu_l2norm_b across linear, RO, and Tree-WY"
      (let* ((prog (gpu-prog-create #f 256))
             (msl  (compose-graph-batch-msl-library)))
        (try
          (begin
            (check (>= (gpu-prog-load-library! prog 1 msl 1) 0) => #t)
            (let* ((p-conv (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0))
                 (p-l2   (gpu-prog-resolve-pso! prog 1 "mg_gdn_l2norm_qk_b" -1 0 0 0 0))
                 (p-fus  (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_l2norm_b" -1 0 0 0 0))
                 (n-ch   768)   ;; Q=256 (2*128), K=256 (2*128), V=256 (unmodified by L2)
                 (nk     2)
                 (dk     128)
                 (stride 1024)
                 (max-b  8)
                 (sbox   (make-atomic-box 202607))
                 (w-vec  (crucible-seed-f32-vec (* n-ch 4) 0.35 sbox))
                 (st-init (crucible-seed-f32-vec (* n-ch 4) 0.25 sbox))
                 (qkv-in (crucible-seed-f32-vec (* max-b stride) 0.85 sbox))
                 (tm-u32 (%make-tree-plan-u32))
                 (b-w    (gpu-prog-alloc-raw-buf! prog (* n-ch 4 4) 0))
                 (b-tm   (gpu-prog-alloc-raw-buf! prog (* 272 4) 0))
                 (b-q1   (gpu-prog-alloc-raw-buf! prog (* max-b stride 4) 0))
                 (b-st1  (gpu-prog-alloc-raw-buf! prog (* n-ch 4 4) 0))
                 (b-q2   (gpu-prog-alloc-raw-buf! prog (* max-b stride 4) 0))
                 (b-st2  (gpu-prog-alloc-raw-buf! prog (* n-ch 4 4) 0)))
            (check (and (>= p-conv 0) (>= p-l2 0) (>= p-fus 0)) => #t)
            (%write-f32! prog b-w w-vec)
            (gpu-prog-write-u32! prog b-tm 0 tm-u32 272)
            (for-each
              (lambda (cfg)
                (let* ((B       (car cfg))
                       (ro-flag (cadr cfg))
                       (ro?     (not (fx= (bitwise-and ro-flag 1) 0)))
                       (t-ref   (make-u8vector (* 2 +dev-disp-bytes+) 0))
                       (t-fus   (make-u8vector +dev-disp-bytes+ 0)))
                  (%write-f32! prog b-q1 qkv-in)
                  (%write-f32! prog b-st1 st-init)
                  (%write-f32! prog b-q2 qkv-in)
                  (%write-f32! prog b-st2 st-init)
                  ;; Reference 2-dispatch path: `mg_gdn_conv1d_silu_b` + `mg_gdn_l2norm_qk_b`
                  (pack-gpu-dispatch-256b!
                    t-ref 0 +dev-disp-threads+ p-conv n-ch 1 1 256 1 1
                    `((0 ,(%h-dev b-q1)) (1 ,(%h-dev b-st1)) (2 ,(%h-dev b-w)) (6 ,(%h-dev b-tm)))
                    `((3 ,(u32s->u8v-le (list n-ch))) (4 ,(u32s->u8v-le (list stride)))
                      (5 ,(u32s->u8v-le (list B)))    (7 ,(u32s->u8v-le (list ro-flag)))))
                  (pack-gpu-dispatch-256b!
                    t-ref 1 +dev-disp-tg+ p-l2 (* 2 nk) B 1 dk 1 1
                    `((0 ,(%h-dev b-q1)))
                    `((1 ,(u32s->u8v-le (list nk)))     (2 ,(u32s->u8v-le (list dk)))
                      (3 ,(u32s->u8v-le (list stride))) (4 ,(u32s->u8v-le (list +eps-f32-bits+)))))
                  (%submit-and-wait! prog t-ref 2)
                  ;; Fused 1-dispatch path: `mg_gdn_conv1d_silu_l2norm_b`
                  (pack-gpu-dispatch-256b!
                    t-fus 0 +dev-disp-tg+ p-fus (quotient n-ch dk) 1 1 dk 1 1
                    `((0 ,(%h-dev b-q2)) (1 ,(%h-dev b-st2)) (2 ,(%h-dev b-w)) (3 ,(%h-dev b-tm)))
                    `((4 ,(u32s->u8v-le (list n-ch)))   (5 ,(u32s->u8v-le (list stride)))
                      (6 ,(u32s->u8v-le (list B)))      (7 ,(u32s->u8v-le (list ro-flag)))
                      (8 ,(u32s->u8v-le (list nk)))     (9 ,(u32s->u8v-le (list dk)))
                      (10 ,(u32s->u8v-le (list +eps-f32-bits+)))))
                  (%submit-and-wait! prog t-fus 1)
                  (let ((out-ref (%read-f32 prog b-q1 (* B stride)))
                        (out-fus (%read-f32 prog b-q2 (* B stride)))
                        (st-ref  (%read-f32 prog b-st1 (* n-ch 4)))
                        (st-fus  (%read-f32 prog b-st2 (* n-ch 4))))
                    (check (%all-0ulp? out-ref out-fus) => #t)
                    (check (%all-0ulp? st-ref st-fus) => #t)
                    ;; `[RED-NEG-CS-2]`: RO mode must leave `conv_state` bit-identical to `st-init`
                    (when ro?
                      (check (%all-0ulp? st-init st-fus) => #t)))))
                '((1 0) (8 0) (5 1) (6 3)))))
          (finally (gpu-prog-close! prog)))))

    ;; ========================================================================
    ;; Case 2: Live Metal 3 `0-ULP` Parity — `mg_rmsnorm_merge_norm_scale_b`
    ;; ========================================================================
    (test-case "Live Metal 3 0-ULP parity: mg_rmsnorm_merge_norm_scale_b (register-resident H=2816 & streaming H=4608)"
      (let* ((prog (gpu-prog-create #f 256))
             (msl  (compose-graph-batch-msl-library)))
        (try
          (begin
            (check (>= (gpu-prog-load-library! prog 1 msl 1) 0) => #t)
            (let* ((p-rms (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
                 (p-mrg (gpu-prog-resolve-pso! prog 1 "mg_merge_norm_scale_b" -1 0 0 0 0))
                 (p-fus (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_merge_norm_scale_b" -1 0 0 0 0)))
            (check (and (>= p-rms 0) (>= p-mrg 0) (>= p-fus 0)) => #t)
            (for-each
              (lambda (cfg)
                (let* ((H      (car cfg))
                       (B      (cadr cfg))
                       (has-ls (caddr cfg))
                       (sbox   (make-atomic-box (+ 3030 H (* B 17) has-ls)))
                       (yd     (crucible-seed-f32-vec (* B H) 0.75 sbox))
                       (src-m  (crucible-seed-f32-vec (* B H) 0.90 sbox))
                       (x-init (crucible-seed-f32-vec (* B H) 0.50 sbox))
                       (w-m    (crucible-seed-f32-vec H 1.15 sbox))
                       (w-p    (crucible-seed-f32-vec H 0.95 sbox))
                       (ls-v   (f32vector 0.875))
                       (b-yd   (gpu-prog-alloc-raw-buf! prog (* B H 4) 0))
                       (b-sm   (gpu-prog-alloc-raw-buf! prog (* B H 4) 0))
                       (b-tmp  (gpu-prog-alloc-raw-buf! prog (* B H 4) 0))
                       (b-wm   (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                       (b-wp   (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                       (b-ls   (gpu-prog-alloc-raw-buf! prog 16 0))
                       (b-x1   (gpu-prog-alloc-raw-buf! prog (* B H 4) 0))
                       (b-x2   (gpu-prog-alloc-raw-buf! prog (* B H 4) 0))
                       (t-ref  (make-u8vector (* 2 +dev-disp-bytes+) 0))
                       (t-fus  (make-u8vector +dev-disp-bytes+ 0)))
                  (%write-f32! prog b-yd yd)
                  (%write-f32! prog b-sm src-m)
                  (%write-f32! prog b-wm w-m)
                  (%write-f32! prog b-wp w-p)
                  (%write-f32! prog b-ls ls-v)
                  (%write-f32! prog b-x1 x-init)
                  (%write-f32! prog b-x2 x-init)
                  ;; Reference 2-dispatch path: `mg_rmsnorm_b` + `mg_merge_norm_scale_b`
                  (pack-gpu-dispatch-256b!
                    t-ref 0 +dev-disp-tg+ p-rms B 1 1 256 1 1
                    `((0 ,(%h-dev b-sm)) (1 ,(%h-dev b-wm)) (2 ,(%h-dev b-tmp)))
                    `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-f32-bits+)))
                      (5 ,(u32s->u8v-le (list 1)))))
                  (pack-gpu-dispatch-256b!
                    t-ref 1 +dev-disp-tg+ p-mrg B 1 1 256 1 1
                    `((0 ,(%h-dev b-yd)) (1 ,(%h-dev b-tmp)) (2 ,(%h-dev b-wp))
                      (3 ,(%h-dev b-ls)) (4 ,(%h-dev b-x1)))
                    `((5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list +eps-f32-bits+)))
                      (7 ,(u32s->u8v-le (list has-ls)))))
                  (%submit-and-wait! prog t-ref 2)
                  ;; Fused 1-dispatch path: `mg_rmsnorm_merge_norm_scale_b`
                  (pack-gpu-dispatch-256b!
                    t-fus 0 +dev-disp-tg+ p-fus B 1 1 256 1 1
                    `((0 ,(%h-dev b-yd)) (1 ,(%h-dev b-sm)) (2 ,(%h-dev b-wm))
                      (3 ,(%h-dev b-wp)) (4 ,(%h-dev b-ls)) (5 ,(%h-dev b-x2)))
                    `((6 ,(u32s->u8v-le (list H))) (7 ,(u32s->u8v-le (list +eps-f32-bits+)))
                      (8 ,(u32s->u8v-le (list +eps-f32-bits+))) (9 ,(u32s->u8v-le (list has-ls)))))
                  (%submit-and-wait! prog t-fus 1)
                  (check (%all-0ulp? (%read-f32 prog b-x1 (* B H))
                                     (%read-f32 prog b-x2 (* B H)))
                         => #t)))
              '((2816 1 1) (2816 3 1) (2816 4 0) (2816 8 1) (4608 3 1)))))
          (finally (gpu-prog-close! prog)))))

    ;; ========================================================================
    ;; Case 3: Live Metal 3 `0-ULP` Parity — Wide-Wave `RMSNorm + Dual-Proj QK` (`Nv = 0`)
    ;; ========================================================================
    (test-case "Live Metal 3 0-ULP parity: wide-wave RMSNorm+Dual-Proj QK (Nv=0, Ov=Ok, V branch unreachable)"
      (let* ((prog  (gpu-prog-create #f 256))
             (msl1  (compose-graph-batch-msl-library))
             (msl7  (emit-persistent-megakernel-vm-msl)))
        (try
          (begin
            (check (>= (gpu-prog-load-library! prog 1 msl1 1) 0) => #t)
            (check (>= (gpu-prog-load-library! prog 7 msl7 1) 0) => #t)
            (let* ((p-pack (gpu-prog-resolve-pso! prog 1 "mg_pack_q4_gpu_tile" -1 0 0 0 0))
                 (p-rms  (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
                 (p-lm8  (gpu-prog-resolve-pso! prog 1 "mg_qmm_q4gpu_m8" -1 0 0 0 0))
                 (p-lm16 (gpu-prog-resolve-pso! prog 1 "mg_qmm_q4gpu_m16" -1 0 0 0 0))
                 (p-q8   (gpu-prog-resolve-pso! prog 7 "kont_direct_rmsnorm_qkv_vm_q4gpu_m8" -1 0 0 0 0))
                 (p-q16  (gpu-prog-resolve-pso! prog 7 "kont_direct_rmsnorm_qkv_vm_q4gpu_m16" -1 0 0 0 0))
                 (H      256) (Nq 128) (Nk 128) (max-b 12)
                 (sbox   (make-atomic-box 7711))
                 (bg-q   (%pack-q4-on-gpu! prog p-pack Nq H sbox))
                 (bg-k   (%pack-q4-on-gpu! prog p-pack Nk H sbox))
                 (x-vec  (crucible-seed-f32-vec (* max-b H) 0.90 sbox))
                 (wn-vec (crucible-seed-f32-vec H 1.10 sbox))
                 (b-x    (gpu-prog-alloc-raw-buf! prog (* max-b H 4) 0))
                 (b-xn   (gpu-prog-alloc-raw-buf! prog (* max-b H 4) 0))
                 (b-wn   (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                 (b-oq1  (gpu-prog-alloc-raw-buf! prog (* max-b Nq 4) 0))
                 (b-ok1  (gpu-prog-alloc-raw-buf! prog (* max-b Nk 4) 0))
                 (b-oq2  (gpu-prog-alloc-raw-buf! prog (* max-b Nq 4) 0))
                 (b-ok2  (gpu-prog-alloc-raw-buf! prog (* max-b Nk 4) 0)))
            (check (and (>= p-q8 0) (>= p-q16 0)) => #t)
            (%write-f32! prog b-x x-vec)
            (%write-f32! prog b-wn wn-vec)
            (for-each
              (lambda (B)
                (let* ((m8?   (fx<= B 8))
                       (p-l   (if m8? p-lm8 p-lm16))
                       (p-q   (if m8? p-q8 p-q16))
                       (gx    (+ (%cdiv Nq 64) (%cdiv Nk 64)))
                       (t-ref (make-u8vector (* 3 +dev-disp-bytes+) 0))
                       (t-fus (make-u8vector +dev-disp-bytes+ 0)))
                  ;; Reference: `mg_rmsnorm_b` + `mg_qmm_q4gpu` Q + `mg_qmm_q4gpu` K
                  (pack-gpu-dispatch-256b!
                    t-ref 0 +dev-disp-tg+ p-rms B 1 1 256 1 1
                    `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-wn)) (2 ,(%h-dev b-xn)))
                    `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-f32-bits+)))
                      (5 ,(u32s->u8v-le (list 1)))))
                  (pack-gpu-dispatch-256b!
                    t-ref 1 +dev-disp-tg+ p-l (%cdiv Nq 64) 1 1 256 1 1
                    `((0 ,(%h-dev bg-q)) (1 ,(%h-dev b-xn)) (2 ,(%h-dev b-oq1)))
                    `((3 ,(u32s->u8v-le (list Nq))) (4 ,(u32s->u8v-le (list H)))
                      (5 ,(u32s->u8v-le (list B)))  (6 ,(u32s->u8v-le (list 0))) (7 ,(u32s->u8v-le (list 0)))))
                  (pack-gpu-dispatch-256b!
                    t-ref 2 +dev-disp-tg+ p-l (%cdiv Nk 64) 1 1 256 1 1
                    `((0 ,(%h-dev bg-k)) (1 ,(%h-dev b-xn)) (2 ,(%h-dev b-ok1)))
                    `((3 ,(u32s->u8v-le (list Nk))) (4 ,(u32s->u8v-le (list H)))
                      (5 ,(u32s->u8v-le (list B)))  (6 ,(u32s->u8v-le (list 0))) (7 ,(u32s->u8v-le (list 0)))))
                  (%submit-and-wait! prog t-ref 3)
                  ;; Fused Dual-QK (`Nv = 0`, `Wv = Wk`, `Ov = Ok`): V branch statically unreachable!
                  (pack-gpu-dispatch-256b!
                    t-fus 0 +dev-disp-tg+ p-q gx 1 1 256 1 1
                    `((0 ,(%h-dev bg-q)) (1 ,(%h-dev bg-k)) (2 ,(%h-dev bg-k))
                      (3 ,(%h-dev b-x))  (4 ,(%h-dev b-wn))
                      (5 ,(%h-dev b-oq2)) (6 ,(%h-dev b-ok2)) (7 ,(%h-dev b-ok2)))
                    `((8 ,(u32s->u8v-le (list H)))   (9 ,(u32s->u8v-le (list Nq)))
                      (10 ,(u32s->u8v-le (list Nk))) (11 ,(u32s->u8v-le (list 0)))
                      (12 ,(u32s->u8v-le (list B)))  (13 ,(u32s->u8v-le (list 0)))
                      (14 ,(u32s->u8v-le (list +eps-f32-bits+)))))
                  (%submit-and-wait! prog t-fus 1)
                  (check (%all-0ulp? (%read-f32 prog b-oq1 (* B Nq)) (%read-f32 prog b-oq2 (* B Nq))) => #t)
                  (check (%all-0ulp? (%read-f32 prog b-ok1 (* B Nk)) (%read-f32 prog b-ok2 (* B Nk))) => #t)))
              '(3 4 8 12))))
          (finally (gpu-prog-close! prog)))))

    ;; ========================================================================
    ;; Case 4: Matcher Admissibility Negative Guards (`[RED-NEG-CS-1,3,4,5]`,
    ;;         `[RED-NEG-SR-1..3]`) & Pre-Rewrite `save-r != 0` GDN Snapshot Ordering
    ;; ========================================================================
    (test-case "Matcher negative guards ([RED-NEG-CS-1,3,4,5],[RED-NEG-SR-1..3]) and pre-rewrite save-r != 0 GDN snapshots"
      (let* ((mk-tenc
               (lambda (ops-vec (save-r 0) (n-recur 1))
                 (new-graph-tape-encoder
                   (vector-length ops-vec)
                   (lambda (i dst)
                     (let ((src (vector-ref ops-vec i)))
                       (do ((k 0 (+ k 1))) ((>= k +gpu-op-meta-u32s+))
                         (u32vector-set! dst k (u32vector-ref src k)))))
                   (lambda (_slot _nm _sk _ht _tt _hb _b64) 10)
                   (lambda (_u8 _n) 0)
                   (lambda (ws)
                     (u32vector-set! ws 0 save-r)
                     (u32vector-set! ws 1 0)
                     (u32vector-set! ws 2 n-recur)
                     (u32vector-set! ws 3 0))
                   DispatchPolicy.
                   (lambda () (vector 1 2 3 4 (vector 40) (vector 50) (vector) '() 5))))))
        ;; Reject `dk = 64` and `2*nk*dk > n_ch` (`[RED-NEG-CS-1]`)
        (let* ((bad-gdn1 (vector (%mk-op 17 17 30 #xFFFFFFFF 7 #xFFFFFFFF 0 8192 0 0 0 0 32768)
                                 (%mk-op 18 17 #xFFFFFFFF #xFFFFFFFF #xFFFFFFFF #xFFFFFFFF 0 16 64 0 0 +eps-f32-bits+ 32768)))
               (bad-gdn2 (vector (%mk-op 17 17 30 #xFFFFFFFF 7 #xFFFFFFFF 0 4096 0 0 0 0 16384)
                                 (%mk-op 18 17 #xFFFFFFFF #xFFFFFFFF #xFFFFFFFF #xFFFFFFFF 0 17 128 0 0 +eps-f32-bits+ 16384)))
               (ok-gdn   (vector (%mk-op 17 17 30 #xFFFFFFFF 7 #xFFFFFFFF 0 8192 0 0 0 0 32768)
                                 (%mk-op 18 17 #xFFFFFFFF #xFFFFFFFF #xFFFFFFFF #xFFFFFFFF 0 16 128 0 0 +eps-f32-bits+ 32768)
                                 (%mk-op 19 17 31 #xFFFFFFFF #xFFFFFFFF #xFFFFFFFF 0 16 128 0 0 0 32768)))
               ;; Reject live `b_tmp=23` (`[RED-NEG-CS-3]`), `b_tmp == yd` (`[RED-NEG-CS-3]`), `src_m == x_dst` (`[RED-NEG-CS-4]`)
               (bad-mrg1 (vector (%mk-op 1 22 23 #xFFFFFFFF 22 #xFFFFFFFF 0 2816 0 0)
                                 (%mk-op 3 17 23 8 23 24 0 2816 0 0)
                                 (%mk-op 4 23 14 #xFFFFFFFF 25 #xFFFFFFFF 2 2816 2816 0)))
               (bad-mrg2 (vector (%mk-op 1 22 17 #xFFFFFFFF 22 #xFFFFFFFF 0 2816 0 0)
                                 (%mk-op 3 17 17 8 23 24 0 2816 0 0)))
               (bad-mrg3 (vector (%mk-op 1 8 23 #xFFFFFFFF 22 #xFFFFFFFF 0 2816 0 0)
                                 (%mk-op 3 17 23 8 23 24 0 2816 0 0)))
               (ok-mrg   (vector (%mk-op 1 22 23 #xFFFFFFFF 22 #xFFFFFFFF 0 2816 0 0)
                                 (%mk-op 3 17 23 8 23 24 0 2816 0 0)))
               ;; Router dual-norm negative guards (`[RED-NEG-SR-2]` eps mismatch, `[RED-NEG-SR-3]` alias & flags=0)
               (bad-rd-eps (vector (%mk-op 8 8 19 20 16 17 0 2816 128 8 1 +eps-f32-bits+)
                                   (%mk-op 1 8 18 #xFFFFFFFF 19 #xFFFFFFFF 0 2816 0 0 0 #x3727C5AC)))
               (bad-rd-ali (vector (%mk-op 8 8 19 20 16 17 0 2816 128 8 1 +eps-f32-bits+)
                                   (%mk-op 1 8 8 #xFFFFFFFF 19 #xFFFFFFFF 0 2816 0 0 0 +eps-f32-bits+)))
               (bad-rd-flg (vector (%mk-op 8 8 19 20 16 17 0 2816 128 8 0 +eps-f32-bits+)
                                   (%mk-op 1 8 18 #xFFFFFFFF 19 #xFFFFFFFF 0 2816 0 0 0 +eps-f32-bits+)))
               (ok-rd      (vector (%mk-op 8 8 19 20 16 17 0 2816 128 8 1 +eps-f32-bits+)
                                   (%mk-op 1 8 18 #xFFFFFFFF 19 #xFFFFFFFF 0 2816 0 0 0 +eps-f32-bits+))))
          (u32vector-set! (vector-ref ok-gdn 2) 38 65536)
          (check (superstage-fusion-bank-plan-gdn-conv-l2 (superstage-fusion-bank-discover! (mk-tenc bad-gdn1))) => 0)
          (check (superstage-fusion-bank-plan-gdn-conv-l2 (superstage-fusion-bank-discover! (mk-tenc bad-gdn2))) => 0)
          (check (superstage-fusion-bank-plan-gdn-conv-l2 (superstage-fusion-bank-discover! (mk-tenc ok-gdn))) => 1)
          (check (superstage-fusion-bank-plan-rmsnorm-merge (superstage-fusion-bank-discover! (mk-tenc bad-mrg1))) => 0)
          (check (superstage-fusion-bank-plan-rmsnorm-merge (superstage-fusion-bank-discover! (mk-tenc bad-mrg2))) => 0)
          (check (superstage-fusion-bank-plan-rmsnorm-merge (superstage-fusion-bank-discover! (mk-tenc bad-mrg3))) => 0)
          (check (superstage-fusion-bank-plan-rmsnorm-merge (superstage-fusion-bank-discover! (mk-tenc ok-mrg))) => 1)
          (check (superstage-fusion-bank-plan-router-dual (superstage-fusion-bank-discover! (mk-tenc bad-rd-eps))) => 0)
          (check (superstage-fusion-bank-plan-router-dual (superstage-fusion-bank-discover! (mk-tenc bad-rd-ali))) => 0)
          (check (superstage-fusion-bank-plan-router-dual (superstage-fusion-bank-discover! (mk-tenc bad-rd-flg))) => 0)
          (check (superstage-fusion-bank-plan-router-dual (superstage-fusion-bank-discover! (mk-tenc ok-rd))) => 1)
          ;; Verify `save-r != 0` emits BOTH pre-rewrite snapshot blits BEFORE fused `mg_gdn_conv1d_silu_l2norm_b`
          ;; AND advances `gdn-idx` `0 -> 1` (`sr_presnap_preserves_rollback_state`)!
          (let* ((tenc-s (mk-tenc ok-gdn 1 1))
                 (stk    (create-c4-rewriter-stack))
                 (bank   (c4-rewriter-stack-attach-superstage! stk tenc-s)))
            (check (superstage-fusion-bank? bank) => #t)
            (let-values (((tape-u8 nd _sr) (graph-tape-compile-or-patch-range! tenc-s 0 2 8 0 #t 0)))
              (check (superstage-fusion-bank-gdn-conv-l2-hits bank) => 1)
              (check (graph-tape-encoder-gdn-idx tenc-s) => 1)
              (check nd => 3)
              (check (u8vector-ref tape-u8 0) => +gpu-disp-blit-copy+)
              (check (u8vector-ref tape-u8 +gpu-disp-bytes+) => +gpu-disp-blit-copy+)
              (check (u8vector-ref tape-u8 (* 2 +gpu-disp-bytes+)) => +gpu-disp-tg+)))
          ;; Verify `pvm-match-wide-rmsnorm-qk-at` (`Nv = 0`) + negative guards
          (let* ((ops-ok  (vector (%mk-op 1 8 9 #xFFFFFFFF 4 #xFFFFFFFF 0 2816 0 0)
                                  (%mk-op 4 9 10 #xFFFFFFFF 7 #xFFFFFFFF 2 4096 2816 0)
                                  (%mk-op 4 9 11 #xFFFFFFFF 8 #xFFFFFFFF 2 2048 2816 0)))
                 (ops-liv (vector (%mk-op 1 8 9 #xFFFFFFFF 4 #xFFFFFFFF 0 2816 0 0)
                                  (%mk-op 4 9 10 #xFFFFFFFF 7 #xFFFFFFFF 2 4096 2816 0)
                                  (%mk-op 4 9 11 #xFFFFFFFF 8 #xFFFFFFFF 2 2048 2816 0)
                                  (%mk-op 4 9 12 #xFFFFFFFF 9 #xFFFFFFFF 2 2048 2816 0)))
                 (ops-ali (vector (%mk-op 1 8 9 #xFFFFFFFF 4 #xFFFFFFFF 0 2816 0 0)
                                  (%mk-op 4 9 8 #xFFFFFFFF 7 #xFFFFFFFF 2 4096 2816 0)
                                  (%mk-op 4 9 11 #xFFFFFFFF 8 #xFFFFFFFF 2 2048 2816 0)))
                 (m-ok    (pvm-match-wide-rmsnorm-qk-at (lambda (i) (vector-ref ops-ok i)) 0 3)))
            (check (pvm-qkv-match? m-ok) => #t)
            (check (pvm-qkv-match-Nv m-ok) => 0)
            (check (pvm-match-wide-rmsnorm-qk-at (lambda (i) (vector-ref ops-liv i)) 0 4) => #f)
            (check (pvm-match-wide-rmsnorm-qk-at (lambda (i) (vector-ref ops-ali i)) 0 3) => #f)))))

    ;; ========================================================================
    ;; Case 5: Sparse-Aware Dyadic-Stable Split-K + `MOE_GU`/`MOE_DOWN` Class-4
    ;;         Dyadic Caching (`[RED-NEG-CS-6]`)
    ;; ========================================================================
    (test-case "Sparse-aware dyadic Split-K (4K->P=4, 32K->P=8) and Q4_0 MOE_GU/MOE_DOWN class-4 B=4->3 cache hit"
      ;; OpenJEV-4B M2 Pro (`gpu-cores=19, base-tgs=8` at `B=5..8`):
      (check (mimo-sparse-topm-select-splits 4096 16 gpu-cores: 19 base-tgs: 8 sparse?: #t top-m: 16) => 4)
      (check (mimo-sparse-topm-select-splits 32768 16 gpu-cores: 19 base-tgs: 8 sparse?: #t top-m: 32) => 8)
      (check (mimo-sparse-topm-select-splits 4096 16 gpu-cores: 19 base-tgs: 8 sparse?: #f top-m: 16) => 16)
      ;; Synthetic Gemma-4 `Q4_0` MoE + `RouterDualNorm` + `RMSNorm+Merge` graph:
      ;; compile `B=4` then patch `B=3` -> ZERO extra misses, AND `plan-router-dual = 1`!
      (let* ((ops (vector (%mk-op 8 8 19 20 16 17 0 2816 128 8 1 +eps-f32-bits+)   ;; ROUTER_TOPK
                          (%mk-op 1 8 18 #xFFFFFFFF 19 #xFFFFFFFF 0 2816 0 0 0 +eps-f32-bits+) ;; Pre-MoE RMSNORM
                          (%mk-op 9 18 19 21 20 #xFFFFFFFF 2 2816 704 8 0)         ;; MOE_GU (Q4_0, non-split)
                          (%mk-op 10 21 19 20 21 #xFFFFFFFF 2 2816 704 8 0)        ;; MOE_DOWN_ACC (Q4_0)
                          (%mk-op 1 22 23 #xFFFFFFFF 22 #xFFFFFFFF 0 2816 0 0)     ;; RMSNORM (dead b23)
                          (%mk-op 3 17 23 8 23 24 0 2816 0 0)))                    ;; MERGE_NORM_SCALE
             (tenc (new-graph-tape-encoder
                     (vector-length ops)
                     (lambda (i dst)
                       (let ((src (vector-ref ops i)))
                         (do ((k 0 (+ k 1))) ((>= k +gpu-op-meta-u32s+))
                           (u32vector-set! dst k (u32vector-ref src k)))))
                     (lambda (_slot _nm _sk _ht _tt _hb _b64) 7)
                     (lambda (_u8 _n) 0)
                     (lambda (ws) (u32vector-set! ws 0 0) (u32vector-set! ws 1 0))
                     DispatchPolicy.
                     (lambda () (vector 1 2 3 4 (vector) (vector) (vector) '() 5))))
             (stk  (create-c4-rewriter-stack))
             (bank (c4-rewriter-stack-attach-superstage! stk tenc)))
        (check (superstage-fusion-bank? bank) => #t)
        (check (superstage-fusion-bank-plan-router-dual bank) => 1)
        (check (superstage-fusion-bank-plan-rmsnorm-merge bank) => 1)
        (let-values (((_u4 _n4 _s4) (graph-tape-compile-or-patch-range! tenc 0 6 4 0 #t 0)))
          (let ((h0 (graph-tape-encoder-cache-hits tenc))
                (m0 (graph-tape-encoder-cache-misses tenc)))
            (let-values (((_u3 _n3 _s3) (graph-tape-compile-or-patch-range! tenc 0 6 3 0 #t 0)))
              (check (- (graph-tape-encoder-cache-hits tenc) h0) => 1)
              (check (- (graph-tape-encoder-cache-misses tenc) m0) => 0)
              (check (superstage-fusion-bank-router-dual-hits bank) => 1)
              (check (superstage-fusion-bank-rmsnorm-merge-hits bank) => 1)
              (check (graph-tape-encoder-last-k tenc) => 8))))
        ;; Verify graded-K (`akb = 4 < K = 8`) + `moe-rho-buf` (`mg_router_sel_mass_b`)
        (graph-tape-set-moe-rho-buf! tenc 60)
        (let-values (((_u2 _n2 _s2) (graph-tape-compile-or-patch-range! tenc 0 6 2 0 #t 4)))
          (check (graph-tape-encoder-last-k tenc) => 4)
          (check (graph-tape-encoder-moe-router-seen tenc) => 1))))

    ;; ========================================================================
    ;; Case 6: Live Metal 3 `0-ULP` Parity — `mg_router_dual_norm_b` vs
    ;;         2-Barrier SIMD `mg_router_norm_b` + `mg_rmsnorm_b`
    ;; ========================================================================
    (test-case "Live Metal 3 0-ULP parity: mg_router_dual_norm_b vs mg_router_norm_b + mg_rmsnorm_b (H=2816 reg + H=4608 stream)"
      (let* ((prog (gpu-prog-create #f 256))
             (msl  (compose-graph-batch-msl-library)))
        (try
          (begin
            (check (>= (gpu-prog-load-library! prog 1 msl 1) 0) => #t)
            (let* ((p-rn   (gpu-prog-resolve-pso! prog 1 "mg_router_norm_b" -1 0 0 0 0))
                 (p-rms  (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
                 (p-dual (gpu-prog-resolve-pso! prog 1 "mg_router_dual_norm_b" -1 0 0 0 0))
                 (sbox   (make-atomic-box 9931)))
            (check (and (>= p-rn 0) (>= p-rms 0) (>= p-dual 0)) => #t)
            (for-each
              (lambda (cfg)
                (let* ((H       (car cfg))
                       (B       (cadr cfg))
                       (n       (* B H))
                       (x-vec   (crucible-seed-f32-vec n 1.25 sbox))
                       (rs-vec  (crucible-seed-f32-vec H 1.05 sbox))
                       (wm-vec  (crucible-seed-f32-vec H 0.95 sbox))
                       (b-x     (gpu-prog-alloc-raw-buf! prog (* n 4) 0))
                       (b-rs    (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                       (b-wm    (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                       (b-hr1   (gpu-prog-alloc-raw-buf! prog (* n 4) 0))
                       (b-ym1   (gpu-prog-alloc-raw-buf! prog (* n 4) 0))
                       (b-hr2   (gpu-prog-alloc-raw-buf! prog (* n 4) 0))
                       (b-ym2   (gpu-prog-alloc-raw-buf! prog (* n 4) 0))
                       (rp      (u32s->u8v-le (list H 128 8 1 +eps-f32-bits+)))
                       (t-ref   (make-u8vector (* 2 +dev-disp-bytes+) 0))
                       (t-fus   (make-u8vector +dev-disp-bytes+ 0)))
                  (%write-f32! prog b-x x-vec)
                  (%write-f32! prog b-rs rs-vec)
                  (%write-f32! prog b-wm wm-vec)
                  ;; Reference: upgraded 2-barrier SIMD `mg_router_norm_b` + `mg_rmsnorm_b`
                  (pack-gpu-dispatch-256b!
                    t-ref 0 +dev-disp-tg+ p-rn B 1 1 256 1 1
                    `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-rs)) (2 ,(%h-dev b-hr1)))
                    `((3 ,rp)))
                  (pack-gpu-dispatch-256b!
                    t-ref 1 +dev-disp-tg+ p-rms B 1 1 256 1 1
                    `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-wm)) (2 ,(%h-dev b-ym1)))
                    `((3 ,(u32s->u8v-le (list H)))
                      (4 ,(u32s->u8v-le (list +eps-f32-bits+)))
                      (5 ,(u32s->u8v-le (list 1)))))
                  (%submit-and-wait! prog t-ref 2)
                  ;; Fused single-pass `mg_router_dual_norm_b`
                  (pack-gpu-dispatch-256b!
                    t-fus 0 +dev-disp-tg+ p-dual B 1 1 256 1 1
                    `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-rs)) (2 ,(%h-dev b-wm))
                      (3 ,(%h-dev b-hr2)) (4 ,(%h-dev b-ym2)))
                    `((5 ,rp)))
                  (%submit-and-wait! prog t-fus 1)
                  (check (%all-0ulp? (%read-f32 prog b-hr1 n) (%read-f32 prog b-hr2 n)) => #t)
                  (check (%all-0ulp? (%read-f32 prog b-ym1 n) (%read-f32 prog b-ym2 n)) => #t)))
              '((2816 1) (2816 8) (4608 4)))))
          (finally (gpu-prog-close! prog)))))))
