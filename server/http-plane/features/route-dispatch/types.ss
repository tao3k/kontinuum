;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Types: `server/http-plane/features/route-dispatch/types.ss`
;;;
;;; Single canonical fail-closed HTTP `/v1/chat/completions` & `/v1/completions`
;;; ingress firewall and lock-free `:clan/poo` backend dispatcher (`REQ-DELC-62`).
;;; Eliminates the Quarter-Defense vulnerability across all 4 HTTP stacks
;;; (`http-plane`, `delimited-control`, `idwr-mesh`, `delta-strata`).
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export
  (struct-out route-backend-descriptor)
  (struct-out route-ingress-verdict)
  (struct-out unified-route-dispatcher)
  RouteDispatchScopeType)

(declare (block) (standard-bindings) (extended-bindings))

;; Registered HTTP serving backend plugin (`'http-plane | 'delimited-control | 'idwr-mesh | 'delta-strata`).
(defstruct route-backend-descriptor
  ((backend-id            : :symbol)
   (max-body-bytes        : :fixnum)
   (require-memory-admit? : :boolean)
   (handler               : :procedure))
  final: #t)

;; Fail-closed ingress firewall verdict returned BEFORE any backend execution.
(defstruct route-ingress-verdict
  ((admitted?   : :boolean)
   (http-status : :fixnum)
   (error-code  : :string)
   (reason      : :string))
  final: #t)

;; Lock-free atomic-box COW route dispatcher with wait-free security telemetry.
(defstruct unified-route-dispatcher
  ((backends-box        : :t)
   (admitted-box        : :t)
   (rejected-route-box  : :t)
   (rejected-size-box   : :t)
   (rejected-bounds-box : :t)
   (rejected-memory-box : :t))
  final: #t)

(def RouteDispatchScopeType
  (make-feature-scope-contract
    'http-plane/route-dispatch-feature
    'route-dispatch
    'route-dispatch
    'unified-canonical-http-serving-dispatch
    required-export-slot: 'dispatcher))
