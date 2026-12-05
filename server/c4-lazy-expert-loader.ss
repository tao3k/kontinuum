;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Server Facade for ADR-0074 Residency, Temporal-ASCENT & Pareto Evolution.
;;; Core domain implementations live in their standalone runtime modules:
;;;   - `:tao3k/kontinuum/runtime/residency/c4-lazy-loader`
;;;   - `:tao3k/kontinuum/runtime/residency/host-load-balancer`
;;;   - `:tao3k/kontinuum/runtime/temporal-causality/expert-trigger`
;;;   - `:tao3k/kontinuum/runtime/evolution/overclock-pareto`

(import :tao3k/kontinuum/runtime/residency/c4-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/three-cadence-runtime)

(export (import: :tao3k/kontinuum/runtime/residency/c4-lazy-loader)
        (import: :tao3k/kontinuum/runtime/residency/host-load-balancer)
        (import: :tao3k/kontinuum/runtime/residency/three-cadence-runtime))
