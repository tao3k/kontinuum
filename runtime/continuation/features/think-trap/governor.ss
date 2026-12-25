;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
;;; Feature:   (continuation +think-trap)
;;;
;;; Authoritative runtime `<think>` continuation-trap policy validator,
;;; six-guard Marlin causal-bypass fact receipt verifier, triple-barrier
;;; convergence gate, stateful per-turn session tracker, 128B `still` telemetry
;;; sink, and `ThinkTrapGovernorIface` implementation.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/` imports, ZERO HTTP
;;; imports, ZERO raw mutex locks, ZERO `Any`.

(import :std/interface
        (only-in :std/encoding/hex hex-encode)
        (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/reasoning/temporal-causality/bitemporal-cone-eval
        "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export
  ;; 128B `still` telemetry & sealed invariants
  +think-trap-slot-count+
  +think-max-budget-cap+
  +think-max-stable-k-cap+
  think-trap-slot-valid?
  think-trap-mode-known?
  think-trap-governor-sealed?
  default-think-trap-telemetry-sink
  ThinkTrapTelemetryCollector.
  think-trap-telemetry-inc!
  think-trap-metrics
  think-trap-metrics-hash
  reset-think-trap-metrics!

  ;; Policy constructors, validation, Dynamic Config & request policy resolver
  validate-think-trap-policy!
  make-exact-lossless-think-policy
  make-certified-shortcircuit-think-policy
  think-trap-policy-from-serving-desc
  active-think-trap-policy
  resolve-think-trap-policy-for-request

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
  think-trap-session-record-fact-verdict!
  think-trap-session-record-shortcircuit!

  ;; `ThinkTrapGovernorIface` concrete runtime instance & POO descriptor
  (struct-out runtime-think-trap-governor)
  make-runtime-think-trap-governor-iface
  default-think-trap-governor-iface
  ThinkTrapRuntimeGovernor.)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 0. Pre-Interned Constants & Load-Time Immutable O(1) Lookup Tables
;; ============================================================================

(def +think-trap-slot-count+   9)
(def +think-max-budget-cap+    4096)
(def +think-max-stable-k-cap+  16)
(def +think-fact-digest-prefix+ "marlin-six-guard-sha256:")

(def +think-trap-mode-symbol-set+
  (let ((t (make-hash-table-eq)))
    (hash-put! t 'exact-lossless #t)
    (hash-put! t 'certified-shortcircuit #t)
    t))

(def +think-trap-mode-string-lut+
  (let ((t (make-hash-table)))
    (hash-put! t "exact-lossless" 'exact-lossless)
    (hash-put! t "exact_lossless" 'exact-lossless)
    (hash-put! t "certified-shortcircuit" 'certified-shortcircuit)
    (hash-put! t "certified_shortcircuit" 'certified-shortcircuit)
    t))

(def (think-trap-slot-valid? slot) => :boolean
  (and (fixnum? slot)
       (fx>= slot 0)
       (fx< slot +think-trap-slot-count+)))

(def (think-trap-mode-known? mode) => :boolean
  (and (symbol? mode)
       (hash-key? +think-trap-mode-symbol-set+ mode)))

;; ============================================================================
;; 1. 128B `still` Telemetry Sink & Collector
;; ============================================================================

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

(def (think-trap-telemetry-inc! (slot : :fixnum)) => :void
  (unless (and (fx>= slot 0) (fx< slot +think-trap-slot-count+))
    (error "think-trap-telemetry-inc!: slot out of [0, 8]" slot))
  (telemetry-sink-record-slot! default-think-trap-telemetry-sink slot 1)
  (void))

(def (reset-think-trap-metrics!) => :void
  (telemetry-sink-reset! default-think-trap-telemetry-sink)
  (void))

(def (%read-tt-slot (idx : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-think-trap-telemetry-sink idx)))
    s))

(def (think-trap-metrics) => :list
  (list (cons 'step-probes          (%read-tt-slot 0))
        (cons 'shortcircuits-issued (%read-tt-slot 1))
        (cons 'lossless-blocks      (%read-tt-slot 2))
        (cons 'budget-blocks        (%read-tt-slot 3))
        (cons 'convergence-blocks   (%read-tt-slot 4))
        (cons 'open-trap-blocks     (%read-tt-slot 5))
        (cons 'fact-traps-fired     (%read-tt-slot 6))
        (cons 'facts-injected       (%read-tt-slot 7))
        (cons 'facts-declined       (%read-tt-slot 8))))

(def (think-trap-metrics-hash)
  (let ((pol (active-think-trap-policy)))
    (hash ("authority"            "runtime/continuation/features/think-trap")
          ("active_mode"          (symbol->string (think-trap-policy-mode pol)))
          ("min_think_budget"     (think-trap-policy-min-think-budget pol))
          ("min_stable_k"         (think-trap-policy-min-stable-k pol))
          ("six_guard_required"   (think-trap-policy-require-six-guard? pol))
          ("step_probes"          (%read-tt-slot 0))
          ("shortcircuits_issued" (%read-tt-slot 1))
          ("lossless_blocks"      (%read-tt-slot 2))
          ("budget_blocks"        (%read-tt-slot 3))
          ("convergence_blocks"   (%read-tt-slot 4))
          ("open_trap_blocks"     (%read-tt-slot 5))
          ("fact_traps_fired"     (%read-tt-slot 6))
          ("facts_injected"       (%read-tt-slot 7))
          ("facts_declined"       (%read-tt-slot 8)))))

;; ============================================================================
;; 2. Policy Constructors, Validation, Dynamic Config & Request Policy Bridge
;; ============================================================================

(def (validate-think-trap-policy! (pol : think-trap-policy)) => think-trap-policy
  (using (p pol :- think-trap-policy)
    (unless (hash-key? +think-trap-mode-symbol-set+ p.mode)
      (error "think-trap-policy: mode must be 'exact-lossless or 'certified-shortcircuit" p.mode))
    (unless (and (fx>= p.min-think-budget +think-min-budget-floor+)
                 (fx<= p.min-think-budget +think-max-budget-cap+))
      (error "think-trap-policy: min-think-budget violates [32, 4096]" p.min-think-budget))
    (unless (and (fx>= p.min-stable-k +think-min-stable-k-floor+)
                 (fx<= p.min-stable-k +think-max-stable-k-cap+))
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

(def (%parse-request-thinking-mode raw (fallback : :symbol)) => :symbol
  (cond
   ((not raw) fallback)
   ((symbol? raw)
    (if (hash-key? +think-trap-mode-symbol-set+ raw)
      raw
      'exact-lossless))
   ((string? raw)
    (let ((hit (hash-get +think-trap-mode-string-lut+ raw)))
      (if hit (:- hit :symbol) 'exact-lossless)))
   (else
    ;; Unknown or unsafe mode values strictly fail closed to lossless firewall.
    'exact-lossless)))

;; Resolve effective `<think>` trap policy for a live request JSON hash-table
;; without ever weakening the floor invariants (`budget >= 32`, `k >= 3`,
;; `require-six-guard? = #t`). Invalid overrides fail closed to `'exact-lossless`.
(def (resolve-think-trap-policy-for-request req-obj) => think-trap-policy
  (let* ((base (active-think-trap-policy)))
    (if (not (hash-table? req-obj))
      base
      (let* ((raw-mode   (or (hash-get req-obj "thinking_mode")
                             (hash-get req-obj "thinking-mode")))
             (raw-budget (or (hash-get req-obj "think_min_budget")
                             (hash-get req-obj "think-min-budget")))
             (raw-k      (or (hash-get req-obj "think_stable_convergence_k")
                             (hash-get req-obj "think-stable-convergence-k")))
             (base-mode  (think-trap-policy-mode base))
             (base-bgt   (think-trap-policy-min-think-budget base))
             (base-k     (think-trap-policy-min-stable-k base))
             (eff-mode   (%parse-request-thinking-mode raw-mode base-mode))
             (valid-bgt? (or (not raw-budget)
                             (and (fixnum? raw-budget)
                                  (fx>= raw-budget +think-min-budget-floor+)
                                  (fx<= raw-budget +think-max-budget-cap+))))
             (valid-k?   (or (not raw-k)
                             (and (fixnum? raw-k)
                                  (fx>= raw-k +think-min-stable-k-floor+)
                                  (fx<= raw-k +think-max-stable-k-cap+)))))
        (if (and valid-bgt? valid-k?)
          (validate-think-trap-policy!
            (make-think-trap-policy
              eff-mode
              (if raw-budget (:- raw-budget :fixnum) base-bgt)
              (if raw-k (:- raw-k :fixnum) base-k)
              #t))
          ;; Out-of-envelope override fails closed to exact-lossless firewall.
          (make-exact-lossless-think-policy base-bgt base-k))))))

;; ============================================================================
;; 3. Six-Guard Marlin Causal-Bypass Fact Syscall Verifier
;; ============================================================================

(def (compute-think-fact-receipt-digest (receipt-id  : :string)
                                        (subject-key : :string)
                                        (fact-text   : :string)
                                        (asp-gen     : :fixnum)
                                        (sealed-vt   : :fixnum)
                                        (sealed-kt   : :fixnum))
  => :string
  (string-append
    +think-fact-digest-prefix+
    (hex-encode
      (host-crypto-sha256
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
  (when (or (fx= (string-length receipt-id) 0)
            (fx= (string-length subject-key) 0)
            (fx= (string-length fact-text) 0))
    (error "make-certified-think-fact-receipt: receipt-id, subject-key, and fact-text must be non-empty"))
  (when (or (fx< asp-gen 0) (fx< sealed-vt 0) (fx< sealed-kt 0))
    (error "make-certified-think-fact-receipt: asp-gen, sealed-vt, and sealed-kt must be non-negative"
           asp-gen sealed-vt sealed-kt))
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
  (if (let lp ((xs events))
        (if (null? xs)
          #f
          (let ((ev (car xs)))
            (cond
             ((and (vector? ev) (fx>= (vector-length ev) 3))
              (let ((ek    (vector-ref ev 0))
                    (ev-vt (vector-ref ev 1))
                    (ev-kt (vector-ref ev 2)))
                (cond
                 ((not (and (string? ek) (fixnum? ev-vt) (fixnum? ev-kt)
                            (fx>= ev-vt 0) (fx>= ev-kt 0)))
                  ;; Malformed event coordinates fail closed.
                  #t)
                 ((and (string=? ek subject-key)
                       (event-invalidates-since? sealed-vt sealed-kt query-vt query-kt ev-vt ev-kt))
                  #t)
                 (else
                  (lp (cdr xs))))))
             (else
              ;; Unknown event shape fails closed so malformed logs never bypass cone checks.
              #t)))))
    #t #f))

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
   ((or (not (think-fact-receipt? receipt))
        (fx< cur-asp-gen 0)
        (fx< latest-kt 0)
        (fx< query-vt 0)
        (fx< query-kt 0))
    (make-think-fact-verdict #f 'invalid-receipt ""))
   (else
    (using (r receipt :- think-fact-receipt)
      (cond
       ((or (fx= (string-length r.receipt-id) 0)
            (fx= (string-length r.subject-key) 0)
            (fx= (string-length r.fact-text) 0)
            (fx< r.sealed-vt 0)
            (fx< r.sealed-kt 0)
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
;; 4. Pure Triple-Barrier Convergence Gate & Useful-Yield Conservation Check
;; ============================================================================

(def (evaluate-think-convergence-gate (pol             : think-trap-policy)
                                      (think-steps     : :fixnum)
                                      (stable-count    : :fixnum)
                                      (open-fact-traps : :fixnum))
  => think-convergence-decision
  (validate-think-trap-policy! pol)
  (when (or (fx< think-steps 0) (fx< stable-count 0) (fx< open-fact-traps 0))
    (error "evaluate-think-convergence-gate: step/stability/trap counters must be non-negative"
           think-steps stable-count open-fact-traps))
  (using (p pol :- think-trap-policy)
    (cond
     ((eq? p.mode 'exact-lossless)
      (think-trap-telemetry-inc! 2)
      (make-think-convergence-decision
        #f 'continue 'lossless-firewall think-steps stable-count open-fact-traps))
     ((fx< think-steps p.min-think-budget)
      (think-trap-telemetry-inc! 3)
      (make-think-convergence-decision
        #f 'continue 'below-min-think-budget think-steps stable-count open-fact-traps))
     ((fx< stable-count p.min-stable-k)
      (think-trap-telemetry-inc! 4)
      (make-think-convergence-decision
        #f 'continue 'answer-not-converged think-steps stable-count open-fact-traps))
     ((not (fx= open-fact-traps 0))
      (think-trap-telemetry-inc! 5)
      (make-think-convergence-decision
        #f 'continue 'open-fact-traps-pending think-steps stable-count open-fact-traps))
     (else
      (make-think-convergence-decision
        #t 'force-close-think-r1-hard 'triple-barrier-satisfied
        think-steps stable-count open-fact-traps)))))

(def (think-shortcircuit-improves-useful-yield? (n-think : :fixnum)
                                                (n-saved : :fixnum)
                                                (n-ans   : :fixnum))
  => :boolean
  (and (fx> n-think 0)
       (fx> n-saved 0)
       (fx<= n-saved n-think)
       (fx> n-ans 0)))

;; ============================================================================
;; 5. Stateful Per-Turn Governor Session
;; ============================================================================

(def (make-initial-think-trap-session (pol : think-trap-policy))
  => think-trap-session
  (validate-think-trap-policy! pol)
  (make-think-trap-session pol 0 0 #f 0 0 0 0 #f '() '()))

(def (think-trap-session-record-step! (sess : think-trap-session) vote)
  => think-convergence-decision
  (think-trap-telemetry-inc! 0)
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

(def (think-trap-session-record-fact-verdict! (sess        : think-trap-session)
                                              (subject-key : :string)
                                              (verdict     : think-fact-verdict))
  => think-fact-verdict
  (using (s sess :- think-trap-session)
    (if (think-fact-verdict-admitted? verdict)
      (begin
        (think-trap-telemetry-inc! 7)
        (set! s.facts-injected (fx+ s.facts-injected 1))
        (set! s.injected-facts
              (cons (cons subject-key (think-fact-verdict-injected-text verdict))
                    s.injected-facts))
        (set! s.audit-trail
              (cons (list 'fact-injected subject-key 'admitted) s.audit-trail)))
      (begin
        (think-trap-telemetry-inc! 8)
        (set! s.facts-declined (fx+ s.facts-declined 1))
        (set! s.audit-trail
              (cons (list 'fact-declined subject-key (think-fact-verdict-reason verdict))
                    s.audit-trail))))
    verdict))

(def (think-trap-session-record-shortcircuit! (sess   : think-trap-session)
                                              (reason : :symbol)
                                              (steps  : :fixnum)
                                              (stable : :fixnum))
  => :void
  (when (or (fx< steps 0) (fx< stable 0))
    (error "think-trap-session-record-shortcircuit!: steps and stable must be non-negative"
           steps stable))
  (think-trap-telemetry-inc! 1)
  (using (s sess :- think-trap-session)
    (set! s.shortcircuits-issued (fx+ s.shortcircuits-issued 1))
    (set! s.closed-think? #t)
    (set! s.audit-trail
          (cons (list 'think-shortcircuit reason steps stable) s.audit-trail)))
  (void))

;; ============================================================================
;; 6. Concrete `ThinkTrapGovernorIface` & Declarative POO Prototype
;; ============================================================================

(defstruct runtime-think-trap-governor
  ((id : :symbol))
  final: #t)

(defmethod {active-policy runtime-think-trap-governor}
  (lambda (_self) (active-think-trap-policy)))

(defmethod {resolve-request-policy runtime-think-trap-governor}
  (lambda (_self req-obj) (resolve-think-trap-policy-for-request req-obj)))

(defmethod {open-session runtime-think-trap-governor}
  (lambda (_self policy) (make-initial-think-trap-session policy)))

(defmethod {record-step! runtime-think-trap-governor}
  (lambda (_self session vote) (think-trap-session-record-step! session vote)))

(defmethod {evaluate-convergence runtime-think-trap-governor}
  (lambda (_self session) (think-trap-session-evaluate-convergence session)))

(defmethod {verify-fact-receipt runtime-think-trap-governor}
  (lambda (_self receipt expected-subject cur-asp-gen latest-kt query-vt query-kt events)
    (verify-think-fact-six-guard
      receipt expected-subject cur-asp-gen latest-kt query-vt query-kt events)))

(defmethod {metrics-alist runtime-think-trap-governor}
  (lambda (_self) (think-trap-metrics)))

(defmethod {metrics-hash runtime-think-trap-governor}
  (lambda (_self) (think-trap-metrics-hash)))

(def (make-runtime-think-trap-governor-iface (id : :symbol := 'default-think-trap))
  (ThinkTrapGovernorIface (make-runtime-think-trap-governor id)))

(def default-think-trap-governor-iface
  (make-runtime-think-trap-governor-iface 'default-think-trap))

(.def ThinkTrapRuntimeGovernor.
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
  governor-iface:                   default-think-trap-governor-iface)

;; Eagerly materialize concrete POO prototypes at load time for multicore safety.
(for-each force-object (list ThinkTrapTelemetryCollector. ThinkTrapRuntimeGovernor.))

(def (think-trap-governor-sealed?) => :boolean
  (and (eq? (.@ ThinkTrapRuntimeGovernor. feature-id) 'think-trap)
       (eq? (.@ ThinkTrapTelemetryCollector. zero-ulp-exact?) #t)
       (fx= (hash-length +think-trap-mode-symbol-set+) 2)
       (fx= (hash-length +think-trap-mode-string-lut+) 4)
       (fx= +think-trap-slot-count+ 9)))
