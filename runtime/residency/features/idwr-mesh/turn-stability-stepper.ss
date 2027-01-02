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
        (only-in :tao3k/kontinuum/std/decoding/objects
                 effective-stability-cap-n)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-set-pos! gpu-prog-has-recurrent?)
        (only-in :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
                 logit-entropy-sensor?
                 logit-entropy-sensor-fresh-polls
                 logit-entropy-sensor-last-wave-spine-h
                 logit-entropy-sensor-last-wave-min-margin)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-set-bt-mcde-active!)
        (only-in :tao3k/kontinuum/runtime/edvm/types
                 beyond-transformer-session?
                 beyond-transformer-verdict-should-close?)
        (only-in :tao3k/kontinuum/runtime/edvm/objects
                 beyond-transformer-observe-wave!
                 beyond-transformer-evaluate-mcde-moe!
                 beyond-transformer-session-boundary-safe?
                 beyond-transformer-session-stats)
        "worker-acceleration-telemetry.ss")

(export
  (struct-out turn-stability-dispatch)
  build-turn-stability-dispatch
  stability-triggers-hard-veto?
  stability-think-force-close-admissible?
  full-rt-step-decode-wave-stability!)

;; Per-turn hoisted POO feature method table (`0` dynamic `.@` lookups per decode wave!).
(defstruct turn-stability-dispatch
  (pb-set-escape!
   pb-set-soft-ban!
   df-engine?
   df-sample-tap-hamming!
   df-veto-periodic-loop!
   loop-evidence-sound?
   ds-make-evidence
   ds-step-wave!
   ds-receipt-regime
   ds-commit-partial-wave!
   cjk-eval-wave!
   cjk-early-saddle
   cjk-para-loop
   cjk-any-periodic?
   cjk-hard-stop?
   cjk-uniq16
   cjk-sustained-periods
   cjk-rollback!
   cjk-reset!
   cjk-ngram-breakers
   cjk-horizon-observe!
   cjk-horizon-bans
   cac-step-wave!
   cac-stagnant?
   cac-skeleton-loop?
   cac-close-think?
   cac-unrec-stop?
   cac-excise-pos
   cac-damping-delta
   cac-active-damped
   cac-subspace-bans
   cac-consec-stalls
   cac-stats
   cac-subspace-ttl)
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/residency#turn-stability-dispatch)

(def (build-turn-stability-dispatch jl ds cjkf cac) => turn-stability-dispatch
  (make-turn-stability-dispatch
    (.@ jl pb-set-escape-directive!)
    (.@ jl pb-set-soft-ban-toks!)
    (.@ jl dflash-engine?)
    (.@ jl dflash-sample-tap-hamming-dist!)
    (.@ jl dflash-veto-periodic-loop!)
    (.@ jl stability-loop-evidence-sound?)
    (.@ ds make-evidence)
    (.@ ds step-wave!)
    (.@ ds receipt-regime)
    (.@ ds commit-partial-wave!)
    (.@ cjkf evaluate-wave!)
    (.@ cjkf early-saddle-tokens)
    (.@ cjkf paragraph-loop-tokens)
    (.@ cjkf verdict-any-periodic?)
    (.@ cjkf verdict-hard-stop?)
    (.@ cjkf verdict-uniq16)
    (.@ cjkf verdict-sustained-periods)
    (.@ cjkf rollback-observer!)
    (.@ cjkf reset-observer!)
    (.@ cjkf ngram-breaker-tokens)
    (.@ cjkf horizon-observe-obs!)
    (.@ cjkf horizon-query-ban-toks)
    (.@ cac step-wave!)
    (.@ cac verdict-stagnant?)
    (.@ cac verdict-skeleton-loop?)
    (.@ cac verdict-close-think?)
    (.@ cac verdict-unrecoverable-stop?)
    (.@ cac verdict-excise-to-pos)
    (.@ cac verdict-damping-delta)
    (.@ cac verdict-active-damped-toks)
    (.@ cac verdict-subspace-ban-toks)
    (.@ cac verdict-consec-stalls)
    (.@ cac stats)
    (.@ cac policy-subspace-ttl)))

;; Pure Lean-bound non-periodic hard-veto guard
;; (`RegShareGqaAsyncEgressAndCacFuzzySafety.lean` Theorems 17-18):
;; An isolated mild single-wave warning (`per? = #f`, `skel? = #f`, `stop? = #f`,
;; `reg-esc? = #f`, `consec-stalls < 2`) applies soft damping ONLY and NEVER vetoes
;; DFlash or drops speculative tokens.
(def (stability-triggers-hard-veto?
       (per? : :boolean)
       (skel? : :boolean)
       (stop? : :boolean)
       (reg-esc? : :boolean)
       (consec-stalls : :fixnum)) => :boolean
  (or per? skel? stop? reg-esc? (fx>= consec-stalls 2)))

;; Pure exact-lossless think force-close firewall:
;; Under `exact-lossless? = #t`, neither `BeyondTransformer` (`bt-fold?`) nor
;; structural-skeleton similarity heuristics (`c-close?`, any `c-stalls`) may
;; prematurely inject `close-think-tok` during enumerated lists or Org tables;
;; only genuine catastrophic unrecoverable collapse (`c-hstop?`) may force-close,
;; while bounded thinking budgets remain governed solely by `ect-stream-guard`.
(def (stability-think-force-close-admissible?
       (in-think? : :boolean)
       (exact-lossless? : :boolean)
       (bt-fold? : :boolean)
       (bt-bnd-ok? : :boolean)
       (c-close? : :boolean)
       (c-hstop? : :boolean)
       (c-stalls : :fixnum)
       (has-close-tok? : :boolean)) => :boolean
  (and in-think?
       has-close-tok?
       (if exact-lossless?
         c-hstop?
         (or bt-fold?
             (and bt-bnd-ok? (or c-close? (fx>= c-stalls 3)))
             (fx>= c-stalls 5)))))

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
       (disp : turn-stability-dispatch)
       (acc : :s32vector) (n-acc : :fixnum)
       (emitted : :fixnum) (waves : :fixnum)
       (in-think? : :boolean) (close-think-tok : :fixnum) (eos-ids : :list)
       (esc-used : :fixnum) (forced-closed? : :boolean)
       (info-exhausted-fn : :procedure)
       pre-sil-mm:       (pre-sil-mm #f)
       pre-sil-h:        (pre-sil-h #f)
       pre-kv-pos:       (pre-kv-pos -1)
       pre-has-recur?:   (pre-has-recur? #f)
       bt-sess:          (bt-sess-opt #f)
       exact-lossless?:  (exact-lossless? : :boolean := #f)
       on-prog-rollback!: (on-prog-rollback! #f)
       allow-retroactive-truncate?: (allow-retroactive-truncate? : :boolean := #t))
  (if (not stab)
    (values n-acc #f esc-used forced-closed?)
    (using (d disp :- turn-stability-dispatch)
    (let* ((verd   (d.cjk-eval-wave! cobs acc n-acc))
           (sad-tk0 (d.cjk-early-saddle cobs))
           (par-tk  (d.cjk-para-loop cobs))
           (sad-tk  (if (pair? sad-tk0) sad-tk0 par-tk))
           (sad?   (pair? sad-tk))
           (per?   (or (d.cjk-any-periodic? verd) sad?))
           (hard?  (d.cjk-hard-stop? verd))
           (uniq16 (d.cjk-uniq16 verd))
           (sper0  (d.cjk-sustained-periods verd))
           (exh?   (and (info-exhausted-fn) #t))
           ;; Strided healthy-wave tap observation: 100% immediate when `per? = #t`
           ;; or `ema-init? = #f`; strides healthy waves by 8 (-87.5% GPU D2H stalls).
           (tap-d  (if (d.df-engine? df)
                     (d.df-sample-tap-hamming! df per? wave-idx: waves)
                     -1))
           (fresh? (fx>= tap-d 0))
           (d-obs  (cond (fresh? tap-d)
                         (per? 0)
                         (else 64)))
           ;; Healthy diverse CJK/EN prose (`per? = #f`, `uniq16 >= 6`) NEVER false-triggers loop stop.
           (rec?   (or sad?
                       (d.loop-evidence-sound?
                         per? fresh? exh? d-obs 6 uniq16 6)))
           (att-tk (if (pair? sad-tk) (car sad-tk)
                     (if (fx> n-acc 0) (s32vector-ref acc 0) -1)))
           ;; Zero-allocation direct silicon margin read (or Stage-1 pre-sampled snapshot).
           (sil-mm (cond
                     ((flonum? pre-sil-mm) pre-sil-mm)
                     ((and (logit-entropy-sensor? sens)
                           (fx> (logit-entropy-sensor-fresh-polls sens) 0))
                      (logit-entropy-sensor-last-wave-min-margin sens))
                     (else -1.0)))
           (sil-h  (cond
                     ((flonum? pre-sil-h) pre-sil-h)
                     ((and (logit-entropy-sensor? sens)
                           (fx> (logit-entropy-sensor-fresh-polls sens) 0))
                      (logit-entropy-sensor-last-wave-spine-h sens))
                     (else -1.0)))
           (cur-kv (if (fx>= pre-kv-pos 0)
                     pre-kv-pos
                     (:- (gpu-prog-pos prog) :fixnum)))
           ;; Live unbuffered SSE streams CANNOT rewind already-emitted tokens without duplicating text.
           (cverd  (and cgov (d.cac-step-wave! cgov (or per? rec?) hard? uniq16 att-tk
                               silicon-min-margin: sil-mm
                               cur-kv-pos: cur-kv
                               can-excise?: #f)))
           (c-stag?  (and cverd (d.cac-stagnant? cverd)))
           (c-skel?  (and cverd (d.cac-skeleton-loop? cverd)))
           (c-close? (and cverd (d.cac-close-think? cverd)))
           (c-hstop? (and cverd (d.cac-unrec-stop? cverd)))
           (c-exc-p  (if cverd (d.cac-excise-pos cverd) -1))
           (c-delta  (if cverd (d.cac-damping-delta cverd) 14.0))
           (c-dtoks  (if cverd (d.cac-active-damped cverd) '()))
           (c-sub    (if cverd (d.cac-subspace-bans cverd) '()))
           (c-stalls (if cverd (d.cac-consec-stalls cverd) 0))
           (c-stats  (and cgov (d.cac-stats cgov)))
           (c-risk-m (let ((rp (and (list? c-stats) (assq 'risk-milli c-stats))))
                       (if (and rp (fixnum? (cdr rp))) (:- (cdr rp) :fixnum) 0)))
           (_pub-cs  (when (and c-stats (fx= (fxand waves 7) 0))
                       (worker-set-live-causal-stats! c-stats)))
           ;; First-class top-level `Runtime.BeyondTransformer` epistemic `<think>` convergence/spin fold
           ;; (`BeyondTransformerRuntimeComponentLaw.lean`, `BT-1..BT-4`, fail-closed on JSON/lossless).
           (bt-h-mb  (if (and (flonum? sil-h) (flfinite? sil-h) (fl>= sil-h 0.0))
                       (inexact->exact (round (fl* sil-h 1000.0))) -1))
           (bt-m-mi  (if (and (flonum? sil-mm) (flfinite? sil-mm) (fl>= sil-mm 0.0))
                       (inexact->exact (round (fl* sil-mm 1000.0))) -1))
           (bt-spin? (or per? rec? c-skel? c-stag? (and (fx>= emitted 16) (fx< uniq16 6))))
           (bt-verd  (and (beyond-transformer-session? bt-sess-opt)
                          (beyond-transformer-observe-wave!
                            bt-sess-opt n-acc in-think? (fx>= close-think-tok 0)
                            bt-spin? bt-h-mb bt-m-mi c-risk-m cur-kv
                            info-exhausted?: exh?)))
           (bt-fold? (and bt-verd (beyond-transformer-verdict-should-close? bt-verd)))
           (bt-mcde? (and (beyond-transformer-session? bt-sess-opt)
                          (beyond-transformer-evaluate-mcde-moe! bt-sess-opt bt-h-mb bt-m-mi)))
           (_set-mcde (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
                        (when (pre-wired-expert-slab-driver? pdrv)
                          (pre-wired-expert-slab-driver-set-bt-mcde-active! pdrv (and bt-mcde? #t)))))
           (_pub-bt  (when (and (beyond-transformer-session? bt-sess-opt)
                                (or bt-fold? bt-mcde? (fx= (fxand waves 7) 0)))
                       (worker-set-live-beyond-transformer-stats!
                         (beyond-transformer-session-stats bt-sess-opt))))
           (prog?  (and (not per?) (not c-skel?) (or (fx< emitted 16) (fx>= uniq16 6))))
           (spec0  (fxmax 0 (fx- n-acc 1)))
           (sustained-rec? (or hard? c-hstop? (and (or rec? c-skel?) (fx>= c-stalls 2))))
           (sper-ev (if (or c-hstop? (and hard? (not in-think?) (fx>= c-stalls 3)))
                      (fxmax 3 sper0)
                      (if sustained-rec? 1 0)))
           (ev     (d.ds-make-evidence
                    #f                  ;; legal-close?
                    #f                  ;; eos-hazard-active?
                    exh?                ;; innovation-exhausted?
                    sustained-rec?      ;; centered-recurrence?
                    prog?               ;; ast-cursor-advanced?
                    sper-ev             ;; sustained-loop-periods
                    emitted             ;; recurrence-origin
                    #t))                ;; has-matching-gdn-snap?
           (rcpt   (d.ds-step-wave!
                    stab ev
                    d-obs: d-obs
                    periodic-draft-span?: (or per? c-skel?)
                    raw-draft-len: spec0))
           (reg    (d.ds-receipt-regime rcpt))
           (reg-esc? (or (eq? reg 'rollback-excise-and-ban)
                         (eq? reg 'forward-span-mask-and-ban)))
           (stop?  (if cgov
                     c-hstop?
                     (or (eq? reg 'clean-stop-graceful)
                         (eq? reg 'clean-stop-with-closure)
                         (and hard? (not (or per? rec? c-skel? reg-esc?))))))
           (veto?  (stability-triggers-hard-veto? (or per? rec?) c-skel? stop? reg-esc? c-stalls))
           (esc?   (or veto? bt-fold? (and c-stag? (fx>= c-stalls 2))))
           (cap-n  (effective-stability-cap-n allow-retroactive-truncate? veto? n-acc))
           (next-esc esc-used)
           (next-fc  forced-closed?))
      (when (and veto? (fx> (fx- n-acc cap-n) 0))
        (d.cjk-rollback! cobs (fx- n-acc cap-n)))
      (if esc?
        (let* ((base-ban (if (and bt-fold? (not veto?)) '()
                           (if (pair? sad-tk) sad-tk (list (s32vector-ref acc 0)))))
               (ng-esc   (if (and bt-fold? (not veto?)) '() (d.cjk-ngram-breakers cobs)))
               (b1       (if (pair? ng-esc) (append base-ban ng-esc) base-ban))
               (b2       (if (pair? c-dtoks) (append b1 c-dtoks) b1))
               (ban-l    (%filter-non-eos-bans c-sub b2 eos-ids close-think-tok))
               (eff-ttl  (if (pair? c-sub) (d.cac-subspace-ttl) 1))
               (eff-d    (if (fl> c-delta 0.0) c-delta 14.0))
               (bt-bnd-ok? (or (not (beyond-transformer-session? bt-sess-opt))
                               (beyond-transformer-session-boundary-safe? bt-sess-opt)))
               (can-close? (stability-think-force-close-admissible?
                             in-think? exact-lossless?
                             (and bt-fold? #t) (and bt-bnd-ok? #t)
                             (and c-close? #t) (and c-hstop? #t)
                             c-stalls (fx>= close-think-tok 0)))
               (ftok     (if (and can-close?
                                  (not (memv close-think-tok ban-l)))
                           close-think-tok
                           -1)))
          (set! next-esc (fx+ esc-used 1))
          (when (fx>= ftok 0) (set! next-fc #t))
          (d.pb-set-escape! ws ban-l eff-ttl ftok eff-d))
        (begin
          (when hring (d.cjk-horizon-observe! hring cobs cap-n))
          (let* ((ng-ban (d.cjk-ngram-breakers cobs))
                 (hr-ban (if hring (d.cjk-horizon-bans hring cobs) '()))
                 (s0     (cond ((null? hr-ban) ng-ban)
                               ((null? ng-ban) hr-ban)
                               (else (append ng-ban hr-ban))))
                 (s1     (%filter-non-eos-bans c-sub s0 eos-ids close-think-tok))
                 (all-sb (if (pair? c-dtoks) (append c-dtoks s1) s1))
                 (s-del  (if (pair? s0) (flmax 7.5 c-delta) c-delta)))
            (when (and (pair? all-sb) (fl> s-del 0.0))
              (d.pb-set-soft-ban! ws all-sb s-del)))))
      (when (fx> cap-n 1)
        (d.ds-commit-partial-wave! stab (fx- cap-n 1) (fx- cap-n 1)))
      (when (or veto? (fx>= c-exc-p 0))
        (let* ((drop (fx- n-acc cap-n))
               (eff-exc-p (if allow-retroactive-truncate? c-exc-p -1)))
          (if (procedure? on-prog-rollback!)
            (on-prog-rollback! drop eff-exc-p (and (d.df-engine? df) #t))
            (let* ((cur-p (if (fx>= pre-kv-pos 0) pre-kv-pos (:- (gpu-prog-pos prog) :fixnum)))
                   (rec?  (if prog (gpu-prog-has-recurrent? prog) pre-has-recur?))
                   (tgt-p (cond
                            ((and (fx>= eff-exc-p 0)
                                  (not rec?)
                                  (fx< eff-exc-p cur-p))
                             (gpu-prog-set-pos! prog eff-exc-p)
                             eff-exc-p)
                            ((and (fx> drop 0) (not rec?))
                             (let ((np (fxmax 0 (fx- cur-p drop))))
                               (gpu-prog-set-pos! prog np)
                               np))
                            (else cur-p))))
              (when (d.df-engine? df)
                (d.df-veto-periodic-loop! df tgt-p (fx> drop 0)))))))
      (values cap-n stop? next-esc next-fc)))))
