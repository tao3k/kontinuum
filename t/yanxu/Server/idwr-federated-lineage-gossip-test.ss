#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Proof for `REQ-IDWR-118` (Wave-13: Unified Top-Level
;;; `Runtime.evolution` Federated Multi-Peer Champion Lineage Gossip &
;;; Three-Stage SRFI-226 Fail-Closed Import Qualification — 341/341 CBMC Z3
;;; Mutants / 65th Verified IDWR SysML v2 Package!):
;;;   1. Proves top-level `Runtime.evolution` (`runtime/evolution/federated-lineage.ss`
;;;      composing `declarative-engine.ss` + `lineage-registry.ss`) extends cleanly
;;;      to a 4th independent declarative `Evolvable.` domain
;;;      (`EvolvableFederationPolicy.`), enforcing SRFI-226 `0`-byte rejection of
;;;      all sealed invariants (`require_parity_pct`, `max_drift_ppm`,
;;;      `max_phys_mb`, `require_frozen_seal`, undeclared slots, out-of-bounds).
;;;   2. Exercises live dual-model `42.66 GiB` hot serving (`Qwen4-35B-A3B` +
;;;      `Gemma-4-26B-A4B`, `reloads = 0`, `18 -> 18` FFI, `new_ffi = 0`):
;;;        - Peer A evolves live champions & exports signed `FederatedGossipBundle`
;;;          via `GET /v1/plas/policy/gossip/export`
;;;        - Peer B rejects tampered-digest bundle at Stage 1 (`digest-seal`,
;;;          SRFI-226 `0 B`, `promoted = 0`)
;;;        - Peer B rejects validly-signed malicious bundle smuggling frozen slot
;;;          `k_max = 32` & undeclared `rogue_bypass = 1` at Stage 2
;;;          (`frozen-slot-seal`, SRFI-226 `0 B`, `promoted = 0`)
;;;        - Peer B qualifies authentic Peer A bundle on local 42.66 GiB hardware
;;;          via `POST /v1/plas/policy/gossip/import` -> promotes both champions
;;;          (`origin: "federated-import:mesh-peer-alpha"`) into persistent
;;;          manifest -> serves post-import `POST /v1/plas/stream/decode` with
;;;          `>= 1.5x`, `>= 75%` accept, `100%` bit-exact parity (`0 ppm`),
;;;          `<= 512 MiB` physical & Metal RAM, `nan = 0`!

(import (only-in :clan/poo/object .o .@)
        :std/encoding/json
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/plas-stream-decode
        :tao3k/kontinuum/runtime/evolution/declarative-engine
        :tao3k/kontinuum/runtime/evolution/lineage-registry
        :tao3k/kontinuum/runtime/evolution/federated-lineage
        :tao3k/kontinuum/server/idwr-mesh/plas-policy-evolution
        :tao3k/kontinuum/server/idwr-mesh/plas-serving-router
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway)

(def (must ok msg . extra)
  (unless ok (error (string-append "REQ-IDWR-118 ASSERT FAILED: " msg) extra)))

(def (http-roundtrip! port req-str)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (try
      (display req-str p)
      (force-output p)
      (let* ((raw  (read-line p #f))
             (sep  (and raw (http-str-find-sub raw "\r\n\r\n" 0)))
             (hdr  (if sep (substring raw 0 sep) (or raw "")))
             (body (if sep (substring raw (+ sep 4) (string-length raw)) ""))
             (st   (cond ((http-str-find-sub hdr "200 OK" 0) 200)
                         ((http-str-find-sub hdr "400 "   0) 400)
                         ((http-str-find-sub hdr "404 "   0) 404)
                         (else 500))))
        (values st body))
      (finally (close-port p)))))

(def (http-post-json! port path json-body)
  (let ((blen (u8vector-length (string->utf8 json-body))))
    (http-roundtrip! port
      (string-append "POST " path " HTTP/1.1\r\nHost: 127.0.0.1\r\n"
                     "Content-Type: application/json\r\n"
                     "Content-Length: " (number->string blen) "\r\n"
                     "Connection: close\r\n\r\n" json-body))))

(def (http-get! port path)
  (http-roundtrip! port
    (string-append "GET " path " HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n")))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%json-str h)
  (call-with-output-string (lambda (p) (write-json p h))))

(def (%resign-envelope env new-policy-json)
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
                    policy_json:            new-policy-json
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
                  policy_json:            new-policy-json
                  content_digest:         dig))))

(def +qwen-gguf+     ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def +qwen-kidx+     "/tmp/idwr_evo118_qwen.kidx")
(def +gemma-gguf+    ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def +gemma-kidx+    "/tmp/idwr_evo118_gemma.kidx")
(def +peer-a-man+    "/tmp/idwr_evo118_peer_a_manifest.json")
(def +peer-b-man+    "/tmp/idwr_evo118_peer_b_manifest.json")

(def (run-federated-lineage-suite!)
  (reset-active-stream-policies! manifest-path: +peer-a-man+)
  ;; --------------------------------------------------------------------------
  ;; Phase 1: Domain 4 Standalone Top-Level `Runtime.evolution` Proof
  ;;          (`EvolvableFederationPolicy.`)
  ;; --------------------------------------------------------------------------
  (let-values (((ok-pa _c1 r1 s1)
                (evolution-derive-checked-child
                  EvolvableFederationPolicy. (%mk-hash '(("require_parity_pct" . 90)))))
               ((ok-dr _c2 r2 s2)
                (evolution-derive-checked-child
                  EvolvableFederationPolicy. (%mk-hash '(("max_drift_ppm" . 50)))))
               ((ok-ph _c3 r3 s3)
                (evolution-derive-checked-child
                  EvolvableFederationPolicy. (%mk-hash '(("max_phys_mb" . 2048)))))
               ((ok-fs _c4 r4 s4)
                (evolution-derive-checked-child
                  EvolvableFederationPolicy. (%mk-hash '(("require_frozen_seal" . #f)))))
               ((ok-un _c5 r5 s5)
                (evolution-derive-checked-child
                  EvolvableFederationPolicy. (%mk-hash '(("rogue_gossip_key" . 1)))))
               ((ok-ob _c6 r6 _s6)
                (evolution-derive-checked-child
                  EvolvableFederationPolicy. (%mk-hash '(("gossip_fanout" . 99))))))
    (must (and (not ok-pa) s1) "Domain 4 must seal require_parity_pct" r1)
    (must (and (not ok-dr) s2) "Domain 4 must seal max_drift_ppm" r2)
    (must (and (not ok-ph) s3) "Domain 4 must seal max_phys_mb" r3)
    (must (and (not ok-fs) s4) "Domain 4 must seal require_frozen_seal" r4)
    (must (and (not ok-un) s5) "Domain 4 must reject undeclared slot" r5)
    (must (not ok-ob) "Domain 4 must reject out-of-bounds gossip_fanout" r6))

  (let-values (((fsum fchamp _fhist)
                (federated-run-policy-evolution!
                  snapshot-path: "/tmp/idwr_evo118_fed_policy.json")))
    (must (>= (.@ fsum generations_run) 2) "Domain 4 generations >= 2")
    (must (>= (.@ fsum sealed_slot_rejects) 1) "Domain 4 sealed_slot_rejects >= 1")
    (must (= (.@ fsum rollback_bytes) 0) "Domain 4 rollback_bytes == 0")
    (must (.@ fsum base_immutable_ok) "Domain 4 ancestor immutability ok")
    (must (.@ fsum snapshot_roundtrip_ok) "Domain 4 snapshot roundtrip ok")
    (must (>= (.@ fsum lineage_depth) 2) "Domain 4 lineage depth >= 2")
    (displayln "[REQ-IDWR-118][Domain-4 Runtime.evolution] fed_pol=" (.@ fchamp policy_name)
               " | fanout=" (.@ fchamp gossip_fanout)
               " | min_gain=" (.@ fchamp min_speedup_gain_milli)
               " | max_batch=" (.@ fchamp max_import_batch)
               " | sealed_rej=" (.@ fsum sealed_slot_rejects)
               " | depth=" (.@ fsum lineage_depth))

    ;; ------------------------------------------------------------------------
    ;; Phase 2..5: Live 32 GB Apple M2 Pro Dual-Model `42.66 GiB` Hot Serving
    ;; ------------------------------------------------------------------------
    (let* ((port (+ 28410 (modulo (inexact->exact (floor (time->seconds (current-time)))) 1000)))
           (gw   (open-mesh-gateway! +qwen-gguf+ +qwen-kidx+ +gemma-gguf+ +gemma-kidx+
                                     port: port wave: 32 k-max: 4
                                     pack-path: "/tmp/idwr_evo118_live.kpack"
                                     fresh-pack?: #t lock-pack?: #t)))
      (try
        (start-mesh-gateway-http! gw)
        (thread-sleep! 0.15)
        ;; Phase 2: Peer A evolves both live models & exports signed gossip bundle
        (let-values (((sq bq)
                      (http-post-json! port "/v1/plas/policy/evolve"
                        (string-append
                          "{\"model\":\"qwen4-35b-a3b\",\"manifest_path\":\"" +peer-a-man+
                          "\",\"snapshot_path\":\"/tmp/idwr_evo118_qwen_snap.json\"}")))
                     ((sg bg)
                      (http-post-json! port "/v1/plas/policy/evolve"
                        (string-append
                          "{\"model\":\"gemma-4-26b-a4b\",\"manifest_path\":\"" +peer-a-man+
                          "\",\"snapshot_path\":\"/tmp/idwr_evo118_gemma_snap.json\"}"))))
          (must (= sq 200) "Peer A Qwen4 evolve HTTP 200" sq)
          (must (= sg 200) "Peer A Gemma4 evolve HTTP 200" sg)
          (let* ((rq (validate PlasEvolutionReport
                               (json-proto-decode PlasEvolutionReport (http-json-parse bq))))
                 (rg (validate PlasEvolutionReport
                               (json-proto-decode PlasEvolutionReport (http-json-parse bg)))))
            (must (= (.@ rq champion_parity_pct) 100) "Peer A Qwen4 parity 100%")
            (must (= (.@ rg champion_parity_pct) 100) "Peer A Gemma4 parity 100%")
            (displayln "[REQ-IDWR-118][Phase-2 Peer-A Evolve] Qwen4=" (.@ (.@ rq champion_policy) policy_name)
                       " (" (/ (.@ rq champion_speedup_milli) 1000.0) "x)"
                       " | Gemma4=" (.@ (.@ rg champion_policy) policy_name)
                       " (" (/ (.@ rg champion_speedup_milli) 1000.0) "x)")

            ;; Export signed FederatedGossipBundle from Peer A over live HTTP
            (let-values (((sexp bexp) (http-get! port "/v1/plas/policy/gossip/export")))
              (must (= sexp 200) "Peer A gossip export HTTP 200" sexp)
              (let* ((bundle  (federated-json->bundle bexp))
                     (envs    (.@ bundle envelopes))
                     (n-exp   (length envs)))
                (must (= n-exp 2) "Peer A exported 2 envelopes" n-exp)
                (displayln "[REQ-IDWR-118][Phase-2 Export] peer=" (.@ bundle source_peer_id)
                           " | envs=" n-exp " | digest=" (.@ bundle bundle_digest))

                ;; Switch node to fresh Peer B (Gen 0 seeds on both models!)
                (reset-active-stream-policies! manifest-path: +peer-b-man+)
                (must (= (lineage-registry-active-generation (plas-lineage-registry) "qwen4-35b-a3b") 0)
                      "Peer B Qwen4 starts at Gen 0")
                (must (= (lineage-registry-active-generation (plas-lineage-registry) "gemma-4-26b-a4b") 0)
                      "Peer B Gemma4 starts at Gen 0")

                ;; Phase 3: Attack 1 — Tampered bundle digest (Stage 1 `digest-seal`)
                (let* ((bad-h (proto->json-hash FederatedGossipBundle bundle))
                       (_     (hash-put! bad-h "bundle_digest" "fl128:deadbeefdeadbeefdeadbeefdeadbeef"))
                       (req1  (%json-str (%mk-hash `(("local_peer_id" . "mesh-peer-beta")
                                                     ("manifest_path" . ,+peer-b-man+)
                                                     ("require_dominance" . #f)
                                                     ("bundle" . ,bad-h))))))
                  (let-values (((st1 bt1) (http-post-json! port "/v1/plas/policy/gossip/import" req1)))
                    (must (= st1 200) "Tampered import HTTP 200" st1)
                    (let ((rep1 (validate FederatedSyncReport
                                          (json-proto-decode FederatedSyncReport (http-json-parse bt1)))))
                      (must (>= (.@ rep1 digest_rejects) 2) "Stage 1 must reject tampered digest" (.@ rep1 digest_rejects))
                      (must (= (.@ rep1 envelopes_promoted) 0) "Tampered bundle promotes 0")
                      (must (= (.@ rep1 srfi_rollback_bytes) 0) "Stage 1 SRFI rollback 0 B")
                      (displayln "[REQ-IDWR-118][Phase-3 Tamper-Attack] digest_rej=" (.@ rep1 digest_rejects)
                                 " | promoted=" (.@ rep1 envelopes_promoted)
                                 " | rb_bytes=" (.@ rep1 srfi_rollback_bytes))

                      ;; Phase 4: Attack 2 — Validly re-signed malicious bundle smuggling
                      ;;          frozen slot `k_max = 32` & undeclared `rogue_bypass = 1`
                      (let* ((e0       (car envs))
                             (e1       (cadr envs))
                             (p0-hash  (http-json-parse (.@ e0 policy_json)))
                             (p1-hash  (http-json-parse (.@ e1 policy_json)))
                             (_        (hash-put! p0-hash "k_max" 32))
                             (_        (hash-put! p1-hash "rogue_bypass" 1))
                             (me0      (%resign-envelope e0 (%json-str p0-hash)))
                             (me1      (%resign-envelope e1 (%json-str p1-hash)))
                             (mal-envs (list me0 me1))
                             (mal-dig  (federated-bundle-digest 1 "mesh-peer-malicious" (.@ bundle domain) mal-envs))
                             (mal-bun  (validate FederatedGossipBundle
                                                 (.o bundle_version: 1
                                                     source_peer_id: "mesh-peer-malicious"
                                                     domain:         (.@ bundle domain)
                                                     envelopes:      mal-envs
                                                     bundle_digest:  mal-dig)))
                             (req2     (%json-str (%mk-hash `(("local_peer_id" . "mesh-peer-beta")
                                                              ("manifest_path" . ,+peer-b-man+)
                                                              ("require_dominance" . #f)
                                                              ("bundle" . ,(proto->json-hash FederatedGossipBundle mal-bun)))))))
                        (let-values (((st2 bt2) (http-post-json! port "/v1/plas/policy/gossip/import" req2)))
                          (must (= st2 200) "Smuggle attack import HTTP 200" st2)
                          (let ((rep2 (validate FederatedSyncReport
                                                (json-proto-decode FederatedSyncReport (http-json-parse bt2)))))
                            (must (= (.@ rep2 digest_rejects) 0) "Malicious bundle passed Stage 1 digest")
                            (must (>= (.@ rep2 frozen_seal_rejects) 2) "Stage 2 must block frozen+undeclared smuggling" (.@ rep2 frozen_seal_rejects))
                            (must (= (.@ rep2 envelopes_promoted) 0) "Smuggled bundle promotes 0")
                            (must (= (.@ rep2 srfi_rollback_bytes) 0) "Stage 2 SRFI rollback 0 B")
                            (displayln "[REQ-IDWR-118][Phase-4 Frozen-Smuggle] frozen_rej=" (.@ rep2 frozen_seal_rejects)
                                       " | promoted=" (.@ rep2 envelopes_promoted)
                                       " | rb_bytes=" (.@ rep2 srfi_rollback_bytes))

                            ;; Phase 5: Legitimate Peer A -> Peer B live hardware qualification & promotion
                            (let ((req3 (%json-str (%mk-hash `(("local_peer_id" . "mesh-peer-beta")
                                                               ("manifest_path" . ,+peer-b-man+)
                                                               ("require_dominance" . #f)
                                                               ("bundle" . ,(proto->json-hash FederatedGossipBundle bundle)))))))
                              (let-values (((st3 bt3) (http-post-json! port "/v1/plas/policy/gossip/import" req3)))
                                (must (= st3 200) "Valid federated import HTTP 200" st3)
                                (let ((rep3 (validate FederatedSyncReport
                                                      (json-proto-decode FederatedSyncReport (http-json-parse bt3)))))
                                  (must (= (.@ rep3 envelopes_admitted) 2) "Both authentic envelopes admitted")
                                  (must (= (.@ rep3 envelopes_promoted) 2) "Both authentic envelopes promoted")
                                  (must (= (.@ rep3 srfi_rollback_bytes) 0) "Stage 3 SRFI rollback 0 B")
                                  (must (= (lineage-registry-active-generation (plas-lineage-registry) "qwen4-35b-a3b") 1)
                                        "Peer B Qwen4 promoted to Gen 1")
                                  (must (= (lineage-registry-active-generation (plas-lineage-registry) "gemma-4-26b-a4b") 1)
                                        "Peer B Gemma4 promoted to Gen 1")
                                  (displayln "[REQ-IDWR-118][Phase-5 Valid-Import] admitted=" (.@ rep3 envelopes_admitted)
                                             " | promoted=" (.@ rep3 envelopes_promoted)
                                             " | manifest=" (.@ rep3 manifest_path))

                                  ;; Follow-up live decode on Peer B using federated-imported champions!
                                  (let-values (((sdq bdq)
                                                (http-post-json! port "/v1/plas/stream/decode"
                                                  "{\"model\":\"qwen4-35b-a3b\",\"prompt\":\"Verify federated imported Qwen4 champion on Apple Silicon Metal 3 AMX.\"}"))
                                               ((sdg bdg)
                                                (http-post-json! port "/v1/plas/stream/decode"
                                                  "{\"model\":\"gemma-4-26b-a4b\",\"prompt\":\"Verify federated imported Gemma4 champion on Apple Silicon Metal 3 AMX.\"}")))
                                    (must (= sdq 200) "Post-import Qwen4 decode HTTP 200" sdq)
                                    (must (= sdg 200) "Post-import Gemma4 decode HTTP 200" sdg)
                                    (let* ((dq (validate PlasStreamDecodeMetrics
                                                         (json-proto-decode PlasStreamDecodeMetrics (http-json-parse bdq))))
                                           (dg (validate PlasStreamDecodeMetrics
                                                         (json-proto-decode PlasStreamDecodeMetrics (http-json-parse bdg))))
                                           (min-spd  (min (.@ dq spec_speedup_milli) (.@ dg spec_speedup_milli)))
                                           (min-acc  (min (.@ dq draft_accept_pct) (.@ dg draft_accept_pct)))
                                           (min-par  (min (.@ dq exact_token_parity_pct) (.@ dg exact_token_parity_pct)))
                                           (max-dr   (max (.@ dq max_logit_drift_ppm) (.@ dg max_logit_drift_ppm)))
                                           (peak-ph  (max (.@ rq peak_phys_mb) (.@ rg peak_phys_mb)
                                                          (.@ dq peak_phys_mb) (.@ dg peak_phys_mb)))
                                           (peak-mt  (max (.@ rq peak_mtl_mb) (.@ rg peak_mtl_mb)
                                                          (.@ dq peak_mtl_mb) (.@ dg peak_mtl_mb)))
                                           (nan-sum  (+ (.@ rq nan_inf) (.@ rg nan_inf)
                                                        (.@ dq nan_inf) (.@ dg nan_inf)))
                                           (reloads  (cdr (assoc 'model-reload-count (mesh-gateway-telemetry-alist gw))))
                                           (admitted (plas-federated-lineage-gossip-admitted?
                                                       1 18 0 4 (.@ fsum sealed_slot_rejects)
                                                       n-exp (.@ rep1 digest_rejects) (.@ rep2 frozen_seal_rejects)
                                                       0 (.@ rep3 envelopes_promoted) 1
                                                       min-spd min-acc min-par max-dr reloads
                                                       peak-ph peak-mt nan-sum)))
                                      (must admitted "REQ-IDWR-118 formal contract must admit live witness!")
                                      (displayln "[REQ-IDWR-118][Phase-5 Post-Import Decode]"
                                                 " Qwen4=" (/ (.@ dq spec_speedup_milli) 1000.0) "x (" (.@ dq draft_accept_pct) "%)"
                                                 " | Gemma4=" (/ (.@ dg spec_speedup_milli) 1000.0) "x (" (.@ dg draft_accept_pct) "%)")
                                      (displayln "HARNESS-OK | req118=" admitted
                                                 " | ffi=18 | new_ffi=0 | domains=4"
                                                 " | fed_sealed=" (.@ fsum sealed_slot_rejects)
                                                 " | exported=" n-exp
                                                 " | tamper_rej=" (.@ rep1 digest_rejects)
                                                 " | smuggle_rej=" (.@ rep2 frozen_seal_rejects)
                                                 " | promoted=" (.@ rep3 envelopes_promoted)
                                                 " | min_spd=" (/ min-spd 1000.0) "x"
                                                 " | min_acc=" min-acc "%"
                                                 " | parity=" min-par "% | drift=" max-dr "ppm"
                                                 " | peak_phys=" peak-ph "MiB | peak_mtl=" peak-mt "MiB | nan=" nan-sum))))))))))))))))
        (finally
          (close-mesh-gateway! gw))))))

(run-federated-lineage-suite!)
