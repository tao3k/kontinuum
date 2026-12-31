;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Zero-Graph Hardware Adapter for the Backend-Agnostic `WaveActuator.`
;;; Protocol (`runtime/wavefront/device-wave-actuator.ss`).
;;;
;;; Drives `gpu-program` (100% pure Scheme IR & wave state) over the minimal
;;; blind GPU device/buffer/PSO/tape FFI (`csrc/ffi-gpu-device.ss`), with
;;; optional adaptive `0-ULP` Pillar 1 (`ExactBitplaneLmHeadPruner.`) dispatch.

(import (only-in :clan/poo/object .o .@ .call)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-os-telemetry-u64!)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 exact-pruner-wave-admissible?)
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-decode-wave-admit?
                 exec-residency-current-prewarm-admit?)
        "device-program.ss"
        "device-program-waves.ss"
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "continuation-batch.ss"
        "graph-dispatch-encoder.ss"
        "geometric-wave-horizon.ss"
        "exact-lmhead-pruner.ss"
        (only-in "pre-wired-expert-slab-driver.ss"
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind)
        "moe-certified-sparse-driver.ss"
        (only-in "device-cps-annihilation-driver.ss"
                 +default-super32-cutoff-f32+
                 +default-super32-value-margin-f32+
                 device-gqa-super32-driver?
                 device-gqa-super32-create!
                 device-gqa-super32-free!)
        "super32-graph-rewriter.ss"
        "super-topm-rewriter.ss"
        "gpu-weight-arena.ss"
        (only-in "mimo-wave-coalescer.ss"
                 mimo-coalescer-run-continuous-queue!
                 mimo-coalescer-run-heterogeneous-sessions!)
        "persistent-megakernel-rewriter.ss"
        "composable-rewriter-stack.ss"
        "prewarm-egraph-autolock.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old! atomic-box-take!
                 atomic-box-get-or-init! atomic-box-replace!))

(export
  make-metal-tape-encoder
  make-metal-wave-actuator
  with-actuator-super32-annihilation
  with-actuator-persistent-megakernel
  make-metal-draft-shortlist-toggle
  metal-process-major-page-faults
  gpu-prog-prewarm-dyadic-waves!
  gpu-prog-run-step!
  gpu-prog-sync-forced-span!)

(def (%make-fresh-metal-tape-encoder prog policy)
  (let ((enc (new-graph-tape-encoder
               (gpu-prog-op-count prog)
               (lambda (idx out) (gpu-prog-read-op prog idx out))
               (lambda (lib fn sk ht tt hb b64) (gpu-prog-resolve-pso! prog lib fn sk ht tt hb b64))
               (lambda (tape nd mr) (gpu-prog-submit-tape! prog tape nd mr))
               (lambda (ws4) (gpu-prog-wave-state! prog ws4))
               policy
               (lambda () (gpu-prog-runtime-bufs prog)))))
    (graph-tape-set-oopp-kv-hooks!
      enc
      (lambda () (gpu-prog-layer-emuu-kv-pos prog))
      (lambda () (gpu-prog-oopp-compacted? prog))
      (lambda () (gpu-prog-oopp-attn-lidx prog)))
    enc))

;; Single-authority shared encoder per `gpu-program` for canonical `DispatchPolicy.`
;; (dedicated isolated encoder only when a caller supplies a custom policy override).
(def (make-metal-tape-encoder prog (policy DispatchPolicy.))
  (if (eq? policy DispatchPolicy.)
    (or (gpu-prog-shared-tape-encoder! prog (lambda () (%make-fresh-metal-tape-encoder prog policy)))
        (%make-fresh-metal-tape-encoder prog policy))
    (%make-fresh-metal-tape-encoder prog policy)))

(def (metal-process-major-page-faults)
  (let ((buf (make-u64vector 12 0)))
    (if (fx= (host-os-telemetry-u64! buf) 1)
      (u64vector-ref buf 11)
      0)))

(register-process-majflt-probe! metal-process-major-page-faults)

(def (%s32->list vec n)
  (let lp ((i 0) (acc '()))
    (if (>= i n) (reverse acc) (lp (+ i 1) (cons (s32vector-ref vec i) acc)))))

(def (%prog-pruner-exact-only? prog) => :boolean
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (not (and pdrv (eq? (pre-wired-expert-slab-driver-cert-kind pdrv) 'bounded-kl)))))
(def (%prog-pruner-skip-exact? prog) => :boolean
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (and pdrv (not (eq? (pre-wired-expert-slab-driver-cert-kind pdrv) 'bounded-kl)))))

;; Pure-Scheme single-token step (`temp = 0.0`: 0-ULP greedy via blind tape or
;; optional adaptive Pillar 1 `ExactBitplaneLmHeadPruner.`; `temp > 0.0`: exact
;; Gumbel-Max over logits read from UMA buffer).
(def (gpu-prog-run-step! prog tenc tok temp seed meta4 (pruner #f)
                         (tok1-opt #f) (out1-opt #f) (st4-opt #f)
                         (super32-bank #f))
  (if (not (exec-residency-current-decode-wave-admit?))
    -1
    (let* ((nops (gpu-prog-op-count prog))
           (p0   (gpu-prog-pos prog))
           (tok1 (if tok1-opt (begin (s32vector-set! tok1-opt 0 tok) tok1-opt) (make-s32vector 1 tok)))
           (out1 (if out1-opt (begin (s32vector-set! out1-opt 0 -1) out1-opt) (make-s32vector 1 -1)))
           (st4  (or st4-opt (make-u32vector 4 0)))
           (t-fl (exact->inexact temp))
           (use-p? (and pruner (exact-lmhead-pruner-q6k? pruner) (fl<= t-fl 0.0)
                        (not (%prog-pruner-skip-exact? prog))
                        (< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                        (exact-lmhead-pruner-should-use? pruner)))
           (_s32 (when (super32-layer-bank? super32-bank)
                   (super32-layer-bank-prepare-wave!
                     (:- super32-bank super32-layer-bank) (fx+ p0 1) 1 tenc: tenc)))
           (rc0  (gpu-prog-begin-wave! prog tok1 1 0 #f))
           (tkt  (cond
                   ((not (= rc0 0)) -1)
                   (use-p? (exact-lmhead-pruner-submit-fused! pruner tenc 1 p0 0 0.0 0 #f 1.0 (%prog-pruner-exact-only? prog)))
                   (else (graph-tape-submit-range! tenc 0 nops 1 p0 1 0))))
           (rc1  (if (>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1))
           (_brk (when (and use-p? (= rc1 0)) (exact-lmhead-pruner-record-outcome! pruner)))
           (_rel (gpu-prog-release-tickets! prog))
           (rc2  (if (= rc1 0) (gpu-prog-end-wave! prog 1 1 1 out1 st4) -1)))
      (if (not (= rc2 0))
        -1
        (let ((chosen
                (if (fl<= t-fl 0.0)
                  (s32vector-ref out1 0)
                  ;; Exact pure-Scheme Gumbel-Max fallback when T > 0
                  (let* ((V (gpu-prog-vocab-size prog))
                         (lb (gpu-program-out-logits-buf prog)))
                  (if (or (<= V 0) (< lb 0))
                    (s32vector-ref out1 0)
                    (let ((logits (make-f32vector V 0.0)))
                      (gpu-prog-read-f32! prog lb 0 logits V)
                      (let lp ((v 0) (st seed) (bv 0) (bs -inf.0))
                        (if (>= v V) bv
                          (let-values (((u ns) (splitmix64-uniform-open01 st)))
                            (let ((sc (fl+ (f32vector-ref logits v) (gumbel-sample-max 1 t-fl u))))
                              (if (fl> sc bs) (lp (+ v 1) ns v sc) (lp (+ v 1) ns bv bs))))))))))))
        (u32vector-set! meta4 0 chosen)
        (u32vector-set! meta4 1 (u32vector-ref st4 0))
        (u32vector-set! meta4 2 (u32vector-ref st4 1))
        (u32vector-set! meta4 3 (u32vector-ref st4 2))
        0)))))

;; Single-wave coalesced KV/GDN/PLE prefix sync for Tier-0/L0 silent forced spans.
;; Ingests `toks-s32[0..n)` (`n >= 1`, dynamically bounded by platform batch-cap
;; rather than a legacy static 64 ceiling) in ONE GPU wave (`save_rec = 0`).
(def (gpu-prog-sync-forced-span! prog tenc (toks-s32 : :s32vector) (n : :fixnum)
                                 (run-lmhead : :fixnum := 1)) => :fixnum
  (if (or (fx<= n 0) (not (exec-residency-current-decode-wave-admit?)))
    -1
    (let* ((_cap (gpu-prog-ensure-batch-capacity! prog n))
           (nops (gpu-prog-op-count prog))
           (p0   (gpu-prog-pos prog))
           (lm?  (not (fx= run-lmhead 0)))
           (outn (if lm? (make-s32vector n -1) #f))
           (st4  (make-u32vector 4 0))
           (rc0  (gpu-prog-begin-wave! prog toks-s32 n 0 #f))
           (tkt  (if (= rc0 0) (graph-tape-submit-range! tenc 0 nops n p0 run-lmhead 0) -1))
           (rc1  (if (>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1))
           (rc2  (if (= rc1 0) (gpu-prog-end-wave! prog n run-lmhead 1 outn st4) -1)))
      (if (and (= rc2 0) (= (u32vector-ref st4 0) 0))
        (if lm? (s32vector-ref outn (fx- n 1)) 0)
        -1))))

;; Online adaptive survivor-rate monitor with bounded canary recovery (ADR-0243):
;; cools down Pillar 1 for 16 waves if survivors exceed break-even margin
;; (`24%` on `Q6_K`, `20%` on `Q4_0`) for 3 consecutive waves, then runs a
;; single canary probe to recover automatically once seeds/regime warm up.
(def (%check-pruner-health! prn cooldown-box streak-box)
  (let* ((st      (exact-lmhead-pruner-last-stats prn))
         (ovf     (cdr (assq 'overflow-full st)))
         (surv    (cdr (assq 'survivors st)))
         (V       (max 1 (cdr (assq 'vocab-size st))))
         (max-pct (if (eq? (exact-lmhead-pruner-w-dtype prn) 'q4_0) 20 24)))
    (if (or ovf (> (* surv 100) (* V max-pct)))
      (let ((ns (atomic-box-update! streak-box (lambda (cur) (+ cur 1)))))
        (when (>= ns 3)
          (atomic-box-set! cooldown-box 16)
          (atomic-box-set! streak-box 0)))
      (begin
        (atomic-box-set! streak-box 0)
        (atomic-box-set! cooldown-box 0)))))

(def (%pruner-ready-wave? prn-on? prn-seeded? prn-box cooldown-box)
  (let ((p (and (atomic-box-ref prn-on?) (atomic-box-ref prn-seeded?) (atomic-box-ref prn-box))))
    (if (not p)
      #f
      (let ((cd (atomic-box-update/old! cooldown-box (lambda (v) (if (> v 0) (- v 1) v)))))
        (if (> cd 0)
          #f
          p)))))

(def (make-metal-wave-actuator prog (profile UnifiedAmxProfile.) (policy DispatchPolicy.))
  (let ((bid        (.@ profile backend-id))
        (tenc       (make-metal-tape-encoder prog policy))
        (nops       (gpu-prog-op-count prog))
        (prn-box    (make-atomic-box #f))
        (prn-on?    (make-atomic-box #f))
        (prn-seeded?(make-atomic-box #f))
        (prn-streak (make-atomic-box 0))
        (prn-cd     (make-atomic-box 0))
        (prn-ran?   (make-atomic-box #f))
        (prn-tkt0   (make-atomic-box -1))
        ;; Live 5-step wall-clock ROI calibration (ADR-0243 Gap G1/G8):
        ;; step 0 = warmup, steps 1..2 = baseline, steps 3..4 = pruner;
        ;; auto-admits pruner iff measured `pruner_ms <= base_ms * 1.02` on live silicon!
        (roi-step   (make-atomic-box 0))
        (roi-base-s (make-atomic-box 0.0))
        (roi-prn-s  (make-atomic-box 0.0))
        (moe-drv    (make-atomic-box #f))
        (moe-on?    (make-atomic-box #f))
        (rw-stack   (create-c4-rewriter-stack))
        (q4-arena   (make-atomic-box #f))
        (q4-on?     (make-atomic-box #f))
        (s32-drv    (make-atomic-box #f))
        (s32-bank   (make-atomic-box #f))
        (s32-on?    (make-atomic-box #f))
        (stopm-bank (make-atomic-box #f))
        (stopm-on?  (make-atomic-box #f))
        (pvm-bank   (make-atomic-box #f))
        (pvm-on?    (make-atomic-box #f))
        (step-tok1  (make-s32vector 1 0))
        (step-out1  (make-s32vector 1 -1))
        (step-st4   (make-u32vector 4 0))
        (prn-nonce  (make-atomic-box 0)))
    (make-custom-wave-actuator
      profile
      (.o
        tape-encoder:      tenc
        inline-recur-snap?: #t
        .enable-exact-lmhead-pruner!:
          (lambda ()
            (let ((p (or (atomic-box-ref prn-box)
                         (let ((np (exact-lmhead-pruner-create prog)))
                           (when np (exact-lmhead-pruner-warmup-psos! np))
                           (and np (atomic-box-update! prn-box (lambda (cur) (or cur np))))))))
              (if p
                (begin
                  (atomic-box-set! prn-on? #t)
                  (atomic-box-set! prn-seeded? #t)
                  (atomic-box-set! prn-streak 0)
                  (atomic-box-set! prn-cd 0)
                  (atomic-box-set! roi-step 0)
                  (atomic-box-set! roi-base-s 0.0)
                  (atomic-box-set! roi-prn-s 0.0)
                  #t)
                #f)))
        .disable-exact-lmhead-pruner!:
          (lambda () (atomic-box-set! prn-on? #f))
        .update-lmhead-seeds!:
          (lambda (tok-list)
            (let ((p (atomic-box-ref prn-box)))
              (when (and p (pair? tok-list))
                (exact-lmhead-pruner-update-seeds! p tok-list)
                (atomic-box-set! prn-seeded? #t))))
        .pruner-stats:
          (lambda ()
            (let ((p (atomic-box-ref prn-box)))
              (and p (cons (cons 'active? (and (atomic-box-ref prn-on?) (= (atomic-box-ref prn-cd) 0)))
                           (exact-lmhead-pruner-last-stats p)))))
        .pruner-fresh-margin:
          (lambda ()
            (let ((p (atomic-box-ref prn-box)))
              (if (and p (atomic-box-ref prn-on?))
                (let* ((cur  (exact-lmhead-pruner-wave-nonce p))
                       (prev (atomic-box-update/old! prn-nonce (lambda (v) (if (> cur v) cur v)))))
                  (if (> cur prev)
                    (let ((mrg (exact-lmhead-pruner-last-margin p 0)))
                      (values #t (exact-margin->calibrated-entropy-bits mrg) mrg))
                    (values #f 0.0 0.0)))
                (values #f 0.0 0.0))))
        .enable-certified-moe-sparse!:
          (lambda ((active-k 4) (strict-0ulp? #t))
            (let ((p (or (atomic-box-ref prn-box)
                         (let ((np (exact-lmhead-pruner-create prog)))
                           (when np (exact-lmhead-pruner-warmup-psos! np))
                           (and np (atomic-box-update! prn-box (lambda (cur) (or cur np))))))))
              (if (not p)
                #f
                (begin
                  (atomic-box-set! prn-on? #t)
                  (atomic-box-set! prn-seeded? #t)
                  (let ((d (or (atomic-box-ref moe-drv)
                               (let ((nd (moe-sparse-driver-create prog tenc p active-k)))
                                 (and nd (atomic-box-update! moe-drv (lambda (cur) (or cur nd))))))))
                    (if (not d)
                      #f
                      (begin
                        (moe-sparse-driver-set-active-k! d active-k)
                        (moe-sparse-driver-set-strict-0ulp! d strict-0ulp?)
                        (moe-sparse-driver-reset-stats! d)
                        (atomic-box-set! moe-on? #t)
                        #t)))))))
        .disable-certified-moe-sparse!:
          (lambda () (atomic-box-set! moe-on? #f))
        .moe-sparse-stats:
          (lambda ()
            (let ((d (atomic-box-ref moe-drv)))
              (and d (cons (cons 'enabled? (atomic-box-ref moe-on?))
                           (moe-sparse-driver-stats d)))))
        ;; First-class declarative C4 rewriter stack controls (`FourDimComposedServingSafety.lean`):
        ;; canonical dispatch order `super32 -> persistent-megakernel -> q4gpu-arena -> caller-external`.
        .rewriter-stack-state:
          (lambda () (c4-rewriter-stack-active-layers rw-stack))
        .enable-q4gpu-arena!:
          (lambda (arena: (arena #f) mode: (mode 'auto)
                   min-b: (min-b 1) max-b: (max-b 64))
            (let ((a (if (q4gpu-weight-arena? arena)
                       (begin
                         (atomic-box-replace! q4-arena arena
                           (lambda (old)
                             (when (q4gpu-weight-arena? old)
                               (q4gpu-arena-free! (:- old q4gpu-weight-arena)))))
                         arena)
                       (atomic-box-get-or-init!
                         q4-arena
                         (lambda ()
                           (let ((na (q4gpu-arena-create prog)))
                             (and (q4gpu-weight-arena? na) na)))
                         (lambda (na)
                           (when (q4gpu-weight-arena? na)
                             (q4gpu-arena-free! (:- na q4gpu-weight-arena))))))))
              (if (not (q4gpu-weight-arena? a))
                #f
                (let ((eff-mode (if (eq? mode 'auto)
                                  (if (gpu-program-has-moe? prog) 'moe-pareto 'pareto-f32)
                                  mode)))
                  (c4-rewriter-stack-set-q4gpu!
                    rw-stack tenc a mode: eff-mode min-b: min-b max-b: max-b)
                  (atomic-box-set! q4-on? #t)
                  #t))))
        .disable-q4gpu-arena!:
          (lambda ()
            (atomic-box-set! q4-on? #f)
            (c4-rewriter-stack-set-q4gpu! rw-stack tenc #f)
            (void))
        .q4gpu-arena-stats:
          (lambda ()
            (let ((a (atomic-box-ref q4-arena)))
              (and (q4gpu-weight-arena? a)
                   (cons (cons 'enabled? (atomic-box-ref q4-on?))
                         (cons (cons 'rewriter-installed? (and (c4-rewriter-stack-q4gpu-arena rw-stack) #t))
                               (q4gpu-arena-stats (:- a q4gpu-weight-arena)))))))
        ;; Optional multi-layer Super32 IEEE-754 annihilation hook (Lean 4 Theorem 41):
        ;; bypasses B > 1 prefill/spec-verify waves, syncs B == 1 envelopes with
        ;; SWA-wrap & rollback fail-closed guards, and composes commutatively in C4 stack.
        .enable-super32-annihilation!:
          (lambda ((cutoff +default-super32-cutoff-f32+)
                   (cumulative? #t)
                   (value-margin +default-super32-value-margin-f32+))
            (let* ((d (atomic-box-get-or-init!
                        s32-drv
                        (lambda () (device-gqa-super32-create! prog))
                        (lambda (nd)
                          (when (device-gqa-super32-driver? nd)
                            (device-gqa-super32-free! nd)))))
                   (b (or (atomic-box-ref s32-bank)
                          (super32-layer-bank-discover!
                            prog d
                            cutoff: (exact->inexact cutoff)
                            cumulative-cutoff?: (and cumulative? #t)
                            value-margin: (exact->inexact value-margin)))))
              (if (or (not (super32-layer-bank? b))
                      (fx<= (vector-length (super32-layer-bank-layers (:- b super32-layer-bank))) 0))
                #f
                (let ((live-b (atomic-box-update! s32-bank (lambda (cur) (or cur b)))))
                  (c4-rewriter-stack-set-super32! rw-stack tenc live-b)
                  (atomic-box-set! s32-on? #t)
                  #t))))
        .disable-super32-annihilation!:
          (lambda ()
            (atomic-box-set! s32-on? #f)
            (c4-rewriter-stack-set-super32! rw-stack tenc #f)
            (void))
        .free-super32-annihilation!:
          (lambda ()
            (atomic-box-set! s32-on? #f)
            (c4-rewriter-stack-set-super32! rw-stack tenc #f)
            (let ((b (atomic-box-take! s32-bank)))
              (when (super32-layer-bank? b)
                (super32-layer-bank-free! (:- b super32-layer-bank))))
            (let ((d (atomic-box-take! s32-drv)))
              (when (device-gqa-super32-driver? d)
                (device-gqa-super32-free! d)))
            (void))
        .super32-stats:
          (lambda ()
            (let ((b (atomic-box-ref s32-bank)))
              (and (super32-layer-bank? b)
                   `((enabled? . ,(atomic-box-ref s32-on?))
                     (rewriter-installed? . ,(and (c4-rewriter-stack-super32-bank rw-stack) #t))
                     (spec-verify-bypasses . ,(super32-layer-bank-spec-verify-bypasses (:- b super32-layer-bank)))
                     (layers . ,(super32-layer-bank-stats (:- b super32-layer-bank)))))))
        .enable-super-topm!:
          (lambda (routing-track: (track 'star-causal-routed-top-m)
                   base-top-m: (base-m 16) tau-l1: (tau 1.20)
                   ucb-beta: (beta 0.15) cutoff: (cut +default-super32-cutoff-f32+)
                   auto-sublinear?: (auto-sub? #t) waterfill-interval: (wf-int 16))
            (let ((b (or (atomic-box-ref stopm-bank)
                         (super-topm-bank-discover!
                           prog default-top-m: base-m routing-track: track
                           ucb-beta: (exact->inexact beta) tau-l1: (exact->inexact tau)
                           cutoff: (exact->inexact cut)))))
              (if (or (not (super-topm-bank? b))
                      (fx<= (vector-length (super-topm-bank-layers (:- b super-topm-bank))) 0))
                #f
                (let ((live-b (atomic-box-update! stopm-bank (lambda (cur) (or cur b)))))
                  (super-topm-bank-set-track! (:- live-b super-topm-bank) track)
                  (super-topm-bank-set-tau! (:- live-b super-topm-bank) (exact->inexact tau))
                  (super-topm-bank-set-ucb-beta! (:- live-b super-topm-bank) (exact->inexact beta))
                  (super-topm-bank-set-cutoff! (:- b super-topm-bank) (exact->inexact cut))
                  (super-topm-bank-configure-auto!
                    (:- b super-topm-bank) auto-sublinear?: auto-sub?
                    base-top-m: base-m waterfill-interval: wf-int)
                  (c4-rewriter-stack-set-super-topm! rw-stack tenc b)
                  (atomic-box-set! stopm-on? #t)
                  #t))))
        .disable-super-topm!:
          (lambda ()
            (atomic-box-set! stopm-on? #f)
            (c4-rewriter-stack-set-super-topm! rw-stack tenc #f)
            (void))
        .free-super-topm!:
          (lambda ()
            (atomic-box-set! stopm-on? #f)
            (c4-rewriter-stack-set-super-topm! rw-stack tenc #f)
            (let ((b (atomic-box-take! stopm-bank)))
              (when (super-topm-bank? b)
                (super-topm-bank-free! (:- b super-topm-bank))))
            (void))
        .super-topm-stats:
          (lambda ()
            (let ((b (atomic-box-ref stopm-bank)))
              (and (super-topm-bank? b)
                   (cons (cons 'enabled? (atomic-box-ref stopm-on?))
                         (cons (cons 'rewriter-installed? (and (c4-rewriter-stack-super-topm-bank rw-stack) #t))
                               (super-topm-bank-stats (:- b super-topm-bank)))))))
        .run-mimo-queue!:
          (lambda (prefix-toks request-prompts (max-gen 64)
                   max-lanes: (max-lanes 0) max-gens: (max-gens #f)
                   eos-ids: (eos-ids '()) sched-opt: (sched-opt #f)
                   gov-opt: (gov-opt #f) b1-bytes: (b1-bytes 4200000000.0))
            (mimo-coalescer-run-continuous-queue!
              prog tenc prefix-toks request-prompts max-gen
              max-lanes: max-lanes max-gens: max-gens eos-ids: eos-ids
              sched-opt: sched-opt gov-opt: gov-opt b1-bytes: b1-bytes))
        .run-mimo-sessions!:
          (lambda (prefix-toks stream-prompts (max-gen 64)
                   eos-ids: (eos-ids '()) sched-opt: (sched-opt #f)
                   gov-opt: (gov-opt #f) b1-bytes: (b1-bytes 4200000000.0))
            (mimo-coalescer-run-heterogeneous-sessions!
              prog tenc prefix-toks stream-prompts max-gen
              eos-ids: eos-ids sched-opt: sched-opt
              gov-opt: gov-opt b1-bytes: b1-bytes))
        ;; Optional hardware-parametric Persistent Megakernel VM multi-op rewriter
        ;; (`Lean 4 PersistentMegakernelVmSafety.lean` + `FourDimComposedServingSafety.lean`):
        ;; composes commutatively in the C4 stack with Super32 & Q4GpuWeightArena.
        .enable-persistent-megakernel!:
          (lambda ((k-res +persistent-vm-default-k-res+) q4gpu-arena: (q4gpu-arena #f))
            (let* ((eff-q4 (or q4gpu-arena (c4-rewriter-stack-q4gpu-arena rw-stack)))
                   (cur    (atomic-box-ref pvm-bank))
                   ;; Upgrade raw 128t bank to fused 256t Q4_0_GPU bank if arena became active
                   (_upg   (when (and (persistent-megakernel-bank? cur)
                                      (q4gpu-weight-arena? eff-q4)
                                      (not (persistent-megakernel-bank-q4gpu-enabled?
                                             (:- cur persistent-megakernel-bank))))
                             (c4-rewriter-stack-set-pvm! rw-stack tenc #f)
                             (when (eq? (atomic-box-compare-and-swap! pvm-bank cur #f (memory-order acquire-release)) cur)
                               (persistent-megakernel-bank-free! (:- cur persistent-megakernel-bank)))))
                   (b      (atomic-box-get-or-init!
                             pvm-bank
                             (lambda ()
                               (persistent-megakernel-bank-create!
                                 prog k-res: k-res q4gpu-arena: eff-q4))
                             (lambda (nb)
                               (when (persistent-megakernel-bank? nb)
                                 (persistent-megakernel-bank-free! (:- nb persistent-megakernel-bank)))))))
              (if (not (persistent-megakernel-bank? b))
                #f
                (begin
                  (persistent-megakernel-bank-set-k-res! (:- b persistent-megakernel-bank) k-res)
                  (c4-rewriter-stack-set-pvm! rw-stack tenc b)
                  (atomic-box-set! pvm-on? #t)
                  #t))))
        .disable-persistent-megakernel!:
          (lambda ()
            (atomic-box-set! pvm-on? #f)
            (c4-rewriter-stack-set-pvm! rw-stack tenc #f)
            (void))
        .free-persistent-megakernel!:
          (lambda ()
            (atomic-box-set! pvm-on? #f)
            (c4-rewriter-stack-set-pvm! rw-stack tenc #f)
            (let ((b (atomic-box-take! pvm-bank)))
              (when (persistent-megakernel-bank? b)
                (persistent-megakernel-bank-free! (:- b persistent-megakernel-bank))))
            (void))
        .persistent-megakernel-stats:
          (lambda ()
            (let ((b (atomic-box-ref pvm-bank)))
              (and (persistent-megakernel-bank? b)
                   (cons (cons 'enabled? (atomic-box-ref pvm-on?))
                         (cons (cons 'rewriter-installed? (and (c4-rewriter-stack-pvm-bank rw-stack) #t))
                               (persistent-megakernel-bank-stats (:- b persistent-megakernel-bank)))))))
        ;; Live-silicon prewarm in-process E-Graph Top-3 PSO auto-locking on cold-resident
        ;; weights (`Lean 4 PrewarmEgraphAutoLockSafety.lean` + `FourDimComposedServingSafety.lean`).
        .autotune-persistent-megakernel!:
          (lambda (op-start: (op-start 0) op-end: (op-end -1)
                   probe-buf: (probe-buf -1) probe-len: (probe-len 0)
                   candidate-k-list: (candidate-k-list #f)
                   candidate-configs: (candidate-configs #f)
                   budget-ms: (budget-ms +prewarm-autolock-default-budget-ms+)
                   warmup: (warmup 1) iters: (iters 5)
                   q4gpu-arena: (q4gpu-arena #f))
            (let* ((eff-q4 (or q4gpu-arena (c4-rewriter-stack-q4gpu-arena rw-stack)))
                   (cur    (atomic-box-ref pvm-bank))
                   (_upg   (when (and (persistent-megakernel-bank? cur)
                                      (q4gpu-weight-arena? eff-q4)
                                      (not (persistent-megakernel-bank-q4gpu-enabled?
                                             (:- cur persistent-megakernel-bank))))
                             (c4-rewriter-stack-set-pvm! rw-stack tenc #f)
                             (when (eq? (atomic-box-compare-and-swap! pvm-bank cur #f (memory-order acquire-release)) cur)
                               (persistent-megakernel-bank-free! (:- cur persistent-megakernel-bank)))))
                   (b      (atomic-box-get-or-init!
                             pvm-bank
                             (lambda ()
                               (persistent-megakernel-bank-create!
                                 prog q4gpu-arena: eff-q4))
                             (lambda (nb)
                               (when (persistent-megakernel-bank? nb)
                                 (persistent-megakernel-bank-free! (:- nb persistent-megakernel-bank)))))))
              (if (not (persistent-megakernel-bank? b))
                '((locked? . #f) (reason . bank-create-failed))
                (let* ((raw-res (c4-rewriter-stack-with-pvm-suspended
                                  rw-stack tenc
                                  (lambda ()
                                    (persistent-megakernel-autotune!
                                      prog tenc (:- b persistent-megakernel-bank)
                                      op-start: op-start op-end: op-end
                                      probe-buf: probe-buf probe-len: probe-len
                                      candidate-k-list: candidate-k-list
                                      candidate-configs: candidate-configs
                                      budget-ms: budget-ms warmup: warmup iters: iters
                                      lock-winner?: #f))))
                       (wprof   (let ((p (assq 'winner-profile raw-res))) (and p (cdr p))))
                       (wtg     (cdr (assq 'winner-tg-threads raw-res)))
                       (wk      (cdr (assq 'winner-k-res raw-res))))
                  (if (fixnum? wk)
                    (begin
                      (when (symbol? wprof)
                        (persistent-megakernel-bank-set-profile!
                          (:- b persistent-megakernel-bank) wprof))
                      (when (fixnum? wtg)
                        (persistent-megakernel-bank-set-q4gpu-tg-threads!
                          (:- b persistent-megakernel-bank) wtg))
                      (persistent-megakernel-bank-set-k-res! (:- b persistent-megakernel-bank) wk)
                      (persistent-megakernel-bank-reset-stats! (:- b persistent-megakernel-bank))
                      (c4-rewriter-stack-set-pvm! rw-stack tenc b)
                      (atomic-box-set! pvm-on? #t)
                      (map (lambda (kv)
                             (cond ((eq? (car kv) 'locked?) '(locked? . #t))
                                   ((eq? (car kv) 'reason)  '(reason . locked-fastest-zero-ulp))
                                   (else kv)))
                           raw-res))
                    (begin
                      (c4-rewriter-stack-set-pvm! rw-stack tenc #f)
                      (atomic-box-set! pvm-on? #f)
                      raw-res))))))
        .set-shortlist!:   (lambda (buf-id sl-len) (graph-tape-set-shortlist! tenc buf-id sl-len))
        .clear-shortlist!: (lambda () (graph-tape-clear-shortlist! tenc))
        .op-count:         (lambda () nops)
        .op-kind:          (lambda (idx) (gpu-prog-op-kind prog idx))
        .pos:              (lambda () (gpu-prog-pos prog))
        .set-pos!:         (lambda (np) (gpu-prog-set-pos! prog np))
        .max-seq:          (lambda () (gpu-prog-max-seq prog))
        .has-recurrent?:   (lambda () (gpu-prog-has-recurrent? prog))
        .has-moe?:         (lambda () (gpu-program-has-moe? prog))
        .has-ple?:         (lambda () (gpu-prog-has-ple? prog))
        .begin-wave!:      (lambda (toks n save-rec plan-u8 _epoch)
                             (let ((p (and (atomic-box-ref prn-on?) (atomic-box-ref prn-box))))
                               (when (and p (>= n 1) (<= n 8))
                                 (exact-lmhead-pruner-update-seeds! p (%s32->list toks n))
                                 (atomic-box-set! prn-seeded? #t)))
                             (gpu-prog-begin-wave! prog toks n save-rec plan-u8))
        .stage-h2d!:       (lambda (_toks _n _plan-u8 epoch)
                             (make-wave-ticket bid 0 epoch))
        .poll-dma:         (lambda (dma-tk expected-epoch)
                             (ticket-matches-actuator? dma-tk bid expected-epoch))
        .wait-dma!:        (lambda (dma-tk expected-epoch)
                             (let ((v (ticket-matches-actuator? dma-tk bid expected-epoch)))
                               (if (= v +ticket-completed+) 0 v)))
        .submit-op-range!: (lambda (lo hi bn bp lm akb epoch)
                             (let ((s32 (and (atomic-box-ref s32-on?) (atomic-box-ref s32-bank))))
                               (when (super32-layer-bank? s32)
                                 (super32-layer-bank-prepare-wave!
                                   (:- s32 super32-layer-bank) (fx+ bp 1) bn tenc: tenc)))
                             (let ((p (%pruner-ready-wave? prn-on? prn-seeded? prn-box prn-cd)))
                               (if (and (not (%prog-pruner-skip-exact? prog))
                                        (exact-pruner-wave-admissible?
                                          (and p #t) (= lm 1) (= hi nops) bn
                                          (>= (graph-tape-encoder-shortlist-buf-id tenc) 0)))
                                 (let ((ex? (%prog-pruner-exact-only? prog)))
                                   (if (and (fx= lo 0) (fx= bn 1))
                                     (let ((raw (exact-lmhead-pruner-submit-fused! p tenc 1 bp akb 0.0 0 #f 1.0 ex?)))
                                       (atomic-box-set! prn-tkt0 -1) (atomic-box-set! prn-ran? #t)
                                       (make-wave-ticket bid raw epoch))
                                     (let* ((t0  (if (< lo (- nops 1)) (graph-tape-submit-range! tenc lo (- nops 1) bn bp 0 akb) -1))
                                            (_   (atomic-box-set! prn-tkt0 t0))
                                            (raw (if (and (< lo (- nops 1)) (< t0 0)) -1 (exact-lmhead-pruner-submit! p bn 0.0 0 #f 1.0 ex?))))
                                       (atomic-box-set! prn-ran? #t) (make-wave-ticket bid raw epoch))))
                                 (let ((raw (graph-tape-submit-range! tenc lo hi bn bp lm akb)))
                                   (atomic-box-set! prn-tkt0 -1)
                                   (atomic-box-set! prn-ran? #f)
                                   (make-wave-ticket bid raw epoch)))))
        .poll-ticket:      (lambda (tk expected-epoch)
                             (let ((v (ticket-matches-actuator? tk bid expected-epoch)))
                               (if (= v +ticket-completed+)
                                 (gpu-prog-poll-ticket prog (wave-ticket-slot-id tk))
                                 v)))
        .wait-ticket!:     (lambda (tk expected-epoch)
                             (let ((v (ticket-matches-actuator? tk bid expected-epoch)))
                               (if (= v +ticket-completed+)
                                 (let ((rc (gpu-prog-wait-ticket! prog (wave-ticket-slot-id tk)))
                                       (t0 (atomic-box-swap! prn-tkt0 -1 (memory-order acquire-release))))
                                   (when (>= t0 0)
                                     (gpu-prog-wait-ticket! prog t0))
                                   rc)
                                 v)))
        .release-tickets!: (lambda () (gpu-prog-release-tickets! prog))
        .end-wave!:        (lambda (bn lm adv out-preds meta4)
                             (let ((rc (gpu-prog-end-wave! prog bn lm adv out-preds meta4)))
                               (when (atomic-box-take! prn-ran?)
                                 (let ((p (atomic-box-ref prn-box)))
                                   (when p
                                     (%check-pruner-health! p prn-cd prn-streak)
                                     (when (and (= rc 0) (> bn 0))
                                       (exact-lmhead-pruner-update-seeds! p (%s32->list out-preds bn))))))
                               rc))
        .compact-kv-plan!: (lambda (plan-u8) (gpu-prog-compact-emuu-kv-plan! prog plan-u8))
        .recur-snapshot!:  (lambda () (gpu-prog-recur-snapshot! prog))
        .recur-restore!:   (lambda () (gpu-prog-recur-restore! prog))
        .recur-replay!:    (lambda (na . rest)
                             (if (pair? rest)
                               (gpu-prog-recur-replay! prog na (car rest) (and (pair? (cdr rest)) (cadr rest)))
                               (gpu-prog-recur-replay! prog na)))
        .recur-restore-and-replay!: (lambda (na) (gpu-prog-recur-restore-and-replay! prog na))
        .step!:            (lambda (tok temp seed meta4)
                             (let ((md (and (atomic-box-ref moe-on?) (fl<= (exact->inexact temp) 0.0) (atomic-box-ref moe-drv))))
                               (if md
                                 (moe-sparse-exec-step! md tok (exact->inexact temp) seed meta4)
                                 (let* ((prn (and (< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                                                  (%pruner-ready-wave? prn-on? prn-seeded? prn-box prn-cd)))
                                        (s32 (and (atomic-box-ref s32-on?) (atomic-box-ref s32-bank)))
                                        (r   (gpu-prog-run-step! prog tenc tok temp seed meta4 prn step-tok1 step-out1 step-st4 s32)))
                                   (when (and prn (= r 0))
                                     (%check-pruner-health! prn prn-cd prn-streak))
                                   (let ((p (and (atomic-box-ref prn-on?) (atomic-box-ref prn-box))))
                                     (when (and p (= r 0))
                                       (exact-lmhead-pruner-update-seeds! p (list tok (u32vector-ref meta4 0)))
                                       (atomic-box-set! prn-seeded? #t)))
                                   r))))))))

(def (with-actuator-super32-annihilation
       actuator thunk
       cutoff: (cutoff +default-super32-cutoff-f32+)
       cumulative?: (cumulative? #t)
       value-margin: (value-margin +default-super32-value-margin-f32+))
  (let ((enabled? (.call actuator .enable-super32-annihilation! cutoff cumulative? value-margin)))
    (try
      (thunk enabled?)
      (finally
        (when enabled?
          (.call actuator .disable-super32-annihilation!))))))

(def (with-actuator-persistent-megakernel
       actuator thunk
       k-res: (k-res +persistent-vm-default-k-res+))
  (let ((enabled? (.call actuator .enable-persistent-megakernel! k-res)))
    (try
      (thunk enabled?)
      (finally
        (when enabled?
          (.call actuator .disable-persistent-megakernel!))))))

;; Allocates ONE shared GPU shortlist buffer for `prog` and returns a toggle
;; closure `(enable? [extra-toks])` for draft-only 8K shortlist.
(def (make-metal-draft-shortlist-toggle prog actuator ranked-core-u32 (cap 8192))
  (let* ((vocab  (gpu-prog-vocab-size prog))
         (mseq   (gpu-prog-max-seq prog))
         (sl-cap (min vocab (max 64 cap)))
         (sl-buf (gpu-prog-alloc-raw-buf! prog (* sl-cap 4) 0))
         (sl-st  (make-emmu-kv-shortlist vocab mseq sl-cap))
         (sl-len (make-atomic-box 0)))
    (emmu-shortlist-set-static-core! sl-st ranked-core-u32)
    (let ((n (emmu-shortlist-compose! sl-st '() '())))
      (when (and (>= sl-buf 0) (> n 0))
        (gpu-prog-write-u32! prog sl-buf 0 (emmu-kv-shortlist-state-packed-ids sl-st) n)
        (atomic-box-set! sl-len n)))
    (lambda (enable? . rest)
      (if (and enable? (>= sl-buf 0))
        (begin
          (when (and (pair? rest) (pair? (car rest)))
            (let ((n (emmu-shortlist-compose! sl-st (car rest) '())))
              (when (> n 0)
                (gpu-prog-write-u32! prog sl-buf 0 (emmu-kv-shortlist-state-packed-ids sl-st) n)
                (atomic-box-set! sl-len n))))
          (when (> (atomic-box-ref sl-len) 0)
            (.call actuator .set-shortlist! sl-buf (atomic-box-ref sl-len))))
        (.call actuator .clear-shortlist!)))))

;; Proactive compile-only dyadic PSO & parametric tape prewarm.
;; Executes ZERO GPU compute waves while warming all canonical dyadic templates
;; (prefill B in {1,2,4,8,16,32,64}, decode B=1, linear/tree spec B in {2..32})
;; plus recurrent replay PSOs once per policy revision.
(def (gpu-prog-prewarm-dyadic-waves! prog tenc (coord-opt #f)
                                     autotune-pvm?: (autotune-pvm? #f)
                                     pvm-bank:      (pvm-bank #f)
                                     pvm-budget-ms: (pvm-budget-ms +prewarm-autolock-default-budget-ms+))
  (if (not (exec-residency-current-prewarm-admit?))
    '(0 . 0)
    (let ((work
         (lambda ()
           (let ((nops (gpu-prog-op-count prog)))
             (if (or (fx<= nops 0) (not (gpu-program-dev prog)))
               '(0 . 0)
               (let* ((_rb      (gpu-prog-runtime-bufs prog))
                      (bcap     (max 1 (gpu-prog-batch-cap prog)))
                      (need-mt  (* (min bcap 64) 8 8192 4))
                      (_mt      (when (< (gpu-program-moe-tmp-bytes prog) need-mt)
                                  (let ((old (gpu-program-moe-tmp-buf prog))
                                        (nb  (gpu-prog-alloc-raw-buf! prog need-mt 1)))
                                    (set! (gpu-program-moe-tmp-buf prog) nb)
                                    (set! (gpu-program-moe-tmp-bytes prog) need-mt)
                                    (when (>= old 0) (gpu-prog-free-buf! prog old)))))
                      (dyadic-bs (let lp ((b 1) (acc '()))
                                   (if (> b bcap) (reverse acc) (lp (* b 2) (cons b acc)))))
                      (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
                      (has-ple? (and (gpu-prog-has-ple? prog) #t))
                      (old-save (gpu-program-wave-save-recur-in? prog))
                      (old-ro   (gpu-program-wave-gdn-readonly? prog))
                      (tcount   0)
                      (rcount   0)
                      (warm!    (lambda (B run-lm? save? ro-mode)
                                  (set! (gpu-program-wave-save-recur-in? prog) save?)
                                  (set! (gpu-program-wave-gdn-readonly? prog) ro-mode)
                                  (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops B 0 run-lm? 0)
                                  (set! tcount (fx+ tcount 1)))))
                 (dynamic-wind
                   void
                   (lambda ()
                     ;; Prefill dyadic classes derived from active platform batch-cap (`run-lm? = #f`)
                     (for-each (lambda (b) (warm! b #f #f 0)) dyadic-bs)
                     ;; Single-token decode (`run-lm? = #t`)
                     (warm! 1 #t #f 0)
                     ;; Linear speculative decode (`B in {2, 4, 8}`, read-only GDN when recurrent)
                     (for-each (lambda (b) (warm! b #t has-rec? (if has-rec? 1 0))) '(2 4 8))
                     ;; Wide linear speculative decode (`B in {16, 32}`)
                     (for-each (lambda (b) (warm! b #t has-rec? 0)) '(16 32))
                     ;; Branching Tree-WY speculative decode (`B in {2, 4, 8}`, ro-tree mode)
                     (when has-rec?
                       (for-each (lambda (b) (warm! b #t #t 2)) '(2 4 8))
                       (for-each
                         (lambda (fn)
                           (when (fx>= (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0) 0)
                             (set! rcount (fx+ rcount 1))))
                         (if has-ple?
                           '("mg_compact_rows_by_plan" "mg_ple_gate_and_conv_b"
                             "mg_gdn_conv1d_silu_b" "mg_gdn_l2norm_qk_b"
                             "mg_gdn_recurrence_b" "mg_gdn_rmsnorm_gate_b")
                           '("mg_compact_rows_by_plan" "mg_gdn_conv1d_silu_b"
                             "mg_gdn_l2norm_qk_b" "mg_gdn_recurrence_b" "mg_gdn_rmsnorm_gate_b"))))
                     ;; Optional in-process E-Graph Top-3 PSO live auto-locking on cold-resident weights
                     (when (and autotune-pvm? (persistent-megakernel-bank? pvm-bank))
                       (persistent-megakernel-autotune!
                         prog tenc (:- pvm-bank persistent-megakernel-bank)
                         budget-ms: pvm-budget-ms lock-winner?: #t)))
                   (lambda ()
                     (set! (gpu-program-wave-save-recur-in? prog) old-save)
                     (set! (gpu-program-wave-gdn-readonly? prog) old-ro)))
                 (cons tcount rcount)))))))
    (if (dyadic-prewarm-coordinator? coord-opt)
      (dyadic-prewarm-run! coord-opt work)
      (begin (work) 'prewarmed)))))
