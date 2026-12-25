;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +subspace-head-bank)`
;;; (`runtime/residency/features/subspace-head-bank/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SubspaceHeadBankIface)
  EmmuKvSubspaceHeadBankFeatureContract)

(interface SubspaceHeadBankIface
  (create-bank max-slots idle-ttl-ms)
  (acquire! bk tenant-u32 vocab-size hidden-dim req-reqs req-cands)
  (release! bk lease)
  (reap-idle! bk ttl-override now-override)
  (trim-to-bytes! bk target-bytes)
  (byte-telemetry bk)
  (drain! bk)
  (telemetry bk)
  (create-governor bk static-max-bytes fallback-bytes headroom-bps min-reserve-bytes uma-probe-fn)
  (governor-effective-budget gov)
  (governor-trim! gov target-override)
  (governor-telemetry gov))

(def EmmuKvSubspaceHeadBankFeatureContract
  (make-feature-scope-contract
    'emmu-kv/subspace-head-bank-feature
    'subspace-head-bank
    'emmu-kv-subspace-head-bank
    'emmu-kv-resident-subspace-head-bank-scorer-and-governor
    required-export-slot: 'subspace-head-bank-iface))
