;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Contract and DAG verification for the 8-Feature modularization of `Kernel.tile-pipeline`.

(import :std/test
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/objects
        (rename-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/interface
                   (Feature MslStagingFeature))
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/objects
        (rename-in :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/interface
                   (Feature TileOpLatticeFeature))
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/objects
        (rename-in :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/interface
                   (Feature UnaryQuantAstFeature))
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/objects
        (rename-in :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/interface
                   (Feature DecodeSsmAstFeature))
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/objects
        (rename-in :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/interface
                   (Feature AttentionMoeAstFeature))
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/objects
        (rename-in :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/interface
                   (Feature VptShadersFeature))
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/objects
        (rename-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/interface
                   (Feature GraphAstFeature))
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/objects
        (rename-in :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/interface
                   (Feature ShaderBundlesFeature)))

(export kernel-tile-pipeline-features-pbt-test)

(def kernel-tile-pipeline-features-pbt-test
  (test-suite "Kernel.tile-pipeline 8-Feature Modularization & Acyclic DAG"

    (test-case "All eight Yuanxu Features satisfy their scope contracts and scope-qualified requires"
      (let* ((s0 (.o (module := 'tile-pipeline) (layer := 'kernel)))
             (s1 (EnableTilePipelineMslStaging s0))
             (s2 (EnableTilePipelineTileOpLattice s1))
             (s3 (EnableTilePipelineUnaryQuantAst s2))
             (s4 (EnableTilePipelineDecodeSsmAst s3))
             (s5 (EnableTilePipelineAttentionMoeAst s4))
             (s6 (EnableTilePipelineVptShaders s5))
             (s7 (EnableTilePipelineGraphAst s6))
             (s8 (EnableTilePipelineShaderBundles s7)))
        (check (element? TilePipelineMslStagingFeatureContract s1) => #t)
        (check (element? TilePipelineTileOpLatticeFeatureContract s2) => #t)
        (check (element? TilePipelineUnaryQuantAstFeatureContract s3) => #t)
        (check (element? TilePipelineDecodeSsmAstFeatureContract s4) => #t)
        (check (element? TilePipelineAttentionMoeAstFeatureContract s5) => #t)
        (check (element? TilePipelineVptShadersFeatureContract s6) => #t)
        (check (element? TilePipelineGraphAstFeatureContract s7) => #t)
        (check (element? TilePipelineShaderBundlesFeatureContract s8) => #t)
        (check (.@ MslStagingFeature requires) => '())
        (check (.@ TileOpLatticeFeature requires) => '())
        (check (.@ UnaryQuantAstFeature requires) => '(tile-pipeline/msl-staging))
        (check (.@ DecodeSsmAstFeature requires) => '(tile-pipeline/msl-staging tile-pipeline/unary-quant-ast))
        (check (.@ AttentionMoeAstFeature requires) => '(tile-pipeline/msl-staging tile-pipeline/decode-ssm-ast))
        (check (.@ VptShadersFeature requires) => '(tile-pipeline/msl-staging))
        (check (.@ GraphAstFeature requires) => '(tile-pipeline/msl-staging tile-pipeline/tile-op-lattice))
        (check (.@ ShaderBundlesFeature requires)
               => '(tile-pipeline/msl-staging tile-pipeline/unary-quant-ast
                    tile-pipeline/decode-ssm-ast tile-pipeline/attention-moe-ast))))

    (test-case "Root kernel/tile-pipeline/ contains only core module roles and zero scattered AST/shader files"
      (let* ((entries (directory-files "kernel/tile-pipeline"))
             (ss-files (filter (lambda (n) (string-suffix? ".ss" n)) entries)))
        (check (list-sort string<? ss-files)
               => '("build.ss" "funcs.ss" "interface.ss" "objects.ss" "types.ss"))
        (check (file-exists? "kernel/tile-pipeline/graph-ast") => #f)
        (check (file-exists? "kernel/tile-pipeline/vpt-shaders") => #f)))))
