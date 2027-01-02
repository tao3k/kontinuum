;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature interface for `(tile-pipeline +shader-bundles)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss" "./objects.ss"))

(.def Feature
  requires: '(tile-pipeline/msl-staging tile-pipeline/unary-quant-ast tile-pipeline/decode-ssm-ast tile-pipeline/attention-moe-ast)
  implied-modules: '()
  refine: EnableTilePipelineShaderBundles
  contract: TilePipelineShaderBundlesFeatureContract)
