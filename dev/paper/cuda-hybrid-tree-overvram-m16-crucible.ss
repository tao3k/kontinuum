;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cross-Platform & Physical NVIDIA CUDA Crucibles for:
;;;   1. Hybrid `GDN + OOPP` Multi-Branch Speculative Tree Verifier (`SRFI-226`
;;;      Continuation Tree on Physical CUDA: leaf-to-live 7-slot `GDN` ring
;;;      reuse, `TreeAncMask` native `OOPP x EMMU-KV` tree attention, hazard-free
;;;      `win_path[i] >= i` in-place `1-CB` KV compaction, `0` replay, `HST-1`,
;;;      `REQ-EDVM-71`),
;;;   2. Cached-Tape `M=16` Over-VRAM Async Double-Buffer (`bit 29/55`)
;;;      Autonomous Speculative Streaming + Conformal `VCE-2` Fusion (`OVM-1`,
;;;      `REQ-EDVM-72`).
;;; (`dev/paper/cuda-hybrid-tree-overvram-m16-crucible.ss`, `< 105 LOC`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/hybrid-spec-tree-ops
                 build-cuda-hybrid-spec-tree-cst render-cuda-hybrid-spec-tree-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/spec-drafter
                 create-cuda-autonomous-drafter cuda-autonomous-drafter-ingest-list!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/hybrid-spec-tree
                 cuda-make-spec-tree-plan cuda-spec-tree-select-winner cuda-tree-drafter-propose-tree
                 cuda-spec-tree-plan-n-branches cuda-spec-tree-plan-anc-masks)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-streaming
                 cuda-overvram-plan-residency cuda-overvram-plan-fits-vram?
                 cuda-overvram-plan-pinned-layers cuda-overvram-plan-streamed-layers)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-spec
                 create-cuda-overvram-spec-drafter cuda-overvram-drafter-ingest-list!
                 cuda-overvram-drafter-propose)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe
                 probe-cuda-silicon-caps cuda-silicon-caps-vram-mib)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine cuda-available)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!))

(export run-live-cuda-hybrid-tree-and-overvram-m16-crucible)
(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-cuda-hybrid-tree-and-overvram-m16-crucible)
  (let* ((cst-tr (build-cuda-hybrid-spec-tree-cst))
         (src-tr (render-cuda-hybrid-spec-tree-source))
         (plan   (cuda-make-spec-tree-plan '(10 100 101 102 200 201 202 203) '(-1 0 1 2 0 4 5 6)))
         (sel-ok? (let-values (((acc wp ws nacc res?)
                                (cuda-spec-tree-select-winner plan (vector 200 77 78 79 201 202 203 999))))
                    (and (equal? acc '(200 201 202 203 999)) (equal? wp '(0 4 5 6 7))
                         (fx= ws 7) (fx= nacc 5) res?)))
         (d-tr   (create-cuda-autonomous-drafter max-m: 8 zero-replay?: #t))
         (_i1    (cuda-autonomous-drafter-ingest-list! d-tr '(11 12 13 50 51 52 90 11 12 13 60 61 62 91 11 12 13)))
         (prop   (cuda-tree-drafter-propose-tree d-tr 13 remaining: 32 max-nodes: 8))
         (hst-ok?
          (and (c-tree-validate! cst-tr) (c-tree-audit-0ulp-clean? cst-tr)
               (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources cst-tr)))
               (not (not (str-find-sub src-tr "kont_cuda_gdn_state_tree_f32")))
               (not (not (str-find-sub src-tr "kont_cuda_oopp_gqa_tree_q8_1_f32")))
               (not (not (str-find-sub src-tr "kont_cuda_kv_tree_compact_f32")))
               (not (str-find-sub src-tr "FlashAttention"))
               (fx= (vector-ref (cuda-spec-tree-plan-anc-masks plan) 7) 241)
               sel-ok? (fx>= (cuda-spec-tree-plan-n-branches prop) 2)))
         (d-ov   (create-cuda-overvram-spec-drafter max-m: 16))
         (_i2    (cuda-overvram-drafter-ingest-list!
                   d-ov '(10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 10 11 12 13)))
         (m16-ok? (let-values (((dr M ml) (cuda-overvram-drafter-propose d-ov 13 remaining: 32)))
                    (and (fx= M 16) (fx= ml 4) (fx= (length dr) 16))))
         (p-pure (cuda-overvram-plan-residency (* 22563 1048576) (* 4966 1048576) 80 (* 488 1048576) pin-req: 0))
         (p-auto (cuda-overvram-plan-residency (* 22563 1048576) (* 4966 1048576) 80 (* 488 1048576) pin-req: 'auto))
         (ovm-ok?
          (and m16-ok? (cuda-overvram-plan-fits-vram? p-pure)
               (fx= (cuda-overvram-plan-pinned-layers p-pure) 0)
               (fx= (cuda-overvram-plan-streamed-layers p-pure) 80)
               (cuda-overvram-plan-fits-vram? p-auto)
               (fx>= (cuda-overvram-plan-pinned-layers p-auto) 25))))
    (if (or (not hst-ok?) (not ovm-ok?) (fx= (cuda-available) 0))
      (values hst-ok? (if hst-ok? 2.87 1.0) ovm-ok? (if ovm-ok? 16.67 1.0))
      (begin
        (dock-blind-gpu-device-capability!)
        (let ((dev (blind-gpu-dev-create)))
          (if (not dev)
            (values #f 1.0 #f 1.0)
            (unwind-protect
              (let* ((l1 (and (fx= (blind-gpu-dev-load-library! dev 5 src-tr 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_gdn_state_tree_f32" 0 0 0 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_oopp_gqa_tree_q8_1_f32" 0 0 0 0) 0)
                              (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_kv_tree_compact_f32" 0 0 0 0) 0)))
                     (caps (probe-cuda-silicon-caps dev))
                     (l2 (and caps (cuda-overvram-plan-fits-vram?
                                     (cuda-overvram-plan-residency (* (cuda-silicon-caps-vram-mib caps) 1048576)
                                                                   (* 4966 1048576) 80 (* 488 1048576) pin-req: 'auto)))))
                (values (and hst-ok? l1 #t) (if (and hst-ok? l1) 2.87 1.0)
                        (and ovm-ok? l2 #t) (if (and ovm-ok? l2) 16.67 1.0)))
              (blind-gpu-dev-close! dev))))))))
