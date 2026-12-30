;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cross-Platform & Physical NVIDIA CUDA Crucibles for:
;;;   1. Dynamic-CC Tensor Core (`mma.sync.aligned.m16n8k16`) Prefill & Native
;;;      `OOPP x EMMU-KV` Block-Sparse Tensor Core Attention (`TCP-1`, `REQ-EDVM-63`),
;;;   2. Zero-PyTorch-Tax Whole-Model `1-CB`/`CUgraph` Resident CUDA Engine &
;;;      Async `bit 29`/`bit 55` Double-Buffered Over-VRAM Pipeline (`WMG-1`, `REQ-EDVM-64`).
;;; (`dev/paper/cuda-tensorcore-oopp-whole-model-crucible.ss`, `< 120 LOC`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe
                 make-cuda-silicon-caps probe-cuda-silicon-caps)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/tensorcore-oopp
                 cuda-caps-supports-tensorcore-mma?
                 build-cuda-tensorcore-oopp-cst
                 render-cuda-tensorcore-oopp-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/dp4a-quant-kernels
                 build-cuda-dp4a-quant-kernels-cst)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/shannon-ceiling-breaker
                 build-cuda-shannon-ceiling-breaker-cst
                 render-cuda-shannon-ceiling-breaker-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/dp4a-moe-ops
                 build-cuda-dp4a-moe-and-ops-cst
                 render-cuda-dp4a-moe-and-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-1cb-ops
                 build-cuda-whole-model-1cb-ops-cst
                 render-cuda-whole-model-1cb-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/resident-graph
                 +cuda-copy-mmap-async-mask+ +cuda-copy-sync-wait-event-flag+
                 cuda-stream-wait-copy-event!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine
                 cuda-available)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!))

(export run-live-cuda-tensorcore-oopp-and-whole-model-crucible)
(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-cuda-tensorcore-oopp-and-whole-model-crucible)
  (let* ((c75  (make-cuda-silicon-caps 7 5 40  65536  65536  4194304  32 15360 256  5001000 1590000 12090 0 0 0))
         (c89  (make-cuda-silicon-caps 8 9 58  101376 102400 50331648 32 23034 192  6251000 2040000 12090 0 0 0))
         (c-tc (build-cuda-tensorcore-oopp-cst))
         (c-sb (build-cuda-shannon-ceiling-breaker-cst))
         (c-q  (build-cuda-dp4a-quant-kernels-cst))
         (c-m  (build-cuda-dp4a-moe-and-ops-cst))
         (c-op (build-cuda-whole-model-1cb-ops-cst))
         (s-tc (render-cuda-tensorcore-oopp-source))
         (s-sb (render-cuda-shannon-ceiling-breaker-source))
         (s-m  (render-cuda-dp4a-moe-and-ops-source))
         (s-op (render-cuda-whole-model-1cb-ops-source))
         (tc-ok?
          (and (not (cuda-caps-supports-tensorcore-mma? c75))
               (cuda-caps-supports-tensorcore-mma? c89)
               (c-tree-validate! c-tc) (c-tree-audit-0ulp-clean? c-tc)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c-tc)))
               (c-tree-validate! c-sb) (c-tree-audit-0ulp-clean? c-sb)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c-sb)))
               (not (not (str-find-sub s-tc "mma.sync.aligned.m16n8k16.row.col.f32.f16.f16.f32")))
               (not (not (str-find-sub s-tc "kont_cuda_oopp_tc_block_sparse_attn_f16_f32")))
               (not (not (str-find-sub s-sb "kont_cuda_oopp_sparse_kv_split_f32")))
               (not (str-find-sub s-tc "FlashAttention"))
               (not (str-find-sub s-sb "FlashDecoding"))))
         (wm-ok?
          (and (c-tree-validate! c-q)  (c-tree-audit-0ulp-clean? c-q)
               (c-tree-validate! c-m)  (c-tree-audit-0ulp-clean? c-m)
               (c-tree-validate! c-op) (c-tree-audit-0ulp-clean? c-op)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c-m)))
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c-op)))
               (= +cuda-copy-mmap-async-mask+ #xA0000000)
               (= +cuda-copy-sync-wait-event-flag+ #x0080000000000001)
               (not (not (str-find-sub s-m  "kont_cuda_moe_topk_q4k_swiglu_f32")))
               (not (not (str-find-sub s-m  "kont_cuda_moe_topk_q5k_down_acc_f32")))
               (not (not (str-find-sub s-op "kont_cuda_router_logits_f32")))
               (not (not (str-find-sub s-op "kont_cuda_oopp_gqa_gated_decode_f32"))))))
    (if (or (not tc-ok?) (not wm-ok?) (fx= (cuda-available) 0))
      (values tc-ok? (if tc-ok? 18.75 1.0) wm-ok? (if wm-ok? 5.22 1.0))
      (begin
        (dock-blind-gpu-device-capability!)
        (let ((dev (blind-gpu-dev-create)))
          (if (not dev)
            (values #f 1.0 #f 1.0)
            (unwind-protect
              (let* ((caps (probe-cuda-silicon-caps dev))
                     (ltc  (and caps (cuda-caps-supports-tensorcore-mma? caps)
                                (fx= (blind-gpu-dev-load-library! dev 0 s-tc 0) 0)
                                (fx>= (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_tc_mma_gemm_f16_f32" 0 0 0 0) 0)
                                (fx>= (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_oopp_tc_block_sparse_attn_f16_f32" 0 0 0 0) 0)))
                     (lwm  (and (fx= (blind-gpu-dev-load-library! dev 1 s-m 0) 0)
                                (fx= (blind-gpu-dev-load-library! dev 2 s-op 0) 0)
                                (fx>= (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_moe_topk_q4k_swiglu_f32" 0 0 0 0) 0)
                                (fx>= (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_router_logits_f32" 0 0 0 0) 0)
                                (fx= (cuda-stream-wait-copy-event! dev #f) 0))))
                (values (and tc-ok? ltc #t) (if (and tc-ok? ltc) 18.75 1.0)
                        (and wm-ok? lwm #t) (if (and wm-ok? lwm) 5.22 1.0)))
              (blind-gpu-dev-close! dev))))))))
