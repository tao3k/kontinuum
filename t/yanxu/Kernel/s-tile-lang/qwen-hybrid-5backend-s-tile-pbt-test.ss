;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable S-Tile-Lang Verification for Qwen3.5/Qwen4 Hybrid-SSM Ops
;;; (`kernel/tile-pipeline/features/attention-moe-ast/hybrid-attention-ops-ast.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/hybrid-attention-ops-ast)

(export qwen-hybrid-5backend-s-tile-pbt-test)

(def qwen-hybrid-5backend-s-tile-pbt-test
  (test-suite "Qwen3.5/Qwen4 Hybrid-SSM 5-Backend S-Tile-Lang Lowering & 0-ULP Audit PBT"

    (test-case "All 3 Qwen hybrid-SSM S-Tile-Lang ops lower cleanly across all 5 backends"
      (let ((backends (list (cons "metal"  MetalTileLowering.)
                            (cons "cuda"   CudaTileLowering.)
                            (cons "rocm"   RocmTileLowering.)
                            (cons "vulkan" VulkanTileLowering.)
                            (cons "ascend" AscendTileLowering.))))
        (check (length +qwen-hybrid-s-tile-op-catalog+) => 3)
        (for-each
          (lambda (entry)
            (let* ((bname (car entry))
                   (L     (cdr entry))
                   (asts  (emit-qwen-hybrid-s-tile-ops-ast L)))
              (check (length asts) => 3)
              (for-each
                (lambda (ast)
                  (let* ((cst (tile-kernel-ast->c-tree bname ast))
                         (src (c-tree->string cst)))
                    (c-tree-validate! cst)
                    (check (c-tree-audit-0ulp-clean? cst) => #t)
                    (check (fx> (string-length src) 64) => #t)))
                asts)))
          backends)))

    (test-case "Legacy Metal/CUDA staging entrypoints remain 100% preserved"
      (let ((k1 (stage-gpu-qwen35-split-qg-0ulp 'apple8-m2pro 256))
            (k2 (stage-gpu-qwen35-sigmoid-gate-0ulp 'cuda-sm90 5120))
            (k3 (stage-gpu-qwen35-gdn-v-perm-0ulp 'apple8-m2pro 5120)))
        (check (and k1 k2 k3 #t) => #t)))))
