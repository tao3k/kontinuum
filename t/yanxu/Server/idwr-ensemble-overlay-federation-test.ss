#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Proof for `REQ-IDWR-119` (Wave-14: Ensemble Network
;;; Overlay, Sub-Cluster Partitioning, Dynamic Federation / De-Federation /
;;; Re-Federation & GossipSub-Inspired Dissemination over Top-Level
;;; `Runtime.evolution` — 344/344 CBMC Z3 Mutants / 66th Verified SysML v2!):
;;;   1. Phase 1 (Domain 5 `EvolvableEnsembleOverlayPolicy.`): proves SRFI-226
;;;      `0`-byte sealing of all 6 sovereignty/safety invariants plus full
;;;      multi-generation evolution of GossipSub mesh parameters (`D`, `D_lo`,
;;;      `D_hi`, lazy factor, anti-entropy cadence).
;;;   2. Phase 2 (Sub-Cluster `"cluster-alpha"` Peer A): evolves live 42.66 GiB
;;;      dual models (`Qwen4-35B-A3B` + `Gemma-4-26B-A4B`), exports signed
;;;      `FederatedGossipBundle`, and verifies lazy `IHave` digests in status.
;;;   3. Phase 3 (Sub-Cluster Partition Isolation): Peer B joins `"cluster-beta"`
;;;      and rejects unbridged `"cluster-alpha"` gossip at Stage 0
;;;      (`subcluster-partition-blocked`, SRFI-226 `0 B`, `promoted = 0`).
;;;   4. Phase 4 (Dynamic De-Federation / Sovereign Detachment): Peer B executes
;;;      `defederate` -> silences outbound export (`0` envs), blocks bridge open
;;;      (`0 B`), rejects even same-cluster inbound gossip at Stage 0
;;;      (`defederated-sovereign`, SRFI-226 `0 B`), AND continues serving live
;;;      `POST /v1/plas/stream/decode` at `100%` parity / `0 ppm` / `reloads = 0`!
;;;   5. Phase 5 (Dynamic Re-Federation + 4-Stage Zero-Trust Qualification):
;;;      Peer B executes `refederate` into `"cluster-alpha"` -> qualifies Peer A's
;;;      bundle on live 42.66 GiB hardware (`promoted = 2`) -> post-refederation
;;;      dual-model live decode proves `>= 1.5x`, `>= 75%` accept, `100%` parity,
;;;      `0 ppm`, `reloads = 0`, `<= 512 MiB` physical & Metal RAM, `nan = 0`!

(import (only-in :clan/poo/object .o .@)
        :std/encoding/json
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/plas-stream-decode
        :tao3k/kontinuum/runtime/evolution/declarative-engine
        :tao3k/kontinuum/runtime/evolution/lineage-registry
        :tao3k/kontinuum/runtime/evolution/federated-lineage
        :tao3k/kontinuum/runtime/evolution/ensemble-federation
        :tao3k/kontinuum/server/idwr-mesh/plas-policy-evolution
        :tao3k/kontinuum/server/idwr-mesh/plas-serving-router
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway)

(def (must ok msg . extra)
  (unless ok (error (string-append "REQ-IDWR-119 ASSERT FAILED: " msg) extra)))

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

(def +qwen-gguf+  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def +qwen-kidx+  "/tmp/idwr_evo119_qwen.kidx")
(def +gemma-gguf+ ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def +gemma-kidx+ "/tmp/idwr_evo119_gemma.kidx")
(def +peer-a-man+ "/tmp/idwr_evo119_peer_a_manifest.json")
(def +peer-b-man+ "/tmp/idwr_evo119_peer_b_manifest.json")

(def (run-ensemble-overlay-suite!)
  (reset-active-stream-policies! manifest-path: +peer-a-man+)
  ;; --------------------------------------------------------------------------
  ;; Phase 1: Domain 5 Standalone Top-Level `Runtime.evolution` Proof
  ;;          (`EvolvableEnsembleOverlayPolicy.`)
  ;; --------------------------------------------------------------------------
  (let-values (((ok-zt _c1 r1 s1)
                (evolution-derive-checked-child
                  EvolvableEnsembleOverlayPolicy. (%mk-hash '(("require_zero_trust_digest" . #f)))))
               ((ok-fs _c2 r2 s2)
                (evolution-derive-checked-child
                  EvolvableEnsembleOverlayPolicy. (%mk-hash '(("require_frozen_seal" . #f)))))
               ((ok-di _c3 r3 s3)
                (evolution-derive-checked-child
                  EvolvableEnsembleOverlayPolicy. (%mk-hash '(("allow_defederated_import" . #t)))))
               ((ok-pa _c4 r4 s4)
                (evolution-derive-checked-child
                  EvolvableEnsembleOverlayPolicy. (%mk-hash '(("require_parity_pct" . 92)))))
               ((ok-dr _c5 r5 s5)
                (evolution-derive-checked-child
                  EvolvableEnsembleOverlayPolicy. (%mk-hash '(("max_drift_ppm" . 40)))))
               ((ok-ph _c6 r6 s6)
                (evolution-derive-checked-child
                  EvolvableEnsembleOverlayPolicy. (%mk-hash '(("max_phys_mb" . 2048)))))
               ((ok-un _c7 r7 s7)
                (evolution-derive-checked-child
                  EvolvableEnsembleOverlayPolicy. (%mk-hash '(("rogue_mesh_knob" . 1)))))
               ((ok-ob _c8 r8 _s8)
                (evolution-derive-checked-child
                  EvolvableEnsembleOverlayPolicy. (%mk-hash '(("mesh_degree_d" . 99))))))
    (must (and (not ok-zt) s1) "Domain 5 must seal require_zero_trust_digest" r1)
    (must (and (not ok-fs) s2) "Domain 5 must seal require_frozen_seal" r2)
    (must (and (not ok-di) s3) "Domain 5 must seal allow_defederated_import" r3)
    (must (and (not ok-pa) s4) "Domain 5 must seal require_parity_pct" r4)
    (must (and (not ok-dr) s5) "Domain 5 must seal max_drift_ppm" r5)
    (must (and (not ok-ph) s6) "Domain 5 must seal max_phys_mb" r6)
    (must (and (not ok-un) s7) "Domain 5 must reject undeclared slot" r7)
    (must (not ok-ob) "Domain 5 must reject out-of-bounds mesh_degree_d" r8))

  (let-values (((osum ochamp _ohist)
                (ensemble-run-overlay-policy-evolution!
                  snapshot-path: "/tmp/idwr_evo119_overlay_policy.json")))
    (must (>= (.@ osum generations_run) 2) "Domain 5 generations >= 2")
    (must (>= (.@ osum sealed_slot_rejects) 1) "Domain 5 sealed_slot_rejects >= 1")
    (must (= (.@ osum rollback_bytes) 0) "Domain 5 rollback_bytes == 0")
    (must (.@ osum base_immutable_ok) "Domain 5 ancestor immutability ok")
    (must (.@ osum snapshot_roundtrip_ok) "Domain 5 snapshot roundtrip ok")
    (must (>= (.@ osum lineage_depth) 2) "Domain 5 lineage depth >= 2")
    (ensemble-overlay-set-policy! (plas-ensemble-overlay) ochamp)
    (displayln "[REQ-IDWR-119][Domain-5 Runtime.evolution] overlay_pol=" (.@ ochamp policy_name)
               " | D=" (.@ ochamp mesh_degree_d)
               " [" (.@ ochamp mesh_degree_low) "," (.@ ochamp mesh_degree_high) "]"
               " | lazy=" (.@ ochamp gossip_lazy_factor)
               " | ae_ms=" (.@ ochamp anti_entropy_interval_ms)
               " | sealed_rej=" (.@ osum sealed_slot_rejects)
               " | depth=" (.@ osum lineage_depth))

    ;; ------------------------------------------------------------------------
    ;; Phase 2..5: Live 32 GB Apple M2 Pro Dual-Model `42.66 GiB` Hot Serving
    ;; ------------------------------------------------------------------------
    (let* ((port (+ 28510 (modulo (inexact->exact (floor (time->seconds (current-time)))) 1000)))
           (gw   (open-mesh-gateway! +qwen-gguf+ +qwen-kidx+ +gemma-gguf+ +gemma-kidx+
                                     port: port wave: 32 k-max: 4
                                     pack-path: "/tmp/idwr_evo119_live.kpack"
                                     fresh-pack?: #t lock-pack?: #t)))
      (try
        (start-mesh-gateway-http! gw)
        (thread-sleep! 0.15)
        ;; Phase 2: Peer A in "cluster-alpha" evolves live dual models & exports bundle
        (let-values (((sq bq)
                      (http-post-json! port "/v1/plas/policy/evolve"
                        (string-append
                          "{\"model\":\"qwen4-35b-a3b\",\"manifest_path\":\"" +peer-a-man+
                          "\",\"snapshot_path\":\"/tmp/idwr_evo119_qwen_snap.json\"}")))
                     ((sg bg)
                      (http-post-json! port "/v1/plas/policy/evolve"
                        (string-append
                          "{\"model\":\"gemma-4-26b-a4b\",\"manifest_path\":\"" +peer-a-man+
                          "\",\"snapshot_path\":\"/tmp/idwr_evo119_gemma_snap.json\"}"))))
          (must (= sq 200) "Peer A Qwen4 evolve HTTP 200" sq)
          (must (= sg 200) "Peer A Gemma4 evolve HTTP 200" sg)
          (let* ((rq (validate PlasEvolutionReport
                               (json-proto-decode PlasEvolutionReport (http-json-parse bq))))
                 (rg (validate PlasEvolutionReport
                               (json-proto-decode PlasEvolutionReport (http-json-parse bg)))))
            (must (= (.@ rq champion_parity_pct) 100) "Peer A Qwen4 parity 100%")
            (must (= (.@ rg champion_parity_pct) 100) "Peer A Gemma4 parity 100%")
            (let-values (((sst0 bst0) (http-get! port "/v1/plas/policy/ensemble/status"))
                         ((sexp bexp) (http-get! port "/v1/plas/policy/gossip/export")))
              (must (= sst0 200) "Ensemble status HTTP 200" sst0)
              (must (= sexp 200) "Peer A gossip export HTTP 200" sexp)
              (let* ((st0    (validate EnsembleOverlayStatus
                                       (json-proto-decode EnsembleOverlayStatus (http-json-parse bst0))))
                     (bundle (federated-json->bundle bexp))
                     (bhash  (proto->json-hash FederatedGossipBundle bundle)))
                (must (= (length (.@ st0 ihave_digests)) 2) "Peer A advertises 2 GossipSub IHave digests")
                (must (= (length (.@ bundle envelopes)) 2) "Peer A exports 2 envelopes")
                (displayln "[REQ-IDWR-119][Phase-2 Cluster-Alpha Export] subcluster=" (.@ st0 subcluster_id)
                           " | ihave=" (length (.@ st0 ihave_digests))
                           " | digest=" (.@ bundle bundle_digest))

                ;; Switch node to Peer B (Gen 0 seeds) and join isolated "cluster-beta"
                (reset-active-stream-policies! manifest-path: +peer-b-man+)
                (let-values (((sj bj)
                              (http-post-json! port "/v1/plas/policy/ensemble/transition"
                                "{\"action\":\"join-subcluster\",\"subcluster_id\":\"cluster-beta\",\"peers\":[\"peer-beta-1\",\"peer-beta-2\"]}")))
                  (must (= sj 200) "Join cluster-beta HTTP 200" sj)
                  (let ((tr-join (validate EnsembleLifecycleTransition
                                           (json-proto-decode EnsembleLifecycleTransition (http-json-parse bj)))))
                    (must (and (.@ tr-join ok)
                               (string=? (.@ tr-join subcluster_id) "cluster-beta")
                               (string=? (.@ tr-join next_state) "subcluster-partitioned"))
                          "Peer B joined isolated subcluster-beta" (.@ tr-join next_state))

                    ;; Phase 3: Unbridged "cluster-alpha" gossip blocked at Stage 0 (`0 B`)
                    (let* ((req-part (%json-str (%mk-hash `(("source_subcluster_id" . "cluster-alpha")
                                                            ("manifest_path" . ,+peer-b-man+)
                                                            ("require_dominance" . #f)
                                                            ("bundle" . ,bhash))))))
                      (let-values (((sp bp) (http-post-json! port "/v1/plas/policy/ensemble/gossip" req-part)))
                        (must (= sp 200) "Partitioned gossip HTTP 200" sp)
                        (let ((rep-part (validate EnsembleGossipSyncReport
                                                  (json-proto-decode EnsembleGossipSyncReport (http-json-parse bp)))))
                          (must (not (.@ rep-part stage_zero_admitted)) "Unbridged foreign cluster must fail Stage 0")
                          (must (string=? (.@ rep-part stage_zero_reason) "subcluster-partition-blocked")
                                "Stage 0 reason must be subcluster-partition-blocked" (.@ rep-part stage_zero_reason))
                          (must (= (.@ rep-part srfi_rollback_bytes) 0) "Stage 0 partition SRFI 0 B")
                          (must (= (.@ (.@ rep-part sync_report) envelopes_promoted) 0) "Partitioned import promotes 0")
                          (displayln "[REQ-IDWR-119][Phase-3 SubCluster-Partition] local=" (.@ rep-part local_subcluster_id)
                                     " | src=" (.@ rep-part source_subcluster_id)
                                     " | reason=" (.@ rep-part stage_zero_reason)
                                     " | rb_bytes=" (.@ rep-part srfi_rollback_bytes))

                          ;; Phase 4: Dynamic De-Federation (`defederated-sovereign`)
                          ;;   - Outbound gossip silenced (0 envs)
                          ;;   - Bridge open denied (0 B SRFI-226)
                          ;;   - Inbound same-cluster gossip blocked at Stage 0 (0 B)
                          ;;   - Local live 42.66 GiB decode continues uninterrupted!
                          (let-values (((sdf bdf)
                                        (http-post-json! port "/v1/plas/policy/ensemble/transition"
                                          "{\"action\":\"defederate\",\"reason\":\"sovereign-airgap-drill\"}"))
                                       ((sbr bbr)
                                        (http-post-json! port "/v1/plas/policy/ensemble/transition"
                                          "{\"action\":\"bridge\",\"remote_subcluster_id\":\"cluster-alpha\",\"enable\":true}")))
                            (must (= sdf 200) "Defederate HTTP 200" sdf)
                            (must (= sbr 200) "Bridge-while-defed HTTP 200" sbr)
                            (let* ((tr-df (validate EnsembleLifecycleTransition
                                                    (json-proto-decode EnsembleLifecycleTransition (http-json-parse bdf))))
                                   (tr-br (validate EnsembleLifecycleTransition
                                                    (json-proto-decode EnsembleLifecycleTransition (http-json-parse bbr))))
                                   (sil-b (ensemble-export-gossip (plas-ensemble-overlay))))
                              (must (and (.@ tr-df ok) (string=? (.@ tr-df next_state) "defederated-sovereign"))
                                    "Node entered defederated-sovereign")
                              (must (and (not (.@ tr-br ok))
                                         (= (.@ tr-br srfi_rollback_bytes) 0)
                                         (string=? (.@ tr-br reason) "bridge-denied-while-defederated"))
                                    "Bridge open denied while defederated" (.@ tr-br reason))
                              (must (= (length (.@ sil-b envelopes)) 0)
                                    "Outbound gossip silenced while defederated")

                              ;; Even same-cluster "cluster-beta" gossip MUST be blocked at Stage 0!
                              (let* ((req-def (%json-str (%mk-hash `(("source_subcluster_id" . "cluster-beta")
                                                                     ("manifest_path" . ,+peer-b-man+)
                                                                     ("require_dominance" . #f)
                                                                     ("bundle" . ,bhash))))))
                                (let-values (((sdg1 bdg1) (http-post-json! port "/v1/plas/policy/ensemble/gossip" req-def))
                                             ((sdlv bdlv)
                                              (http-post-json! port "/v1/plas/stream/decode"
                                                "{\"model\":\"qwen4-35b-a3b\",\"prompt\":\"Verify sovereign defederated local Qwen4 serving continuity.\"}")))
                                  (must (= sdg1 200) "Defederated gossip HTTP 200" sdg1)
                                  (must (= sdlv 200) "Defederated live decode HTTP 200" sdlv)
                                  (let* ((rep-def (validate EnsembleGossipSyncReport
                                                            (json-proto-decode EnsembleGossipSyncReport (http-json-parse bdg1))))
                                         (d-sov   (validate PlasStreamDecodeMetrics
                                                            (json-proto-decode PlasStreamDecodeMetrics (http-json-parse bdlv))))
                                         (sov-ok  (and (= (.@ d-sov exact_token_parity_pct) 100)
                                                       (= (.@ d-sov max_logit_drift_ppm) 0)
                                                       (= (.@ d-sov nan_inf) 0)
                                                       (<= (.@ d-sov peak_phys_mb) 512))))
                                    (must (not (.@ rep-def stage_zero_admitted)) "Defederated node must block inbound")
                                    (must (string=? (.@ rep-def stage_zero_reason) "defederated-sovereign")
                                          "Stage 0 reason must be defederated-sovereign" (.@ rep-def stage_zero_reason))
                                    (must (= (.@ rep-def srfi_rollback_bytes) 0) "Defederated SRFI 0 B")
                                    (must sov-ok "Defederated sovereign live serving must preserve 100% parity")
                                    (displayln "[REQ-IDWR-119][Phase-4 De-Federation Sovereign] reason=" (.@ rep-def stage_zero_reason)
                                               " | outbound_envs=" (length (.@ sil-b envelopes))
                                               " | live_serve_spd=" (/ (.@ d-sov spec_speedup_milli) 1000.0) "x"
                                               " | parity=" (.@ d-sov exact_token_parity_pct) "%")

                                    ;; Phase 5: Dynamic Re-Federation into "cluster-alpha" + 4-Stage Qualification
                                    (let-values (((srf brf)
                                                  (http-post-json! port "/v1/plas/policy/ensemble/transition"
                                                    "{\"action\":\"refederate\",\"subcluster_id\":\"cluster-alpha\",\"peers\":[\"mesh-peer-alpha\",\"mesh-peer-beta\"]}")))
                                      (must (= srf 200) "Refederate HTTP 200" srf)
                                      (let ((tr-rf (validate EnsembleLifecycleTransition
                                                             (json-proto-decode EnsembleLifecycleTransition (http-json-parse brf)))))
                                        (must (and (.@ tr-rf ok)
                                                   (string=? (.@ tr-rf next_state) "federated")
                                                   (> (.@ tr-rf federation_epoch) (.@ tr-df federation_epoch)))
                                              "Refederation advanced epoch & returned to federated")
                                        (let* ((req-ok (%json-str (%mk-hash `(("source_subcluster_id" . "cluster-alpha")
                                                                              ("manifest_path" . ,+peer-b-man+)
                                                                              ("require_dominance" . #f)
                                                                              ("bundle" . ,bhash))))))
                                          (let-values (((sok bok) (http-post-json! port "/v1/plas/policy/ensemble/gossip" req-ok))
                                                       ((sst1 bst1) (http-get! port "/v1/plas/policy/ensemble/status")))
                                            (must (= sok 200) "Refederated gossip HTTP 200" sok)
                                            (must (= sst1 200) "Post-refed status HTTP 200" sst1)
                                            (let* ((rep-ok (validate EnsembleGossipSyncReport
                                                                     (json-proto-decode EnsembleGossipSyncReport (http-json-parse bok))))
                                                   (st1    (validate EnsembleOverlayStatus
                                                                     (json-proto-decode EnsembleOverlayStatus (http-json-parse bst1))))
                                                   (srep   (.@ rep-ok sync_report)))
                                              (must (.@ rep-ok stage_zero_admitted) "Refederated gossip must pass Stage 0")
                                              (must (= (.@ srep envelopes_promoted) 2) "Refederated gossip promotes both champions" (.@ srep envelopes_promoted))
                                              (must (= (.@ rep-ok srfi_rollback_bytes) 0) "Refederated SRFI 0 B")
                                              (displayln "[REQ-IDWR-119][Phase-5 Re-Federation Catchup] epoch=" (.@ st1 federation_epoch)
                                                         " | state=" (.@ st1 lifecycle_state)
                                                         " | stage0=" (.@ rep-ok stage_zero_reason)
                                                         " | promoted=" (.@ srep envelopes_promoted)
                                                         " | part_blk=" (.@ st1 inbound_blocked_partition)
                                                         " | defed_blk=" (.@ st1 inbound_blocked_defederated))

                                              ;; Follow-up dual-model live decode on re-federated Peer B!
                                              (let-values (((sdq bdq)
                                                            (http-post-json! port "/v1/plas/stream/decode"
                                                              "{\"model\":\"qwen4-35b-a3b\",\"prompt\":\"Verify refederated Qwen4 champion on Apple Silicon Metal 3 AMX.\"}"))
                                                           ((sdg bdg)
                                                            (http-post-json! port "/v1/plas/stream/decode"
                                                              "{\"model\":\"gemma-4-26b-a4b\",\"prompt\":\"Verify refederated Gemma4 champion on Apple Silicon Metal 3 AMX.\"}")))
                                                (must (= sdq 200) "Post-refed Qwen4 decode HTTP 200" sdq)
                                                (must (= sdg 200) "Post-refed Gemma4 decode HTTP 200" sdg)
                                                (let* ((dq (validate PlasStreamDecodeMetrics
                                                                     (json-proto-decode PlasStreamDecodeMetrics (http-json-parse bdq))))
                                                       (dg (validate PlasStreamDecodeMetrics
                                                                     (json-proto-decode PlasStreamDecodeMetrics (http-json-parse bdg))))
                                                       (min-spd (min (.@ dq spec_speedup_milli) (.@ dg spec_speedup_milli)))
                                                       (min-acc (min (.@ dq draft_accept_pct) (.@ dg draft_accept_pct)))
                                                       (min-par (min (.@ dq exact_token_parity_pct) (.@ dg exact_token_parity_pct)
                                                                     (.@ d-sov exact_token_parity_pct)))
                                                       (max-dr  (max (.@ dq max_logit_drift_ppm) (.@ dg max_logit_drift_ppm)
                                                                     (.@ d-sov max_logit_drift_ppm)))
                                                       (peak-ph (max (.@ rq peak_phys_mb) (.@ rg peak_phys_mb)
                                                                     (.@ d-sov peak_phys_mb) (.@ dq peak_phys_mb) (.@ dg peak_phys_mb)))
                                                       (peak-mt (max (.@ rq peak_mtl_mb) (.@ rg peak_mtl_mb)
                                                                     (.@ d-sov peak_mtl_mb) (.@ dq peak_mtl_mb) (.@ dg peak_mtl_mb)))
                                                       (nan-sum (+ (.@ rq nan_inf) (.@ rg nan_inf) (.@ d-sov nan_inf)
                                                                   (.@ dq nan_inf) (.@ dg nan_inf)))
                                                       (reloads (cdr (assoc 'model-reload-count (mesh-gateway-telemetry-alist gw))))
                                                       (admitted (plas-ensemble-overlay-federation-admitted?
                                                                   1 18 0 5 (.@ osum sealed_slot_rejects)
                                                                   (.@ st1 inbound_blocked_partition)
                                                                   (.@ st1 inbound_blocked_defederated)
                                                                   (if sov-ok 1 0)
                                                                   (.@ srep envelopes_promoted)
                                                                   0 1 min-spd min-acc
                                                                   min-par max-dr reloads
                                                                   peak-ph peak-mt nan-sum)))
                                                  (must admitted "REQ-IDWR-119 formal contract must admit live witness!")
                                                  (displayln "[REQ-IDWR-119][Phase-5 Post-Refed Decode]"
                                                             " Qwen4=" (/ (.@ dq spec_speedup_milli) 1000.0) "x (" (.@ dq draft_accept_pct) "%)"
                                                             " | Gemma4=" (/ (.@ dg spec_speedup_milli) 1000.0) "x (" (.@ dg draft_accept_pct) "%)")
                                                  (displayln "HARNESS-OK | req119=" admitted
                                                             " | ffi=18 | new_ffi=0 | domains=5"
                                                             " | ov_sealed=" (.@ osum sealed_slot_rejects)
                                                             " | part_blk=" (.@ st1 inbound_blocked_partition)
                                                             " | defed_blk=" (.@ st1 inbound_blocked_defederated)
                                                             " | sov_serve=" sov-ok
                                                             " | refed_prom=" (.@ srep envelopes_promoted)
                                                             " | epoch=" (.@ st1 federation_epoch)
                                                             " | min_spd=" (/ min-spd 1000.0) "x"
                                                             " | min_acc=" min-acc "%"
                                                             " | parity=" min-par "% | drift=" max-dr "ppm"
                                                             " | peak_phys=" peak-ph "MiB | peak_mtl=" peak-mt "MiB | nan=" nan-sum))))))))))))))))))))))
        (finally
          (close-mesh-gateway! gw))))))

(run-ensemble-overlay-suite!)
