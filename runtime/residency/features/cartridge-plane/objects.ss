;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +cartridge-plane)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./bank.ss")

(export make-cartridge-plane-iface
        ResidencyCartridgePlaneExports
        EnableResidencyCartridgePlane)

(defstruct cartridge-plane-adapter () final: #t)
(defmethod {save-disk! cartridge-plane-adapter}
  (lambda (_self cart path)
    (save-gdn-cartridge-disk! cart path)))
(defmethod {load-disk! cartridge-plane-adapter}
  (lambda (_self path req-domain req-policy-seal)
    (load-gdn-cartridge-disk! path req-domain req-policy-seal)))
(defmethod {make-bank cartridge-plane-adapter}
  (lambda (_self max-composed)
    (make-gdn-cartridge-bank max-composed: max-composed)))
(defmethod {register-cartridge! cartridge-plane-adapter}
  (lambda (_self bank cart)
    (bank-register-cartridge! bank cart)))
(defmethod {get-cartridge cartridge-plane-adapter}
  (lambda (_self bank cid expected-domain expected-policy-seal)
    (bank-get-cartridge bank cid expected-domain expected-policy-seal)))
(defmethod {compose-order! cartridge-plane-adapter}
  (lambda (_self bank module-ids req-domain req-policy-seal strategy slab-pool)
    (bank-compose-order! bank module-ids req-domain req-policy-seal
                         strategy: strategy slab-pool: slab-pool)))
(defmethod {telemetry-snapshot cartridge-plane-adapter}
  (lambda (_self bank)
    (bank-telemetry-snapshot bank)))
(defmethod {make-mount-effect-handler cartridge-plane-adapter}
  (lambda (_self bank strategy slab-pool)
    (make-cartridge-mount-effect-handler bank strategy: strategy slab-pool: slab-pool)))

(def (make-cartridge-plane-iface)
  (CartridgePlaneIface (make-cartridge-plane-adapter)))

(def ResidencyCartridgePlaneExports
  (.o (feature := 'residency-cartridge-plane)
      (implementation := 'residency-gdn-algebraic-cartridge-bank-and-persistence-engine)
      (library := 'tao3k/kontinuum/runtime/residency/features/cartridge-plane/interface)
      (cartridge-plane-iface := (make-cartridge-plane-iface))
      (gdn-cartridge-disk-schema := +gdn-cartridge-disk-schema+)
      (emmu-effect-mount-cartridge := +emmu-effect-mount-cartridge+)
      (save-gdn-cartridge-disk! := save-gdn-cartridge-disk!)
      (load-gdn-cartridge-disk! := load-gdn-cartridge-disk!)
      (make-gdn-cartridge-bank := make-gdn-cartridge-bank)
      (bank-register-cartridge! := bank-register-cartridge!)
      (bank-get-cartridge := bank-get-cartridge)
      (bank-compose-order! := bank-compose-order!)
      (bank-telemetry-snapshot := bank-telemetry-snapshot)
      (make-cartridge-mount-effect-handler := make-cartridge-mount-effect-handler)))

(def (EnableResidencyCartridgePlane (inherited :~ object?))
  (.o (:: self inherited)
      (cartridge-plane := ResidencyCartridgePlaneExports)))
