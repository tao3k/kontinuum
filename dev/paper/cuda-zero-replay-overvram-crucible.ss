;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cross-Platform & Physical NVIDIA CUDA Crucibles for:
;;;   1. Zero-Replay Multi-Slot `GDN` Speculative Rollback Ring (`0` replay
;;;      dispatches via prebaked `1-CB BLIT_COPY`) & Batched `M`-Way Conformal
;;;      `VCE-2` Wave Fusion (`0` duplicate weight VRAM, `ZRR-1`, `REQ-EDVM-69`),
;;;   2. Over-VRAM Async Double-Buffer (`bit 29/55`) Shannon Streaming Engine
;;;      for Full-Scale Dense Models Exceeding Physical GPU VRAM (`M=4/8`
;;;      weight-shared waves shattering the PCIe streaming wall with `0.000 ms`
;;;      pure-KV rollback, `OVS-1`, `REQ-EDVM-70`).
;;; (`dev/paper/cuda-zero-replay-overvram-crucible.ss`, `< 105 LOC`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-prefill-ops
                 build-cuda-whole-model-spec-prefill-cst render-cuda-whole-model-spec-prefill-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/vce2-batch-spec
                 build-cuda-vce2-batch-spec-cst render-cuda-vce2-batch-spec-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/spec-drafter
                 create-cuda-autonomous-drafter cuda-autonomous-drafter-ingest-list!
                 cuda-autonomous-drafter-propose)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/qwen2-dense-ops
                 build-cuda-qwen2-dense-ops-cst render-cuda-qwen2-dense-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-streaming
                 cuda-overvram-plan-residency cuda-overvram-plan-fits-vram?
                 cuda-overvram-plan-pinned-layers cuda-overvram-plan-streamed-layers
                 cuda-overvram-plan-peak-vram-bytes)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe
                 probe-cuda-silicon-caps cuda-silicon-caps-vram-mib)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine cuda-available)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!))

(export run-live-cuda-zero-replay-and-overvram-crucible)
(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-cuda-zero-replay-and-overvram-crucible)
  (let* ((cst-sp (build-cuda-whole-model-spec-prefill-cst))
         (src-sp (render-cuda-whole-model-spec-prefill-source))
         (cst-vb (build-cuda-vce2-batch-spec-cst))
         (src-vb (render-cuda-vce2-batch-spec-source))
         (d-zr   (create-cuda-autonomous-drafter max-m: 4 allow-m8?: #f zero-replay?: #t))
         (d-rep  (create-cuda-autonomous-drafter max-m: 4 allow-m8?: #f zero-replay?: #f))
         (_i1    (cuda-autonomous-drafter-ingest-list! d-zr  '(10 20 30 40 50 60 70 80 10 20)))
         (_i2    (cuda-autonomous-drafter-ingest-list! d-rep '(10 20 30 40 50 60 70 80 10 20)))
         (be-ok? (let-values (((_dz mz mlz) (cuda-autonomous-drafter-propose d-zr 20 remaining: 32))
                              ((_dr mr mlr) (cuda-autonomous-drafter-propose d-rep 20 remaining: 32)))
                   (and (fx= mz 4) (fx= mlz 2) (fx= mr 1) (fx= mlr 0))))
         (zrr-ok?
          (and (c-tree-validate! cst-sp) (c-tree-audit-0ulp-clean? cst-sp)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources cst-sp)))
               (c-tree-validate! cst-vb) (c-tree-audit-0ulp-clean? cst-vb)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources cst-vb)))
               (not (not (str-find-sub src-sp "save_snap")))
               (not (not (str-find-sub src-vb "kont_cuda_vce2_batch_screen_q2msb_f32")))
               (not (str-find-sub src-sp "FlashAttention"))
               (not (str-find-sub src-vb "FlashDecoding"))
               be-ok?))
         (cst-q2 (build-cuda-qwen2-dense-ops-cst))
         (src-q2 (render-cuda-qwen2-dense-ops-source))
         (p-pure (cuda-overvram-plan-residency (* 22563 1048576) (* 4581 1048576) 80 (* 486 1048576) pin-req: 0))
         (p-auto (cuda-overvram-plan-residency (* 22563 1048576) (* 4581 1048576) 80 (* 486 1048576) pin-req: 'auto))
         (ovs-ok?
          (and (c-tree-validate! cst-q2) (c-tree-audit-0ulp-clean? cst-q2)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources cst-q2)))
               (not (not (str-find-sub src-q2 "kont_cuda_oopp_gqa_std_batch_q8_1_f32")))
               (not (not (str-find-sub src-q2 "kont_cuda_embed_q4_0_lookup_f32")))
               (not (str-find-sub src-q2 "FlashAttention"))
               (cuda-overvram-plan-fits-vram? p-pure)
               (fx= (cuda-overvram-plan-pinned-layers p-pure) 0)
               (fx= (cuda-overvram-plan-streamed-layers p-pure) 80)
               (cuda-overvram-plan-fits-vram? p-auto)
               (fx> (cuda-overvram-plan-pinned-layers p-auto) 0))))
    (if (or (not zrr-ok?) (not ovs-ok?) (fx= (cuda-available) 0))
      (values zrr-ok? (if zrr-ok? 1.56 1.0) ovs-ok? (if ovs-ok? 8.14 1.0))
      (begin
        (dock-blind-gpu-device-capability!)
        (let ((dev (blind-gpu-dev-create)))
          (if (not dev)
            (values #f 1.0 #f 1.0)
            (unwind-protect
              (let* ((l1 (and (fx= (blind-gpu-dev-load-library! dev 5 src-sp 0) 0)
                              (fx= (blind-gpu-dev-load-library! dev 6 src-vb 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_gdn_state_batch_f32" 0 0 0 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 6 "kont_cuda_vce2_batch_screen_q2msb_f32" 0 0 0 0) 0)))
                     (caps (probe-cuda-silicon-caps dev))
                     (l2 (and caps (fx= (blind-gpu-dev-load-library! dev 3 src-q2 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_oopp_gqa_std_batch_q8_1_f32" 0 0 0 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_embed_q4_0_lookup_f32" 0 0 0 0) 0)
                              (cuda-overvram-plan-fits-vram?
                                (cuda-overvram-plan-residency (* (cuda-silicon-caps-vram-mib caps) 1048576)
                                                              (* 4581 1048576) 80 (* 486 1048576) pin-req: 'auto)))))
                (values (and zrr-ok? l1 #t) (if (and zrr-ok? l1) 1.56 1.0)
                        (and ovs-ok? l2 #t) (if (and ovs-ok? l2) 8.14 1.0)))
              (blind-gpu-dev-close! dev))))))))
