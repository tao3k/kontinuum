;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export TilePipeline)

(.def TilePipeline
  identity: 'tile-pipeline
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.unified-tile-ir
          kontinuum.cap.poo-extensible-target
          kontinuum.cap.apple-metal-gpu
          kontinuum.assurance.effect-linearity)
  core:
  (.o admissions: (.o)
      scope-contract: TilePipelineScopeType
      exports:
      (.o make-canonical-decode-pipeline: impl.make-canonical-decode-pipeline
          lower-pipeline-for-target: impl.lower-pipeline-for-target
          analyze-tile-pipeline: impl.analyze-tile-pipeline
          run-tile-pipeline-comparison: impl.run-tile-pipeline-comparison
          run-metal-tile-pipeline-execution: impl.run-metal-tile-pipeline-execution
          tile-pipeline-analysis-acyclic?: impl.tile-pipeline-analysis-acyclic?
          tile-pipeline-analysis-wave-count: impl.tile-pipeline-analysis-wave-count
          tile-pipeline-analysis-overlap-pairs: impl.tile-pipeline-analysis-overlap-pairs
          tile-pipeline-analysis-illegal-replays-blocked: impl.tile-pipeline-analysis-illegal-replays-blocked
          tile-pipeline-comparison-report-targets-lowered-count: impl.tile-pipeline-comparison-report-targets-lowered-count
          tile-pipeline-comparison-report-acyclic?: impl.tile-pipeline-comparison-report-acyclic?
          tile-pipeline-comparison-report-overlap-pairs-count: impl.tile-pipeline-comparison-report-overlap-pairs-count
          tile-pipeline-comparison-report-illegal-replays-blocked: impl.tile-pipeline-comparison-report-illegal-replays-blocked
          tile-pipeline-comparison-report-measured-speedup-x100: impl.tile-pipeline-comparison-report-measured-speedup-x100
          tile-pipeline-comparison-report-tokens-executed: impl.tile-pipeline-comparison-report-tokens-executed
          tile-pipeline-comparison-report-mask-compliant?: impl.tile-pipeline-comparison-report-mask-compliant?
          tile-pipeline-comparison-report-zero-leak?: impl.tile-pipeline-comparison-report-zero-leak?
          metal-tile-execution-report-metal-available?: impl.metal-tile-execution-report-metal-available?
          metal-tile-execution-report-device-name: impl.metal-tile-execution-report-device-name
          metal-tile-execution-report-zero-copy-arena?: impl.metal-tile-execution-report-zero-copy-arena?
          metal-tile-execution-report-metal-0ulp-rmsnorm?: impl.metal-tile-execution-report-metal-0ulp-rmsnorm?
          metal-tile-execution-report-metal-0ulp-gemm?: impl.metal-tile-execution-report-metal-0ulp-gemm?
          metal-tile-execution-report-tokens-executed: impl.metal-tile-execution-report-tokens-executed
          metal-tile-execution-report-mask-compliant?: impl.metal-tile-execution-report-mask-compliant?
          metal-tile-execution-report-zero-leak?: impl.metal-tile-execution-report-zero-leak?))
  features: (.o))
