;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/testing/semantic-judge.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/testing/scenario-suite-contract
        :tao3k/kontinuum/std/testing/semantic-judge)

(include "conformance-funflow-runner.ss")

(def (%unbiased-oracle content opt-a opt-b)
  ;; Picks whichever slot contains "entailed-truth".
  (if (and (string? opt-a) (fx>= (string-length opt-a) 5) (equal? opt-a "entailed-truth"))
    (values 0 0.90 0.10)
    (values 1 0.10 0.90)))

(def (%position-biased-oracle _content _opt-a _opt-b)
  ;; Always chooses slot 0 regardless of swap!
  (values 0 0.85 0.15))

(def (%low-margin-oracle _content opt-a _opt-b)
  (if (equal? opt-a "entailed-truth")
    (values 0 0.52 0.48)
    (values 1 0.48 0.52)))

(.def (StdSemanticJudgeSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-semantic-judge-safety"
  source-path:          "std/testing/semantic-judge.ss"
  boundary-probe-id:    "std-semantic-judge-safety:bounds"
  concurrency-probe-id: "std-semantic-judge-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed prototypes & O(1) protocol/kind LUTs
    (cf-assert-true!  "judge-sealed"  (semantic-judge-sealed?))
    (cf-assert-true!  "proto-dh"      (semantic-judge-protocol-known? 'kontinuum-decision-head))
    (cf-assert-true!  "proto-oai"     (semantic-judge-protocol-known? 'openai-chat-json))
    (cf-assert-true!  "proto-det"     (semantic-judge-protocol-known? 'deterministic-oracle))
    (cf-assert-false! "proto-bad"     (semantic-judge-protocol-known? 'bogus))
    (cf-assert-false! "proto-str"     (semantic-judge-protocol-known? "openai-chat-json"))
    (cf-assert-true!  "kind-ent"      (semantic-judge-kind-known? 'semantic-entails))
    (cf-assert-true!  "kind-ref"      (semantic-judge-kind-known? 'semantic-refutes))
    (cf-assert-true!  "kind-cal"      (semantic-judge-kind-known? 'semantic-calibration-reject))
    (cf-assert-false! "kind-bad"      (semantic-judge-kind-known? 'unknown))
    (cf-assert-eq!    "res-dh"        (resolve-semantic-judge-prototype 'kontinuum-decision-head) KontinuumDecisionHeadJudge.)
    (cf-assert-eq!    "res-oai"       (resolve-semantic-judge-prototype 'openai-chat-json) OpenAiChatJsonJudge.)
    (cf-assert-eq!    "res-det"       (resolve-semantic-judge-prototype 'deterministic-oracle) DeterministicOracleJudge.)
    (cf-assert-true!  "res-err"       (cf-rejects-error? (lambda () (resolve-semantic-judge-prototype 'bogus))))

    ;; 2. Fail-closed config constructor guards
    (cf-assert-true! "cfg-empty-m"
      (cf-rejects-error? (lambda () (make-default-semantic-judge-config #f ""))))
    (cf-assert-true! "cfg-bad-proto"
      (cf-rejects-error? (lambda () (make-default-semantic-judge-config #f "m" 'bogus))))
    (cf-assert-true! "cfg-bad-tpl"
      (cf-rejects-error? (lambda () (make-default-semantic-judge-config #f "m" 'deterministic-oracle 42))))
    (cf-assert-true! "cfg-bad-swap"
      (cf-rejects-error? (lambda () (make-default-semantic-judge-config #f "m" 'deterministic-oracle SemanticJudgePromptTemplate. 'yes))))
    (cf-assert-true! "cfg-bad-fn"
      (cf-rejects-error? (lambda () (make-default-semantic-judge-config #f "m" 'deterministic-oracle SemanticJudgePromptTemplate. #t 99))))

    ;; 3. Paired-swap position debiasing (unbiased pass, position-biased fail-closed, low-margin fail, noswap pass)
    (let* ((cfg-ok   (make-default-semantic-judge-config #f "oracle" 'deterministic-oracle SemanticJudgePromptTemplate. #t %unbiased-oracle))
           (cfg-bias (make-default-semantic-judge-config #f "oracle" 'deterministic-oracle SemanticJudgePromptTemplate. #t %position-biased-oracle))
           (cfg-low  (make-default-semantic-judge-config #f "oracle" 'deterministic-oracle SemanticJudgePromptTemplate. #t %low-margin-oracle))
           (cfg-nswp (make-default-semantic-judge-config #f "oracle" 'deterministic-oracle SemanticJudgePromptTemplate. #f %unbiased-oracle))
           (cfg-nofn (make-default-semantic-judge-config #f "oracle" 'deterministic-oracle SemanticJudgePromptTemplate. #t #f))
           (o-ok   (evaluate-debiased-semantic-assertion cfg-ok   #f "http://sut" 'semantic-entails "resp" "entailed-truth" "contrast" 0.55 0.08))
           (o-bias (evaluate-debiased-semantic-assertion cfg-bias #f "http://sut" 'semantic-entails "resp" "entailed-truth" "contrast" 0.55 0.08))
           (o-low  (evaluate-debiased-semantic-assertion cfg-low  #f "http://sut" 'semantic-entails "resp" "entailed-truth" "contrast" 0.55 0.08))
           (o-nswp (evaluate-debiased-semantic-assertion cfg-nswp #f "http://sut" 'semantic-entails "resp" "entailed-truth" "contrast" 0.55 0.08))
           (o-nofn (evaluate-debiased-semantic-assertion cfg-nofn #f "http://sut" 'semantic-entails "resp" "entailed-truth" "contrast" 0.55 0.08)))
      (cf-assert-true!  "ok-pass"   (semantic-judge-outcome-passed? o-ok))
      (cf-assert-true!  "ok-ord"    (semantic-judge-outcome-order-consistent? o-ok))
      (cf-assert-true!  "ok-indep"  (semantic-judge-outcome-independent-judge? o-ok))
      (cf-assert-eq!    "ok-wf"     (semantic-judge-outcome-forward-winner o-ok) 0)
      (cf-assert-eq!    "ok-wr"     (semantic-judge-outcome-swapped-winner o-ok) 1)
      (cf-assert-false! "bias-pass" (semantic-judge-outcome-passed? o-bias))
      (cf-assert-false! "bias-ord"  (semantic-judge-outcome-order-consistent? o-bias))
      (cf-assert-false! "low-pass"  (semantic-judge-outcome-passed? o-low))
      (cf-assert-true!  "low-ord"   (semantic-judge-outcome-order-consistent? o-low))
      (cf-assert-true!  "nswp-pass" (semantic-judge-outcome-passed? o-nswp))
      (cf-assert-false! "nofn-pass" (semantic-judge-outcome-passed? o-nofn))

      ;; Fail-closed invalid assertion kind & threshold bounds
      (cf-assert-true! "eval-bad-kind"
        (cf-rejects-error? (lambda () (evaluate-debiased-semantic-assertion cfg-ok #f "http://sut" 'bogus "r" "h" #f #f #f))))
      (cf-assert-true! "eval-bad-minp"
        (cf-rejects-error? (lambda () (evaluate-debiased-semantic-assertion cfg-ok #f "http://sut" 'semantic-entails "r" "h" #f 1.5 #f))))
      (cf-assert-true! "eval-bad-minm"
        (cf-rejects-error? (lambda () (evaluate-debiased-semantic-assertion cfg-ok #f "http://sut" 'semantic-refutes "r" "h" #f 0.5 -0.1)))))

    ;; 4. KontinuumDecisionHeadJudge. & OpenAiChatJsonJudge. mock HTTP paths + fault counter
    (reset-semantic-judge-fault-count!)
    (let* ((jtarget (make-scenario-server-target "http://judge:8080" "/tmp" "" 30 #t))
           (cfg-dh  (make-default-semantic-judge-config jtarget "jmodel" 'kontinuum-decision-head))
           (cfg-oai (make-default-semantic-judge-config jtarget "jmodel" 'openai-chat-json))
           (dh-post (lambda (_t _p payload)
                      (let* ((opts (hash-ref (hash-ref payload "decision_request") "options"))
                             (w (if (equal? (car opts) "target") 0 1))
                             (ps (if (fx= w 0) '(0.88 0.12) '(0.12 0.88))))
                        (values 200 (hash ("kontinuum" (hash ("decision_head" (hash ("winner_index" w) ("probabilities" ps)))))) 1.0))))
           (oai-post (lambda (_t _p payload)
                       (let* ((u (hash-ref (cadr (hash-ref payload "messages")) "content"))
                              (body-txt (if (and (string? u) (fx> (string-length u) 0))
                                          "prefix {bad} {\"winner\": 0, \"prob_zero\": 0.9, \"prob_one\": 0.1}"
                                          "")))
                         (values 200 (hash ("choices" (list (hash ("message" (hash ("content" body-txt))))))) 1.0))))
           (err-post (lambda (_t _p _pl) (values 503 (hash) 1.0)))
           (o-dh  (evaluate-debiased-semantic-assertion cfg-dh dh-post "http://sut:8080" 'semantic-entails "ok" "target" "other" 0.6 0.1))
           (o-err (evaluate-debiased-semantic-assertion cfg-dh err-post "http://sut:8080" 'semantic-refutes "ok" "target" #f #f #f)))
      (cf-assert-true!  "dh-pass"  (semantic-judge-outcome-passed? o-dh))
      (cf-assert-true!  "dh-indep" (semantic-judge-outcome-independent-judge? o-dh))
      (cf-assert-false! "dh-503"   (semantic-judge-outcome-passed? o-err))
      ;; OpenAI JSON parser recovers valid object & records fault on preceding malformed brace
      (let-values (((ok? wi p0 p1 _m) (semantic-judge-score-pair OpenAiChatJsonJudge. cfg-oai oai-post "resp" "a" "b")))
        (cf-assert-true! "oai-ok" ok?)
        (cf-assert-eq!   "oai-wi" wi 0)
        (cf-assert-true! "oai-p0" (fl> p0 p1))
        (cf-assert-true! "oai-fault-rec" (fx>= (semantic-judge-fault-count) 1)))
      ;; OpenAI JSON fallback winner derivation when "winner" key is omitted (kills fl>= -> fl< mutant)
      (let ((oai-nowin-post (lambda (_t _p _pl)
                              (values 200 (hash ("choices" (list (hash ("message" (hash ("content" "{\"prob_zero\": 0.9, \"prob_one\": 0.1}"))))))) 1.0))))
        (let-values (((ok? wi _p0 _p1 _m) (semantic-judge-score-pair OpenAiChatJsonJudge. cfg-oai oai-nowin-post "resp" "a" "b")))
          (cf-assert-true! "oai-nowin-ok" ok?)
          (cf-assert-eq!   "oai-nowin-wi" wi 0)))
      (let-values (((ok? _w _p0 _p1 _m) (semantic-judge-score-pair OpenAiChatJsonJudge. cfg-oai err-post "resp" "a" "b")))
        (cf-assert-false! "oai-503" ok?))))

  concurrency-worker!:
  (lambda (_tid)
    (let ((cfg-ok   (make-default-semantic-judge-config #f "oracle" 'deterministic-oracle SemanticJudgePromptTemplate. #t %unbiased-oracle))
          (cfg-bias (make-default-semantic-judge-config #f "oracle" 'deterministic-oracle SemanticJudgePromptTemplate. #t %position-biased-oracle)))
      (let lp ((i 0))
        (when (fx< i 120)
          (cf-assert-true!  "p8-sealed" (semantic-judge-sealed?))
          (let ((o1 (evaluate-debiased-semantic-assertion cfg-ok   #f "http://sut" 'semantic-entails "resp" "entailed-truth" "contrast" 0.55 0.08))
                (o2 (evaluate-debiased-semantic-assertion cfg-bias #f "http://sut" 'semantic-entails "resp" "entailed-truth" "contrast" 0.55 0.08)))
            (cf-assert-true!  "p8-ok"   (semantic-judge-outcome-passed? o1))
            (cf-assert-false! "p8-bias" (semantic-judge-outcome-passed? o2)))
          (lp (fx+ i 1))))))

  trace-step-check!:
  (lambda (st idx)
    (let ((pc    (hash-ref st "protocolCount" 0))
          (kc    (hash-ref st "kindCount" 0))
          (bad?  (hash-ref st "biasFlipOrBadKindAdmitted" #f))
          (seal? (hash-ref st "judgeSealed" #f))
          (uns?  (hash-ref st "unsafeObserved" #f)))
      (unless (and (fx= pc 3) (fx= kc 3) (not bad?) seal? (not uns?))
        (error (string-append "semantic-judge invariant violated at step "
                              (number->string idx)))))))

(def (main . args)
  (conformance-funflow-main! StdSemanticJudgeSafetySpec. args))
