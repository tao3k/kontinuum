;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/evolution-dispatch.ss`: Trust Lattice `system-policy`
;;; authority gating, bi-temporal causal cone invalidation, ASCENT Dusa
;;; anti-hallucination calibration, Marlin fencing-epoch floor advancement,
;;; and 4-tuple KV producer key refresh.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/runtime/evolution/engine
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/trust-governance
        :tao3k/kontinuum/server/marlin-dispatch
        :tao3k/kontinuum/server/evolution-dispatch)

(export evolution-dispatch-test)

(def evolution-dispatch-test
  (test-suite "Closed-Loop Self-Evolution Dispatch & Cross-Plane Fencing"
    (test-case "Blocks unprivileged callers below system-policy (HTTP 403)"
      (reset-marlin-actor-registry!)
      (reset-self-evolution-metrics!)
      (let* ((eng (make-live-evolution-engine 16 4))
             (facts (make-live-fact-store))
             (req (hash ("governance" (hash ("origin_role" "user-intent")
                                            ("requested_role" "user-intent")))
                        ("evolution_candidate"
                         (hash ("artifact_sha256" "sha-evo-unauth")
                               ("trust_domain" "managed-logic")
                               ("certified" #t)))))
             (_ (check (validate-canonical-generate-request req) => #f))
             (gov (parse-and-evaluate-trust-governance req "1:0:1:16"))
             (res (evaluate-evolution-candidate! req eng facts gov)))
        (check (evolution-dispatch-res? res) => #t)
        (check (evolution-dispatch-res-admitted? res) => #f)
        (check (evolution-dispatch-res-http-status res) => 403)
        (check (evolution-dispatch-res-error-code res) => "evolution_authority_denied")
        (check (hash-get (evolution-engine-epoch-snapshot eng) "epoch_id") => 1)))

    (test-case "Catches LLM hallucination & dirty bi-temporal cone via ASCENT Dusa (HTTP 409)"
      (reset-marlin-actor-registry!)
      (reset-self-evolution-metrics!)
      (let* ((eng (make-live-evolution-engine 16 4))
             (facts (make-live-fact-store))
             (_ (fact-store-upsert! facts "dep-kernel-bench" #f #f "retracted" 5 5))
             (sys-gov (parse-and-evaluate-trust-governance
                        (hash ("governance" (hash ("origin_role" "system-policy")
                                                  ("requested_role" "system-policy"))))
                        "1:0:1:16"))
             ;; 1. Mismatched SHA with llm_claimed_pass = true -> hallucination caught
             (req-sha (hash ("evolution_candidate"
                             (hash ("artifact_sha256" "sha-expected-1")
                                   ("trust_domain" "managed-logic")
                                   ("certified" #t)
                                   ("llm_claimed_pass" #t)
                                   ("calibration" (hash ("receipt_artifact_sha256" "sha-forged-9")))))))
             (r1 (evaluate-evolution-candidate! req-sha eng facts sys-gov))
             (cal1 (hash-get (evolution-dispatch-res-receipt r1) "evidence_calibration"))
             ;; 2. Retracted fact in dep_keys with llm_claimed_pass = true -> dirty cone blocks promotion
             (req-bt (hash ("evolution_candidate"
                            (hash ("artifact_sha256" "sha-evo-bt")
                                  ("trust_domain" "managed-logic")
                                  ("certified" #t)
                                  ("llm_claimed_pass" #t)
                                  ("dep_keys" '("dep-kernel-bench"))
                                  ("sealed_cut" (hash ("valid_time" 1) ("knowledge_time" 1)))
                                  ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 10)))))))
             (r2 (evaluate-evolution-candidate! req-bt eng facts sys-gov))
             (cal2 (hash-get (evolution-dispatch-res-receipt r2) "evidence_calibration")))
        (check (evolution-dispatch-res-admitted? r1) => #f)
        (check (evolution-dispatch-res-http-status r1) => 409)
        (check (evolution-dispatch-res-error-code r1) => "evolution_hallucination_rejected")
        (check (hash-get cal1 "hallucination_caught") => #t)
        (check (member "sha-mismatch" (hash-get cal1 "broken_edges")) => '("sha-mismatch"))
        (check (string-prefix? (hash-get cal1 "lineage_audit_digest") "sha256:") => #t)
        (check (evolution-dispatch-res-admitted? r2) => #f)
        (check (evolution-dispatch-res-http-status r2) => 409)
        (check (hash-get cal2 "hallucination_caught") => #t)
        (check (if (member "bitemporal-dirty" (hash-get cal2 "broken_edges")) #t #f) => #t)
        (check (hash-get (evolution-engine-epoch-snapshot eng) "epoch_id") => 1)))

    (test-case "Verified promotion bumps epoch, advances Marlin epoch floor & fences mid-flight receipts"
      (reset-marlin-actor-registry!)
      (reset-self-evolution-metrics!)
      (let* ((eng (make-live-evolution-engine 16 4))
             (facts (make-live-fact-store))
             (sys-gov (parse-and-evaluate-trust-governance
                        (hash ("governance" (hash ("domain" "prod")
                                                  ("principal" "evo-ctl")
                                                  ("origin_role" "system-policy")
                                                  ("requested_role" "system-policy"))))
                        "1:0:1:16"))
             ;; Start a Marlin task at epoch 1 before evolution happens
             (mreq1 (hash ("marlin_dispatch" (hash ("task_id" "task-evo-fence") ("fencing_epoch" 1)))))
             (mctx1 (evaluate-marlin-dispatch! mreq1 "req-pre-evo" 1 sys-gov))
             (_ (check (marlin-dispatch-ctx-admitted? mctx1) => #t))
             ;; Promote verified managed-logic revision with new producer_digest (weights_id: 2)
             (p2 (hash ("weights_id" 2) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 16)))
             (evo-req (hash ("evolution_candidate"
                             (hash ("artifact_sha256" "sha-verified-v2")
                                   ("trust_domain" "managed-logic")
                                   ("certified" #t)
                                   ("producer_digest" p2)
                                   ("kv_root" (hash ("producer_digest" p2) ("token_count" 2048) ("readable" #t)))
                                   ("calibration" (hash ("command_receipt_verified" #t)
                                                        ("hardware_receipt_verified" #t)
                                                        ("specification_verified" #t)
                                                        ("bitemporal_cone_clean" #t)
                                                        ("taint_clean" #t)))))))
             (eres (evaluate-evolution-candidate! evo-req eng facts sys-gov))
             (ercpt (evolution-dispatch-res-receipt eres))
             (ecal (hash-get ercpt "evidence_calibration")))
        (check (evolution-dispatch-res-admitted? eres) => #t)
        (check (evolution-dispatch-res-published-epoch eres) => 2)
        (check (hash-get ecal "verdict") => "promote")
        (check (hash-get ecal "hallucination_caught") => #f)
        (check (> (hash-get ecal "dusa_provenance_steps") 0) => #t)
        (check (marlin-evolution-epoch-floor) => 2)
        ;; 1. In-flight Marlin receipt from epoch 1 is superseded by evolution floor 2!
        (let ((mrcpt1 (finalize-marlin-dispatch! mctx1 "old epoch output" 'stop "1:0:1:16")))
          (check (hash-get mrcpt1 "reconciled") => #f)
          (check (hash-get mrcpt1 "reconciliation_reason") => "evolution-epoch-superseded"))
        ;; 2. Stale task still at epoch 1 is blocked pre-dispatch until synced to evolution floor 2
        (let ((mctx-stale (evaluate-marlin-dispatch! mreq1 "req-stale-after-evo" 2 sys-gov)))
          (check (marlin-dispatch-ctx-admitted? mctx-stale) => #f)
          (check (marlin-dispatch-ctx-http-status mctx-stale) => 409)
          (check (marlin-dispatch-ctx-error-code mctx-stale) => "marlin_fencing_epoch_stale"))
        ;; 3. Explicitly syncing actor to evolution floor 2 succeeds & reconciles cleanly
        (let* ((mreq-sync (hash ("marlin_dispatch"
                                 (hash ("task_id" "task-evo-fence")
                                       ("sync_evolution_epoch" #t)
                                       ("fencing_epoch" 2)))))
               (mctx-sync (evaluate-marlin-dispatch! mreq-sync "req-sync-after-evo" 2 sys-gov))
               (mrcpt-sync (finalize-marlin-dispatch! mctx-sync "synced output" 'stop "2:0:1:16")))
          (check (marlin-dispatch-ctx-admitted? mctx-sync) => #t)
          (check (hash-get mrcpt-sync "reconciled") => #t))
        ;; 4. Stage B 4-tuple KV isolation rejects cached producer 1:0:1:16 against new producer 2:0:1:16
        (let ((gov-new (kv-isolation-context-with-producer sys-gov "2:0:1:16")))
          (let-values (((kv-ok? _rsn) (governed-kv-prefix-admit sys-gov gov-new "" "" #f)))
            (check kv-ok? => #f)))))))
