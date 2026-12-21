;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface (`runtime/epistemic-collapse/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export EpistemicCollapse)

(.def EpistemicCollapse
  identity: 'epistemic-collapse
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.epistemic-collapse
          kontinuum.cap.entropy-governor
          kontinuum.cap.suffix-drafter
          kontinuum.assurance.lossless-0ulp)
  core:
  (.o admissions: (.o)
      scope-contract: EpistemicCollapseScopeType
      exports:
      (export-impl-slots impl.
        registered-decode-strategies
        resolve-decode-strategy
        entropy-governed-wave-width
        run-decode-lossless-parity-check))
  features: '(speculative-draft
              dflash-runtime
              eagle-runtime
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
              kbp-bilinear-decoder
              epistemic-slot-slab
              epistemic-frame-scheduler
              spec-verify-lanes
              execution-residency
              epistemic-annihilation-plane))
