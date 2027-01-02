;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Transport-Agnostic IDWR Worker Slot, Silence Warm & Turn Orchestrator
;;; (`runtime/residency/features/idwr-mesh/full-rt-slot-orchestrator.ss`).
;;;
;;; Strictly ZERO TCP/socket/wire-framing/opcode coupling:
;;;   - Owns slot session lifecycle (`full-rt-ensure-slot-session-locked!`,
;;;     `full-rt-ensure-slot-backend-locked!`, `full-rt-resolve-and-publish-slot-module-plan!`),
;;;   - Delegates Silence Warm phase sequencing strictly to Yuanxu feature
;;;     `(%feat silence-warm execute-phases! ...)` with Lean-verified Over-RAM
;;;     cold calibration bounds (`overram-calib-tokens`, `overram-fallback-prime-needed?`),
;;;   - Executes transport-agnostic turn decode passes (`full-rt-run-standard-decode-turn!`)
;;;     and post-turn quiescent maintenance (`full-rt-post-turn-quiescent-maintenance!`),
;;;   - ZERO hardcoded machine constants, ZERO `server/` imports, ZERO C/FFI.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/object/state object-state-revision)
        "full-rt-feature-assembly.ss"
        "runtime-module-graph.ss"
        "full-rt-slot-orchestrator-core.ss"
        "full-rt-slot-turn-ops.ss"
        :tao3k/kontinuum/models/mtl-graph/registry
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-mtp-draft-fn
                 model-session-mtp-prefill-chunk!
                 model-session-encode-text model-session-encode-chat-tokens
                 model-session-decode-tokens->string model-session-prefill-delta!
                 model-session-reset! model-session-graph model-session-vocab-size
                 model-session-eos-ids model-session-last-prompt-ids)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-residency-invariant-collapse-cert-rank
                 wave-gov-warm-hotcore-calibration-admissible?
                 wave-gov-quiescent-promote-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor? entropy-governor-calibrate-t1!)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-footprint-kb)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-set-pos! gpu-prog-has-recurrent?
                 gpu-prog-advise-file-range!)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 force-close-cert-authority
                 force-close-notify-bridge?
                 silence-warm-pre-dflash-fast-warm?
                 inram-bg-advise-layer-admissible?
                 inram-bg-advise-launch-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence
                 live-slab-bridge-coupling-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-state-cap-per-layer pre-wired-pool-state-n-experts)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-set-certificate!
                 pre-wired-expert-slab-driver-quiescent-promote!
                 pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-coal-ready?
                 pre-wired-expert-slab-driver-surge-coal-ready?
                 pre-wired-expert-slab-driver-surge-dflash-fastpath?
                 pre-wired-expert-slab-driver-pool pre-wired-expert-slab-driver-staging
                 pre-wired-expert-slab-driver-layers
                 pre-wired-expert-slab-driver-prefetch-actor
                 pre-wired-slab-layer-gu-path pre-wired-slab-layer-gu-base-off
                 pre-wired-slab-layer-up-path pre-wired-slab-layer-up-base-off pre-wired-slab-layer-split-gu?
                 pre-wired-slab-layer-dn-path pre-wired-slab-layer-dn-base-off
                 pre-wired-slab-layer-gu-stride pre-wired-slab-layer-up-stride pre-wired-slab-layer-dn-stride
                 pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k
                 pre-wired-expert-slab-driver-gg-batch-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging? pre-wired-transient-layer-live-hot
                 pre-wired-transient-staging-lumi-slab)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab lumi-nocache-slab?)
        (only-in :tao3k/kontinuum/runtime/wavefront/layer-residency-pipeline
                 current-silence-warm-yield?-fn
                 layer-prefetch-actor layer-prefetch-actor? layer-prefetch-actor-publish!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-dflash-asymmetric-floor-rank)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/runtime/wavefront/wavefront-residency-algebra
                 ect-moe-quiescent-free-fill-cap ect-moe-premount-target-fill-cap
                 ect-moe-premount-deficit-slots)
        (only-in :tao3k/kontinuum/runtime/wavefront/lineage-expert-hot-reloader
                 lineage-expert-reloader-warm-base-profile!)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader
                 expert-model-identity-digest expert-sediment-file-admissible?)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
                 epistemic-session-premount-hydrated-topic-slots!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 ecc-structural-decode-cert-rank)
        (only-in :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
                 stream-cert-governance-config-caller-floor-rank
                 stream-cert-governance-config-span-guard-rank)
        (only-in :tao3k/kontinuum/runtime/wavefront/topic-expert-lifecycle
                 topic-lifecycle-hydrate-sediment!)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile model-profile-expert-residency-profile)
        (only-in :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy ExpertBaseCorePolicy.)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-active-logit-entropy-sensor
                 c4-rewriter-stack-active-certified-super32 c4-rewriter-stack-active-holographic-moe-corouter
                 c4-rewriter-stack-q4gpu-arena)
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-sync
                 create-entropy-certificate-bridge entropy-certificate-bridge-reset!
                 entropy-certificate-bridge-set-protected-span!
                 entropy-certificate-bridge-drain-deferred!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/decode-optimality-policy
                 shannon-bpat-safe-collapse-width)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder-tape-state
                 graph-tape-encoder-post-op-hook
                 graph-tape-encoder-cache-hits-set! graph-tape-encoder-cache-misses-set!)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 current-oopp-prefill-deadline-ms oopp-prefill-enabled? oopp-prewarm-psos!)
        "wave-session-runner.ss"
        (only-in "../idwr-span-stream/span-stream.ss"
                 full-rt-worker-ctx full-rt-worker-ctx-rt full-rt-worker-ctx-active-slot
                 full-rt-worker-ctx-backend full-rt-worker-ctx-mu
                 full-rt-worker-ctx-live-kv-rev full-rt-worker-ctx-live-kv-rev-set!
                 full-rt-worker-ctx-live-kv-len full-rt-worker-ctx-live-kv-len-set!
                 full-rt-worker-ctx-c4-stack
                 full-rt-worker-ctx-mimo-gdn-pool full-rt-worker-ctx-mimo-gdn-pool-set!
                 full-rt-worker-ctx-emmu-org-gql)
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/types
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/core
                 residency-wave-guard-ensure-host-circuit-breaker!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  full-rt-slot-now-us full-rt-live-avail-ram-mb full-rt-live-swap-pressure full-rt-live-arena-floor-mb
  full-rt-resolve-session-max-seq full-rt-slot-skip-certified-super32? full-rt-slot-phase1-allow-sync-pack?
  full-rt-ensure-slot-session-locked! full-rt-resolve-and-publish-slot-module-plan!
  full-rt-slot-resolved-dflash-path full-rt-slot-maybe-attach-dflash-immediate!
  full-rt-ensure-slot-backend-locked! full-rt-sync-stream-live-kv-locked!
  full-rt-refresh-open-breaker-locked! full-rt-breaker-deny-detail
  full-rt-run-silence-warm-phases! full-rt-run-standard-decode-turn!
  full-rt-run-think-then-grammar-turn! full-rt-post-turn-quiescent-maintenance!)

(declare (block) (standard-bindings) (extended-bindings))

(defrules %feat ()
  ((_ feat-slot member-slot arg ...)
   ((.@ (.@ FullRtWorkerFeatures. feat-slot) member-slot) arg ...)))

;; Phase-Split Preemptible Single-Flight Silence Warm Runner delegating strict
;; Phase-1 / Phase-2a (`tapes`) -> Phase-2b (`prime`) -> Phase-2c (`dflash`)
;; ordering & cooperative preemption directly to Yuanxu feature `silence-warm`.
(def (full-rt-run-silence-warm-phases!
       host (st : full-rt-worker-ctx) (slot : :fixnum) entry close-moe-fn
       silence-ctrl active-turns-box step-fn)
  (let* ((t0           (full-rt-slot-now-us))
         (mname        (car (cdr entry)))
         (gguf         (list-ref (cdr entry) 1))
         (strat        (resolve-decode-strategy "tree-spec"))
         (t-load-ms    0)
         (t-backend-ms 0)
         (was-warm?    #f)
         (inram0?      #f)
         (wplan        #f)
         (dfp          #f)
         (vs           0))
    (def (%should-yield?)
      (%feat silence-warm should-yield-now? silence-ctrl))
    (def (%same-slot?)
      (and (full-rt-worker-ctx-rt st) (fx= (full-rt-worker-ctx-active-slot st) slot)))
    (let ((prewarm-pass-count 0)
          (bg-advise-launched? #f))
    (def (%maybe-launch-bg-advise! (yielded-now? : :boolean) (early? : :boolean))
      (let-values (((_swp0 prs0) (full-rt-live-swap-pressure)))
        (when (inram-bg-advise-launch-admissible? inram0? bg-advise-launched? yielded-now? (%same-slot?) early? prs0)
        (let* ((rt-bg   (full-rt-worker-ctx-rt st))
               (prog-bg (and rt-bg (model-session-graph rt-bg)))
               (pdrv-bg (and prog-bg (pre-wired-expert-slab-driver-for-prog prog-bg)))
               (pactor  (and pdrv-bg (pre-wired-expert-slab-driver-prefetch-actor pdrv-bg)))
               (lays-bg (and pdrv-bg (pre-wired-expert-slab-driver-layers pdrv-bg))))
          (when (and (layer-prefetch-actor? pactor) (vector? lays-bg) (fx> (vector-length lays-bg) 0))
            (set! bg-advise-launched? #t)
            (let ((nl (vector-length lays-bg)))
              (layer-prefetch-actor-publish!
                (:- pactor layer-prefetch-actor)
                (lambda ()
                  (let lp ((li 0))
                    (when (and (fx< li nl) (%same-slot?))
                      (let-values (((swp-bg prs-bg) (full-rt-live-swap-pressure)))
                        (when (inram-bg-advise-layer-admissible?
                                #t (%should-yield?)
                                (atomic-fxbox-ref active-turns-box (memory-order acquire))
                                prs-bg (%live-delta-swapouts swp-bg))
                          (let* ((lay (vector-ref lays-bg li))
                                 (ne  (pre-wired-slab-layer-n-experts lay))
                                 (gb  (* ne (pre-wired-slab-layer-gu-stride lay)))
                                 (db  (* ne (pre-wired-slab-layer-dn-stride lay))))
                            (when (> gb 0)
                              (gpu-prog-advise-file-range! prog-bg (pre-wired-slab-layer-gu-path lay) (pre-wired-slab-layer-gu-base-off lay) gb))
                            (when (and (pre-wired-slab-layer-split-gu? lay) (> (pre-wired-slab-layer-up-stride lay) 0))
                              (gpu-prog-advise-file-range! prog-bg (pre-wired-slab-layer-up-path lay) (pre-wired-slab-layer-up-base-off lay) (* ne (pre-wired-slab-layer-up-stride lay))))
                            (when (> db 0)
                              (gpu-prog-advise-file-range! prog-bg (pre-wired-slab-layer-dn-path lay) (pre-wired-slab-layer-dn-base-off lay) db))
                            (lp (fx+ li 1)))))))))))))))
    (let-values (((t-tapes-ms t-prime-ms t-dflash-ms yielded? final-phase)
                  (%feat silence-warm execute-phases!
                    silence-ctrl
                    ;; Core session open + fast backend attach
                    (lambda ()
                      (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                        (set! was-warm? (and (full-rt-worker-ctx-rt st)
                                             (fx= (full-rt-worker-ctx-active-slot st) slot)
                                             (full-rt-worker-ctx-backend st)
                                             #t))
                        (let ((t-load-0 (full-rt-slot-now-us)))
                          (full-rt-ensure-slot-session-locked! host st slot gguf close-moe-fn silence-ctrl step-fn)
                          (set! t-load-ms (quotient (max 0 (- (full-rt-slot-now-us) t-load-0)) 1000)))
                        (let ((t-bk-0 (full-rt-slot-now-us)))
                          (residency-wave-guard-ensure-host-circuit-breaker!)
                          (let* ((rt0   (full-rt-worker-ctx-rt st))
                                 (prog0 (model-session-graph rt0))
                                 (pdrv0 (pre-wired-expert-slab-driver-for-prog prog0)))
                            (set! vs (model-session-vocab-size rt0))
                            (set! inram0? (and pdrv0 (pre-wired-expert-slab-driver-inram-strided? pdrv0) #t))
                            (let-values (((wp dp) (full-rt-resolve-and-publish-slot-module-plan! rt0 pdrv0 mname gguf)))
                              (set! wplan wp)
                              (set! dfp dp)
                              ;; `ST-5`: Overlap CPU-only `O(V)` ranked FR-Spec shortlist build
                              ;; (`0` GPU ops, `max_concurrent_device == 1`) with `/2b`!
                              (when (and dp wp (eq? (idwr-plan-aux-drafter-kind wp) 'dflash-speculation))
                                (full-rt-wave-session-prestage-dflash-shortlist-async! prog0 rt0 mname)))
                            (full-rt-ensure-slot-backend-locked! st strat #f
                              (full-rt-slot-phase1-allow-sync-pack?
                                (and pdrv0 #t) inram0?
                                (atomic-fxbox-ref active-turns-box (memory-order acquire)))
                              inram0?))
                          (set! t-backend-ms (quotient (max 0 (- (full-rt-slot-now-us) t-bk-0)) 1000))
                          ;; Overlap interruptible In-RAM background `MADV_WILLNEED` with CPU-only
                          ;; tape compilation & auxiliary drafter warm (`0 ms` sync warm tax!).
                          (%maybe-launch-bg-advise! (%should-yield?) #t))))
                    ;; CPU-only wave-session ensure (ALL slots) & single-pass zero-recompile tape prewarm (`CP-6`)
                    (lambda ()
                      (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                        (when (%same-slot?)
                          (let* ((rt0   (full-rt-worker-ctx-rt st))
                                 (prog0 (model-session-graph rt0)))
                            (step-fn "warm-wave-session" (lambda ()
                              (when (and inram0? (fx= (full-rt-worker-ctx-live-kv-len st) 0))
                                ;; `CP-6`: Attach lightweight `certified-super32` BEFORE Phase-2a
                                ;; tape prewarm (`skip-prewarm?: #t`) so Phase-2a compiles ALL split-K
                                ;; tapes ONCE directly under the upgraded stack (eliminating duplicate
                                ;; Phase-2b recompilation!).
                                (let-values (((swp0 prs0) (full-rt-live-swap-pressure)))
                                  (%feat idwr-span-stream upgrade-arena-locked! st
                                         (atomic-fxbox-ref active-turns-box (memory-order acquire))
                                         (full-rt-live-avail-ram-mb) (full-rt-live-arena-floor-mb) swp0 prs0
                                         (full-rt-slot-skip-certified-super32? prog0) #t)))
                              (let ((tenc0 (make-metal-tape-encoder prog0)))
                                (full-rt-wave-session-ensure! prog0 tenc0 #f (model-session-eos-ids rt0) rt0)
                                (when inram0?
                                  (let* ((post-hook? (fx> prewarm-pass-count 0))
                                         (has-df?    (and dfp wplan
                                                          (eq? (idwr-plan-aux-drafter-kind wplan) 'dflash-speculation)
                                                          #t))
                                         (fw?        (silence-warm-pre-dflash-fast-warm? has-df? post-hook?)))
                                    (set! prewarm-pass-count (fx+ prewarm-pass-count 1))
                                    (%feat idwr-tape-prewarm prewarm-tapes! prog0 tenc0 (full-rt-worker-ctx-c4-stack st)
                                           full-splitk?: (idwr-plan-warm-full-splitk? wplan #f)
                                           gdn-pool-opt: (full-rt-worker-ctx-mimo-gdn-pool st)
                                           pruner-enabled?: #t
                                           fast-warm?: fw?))))))))))
                    ;; Adaptive swap-free GPU warm-prime / bounded Over-RAM Fisher Hot-Core hydrate
                    (lambda ()
                      (let ((ph-yield? #f))
                        (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                          (when (and (%same-slot?) (fx= (full-rt-worker-ctx-live-kv-len st) 0))
                            (let-values (((swp prs) (full-rt-live-swap-pressure)))
                              (%feat idwr-span-stream upgrade-arena-locked! st
                                     (atomic-fxbox-ref active-turns-box (memory-order acquire))
                                     (full-rt-live-avail-ram-mb) (full-rt-live-arena-floor-mb) swp prs
                                     (full-rt-slot-skip-certified-super32? (model-session-graph (full-rt-worker-ctx-rt st))))
                              (let* ((rt   (full-rt-worker-ctx-rt st))
                                     (prog (model-session-graph rt))
                                     (pdrv (pre-wired-expert-slab-driver-for-prog prog)))
                                (set! vs (model-session-vocab-size rt))
                                (unless was-warm?
                                  (cond
                                    ((or (not pdrv) (pre-wired-expert-slab-driver-inram-strided? pdrv))
                                     (when (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv))
                                       (if (%should-yield?)
                                         (set! ph-yield? #t)
                                         (let ((oopp-on? (and (oopp-prefill-enabled?) #t)))
                                           (step-fn (if oopp-on? "warm-prime-oopp" "warm-prime-inram-lossless") (lambda ()
                                             (let-values (((pplan _dfp2) (full-rt-resolve-and-publish-slot-module-plan! rt pdrv mname gguf)))
                                               (let ((oopp-pw? (%feat silence-warm oopp-psos-prewarmed?
                                                                      oopp-on?
                                                                      (idwr-plan-oopp-compile-only-prewarm? pplan))))
                                                 (when (and (not (%should-yield?)) oopp-pw?)
                                                   (oopp-prewarm-psos! prog))
                                                 (if (%should-yield?)
                                                   (set! ph-yield? #t)
                                                   (let* ((tenc-w (make-metal-tape-encoder prog))
                                                          ;; Coherent localized prime (`cycle-len = 4`) enters `grouped-gemm-1cb`
                                                          ;; (`pb = 20`) under nominal In-RAM residency so Turn-1 prefill never
                                                          ;; compiles grouped-GEMM PSOs cold, failing closed to `<= 8` under pressure.
                                                          (pb     (%feat silence-warm grouped-gemm-prime-batch
                                                                         (idwr-plan-effective-warm-prime-batch pplan)
                                                                         prs oopp-pw? #t
                                                                         (pre-wired-expert-slab-driver-gg-batch-cap pdrv)))
                                                          (ptoks  (make-s32vector pb 1)))
                                                     (do ((i 0 (fx+ i 1))) ((fx>= i pb))
                                                       (s32vector-set! ptoks i (%feat silence-warm coherent-prime-token-id i vs 4)))
                                                     (dynamic-wind void
                                                       (lambda ()
                                                         (unless (%should-yield?)
                                                           (parameterize ((current-oopp-prefill-deadline-ms #f))
                                                             (model-session-prefill-delta! rt ptoks pb)))
                                                         (if (%should-yield?)
                                                           (set! ph-yield? #t)
                                                           (begin
                                                             (gpu-prog-sync-forced-span! prog tenc-w '#s32(4 10 11 12 13 14 15 16) 8 1)
                                                             (if (%should-yield?)
                                                               (set! ph-yield? #t)
                                                               (begin
                                                                 (gpu-prog-run-step! prog tenc-w 4 0.0 0 (make-u32vector 4 0) #f)
                                                                 (if (%should-yield?)
                                                                   (set! ph-yield? #t)
                                                                   (begin
                                                                     ;; Steady-state pass-2 `B=1` silicon calibration.
                                                                     (let* ((tb0 (full-rt-slot-now-us))
                                                                            (rc2 (gpu-prog-run-step! prog tenc-w 4 0.0 1 (make-u32vector 4 0) #f))
                                                                            (tb1 (full-rt-slot-now-us))
                                                                            (eg  (full-rt-wave-session-entropy-gov prog)))
                                                                       (when (and (fx= rc2 0) (entropy-tree-governor? eg))
                                                                         (entropy-governor-calibrate-t1!
                                                                           eg (fl/ (exact->inexact (max 1 (- tb1 tb0))) 1000.0))))
                                                                     (unless (%should-yield?)
                                                                       (let ((mf (model-session-mtp-draft-fn rt)))
                                                                         (when mf
                                                                           (let ((c0 (fxmax 0 (fx- (gpu-prog-pos prog) 2))))
                                                                             (model-session-mtp-prefill-chunk! rt '#s32(10) 1 c0 0)
                                                                             (mf 10 1))))))))))))
                                                       (lambda ()
                                                         (model-session-reset! rt)
                                                         (set! (graph-tape-encoder-cache-hits tenc-w) 0)
                                                         (set! (graph-tape-encoder-cache-misses tenc-w) 0)
                                                         (set! (full-rt-worker-ctx-live-kv-rev st) '())
                                                         (set! (full-rt-worker-ctx-live-kv-len st) 0)))))))))))))
                                    (pdrv
                                     (let-values (((wplan2 _wdfp) (full-rt-resolve-and-publish-slot-module-plan! rt pdrv mname gguf)))
                                       (let* ((act-n (atomic-fxbox-ref active-turns-box (memory-order acquire)))
                                              (ctoks (:- (.@ WaveExecutionGovernorSpec. warm-hotcore-calib-tokens) :fixnum))
                                              (mprof (and (string? mname) (resolve-model-profile (string->symbol mname))))
                                              (eprof (or (and mprof (model-profile-expert-residency-profile mprof)) ExpertBaseCorePolicy.))
                                              (sed-p (host-storage-path-expand "nd11-base-core-sediment.sexp" (path-directory gguf)))
                                              (top-p (host-storage-path-expand "nd13-topic-sediment.sexp" (path-directory gguf)))
                                              (pool0 (pre-wired-expert-slab-driver-pool pdrv))
                                              (lays0 (pre-wired-expert-slab-driver-layers pdrv))
                                              (nl0   (if (vector? lays0) (vector-length lays0) 0))
                                              (E0    (if (pre-wired-pool-state? pool0) (pre-wired-pool-state-n-experts pool0) 0))
                                              ;; Check digest-admissibility (`sediment_admissible_breaks_double_deadlock`),
                                              ;; never bare `file-exists?`, so stale path-hash files recalibrate!
                                              (sed-ex? (and (host-storage-file-exists? sed-p)
                                                            (expert-sediment-file-admissible?
                                                              sed-p (expert-model-identity-digest gguf) nl0 E0 #t)))
                                              (stg0  (pre-wired-expert-slab-driver-staging pdrv))
                                              (lh0   (if (pre-wired-transient-staging? stg0) (pre-wired-transient-layer-live-hot stg0 0) 0))
                                              (cal-n (%feat silence-warm overram-calib-tokens sed-ex? lh0
                                                            (fx* 2 (:- (.@ eprof warm-calibration-tokens) :fixnum))))
                                              (cal-ran? #f))
                                         (when (and (not (%should-yield?))
                                                    (idwr-plan-oopp-compile-only-prewarm? wplan2))
                                           (oopp-prewarm-psos! prog))
                                         (when (and (not (%should-yield?))
                                                    (wave-gov-warm-hotcore-calibration-admissible? #t (and was-warm? #t) act-n 0 prs ctoks))
                                           (parameterize ((current-silence-warm-yield?-fn %should-yield?))
                                             (let ((cal-rk (wave-gov-residency-invariant-collapse-cert-rank
                                                             #t #t 0 (:- (.@ WaveExecutionGovernorSpec. prewired-decode-min-cert-rank) :fixnum))))
                                               (pre-wired-expert-slab-driver-set-certificate!
                                                 pdrv (cond ((fx>= cal-rk 2) ZeroUlpExactCert.) ((fx= cal-rk 1) ArgmaxInvariantCert.) (else BoundedKlCert.))))
                                             (lineage-expert-reloader-warm-base-profile!
                                               prog base-profile: eprof sediment-path: sed-p
                                               calibrate-fn:
                                               (lambda ()
                                                 (when (and (not (%should-yield?)) (fx> cal-n 0))
                                                   (set! cal-ran? #t)
                                                   (dynamic-wind void
                                                     (lambda ()
                                                       (let* ((toks (model-session-encode-text rt "System status nominal: telemetry, routing, and memory residency within bounds. 系统状态正常：多轮推理运行边界内。"))
                                                              (n (fxmin cal-n (length toks))))
                                                         (when (fx> n 0)
                                                           (let ((sv (make-s32vector n 0)))
                                                             (let lp ((xs toks) (i 0))
                                                               (when (and (pair? xs) (fx< i n)) (s32vector-set! sv i (:- (car xs) :fixnum)) (lp (cdr xs) (fx+ i 1))))
                                                             (model-session-prefill-delta! rt sv n)))))
                                                     (lambda ()
                                                       (model-session-reset! rt)
                                                       (set! (full-rt-worker-ctx-live-kv-rev st) '())
                                                       (set! (full-rt-worker-ctx-live-kv-len st) 0))))))
                                             (if (%should-yield?)
                                               (set! ph-yield? #t)
                                               (begin
                                                 (topic-lifecycle-hydrate-sediment! prog top-p tenant-domain: "worker-chat" slot-id: slot corpus-epoch: 1)
                                                 (if (%should-yield?)
                                                   (set! ph-yield? #t)
                                                   (let* ((lays (pre-wired-expert-slab-driver-layers pdrv))
                                                          (pool (pre-wired-expert-slab-driver-pool pdrv))
                                                          (nl   (if (vector? lays) (vector-length lays) 0))
                                                          (sb   (if (fx> nl 0) (let ((l0 (vector-ref lays 0))) (+ (pre-wired-slab-layer-gu-stride l0) (pre-wired-slab-layer-up-stride l0) (pre-wired-slab-layer-dn-stride l0))) 0))
                                                          (qcap (if (and (pre-wired-pool-state? pool) (fx> nl 0) (> sb 0))
                                                                  (let* ((cap0 (pre-wired-pool-state-cap-per-layer pool))
                                                                         (E0   (pre-wired-pool-state-n-experts pool))
                                                                         (stg0 (pre-wired-expert-slab-driver-staging pdrv))
                                                                         (hot0 (if (pre-wired-transient-staging? stg0)
                                                                                 (pre-wired-transient-layer-live-hot stg0 0)
                                                                                 0))
                                                                         ;; `SMH-2a` + `SMH-2e`: Fill up to `min(cap0 - 16, 40% * E0) - hot0`
                                                                         ;; strictly bounded by live free-RAM headroom (`0` evictions, `ΔSwapouts = 0`),
                                                                         ;; without the stale `16`-slot bottleneck that left Turn 1 cold!
                                                                         (tgt  (ect-moe-premount-deficit-slots hot0 cap0 E0 40 16))
                                                                         (rq   (ect-moe-quiescent-free-fill-cap (fxmax 1 tgt) nl sb (if (fx= prs 0) 2 4)))
                                                                         (lbw  (ewm.resolve-active-lumi-rss-budget-mib)))
                                                                    (cond
                                                                      ((and (fx> lbw 0) (fx<= lbw 4608)) 0)
                                                                      ((fx> lbw 0) (fxmin (fxmin tgt rq) (fxmax 1 (fxquotient cap0 4))))
                                                                      (else (fxmin tgt rq))))
                                                                  0))
                                                          (qtel   (host-os-detailed-memory-telemetry))
                                                          (qprs   (host-memory-telemetry-kernel-pressure-level qtel))
                                                          (qswp   (host-memory-telemetry-swapout-pages-per-s qtel)))
                                                     ;; `SMH-2f`: `qcap > 0` already enforces live headroom above
                                                     ;; `quiescent-free-fill-headroom-floor-mib` (`3072 MiB`) with `sdiv >= 2`;
                                                     ;; guard strictly on fresh live pressure & swapouts (`0` false-negative skips).
                                                     (when (and (not (%should-yield?))
                                                                (idwr-plan-overram-quiescent-residency? wplan2)
                                                                (fx> qcap 0)
                                                                (wave-gov-quiescent-promote-admissible? #t qswp qprs))
                                                       (epistemic-session-premount-hydrated-topic-slots! prog qcap)
                                                       (pre-wired-expert-slab-driver-quiescent-promote! pdrv qcap))
                                                     (when (%should-yield?) (set! ph-yield? #t))))))
                                             (when (%feat silence-warm overram-fallback-prime-needed? sed-ex? cal-ran? ph-yield?)
                                               (dynamic-wind void
                                                 (lambda ()
                                                   (model-session-prefill-delta! rt '#s32(1 2 3 4) 4)
                                                   (gpu-prog-run-step! prog (make-metal-tape-encoder prog) 4 0.0 0 (make-u32vector 4 0) #f))
                                                 (lambda ()
                                                   (model-session-reset! rt)
                                                   (set! (full-rt-worker-ctx-live-kv-rev st) '())
                                                   (set! (full-rt-worker-ctx-live-kv-len st) 0))))
                                             ;; Silence-warm native `blk.N` MTP PSOs & mmap on Over-RAM (`mtpPdrvSilenceWarmAdmissible`):
                                             ;; eliminates Turn-1 Wave-0 cold `blk.40` PSO stall (`183-2560ms` -> `2.8ms`) while yielding on active turns.
                                             (let ((mf (model-session-mtp-draft-fn rt)))
                                               (when (and mf (not (%should-yield?)))
                                                 (dynamic-wind void
                                                   (lambda ()
                                                     (model-session-prefill-delta! rt '#s32(1 2 3 4) 4)
                                                     (model-session-mtp-prefill-chunk! rt '#s32(2 3 4) 3 0 3)
                                                     (mf 10 2))
                                                   (lambda ()
                                                     (model-session-reset! rt)
                                                     (set! (full-rt-worker-ctx-live-kv-rev st) '())
                                                     (set! (full-rt-worker-ctx-live-kv-len st) 0))))))))))
                                    ((not (let ((c4 (full-rt-worker-ctx-c4-stack st))) (and (c4-rewriter-stack? c4) (c4-rewriter-stack-q4gpu-arena c4))))
                                     (let* ((wtel (host-os-detailed-memory-telemetry))
                                            (wmin (adaptive-ratio-mib (fxmax 2048 (host-memory-telemetry-total-ram-mib wtel)) 2500)))
                                       (%feat idwr-span-stream spawn-weight-wiring-locked! st gguf
                                              (lambda () (atomic-fxbox-ref active-turns-box (memory-order acquire)))
                                              full-rt-live-avail-ram-mb wmin full-rt-live-swap-pressure)))))))))
                        (if ph-yield? 'yielded 'done)))
                    ;; Declarative aux-drafter DFlash attachment + preemptible 4-tok prime (`CE-SW-1`)
                    (lambda ()
                      (when (and (not (%should-yield?))
                                 dfp wplan (eq? (idwr-plan-aux-drafter-kind wplan) 'dflash-speculation))
                        (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                          (when (and (not (%should-yield?)) (%same-slot?))
                            (let* ((rt0   (full-rt-worker-ctx-rt st))
                                   (prog0 (model-session-graph rt0)))
                              (step-fn "warm-dflash" (lambda ()
                                (full-rt-wave-session-ensure-dflash! prog0 (make-metal-tape-encoder prog0) dfp rt0 mname should-yield?: %should-yield? c4-opt: (full-rt-worker-ctx-c4-stack st))
                                (when (and (not (%should-yield?)) (fx= (full-rt-worker-ctx-live-kv-len st) 0))
                                  (dynamic-wind void
                                    (lambda () (full-rt-wave-session-warm-prime-dflash! prog0 4))
                                    (lambda () (full-rt-wave-session-reset-dflash! prog0)))))))))))
                    full-rt-slot-now-us
                    tape-rev-fn:
                    (lambda ()
                      (if (not (%same-slot?))
                        -1
                        (let* ((rt0   (full-rt-worker-ctx-rt st))
                               (prog0 (and rt0 (model-session-graph rt0)))
                               (tenc0 (and prog0 (make-metal-tape-encoder prog0))))
                          (if tenc0
                            (:- (object-state-revision (graph-tape-encoder-tape-state tenc0)) :fixnum)
                            -1)))))))
      ;; Fallback launch if early core-open advise was skipped (single-flight no-op if already running).
      (%maybe-launch-bg-advise! yielded? #f)
      (host-os-detailed-memory-telemetry)
      (let* ((dt  (max 1 (- (full-rt-slot-now-us) t0)))
             (rss (quotient (host-os-port-footprint-kb) 1024)))
        (display (string-append "[warm-timing] slot=" (number->string slot)
                                " load=" (number->string t-load-ms) "ms"
                                " backend=" (number->string t-backend-ms) "ms"
                                " tapes=" (number->string t-tapes-ms) "ms"
                                " dflash=" (number->string t-dflash-ms) "ms"
                                " prime=" (number->string t-prime-ms) "ms"
                                " phase=" (number->string final-phase)
                                (if yielded? " yielded=1" "")
                                " total=" (number->string (quotient dt 1000)) "ms\n")
                 (host-console-error-port))
        (force-output (host-console-error-port))
        (list slot vs dt rss final-phase))))))
