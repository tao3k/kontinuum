;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +dag-sealing)`
;;; (`runtime/emmu-kv/features/dag-sealing/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out DagSealingIface)
  EmmuKvDagSealingFeatureContract)

(interface DagSealingIface
  (canonical-json val)
  (hex64 x)
  (compute-timeline-cut-seal sid turn-idx cursor-tok model-spec domain-tag kv-tier policy-seal idwr-seal prev-seal)
  (verify-timeline-cut-entry ent expected-prev-seal)
  (verify-chain-oldest-first cuts)
  (dedupe-merge-bundle-seals left-seals right-seals)
  (compute-lca-turn left-hist right-hist)
  (compute-edge-seal sid tidx fp tp fm tm)
  (verify-edge ed)
  (compute-fork-seal src dst at-turn cut-seal dtag)
  (verify-fork-edge fe)
  (compute-merge-seal tgt lid rid lseal rseal lca dtag mspec mpseal adm cur)
  (verify-merge-node mn)
  (compute-prune-seal tgt win prn at-turn dtag kms kps pms pps reason)
  (verify-prune-edge pe))

(def EmmuKvDagSealingFeatureContract
  (make-feature-scope-contract
    'emmu-kv/dag-sealing-feature
    'dag-sealing
    'emmu-kv-dag-sealing
    'emmu-kv-canonical-fnv64-dag-timeline-sealing
    required-export-slot: 'dag-sealing-iface))
