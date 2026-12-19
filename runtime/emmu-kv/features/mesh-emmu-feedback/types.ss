;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +mesh-emmu-feedback)`
;;; (`runtime/emmu-kv/features/mesh-emmu-feedback/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out MeshEmmuFeedbackIface)
  EmmuKvMeshEmmuFeedbackFeatureContract)

(interface MeshEmmuFeedbackIface
  (open-feedback!)
  (close-feedback! fb)
  (absorb! ec fb session-id tenant-domain)
  (reject-rollback! ec fb session-id tenant-domain)
  (super32-prune! ec fb session-id tenant-domain threshold)
  (telemetry-alist fb)
  (contract-admitted? native-only planes-disj absorbs ood-before ood-after dom-a-retain
                      reject-rb dred-inv fw-rb rb-syscalls tenant-rej
                      s32-par s32-pruned s32-slk s32-iso
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr))

(def EmmuKvMeshEmmuFeedbackFeatureContract
  (make-feature-scope-contract
    'emmu-kv/mesh-emmu-feedback-feature
    'mesh-emmu-feedback
    'emmu-kv-mesh-emmu-feedback
    'emmu-kv-closed-loop-cegar-feedback-and-interval-pruning
    required-export-slot: 'mesh-emmu-feedback-iface))
