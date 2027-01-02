;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Type Contracts for the Model-Agnostic GPU Wavefront Execution Substrate
;;; (`runtime/wavefront/types.ss`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record String List Function.))

(export WavefrontScopeType)

(define-type WavefrontScopeType
  (.cc (Record
        wavefront-substrate-id:     [(.cc Function. inputs: [] outputs: [String])]
        wavefront-active-features:  [(.cc Function. inputs: [] outputs: [(List Object)])]
        epistemic-wave-governor:    [Object optional: #t]
        unified-wave-compiler:      [Object optional: #t]
        geometric-wave-horizon:     [Object optional: #t]
        compute-dag-installer:      [Object optional: #t]
        dense-router:               [Object optional: #t]
        expert-planner:             [Object optional: #t]
        gguf-tokenizer:             [Object optional: #t]
        wavefront-runtime:          [Object optional: #t]
        spine-lda-wavefront:        [Object optional: #t]
        core-schedulers:            [Object optional: #t]
        elastic-wavefront-moe:      [Object optional: #t]
        spine-migration:            [Object optional: #t]
        device-slab:                [Object optional: #t])
       identity: 'wavefront/scope
       sealed: #t))
