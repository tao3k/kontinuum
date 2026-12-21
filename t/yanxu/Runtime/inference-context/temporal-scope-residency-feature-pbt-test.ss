;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for the Canonical Inference Context System Feature
;;; `(inference-context +temporal-scope-residency)`, CLOS-MOP Downward Dispatch,
;;; Shannon Entropy-Weighted Non-Uniform Per-Layer Quotas, Shrink-Before-Grow
;;; Zero-Overshoot Rebalancing, and Cross-Scope Intersection Adaptive DefaultCore.

(import :std/test
        (only-in :clan/poo/object .o .@ object?)
        (only-in :clan/poo/type validate element?)
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/std/lease/entropy-weighted-layer-quota
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/temporal-residency/types
        :tao3k/kontinuum/runtime/inference-context/features/temporal-residency/residency-projector
        :tao3k/kontinuum/runtime/inference-context/features/temporal-residency/objects
        :tao3k/kontinuum/runtime/inference-context/features/temporal-residency/interface
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/objects
        :tao3k/kontinuum/runtime/inference-context/system
        :tao3k/kontinuum/runtime/residency/epistemic-temporal-scope-expert-bridge)

(export temporal-scope-residency-feature-pbt-test)

(def +ics-feature-sample-org+
  (string-append
    "* TODO [#A] RootAlpha :core:alpha:\n"
    "  SCHEDULED: <2026-12-17 Thu 08:00>\n"
    "  DEADLINE: <2026-12-17 Thu 18:00>\n"
    "  :PROPERTIES:\n"
    "  :ID: scope-alpha\n"
    "  :END:\n"
    "  Alpha memory facts and kernel evidence.\n"
    "* TODO [#B] RootBeta :beta:\n"
    "  SCHEDULED: <2026-12-17 Thu 10:00>\n"
    "  DEADLINE: <2026-12-17 Thu 18:00>\n"
    "  :PROPERTIES:\n"
    "  :ID: scope-beta\n"
    "  :DEPENDS_ON: scope-alpha\n"
    "  :END:\n"
    "  Beta memory facts referencing [[id:scope-alpha][Alpha]].\n"
    "* TODO [#C] RootGamma :gamma:\n"
    "  SCHEDULED: <2026-12-17 Thu 10:00>\n"
    "  DEADLINE: <2026-12-17 Thu 18:00>\n"
    "  :PROPERTIES:\n"
    "  :ID: scope-gamma\n"
    "  :CONFLICTS_WITH: scope-beta\n"
    "  :END:\n"
    "  Gamma conflicting policy branch.\n"))

(def (%make-hist-s32 n pairs)
  (let ((v (make-s32vector n 0)))
    (for-each (lambda (p) (s32vector-set! v (car p) (cdr p))) pairs)
    v))

(def temporal-scope-residency-feature-pbt-test
  (test-suite "ICS +temporal-scope-residency MOP Feature & Entropy Layer Quotas"

    (test-case "ICS Feature registration, sealed Record contract & InferenceContextSystem wiring"
      (let* ((refined (EnableTemporalScopeResidency (.o)))
             (feat    (.@ InferenceContextSystem. temporal-scope-residency)))
        (check (element? TemporalScopeResidencyFeatureScopeType refined) => #t)
        (check (eq? (.@ feat feature-id) 'temporal-scope-residency) => #t)
        (check (eq? (.@ EpistemicTemporalScopeExpertBridge. ics-feature) feat) => #t)
        (check (object? (.@ Feature contract)) => #t)
        ;; Invalid policy overlay fails closed against sealed `EntropyLayerQuotaPolicyContract`.
        (check-exception
          (derive-entropy-weighted-layer-quota-policy (.o (max-layer-cap-ratio-q16 := 32768)))
          true)
        ;; Live `trace-slot-dependencies` audit confirms POO slots are read dynamically.
        (let ((deps (entropy-layer-quota-policy-slot-dependencies EntropyWeightedLayerQuotaPolicy.)))
          (check (> (length deps) 5) => #t))))

    (test-case "Shannon entropy ordering & CLOS-MOP polymorphic uniform vs heterogeneous cap allocation"
      (let* ((h-low  (%make-hist-s32 128 '((0 . 900) (1 . 80) (2 . 20))))
             (h-high (let ((v (make-s32vector 128 0)))
                       (do ((e 0 (fx+ e 1))) ((fx>= e 64) v) (s32vector-set! v e 16))))
             (e-low  (layer-quota-policy-shannon-entropy-q16 EntropyWeightedLayerQuotaPolicy. h-low))
             (e-high (layer-quota-policy-shannon-entropy-q16 EntropyWeightedLayerQuotaPolicy. h-high))
             (w-low  (layer-quota-policy-layer-weight EntropyWeightedLayerQuotaPolicy. h-low 0))
             (w-high (layer-quota-policy-layer-weight EntropyWeightedLayerQuotaPolicy. h-high 400)))
        (check (< e-low e-high) => #t)
        (check (< w-low w-high) => #t)
        ;; Base `PercentageQuotaEnvelopePolicy.` allocates uniform caps; refined
        ;; `EntropyWeightedLayerQuotaPolicy.` shifts slots from low-entropy to high-entropy layers
        ;; while strictly conserving exact global wired bytes!
        (let* ((weights (vector w-low w-low w-high w-high))
               (strides (vector 3200 3200 3200 3200))
               (budget  (* 4 26 3200))
               (u-caps  (layer-quota-policy-allocate-caps
                          PercentageQuotaEnvelopePolicy. weights strides budget 128 8))
               (e-caps  (layer-quota-policy-allocate-caps
                          EntropyWeightedLayerQuotaPolicy. weights strides budget 128 8)))
          (check u-caps => (vector 26 26 26 26))
          (check (<= (layer-quota-policy-wired-bytes EntropyWeightedLayerQuotaPolicy. e-caps strides)
                     budget) => #t)
          (check (< (vector-ref e-caps 0) (vector-ref e-caps 2)) => #t)
          (check (>= (vector-ref e-caps 0) 8) => #t)
          (check (<= (vector-ref e-caps 2) 128) => #t)
          ;; Index-order permutation invariance: reversing weights gives exact reversed caps!
          (let* ((rev-w    (vector w-high w-high w-low w-low))
                 (rev-caps (layer-quota-policy-allocate-caps
                             EntropyWeightedLayerQuotaPolicy. rev-w strides budget 128 8)))
            (check (vector-ref rev-caps 0) => (vector-ref e-caps 2))
            (check (vector-ref rev-caps 2) => (vector-ref e-caps 0)))
          ;; Shrink-before-grow midpoint strictly <= min(old, new) <= budget!
          (let* ((mid (layer-quota-policy-shrink-mid-caps EntropyWeightedLayerQuotaPolicy. u-caps e-caps))
                 (wb-mid (layer-quota-policy-wired-bytes EntropyWeightedLayerQuotaPolicy. mid strides))
                 (wb-old (layer-quota-policy-wired-bytes EntropyWeightedLayerQuotaPolicy. u-caps strides))
                 (wb-new (layer-quota-policy-wired-bytes EntropyWeightedLayerQuotaPolicy. e-caps strides)))
            (check (<= wb-mid wb-old) => #t)
            (check (<= wb-mid wb-new) => #t)
            (check (<= wb-mid budget) => #t))
          ;; Quiescence gate: reject unquiesced rebalance (`submit > comp`), admit quiesced.
          (check (layer-quota-policy-rebalance-admissible?
                   EntropyWeightedLayerQuotaPolicy. u-caps e-caps strides budget 5 4) => #f)
          (check (layer-quota-policy-rebalance-admissible?
                   EntropyWeightedLayerQuotaPolicy. u-caps e-caps strides budget 5 5) => #t))))

    (test-case "Randomized 50-trial heterogeneous global wired-byte & per-layer zero-bloat conservation"
      (let lp ((seed 1337) (trial 0))
        (when (fx< trial 50)
          (let* ((nl 8)
                 (ws (make-vector nl 1))
                 (st (make-vector nl 3200))
                 (s  seed))
            (do ((l 0 (fx+ l 1))) ((fx>= l nl))
              (set! s (fxmodulo (fx+ (fx* s 1103515245) 12345) 1048576))
              (vector-set! ws l (fx+ 100 (fxmodulo s 50000)))
              (vector-set! st l (if (fx= (fxmodulo l 2) 0) 3200 3584)))
            (let* ((bud (let sum ((l 0) (a 0))
                          (if (fx>= l nl) a (sum (fx+ l 1) (+ a (* 26 (vector-ref st l)))))))
                   (caps (layer-quota-policy-allocate-caps
                           EntropyWeightedLayerQuotaPolicy. ws st bud 128 8)))
              (check (vector? caps) => #t)
              (check (<= (layer-quota-policy-wired-bytes EntropyWeightedLayerQuotaPolicy. caps st) bud) => #t)
              (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                (let* ((cl (vector-ref caps l))
                       (dl (layer-quota-policy-default-cap EntropyWeightedLayerQuotaPolicy. cl)))
                  (check (and (fx>= cl 8) (fx<= cl 128)) => #t)
                  (check (fx<= dl cl) => #t))))
            (lp (fxmodulo (fx+ (fx* s 1664525) 1013904223) 1048576) (fx+ trial 1))))))

    (test-case "Unified single-source DefaultCore cap & Cross-Scope Intersection selection"
      (check (layer-quota-policy-default-cap PercentageQuotaEnvelopePolicy. 26) => 9)
      (check (layer-quota-policy-default-cap EntropyWeightedLayerQuotaPolicy. 26) => 9)
      (check (layer-quota-policy-default-cap EntropyWeightedLayerQuotaPolicy. 14) => 5)
      ;; Scope 1 has specialist e=99 (score 900) + universal e=7,11 (score 40,30);
      ;; Scope 2 has specialist e=88 (score 850) + universal e=7,11 (score 50,35);
      ;; Scope 3 has universal e=7 (score 25) + e=11 (score 20).
      ;; Cross-scope intersection MUST rank universal (7, 11) ahead of single-scope (99, 88)!
      (let* ((s1 (%make-hist-s32 128 '((99 . 900) (7 . 40) (11 . 30))))
             (s2 (%make-hist-s32 128 '((88 . 850) (7 . 50) (11 . 35))))
             (s3 (%make-hist-s32 128 '((7 . 25) (11 . 20))))
             (sel (layer-quota-policy-select-cross-scope-default-experts
                    EntropyWeightedLayerQuotaPolicy. (list s1 s2 s3) #f 2 128)))
        (check sel => '(7 11))))

    (test-case "ICS Feature MOP downward dispatch through thin residency bridge (zero duplication)"
      (let* ((doc (ics-extract-org-epistemic-graph +ics-feature-sample-org+ "pbt/ics-feature.org"))
             (idx (epistemic-build-org-graph-index (ics-org-sexpr-extracted-doc-epistemic-graph doc)))
             (ctx (make-epistemic-mvcc-query-ctx 202612171100 202612171100 0 "tenant-ics" 2))
             (bundle (ics-residency-project-bundle
                       EntropyWeightedResidencyProjector. idx ctx 1 16 #f '() #f)))
        (check (element? IcsScopeProjectionContract bundle) => #t)
        (check (= (length (.@ bundle descriptors)) 3) => #t)
        (check (pair? (.@ bundle depends-on-edges)) => #t)
        (check (pair? (.@ bundle conflict-edges)) => #t)
        (let-values (((deps cfls) (epistemic-extract-scope-causal-edges idx)))
          (check deps => (.@ bundle depends-on-edges))
          (check cfls => (.@ bundle conflict-edges)))))))
