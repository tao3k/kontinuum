;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.)
        (rename-in "./features/causal-operator/interface.ss"
                   (Feature CausalOperatorFeature))
        (rename-in "./features/route-dispatch/interface.ss"
                   (Feature RouteDispatchFeature))
        (rename-in "./features/decision-stream/interface.ss"
                   (Feature DecisionStreamFeature))
        (rename-in "./features/escalation-stream/interface.ss"
                   (Feature EscalationStreamFeature)))
(export HttpPlane)

(.def HttpPlane
  identity: 'http-plane
  tags: '(kontinuum kontinuum.layer.server kontinuum.cap.http-serving)
  core: (.o admissions: (.o)
            scope-contract: DomainScopeType
            exports: (.o name: impl.module-name
                         runtime-plane: impl.module-runtime-plane
                         library-roots: impl.library-roots))
  features: (.o causal-operator: CausalOperatorFeature
                route-dispatch:  RouteDispatchFeature
                decision-stream:   DecisionStreamFeature
                escalation-stream: EscalationStreamFeature))
