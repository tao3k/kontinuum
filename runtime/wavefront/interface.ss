;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface (`runtime/wavefront/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export WavefrontEngine
        (import: "types.ss")
        (import: "objects.ss"))

(.def WavefrontEngine
  identity: 'wavefront
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.wavefront-execution
          kontinuum.cap.gpu-tape-compiler
          kontinuum.cap.expert-slab-residency
          kontinuum.assurance.lossless-0ulp)
  core:
  (.o admissions: (.o)
      scope-contract: WavefrontScopeType
      exports:
      (.o wavefront-substrate-id: impl.wavefront-substrate-id
          wavefront-active-features: impl.wavefront-active-features))
  features: '(epistemic-wave-governor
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
              latent-depth-loop
              quaternary-state-manifold
              spine-migration
              device-slab))
