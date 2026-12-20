;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/turn-stability-stepper
;;;
;;; Decoupled Pre-Egress Dynamical Stability, CJK Recurrence, & Reasoning Causal
;;; Anti-Collapse Wave Stepper for Live Decode Waves.
;;;
;;; Extracted from `wave-session-runner.ss` to keep decode-loop orchestration and
;;; dynamical stability governance cleanly separated and under 850 lines each.
;;; Uses strided healthy-wave DFlash residual tap observation (`wave-idx: waves`)
;;; so healthy decode waves skip redundant synchronous GPU D2H readbacks (-87.5%)
;;; while periodic/saddle signals remain 100% zero-delay verified.
;;;
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO model hardcodes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
                 stability-loop-evidence-sound?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
                 dflash-block-engine?
                 dflash-engine-sample-tap-hamming-dist!
                 dflash-engine-veto-periodic-loop!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-set-pos! gpu-prog-has-recurrent?)
        (only-in :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
                 logit-entropy-sensor? logit-entropy-sensor-stats)
        "worker-acceleration-telemetry.ss")

(export
  full-rt-step-decode-wave-stability!)

(def (%filter-non-eos-bans (sub : :list) (base : :list) (eos-ids : :list) (close-think-tok : :fixnum)) => :list
  (if (not (pair? sub))
    base
    (let filt ((xs sub) (acc-b base))
      (if (null? xs)
        acc-b
        (let ((tk (car xs)))
          (if (or (memv tk eos-ids)
                  (and (fx>= close-think-tok 0) (fx= tk close-think-tok))
                  (memv tk acc-b))
            (filt (cdr xs) acc-b)
            (filt (cdr xs) (cons tk acc-b))))))))

;; Pre-egress stability & causal governance wave evaluation:
;; Evaluates `Runtime.DynamicalStability` + `CjkLoopObserver` + `ReasoningCausalAntiCollapse`
;; + strided residual tap observer strictly BEFORE `emit-token!` / `flush-wave!`.
;; Returns `(values eff-n stop-by-stability? next-esc-used next-forced-closed?)`.
(def (full-rt-step-decode-wave-stability!
       prog ws df sens stab cobs hring cgov
       jl ds cjkf cac
       (acc : :s32vector) (n-acc : :fixnum)
       (emitted : :fixnum) (waves : :fixnum)
       (in-think? : :boolean) (close-think-tok : :fixnum) (eos-ids : :list)
       (esc-used : :fixnum) (forced-closed? : :boolean)
       (info-exhausted-fn : :procedure))
  (if (not stab)
    (values n-acc #f esc-used forced-closed?)
    (let* ((verd   ((.@ cjkf evaluate-wave!) cobs acc n-acc))
           (sad-tk0 ((.@ cjkf early-saddle-tokens) cobs))
           (par-tk  ((.@ cjkf paragraph-loop-tokens) cobs))
           (sad-tk  (if (pair? sad-tk0) sad-tk0 par-tk))
           (sad?   (pair? sad-tk))
           (per?   (or ((.@ cjkf verdict-any-periodic?) verd) sad?))
           (hard?  ((.@ cjkf verdict-hard-stop?) verd))
           (uniq16 ((.@ cjkf verdict-uniq16) verd))
           (sper0  ((.@ cjkf verdict-sustained-periods) verd))
           (exh?   (and (info-exhausted-fn) #t))
           ;; Strided healthy-wave tap observation: 100% immediate when `per? = #t`
           ;; or `ema-init? = #f`; strides healthy waves by 8 (-87.5% GPU D2H stalls).
           (tap-d  (if (dflash-block-engine? df)
                     (dflash-engine-sample-tap-hamming-dist! df per? wave-idx: waves)
                     -1))
           (fresh? (fx>= tap-d 0))
           (d-obs  (cond (fresh? tap-d)
                         (per? 0)
                         (else 64)))
           ;; Healthy diverse CJK/EN prose (`per? = #f`, `uniq16 >= 6`) NEVER false-triggers loop stop.
           (rec?   (or sad?
                       (stability-loop-evidence-sound?
                         per? fresh? exh? d-obs 6 uniq16 6)))
           (att-tk (if (pair? sad-tk) (car sad-tk)
                     (if (fx> n-acc 0) (s32vector-ref acc 0) -1)))
           (sil-mm (if (logit-entropy-sensor? sens)
                     (let* ((st (logit-entropy-sensor-stats sens))
                            (p  (and (pair? st) (assq 'last-wave-min-margin st))))
                       (if (and p (real? (cdr p))) (exact->inexact (cdr p)) -1.0))
                     -1.0))
           (cur-kv (:- (gpu-prog-pos prog) :fixnum))
           ;; Live unbuffered SSE streams CANNOT rewind already-emitted tokens without duplicating text.
           (cverd  (and cgov ((.@ cac step-wave!) cgov (or per? rec?) hard? uniq16 att-tk
                              silicon-min-margin: sil-mm
                              cur-kv-pos: cur-kv
                              can-excise?: #f)))
           (c-stag?  (and cverd ((.@ cac verdict-stagnant?) cverd)))
           (c-skel?  (and cverd ((.@ cac verdict-skeleton-loop?) cverd)))
           (c-close? (and cverd ((.@ cac verdict-close-think?) cverd)))
           (c-hstop? (and cverd ((.@ cac verdict-unrecoverable-stop?) cverd)))
           (c-exc-p  (if cverd ((.@ cac verdict-excise-to-pos) cverd) -1))
           (c-delta  (if cverd ((.@ cac verdict-damping-delta) cverd) 14.0))
           (c-dtoks  (if cverd ((.@ cac verdict-active-damped-toks) cverd) '()))
           (c-sub    (if cverd ((.@ cac verdict-subspace-ban-toks) cverd) '()))
           (c-stalls (if cverd ((.@ cac verdict-consec-stalls) cverd) 0))
           (_pub-cs  (when (and cgov (fx= (fxand waves 7) 0))
                       (worker-set-live-causal-stats! ((.@ cac stats) cgov))))
           (prog?  (and (not per?) (not c-skel?) (or (fx< emitted 16) (fx>= uniq16 6))))
           (spec0  (fxmax 0 (fx- n-acc 1)))
           (sustained-rec? (or hard? c-hstop? (and (or rec? c-skel?) (fx>= c-stalls 2))))
           (sper-ev (if (or c-hstop? (and hard? (not in-think?) (fx>= c-stalls 3)))
                      (fxmax 3 sper0)
                      (if sustained-rec? 1 0)))
           (ev     ((.@ ds make-evidence)
                    #f                  ;; legal-close?
                    #f                  ;; eos-hazard-active?
                    exh?                ;; innovation-exhausted?
                    sustained-rec?      ;; centered-recurrence?
                    prog?               ;; ast-cursor-advanced?
                    sper-ev             ;; sustained-loop-periods
                    emitted             ;; recurrence-origin
                    #t))                ;; has-matching-gdn-snap?
           (rcpt   ((.@ ds step-wave!)
                    stab ev
                    d-obs: d-obs
                    periodic-draft-span?: (or per? c-skel?)
                    raw-draft-len: spec0))
           (reg    ((.@ ds receipt-regime) rcpt))
           (esc?   (or per? rec? c-skel? c-stag?
                       (eq? reg 'rollback-excise-and-ban)
                       (eq? reg 'forward-span-mask-and-ban)))
           (stop?  (if cgov
                     c-hstop?
                     (or (eq? reg 'clean-stop-graceful)
                         (eq? reg 'clean-stop-with-closure)
                         (and hard? (not esc?)))))
           (veto?  (or per? c-skel? stop? esc?))
           (cap-n  (if (and veto? (fx> n-acc 1)) 1 n-acc))
           (next-esc esc-used)
           (next-fc  forced-closed?))
      (when (and veto? (fx> (fx- n-acc cap-n) 0))
        ((.@ cjkf rollback-observer!) cobs (fx- n-acc cap-n)))
      (if esc?
        (let* ((base-ban (if (pair? sad-tk) sad-tk (list (s32vector-ref acc 0))))
               (ng-esc   ((.@ cjkf ngram-breaker-tokens) cobs))
               (b1       (if (pair? ng-esc) (append base-ban ng-esc) base-ban))
               (b2       (if (pair? c-dtoks) (append b1 c-dtoks) b1))
               (ban-l    (%filter-non-eos-bans c-sub b2 eos-ids close-think-tok))
               (eff-ttl  (if (pair? c-sub) ((.@ cac policy-subspace-ttl)) 1))
               (eff-d    (if (fl> c-delta 0.0) c-delta 14.0))
               (ftok     (if (and in-think?
                                  (or c-close? (fx>= c-stalls 3))
                                  (fx>= close-think-tok 0)
                                  (not (memv close-think-tok ban-l)))
                           close-think-tok
                           -1)))
          (set! next-esc (fx+ esc-used 1))
          (when (fx>= ftok 0) (set! next-fc #t))
          ((.@ jl pb-set-escape-directive!) ws ban-l eff-ttl ftok eff-d))
        (begin
          (when hring ((.@ cjkf horizon-observe-obs!) hring cobs cap-n))
          (let* ((ng-ban ((.@ cjkf ngram-breaker-tokens) cobs))
                 (hr-ban (if hring ((.@ cjkf horizon-query-ban-toks) hring cobs) '()))
                 (s0     (cond ((null? hr-ban) ng-ban)
                               ((null? ng-ban) hr-ban)
                               (else (append ng-ban hr-ban))))
                 (s1     (%filter-non-eos-bans c-sub s0 eos-ids close-think-tok))
                 (all-sb (if (pair? c-dtoks) (append c-dtoks s1) s1))
                 (s-del  (if (pair? s0) (flmax 7.5 c-delta) c-delta)))
            (when (and (pair? all-sb) (fl> s-del 0.0))
              ((.@ jl pb-set-soft-ban-toks!) ws all-sb s-del)))))
      (when (fx> cap-n 1)
        ((.@ ds commit-partial-wave!) stab (fx- cap-n 1) (fx- cap-n 1)))
      (when (or veto? (fx>= c-exc-p 0))
        (let* ((cur-p (:- (gpu-prog-pos prog) :fixnum))
               (drop  (fx- n-acc cap-n))
               (tgt-p (cond
                        ((and (fx>= c-exc-p 0)
                              (not (gpu-prog-has-recurrent? prog))
                              (fx< c-exc-p cur-p))
                         (gpu-prog-set-pos! prog c-exc-p)
                         c-exc-p)
                        ((and (fx> drop 0) (not (gpu-prog-has-recurrent? prog)))
                         (let ((np (fxmax 0 (fx- cur-p drop))))
                           (gpu-prog-set-pos! prog np)
                           np))
                        (else cur-p))))
          (when (dflash-block-engine? df)
            (dflash-engine-veto-periodic-loop! df tgt-p (fx> drop 0)))))
      (values cap-n stop? next-esc next-fc))))
