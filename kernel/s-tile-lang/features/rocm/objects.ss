;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../target-backend-base.ss"
        (prefix-in "./lowering.ss" lo.)
        (prefix-in "./physics.ss" ph.))

(export RocmBackend. s-tile-lang-rocm-feature EnableSTileLangRocm)

(.def (RocmBackend. self [TargetBackendBase.])
  backend-id:       "rocm"
  backend-sym:      'rocm
  device-class:     'gpu
  execution-models: '(simt-warp)
  lowering:         lo.RocmTileLowering.
  pipe-lowering:    #f
  physics:          ph.RocmCdnaPhysics.
  physics-profiles: (list ph.RocmCdnaPhysics.)
  csrc-dir:         "csrc/backends/rocm"
  scheduler-caps:   '(wave64-mfma lds-bank-opt hip-wave-shuffle))

(.def s-tile-lang-rocm-feature
  feature: 's-tile-lang-rocm
  implementation: 'amd-rocm-hip-wave64-cdna-backend
  (RocmBackend. := RocmBackend.)
  (lowering := lo.RocmTileLowering.)
  (physics := ph.RocmCdnaPhysics.))

(def (EnableSTileLangRocm (inherited :~ object?))
  (.o (:: self inherited)
      (rocm := s-tile-lang-rocm-feature)))
