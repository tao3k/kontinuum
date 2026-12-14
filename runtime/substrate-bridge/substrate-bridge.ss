;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Substrate Framework Boundary Bridge (`runtime/substrate-bridge/substrate-bridge.ss`, ADR-0089).
;;;
;;; Thin substrate-edge adapter docking onto Tier-1 POO CLOS-MOP
;;; `SubstrateIsaCapsPortCap.` (`std/contracts/substrate-isa-caps-port-capability.ss`)
;;; and re-exporting its canonical `substrate-caps` manifest, ISA bitmasks, and
;;; predicates for substrate-edge integration fixtures.
;;;
;;; Production modules outside `runtime/substrate-bridge/` import
;;; `:tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability` directly
;;; (enforced mechanically by `NON_SUBSTRATE_IMPORTS_SUBSTRATE_ISA_BRIDGE=0`).

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        (only-in :tao3k/kontinuum/std/contracts/capability-mop active-capability-slice))

(export (import: :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability)
        NativeSubstrateIsaCapsPortCap.
        dock-native-substrate-isa-caps-port-capability!)

(def NativeSubstrateIsaCapsPortCap.
  (make-hermetic-substrate-isa-caps-port 'native-substrate-isa-caps-port))

(def (dock-native-substrate-isa-caps-port-capability! (force? : :boolean := #f)) => :void
  (when (or force? (not (active-capability-slice 'substrate.isa-caps-port)))
    (register-substrate-isa-caps-port-capability! NativeSubstrateIsaCapsPortCap.))
  (void))
