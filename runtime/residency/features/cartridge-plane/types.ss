;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +cartridge-plane)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out CartridgePlaneIface)
  ResidencyCartridgePlaneFeatureContract)

(interface CartridgePlaneIface
  (save-disk! cart path)
  (load-disk! path req-domain req-policy-seal)
  (make-bank max-composed)
  (register-cartridge! bank cart)
  (get-cartridge bank cid expected-domain expected-policy-seal)
  (compose-order! bank module-ids req-domain req-policy-seal strategy slab-pool)
  (telemetry-snapshot bank)
  (make-mount-effect-handler bank strategy slab-pool))

(def ResidencyCartridgePlaneFeatureContract
  (make-feature-scope-contract
    'residency/cartridge-plane-feature
    'cartridge-plane
    'residency-cartridge-plane
    'residency-gdn-algebraic-cartridge-bank-and-persistence-engine))
