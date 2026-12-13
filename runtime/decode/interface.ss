;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface (`runtime/decode/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export DecodeEngine)

(.def DecodeEngine
  identity: 'decode
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.speculative-decode
          kontinuum.cap.entropy-governor
          kontinuum.cap.suffix-drafter
          kontinuum.assurance.lossless-0ulp)
  core:
  (.o admissions: (.o)
      scope-contract: DecodeEngineScopeType
      exports:
      (export-impl-slots impl.
        registered-decode-strategies
        resolve-decode-strategy
        entropy-governed-wave-width
        run-decode-lossless-parity-check))
  features: '(speculative-draft
              epistemic-wave-governor
              unified-wave-compiler
              geometric-wave-horizon
              structural-grammar
              jacobi-lookahead
              epistemic-orchestrator
              mcone-stratum
              serving-regime-mop
              structural-cone-spec
              mcone-hole-mop
              bitplane-fastweight
              sampler-config
              plan-repair-verifier
              compute-dag-installer
              kbp-bilinear-decoder
              epistemic-slot-slab
              epistemic-frame-scheduler
              dense-router
              expert-planner
              gguf-tokenizer
              wavefront-runtime
              spine-lda-wavefront
              core-schedulers
              elastic-wavefront-moe
              spine-migration
              spec-verify-lanes
              execution-residency
              device-slab
              epistemic-annihilation-plane))
