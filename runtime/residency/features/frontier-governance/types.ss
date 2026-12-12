;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/frontier-governance/types
;;; Feature:   `(residency +frontier-governance)` Platform-Agnostic
;;;            `:std/interface` Contracts & Yuanxu Feature Scope Contract.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO vendor
;;; names, ZERO C/FFI imports, ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out FrontierGovernanceIface)
  (interface-out VsyncWaveGuardIface)
  FrontierGovernanceFeatureContract)

;; Platform-agnostic nine-engine Still-Slab epistemic frontier governance contract.
(interface FrontierGovernanceIface
  (closed?) => :boolean
  (all-engines-safe?) => :boolean
  (graph-epoch) => :fixnum
  (rewind-epoch) => :fixnum
  (godelian-epoch) => :fixnum
  (certify-depth-exit-slab! layer z-top z-second check-us slice-us motif-key) => :t
  (telemetry) => :list)

;; Platform-agnostic 120Hz VSync pre-wave micro-quantum admission guard contract.
(interface VsyncWaveGuardIface
  (closed?) => :boolean
  (frame-epoch) => :fixnum
  (ui-headroom-us) => :fixnum
  (begin-frame! fg-waiting host-pressure) => :fixnum
  (admit! est-slice-us last-slice-us foreground?) => :t
  (telemetry) => :list)

(def FrontierGovernanceFeatureContract
  (make-feature-scope-contract
    'residency/frontier-governance-feature
    'frontier-governance
    'epistemic-frontier-governance
    'nine-engine-still-slab-frontier-vsync-and-depth-exit-governor
    required-export-slot: 'engine))
