;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Red-Blue PBT for `SG-5..SG-7`:
;;;   - `SG5-ATK-1..2`: Adaptive KV-Cache Self-Synthesizing POO Grammar two-hit ROI gate,
;;;     explicit-schema non-interference, strict `0-ULP` soft-shadow enforcement (`hard = #f`),
;;;     JSON fence stripping, prompt-prefix keying, and live bank lookup/stats.
;;;   - `SG5-ATK-3..5`: Multi-field speculative verification admission (`B <= 16`, non-recurrent)
;;;     and exact bounded KV rewind arithmetic.
;;;   - `SG5-ATK-6`: Zero-recompute verified open-span tail retention & rewind bounds.
;;;   - `SG-7`: Lightweight `FullRtWorkerFeatures. structured-ir-core` declarative feature
;;;     wiring with zero `thought-graph-*` research module coupling.

(import :std/test
        (only-in :clan/poo/object .@ .slot? object?)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-interface
                   (Feature StructuredIrCoreFeature))
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-feature-assembly)

(export shannon-adaptive-kv-grammar-and-multi-field-collapse-pbt-test)

(def shannon-adaptive-kv-grammar-and-multi-field-collapse-pbt-test
  (test-suite "SG-5..SG-7 Adaptive KV-Cache POO Grammar, Multi-Field Spec Collapse & Core Boundary"
    (test-case "SG5-ATK-1..2: Lean-bound KV synthesis ROI gate and strict soft-shadow 0-ULP law"
      ;; One-shot never synthesizes (`seen == 1` -> `#f`)
      (check (kv-synth-grammar-admissible? #f 1 64 96) => #f)
      ;; Explicit schema never overwritten by KV auto-synthesis
      (check (kv-synth-grammar-admissible? #t 4 64 96) => #f)
      ;; Two-hit amortized ROI admits synthesis on unschema'd repeated turns
      (check (kv-synth-grammar-admissible? #f 2 64 96) => #t)
      ;; Auto-synthesized grammars NEVER hard-force unschema'd user requests (`hard = #f`)
      (check (kv-synth-execution-hard-force? #t) => #f)
      (check (kv-synth-execution-hard-force? #f) => #t))

    (test-case "SG-5 live KV bank: JSON extraction, prompt-prefix keying, two-hit synthesis, and O(1) lookup"
      (reset-adaptive-kv-grammar-bank!)
      (let* ((reg (create-grammar-catalog-registry))
             ;; Two different prompts sharing the same KV system/instruction prefix (`10` shared tokens)
             (p1 '(2 101 202 303 404 505 606 707 808 909 1010 1111 1212 1313 1414 1515 7001 7002))
             (p2 '(2 101 202 303 404 505 606 707 808 909 1010 1111 1212 1313 1414 1515 8001 8002))
             (p3 '(2 101 202 303 404 505 606 707 808 909 1010 1111 1212 1313 1414 1515 9001 9002))
             (other '(2 999 998 997 996 995 994 993 992 991 990 989))
             (j1 "```json\n{\"service\":\"auth-gw\",\"status\":\"ok\",\"latency_ms\":12}\n```")
             (j2 "{\"service\":\"billing-db\",\"status\":\"ok\",\"latency_ms\":19}"))
        ;; Shared KV prefix produces identical bank key; unrelated prompt differs
        (check (string=? (adaptive-kv-prompt-prefix-key p1) (adaptive-kv-prompt-prefix-key p2)) => #t)
        (check (string=? (adaptive-kv-prompt-prefix-key p1) (adaptive-kv-prompt-prefix-key other)) => #f)
        ;; Plain prose is cleanly ignored
        (let-values (((c-prose s-prose) (adaptive-kv-extract-json-object-snippet "Just regular prose text.")))
          (check c-prose => #f)
          (check s-prose => #f))
        ;; Turn 1: observed once -> ROI blocks synthesis (`#f`), lookup still `#f`
        (let-values (((ok1 _k1 snap1) (adaptive-kv-grammar-observe-turn! p1 j1 #f reg: reg)))
          (check ok1 => #f)
          (check snap1 => #f)
          (check (adaptive-kv-grammar-lookup-for-prompt p2) => #f))
        ;; Turn 2: second observation with matching KV prefix & shape -> synthesizes soft-shadow grammar!
        (let-values (((ok2 _k2 snap2) (adaptive-kv-grammar-observe-turn! p2 j2 #f reg: reg)))
          (check ok2 => #t)
          (check (grammar-turn-snapshot? snap2) => #t))
        ;; Turn 3: O(1) lookup hits the synthesized grammar for matching KV prefix, misses unrelated prompt!
        (check (grammar-turn-snapshot? (adaptive-kv-grammar-lookup-for-prompt p3)) => #t)
        (check (adaptive-kv-grammar-lookup-for-prompt other) => #f)
        (let ((st (adaptive-kv-grammar-stats)))
          (check (fx>= (cdr (assq 'synthesized st)) 1) => #t)
          (check (fx>= (cdr (assq 'hits st)) 1) => #t))
        (reset-adaptive-kv-grammar-bank!)))

    (test-case "SG5-ATK-3..5: Multi-field speculative wave admission & exact KV rewind bounds"
      ;; Recurrent GDN models rejected
      (check (spec-multi-field-admissible? #t 12 3) => #f)
      ;; Over-16 batch rejected (coalesced BoundedKl wave-union ceiling)
      (check (spec-multi-field-admissible? #f 20 3) => #f)
      ;; Single field rejected (`F < 2`)
      (check (spec-multi-field-admissible? #f 8 1) => #f)
      ;; Valid non-recurrent multi-field wave admitted (`2 <= B <= 16`, `F >= 2`)
      (check (spec-multi-field-admissible? #f 16 3) => #t)
      ;; Exact rewind positions strictly in `[pos0, pos0 + B]`
      (check (spec-multi-field-rewind-pos 32 16 9 #t) => 42)
      (check (spec-multi-field-rewind-pos 32 16 9 #f) => 41)
      (check (spec-multi-field-rewind-pos 32 16 20 #t) => 48))

    (test-case "SG5-ATK-6: Open-span verified tail retention & rewind target bounds"
      (check (open-span-retained-prefix-len 6 5 5) => 5)
      (check (open-span-retained-prefix-len 3 8 5) => 3)
      (check (open-span-rewind-target-pos 32 4 1 5 48) => 43)
      (check (open-span-rewind-target-pos 32 4 1 20 48) => 48))

    (test-case "SG-7: Declarative FullRtWorkerFeatures. structured-ir-core feature boundary"
      (check (full-rt-feature-enabled? 'structured-ir-core) => #t)
      (let ((sir (.@ FullRtWorkerFeatures. structured-ir-core)))
        (check (object? sir) => #t)
        (check (.slot? sir 'pack-registry) => #t)
        (check (.slot? sir 'adaptive-kv-synthesizer) => #t)
        (check (.slot? sir 'create-streaming-ast-drafter) => #t)
        ;; Zero experimental thought-graph CXL/Byzantine baggage on core feature!
        (check (.slot? sir 'connect-cxl-capsule-ring-pair) => #f)
        (check (.slot? sir 'make-byzantine-capsule-node) => #f)))))
