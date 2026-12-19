;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature: CJK-Aware Dual-Band & Clause-Cadence Stability Observer
;;; (`runtime/dynamical-stability/features/cjk-stability/objects.ss`, `SB-34b`).
;;;
;;; Composes cleanly over shared `Std.Cjk` (`std/cjk/objects.ss`) and
;;; `Runtime.DynamicalStability` (`speculative-loop-veto`) with ZERO model-specific
;;; hardcoding (`SB-35`), ZERO extra GPU waves, and ZERO per-wave heap allocations:
;;;   - Universal short-band periodic detector (`P <= short-max-period`, `span >= 12`)
;;;   - Universal long-band sentence/paragraph detector (`P <= long-max-period`, `span >= 24`)
;;;   - CJK clause-cadence detector (`P <= cjk-clause-max-period`, `span >= 16`)
;;;     activated iff `cjk-density-pct >= cjk-density-threshold-pct` AND `>= 2`
;;;     CJK sentence/clause boundaries (`。！？；\n`) appear in the rolling tail.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ object? force-object)
        :tao3k/kontinuum/std/cjk/objects
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/profiles/config/dynamical-stability
                 dynamical-stability-desc?
                 dynamical-stability-desc-cjk-stability-enabled
                 dynamical-stability-desc-cjk-tail-window
                 dynamical-stability-desc-cjk-short-max-period
                 dynamical-stability-desc-cjk-long-max-period
                 dynamical-stability-desc-cjk-clause-max-period
                 dynamical-stability-desc-cjk-clause-min-span
                 dynamical-stability-desc-cjk-density-threshold-pct)
        :tao3k/kontinuum/runtime/dynamical-stability/features/speculative-loop-veto/objects
        "types.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out cjk-stability-observer)
  CjkStabilityPolicyContract
  CjkStabilityPolicyDefaultJson
  CjkStabilityPolicy.
  proto->cjk-stability-policy
  config-desc->cjk-stability-policy
  admissible-cjk-stability-policy?
  validate-cjk-stability-policy!
  create-cjk-stability-observer
  cjk-stability-observer-reset!
  cjk-stability-observer-push!
  cjk-stability-observer-tail-len
  cjk-stability-observer-cjk-density-pct
  cjk-stability-observer-clause-breaks
  cjk-stability-observer-evaluate!
  cjk-stability-observer-early-saddle-tokens
  create-cjk-stability-token-stopper
  CjkStability.
  CjkStabilityExports
  EnableCjkStability)

(def CjkStabilityPolicyContract
  (ProtoRecord
    (list
      (list 'enabled                    ProtoBool    #t)
      (list 'tail-window                ProtoInteger 256)
      (list 'short-max-period           ProtoInteger 8)
      (list 'short-min-repeats          ProtoInteger 3)
      (list 'short-min-span             ProtoInteger 12)
      (list 'long-max-period            ProtoInteger 96)
      (list 'long-min-repeats           ProtoInteger 2)
      (list 'long-min-span              ProtoInteger 24)
      (list 'cjk-clause-max-period      ProtoInteger 48)
      (list 'cjk-clause-min-repeats     ProtoInteger 2)
      (list 'cjk-clause-min-span        ProtoInteger 16)
      (list 'consec-long-halt-threshold ProtoInteger 2)
      (list 'cjk-density-threshold-pct  ProtoInteger 25))))

;; Bit-identical to Lean 4 `admissibleCjkStabilityPolicy` (`SB-34b`).
(def (admissible-cjk-stability-policy? p) => :boolean
  (and (cjk-stability-policy? p)
       (using (p :- cjk-stability-policy)
         (and (boolean? p.enabled?)
              (fx>= p.tail-window 32)
              (fx<= p.tail-window 512)
              (fx>= p.short-max-period 1)
              (fx< p.short-max-period p.cjk-clause-max-period)
              (fx<= p.cjk-clause-max-period p.long-max-period)
              (fx>= p.tail-window (fx* 2 p.long-max-period))
              (fx>= p.short-min-repeats 2)
              (fx>= p.short-min-span 8)
              (fx>= p.long-min-repeats 2)
              (fx>= p.long-min-span 16)
              (fx>= p.cjk-clause-min-repeats 2)
              (fx>= p.cjk-clause-min-span 12)
              (fx>= p.consec-long-halt-threshold 1)
              (fx<= p.consec-long-halt-threshold 8)
              (fx>= p.cjk-density-threshold-pct 1)
              (fx<= p.cjk-density-threshold-pct 100)))))

(def (validate-cjk-stability-policy! p) => cjk-stability-policy
  (unless (admissible-cjk-stability-policy? p)
    (error "CjkStabilityPolicy.: inadmissible CJK stability policy violates SB-34b" p))
  (:- p cjk-stability-policy))

(def (proto->cjk-stability-policy proto) => cjk-stability-policy
  (make-cjk-stability-policy
    (:- (.@ proto enabled) :boolean)
    (:- (.@ proto tail-window) :fixnum)
    (:- (.@ proto short-max-period) :fixnum)
    (:- (.@ proto short-min-repeats) :fixnum)
    (:- (.@ proto short-min-span) :fixnum)
    (:- (.@ proto long-max-period) :fixnum)
    (:- (.@ proto long-min-repeats) :fixnum)
    (:- (.@ proto long-min-span) :fixnum)
    (:- (.@ proto cjk-clause-max-period) :fixnum)
    (:- (.@ proto cjk-clause-min-repeats) :fixnum)
    (:- (.@ proto cjk-clause-min-span) :fixnum)
    (:- (.@ proto consec-long-halt-threshold) :fixnum)
    (:- (.@ proto cjk-density-threshold-pct) :fixnum)))

(def CjkStabilityPolicyDefaultJson
  (let ((p (json-proto CjkStabilityPolicyContract
                       "../../specs/cjk-stability-default.json")))
    (force-object p)
    (validate-cjk-stability-policy! (proto->cjk-stability-policy p))
    p))

(.def (CjkStabilityPolicy. self [CjkStabilityPolicyDefaultJson])
  feature-name:        'dynamical-stability-cjk-stability
  implementation-name: 'poo-cjk-clause-and-dual-band-stability-feature
  to-struct:           (lambda () (proto->cjk-stability-policy self))
  admissible?:         admissible-cjk-stability-policy?
  validate!:           validate-cjk-stability-policy!)

;; Project a `Profiles.Config` `dynamical-stability-desc` (or policy/proto) fail-closed
;; into an admissible `cjk-stability-policy`.
(def (config-desc->cjk-stability-policy src) => cjk-stability-policy
  (let ((base (proto->cjk-stability-policy CjkStabilityPolicy.)))
    (cond
      ((cjk-stability-policy? src)
       (if (admissible-cjk-stability-policy? src) src base))
      ((dynamical-stability-desc? src)
       (let ((cand (make-cjk-stability-policy
                     (dynamical-stability-desc-cjk-stability-enabled src)
                     (dynamical-stability-desc-cjk-tail-window src)
                     (dynamical-stability-desc-cjk-short-max-period src)
                     (cjk-stability-policy-short-min-repeats base)
                     (cjk-stability-policy-short-min-span base)
                     (dynamical-stability-desc-cjk-long-max-period src)
                     (cjk-stability-policy-long-min-repeats base)
                     (cjk-stability-policy-long-min-span base)
                     (dynamical-stability-desc-cjk-clause-max-period src)
                     (cjk-stability-policy-cjk-clause-min-repeats base)
                     (dynamical-stability-desc-cjk-clause-min-span src)
                     (cjk-stability-policy-consec-long-halt-threshold base)
                     (dynamical-stability-desc-cjk-density-threshold-pct src))))
         (if (admissible-cjk-stability-policy? cand) cand base)))
      ((object? src)
       (let ((cand (proto->cjk-stability-policy src)))
         (if (admissible-cjk-stability-policy? cand) cand base)))
      (else base))))

;; Zero-allocation rolling observer tracking token IDs + `Std.Cjk` token flags.
(defstruct cjk-stability-observer
  ((policy            : cjk-stability-policy)
   (tail              : :s32vector)
   (flags             : :u8vector)
   (len               : :fixnum)
   (cjk-count         : :fixnum)
   (clause-breaks     : :fixnum)
   (consec-long-per   : :fixnum)
   (consec-short-per  : :fixnum)
   (tok-flags-fn      : :t))     ;; #f or (lambda (tid) -> fixnum Std.Cjk flag mask)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cjk-stability-observer)

(def (create-cjk-stability-observer
       policy:       (policy (proto->cjk-stability-policy CjkStabilityPolicy.))
       tok-flags-fn: (tok-flags-fn #f)) => cjk-stability-observer
  (let* ((p   (validate-cjk-stability-policy! (config-desc->cjk-stability-policy policy)))
         (cap (cjk-stability-policy-tail-window p)))
    (make-cjk-stability-observer
      p
      (make-s32vector cap 0)
      (make-u8vector cap 0)
      0 0 0 0 0
      (and (procedure? tok-flags-fn) tok-flags-fn))))

(def (cjk-stability-observer-reset! (obs : cjk-stability-observer)) => cjk-stability-observer
  (set! obs.len 0)
  (set! obs.cjk-count 0)
  (set! obs.clause-breaks 0)
  (set! obs.consec-long-per 0)
  (set! obs.consec-short-per 0)
  obs)

(def (cjk-stability-observer-tail-len (obs : cjk-stability-observer)) => :fixnum
  obs.len)

(def (cjk-stability-observer-cjk-density-pct (obs : cjk-stability-observer)) => :fixnum
  (if (fx<= obs.len 0)
    0
    (fxmin 100 (fxquotient (fx* obs.cjk-count 100) obs.len))))

(def (%flag-is-cjk? (m : :fixnum)) => :boolean
  (not (fx= (fxand m (fxior +CJK-FLAG-IDEOGRAPH+ +CJK-FLAG-PUNCT+)) 0)))

(def (%flag-is-clause-end? (m : :fixnum)) => :boolean
  (not (fx= (fxand m +CJK-FLAG-SENTENCE-END+) 0)))

(def (%push-one-tok! (obs : cjk-stability-observer) (tk : :fixnum) (fl : :fixnum)) => :void
  (let* ((tail obs.tail)
         (fvec obs.flags)
         (cap  (s32vector-length tail))
         (len  obs.len)
         (m    (fxand fl 7)))
    (if (fx< len cap)
      (begin
        (s32vector-set! tail len tk)
        (u8vector-set! fvec len m)
        (set! obs.len (fx+ len 1)))
      (let ((evicted (u8vector-ref fvec 0)))
        (when (%flag-is-cjk? evicted)
          (set! obs.cjk-count (fxmax 0 (fx- obs.cjk-count 1))))
        (when (%flag-is-clause-end? evicted)
          (set! obs.clause-breaks (fxmax 0 (fx- obs.clause-breaks 1))))
        (do ((j 1 (fx+ j 1))) ((fx>= j cap))
          (s32vector-set! tail (fx- j 1) (s32vector-ref tail j))
          (u8vector-set! fvec (fx- j 1) (u8vector-ref fvec j)))
        (s32vector-set! tail (fx- cap 1) tk)
        (u8vector-set! fvec (fx- cap 1) m)))
    (when (%flag-is-cjk? m)
      (set! obs.cjk-count (fx+ obs.cjk-count 1)))
    (when (%flag-is-clause-end? m)
      (set! obs.clause-breaks (fx+ obs.clause-breaks 1)))
    (void)))

(def (cjk-stability-observer-push!
       (obs : cjk-stability-observer)
       (acc : :s32vector)
       (n-toks : :fixnum)) => :fixnum
  (let ((fn obs.tok-flags-fn))
    (do ((i 0 (fx+ i 1))) ((fx>= i n-toks) obs.len)
      (let* ((tk (s32vector-ref acc i))
             (fl (if (procedure? fn)
                   (let ((r ((:- fn :procedure) tk)))
                     (if (fixnum? r) r 0))
                   0)))
        (%push-one-tok! obs tk fl)))))

(def (%tail-unique-count (tail : :s32vector) (tlen : :fixnum) (win : :fixnum)) => :fixnum
  (let* ((w     (fxmin (fxmax 0 tlen) (fxmax 0 win)))
         (start (fx- tlen w)))
    (let lp ((i start :- :fixnum) (uniq 0 :- :fixnum))
      (if (fx>= i tlen)
        uniq
        (let ((tk (s32vector-ref tail i)))
          (let dup ((j start :- :fixnum))
            (cond
              ((fx>= j i) (lp (fx+ i 1) (fx+ uniq 1)))
              ((fx= (s32vector-ref tail j) tk) (lp (fx+ i 1) uniq))
              (else (dup (fx+ j 1))))))))))

;; SB-40: Ultra-short CJK ideograph word-loop detector (`提示词×4+` or 2..4-tok CJK phrase×3+):
;; catches zero-punctuation abliterated CJK repetition with zero false positives on 3-char
;; reduplication (`哈哈哈`) or ASCII punctuation/indentation (`----`, `    `).
(def (%detect-cjk-short-ideograph-loop? (tail : :s32vector) (flags : :u8vector) (tlen : :fixnum)) => :boolean
  (let ((has-ideo? (lambda (base p)
                     (let ck ((i 0))
                       (cond ((fx>= i p) #f)
                             ((not (fx= (fxand (u8vector-ref flags (fx+ base i)) +CJK-FLAG-IDEOGRAPH+) 0)) #t)
                             (else (ck (fx+ i 1))))))))
    (let try-p ((p 1))
      (if (fx> p 4)
        #f
        (let* ((need-reps (if (fx= p 1) 4 3))
               (total     (fx* p need-reps)))
          (if (fx> total tlen)
            (try-p (fx+ p 1))
            (let ((base (fx- tlen total))
                  (span (fx* p (fx- need-reps 1))))
              (if (and (has-ideo? base p)
                       (let cmp ((i 0))
                         (cond ((fx>= i span) #t)
                               ((fx= (s32vector-ref tail (fx+ base i))
                                     (s32vector-ref tail (fx+ base (fx+ i p))))
                                (cmp (fx+ i 1)))
                               (else #f))))
                #t
                (try-p (fx+ p 1))))))))))

;; Evaluate one wave's accepted tokens (`acc[0..n-toks)`) in single pass (`extraForwardWaves == 0`).
(def (cjk-stability-observer-evaluate!
       (obs : cjk-stability-observer)
       (acc : :s32vector)
       (n-toks : :fixnum)) => cjk-stability-verdict
  (cjk-stability-observer-push! obs acc n-toks)
  (let* ((p      obs.policy)
         (tail   obs.tail)
         (fvec   obs.flags)
         (tlen   obs.len)
         (uniq16 (%tail-unique-count tail tlen 16))
         (dens   (cjk-stability-observer-cjk-density-pct obs))
         (brks   obs.clause-breaks)
         (cjk-sh? (and (cjk-stability-policy-enabled? p)
                       (%detect-cjk-short-ideograph-loop? tail fvec tlen)))
         (sp?    (or cjk-sh?
                     (detect-periodic-token-tail?
                       tail tlen
                       (cjk-stability-policy-short-max-period p)
                       (cjk-stability-policy-short-min-repeats p)
                       (cjk-stability-policy-short-min-span p))))
         (lp?    (detect-periodic-token-tail?
                   tail tlen
                   (cjk-stability-policy-long-max-period p)
                   (cjk-stability-policy-long-min-repeats p)
                   (cjk-stability-policy-long-min-span p)))
         ;; SB-34b CJK clause-cadence band: catches 16-23 token dense CJK sentence loops
         ;; below the 24-token English long-band floor without false-triggering clean prose.
         (cjk-on? (and (cjk-stability-policy-enabled? p)
                       (fx>= dens (cjk-stability-policy-cjk-density-threshold-pct p))
                       (fx>= brks 2)))
         (cp?    (and cjk-on?
                      (detect-periodic-token-tail?
                        tail tlen
                        (cjk-stability-policy-cjk-clause-max-period p)
                        (cjk-stability-policy-cjk-clause-min-repeats p)
                        (cjk-stability-policy-cjk-clause-min-span p))))
         (any-p? (or sp? lp? cp?))
         (long-or-clause? (or lp? cp?)))
    (set! obs.consec-long-per (if long-or-clause? (fx+ obs.consec-long-per 1) 0))
    (set! obs.consec-short-per (if sp? (fx+ obs.consec-short-per 1) 0))
    (let* ((hthr  (cjk-stability-policy-consec-long-halt-threshold p))
           (hard? (or cjk-sh?
                      (fx>= obs.consec-long-per hthr)
                      (fx>= obs.consec-short-per hthr)))
           (sper  (cond ((or long-or-clause? cjk-sh?) 3)
                        (sp? 2)
                        (else 0))))
      (make-cjk-stability-verdict
        sp? lp? cp? any-p? hard? uniq16 dens brks sper))))

;; SB-51: Early refusal-boundary saddle diagnosis (`extraForwardWaves == 0`, `headKernelForks == 0`):
;; detects emerging period-`p` (`1 <= p <= 8`) cycle onset BEFORE a 4-repeat hard-stop ruins output,
;; returning up to 4 deduplicated cycling token IDs to mask on the next `B=1` escape wave (`'()` if healthy).
(def (%dedup-tail-slice (tail : :s32vector) (start : :fixnum) (cnt : :fixnum) (cap : :fixnum)) => :list
  (let lp ((i 0 :- :fixnum) (acc '()) (n 0 :- :fixnum))
    (if (or (fx>= i cnt) (fx>= n cap))
      (reverse acc)
      (let ((tk (s32vector-ref tail (fx+ start i))))
        (if (memv tk acc)
          (lp (fx+ i 1) acc n)
          (lp (fx+ i 1) (cons tk acc) (fx+ n 1)))))))

(def (cjk-stability-observer-early-saddle-tokens (obs : cjk-stability-observer)) => :list
  (let* ((tail obs.tail)
         (fvec obs.flags)
         (tlen obs.len)
         (mostly-ideo? (lambda (base p)
                         (let ck ((i 0 :- :fixnum) (cnt 0 :- :fixnum))
                           (if (fx>= i p)
                             (and (fx> cnt 0) (fx>= (fx* cnt 2) p))
                             (ck (fx+ i 1)
                                 (if (not (fx= (fxand (u8vector-ref fvec (fx+ base i)) +CJK-FLAG-IDEOGRAPH+) 0))
                                   (fx+ cnt 1) cnt)))))))
    (let try-p ((p 1 :- :fixnum))
      (if (fx> p 8)
        '()
        (let* ((need-reps (cond ((fx= p 1) 3)
                                ((fx<= p 4) 2)
                                (else 2)))
               (total (fx* p need-reps)))
          (if (fx> total tlen)
            (try-p (fx+ p 1))
            (let* ((base (fx- tlen total))
                   (span (fx* p (fx- need-reps 1)))
                   ;; `SB-53d`: For 2-repeat short periods (`p in 2..8`), require `>= 50%` CJK ideograph
                   ;; density so ASCII markdown bullets (`\n    *   **`) inside `<think>` NEVER false-trigger!
                   (elig? (or (fx>= need-reps 3)
                              (mostly-ideo? base p))))
              (if (and elig?
                       (let cmp ((i 0 :- :fixnum))
                         (cond ((fx>= i span) #t)
                               ((fx= (s32vector-ref tail (fx+ base i))
                                     (s32vector-ref tail (fx+ base (fx+ i p))))
                                (cmp (fx+ i 1)))
                               (else #f))))
                (%dedup-tail-slice tail (fx- tlen p) p 4)
                (try-p (fx+ p 1))))))))))

;; Lightweight single-token stopper for sampled (`temp > 0`) turns across ALL uncensored profiles.
(def (create-cjk-stability-token-stopper
       policy:       (policy (proto->cjk-stability-policy CjkStabilityPolicy.))
       tok-flags-fn: (tok-flags-fn #f))
  (let ((obs (create-cjk-stability-observer policy: policy tok-flags-fn: tok-flags-fn))
        (one (make-s32vector 1 0))
        (stop? #f))
    (values
      (lambda (tk)
        (unless stop?
          (s32vector-set! one 0 tk)
          (let ((v (cjk-stability-observer-evaluate! obs one 1)))
            (when (or (cjk-stability-verdict-hard-stop? v)
                      (cjk-stability-verdict-long-periodic? v)
                      (cjk-stability-verdict-cjk-clause-periodic? v)
                      (fx>= (cjk-stability-observer-consec-short-per obs) 2))
              (set! stop? #t)))))
      (lambda () stop?))))

(.def CjkStability.
  feature-name:           'dynamical-stability-cjk-stability
  implementation-name:    'poo-cjk-clause-and-dual-band-stability-feature
  policy-prototype:       CjkStabilityPolicy.
  cjk-codec:              CjkTextCodec.
  admissible-policy?:     admissible-cjk-stability-policy?
  validate-policy!:       validate-cjk-stability-policy!
  config-desc->policy:    config-desc->cjk-stability-policy
  create-observer:        create-cjk-stability-observer
  reset-observer!:        cjk-stability-observer-reset!
  evaluate-wave!:         cjk-stability-observer-evaluate!
  early-saddle-tokens:    cjk-stability-observer-early-saddle-tokens
  create-token-stopper:   create-cjk-stability-token-stopper)

(def CjkStabilityExports
  (.o (feature := 'dynamical-stability-cjk-stability)
      (implementation := 'poo-cjk-clause-and-dual-band-stability-feature)
      (library := 'tao3k/kontinuum/runtime/dynamical-stability/features/cjk-stability/interface)
      (cjk-stability-prototype := CjkStability.)
      (policy-prototype := CjkStabilityPolicy.)
      (cjk-codec := CjkTextCodec.)
      (admissible-policy? := admissible-cjk-stability-policy?)
      (validate-policy! := validate-cjk-stability-policy!)
      (config-desc->policy := config-desc->cjk-stability-policy)
      (create-observer := create-cjk-stability-observer)
      (reset-observer! := cjk-stability-observer-reset!)
      (evaluate-wave! := cjk-stability-observer-evaluate!)
      (early-saddle-tokens := cjk-stability-observer-early-saddle-tokens)
      (create-token-stopper := create-cjk-stability-token-stopper)
      (verdict-any-periodic? := cjk-stability-verdict-any-periodic?)
      (verdict-long-periodic? := cjk-stability-verdict-long-periodic?)
      (verdict-cjk-clause-periodic? := cjk-stability-verdict-cjk-clause-periodic?)
      (verdict-hard-stop? := cjk-stability-verdict-hard-stop?)
      (verdict-uniq16 := cjk-stability-verdict-uniq16)
      (verdict-cjk-density-pct := cjk-stability-verdict-cjk-density-pct)
      (verdict-sustained-periods := cjk-stability-verdict-sustained-periods)))

(def (EnableCjkStability (inherited :~ object?))
  (.o (:: self inherited)
      (cjk-stability := CjkStabilityExports)))
