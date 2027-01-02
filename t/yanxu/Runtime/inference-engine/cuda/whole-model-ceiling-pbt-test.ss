;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Whole-Model `35B-A3B` Hardware-Ceiling
;;; Saturation (`128-bit uint4` + SMEM `Q8_1` Fused4/ShExp/MoE, Warp-Register
;;; Router Top-K, Zero-Spill OOPP Decode, Fused RMSNorm+Q8_1, `bit 56` L2 Pin)
;;; & Live `VCE-1` Exact `0-ULP` Seeded Progressive Bitplane LM-Head
;;; (`REQ-EDVM-65`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-put-f32-le! u8-ref-f32-le u8-ref-u32-le u32s->u8v-le)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-fused-ops
                 build-cuda-whole-model-fused-ops-cst render-cuda-whole-model-fused-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/vce-exact-lmhead
                 build-cuda-vce-exact-lmhead-cst render-cuda-vce-exact-lmhead-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/dp4a-quant-kernels
                 render-cuda-dp4a-quant-kernels-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-1cb-ops
                 render-cuda-whole-model-1cb-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/resident-graph
                 +cuda-l2-persist-flag+ cuda-pin-buffer-l2!)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!
                 blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket!
                 blind-gpu-dev-release-tickets!))

(export cuda-whole-model-ceiling-pbt-test)

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx> nn hn) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i nn) hn) #f)
              ((string=? (substring hay i (fx+ i nn)) needle) #t)
              (else (lp (fx+ i 1))))))))

(def (%f32->u32 x) (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def cuda-whole-model-ceiling-pbt-test
  (test-suite "Whole-Model 35B-A3B Ceiling Saturation & VCE-1 0-ULP LM-Head PBT (REQ-EDVM-65)"

    (test-case "Fused Hardware-Ceiling & VCE-1 Exact LM-Head CSTs pass Audit0ULP & 0 SMEM hazards"
      (let* ((c1 (build-cuda-whole-model-fused-ops-cst))
             (c2 (build-cuda-vce-exact-lmhead-cst))
             (s1 (render-cuda-whole-model-fused-ops-source))
             (s2 (render-cuda-vce-exact-lmhead-source))
             (r1 (analyze-c-tree-resources c1))
             (r2 (analyze-c-tree-resources c2)))
        (check (c-tree-validate! c1) => #t)
        (check (c-tree-validate! c2) => #t)
        (check (c-tree-audit-0ulp-clean? c1) => #t)
        (check (c-tree-audit-0ulp-clean? c2) => #t)
        (check (null? (c-tree-resource-report-smem-hazards r1)) => #t)
        (check (null? (c-tree-resource-report-smem-hazards r2)) => #t)
        (check (%has? s1 "kont_cuda_rmsnorm_q8_1_f32") => #t)
        (check (%has? s1 "kont_cuda_gdn_rmsnorm_gated_q8_1_f32") => #t)
        (check (%has? s1 "kont_cuda_oopp_gqa_decode_q8_1_f32") => #t)
        (check (%has? s1 "kont_cuda_q8_0_fused4_f32") => #t)
        (check (%has? s1 "kont_cuda_shexp_q8_0_gu_swiglu_f32") => #t)
        (check (%has? s1 "kont_cuda_shexp_q8_0_down_inline_q8_f32") => #t)
        (check (%has? s2 "kont_cuda_vce_build_q2msb_f32") => #t)
        (check (%has? s2 "kont_cuda_vce_screen_q2msb_f32") => #t)
        (check (%has? s2 "kont_cuda_vce_seed_exact_q6k_f32") => #t)
        (check (%has? s2 "kont_cuda_vce_compact_survivors_f32") => #t)
        (check (%has? s2 "kont_cuda_vce_verify_survivors_q6k_f32") => #t)
        (check (%has? s1 "FlashAttention") => #f)
        (check (%has? s2 "FlashDecoding") => #f)
        (check (= +cuda-l2-persist-flag+ #x0100000000000000) => #t)))

    (test-case "Live Linux CUDA execution: Fused RMSNorm+Q8_1 0-ULP parity, Warp Top-K & bit-56 L2 pin"
      (cond-expand
        (linux
         (dock-blind-gpu-device-capability!)
         (let ((dev (blind-gpu-dev-create)))
           (when dev
             (unwind-protect
               (let* ((rc0 (blind-gpu-dev-load-library! dev 0 (render-cuda-dp4a-quant-kernels-source) 0))
                      (rc2 (blind-gpu-dev-load-library! dev 2 (render-cuda-whole-model-1cb-ops-source) 0))
                      (rc3 (blind-gpu-dev-load-library! dev 3 (render-cuda-whole-model-fused-ops-source) 0))
                      (rc4 (blind-gpu-dev-load-library! dev 4 (render-cuda-vce-exact-lmhead-source) 0))
                      (p-q81   (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_quantize_q8_1_f32" 0 0 0 0))
                      (p-rms   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_rmsnorm_f32" 0 0 0 0))
                      (p-rtr   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_router_topk_shexp_f32" 0 0 0 0))
                      (p-rmsq8 (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_rmsnorm_q8_1_f32" 0 0 0 0))
                      (p-vver  (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_verify_survivors_q6k_f32" 0 0 0 0)))
                 (check (fx= rc0 0) => #t) (check (fx= rc2 0) => #t)
                 (check (fx= rc3 0) => #t) (check (fx= rc4 0) => #t)
                 (check (fx>= p-rmsq8 0) => #t) (check (fx>= p-vver 0) => #t)
                 ;; 1. Verify fused `RMSNorm+Q8_1` produces bit-for-bit `0-ULP` identical Q8_1 bytes vs separate!
                 (let* ((H 2048) (qbytes (* (fxquotient H 32) 40))
                        (bx (blind-gpu-dev-alloc-buf! dev (* H 4) 0))
                        (bw (blind-gpu-dev-alloc-buf! dev (* H 4) 0))
                        (by (blind-gpu-dev-alloc-buf! dev (* H 4) 0))
                        (by2 (blind-gpu-dev-alloc-buf! dev (* H 4) 0))
                        (bq1 (blind-gpu-dev-alloc-buf! dev qbytes 0))
                        (bq2 (blind-gpu-dev-alloc-buf! dev qbytes 0))
                        (xv (make-u8vector (* H 4) 0)) (wv (make-u8vector (* H 4) 0))
                        (tape (make-u8vector (* 3 256) 0))
                        (eps-u (%f32->u32 1e-6)))
                   (check (cuda-pin-buffer-l2! dev bq2 qbytes 1000) => 0)
                   (let lp ((i 0))
                     (when (fx< i H)
                       (u8-put-f32-le! xv (* i 4) (* 0.01 (- (modulo (* i 37) 101) 50)))
                       (u8-put-f32-le! wv (* i 4) (+ 0.5 (* 0.002 (modulo i 251))))
                       (lp (fx+ i 1))))
                   (blind-gpu-dev-write-buf! dev bx 0 xv (u8vector-length xv))
                   (blind-gpu-dev-write-buf! dev bw 0 wv (u8vector-length wv))
                   (pack-gpu-dispatch-256b! tape 0 0 p-rms 1 1 1 256 1 1
                     (list (list 0 bx) (list 1 bw) (list 2 by)) (list (list 3 (u32s->u8v-le (list H eps-u)))))
                   (pack-gpu-dispatch-256b! tape 1 0 p-q81 (fxquotient H 32) 1 1 32 1 1
                     (list (list 0 by) (list 1 bq1)) (list (list 2 (u32s->u8v-le (list 1 H)))))
                   (pack-gpu-dispatch-256b! tape 2 0 p-rmsq8 1 1 1 256 1 1
                     (list (list 0 bx) (list 1 bw) (list 2 by2) (list 3 bq2))
                     (list (list 4 (u32s->u8v-le (list H 1 1 eps-u)))))
                   (let ((tk (blind-gpu-dev-submit-tape! dev tape 3)))
                     (check (fx>= tk 0) => #t)
                     (check (blind-gpu-dev-wait-ticket! dev tk) => 0)
                     (blind-gpu-dev-release-tickets! dev))
                   (let ((o1 (make-u8vector qbytes 0)) (o2 (make-u8vector qbytes 0)))
                     (blind-gpu-dev-read-buf! dev bq1 0 o1 qbytes)
                     (blind-gpu-dev-read-buf! dev bq2 0 o2 qbytes)
                     (check (equal? o1 o2) => #t)))
                 ;; 2. Verify 1-warp parallel `kont_cuda_router_topk_shexp_f32` finds exact Top-8 planted experts
                 (let* ((ne 256) (tk 8)
                        (bl (blind-gpu-dev-alloc-buf! dev (* ne 4) 0))
                        (bi (blind-gpu-dev-alloc-buf! dev (* tk 4) 0))
                        (bw (blind-gpu-dev-alloc-buf! dev (* tk 4) 0))
                        (lv (make-u8vector (* ne 4) 0))
                        (planted '(200 17 255 3 128 64 99 42))
                        (tape (make-u8vector 256 0)))
                   (let lp ((i 0))
                     (when (fx< i ne) (u8-put-f32-le! lv (* i 4) -5.0) (lp (fx+ i 1))))
                   (let lp ((xs planted) (s 20.0))
                     (when (pair? xs)
                       (u8-put-f32-le! lv (* (car xs) 4) s)
                       (lp (cdr xs) (- s 1.0))))
                   (blind-gpu-dev-write-buf! dev bl 0 lv (u8vector-length lv))
                   (pack-gpu-dispatch-256b! tape 0 0 p-rtr 1 1 1 32 1 1
                     (list (list 0 bl) (list 1 bi) (list 2 bw))
                     (list (list 3 (u32s->u8v-le (list 2048 ne tk)))))
                   (let ((tkid (blind-gpu-dev-submit-tape! dev tape 1)))
                     (check (fx>= tkid 0) => #t)
                     (check (blind-gpu-dev-wait-ticket! dev tkid) => 0)
                     (blind-gpu-dev-release-tickets! dev))
                   (let ((ib (make-u8vector (* tk 4) 0)))
                     (blind-gpu-dev-read-buf! dev bi 0 ib (* tk 4))
                     (let lp ((k 0) (exp planted))
                       (when (pair? exp)
                         (check (u8-ref-u32-le ib (* k 4)) => (car exp))
                         (lp (fx+ k 1) (cdr exp)))))))
               (blind-gpu-dev-close! dev)))))
        (else (check #t => #t))))))
