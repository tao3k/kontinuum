;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +shm-slab-lane)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./lane.ss")

(export make-shm-slab-lane-iface
        ResidencyShmSlabLaneExports
        EnableResidencyShmSlabLane)

(defstruct shm-slab-lane-adapter () final: #t)
(defmethod {ring-closed? shm-slab-lane-adapter}
  (lambda (_self ring) (shm-ring-closed? ring)))
(defmethod {choose-workers shm-slab-lane-adapter}
  (lambda (_self count byte-len pressure-pct)
    (shm-par-choose-workers count byte-len pressure-pct)))
(defmethod {ring-stats shm-slab-lane-adapter}
  (lambda (_self ring) (shm-ring-stats ring)))

(def (make-shm-slab-lane-iface)
  (ShmSlabLaneIface (make-shm-slab-lane-adapter)))

(def ResidencyShmSlabLaneExports
  (.o (feature := 'residency-shm-slab-lane)
      (implementation := 'residency-posix-shm-offheap-slab-ring-lane)
      (library := 'tao3k/kontinuum/runtime/residency/features/shm-slab-lane/interface)
      (shm-slab-lane-iface := (make-shm-slab-lane-iface))
      (NativeDataPlaneLifecyclePolicy. := NativeDataPlaneLifecyclePolicy.)
      (open-shm-slab-ring! := open-shm-slab-ring!)
      (close-shm-slab-ring! := close-shm-slab-ring!)
      (shm-par-choose-workers := shm-par-choose-workers)
      (shm-ring-stats := shm-ring-stats)))

(def (EnableResidencyShmSlabLane (inherited :~ object?))
  (.o (:: self inherited)
      (shm-slab-lane := ResidencyShmSlabLaneExports)))
