;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Verification for Unified Multi-Backend & Operator Topology
;;; (`MultiBackendTopologyAndOpCatalogLaw.lean` + `multi_backend_topology_and_op_catalog_spec.qnt`).

(import :std/test
        (only-in :clan/poo/object .@ .has? object?)
        :tao3k/kontinuum/std/ops/objects
        :tao3k/kontinuum/std/ops/interface
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        :tao3k/kontinuum/kernel/tile-pipeline/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/objects)

(export multi-backend-topology-and-op-catalog-pbt-test)

(def multi-backend-topology-and-op-catalog-pbt-test
  (test-suite "Unified Multi-Backend & Operator Catalog Topology"

    (test-case "5-backend symmetric registry, csrc/backends 1:1 mirror, and SIMT vs Bulk-Pipe validity"
      (let ((backends (all-target-backends))
            (ids      '("metal" "cuda" "rocm" "vulkan" "ascend")))
        (check (length backends) => 5)
        (for-each
          (lambda (bid)
            (let* ((b  (resolve-target-backend bid))
                   (lo (.@ b lowering))
                   (cd (.@ b csrc-dir)))
              (check (target-backend-valid? b) => #t)
              (check (.@ b backend-id) => bid)
              (check cd => (string-append "csrc/backends/" bid))
              (check (file-exists? cd) => #t)
              (check (file-exists? (string-append "kernel/s-tile-lang/features/" bid "/objects.ss")) => #t)
              (check (file-exists? (string-append "kernel/s-tile-lang/features/" bid "/interface.ss")) => #t)
              (check (tile-lowering-valid? lo) => #t)))
          ids)
        ;; Ascend exposes BOTH SIMT compatibility and DaVinci Bulk-Pipe NPU lowering (zero SIMT warp leak)
        (let* ((asc (resolve-target-backend "ascend"))
               (plo (.@ asc pipe-lowering)))
          (check (object? plo) => #t)
          (check (tile-lowering-valid? plo) => #t)
          (check (.@ plo execution-model) => 'npu-bulk-pipe)
          (check (.@ plo warp-size) => #f)
          (check (.@ plo cube-fractal-shape) => '(16 16 16))
          (check (length (.@ asc physics-profiles)) => 4))
        ;; Yuanxu `STileLang` interface declares all 5 backend features cleanly (matching `Std.Decoding`)
        (check (.@ STileLang features) => '(metal cuda rocm vulkan ascend))
        ;; Fail-closed on invalid backend name
        (check-exception (resolve-target-backend "unknown-accelerator") error?)))

    (test-case "Tier-1 Std.Ops 3-feature disjoint partition & Yuanxu Ops interface"
      (check (.@ Ops features) => '(tensor-algebra binary-codec concurrency-primitives))
      (for-each
        (lambda (f)
          (check (file-exists? (string-append "std/ops/features/" (symbol->string f) "/interface.ss")) => #t))
        (.@ Ops features))
      (check (.@ StdOpCatalog. layer) => 'std-ops-tier1-pure)
      (for-each
        (lambda (m) (check (std-ops-classify-module m) => 'tensor-algebra))
        (.@ StdOpCatalog. tensor-algebra-modules))
      (for-each
        (lambda (m) (check (std-ops-classify-module m) => 'binary-codec))
        (.@ StdOpCatalog. binary-codec-modules))
      (for-each
        (lambda (m) (check (std-ops-classify-module m) => 'concurrency-primitives))
        (.@ StdOpCatalog. concurrency-modules))
      (check (std-ops-classify-module 'not-a-module) => 'unknown))

    (test-case "Tile-Pipeline covers all 7 target families and all 7 operator domains exist on disk"
      (let ((pipe (make-canonical-decode-pipeline))
            (tgts (all-pipeline-targets)))
        (check (length tgts) => 7)
        (for-each
          (lambda (t)
            (let ((ops (lower-pipeline-for-target pipe t)))
              (check (length ops) => 5)
              (for-each (lambda (s) (check (symbol? s) => #t)) ops)))
          tgts))
      (check (.@ TileOpDomainCatalog. backends) => '("metal" "cuda" "rocm" "vulkan" "ascend"))
      (let ((doms (.@ TileOpDomainCatalog. domains)))
        (for-each
          (lambda (path-sym)
            (check (file-exists? (symbol->string path-sym)) => #t))
          (list (.@ doms gemm-quant)
                (.@ doms moe-coalesced)
                (.@ doms attention-gqa-mla)
                (.@ doms ssm-gdn)
                (.@ doms speculative-dflash)
                (.@ doms speculative-eagle)
                (.@ doms unary-quant)))))

    (test-case "Zero-Shim & Zero-Model-Brand Single-Authority Placement Law"
      (for-each
        (lambda (deleted-shim)
          (check (file-exists? deleted-shim) => #f))
        '("kernel/tile-pipeline/features/graph-ast/dflash-block-diffusion-tiles.ss"
          "kernel/tile-pipeline/features/graph-ast/dflash-fused-norm-tiles.ss"
          "kernel/tile-pipeline/features/graph-ast/dflash-real-ckpt-tiles.ss"
          "kernel/tile-pipeline/features/graph-ast/eagle-distill-tiles.ss"
          "kernel/tile-pipeline/features/graph-ast/eagle-draft-tiles.ss"
          "kernel/s-tile-lang/lowering-simt.ss"
          "kernel/s-tile-lang/lowering-npu.ss"
          "kernel/s-tile-lang/npu-memory.ss"
          "kernel/s-tile-lang/npu-physics.ss"
          "kernel/s-tile-lang/npu-shadow-firewall.ss"
          "kernel/s-tile-lang/npu-pareto.ss"
          "kernel/tile-pipeline/features/attention-moe-ast/qwen-hybrid-ops-ast.ss"
          "kernel/tile-pipeline/features/attention-moe-ast/qwen-moe-layer-ast.ss"
          "kernel/tile-pipeline/features/attention-moe-ast/qwen-moe-ast.ss"))
      (for-each
        (lambda (canonical-file)
          (check (file-exists? canonical-file) => #t))
        '("kernel/s-tile-lang/target-physics.ss"
          "kernel/tile-pipeline/features/attention-moe-ast/hybrid-attention-ops-ast.ss"
          "kernel/tile-pipeline/features/attention-moe-ast/grouped-moe-layer-ast.ss"
          "kernel/tile-pipeline/features/attention-moe-ast/grouped-moe-bundle-ast.ss")))))
