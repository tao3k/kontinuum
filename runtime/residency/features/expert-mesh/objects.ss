;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +expert-mesh)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./directory.ss")

(export make-expert-mesh-iface
        ResidencyExpertMeshExports
        EnableResidencyExpertMesh)

(defstruct expert-mesh-adapter () final: #t)
(defmethod {make-directory expert-mesh-adapter}
  (lambda (_self local-node-id) (new-expert-mesh-directory local-node-id)))
(defmethod {stats expert-mesh-adapter}
  (lambda (_self dir) (expert-mesh-stats dir)))
(defmethod {should-pull-peer? expert-mesh-adapter}
  (lambda (_self peer-xfer-ns peer-rtt-ns nvme-xfer-ns nvme-lat-ns)
    (should-pull-peer-expert? peer-xfer-ns peer-rtt-ns nvme-xfer-ns nvme-lat-ns)))

(def (make-expert-mesh-iface)
  (ExpertMeshIface (make-expert-mesh-adapter)))

(def ResidencyExpertMeshExports
  (.o (feature := 'residency-expert-mesh)
      (implementation := 'residency-p2p-expert-directory-raw-slab-lane-and-residency-bridge)
      (library := 'tao3k/kontinuum/runtime/residency/features/expert-mesh/interface)
      (expert-mesh-iface := (make-expert-mesh-iface))
      (new-expert-mesh-directory := new-expert-mesh-directory)
      (expert-mesh-stats := expert-mesh-stats)
      (should-pull-peer-expert? := should-pull-peer-expert?)))

(def (EnableResidencyExpertMesh (inherited :~ object?))
  (.o (:: self inherited)
      (expert-mesh := ResidencyExpertMeshExports)))
