;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/continuation/features/think-trap/governor.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/continuation/features/think-trap/types
        :tao3k/kontinuum/runtime/continuation/features/think-trap/governor)

(include "conformance-funflow-runner.ss")

(.def (RuntimeThinkTrapGovernorSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-think-trap-governor-safety"
  source-path:          "runtime/continuation/features/think-trap/governor.ss"
  boundary-probe-id:    "runtime-think-trap-governor-safety:bounds"
  concurrency-probe-id: "runtime-think-trap-governor-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed invariants, constants, O(1) mode/slot LUTs
    (cf-assert-true!  "gov-sealed"   (think-trap-governor-sealed?))
    (cf-assert-eq!    "slot-count"   +think-trap-slot-count+ 9)
    (cf-assert-eq!    "bgt-cap"      +think-max-budget-cap+ 4096)
    (cf-assert-eq!    "k-cap"        +think-max-stable-k-cap+ 16)
    (cf-assert-true!  "slot-0"       (think-trap-slot-valid? 0))
    (cf-assert-true!  "slot-8"       (think-trap-slot-valid? 8))
    (cf-assert-false! "slot-neg"     (think-trap-slot-valid? -1))
    (cf-assert-false! "slot-9"       (think-trap-slot-valid? 9))
    (cf-assert-false! "slot-str"     (think-trap-slot-valid? "0"))
    (cf-assert-true!  "mode-loss"    (think-trap-mode-known? 'exact-lossless))
    (cf-assert-true!  "mode-sc"      (think-trap-mode-known? 'certified-shortcircuit))
    (cf-assert-false! "mode-bogus"   (think-trap-mode-known? 'unsafe-mode))
    (cf-assert-false! "mode-str"     (think-trap-mode-known? "exact-lossless"))

    ;; 2. Telemetry slot bounds & metrics reporting
    (reset-think-trap-metrics!)
    (think-trap-telemetry-inc! 0)
    (cf-assert-true!  "slot-inc-neg" (cf-rejects-error? (lambda () (think-trap-telemetry-inc! -1))))
    (cf-assert-true!  "slot-inc-9"   (cf-rejects-error? (lambda () (think-trap-telemetry-inc! 9))))
    (let ((mh (think-trap-metrics-hash)))
      (cf-assert-eq!  "m-probes"     (hash-ref mh "step_probes") 1)
      (cf-assert-true! "m-six-guard" (hash-ref mh "six_guard_required")))

    ;; 3. Policy envelope validation & fail-closed request overrides
    (let ((p-lo (make-exact-lossless-think-policy 32 3))
          (p-hi (make-certified-shortcircuit-think-policy 4096 16)))
      (cf-assert-eq! "p-lo-mode"     (think-trap-policy-mode p-lo) 'exact-lossless)
      (cf-assert-eq! "p-hi-bgt"      (think-trap-policy-min-think-budget p-hi) 4096)
      (cf-assert-eq! "p-hi-k"        (think-trap-policy-min-stable-k p-hi) 16))
    (cf-assert-true! "pol-bgt-31"    (cf-rejects-error? (lambda () (make-exact-lossless-think-policy 31 3))))
    (cf-assert-true! "pol-bgt-4097"  (cf-rejects-error? (lambda () (make-exact-lossless-think-policy 4097 3))))
    (cf-assert-true! "pol-k-2"       (cf-rejects-error? (lambda () (make-exact-lossless-think-policy 32 2))))
    (cf-assert-true! "pol-k-17"      (cf-rejects-error? (lambda () (make-exact-lossless-think-policy 32 17))))
    (cf-assert-true! "pol-bad-mode"  (cf-rejects-error? (lambda () (validate-think-trap-policy! (make-think-trap-policy 'bad 32 3 #t)))))
    (cf-assert-true! "pol-no-6g"     (cf-rejects-error? (lambda () (validate-think-trap-policy! (make-think-trap-policy 'exact-lossless 32 3 #f)))))
    (let ((r-ok  (resolve-think-trap-policy-for-request
                   (hash ("thinking_mode" "certified_shortcircuit")
                         ("think_min_budget" 64)
                         ("think_stable_convergence_k" 4))))
          (r-bad (resolve-think-trap-policy-for-request
                   (hash ("thinking_mode" "certified-shortcircuit")
                         ("think_min_budget" 16))))
          (r-unk (resolve-think-trap-policy-for-request
                   (hash ("thinking_mode" "turbo-bypass")))))
      (cf-assert-eq! "req-ok-mode"   (think-trap-policy-mode r-ok) 'certified-shortcircuit)
      (cf-assert-eq! "req-ok-bgt"    (think-trap-policy-min-think-budget r-ok) 64)
      (cf-assert-eq! "req-ok-k"      (think-trap-policy-min-stable-k r-ok) 4)
      (cf-assert-eq! "req-bad-fc"    (think-trap-policy-mode r-bad) 'exact-lossless)
      (cf-assert-eq! "req-unk-fc"    (think-trap-policy-mode r-unk) 'exact-lossless))

    ;; 4. Six-guard Marlin receipt constructor & verifier
    (cf-assert-true! "rcpt-empty-id"  (cf-rejects-error? (lambda () (make-certified-think-fact-receipt "" "subj" "fact" 1 10 10))))
    (cf-assert-true! "rcpt-neg-gen"   (cf-rejects-error? (lambda () (make-certified-think-fact-receipt "r1" "subj" "fact" -1 10 10))))
    (cf-assert-true! "rcpt-neg-vt"    (cf-rejects-error? (lambda () (make-certified-think-fact-receipt "r1" "subj" "fact" 1 -1 10))))
    (let* ((good  (make-certified-think-fact-receipt "r1" "subj" "v=42" 5 10 20))
           (taint (make-certified-think-fact-receipt "r2" "subj" "v=42" 5 10 20 #f #t #t))
           (unaut (make-certified-think-fact-receipt "r3" "subj" "v=42" 5 10 20 #t #f #t))
           (dirty (make-certified-think-fact-receipt "r4" "subj" "v=42" 5 10 20 #t #t #f))
           (forged (make-think-fact-receipt "r5" "subj" "v=42" #t #t 5 10 20 #t "marlin-six-guard-sha256:0000"))
           (v-ok  (verify-think-fact-six-guard good "subj" 5 20 10 20 '()))
           (v-sub (verify-think-fact-six-guard good "other" 5 20 10 20 '()))
           (v-tnt (verify-think-fact-six-guard taint "subj" 5 20 10 20 '()))
           (v-aut (verify-think-fact-six-guard unaut "subj" 5 20 10 20 '()))
           (v-gen (verify-think-fact-six-guard good "subj" 6 20 10 20 '()))
           (v-ret (verify-think-fact-six-guard good "subj" 5 21 10 20 '()))
           (v-con (verify-think-fact-six-guard dirty "subj" 5 20 10 20 '()))
           (v-ev  (verify-think-fact-six-guard good "subj" 5 20 10 20 (list '#("subj" -1 20))))
           (v-dig (verify-think-fact-six-guard forged "subj" 5 20 10 20 '()))
           (v-neg (verify-think-fact-six-guard good "subj" -1 20 10 20 '())))
      (cf-assert-true!  "v-ok-adm"   (think-fact-verdict-admitted? v-ok))
      (cf-assert-eq!    "v-ok-rsn"   (think-fact-verdict-reason v-ok) 'admitted)
      (cf-assert-eq!    "v-sub-rsn"  (think-fact-verdict-reason v-sub) 'invalid-receipt)
      (cf-assert-eq!    "v-tnt-rsn"  (think-fact-verdict-reason v-tnt) 'tainted)
      (cf-assert-eq!    "v-aut-rsn"  (think-fact-verdict-reason v-aut) 'unauthorized)
      (cf-assert-eq!    "v-gen-rsn"  (think-fact-verdict-reason v-gen) 'asp-gen-stale)
      (cf-assert-eq!    "v-ret-rsn"  (think-fact-verdict-reason v-ret) 'knowledge-time-retracted)
      (cf-assert-eq!    "v-con-rsn"  (think-fact-verdict-reason v-con) 'bitemporal-cone-dirty)
      (cf-assert-eq!    "v-ev-rsn"   (think-fact-verdict-reason v-ev)  'bitemporal-cone-dirty)
      (cf-assert-eq!    "v-dig-rsn"  (think-fact-verdict-reason v-dig) 'digest-mismatch)
      (cf-assert-eq!    "v-neg-rsn"  (think-fact-verdict-reason v-neg) 'invalid-receipt))

    ;; 5. Triple-barrier convergence gate, useful-yield check, and session
    (let ((p-loss (make-exact-lossless-think-policy 32 3))
          (p-sc   (make-certified-shortcircuit-think-policy 32 3)))
      (cf-assert-true!  "gate-neg"   (cf-rejects-error? (lambda () (evaluate-think-convergence-gate p-sc -1 3 0))))
      (cf-assert-eq!    "gate-loss"  (think-convergence-decision-reason (evaluate-think-convergence-gate p-loss 64 5 0)) 'lossless-firewall)
      (cf-assert-eq!    "gate-bgt"   (think-convergence-decision-reason (evaluate-think-convergence-gate p-sc 31 5 0)) 'below-min-think-budget)
      (cf-assert-eq!    "gate-stab"  (think-convergence-decision-reason (evaluate-think-convergence-gate p-sc 32 2 0)) 'answer-not-converged)
      (cf-assert-eq!    "gate-trap"  (think-convergence-decision-reason (evaluate-think-convergence-gate p-sc 32 3 1)) 'open-fact-traps-pending)
      (let ((d-go (evaluate-think-convergence-gate p-sc 32 3 0)))
        (cf-assert-true! "gate-go-fc" (think-convergence-decision-force-close-think? d-go))
        (cf-assert-eq!   "gate-go-ac" (think-convergence-decision-action d-go) 'force-close-think-r1-hard))
      (cf-assert-true!  "yield-ok"   (think-shortcircuit-improves-useful-yield? 10 5 4))
      (cf-assert-true!  "yield-all"  (think-shortcircuit-improves-useful-yield? 10 10 4))
      (cf-assert-false! "yield-over" (think-shortcircuit-improves-useful-yield? 10 11 4))
      (cf-assert-false! "yield-zero" (think-shortcircuit-improves-useful-yield? 10 0 4))
      (cf-assert-false! "yield-noan" (think-shortcircuit-improves-useful-yield? 10 5 0))
      (let ((sess (make-initial-think-trap-session p-sc)))
        (think-trap-session-record-step! sess 'ans-A)
        (think-trap-session-record-step! sess 'ans-A)
        (cf-assert-eq!  "sess-stab"  (think-trap-session-stable-count sess) 2)
        (cf-assert-true! "sess-neg"  (cf-rejects-error? (lambda () (think-trap-session-record-shortcircuit! sess 'done -1 2))))
        (think-trap-session-record-shortcircuit! sess 'triple-barrier-satisfied 32 3)
        (cf-assert-true! "sess-cls"  (think-trap-session-closed-think? sess)))))

  state-check!:
  (lambda (st _idx)
    (let* ((sc  (cf-jint  (cf-jref st "slotCount")))
           (bf  (cf-jint  (cf-jref st "budgetFloor")))
           (kf  (cf-jint  (cf-jref st "stableKFloor")))
           (bad (cf-jbool (cf-jref st "badInputAdmitted")))
           (se  (cf-jbool (cf-jref st "governorSealed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-bad"    bad)
      (cf-assert-true!  "st-sealed"    (and se (think-trap-governor-sealed?)))
      (cf-assert-eq!    "st-sc"        sc +think-trap-slot-count+)
      (cf-assert-eq!    "st-bf"        bf +think-min-budget-floor+)
      (cf-assert-eq!    "st-kf"        kf +think-min-stable-k-floor+)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((pol (make-certified-shortcircuit-think-policy 32 3))
           (dec (evaluate-think-convergence-gate pol (fx+ 32 (fxmodulo (fx+ wid it) 4)) 3 0)))
      (cf-assert-true! "w-sealed" (think-trap-governor-sealed?))
      (cf-assert-true! "w-go"     (think-convergence-decision-force-close-think? dec))
      (cf-assert-true! "w-yield"  (think-shortcircuit-improves-useful-yield? 32 8 16))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((bad (cf-jbool (cf-jref final-st "badInputAdmitted"))))
      (cf-assert-true!  "atk-bad-flag" bad)
      (cf-assert-false! "atk-slot-oob" (think-trap-slot-valid? 9))
      (cf-assert-true!  "atk-slot-rej" (cf-rejects-error? (lambda () (think-trap-telemetry-inc! -1))))
      (cf-assert-true!  "atk-rcpt-rej" (cf-rejects-error? (lambda () (make-certified-think-fact-receipt "" "s" "f" 0 0 0)))))))

(def (main . args)
  (conformance-funflow-main! RuntimeThinkTrapGovernorSafetySpec. args))
