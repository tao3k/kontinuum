;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .mix)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.)
        (prefix-in "latent-loop-controller.ss" ll.)
        (prefix-in "oestm-single-flight.ss" osf.)
        (prefix-in "micro-quantum-pareto-governor.ss" mqp.))

(export BeyondTransformer)

(.def BeyondTransformer
  identity: 'beyond-transformer
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.beyond-transformer
          kontinuum.cap.epistemic-wy-fold
          kontinuum.cap.margin-certified-depth-exit
          kontinuum.cap.oestm-single-flight
          kontinuum.cap.micro-quantum-pareto-governor
          kontinuum.assurance.conformal-risk-semiring)
  core:
  (.o admissions: (.o)
      scope-contract: BeyondTransformerScopeType
      exports:
      (.mix
        (export-impl-slots impl.
          bt-think-fold-admissible?
          bt-boundary-safe-think-fold-admissible?
          bt-lemma-capsule-bytes-bounded?
          bt-depth-exit-admissible?
          bt-mcde-moe-admissible?
          bt-latent-loop-step-verdict
          bt-dflash-tri-epoch-handoff
          bt-minimax-cold-expert-offload?
          create-beyond-transformer-session
          beyond-transformer-observe-piece!
          beyond-transformer-session-boundary-safe?
          beyond-transformer-observe-wave!
          beyond-transformer-certify-depth-exit!
          beyond-transformer-evaluate-mcde-moe!
          beyond-transformer-metrics
          beyond-transformer-component-sealed?)
        (export-impl-slots ll.
          create-latent-loop-controller
          latent-loop-controller-step!
          latent-loop-handoff-to-dflash!
          latent-loop-metrics
          reset-latent-loop-metrics!)
        (export-impl-slots osf.
          oestm-orthogonal-admissible?
          oestm-bank-create
          oestm-make-tx
          oestm-commit-tx!
          promise-key-coherent?
          linear-dma-pool-create
          single-flight-run-batch-srfi226!
          oestm-single-flight-metrics
          reset-oestm-single-flight-metrics!)
        (export-impl-slots mqp.
          run-preemptive-micro-quantum-schedule!
          evolution-vector-admissible?
          pareto-strictly-better?
          next-step-toward-shannon-floor
          pareto-governor-create
          pareto-governor-propose-evolution!
          micro-quantum-pareto-metrics
          reset-micro-quantum-pareto-metrics!)))
  features: (.o))
