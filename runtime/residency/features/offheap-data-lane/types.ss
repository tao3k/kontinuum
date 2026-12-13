;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +offheap-data-lane)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out OffheapDataLaneIface)
  ResidencyOffheapDataLaneFeatureContract)

(interface OffheapDataLaneIface
  (aead-available?)
  (probe-transport-caps)
  (select-transport-driver shm-ok? require-aead? caps-s32 mtls-ok? payload-bytes))

(def ResidencyOffheapDataLaneFeatureContract
  (make-feature-scope-contract
    'residency/offheap-data-lane-feature
    'offheap-data-lane
    'residency-offheap-data-lane
    'residency-striped-tcp-aead-offheap-data-lane))
