;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Interface: `server/http-plane/features/route-dispatch/interface.ss`
;;;
;;; Canonical Yuanxu Feature `(http-plane +route-dispatch)`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Feature)

(.def Feature
  identity: '(http-plane +route-dispatch)
  parent:   'http-plane
  scope-contract: RouteDispatchScopeType
  exports:
  (.o dispatcher:                               UnifiedRouteDispatcher.
      derive-unified-route-dispatcher:          derive-unified-route-dispatcher
      create-unified-route-dispatcher:          create-unified-route-dispatcher
      default-unified-route-dispatcher:         default-unified-route-dispatcher
      register-unified-route-backend!:          register-unified-route-backend!
      lookup-unified-route-backend:             lookup-unified-route-backend
      unified-route-dispatcher-stats:           unified-route-dispatcher-stats
      unified-validate-canonical-chat-ingress:  unified-validate-canonical-chat-ingress
      unified-dispatch-canonical-chat!:         unified-dispatch-canonical-chat!))
