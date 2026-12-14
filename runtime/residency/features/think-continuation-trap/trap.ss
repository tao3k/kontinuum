;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/think-continuation-trap/trap
;;; Feature:   ThinkContinuationTrapGovernor (Thin Algebraic-Effect Leaf Adapter)
;;;
;;; Thin serving-plane algebraic-effect leaf adapter over the authoritative
;;; `(continuation +think-trap)` Yuanxu Feature (`runtime/continuation/features/think-trap/`):
;;;   - Delegates policy validation, Dynamic Config & request resolution,
;;;     six-guard Marlin causal-bypass receipt verification, triple-barrier
;;;     convergence gating, session state, `ThinkTrapGovernorIface`, and 128B
;;;     `still` telemetry directly to `(continuation +think-trap)`.
;;;   - Mounts compile-time certified delimited-continuation effects
;;;     (`with-certified-effects`: `think-step-probe`, `think-fact-trap`,
;;;     `think-force-close`) and `run-governed-think-loop!`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO vendor coupling, ZERO HTTP
;;; imports, ZERO raw mutex locks, ZERO `Any`.

(import "./types.ss"
        :std/interface
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/continuation/features/think-trap/types
        :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-governor
                 exec-residency-live-think-step-budget))

(export
        (interface-out ThinkContinuationTrapIface)
        make-think-continuation-trap-iface
  ;; Re-exported runtime `(continuation +think-trap)` Feature contracts & policy
  (import: :tao3k/kontinuum/runtime/continuation/features/think-trap/types)
  (import: :tao3k/kontinuum/runtime/continuation/features/think-trap/governor)

  ;; Compile-time certified effect manifest
  +think-trap-effects-manifest+

  ;; Algebraic effect performers, certified handler combinator, and governed loop
  perform-think-fact-trap!
  perform-think-step-probe!
  perform-think-force-close!
  with-think-continuation-trap-effects
  run-governed-think-loop!

  ;; Declarative POO serving governor prototype
  ThinkContinuationTrapGovernor.)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Compile-Time Certified Delimited-Continuation Effect Bus
;; ============================================================================

(def (perform-think-fact-trap! (subject-key       : :string)
                               (query-vt          : :fixnum)
                               (query-kt          : :fixnum)
                               (bitemporal-events : :list := '()))
  (perform! 'think-fact-trap
            (make-think-fact-trap-effect subject-key query-vt query-kt bitemporal-events)))

(def (perform-think-step-probe! (token-id : :fixnum) hidden-summary)
  (perform! 'think-step-probe
            (make-think-step-probe-effect token-id hidden-summary)))

(def (perform-think-force-close! (close-text   : :string)
                                 (reason       : :symbol)
                                 (think-steps  : :fixnum)
                                 (stable-count : :fixnum))
  (perform! 'think-force-close
            (make-think-force-close-effect close-text reason think-steps stable-count)))

;; Compile-time statically verified KUse manifest:
;;   - `think-step-probe`  -> `'tail-resumptive` (zero continuation capture)
;;   - `think-fact-trap`   -> `'one-shot` (linear delimited continuation suspend/resume)
;;   - `think-force-close` -> `'abort-only` (zero-capture prompt termination)
(def +think-trap-effects-manifest+
  (certified-effects-manifest
    ((think-step-probe (req k)
       (resume-effect-k! k req))
     (think-fact-trap (req k)
       (let ((res (resume-effect-k! k req)))
         res))
     (think-force-close (req k)
       req))))

(def (%resolve-fact-trap-in-session! (sess        : think-trap-session)
                                     oracle
                                     (req         : think-fact-trap-effect)
                                     (on-open-hook : :t := #f))
  => think-fact-verdict
  (think-trap-telemetry-inc! 6)
  (using ((s sess :- think-trap-session)
          (r req  :- think-fact-trap-effect))
    (set! s.open-fact-traps (fx+ s.open-fact-traps 1))
    (with-cleanup-fast
      (set! s.open-fact-traps (fx- s.open-fact-traps 1))
      (when (procedure? on-open-hook)
        (on-open-hook sess))
      (using (o oracle :- ThinkFactOracleIface)
        (let* ((rcpt      (o.query-fact-receipt r.subject-key r.query-vt r.query-kt))
               (cur-gen   (o.current-asp-generation))
               (latest-kt (o.latest-knowledge-time r.subject-key))
               (verdict   (if (not rcpt)
                            (make-think-fact-verdict #f 'oracle-miss "")
                            (verify-think-fact-six-guard
                              rcpt r.subject-key cur-gen latest-kt
                              r.query-vt r.query-kt r.bitemporal-events))))
          (think-trap-session-record-fact-verdict! sess r.subject-key verdict))))))

(def (with-think-continuation-trap-effects (sess         : think-trap-session)
                                           oracle
                                           probe
                                           (on-close-fn  : :procedure)
                                           (thunk        : :procedure)
                                           (on-open-hook : :t := #f))
  (using (p probe :- ThinkConvergenceProbeIface)
    (with-certified-effects
      ((think-step-probe (req k)
         (let* ((r    (:- req think-step-probe-effect))
                (step (fx+ (think-trap-session-think-steps sess) 1))
                (vote (p.probe-answer-vote step (think-step-probe-effect-hidden-summary r)))
                (dec  (think-trap-session-record-step! sess vote)))
           (resume-effect-k! k dec)))
       (think-fact-trap (req k)
         (let* ((r       (:- req think-fact-trap-effect))
                (verdict (%resolve-fact-trap-in-session! sess oracle r on-open-hook))
                (res     (resume-effect-k! k verdict)))
           res))
       (think-force-close (req k)
         (let ((r (:- req think-force-close-effect)))
           (think-trap-session-record-shortcircuit!
             sess
             (think-force-close-effect-reason r)
             (think-force-close-effect-think-steps r)
             (think-force-close-effect-stable-count r))
           (on-close-fn r))))
      (thunk))))

;; ============================================================================
;; 2. High-Level Platform-Agnostic Governed `<think>` Execution Loop
;; ============================================================================

;; `step-producer` takes `(step-idx injected-facts-list)` and returns:
;;   - `#f`                                    -> natural `</think>` / EOS
;;   - `(list 'token tok-id hidden-summary)`   -> normal thinking token step
;;   - `(list 'fact-trap subj q-vt q-kt evts)` -> mid-`<think>` fact syscall
(def (run-governed-think-loop! (pol           : think-trap-policy)
                               oracle
                               probe
                               (step-producer : :procedure)
                               (max-steps     : :fixnum := 512)
                               (on-open-hook  : :t := #f))
  => think-turn-outcome
  (let ((sess   (make-initial-think-trap-session pol))
        (tokens '()))
    (with-think-continuation-trap-effects
      sess
      oracle
      probe
      (lambda (close-req)
        (using ((s sess :- think-trap-session)
                (c close-req :- think-force-close-effect))
          (make-think-turn-outcome
            'certified-shortcircuit
            #t
            c.close-text
            s.think-steps
            s.stable-count
            s.open-fact-traps
            s.facts-injected
            s.facts-declined
            (reverse tokens)
            (reverse s.injected-facts)
            (reverse s.audit-trail))))
      (lambda ()
        (let ((eff-max-steps (exec-residency-live-think-step-budget max-steps)))
          (let lp ((iter 0))
            (if (fx>= iter eff-max-steps)
              (using (s sess :- think-trap-session)
                (make-think-turn-outcome
                  'natural-complete
                  #f
                  ""
                  s.think-steps
                  s.stable-count
                  s.open-fact-traps
                  s.facts-injected
                  s.facts-declined
                  (reverse tokens)
                  (reverse s.injected-facts)
                  (reverse s.audit-trail)))
              (let ((ev (step-producer iter (think-trap-session-injected-facts sess))))
                (cond
                 ((not ev)
                  (using (s sess :- think-trap-session)
                    (make-think-turn-outcome
                      'natural-complete
                      #f
                      ""
                      s.think-steps
                      s.stable-count
                      s.open-fact-traps
                      s.facts-injected
                      s.facts-declined
                      (reverse tokens)
                      (reverse s.injected-facts)
                      (reverse s.audit-trail))))
                 ((and (pair? ev) (eq? (car ev) 'fact-trap))
                  (let ((subj   (list-ref ev 1))
                        (q-vt   (list-ref ev 2))
                        (q-kt   (list-ref ev 3))
                        (events (if (fx>= (length ev) 5) (list-ref ev 4) '())))
                    (perform-think-fact-trap! subj q-vt q-kt events)
                    (lp (fx+ iter 1))))
                 ((and (pair? ev) (eq? (car ev) 'token))
                  (let* ((tok (list-ref ev 1))
                         (hid (if (fx>= (length ev) 3) (list-ref ev 2) #f))
                         (dec (perform-think-step-probe! tok hid)))
                    (set! tokens (cons tok tokens))
                    (when (think-convergence-decision-force-close-think? dec)
                      (let ((close-txt (ascent-format-clean-think-close)))
                        (perform-think-force-close!
                          close-txt
                          (think-convergence-decision-reason dec)
                          (think-convergence-decision-think-steps dec)
                          (think-convergence-decision-stable-count dec))))
                    (lp (fx+ iter 1))))
                 (else
                  (error "run-governed-think-loop!: unexpected step event" ev))))))))
      on-open-hook)))

;; ============================================================================
;; 3. Declarative POO Serving Governor Prototype
;; ============================================================================

(.def ThinkContinuationTrapGovernor.
  feature-name:                     'think-continuation-trap-governor
  authority-module:                 'runtime/continuation/features/think-trap/governor
  feature-id:                       'think-trap
  default-exact-lossless?:          #t
  min-think-budget:                 +think-min-budget-floor+
  min-stable-convergence-k:         +think-min-stable-k-floor+
  six-guard-fact-receipt-required?: #t
  make-default-policy:              make-exact-lossless-think-policy
  make-shortcircuit-policy:         make-certified-shortcircuit-think-policy
  resolve-request-policy:           resolve-think-trap-policy-for-request
  verify-fact-receipt:              verify-think-fact-six-guard
  evaluate-convergence:             evaluate-think-convergence-gate
  governor-iface:                   default-think-trap-governor-iface
  run-think-loop!:                  run-governed-think-loop!)

(defstruct %think-continuation-trap-adapter () final: #t)

(defmethod {perform-fact-trap! %think-continuation-trap-adapter}
  (lambda (_self subject-key query-vt query-kt bitemporal-events)
    (perform-think-fact-trap! subject-key query-vt query-kt bitemporal-events)))
(defmethod {perform-step-probe! %think-continuation-trap-adapter}
  (lambda (_self token-id hidden-summary)
    (perform-think-step-probe! token-id hidden-summary)))
(defmethod {perform-force-close! %think-continuation-trap-adapter}
  (lambda (_self close-text reason think-steps stable-count)
    (perform-think-force-close! close-text reason think-steps stable-count)))
(defmethod {with-trap-effects %think-continuation-trap-adapter}
  (lambda (_self sess oracle probe on-close-fn thunk on-open-hook)
    (with-think-continuation-trap-effects sess oracle probe on-close-fn thunk on-open-hook)))
(defmethod {run-governed-loop! %think-continuation-trap-adapter}
  (lambda (_self pol oracle probe step-producer max-steps on-open-hook)
    (run-governed-think-loop! pol oracle probe step-producer max-steps on-open-hook)))

(def (make-think-continuation-trap-iface)
  (ThinkContinuationTrapIface (make-%think-continuation-trap-adapter)))
