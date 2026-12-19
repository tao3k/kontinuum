;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +pd-slab-stage)`
;;; (`runtime/emmu-kv/features/pd-slab-stage/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PdSlabStageIface)
  EmmuKvPdSlabStageFeatureContract)

(interface PdSlabStageIface
  (bind-pool! stage-id pool)
  (bind-release-hook! stage-id hook)
  (release-slabs! stage-id slabs)
  (put! stage-id peer-did stream-id block-idx payload)
  (try-take-ready! stage-id stream-id expected)
  (take! stage-id stream-id expected timeout-s peer-did)
  (purge-peer! peer-did stage-opt)
  (purge-stage! stage-id)
  (purge-stream! stage-id stream-id)
  (stats))

(def EmmuKvPdSlabStageFeatureContract
  (make-feature-scope-contract
    'emmu-kv/pd-slab-stage-feature
    'pd-slab-stage
    'emmu-kv-pd-slab-stage
    'emmu-kv-lockfree-treiber-slab-staging-and-disconnect-purge
    required-export-slot: 'pd-slab-stage-iface))
