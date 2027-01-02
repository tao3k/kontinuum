;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +pd-slab-stage)`.

(import (only-in :clan/poo/object .o object?)
        "./stage.ss")

(export EmmuKvPdSlabStageExports
        EnableEmmuKvPdSlabStage)

(def EmmuKvPdSlabStageExports
  (.o (feature := 'emmu-kv-pd-slab-stage)
      (implementation := 'emmu-kv-lockfree-treiber-slab-staging-and-disconnect-purge)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/interface)
      (pd-slab-stage-iface := (make-pd-slab-stage-iface))
      (pd-slab-stage-bind-pool! := pd-slab-stage-bind-pool!)
      (pd-slab-stage-bind-release-hook! := pd-slab-stage-bind-release-hook!)
      (pd-slab-stage-release-slabs! := pd-slab-stage-release-slabs!)
      (pd-slab-stage-put! := pd-slab-stage-put!)
      (pd-slab-stage-put-item! := pd-slab-stage-put-item!)
      (pd-slab-stage-try-take-ready! := pd-slab-stage-try-take-ready!)
      (pd-slab-stage-take! := pd-slab-stage-take!)
      (pd-slab-stage-purge-peer! := pd-slab-stage-purge-peer!)
      (pd-slab-stage-purge-stage! := pd-slab-stage-purge-stage!)
      (pd-slab-stage-purge-stream! := pd-slab-stage-purge-stream!)
      (pd-slab-stage-stats := pd-slab-stage-stats)))

(def (EnableEmmuKvPdSlabStage (inherited :~ object?))
  (.o (:: self inherited)
      (pd-slab-stage := EmmuKvPdSlabStageExports)))
