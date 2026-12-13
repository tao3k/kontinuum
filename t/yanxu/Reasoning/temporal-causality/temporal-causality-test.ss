;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu qualification test for `Reasoning.temporal-causality` (directly backed
;;; by upstream `tao3k/agentic-ai-lab` bi-temporal cone & truth-maintenance).
(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/profile/objects
        "../../../../reasoning/temporal-causality/decision-head-core.ss"
        "../../../../reasoning/temporal-causality/store.ss"
        "../../../../reasoning/temporal-causality/think-risk-semiring.ss"
        "../../../../reasoning/temporal-causality/think-deduction.ss")
(export temporal-causality-test)

(def temporal-causality-test
  (test-suite "Reasoning.temporal-causality bi-temporal fact store, cone receipt and TMS closure"
    (test-case "bi-temporal cone stays clean on unrelated key and turns dirty on late knowledge_time retraction"
      (let ((fs (make-live-fact-store)))
        (fact-store-upsert! fs "101" #t #f #f 10 5)
        (fact-store-upsert! fs "999" #f #f #f 10 6)
        (check (fact-store-cone-dirty? fs '(101 102) 10 5 10 6) => #f)
        (fact-store-upsert! fs "102" #f #f #f 10 7)
        (check (fact-store-cone-dirty? fs '(101 102) 10 5 10 7) => #t)
        (fact-store-reset! fs #t)
        (check (fact-store-cone-dirty? fs '(101 102) 10 5 10 7) => #f)))

    (test-case "clock-domain mismatch & non-observed modality fail closed with SHA-256 cone receipt"
      (let* ((fs (make-live-fact-store))
             (sa (make-live-temporal-axes "sealed-1" 10 5 "valid-clock" "knowledge-clock" 'observed 'observed))
             (qa-ok (make-live-temporal-axes "query-ok" 10 5 "valid-clock" "knowledge-clock" 'observed 'observed))
             (qa-diff-dom (make-live-temporal-axes "query-dom" 10 5 "broker-clock" "knowledge-clock" 'observed 'observed))
             (qa-decl (make-live-temporal-axes "query-decl" 10 5 "valid-clock" "knowledge-clock" 'declared 'observed)))
        (fact-store-upsert! fs "F1" #t #f #f 10 5)
        (let ((r-ok (fact-store-assess-bitemporal-cone fs "rcpt-ok" '("F1") sa qa-ok)))
          (check (hash-get r-ok "kind") => "agentic-ai-lab.temporal-causality.bitemporal-cone-receipt")
          (check (hash-get r-ok "cone_dirty") => #f)
          (check (hash-get r-ok "incomparable_or_unknown") => #f)
          (check (string-prefix? "sha256:" (hash-get r-ok "semantic_digest")) => #t))
        ;; Distinct clock domain -> fail closed
        (let ((r-dom (fact-store-assess-bitemporal-cone fs "rcpt-dom" '("F1") sa qa-diff-dom)))
          (check (hash-get r-dom "cone_dirty") => #t)
          (check (hash-get r-dom "incomparable_or_unknown") => #t))
        ;; Non-observed modality -> fail closed
        (let ((r-decl (fact-store-assess-bitemporal-cone fs "rcpt-decl" '("F1") sa qa-decl)))
          (check (hash-get r-decl "cone_dirty") => #t)
          (check (hash-get r-decl "incomparable_or_unknown") => #t))))

    (test-case "upstream truth-maintenance transitive closure propagates retraction & supersession"
      (let ((fs (make-live-fact-store)))
        (fact-store-upsert! fs "F-BASE" #t #f #f 10 5)
        (fact-store-upsert! fs "F-DERIVED" #t #f #f 10 5 #f #f #f #f #f '("F-BASE"))
        (fact-store-upsert! fs "F-CONCL" #t #f #f 10 5 #f #f #f #f #f '("F-DERIVED"))
        (check (fact-store-reverse-dependency-closure fs '("F-BASE")) => '("F-CONCL" "F-DERIVED"))
        (let* ((res (fact-store-upsert! fs "F-BASE" #f #f #f 10 6))
               (plan (hash-get res "invalidation_plan"))
               (retracted (fact-store-retracted-ids fs)))
          (check (hash-get plan "kind") => "agentic-ai-lab.temporal-causality.invalidation-plan")
          (check (string-prefix? "sha256:" (hash-get plan "index_digest")) => #t)
          (check (hash-get plan "affected_conclusion_identities") => '("F-CONCL" "F-DERIVED"))
          (check (and (member "F-BASE" retracted)
                      (member "F-DERIVED" retracted)
                      (member "F-CONCL" retracted) #t) => #t)
          ;; Evidence depending ONLY on F-CONCL is now bi-temporally dirty!
          (check (fact-store-cone-dirty? fs '("F-CONCL") 10 5 10 6) => #t))))

    (test-case "M19 post-close </think> de-echo filter suppresses duplicate close tags cleanly"
      (reset-ascent-think-deduction-metrics!)
      ;; While still inside `<think>` (`think-closed? = #f`), closing tag is NOT an echo!
      (check (ascent-think-post-close-echo-token? #f 248069 248069 "</think>") => #f)
      ;; Once closed (`think-closed? = #t`), both token-id and literal tag echoes are suppressed!
      (check (ascent-think-post-close-echo-token? #t 248069 248069 "</think>") => #t)
      (check (ascent-think-post-close-echo-token? #t 999 248069 " </think>\n") => #t)
      (check (ascent-think-post-close-echo-token? #t 42 248069 "Node B") => #f)
      (check (ascent-think-sanitize-post-close-answer "</think>\nNode B is primary.</think>")
             => "Node B is primary."))

    (test-case "ModelProfile and DecisionHeadProfile compose via POO with zero hardcoded model dims"
      (check (.@ ModelProfile. decision-head-profile) => #f)
      (check (.@ DecisionHeadProfile. input-dim) => #f)
      (check (.@ DecisionHeadProfile. set-layers) => #f)
      (let* ((dhp (derive-decision-head-profile
                    DecisionHeadProfile.
                    '((head-profile-id . custom-32b-head)
                      (input-dim . 5120)
                      (set-dim . 1024)
                      (set-layers . 4)
                      (set-heads . 16)
                      (ffn-dim . 4096))))
             (mp  (derive-model-profile
                    ModelProfile.
                    (list (cons 'profile-id 'custom-32b-decision)
                          (cons 'decision-head-profile dhp)))))
        (check (.@ dhp head-profile-id) => 'custom-32b-head)
        (check (.@ dhp set-layers) => 4)
        (check (.@ (.@ mp decision-head-profile) input-dim) => 5120)))

    (test-case "M24+M25 multi-kind DecisionHeadProfile prototypes and canonical decision-head mode"
      (check (.@ LinearProbeDecisionHeadProfile. head-kind) => 'linear-probe)
      (check (.@ MlpVerifierDecisionHeadProfile. head-kind) => 'mlp-verifier)
      (let ((mlp (derive-decision-head-profile
                   MlpVerifierDecisionHeadProfile.
                   '((head-profile-id . verifier-silu)
                     (input-dim . 2560)
                     (ffn-dim . 512)
                     (activation . silu)))))
        (check (.@ mlp head-kind) => 'mlp-verifier)
        (check (.@ mlp activation) => 'silu)
        (check (.@ mlp ffn-dim) => 512))
      (check (ascent-certified-projection-mode? 'decision-head) => #t)
      (check (ascent-certified-projection-mode? 'decision-head-sidecar) => #f))

    (test-case "M31 multi-model directory profile discovery (OpenJEV-4B vs Qwen4-35B-A3B vs Gemma-4-26B-A4B)"
      (let* ((cache-root "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models")
             (openjev-dir (string-append cache-root "/openjev-4b"))
             (qwen4-dir   (string-append cache-root "/Qwen4-35B-A3B"))
             (gemma4-dir  (string-append cache-root "/Gemma-4-26B-A4B")))
        ;; When local model dirs exist, verify dynamic profile resolution with zero hardcoded dims
        (when (file-exists? openjev-dir)
          (check (string? (decision-head-discover openjev-dir)) => #t)
          (let ((prof (resolve-decision-head-profile-from-dir openjev-dir)))
            (check (.@ prof head-kind) => 'option-set-interactor-bilinear)
            (check (and (fixnum? (.@ prof set-dim)) (> (.@ prof set-dim) 0)) => #t)
            (check (and (fixnum? (.@ prof set-layers)) (> (.@ prof set-layers) 0)) => #t)))
        (when (file-exists? qwen4-dir)
          (check (decision-head-discover qwen4-dir) => #f))
        (when (file-exists? gemma4-dir)
          (check (decision-head-discover gemma4-dir) => #f))))

    (test-case "RFC-0004 Axiom III+: 60-bit unboxed Conformal Risk Semiring, Open-World CompletenessWitness & Culprit cut-pos"
      ;; 1. 60-bit provenance tuple fits strictly inside unboxed 64-bit Gambit fixnum (`< 2^60`)
      (let ((w (ascent-pack-provenance-60 4095 65535 +ascent-risk-top32+)))
        (check (fixnum? w) => #t)
        (check (< w +ascent-gambit-fixnum-ceiling60+) => #t)
        (check (ascent-provenance-epoch w) => 4095)
        (check (ascent-provenance-cut-pos w) => 65535)
        (check (ascent-provenance-risk-milli w) => +ascent-risk-top32+))
      ;; 2. Mahalanobis OOD (`420 > 300`) fails closed to `+ascent-risk-top32+`
      (check (ascent-conformal-lcb-risk-milli 0.99 0.01 420 300) => +ascent-risk-top32+)
      ;; 3. 20-hop Min-Margin Mirage (`20 * 73 = 1460 > 105`) is rejected by tropical union risk!
      (let* ((r-step (ascent-conformal-lcb-risk-milli 0.95 0.02 120 300))
             (p20    (let lp ((i 0) (acc '()))
                       (if (= i 20) acc
                           (lp (+ i 1)
                               (cons (list (string->symbol (string-append "G" (number->string i)))
                                           'solved 'ok
                                           (ascent-pack-provenance-60 2 (+ 100 (* i 10)) r-step))
                                     acc)))))
             (g20    (map (lambda (x) (list (car x) (cadr x) (caddr x))) p20))
             (rep20  (ascent-evaluate-conformal-semiring '() p20 '() '() g20 lineage-epoch: 2)))
        (check (> (ascent-conformal-report-total-risk-milli rep20) +ascent-tau-cert-default-milli+) => #t)
        (check (ascent-conformal-report-admitted? rep20) => #f))
      ;; 4. Open-World Stratified Negation blocks uncertified `!conflict` when `completeness-witness? = #f`
      (let* ((f-clean (list 'nodeA 'safe 'yes (ascent-pack-provenance-60 3 64 20)))
             (rep-ow  (ascent-evaluate-conformal-semiring
                        '() (list f-clean) '() '((safe poisoned)) '((nodeA safe yes))
                        lineage-epoch: 3 completeness-witness?: #f omit-risk-milli: 280))
             (rep-cw  (ascent-evaluate-conformal-semiring
                        '() (list f-clean) '() '((safe poisoned)) '((nodeA safe yes))
                        lineage-epoch: 3 completeness-witness?: #t omit-risk-milli: 280)))
        (check (ascent-conformal-report-admitted? rep-ow) => #f)
        (check (ascent-conformal-report-admitted? rep-cw) => #t)
        (check (ascent-conformal-report-total-risk-milli rep-cw) => 20))
      ;; 5. Defect M6 stale-epoch drop + Maximal-Risk `UNSAT` Culprit `cut-pos` (`argmax r_j^LCB`)
      (let* ((f-stale (list 'x 'zero 'true  (ascent-pack-provenance-60 4 32 950)))
             (f-low   (list 'x 'nonzero 'true (ascent-pack-provenance-60 5 80 15)))
             (f-high  (list 'x 'zero 'true  (ascent-pack-provenance-60 5 312 640)))
             (rep-u   (ascent-evaluate-conformal-semiring
                        '() (list f-stale f-low f-high) '() '((zero nonzero)) '((x nonzero true))
                        lineage-epoch: 5)))
        (check (ascent-conformal-report-stale-epoch-dropped rep-u) => 1)
        (check (ascent-conformal-report-unsat? rep-u) => #t)
        (check (ascent-conformal-report-culprit-cut-pos rep-u) => 312)
        (check (ascent-conformal-report-culprit-risk-milli rep-u) => 640)))))
