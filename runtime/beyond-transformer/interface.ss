;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export BeyondTransformer)

(.def BeyondTransformer
  identity: 'beyond-transformer
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.beyond-transformer
          kontinuum.cap.epistemic-wy-fold
          kontinuum.cap.margin-certified-depth-exit
          kontinuum.assurance.conformal-risk-semiring)
  core:
  (.o admissions: (.o)
      scope-contract: BeyondTransformerScopeType
      exports:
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
        beyond-transformer-component-sealed?))
  features: (.o))
