;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Silicon Pyramidal Index for `Runtime.InferenceContext`
;;; (`+pyramidal-index`). Top-level `InferenceContextSystem.` lives cleanly in
;;; `runtime/inference-context/system.ss`.

(import (only-in :clan/poo/object .def .o object?)
        "./silicon-index.ss")

(export
  SiliconPyramidalIndex.
  SiliconPyramidalBridge.
  PyramidalIndexExports
  InferenceContextExports
  EnablePyramidalIndex
  EnableInferenceContext)

(.def SiliconPyramidalIndex.
  model-blind?: #t
  topology-discovery: ics-discover-gpu-topology
  layer-keys-extractor: ics-extract-layer-keys-f32
  layer-query-extractor: ics-extract-layer-query-f32
  layer-gqa-queries-extractor: ics-extract-layer-gqa-queries-f32
  live-pyramid-builder: ics-build-layer-pyramid
  layer-emmu-kv-slab-byte-size: ics-layer-emmu-kv-slab-byte-size
  topology-emmu-kv-slab-byte-size: ics-topology-emmu-kv-slab-byte-size
  emmu-kv-slab-mount-admissible?: ics-emmu-kv-slab-mount-admissible?
  capture-emmu-kv-slab!: ics-capture-emmu-kv-slab!
  mount-emmu-kv-slab!: ics-mount-emmu-kv-slab!
  free-emmu-kv-slab!: ics-free-emmu-kv-slab!)

(def SiliconPyramidalBridge. SiliconPyramidalIndex.)

(def PyramidalIndexExports
  (.o (feature := 'pyramidal-index)
      (implementation := 'model-blind-silicon-pyramidal-index)
      (library := 'tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/interface)
      (pyramidal-index := SiliconPyramidalIndex.)
      (silicon := SiliconPyramidalIndex.)))

(def InferenceContextExports PyramidalIndexExports)

(def (EnablePyramidalIndex (inherited :~ object?))
  (.o (:: self inherited)
      (pyramidal-index := PyramidalIndexExports)))

(def EnableInferenceContext EnablePyramidalIndex)
