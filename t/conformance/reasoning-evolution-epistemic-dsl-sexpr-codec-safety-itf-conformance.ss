;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/epistemic-dsl-sexpr-codec.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-sexpr-codec)

(include "conformance-funflow-runner.ss")

(def %sample-rule-sexpr
  "(proto-rule (id \"rule-alpha\") (author \"verifier\") (authority 2) (tenant \"t-7\") (when (match-proto fact-a ((x ?x)) (guard (>= ?x 1)) (min-rank 1)) (not-exists fact-b ((x ?x)))) (then (emit out-rel ?x 5 \"verified\")) (witness stratified-defeater-derivation))")

(def %sample-truncated-2
  "(proto-rule (id \"rule-beta\") (when (match-proto fact-a ((x ?x)))) (then (emit out-rel ?x 3 \"ok\")")

(.def (ReasoningEvolutionEpistemicDslSexprCodecSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-epistemic-dsl-sexpr-codec-safety"
  source-path:          "reasoning/evolution/epistemic-dsl-sexpr-codec.ss"
  boundary-probe-id:    "reasoning-evolution-epistemic-dsl-sexpr-codec-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-epistemic-dsl-sexpr-codec-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & constants & O(1) allowed-head LUT
    (cf-assert-true!  "sealed"    (epistemic-dsl-sexpr-codec-sealed?))
    (cf-assert-true!  "facade"    (object? EpistemicDslSexprCodecContract.))
    (cf-assert-true!  "cal-obj"   (object? SymbioticDslCalibrator.))
    (cf-assert-eq!    "max-rep"   +DSL-MAX-UNIQUE-PAREN-REPAIR+ 4)
    (cf-assert-eq!    "max-dep"   +DSL-MAX-SEXPR-DEPTH+ 16)
    (cf-assert-eq!    "max-tok"   +DSL-MAX-SEXPR-TOKENS+ 512)
    (cf-assert-true!  "hd-pr"     (dsl-section-head-allowed? 'proto-rule))
    (cf-assert-true!  "hd-ow"     (dsl-section-head-allowed? 'org-workflow))
    (cf-assert-true!  "hd-emit"   (dsl-section-head-allowed? 'emit))
    (cf-assert-false! "hd-eval"   (dsl-section-head-allowed? 'eval))
    (cf-assert-false! "hd-notsym" (dsl-section-head-allowed? "proto-rule"))

    ;; 2. Zero-eval forbidden syntax rejected fail-closed across all 6 attack vectors
    (for-each
      (lambda (bad)
        (let ((r (epistemic-dsl-scan-and-calibrate-sexpr bad)))
          (cf-assert-false! "eval-rej"   (dsl-calibration-receipt-admitted? r))
          (cf-assert-eq!    "eval-rsn"   (dsl-calibration-receipt-reason r) 'forbidden-eval-or-reader-syntax)
          (cf-assert-true!  "eval-valid" (dsl-calibration-receipt-valid? r))))
      '("(proto-rule (id \"x\") #!void)"
        "(proto-rule (id \"x\") #.(+ 1 2))"
        "(proto-rule (id \"x\") (eval 1))"
        "(proto-rule (id \"x\") (SYSTEM \"ls\"))"
        "(proto-rule (id \"x\") (import :std/os))"
        "(proto-rule (id \"x\") (load \"evil.ss\"))"))

    ;; 3. Non-string, missing head, excess close parens, unbounded deficit (>4), unknown section head rejected
    (let ((r-ns (dsl-calibrate-raw-text SymbioticDslCalibrator. 123)))
      (cf-assert-false! "ns-adm" (dsl-calibration-receipt-admitted? r-ns))
      (cf-assert-eq!    "ns-rsn" (dsl-calibration-receipt-reason r-ns) 'non-string-input))
    (let ((r-nh (epistemic-dsl-scan-and-calibrate-sexpr "hello world")))
      (cf-assert-eq! "nh-rsn" (dsl-calibration-receipt-reason r-nh) 'no-recognized-dsl-head))
    (let ((r-xc (epistemic-dsl-scan-and-calibrate-sexpr "(proto-rule (id \"a\")))")))
      (cf-assert-eq! "xc-rsn" (dsl-calibration-receipt-reason r-xc) 'excess-close-parens))
    (let ((r-def5 (epistemic-dsl-scan-and-calibrate-sexpr "(proto-rule (when (match-proto a ((x (y (z 1"))
          (r-unk  (epistemic-dsl-scan-and-calibrate-sexpr "(proto-rule (evil-op 1))")))
      (cf-assert-eq! "def5-rsn" (dsl-calibration-receipt-reason r-def5) 'unbounded-paren-deficit)
      (cf-assert-eq! "unk-rsn"  (dsl-calibration-receipt-reason r-unk)  'unknown-dsl-head-form))

    ;; 4. Exact clean calibration + bounded missing-paren repair (2 missing parens)
    (let ((r1 (epistemic-dsl-scan-and-calibrate-sexpr (string-append "prefix prose " %sample-rule-sexpr)))
          (r2 (epistemic-dsl-scan-and-calibrate-sexpr %sample-truncated-2)))
      (cf-assert-true!  "r1-adm"   (dsl-calibration-receipt-admitted? r1))
      (cf-assert-eq!    "r1-rsn"   (dsl-calibration-receipt-reason r1) 'exact-clean-sexpr)
      (cf-assert-eq!    "r1-hk"    (dsl-calibration-receipt-head-kind r1) 'proto-rule)
      (cf-assert-false! "r1-rep"   (dsl-calibration-receipt-repaired? r1))
      (cf-assert-eq!    "r1-add"   (dsl-calibration-receipt-added-parens r1) 0)
      (cf-assert-true!  "r1-valid" (dsl-calibration-receipt-valid? r1))

      (cf-assert-true!  "r2-adm"   (dsl-calibration-receipt-admitted? r2))
      (cf-assert-eq!    "r2-rsn"   (dsl-calibration-receipt-reason r2) 'repaired-unique-missing-parens)
      (cf-assert-true!  "r2-rep"   (dsl-calibration-receipt-repaired? r2))
      (cf-assert-eq!    "r2-add"   (dsl-calibration-receipt-added-parens r2) 2)
      (cf-assert-true!  "r2-valid" (dsl-calibration-receipt-valid? r2))

      ;; 5. Lossless S-Expr <-> proto-causal-rule bijection roundtrip
      (let-values (((ok1 rsn1 rule1 auth1 tscope1)
                    (epistemic-sexpr->proto-rule-spec (dsl-calibration-receipt-parsed-form r1))))
        (cf-assert-true! "dec1-ok"   ok1)
        (cf-assert-eq!   "dec1-rsn"  rsn1 'ok)
        (cf-assert-eq!   "dec1-auth" auth1 2)
        (cf-assert-true! "dec1-ts"   (string=? tscope1 "t-7"))
        (let* ((re-str (epistemic-proto-rule-spec->sexpr-string rule1 auth1 tscope1))
               (r3     (epistemic-dsl-scan-and-calibrate-sexpr re-str)))
          (cf-assert-true! "rt-adm"   (dsl-calibration-receipt-admitted? r3))
          (cf-assert-eq!   "rt-add0"  (dsl-calibration-receipt-added-parens r3) 0)
          (let-values (((ok2 _rsn2 rule2 auth2 tscope2)
                        (epistemic-sexpr->proto-rule-spec (dsl-calibration-receipt-parsed-form r3))))
            (cf-assert-true! "rt-ok"   ok2)
            (cf-assert-eq!   "rt-auth" auth2 auth1)
            (cf-assert-true! "rt-ts"   (string=? tscope2 tscope1))
            (cf-assert-true! "rt-id"   (string=? (proto-causal-rule-rule-id rule2) "rule-alpha")))))

      ;; 6. Fail-closed invalid proto-rule forms (not-a-proto-rule, missing-rule-id, missing-when-or-then, bad emit)
      (let-values (((ok rsn _r _a _t) (epistemic-sexpr->proto-rule-spec '(org-workflow (id "w")))))
        (cf-assert-false! "not-pr" ok)
        (cf-assert-eq!    "not-pr-rsn" rsn 'not-a-proto-rule))
      (let-values (((ok rsn _r _a _t) (epistemic-sexpr->proto-rule-spec '(proto-rule (id "   ") (when (match-proto a ((x ?x)))) (then (emit r ?x 1 "ok"))))))
        (cf-assert-false! "empty-id" ok)
        (cf-assert-eq!    "empty-id-rsn" rsn 'missing-rule-id))
      (let-values (((ok rsn _r _a _t) (epistemic-sexpr->proto-rule-spec '(proto-rule (id "r") (when (match-proto a ((x ?x)))) (then (emit bad))))))
        (cf-assert-false! "bad-emit" ok)
        (cf-assert-eq!    "bad-emit-rsn" rsn 'invalid-then-emit))))

  worker-step!:
  (lambda (_ctx _wid iter)
    (cf-assert-true! "p8-sealed" (epistemic-dsl-sexpr-codec-sealed?))
    (let* ((src (if (fx= (fxmodulo iter 2) 0) %sample-rule-sexpr %sample-truncated-2))
           (r   (epistemic-dsl-scan-and-calibrate-sexpr src)))
      (cf-assert-true! "p8-adm"   (dsl-calibration-receipt-admitted? r))
      (cf-assert-true! "p8-valid" (dsl-calibration-receipt-valid? r)))
    (let ((bad (epistemic-dsl-scan-and-calibrate-sexpr "(proto-rule (eval 1))")))
      (cf-assert-false! "p8-rej" (dsl-calibration-receipt-admitted? bad))))

  check-state!:
  (lambda (st tag)
    (let ((hds  (cf-st-get st "allowedHeads" 0))
          (mrep (cf-st-get st "maxParenRepair" 0))
          (eva  (cf-st-get st "evalSyntaxAdmitted" #f))
          (reb  (cf-st-get st "repairExceededBound" #f))
          (seal (cf-st-get st "contractSealed" #f))
          (unsf (cf-st-get st "unsafeObserved" #f)))
      (cf-assert-eq!    (string-append tag ":hds")  hds 24)
      (cf-assert-eq!    (string-append tag ":mrep") mrep 4)
      (cf-assert-false! (string-append tag ":eva")  eva)
      (cf-assert-false! (string-append tag ":reb")  reb)
      (cf-assert-true!  (string-append tag ":seal") seal)
      (cf-assert-false! (string-append tag ":unsf") unsf))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionEpistemicDslSexprCodecSafetySpec. args))
