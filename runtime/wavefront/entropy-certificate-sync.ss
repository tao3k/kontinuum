;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop Entropy-to-Certificate Bridge (`runtime/wavefront/entropy-certificate-sync.ss`).
;;;
;;; Connects live `LogitEntropySensor.` wave readings into `EntropyCertificateContinuumGovernor.`
;;; and drives zero-recompile in-place GPU certificate morphing across BOTH:
;;;   - Dim 1 `CertifiedSuper32AttentionBank.` (`wave_ctrl` in-place write)
;;;   - Dim 3 `HolographicMoeCoRouter.` (`16 B` `ctrl_buf` in-place write)
;;; with immediate 0-wave snap-back to `ZeroUlpExactCert.` on any stale reading,
;;; surprisal spike (`H > 3.50b`), or narrow top1-top2 logit margin (`< 0.25`),
;;; strictly enforcing the immutable caller floor and dual-accelerator parity
;;; proved in `CertificateMorphAndSwapGuardSafety.lean`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call)
        (only-in :tao3k/kontinuum/std/contracts/objects RateDistortionContractMixin.)
        :tao3k/kontinuum/std/algorithms/certificate-morph-and-swap-guard-policy
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget
        :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "certified-mimo-splitk-plan.ss"
        "certified-super32-driver.ss"
        "holographic-moe-corouter.ss"
        "graph-dispatch-encoder.ss")

(export
  (struct-out entropy-certificate-bridge)
  create-entropy-certificate-bridge
  entropy-certificate-bridge-reset!
  entropy-certificate-bridge-set-async-deferred!
  entropy-certificate-bridge-drain-deferred!
  entropy-certificate-bridge-set-protected-span!
  entropy-certificate-bridge-observe-wave!
  entropy-certificate-bridge-stats
  EntropyCertificateBridge.)

(def (%rank->cert (rank : :fixnum))
  (cond
    ((fx>= rank +cert-rank-zero-ulp+) ZeroUlpExactCert.)
    ((fx= rank +cert-rank-argmax+)    ArgmaxInvariantCert.)
    (else                             BoundedKlCert.)))

(def (%rank->symbol (rank : :fixnum)) => :symbol
  (cond
    ((fx>= rank +cert-rank-zero-ulp+) 'zero-ulp-exact)
    ((fx= rank +cert-rank-argmax+)    'argmax-invariant)
    (else                             'bounded-kl)))

(def (%slab-cert-kind->rank (ck : :symbol)) => :fixnum
  (cond
    ((eq? ck 'zero-ulp-exact)   +cert-rank-zero-ulp+)
    ((eq? ck 'argmax-invariant) +cert-rank-argmax+)
    (else                       +cert-rank-bounded-kl+)))

(defstruct entropy-certificate-bridge
  ((governor        : entropy-cert-governor)
   (floor-rank      : :fixnum)
   (span-guard-rank : :fixnum)
   (asym-root-exact? : :boolean)
   (in-protected-span? : :boolean)
   (gov-rank        : :fixnum)
   (eff-rank        : :fixnum)
   (calm-dwell      : :fixnum)
   (cs32-opt        : :t)
   (holo-opt        : :t)
   (tenc-opt        : :t)
   (slab-drv-opt    : :t)
   (entropy-slab-drv-opt : :t)
   (residency-pol   : :t)
   (waves-observed  : :fixnum)
   (morph-count     : :fixnum)
   (tighten-count   : :fixnum)
   (relax-count     : :fixnum)
   (tape-promos     : :fixnum)
   (margin-snaps    : :fixnum)
   (slab-syncs      : :fixnum)
   (span-snaps      : :fixnum)
   (span-transitions : :fixnum)
   (async-deferred-box : :t)
   (pending-span-box   : :t)
   (pending-reset-box  : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#entropy-certificate-bridge)

(def (%apply-cert-in-place! (b : entropy-certificate-bridge) (rank : :fixnum)) => :void
  (let ((cert (%rank->cert rank)))
    (when (certified-super32-bank? b.cs32-opt)
      (let* ((cs   (:- b.cs32-opt certified-super32-bank))
             (pr?  (certified-super32-bank-set-certificate! cs cert)))
        (when pr?
          (let ((sb (certified-super32-bank-splitk-bundle cs)))
            (when (certified-mimo-splitk-bundle? sb)
              (set! (certified-mimo-splitk-bundle-unified-cert-tape?
                      (:- sb certified-mimo-splitk-bundle)) #t)))
          (when (graph-tape-encoder? b.tenc-opt)
            (graph-tape-invalidate-tapes! (:- b.tenc-opt graph-tape-encoder)))
          (set! b.tape-promos (fx+ b.tape-promos 1)))))
    (when (holographic-moe-corouter? b.holo-opt)
      (holographic-moe-corouter-set-certificate!
        (:- b.holo-opt holographic-moe-corouter) cert))
    ;; Triple-accelerator in-place sync into `PreWiredExpertSlabDriver.`
    ;; and certificate-stratified POO residency staging knobs (`0` recompile, `0` evictions!).
    (when (pre-wired-expert-slab-driver? b.slab-drv-opt)
      (let* ((drv (:- b.slab-drv-opt pre-wired-expert-slab-driver))
             (bud (nd13-resolve-cert-residency-budget b.residency-pol b.floor-rank rank))
             (stg (pre-wired-expert-slab-driver-staging drv)))
        (pre-wired-expert-slab-driver-set-certificate! drv cert transient?: #t)
        (when (pre-wired-transient-staging? stg)
          (let ((s (:- stg pre-wired-transient-staging)))
            (set! (pre-wired-transient-staging-promote-hyst s)
              (nd13-cert-residency-budget-promote-hyst bud))
            (set! (pre-wired-transient-staging-prefetch-k s)
              (nd13-cert-residency-budget-prefetch-k bud))))
        (set! b.slab-syncs (fx+ b.slab-syncs 1)))))
  (void))

(def (create-entropy-certificate-bridge
       caller-floor:            (caller-floor ArgmaxInvariantCert.)
       span-guard-cert:         (span-guard-cert ZeroUlpExactCert.)
       initial-protected-span?: (initial-protected-span? #f)
       asym-root-exact?:        (asym-root-exact? #f)
       cs32-opt:                (cs32-opt #f)
       holo-opt:                (holo-opt #f)
       tenc-opt:                (tenc-opt #f)
       slab-drv-opt:            (slab-drv-opt #f)
       entropy-slab-drv-opt:    (entropy-slab-drv-opt #f)
       residency-policy:        (residency-policy TopicSedimentPolicy.)) => entropy-certificate-bridge
  (let* ((cf   (coerce-information-certificate caller-floor))
         (flr  (cert-strictness-rank cf))
         (sgc  (coerce-information-certificate span-guard-cert))
         (sgr  (cert-strictness-rank sgc))
         (eslb (if (pre-wired-expert-slab-driver? entropy-slab-drv-opt)
                 entropy-slab-drv-opt
                 (and (pre-wired-expert-slab-driver? slab-drv-opt) slab-drv-opt)))
         (gov  (create-entropy-cert-governor
                 caller-floor: cf
                 initial-cert: ZeroUlpExactCert.
                 prose-cert:   ArgmaxInvariantCert.
                 calm-cert:    BoundedKlCert.)))
    (when (pre-wired-expert-slab-driver? slab-drv-opt)
      (pre-wired-expert-slab-driver-set-caller-floor-rank!
        (:- slab-drv-opt pre-wired-expert-slab-driver) flr))
    (make-entropy-certificate-bridge
      gov flr sgr (and asym-root-exact? #t) (and initial-protected-span? #t)
      +cert-rank-zero-ulp+ +cert-rank-zero-ulp+ 0
      (and (certified-super32-bank? cs32-opt) cs32-opt)
      (and (holographic-moe-corouter? holo-opt) holo-opt)
      (and (graph-tape-encoder? tenc-opt) tenc-opt)
      (and (pre-wired-expert-slab-driver? slab-drv-opt) slab-drv-opt)
      eslb
      residency-policy
      0 0 0 0 0 0 0 0 0
      (make-atomic-fxbox 0)
      (make-atomic-fxbox -1)
      (make-atomic-fxbox -1))))

(def (%apply-reset-local! (b : entropy-certificate-bridge) (req-rank : :fixnum)) => :void
  (let* ((eff (if (fx>= req-rank 0)
                (stream-cert-effective-reset-rank
                  b.floor-rank b.span-guard-rank req-rank
                  b.in-protected-span? b.asym-root-exact?)
                +cert-rank-zero-ulp+)))
    (entropy-cert-governor-reset! b.governor initial-cert: (%rank->cert eff))
    (set! b.gov-rank eff)
    (set! b.eff-rank eff)
    (set! b.calm-dwell 0)
    (when (pre-wired-expert-slab-driver? b.entropy-slab-drv-opt)
      (pre-wired-expert-slab-driver-set-live-entropy-mbits!
        (:- b.entropy-slab-drv-opt pre-wired-expert-slab-driver) -1))
    (%apply-cert-in-place! b eff))
  (void))

(def (entropy-certificate-bridge-reset! (bridge : entropy-certificate-bridge) (initial-cert #f)) => :void
  (using (b bridge :- entropy-certificate-bridge)
    (let ((req-rk (if initial-cert
                    (cert-strictness-rank (coerce-information-certificate initial-cert))
                    +cert-rank-zero-ulp+)))
      ;; Single-owner safety (`ActorCertCausalityColdGuAndQ8VectorLaw.lean`):
      ;; while `async-deferred = 1`, Stage 3 posts ONLY to `pending-reset-box` (0 GPU writes!)
      ;; and Stage 1 drains `pending-span-box` strictly BEFORE `pending-reset-box`.
      (if (not (fx= (atomic-fxbox-ref b.async-deferred-box (memory-order acquire)) 0))
        (atomic-fxbox-set! b.pending-reset-box req-rk (memory-order release))
        (%apply-reset-local! b (if initial-cert req-rk -1)))))
  (void))

;; Update protected reasoning/code span state.
;; Under non-asymmetric mode (`asym-root-exact? = #f`), snaps immediately to
;; `max(floor-rank, span-guard-rank)` on span entry (`0` recompile).
;; Under Asymmetric Root-Exact mode (`asym-root-exact? = #t`), Row 0 + Attention +
;; LM-head are always 0-ULP exact, so per-wave margin certification (`margin >= 1000`)
;; governs speculative rows with 0-wave snap on any ambiguity.
;; Returns `(values eff-rank snapped?)`.
(def (%apply-protected-span-local! (b : entropy-certificate-bridge) (in-span? : :boolean))
  (let ((flag (and in-span? #t))
        (prev b.in-protected-span?))
    (set! b.in-protected-span? flag)
    (when (not (eq? flag prev))
      (set! b.span-transitions (fx+ b.span-transitions 1))
      (set! b.calm-dwell 0))
    (if flag
      (let* ((snap (if b.asym-root-exact?
                     (fxmax b.floor-rank +cert-rank-argmax+)
                     (effective-stream-cert-floor b.floor-rank b.span-guard-rank #t)))
             (old  b.eff-rank))
        (set! b.calm-dwell 0)
        (if (fx> snap old)
          (begin
            (set! b.gov-rank (fxmax b.gov-rank snap))
            (set! b.eff-rank snap)
            (set! b.morph-count (fx+ b.morph-count 1))
            (set! b.tighten-count (fx+ b.tighten-count 1))
            (set! b.span-snaps (fx+ b.span-snaps 1))
            (%apply-cert-in-place! b snap)
            (values snap #t))
          (values old #f)))
      (values b.eff-rank #f))))

;; Stage-1 sole-owner deferred drain (`ActorCertCausalityColdGuAndQ8VectorLaw.lean`):
;; ALWAYS drains `pending-span-box` FIRST, THEN `pending-reset-box` SECOND so
;; think-close reset never observes stale `in-protected-span? = #t`!
(def (%drain-pending-span-local! (b : entropy-certificate-bridge)) => :void
  (let ((p (atomic-fxbox-swap! b.pending-span-box -1 (memory-order acquire-release))))
    (when (fx>= p 0)
      (%apply-protected-span-local! b (fx= p 1))))
  (let ((r (atomic-fxbox-swap! b.pending-reset-box -1 (memory-order acquire-release))))
    (when (fx>= r 0)
      (%apply-reset-local! b r)))
  (void))

(def (entropy-certificate-bridge-drain-deferred! (bridge : entropy-certificate-bridge)) => :void
  (using (b bridge :- entropy-certificate-bridge)
    (%drain-pending-span-local! b))
  (void))

;; Toggle wait-free deferred protected-span mode for the 3-stage Gambit SMP
;; actor wave pipeline (`ThreeStageActorWavePipelineLaw.lean`):
;; while enabled, Stage 3 writes only to `pending-span-box` (zero GPU writes),
;; and Stage 1 drains it inside `observe-wave!` as sole owner of GPU buffers.
(def (entropy-certificate-bridge-set-async-deferred!
       (bridge : entropy-certificate-bridge)
       (enabled? : :boolean)) => :void
  (using (b bridge :- entropy-certificate-bridge)
    (atomic-fxbox-set! b.async-deferred-box (if enabled? 1 0) (memory-order release))
    (unless enabled?
      (%drain-pending-span-local! b)))
  (void))

(def (entropy-certificate-bridge-set-protected-span!
       (bridge : entropy-certificate-bridge)
       (in-span? : :boolean))
  (using (b bridge :- entropy-certificate-bridge)
    (if (not (fx= (atomic-fxbox-ref b.async-deferred-box (memory-order acquire)) 0))
      (begin
        (atomic-fxbox-set! b.pending-span-box (if in-span? 1 0) (memory-order release))
        (values b.eff-rank #f))
      (%apply-protected-span-local! b in-span?))))

;; Feed one wave's `(fresh? h-mbits margin-milli)` from `LogitEntropySensor.` into
;; the protected-span-aware certificate morph policy and update all attached
;; accelerators in-place whenever the effective certificate rank changes.
;; Returns `(values eff-rank morphed?)`.
(def (entropy-certificate-bridge-observe-wave!
       (bridge : entropy-certificate-bridge)
       (fresh? : :boolean)
       (h-mbits : :fixnum)
       (margin-milli : :fixnum))
  (using (b bridge :- entropy-certificate-bridge)
    (%drain-pending-span-local! b)
    (let* ((old-eff b.eff-rank)
           (partial-sg? (and (pre-wired-expert-slab-driver? b.slab-drv-opt)
                             (not (pre-wired-expert-slab-driver-inram-strided? b.slab-drv-opt))
                             (pre-wired-expert-slab-driver-surge-dflash-fastpath?
                               b.slab-drv-opt caller-floor-rank: b.floor-rank))))
      (let-values (((nxt-gov nxt-eff nxt-dw)
                    (if (ewm.eqd-partial-surge-span-cert-override-admissible?
                          b.asym-root-exact? partial-sg? b.floor-rank)
                      (ewm.eqd-protected-span-cert-next-state
                        b.gov-rank b.floor-rank b.calm-dwell b.in-protected-span?
                        fresh? h-mbits margin-milli)
                      (asymmetric-root-exact-span-next-cert-state
                        b.asym-root-exact?
                        b.gov-rank b.floor-rank b.span-guard-rank b.calm-dwell
                        b.in-protected-span? fresh? h-mbits margin-milli))))
        (when (and (or (not b.in-protected-span?) b.asym-root-exact?)
                   fresh?
                   (fx>= h-mbits 0) (fx<= h-mbits +cert-morph-h-hi-mbits+)
                   (fx< margin-milli +cert-morph-min-margin-milli+))
          (set! b.margin-snaps (fx+ b.margin-snaps 1)))
        (set! b.gov-rank nxt-gov)
        (set! b.eff-rank nxt-eff)
        (set! b.calm-dwell nxt-dw)
        (set! b.waves-observed (fx+ b.waves-observed 1))
        (when (pre-wired-expert-slab-driver? b.entropy-slab-drv-opt)
          (pre-wired-expert-slab-driver-set-live-entropy-mbits!
            (:- b.entropy-slab-drv-opt pre-wired-expert-slab-driver)
            (:- (.call RateDistortionContractMixin. effective-live-entropy-mbits
                       fresh? h-mbits margin-milli) :fixnum)))
        (let ((morphed? (not (fx= nxt-eff old-eff))))
          (when morphed?
            (set! b.morph-count (fx+ b.morph-count 1))
            (if (fx> nxt-eff old-eff)
              (set! b.tighten-count (fx+ b.tighten-count 1))
              (set! b.relax-count (fx+ b.relax-count 1)))
            (%apply-cert-in-place! b nxt-eff))
          (values nxt-eff morphed?))))))

(def (entropy-certificate-bridge-stats (bridge : entropy-certificate-bridge)) => :list
  (using (b bridge :- entropy-certificate-bridge)
    (let* ((cs-on? (and (certified-super32-bank? b.cs32-opt) #t))
           (ho-on? (and (holographic-moe-corouter? b.holo-opt) #t))
           (sl-on? (and (pre-wired-expert-slab-driver? b.slab-drv-opt) #t))
           (cs-rk  (if cs-on?
                     (cert-strictness-rank
                       (certified-super32-bank-certificate (:- b.cs32-opt certified-super32-bank)))
                     b.eff-rank))
           (ho-rk  (if ho-on?
                     (cert-strictness-rank
                       (holographic-moe-corouter-certificate (:- b.holo-opt holographic-moe-corouter)))
                     b.eff-rank))
           (sl-rk  (if sl-on?
                     (%slab-cert-kind->rank
                       (pre-wired-expert-slab-driver-cert-kind
                         (:- b.slab-drv-opt pre-wired-expert-slab-driver)))
                     b.eff-rank)))
      `((floor-cert       . ,(%rank->symbol b.floor-rank))
        (span-guard-cert  . ,(%rank->symbol b.span-guard-rank))
        (asym-root-exact? . ,b.asym-root-exact?)
        (protected-span?  . ,b.in-protected-span?)
        (effective-cert   . ,(%rank->symbol b.eff-rank))
        (gov-rank         . ,b.gov-rank)
        (eff-rank         . ,b.eff-rank)
        (calm-dwell       . ,b.calm-dwell)
        (waves-observed   . ,b.waves-observed)
        (morph-count      . ,b.morph-count)
        (tighten-count    . ,b.tighten-count)
        (relax-count      . ,b.relax-count)
        (tape-promos      . ,b.tape-promos)
        (margin-snaps     . ,b.margin-snaps)
        (slab-sync-count  . ,b.slab-syncs)
        (entropy-sink-coupled? . ,(and (pre-wired-expert-slab-driver? b.entropy-slab-drv-opt) #t))
        (span-snaps       . ,b.span-snaps)
        (span-transitions . ,b.span-transitions)
        (dual-parity?     . ,(certificate-morph-sync-pair? b.eff-rank cs-rk ho-rk cs-on? ho-on?))
        (tri-parity?      . ,(nd13-tri-accel-parity? b.eff-rank cs-rk ho-rk sl-rk cs-on? ho-on? sl-on?))))))

(.def (EntropyCertificateBridge. self [])
  role:                'closed-loop-entropy-certificate-morph-bridge
  create:              create-entropy-certificate-bridge
  reset!:              entropy-certificate-bridge-reset!
  set-async-deferred!: entropy-certificate-bridge-set-async-deferred!
  drain-deferred!:     entropy-certificate-bridge-drain-deferred!
  set-protected-span!: entropy-certificate-bridge-set-protected-span!
  observe-wave!:       entropy-certificate-bridge-observe-wave!
  stats:               entropy-certificate-bridge-stats)
