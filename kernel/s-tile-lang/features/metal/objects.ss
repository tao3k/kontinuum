;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../target-backend-base.ss"
        (prefix-in "./lowering.ss" lo.)
        (prefix-in "./physics.ss" ph.)
        (prefix-in "./firewall.ss" fw.))

(export MetalBackend. s-tile-lang-metal-feature EnableSTileLangMetal)

(.def (MetalBackend. self [TargetBackendBase.])
  backend-id:       "metal"
  backend-sym:      'metal
  device-class:     'gpu
  execution-models: '(simt-warp)
  lowering:         lo.MetalTileLowering.
  pipe-lowering:    #f
  physics:          ph.MetalAppleSiliconPhysics.
  physics-profiles: (list ph.MetalAppleSiliconPhysics.)
  csrc-dir:         "csrc/backends/metal"
  scheduler-caps:   '(simdgroup-mma-8x8 uma-zero-copy packed-char4-s8)
  certify-cst:      fw.certify-metal-kernel-cst
  certify-ast:      fw.certify-metal-kernel-ast
  knowledge-ledger: fw.resolve-metal-knowledge-ledger)

(.def s-tile-lang-metal-feature
  feature: 's-tile-lang-metal
  implementation: 'apple-metal-3-msl-simdgroup-backend
  (MetalBackend. := MetalBackend.)
  (lowering := lo.MetalTileLowering.)
  (physics := ph.MetalAppleSiliconPhysics.)
  (certify-kernel-ast := fw.certify-metal-kernel-ast)
  (certify-kernel-cst := fw.certify-metal-kernel-cst)
  (splitk-wks-admissible? := fw.metal-splitk-wks-admissible?)
  (resolve-knowledge-ledger := fw.resolve-metal-knowledge-ledger))

(def (EnableSTileLangMetal (inherited :~ object?))
  (.o (:: self inherited)
      (metal := s-tile-lang-metal-feature)))
