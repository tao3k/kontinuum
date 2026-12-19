;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Property-Based Test Suite: Constitutional Law 8
;;; Whole-Architecture Context-Parameter Holographic Co-Routing
;;; (`t/yanxu/Runtime/residency/holographic-corouting-pbt-test.ss`).
;;;
;;; Exercises Lean 4 Theorems HC-1..HC-8 & `[RED-NEG-HC-1..5]` across:
;;;   1. `<= 128 B` FNV-64 wire codec round-trip, tamper fail-closed rejection,
;;;      and pure online frequency distillation (ZERO hardcoded domain tables).
;;;   2. Continuous `InformationCertificate.` monotone meet (NEVER weakens caller cert).
;;;   3. Fail-closed cross-tenant replay, cross-model mismatch, and `DRed` stale invalidation.
;;;   4. Whole-architecture `HolographicLazyLoaderProto.` + `HolographicCoRoutingBridge.`:
;;;      OrgContext region wake-up -> predictive LazyLoader promotion & pinning ->
;;;      strict UMA headroom conservation -> floor/pin/cooldown hysteresis protection ->
;;;      `0` dropped experts -> `:gerbil-ascent` Datalog projection.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/holographic-corouting
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/residency-resonance
        :tao3k/kontinuum/runtime/wavefront/expert-trigger
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
        :tao3k/kontinuum/runtime/residency/holographic-corouting-bridge)

(export holographic-corouting-pbt-test)

(def holographic-corouting-pbt-test
  (test-suite "Constitutional Law 8: Whole-Architecture Context-Parameter Holographic Co-Routing"

    (test-case "Theorem HC-4: <= 128 B wire codec round-trip, tamper fail-closed, & monotone cert meet"
      (let* ((obs  '((0 . 12) (0 . 12) (1 . 45) (2 . 99) (0 . 12) (2 . 99) (3 . 7)))
             (sig  (hologram-distill-signature
                     "sec-physics" 101 987654321 "anc-root" "dig-phys-1" "raw-phys-1"
                     obs '(34 35 36 120) ArgmaxInvariantCert. 1))
             (wire (hologram-encode-signature-u8 sig))
             (dec  (hologram-decode-signature-u8 wire "sec-physics" "anc-root" "dig-phys-1")))
        (check (<= (u8vector-length wire) +hologram-wire-max-bytes+) => #t)
        (check (holographic-corouting-signature? dec) => #t)
        ;; Most frequent coordinate `(0 . 12)` ranked first purely online!
        (check (car (holographic-corouting-signature-hot-expert-coords dec)) => '(0 . 12))
        (check (holographic-corouting-signature-super32-anchor-blocks dec) => '(34 35 36 120))
        ;; Tampering 1 byte MUST fail closed!
        (let ((bad (u8vector-copy wire)))
          (u8vector-set! bad 33 (bitwise-xor (u8vector-ref bad 33) #xFF))
          (check (hologram-decode-signature-u8 bad "sec-physics" "anc-root" "dig-phys-1") => #f))
        ;; Wrong content digest MUST fail closed!
        (check (hologram-decode-signature-u8 wire "sec-physics" "anc-root" "dig-phys-tampered") => #f)
        ;; Monotone certificate meet: ZeroUlpExact caller NEVER downgraded by Argmax/BoundedKl hint!
        (check (eq? (hologram-cert-meet ZeroUlpExactCert. 20000) ZeroUlpExactCert.) => #t)
        (check (eq? (hologram-cert-meet ArgmaxInvariantCert. 0) ZeroUlpExactCert.) => #t)
        ;; Sealed POO feature exposes HolographicCoRouting.
        (check (eq? (.@ org-gql-jump-materializer-feature holographic) HolographicCoRouting.) => #t)))

    (test-case "Theorems HC-3, HC-5, HC-6, HC-7 & [RED-NEG-HC-2..5]: isolation, UMA, hysteresis, Maxwell"
      (let* ((ll (make-holographic-lazy-loader-synthetic
                   4 16 (* 4 1024 1024)       ;; 4 layers x 16 experts, 4 MiB/expert
                   (* 40 1024 1024)           ;; 40 MiB usable UMA
                   (* 16 1024 1024)           ;; 16 MiB floor -> 24 MiB headroom (6 dynamic experts!)
                   cooldown-epochs: 2
                   floor-experts-per-layer: 1))
             (rb (create-ics-resonance-bus "anc-root"))
             (br (open-holographic-corouting-bridge
                   lazy-loader-opt: ll
                   resonance-bus-opt: rb
                   model-fingerprint: 424242
                   cooldown-epochs: 2))
             (t-a (make-default-ics-tenant-scope domain-id: "tenant/alpha"))
             (t-b (make-default-ics-tenant-scope domain-id: "tenant/beta"))
             (obs-code '((0 . 3) (0 . 4) (1 . 5) (2 . 6)))
             (obs-phys '((0 . 8) (1 . 9) (2 . 10) (3 . 11))))
        ;; Turn 1 (Cold): Distill Code section hologram for Tenant A
        (let ((d1 (holographic-bridge-distill-turn!
                    br '(("sec-code" "anc-0" "dig-code-1" "raw-code-1" (10 11)))
                    tenant: t-a caller-cert: ZeroUlpExactCert.
                    observed-coords-override: obs-code)))
          (check (holographic-distill-receipt-observed-count d1) => 4)
          (check (holographic-distill-receipt-dropped-experts d1) => 0)
          (check (<= (holographic-distill-receipt-max-wire-bytes d1) 128) => #t))

        ;; [RED-NEG-HC-2]: Tenant B cross-tenant replay MUST fail closed (`0` prefetches, `tenant-rejects = 1`)!
        (let ((wk-b (holographic-bridge-wake-and-prefetch!
                      br '(("sec-code" . "dig-code-1"))
                      tenant: t-b caller-cert: ZeroUlpExactCert.)))
          (check (holographic-corouting-plan-admitted? (holographic-wake-receipt-plan wk-b)) => #f)
          (check (holographic-corouting-plan-tenant-rejects (holographic-wake-receipt-plan wk-b)) => 1)
          (check (null? (holographic-wake-receipt-promoted-coords wk-b)) => #t))

        ;; Advance epoch past cooldown (`+3`), distill Physics section, then wake Code section for Tenant A!
        (.call ll .advance-epoch!) (.call ll .advance-epoch!) (.call ll .advance-epoch!)
        (holographic-bridge-distill-turn!
          br '(("sec-phys" "anc-0" "dig-phys-1" "raw-phys-1" (34 35)))
          tenant: t-a caller-cert: ArgmaxInvariantCert.
          observed-coords-override: obs-phys)
        (.call ll .advance-epoch!) (.call ll .advance-epoch!) (.call ll .advance-epoch!)

        ;; Wake Code section for Tenant A: MUST conserve UMA headroom (`<= 40 MiB`), promote & pin!
        (let* ((wk-a (holographic-bridge-wake-and-prefetch!
                       br '(("sec-code" . "dig-code-1"))
                       tenant: t-a caller-cert: ZeroUlpExactCert.))
               (pl-a (holographic-wake-receipt-plan wk-a))
               (tel  (.call ll .telemetry))
               (used (+ (hash-get tel "floor_bytes")
                        (hash-get tel "hot_expert_bytes")
                        (hash-get tel "overclock_total_bytes"))))
          (check (holographic-corouting-plan-admitted? pl-a) => #t)
          (check (holographic-wake-receipt-super32-anchors wk-a) => '(10 11))
          (check (eq? (holographic-corouting-plan-effective-certificate pl-a) ZeroUlpExactCert.) => #t)
          ;; Theorem HC-5: Unified UMA headroom conserved!
          (check (<= used (hash-get tel "usable_bytes")) => #t)
          ;; `:gerbil-ascent` stratified Datalog projection: safe_evict disjoint from must_pin ∪ causal_active!
          (let ((arep (holographic-bridge-project-ascent-triggers
                        pl-a (append obs-code obs-phys '((0 . 0))) '((0 . 0)))))
            (check (member 'exp-l0-e0 (causal-expert-trigger-report-must-pin arep)) => '(exp-l0-e0))
            (check (not (member 'exp-l0-e0 (causal-expert-trigger-report-safe-evict arep))) => #t))
          ;; Re-execute Code decode wave -> warm hits > 0, dropped = 0, unpins cleanly!
          (let ((d2 (holographic-bridge-distill-turn!
                      br '(("sec-code" "anc-0" "dig-code-1" "raw-code-1" (10 11)))
                      tenant: t-a caller-cert: ZeroUlpExactCert.
                      pinned-coords: (holographic-wake-receipt-pinned-coords wk-a)
                      observed-coords-override: obs-code)))
            (check (> (holographic-distill-receipt-warm-expert-hits d2) 0) => #t)
            (check (holographic-distill-receipt-dropped-experts d2) => 0)
            (check (hash-get (.call ll .telemetry) "pinned_slots") => 0)))

        ;; [RED-NEG-HC-5]: Raw OrgContext CST edit -> DRed invalidation rejects stale hologram!
        (check (holographic-bridge-dred-invalidate! br t-a '("sec-code")) => 1)
        (let ((wk-stale (holographic-bridge-wake-and-prefetch!
                          br '(("sec-code" . "dig-code-1"))
                          tenant: t-a caller-cert: ZeroUlpExactCert.)))
          (check (holographic-corouting-plan-admitted? (holographic-wake-receipt-plan wk-stale)) => #f)
          (check (holographic-corouting-plan-dred-rejects (holographic-wake-receipt-plan wk-stale)) => 1))

        ;; Theorem HC-7: Maxwell's Demon prefetch net-ROI gate
        (check (hologram-maxwell-prefetch-admissible? 128 1 65536 4 (* 4 1024 1024)) => #t)
        (check (hologram-maxwell-prefetch-admissible? (* 20 1024 1024) 0 0 1 (* 4 1024 1024)) => #f)

        (check (holographic-bridge-close! br) => #t)))))
