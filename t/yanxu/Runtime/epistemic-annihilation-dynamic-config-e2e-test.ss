;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End & Coupled Formal Gate Verification for `EpistemicAnnihilationConfigDomain`:
;;;   - Declarative POO domain registration, aliases, tombstones, and default isolation
;;;   - Cross-domain coupled `epistemic-annihilation x tile-catalog` SRAM & safety laws (Lean 4 Theorem 56)
;;;   - Cold-slot immutability under hot-reload & optimistic CAS (Lean 4 Theorem 57)
;;;   - Wait-free atomic snapshot propagation into `spec-wave-cascade.ss` and `/health` (Lean 4 Theorem 58)

(export epistemic-annihilation-dynamic-config-e2e-test)

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/config/types
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/profiles/config/presets
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/runtime/decode/epistemic-trace-jit
        :tao3k/kontinuum/server/speculative-plane/spec-wave-cascade
        :tao3k/kontinuum/server/http-plane/serve-boot-config)

(def %ea-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def epistemic-annihilation-dynamic-config-e2e-test
  (test-suite "EpistemicAnnihilationConfigDomain coupled safety, hot-reload & live cascade bridge"

    (test-case "default domain mounts fail-closed opt-in off with declarative aliases and tombstones"
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (desc (dynamic-config-active-desc rt 'epistemic-annihilation))
             (doc  (dynamic-config-doctor-hash rt)))
        (check (memq 'epistemic-annihilation (dynamic-config-domain-ids rt)) ? pair?)
        (check (epistemic-annihilation-desc? desc) => #t)
        ;; Defaults preserve exact 0-ULP baseline (all opt-in flags off, all safety guards on)
        (check (epistemic-annihilation-desc-super32-enabled desc) => #f)
        (check (epistemic-annihilation-desc-cps-ffn-enabled desc) => #f)
        (check (epistemic-annihilation-desc-mimo-enabled desc) => #f)
        (check (epistemic-annihilation-desc-quotient-policy desc) => 'off)
        (check (epistemic-annihilation-desc-trace-jit-enabled desc) => #f)
        (check (epistemic-annihilation-desc-require-zero-ulp-annihilation desc) => #t)
        (check (epistemic-annihilation-desc-require-idempotent-quotient desc) => #t)
        (check (epistemic-annihilation-desc-mimo-freeze-eos-slots desc) => #t)
        (check (hash-get doc "ok") => #t)
        (check (>= (hash-get doc "checked_count") 6) => #t)
        ;; Declarative domain alias & tombstone
        (let-values (((k1 cid1 _e1 _n1) (resolve-config-domain-entry DefaultConfigInterface. 'annihilation-plane)))
          (check k1 => 'active)
          (check cid1 => 'epistemic-annihilation))
        (let-values (((k2 _cid2 _e2 _n2) (resolve-config-domain-entry DefaultConfigInterface. 'naive-fixed-skip-plane)))
          (check k2 => 'retired))))

    (test-case "Theorem 56: coupled SRAM ceiling and formal safety bounds reject unsafe configs fail-closed"
      (let* ((rt (make-dynamic-config-runtime DefaultConfigInterface.))
             (g0 (dynamic-config-active-gen rt 'epistemic-annihilation)))
        ;; 1. Coupled violation: tile-catalog ceiling 16384 < cps-sram-budget-bytes 24576
        ;;    - Under hot-swap?: #t, cold-slot protection rejects tile-catalog.max-sram-ceiling-bytes first (`ok = #f`)
        ;;    - Under hot-swap?: #f (cold/boot bundle), coupled Obligation F rejects (`cross_domain_ok = #f`, `ok = #f`)
        (let* ((bad-sram  "{\"domains\":{\"tile-catalog\":{\"max-sram-ceiling-bytes\":16384},\"epistemic-annihilation\":{\"cps-ffn-enabled\":true}}}")
               (plan-hot  (dynamic-config-plan-bundle-hash rt bad-sram hot-swap?: #t))
               (plan-cold (dynamic-config-plan-bundle-hash rt bad-sram hot-swap?: #f)))
          (check (hash-get plan-hot "ok") => #f)
          (check (hash-get plan-cold "ok") => #f)
          (check (hash-get plan-cold "cross_domain_ok") => #f)
          (let-values (((ok-hot? _r1) (dynamic-config-apply-bundle! rt bad-sram hot-swap?: #t))
                       ((ok-cold? _r2) (dynamic-config-apply-bundle! rt bad-sram hot-swap?: #f)))
            (check ok-hot? => #f)
            (check ok-cold? => #f)
            (check (dynamic-config-active-gen rt 'epistemic-annihilation) => g0)))
        ;; 2. Individual safety invariant violations must all fail closed
        (for-each
          (lambda (bad-json)
            (let ((plan (dynamic-config-plan-json-hash rt 'epistemic-annihilation bad-json hot-swap?: #t)))
              (check (hash-get plan "ok") => #f)))
          '("{\"super32-base-cutoff-milli\":12000}"
            "{\"quotient-kl-limit-milli\":600}"
            "{\"trace-jit-min-distinct-sessions\":1}"
            "{\"require-zero-ulp-annihilation\":false}"
            "{\"require-idempotent-quotient\":false}"
            "{\"mimo-freeze-eos-slots\":false}"
            "{\"naive-fixed-cutoff-skip\":true}"
            "{\"unkeyed-trace-gossip-direct-active\":true}"))))

    (test-case "Theorem 57: cold-slot immutability under hot-reload and verified preset CAS apply"
      (let* ((rt (make-dynamic-config-runtime DefaultConfigInterface.))
             (g0 (dynamic-config-active-gen rt 'epistemic-annihilation))
             (d0 (dynamic-config-bundle-digest rt)))
        ;; Cold slots MUST be rejected under hot-swap?: #t
        (let ((p-cold1 (dynamic-config-plan-json-hash
                         rt 'epistemic-annihilation
                         "{\"cps-sram-budget-bytes\":32768}"
                         hot-swap?: #t))
              (p-cold2 (dynamic-config-plan-json-hash
                         rt 'epistemic-annihilation
                         "{\"super32-envelope-capacity-blocks\":1024}"
                         hot-swap?: #t)))
          (check (hash-get p-cold1 "ok") => #f)
          (check (hash-get p-cold2 "ok") => #f)
          (check (dynamic-config-active-gen rt 'epistemic-annihilation) => g0))
        ;; Slot alias hot-reload succeeds monotonically
        (let-values (((ok? g1 _notes)
                      (dynamic-config-reload-json!
                        rt 'epistemic-annihilation
                        "{\"super32-cutoff-milli\":19500,\"mimo-max-streams\":12,\"trace-jit-k-anon\":4}"
                        "<test-alias>"
                        hot-swap?: #t)))
          (check ok? => #t)
          (check g1 => (fx+ g0 1))
          (let ((desc (dynamic-config-active-desc rt 'epistemic-annihilation)))
            (check (epistemic-annihilation-desc-super32-base-cutoff-milli desc) => 19500)
            (check (epistemic-annihilation-desc-mimo-max-coalesced-streams desc) => 12)
            (check (epistemic-annihilation-desc-trace-jit-min-distinct-sessions desc) => 4)))
        ;; Stale expected_digest on preset apply fails with conflict=#t
        (let-values (((ok-stale? res-stale)
                      (dynamic-config-apply-preset! rt 'epistemic-annihilation-verified expected-digest: d0)))
          (check ok-stale? => #f)
          (check (hash-get res-stale "conflict") => #t))
        ;; Fresh expected_digest commits epistemic-annihilation-verified preset atomically
        (let ((d1 (dynamic-config-bundle-digest rt)))
          (let-values (((ok-apply? res-apply)
                        (dynamic-config-apply-preset! rt 'epistemic-annihilation-verified expected-digest: d1)))
            (check ok-apply? => #t)
            (check (hash-get res-apply "committed") => #t)
            (let ((desc (dynamic-config-active-desc rt 'epistemic-annihilation))
                  (doc  (dynamic-config-doctor-hash rt)))
              (check (hash-get doc "ok") => #t)
              (check (epistemic-annihilation-desc-super32-enabled desc) => #t)
              (check (epistemic-annihilation-desc-cps-ffn-enabled desc) => #t)
              (check (epistemic-annihilation-desc-mimo-enabled desc) => #t)
              (check (epistemic-annihilation-desc-quotient-policy desc) => 'whitespace-punct)
              (check (epistemic-annihilation-desc-trace-jit-enabled desc) => #t)
              (check (epistemic-annihilation-desc-trace-jit-min-distinct-sessions desc) => 3))))))

    (test-case "Theorem 58: wait-free snapshot gates live spec-wave-cascade and /health summary"
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (prev (unbox *active-serve-dynamic-config*))
             (mdig #x4B4F4E5439393939))
        (unwind-protect
          (begin
            (reset-live-spec-memo-index!)
            (refresh-serve-dynamic-config-cache! rt)
            ;; 1. Default mounted config has trace-jit-enabled = #f -> fail-closed gossip & policy
            (let ((pol0 (spec-cascade-active-epistemic-policy))
                  (h0   (build-dynamic-config-health-summary rt "default")))
              (check (not (eq? pol0 #f)) => #t)
              (check (.@ pol0 trace-jit-enabled?) => #f)
              (check (.@ pol0 quotient-policy) => 'off)
              (let ((ea0 (hash-get h0 "epistemic_annihilation")))
                (check (hash-table? ea0) => #t)
                (check (hash-get ea0 "trace_jit_enabled") => #f)
                (check (hash-get ea0 "quotient_policy") => "off"))
              ;; Gossip admission strictly blocked while trace-jit-enabled = #f
              (let* ((src-jit (create-epistemic-trace-jit model-fingerprint: mdig anchor-window: 6 promote-hits: 2))
                     (anc     (u32vector 11 12 13 14 15 16))
                     (spn     (u32vector 21 22 23 24)))
                (trace-jit-record-verified-span! src-jit anc spn session-id: 's1)
                (trace-jit-record-verified-span! src-jit anc spn session-id: 's2)
                (let* ((ah    (trace-jit-anchor-hash anc 6))
                       (cart  (hash-get (epistemic-trace-jit-active src-jit) ah))
                       (frame (trace-jit-encode-gossip-frame mdig cart)))
                  (let-values (((admit0? rsn0) (spec-cascade-admit-trace-gossip! mdig frame)))
                    (check admit0? => #f)
                    (check rsn0 => 'trace-jit-disabled))
                  ;; 2. Hot-reload epistemic-annihilation-verified preset & refresh wait-free snapshot
                  (let-values (((ok? _res) (dynamic-config-apply-preset! rt 'epistemic-annihilation-verified)))
                    (check ok? => #t)
                    (refresh-serve-dynamic-config-cache! rt)
                    (let ((pol1 (spec-cascade-active-epistemic-policy))
                          (h1   (build-dynamic-config-health-summary rt "epistemic-annihilation-verified")))
                      (check (.@ pol1 super32-enabled?) => #t)
                      (check (.@ pol1 cps-ffn-enabled?) => #t)
                      (check (.@ pol1 mimo-enabled?) => #t)
                      (check (.@ pol1 quotient-policy) => 'whitespace-punct)
                      (check (.@ pol1 trace-jit-enabled?) => #t)
                      (check (.@ pol1 trace-jit-min-distinct-sessions) => 3)
                      (let ((ea1 (hash-get h1 "epistemic_annihilation")))
                        (check (hash-get ea1 "super32_enabled") => #t)
                        (check (hash-get ea1 "mimo_enabled") => #t)
                        (check (hash-get ea1 "quotient_policy") => "whitespace-punct")
                        (check (hash-get ea1 "trace_jit_enabled") => #t)
                        (check (hash-get ea1 "trace_jit_min_distinct_sessions") => 3))))))))
          (begin
            (reset-live-spec-memo-index!)
            (set-box! *active-serve-dynamic-config* prev)
            (refresh-serve-dynamic-config-cache! prev)))))))
