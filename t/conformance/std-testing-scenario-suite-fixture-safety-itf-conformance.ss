;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/testing/scenario-suite-fixture.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/testing/scenario-suite-contract
        :tao3k/kontinuum/std/testing/scenario-suite-fixture)

(include "conformance-funflow-runner.ss")

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(.def (StdTestingScenarioSuiteFixtureSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-testing-scenario-suite-fixture-safety"
  source-path:          "std/testing/scenario-suite-fixture.ss"
  boundary-probe-id:    "std-testing-scenario-suite-fixture-safety:bounds"
  concurrency-probe-id: "std-testing-scenario-suite-fixture-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade & 6-domain O(1) LUT
    (cf-assert-true! "sealed"   (scenario-suite-fixture-sealed?))
    (cf-assert-true! "facade"   (object? ScenarioSuiteFixtureContract.))
    (cf-assert-eq!   "dom-cnt"  (.@ ScenarioSuiteFixtureContract. known-domain-count) 6)
    (for-each
      (lambda (d) (cf-assert-true! (string-append "dom:" d) (scenario-known-config-domain? d)))
      '("serving" "scheduler" "decode" "memory" "routing" "telemetry"))
    (cf-assert-false! "dom-unk" (scenario-known-config-domain? "unknown-domain"))
    (cf-assert-false! "dom-sym" (scenario-known-config-domain? 'serving))

    ;; 2. Fail-closed relative path traversal validator
    (cf-assert-true!  "rel-ok1"  (scenario-fixture-relpath-safe? "dynamic-config.json"))
    (cf-assert-true!  "rel-ok2"  (scenario-fixture-relpath-safe? "cases/test-01.ss"))
    (cf-assert-true!  "rel-ok3"  (scenario-fixture-relpath-safe? "a/b..c/d.json"))
    (cf-assert-false! "rel-emp"  (scenario-fixture-relpath-safe? ""))
    (cf-assert-false! "rel-abs"  (scenario-fixture-relpath-safe? "/etc/passwd"))
    (cf-assert-false! "rel-up1"  (scenario-fixture-relpath-safe? "../escape.json"))
    (cf-assert-false! "rel-up2"  (scenario-fixture-relpath-safe? "cases/../escape.ss"))
    (cf-assert-false! "rel-bsl"  (scenario-fixture-relpath-safe? "cases\\x.ss"))
    (cf-assert-false! "rel-nul"  (scenario-fixture-relpath-safe? "a\x00;b"))
    (cf-assert-false! "rel-non"  (scenario-fixture-relpath-safe? 42))

    ;; 3. Helpers: %hget, %hpath, %strip-trailing-slash, %normalize-dynamic-config-domains, %compose-interface-sexp
    (let ((ht (hash ("a" (hash ("b" (list 10 20 30)))))))
      (cf-assert-eq!   "hget-hit" (%hget ht "missing" 99) 99)
      (cf-assert-eq!   "hpath-ok" (%hpath ht '("a" "b" 1)) 20)
      (cf-assert-false! "hpath-oob" (%hpath ht '("a" "b" 5)))
      (cf-assert-false! "hpath-neg" (%hpath ht '("a" "b" -1))))
    (cf-assert-true!  "strip-m"  (equal? (%strip-trailing-slash "http://x///") "http://x"))
    (cf-assert-true!  "strip-1"  (equal? (%strip-trailing-slash "/") "/"))
    (cf-assert-true!  "strip-0"  (equal? (%strip-trailing-slash "plain") "plain"))
    (let ((flat (hash ("k" 1)))
          (domd (hash ("decode" (hash ("x" 2))) ("routing" (hash ("y" 3))))))
      (cf-assert-eq!   "norm-nil" (length (%normalize-dynamic-config-domains 'bad)) 0)
      (cf-assert-true! "norm-flt" (equal? (caar (%normalize-dynamic-config-domains flat)) "serving"))
      (cf-assert-eq!   "norm-dom" (length (%normalize-dynamic-config-domains domd)) 2))
    (let ((ix (%compose-interface-sexp '(config-interface (version 1)) '(("decode" . "decode.json")))))
      (cf-assert-eq! "comp-tag" (car ix) 'config-interface)
      (cf-assert-eq! "comp-len" (length ix) 3))

    ;; 4. Live temp-dir scaffold + load + advancing mtime + malformed interface.ss fault accounting + traversal block
    (let ((tdir (string-append "/tmp/kont-fixture-conf-" (number->string (##os-getpid)) "-" (number->string (random-integer 1000000)))))
      (create-directory* tdir)
      (dynamic-wind
        void
        (lambda ()
          (reset-scenario-suite-fixture-fault-count!)
          (cf-assert-eq! "fault-0" (scenario-suite-fixture-fault-count) 0)
          ;; Scaffold S-exp suite + case + dynamic config
          (scaffold-scenario-fixture-suite!
            tdir
            '(live-suite "suite-alpha" (title "Alpha") (model "m1"))
            (hash ("serving" (hash ("max_tokens" 64))))
            (list (cons "case-01.ss"
                        '(test-case "c1"
                           (title "C1")
                           (endpoint "/v1/chat/completions")
                           (conversation-id "conv-alpha-1")
                           (prompt "hi")
                           (assertions ((kind "http-status") (expected 200) (contrast "alt-hyp")))))))
          (let* ((man (load-scenario-fixture-suite tdir))
                 (cs  (scenario-suite-manifest-cases man))
                 (c1  (car cs))
                 (a1  (car (scenario-case-spec-assertions c1))))
            (cf-assert-true! "load-id"   (equal? (scenario-suite-manifest-suite-id man) "suite-alpha"))
            (cf-assert-eq!   "load-nc"   (length cs) 1)
            (cf-assert-true! "load-conv" (equal? (scenario-case-spec-conversation-id c1) "conv-alpha-1"))
            (cf-assert-true! "load-ctr"  (equal? (scenario-assertion-spec-contrast a1) "alt-hyp")))
          ;; Advancing mtime + malformed interface.ss increments atomic fault counter
          (let ((ifile (path-expand "interface.ss" tdir)))
            (%atomic-write-advancing-mtime! ifile (lambda (p) (display "(config-interface (ok 1))" p)))
            (let ((snap1 (%snapshot-config-dir tdir)))
              (cf-assert-true! "snap-ok" (and (car snap1) (pair? (cdr snap1)))))
            (%atomic-write-string! ifile "(unclosed-form")
            (let ((snap2 (%snapshot-config-dir tdir)))
              (cf-assert-true!  "snap-exists" (car snap2))
              (cf-assert-false! "snap-bad"    (cdr snap2))
              (cf-assert-eq!    "fault-inc"   (scenario-suite-fixture-fault-count) 1)))
          (reset-scenario-suite-fixture-fault-count!)
          (cf-assert-eq! "fault-rst" (scenario-suite-fixture-fault-count) 0)
          ;; Fail-closed traversal rejection in scaffold & load
          (cf-assert-true! "scaf-trav"
            (%raises? (lambda ()
                        (scaffold-scenario-fixture-suite!
                          tdir '(live-suite "s") #f '(("../evil.ss" . (test-case "x")))))))
          (let ((bad-dir (path-expand "bad-suite" tdir)))
            (create-directory* bad-dir)
            (%atomic-write-sexp! (path-expand "suite.ss" bad-dir)
              '(live-suite "bad" (dynamic-config-file "../escape.json")))
            (cf-assert-true! "load-trav" (%raises? (lambda () (load-scenario-fixture-suite bad-dir))))))
        (lambda ()
          (with-catch (lambda (_e) (void)) (lambda () (delete-file-or-directory tdir #t)))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true!  "p8-sealed" (scenario-suite-fixture-sealed?))
    (cf-assert-true!  "p8-dom"    (scenario-known-config-domain? (if (fx= (fxand (fx+ wid iter) 1) 0) "serving" "decode")))
    (cf-assert-false! "p8-trav"   (scenario-fixture-relpath-safe? "../secret.json"))
    (cf-assert-true!  "p8-safe"   (scenario-fixture-relpath-safe? "cases/c1.ss")))

  check-state!:
  (lambda (st tag)
    (let ((doms  (cf-state-int  st "knownDomains"))
          (ld    (cf-state-int  st "loadedCount"))
          (flt   (cf-state-int  st "faultCount"))
          (trav? (cf-state-bool st "pathTraversalObserved"))
          (seal? (cf-state-bool st "fixtureSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":doms") doms 6)
      (cf-assert-true!  (string-append tag ":nonneg") (and (fx>= ld 0) (fx>= flt 0)))
      (cf-assert-false! (string-append tag ":no-trav") trav?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (scenario-suite-fixture-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdTestingScenarioSuiteFixtureSafetySpec. args))
