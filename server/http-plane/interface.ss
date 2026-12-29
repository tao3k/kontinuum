;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Server.HttpPlane`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export HttpPlane
        (import: "types.ss")
        (import: "objects.ss"))

(.def HttpPlane
  identity: 'http-plane
  tags: '(kontinuum kontinuum.layer.server kontinuum.cap.http-serving kontinuum.cap.yuanxu-gateway)
  core: (.o admissions: (.o)
            scope-contract: HttpPlaneScopeType
            exports:
            (export-impl-slots impl.
              HttpPlaneProto.
              HttpPlaneWithFeatures.
              http-plane-admissible?
              http-plane-enabled-features
              http-plane-feature-enabled?))
  features: '(decision-stream
              escalation-stream
              causal-operator
              mcone-serving
              microkernel-gateway
              cluster-gateway
              delimited-gateway
              l0-morphism-gateway))
