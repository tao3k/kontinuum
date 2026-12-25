;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Typed Contracts & `:std/interface` Boundary for
;;; `(decode +compute-dag-installer)`
;;; (`runtime/wavefront/features/compute-dag-installer/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode)

(export
  (interface-out ComputeDagInstallerIface)
  DecodeComputeDagInstallerFeatureContract)

(interface ComputeDagInstallerIface
  (model-arch-kind model) => :symbol
  (install-dag! engine (dag : lowered-dag)) => :boolean
  (install-plan! engine (plan : compiled-plan)) => :boolean
  (sync-regime! engine model (audit? : :boolean) (observed-regime : :symbol)
                (b-ridge : :fixnum) (hold-waves : :fixnum)) => :boolean
  (reset-controller!) => :void
  (hotswap-count) => :fixnum
  (current-dag)
  (current-plan)
  (health-payload engine))

(def DecodeComputeDagInstallerFeatureContract
  (make-feature-scope-contract
    'decode/compute-dag-installer-feature
    'compute-dag-installer
    'decode-compute-dag-installer
    'scheme-compute-dag-and-plan-bytecode-atomic-installer
    required-export-slot: 'compute-dag-installer-iface))
