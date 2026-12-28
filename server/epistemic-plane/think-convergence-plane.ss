;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/think-convergence-plane
;;; Feature:   Beyond-Transformer Thinking Convergence & Ephemeral CoT KV Serving Adapter
;;;
;;; Unifies `Reasoning.temporal-causality` (`think-deduction`, `think-stream`,
;;; `think-convergence-governor`) and `Runtime.InferenceEngine`
;;; (`block-isolated-kv-attention`) directly on the live `/v1/chat/completions`
;;; serving loop. Strictly ZERO OS mutexes (lock-free CAS registry + 128B `still`
;;; telemetry), ZERO C/FFI, `< 260` LOC.

(import :std/sync/atomic
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/think-stream
        :tao3k/kontinuum/reasoning/temporal-causality/think-convergence-governor
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention)

(export
  (struct-out req-thinking-governance)
  resolve-req-thinking-governance
  attach-req-thinking-governance!
  lookup-req-thinking-governance
  detach-req-thinking-governance!
  req-thinking-governance-explicit-lossless?
  req-thinking-governance-should-force-now?
  req-thinking-governance-begin-span!
  req-thinking-governance-observe-token!
  req-thinking-governance-on-closed!
  req-thinking-governance-receipt-alist
  thinking-convergence-plane-metrics-hash
  reset-thinking-convergence-plane-metrics!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct req-thinking-governance
  ((policy                 : think-convergence-policy)
   (state                  : think-convergence-state)
   (lossless-req?          : :boolean)
   (ascent-spec            : :t)
   (isolate-thinking-kv?   : :boolean)
   (bi-layout              : :t)
   (owns-bi-layout?        : :boolean)
   (span-opened?           : :boolean)
   (force-close-triggered? : :boolean)
   (force-reason           : :symbol)
   (kv-retracted?          : :boolean))
  transparent: #t final: #t
  id: tao3k/kontinuum/server#req-thinking-governance)

;; Lock-free CAS request registry (`0` OS mutexes, `0` overhead when empty).
(def %req-think-gov-box (make-atomic-box '()))

(def default-think-plane-telemetry-sink
  (make-still-telemetry-sink
    8
    '(tcp-reqs-attached
      tcp-ascent-specs-attached
      tcp-spin-early-closes
      tcp-ascent-early-closes
      tcp-budget-closes
      tcp-natural-closes
      tcp-kv-spans-isolated
      tcp-kv-spans-retracted)))

(def (%tcp-tel-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-think-plane-telemetry-sink slot delta))
  (void))

(def (%tcp-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-think-plane-telemetry-sink slot)))
    s))

(def (reset-thinking-convergence-plane-metrics!) => :void
  (telemetry-sink-reset! default-think-plane-telemetry-sink)
  (reset-think-convergence-metrics!)
  (void))

(def (thinking-convergence-plane-metrics-hash)
  (hash ("authority"            "server/epistemic-plane/think-convergence-plane")
        ("reqs_attached"        (%tcp-tel-ref 0))
        ("ascent_specs_attached" (%tcp-tel-ref 1))
        ("spin_early_closes"    (%tcp-tel-ref 2))
        ("ascent_early_closes"  (%tcp-tel-ref 3))
        ("budget_closes"        (%tcp-tel-ref 4))
        ("natural_closes"       (%tcp-tel-ref 5))
        ("kv_spans_isolated"    (%tcp-tel-ref 6))
        ("kv_spans_retracted"   (%tcp-tel-ref 7))
        ("governor"             (think-convergence-metrics-hash))))

(def (%parse-thinking-mode-req raw)
  (cond
    ((string? raw)
     (cond
       ((or (string=? raw "exact-lossless") (string=? raw "exact_lossless")) 'exact-lossless)
       ((or (string=? raw "certified-shortcircuit") (string=? raw "certified_shortcircuit")) 'certified-shortcircuit)
       (else #f)))
    ((symbol? raw)
     (if (or (eq? raw 'exact-lossless) (eq? raw 'certified-shortcircuit)) raw #f))
    (else #f)))

;; Parses live HTTP JSON request parameters into a validated `req-thinking-governance`.
(def (resolve-req-thinking-governance obj (enable-thinking? : :boolean) (thinking-budget : :fixnum))
  => req-thinking-governance
  (let* ((jget        (lambda (k) (and (hash-table? obj) (hash-get obj k))))
         (raw-mode    (%parse-thinking-mode-req (or (jget "thinking_mode") (jget "thinking-mode"))))
         (rspec-raw   (or (jget "reasoning_spec") (jget "reasoning-spec")))
         (ascent-spec (parse-ascent-think-spec-from-hash rspec-raw))
         (min-b-raw   (or (jget "thinking_min_budget") (jget "think_min_budget")))
         (min-b       (if (and (fixnum? min-b-raw) (fx>= min-b-raw +tcg-min-think-budget-floor+))
                        min-b-raw +tcg-min-think-budget-floor+))
         (spin-raw    (or (jget "thinking_spin_threshold") (jget "spin_threshold")))
         (spin-thr    (if (and (fixnum? spin-raw) (fx>= spin-raw 2) (fx<= spin-raw 32))
                        spin-raw +tcg-default-spin-threshold+))
         (iso-kv?     (and enable-thinking?
                           (or (eq? (jget "isolate_thinking_kv") #t)
                               (eq? (jget "isolate-thinking-kv") #t))))
         (explicit-lossless? (eq? raw-mode 'exact-lossless))
         (use-cert?   (and enable-thinking?
                           (not explicit-lossless?)
                           (or (eq? raw-mode 'certified-shortcircuit)
                               (ascent-think-spec? ascent-spec))))
         (pol         (if use-cert?
                        (make-certified-convergence-policy
                          min-think-budget: min-b
                          max-think-budget: (fxmax 0 thinking-budget)
                          spin-threshold: spin-thr)
                        (make-exact-lossless-convergence-policy
                          max-think-budget: (fxmax 0 thinking-budget)))))
    (make-req-thinking-governance
      pol (create-think-convergence-state pol) explicit-lossless?
      ascent-spec iso-kv? #f #f #f #f 'active #f)))

(def (lookup-req-thinking-governance (req-id : :string))
  (let ((xs (atomic-box-ref %req-think-gov-box (memory-order acquire))))
    (if (null? xs)
      #f
      (let lp ((cur xs))
        (cond
          ((null? cur) #f)
          ((string=? (:- (caar cur) :string) req-id) (cdar cur))
          (else (lp (cdr cur))))))))

(def (attach-req-thinking-governance! (req-id : :string)
                                      (gov : req-thinking-governance)
                                      (audit-0ulp? : :boolean := #f))
  => req-thinking-governance
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %req-think-gov-box (memory-order acquire)))
           (flt (let lp ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((string=? (:- (caar xs) :string) req-id) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc))))))
           (nxt (cons (cons req-id gov) flt)))
      (unless (eq? (atomic-box-compare-and-swap!
                     %req-think-gov-box cur nxt (memory-order acquire-release))
                   cur)
        (cas-lp))))
  (%tcp-tel-add! 0 1)
  (using (g gov :- req-thinking-governance)
    (when (ascent-think-spec? g.ascent-spec)
      (%tcp-tel-add! 1 1)
      (attach-req-ascent-think-stream! req-id (:- g.ascent-spec ascent-think-spec) audit-0ulp?)))
  gov)

(def (detach-req-thinking-governance! (req-id : :string) (seq #f)) => :void
  (let ((found (lookup-req-thinking-governance req-id)))
    (when found
      (let cas-lp ()
        (let* ((cur (atomic-box-ref %req-think-gov-box (memory-order acquire)))
               (flt (let lp ((xs cur) (acc '()))
                      (cond ((null? xs) (reverse acc))
                            ((string=? (:- (caar xs) :string) req-id) (lp (cdr xs) acc))
                            (else (lp (cdr xs) (cons (car xs) acc)))))))
          (unless (eq? (atomic-box-compare-and-swap!
                         %req-think-gov-box cur flt (memory-order acquire-release))
                       cur)
            (cas-lp))))
      (using (g (:- found req-thinking-governance) :- req-thinking-governance)
        (when (ascent-think-spec? g.ascent-spec)
          (detach-req-ascent-think-stream! req-id))
        (when (and g.owns-bi-layout? seq)
          (detach-seq-block-isolated-layout! seq)))))
  (void))

(def (req-thinking-governance-explicit-lossless? (req-id : :string)) => :boolean
  (let ((gov (lookup-req-thinking-governance req-id)))
    (and (req-thinking-governance? gov)
         (req-thinking-governance-lossless-req? (:- gov req-thinking-governance)))))

(def (req-thinking-governance-should-force-now? (req-id : :string)) => :boolean
  (let ((gov (lookup-req-thinking-governance req-id)))
    (and (req-thinking-governance? gov)
         (req-thinking-governance-force-close-triggered? (:- gov req-thinking-governance)))))

(def (req-thinking-governance-begin-span! (req-id : :string) seq (start-pos : :fixnum)) => :void
  (let ((gov (lookup-req-thinking-governance req-id)))
    (when (req-thinking-governance? gov)
      (using (g (:- gov req-thinking-governance) :- req-thinking-governance)
        (when (and g.isolate-thinking-kv? (not g.span-opened?) seq)
          (let* ((existing (seq-block-isolated-layout seq))
                 (lay (if (block-isolated-kv-layout? existing)
                        existing
                        (let ((created (create-block-isolated-kv-layout start-pos '() audit-view?: #f)))
                          (attach-seq-block-isolated-layout! seq created)
                          (set! g.owns-bi-layout? #t)
                          created))))
            (set! g.bi-layout lay)
            (set! g.span-opened? #t)
            (block-isolated-begin-think-span! (:- lay block-isolated-kv-layout) start-pos)
            (%tcp-tel-add! 6 1))))))
  (void))

(def (req-thinking-governance-observe-token! (req-id : :string)
                                             (tok-id : :fixnum)
                                             (piece : :string)
                                             (dec-fn #f)
                                             (enc-fn #f))
  => :boolean
  (let ((gov (lookup-req-thinking-governance req-id)))
    (if (not (req-thinking-governance? gov))
      #f
      (using (g (:- gov req-thinking-governance) :- req-thinking-governance)
        (let* ((ascent-act
                (if (ascent-think-spec? g.ascent-spec)
                  (ascent-think-observe-piece! req-id piece enc-fn)
                  'none))
               (ascent-cert? (eq? ascent-act 'short-circuit-think))
               (res (think-convergence-observe-token!
                      g.state tok-id piece
                      ascent-goal-certified?: ascent-cert?
                      has-close-token?: #t)))
          (when (think-convergence-step-result-force-close? res)
            (let ((rsn (think-convergence-step-result-reason res)))
              (set! g.force-close-triggered? #t)
              (set! g.force-reason rsn)
              (cond
                ((eq? rsn 'spin-loop-collapsed) (%tcp-tel-add! 2 1))
                ((eq? rsn 'ascent-goal-certified) (%tcp-tel-add! 3 1))
                ((eq? rsn 'budget-exhausted) (%tcp-tel-add! 4 1)))))
          (think-convergence-step-result-force-close? res))))))

(def (req-thinking-governance-on-closed! (req-id : :string)
                                         (end-pos : :fixnum)
                                         (budget-forced? : :boolean := #f)) => :void
  (let ((gov (lookup-req-thinking-governance req-id)))
    (when (req-thinking-governance? gov)
      (using (g (:- gov req-thinking-governance) :- req-thinking-governance)
        (unless g.force-close-triggered?
          (if budget-forced?
            (begin
              (set! g.force-reason 'budget-exhausted)
              (%tcp-tel-add! 4 1))
            (begin
              (think-convergence-mark-natural-close! g.state)
              (set! g.force-reason 'natural-close)
              (%tcp-tel-add! 5 1))))
        (when (and g.isolate-thinking-kv? (block-isolated-kv-layout? g.bi-layout))
          (block-isolated-close-think-span!
            (:- g.bi-layout block-isolated-kv-layout) end-pos retract?: #t)
          (set! g.kv-retracted? #t)
          (%tcp-tel-add! 7 1)))))
  (void))

(def (req-thinking-governance-receipt-alist (req-id : :string)) => :list
  (let ((gov (lookup-req-thinking-governance req-id)))
    (if (not (req-thinking-governance? gov))
      '()
      (using ((g (:- gov req-thinking-governance) :- req-thinking-governance)
              (st g.state :- think-convergence-state)
              (pl g.policy :- think-convergence-policy))
        (let ((rsn (if (eq? g.force-reason 'active) st.close-reason g.force-reason)))
          `((thinking-mode . ,(symbol->string pl.mode))
            (thinking-convergence-reason . ,(symbol->string rsn))
            (thinking-tokens-saved-est . ,st.tokens-saved-est)
            (thinking-kv-isolated? . ,g.isolate-thinking-kv?)
            (thinking-kv-retracted? . ,g.kv-retracted?)))))))
