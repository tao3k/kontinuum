;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for Federated Champion Lineage Gossip & Three-Stage SRFI-226
;;; Fail-Closed Peer Import Gate (`reasoning/lineage/federated-lineage.ss`).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage)

(export federated-lineage-pure-pbt-test)

(def (%make-test-registry id)
  (let ((mp (runtime-scratch-path (string-append "pbt_" id "_manifest.json"))))
    (make-lineage-registry
      id FederationPolicySpec
      (list (cons "target-alpha" EvolvableFederationPolicy.)
            (cons "target-beta"  EvolvableFederationPolicy.))
      manifest-path: mp)))

(def (%make-clean-oracle spd par dr nan xok)
  (lambda (_tid _derived)
    (.o speedup_milli: spd accept_pct: 92 parity_pct: par drift_ppm: dr
        peak_phys_mb: 256 peak_mtl_mb: 64 nan_inf: nan
        extra_ok: xok extra_reason: (if xok "ok" "oracle-breach"))))

(def (%resign-bundle bundle envs)
  (let* ((bv (.@ bundle bundle_version))
         (sp (.@ bundle source_peer_id))
         (dm (.@ bundle domain))
         (dg (federated-bundle-digest bv sp dm envs)))
    (validate FederatedGossipBundle
              (.o bundle_version: bv source_peer_id: sp domain: dm
                  envelopes: envs bundle_digest: dg))))

(def (%resign-envelope env new-pjson)
  (let* ((draft (.o schema_version:         (.@ env schema_version)
                    source_peer_id:         (.@ env source_peer_id)
                    domain:                 (.@ env domain)
                    target_id:              (.@ env target_id)
                    generation:             (.@ env generation)
                    policy_name:            (.@ env policy_name)
                    parent_policy_name:     (.@ env parent_policy_name)
                    origin:                 (.@ env origin)
                    reported_speedup_milli: (.@ env reported_speedup_milli)
                    reported_accept_pct:    (.@ env reported_accept_pct)
                    reported_parity_pct:    (.@ env reported_parity_pct)
                    reported_drift_ppm:     (.@ env reported_drift_ppm)
                    policy_json:            new-pjson
                    content_digest:         ""))
         (dig   (federated-envelope-digest draft)))
    (validate FederatedChampionEnvelope
              (.o schema_version:         (.@ env schema_version)
                  source_peer_id:         (.@ env source_peer_id)
                  domain:                 (.@ env domain)
                  target_id:              (.@ env target_id)
                  generation:             (.@ env generation)
                  policy_name:            (.@ env policy_name)
                  parent_policy_name:     (.@ env parent_policy_name)
                  origin:                 (.@ env origin)
                  reported_speedup_milli: (.@ env reported_speedup_milli)
                  reported_accept_pct:    (.@ env reported_accept_pct)
                  reported_parity_pct:    (.@ env reported_parity_pct)
                  reported_drift_ppm:     (.@ env reported_drift_ppm)
                  policy_json:            new-pjson
                  content_digest:         dig))))

(def federated-lineage-pure-pbt-test
  (test-suite "Federated Champion Lineage Gossip & 3-Stage Fail-Closed Import Gate Pure PBT"

    (test-case "Export, JSON round-trip, and clean Pareto-dominant promotion succeed"
      (reset-federated-lineage-fault-count!)
      (let* ((peer-reg (%make-test-registry "fed_peer_src"))
             (loc-reg  (%make-test-registry "fed_local_dst"))
             ;; Export filtered to target-alpha only
             (bundle   (federated-export-bundle peer-reg "peer-1" target-ids: '("target-alpha")))
             (jtxt     (federated-bundle->json bundle))
             (decoded  (federated-json->bundle jtxt)))
        (check (length (.@ decoded envelopes)) => 1)
        (check (.@ decoded bundle_digest) => (.@ bundle bundle_digest))
        ;; Clean import with Pareto speedup gain promotes generation 0 -> 1
        (let ((rep (federated-import-bundle!
                     loc-reg jtxt "local-0"
                     (%make-clean-oracle 1950 100 0 0 #t))))
          (check (.@ rep envelopes_received) => 1)
          (check (.@ rep envelopes_admitted) => 1)
          (check (.@ rep envelopes_promoted) => 1)
          (check (.@ rep digest_rejects) => 0)
          (check (.@ rep frozen_seal_rejects) => 0)
          (check (.@ rep oracle_rejects) => 0)
          (check (.@ rep pareto_skips) => 0)
          (check (lineage-registry-active-generation loc-reg "target-alpha") => 1))
        ;; Re-importing with lower local speedup triggers pareto-dominance skip (admitted #t, promoted #f)
        (let ((rep-skip (federated-import-bundle!
                          loc-reg bundle "local-0"
                          (%make-clean-oracle 1500 100 0 0 #t))))
          (check (.@ rep-skip envelopes_admitted) => 1)
          (check (.@ rep-skip envelopes_promoted) => 0)
          (check (.@ rep-skip pareto_skips) => 1))))

    (test-case "Stage 1 digest-seal rejects tampered bundle digest, envelope digest, and malformed JSON"
      (reset-federated-lineage-fault-count!)
      (let* ((peer-reg (%make-test-registry "fed_peer_s1"))
             (loc-reg  (%make-test-registry "fed_local_s1"))
             (bundle   (federated-export-bundle peer-reg "peer-s1" target-ids: '("target-alpha")))
             (env0     (car (.@ bundle envelopes)))
             ;; 1a. Tampered bundle_digest
             (bad-bdig (validate FederatedGossipBundle
                                 (.o bundle_version: 1 source_peer_id: "peer-s1"
                                     domain: (.@ bundle domain) envelopes: (list env0)
                                     bundle_digest: "fl128:00000000000000000000000000000000")))
             ;; 1b. Tampered envelope content_digest
             (bad-env  (validate FederatedChampionEnvelope
                                 (.o schema_version: 1 source_peer_id: "peer-s1"
                                     domain: (.@ env0 domain) target_id: "target-alpha"
                                     generation: 0 policy_name: (.@ env0 policy_name)
                                     parent_policy_name: (.@ env0 parent_policy_name)
                                     origin: (.@ env0 origin)
                                     reported_speedup_milli: 2200 reported_accept_pct: 90
                                     reported_parity_pct: 100 reported_drift_ppm: 0
                                     policy_json: (.@ env0 policy_json)
                                     content_digest: "fl128:ffffffffffffffffffffffffffffffff")))
             (bad-edig (%resign-bundle bundle (list bad-env)))
             ;; 1c. Malformed policy_json (valid digest over corrupt JSON)
             (bad-json (%resign-bundle bundle (list (%resign-envelope env0 "{not-json"))))
             (oracle   (%make-clean-oracle 2400 100 0 0 #t)))
        (let ((r1 (federated-import-bundle! loc-reg bad-bdig "local-0" oracle))
              (r2 (federated-import-bundle! loc-reg bad-edig "local-0" oracle))
              (r3 (federated-import-bundle! loc-reg bad-json "local-0" oracle)))
          (check (.@ r1 digest_rejects) => 1)
          (check (.@ r1 envelopes_promoted) => 0)
          (check (.@ r2 digest_rejects) => 1)
          (check (.@ r2 envelopes_promoted) => 0)
          (check (.@ r3 digest_rejects) => 1)
          (check (.@ r3 envelopes_promoted) => 0)
          (check (> (federated-lineage-fault-count) 0) => #t))))

    (test-case "Stage 2 frozen-slot-seal and Stage 3 local-oracle fail closed on every breach"
      (let* ((peer-reg (%make-test-registry "fed_peer_s2"))
             (loc-reg  (%make-test-registry "fed_local_s2"))
             (bundle   (federated-export-bundle peer-reg "peer-s2" target-ids: '("target-alpha")))
             (env0     (car (.@ bundle envelopes)))
             ;; 2a. Mutated frozen slot (`require_parity_pct: 95` instead of sealed `100`)
             (mut-pjson "{\"policy_name\":\"rogue\",\"gossip_fanout\":4,\"min_speedup_gain_milli\":50,\"max_import_batch\":4,\"require_parity_pct\":95,\"max_drift_ppm\":0,\"max_phys_mb\":512,\"require_frozen_seal\":true}")
             (bad-frz  (%resign-bundle bundle (list (%resign-envelope env0 mut-pjson))))
             ;; 2b. Incomplete schema (missing keys)
             (inc-pjson "{\"policy_name\":\"short\"}")
             (bad-inc  (%resign-bundle bundle (list (%resign-envelope env0 inc-pjson))))
             ;; 2c. Undeclared extra key smuggling
             (ext-pjson "{\"policy_name\":\"base-federation-policy\",\"gossip_fanout\":2,\"min_speedup_gain_milli\":0,\"max_import_batch\":4,\"require_parity_pct\":100,\"max_drift_ppm\":0,\"max_phys_mb\":512,\"require_frozen_seal\":true,\"rogue_flag\":1}")
             (bad-ext  (%resign-bundle bundle (list (%resign-envelope env0 ext-pjson))))
             ;; 2d. Unknown target_id
             (unk-env  (let* ((d (.o schema_version: 1 source_peer_id: "peer-s2"
                                     domain: (.@ env0 domain) target_id: "target-unknown"
                                     generation: 0 policy_name: "p" parent_policy_name: "root"
                                     origin: "seed" reported_speedup_milli: 2000
                                     reported_accept_pct: 90 reported_parity_pct: 100
                                     reported_drift_ppm: 0 policy_json: (.@ env0 policy_json)
                                     content_digest: ""))
                              (dg (federated-envelope-digest d)))
                         (validate FederatedChampionEnvelope
                                   (.o schema_version: 1 source_peer_id: "peer-s2"
                                       domain: (.@ env0 domain) target_id: "target-unknown"
                                       generation: 0 policy_name: "p" parent_policy_name: "root"
                                       origin: "seed" reported_speedup_milli: 2000
                                       reported_accept_pct: 90 reported_parity_pct: 100
                                       reported_drift_ppm: 0 policy_json: (.@ env0 policy_json)
                                       content_digest: dg))))
             (bad-unk  (%resign-bundle bundle (list unk-env)))
             (ok-orac  (%make-clean-oracle 2400 100 0 0 #t))
             (bad-orac (%make-clean-oracle 2400 98 15 1 #f)))
        (check (.@ (federated-import-bundle! loc-reg bad-frz "local-0" ok-orac) frozen_seal_rejects) => 1)
        (check (.@ (federated-import-bundle! loc-reg bad-inc "local-0" ok-orac) frozen_seal_rejects) => 1)
        (check (.@ (federated-import-bundle! loc-reg bad-ext "local-0" ok-orac) frozen_seal_rejects) => 1)
        (check (.@ (federated-import-bundle! loc-reg bad-unk "local-0" ok-orac) frozen_seal_rejects) => 1)
        ;; Stage 3 local oracle breach -> rejected
        (let ((r-orac (federated-import-bundle! loc-reg bundle "local-0" bad-orac)))
          (check (.@ r-orac oracle_rejects) => 1)
          (check (.@ r-orac envelopes_promoted) => 0))
        ;; Batch capping (`max_import_batch: 1` over 2 exported envelopes processes strictly 1)
        (let* ((full-b  (federated-export-bundle peer-reg "peer-s2"))
               (cap-pol (.o policy_name: "cap-1" gossip_fanout: 2 min_speedup_gain_milli: 0
                            max_import_batch: 1 require_parity_pct: 100 max_drift_ppm: 0
                            max_phys_mb: 512 require_frozen_seal: #t))
               (r-cap   (federated-import-bundle! loc-reg full-b "local-0" ok-orac
                                                  federation-policy: cap-pol)))
          (check (.@ r-cap envelopes_received) => 1)))
      ;; Domain 4 policy evolution driver exercises `extra_ok` (`<= mphy 512`) and promotes champion
      (let-values (((summary _best _hist)
                    (federated-run-policy-evolution!
                      snapshot-path: (runtime-scratch-path "pbt_fed_pol_evo.json"))))
        (check (.@ summary active_promoted) => #t)
        (check (> (.@ summary candidates_admitted) 0) => #t)))))
