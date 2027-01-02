;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +ensemble-host)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./host.ss")

(export make-ensemble-host-iface
        ResidencyEnsembleHostExports
        EnableResidencyEnsembleHost)

(defstruct ensemble-host-adapter () final: #t)
(defmethod {host-did ensemble-host-adapter}
  (lambda (_self host) (ensemble-host-did host)))
(defmethod {connected-peer-dids ensemble-host-adapter}
  (lambda (_self host) (ensemble-host-connected-peer-dids host)))
(defmethod {host-stats ensemble-host-adapter}
  (lambda (_self host) (ensemble-host-stats host)))

(def (make-ensemble-host-iface)
  (EnsembleHostIface (make-ensemble-host-adapter)))

(def ResidencyEnsembleHostExports
  (.o (feature := 'residency-ensemble-host)
      (implementation := 'residency-zero-mutex-coalescing-ensemble-actor-host)
      (library := 'tao3k/kontinuum/runtime/residency/features/ensemble-host/interface)
      (ensemble-host-iface := (make-ensemble-host-iface))
      (open-ensemble-actor-host := open-ensemble-actor-host)
      (ensemble-host-did := ensemble-host-did)
      (ensemble-host-stats := ensemble-host-stats)
      (ensemble-host-close! := ensemble-host-close!)))

(def (EnableResidencyEnsembleHost (inherited :~ object?))
  (.o (:: self inherited)
      (ensemble-host := ResidencyEnsembleHostExports)))
