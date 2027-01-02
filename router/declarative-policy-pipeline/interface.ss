;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Router.declarative-policy-pipeline`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export DeclarativePolicyPipeline)

(.def DeclarativePolicyPipeline
  identity: 'declarative-policy-pipeline
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.declarative-router-policy-pipeline
          kontinuum.cap.post-wave-residual-feedback-calibration
          kontinuum.cap.multilayer-1cb-superblock-stitching)
  core:
  (.o admissions: (.o)
      scope-contract: RouterDeclarativePolicyPipelineScopeType
      exports:
      (export-impl-slots impl.
        RouterDeclarativePolicyPipelineProto.
        router-declarative-policy-pipeline-metrics
        reset-router-declarative-policy-pipeline-metrics!
        make-default-router-declarative-policy-stages
        router-execute-declarative-policy-pipeline!
        router-recertify-declarative-policy-pipeline!))
  features: (.o))
