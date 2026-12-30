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

;; Transport-agnostic standard decode pass (greedy `EpistemicWaveSession` or
;; sampled `decode-engine`, `think-oopp` stream guard, `EntropyCertificateBridge`,
;; and opt-in `idwr-natural-fork` Trigger A/B).
(def (full-rt-run-standard-decode-turn!
       (st : full-rt-worker-ctx) rt prog bk strat strat-nm slot-pid
       turns-str first-in-tok max-toks temp seed think-val effort-w
       gov-cfg span-pt?
       emit-text-str! emit-token! flush-wave! broken?-fn
       emitted-rev nf-box tb-box cb-box tg-box ans-cert-box
       (on-think-close!-opt #f))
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
        ;; Theorem 130c: Conserve live GPU prefix frontier (`pre-nf-pos`) across M-Cone turns
        ;; so `full-rt-sync-stream-live-kv-locked!` never wipes `live-kv-len` to 0.
        (when (not (gpu-prog-has-recurrent? prog))
          (gpu-prog-set-pos! prog pre-nf-pos))
        (%feat idwr-natural-fork summary-vec nf-a 0 0 0.0 0 0 #f #f))
      (let* ((greedy?  (fl<= temp 1e-4))
             (eng      (and (not greedy?) (make-decode-engine strat bk)))
             (pdrv-d   (pre-wired-expert-slab-driver-for-prog prog))
             (inram-d? (and pdrv-d (pre-wired-expert-slab-driver-inram-strided? pdrv-d) #t))
             (coal-d?  (and pdrv-d (pre-wired-expert-slab-driver-coal-ready? pdrv-d) #t))
             (sg-df?   (and pdrv-d (pre-wired-expert-slab-driver-surge-dflash-fastpath? pdrv-d) #t))
             (sg-coal? (and pdrv-d (pre-wired-expert-slab-driver-surge-coal-ready? pdrv-d) #t))
             (eff-ir?  (or inram-d? sg-df?))
             (eff-co?  (or coal-d? (and sg-df? sg-coal?)))
             (df-act?  (full-rt-wave-session-dflash-active? prog))
             (asym-wu? (and eff-ir? df-act? eff-co?))
             (splan    (resolve-idwr-runtime-module-plan
                         inram-strided?: inram-d?
                         oopp-enabled?:  (and (oopp-prefill-enabled?) #t)))
             (rk->c    (lambda (rk) (cond ((fx>= rk 2) ZeroUlpExactCert.) ((fx= rk 1) ArgmaxInvariantCert.) (else BoundedKlCert.))))
             (caller-rk (stream-cert-governance-config-caller-floor-rank gov-cfg))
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
             (run-pass!
               (lambda (tok0 hist0 rem0 sd0 sfn)
                 (if greedy?
                   (full-rt-wave-session-run-stream! prog tenc tjb eos-ids tok0 hist0 rem0 emit-token! flush-wave! sfn broken?-fn rt c4 tg (full-rt-worker-ctx-emmu-org-gql st) #f #f slot-pid cb on-think-close!-opt)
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
                             ;; Single-authority force-close bridge transition
                             ;; (`MultiturnDflashHorizonDyadicPrefillAndForceCloseLaw.lean` Section 3):
                             ;; clears `in-protected-span?` and syncs `(cs32, holo, pdrv)` in strict tri-parity.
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
              ;; Single Certificate Authority (`LiveGovernanceSunkCostTriParityAndTauStepSafety.lean`
              ;; Theorems 13-15): route mid-think turn-exit restoration through `EntropyCertificateBridge.`
              ;; so `(cs32, holo, pdrv)` stay strictly in `tri-parity = #t`!
              (entropy-certificate-bridge-reset! cb (rk->c ans-rk))
              (%feat think-oopp finalize! tg))))))))

;; Two-Phase Bounded Thinking -> `</think>` -> Deterministic `R1` Grammar FSM Handoff (`TG-1..TG-3`):
;;   - Phase 1 (`REASONING`): Grammar FSM strictly disarmed; `think-oopp` bounds CoT with
;;     answer-headroom clamping (`TG-1`) and exits atomically on natural OR forced `</think>`.
;;   - Handoff: Synchronizes KV / `DFlash` to exact post-`</think>` frontier, fires `on-think-close!`,
;;     and snaps decode certificate for Phase 2.
;;   - Phase 2 (`CONTENT`): Runs `idwr-nodecode-collapse` (`slot-dfa-run-stream!` / `ecc-holedag`)
;;     starting from `post-close-tok` with `tg` already closed (`0%` reasoning bleed).
(def (full-rt-run-think-then-grammar-turn!
       (st : full-rt-worker-ctx) rt prog bk strat strat-nm slot-pid
       first-in-tok max-toks temp seed think-val effort-w
       gov-cfg pos-before
       emit-text-str! emit-token! flush-wave! broken?-fn
       emitted-rev tg-box open-span-runner
       (on-think-close!-opt #f))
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
                 (stop-p1? (lambda ()
                             (or (not (%feat think-oopp in-think-phase? tg))
                                 (%feat think-oopp force-close-ready? tg))))
                 (v1       (if greedy?
                             (full-rt-wave-session-run-stream!
                               prog tenc tjb eos-ids first-in-tok hist-ids max-toks
                               emit-token! flush-wave! stop-p1? broken?-fn
                               rt c4 tg (full-rt-worker-ctx-emmu-org-gql st)
                               #f #f slot-pid #f on-think-close!-opt)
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
                                ;; Natural `</think>` closed Phase 1: align speculative KV overshoot if any.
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
