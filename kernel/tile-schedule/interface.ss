;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export TileSchedule)

(.def TileSchedule
  identity: 'tile-schedule
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.persistent-kernel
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
          contracts: (.o tile-task: impl.TileTaskContract)))
  features: (.o))
