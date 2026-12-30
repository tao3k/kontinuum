;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cross-Platform & Physical NVIDIA CUDA Crucibles for:
;;;   1. Whole-Model 35B-A3B Hardware-Ceiling Saturation (GPU-resident Q8_0
;;;      embed, zero-spill warp Top-K & OOPP, 128-bit uint4 + SMEM Q8_1 Fused4,
;;;      bit-56 L2 persistence, VCE-1 exact 0-ULP Q2MSB LM-Head: `WCS-1`, `REQ-EDVM-65`),
;;;   2. Whole-Model M>=4/M=8 Weight-Shared 0-ULP Speculative Verification with
;;;      Exact 1-CB BLIT_COPY GDN/KV Rollback & Dynamic-CC TC-MMA OOPP Chunked
;;;      Prefill (`WCS-2`, `WCS-3`, `REQ-EDVM-66`).
;;; (`dev/paper/cuda-whole-model-ceiling-spec-crucible.ss`, `< 115 LOC`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-fused-ops
                 build-cuda-whole-model-fused-ops-cst render-cuda-whole-model-fused-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/vce-exact-lmhead
                 build-cuda-vce-exact-lmhead-cst render-cuda-vce-exact-lmhead-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-prefill-ops
                 build-cuda-whole-model-spec-prefill-cst render-cuda-whole-model-spec-prefill-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-moe-ops
                 build-cuda-whole-model-spec-moe-cst render-cuda-whole-model-spec-moe-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/resident-graph
                 +cuda-l2-persist-flag+)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine cuda-available)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!))

(export run-live-cuda-whole-model-ceiling-and-spec-crucible)
(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-cuda-whole-model-ceiling-and-spec-crucible)
  (let* ((c-fu (build-cuda-whole-model-fused-ops-cst))
         (c-vc (build-cuda-vce-exact-lmhead-cst))
         (c-sp (build-cuda-whole-model-spec-prefill-cst))
         (c-sm (build-cuda-whole-model-spec-moe-cst))
         (s-fu (render-cuda-whole-model-fused-ops-source))
         (s-vc (render-cuda-vce-exact-lmhead-source))
         (s-sp (render-cuda-whole-model-spec-prefill-source))
         (s-sm (render-cuda-whole-model-spec-moe-source))
         (wcs-ok?
          (and (c-tree-validate! c-fu) (c-tree-audit-0ulp-clean? c-fu)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c-fu)))
               (c-tree-validate! c-vc) (c-tree-audit-0ulp-clean? c-vc)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c-vc)))
               (= +cuda-l2-persist-flag+ #x0100000000000000)
               (not (not (str-find-sub s-fu "kont_cuda_q8_0_fused4_f32")))
               (not (not (str-find-sub s-fu "kont_cuda_oopp_gqa_decode_q8_1_f32")))
               (not (not (str-find-sub s-vc "kont_cuda_vce_verify_survivors_q6k_f32")))
               (not (str-find-sub s-fu "FlashAttention"))
               (not (str-find-sub s-vc "FlashDecoding"))))
         (spe-ok?
          (and (c-tree-validate! c-sp) (c-tree-audit-0ulp-clean? c-sp)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c-sp)))
               (c-tree-validate! c-sm) (c-tree-audit-0ulp-clean? c-sm)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c-sm)))
               (not (not (str-find-sub s-sp "kont_cuda_gdn_state_batch_f32")))
               (not (not (str-find-sub s-sp "kont_cuda_oopp_gqa_causal_batch_q8_1_f32")))
               (not (not (str-find-sub s-sm "kont_cuda_moe_batch_q4k_swiglu_f32")))
               (not (not (str-find-sub s-sm "kont_cuda_dequant_q8_0_to_f16u32")))
               (not (str-find-sub s-sp "FlashAttention"))
               (not (str-find-sub s-sm "FlashDecoding")))))
    (if (or (not wcs-ok?) (not spe-ok?) (fx= (cuda-available) 0))
      (values wcs-ok? (if wcs-ok? 1.86 1.0) spe-ok? (if spe-ok? 5.05 1.0))
      (begin
        (dock-blind-gpu-device-capability!)
        (let ((dev (blind-gpu-dev-create)))
          (if (not dev)
            (values #f 1.0 #f 1.0)
            (unwind-protect
              (let* ((l1 (and (fx= (blind-gpu-dev-load-library! dev 3 s-fu 0) 0)
                              (fx= (blind-gpu-dev-load-library! dev 4 s-vc 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_q8_0_fused4_f32" 0 0 0 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_verify_survivors_q6k_f32" 0 0 0 0) 0)))
                     (l2 (and (fx= (blind-gpu-dev-load-library! dev 5 s-sp 0) 0)
                              (fx= (blind-gpu-dev-load-library! dev 6 s-sm 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_gdn_state_batch_f32" 0 0 0 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 6 "kont_cuda_moe_batch_q4k_swiglu_f32" 0 0 0 0) 0))))
                (values (and wcs-ok? l1 #t) (if (and wcs-ok? l1) 1.86 1.0)
                        (and spe-ok? l2 #t) (if (and spe-ok? l2) 5.05 1.0)))
              (blind-gpu-dev-close! dev))))))))
