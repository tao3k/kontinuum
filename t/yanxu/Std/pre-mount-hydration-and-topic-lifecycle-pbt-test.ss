;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Test (`ND-12a..12d`):
;;; Pre-Mount Zero-Eviction Cold Hydration & Departed-Cut Reclamation,
;;; Free-Topic Live Chat Worker Automatic Expand/Remove, Universal Base-Core
;;; Calibration & Online Cross-Topic Stable-Core Promotion, and Prefix-Pre-Advanced
;;; `M >= 3` Closed-Set Multi-Hole Coalescing
;;; (`t/yanxu/Std/pre-mount-hydration-and-topic-lifecycle-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .o .mix)
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/pre-mount-hydration-and-topic-lifecycle)

(export pre-mount-hydration-and-topic-lifecycle-pbt-test)

(def pre-mount-hydration-and-topic-lifecycle-pbt-test
  (test-suite "ND-12a..12d Pre-Mount Hydration, Free-Topic Lifecycle & Preadvance Coalescing PBT"

    (test-case "ND-12a: Pre-mount hydration & departed-cut reclamation strictly protect UMA cap and Base-Core"
      ;; Positive: clean admitted incoming cut fits in FREE dynamic slots `[11 .. 28]`.
      (check (nd12-pre-mount-hydrate-admissible? #t #f #t #t #t #f 0 11 29 11 12) => #t)
      ;; RED-NEG-ND12-1: stale cut (`stale-in-cut = 1`) fails closed.
      (check (nd12-pre-mount-hydrate-admissible? #t #f #t #t #t #f 1 11 29 11 4) => #f)
      ;; RED-NEG-ND12-2: UMA overflow (`26 + 4 > 29`) fails closed.
      (check (nd12-pre-mount-hydrate-admissible? #t #f #t #t #t #f 0 11 29 26 4) => #f)
      ;; Same mounted cut is a no-op (rejected).
      (check (nd12-pre-mount-hydrate-admissible? #t #t #t #t #t #f 0 11 29 11 4) => #f)
      ;; Departed-cut reclaim positive: dynamic slot `15 >= 11`, not in incoming cut, not inflight.
      (check (nd12-departed-cut-reclaim-admissible? 15 11 29 4 101 202 #f #f) => #t)
      ;; RED-NEG-ND12-3: Base-Core slot `10 < 11` strictly protected.
      (check (nd12-departed-cut-reclaim-admissible? 10 11 29 4 101 202 #f #f) => #f)
      ;; RED-NEG-ND12-4: Incoming-cut expert & inflight slot strictly protected.
      (check (nd12-departed-cut-reclaim-admissible? 15 11 29 4 101 202 #t #f) => #f)
      (check (nd12-departed-cut-reclaim-admissible? 15 11 29 4 101 202 #f #t) => #f))

    (test-case "ND-12b: Deterministic zero-LLM prompt topic signatures, Jaccard & fenced Expand/Remove"
      (let* ((p-phy1 "\x01;user\x02;Explain quantum entanglement decoherence in superconducting qubits.")
             (p-phy2 "\x01;user\x02;How does superconducting qubit decoherence limit quantum circuits?")
             (p-cook "\x01;user\x02;Give a classic French sourdough croissant lamination recipe with butter.")
             (s-phy1 (nd12-extract-prompt-signature-hashes p-phy1))
             (s-phy2 (nd12-extract-prompt-signature-hashes p-phy2))
             (s-cook (nd12-extract-prompt-signature-hashes p-cook))
             (h-phy1 (nd12-signature-primary-topic-hash s-phy1))
             (h-cook (nd12-signature-primary-topic-hash s-cook))
             (j-same (nd12-signature-jaccard-q16 s-phy1 s-phy1))
             (j-near (nd12-signature-jaccard-q16 s-phy1 s-phy2))
             (j-diff (nd12-signature-jaccard-q16 s-phy1 s-cook)))
        (check (fx= j-same +nd12-q16-one+) => #t)
        (check (fx>= j-near +nd12-default-neighbor-thresh-q16+) => #t)
        (check (fx< j-diff +nd12-default-shift-thresh-q16+) => #t)
        (check (not (= h-phy1 0)) => #t)
        (check (not (= h-phy1 h-cook)) => #t)
        ;; Topic shift triggers `:gerbil-ascent` Remove on disjoint prompt!
        (check (nd12-topic-shift-remove-admissible? h-phy1 h-cook 0 j-diff +nd12-default-shift-thresh-q16+ #t #t) => #t)
        ;; RED-NEG-ND12-6: Identical topic never triggers Remove.
        (check (nd12-topic-shift-remove-admissible? h-phy1 h-phy1 0 0 +nd12-default-shift-thresh-q16+ #t #t) => #f)
        ;; Positive same-tenant/slot/epoch neighbor recall Expand.
        (check (nd12-topic-recall-expand-admissible? 42 42 1 1 1 1 j-near +nd12-default-neighbor-thresh-q16+ #f 11 29 15) => #t)
        ;; RED-NEG-ND12-5: Cross-tenant or cross-slot recall fails closed!
        (check (nd12-topic-recall-expand-admissible? 10 20 1 1 1 1 +nd12-q16-one+ +nd12-default-neighbor-thresh-q16+ #t 11 29 15) => #f)
        (check (nd12-topic-recall-expand-admissible? 10 10 1 2 1 1 +nd12-q16-one+ +nd12-default-neighbor-thresh-q16+ #t 11 29 15) => #f)))

    (test-case "ND-12c: Universal calibration advise accounting, POO config & online Base-Core promotion"
      (check (nd12-calibration-advise-exact? 30 11 660) => #t)
      (check (nd12-calibration-advise-exact? 30 11 0) => #f)
      ;; Positive promotion into non-floor Base-Core slot `7 in [4 .. 10]`, quiescent.
      (check (nd12-base-core-promotion-admissible? 4 3 7 4 11 29 48 12 5 6 4 6 #t #t) => #t)
      ;; RED-NEG-ND12-7: Immutable floor slot `2 < 4`, inflight slot, or weak stability rejected.
      (check (nd12-base-core-promotion-admissible? 4 3 2 4 11 29 48 12 5 6 4 6 #t #t) => #f)
      (check (nd12-base-core-promotion-admissible? 4 3 7 4 11 29 48 12 7 6 4 6 #t #t) => #f)
      (check (nd12-base-core-promotion-admissible? 4 3 7 4 11 29 12 12 5 6 4 6 #t #t) => #f)
      (check (nd12-base-core-promotion-admissible? 2 3 7 4 11 29 48 12 5 6 4 6 #t #t) => #f)
      ;; POO overlay resolution clamps cleanly via `.mix`, and self-passing `TopicLifecyclePolicy.` avoids duplicate C4 parents.
      (let* ((base-cfg (nd12-resolve-lifecycle-config TopicLifecyclePolicy.))
             (ov  (.mix (.o topic-shift-jaccard-q16: 20000 base-core-promo-min-scopes: 0)
                        TopicLifecyclePolicy.))
             (cfg (nd12-resolve-lifecycle-config ov)))
        (check (nd12-lifecycle-config-topic-shift-jaccard-q16 base-cfg) => +nd12-default-shift-thresh-q16+)
        (check (nd12-lifecycle-config-topic-shift-jaccard-q16 cfg) => 20000)
        (check (nd12-lifecycle-config-base-core-promo-min-scopes cfg) => 1)))

    (test-case "ND-12d: Prefix-pre-advanced M >= 3 closed-set coalescing preserves u64 mask & saves waves"
      ;; Positive: `M = 4`, `p-len = 16`, `sum-suf = 56` -> `72 > 64`, `1 + 56 = 57 <= 64`, saves 2 waves!
      (check (nd12-prefix-preadvance-coalesce-admissible? 4 16 56 8 512 4096 0 #f #f) => #t)
      (check (nd12-prefix-preadvance-waves-saved 4) => 2)
      ;; RED-NEG-ND12-8: `M = 2` (no wave savings) or `1 + 64 = 65 > 64` (u64 mask overflow) rejected!
      (check (nd12-prefix-preadvance-coalesce-admissible? 2 16 56 8 512 4096 0 #f #f) => #f)
      (check (nd12-prefix-preadvance-coalesce-admissible? 3 16 64 8 512 4096 0 #f #f) => #f)
      ;; Stale cut, recurrent GDN, or PLE strictly rejected.
      (check (nd12-prefix-preadvance-coalesce-admissible? 4 16 56 8 512 4096 1 #f #f) => #f)
      (check (nd12-prefix-preadvance-coalesce-admissible? 4 16 56 8 512 4096 0 #t #f) => #f)
      (check (nd12-prefix-preadvance-coalesce-admissible? 4 16 56 8 512 4096 0 #f #t) => #f))))
