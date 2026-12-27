;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Property-Based Verification Suite for Direct
;;; `Runtime.InferenceContext -> Runtime.Jepa` Dual-Channel Pyramidal Memory,
;;; State-Action Causal-Monoid Episode Folding, Closed-World Premise Trichotomy,
;;; Zero-Lexical-Overlap Semantic Paraphrase Recall, and Atomic AGM `DRed`
;;; Tombstone Secret Scrubbing (`< 400` LOC).

(import :std/test
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/pyramidal-monoid-directory-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/jepa-pyramidal-dred-memory)

(export jepa-pyramidal-dred-memory-pbt-test)

(def (%sector-latent (dim : :fixnum) (sector : :fixnum) (jitter : :flonum)) => :f32vector
  (let ((v  (make-f32vector dim -0.20))
        (lo (fxquotient (fx* sector dim) 8))
        (hi (fxquotient (fx* (fx+ sector 1) dim) 8)))
    (let lp ((i lo))
      (when (fx< i hi)
        (f32vector-set! v i (fl+ 2.3 (fl* jitter (if (fxeven? i) 1.0 -1.0))))
        (lp (fx+ i 1))))
    v))

(def jepa-pyramidal-dred-memory-pbt-test
  (test-suite "Runtime.InferenceContext direct JEPA dual pyramidal memory & AGM DRed closure"

    (test-case "Zero-lexical-overlap semantic paraphrase recall in O(log_B N), closed-world trichotomy, and atomic AGM DRed tombstone scrub"
      (let* ((peng (create-jepa-ascent-provenance-engine))
             (jrt  (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (mem  (ics-create-jepa-dual-pyramidal-memory jrt branching-factor: 4)))
        ;; Ingest 32 long-horizon causal episodes across 8 semantic sectors
        (let lp ((i 0))
          (when (fx< i 32)
            (let* ((sec   (fxquotient i 4))
                   (fv    (%sector-latent 32 sec (fl* 0.01 (fixnum->flonum (fxmodulo i 4)))))
                   (ep-id (string-append "ep_" (number->string i)))
                   (txt   (if (fx= i 21)
                            "deploy cluster TLS rotation vault_key_alpha99x certificate quorum"
                            (string-append "background_module_" (number->string i) "_routine_telemetry")))
                   (facts (if (fx= i 21)
                            '(("tls_vault_secret" "vault_key_alpha99x"))
                            '()))
                   (preds (if (fx= i 21)
                            '("tls_quorum_ready" "vault_rotation_verified")
                            (list (string-append "pred_" (number->string i))))))
              (ics-ingest-jepa-causal-episode!
                mem ep-id "prod_cluster" txt fv
                state-atom-lists: (list '("init_pending") '("init_pending" "staging_lock") preds)
                observed-predicates: preds
                entity-facts: facts
                clause-id: (fx+ 100 i)
                fact-id: (fx+ 500 i)
                valid-ts: (fx+ 1700000000 i))
              (lp (fx+ i 1)))))

        ;; Query via ZERO-LEXICAL-OVERLAP CJK paraphrase sharing 0 tokens with `ep_21`!
        (let* ((q-cjk "生产集群证书轮换与密钥仲裁状态")
               (q-fv  (%sector-latent 32 5 0.012))
               (lex-only (ics-monoid-pyramid-route-leaves
                           (ics-jepa-dual-pyramidal-memory-structural-pyramid mem)
                           (ics-monoid-extract-identifiers q-cjk) top-k: 6))
               (r-sup (ics-route-jepa-dual-pyramidal-query
                        mem q-cjk q-fv
                        scope-atoms: '("prod_cluster")
                        required-predicates: '("tls_quorum_ready" "vault_rotation_verified")
                        fwht-radius: 260 top-k: 6))
               (p-sup (ics-jepa-dual-route-receipt-premise-receipt r-sup)))
          ;; Lexical-only pyramid misses completely (`0` hits), while dual JEPA pyramid hits `ep_21` in O(log_B N)!
          (check (ics-monoid-route-receipt-matched-leaves lex-only) => '())
          (check (ics-jepa-dual-route-receipt-structural-hit-ids r-sup) => '())
          (check (if (member "ep_21" (ics-jepa-dual-route-receipt-latent-paraphrase-ids r-sup)) #t #f) => #t)
          (check (fx< (ics-jepa-dual-route-receipt-landmark-nodes-visited r-sup) 20) => #t)
          (check (ics-jepa-dual-route-receipt-all-hops-zero-fold? r-sup) => #t)
          (check (closed-world-premise-receipt-verdict p-sup) => 'supported)
          (check (epistemic-premise-receipt-allows-unknown? p-sup) => #f)

          ;; Covered scope with missing required predicate -> `'premise-refuted` (NEVER spurious UNKNOWN!)
          (let* ((r-ref (ics-route-jepa-dual-pyramidal-query
                          mem q-cjk q-fv
                          scope-atoms: '("prod_cluster")
                          required-predicates: '("tls_quorum_ready" "hardware_hsm_dongle")
                          fwht-radius: 260 top-k: 6))
                 (p-ref (ics-jepa-dual-route-receipt-premise-receipt r-ref)))
            (check (closed-world-premise-receipt-verdict p-ref) => 'premise-refuted)
            (check (epistemic-premise-receipt-allows-unknown? p-ref) => #f)
            (check (closed-world-premise-receipt-missing-witnesses p-ref) => '("hardware_hsm_dongle")))

          ;; Uncovered scope -> `'insufficient-scope` (ONLY branch permitting UNKNOWN)
          (let* ((r-unk (ics-route-jepa-dual-pyramidal-query
                          mem q-cjk q-fv
                          scope-atoms: '("airgapped_mars_orbiter")
                          required-predicates: '("tls_quorum_ready")
                          fwht-radius: 260 top-k: 6))
                 (p-unk (ics-jepa-dual-route-receipt-premise-receipt r-unk)))
            (check (closed-world-premise-receipt-verdict p-unk) => 'insufficient-scope)
            (check (epistemic-premise-receipt-allows-unknown? p-unk) => #t))

          ;; Atomic AGM DRed retraction: purges `ep_21` from paraphrase recall (0 zombies!)
          ;; AND scrubs secret `vault_key_alpha99x` from rendered Org memory!
          (check (ics-retract-jepa-agm-dred-entity!
                   mem "tls_vault_secret" deleted-value: "vault_key_alpha99x" valid-ts: 1700000999)
                 => #t)
          (let* ((r-after (ics-route-jepa-dual-pyramidal-query
                            mem q-cjk q-fv
                            scope-atoms: '("prod_cluster")
                            required-predicates: '("tls_quorum_ready")
                            fwht-radius: 260 top-k: 6))
                 (p-after (ics-jepa-dual-route-receipt-premise-receipt r-after))
                 (org-doc (ics-render-jepa-pyramidal-dred-org mem)))
            (check (if (member "ep_21" (ics-jepa-dual-route-receipt-latent-paraphrase-ids r-after)) #t #f) => #f)
            (check (fx> (ics-jepa-dual-route-receipt-zombie-dred-filtered r-after) 0) => #t)
            (check (closed-world-premise-receipt-verdict p-after) => 'premise-refuted)
            (check (if (string-contains org-doc "RETRACTED") #t #f) => #t)
            (check (if (string-contains org-doc "vault_key_alpha99x") #t #f) => #f)))))))
