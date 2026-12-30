;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export TileSchedule
        (import: "types.ss")
        (import: "objects.ss"))

(.def TileSchedule
  identity: 'tile-schedule
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.persistent-kernel
          kontinuum.cap.composable-schedule-dsl
          kontinuum.cap.pareto-tile-engine
          kontinuum.cap.csr-dag-analyzer
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: TileScheduleScopeType
      exports:
      (.o synthesize-megakernel-schedule: impl.synthesize-megakernel-schedule
          tile-task-valid?: impl.tile-task-valid?
          prototypes: (.o base: impl.TileTaskDescriptor.
                          rmsnorm: impl.RMSNormTile.
                          qkv-proj: impl.QKVProjectionTile.
                          tree-attention: impl.TreeAttentionTile.
                          ssm-step: impl.SSMStepTile.)
          contracts: (.o tile-task: impl.TileTaskContract)
          make-canonical-clause-program: impl.make-canonical-clause-program
          make-mixed-family-decode-program: impl.make-mixed-family-decode-program
          make-speculative-tree-program: impl.make-speculative-tree-program
          find-cursor: impl.find-cursor
          inspect-cursor: impl.inspect-cursor
          inspect-region-footprint: impl.inspect-region-footprint
          inspect-cuts: impl.inspect-cuts
          sched-fuse-region: impl.sched-fuse-region
          sched-place-cut: impl.sched-place-cut
          sched-set-cut-policy: impl.sched-set-cut-policy
          sched-pack-shared-prefix: impl.sched-pack-shared-prefix
          sched-select-tile: impl.sched-select-tile
          sched-set-dispatch-width: impl.sched-set-dispatch-width
          verify-schedule-legality: impl.verify-schedule-legality
          solve-joint-schedule: impl.solve-joint-schedule
          lower-schedule-to-metal-plan: impl.lower-schedule-to-metal-plan))
  features: '(pareto-tile-engine
              csr-dag-analyzer))
