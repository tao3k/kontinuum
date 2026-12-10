;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(wave-compiler +dynamic-pipeline)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export WaveCompilerDynamicPipelineFeatureContract)

(def WaveCompilerDynamicPipelineFeatureContract
  (make-feature-scope-contract
    'wave-compiler/dynamic-pipeline-feature
    'dynamic-pipeline
    'dynamic-pipeline
    'work-stealing-dynamic-wave-pipeline-executor
    required-export-slot: 'create-worker-slab-pool))
