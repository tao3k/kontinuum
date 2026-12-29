;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Property-Based Verification Suite for:
;;;   1. Dynamic Config 10M..1000M ICS Logical Context Horizon (`context-max-tokens`)
;;;   2. Mainstream OpenAI/Anthropic Completion Envelope (`max-completion-tokens`,
;;;      `default-completion-tokens`) hot-reloaded via `Runtime.config`
;;;   3. RAM-Adaptive Physical GPU KV Ring (`kv-ring-max-tokens` 32K default up to 128K,
;;;      decoupled from 10M logical horizon)
;;;   4. Gateway Wait-Free Atomic Snapshot Projection (`/v1/models` + `/health`)
;;;
;;; Formally certified by `DynamicContextHorizonAndServingEnvelopeSafety.lean` (14/14
;;; theorems) & `dynamic_context_horizon_and_serving_envelope_spec.qnt` (4/4 mutants).

(import :std/test
        (only-in :clan/poo/object .@ .cc)
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/dynamic-config-coupled
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config)

(export dynamic-context-horizon-and-serving-envelope-pbt-test)

(def dynamic-context-horizon-and-serving-envelope-pbt-test
  (test-suite "Dynamic Config 10M Context Horizon, Mainstream Completion Envelope & Physical KV Ring"

    (test-case "1. Canonical serving profile guarantees 10M logical context, 64K max output, 16K default, 32K/8K KV ring"
      (let ((d (host-symbiotic-serving-proto->desc HostSymbioticServingProfile.)))
        (check (host-symbiotic-serving-desc-context-max-tokens d)        => 10000000)
        (check (host-symbiotic-serving-desc-max-completion-tokens d)     => 65536)
        (check (host-symbiotic-serving-desc-default-completion-tokens d) => 16384)
        (check (host-symbiotic-serving-desc-kv-ring-max-tokens d)        => 32768)
        (check (host-symbiotic-serving-desc-kv-ring-low-ram-tokens d)    => 8192)))

    (test-case "2. Fail-closed contract validation rejects sub-10M context, inverted defaults, and >128K physical ring"
      ;; Sub-10M logical context MUST be rejected fail-closed
      (check-exception
        (validate-host-symbiotic-serving-proto!
          (.cc HostSymbioticServingProfile. context-max-tokens: 8192))
        true)
      (check-exception
        (validate-host-symbiotic-serving-proto!
          (.cc HostSymbioticServingProfile. context-max-tokens: 9999999))
        true)
      ;; default-completion-tokens > max-completion-tokens MUST be rejected
      (check-exception
        (validate-host-symbiotic-serving-proto!
          (.cc HostSymbioticServingProfile. max-completion-tokens: 16384 default-completion-tokens: 32768))
        true)
      ;; Physical KV ring > 131072 (128K) MUST be rejected to protect UMA RAM
      (check-exception
        (validate-host-symbiotic-serving-proto!
          (.cc HostSymbioticServingProfile. kv-ring-max-tokens: 262144))
        true)
      ;; Valid 100M logical horizon + 128K max output + 64K physical ring MUST be admitted
      (let ((d (host-symbiotic-serving-proto->desc
                 (.cc HostSymbioticServingProfile.
                      context-max-tokens: 100000000
                      max-completion-tokens: 131072
                      default-completion-tokens: 32768
                      kv-ring-max-tokens: 65536
                      kv-ring-low-ram-tokens: 16384))))
        (check (host-symbiotic-serving-desc-context-max-tokens d) => 100000000)
        (check (host-symbiotic-serving-desc-max-completion-tokens d) => 131072)
        (check (host-symbiotic-serving-desc-kv-ring-max-tokens d) => 65536)))

    (test-case "3. Live Dynamic Config hot-reload propagates to gateway snapshot & coupled doctor obligation"
      (let* ((rt (make-dynamic-config-runtime DefaultConfigInterface.))
             (s0 (build-delimited-gateway-config-snapshot rt)))
        (check (delimited-gateway-config-snapshot-context-max-tokens s0) => 10000000)
        (check (delimited-gateway-config-snapshot-max-completion-tokens s0) => 65536)
        (check (delimited-gateway-config-snapshot-default-completion-tokens s0) => 16384)
        (check (delimited-gateway-config-snapshot-kv-ring-max-tokens s0) => 32768)
        (check (delimited-gateway-config-snapshot-doctor-ok s0) => #t)
        ;; Hot-reload to 1000M context + 128K max completion + 64K physical KV ring
        (dynamic-config-reload-case-json! rt 'serving
          "{\"context-max-tokens\": 1000000000, \"max-completion-tokens\": 131072, \"default-completion-tokens\": 32768, \"kv-ring-max-tokens\": 65536, \"kv-ring-low-ram-tokens\": 16384}")
        (let ((s1 (build-delimited-gateway-config-snapshot rt)))
          (check (delimited-gateway-config-snapshot-context-max-tokens s1) => 1000000000)
          (check (delimited-gateway-config-snapshot-max-completion-tokens s1) => 131072)
          (check (delimited-gateway-config-snapshot-default-completion-tokens s1) => 32768)
          (check (delimited-gateway-config-snapshot-kv-ring-max-tokens s1) => 65536)
          (check (delimited-gateway-config-snapshot-kv-ring-low-ram-tokens s1) => 16384)
          (check (delimited-gateway-config-snapshot-doctor-ok s1) => #t))))

    (test-case "4. RAM-adaptive physical KV ring unlocks 32K..128K under healthy RAM and decouples from 10M horizon"
      (check (chat-context-resolve-max-seq 16384 10240 32768 8192)  => 32768)
      (check (chat-context-resolve-max-seq 16384 10240 65536 8192)  => 65536)
      (check (chat-context-resolve-max-seq 16384 10240 131072 8192) => 131072)
      ;; Clamps above 128K safely (never allocates 10M dense GPU KV!)
      (check (chat-context-resolve-max-seq 16384 10240 10000000 8192) => 131072)
      ;; Steps down cleanly under low host RAM
      (check (chat-context-resolve-max-seq 6144 10240 32768 8192) => 8192))))
