;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for 5-Backend `S-Tile-Lang` Tile-Pipeline Catalogs (MLA, MoE, SSM)
;;; and `Std.Testing` Bare-CCE Super-Wave `OperatorVerificationSpec.` Catalog.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        "../../../../kernel/tile-pipeline/features/attention-moe-ast/mla-amx-ast.ss"
        "../../../../kernel/tile-pipeline/features/attention-moe-ast/moe-router-ast.ss"
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/ssm-ast-ops
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-superwave-specs)

(export tile-pipeline-5backend-and-superwave-specs-pbt-test)

(def +all-5-backends+
  (list (cons "metal"  MetalTileLowering.)
        (cons "cuda"   CudaTileLowering.)
        (cons "rocm"   RocmTileLowering.)
        (cons "vulkan" VulkanTileLowering.)
        (cons "ascend" AscendTileLowering.)))

(def (%verify-5backend-catalog! ops)
  (for-each
    (lambda (entry)
      (let ((bname (car entry))
            (L     (cdr entry)))
        (for-each
          (lambda (op)
            (let* ((ast  ((.@ op .emit-ast) L))
                   (tree (tile-kernel-ast->c-tree bname ast))
                   (src  (c-tree->string tree)))
              (check (begin (c-tree-validate! tree) #t) => #t)
              (check (c-tree-audit-0ulp-clean? tree) => #t)
              (check (fx> (string-length src) 150) => #t)))
          ops)))
    +all-5-backends+))

(def tile-pipeline-5backend-and-superwave-specs-pbt-test
  (test-suite "Tile-Pipeline 5-Backend S-Tile-Lang Catalogs & Std.Testing Super-Wave Specs PBT"
    (test-case "MLA, MoE, and SSM S-Tile-Lang catalogs compile & pass 0-ULP across all 5 backends"
      (check (fx= (length +mla-amx-s-tile-op-catalog+) 2) => #t)
      (check (fx= (length +moe-router-s-tile-op-catalog+) 2) => #t)
      (check (fx= (length +ssm-ast-s-tile-op-catalog+) 2) => #t)
      (%verify-5backend-catalog! +mla-amx-s-tile-op-catalog+)
      (%verify-5backend-catalog! +moe-router-s-tile-op-catalog+)
      (%verify-5backend-catalog! +ssm-ast-s-tile-op-catalog+))

    (test-case "Std.Testing OperatorVerificationSpec catalog sealed and admits fused super-waves"
      (check (s-tile-lang-superwave-specs-sealed?) => #t)
      (check (fx= (length s-tile-lang-superwave-specs-catalog) 4) => #t)
      (for-each
        (lambda (spec-entry)
          (let* ((spec     (car spec-entry))
                 (base-cfg (.@ spec baseline-config))
                 (opt-cfg  (cdr spec-entry))
                 (base-rep ((.@ spec .evaluate-candidate) base-cfg))
                 (opt-rep  ((.@ spec .evaluate-candidate) opt-cfg)))
            (check (OperatorEvalReport-compile-ok? base-rep) => #t)
            (check (OperatorEvalReport-audit-ok?   base-rep) => #t)
            (check (OperatorEvalReport-compile-ok? opt-rep) => #t)
            (check (OperatorEvalReport-audit-ok?   opt-rep) => #t)
            (check (OperatorEvalReport-parity-ok?  opt-rep) => #t)
            ;; Strict latency improvement and HBM byte reduction over baseline
            (check (< (OperatorEvalReport-latency-us opt-rep)
                      (OperatorEvalReport-latency-us base-rep)) => #t)
            (check (fx< (OperatorEvalReport-memory-bytes opt-rep)
                        (OperatorEvalReport-memory-bytes base-rep)) => #t)
            (check (fx= (OperatorEvalReport-launch-count opt-rep) 1) => #t)))
        (list
          (cons STileGdnChunkWyAscendSpec.
                '((sku . ascend-910c) (fusion-mode . fused) (chunk-size . 32) (head-dim . 64)))
          (cons STileMlaAbsorbedAscendSpec.
                '((sku . ascend-910c) (fusion-mode . fused) (q-tile . 32) (d-full-kv . 256)))
          (cons STileMoeGroupedAscendSpec.
                '((sku . ascend-910c) (fusion-mode . fused) (n-experts . 8) (m-tile . 32))))))))
