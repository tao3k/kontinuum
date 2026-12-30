;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Whole-Model `1-CB` / `CUgraph` CUDA Resident
;;; Engine (`Q8_0`/`Q5_K`/Fused MoE `dp4a` + `Gated DeltaNet` + `OOPP` Gated
;;; Decode + `2-Stage Argmax`) & Async `bit 29`/`bit 55` Double-Buffer Pipeline
;;; (`REQ-EDVM-64`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-put-f32-le! u8-ref-f32-le u8-ref-u32-le u32s->u8v-le)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/dp4a-moe-ops
                 build-cuda-dp4a-moe-and-ops-cst render-cuda-dp4a-moe-and-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-1cb-ops
                 build-cuda-whole-model-1cb-ops-cst render-cuda-whole-model-1cb-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/resident-graph
                 +cuda-copy-mmap-async-mask+ +cuda-copy-sync-wait-event-flag+
                 cuda-async-stream-copy-layer! cuda-stream-wait-copy-event!)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!
                 blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket!
                 blind-gpu-dev-release-tickets!))

(export cuda-whole-model-graph-pbt-test)

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx> nn hn) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i nn) hn) #f)
              ((string=? (substring hay i (fx+ i nn)) needle) #t)
              (else (lp (fx+ i 1))))))))

(def (%f32->u32 x) (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def cuda-whole-model-graph-pbt-test
  (test-suite "Whole-Model 1-CB/CUgraph CUDA Engine & Async Double-Buffer PBT (REQ-EDVM-64)"

    (test-case "Pure-Scheme MoE dp4a & Whole-Model 1-CB Ops CSTs pass Audit0ULP & 0 SMEM hazards"
      (let* ((c1 (build-cuda-dp4a-moe-and-ops-cst))
             (c2 (build-cuda-whole-model-1cb-ops-cst))
             (s1 (render-cuda-dp4a-moe-and-ops-source))
             (s2 (render-cuda-whole-model-1cb-ops-source))
             (r1 (analyze-c-tree-resources c1))
             (r2 (analyze-c-tree-resources c2)))
        (check (c-tree-validate! c1) => #t)
        (check (c-tree-validate! c2) => #t)
        (check (c-tree-audit-0ulp-clean? c1) => #t)
        (check (c-tree-audit-0ulp-clean? c2) => #t)
        (check (null? (c-tree-resource-report-smem-hazards r1)) => #t)
        (check (null? (c-tree-resource-report-smem-hazards r2)) => #t)
        (check (%has? s1 "kont_cuda_dp4a_gemm_q8_0_f32") => #t)
        (check (%has? s1 "kont_cuda_dp4a_gemm_q5_k_f32") => #t)
        (check (%has? s1 "kont_cuda_moe_topk_q4k_swiglu_f32") => #t)
        (check (%has? s1 "kont_cuda_moe_topk_q5k_down_acc_f32") => #t)
        (check (%has? s1 "kont_cuda_shexp_q8_0_down_add_f32") => #t)
        (check (%has? s2 "kont_cuda_rmsnorm_f32") => #t)
        (check (%has? s2 "kont_cuda_router_logits_f32") => #t)
        (check (%has? s2 "kont_cuda_router_topk_shexp_f32") => #t)
        (check (%has? s2 "kont_cuda_gdn_conv1d_silu_f32") => #t)
        (check (%has? s2 "kont_cuda_gdn_state_step_f32") => #t)
        (check (%has? s2 "kont_cuda_gdn_rmsnorm_gated_f32") => #t)
        (check (%has? s2 "kont_cuda_qwen35_qkv_prep_f32") => #t)
        (check (%has? s2 "kont_cuda_oopp_gqa_gated_decode_f32") => #t)
        (check (%has? s2 "kont_cuda_argmax_stage1_f32") => #t)
        (check (%has? s2 "kont_cuda_argmax_stage2_f32") => #t)
        (check (%has? s1 "FlashAttention") => #f)
        (check (%has? s2 "FlashDecoding") => #f)))

    (test-case "Async bit 29 copy_stream mask & bit 55 cuStreamWaitEvent flags match C ABI"
      (check (= +cuda-copy-mmap-async-mask+ #xA0000000) => #t)
      (check (= +cuda-copy-sync-wait-event-flag+ #x0080000000000001) => #t))

    (test-case "Live Linux CUDA execution: NVRTC compile + RMSNorm/Router/Argmax/Async bit-55 smoke"
      (cond-expand
        (linux
         (dock-blind-gpu-device-capability!)
         (let ((dev (blind-gpu-dev-create)))
           (when dev
             (unwind-protect
               (let* ((rc1  (blind-gpu-dev-load-library! dev 1 (render-cuda-dp4a-moe-and-ops-source) 0))
                      (rc2  (blind-gpu-dev-load-library! dev 2 (render-cuda-whole-model-1cb-ops-source) 0))
                      (prms (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_rmsnorm_f32" 0 0 0 0))
                      (pam1 (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_argmax_stage1_f32" 0 0 0 0))
                      (pam2 (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_argmax_stage2_f32" 0 0 0 0)))
                 (check (fx= rc1 0) => #t)
                 (check (fx= rc2 0) => #t)
                 (check (fx>= prms 0) => #t)
                 (check (fx>= pam1 0) => #t)
                 (check (fx>= pam2 0) => #t)
                 ;; Verify bit 55 GPU-side cuStreamWaitEvent succeeds (`0` extra FFI)
                 (check (cuda-stream-wait-copy-event! dev #f) => 0)
                 ;; Verify RMSNorm + 2-Stage GPU Argmax picks exact planted winner idx=777
                 (let* ((V 4096)
                        (bx (blind-gpu-dev-alloc-buf! dev (* V 4) 0))
                        (bw (blind-gpu-dev-alloc-buf! dev (* V 4) 0))
                        (by (blind-gpu-dev-alloc-buf! dev (* V 4) 0))
                        (bv (blind-gpu-dev-alloc-buf! dev (* 32 4) 0))
                        (bi (blind-gpu-dev-alloc-buf! dev (* 32 4) 0))
                        (ot (blind-gpu-dev-alloc-buf! dev 16 0))
                        (ov (blind-gpu-dev-alloc-buf! dev 16 0))
                        (xv (make-u8vector (* V 4) 0))
                        (wv (make-u8vector (* V 4) 0))
                        (tape (make-u8vector (* 3 256) 0)))
                   (let lp ((i 0))
                     (when (fx< i V)
                       (u8-put-f32-le! xv (* i 4) (if (fx= i 777) 12.5 0.5))
                       (u8-put-f32-le! wv (* i 4) 1.0)
                       (lp (fx+ i 1))))
                   (blind-gpu-dev-write-buf! dev bx 0 xv (u8vector-length xv))
                   (blind-gpu-dev-write-buf! dev bw 0 wv (u8vector-length wv))
                   (pack-gpu-dispatch-256b! tape 0 0 prms 1 1 1 256 1 1
                     (list (list 0 bx) (list 1 bw) (list 2 by))
                     (list (list 3 (u32s->u8v-le (list V (%f32->u32 1e-6))))))
                   (pack-gpu-dispatch-256b! tape 1 0 pam1 32 1 1 256 1 1
                     (list (list 0 by) (list 1 bv) (list 2 bi))
                     (list (list 3 (u32s->u8v-le (list V 32)))))
                   (pack-gpu-dispatch-256b! tape 2 0 pam2 1 1 1 256 1 1
                     (list (list 0 bv) (list 1 bi) (list 2 ot) (list 3 ov))
                     (list (list 4 (u32s->u8v-le (list V 32)))))
                   (let ((tk (blind-gpu-dev-submit-tape! dev tape 3)))
                     (check (fx>= tk 0) => #t)
                     (check (blind-gpu-dev-wait-ticket! dev tk) => 0)
                     (blind-gpu-dev-release-tickets! dev))
                   (let ((tb (make-u8vector 4 0)))
                     (blind-gpu-dev-read-buf! dev ot 0 tb 4)
                     (check (u8-ref-u32-le tb 0) => 777))))
               (blind-gpu-dev-close! dev)))))
        (else (check #t => #t))))))
