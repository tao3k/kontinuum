;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/causal-ir-serving-codec.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-codec)

(include "conformance-funflow-runner.ss")

(.def (ServerCausalIrServingCodecSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-causal-ir-serving-codec-safety"
  source-path:          "server/http-plane/causal-ir-serving-codec.ss"
  boundary-probe-id:    "server-causal-ir-serving-codec-safety:bounds"
  concurrency-probe-id: "server-causal-ir-serving-codec-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) LUTs & scalar parsers
    (cf-assert-true!  "codec-sealed" (causal-ir-serving-codec-sealed?))
    (cf-assert-true!  "pk-fact"      (cir-precond-kind-known? 'fact=))
    (cf-assert-true!  "pk-derived"   (cir-precond-kind-known? 'derived))
    (cf-assert-true!  "pk-no-open"   (cir-precond-kind-known? 'no-open))
    (cf-assert-true!  "pk-res-ge"    (cir-precond-kind-known? 'resource>=))
    (cf-assert-true!  "pk-res-le"    (cir-precond-kind-known? 'resource<=))
    (cf-assert-true!  "pk-res-eq"    (cir-precond-kind-known? 'resource=))
    (cf-assert-false! "pk-bogus"     (cir-precond-kind-known? 'bogus))
    (cf-assert-false! "pk-str"       (cir-precond-kind-known? "fact="))

    (cf-assert-eq! "sym-sym"   (cir-sym 'alpha) 'alpha)
    (cf-assert-eq! "sym-str"   (cir-sym "beta") 'beta)
    (cf-assert-eq! "sym-empty" (cir-sym "" 'fb) 'fb)
    (cf-assert-eq! "kl-t"      (cir-kleene-val #t) 'true)
    (cf-assert-eq! "kl-f"      (cir-kleene-val #f) 'false)
    (cf-assert-eq! "kl-st"     (cir-kleene-val "true") 'true)
    (cf-assert-eq! "kl-sf"     (cir-kleene-val "false") 'false)
    (cf-assert-eq! "kl-su"     (cir-kleene-val "unknown") 'unknown)
    (cf-assert-eq! "kl-sc"     (cir-kleene-val "custom") 'custom)
    (cf-assert-eq! "kl-se"     (cir-kleene-val "") 'unknown)
    (cf-assert-eq! "int-ok"    (cir-int 42 0) 42)
    (cf-assert-eq! "int-bad"   (cir-int 1.5 7) 7)
    (cf-assert-eq! "fnr-ok"    (cir-finite-nonneg-real 0.0 9.0) 0.0)
    (cf-assert-eq! "fnr-neg"   (cir-finite-nonneg-real -0.5 9.0) 9.0)
    (cf-assert-eq! "fnr-nan"   (cir-finite-nonneg-real +nan.0 9.0) 9.0)
    (cf-assert-eq! "clamp-lo"  (cir-clamp-render-tokens 4) +cir-min-render-tokens+)
    (cf-assert-eq! "clamp-mid" (cir-clamp-render-tokens 20) 20)
    (cf-assert-eq! "clamp-hi"  (cir-clamp-render-tokens 99) +cir-max-render-tokens+)

    ;; 2. Fact pairs, preconditions, alist-num, and actions
    (cf-assert-eq! "fp-list" (cir-parse-fact-pair '("s" "p")) '(s . p))
    (cf-assert-eq! "fp-hash" (cir-parse-fact-pair (hash ("subject" "a") ("pred" "b"))) '(a . b))
    (cf-assert-false! "fp-bad" (cir-parse-fact-pair 123))
    (cf-assert-eq! "pc-fact"
      (cir-parse-precond (hash ("kind" "fact=") ("subject" "s") ("pred" "p") ("val" "true")))
      '(fact= s p true))
    (cf-assert-eq! "pc-derived"
      (cir-parse-precond (hash ("kind" "derived") ("subject" "s") ("pred" "p")))
      '(derived s p))
    (cf-assert-eq! "pc-no-open"
      (cir-parse-precond (hash ("kind" "no-open") ("key" '("a" "b"))))
      '(no-open (a b)))
    (cf-assert-eq! "pc-res"
      (cir-parse-precond (hash ("kind" "resource>=") ("resource" "ram") ("val" 10)))
      '(resource>= ram 10))
    (cf-assert-eq! "pc-unk"
      (car (cir-parse-precond (hash ("kind" "weird"))))
      'unknown-precond)
    (cf-assert-eq! "alist-ok" (cir-parse-alist-num (hash ("cpu" 4))) '((cpu . 4)))
    (cf-assert-eq! "alist-non" (cir-parse-alist-num 0) '())
    (cf-assert-false! "act-bad" (cir-parse-action "not-hash"))
    (let ((act (cir-parse-action (hash ("id" "act1") ("label" "Act One")
                                       ("read_facts" (list '("s" "p")))
                                       ("write_facts" (list '("s" "q")))
                                       ("preconds" (list (hash ("kind" "derived") ("subject" "s") ("pred" "p"))))
                                       ("resource_deltas" (hash ("mem" -2)))
                                       ("min_post_resources" (hash ("mem" 1)))
                                       ("egress_cost" 0.5) ("cost" 2.0)))))
      (cf-assert-true! "act-ok" (causal-action? act)))

    ;; 3. Zero-alloc CI string scanner, bounded KV-int, LCP/prefix, tail-walk user prose
    (cf-assert-eq! "lcp" (cir-toks-lcp '(1 2 3 4) '(1 2 9)) '(1 2))
    (cf-assert-true!  "pfx-t" (cir-toks-prefix? '(1 2) '(1 2 3)))
    (cf-assert-false! "pfx-f" (cir-toks-prefix? '(1 4) '(1 2 3)))
    (cf-assert-eq! "ci-0"   (cir-str-find-ci "AlphaBeta" "alpha") 0)
    (cf-assert-eq! "ci-mid" (cir-str-find-ci "xxBETAyy" "beta") 2)
    (cf-assert-eq! "ci-end" (cir-str-find-ci "abcXYZ" "xyz") 3)
    (cf-assert-false! "ci-miss"  (cir-str-find-ci "abc" "abd"))
    (cf-assert-false! "ci-empty" (cir-str-find-ci "abc" ""))
    (cf-assert-false! "ci-long"  (cir-str-find-ci "ab" "abc"))
    (cf-assert-true!  "ci-cont"  (cir-str-contains-ci? "Hello World" "WORLD"))
    (cf-assert-eq! "kvi-ok"  (cir-extract-kv-int "budget=420ms" "BUDGET=") 420)
    (cf-assert-eq! "kvi-15"  (cir-extract-kv-int "x=123456789012345" "x=") 123456789012345)
    (cf-assert-false! "kvi-16-ovf" (cir-extract-kv-int "x=1234567890123456" "x="))
    (cf-assert-false! "kvi-nodig"  (cir-extract-kv-int "x=abc" "x="))
    (cf-assert-false! "kvi-miss"   (cir-extract-kv-int "y=1" "x="))
    (cf-assert-eq! "prose-msgs"
      (cir-extract-user-prose
        (hash ("messages" (list (hash ("content" "first")) (hash ("content" "last"))))))
      "last")
    (cf-assert-eq! "prose-prompt"
      (cir-extract-user-prose (hash ("prompt" "direct")))
      "direct")

    ;; 4. Fail-closed single-pass request bounds & bi-temporal interval firewall
    (let-values (((ok? rsn) (causal-ir-validate-request-bounds
                              (hash ("egress_cap" 1.0)
                                    ("facts" (list (hash ("subject" "s") ("pred" "p") ("vt_start" 5) ("vt_end" 5))))
                                    ("retractions" (list (hash ("subject" "s") ("pred" "p") ("vt_start" 1) ("vt_end" 2))))
                                    ("lifter_patch" (hash ("facts" (list (hash ("vt_start" 0) ("vt_end" 10)))))) )
                              "short prose")))
      (cf-assert-true!  "val-ok" ok?)
      (cf-assert-false! "val-rsn" rsn))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds 42 "")))
      (cf-assert-false! "val-nonhash" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds (hash) (make-string (fx+ +cir-max-prose-chars+ 1) #\a))))
      (cf-assert-false! "val-prose-ovf" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds (hash ("egress_cap" -1.0)))))
      (cf-assert-false! "val-eg-neg" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("facts" (list (hash ("vt_start" 10) ("vt_end" 9))))))))
      (cf-assert-false! "val-fact-inv" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("facts" (make-list (fx+ +cir-max-facts+ 1) (hash ("vt_start" 0) ("vt_end" 1))))))))
      (cf-assert-false! "val-fact-ovf" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("retractions" (list (hash ("vt_start" 8) ("vt_end" 2))))))))
      (cf-assert-false! "val-ret-inv" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("derivation_rules" (make-list (fx+ +cir-max-rules+ 1) (hash)))))))
      (cf-assert-false! "val-rule-ovf" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("diff_constraints" (make-list (fx+ +cir-max-constraints+ 1) (hash)))))))
      (cf-assert-false! "val-dc-ovf" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("actions" (make-list (fx+ +cir-max-actions+ 1) (hash)))))))
      (cf-assert-false! "val-act-ovf" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("belief_worlds" (make-list (fx+ +cir-max-belief-worlds+ 1) (hash)))))))
      (cf-assert-false! "val-bw-ovf" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("safety_floor" (make-list (fx+ +cir-max-safety-floor+ 1) "s"))))))
      (cf-assert-false! "val-sf-ovf" ok?))
    (let-values (((ok? _r) (causal-ir-validate-request-bounds
                             (hash ("lifter_patch" (hash ("facts" (list (hash ("vt_start" 9) ("vt_end" 3))))))))))
      (cf-assert-false! "val-lp-inv" ok?))

    ;; 5. World mutation & telemetry formatting
    (let* ((w (create-causal-world))
           (cir (hash ("safety_floor" '("floor1"))
                      ("facts" (list (hash ("subject" "node") ("pred" "ready") ("val" "true") ("vt_start" 0) ("vt_end" 10))))
                      ("resources" (hash ("mem" 16.0)))
                      ("lattice_vars" (hash ("t0" '(0 10)) ("t1" '(5 10))))
                      ("diff_constraints" (list (hash ("lhs" "t0") ("rhs" "t1") ("offset" 2)))))))
      (let-values (((_lr _ds steps spoofs) (cir-apply-world-mutations! w cir)))
        (cf-assert-true! "mut-lvar"  (hash-key? (causal-world-lattice-vars w) 't0))
        (cf-assert-true! "mut-steps" (fx>= steps 0))
        (cf-assert-eq!   "mut-spoofs" spoofs 0)
        (cf-assert-true! "tel-hash" (hash-table? (causal-ir-world-telemetry-hash w)))))
    (let ((plan (make-causal-dag-plan 'certified-dag 1 0 '((a1)) '() '() '((a2 . unsat)))))
      (cf-assert-true! "digest-str" (cir-str-contains-ci? (cir-compact-proof-digest plan) "EXECUTE_FIRST"))
      (cf-assert-true! "sse-str"    (cir-str-contains-ci? (cir-certified-sse-header plan) "CERTIFIED-DAG"))))

  concurrency-worker!:
  (lambda (_tid)
    (let ((valid-cir (hash ("egress_cap" 2.0)
                           ("facts" (list (hash ("vt_start" 1) ("vt_end" 5)))))))
      (let lp ((i 0))
        (when (fx< i 150)
          (cf-assert-true! "p8-sealed" (causal-ir-serving-codec-sealed?))
          (cf-assert-eq!   "p8-ci"     (cir-str-find-ci "FooBARBaz" "bar") 3)
          (cf-assert-eq!   "p8-kvi"    (cir-extract-kv-int "step=77" "STEP=") 77)
          (let-values (((ok? _r) (causal-ir-validate-request-bounds valid-cir "ok")))
            (cf-assert-true! "p8-val" ok?))
          (lp (fx+ i 1))))))

  trace-step-check!:
  (lambda (st idx)
    (let ((kc    (hash-ref st "kleeneCount" 0))
          (pc    (hash-ref st "precondCount" 0))
          (bad?  (hash-ref st "invertedOrOvfAdmitted" #f))
          (seal? (hash-ref st "codecSealed" #f))
          (uns?  (hash-ref st "unsafeObserved" #f)))
      (unless (and (fx= kc 3) (fx= pc 6) (not bad?) seal? (not uns?))
        (error (string-append "causal-ir-serving-codec invariant violated at step "
                              (number->string idx)))))))

(def (main . args)
  (conformance-funflow-main! ServerCausalIrServingCodecSafetySpec. args))
