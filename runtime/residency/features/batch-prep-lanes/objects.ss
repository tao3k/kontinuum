;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +batch-prep-lanes)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./core.ss"
        "./lanes.ss"
        (only-in "./batch-prep.ss" fanout-propose-drafts fanout-propose-drafts-c11))

(export make-batch-prep-lanes-iface
        ResidencyBatchPrepLanesExports
        EnableResidencyBatchPrepLanes)

(defstruct batch-prep-lanes-adapter () final: #t)
(defmethod {runtime-kind batch-prep-lanes-adapter} (lambda (_self) (fanout-prep-runtime-kind)))
(defmethod {bitset-waves-count batch-prep-lanes-adapter} (lambda (_self) (fanout-bitset-waves-count)))
(defmethod {sample-waves-count batch-prep-lanes-adapter} (lambda (_self) (fanout-sample-waves-count)))
(defmethod {span-hash-waves-count batch-prep-lanes-adapter} (lambda (_self) (fanout-span-hash-waves-count)))
(defmethod {c4-compile-waves-count batch-prep-lanes-adapter} (lambda (_self) (fanout-c4-compile-waves-count)))
(defmethod {plas-waves-count batch-prep-lanes-adapter} (lambda (_self) (fanout-plas-waves-count)))

(def (make-batch-prep-lanes-iface)
  (BatchPrepLanesIface (make-batch-prep-lanes-adapter)))

(def ResidencyBatchPrepLanesExports
  (.o (feature := 'residency-batch-prep-lanes)
      (implementation := 'residency-parallel-batch-prep-core-and-plas-lanes)
      (library := 'tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/interface)
      (batch-prep-lanes-iface := (make-batch-prep-lanes-iface))
      (fanout-map-vector := fanout-map-vector)
      (fanout-stage-spec-drafts! := fanout-stage-spec-drafts!)
      (fanout-sample-batch! := fanout-sample-batch!)
      (fanout-hash-tensor-spans! := fanout-hash-tensor-spans!)
      (fanout-compile-c4-dags! := fanout-compile-c4-dags!)
      (fanout-plas-schedule-shards! := fanout-plas-schedule-shards!)
      (fanout-propose-drafts := fanout-propose-drafts)
      (fanout-propose-drafts-c11 := fanout-propose-drafts-c11)))

(def (EnableResidencyBatchPrepLanes (inherited :~ object?))
  (.o (:: self inherited)
      (batch-prep-lanes := ResidencyBatchPrepLanesExports)))
