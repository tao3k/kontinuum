;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Pipelines`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Pipelines
        (import: "types.ss")
        (import: "objects.ss"))

(.def Pipelines
  identity: 'pipelines
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.composable-serving-pipelines
          kontinuum.cap.clos-stage-multidispatch
          kontinuum.cap.delimited-short-circuit-runner)
  core:
  (.o admissions: (.o)
      scope-contract: StdPipelinesScopeType
      exports:
      (.o prototypes: (.o stage-base: impl.PipelineStageBase.
                          guard-stage-mixin: impl.GuardStageMixin.
                          short-circuit-stage-mixin: impl.ShortCircuitStageMixin.
                          observability-stage-mixin: impl.ObservabilityStageMixin.)
          generics: (.o pipeline-stage-names: impl.pipeline-stage-names
                        pipeline-stage-admissible?: impl.pipeline-stage-admissible?
                        stage-dispatch: impl.stage-dispatch)
          runner: (.o run-stages: impl.run-pipeline-stages
                      make-typed-stage: impl.make-typed-pipeline-stage)))
  features: (.o))
