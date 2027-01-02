;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface (`runtime/epistemic-collapse/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export EpistemicCollapse
        (import: "types.ss" "objects.ss"))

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
      (.o registered-decode-strategies: registered-decode-strategies
          resolve-decode-strategy: resolve-decode-strategy
          entropy-governed-wave-width: entropy-governed-wave-width
          run-decode-lossless-parity-check: run-decode-lossless-parity-check))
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
