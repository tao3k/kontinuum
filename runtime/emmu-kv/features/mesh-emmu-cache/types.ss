;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +mesh-emmu-cache)`
;;; (`runtime/emmu-kv/features/mesh-emmu-cache/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out MeshEmmuCacheIface)
  EmmuKvMeshEmmuCacheFeatureContract)

(interface MeshEmmuCacheIface
  (open-cache! pack-path arena-cap pack-bytes fresh?)
  (close-cache! ec)
  (publish-turn! ec session-id tenant-domain model-id wemb wave hdim prompt-text)
  (fork-session! ec parent-sid child-sid tenant-domain)
  (park-session! ec session-id tenant-domain)
  (recall-session! ec session-id tenant-domain)
  (compact-session! ec retract-sid tenant-domain)
  (retract-session-only! ec retract-sid tenant-domain)
  (compact-pack-now! ec)
  (rehydrate-symbolic-entry! ec session-id tenant-domain model-id hdim hsp32 parent-sp ghost16)
  (pack-stats-alist ec)
  (get-session ec session-id)
  (next-dred-epoch! ec)
  (record-tenant-reject! ec)
  (telemetry-alist ec)
  (contract-admitted? native-only planes-disj publishes ghost-hits forks parks recalls
                      dedup-hits restore-syscalls compacts pack-gen retracted-after
                      tenant-rejects conc-clients distinct-models reloads aux-ram
                      peak-phys peak-mtl darwin-hr))

(def EmmuKvMeshEmmuCacheFeatureContract
  (make-feature-scope-contract
    'emmu-kv/mesh-emmu-cache-feature
    'mesh-emmu-cache
    'emmu-kv-mesh-emmu-cache
    'emmu-kv-dual-plane-arena-split-merkle-packstore-cache
    required-export-slot: 'mesh-emmu-cache-iface))
