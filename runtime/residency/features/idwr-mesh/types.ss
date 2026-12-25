;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +idwr-mesh)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out IdwrMeshIface)
  ResidencyIdwrMeshFeatureContract)

(interface IdwrMeshIface
  (witness-pack range-offset profile-slot confidence-u8 trigger-tag flags)
  (witness-unpack witness-u64))

(def ResidencyIdwrMeshFeatureContract
  (make-feature-scope-contract
    'residency/idwr-mesh-feature
    'idwr-mesh
    'residency-idwr-mesh
    'residency-inline-decision-wave-router-and-ascent-actor-mesh))
