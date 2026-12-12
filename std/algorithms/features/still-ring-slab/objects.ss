;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../still-ring-slab.ss")

(export still-ring-slab-feature EnableStillRingSlab)

(.def still-ring-slab-feature
  feature: 'still-ring-slab
  implementation: 'srfi-atomic-immortal-still-u8-ring-slab
  (StillByteRingSlab. := StillByteRingSlab.)
  (still-byte-ring-create := still-byte-ring-create)
  (still-byte-ring-depth := still-byte-ring-depth)
  (still-byte-ring-free-slots := still-byte-ring-free-slots)
  (still-byte-ring-try-enqueue-slice! := still-byte-ring-try-enqueue-slice!)
  (still-byte-ring-try-dequeue-slice! := still-byte-ring-try-dequeue-slice!)
  (still-byte-ring-try-read-from-port! := still-byte-ring-try-read-from-port!)
  (still-byte-ring-try-write-to-port! := still-byte-ring-try-write-to-port!))

(def (EnableStillRingSlab (inherited :~ object?))
  (.o (:: self inherited)
      (still-ring-slab := still-ring-slab-feature)))
