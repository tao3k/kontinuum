;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Red-Blue PBT for `SG-8`:
;;;   `SG8-ATK-1`..`SG8-ATK-6`, live prefix-invariant soft-shadow KV grammar synthesis
;;;   (suffix-driven fields stay open, prefix-invariant scalars become 0-ULP soft-shadow const),
;;;   and declarative POO feature export contracts.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-feature-assembly
        :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-collapse)

(export shannon-grouped-shortlist-and-continuous-open-span-pbt-test)

(def shannon-grouped-shortlist-and-continuous-open-span-pbt-test
  (test-suite "SG-8: Grouped-Shortlist Fusion, Continuous Open-Span Sync & Prefix-Invariant KV Synthesis"

    (test-case "SG8-ATK-1 & SG8-ATK-2: capability-derived fused batch cap (In-RAM vs Over-RAM)"
      ;; In-RAM Grouped-GEMM eliminates artificial B=16 split on 18-token forced skeletons
      (check (grouped-shortlist-fused-batch-cap #t 64 64 16) => 64)
      (check (grouped-shortlist-fused-batch-cap #t 32 64 16) => 32)
      ;; Never exceeds decode lean scratch cap
      (check (grouped-shortlist-fused-batch-cap #t 128 64 16) => 64)
      ;; Over-RAM strictly stays <= coal-cap
      (check (grouped-shortlist-fused-batch-cap #f 64 64 16) => 16)
      (check (grouped-shortlist-fused-batch-cap #f 64 12 16) => 12)
      ;; Two-regime phase law: F <= 2 stays in coal-ind (16) to avoid Grouped-GEMM dead zone;
      ;; F >= 3 unlocks Grouped-GEMM 1-CB (64) on In-RAM while Over-RAM stays 16!
      (check (grouped-shortlist-field-regime-cap #t 1 3 64 64 16) => 16)
      (check (grouped-shortlist-field-regime-cap #t 2 3 64 64 16) => 16)
      (check (grouped-shortlist-field-regime-cap #t 3 3 64 64 16) => 64)
      (check (grouped-shortlist-field-regime-cap #f 3 3 64 64 16) => 16))

    (test-case "SG8-ATK-3: multi-field grouped wave admissibility & counterexamples"
      ;; Valid non-recurrent multi-field grouped shortlist waves
      (check (multi-field-grouped-wave-admissible? #f 24 3 64 6 15) => #t)
      (check (multi-field-grouped-wave-admissible? #f 60 6 64 15 15) => #t)
      ;; Reject recurrent models, single-field F=1, batch > max-batch, and shortlist U > 15
      (check (multi-field-grouped-wave-admissible? #t 24 3 64 6 15) => #f)
      (check (multi-field-grouped-wave-admissible? #f 24 1 64 4 15) => #f)
      (check (multi-field-grouped-wave-admissible? #f 24 3 16 4 15) => #f)
      (check (multi-field-grouped-wave-admissible? #f 24 3 64 16 15) => #f))

    (test-case "SG8-ATK-4: eager continuous open-span DFlash sync & opening-quote retention"
      ;; Eager sync right after +7 pass (`gap = 7 <= last_tap = 7`) -> needed = #t (zero rebase!)
      (check (open-span-dflash-continuity-sync-needed? #t 39 32 7) => #t)
      ;; Deferred sync across two passes (`gap = 13 > last_tap = 6`) -> violates continuity!
      (check (open-span-dflash-continuity-sync-needed? #t 45 32 6) => #f)
      ;; Already synced (`kv == df_abs_end`) -> no redundant work
      (check (open-span-dflash-continuity-sync-needed? #t 39 39 7) => #f)
      ;; Opening quote matched in verified tail eliminates re-prefill
      (check (open-span-opening-quote-retained? 8 5 1 6) => #t)
      (check (open-span-opening-quote-retained? 8 5 1 5) => #f))

    (test-case "SG8-ATK-5 & SG8-ATK-6: prefix-invariant scalar const & soft-shadow bypass safety"
      ;; Prefix-invariant scalar (`swapout_delta: 0`, `verification_status: "verified"`) in soft-shadow
      (check (kv-synth-prefix-invariant-field-admissible? #t #t #f #f #f) => #t)
      ;; Suffix-driven field (`stratum=inram_strided` in T1 & T2 suffixes) MUST NOT become const!
      (check (kv-synth-prefix-invariant-field-admissible? #t #t #t #t #f) => #f)
      (check (kv-synth-prefix-invariant-field-admissible? #t #t #t #f #f) => #f)
      ;; Hard-forcing inferred const or bypass MUST be rejected (`0-ULP` protection!)
      (check (kv-synth-prefix-invariant-field-admissible? #t #t #f #f #t) => #f)
      (check (soft-shadow-bypass-dflash-admissible? #t #f 6 6) => #t)
      (check (soft-shadow-bypass-dflash-admissible? #t #f 5 6) => #f)
      (check (soft-shadow-bypass-dflash-admissible? #t #t 12 6) => #f))

    (test-case "Live SG-8d prefix-invariant KV grammar synthesis keeps suffix fields open & collapses constants"
      (reset-adaptive-kv-grammar-bank!)
      (let* ((reg  (create-grammar-catalog-registry))
             (p1   '(101 102 103 104 105 106 107 108 109 110 111 112 113 114 115 116 201 202))
             (p2   '(101 102 103 104 105 106 107 108 109 110 111 112 113 114 115 116 301 302))
             (p3   '(101 102 103 104 105 106 107 108 109 110 111 112 113 114 115 116 401 402))
             (j1   "{\"service_name\":\"auth-gateway\",\"residency_stratum\":\"inram_strided\",\"swapout_delta\":0,\"verification_status\":\"verified\",\"summary_note\":\"healthy\"}")
             (j2   "{\"service_name\":\"billing-ledger\",\"residency_stratum\":\"inram_strided\",\"swapout_delta\":0,\"verification_status\":\"verified\",\"summary_note\":\"stable\"}")
             (sfx1 "auth-gateway, stratum=inram_strided, note=healthy")
             (sfx2 "billing-ledger, stratum=inram_strided, note=stable"))
        ;; Turn 1: zero synthesis
        (let-values (((ok1 _k1 s1) (adaptive-kv-grammar-observe-turn! p1 j1 #f sfx1 reg: reg)))
          (check ok1 => #f)
          (check s1 => #f))
        ;; Turn 2: synthesizes soft-shadow grammar with `swapout_delta:0` & `verification_status:"verified"`
        ;; as prefix-invariant consts, while keeping `residency_stratum` open because it was in `sfx1/sfx2`!
        (let-values (((ok2 _k2 s2) (adaptive-kv-grammar-observe-turn! p2 j2 #f sfx2 reg: reg)))
          (check ok2 => #t)
          (check (grammar-turn-snapshot? s2) => #t)
          (let* ((hit (adaptive-kv-grammar-lookup-for-prompt p3))
                 (bpe (make-closure-bpe-codec-iface
                        (lambda (s) (map char->integer (string->list s)))
                        (lambda (ts) (list->string (map integer->char ts))))))
            (check (grammar-turn-snapshot? hit) => #t)
            ;; Verify Turn 3 with DIFFERENT `residency_stratum="elastic_vmm"` is ACCEPTED by the synthesized grammar!
            (let-values (((_if raw) (make-lr-structural-oracle-iface hit bpe)))
              (check (lr-structural-oracle-advance-lexeme!
                       raw
                       "{\"service_name\":\"search-index\",\"residency_stratum\":\"elastic_vmm\",\"swapout_delta\":0,\"verification_status\":\"verified\",\"summary_note\":\"optimal\"}")
                     => #t)
              (check (lr-structural-oracle-accepted? raw) => #t)))))
      ;; Also verify exact `lcp(p1, p2)` diff when shared prompt template itself contains the invariant values!
      (reset-adaptive-kv-grammar-bank!)
      (let* ((reg    (create-grammar-catalog-registry))
             (shared (map char->integer (string->list "Template {\"swapout_delta\":0,\"verification_status\":\"verified\"} Component: ")))
             (p1     (append shared (map char->integer (string->list "alpha, stratum=inram_strided"))))
             (p2     (append shared (map char->integer (string->list "beta, stratum=inram_strided"))))
             (p3     (append shared (map char->integer (string->list "gamma, stratum=elastic_vmm"))))
             (dec-fn (lambda (ts) (list->string (map integer->char ts))))
             (j1     "{\"service_name\":\"alpha\",\"residency_stratum\":\"inram_strided\",\"swapout_delta\":0,\"verification_status\":\"verified\"}")
             (j2     "{\"service_name\":\"beta\",\"residency_stratum\":\"inram_strided\",\"swapout_delta\":0,\"verification_status\":\"verified\"}"))
        (let-values (((ok1 _k1 _s1) (adaptive-kv-grammar-observe-turn! p1 j1 #f #f dec-fn reg: reg)))
          (check ok1 => #f))
        (let-values (((ok2 _k2 s2) (adaptive-kv-grammar-observe-turn! p2 j2 #f #f dec-fn reg: reg)))
          (check ok2 => #t)
          (let* ((hit (adaptive-kv-grammar-lookup-for-prompt p3))
                 (bpe (make-closure-bpe-codec-iface (lambda (s) (map char->integer (string->list s))) dec-fn)))
            (let-values (((_if raw) (make-lr-structural-oracle-iface hit bpe)))
              ;; `residency_stratum` varies to `elastic_vmm` -> accepted; invariant tail is forced const!
              (check (lr-structural-oracle-advance-lexeme!
                       raw "{\"service_name\":\"gamma\",\"residency_stratum\":\"elastic_vmm\",\"swapout_delta\":0,\"verification_status\":\"verified\"}")
                     => #t)
              (check (lr-structural-oracle-accepted? raw) => #t)
              ;; Check forced chain AFTER `"residency_stratum":"elastic_vmm"` includes `,"swapout_delta":0,"verification_status":"verified"}`!
              (let-values (((_if2 raw2) (make-lr-structural-oracle-iface hit bpe)))
                (check (lr-structural-oracle-advance-lexeme! raw2 "{\"service_name\":\"gamma\",\"residency_stratum\":\"elastic_vmm\"") => #t)
                (let* ((buf    (make-s32vector 64 0))
                       ;; Hard-forcing firewall: `'r1-soft-shadow` MUST return `0` on hard `probe-forced-span!`
                       (k-hard (StructuralGrammarOracleIface-probe-forced-span! _if2 34 buf 64))
                       ;; Soft-shadow 0-ULP speculative probe MUST yield the full invariant tail (`>= 30` chars)!
                       (k-soft (lr-structural-oracle-probe-soft-forced-span! raw2 buf 64)))
                  (check k-hard => 0)
                  (check (fx>= k-soft 30) => #t))))))))

    (test-case "Declarative POO Feature Boundary Exports (`SG-8`)"
      (let ((sir (.@ FullRtWorkerFeatures. structured-ir-core))
            (ndc (.@ FullRtWorkerFeatures. idwr-nodecode-collapse)))
        (check (procedure? (.@ sir grouped-shortlist-fused-batch-cap)) => #t)
        (check (procedure? (.@ sir multi-field-grouped-wave-admissible?)) => #t)
        (check (procedure? (.@ sir open-span-dflash-continuity-sync-needed?)) => #t)
        (check (procedure? (.@ sir kv-synth-prefix-invariant-field-admissible?)) => #t)
        (check (procedure? (.@ sir soft-shadow-bypass-dflash-admissible?)) => #t)
        (check (procedure? (.@ ndc prewarm-shortlist-tapes!)) => #t)))))
