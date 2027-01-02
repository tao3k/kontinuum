;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +offheap-data-lane)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./lane.ss")

(export make-offheap-data-lane-iface
        ResidencyOffheapDataLaneExports
        EnableResidencyOffheapDataLane)

(defstruct offheap-data-lane-adapter () final: #t)
(defmethod {aead-available? offheap-data-lane-adapter}
  (lambda (_self) (offheap-aead-available?)))
(defmethod {probe-transport-caps offheap-data-lane-adapter}
  (lambda (_self) (offheap-probe-transport-caps)))
(defmethod {select-transport-driver offheap-data-lane-adapter}
  (lambda (_self shm-ok? require-aead? caps-s32 mtls-ok? payload-bytes)
    (offheap-select-transport-driver shm-ok? require-aead? caps-s32 mtls-ok? payload-bytes)))

(def (make-offheap-data-lane-iface)
  (OffheapDataLaneIface (make-offheap-data-lane-adapter)))

(def ResidencyOffheapDataLaneExports
  (.o (feature := 'residency-offheap-data-lane)
      (implementation := 'residency-striped-tcp-aead-offheap-data-lane)
      (library := 'tao3k/kontinuum/runtime/residency/features/offheap-data-lane/interface)
      (offheap-data-lane-iface := (make-offheap-data-lane-iface))
      (offheap-aead-available? := offheap-aead-available?)
      (offheap-probe-transport-caps := offheap-probe-transport-caps)
      (offheap-select-transport-driver := offheap-select-transport-driver)
      (open-offheap-data-server! := open-offheap-data-server!)
      (connect-offheap-data-client! := connect-offheap-data-client!)))

(def (EnableResidencyOffheapDataLane (inherited :~ object?))
  (.o (:: self inherited)
      (offheap-data-lane := ResidencyOffheapDataLaneExports)))
