;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Transport-Agnostic Standard & Two-Phase Think-to-Grammar Turn Execution
;;; (`runtime/residency/features/idwr-mesh/full-rt-slot-turn-ops.ss`).
;;;
;;; Extracted from `full-rt-slot-orchestrator.ss` per Vyzo `26.02` modularization.
;;; Strictly ZERO TCP/socket/wire-framing/opcode coupling, ZERO `server/` imports, ZERO C/FFI.

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        "full-rt-feature-assembly.ss"
        "full-rt-slot-orchestrator-core.ss"
        "runtime-module-graph.ss"
        "wave-session-runner.ss"
        (only-in "../idwr-span-stream/span-stream.ss"
                 full-rt-worker-ctx
                 full-rt-worker-ctx-live-kv-rev
                 full-rt-worker-ctx-c4-stack
                 full-rt-worker-ctx-mimo-gdn-pool full-rt-worker-ctx-mimo-gdn-pool-set!
                 full-rt-worker-ctx-emmu-org-gql)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-encode-chat-tokens
                 model-session-decode-tokens->string
                 model-session-eos-ids model-session-last-prompt-ids)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-residency-invariant-collapse-cert-rank)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-set-pos! gpu-prog-has-recurrent?)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 force-close-cert-authority force-close-notify-bridge?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence
                 live-slab-bridge-coupling-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-state-cap-per-layer pre-wired-pool-state-n-experts)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-set-certificate!
                 pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-coal-ready?
                 pre-wired-expert-slab-driver-surge-coal-ready?
                 pre-wired-expert-slab-driver-surge-dflash-fastpath?
                 pre-wired-expert-slab-driver-pool)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-dflash-asymmetric-floor-rank)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 ecc-structural-decode-cert-rank)
        (only-in :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
                 stream-cert-governance-config-caller-floor-rank
                 stream-cert-governance-config-span-guard-rank)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-active-logit-entropy-sensor
                 c4-rewriter-stack-active-certified-super32 c4-rewriter-stack-active-holographic-moe-corouter)
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-sync
                 create-entropy-certificate-bridge entropy-certificate-bridge-reset!
                 entropy-certificate-bridge-set-protected-span!
                 entropy-certificate-bridge-drain-deferred!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/decode-optimality-policy
                 shannon-bpat-safe-collapse-width)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner oopp-prefill-enabled?)
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/types)

(export
  full-rt-run-standard-decode-turn!
  full-rt-run-think-then-grammar-turn!)

(declare (block) (standard-bindings) (extended-bindings))

(defrules %feat ()
  ((_ feat-slot member-slot arg ...)
   ((.@ (.@ FullRtWorkerFeatures. feat-slot) member-slot) arg ...)))

(def (full-rt-run-standard-decode-turn!
       (st : full-rt-worker-ctx) rt prog bk strat strat-nm slot-pid
       turns-str first-in-tok max-toks temp seed think-val effort-w
       gov-cfg span-pt?
       emit-text-str! emit-token! flush-wave! broken?-fn
       emitted-rev nf-box tb-box cb-box tg-box ans-cert-box
       (on-think-close!-opt #f)
       exact-lossless?: (exact-lossless? : :boolean := #f))
  (let* ((tenc (make-metal-tape-encoder prog))
         (c4   (full-rt-worker-ctx-c4-stack st))
         (allow-nf? (or (string=? strat-nm "natural-fork") (string=? strat-nm "mimo-fork")))
         (pre-nf-pos (:- (gpu-prog-pos prog) :fixnum))
         (pool (if allow-nf? (%feat idwr-natural-fork ensure-pool! (full-rt-worker-ctx-mimo-gdn-pool st)) (full-rt-worker-ctx-mimo-gdn-pool st)))
         (nf-a (and allow-nf? (%feat idwr-natural-fork try-trigger-a! rt prog tenc turns-str first-in-tok max-toks temp think-val strat-nm pool c4 emit-text-str!)))
         (nf-a-ok? (and (vector? nf-a)
                        (fx>= (vector-length nf-a) 12)
                        (string? (vector-ref nf-a 0))
                        (fx> (string-length (vector-ref nf-a 0)) 0)
                        (fixnum? (vector-ref nf-a 1))
                        (fx> (:- (vector-ref nf-a 1) :fixnum) 0)
                        (fixnum? (vector-ref nf-a 2))
                        (fx> (:- (vector-ref nf-a 2) :fixnum) 0))))
    (set! (full-rt-worker-ctx-mimo-gdn-pool st) pool)
    (when (and (vector? nf-a) (not nf-a-ok?) (not (gpu-prog-has-recurrent? prog)))
      (gpu-prog-set-pos! prog pre-nf-pos))
    (if nf-a-ok?
      (begin
        (atomic-box-set! nf-box nf-a)
        (unless (vector-ref nf-a 11) (emit-text-str! (vector-ref nf-a 0)))
        (when (not (gpu-prog-has-recurrent? prog))
          (gpu-prog-set-pos! prog pre-nf-pos))
        (%feat idwr-natural-fork summary-vec nf-a 0 0 0.0 0 0 #f #f))
      (let* ((greedy?  (fl<= temp 1e-4))
             (eng      (and (not greedy?) (make-decode-engine strat bk)))
             (caller-rk (stream-cert-governance-config-caller-floor-rank gov-cfg))
             (pdrv-d   (pre-wired-expert-slab-driver-for-prog prog))
             (inram-d? (and pdrv-d (pre-wired-expert-slab-driver-inram-strided? pdrv-d) #t))
             (coal-d?  (and pdrv-d (pre-wired-expert-slab-driver-coal-ready? pdrv-d) #t))
             (sg-df?   (and pdrv-d (pre-wired-expert-slab-driver-surge-dflash-fastpath? pdrv-d caller-floor-rank: caller-rk) #t))
             (sg-coal? (and pdrv-d (pre-wired-expert-slab-driver-surge-coal-ready? pdrv-d) #t))
             (eff-ir?  (or inram-d? sg-df?))
             (eff-co?  (or coal-d? (and sg-df? sg-coal?)))
             (df-act?  (full-rt-wave-session-dflash-active? prog))
             (asym-wu? (and eff-ir? df-act? eff-co?))
             (splan    (resolve-idwr-runtime-module-plan
                         inram-strided?: inram-d?
                         oopp-enabled?:  (and (oopp-prefill-enabled?) #t)))
             (rk->c    (lambda (rk) (cond ((fx>= rk 2) ZeroUlpExactCert.) ((fx= rk 1) ArgmaxInvariantCert.) (else BoundedKlCert.))))
             (base-rk0 (wave-gov-residency-invariant-collapse-cert-rank
                         (and pdrv-d #t) #t 0
                         (fxmax caller-rk (:- (.@ WaveExecutionGovernorSpec. prewired-decode-min-cert-rank) :fixnum))))
             (dec-rk0  (wavefront-inram-dflash-asymmetric-floor-rank eff-ir? df-act? eff-co? caller-rk base-rk0))
             (wide-uma? (let ((pl (and pdrv-d (pre-wired-expert-slab-driver-pool pdrv-d))))
                          (or (not pdrv-d) inram-d? (not (pre-wired-pool-state? pl))
                              (live-slab-bridge-coupling-admissible?
                                (pre-wired-pool-state-cap-per-layer pl)
                                (pre-wired-pool-state-n-experts pl)
                                0
                                (:- (.@ ChatWaveConvergenceSpec. exact-min-cap-pct) :fixnum)))))
             (rec-min  (if (and (gpu-prog-has-recurrent? prog) wide-uma?) 1 0))
             (ans-rk   (fxmax rec-min (if (and think-val (%feat think-oopp allow-think-bkl?) wide-uma? (not asym-wu?)) (fxmax dec-rk0 1) dec-rk0)))
             (tg       (%feat think-oopp create-stream-guard prog think-val ans-rk
                         (lambda (th?) (model-session-encode-chat-tokens rt (string-append (string (integer->char 1)) "user" (string (integer->char 2)) "hi") th?))
                         (lambda (toks) (model-session-decode-tokens->string rt toks))
                         reasoning-effort: effort-w
                         max-tokens-opt: max-toks))
             (dec-rk   (fxmax rec-min (if think-val (%feat think-oopp prepare-phase-cert! tg) dec-rk0)))
             (dec-fl   (rk->c dec-rk))
             (_sync    (when (and pdrv-d (or (not think-val) (fx> rec-min 0) asym-wu?))
                         (pre-wired-expert-slab-driver-set-certificate! pdrv-d dec-fl)))
             (dec-sl?  (idwr-plan-decouple-slab-cert-bridge? splan think-val dec-rk0))
             (pdrv-cb  (and pdrv-d (or asym-wu? (and (not dec-sl?) (or wide-uma? (fx>= dec-rk0 1)))) pdrv-d))
             (cb       (and (c4-rewriter-stack? c4)
                            (create-entropy-certificate-bridge
                              caller-floor: (rk->c (fxmin dec-rk ans-rk))
                              span-guard-cert: (rk->c (stream-cert-governance-config-span-guard-rank gov-cfg))
                              initial-protected-span?: (and think-val span-pt?)
                              asym-root-exact?: asym-wu?
                              cs32-opt: (c4-rewriter-stack-active-certified-super32 c4)
                              holo-opt: (c4-rewriter-stack-active-holographic-moe-corouter c4)
                              tenc-opt: tenc
                              slab-drv-opt: pdrv-cb
                              entropy-slab-drv-opt: pdrv-d)))
             (_tg      (begin (atomic-box-set! tg-box tg) (atomic-box-set! ans-cert-box (rk->c ans-rk))))
             (tjb      (%feat idwr-span-stream ensure-trace-jit-locked! st))
             (_tj      (when eng (decode-engine-attach-trace-jit-bridge! eng tjb)))
             (_es      (when (and eng (c4-rewriter-stack? c4)) (decode-engine-attach-entropy-sensor! eng (c4-rewriter-stack-active-logit-entropy-sensor c4))))
             (_cb      (when cb (entropy-certificate-bridge-reset! cb dec-fl) (atomic-box-set! cb-box cb) (when eng (decode-engine-attach-cert-bridge! eng cb))))
             (hist-ids (let ((lrev (full-rt-worker-ctx-live-kv-rev st))) (if (pair? lrev) (reverse lrev) (model-session-last-prompt-ids rt))))
             (eos-ids  (model-session-eos-ids rt))
             (df-path  (full-rt-slot-resolved-dflash-path prog))
             (run-pass!
               (lambda (tok0 hist0 rem0 sd0 sfn)
                 (if greedy?
                   (full-rt-wave-session-run-stream! prog tenc tjb eos-ids tok0 hist0 rem0 emit-token! flush-wave! sfn broken?-fn rt c4 tg (full-rt-worker-ctx-emmu-org-gql st) df-path #f slot-pid cb on-think-close!-opt exact-lossless?)
                   (let-values (((obs-loop! loop-stop?) (full-rt-make-abliterated-loop-stopper slot-pid rt)))
                     (let ((t (decode-engine-run! eng tok0 hist0 rem0 temp sd0 (lambda (tk) (obs-loop! tk) (emit-token! tk)) flush-wave! #f (lambda () (or (sfn) (loop-stop?))))))
                       (vector (decode-telemetry-tokens-emitted t) (decode-telemetry-waves t) (decode-telemetry-draft-proposed t) (decode-telemetry-draft-accepted t) (decode-telemetry-elapsed-ms t))))))))
        (try
          (let* ((can-trigger-b?
                   (lambda ()
                     (and allow-nf?
                          (not (%feat think-oopp in-think-phase? tg))
                          (%feat idwr-natural-fork trigger-b-ready? (atomic-box-ref tb-box))
                          (let* ((st-s (full-rt-wave-session-stability-stats prog))
                                 (lv   (and (list? st-s)
                                            (or (fx> (cond ((assq 'escapes-used st-s) => cdr) (else 0)) 0)
                                                (fx> (cond ((assq 'vetoed-drafts-count st-s) => cdr) (else 0)) 0)))))
                            (fx> (shannon-bpat-safe-collapse-width (and st-s #t) lv 4) 1)))))
                 (v0  (run-pass! first-in-tok hist-ids max-toks seed
                                 (lambda () (or (can-trigger-b?) (%feat think-oopp force-close-ready? tg)))))
                 (em0 (vector-ref v0 0)) (w0 (vector-ref v0 1)) (dp0 (vector-ref v0 2)) (da0 (vector-ref v0 3)) (ms0 (vector-ref v0 4))
                 (tel2 (if (and (%feat think-oopp force-close-ready? tg) (not (broken?-fn)) (fx> (fx- max-toks em0) 2))
                         (let* ((was-cl? (not (%feat think-oopp in-think-phase? tg)))
                                (fc-auth (force-close-cert-authority (and cb #t) (and pdrv-cb #t)))
                                (fc-pos0 (:- (gpu-prog-pos prog) :fixnum))
                                (fc-ctks (%feat think-oopp close-toks tg))
                                (fc-mtp  (full-rt-wave-session-sync-mtp-forced-span-pre!
                                           prog rt (%feat think-oopp last-tok tg))))
                           (full-rt-wave-session-rollback-dflash! prog fc-pos0)
                           (let-values (((cl-tok cl-n)
                                         (%feat think-oopp force-close! tg tenc emit-token!
                                                skip-pdrv-sync?: (eq? fc-auth 'bridge))))
                             (when (force-close-notify-bridge? was-cl? cl-n)
                               (if (procedure? on-think-close!-opt)
                                 (on-think-close!-opt)
                                 (when cb
                                   (entropy-certificate-bridge-set-protected-span! cb #f)))
                               (when cb
                                 (entropy-certificate-bridge-drain-deferred! cb)))
                             (when (fx> cl-n 0)
                               (full-rt-wave-session-sync-mtp-forced-span-post!
                                 rt fc-mtp fc-ctks cl-n fc-pos0)
                               (full-rt-wave-session-sync-dflash-forced-span! prog))
                             (flush-wave!)
                             (if (and (fx>= cl-tok 0) (fx> cl-n 0))
                               (let* ((rem2 (fxmax 1 (fx- max-toks (fx+ em0 cl-n))))
                                      (_arm (atomic-box-set! tb-box (%feat idwr-natural-fork make-trigger-b-state prog turns-str rem2 temp #f strat-nm)))
                                      (v2   (run-pass! cl-tok (reverse (atomic-box-ref emitted-rev)) rem2 (+ seed 1000)
                                                       (lambda () (can-trigger-b?)))))
                                 (vector (fx+ em0 (fx+ cl-n (vector-ref v2 0))) (fx+ w0 (fx+ 1 (vector-ref v2 1)))
                                         (fx+ dp0 (vector-ref v2 2)) (fx+ da0 (vector-ref v2 3)) (fl+ ms0 (vector-ref v2 4))))
                               #f)))
                         #f))
                 (em-f (if tel2 (vector-ref tel2 0) em0)) (w-f (if tel2 (vector-ref tel2 1) w0))
                 (dp-f (if tel2 (vector-ref tel2 2) dp0)) (da-f (if tel2 (vector-ref tel2 3) da0)) (ms-f (if tel2 (vector-ref tel2 4) ms0))
                 (av-f (if (fx> w-f 0) (fl/ (exact->inexact em-f) (exact->inexact w-f)) 0.0))
                 (egov (if greedy? (full-rt-wave-session-entropy-gov prog) (decode-engine-entropy-governor eng)))
                 (stab (full-rt-wave-session-stability-stats prog))
                 (lv?  (and (list? stab) (or (fx> (cond ((assq 'escapes-used stab) => cdr) (else 0)) 0) (fx> (cond ((assq 'vetoed-drafts-count stab) => cdr) (else 0)) 0))))
                 (tb-f (atomic-box-ref tb-box))
                 (nf-b (and allow-nf?
                            (fx> (shannon-bpat-safe-collapse-width (and stab #t) lv? 4) 1)
                            (%feat idwr-natural-fork trigger-b-ready? tb-f)
                            (%feat idwr-natural-fork exec-trigger-b! rt prog tenc tb-f (max 0 (- max-toks em-f)) pool c4 emit-text-str!))))
            (if (vector? nf-b)
              (begin
                (atomic-box-set! nf-box nf-b)
                (unless (vector-ref nf-b 11) (emit-text-str! (string-append "\n\n" (vector-ref nf-b 0))))
                (%feat idwr-natural-fork summary-vec nf-b em-f w-f ms-f dp-f da-f egov cb))
              (vector em-f w-f dp-f da-f (inexact->exact (round (* av-f 100.0))) (inexact->exact (round ms-f)) egov cb)))
          (finally
            (if (and cb pdrv-cb (%feat think-oopp in-think-phase? tg))
              (entropy-certificate-bridge-reset! cb (rk->c ans-rk))
              (%feat think-oopp finalize! tg))))))))

(def (full-rt-run-think-then-grammar-turn!
       (st : full-rt-worker-ctx) rt prog bk strat strat-nm slot-pid
       first-in-tok max-toks temp seed think-val effort-w
       gov-cfg pos-before
       emit-text-str! emit-token! flush-wave! broken?-fn
       emitted-rev tg-box open-span-runner
       (on-think-close!-opt #f)
       exact-lossless?: (exact-lossless? : :boolean := #f))
  (let* ((tenc     (make-metal-tape-encoder prog))
         (c4       (full-rt-worker-ctx-c4-stack st))
         (pdrv     (pre-wired-expert-slab-driver-for-prog prog))
         (inram?   (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv) #t))
         (coal?    (and pdrv (pre-wired-expert-slab-driver-coal-ready? pdrv) #t))
         (df-act?  (full-rt-wave-session-dflash-active? prog))
         (caller-rk (stream-cert-governance-config-caller-floor-rank gov-cfg))
         (gov-min-rk (:- (.@ WaveExecutionGovernorSpec. prewired-decode-min-cert-rank) :fixnum))
         (rk->c    (lambda (rk) (cond ((fx>= rk 2) ZeroUlpExactCert.) ((fx= rk 1) ArgmaxInvariantCert.) (else BoundedKlCert.))))
         (sync-ecc-cert!
           (lambda ()
             (when pdrv
               (let ((rk (ecc-structural-decode-cert-rank
                           #t inram? df-act? coal?
                           (and (gpu-prog-has-recurrent? prog) #t)
                           caller-rk gov-min-rk)))
                 (pre-wired-expert-slab-driver-set-certificate! pdrv (rk->c rk))))))
         (tg       (%feat think-oopp create-stream-guard prog think-val caller-rk
                     (lambda (th?) (model-session-encode-chat-tokens rt (string-append (string (integer->char 1)) "user" (string (integer->char 2)) "hi") th?))
                     (lambda (toks) (model-session-decode-tokens->string rt toks))
                     reasoning-effort: effort-w
                     max-tokens-opt: max-toks))
         (ctoks    (%feat think-oopp close-toks tg))
         (two-ph?  (%feat think-oopp think-grammar-two-phase-admissible?
                     (and think-val #t) #t #t (pair? ctoks))))
    (if (not two-ph?)
      (begin
        (sync-ecc-cert!)
        (%feat idwr-nodecode-collapse run-stream!
          rt prog bk strat-nm first-in-tok max-toks temp seed
          emit-text-str! emit-token! flush-wave! open-span-runner))
      (begin
        (atomic-box-set! tg-box tg)
        (%feat think-oopp prepare-phase-cert! tg)
        (try
          (let* ((greedy?  (fl<= temp 1e-4))
                 (eng      (and (not greedy?) (make-decode-engine strat bk)))
                 (tjb      (%feat idwr-span-stream ensure-trace-jit-locked! st))
                 (hist-ids (let ((lrev (full-rt-worker-ctx-live-kv-rev st)))
                             (if (pair? lrev) (reverse lrev) (model-session-last-prompt-ids rt))))
                 (eos-ids  (model-session-eos-ids rt))
                 (df-path  (full-rt-slot-resolved-dflash-path prog))
                 (stop-p1? (lambda ()
                             (or (not (%feat think-oopp in-think-phase? tg))
                                 (%feat think-oopp force-close-ready? tg))))
                 (v1       (if greedy?
                             (full-rt-wave-session-run-stream!
                               prog tenc tjb eos-ids first-in-tok hist-ids max-toks
                               emit-token! flush-wave! stop-p1? broken?-fn
                               rt c4 tg (full-rt-worker-ctx-emmu-org-gql st)
                               df-path #f slot-pid #f on-think-close!-opt exact-lossless?)
                             (let ((t (decode-engine-run!
                                        eng first-in-tok hist-ids max-toks temp seed
                                        emit-token! flush-wave! #f stop-p1?)))
                               (vector (decode-telemetry-tokens-emitted t)
                                       (decode-telemetry-waves t)
                                       (decode-telemetry-draft-proposed t)
                                       (decode-telemetry-draft-accepted t)
                                       (decode-telemetry-elapsed-ms t)))))
                 (em1      (vector-ref v1 0))
                 (w1       (vector-ref v1 1))
                 (ms1      (vector-ref v1 4)))
            (if (broken?-fn)
              (vector em1 w1 0 0 0 (inexact->exact (round ms1)) #f #f)
              (let-values (((post-tok cl-n)
                            (if (%feat think-oopp in-think-phase? tg)
                              (begin
                                (when (not (gpu-prog-has-recurrent? prog))
                                  (let ((exact-p1 (fx+ pos-before em1)))
                                    (when (fx> (:- (gpu-prog-pos prog) :fixnum) exact-p1)
                                      (gpu-prog-set-pos! prog exact-p1))))
                                (let* ((fc-pos0 (:- (gpu-prog-pos prog) :fixnum))
                                       (fc-ctks (%feat think-oopp close-toks tg))
                                       (fc-mtp  (full-rt-wave-session-sync-mtp-forced-span-pre!
                                                  prog rt (%feat think-oopp last-tok tg))))
                                  (full-rt-wave-session-rollback-dflash! prog fc-pos0)
                                  (let-values (((ctok cn) (%feat think-oopp force-close! tg tenc emit-token!)))
                                    (when (and (fx> cn 0) (procedure? on-think-close!-opt))
                                      (on-think-close!-opt))
                                    (when (fx> cn 0)
                                      (full-rt-wave-session-sync-mtp-forced-span-post!
                                        rt fc-mtp fc-ctks cn fc-pos0)
                                      (full-rt-wave-session-sync-dflash-forced-span! prog))
                                    (flush-wave!)
                                    (values (if (fx>= ctok 0) ctok first-in-tok) cn))))
                              (begin
                                (when (not (gpu-prog-has-recurrent? prog))
                                  (let ((exact-p1 (fx+ pos-before em1)))
                                    (when (fx> (:- (gpu-prog-pos prog) :fixnum) exact-p1)
                                      (gpu-prog-set-pos! prog exact-p1)
                                      (full-rt-wave-session-rollback-dflash! prog exact-p1))))
                                (let ((lt (%feat think-oopp last-tok tg)))
                                  (values (if (fx>= lt 0) lt first-in-tok) 0))))))
                (sync-ecc-cert!)
                (let* ((rem2 (fxmax 1 (fx- max-toks (fx+ em1 cl-n))))
                       (v2   (%feat idwr-nodecode-collapse run-stream!
                               rt prog bk strat-nm post-tok rem2 temp (+ seed 1000)
                               emit-text-str! emit-token! flush-wave! open-span-runner))
                       (em2  (vector-ref v2 0))
                       (w2   (vector-ref v2 1))
                       (ms2  (vector-ref v2 5)))
                  (vector (fx+ em1 (fx+ cl-n em2))
                          (fx+ w1 (fx+ (if (fx> cl-n 0) 1 0) w2))
                          (vector-ref v2 2)
                          (vector-ref v2 3)
                          (vector-ref v2 4)
                          (fx+ (inexact->exact (round ms1)) ms2)
                          #f #f)))))
          (finally
            (%feat think-oopp finalize! tg)))))))
