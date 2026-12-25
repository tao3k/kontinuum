;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +silicon-concurrency)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./topology.ss")

(export make-silicon-concurrency-iface
        ResidencySiliconConcurrencyExports
        EnableResidencySiliconConcurrency)

(defstruct silicon-concurrency-adapter () final: #t)
(defmethod {probe-topology silicon-concurrency-adapter}
  (lambda (_self) (probe-silicon-topology)))
(defmethod {choose-workers silicon-concurrency-adapter}
  (lambda (_self topo lane-sym want-tasks)
    (silicon-choose-workers topo lane-sym want-tasks)))
(defmethod {align-cacheline silicon-concurrency-adapter}
  (lambda (_self topo n) (silicon-align-cacheline topo n)))

(def (make-silicon-concurrency-iface)
  (SiliconConcurrencyIface (make-silicon-concurrency-adapter)))

(def ResidencySiliconConcurrencyExports
  (.o (feature := 'residency-silicon-concurrency)
      (implementation := 'residency-single-host-silicon-topology-and-lane-affinity)
      (library := 'tao3k/kontinuum/runtime/residency/features/silicon-concurrency/interface)
      (silicon-concurrency-iface := (make-silicon-concurrency-iface))
      (probe-silicon-topology := probe-silicon-topology)
      (silicon-choose-workers := silicon-choose-workers)
      (silicon-align-cacheline := silicon-align-cacheline)
      (silicon-align-vm-page := silicon-align-vm-page)))

(def (EnableResidencySiliconConcurrency (inherited :~ object?))
  (.o (:: self inherited)
      (silicon-concurrency := ResidencySiliconConcurrencyExports)))
