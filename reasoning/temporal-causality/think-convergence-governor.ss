;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain `Reasoning` / Subdomain `temporal-causality`:
;;; Zero-Extra-Wave Certified `<think>` Convergence & Spin-Loop Governor
;;; (`reasoning/temporal-causality/think-convergence-governor.ss`).
;;;
;;; Bound 1-to-1 with Lean 4 `ThinkingConvergenceAndEphemeralCotKvLaw.lean`:
;;;   - `TCC-1`: Exact-Lossless firewall (`mode = 'exact-lossless` NEVER early-closes);
;;;     `min-think-budget >= 32` floor enforced under `'certified-shortcircuit`.
;;;   - `TCC-2`: Zero-extra-wave bounded `O(P^2)` rolling token periodicity breaker
;;;     with clean sentence-boundary grace and Ascent Datalog goal certification.
;;;   - Strictly ZERO `server/` imports, ZERO `runtime/` imports, ZERO OS mutexes,
;;;     ZERO `Any`.

(import :tao3k/kontinuum/std/telemetry/objects
        "./think-deduction.ss")

(export
  +tcg-min-think-budget-floor+
  +tcg-default-spin-window+
  +tcg-default-spin-period-max+
  +tcg-default-spin-threshold+
  +tcg-default-boundary-grace+
  (struct-out think-convergence-policy)
  (struct-out think-convergence-state)
  (struct-out think-convergence-step-result)
  make-exact-lossless-convergence-policy
  make-certified-convergence-policy
  think-convergence-should-force-close?
  think-piece-sentence-boundary?
  create-think-convergence-state
  think-convergence-observe-token!
  think-convergence-mark-natural-close!
  parse-ascent-think-spec-from-hash
  default-think-convergence-telemetry-sink
  think-convergence-metrics
  think-convergence-metrics-hash
  reset-think-convergence-metrics!)

(declare (block) (standard-bindings) (extended-bindings))

(def +tcg-min-think-budget-floor+  32)
(def +tcg-default-spin-window+     32)
(def +tcg-default-spin-period-max+ 8)
(def +tcg-default-spin-threshold+  4)
(def +tcg-default-boundary-grace+  8)

;; Telemetry slots (128B `still`, zero OS mutexes):
;;   0 = tokens-observed         1 = lossless-firewalls       2 = budget-closes
;;   3 = ascent-goal-closes      4 = spin-loop-closes         5 = natural-closes
;;   6 = est-tokens-saved        7 = ephemeral-kv-retracts
(def default-think-convergence-telemetry-sink
  (make-still-telemetry-sink
    8
    '(tcg-tokens-observed
      tcg-lossless-firewalls
      tcg-budget-closes
      tcg-ascent-goal-closes
      tcg-spin-loop-closes
      tcg-natural-closes
      tcg-est-tokens-saved
      tcg-ephemeral-kv-retracts)))

(def (%tcg-tel-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-think-convergence-telemetry-sink slot delta))
  (void))

(def (%tcg-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-think-convergence-telemetry-sink slot)))
    s))

(def (reset-think-convergence-metrics!) => :void
  (telemetry-sink-reset! default-think-convergence-telemetry-sink)
  (void))

(def (think-convergence-metrics) => :list
  (list (cons 'tokens-observed       (%tcg-tel-ref 0))
        (cons 'lossless-firewalls    (%tcg-tel-ref 1))
        (cons 'budget-closes         (%tcg-tel-ref 2))
        (cons 'ascent-goal-closes    (%tcg-tel-ref 3))
        (cons 'spin-loop-closes      (%tcg-tel-ref 4))
        (cons 'natural-closes        (%tcg-tel-ref 5))
        (cons 'est-tokens-saved      (%tcg-tel-ref 6))
        (cons 'ephemeral-kv-retracts (%tcg-tel-ref 7))))

(def (think-convergence-metrics-hash)
  (hash ("authority"            "reasoning/temporal-causality/think-convergence-governor")
        ("tokens_observed"      (%tcg-tel-ref 0))
        ("lossless_firewalls"   (%tcg-tel-ref 1))
        ("budget_closes"        (%tcg-tel-ref 2))
        ("ascent_goal_closes"   (%tcg-tel-ref 3))
        ("spin_loop_closes"     (%tcg-tel-ref 4))
        ("natural_closes"       (%tcg-tel-ref 5))
        ("est_tokens_saved"     (%tcg-tel-ref 6))
        ("ephemeral_kv_retracts" (%tcg-tel-ref 7))))

(defstruct think-convergence-policy
  ((mode             : :symbol)   ;; 'exact-lossless | 'certified-shortcircuit
   (min-think-budget : :fixnum)
   (max-think-budget : :fixnum)   ;; 0 = no hard cap
   (spin-window      : :fixnum)
   (spin-period-max  : :fixnum)
   (spin-threshold   : :fixnum)
   (boundary-grace   : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/reasoning#think-convergence-policy)

(defstruct think-convergence-state
  ((policy           : think-convergence-policy)
   (ring             : :s32vector)
   (ring-head        : :fixnum)
   (ring-count       : :fixnum)
   (tokens-observed  : :fixnum)
   (spin-streak      : :fixnum)
   (detected-period  : :fixnum)
   (closed?          : :boolean)
   (close-reason     : :symbol)
   (tokens-saved-est : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/reasoning#think-convergence-state)

(defstruct think-convergence-step-result
  ((force-close?    : :boolean)
   (reason          : :symbol)
   (spin-streak     : :fixnum)
   (detected-period : :fixnum)
   (tokens-observed : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/reasoning#think-convergence-step-result)

(def (make-exact-lossless-convergence-policy
       max-think-budget: (max-think-budget : :fixnum := 0))
  => think-convergence-policy
  (make-think-convergence-policy
    'exact-lossless
    +tcg-min-think-budget-floor+
    (fxmax 0 max-think-budget)
    +tcg-default-spin-window+
    +tcg-default-spin-period-max+
    +tcg-default-spin-threshold+
    +tcg-default-boundary-grace+))

(def (make-certified-convergence-policy
       min-think-budget: (min-think-budget : :fixnum := +tcg-min-think-budget-floor+)
       max-think-budget: (max-think-budget : :fixnum := 0)
       spin-window:      (spin-window      : :fixnum := +tcg-default-spin-window+)
       spin-period-max:  (spin-period-max  : :fixnum := +tcg-default-spin-period-max+)
       spin-threshold:   (spin-threshold   : :fixnum := +tcg-default-spin-threshold+)
       boundary-grace:   (boundary-grace   : :fixnum := +tcg-default-boundary-grace+))
  => think-convergence-policy
  (let* ((eff-pmax (fxmax 1 (fxmin 16 spin-period-max)))
         (eff-win  (fxmax (fx* 2 eff-pmax) spin-window)))
    (make-think-convergence-policy
      'certified-shortcircuit
      (fxmax +tcg-min-think-budget-floor+ min-think-budget)
      (fxmax 0 max-think-budget)
      eff-win
      eff-pmax
      (fxmax 2 spin-threshold)
      (fxmax 1 boundary-grace))))

;; Bit-identical to Lean 4 `shouldForceCloseThink` (`TCC-1`).
(def (think-convergence-should-force-close?
       (exact-lossless? : :boolean)
       (min-think-budget : :fixnum)
       (max-think-budget : :fixnum)
       (spin-threshold : :fixnum)
       (boundary-grace : :fixnum)
       (think-tokens : :fixnum)
       (spin-streak : :fixnum)
       (ascent-goal-certified? : :boolean)
       (at-sentence-boundary? : :boolean)
       (has-close-token? : :boolean)
       (in-thinking? : :boolean)
       (already-closed? : :boolean))
  => :boolean
  (cond
    ((or (not in-thinking?) already-closed? (not has-close-token?) exact-lossless?) #f)
    ((and (fx> max-think-budget 0) (fx>= think-tokens max-think-budget)) #t)
    ((fx< think-tokens min-think-budget) #f)
    (ascent-goal-certified? #t)
    ((or (and at-sentence-boundary? (fx>= spin-streak spin-threshold))
         (fx>= spin-streak (fx+ spin-threshold boundary-grace)))
     #t)
    (else #f)))

;; Pure UTF-8 trailing sentence/clause boundary check (zero regex, zero alloc).
(def (think-piece-sentence-boundary? (piece : :string)) => :boolean
  (let ((n (string-length piece)))
    (if (fx<= n 0)
      #f
      (let lp ((i (fx- n 1)))
        (if (fx< i 0)
          #f
          (let ((c (string-ref piece i)))
            (cond
              ((or (char=? c #\space) (char=? c #\tab) (char=? c #\return))
               (lp (fx- i 1)))
              ((or (char=? c #\newline)
                   (char=? c #\.) (char=? c #\!) (char=? c #\?) (char=? c #\;)
                   (char=? c #\x3002) (char=? c #\xff01)
                   (char=? c #\xff1f) (char=? c #\xff1b))
               #t)
              (else #f))))))))

(def (create-think-convergence-state (policy : think-convergence-policy))
  => think-convergence-state
  (let ((win (fxmax 2 (think-convergence-policy-spin-window policy))))
    (make-think-convergence-state
      policy (make-s32vector win -1) 0 0 0 0 0 #f 'active 0)))

(def (%ring-at (ring : :s32vector) (head : :fixnum) (cap : :fixnum) (back : :fixnum)) => :fixnum
  (let ((idx (##fxmodulo (##fx+ (##fx- head back) cap) cap)))
    (##s32vector-ref ring idx)))

;; Detects shortest repeating token period `p in [1 .. pmax]` across 2 consecutive cycles.
(def (%ring-detect-period (ring : :s32vector) (head : :fixnum)
                          (cnt : :fixnum) (cap : :fixnum) (pmax : :fixnum))
  => :fixnum
  (:- (let lp-p ((p 1))
        (cond
          ((or (##fx> p pmax) (##fx< cnt (##fx* 2 p))) 0)
          ((let lp-i ((i 1))
             (if (##fx> i p)
               #t
               (if (##fx= (%ring-at ring head cap i)
                          (%ring-at ring head cap (##fx+ i p)))
                 (lp-i (##fx+ i 1))
                 #f)))
           p)
          (else (lp-p (##fx+ p 1)))))
      :fixnum))

(def (think-convergence-observe-token!
       (st : think-convergence-state)
       (tok-id : :fixnum)
       (piece : :string := "")
       ascent-goal-certified?: (ascent-goal-certified? : :boolean := #f)
       has-close-token?:       (has-close-token? : :boolean := #t))
  => think-convergence-step-result
  (using ((s st :- think-convergence-state)
          (p s.policy :- think-convergence-policy))
    (if s.closed?
      (make-think-convergence-step-result #f s.close-reason s.spin-streak s.detected-period s.tokens-observed)
      (let* ((cap  (##s32vector-length s.ring))
             (head s.ring-head)
             (ncnt (fxmin cap (fx+ s.ring-count 1)))
             (nhead (##fxmodulo (##fx+ head 1) cap)))
        (##s32vector-set! s.ring head tok-id)
        (set! s.ring-head nhead)
        (set! s.ring-count ncnt)
        (set! s.tokens-observed (fx+ s.tokens-observed 1))
        (%tcg-tel-add! 0 1)
        (let* ((per    (%ring-detect-period s.ring nhead ncnt cap p.spin-period-max))
               (streak (if (fx> per 0) (fx+ s.spin-streak 1) 0))
               (bnd?   (think-piece-sentence-boundary? piece))
               (lossless? (eq? p.mode 'exact-lossless))
               (force? (think-convergence-should-force-close?
                         lossless? p.min-think-budget p.max-think-budget
                         p.spin-threshold p.boundary-grace
                         s.tokens-observed streak ascent-goal-certified?
                         bnd? has-close-token? #t s.closed?)))
          (set! s.detected-period per)
          (set! s.spin-streak streak)
          (when (and lossless?
                     (or ascent-goal-certified?
                         (fx>= streak p.spin-threshold)
                         (and (fx> p.max-think-budget 0)
                              (fx>= s.tokens-observed p.max-think-budget))))
            (%tcg-tel-add! 1 1))
          (if force?
            (let ((reason
                   (cond
                     ((and (fx> p.max-think-budget 0)
                           (fx>= s.tokens-observed p.max-think-budget))
                      (%tcg-tel-add! 2 1)
                      'budget-exhausted)
                     (ascent-goal-certified?
                      (%tcg-tel-add! 3 1)
                      'ascent-goal-certified)
                     (else
                      (%tcg-tel-add! 4 1)
                      'spin-loop-collapsed))))
              (set! s.closed? #t)
              (set! s.close-reason reason)
              (when (and (fx> p.max-think-budget 0)
                         (fx< s.tokens-observed p.max-think-budget))
                (let ((saved (fx- p.max-think-budget s.tokens-observed)))
                  (set! s.tokens-saved-est saved)
                  (%tcg-tel-add! 6 saved)))
              (make-think-convergence-step-result #t reason streak per s.tokens-observed))
            (make-think-convergence-step-result #f 'active streak per s.tokens-observed)))))))

(def (think-convergence-mark-natural-close! (st : think-convergence-state)) => :void
  (using (s st :- think-convergence-state)
    (unless s.closed?
      (set! s.closed? #t)
      (set! s.close-reason 'natural-close)
      (%tcg-tel-add! 5 1)))
  (void))

(def (%json-atom->sym x)
  (cond
    ((symbol? x) x)
    ((string? x) (string->symbol x))
    ((number? x) (string->symbol (number->string x)))
    (else #f)))

(def (%parse-tuple-list raw (arity : :fixnum)) => :list
  (if (not (list? raw))
    '()
    (let lp ((xs raw) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((item (car xs)))
          (if (and (list? item) (fx= (length item) arity))
            (let ((syms (map %json-atom->sym item)))
              (if (andmap symbol? syms)
                (lp (cdr xs) (cons syms acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

;; Compiles a live HTTP JSON `reasoning_spec` hash-table into an `ascent-think-spec`,
;; returning `#f` when no valid facts/implications/contradictions/goals are present.
(def (parse-ascent-think-spec-from-hash raw)
  (if (not (hash-table? raw))
    #f
    (let ((kf (%parse-tuple-list (or (hash-get raw "known_facts") (hash-get raw "known-facts")) 3))
          (im (%parse-tuple-list (hash-get raw "implications") 2))
          (ct (%parse-tuple-list (hash-get raw "contradictions") 2))
          (gl (%parse-tuple-list (hash-get raw "goals") 3)))
      (if (and (null? kf) (null? im) (null? ct) (null? gl))
        #f
        (make-ascent-think-spec kf im ct gl)))))
