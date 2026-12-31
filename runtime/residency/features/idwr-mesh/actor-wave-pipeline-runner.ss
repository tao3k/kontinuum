;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-wave-pipeline-runner
;;;
;;; 3-Stage Lock-Free Gambit SMP Actor Wave Pipeline Runner.
;;;
;;; Decouples live decode execution into 3 strictly single-owner Gambit SMP stages
;;; connected exclusively by wait-free bounded power-of-two SPSC rings
;;; (`:tao3k/kontinuum/std/algorithms/actor-wave-pipeline`):
;;;
;;;   - Stage 1 (GPU Feeder — Caller/Main SMP Core):
;;;       Sole owner of `prog`, `tenc`, `ws`, `df`, `sens`, `cb`, `bslv`, `s32b`, `ast-d`.
;;;       Drains wait-free `ast-obs-ring` (S3 -> S1) and `governance-mailbox` (S2 -> S1),
;;;       executes GPU `step!`, scans `acc` only for structural `<eos>` / close-think,
;;;       pre-samples strided `tap-d` + silicon telemetry, and pushes immutable
;;;       `wave-stage-packet` into `ring-12`. Immediately launches the next GPU wave
;;;       with ZERO wait for stability evaluation, UTF-8 decode, or TCP flush!
;;;
;;;   - Stage 2 (Stability & Causal Governance — Dedicated SMP Actor Thread):
;;;       Sole owner of `stab`, `cobs`, `hring`, `cgov`, and private `tok-piece-fn`.
;;;       Runs `full-rt-step-decode-wave-stability!` via a zero-duplication proxy
;;;       `turn-stability-dispatch` that publishes `governance-directive`s back to
;;;       Stage 1 via `governance-mailbox` without touching GPU/wavefront objects.
;;;       Enforces pre-egress safety & stop-fence (`ThreeStageActorWavePipelineLaw.lean`):
;;;       once stopped, drains in-flight waves from `ring-12` without approving them.
;;;
;;;   - Stage 3 (Async Egress & TCP Flush — Dedicated SMP Actor Thread):
;;;       Sole owner of `emit-token!`, `flush-wave!`, `ans-out`, and RPC/SSE egress.
;;;       Consumes strictly stability-approved `egress-stage-packet`s from `ring-23`,
;;;       emits UTF-8 frames, flushes socket buffers off Stage 1's critical path,
;;;       and feeds advisory `(tok . piece)` back to Stage 1 via `ast-obs-ring`.
;;;
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO mutexes in hot data path.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/algorithms/actor-wave-pipeline
                 +spsc-eof+
                 actor-wave-pipeline-admissible?
                 create-spsc-ring
                 spsc-ring-close!
                 spsc-ring-try-push!
                 spsc-ring-try-pop!
                 spsc-ring-push-spin!
                 spsc-ring-pop-blocking!
                 make-wave-stage-packet
                 wave-stage-packet-wave-idx
                 wave-stage-packet-toks
                 wave-stage-packet-n-acc
                 wave-stage-packet-emitted-base
                 wave-stage-packet-in-think?
                 wave-stage-packet-phase-exited?
                 wave-stage-packet-tap-d
                 wave-stage-packet-info-exhausted?
                 wave-stage-packet-sil-min-margin
                 wave-stage-packet-cur-kv-pos
                 wave-stage-packet-has-recurrent?
                 make-egress-stage-packet
                 egress-stage-packet-toks
                 egress-stage-packet-cap-n
                 egress-stage-packet-in-think?
                 egress-stage-packet-stop-after?
                 egress-stage-packet-close-think-append?
                 egress-stage-packet-close-think-tok
                 make-governance-directive
                 governance-directive-kind
                 governance-directive-ban-toks
                 governance-directive-ttl
                 governance-directive-force-tok
                 governance-directive-delta
                 governance-directive-veto-drop
                 governance-directive-excise-pos
                 governance-directive-veto-dflash?
                 create-governance-mailbox
                 governance-mailbox-publish!
                 governance-mailbox-drain!
                 governance-mailbox-arm-stop!
                 governance-mailbox-stop-requested?
                 governance-mailbox-set-periodic-alert!
                 governance-mailbox-periodic-alert?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 pipeline-overshoot-rollback-pos)
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-decode-wave-admit?)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-max-seq gpu-prog-set-pos! gpu-prog-has-recurrent?)
        (only-in :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
                 logit-entropy-sensor?
                 logit-entropy-sensor-fresh-polls
                 logit-entropy-sensor-last-wave-spine-h
                 logit-entropy-sensor-last-wave-min-margin)
        (only-in :tao3k/kontinuum/runtime/edvm/objects
                 default-beyond-transformer-policy
                 create-beyond-transformer-session
                 beyond-transformer-observe-piece!
                 beyond-transformer-session-exit-think!
                 beyond-transformer-session-stats)
        (only-in "./worker-acceleration-telemetry.ss"
                 worker-set-live-beyond-transformer-stats!)
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-sync
                 entropy-certificate-bridge?
                 entropy-certificate-bridge-set-async-deferred!
                 entropy-certificate-bridge-drain-deferred!)
        (only-in :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
                 super32-layer-bank
                 super32-layer-bank-has-admissible-layer?
                 super32-layer-bank-prepare-wave!)
        (only-in "./turn-stability-stepper.ss"
                 turn-stability-dispatch
                 make-turn-stability-dispatch
                 turn-stability-dispatch-loop-evidence-sound?
                 turn-stability-dispatch-ds-make-evidence
                 turn-stability-dispatch-ds-step-wave!
                 turn-stability-dispatch-ds-receipt-regime
                 turn-stability-dispatch-ds-commit-partial-wave!
                 turn-stability-dispatch-cjk-eval-wave!
                 turn-stability-dispatch-cjk-early-saddle
                 turn-stability-dispatch-cjk-para-loop
                 turn-stability-dispatch-cjk-any-periodic?
                 turn-stability-dispatch-cjk-hard-stop?
                 turn-stability-dispatch-cjk-uniq16
                 turn-stability-dispatch-cjk-sustained-periods
                 turn-stability-dispatch-cjk-rollback!
                 turn-stability-dispatch-cjk-reset!
                 turn-stability-dispatch-cjk-ngram-breakers
                 turn-stability-dispatch-cjk-horizon-observe!
                 turn-stability-dispatch-cjk-horizon-bans
                 turn-stability-dispatch-cac-step-wave!
                 turn-stability-dispatch-cac-stagnant?
                 turn-stability-dispatch-cac-skeleton-loop?
                 turn-stability-dispatch-cac-close-think?
                 turn-stability-dispatch-cac-unrec-stop?
                 turn-stability-dispatch-cac-excise-pos
                 turn-stability-dispatch-cac-damping-delta
                 turn-stability-dispatch-cac-active-damped
                 turn-stability-dispatch-cac-subspace-bans
                 turn-stability-dispatch-cac-consec-stalls
                 turn-stability-dispatch-cac-stats
                 turn-stability-dispatch-cac-subspace-ttl
                 full-rt-step-decode-wave-stability!))

(export
  (struct-out actor-wave-pipeline-env)
  actor-wave-pipeline-runtime-enabled?
  run-three-stage-actor-wave-pipeline!)

(defstruct actor-wave-pipeline-env
  (prog tenc tjb-opt
   ws df df-ok? sens cb
   stab stab-disp cobs hring cgov
   ds-adv-egress! cac-obs-tok! cac-obs-piece! cac-on-exit! cac-stats-fn
   bslv uma-geom s32b ast-d ast-obs!
   jl bf
   eos-ids first-in-tok max-tokens
   init-in-think? close-think-tok pc-bans
   tok-piece-fn
   emit-token! flush-wave! stop-check-fn broken-fn
   info-exhausted-fn
   poll-silicon-entropy! poll-rows-fn postwave-poll-req?
   refresh-bpat-plan!
   wave-entropy-polled-box
   ans-out ans-chars-box
   finish-kv-observe!
   publish-causal-stats! publish-bpat-stats!
   poll-ms-box
   on-think-close!
   bt-policy
   exact-lossless?)
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/residency#actor-wave-pipeline-env)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%copy-s32-prefix (src : :s32vector) (n : :fixnum) (extra-tok -1)) => :s32vector
  (let* ((et  (:- extra-tok :fixnum))
         (tot (if (fx>= et 0) (fx+ n 1) n))
         (dst (make-s32vector tot 0)))
    (do ((i 0 (fx+ i 1)))
        ((fx>= i n))
      (##s32vector-set! dst i (##s32vector-ref src i)))
    (when (fx>= et 0)
      (##s32vector-set! dst n et))
    dst))

(def (%str-has-nonws? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum))
      (if (fx>= i n) #f
        (let ((c (string-ref s i)))
          (if (or (char=? c #\space) (char=? c #\newline)
                  (char=? c #\return) (char=? c #\tab))
            (lp (fx+ i 1))
            #t))))))

;; Runtime policy switch: enabled by default on Gambit SMP (`n-procs >= 2`)
;; unless explicitly disabled with `KONTINUUM_ACTOR_WAVE_PIPELINE=0` for A/B.
(def (actor-wave-pipeline-runtime-enabled?) => :boolean
  (let ((env (getenv "KONTINUUM_ACTOR_WAVE_PIPELINE" #f)))
    (and (not (and (string? env) (or (string=? env "0") (string=? env "false"))))
         (actor-wave-pipeline-admissible? (fxmax 1 (##current-vm-processor-count)) 8))))

;; Stage-2 proxy `turn-stability-dispatch`: never mutates `ws` or `df`; returns
;; Stage 1's pre-sampled `tap-d` and publishes `governance-directive`s to `gov-mb`.
(def (%make-stage2-proxy-dispatch
       (base : turn-stability-dispatch)
       gov-mb
       tap-d-box
       (df-ok? : :boolean)) => turn-stability-dispatch
  (using (d base :- turn-stability-dispatch)
    (make-turn-stability-dispatch
      (lambda (_ws ban-l ttl ftok delta)
        (governance-mailbox-set-periodic-alert! gov-mb #t)
        (governance-mailbox-publish!
          gov-mb
          (make-governance-directive 'escape ban-l ttl ftok delta 0 -1 #f)
          #f)
        (void))
      (lambda (_ws ban-l delta)
        (governance-mailbox-publish!
          gov-mb
          (make-governance-directive 'soft-ban ban-l 0 -1 delta 0 -1 #f)
          #f)
        (void))
      (lambda (_df) df-ok?)
      (lambda (_df per? wave-idx: (_w 0))
        (governance-mailbox-set-periodic-alert! gov-mb (and per? #t))
        (unbox tap-d-box))
      (lambda (_df _tgt-p _dropped?) (void))
      d.loop-evidence-sound?
      d.ds-make-evidence
      d.ds-step-wave!
      d.ds-receipt-regime
      d.ds-commit-partial-wave!
      d.cjk-eval-wave!
      d.cjk-early-saddle
      d.cjk-para-loop
      d.cjk-any-periodic?
      d.cjk-hard-stop?
      d.cjk-uniq16
      d.cjk-sustained-periods
      d.cjk-rollback!
      d.cjk-reset!
      d.cjk-ngram-breakers
      d.cjk-horizon-observe!
      d.cjk-horizon-bans
      d.cac-step-wave!
      d.cac-stagnant?
      d.cac-skeleton-loop?
      d.cac-close-think?
      d.cac-unrec-stop?
      d.cac-excise-pos
      d.cac-damping-delta
      d.cac-active-damped
      d.cac-subspace-bans
      d.cac-consec-stalls
      d.cac-stats
      d.cac-subspace-ttl)))

;; Execute a full live decode turn across the 3 lock-free Gambit SMP stages.
;; Returns `(vector actual-emitted waves d-prop d-acc elapsed-ms)`.
(def (run-three-stage-actor-wave-pipeline! (env : actor-wave-pipeline-env))
  (using (e env :- actor-wave-pipeline-env)
    (let* ((ring-12        (create-spsc-ring 8))
           (ring-23        (create-spsc-ring 8))
           (ast-obs-ring   (create-spsc-ring 64))
           (piece-obs-ring (create-spsc-ring 64))
           (gov-mb         (create-governance-mailbox 32))
           (clear-eos-box  (make-atomic-fxbox 0))
           (egress-abort   (make-atomic-fxbox 0))
           (actual-em-box  (make-atomic-fxbox 0))
           (s2-stopped-box (make-atomic-fxbox 0))
           (s2-ms-box      (make-atomic-box 0.0))
           (s3-ms-box      (make-atomic-box 0.0))
           (s2-err-box     (make-atomic-box #f))
           (s3-err-box     (make-atomic-box #f))
           (jl             e.jl)
           (bf             e.bf)
           (step!          (.@ jl pb-step!))
           (fls!           (.@ jl pb-flush!))
           (df-eblk-fn     (.@ jl dflash-entropy-blocked))
           (df-sample-tap! (.@ jl dflash-sample-tap-hamming-dist!))
           (df-veto!       (.@ jl dflash-veto-periodic-loop!))
           (pb-set-esc!    (.@ jl pb-set-escape-directive!))
           (pb-set-sb!     (.@ jl pb-set-soft-ban-toks!))
           (pb-set-pc!     (.@ jl pb-set-post-close-ban-toks!))
           (pb-set-er!     (.@ jl pb-set-in-think-eos-redirect!))
           (bf-enter!      (.@ bf enter-wave!))
           (bf-leave!      (.@ bf leave-wave!))
           (bf-rec-tel!    (.@ bf record-telemetry!))
           (yield!         thread-yield!)
           (t0             (%now-ms))
           (acc            (make-s32vector 64 0))
           (has-rec?       (and e.prog (gpu-prog-has-recurrent? e.prog) #t))
           (pos-start      (:- (gpu-prog-pos e.prog) :fixnum))
           (b1-cnt 0) (b1-ms 0.0) (eb-cnt 0) (eb-ms 0.0) (sp-cnt 0) (sp-ms 0.0) (sp-regs '())
           (s1-push-ms 0.0)
           (in-think?      e.init-in-think?)
           (force-close-armed? #f)
           (eos-barrier-cleared? #f)
           (produced-toks  0)
           (committed-toks 0)
           (final-waves    0)
           (final-dp       0)
           (final-da       0)
           (tap-d-box      (box -1))
           (proxy-disp     (and e.stab e.stab-disp
                                (%make-stage2-proxy-dispatch e.stab-disp gov-mb tap-d-box e.df-ok?)))
           (stage2-th      #f)
           (stage3-th      #f))

      ;; Drain Stage 3 -> Stage 1 advisory AST token observations on Stage 1 (sole owner of `ast-d`).
      (def (drain-ast-obs!)
        (let lp ()
          (let ((pair (spsc-ring-try-pop! ast-obs-ring)))
            (when pair
              ((e.ast-obs!) e.ast-d (car pair) (cdr pair))
              (lp)))))

      ;; Apply Stage 2 -> Stage 1 governance directives strictly on Stage 1 (sole owner of `ws`, `prog`, `df`).
      (def (apply-governance-directive! dir)
        (let ((k (governance-directive-kind dir)))
          (cond
            ((eq? k 'escape)
             (unless force-close-armed?
               (pb-set-esc! e.ws
                            (governance-directive-ban-toks dir)
                            (governance-directive-ttl dir)
                            (governance-directive-force-tok dir)
                            (governance-directive-delta dir))))
            ((eq? k 'soft-ban)
             (unless force-close-armed?
               (pb-set-sb! e.ws
                           (governance-directive-ban-toks dir)
                           (governance-directive-delta dir))))
            ((eq? k 'veto-rollback)
             ;; Forward-causal async governance (`ForwardCausalPipelineAndPrewarmPrefillLaw.lean`):
             ;; never rewind `gpu-prog-pos` asynchronously behind Stage 1's committed wave;
             ;; arm DFlash cooldown strictly at the current committed position with zero rewind.
             (let ((cur-p (:- (gpu-prog-pos e.prog) :fixnum)))
               (when (and e.df-ok? (governance-directive-veto-dflash? dir))
                 (df-veto! e.df cur-p #f))))
            ((eq? k 'force-close-think)
             ;; GPU-grounded think-phase exit: force `e.close-think-tok` on the very next GPU wave
             ;; via `pb-set-esc!` rather than mutating `in-think?` and arming `pc-bans` before the
             ;; GPU ever processes the close-think token into KV/DFlash state. Stage 1's `scan-ctrl`
             ;; performs the atomic phase exit on the exact wave that commits `e.close-think-tok`.
             (when (and in-think? (not force-close-armed?) (fx>= e.close-think-tok 0))
               (set! force-close-armed? #t)
               (pb-set-esc! e.ws '() 1 e.close-think-tok 14.0))))))

      ;; Drain Stage 3 -> Stage 2 decoded UTF-8 pieces strictly on Stage 2 (sole owner of `cgov`
      ;; and `bt-sess`, zero duplicate BPE decoding, zero per-token `with-catch` allocation!).
      (def (drain-piece-obs! bt-sess)
        (let lp ()
          (let ((pc (spsc-ring-try-pop! piece-obs-ring)))
            (when pc
              (beyond-transformer-observe-piece! bt-sess pc)
              (when (and e.cgov e.cac-obs-piece!)
                (e.cac-obs-piece! e.cgov pc))
              (lp)))))

      ;; Stage 2 Actor: Stability, CjkLoopObserver, ReasoningCausalAntiCollapse, & BeyondTransformer.
      (def (run-stage2!)
        (let ((bt-sess (create-beyond-transformer-session
                         e.init-in-think? (not e.init-in-think?)
                         policy: (or e.bt-policy default-beyond-transformer-policy)))
              (esc-used 0)
              (fc? #f)
              (fc-dispatched? #f)
              (stab-stopped? #f)
              (s2-ms 0.0))
          (dynamic-wind
            (lambda () (void))
            (lambda ()
              (with-catch
                (lambda (ex)
                  (atomic-box-set! s2-err-box ex (memory-order release))
                  (governance-mailbox-arm-stop! gov-mb)
                  (void))
                (lambda ()
                  (let lp ()
                    (let ((pkt (spsc-ring-pop-blocking! ring-12 yield!)))
                      (unless (eq? pkt +spsc-eof+)
                        (if stab-stopped?
                          ;; Stop-fence theorem (`ThreeStageActorWavePipelineLaw.lean`):
                          ;; drain remaining in-flight waves without approving them!
                          (lp)
                          (let* ((ts0   (%now-ms))
                                 (toks  (wave-stage-packet-toks pkt))
                                 (n-acc (wave-stage-packet-n-acc pkt))
                                 (em-b  (wave-stage-packet-emitted-base pkt))
                                 (w-idx (wave-stage-packet-wave-idx pkt))
                                 (ithk? (wave-stage-packet-in-think? pkt))
                                 (pex?  (wave-stage-packet-phase-exited? pkt))
                                 (exh?  (wave-stage-packet-info-exhausted? pkt))
                                 (smm   (wave-stage-packet-sil-min-margin pkt))
                                 (kvp   (wave-stage-packet-cur-kv-pos pkt))
                                 (hrec? (wave-stage-packet-has-recurrent? pkt)))
                            (drain-piece-obs! bt-sess)
                            (when pex?
                              (set! fc-dispatched? #f)
                              (beyond-transformer-session-exit-think! bt-sess)
                              (when (and e.cobs e.stab-disp)
                                ((turn-stability-dispatch-cjk-reset! e.stab-disp) e.cobs))
                              (when (and e.cgov e.cac-on-exit!)
                                (e.cac-on-exit! e.cgov)))
                            (set-box! tap-d-box (wave-stage-packet-tap-d pkt))
                            (let-values (((cap-n stop? next-esc next-fc)
                                          (if (and e.stab proxy-disp)
                                            (full-rt-step-decode-wave-stability!
                                              #f #f #f #f e.stab e.cobs e.hring e.cgov
                                              proxy-disp
                                              toks n-acc em-b w-idx
                                              ithk? e.close-think-tok e.eos-ids
                                              esc-used fc?
                                              (lambda () exh?)
                                              pre-sil-mm: smm
                                              pre-sil-h: (if (and (logit-entropy-sensor? e.sens)
                                                                  (fx> (logit-entropy-sensor-fresh-polls e.sens) 0))
                                                           (logit-entropy-sensor-last-wave-spine-h e.sens)
                                                           #f)
                                              pre-kv-pos: kvp
                                              pre-has-recur?: hrec?
                                              bt-sess: bt-sess
                                              exact-lossless?: (and e.exact-lossless? #t)
                                              allow-retroactive-truncate?: #f
                                              on-prog-rollback!:
                                              (lambda (_drop _exc-p df-v?)
                                                (governance-mailbox-publish!
                                                  gov-mb
                                                  (make-governance-directive
                                                    'veto-rollback '() 0 -1 0.0 0 -1 df-v?)
                                                  #f)))
                                            (values n-acc #f esc-used fc?))))
                              (set! esc-used next-esc)
                              (set! fc? next-fc)
                              (when e.cgov
                                (do ((i 0 (fx+ i 1)))
                                    ((fx>= i cap-n))
                                  (e.cac-obs-tok! e.cgov (##s32vector-ref toks i))))
                              (let* ((force-close?
                                       (and stop? ithk? (not fc-dispatched?)
                                            (fx>= e.close-think-tok 0)
                                            (fx< (fx+ em-b cap-n 2) e.max-tokens)))
                                     (hard-stop?
                                       (and stop? (not force-close?)
                                            (not (and ithk? fc-dispatched?)))))
                                (when force-close?
                                  (set! fc-dispatched? #t)
                                  (beyond-transformer-session-exit-think! bt-sess)
                                  (when (and e.cobs e.stab-disp)
                                    ((turn-stability-dispatch-cjk-reset! e.stab-disp) e.cobs))
                                  (when (and e.cgov e.cac-on-exit!)
                                    (e.cac-on-exit! e.cgov))
                                  (governance-mailbox-publish!
                                    gov-mb
                                    (make-governance-directive 'force-close-think '() 0 e.close-think-tok 0.0 0 -1 #f)
                                    #f))
                                (when hard-stop?
                                  (set! stab-stopped? #t)
                                  (atomic-fxbox-set! s2-stopped-box 1 (memory-order release))
                                  (governance-mailbox-arm-stop! gov-mb))
                                (when (and e.stab e.ds-adv-egress!)
                                  (e.ds-adv-egress! e.stab (fx+ em-b cap-n)))
                                (spsc-ring-push-spin!
                                  ring-23
                                  (make-egress-stage-packet
                                    w-idx toks cap-n ithk? hard-stop?
                                    #f -1)
                                  yield! #f #f)
                                (set! s2-ms (fl+ s2-ms (flmax 0.0 (fl- (%now-ms) ts0))))
                                (lp)))))))))))
            (lambda ()
              (worker-set-live-beyond-transformer-stats! (beyond-transformer-session-stats bt-sess))
              (atomic-box-set! s2-ms-box s2-ms (memory-order release))
              (spsc-ring-close! ring-23)))))

      ;; Stage 3 Actor: Async UTF-8 Decode, SSE/RPC Framing, & TCP Flush.
      (def (run-stage3!)
        (let ((ans-em 0)
              (ans-nonws 0)
              (aborted? #f)
              (s3-ms 0.0))
          (with-catch
            (lambda (ex)
              (atomic-box-set! s3-err-box ex (memory-order release))
              (atomic-fxbox-set! egress-abort 1 (memory-order release))
              (void))
            (lambda ()
              (let lp ()
                (let ((epkt (spsc-ring-pop-blocking! ring-23 yield!)))
                  (if (eq? epkt +spsc-eof+)
                    (begin
                      (e.flush-wave!)
                      (atomic-box-set! s3-ms-box s3-ms (memory-order release)))
                    (if aborted?
                      (lp)
                      (let* ((te0   (%now-ms))
                             (toks  (egress-stage-packet-toks epkt))
                             (cap-n (egress-stage-packet-cap-n epkt))
                             (ep-th (egress-stage-packet-in-think? epkt)))
                        (let scan ((i 0 :- :fixnum) (in-th? ep-th))
                          (when (fx< i cap-n)
                            (if (or (e.broken-fn) (e.stop-check-fn))
                              (begin
                                (set! aborted? #t)
                                (atomic-fxbox-set! egress-abort 1 (memory-order release)))
                              (let* ((tk    (##s32vector-ref toks i))
                                     (nxt-t (if (and (fx>= e.close-think-tok 0) (fx= tk e.close-think-tok))
                                              #f
                                              in-th?))
                                     (em-pc (e.emit-token! tk))
                                     (pc    (if (string? em-pc) em-pc "")))
                                (atomic-fxbox-fetch-add! actual-em-box 1 (memory-order release))
                                (when (fx> (string-length pc) 0)
                                  (spsc-ring-try-push! ast-obs-ring (cons tk pc))
                                  (spsc-ring-try-push! piece-obs-ring pc))
                                (when (and (not nxt-t) (fx> (string-length pc) 0))
                                  (let ((ac (unbox e.ans-chars-box)))
                                    (when (fx< ac 4096)
                                      (display pc e.ans-out)
                                      (set-box! e.ans-chars-box (fx+ ac (string-length pc))))))
                                (when (and (not nxt-t)
                                           (or (fx< e.close-think-tok 0) (not (fx= tk e.close-think-tok))))
                                  (set! ans-em (fx+ ans-em 1))
                                  (when (%str-has-nonws? pc)
                                    (set! ans-nonws (fx+ ans-nonws 1))
                                    (when (fx= ans-nonws 8)
                                      (atomic-fxbox-set! clear-eos-box 1 (memory-order release)))))
                                (scan (fx+ i 1) nxt-t)))))
                        (when (and (not aborted?) (egress-stage-packet-close-think-append? epkt))
                          (e.emit-token! (egress-stage-packet-close-think-tok epkt))
                          (atomic-fxbox-fetch-add! actual-em-box 1 (memory-order release)))
                        (e.flush-wave!)
                        (set! s3-ms (fl+ s3-ms (flmax 0.0 (fl- (%now-ms) te0))))
                        (lp))))))))))

      ;; Launch Stage 2 & Stage 3 under unwind-safe `dynamic-wind`.
      (dynamic-wind
        (lambda ()
          (when (entropy-certificate-bridge? e.cb)
            (entropy-certificate-bridge-set-async-deferred! e.cb #t))
          (set! stage2-th (spawn run-stage2!))
          (set! stage3-th (spawn run-stage3!)))
        (lambda ()
          ;; Stage 1 Main Loop (GPU Feeder).
          (let lp ((cur e.first-in-tok :- :fixnum)
                   (emitted 0 :- :fixnum)
                   (waves 0 :- :fixnum)
                   (d-prop 0 :- :fixnum)
                   (d-acc 0 :- :fixnum))
            ;; 1. Drain wait-free S3->S1 AST obs, S2->S1 governance directives, and
            ;;    deferred certificate span/reset transitions strictly BEFORE `step!` (< 5 us).
            (drain-ast-obs!)
            (governance-mailbox-drain! gov-mb apply-governance-directive!)
            (when (entropy-certificate-bridge? e.cb)
              (entropy-certificate-bridge-drain-deferred! e.cb))
            (when (and (not eos-barrier-cleared?)
                       (not (fx= (atomic-fxbox-ref clear-eos-box (memory-order acquire)) 0)))
              (set! eos-barrier-cleared? #t)
              (pb-set-pc! e.ws e.pc-bans))
            (let* ((pos  (:- (gpu-prog-pos e.prog) :fixnum))
                   (mseq (:- (gpu-prog-max-seq e.prog) :fixnum)))
              (if (or (fx>= emitted e.max-tokens)
                      (fx>= (fx+ pos 1) mseq)
                      (e.broken-fn)
                      (e.stop-check-fn)
                      (governance-mailbox-stop-requested? gov-mb)
                      (not (fx= (atomic-fxbox-ref egress-abort (memory-order acquire)) 0))
                      (not (exec-residency-current-decode-wave-admit?)))
                (begin
                  (set! final-waves waves)
                  (set! final-dp d-prop)
                  (set! final-da d-acc))
                (let ((rem (fxmax 1 (fxmin 32 (fx- e.max-tokens emitted)))))
                  (when e.bslv (bf-enter! e.bslv))
                  (let ((tw0 (%now-ms))
                        (eb0 (if e.df-ok? (df-eblk-fn e.df) 0)))
                    (set-box! e.wave-entropy-polled-box #f)
                    (let-values (((n-acc nanf _reg) (step! e.ws cur acc rem)))
                      (let ((tw1 (%now-ms))
                            (eb1 (if e.df-ok? (df-eblk-fn e.df) 0)))
                        (let ((dms (flmax 0.0 (fl- tw1 tw0))))
                          (cond
                            ((and (eq? _reg 'direct-b1) (fx> eb1 eb0))
                             (set! eb-cnt (fx+ eb-cnt 1)) (set! eb-ms (fl+ eb-ms dms)))
                            ((eq? _reg 'direct-b1)
                             (set! b1-cnt (fx+ b1-cnt 1)) (set! b1-ms (fl+ b1-ms dms)))
                            (else
                             (set! sp-cnt (fx+ sp-cnt 1)) (set! sp-ms (fl+ sp-ms dms))
                             (when (fx<= sp-cnt 6) (set! sp-regs (cons _reg sp-regs))))))
                        (when e.bslv
                          (let ((w-us (fxmax 1 (inexact->exact (round (fl* (flmax 0.001 (fl- tw1 tw0)) 1000.0))))))
                            (bf-leave! e.bslv)
                            (bf-rec-tel! e.bslv 0 0 0 (fxmax 0 n-acc) w-us 0 (fx* (fxmax 0 n-acc) 1000) 64)
                            (when (fx= (fxand waves 15) 0)
                              (e.refresh-bpat-plan! e.prog e.bslv (fxmax 1 n-acc) e.uma-geom))))
                        (if (or (fx<= n-acc 0) (fx> nanf 0))
                          (begin
                            (set! final-waves waves)
                            (set! final-dp d-prop)
                            (set! final-da d-acc))
                          (let ((tp-push0 (%now-ms))
                                (wave-in-think? in-think?))
                            (set! committed-toks (fx+ committed-toks n-acc))
                            ;; Fallback post-wave entropy poll strictly on Stage 1 (sole owner of `sens`/`cb`).
                            (when (e.postwave-poll-req? (unbox e.wave-entropy-polled-box))
                              (e.poll-silicon-entropy! (e.poll-rows-fn n-acc n-acc)))
                            ;; Scan `acc[0..n-acc-1]` ONLY for structural `<eos>` / close-think boundaries (< 1 us).
                            (let scan-ctrl ((i 0 :- :fixnum)
                                            (phase-exited? #f)
                                            (hit-eos? #f)
                                            (eff-n n-acc :- :fixnum)
                                            (extra-tok -1 :- :fixnum))
                              (if (fx>= i n-acc)
                                (let* ((tot-n  (if (fx>= extra-tok 0) (fx+ eff-n 1) eff-n))
                                       (next-dp (fx+ d-prop (fxmax 0 (fx- n-acc 1))))
                                       (next-da (fx+ d-acc (fxmax 0 (fx- eff-n 1)))))
                                  (when (fx> tot-n 0)
                                    (let* ((per-hint? (governance-mailbox-periodic-alert? gov-mb))
                                           (tap-d (if (and e.stab e.df-ok?)
                                                    (df-sample-tap! e.df per-hint? wave-idx: waves)
                                                    -1))
                                           (exh?  (if e.stab (and (e.info-exhausted-fn) #t) #f))
                                           (smm   (if (and (logit-entropy-sensor? e.sens)
                                                           (fx> (logit-entropy-sensor-fresh-polls e.sens) 0))
                                                    (logit-entropy-sensor-last-wave-min-margin e.sens)
                                                    -1.0))
                                           (kvp   (:- (gpu-prog-pos e.prog) :fixnum))
                                           (toks-cp (%copy-s32-prefix acc eff-n extra-tok))
                                           (pkt   (make-wave-stage-packet
                                                    waves toks-cp tot-n emitted
                                                    wave-in-think? phase-exited?
                                                    tap-d exh? smm kvp has-rec?)))
                                      (when (spsc-ring-push-spin!
                                              ring-12 pkt yield!
                                              (lambda ()
                                                (or (e.broken-fn)
                                                    (e.stop-check-fn)
                                                    (governance-mailbox-stop-requested? gov-mb)))
                                              #f)
                                        (set! produced-toks (fx+ produced-toks tot-n)))
                                      (set! s1-push-ms (fl+ s1-push-ms (flmax 0.0 (fl- (%now-ms) tp-push0))))
                                      (if (or hit-eos?
                                              (governance-mailbox-stop-requested? gov-mb)
                                              (not (fx= (atomic-fxbox-ref egress-abort (memory-order acquire)) 0)))
                                        (begin
                                          (set! final-waves (fx+ waves 1))
                                          (set! final-dp next-dp)
                                          (set! final-da next-da))
                                        (lp (##s32vector-ref toks-cp (fx- tot-n 1))
                                            (fx+ emitted tot-n)
                                            (fx+ waves 1)
                                            next-dp
                                            next-da))))
                                  (when (fx<= tot-n 0)
                                    (set! s1-push-ms (fl+ s1-push-ms (flmax 0.0 (fl- (%now-ms) tp-push0))))
                                    (set! final-waves (fx+ waves 1))
                                    (set! final-dp next-dp)
                                    (set! final-da next-da)))
                                (let ((tk (##s32vector-ref acc i)))
                                  (cond
                                    ((and in-think? (fx>= e.close-think-tok 0) (fx= tk e.close-think-tok))
                                     (set! in-think? #f)
                                     (set! force-close-armed? #f)
                                     (when (procedure? e.on-think-close!)
                                       (e.on-think-close!))
                                     (when (entropy-certificate-bridge? e.cb)
                                       (entropy-certificate-bridge-drain-deferred! e.cb))
                                     (pb-set-er! e.ws -1)
                                     (let ((eff-pc (if (pair? e.eos-ids) (append e.pc-bans e.eos-ids) e.pc-bans)))
                                       (when (pair? eff-pc)
                                         (pb-set-pc! e.ws eff-pc)))
                                     (scan-ctrl (fx+ i 1) #t #f eff-n extra-tok))
                                    ((memv tk e.eos-ids)
                                     (if (and in-think? (fx>= e.close-think-tok 0)
                                              (fx< (fx+ emitted i 2) e.max-tokens))
                                       (begin
                                         (set! in-think? #f)
                                         (when (procedure? e.on-think-close!)
                                           (e.on-think-close!))
                                         (when (entropy-certificate-bridge? e.cb)
                                           (entropy-certificate-bridge-drain-deferred! e.cb))
                                         (pb-set-er! e.ws -1)
                                         (let ((eff-pc (if (pair? e.eos-ids) (append e.pc-bans e.eos-ids) e.pc-bans)))
                                           (when (pair? eff-pc)
                                             (pb-set-pc! e.ws eff-pc)))
                                         (scan-ctrl n-acc #t #f i e.close-think-tok))
                                       (scan-ctrl n-acc phase-exited? #t i -1)))
                                    (else
                                     (scan-ctrl (fx+ i 1) phase-exited? #f eff-n extra-tok))))))))))))))))
        ;; Guaranteed unwind-safe teardown in exact Lean/Quint drain order:
        ;; close ring-12 -> join Stage 2 (closes ring-23) -> join Stage 3 -> restore bridge!
        (lambda ()
          (spsc-ring-close! ring-12)
          (when stage2-th
            (with-catch (lambda (_) (void)) (lambda () (thread-join! stage2-th))))
          (when stage3-th
            (with-catch (lambda (_) (void)) (lambda () (thread-join! stage3-th))))
          (when (entropy-certificate-bridge? e.cb)
            (entropy-certificate-bridge-set-async-deferred! e.cb #f))))

      ;; Post-join single-threaded turn finalization (Stage 2 & Stage 3 are 100% finished).
      (let* ((actual-em (atomic-fxbox-ref actual-em-box (memory-order acquire)))
             (s2-stop?  (not (fx= (atomic-fxbox-ref s2-stopped-box (memory-order acquire)) 0)))
             (s2-ms     (:- (atomic-box-ref s2-ms-box (memory-order acquire)) :flonum))
             (s3-ms     (:- (atomic-box-ref s3-ms-box (memory-order acquire)) :flonum))
             (tot-ms    (flmax 0.01 (fl- (%now-ms) t0)))
             (poll-ms   (:- (unbox e.poll-ms-box) :flonum)))
        ;; Keep BOTH non-recurrent KV position AND DFlash context strictly aligned with emitted
        ;; tokens if Stage 2 armed a stop-fence OR the external stop-check hook halted Stage 1
        ;; while 1+ in-flight waves were already committed to GPU.
        (let* ((hook-stop? (and (e.stop-check-fn) #t))
               (rpos (pipeline-overshoot-rollback-pos
                       (or s2-stop? hook-stop?) has-rec?
                       (fxmax produced-toks committed-toks) actual-em
                       pos-start (:- (gpu-prog-pos e.prog) :fixnum))))
          (when (fx>= rpos 0)
            (gpu-prog-set-pos! e.prog rpos)
            (when e.df-ok?
              ((.@ jl dflash-rollback-ctx!) e.df rpos))))
        (fls! e.ws)
        (when ((.@ jl trace-jit?) e.tjb-opt)
          ((.@ jl trace-jit-flush-tail!) e.tjb-opt))
        (when (and e.cgov e.cac-stats-fn e.publish-causal-stats!)
          (e.publish-causal-stats! (e.cac-stats-fn e.cgov)))
        (when (and e.bslv (fx> final-waves 0) e.publish-bpat-stats!)
          (e.publish-bpat-stats! ((.@ bf stats) e.bslv)))
        (e.finish-kv-observe!)
        ;; Emit enriched `[decode-timing]` showing exact Stage 1 inline overhead vs overlapped S2/S3 work.
        (let* ((ep  (current-error-port))
               (dfs (and e.df-ok? ((.@ jl dflash-stats) e.df)))
               (dfg (lambda (k d) (let ((p (and (list? dfs) (assq k dfs)))) (if p (cdr p) d)))))
          (display
            (string-append
              "[decode-timing] em=" (number->string actual-em)
              " waves=" (number->string final-waves)
              " tot=" (number->string (inexact->exact (round tot-ms))) "ms"
              " b1=" (number->string b1-cnt) "/" (number->string (inexact->exact (round b1-ms))) "ms"
              " eblk=" (number->string eb-cnt) "/" (number->string (inexact->exact (round eb-ms))) "ms"
              " spec=" (number->string sp-cnt) "/" (number->string (inexact->exact (round sp-ms))) "ms"
              (if (pair? sp-regs)
                (string-append " sp_regs="
                               (let lp-r ((xs (reverse sp-regs)) (out ""))
                                 (if (null? xs) out
                                   (lp-r (cdr xs)
                                         (string-append out (if (fx> (string-length out) 0) "," "")
                                                        (symbol->string (car xs)))))))
                "")
              " pipe=3stage"
              " s1_push=" (number->string (inexact->exact (round s1-push-ms))) "ms"
              " stab=" (number->string (inexact->exact (round s2-ms))) "ms"
              " emit=" (number->string (inexact->exact (round s3-ms))) "ms"
              " poll=" (number->string (inexact->exact (round poll-ms))) "ms"
              (if (list? dfs)
                (string-append
                  " df_roi_skip=" (number->string (dfg 'roi-skips 0))
                  " df_pf=" (number->string (dfg 'prefetch-hits 0)) "/" (number->string (dfg 'prefetch-discards 0))
                  " df_cal=" (number->string (dfg 'diff-cal-q16 0)))
                "")
              "\n")
            ep)
          (force-output ep))
        (vector actual-em final-waves final-dp final-da tot-ms)))))
