;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +expert-mesh)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ExpertMeshIface)
  ResidencyExpertMeshFeatureContract)

(interface ExpertMeshIface
  (make-directory local-node-id)
  (stats dir)
  (should-pull-peer? peer-xfer-ns peer-rtt-ns nvme-xfer-ns nvme-lat-ns))

(def ResidencyExpertMeshFeatureContract
  (make-feature-scope-contract
    'residency/expert-mesh-feature
    'expert-mesh
    'residency-expert-mesh
    'residency-p2p-expert-directory-raw-slab-lane-and-residency-bridge))
