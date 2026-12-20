;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Implementation Objects for `runtime/wavefront/` (`runtime/wavefront/objects.ss`).

(import "types.ss"
        "./lazy-residency-view.ss")

(export
  (import: "./lazy-residency-view.ss")
  wavefront-substrate-id
  wavefront-active-features)

(def (wavefront-substrate-id) => :string
  "kontinuum-wavefront-substrate")

(def (wavefront-active-features) => :list
  '(epistemic-wave-governor
    unified-wave-compiler
    geometric-wave-horizon
    compute-dag-installer
    dense-router
    expert-planner
    gguf-tokenizer
    wavefront-runtime
    spine-lda-wavefront
    core-schedulers
    elastic-wavefront-moe
    spine-migration
    device-slab))
