;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +packstore-ab-rotation)`
;;; (`runtime/emmu-kv/features/packstore-ab-rotation/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-read-file-string))

(export
  (interface-out PackstoreAbRotationIface)
  EmmuKvPackstoreAbRotationFeatureContract)

(interface PackstoreAbRotationIface
  (prev-path mpath)
  (host-storage-read-file-string path)
  (write-atomic-bytes! dst-path raw-str)
  (rotate-before-write! mpath pack-stats-alist)
  (self-heal-primary! mpath prev-path))

(def EmmuKvPackstoreAbRotationFeatureContract
  (make-feature-scope-contract
    'emmu-kv/packstore-ab-rotation-feature
    'packstore-ab-rotation
    'emmu-kv-packstore-ab-rotation
    'emmu-kv-dual-slot-ab-manifest-rotation-and-primary-self-healing
    required-export-slot: 'packstore-ab-rotation-iface))
