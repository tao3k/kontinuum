;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +superwave-unify)` (ADR-0109).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu/superwave-unify)

(export EmmuSuperwaveUnifyExports
        EnableEmmuSuperwaveUnify)

(def EmmuSuperwaveUnifyExports
  (.o (feature := 'superwave-unify)
      (library := 'tao3k/kontinuum/runtime/emmu/features/superwave-unify/interface)
      (emmu-has-superwave-unify? := emmu-has-superwave-unify?)
      (probe-live-host-ram-headroom := probe-live-host-ram-headroom)
      (admit-whole-layer-superwave-ram? := admit-whole-layer-superwave-ram?)
      (compact-emmu-merkle-superwave! := compact-emmu-merkle-superwave!)
      (superwave-gather-f32! := superwave-gather-f32!)
      (superwave-scatter-f32! := superwave-scatter-f32!)
      (execute-emmu-attn3-head-role-smp! := execute-emmu-attn3-head-role-smp!)
      (plan-whole-layer-superwave-execution := plan-whole-layer-superwave-execution)
      (execute-whole-layer-superwave-unified! := execute-whole-layer-superwave-unified!)))

(def (EnableEmmuSuperwaveUnify (inherited :~ object?))
  (.o (:: self inherited)
      (superwave-unify := EmmuSuperwaveUnifyExports)))
