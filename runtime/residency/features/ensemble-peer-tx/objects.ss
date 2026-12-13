;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +ensemble-peer-tx)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./tx.ss")

(export make-ensemble-peer-tx-iface
        ResidencyEnsemblePeerTxExports
        EnableResidencyEnsemblePeerTx)

(defstruct ensemble-peer-tx-adapter () final: #t)
(defmethod {coalesce-max-frames ensemble-peer-tx-adapter} (lambda (_self) +tx-coalesce-max-frames+))
(defmethod {coalesce-max-bytes ensemble-peer-tx-adapter} (lambda (_self) +tx-coalesce-max-bytes+))
(defmethod {scratch-cap-bytes ensemble-peer-tx-adapter} (lambda (_self) +tx-scratch-cap-bytes+))
(defmethod {channel? ensemble-peer-tx-adapter} (lambda (_self obj) (peer-channel? obj)))

(def (make-ensemble-peer-tx-iface)
  (EnsemblePeerTxIface (make-ensemble-peer-tx-adapter)))

(def ResidencyEnsemblePeerTxExports
  (.o (feature := 'residency-ensemble-peer-tx)
      (implementation := 'residency-actor-lockfree-peer-tx-coalescing-channel)
      (library := 'tao3k/kontinuum/runtime/residency/features/ensemble-peer-tx/interface)
      (ensemble-peer-tx-iface := (make-ensemble-peer-tx-iface))
      (new-peer-channel := new-peer-channel)
      (spawn-channel-tx-actor! := spawn-channel-tx-actor!)
      (enqueue-tx-item! := enqueue-tx-item!)
      (close-data-channel! := close-data-channel!)))

(def (EnableResidencyEnsemblePeerTx (inherited :~ object?))
  (.o (:: self inherited)
      (ensemble-peer-tx := ResidencyEnsemblePeerTxExports)))
