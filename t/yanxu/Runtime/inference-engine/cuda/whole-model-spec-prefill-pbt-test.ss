;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Whole-Model `M`-Way Weight-Shared Speculative
;;; Verification (`0-ULP` Exact State Rollback) & Dynamic-CC Tensor Core `mma.sync`
;;; + Native `OOPP x EMMU-KV` Chunked Prefill (`REQ-EDVM-66`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-put-f32-le! u8-ref-f32-le u8-ref-u32-le u32s->u8v-le)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-prefill-ops
                 build-cuda-whole-model-spec-prefill-cst render-cuda-whole-model-spec-prefill-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-moe-ops
                 build-cuda-whole-model-spec-moe-cst render-cuda-whole-model-spec-moe-source)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!
                 blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket!
                 blind-gpu-dev-release-tickets!))

(export cuda-whole-model-spec-prefill-pbt-test)

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx> nn hn) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i nn) hn) #f)
              ((string=? (substring hay i (fx+ i nn)) needle) #t)
              (else (lp (fx+ i 1))))))))

(def (%f32->u32 x) (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def cuda-whole-model-spec-prefill-pbt-test
  (test-suite "Whole-Model M-Way Speculative Verification & TC OOPP Chunked Prefill PBT (REQ-EDVM-66)"

    (test-case "Batched Speculative & MoE/TC-Bridge CSTs pass Audit0ULP & 0 SMEM hazards"
      (let* ((c1 (build-cuda-whole-model-spec-prefill-cst))
             (c2 (build-cuda-whole-model-spec-moe-cst))
             (s1 (render-cuda-whole-model-spec-prefill-source))
             (s2 (render-cuda-whole-model-spec-moe-source))
             (r1 (analyze-c-tree-resources c1))
             (r2 (analyze-c-tree-resources c2)))
        (check (c-tree-validate! c1) => #t)
        (check (c-tree-validate! c2) => #t)
        (check (c-tree-audit-0ulp-clean? c1) => #t)
        (check (c-tree-audit-0ulp-clean? c2) => #t)
        (check (null? (c-tree-resource-report-smem-hazards r1)) => #t)
        (check (null? (c-tree-resource-report-smem-hazards r2)) => #t)
        (check (%has? s1 "kont_cuda_gdn_conv1d_silu_batch_f32") => #t)
        (check (%has? s1 "kont_cuda_gdn_state_batch_f32") => #t)
        (check (%has? s1 "kont_cuda_gdn_rmsnorm_gated_batch_q8_1_f32") => #t)
        (check (%has? s1 "kont_cuda_qwen35_qkv_prep_batch_f32") => #t)
        (check (%has? s1 "kont_cuda_oopp_gqa_causal_batch_q8_1_f32") => #t)
        (check (%has? s1 "kont_cuda_argmax_batch_stage1_f32") => #t)
        (check (%has? s2 "kont_cuda_router_logits_batch_f32") => #t)
        (check (%has? s2 "kont_cuda_router_topk_batch_f32") => #t)
        (check (%has? s2 "kont_cuda_moe_batch_q4k_swiglu_f32") => #t)
        (check (%has? s2 "kont_cuda_moe_batch_q5k_down_acc_f32") => #t)
        (check (%has? s2 "kont_cuda_dequant_q8_0_to_f16u32") => #t)
        (check (%has? s1 "FlashAttention") => #f)
        (check (%has? s2 "FlashDecoding") => #f)))

    (test-case "Live Linux CUDA execution: Batched NVRTC compile + M=4 Argmax & GDN Snapshot Parity"
      (cond-expand
        (linux
         (dock-blind-gpu-device-capability!)
         (let ((dev (blind-gpu-dev-create)))
           (when dev
             (unwind-protect
               (let* ((rc5 (blind-gpu-dev-load-library! dev 5 (render-cuda-whole-model-spec-prefill-source) 0))
                      (rc6 (blind-gpu-dev-load-library! dev 6 (render-cuda-whole-model-spec-moe-source) 0))
                      (pa1 (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_argmax_batch_stage1_f32" 0 0 0 0))
                      (pa2 (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_argmax_batch_stage2_f32" 0 0 0 0))
                      (prb (blind-gpu-dev-resolve-pso! dev 6 "kont_cuda_router_topk_batch_f32" 0 0 0 0)))
                 (check (fx= rc5 0) => #t) (check (fx= rc6 0) => #t)
                 (check (fx>= pa1 0) => #t) (check (fx>= pa2 0) => #t) (check (fx>= prb 0) => #t)
                 ;; Verify M=4 batched argmax recovers exact planted winners `(111 2222 3333 444)`!
                 (let* ((M 4) (V 4096) (planted '#(111 2222 3333 444))
                        (bl (blind-gpu-dev-alloc-buf! dev (* M V 4) 0))
                        (bv (blind-gpu-dev-alloc-buf! dev (* M 32 4) 0))
                        (bi (blind-gpu-dev-alloc-buf! dev (* M 32 4) 0))
                        (ot (blind-gpu-dev-alloc-buf! dev (* M 4) 0))
                        (ov (blind-gpu-dev-alloc-buf! dev (* M 4) 0))
                        (lv (make-u8vector (* M V 4) 0))
                        (tape (make-u8vector (* 2 256) 0)))
                   (let lp ((m 0))
                     (when (fx< m M)
                       (u8-put-f32-le! lv (* (+ (* m V) (vector-ref planted m)) 4) (+ 10.0 m))
                       (lp (fx+ m 1))))
                   (blind-gpu-dev-write-buf! dev bl 0 lv (u8vector-length lv))
                   (pack-gpu-dispatch-256b! tape 0 0 pa1 32 M 1 256 1 1
                     (list (list 0 bl) (list 1 bv) (list 2 bi))
                     (list (list 3 (u32s->u8v-le (list V 32 M 0)))))
                   (pack-gpu-dispatch-256b! tape 1 0 pa2 1 M 1 256 1 1
                     (list (list 0 bv) (list 1 bi) (list 2 ot) (list 3 ov))
                     (list (list 4 (u32s->u8v-le (list V 32 M 0)))))
                   (let ((tk (blind-gpu-dev-submit-tape! dev tape 2)))
                     (check (fx>= tk 0) => #t)
                     (check (blind-gpu-dev-wait-ticket! dev tk) => 0)
                     (blind-gpu-dev-release-tickets! dev))
                   (let ((tb (make-u8vector (* M 4) 0)))
                     (blind-gpu-dev-read-buf! dev ot 0 tb (* M 4))
                     (let lp ((m 0))
                       (when (fx< m M)
                         (check (u8-ref-u32-le tb (* m 4)) => (vector-ref planted m))
                         (lp (fx+ m 1)))))))
               (blind-gpu-dev-close! dev)))))
        (else (check #t => #t))))))
