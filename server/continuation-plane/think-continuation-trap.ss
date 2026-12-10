;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/continuation-plane/think-continuation-trap
;;; Feature:   ThinkContinuationTrapGovernor
;;;
;;; Platform-agnostic delimited-continuation `<think>` trap governor, six-guard
;;; Marlin causal-bypass fact syscall verifier, and triple-barrier convergence
;;; policy for reasoning streams:
;;;   1. Default Lossless Firewall: `thinking-mode = 'exact-lossless` strictly
;;;      prohibits trajectory edits (`0` forced `</think>` cuts).
;;;   2. Opt-In Triple-Barrier Convergence Gate (`'certified-shortcircuit`):
;;;      emits a clean `</think>` boundary ONLY when all three barriers hold
;;;      simultaneously:
;;;        (a) `think-steps >= min-think-budget` (`>= 32`),
;;;        (b) `stable-count >= min-stable-k` (`>= 3` consecutive identical
;;;            answer-head votes), AND
;;;        (c) `open-fact-traps == 0` (zero unresolved fact syscalls).
;;;   3. Six-Guard Marlin Causal-Bypass Fact Syscall Receipt:
;;;      every mid-`<think>` continuation trap injecting a symbolic fact checks
;;;      all six guards (`taint-clean?`, `authorized?`, exact `asp-gen` match,
;;;      `latest-kt <= sealed-kt`, bi-temporal causal-cone cleanliness via
;;;      `event-invalidates-since?`, and tamper-evident SHA-256 receipt seal).
;;;      Any violation fails closed and resumes normal reasoning without
;;;      poisoning KV context.
;;;   4. Compile-Time Certified Algebraic Effects (`with-certified-effects`):
;;;      - `think-step-probe`  (`'tail-resumptive`, zero continuation capture)
;;;      - `think-fact-trap`   (`'one-shot` delimited continuation suspend/resume)
;;;      - `think-force-close` (`'abort-only`, clean `<think>` prompt exit)
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO vendor coupling, ZERO HTTP
;;; imports, ZERO raw mutex locks, ZERO `Any`.

(import :std/interface
        (only-in :std/crypto/digest sha256)
        (only-in :std/encoding/hex hex-encode)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/reasoning/temporal-causality/bitemporal-cone-eval
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/continuation-plane/effect-syntax
        (only-in :tao3k/kontinuum/runtime/residency/features/execution-residency/governor
                 exec-residency-live-think-step-budget))

(export
  ;; Constants
  +think-min-budget-floor+
  +think-min-stable-k-floor+
  +think-trap-effects-manifest+

  ;; Platform-agnostic backend interfaces
  ThinkFactOracleIface
  ThinkConvergenceProbeIface
  (struct-out closure-think-fact-oracle)
  make-closure-think-fact-oracle-iface
  (struct-out closure-think-convergence-probe)
  make-closure-think-convergence-probe-iface

  ;; Policy, receipts, verdicts, effects, and turn state
  (struct-out think-trap-policy)
  (struct-out think-fact-receipt)
  (struct-out think-fact-verdict)
  (struct-out think-convergence-decision)
  (struct-out think-fact-trap-effect)
  (struct-out think-step-probe-effect)
  (struct-out think-force-close-effect)
  (struct-out think-trap-session)
  (struct-out think-turn-outcome)

  ;; Policy constructors and Dynamic Config bridge
  make-exact-lossless-think-policy
  make-certified-shortcircuit-think-policy
  validate-think-trap-policy!
  think-trap-policy-from-serving-desc
  active-think-trap-policy

  ;; Six-guard Marlin causal-bypass verifier
  compute-think-fact-receipt-digest
  make-certified-think-fact-receipt
  verify-think-fact-six-guard

  ;; Pure triple-barrier convergence gate and useful-yield conservation check
  evaluate-think-convergence-gate
  think-shortcircuit-improves-useful-yield?

  ;; Stateful session helpers
  make-initial-think-trap-session
  think-trap-session-record-step!
  think-trap-session-evaluate-convergence

  ;; Algebraic effect performers, certified handler combinator, and governed loop
  perform-think-fact-trap!
  perform-think-step-probe!
  perform-think-force-close!
  with-think-continuation-trap-effects
  run-governed-think-loop!

  ;; POO prototype and 128B `still` telemetry
  ThinkContinuationTrapGovernor.
  default-think-trap-telemetry-sink
  ThinkTrapTelemetryCollector.
  think-trap-metrics
  reset-think-trap-metrics!)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Constants & 128B `still` Telemetry Sink
;; ============================================================================

(def +think-min-budget-floor+   32)
(def +think-min-stable-k-floor+ 3)

;; Telemetry slots:
;;   0 = step-probes        1 = shortcircuits-issued    2 = lossless-blocks
;;   3 = budget-blocks      4 = convergence-blocks      5 = open-trap-blocks
;;   6 = fact-traps-fired   7 = facts-injected          8 = facts-declined
(def default-think-trap-telemetry-sink
  (make-still-telemetry-sink
    16
    '(think-trap-step-probes
      think-trap-shortcircuits-issued
      think-trap-lossless-blocks
      think-trap-budget-blocks
      think-trap-convergence-blocks
      think-trap-open-trap-blocks
      think-trap-fact-traps-fired
      think-trap-facts-injected
      think-trap-facts-declined)))

(.def (ThinkTrapTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'think-continuation-trap-telemetry
  implementation-name: 'still-slab-backed-think-continuation-trap-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-think-trap-telemetry-sink)

(def (%tt-inc! (slot : :fixnum)) => :void
  (telemetry-sink-record-slot! default-think-trap-telemetry-sink slot 1)
  (void))

(def (reset-think-trap-metrics!) => :void
  (telemetry-sink-reset! default-think-trap-telemetry-sink)
  (void))

(def (think-trap-metrics) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-think-trap-telemetry-sink idx)))
                s))))
    (list (cons 'step-probes          (rd 0))
          (cons 'shortcircuits-issued (rd 1))
          (cons 'lossless-blocks      (rd 2))
          (cons 'budget-blocks        (rd 3))
          (cons 'convergence-blocks   (rd 4))
          (cons 'open-trap-blocks     (rd 5))
          (cons 'fact-traps-fired     (rd 6))
          (cons 'facts-injected       (rd 7))
          (cons 'facts-declined       (rd 8)))))

;; ============================================================================
;; 2. Platform-Agnostic Interfaces (Zero Backend / HTTP Coupling)
;; ============================================================================

;; Abstract symbolic fact oracle (e.g., ASP + Marlin bi-temporal store or mock).
(interface ThinkFactOracleIface
  (query-fact-receipt subject-key query-vt query-kt)
  (current-asp-generation) => :fixnum
  (latest-knowledge-time subject-key) => :fixnum)

;; Abstract answer-head convergence probe (decoupled from any compute backend).
(interface ThinkConvergenceProbeIface
  (probe-answer-vote think-step hidden-summary))

(defstruct closure-think-fact-oracle
  ((query-fn  : :procedure)
   (gen-fn    : :procedure)
   (kt-fn     : :procedure))
  final: #t)

(defmethod {query-fact-receipt closure-think-fact-oracle}
  (lambda (self subject-key query-vt query-kt)
    ((closure-think-fact-oracle-query-fn self) subject-key query-vt query-kt)))

(defmethod {current-asp-generation closure-think-fact-oracle}
  (lambda (self)
    (:- ((closure-think-fact-oracle-gen-fn self)) :fixnum)))

(defmethod {latest-knowledge-time closure-think-fact-oracle}
  (lambda (self subject-key)
    (:- ((closure-think-fact-oracle-kt-fn self) subject-key) :fixnum)))

(def (make-closure-think-fact-oracle-iface (query-fn : :procedure)
                                           (gen-fn   : :procedure)
                                           (kt-fn    : :procedure))
  (ThinkFactOracleIface (make-closure-think-fact-oracle query-fn gen-fn kt-fn)))

(defstruct closure-think-convergence-probe
  ((probe-fn : :procedure))
  final: #t)

(defmethod {probe-answer-vote closure-think-convergence-probe}
  (lambda (self think-step hidden-summary)
    ((closure-think-convergence-probe-probe-fn self) think-step hidden-summary)))

(def (make-closure-think-convergence-probe-iface (probe-fn : :procedure))
  (ThinkConvergenceProbeIface (make-closure-think-convergence-probe probe-fn)))

;; ============================================================================
;; 3. Typed `final: #t` Policy, Receipt, Verdict, Effect & Session Records
;; ============================================================================

(defstruct think-trap-policy
  ((mode               : :symbol)   ;; 'exact-lossless | 'certified-shortcircuit
   (min-think-budget   : :fixnum)   ;; >= 32
   (min-stable-k       : :fixnum)   ;; >= 3
   (require-six-guard? : :boolean)) ;; strictly #t
  transparent: #t
  final: #t)

(defstruct think-fact-receipt
  ((receipt-id   : :string)
   (subject-key  : :string)
   (fact-text    : :string)
   (taint-clean? : :boolean)
   (authorized?  : :boolean)
   (asp-gen      : :fixnum)
   (sealed-vt    : :fixnum)
   (sealed-kt    : :fixnum)
   (cone-clean?  : :boolean)
   (digest       : :string))
  transparent: #t
  final: #t)

(defstruct think-fact-verdict
  ((admitted?     : :boolean)
   (reason        : :symbol)
   (injected-text : :string))
  transparent: #t
  final: #t)

(defstruct think-convergence-decision
  ((force-close-think? : :boolean)
   (action             : :symbol)   ;; 'continue | 'force-close-think-r1-hard
   (reason             : :symbol)
   (think-steps        : :fixnum)
   (stable-count       : :fixnum)
   (open-fact-traps    : :fixnum))
  transparent: #t
  final: #t)

(defstruct think-fact-trap-effect
  ((subject-key       : :string)
   (query-vt          : :fixnum)
   (query-kt          : :fixnum)
   (bitemporal-events : :list))
  final: #t)

(defstruct think-step-probe-effect
  ((token-id       : :fixnum)
   (hidden-summary : :t))
  final: #t)

(defstruct think-force-close-effect
  ((close-text   : :string)
   (reason       : :symbol)
   (think-steps  : :fixnum)
   (stable-count : :fixnum))
  final: #t)

(defstruct think-trap-session
  ((policy               : think-trap-policy)
   (think-steps          : :fixnum)
   (stable-count         : :fixnum)
   (last-vote            : :t)
   (open-fact-traps      : :fixnum)
   (shortcircuits-issued : :fixnum)
   (facts-injected       : :fixnum)
   (facts-declined       : :fixnum)
   (closed-think?        : :boolean)
   (injected-facts       : :list)
   (audit-trail          : :list))
  final: #t)

(defstruct think-turn-outcome
  ((status                  : :symbol)  ;; 'natural-complete | 'certified-shortcircuit
   (closed-via-shortcircuit? : :boolean)
   (close-text              : :string)
   (think-steps             : :fixnum)
   (stable-count            : :fixnum)
   (open-fact-traps         : :fixnum)
   (facts-injected          : :fixnum)
   (facts-declined          : :fixnum)
   (emitted-tokens          : :list)
   (injected-facts          : :list)
   (audit-trail             : :list))
  transparent: #t
  final: #t)

;; ============================================================================
;; 4. Policy Constructors, Validation & Dynamic Config Bridge
;; ============================================================================

(def (validate-think-trap-policy! (pol : think-trap-policy)) => think-trap-policy
  (using (p pol :- think-trap-policy)
    (unless (or (eq? p.mode 'exact-lossless)
                (eq? p.mode 'certified-shortcircuit))
      (error "think-trap-policy: mode must be 'exact-lossless or 'certified-shortcircuit" p.mode))
    (unless (and (fx>= p.min-think-budget +think-min-budget-floor+)
                 (fx<= p.min-think-budget 4096))
      (error "think-trap-policy: min-think-budget violates [32, 4096]" p.min-think-budget))
    (unless (and (fx>= p.min-stable-k +think-min-stable-k-floor+)
                 (fx<= p.min-stable-k 16))
      (error "think-trap-policy: min-stable-k violates [3, 16]" p.min-stable-k))
    (unless (eq? p.require-six-guard? #t)
      (error "think-trap-policy: six-guard fact verification cannot be disabled" p.require-six-guard?))
    pol))

(def (make-exact-lossless-think-policy (min-budget : :fixnum := +think-min-budget-floor+)
                                       (min-k      : :fixnum := +think-min-stable-k-floor+))
  => think-trap-policy
  (validate-think-trap-policy!
    (make-think-trap-policy 'exact-lossless min-budget min-k #t)))

(def (make-certified-shortcircuit-think-policy (min-budget : :fixnum := +think-min-budget-floor+)
                                               (min-k      : :fixnum := +think-min-stable-k-floor+))
  => think-trap-policy
  (validate-think-trap-policy!
    (make-think-trap-policy 'certified-shortcircuit min-budget min-k #t)))

(def (think-trap-policy-from-serving-desc (desc : host-symbiotic-serving-desc))
  => think-trap-policy
  (validate-think-trap-policy!
    (make-think-trap-policy
      (host-symbiotic-serving-desc-thinking-mode desc)
      (host-symbiotic-serving-desc-think-min-budget desc)
      (host-symbiotic-serving-desc-think-stable-convergence-k desc)
      #t)))

(def (active-think-trap-policy) => think-trap-policy
  (validate-think-trap-policy!
    (make-think-trap-policy
      (active-serve-thinking-mode 'exact-lossless)
      (active-serve-think-min-budget +think-min-budget-floor+)
      (active-serve-think-stable-convergence-k +think-min-stable-k-floor+)
      #t)))

;; ============================================================================
;; 5. Six-Guard Marlin Causal-Bypass Fact Syscall Verifier
;; ============================================================================

(def (compute-think-fact-receipt-digest (receipt-id  : :string)
                                        (subject-key : :string)
                                        (fact-text   : :string)
                                        (asp-gen     : :fixnum)
                                        (sealed-vt   : :fixnum)
                                        (sealed-kt   : :fixnum))
  => :string
  (string-append
    "marlin-six-guard-sha256:"
    (hex-encode
      (sha256
        (string->utf8
          (call-with-output-string
            (lambda (p)
              (write (list receipt-id subject-key fact-text asp-gen sealed-vt sealed-kt) p))))))))

(def (make-certified-think-fact-receipt (receipt-id   : :string)
                                        (subject-key  : :string)
                                        (fact-text    : :string)
                                        (asp-gen      : :fixnum)
                                        (sealed-vt    : :fixnum)
                                        (sealed-kt    : :fixnum)
                                        (taint-clean? : :boolean := #t)
                                        (authorized?  : :boolean := #t)
                                        (cone-clean?  : :boolean := #t))
  => think-fact-receipt
  (make-think-fact-receipt
    receipt-id
    subject-key
    fact-text
    taint-clean?
    authorized?
    asp-gen
    sealed-vt
    sealed-kt
    cone-clean?
    (compute-think-fact-receipt-digest
      receipt-id subject-key fact-text asp-gen sealed-vt sealed-kt)))

(def (%bitemporal-events-invalidate? (subject-key : :string)
                                     (sealed-vt   : :fixnum)
                                     (sealed-kt   : :fixnum)
                                     (query-vt    : :fixnum)
                                     (query-kt    : :fixnum)
                                     (events      : :list))
  => :boolean
  (let lp ((xs events))
    (if (null? xs)
      #f
      (let ((ev (car xs)))
        (cond
         ((and (vector? ev) (fx>= (vector-length ev) 3))
          (let ((ek    (vector-ref ev 0))
                (ev-vt (vector-ref ev 1))
                (ev-kt (vector-ref ev 2)))
            (if (and (string? ek)
                     (string=? ek subject-key)
                     (fixnum? ev-vt)
                     (fixnum? ev-kt)
                     (event-invalidates-since? sealed-vt sealed-kt query-vt query-kt ev-vt ev-kt))
              #t
              (lp (cdr xs)))))
         (else
          ;; Unknown event shape fails closed so malformed logs never bypass cone checks.
          #t))))))

;; Verifies all six Marlin causal-bypass guards before mid-`<think>` injection:
;;   G1: `taint-clean?` is strictly `#t`
;;   G2: `authorized?` is strictly `#t`
;;   G3: `asp-gen == cur-asp-gen` and `asp-gen >= 0`
;;   G4: `latest-kt <= sealed-kt` (rejects late knowledgeTime retractions)
;;   G5: `cone-clean?` is `#t` AND zero bi-temporal events invalidate the cone
;;   G6: SHA-256 receipt seal matches canonical payload & non-empty subject/fact
(def (verify-think-fact-six-guard receipt
                                  (expected-subject : :string)
                                  (cur-asp-gen      : :fixnum)
                                  (latest-kt        : :fixnum)
                                  (query-vt         : :fixnum)
                                  (query-kt         : :fixnum)
                                  (events           : :list := '()))
  => think-fact-verdict
  (cond
   ((not (think-fact-receipt? receipt))
    (make-think-fact-verdict #f 'invalid-receipt ""))
   (else
    (using (r receipt :- think-fact-receipt)
      (cond
       ((or (fx= (string-length r.receipt-id) 0)
            (fx= (string-length r.subject-key) 0)
            (fx= (string-length r.fact-text) 0)
            (not (string=? r.subject-key expected-subject)))
        (make-think-fact-verdict #f 'invalid-receipt ""))
       ((not r.taint-clean?)
        (make-think-fact-verdict #f 'tainted ""))
       ((not r.authorized?)
        (make-think-fact-verdict #f 'unauthorized ""))
       ((or (fx< r.asp-gen 0) (not (fx= r.asp-gen cur-asp-gen)))
        (make-think-fact-verdict #f 'asp-gen-stale ""))
       ((fx> latest-kt r.sealed-kt)
        (make-think-fact-verdict #f 'knowledge-time-retracted ""))
       ((or (not r.cone-clean?)
            (%bitemporal-events-invalidate?
              r.subject-key r.sealed-vt r.sealed-kt query-vt query-kt events))
        (make-think-fact-verdict #f 'bitemporal-cone-dirty ""))
       ((not (string=? r.digest
                       (compute-think-fact-receipt-digest
                         r.receipt-id r.subject-key r.fact-text
                         r.asp-gen r.sealed-vt r.sealed-kt)))
        (make-think-fact-verdict #f 'digest-mismatch ""))
       (else
        (make-think-fact-verdict #t 'admitted r.fact-text)))))))

;; ============================================================================
;; 6. Pure Triple-Barrier Convergence Gate & Conservation Law
;; ============================================================================

(def (evaluate-think-convergence-gate (pol             : think-trap-policy)
                                      (think-steps     : :fixnum)
                                      (stable-count    : :fixnum)
                                      (open-fact-traps : :fixnum))
  => think-convergence-decision
  (validate-think-trap-policy! pol)
  (using (p pol :- think-trap-policy)
    (cond
     ((eq? p.mode 'exact-lossless)
      (%tt-inc! 2)
      (make-think-convergence-decision
        #f 'continue 'lossless-firewall think-steps stable-count open-fact-traps))
     ((fx< think-steps p.min-think-budget)
      (%tt-inc! 3)
      (make-think-convergence-decision
        #f 'continue 'below-min-think-budget think-steps stable-count open-fact-traps))
     ((fx< stable-count p.min-stable-k)
      (%tt-inc! 4)
      (make-think-convergence-decision
        #f 'continue 'answer-not-converged think-steps stable-count open-fact-traps))
     ((not (fx= open-fact-traps 0))
      (%tt-inc! 5)
      (make-think-convergence-decision
        #f 'continue 'open-fact-traps-pending think-steps stable-count open-fact-traps))
     (else
      (make-think-convergence-decision
        #t 'force-close-think-r1-hard 'triple-barrier-satisfied
        think-steps stable-count open-fact-traps)))))

;; Formal conservation check: eliminating `n-saved` redundant thinking tokens
;; strictly lowers total emitted tokens and raises useful-answer token share.
(def (think-shortcircuit-improves-useful-yield? (n-think : :fixnum)
                                                (n-saved : :fixnum)
                                                (n-ans   : :fixnum))
  => :boolean
  (if (and (fx> n-saved 0) (fx<= n-saved n-think) (fx> n-ans 0))
    (let ((total-before (fx+ n-think n-ans))
          (total-after  (fx+ (fx- n-think n-saved) n-ans)))
      (and (fx< total-after total-before)
           (< (* n-ans total-after) (* n-ans total-before))))
    #f))

;; ============================================================================
;; 7. Stateful Per-Turn Governor Session
;; ============================================================================

(def (make-initial-think-trap-session (pol : think-trap-policy))
  => think-trap-session
  (validate-think-trap-policy! pol)
  (make-think-trap-session pol 0 0 #f 0 0 0 0 #f '() '()))

(def (think-trap-session-record-step! (sess : think-trap-session)
                                      vote)
  => think-convergence-decision
  (%tt-inc! 0)
  (using (s sess :- think-trap-session)
    (set! s.think-steps (fx+ s.think-steps 1))
    (cond
     ((not vote)
      (set! s.last-vote #f)
      (set! s.stable-count 0))
     ((and s.last-vote (equal? vote s.last-vote))
      (set! s.stable-count (fx+ s.stable-count 1)))
     (else
      (set! s.last-vote vote)
      (set! s.stable-count 1)))
    (evaluate-think-convergence-gate
      s.policy s.think-steps s.stable-count s.open-fact-traps)))

(def (think-trap-session-evaluate-convergence (sess : think-trap-session))
  => think-convergence-decision
  (using (s sess :- think-trap-session)
    (evaluate-think-convergence-gate
      s.policy s.think-steps s.stable-count s.open-fact-traps)))

;; ============================================================================
;; 8. Compile-Time Certified Delimited-Continuation Effect Bus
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

(def (%resolve-fact-trap-in-session! (sess   : think-trap-session)
                                     oracle
                                     (req    : think-fact-trap-effect)
                                     (on-open-hook : :t := #f))
  => think-fact-verdict
  (%tt-inc! 6)
  (using ((s sess :- think-trap-session)
          (r req  :- think-fact-trap-effect))
    (set! s.open-fact-traps (fx+ s.open-fact-traps 1))
    (with-cleanup-fast
      (set! s.open-fact-traps (fx- s.open-fact-traps 1))
      (when (procedure? on-open-hook)
        (on-open-hook sess))
      (let* ((rcpt      (&ThinkFactOracleIface-query-fact-receipt
                          oracle r.subject-key r.query-vt r.query-kt))
             (cur-gen   (&ThinkFactOracleIface-current-asp-generation oracle))
             (latest-kt (&ThinkFactOracleIface-latest-knowledge-time oracle r.subject-key))
             (verdict   (if (not rcpt)
                          (make-think-fact-verdict #f 'oracle-miss "")
                          (verify-think-fact-six-guard
                            rcpt r.subject-key cur-gen latest-kt
                            r.query-vt r.query-kt r.bitemporal-events))))
        (if (think-fact-verdict-admitted? verdict)
          (begin
            (%tt-inc! 7)
            (set! s.facts-injected (fx+ s.facts-injected 1))
            (set! s.injected-facts
                  (cons (cons r.subject-key (think-fact-verdict-injected-text verdict))
                        s.injected-facts))
            (set! s.audit-trail
                  (cons (list 'fact-injected r.subject-key 'admitted) s.audit-trail)))
          (begin
            (%tt-inc! 8)
            (set! s.facts-declined (fx+ s.facts-declined 1))
            (set! s.audit-trail
                  (cons (list 'fact-declined r.subject-key (think-fact-verdict-reason verdict))
                        s.audit-trail))))
        verdict))))

(def (with-think-continuation-trap-effects (sess         : think-trap-session)
                                           oracle
                                           probe
                                           (on-close-fn  : :procedure)
                                           (thunk        : :procedure)
                                           (on-open-hook : :t := #f))
  (with-certified-effects
    ((think-step-probe (req k)
       (let* ((r    (:- req think-step-probe-effect))
              (step (fx+ (think-trap-session-think-steps sess) 1))
              (vote (&ThinkConvergenceProbeIface-probe-answer-vote
                      probe step (think-step-probe-effect-hidden-summary r)))
              (dec  (think-trap-session-record-step! sess vote)))
         (resume-effect-k! k dec)))
     (think-fact-trap (req k)
       (let* ((r       (:- req think-fact-trap-effect))
              (verdict (%resolve-fact-trap-in-session! sess oracle r on-open-hook))
              (res     (resume-effect-k! k verdict)))
         res))
     (think-force-close (req k)
       (let ((r (:- req think-force-close-effect)))
         (%tt-inc! 1)
         (using (s sess :- think-trap-session)
           (set! s.shortcircuits-issued (fx+ s.shortcircuits-issued 1))
           (set! s.closed-think? #t)
           (set! s.audit-trail
                 (cons (list 'think-shortcircuit
                             (think-force-close-effect-reason r)
                             (think-force-close-effect-think-steps r)
                             (think-force-close-effect-stable-count r))
                       s.audit-trail)))
         (on-close-fn r))))
    (thunk)))

;; ============================================================================
;; 9. High-Level Platform-Agnostic Governed `<think>` Execution Loop
;; ============================================================================

;; `step-producer` takes `(step-idx injected-facts-list)` and returns:
;;   - `#f`                                  -> natural `</think>` / EOS
;;   - `(list 'token tok-id hidden-summary)` -> normal thinking token step
;;   - `(list 'fact-trap subj q-vt q-kt events)` -> mid-`<think>` fact syscall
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
;; 10. Declarative POO Governor Prototype
;; ============================================================================

(.def ThinkContinuationTrapGovernor.
  feature-name:                   'think-continuation-trap-governor
  default-exact-lossless?:        #t
  min-think-budget:               +think-min-budget-floor+
  min-stable-convergence-k:       +think-min-stable-k-floor+
  six-guard-fact-receipt-required?: #t
  make-default-policy:            make-exact-lossless-think-policy
  make-shortcircuit-policy:       make-certified-shortcircuit-think-policy
  verify-fact-receipt:            verify-think-fact-six-guard
  evaluate-convergence:           evaluate-think-convergence-gate
  run-think-loop!:                run-governed-think-loop!)
