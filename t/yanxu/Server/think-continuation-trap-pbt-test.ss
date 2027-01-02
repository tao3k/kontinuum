;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Delimited-Continuation `<think>` Trap Governor, Six-Guard Marlin Causal-Bypass
;;; Fact Syscall, Triple-Barrier Convergence & Dynamic Config Property-Based Suite.

(import :std/test
        :std/interface
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/continuation/features/think-trap/types
        :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
        :tao3k/kontinuum/runtime/continuation/features/think-trap/objects
        (prefix-in :tao3k/kontinuum/runtime/continuation/features/think-trap/interface tt-feat-)
        (prefix-in :tao3k/kontinuum/runtime/continuation/features/think-trap/interface tt-feat-)
        :tao3k/kontinuum/runtime/residency/features/think-continuation-trap/trap
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
                 make-sync-buffer-span-emitter-iface)
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router
        :tao3k/kontinuum/server/http-plane/metrics-routes
        (only-in "../../../dev/check-actuator-boundary.ss"
                 assert-pure-scheme-control-plane-boundary!))

(export think-continuation-trap-pbt-test)

(def (%lcg-next (st : :fixnum)) => :fixnum
  (:- (modulo (+ (* st 1103515245) 12345) 2147483648) :fixnum))

(def (%raises? thunk) => :boolean
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (%string-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (fx> nlen hlen)
      #f
      (let lp ((i 0))
        (cond
         ((fx> (fx+ i nlen) hlen) #f)
         ((string=? (substring hay i (fx+ i nlen)) needle) #t)
         (else (lp (fx+ i 1))))))))

(def think-continuation-trap-pbt-test
  (test-suite "think-continuation-trap-pbt"

    ;; ------------------------------------------------------------------------
    ;; 1. Compile-Time Certified Manifest, POO Contract & Pure-Scheme Boundary
    ;; ------------------------------------------------------------------------
    (test-case "compile-time certified manifest, POO governor & pure-scheme boundary"
      (let* ((manifest +think-trap-effects-manifest+)
             (dkind    (cdr (assq 'dispatch-kind manifest)))
             (modes    (cdr (assq 'modes manifest))))
        (check dkind => 'full)
        (check (cdr (assq 'think-step-probe modes))  => 'tail-resumptive)
        (check (cdr (assq 'think-fact-trap modes))   => 'one-shot)
        (check (cdr (assq 'think-force-close modes)) => 'abort-only)
        (check (.@ ThinkContinuationTrapGovernor. default-exact-lossless?) => #t)
        (check (.@ ThinkContinuationTrapGovernor. min-think-budget) => 32)
        (check (.@ ThinkContinuationTrapGovernor. min-stable-convergence-k) => 3)
        (check (.@ ThinkContinuationTrapGovernor. six-guard-fact-receipt-required?) => #t)
        (assert-pure-scheme-control-plane-boundary!
          "runtime/residency/features/think-continuation-trap/trap.ss")))

    ;; ------------------------------------------------------------------------
    ;; 2. Lossless Firewall & 200-Trial Randomized Triple-Barrier PBT
    ;; ------------------------------------------------------------------------
    (test-case "default exact-lossless firewall and randomized triple-barrier convergence PBT"
      (reset-think-trap-metrics!)
      (let ((lossless-pol (make-exact-lossless-think-policy))
            (opt-in-pol   (make-certified-shortcircuit-think-policy 32 3)))
        ;; Invalid policy envelopes MUST fail closed.
        (check (%raises? (lambda () (validate-think-trap-policy!
                                      (make-think-trap-policy 'reckless-cut 32 3 #t)))) => #t)
        (check (%raises? (lambda () (make-certified-shortcircuit-think-policy 16 3))) => #t)
        (check (%raises? (lambda () (make-certified-shortcircuit-think-policy 32 2))) => #t)
        (check (%raises? (lambda () (validate-think-trap-policy!
                                      (make-think-trap-policy 'certified-shortcircuit 32 3 #f)))) => #t)

        ;; 200 randomized trials checking lossless firewall + exact triple-barrier equivalence.
        (let lp ((trial 0) (st 20260409))
          (when (fx< trial 200)
            (let* ((st1   (%lcg-next st))
                   (steps (fxmodulo (fxarithmetic-shift-right st1 8) 96))
                   (st2   (%lcg-next st1))
                   (stab  (fxmodulo (fxarithmetic-shift-right st2 8) 7))
                   (st3   (%lcg-next st2))
                   (traps (fxmodulo (fxarithmetic-shift-right st3 8) 3))
                   (d-loss (evaluate-think-convergence-gate lossless-pol steps stab traps))
                   (d-opt  (evaluate-think-convergence-gate opt-in-pol steps stab traps))
                   (expect-cut? (and (fx>= steps 32) (fx>= stab 3) (fx= traps 0))))
              ;; Lossless mode NEVER cuts any trajectory.
              (check (think-convergence-decision-force-close-think? d-loss) => #f)
              (check (think-convergence-decision-reason d-loss) => 'lossless-firewall)
              ;; Opt-in mode cuts IF AND ONLY IF all 3 barriers hold simultaneously.
              (check (think-convergence-decision-force-close-think? d-opt) => expect-cut?)
              (cond
               (expect-cut?
                (check (think-convergence-decision-action d-opt) => 'force-close-think-r1-hard)
                (check (think-convergence-decision-reason d-opt) => 'triple-barrier-satisfied))
               ((fx< steps 32)
                (check (think-convergence-decision-reason d-opt) => 'below-min-think-budget))
               ((fx< stab 3)
                (check (think-convergence-decision-reason d-opt) => 'answer-not-converged))
               (else
                (check (think-convergence-decision-reason d-opt) => 'open-fact-traps-pending)))
              (lp (fx+ trial 1) st3))))

        ;; Conservation check: positive redundant think savings strictly improve useful share.
        (check (think-shortcircuit-improves-useful-yield? 128 96 32) => #t)
        (check (think-shortcircuit-improves-useful-yield? 128 0 32)  => #f)
        (check (think-shortcircuit-improves-useful-yield? 128 129 32) => #f)
        (check (think-shortcircuit-improves-useful-yield? 128 64 0) => #f)))

    ;; ------------------------------------------------------------------------
    ;; 3. Six-Guard Marlin Causal-Bypass Fact Syscall Adversarial Matrix
    ;; ------------------------------------------------------------------------
    (test-case "six-guard Marlin causal-bypass fact receipt rejects every single violation"
      (let* ((good (make-certified-think-fact-receipt
                     "rcpt-1" "fact:order-status" "order=shipped" 7 10 20))
             ;; Guard 1: taint violation
             (bad-taint (make-certified-think-fact-receipt
                          "rcpt-2" "fact:order-status" "order=shipped" 7 10 20 #f #t #t))
             ;; Guard 2: unauthorized violation
             (bad-auth (make-certified-think-fact-receipt
                         "rcpt-3" "fact:order-status" "order=shipped" 7 10 20 #t #f #t))
             ;; Guard 3: stale ASP generation
             (bad-gen (make-certified-think-fact-receipt
                        "rcpt-4" "fact:order-status" "order=shipped" 6 10 20))
             ;; Guard 5a: dirty cone flag
             (bad-cone (make-certified-think-fact-receipt
                         "rcpt-5" "fact:order-status" "order=shipped" 7 10 20 #t #t #f))
             ;; Guard 6: tampered digest
             (bad-dig (make-think-fact-receipt
                        "rcpt-6" "fact:order-status" "order=shipped"
                        #t #t 7 10 20 #t "marlin-six-guard-sha256:tampered")))
        ;; Valid receipt with historical non-invalidating event passes cleanly.
        (let ((v-ok (verify-think-fact-six-guard
                      good "fact:order-status" 7 20 15 25
                      (list (vector "fact:order-status" 5 10)))))
          (check (think-fact-verdict-admitted? v-ok) => #t)
          (check (think-fact-verdict-reason v-ok) => 'admitted)
          (check (think-fact-verdict-injected-text v-ok) => "order=shipped"))

        ;; Guard 1: tainted
        (let ((v (verify-think-fact-six-guard bad-taint "fact:order-status" 7 20 15 25)))
          (check (think-fact-verdict-admitted? v) => #f)
          (check (think-fact-verdict-reason v) => 'tainted))

        ;; Guard 2: unauthorized
        (let ((v (verify-think-fact-six-guard bad-auth "fact:order-status" 7 20 15 25)))
          (check (think-fact-verdict-admitted? v) => #f)
          (check (think-fact-verdict-reason v) => 'unauthorized))

        ;; Guard 3: stale ASP generation
        (let ((v (verify-think-fact-six-guard bad-gen "fact:order-status" 7 20 15 25)))
          (check (think-fact-verdict-admitted? v) => #f)
          (check (think-fact-verdict-reason v) => 'asp-gen-stale))

        ;; Guard 4: late knowledgeTime retraction (latest-kt = 21 > sealed-kt = 20)
        (let ((v (verify-think-fact-six-guard good "fact:order-status" 7 21 15 25)))
          (check (think-fact-verdict-admitted? v) => #f)
          (check (think-fact-verdict-reason v) => 'knowledge-time-retracted))

        ;; Guard 5a: cone-clean? = #f
        (let ((v (verify-think-fact-six-guard bad-cone "fact:order-status" 7 20 15 25)))
          (check (think-fact-verdict-admitted? v) => #f)
          (check (think-fact-verdict-reason v) => 'bitemporal-cone-dirty))

        ;; Guard 5b: live bi-temporal invalidating mutation inside (sealed -> query) cone
        (let ((v (verify-think-fact-six-guard
                   good "fact:order-status" 7 20 15 25
                   (list (vector "fact:order-status" 12 22)))))
          (check (think-fact-verdict-admitted? v) => #f)
          (check (think-fact-verdict-reason v) => 'bitemporal-cone-dirty))

        ;; Guard 5c: malformed event fails closed
        (let ((v (verify-think-fact-six-guard
                   good "fact:order-status" 7 20 15 25
                   (list 'malformed-event))))
          (check (think-fact-verdict-admitted? v) => #f)
          (check (think-fact-verdict-reason v) => 'bitemporal-cone-dirty))

        ;; Guard 6: tampered digest & mismatched subject key
        (let ((v1 (verify-think-fact-six-guard bad-dig "fact:order-status" 7 20 15 25))
              (v2 (verify-think-fact-six-guard good "fact:other-subject" 7 20 15 25)))
          (check (think-fact-verdict-admitted? v1) => #f)
          (check (think-fact-verdict-reason v1) => 'digest-mismatch)
          (check (think-fact-verdict-admitted? v2) => #f)
          (check (think-fact-verdict-reason v2) => 'invalid-receipt))))

    ;; ------------------------------------------------------------------------
    ;; 4. Live SRFI-226 Continuation Trap, Open-Trap Barrier & Clean Recovery
    ;; ------------------------------------------------------------------------
    (test-case "live delimited continuation trap enforces open-trap barrier and resumes cleanly"
      (reset-think-trap-metrics!)
      (let* ((pol (make-certified-shortcircuit-think-policy 32 3))
             (observed-open-trap-block? #f)
             (oracle
              (make-closure-think-fact-oracle-iface
                (lambda (subj _qvt _qkt)
                  (cond
                   ((string=? subj "fact:tainted-one")
                    (make-certified-think-fact-receipt
                      "r-bad" subj "poison=1" 5 10 10 #f #t #t))
                   ((string=? subj "fact:clean-one")
                    (make-certified-think-fact-receipt
                      "r-ok" subj "verified=42" 5 10 10 #t #t #t))
                   (else #f)))
                (lambda () 5)
                (lambda (_subj) 10)))
             ;; Keep answer oscillating until step 34 so we reach step 35 right before convergence,
             ;; fire two mid-<think> fact traps (1 tainted + 1 clean), then converge on step 37!
             (probe
              (make-closure-think-convergence-probe-iface
                (lambda (step _hid)
                  (cond
                   ((fx< step 34) (if (fx= (fxmodulo step 2) 0) 'cand-a 'cand-b))
                   (else 'final-answer-42)))))
             (outcome
              (run-governed-think-loop!
                pol
                oracle
                probe
                (lambda (iter _injected)
                  (cond
                   ((fx= iter 35) (list 'fact-trap "fact:tainted-one" 12 12 '()))
                   ((fx= iter 36) (list 'fact-trap "fact:clean-one" 12 12 '()))
                   ((fx< iter 60) (list 'token (fx+ 1000 iter) 'hid))
                   (else #f)))
                128
                (lambda (sess)
                  ;; While the one-shot SRFI-226 continuation is parked in-flight,
                  ;; `open-fact-traps` MUST be 1 and convergence MUST be blocked!
                  (when (fx>= (think-trap-session-think-steps sess) 32)
                    (let ((mid-dec (evaluate-think-convergence-gate
                                     (think-trap-session-policy sess)
                                     40 5 (think-trap-session-open-fact-traps sess))))
                      (when (and (not (think-convergence-decision-force-close-think? mid-dec))
                                 (eq? (think-convergence-decision-reason mid-dec) 'open-fact-traps-pending))
                        (set! observed-open-trap-block? #t))))))))
        (check observed-open-trap-block? => #t)
        (check (think-turn-outcome-status outcome) => 'certified-shortcircuit)
        (check (think-turn-outcome-closed-via-shortcircuit? outcome) => #t)
        (check (%string-contains? (think-turn-outcome-close-text outcome) "</think>") => #t)
        (check (think-turn-outcome-open-fact-traps outcome) => 0)
        ;; Tainted trap declined without polluting `injected-facts`; clean trap injected!
        (check (think-turn-outcome-facts-declined outcome) => 1)
        (check (think-turn-outcome-facts-injected outcome) => 1)
        (check (think-turn-outcome-injected-facts outcome) => '(("fact:clean-one" . "verified=42")))
        ;; Converged at step 36 (steps 34, 35, 36 voted 'final-answer-42 -> stable-count == 3).
        (check (think-turn-outcome-think-steps outcome) => 36)
        (check (think-turn-outcome-stable-count outcome) => 3)))

    ;; ------------------------------------------------------------------------
    ;; 5. Lossless vs. Certified-Shortcircuit & Oscillating Trace Protection
    ;; ------------------------------------------------------------------------
    (test-case "lossless keeps full trace, shortcircuit cuts redundant tail, oscillation never cuts"
      (let* ((oracle (make-closure-think-fact-oracle-iface
                       (lambda (_s _v _k) #f) (lambda () 1) (lambda (_s) 1)))
             (stable-probe (make-closure-think-convergence-probe-iface
                             (lambda (step _h) (if (fx>= step 20) 'ans-99 #f))))
             (osc-probe (make-closure-think-convergence-probe-iface
                          (lambda (step _h) (if (fx= (fxmodulo step 2) 0) 'ans-a 'ans-b))))
             (producer (lambda (iter _inj)
                         (if (fx< iter 80) (list 'token (fx+ 2000 iter) 'h) #f)))
             (out-lossless (run-governed-think-loop!
                             (make-exact-lossless-think-policy) oracle stable-probe producer 128))
             (out-short    (run-governed-think-loop!
                             (make-certified-shortcircuit-think-policy 32 3) oracle stable-probe producer 128))
             (out-osc      (run-governed-think-loop!
                             (make-certified-shortcircuit-think-policy 32 3) oracle osc-probe producer 128)))
        ;; Lossless mode: zero trajectory edits (all 80 steps).
        (check (think-turn-outcome-closed-via-shortcircuit? out-lossless) => #f)
        (check (think-turn-outcome-think-steps out-lossless) => 80)
        ;; Certified shortcircuit: exits cleanly at min-think-budget = 32 (48 steps saved!).
        (check (think-turn-outcome-closed-via-shortcircuit? out-short) => #t)
        (check (think-turn-outcome-think-steps out-short) => 32)
        (check (think-shortcircuit-improves-useful-yield? 80 (fx- 80 32) 24) => #t)
        ;; Oscillating hard reasoning: NEVER truncated prematurely (all 80 steps preserved).
        (check (think-turn-outcome-closed-via-shortcircuit? out-osc) => #f)
        (check (think-turn-outcome-think-steps out-osc) => 80)))

    ;; ------------------------------------------------------------------------
    ;; 6. Live Dynamic Config (`serving:` Domain) Hot-Reload & Rollback
    ;; ------------------------------------------------------------------------
    (test-case "Dynamic Config serving domain defaults exact-lossless, hot-reloads & rejects invalid modes"
      (let* ((rt   (make-dynamic-config-runtime))
             (d0   (dynamic-config-active-desc rt 'serving))
             (pol0 (think-trap-policy-from-serving-desc d0)))
        (check (host-symbiotic-serving-desc-thinking-mode d0) => 'exact-lossless)
        (check (host-symbiotic-serving-desc-think-min-budget d0) => 32)
        (check (host-symbiotic-serving-desc-think-stable-convergence-k d0) => 3)
        (check (think-trap-policy-mode pol0) => 'exact-lossless)

        ;; Valid opt-in JSON hot-reload updates serving domain cleanly.
        (let-values (((ok? _gen _err)
                      (dynamic-config-reload-json!
                        rt 'serving
                        "{\"thinking-mode\": \"certified-shortcircuit\", \"think-min-budget\": 40, \"think-stable-convergence-k\": 4}")))
          (check ok? => #t)
          (let* ((d1   (dynamic-config-active-desc rt 'serving))
                 (pol1 (think-trap-policy-from-serving-desc d1)))
            (check (think-trap-policy-mode pol1) => 'certified-shortcircuit)
            (check (think-trap-policy-min-think-budget pol1) => 40)
            (check (think-trap-policy-min-stable-k pol1) => 4)))

        ;; Adversarial invalid thinking-mode / below-floor budget MUST fail closed!
        (let-values (((ok-bad1 _g1 _e1)
                      (dynamic-config-reload-json!
                        rt 'serving "{\"thinking-mode\": \"unconstrained-cut\"}"))
                     ((ok-bad2 _g2 _e2)
                      (dynamic-config-reload-json!
                        rt 'serving "{\"think-min-budget\": 8}"))
                     ((ok-bad3 _g3 _e3)
                      (dynamic-config-reload-json!
                        rt 'serving "{\"think-stable-convergence-k\": 1}")))
          (check ok-bad1 => #f)
          (check ok-bad2 => #f)
          (check ok-bad3 => #f)
          ;; Active policy remains intact after rejected patches.
          (check (host-symbiotic-serving-desc-thinking-mode
                   (dynamic-config-active-desc rt 'serving)) => 'certified-shortcircuit))

        ;; Rollback restores default exact-lossless firewall cleanly.
        (let-values (((rb-ok? _g _m) (dynamic-config-rollback! rt 'serving)))
          (check rb-ok? => #t)
          (check (host-symbiotic-serving-desc-thinking-mode
                   (dynamic-config-active-desc rt 'serving)) => 'exact-lossless))))

    ;; ------------------------------------------------------------------------
    ;; 7. Yuanxu Feature `(continuation +think-trap)` Contract & Interface Closure
    ;; ------------------------------------------------------------------------
    (test-case "Yuanxu Feature (continuation +think-trap) refines scope, dispatches via ThinkTrapGovernorIface & honors pure-Scheme boundary"
      (let* ((refined ((.@ tt-feat-Feature refine) (.o)))
             (feat    (.@ refined think-trap))
             (gov-obj (.@ feat governor))
             (gov-if  default-think-trap-governor-iface))
        (check (element? ThinkTrapFeatureScopeType refined) => #t)
        (check (.@ feat feature) => 'think-trap)
        (check (.@ gov-obj authority-module) => 'runtime/continuation/features/think-trap/governor)
        (check (.@ gov-obj default-exact-lossless?) => #t)
        (check (ThinkTrapGovernorIface? gov-if) => #t)
        (using (g gov-if :- ThinkTrapGovernorIface)
          (let* ((pol  (:- (g.active-policy) think-trap-policy))
                 (sess (:- (g.open-session pol) think-trap-session))
                 (dec  (:- (g.record-step! sess 'ans-a) think-convergence-decision))
                 (mh   (g.metrics-hash)))
            (check (think-trap-policy-mode pol) => 'exact-lossless)
            (check (think-convergence-decision-force-close-think? dec) => #f)
            (check (hash-get mh "authority") => "runtime/continuation/features/think-trap")
            (check (hash-get mh "six_guard_required") => #t)))
        (assert-pure-scheme-control-plane-boundary!
          "runtime/continuation/features/think-trap/types.ss")
        (assert-pure-scheme-control-plane-boundary!
          "runtime/continuation/features/think-trap/governor.ss")
        (assert-pure-scheme-control-plane-boundary!
          "runtime/continuation/features/think-trap/objects.ss")
        (assert-pure-scheme-control-plane-boundary!
          "runtime/continuation/features/think-trap/interface.ss")))

    ;; ------------------------------------------------------------------------
    ;; 8. Live Platform-Agnostic HTTP Serving Turn & `/metrics` Prometheus Closure
    ;; ------------------------------------------------------------------------
    (test-case "live HTTP governed think turn honors lossless default, opt-in shortcircuit, fail-closed overrides & Prometheus exposition"
      (reset-think-trap-metrics!)
      (let* ((oracle (make-closure-think-fact-oracle-iface
                       (lambda (_s _v _k) #f) (lambda () 1) (lambda (_s) 1)))
             (probe  (make-closure-think-convergence-probe-iface
                       (lambda (step _h) (if (fx>= step 20) 'ans-42 #f))))
             (producer (lambda (iter _inj)
                         (if (fx< iter 64) (list 'token (fx+ 3000 iter) 'h) #f)))
             (render (lambda (out)
                       (if (think-turn-outcome-closed-via-shortcircuit? out)
                         (string-append "<think>done" (think-turn-outcome-close-text out) "42")
                         "<think>full</think>42")))
             (mk-sse (lambda (_w _cap) (make-sync-buffer-span-emitter-iface)))
             (wm-fn  (lambda (_raw) 0))
             (captured-json '())
             (write-json! (lambda (_resp _status obj)
                            (set! captured-json (cons obj captured-json))
                            (void)))
             (begin-sse! (lambda (_resp) 'mock-writer)))
        ;; Invalid request override fails closed to `'exact-lossless`!
        (let ((bad-pol (epistemic-extract-think-trap-policy
                         (hash ("thinking_mode" "certified-shortcircuit")
                               ("think_min_budget" 8)))))
          (check (think-trap-policy-mode bad-pol) => 'exact-lossless))
        ;; Default request (`{}`) preserves full 64-step lossless trace.
        (let-values (((out-loss pay-loss)
                      (serve-openai-governed-think-turn!
                        'mock-resp (hash) #t #f "req-tt-1" "mock-model"
                        oracle probe producer render mk-sse wm-fn
                        128 default-think-trap-governor-iface begin-sse! write-json!)))
          (check (think-turn-outcome-closed-via-shortcircuit? out-loss) => #f)
          (check (think-turn-outcome-think-steps out-loss) => 64)
          (check (hash-get (hash-get pay-loss "kontinuum_think_trap") "mode") => "exact-lossless")
          (check (hash-get (hash-get pay-loss "kontinuum_think_trap") "closed_via_shortcircuit") => #f))
        ;; Opt-in `'certified-shortcircuit` cuts cleanly at step 32 and exposes live telemetry + Prometheus lines.
        (let-values (((out-sc pay-sc)
                      (serve-openai-governed-think-turn!
                        'mock-resp
                        (hash ("thinking_mode" "certified-shortcircuit")
                              ("think_min_budget" 32)
                              ("think_stable_convergence_k" 3))
                        #t #f "req-tt-2" "mock-model"
                        oracle probe producer render mk-sse wm-fn
                        128 default-think-trap-governor-iface begin-sse! write-json!)))
          (check (think-turn-outcome-closed-via-shortcircuit? out-sc) => #t)
          (check (think-turn-outcome-think-steps out-sc) => 32)
          (check (hash-get (hash-get pay-sc "kontinuum_think_trap") "mode") => "certified-shortcircuit")
          (check (hash-get (hash-get pay-sc "kontinuum_think_trap") "closed_via_shortcircuit") => #t)
          (let* ((mh    (think-trap-metrics-hash))
                 (lines (build-std-telemetry-prometheus-metrics))
                 (has-tt? (let lp ((xs lines))
                            (cond
                             ((null? xs) #f)
                             ((and (string? (car xs))
                                   (%string-contains? (car xs) "think_trap_shortcircuits_issued"))
                              #t)
                             (else (lp (cdr xs)))))))
            (check (hash-get mh "shortcircuits_issued") => 1)
            (check (fx>= (hash-get mh "step_probes") 96) => #t)
            (check has-tt? => #t)))))))
