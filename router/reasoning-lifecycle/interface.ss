;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.reasoning-lifecycle`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export ReasoningLifecycle)

(.def ReasoningLifecycle
  identity: 'reasoning-lifecycle
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.reasoning-speech-act-residency
          kontinuum.cap.ascent-think-causal-router)
  core:
  (.o admissions: (.o)
      scope-contract: ReasoningLifecycleRouterScopeType
      exports:
      (export-impl-slots impl.
        ReasoningLifecycleRouterProto.
        reasoning-lifecycle-router-metrics
        reset-reasoning-lifecycle-router-metrics!
        router-route-utterance-turn!
        router-plan-and-prestage-think-subgoal!
        router-unload-think-clause-causal!
        router-make-ascent-think-effect-cap
        router-recertify-reasoning-lifecycle-policy!))
  features: (.o))
