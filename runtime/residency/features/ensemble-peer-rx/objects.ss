;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +ensemble-peer-rx)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./rx.ss")

(export make-ensemble-peer-rx-iface
        ResidencyEnsemblePeerRxExports
        EnableResidencyEnsemblePeerRx)

(defstruct ensemble-peer-rx-adapter () final: #t)
(defmethod {disconnect-workers ensemble-peer-rx-adapter}
  (lambda (_self total-cores vm-procs pressure-level)
    (compute-adaptive-disconnect-workers total-cores vm-procs pressure-level)))
(defmethod {resolve-disconnect-workers ensemble-peer-rx-adapter}
  (lambda (_self) (resolve-adaptive-disconnect-workers)))
(defmethod {remove-eq-item ensemble-peer-rx-adapter}
  (lambda (_self target lst) (remove-eq-item target lst)))

(def (make-ensemble-peer-rx-iface)
  (EnsemblePeerRxIface (make-ensemble-peer-rx-adapter)))

(def ResidencyEnsemblePeerRxExports
  (.o (feature := 'residency-ensemble-peer-rx)
      (implementation := 'residency-actor-peer-rx-direct-reply-dispatcher)
      (library := 'tao3k/kontinuum/runtime/residency/features/ensemble-peer-rx/interface)
      (ensemble-peer-rx-iface := (make-ensemble-peer-rx-iface))
      (disconnect-policy := NativeTransportDisconnectPolicy.)
      (compute-adaptive-disconnect-workers := compute-adaptive-disconnect-workers)
      (resolve-adaptive-disconnect-workers := resolve-adaptive-disconnect-workers)
      (direct-reply-callback-fault-count := direct-reply-callback-fault-count)
      (reset-direct-reply-callback-fault-count! := reset-direct-reply-callback-fault-count!)
      (deliver-inbound-reply-entry! := deliver-inbound-reply-entry!)
      (dispatch-inbound-envelope-tables! := dispatch-inbound-envelope-tables!)
      (dispatch-inbound-fast-rpc-tables! := dispatch-inbound-fast-rpc-tables!)
      (call-fast-rpc-on-tables! := call-fast-rpc-on-tables!)
      (send-raw-slab-on-tables! := send-raw-slab-on-tables!)
      (dial-parallel-data-lanes-nursery! := dial-parallel-data-lanes-nursery!)
      (spawn-channel-rx-actor! := spawn-channel-rx-actor!)))

(def (EnableResidencyEnsemblePeerRx (inherited :~ object?))
  (.o (:: self inherited)
      (ensemble-peer-rx := ResidencyEnsemblePeerRxExports)))
