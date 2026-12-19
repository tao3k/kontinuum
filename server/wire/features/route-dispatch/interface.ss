;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Interface: `server/wire/features/route-dispatch/interface.ss`
;;;
;;; Canonical Yuanxu Feature `(wire +route-dispatch)`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Feature
        (import: "types.ss")
        (import: "objects.ss"))

(.def Feature
  identity: '(wire +route-dispatch)
  parent:   'wire
  requires: '()
  implied-modules: '()
  refine:   EnableRouteDispatch
  contract: RouteDispatchScopeType
  scope-contract: RouteDispatchScopeType
  exports:  RouteDispatchExports)
