;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(continuation +certified-orchestrator)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out CertifiedOrchestratorIface)
  ContinuationCertifiedOrchestratorFeatureContract)

(interface CertifiedOrchestratorIface
  (schema-epoch)
  (tail-manifest)
  (failover-guard-manifest)
  (migration-manifest)
  (run-tail-routing tenant-domain session-id bloom-hex prefix-hi prefix-lo
                    shared-pfx total-pfx free-kv min-kv active-s max-s
                    geom-digest epoch-gen total-tokens committed-seq chunk-tokens)
  (run-failover-guard tenant-domain cluster-size votes-granted current-votes
                      cur-term proposed-term cand-hash ttl-ms
                      term-a epoch-a phase-a term-b epoch-b phase-b digests-eq?)
  (start-evacuation-migration tenant-domain session-id geom-digest epoch-gen
                              total-tokens committed-seq chunk-tokens cont-epoch)
  (evacuation-transparent? sess)
  (evacuation-migration-admitted? sess exp-dig schema-epoch)
  (resume-evacuation-migration! sess target-peer-id exp-dig schema-epoch)
  (fork-evacuation-shadow! sess shadow-peer-id)
  (invalidate-evacuation! sess))

(def ContinuationCertifiedOrchestratorFeatureContract
  (make-feature-scope-contract
    'continuation/certified-orchestrator-feature
    'certified-orchestrator
    'continuation-certified-orchestrator
    'continuation-certified-evacuation-and-routing-orchestrator
    required-export-slot: 'certified-orchestrator-iface))
