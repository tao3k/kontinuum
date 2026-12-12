;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export HttpPlane)

(.def HttpPlane
  identity: 'http-plane
  tags: '(kontinuum kontinuum.layer.server kontinuum.cap.http-serving)
  core: (.o admissions: (.o)
            scope-contract: DomainScopeType
            exports: (.o name: impl.module-name
                         runtime-plane: impl.module-runtime-plane
                         library-roots: impl.library-roots))
  features: '(causal-operator
              route-dispatch
              decision-stream
              escalation-stream))
