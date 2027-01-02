;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +shm-slab-lane)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ShmSlabLaneIface)
  ResidencyShmSlabLaneFeatureContract)

(interface ShmSlabLaneIface
  (ring-closed? ring)
  (choose-workers count byte-len pressure-pct)
  (ring-stats ring))

(def ResidencyShmSlabLaneFeatureContract
  (make-feature-scope-contract
    'residency/shm-slab-lane-feature
    'shm-slab-lane
    'residency-shm-slab-lane
    'residency-posix-shm-offheap-slab-ring-lane))
