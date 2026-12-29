;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `(decode +device-slab)` (`REQ-DELC-58`).

(import (only-in :clan/poo/object .def .o)
        "./types.ss"
        "./objects.ss")

(export Feature
        DeviceSlabExports
        EnableDeviceSlab)

(.def Feature
  identity: 'device-slab
  implementation: 'epoch-quiesced-device-slab-allocator
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.feature.decode
          kontinuum.feature.device-slab
          kontinuum.cap.zero-uaf-slab-reclaim)
  requires: '()
  exports: DeviceSlabExports
  refinement: EnableDeviceSlab)
