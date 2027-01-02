;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../target-backend-base.ss"
        (prefix-in "./lowering-simt.ss" lo-simt.)
        (prefix-in "./lowering-pipe.ss" lo-pipe.)
        (prefix-in "./physics.ss" ph.)
        (prefix-in "./shadow-firewall.ss" fw.)
        (prefix-in "./pareto.ss" par.))

(export AscendBackend. s-tile-lang-ascend-feature EnableSTileLangAscend)

(.def (AscendBackend. self [TargetBackendBase.])
  backend-id:       "ascend"
  backend-sym:      'ascend
  device-class:     'npu
  execution-models: '(simt-warp npu-bulk-pipe)
  lowering:         lo-simt.AscendTileLowering.
  pipe-lowering:    lo-pipe.AscendPipeTileLowering.
  physics:          ph.Ascend910BPhysics.
  physics-profiles: (list ph.Ascend910BPhysics. ph.Ascend910CPhysics. ph.TpuV5ePhysics. ph.Xdna2Physics.)
  csrc-dir:         "csrc/backends/ascend"
  scheduler-caps:   '(davinci-5tier-sram cube-16x16x16-fractal aic-1-aiv-2-disagg pingpong-ub-cube shadow-firewall pareto-autotune)
  knowledge-ledger: fw.resolve-npu-knowledge-ledger)

(.def s-tile-lang-ascend-feature
  feature: 's-tile-lang-ascend
  implementation: 'huawei-ascend-davinci-dual-simt-and-bulk-pipe-backend
  (AscendBackend. := AscendBackend.)
  (lowering := lo-simt.AscendTileLowering.)
  (pipe-lowering := lo-pipe.AscendPipeTileLowering.)
  (physics := ph.Ascend910BPhysics.)
  (admit-shadow-candidate := fw.admit-npu-shadow-candidate)
  (auto-tune-tile-schedule := par.auto-tune-npu-tile-schedule))

(def (EnableSTileLangAscend (inherited :~ object?))
  (.o (:: self inherited)
      (ascend := s-tile-lang-ascend-feature)))
