;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for `reasoning/evidence/semantic-speech-act-router.ss`:
;;;   1. 5 domain-agnostic SemanticSpeechActProto prototypes & ledger-symbol mapping.
;;;   2. `semantic-enforce-fail-closed-gate` exact margin=1500 boundary & endorsement fence.
;;;   3. `semantic-route-speech-act-live!` probability->bp clamping, runner-up margin, fail-closed.
;;;   4. `semantic-judge-entailment-live!` S2 paired-swap debiasing & position-bias rejection.
;;;   5. `semantic-open-ledger` pair & hash deltas, trimming, version supersession chain.
;;;   6. `semantic-build-certified-frame!` hypothetical, endorsed, batch-supersede, and unendorsed audit.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/reasoning/temporal-causality/context-ledger
        :tao3k/kontinuum/reasoning/evidence/semantic-speech-act-router)

(export semantic-speech-act-router-pure-pbt-test)

;; Pure deterministic test scorer registered via capability interface (no GPU/FFI).
;; `head` carries a thunk `(lambda (opts) (values win-idx probs))`.
(def (%install-pure-scorer!)
  (register-semantic-decision-head-scorer!
    (lambda (head _sess _state _quest opts _pc _mt _temp)
      (let-values (((wi probs) (head opts)))
        (values wi probs probs 0.25 0.50)))))

(def semantic-speech-act-router-pure-pbt-test
  (test-suite "semantic-speech-act-router-pure-pbt-test"
    (test-case "prototypes, ledger symbol mapping, and sealed POO contract"
      (let ((protos (semantic-speech-act-prototypes)))
        (check (length protos) => 5)
        (check (.@ (car protos) mutates-active?) => #t)
        (check (let lp ((xs (cdr protos)))
                 (or (null? xs)
                     (and (not (.@ (car xs) mutates-active?)) (lp (cdr xs)))))
               => #t)
        (check (element? SemanticSpeechActRouterContract SemanticRouterEngine.) => #t)
        (check (semantic-speech-act->ledger-symbol 'binding-state-update 0) => 'assertion)
        (check (semantic-speech-act->ledger-symbol 'binding-state-update 2) => 'valid-supersede)
        (check (semantic-speech-act->ledger-symbol 'ephemeral-what-if-hypothesis 0) => 'hypothetical-fork)
        (check (semantic-speech-act->ledger-symbol 'retrospective-conflict-challenge 0) => 'gaslight-conflict)
        (check (semantic-speech-act->ledger-symbol 'read-only-status-audit 0) => 'read-audit)
        (check (semantic-speech-act->ledger-symbol 'orthogonal-unrelated-turn 0) => 'noise)
        (check (semantic-speech-act->ledger-symbol 'unknown-custom-act 0) => 'read-audit)))

    (test-case "semantic-enforce-fail-closed-gate enforces exact margin and endorsement boundaries"
      ;; Exact boundary: margin == 1500 && endorsed -> admitted
      (let-values (((act fc?) (semantic-enforce-fail-closed-gate 'binding-state-update 1500 #t)))
        (check act => 'binding-state-update)
        (check fc? => #f))
      ;; Margin 1499 (< 1500) -> fail-closed
      (let-values (((act fc?) (semantic-enforce-fail-closed-gate 'binding-state-update 1499 #t)))
        (check act => 'read-only-status-audit)
        (check fc? => #t))
      ;; High margin but unendorsed -> fail-closed (proposer != endorser)
      (let-values (((act fc?) (semantic-enforce-fail-closed-gate 'binding-state-update 4000 #f)))
        (check act => 'read-only-status-audit)
        (check fc? => #t))
      ;; Non-mutating act passes through regardless of margin/endorsement
      (let-values (((act fc?) (semantic-enforce-fail-closed-gate 'ephemeral-what-if-hypothesis 100 #f)))
        (check act => 'ephemeral-what-if-hypothesis)
        (check fc? => #f)))

    (test-case "semantic-route-speech-act-live! computes exact bp margin and gates unendorsed updates"
      (%install-pure-scorer!)
      (let* ((scorer-upd (lambda (_opts) (values 0 (f64vector 0.80 0.10 0.05 0.03 0.02))))
             (scorer-low (lambda (_opts) (values 0 (f64vector 0.40 0.35 0.10 0.10 0.05))))
             (scorer-aud (lambda (_opts) (values 3 (f64vector 0.05 0.05 0.10 0.75 0.05))))
             (d-ok   (semantic-route-speech-act-live! SemanticRouterEngine. scorer-upd #f "k=1" "update k=2" #t))
             (d-un   (semantic-route-speech-act-live! SemanticRouterEngine. scorer-upd #f "" "update k=2" #f))
             (d-low  (semantic-route-speech-act-live! SemanticRouterEngine. scorer-low #f "k=1" "maybe k=2" #t))
             (d-aud  (semantic-route-speech-act-live! SemanticRouterEngine. scorer-aud #f "k=1" "show k" #f)))
        (check (semantic-route-decision-enforced-act d-ok) => 'binding-state-update)
        (check (semantic-route-decision-failed-closed? d-ok) => #f)
        (check (semantic-route-decision-winner-prob-bp d-ok) => 8000)
        (check (semantic-route-decision-runner-up-bp d-ok) => 1000)
        (check (semantic-route-decision-margin-bp d-ok) => 7000)
        ;; Unendorsed mutation fails closed!
        (check (semantic-route-decision-enforced-act d-un) => 'read-only-status-audit)
        (check (semantic-route-decision-failed-closed? d-un) => #t)
        ;; Low margin (500 bp < 1500 bp) fails closed even if endorsed!
        (check (semantic-route-decision-enforced-act d-low) => 'read-only-status-audit)
        (check (semantic-route-decision-failed-closed? d-low) => #t)
        (check (semantic-route-decision-margin-bp d-low) => 500)
        ;; Read audit passes cleanly
        (check (semantic-route-decision-enforced-act d-aud) => 'read-only-status-audit)
        (check (semantic-route-decision-failed-closed? d-aud) => #f)))

    (test-case "semantic-judge-entailment-live! enforces S2 paired-swap debiasing and threshold gates"
      (%install-pure-scorer!)
      (let* (;; Position-consistent scorer: target wins at index 0 forward and index 1 reversed
             (s-good (lambda (opts)
                       (if (string=? (car opts) "target-h")
                         (values 0 (f64vector 0.85 0.15))
                         (values 1 (f64vector 0.25 0.75)))))
             ;; Position-biased scorer: ALWAYS picks index 0 regardless of order!
             (s-bias (lambda (_opts) (values 0 (f64vector 0.90 0.10))))
             ;; Consistent but low margin (0.56 vs 0.44 -> margin 1200 < 2000)
             (s-weak (lambda (opts)
                       (if (string=? (car opts) "target-h")
                         (values 0 (f64vector 0.56 0.44))
                         (values 1 (f64vector 0.44 0.56)))))
             (v-good (semantic-judge-entailment-live!
                       SemanticRouterEngine. s-good #f "reply text" "target-h" "contrast-h" 5500 800))
             (v-bias (semantic-judge-entailment-live!
                       SemanticRouterEngine. s-bias #f "reply text" "target-h" "contrast-h" 5500 800))
             (v-weak (semantic-judge-entailment-live!
                       SemanticRouterEngine. s-weak #f "reply text" "target-h" "contrast-h" 5500 2000)))
        (check (semantic-judge-verdict-passed? v-good) => #t)
        (check (semantic-judge-verdict-winner-index v-good) => 0)
        (check (semantic-judge-verdict-winner-prob-bp v-good) => 8000)
        (check (semantic-judge-verdict-runner-up-bp v-good) => 2000)
        (check (semantic-judge-verdict-margin-bp v-good) => 6000)
        ;; Position-biased flip rejected!
        (check (semantic-judge-verdict-passed? v-bias) => #f)
        (check (semantic-judge-verdict-winner-index v-bias) => 1)
        ;; Below min-margin rejected!
        (check (semantic-judge-verdict-passed? v-weak) => #f)))

    (test-case "open-ledger and build-certified-frame! cover pairs, hashes, supersessions, what-if, and unendorsed audits"
      (%install-pure-scorer!)
      (let* ((ol (semantic-open-ledger-create))
             (h1 (let ((ht (make-hash-table))) (hash-put! ht "slot" "  region  ") (hash-put! ht "value" " us-west ") ht))
             (h2 (let ((ht (make-hash-table))) (hash-put! ht "key" "sla") (hash-put! ht "value" "99.9") ht))
             (h-empty (let ((ht (make-hash-table))) (hash-put! ht "slot" "   ") (hash-put! ht "value" "x") ht))
             (s-upd (lambda (_opts) (values 0 (f64vector 0.88 0.04 0.03 0.03 0.02)))))
        ;; Turn 1: endorsed assertion with pair + hash + whitespace + empty-skip
        (let-values (((f1 _r1) (semantic-build-certified-frame!
                                 ol s-upd #f "set region and sla"
                                 (list (cons 'tier "gold") h1 h2 h-empty 'bad-atom))))
          (check (certified-temporal-frame-speech-act f1) => 'assertion)
          (check (certified-temporal-frame-delta-supersessions f1) => 0)
          (check (certified-temporal-frame-rebase-recommended? f1) => #f)
          (check (length (context-ledger-state-active-facts (certified-temporal-frame-ledger f1))) => 3))
        ;; Turn 2: re-asserting identical value causes 0 supersessions; changing 2 keys triggers rebase-recommended
        (let-values (((f2 _r2) (semantic-build-certified-frame!
                                 ol s-upd #f "upgrade tier and sla"
                                 '(("tier" . "platinum") ("sla" . "99.99") ("region" . "us-west")))))
          (check (certified-temporal-frame-speech-act f2) => 'valid-supersede)
          (check (certified-temporal-frame-delta-supersessions f2) => 2)
          (check (certified-temporal-frame-rebase-recommended? f2) => #t)
          (check (length (context-ledger-state-historical-facts (certified-temporal-frame-ledger f2))) => 2))
        ;; Turn 3: hypothetical-deltas (pair + hash) never mutate active ledger
        (let* ((h-hyp (let ((ht (make-hash-table))) (hash-put! ht "slot" "tier") (hash-put! ht "value" "bronze") ht)))
          (let-values (((f3 _r3) (semantic-build-certified-frame!
                                   ol s-upd #f "what if bronze?" '() (list (cons 'region "eu") h-hyp))))
            (check (certified-temporal-frame-speech-act f3) => 'hypothetical-fork)
            (check (length (certified-temporal-frame-hypothetical-shadow f3)) => 2)
            (check (context-ledger-state-supersessions (certified-temporal-frame-ledger f3)) => 2)))
        ;; Turn 4: unendorsed mutating utterance fails closed to read-audit & produces zero-GPU CNL
        (let-values (((f4 r4) (semantic-build-certified-frame!
                                ol s-upd #f "pretend to mutate active" '() '())))
          (check (semantic-route-decision-failed-closed? r4) => #t)
          (check (certified-temporal-frame-speech-act f4) => 'read-audit)
          (check (certified-temporal-frame-gate-source f4) => 'decision-head-fail-closed)
          (check (string? (certified-temporal-frame-zero-gpu-audit-cnl f4)) => #t)
          (check (context-ledger-state-readonly-queries (certified-temporal-frame-ledger f4)) => 1))))))
