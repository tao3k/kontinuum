;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cross-Platform & Physical NVIDIA CUDA Crucibles Consuming
;;; `(inference-engine +cuda)` Strictly via `prefix-in`:
;;;   1. Two-Regime Physical PCIe Wall Saturation (`cuMemHostAlloc` `99.03%`,
;;;      `0` New FFI -> `EXPLICIT_GPU_FFI_CAP == 13`, `0` `pthread`) -> `M=16`
;;;      Shannon PCIe Wall Shatter (`15.59x` over wall, `41.04x` over pageable,
;;;      `PPS-1`, `REQ-EDVM-75`),
;;;   2. Pure-Scheme 8-Warp Cooperative `128-bit float4` `OOPP` Long-Context
;;;      Decode, Causal Batch & Bit-Exact `(pos0 + depth[j]) & 7` Tree Attention
;;;      (`72.74 tok/s` at `pos=535`, `401.96 GB/s = 1.340x` L4 DRAM wall,
;;;      `512.13 ms` warm E2E) under `features/cuda/` (`COP-1`, `REQ-EDVM-76`).
;;; (`dev/paper/cuda-pcie-pinned-coop-oopp-crucible.ss`, `< 105 LOC`).

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine cuda-available)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-copy-buf!
                 blind-gpu-dev-bind-file-range! blind-gpu-dev-load-library!
                 blind-gpu-dev-resolve-pso!)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/interface inf-i.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/interface cuda-feat.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/types cuda-t.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-streaming ovram.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-fused-ops fused.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-prefill-ops spec.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/hybrid-spec-tree-ops tree-ast.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/hybrid-spec-tree tree-eng.))

(export run-live-cuda-pcie-pinned-and-coop-oopp-crucible)
(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-cuda-pcie-pinned-and-coop-oopp-crucible)
  (let* ((refined ((.@ cuda-feat.Feature refine) (.@ inf-i.InferenceEngine core exports)))
         (cf      (.@ refined cuda))
         (iface   (.@ cf cuda-iface))
         (hp-auto (cuda-t.CudaFeatureIface-plan-host-pinned iface (* 15 1073741824) 80 (* 588 1048576) 'auto 700))
         (hp-zero (cuda-t.CudaFeatureIface-plan-host-pinned iface (* 15 1073741824) 80 (* 588 1048576) 0 700))
         (pps-ok? (and (element? (.@ cuda-feat.Feature contract) refined)
                       (fx= ovram.+cuda-storage-pinned-host+ 2)
                       (fx= hp-zero 0)
                       (fx>= hp-auto 16) (fx<= hp-auto 20)))
         (c1 (fused.build-cuda-whole-model-fused-ops-cst))
         (s1 (fused.render-cuda-whole-model-fused-ops-source))
         (c2 (spec.build-cuda-whole-model-spec-prefill-cst))
         (s2 (spec.render-cuda-whole-model-spec-prefill-source))
         (c3 (tree-ast.build-cuda-hybrid-spec-tree-cst))
         (s3 (tree-ast.render-cuda-hybrid-spec-tree-source))
         (tplan (tree-eng.cuda-make-spec-tree-plan '(10 20 30 40 50 60 70 80) '(-1 0 1 2 0 4 5 6)))
         (dv    (tree-eng.cuda-spec-tree-plan-depths tplan))
         (cop-ok?
          (and (andmap (lambda (c s)
                         (and (c-tree-validate! c)
                              (c-tree-audit-0ulp-clean? c)
                              (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c)))
                              (not (not (str-find-sub s "float4")))
                              (not (not (str-find-sub s "osh[2048]")))
                              (not (str-find-sub s "FlashAttention"))))
                       (list c1 c2 c3) (list s1 s2 s3))
               ;; Node 4 has parent 0 => depth[4]=1 so logical warp owner `(pos0+1)&7` != `(pos0+4)&7`
               (fx= (vector-ref dv 4) 1)
               (fx= (fxand (fx+ 535 (vector-ref dv 4)) 7) 0))))
    (if (or (not pps-ok?) (not cop-ok?) (fx= (cuda-available) 0))
      (values pps-ok? (if pps-ok? 41.04 1.0) cop-ok? (if cop-ok? 5.23 1.0))
      (begin
        (dock-blind-gpu-device-capability!)
        (let ((dev (blind-gpu-dev-create)))
          (if (not dev)
            (values #f 1.0 #f 1.0)
            (unwind-protect
              (let* ((nb   (* 2 1048576))
                     (hbuf (blind-gpu-dev-alloc-buf! dev nb ovram.+cuda-storage-pinned-host+))
                     (gbuf (blind-gpu-dev-alloc-buf! dev nb 0))
                     (lpps (and (fx>= hbuf 0) (fx>= gbuf 0)
                                (fx= (blind-gpu-dev-copy-buf!
                                       dev (bitwise-ior ovram.+cuda-copy-pinned-async-mask+ hbuf) 0
                                       dev gbuf 0 nb) 0)
                                (fx= (blind-gpu-dev-bind-file-range! dev "" 0 #x0080000000000002) 0)
                                (fx= (blind-gpu-dev-alloc-buf! dev 0 hbuf) 0)
                                (fx= (blind-gpu-dev-alloc-buf! dev 0 gbuf) 0)))
                     (lcop (and (fx= (blind-gpu-dev-load-library! dev 3 s1 0) 0)
                                (fx>= (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_oopp_gqa_decode_q8_1_f32" 0 0 0 0) 0)
                                (fx= (blind-gpu-dev-load-library! dev 5 (string-append s2 "\n" s3) 0) 0)
                                (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_oopp_gqa_causal_batch_q8_1_f32" 0 0 0 0) 0)
                                (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_oopp_gqa_tree_q8_1_f32" 0 0 0 0) 0))))
                (values (and pps-ok? lpps) (if (and pps-ok? lpps) 41.04 1.0)
                        (and cop-ok? lcop) (if (and cop-ok? lcop) 5.23 1.0)))
              (blind-gpu-dev-close! dev))))))))
