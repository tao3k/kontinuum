;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export TilePipeline
        (import: "types.ss")
        (import: "objects.ss"))

(.def TilePipeline
  identity: 'tile-pipeline
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.unified-tile-ir
          kontinuum.cap.poo-extensible-target
          kontinuum.cap.five-backend-tile-pipeline
          kontinuum.assurance.effect-linearity)
  core:
  (.o admissions: (.o)
      scope-contract: TilePipelineScopeType
      exports:
      (export-impl-slots impl.
        make-canonical-decode-pipeline
        resolve-target-prototype
        all-pipeline-targets
        lower-pipeline-for-target
        analyze-tile-pipeline
        tile-pipeline-analysis-acyclic?
        tile-pipeline-analysis-wave-count
        tile-pipeline-analysis-overlap-pairs
        tile-pipeline-analysis-illegal-replays-blocked
        tile-pipeline-comparison-report-targets-lowered-count
        tile-pipeline-comparison-report-acyclic?
        tile-pipeline-comparison-report-overlap-pairs-count
        tile-pipeline-comparison-report-illegal-replays-blocked
        tile-pipeline-comparison-report-measured-speedup-x100
        tile-pipeline-comparison-report-tokens-executed
        tile-pipeline-comparison-report-mask-compliant?
        tile-pipeline-comparison-report-zero-leak?
        metal-tile-execution-report-metal-available?
        metal-tile-execution-report-device-name
        metal-tile-execution-report-zero-copy-arena?
        metal-tile-execution-report-metal-0ulp-rmsnorm?
        metal-tile-execution-report-metal-0ulp-gemm?
        metal-tile-execution-report-tokens-executed
        metal-tile-execution-report-mask-compliant?
        metal-tile-execution-report-zero-leak?))
  features: '(msl-staging
              tile-op-lattice
              unary-quant-ast
              decode-ssm-ast
              attention-moe-ast
              vpt-shaders
              dflash-ast
              eagle-ast
              graph-ast
              shader-bundles))
