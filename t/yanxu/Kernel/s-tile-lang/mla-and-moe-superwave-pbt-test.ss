;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for S-Tile-Lang 5-Backend Portable MLA Weight-Absorbed Attention &
;;; 0-ULP MoE Router Kernels + Certified Bare-CCE AscendC 1 AIC : 2 AIV Super-Waves.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export mla-and-moe-superwave-pbt-test)

(def +all-5-simt-emit-backends+
  (list (cons "metal"  MetalTileLowering.)
        (cons "cuda"   CudaTileLowering.)
        (cons "rocm"   RocmTileLowering.)
        (cons "vulkan" VulkanTileLowering.)
        (cons "ascend" AscendTileLowering.)))

(def mla-and-moe-superwave-pbt-test
  (test-suite "S-Tile-Lang 5-Backend MLA Weight-Absorbed & Sparse MoE Super-Wave CST PBT"
    (test-case "MlaAbsorbedScoreKernel compiles cleanly to all 5 backends (CST + 0-ULP)"
      (for-each
        (lambda (entry)
          (let* ((bname (car entry))
                 (L     (cdr entry))
                 (ast   ((.@ STileLang. .emit-mla-absorbed-score) L))
                 (tree  (tile-kernel-ast->c-tree bname ast))
                 (src   (c-tree->string tree)))
            (check (begin (c-tree-validate! tree) #t) => #t)
            (check (c-tree-audit-0ulp-clean? tree) => #t)
            (check (fx> (string-length src) 250) => #t)))
        +all-5-simt-emit-backends+))

    (test-case "MoeRouterTopk0UlpKernel compiles cleanly to all 5 backends (CST + 0-ULP)"
      (for-each
        (lambda (entry)
          (let* ((bname (car entry))
                 (L     (cdr entry))
                 (ast   ((.@ STileLang. .emit-moe-router-topk) L))
                 (tree  (tile-kernel-ast->c-tree bname ast))
                 (src   (c-tree->string tree)))
            (check (begin (c-tree-validate! tree) #t) => #t)
            (check (c-tree-audit-0ulp-clean? tree) => #t)
            (check (fx> (string-length src) 300) => #t)))
        +all-5-simt-emit-backends+))

    (test-case "Bare-CCE 1 AIC : 2 AIV MLA Weight-Absorbed Super-Wave CST certified on 910B & 910C"
      (for-each
        (lambda (phys)
          (let* ((r      ((.@ STileLang. .benchmark-mla-absorbed)
                          physics: phys n-kv-blocks: 2 q-tile: 32 kv-tile: 64
                          d-latent: 64 d-full-kv: 256))
                 (u-cert (.@ r unfused-cert))
                 (f-cert (.@ r fused-cert))
                 (h      (mla-cst-benchmark-receipt->hash r)))
            (check (.@ r admitted?) => #t)
            (check (.@ u-cert admitted?) => #t)
            (check (.@ f-cert admitted?) => #t)
            (check (.@ f-cert pipe-safe?) => #t)
            (check (.@ f-cert hygiene-clean?) => #t)
            (check (.@ f-cert sram-safe?) => #t)
            (check (.@ f-cert zero-ulp-safe?) => #t)
            (check (fx= (.@ r unfused-launches) 6) => #t)
            (check (fx= (.@ r fused-launches) 1) => #t)
            ;; Strict HBM reduction and CST speedup from eliminating K_full expansion
            (check (fx< (.@ r fused-hbm-bytes) (.@ r unfused-hbm-bytes)) => #t)
            (check (> (.@ r hbm-byte-reduction-ratio) 4.0) => #t)
            (check (> (.@ r cst-verified-speedup) 3.0) => #t)
            (check (hash-ref h "admitted") => #t)))
        (list Ascend910BPhysics. Ascend910CPhysics.)))

    (test-case "Bare-CCE 1 AIC : 2 AIV Sparse MoE Grouped Cube Super-Wave CST certified on 910B & 910C"
      (for-each
        (lambda (phys)
          (let* ((r      ((.@ STileLang. .benchmark-moe-grouped)
                          physics: phys n-experts: 8 m-tile: 32 k-tile: 64 n-tile: 64))
                 (u-cert (.@ r unfused-cert))
                 (f-cert (.@ r fused-cert))
                 (h      (moe-cst-benchmark-receipt->hash r)))
            (check (.@ r admitted?) => #t)
            (check (.@ u-cert admitted?) => #t)
            (check (.@ f-cert admitted?) => #t)
            (check (.@ f-cert pipe-safe?) => #t)
            (check (.@ f-cert hygiene-clean?) => #t)
            (check (.@ f-cert sram-safe?) => #t)
            (check (.@ f-cert zero-ulp-safe?) => #t)
            (check (fx= (.@ r unfused-launches) 16) => #t)
            (check (fx= (.@ r fused-launches) 1) => #t)
            ;; Strict HBM reduction (no intermediate Mid_gm flush/reload) + launch collapse
            (check (fx< (.@ r fused-hbm-bytes) (.@ r unfused-hbm-bytes)) => #t)
            (check (> (.@ r hbm-byte-reduction-ratio) 1.2) => #t)
            (check (> (.@ r cst-verified-speedup) 4.0) => #t)
            (check (hash-ref h "admitted") => #t)))
        (list Ascend910BPhysics. Ascend910CPhysics.)))

    (test-case "Invalid non-16-aligned dimensions rejected statically"
      (check-exception
        (emit-npu-mla-absorbed-superwave-ast AscendPipeTileLowering. 'bad_mla 2 18 64 64)
        true)
      (check-exception
        (emit-npu-moe-grouped-cube-superwave-ast AscendPipeTileLowering. 'bad_moe 8 32 50 64)
        true))))
