;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Model Metal 3 Coherent Chat RPC Companion (`runtime/residency/features/idwr-mesh/full-rt-rpc.ss`).
;;;   Runs declarative Gerbil Scheme Top-Level Model Modules (`models/profile/registry`)
;;;   over the model-agnostic Metal platform graph interface (`kont_mtl_graph_t`)
;;;   STRICTLY inside the Worker OS process so the Coordinator holds `0 MB` GPU
;;;   memory and `active_big_models <= 1` (unload-before-load).
;;;   Supports zero-reset LCP KV+GDN multi-turn prefix reuse, adaptive residency
;;;   circuit-breaker fail-closed guards, and Span-First `'fast-abort` streaming:
;;;     - 25 (`+op-idwr-full-prefill+`): [64B header + N UTF-8 bytes turns_wire] -> [64B reply]
;;;     - 26 (`+op-idwr-full-step+`):    [64B header] -> [64B reply + M UTF-8 bytes piece]
;;;     - 27 (`+op-idwr-full-stream+`):  [64B header + turns_wire + strat] -> streaming frames

(import :std/sync/atomic (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .o .@ .call) "full-rt-feature-assembly.ss" "runtime-module-graph.ss"
        (only-in :tao3k/kontinuum/models/mtl-graph/compiler *mtp-shared-mmap-min-avail-mib*)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl model-session-mtp-draft-fn)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects active-graph-pipeline-profile)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le str-find-sub)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-prefill-cert-rank wave-gov-decode-caller-floor-rank wave-gov-residency-invariant-collapse-cert-rank
                 wave-gov-warm-hotcore-calibration-admissible? wave-gov-quiescent-promote-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy slab-pool-warm-stage-amx?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/prefix-lifecycle full-rt-compute-async-prefetch-budget-mb)
        (only-in :tao3k/kontinuum/std/algorithms/resumable-wiring-and-holographic-moe-policy turn-release-once-next)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-footprint-kb)
        :tao3k/kontinuum/models/mtl-graph/registry
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 current-enable-thinking? model-session-encode-text model-session-encode-chat-tokens
                 model-session-decode-tokens->string model-session-prefill-delta!)
        :tao3k/kontinuum/runtime/epistemic-collapse/types
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program gpu-prog-pos gpu-prog-max-seq gpu-prog-has-recurrent? gpu-program-weight-dtypes gpu-program-n-weights)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves gpu-prog-run-step!)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence live-slab-bridge-coupling-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool pre-wired-pool-state? pre-wired-pool-state-cap-per-layer pre-wired-pool-state-n-experts)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-set-certificate!
                 pre-wired-expert-slab-driver-quiescent-promote! pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-coal-ready? pre-wired-expert-slab-driver-pool
                 pre-wired-expert-slab-driver-layers pre-wired-expert-slab-driver-dense-bytes
                 pre-wired-slab-layer-gu-stride pre-wired-slab-layer-up-stride pre-wired-slab-layer-dn-stride
                 pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k
                 pre-wired-expert-slab-driver-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-dflash-decode-cert-rank
                 wavefront-inram-dflash-asymmetric-floor-rank)
        (only-in :tao3k/kontinuum/runtime/wavefront/epistemic-collapse-moe-fastpath ect-moe-quiescent-free-fill-cap ect-moe-premount-target-fill-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/lineage-expert-hot-reloader lineage-expert-reloader-warm-base-profile!)
        (only-in :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
                 StreamCertGovernancePolicy. resolve-stream-cert-governance stream-cert-governance-config-caller-floor-rank
                 stream-cert-governance-config-span-guard-rank stream-cert-governance-config-protect-thinking?
                 stream-cert-governance-config-protect-code-fence? make-initial-stream-span-tracker stream-span-tracker-advance stream-span-tracker-protected?)
        (only-in :tao3k/kontinuum/runtime/wavefront/topic-expert-lifecycle
                 topic-lifecycle-begin-turn! topic-lifecycle-commit-turn! topic-lifecycle-hydrate-sediment! topic-lifecycle-stats)
        (only-in :tao3k/kontinuum/profiles/inference/objects resolve-model-profile model-profile-expert-residency-profile model-profile-dflash-dir)
        (only-in :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy ExpertBaseCorePolicy.)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? create-c4-rewriter-stack c4-rewriter-stack-attach-live-four-dim! rewriter-stack-upgrade-deferred-arena!
                 c4-rewriter-stack-active-logit-entropy-sensor c4-rewriter-stack-active-certified-super32
                 c4-rewriter-stack-active-holographic-moe-corouter c4-rewriter-stack-q4gpu-arena c4-rewriter-stack-on-turn-reset!
                 c4-rewriter-stack-sync-hologram-after-prefill! c4-rewriter-stack-free-owned!)
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-bridge
                 create-entropy-certificate-bridge entropy-certificate-bridge-reset! entropy-certificate-bridge-set-protected-span!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert. cert-strictness-rank)
        "worker-acceleration-telemetry.ss"
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy shannon-bpat-safe-collapse-width)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder-cache-hits-set! graph-tape-encoder-cache-misses-set!)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 +oopp-prefill-rc-timeout+ current-oopp-prefill-deadline-ms
                 oopp-prefill-default-timeout-ms oopp-prefill-effective-timeout-ms
                 current-oopp-post-chunk-hook current-oopp-post-chunk-tail-window oopp-prefill-enabled? oopp-prewarm-psos!)
        "wave-session-runner.ss"
        (only-in "../idwr-span-stream/span-stream.ss"
                 current-preencoded-prompt-cache
                 full-rt-worker-ctx full-rt-worker-ctx-rt full-rt-worker-ctx-rt-set!
                 full-rt-worker-ctx-active-slot full-rt-worker-ctx-active-slot-set! full-rt-worker-ctx-backend full-rt-worker-ctx-backend-set!
                 full-rt-worker-ctx-mu full-rt-worker-ctx-live-kv-rev full-rt-worker-ctx-live-kv-rev-set!
                 full-rt-worker-ctx-live-kv-len full-rt-worker-ctx-live-kv-len-set! full-rt-worker-ctx-c4-stack full-rt-worker-ctx-c4-stack-set!
                 full-rt-worker-ctx-trace-jit full-rt-worker-ctx-actuator full-rt-worker-ctx-actuator-set!
                 full-rt-worker-ctx-mimo-gdn-pool full-rt-worker-ctx-mimo-gdn-pool-set!
                 full-rt-worker-ctx-spine-slab-ledger full-rt-worker-ctx-emmu-org-gql full-rt-worker-ctx-emmu-org-gql-set!)
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        (only-in :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard default-vsync-pre-wave-guard vsync-pre-wave-guard-bank)
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/core "full-rt-rpc-client.ss"
        (only-in :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy breaker-open-should-refresh-host-telemetry?)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
                 residency-circuit-breaker? residency-breaker circuit-breaker-state circuit-breaker-refresh-host-telemetry! circuit-breaker-metrics)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-available-ram-bytes host-os-detailed-memory-telemetry host-memory-telemetry-total-ram-mib host-memory-telemetry-gpu-working-set-cap-mib host-memory-telemetry-effective-avail-mib host-memory-telemetry-swap-used-mib host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-file-exists? host-storage-path-expand host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close! host-port-read-subu8vector! host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  (import: "full-rt-rpc-client.ss") FullRtWorkerFeatures. full-rt-compute-async-prefetch-budget-mb
  make-full-rt-worker-state full-rt-worker-close! full-rt-worker-active?
  full-rt-worker-evict-prefix-cache! full-rt-worker-prefix-stats
  full-rt-worker-handle-prefill! full-rt-worker-handle-step!
  full-rt-worker-handle-stream! full-rt-worker-handle-warm!
  make-full-rt-direct-host full-rt-direct-dispatch-frame! full-rt-direct-host-close!
  full-rt-rpc-io-fault-count reset-full-rt-rpc-io-fault-count!)

(defrules %feat ()
  ((_ feat-slot member-slot arg ...)
   ((.@ (.@ FullRtWorkerFeatures. feat-slot) member-slot) arg ...)))

(def make-full-rt-worker-state          (.@ (.@ FullRtWorkerFeatures. idwr-span-stream) make-worker-state))
(def full-rt-worker-close!              (.@ (.@ FullRtWorkerFeatures. idwr-span-stream) worker-close!))
(def full-rt-worker-active?             (.@ (.@ FullRtWorkerFeatures. idwr-span-stream) worker-active?))
(def full-rt-worker-evict-prefix-cache! (.@ (.@ FullRtWorkerFeatures. idwr-span-stream) evict-prefix-cache!))
(def full-rt-worker-prefix-stats        (.@ (.@ FullRtWorkerFeatures. idwr-span-stream) prefix-stats))

(def (%put-u32! buf idx val)
  (u8-put-u32-le! buf (* idx 4) (inexact->exact (max 0 val))))

(def (%get-u32 buf idx)
  (u8-ref-u32-le buf (* idx 4)))

(def (%enc-frame op seq status words)
  (let ((buf (make-u8vector +full-rpc-frame-bytes+ 0)))
    (%put-u32! buf 0 +full-rpc-magic+)
    (%put-u32! buf 1 op)
    (%put-u32! buf 2 seq)
    (%put-u32! buf 3 status)
    (let lp ((xs words) (i 4))
      (when (and (pair? xs) (< i 16))
        (%put-u32! buf i (car xs))
        (lp (cdr xs) (+ i 1))))
    buf))

(def (%write-frame+payload! conn hdr payload plen)
  ;; Single coalesced TCP write (zero Nagle / macOS Delayed-ACK 100ms stalls!)
  (if (or (not payload) (<= plen 0))
    (host-port-write-subu8vector! hdr 0 64 conn)
    (let ((pkt (make-u8vector (+ 64 plen) 0)))
      (subu8vector-move! hdr 0 64 pkt 0)
      (subu8vector-move! payload 0 plen pkt 64)
      (host-port-write-subu8vector! pkt 0 (+ 64 plen) conn))))

(def (%read-exact-bytes port n)
  (let ((buf (make-u8vector n 0)))
    (let lp ((got 0))
      (if (= got n)
        buf
        (let ((k (host-port-read-subu8vector! buf got n port)))
          (if (or (not (number? k)) (<= k 0)) #f (lp (+ got k))))))))

(def (%now-us) (inexact->exact (round (* (host-clock-now-s) 1000000.0))))
(def (%live-avail-ram-mb) => :fixnum
  (let ((b (host-hw-available-ram-bytes)))
    (if (and (integer? b) (> b 0)) (:- (quotient b 1048576) :fixnum) 16384)))
(def (%live-swap-pressure)
  (let ((t (host-os-detailed-memory-telemetry)))
    (values (host-memory-telemetry-swap-used-mib t) (host-memory-telemetry-kernel-pressure-level t))))
(def (%resolve-session-max-seq) => :fixnum (:- (%feat idwr-context-folding resolve-max-seq (%live-avail-ram-mb)) :fixnum))
(def %full-rt-rpc-io-faults (make-atomic-fxbox 0))
(def %full-rt-active-turns (make-atomic-fxbox 0))
(def %full-rt-silence-warm (%feat silence-warm make-controller))
(def (full-rt-rpc-io-fault-count) => :fixnum (atomic-fxbox-ref %full-rt-rpc-io-faults (memory-order acquire)))
(def (reset-full-rt-rpc-io-fault-count!) => :void (atomic-fxbox-set! %full-rt-rpc-io-faults 0 (memory-order release)) (void))

(def (%full-rt-rpc-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order acquire-release))
      (display (string-append "[full-rt-rpc] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

(def (%ensure-slot-session-locked! host (st : full-rt-worker-ctx) (slot : :fixnum) gguf close-moe-fn)
  (let ((cur-slot (full-rt-worker-ctx-active-slot st))
        (cur-rt   (full-rt-worker-ctx-rt st)))
    ;; Strict single-active-big-model invariant (`active_big <= 1`):
    ;; drain background PTE wiring and free owned rewriter stack BEFORE closing previous runtime.
    (when (or (not cur-rt) (not (fx= cur-slot slot)))
      (%feat idwr-span-stream cancel-and-drain-prefetch-locked! st)
      (%feat idwr-span-stream release-prefix-locked! st #f)
      (%feat idwr-span-stream invalidate-trace-jit-locked! st)
      (set! (full-rt-worker-ctx-live-kv-rev st) '()) (set! (full-rt-worker-ctx-live-kv-len st) 0)
      (%feat idwr-context-folding close! (full-rt-worker-ctx-emmu-org-gql st))
      (set! (full-rt-worker-ctx-emmu-org-gql st) (%feat idwr-context-folding create-state))
      (let ((cur-c4 (full-rt-worker-ctx-c4-stack st)))
        (when (c4-rewriter-stack? cur-c4)
          (let ((tenc (and cur-rt (make-metal-tape-encoder (model-session-graph cur-rt)))))
            (%full-rt-rpc-step! "swap-c4-free" (lambda () (c4-rewriter-stack-free-owned! cur-c4 tenc))))
          (set! (full-rt-worker-ctx-c4-stack st) #f)))
      (%feat idwr-natural-fork release-pool! (full-rt-worker-ctx-mimo-gdn-pool st))
      (set! (full-rt-worker-ctx-mimo-gdn-pool st) #f)
      (set! (full-rt-worker-ctx-actuator st) #f)
      (when cur-rt
        (full-rt-wave-session-release! (model-session-graph cur-rt))
        (%full-rt-rpc-step! "swap-session-close" (lambda () (model-session-close! cur-rt)))
        (set! (full-rt-worker-ctx-rt st) #f))
      (close-moe-fn)
      (let* ((gdir    (path-directory gguf))
             (t1      (host-storage-path-expand "tokenizer/tokenizer.json" gdir))
             (t2      (host-storage-path-expand "tokenizer.json" gdir))
             (tokp    (cond ((host-storage-file-exists? t1) t1) ((host-storage-file-exists? t2) t2) (else #f)))
             (max-seq (%resolve-session-max-seq))
             (open-plan (let-values (((swp prs) (%live-swap-pressure)))
                          (resolve-idwr-runtime-module-plan
                            inram-strided?: #t
                            oopp-enabled?: (and (oopp-prefill-enabled?) #t)
                            has-nextn-mtp?: #t
                            avail-ram-mib: (%live-avail-ram-mb)
                            swap-used-mib: swp
                            pressure-level: prs)))
             (new-rt  (parameterize ((*mtp-shared-mmap-min-avail-mib* (idwr-plan-mtp-min-avail-mib open-plan)))
                        (if tokp (open-model-session gguf max-seq tokp) (open-model-session gguf max-seq)))))
        (unless new-rt (error "open-model-session failed" gguf))
        (set! (full-rt-worker-ctx-rt st) new-rt)
        (set! (full-rt-worker-ctx-active-slot st) slot)
        (set! (full-rt-worker-ctx-backend st) #f)
        (%feat silence-warm on-slot-switch! %full-rt-silence-warm slot)
        (atomic-box-set! (.@ host active-slot-box) slot)
        (atomic-box-update! (.@ host swap-cnt-box) (lambda (cur) (+ cur 1)))))))

(def (%prog-unique-weight-dtypes prog)
  (let ((nw (:- (gpu-program-n-weights prog) :fixnum))
        (wd (gpu-program-weight-dtypes prog)))
    (if (or (fx<= nw 0) (not (vector? wd)))
      #f
      (let ((lim (fxmin nw (vector-length wd))))
        (let lp ((i 0) (acc '()))
          (if (fx>= i lim)
            (if (null? acc) #f acc)
            (let ((tt (vector-ref wd i)))
              (lp (fx+ i 1) (if (memv tt acc) acc (cons tt acc))))))))))

(def (%live-arena-floor-mb) => :fixnum
  (adaptive-arena-floor-mib))

(def %full-rt-last-swap-mib-box (make-atomic-fxbox -1))

(def (%live-delta-swapouts (cur-swp : :fixnum)) => :fixnum
  (let ((prev (atomic-fxbox-swap! %full-rt-last-swap-mib-box cur-swp (memory-order acquire-release))))
    (if (fx< prev 0) 0 (fxmax 0 (fx- cur-swp prev)))))

(def (%resolve-and-publish-slot-module-plan! rt pdrv mname gguf)
  (let* ((inram? (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv) #t))
         (mprof  (and (string? mname) (resolve-model-profile (string->symbol mname))))
         (dfdir  (and mprof (model-profile-dflash-dir mprof)))
         (mroot  (and (string? gguf)
                      (path-directory (path-strip-trailing-directory-separator (path-directory gguf)))))
         (dfp    (and dfdir mroot
                      (host-storage-path-expand "model.safetensors" (host-storage-path-expand dfdir mroot))))
         (plan   (let-values (((swp0 prs0) (%live-swap-pressure)))
                   (let* ((dswp0 (%live-delta-swapouts swp0))
                          (tel0  (host-os-detailed-memory-telemetry))
                          (tram0 (fxmax 2048 (host-memory-telemetry-total-ram-mib tel0)))
                          (gcap0 (host-memory-telemetry-gpu-working-set-cap-mib tel0))
                          (av0   (host-memory-telemetry-effective-avail-mib tel0))
                          (st0   (and pdrv (pre-wired-expert-slab-driver-stats pdrv)))
                          (fm0   (let ((p (and (list? st0) (assq 'model-file-mib st0))))
                                   (and p (fixnum? (cdr p)) (fx> (cdr p) 0) (cdr p))))
                          (dm0   (and pdrv
                                      (fxmax 1 (:- (quotient (+ (pre-wired-expert-slab-driver-dense-bytes pdrv) 1048575) 1048576) :fixnum))))
                          (rm0   (and fm0 (routed-full-mib-from-file-and-dense fm0 (if dm0 dm0 0))))
                          (lays0 (and pdrv (pre-wired-expert-slab-driver-layers pdrv)))
                          (nl0   (if (and (vector? lays0) (fx> (vector-length lays0) 0)) (vector-length lays0) 1))
                          (lay00 (and (vector? lays0) (fx> (vector-length lays0) 0) (vector-ref lays0 0)))
                          (ne0   (if lay00 (pre-wired-slab-layer-n-experts lay00) 1))
                          (tk0   (if lay00 (pre-wired-slab-layer-top-k lay00) 1))
                          (sb0   (if lay00
                                   (max 1 (+ (pre-wired-slab-layer-gu-stride lay00)
                                             (pre-wired-slab-layer-up-stride lay00)
                                             (pre-wired-slab-layer-dn-stride lay00)))
                                   2097152))
                          (p     (resolve-idwr-runtime-module-plan
                                   inram-strided?: (or (not pdrv) inram?)
                                   elastic-vmm-pool?: 'auto
                                   oopp-enabled?: (and (oopp-prefill-enabled?) #t)
                                   has-nextn-mtp?: (and (model-session-mtp-draft-fn rt) #t)
                                   has-dflash-ckpt?: (and dfp #t)
                                   avail-ram-mib: av0
                                   swap-used-mib: swp0
                                   delta-swapouts: dswp0
                                   pressure-level: prs0
                                   uma-ceiling-mib: tram0
                                   gpu-cap-mib: gcap0
                                   spine-mib: dm0
                                   routed-full-mib: rm0
                                   n-layers: nl0
                                   n-experts: ne0
                                   top-k: tk0
                                   slice-bytes: sb0)))
                     (publish-active-idwr-runtime-module-plan! p)
                     p))))
    (values plan dfp)))

(def (%ensure-slot-backend-locked! (st : full-rt-worker-ctx) strat (use-span? : :boolean)
                                   (allow-sync-pack? : :boolean := #f)
                                   (skip-prewarm? : :boolean := #f))
  (or (full-rt-worker-ctx-backend st)
      (let* ((rt   (full-rt-worker-ctx-rt st))
             (prog (model-session-graph rt))
             (pp   (active-graph-pipeline-profile)))
        (let ((prewired? (and (pre-wired-expert-slab-driver-for-prog prog) #t)))
          ;; `open-model-session` already staged Metal libraries on `prog`; only run
          ;; `.stage-all!` here when AMX staging is explicitly requested.
          (when (slab-pool-warm-stage-amx? (and (.@ strat use-scheme-amx?) #t) prewired?)
            (.call pp .stage-all! prog #f (%prog-unique-weight-dtypes prog))))
        (let* ((tenc (make-metal-tape-encoder prog))
               (c4   (create-c4-rewriter-stack))
               (avail (%live-avail-ram-mb))
               (afloor (%live-arena-floor-mb))
               ;; Unpublished new backend has 0 active turns on it; heavy dense arena still
               ;; defers when `allow-sync-pack? = #f` while lightweight `Super32`/`HoloMoE` attach once.
               (_4d  (let-values (((swp prs) (%live-swap-pressure)))
                       (c4-rewriter-stack-attach-live-four-dim!
                         c4 prog tenc avail afloor allow-sync-arena-pack?: allow-sync-pack? swap-used-mb: swp pressure-level: prs)
                       (rewriter-stack-upgrade-deferred-arena!
                         c4 prog tenc 0 avail afloor allow-sync-pack?: allow-sync-pack? swap-used-mb: swp pressure-level: prs
                         skip-certified-super32?: (%slot-skip-certified-super32? prog))))
               (pool (%feat idwr-natural-fork ensure-pool! (full-rt-worker-ctx-mimo-gdn-pool st)))
               (act  (make-metal-wave-actuator prog))
               (_prn (%feat idwr-natural-fork enable-pruner! act 0 avail afloor))
               (inram-b? (let ((pd (pre-wired-expert-slab-driver-for-prog prog)))
                           (and pd (pre-wired-expert-slab-driver-inram-strided? pd))))
               (full-sk? (or inram-b? allow-sync-pack?))
               (_pw  (if skip-prewarm?
                       0
                       (%feat idwr-tape-prewarm prewarm-tapes! prog tenc c4 full-splitk?: full-sk? gdn-pool-opt: pool pruner-enabled?: _prn)))
               (b    (make-actuator-decode-backend act (model-session-eos-ids rt) (model-session-mtp-draft-fn rt) #f
                       (lambda (na lslot . rest) (apply model-session-mtp-advance! rt na lslot rest)) #f #f use-span?)))
          (set! (full-rt-worker-ctx-mimo-gdn-pool st) pool)
          (set! (full-rt-worker-ctx-actuator st) act)
          (set! (full-rt-worker-ctx-c4-stack st) c4)
          (set! (full-rt-worker-ctx-backend st) b)
          b))))

(def (%slot-skip-certified-super32? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv) #t)))

(def (%sync-stream-live-kv-locked! (st : full-rt-worker-ctx) (pos-before : :fixnum)
                                   (first-in-tok : :fixnum) emitted-rev)
  (let* ((rt        (full-rt-worker-ctx-rt st))
         (pos-after (if rt (:- (gpu-prog-pos (model-session-graph rt)) :fixnum) 0))
         (delta     (fx- pos-after pos-before))
         (fed-seq   (cons first-in-tok (reverse emitted-rev))))
    (if (and (fx>= delta 0) (fx<= delta (length fed-seq)))
      (let lp ((xs fed-seq) (k delta) (rev (full-rt-worker-ctx-live-kv-rev st)))
        (if (or (fx<= k 0) (null? xs))
          (begin
            (set! (full-rt-worker-ctx-live-kv-rev st) rev)
            (set! (full-rt-worker-ctx-live-kv-len st) pos-after))
          (lp (cdr xs) (fx- k 1) (cons (car xs) rev))))
      (when (not (fx= pos-after (full-rt-worker-ctx-live-kv-len st)))
        (set! (full-rt-worker-ctx-live-kv-rev st) '())
        (set! (full-rt-worker-ctx-live-kv-len st) 0)))))

;; Phase-Split Preemptible Single-Flight Silence Warm Runner
;; (`shannon_silence_background_warm_preemption_and_coalescing_sound`):
;;   - Phase 1 (Core): `open-model-session` + fast backend attach (single-flight, non-preemptible).
;;   - Phase 2a (`tapes`): CPU-only wave-session & tape prewarm (yields if live turn waiting).
;;   - Phase 2b (`prime`): adaptive minimal GPU prime (`inram-strided`) OR CBF-bounded
;;     yieldable Over-RAM Fisher Hot-Core hydrate (guarantees fast Turn-1 TTFT even if
;;     Phase 2c DFlash is preempted by a fast user!).
;;   - Phase 2c (`dflash`): optional DFlash safetensors load + 4-tok prime (yields if live turn waiting;
;;     cleanly defers to post-turn quiescent attach if preempted).
(def (%run-silence-warm-phases! host st slot entry close-moe-fn)
  (let* ((t0          (%now-us))
         (mname       (car (cdr entry)))
         (gguf        (list-ref (cdr entry) 1))
         (strat       (resolve-decode-strategy "tree-spec"))
         (t-load-ms   0)
         (t-backend-ms 0)
         (t-tapes-ms  0)
         (t-dflash-ms 0)
         (t-prime-ms  0)
         (was-warm?   #f)
         (inram0?     #f)
         (wplan       #f)
         (dfp         #f)
         (vs          0)
         (yielded?    #f))
    (def (%should-yield?)
      (%feat silence-warm should-yield-now? %full-rt-silence-warm))
    (def (%same-slot?)
      (and (full-rt-worker-ctx-rt st) (fx= (full-rt-worker-ctx-active-slot st) slot)))
    ;; Phase 1: Core session open + fast backend attach
    (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
      (set! was-warm? (and (full-rt-worker-ctx-rt st)
                           (fx= (full-rt-worker-ctx-active-slot st) slot)
                           (full-rt-worker-ctx-backend st)
                           #t))
      (let ((t-load-0 (%now-us)))
        (%ensure-slot-session-locked! host st slot gguf close-moe-fn)
        (set! t-load-ms (quotient (max 0 (- (%now-us) t-load-0)) 1000)))
      (let ((t-bk-0 (%now-us)))
        (residency-wave-guard-ensure-host-circuit-breaker!)
        (let* ((rt0   (full-rt-worker-ctx-rt st))
               (prog0 (model-session-graph rt0))
               (pdrv0 (pre-wired-expert-slab-driver-for-prog prog0)))
          (set! vs (model-session-vocab-size rt0))
          (set! inram0? (and pdrv0 (pre-wired-expert-slab-driver-inram-strided? pdrv0) #t))
          (let-values (((wp dp) (%resolve-and-publish-slot-module-plan! rt0 pdrv0 mname gguf)))
            (set! wplan wp)
            (set! dfp dp))
          (%ensure-slot-backend-locked! st strat #f
            (and (not pdrv0) (fx= (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) 0))
            inram0?))
        (set! t-backend-ms (quotient (max 0 (- (%now-us) t-bk-0)) 1000))))
    (%feat silence-warm mark-aux-phase! %full-rt-silence-warm)
    ;; Yield Check 1: let waiting live user turn execute immediately after Phase 1!
    (if (%should-yield?)
      (set! yielded? #t)
      (begin
        ;; Phase 2a: CPU-only wave-session ensure (ALL slots) & zero-recompile tape prewarm (`inram0?`)
        (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
          (when (%same-slot?)
            (let* ((rt0   (full-rt-worker-ctx-rt st))
                   (prog0 (model-session-graph rt0))
                   (tt0   (%now-us)))
              (%full-rt-rpc-step! "warm-wave-session" (lambda ()
                (let ((tenc0 (make-metal-tape-encoder prog0)))
                  (full-rt-wave-session-ensure! prog0 tenc0 #f (model-session-eos-ids rt0) rt0)
                  (when inram0?
                    (%feat idwr-tape-prewarm prewarm-tapes! prog0 tenc0 (full-rt-worker-ctx-c4-stack st)
                           full-splitk?: (idwr-plan-warm-full-splitk? wplan #f)
                           gdn-pool-opt: (full-rt-worker-ctx-mimo-gdn-pool st)
                           pruner-enabled?: #t
                           fast-warm?: #f)))))
              (set! t-tapes-ms (quotient (max 0 (- (%now-us) tt0)) 1000)))))
        ;; Yield Check 2: yield before GPU prime if live turn arrived
        (if (%should-yield?)
          (set! yielded? #t)
          (begin
            ;; Phase 2b: Adaptive swap-free GPU warm-prime / Over-RAM Fisher Hot-Core hydrate
            ;; Ordered strictly BEFORE DFlash (`tapes -> prime -> dflash`) so fast-user preemption
            ;; still sees hot Metal pipelines and `< 1s` Turn-1 TTFT!
            (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
              (when (and (%same-slot?) (fx= (full-rt-worker-ctx-live-kv-len st) 0))
                (let-values (((swp prs) (%live-swap-pressure)))
                  (%feat idwr-span-stream upgrade-arena-locked! st
                         (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire))
                         (%live-avail-ram-mb) (%live-arena-floor-mb) swp prs
                         (%slot-skip-certified-super32? (model-session-graph (full-rt-worker-ctx-rt st))))
                  (let* ((rt   (full-rt-worker-ctx-rt st))
                         (prog (model-session-graph rt))
                         (pdrv (pre-wired-expert-slab-driver-for-prog prog)))
                    (set! vs (model-session-vocab-size rt))
                    (unless was-warm?
                      (cond
                        ((or (not pdrv) (pre-wired-expert-slab-driver-inram-strided? pdrv))
                         (when (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv))
                           (let ((tp0 (%now-us))
                                 (oopp-on? (and (oopp-prefill-enabled?) #t)))
                             (%full-rt-rpc-step! (if oopp-on? "warm-prime-oopp" "warm-prime-inram-lossless") (lambda ()
                               (let-values (((pplan _dfp2) (%resolve-and-publish-slot-module-plan! rt pdrv mname gguf)))
                                 (when (idwr-plan-oopp-compile-only-prewarm? pplan)
                                   (oopp-prewarm-psos! prog))
                                 (let* ((tenc-w (make-metal-tape-encoder prog))
                                        (pb     (idwr-plan-effective-warm-prime-batch pplan))
                                        (ptoks  (make-s32vector pb 1)))
                                   (do ((i 0 (fx+ i 1))) ((fx>= i pb))
                                     (s32vector-set! ptoks i (fx+ 10 (fxmodulo (fx* i 37) (fxmax 64 (fxmin 4096 vs))))))
                                   (dynamic-wind void
                                     (lambda ()
                                       (parameterize ((current-oopp-prefill-deadline-ms #f))
                                         (model-session-prefill-delta! rt ptoks pb))
                                       (gpu-prog-sync-forced-span! prog tenc-w '#s32(4 10 11 12 13 14 15 16) 8 1)
                                       (gpu-prog-run-step! prog tenc-w 4 0.0 0 (make-u32vector 4 0) #f)
                                       (let ((mf (model-session-mtp-draft-fn rt))) (when mf (model-session-mtp-prefill-chunk! rt '#s32(10) 1 0 0) (mf 10 1))))
                                     (lambda ()
                                       (model-session-reset! rt)
                                       (set! (graph-tape-encoder-cache-hits tenc-w) 0)
                                       (set! (graph-tape-encoder-cache-misses tenc-w) 0)
                                       (set! (full-rt-worker-ctx-live-kv-rev st) '()) (set! (full-rt-worker-ctx-live-kv-len st) 0)))))))
                             (set! t-prime-ms (quotient (max 0 (- (%now-us) tp0)) 1000)))))
                        (pdrv
                         (let ((tp0 (%now-us)))
                           (let-values (((wplan2 _wdfp) (%resolve-and-publish-slot-module-plan! rt pdrv mname gguf)))
                             (let* ((act-n (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)))
                                    (ctoks (:- (.@ WaveExecutionGovernorSpec. warm-hotcore-calib-tokens) :fixnum))
                                    (mprof (and (string? mname) (resolve-model-profile (string->symbol mname))))
                                    (eprof (or (and mprof (model-profile-expert-residency-profile mprof)) ExpertBaseCorePolicy.))
                                    (cal-n (fxmax 8 (fxmin 28 (fx* 2 (:- (.@ eprof warm-calibration-tokens) :fixnum)))))
                                    (sed-p (host-storage-path-expand "nd11-base-core-sediment.sexp" (path-directory gguf)))
                                    (top-p (host-storage-path-expand "nd13-topic-sediment.sexp" (path-directory gguf))))
                               (when (idwr-plan-oopp-compile-only-prewarm? wplan2)
                                 (oopp-prewarm-psos! prog))
                               (when (and (not (%should-yield?))
                                          (wave-gov-warm-hotcore-calibration-admissible? #t (and was-warm? #t) act-n 0 prs ctoks))
                                 (let ((cal-rk (wave-gov-residency-invariant-collapse-cert-rank
                                                 #t #t 0 (:- (.@ WaveExecutionGovernorSpec. prewired-decode-min-cert-rank) :fixnum))))
                                   (pre-wired-expert-slab-driver-set-certificate!
                                     pdrv (cond ((fx>= cal-rk 2) ZeroUlpExactCert.) ((fx= cal-rk 1) ArgmaxInvariantCert.) (else BoundedKlCert.))))
                                 (lineage-expert-reloader-warm-base-profile!
                                   prog base-profile: eprof sediment-path: sed-p
                                   calibrate-fn:
                                   (lambda ()
                                     (dynamic-wind void
                                       (lambda ()
                                         (let* ((toks (model-session-encode-text rt "System status nominal: telemetry, routing, and memory residency within bounds. 系统状态正常：冷却回路、安全联锁、核心参数与中文多轮推理均在运行边界内。"))
                                                (n (fxmin cal-n (length toks))))
                                           (when (fx> n 0)
                                             (let ((sv (make-s32vector n 0)))
                                               (let lp ((xs toks) (i 0))
                                                 (when (and (pair? xs) (fx< i n)) (s32vector-set! sv i (:- (car xs) :fixnum)) (lp (cdr xs) (fx+ i 1))))
                                               (model-session-prefill-delta! rt sv n)))))
                                       (lambda () (model-session-reset! rt) (set! (full-rt-worker-ctx-live-kv-rev st) '()) (set! (full-rt-worker-ctx-live-kv-len st) 0)))))
                                 (if (%should-yield?)
                                   (set! yielded? #t)
                                   (begin
                                     (topic-lifecycle-hydrate-sediment! prog top-p tenant-domain: "worker-chat" slot-id: slot corpus-epoch: 1)
                                     (if (%should-yield?)
                                       (set! yielded? #t)
                                       (let* ((lays (pre-wired-expert-slab-driver-layers pdrv))
                                              (pool (pre-wired-expert-slab-driver-pool pdrv))
                                              (nl   (if (vector? lays) (vector-length lays) 0))
                                              (sb   (if (fx> nl 0) (let ((l0 (vector-ref lays 0))) (+ (pre-wired-slab-layer-gu-stride l0) (pre-wired-slab-layer-up-stride l0) (pre-wired-slab-layer-dn-stride l0))) 0))
                                              (raw-q (if (and (fx> nl 0) (> sb 0)) (ect-moe-quiescent-free-fill-cap 20 nl sb) 0))
                                              (qcap (if (and (pre-wired-pool-state? pool) (fx> nl 0) (> sb 0))
                                                      (let* ((cap0 (pre-wired-pool-state-cap-per-layer pool))
                                                             (E0   (pre-wired-pool-state-n-experts pool))
                                                             (tgt  (fxmax 8 (fx- (fxquotient (fx+ (fx* E0 40) 99) 100) (fxquotient cap0 2)))))
                                                        (fxmin tgt (ect-moe-premount-target-fill-cap raw-q cap0 nl E0 sb)))
                                                      raw-q)))
                                         (let* ((qtel   (host-os-detailed-memory-telemetry))
                                                (qram   (fxmax 2048 (host-memory-telemetry-total-ram-mib qtel)))
                                                (qgcap  (host-memory-telemetry-gpu-working-set-cap-mib qtel))
                                                (qfloor (adaptive-os-floor-mib qram qgcap)))
                                           (when (and (eq? (idwr-plan-stratum2-regime wplan2) 'overram-capsule-ring)
                                                      (fx> qcap 0)
                                                      (>= (%live-avail-ram-mb) qfloor)
                                                      (wave-gov-quiescent-promote-admissible? #t 0 prs))
                                             (pre-wired-expert-slab-driver-quiescent-promote! pdrv qcap)))))))
                                 (when (and (not yielded?) (not (host-storage-file-exists? sed-p)))
                                   (dynamic-wind void
                                     (lambda () (model-session-prefill-delta! rt '#s32(1 2 3 4) 4) (gpu-prog-run-step! prog (make-metal-tape-encoder prog) 4 0.0 0 (make-u32vector 4 0) #f))
                                     (lambda () (model-session-reset! rt) (set! (full-rt-worker-ctx-live-kv-rev st) '()) (set! (full-rt-worker-ctx-live-kv-len st) 0)))))))
                           (set! t-prime-ms (quotient (max 0 (- (%now-us) tp0)) 1000))))
                        ((not (let ((c4 (full-rt-worker-ctx-c4-stack st))) (and (c4-rewriter-stack? c4) (c4-rewriter-stack-q4gpu-arena c4))))
                         (let* ((wtel (host-os-detailed-memory-telemetry))
                                (wmin (adaptive-ratio-mib (fxmax 2048 (host-memory-telemetry-total-ram-mib wtel)) 2500)))
                           (%feat idwr-span-stream spawn-weight-wiring-locked! st gguf (lambda () (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire))) %live-avail-ram-mb wmin %live-swap-pressure)))))))))
            ;; Yield Check 3: yield before DFlash safetensors load if live turn arrived
            (if (or yielded? (%should-yield?))
              (set! yielded? #t)
              ;; Phase 2c: Declarative aux-drafter DFlash attachment + 4-tok prime (mutually exclusive with MTP)
              (when (and dfp wplan (eq? (idwr-plan-aux-drafter-kind wplan) 'dflash-speculation))
                (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                  (when (%same-slot?)
                    (let* ((rt0   (full-rt-worker-ctx-rt st))
                           (prog0 (model-session-graph rt0))
                           (td0   (%now-us)))
                      (%full-rt-rpc-step! "warm-dflash" (lambda ()
                        (full-rt-wave-session-ensure-dflash! prog0 (make-metal-tape-encoder prog0) dfp rt0 mname)
                        (when (fx= (full-rt-worker-ctx-live-kv-len st) 0)
                          (dynamic-wind void
                            (lambda () (full-rt-wave-session-warm-prime-dflash! prog0 4))
                            (lambda () (full-rt-wave-session-reset-dflash! prog0))))))
                      (set! t-dflash-ms (quotient (max 0 (- (%now-us) td0)) 1000)))))))))))
    (host-os-detailed-memory-telemetry)
    (let* ((final-phase (%feat silence-warm finish-phase! %full-rt-silence-warm yielded?))
           (dt          (max 1 (- (%now-us) t0)))
           (rss         (quotient (host-os-port-footprint-kb) 1024)))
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
      (list slot vs dt rss final-phase))))

;; Opcode 28 (`+op-idwr-full-warm+`): thin RPC wrapper delegating single-flight
;; preemptible Silence Warm lifecycle to Yuanxu feature `(%feat silence-warm ...)`.
(def (full-rt-worker-handle-warm! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] warm error: " (host-console-error-port)) (display-exception e (host-console-error-port))
      (let* ((ebuf (string->utf8 (let ((os (open-output-string))) (display-exception e os) (get-output-string os))))
             (elen (fxmin 1024 (u8vector-length ebuf))))
        (%full-rt-rpc-step! "warm-error-reply" (lambda ()
          (%write-frame+payload! conn (%enc-frame +op-idwr-full-warm+ seq 2 (list 4 elen)) ebuf elen) (force-output conn)))))
    (lambda ()
      (let* ((slot   (max 1 (%get-u32 req 4)))
             (async? (not (fx= (%get-u32 req 5) 0)))
             (entry  (assv slot (.@ host profile-registry))))
        (if (not entry)
          (let* ((ebuf (string->utf8 (string-append "unknown worker slot=" (number->string slot) " (check KONTINUUM_MODELS_ROOT)"))))
            (%write-frame+payload! conn (%enc-frame +op-idwr-full-warm+ seq 2 (list 4 (u8vector-length ebuf))) ebuf (u8vector-length ebuf))
            (force-output conn))
          (let-values (((_act res)
                        (%feat silence-warm dispatch! %full-rt-silence-warm slot async?
                          (lambda () (%run-silence-warm-phases! host st slot entry close-moe-fn))
                          (lambda (ph)
                            (let* ((rt  (full-rt-worker-ctx-rt st))
                                   (vs  (if rt (model-session-vocab-size rt) 0))
                                   (rss (quotient (host-os-port-footprint-kb) 1024)))
                              (list slot vs 1 rss ph))))))
            (host-port-write-subu8vector! (%enc-frame +op-idwr-full-warm+ seq 1 res) 0 64 conn)
            (force-output conn)))))))

(def (full-rt-worker-handle-prefill! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] prefill error: " (host-console-error-port)) (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "prefill-error-reply" (lambda () (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn) (force-output conn))))
    (lambda ()
      (let* ((slot (max 1 (%get-u32 req 4))) (plen (%get-u32 req 5))
             (pbuf (if (> plen 0) (%read-exact-bytes conn plen) (make-u8vector 0)))
             (turns-str (if pbuf (utf8->string pbuf) "")) (entry (assv slot (.@ host profile-registry))))
        (if (not entry)
          (begin (host-console-displayln "[full-rt-worker] unknown slot=" slot (host-console-error-port))
                 (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn) (force-output conn))
          (begin
            (%feat silence-warm enter-live-turn! %full-rt-silence-warm)
            (try
              (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                (let* ((t0 (%now-us)) (gguf (list-ref (cdr entry) 1)))
                  (%ensure-slot-session-locked! host st slot gguf close-moe-fn)
                  (%ensure-slot-backend-locked! st (resolve-decode-strategy "tree-spec") #f)
                  (let-values (((ntoks _saved) (%feat idwr-span-stream begin-chat-lcp-locked! st turns-str)))
                    (let* ((rt (full-rt-worker-ctx-rt st)) (vs (model-session-vocab-size rt))
                           (dt (max 1 (- (%now-us) t0))) (rss (quotient (host-os-port-footprint-kb) 1024)))
                      (if (<= ntoks 0)
                        (begin (display (string-append "[full-rt-worker] begin-chat failed ntoks=" (number->string ntoks) "\n") (host-console-error-port))
                               (force-output (host-console-error-port))
                               (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn))
                        (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 1 (list slot vs ntoks dt rss)) 0 64 conn))
                      (force-output conn)))))
              (finally
                (%feat silence-warm leave-live-turn! %full-rt-silence-warm)))))))))

(def (%frt-refresh-open-breaker-locked!)
  (let ((cb (residency-wave-guard-circuit-breaker)))
    (when (and (residency-circuit-breaker? cb)
               (breaker-open-should-refresh-host-telemetry? (circuit-breaker-state (:- cb residency-breaker))))
      (circuit-breaker-refresh-host-telemetry! (:- cb residency-breaker)))))
(def (%frt-breaker-deny-detail)
  (let ((cb (residency-wave-guard-circuit-breaker)))
    (if (not (residency-circuit-breaker? cb)) "breaker=unbound"
      (let ((m (circuit-breaker-metrics (:- cb residency-breaker))))
        (string-append "state=" (symbol->string (cdr (assq 'state m))) " reason=" (symbol->string (cdr (assq 'trip-reason m)))
                       " avail=" (number->string (cdr (assq 'last-avail-mib m))) "MiB/trip=" (number->string (cdr (assq 'r-trip-mib m)))
                       "MiB sw=" (number->string (cdr (assq 'swapout-rate m))) " po=" (number->string (cdr (assq 'pageout-rate m)))
                       " burn=" (number->string (cdr (assq 'burn-rate-mib-s m))))))))
(def (full-rt-worker-handle-step! host st conn req seq)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] step error: " (host-console-error-port)) (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "step-error-reply" (lambda () (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn) (force-output conn))))
    (lambda ()
      (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
        (%feat idwr-span-stream drain-evict-locked! st)
        (%frt-refresh-open-breaker-locked!)
        (let ((rt (full-rt-worker-ctx-rt st)))
          (if (or (not rt) (not (residency-wave-budget-admit-gpu-wave? (residency-wave-guard-snapshot-budget))))
            (begin (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn) (force-output conn))
            (let* ((temp (exact->inexact (/ (%get-u32 req 4) 1000.0)))
                   (seed (%get-u32 req 5))
                   (in-tok (:- (model-session-next-input-tok rt) :fixnum))
                   (out-u8 (make-u8vector 256 0))
                   (out-u4 (make-u32vector 4 0))
                   (plen (:- (residency-wave-guard-execute!
                               (lambda () (model-session-next-piece! rt temp seed out-u8 out-u4))
                               (lambda (_d) -99) #f 'primary-gen)
                             :fixnum))
                   (rss (quotient (host-os-port-footprint-kb) 1024)))
              (if (< plen 0)
                (begin
                  (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn)
                  (force-output conn))
                (let ((hdr (%enc-frame +op-idwr-full-step+ seq 1
                             (list (u32vector-ref out-u4 0)
                                   (u32vector-ref out-u4 1)
                                   (u32vector-ref out-u4 2)
                                   (u32vector-ref out-u4 3)
                                   plen
                                   rss))))
                  (set! (full-rt-worker-ctx-live-kv-rev st)
                        (cons in-tok (full-rt-worker-ctx-live-kv-rev st)))
                  (set! (full-rt-worker-ctx-live-kv-len st)
                        (fx+ (full-rt-worker-ctx-live-kv-len st) 1))
                  (atomic-box-update! (.@ host step-cnt-box) (lambda (cur) (+ cur 1)))
                  (%write-frame+payload! conn hdr out-u8 plen)
                  (force-output conn))))))))))

;; Opcode 27 (`+op-idwr-full-stream+`): Zero-Bubble Persistent Single-TCP Burst Stream!
;; Supports `"span-first"` (`execute-span-turn-actor!` `'fast-abort` continuation kernel),
;; `"epistemic"` / `"forced-first"`, and modular `runtime/decode/` strategies with
;; zero-reset LCP KV+GDN multi-turn prefix reuse and adaptive residency circuit breaker!
(def (full-rt-worker-handle-stream! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] stream error: " (host-console-error-port))
      (display-exception e (host-console-error-port))
      (let* ((os   (open-output-string))
             (_    (display-exception e os))
             (emsg (get-output-string os))
             (ebuf (string->utf8 emsg))
             (elen (fxmin 1024 (u8vector-length ebuf)))
             (ecod (if (str-find-sub emsg "host-uma-acquire-model-lease!") 1 4)))
        (%full-rt-rpc-step! "stream-error-reply" (lambda ()
          (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq 2 (list ecod elen)) ebuf elen)
          (force-output conn)))))
    (lambda ()
      (let* ((slot      (max 1 (%get-u32 req 4)))
             (tlen      (%get-u32 req 5))
             (req-max   (max 1 (min 65536 (%get-u32 req 6))))
             (temp      (exact->inexact (/ (%get-u32 req 7) 1000.0)))
             (seed      (max 1 (%get-u32 req 8)))
             (slen      (%get-u32 req 9))
             (th-wire   (%get-u32 req 10))
             (effort-w  (%get-u32 req 11))
             (think-val (cond ((= th-wire 1) #t) ((= th-wire 2) #f) (else (current-enable-thinking?))))
             (tbuf      (if (> tlen 0) (%read-exact-bytes conn tlen) (make-u8vector 0)))
             (sbuf      (if (> slen 0) (%read-exact-bytes conn slen) (make-u8vector 0)))
             (turns-str (if tbuf (utf8->string tbuf) ""))
             (strat-nm  (if (and sbuf (> slen 0)) (utf8->string sbuf) "tree-spec"))
             (entry     (assv slot (.@ host profile-registry))))
        (if (not entry)
          (begin
            (host-port-write-subu8vector! (%enc-frame +op-idwr-full-stream+ seq 2 '(0)) 0 64 conn)
            (force-output conn))
          (let ((turn-rel? (make-atomic-fxbox 0)))
            (def (release-turn-once!)
              (if (fx= (atomic-fxbox-swap! turn-rel? 1 (memory-order acquire-release)) 0)
                (let-values (((_r nxt) (turn-release-once-next #f (:- (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) :fixnum))))
                  (atomic-fxbox-fetch-sub! %full-rt-active-turns 1 (memory-order acquire-release)) nxt)
                (:- (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) :fixnum)))
            (atomic-fxbox-fetch-add! %full-rt-active-turns 1 (memory-order acquire-release))
            (%feat silence-warm enter-live-turn! %full-rt-silence-warm)
            (try
              (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
            (let* ((t0        (%now-us))
                   (slot-pid  (list-ref (cdr entry) 0))
                   (gguf      (list-ref (cdr entry) 1))
                   (use-span? (or (string=? strat-nm "span-first") (string=? strat-nm "span")))
                   (strat     (with-catch (lambda (_) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (resolve-decode-strategy "tree-spec"))
                                          (lambda () (resolve-decode-strategy strat-nm)))))
              (%ensure-slot-session-locked! host st slot gguf close-moe-fn)
              ;; Ensure `IdwrRuntimeModuleGraph.` is published even for cold `/v1/chat/completions`
              ;; traffic that skipped `/v1/models/warm` (`RED-NEG-PRDV-83A`, O(1) Scheme math).
              (when (not (active-idwr-runtime-module-plan))
                (let* ((rt-c   (full-rt-worker-ctx-rt st))
                       (prog-c (and rt-c (model-session-graph rt-c)))
                       (pdrv-c (and prog-c (pre-wired-expert-slab-driver-for-prog prog-c))))
                  (when rt-c
                    (%resolve-and-publish-slot-module-plan! rt-c pdrv-c slot-pid gguf))))
              (let ((bk (%ensure-slot-backend-locked! st strat use-span?)))
              ;; `CB-ATOM-1` + `SB-31a/c`: Refresh an `'open` breaker BEFORE snapshot-denying
              ;; so cleared spikes self-heal into `'half-open`; emit structured telemetry on denial.
              (%frt-refresh-open-breaker-locked!)
              (if (not (residency-wave-budget-admit-gpu-wave? (residency-wave-guard-snapshot-budget)))
                (let* ((det (string-append "CB-ATOM-1 " (%frt-breaker-deny-detail)))
                       (db  (string->utf8 det)) (dl (fxmin 1024 (u8vector-length db))))
                  (display (string-append "[full-rt-worker] stream pre-turn breaker denied (" det ")\n") (host-console-error-port))
                  (force-output (host-console-error-port))
                  (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq 2 (list 2 dl)) db dl)
                  (force-output conn))
              (let ((topic-open? #f))
              (let ((c4-pre (full-rt-worker-ctx-c4-stack st))) (when (c4-rewriter-stack? c4-pre) (c4-rewriter-stack-on-turn-reset! c4-pre)))
              ;; Free-topic automatic `:gerbil-ascent` Remove & topic-recall Expand before prefill Layer 0.
              (let ((rt-pre (full-rt-worker-ctx-rt st)))
                (when rt-pre
                  (let* ((prog-pre (model-session-graph rt-pre))
                         (pdrv-pre (pre-wired-expert-slab-driver-for-prog prog-pre))
                         (dec-rk0  (wave-gov-residency-invariant-collapse-cert-rank
                                     (and pdrv-pre #t) #t 0
                                     (:- (.@ WaveExecutionGovernorSpec. prewired-decode-min-cert-rank) :fixnum)))
                         (pf-rk    (wave-gov-prefill-cert-rank (and pdrv-pre #t) dec-rk0)))
                    (when pdrv-pre
                      (cond
                        ((fx= pf-rk 0) (pre-wired-expert-slab-driver-set-certificate! pdrv-pre BoundedKlCert.))
                        ((fx= pf-rk 1) (pre-wired-expert-slab-driver-set-certificate! pdrv-pre ArgmaxInvariantCert.))
                        ((fx>= pf-rk 2) (pre-wired-expert-slab-driver-set-certificate! pdrv-pre ZeroUlpExactCert.))))
                    ;; SB-14: Never block live turn TTFT with synchronous 4.5s DFlash safetensors load (loaded in warm/quiescent).
                    (topic-lifecycle-begin-turn!
                      prog-pre turns-str (full-rt-worker-ctx-live-kv-len st)
                      tenant-domain: "worker-chat" slot-id: slot corpus-epoch: 1)
                    (set! topic-open? #t))))
              (let* ((tf0     (%now-us))
                     (rt-pre0 (full-rt-worker-ctx-rt st))
                     (em-st   (or (full-rt-worker-ctx-emmu-org-gql st) (let ((ns (%feat idwr-context-folding create-state))) (set! (full-rt-worker-ctx-emmu-org-gql st) ns) ns)))
                     (mseq0   (if rt-pre0 (:- (gpu-prog-max-seq (model-session-graph rt-pre0)) :fixnum) 8192))
                     (pe-box  #f)
                     (elen-fn (and rt-pre0
                                   (lambda (w)
                                     (let ((ids (model-session-encode-chat-tokens rt-pre0 w think-val)))
                                       (set! pe-box (vector w (and think-val #t) ids))
                                       (length ids))))))
                (let-values (((eff-turns _f-cnt _m-cnt) (%feat idwr-context-folding prepare-turns! em-st turns-str mseq0 elen-fn)))
                  (set! turns-str eff-turns)
                  (let* ((env-pf-raw  (getenv "KONTINUUM_PREFILL_TIMEOUT_MS" #f))
                         (pg-pre0     (and rt-pre0 (model-session-graph rt-pre0)))
                         (pdrv-pre0   (and pg-pre0 (pre-wired-expert-slab-driver-for-prog pg-pre0)))
                         (inram-pre?  (and pdrv-pre0 (pre-wired-expert-slab-driver-inram-strided? pdrv-pre0)))
                         (est-pf-toks (if (and (vector? pe-box) (list? (vector-ref pe-box 2)))
                                        (length (vector-ref pe-box 2))
                                        (string-length eff-turns)))
                         ;; NEVER enforce a hardcoded wall-clock prefill abort by default:
                         ;; healthy forward-progress prefill runs to completion (`pf-dl-ms = #f`)
                         ;; unless the caller explicitly sets `KONTINUUM_PREFILL_TIMEOUT_MS > 0`.
                         (base-pf-ms  (if (string? env-pf-raw)
                                        (oopp-prefill-default-timeout-ms)
                                        0.0))
                         (pf-budget-ms (oopp-prefill-effective-timeout-ms base-pf-ms est-pf-toks inram-pre?))
                         (tf-ms (quotient (max 0 (- (%now-us) tf0)) 1000))
                         (tl0   (%now-us)))
              (let-values (((ntoks saved-toks)
                            (let* ((rt0 (full-rt-worker-ctx-rt st))
                                   (pg0 (and rt0 (model-session-graph rt0)))
                                   (dfh (and pg0 (full-rt-wave-session-dflash-post-chunk-hook pg0)))
                                   (dfw (if pg0 (full-rt-wave-session-dflash-post-chunk-window pg0) 0))
                                   (pf-dl-ms (and (fl> pf-budget-ms 0.0)
                                                  (fl+ (fl* 1000.0 (:- (exact->inexact (host-clock-now-s)) :flonum)) pf-budget-ms))))
                              (parameterize ((current-enable-thinking? think-val)
                                             (current-oopp-prefill-deadline-ms pf-dl-ms)
                                             (current-preencoded-prompt-cache pe-box)
                                             (current-oopp-post-chunk-hook dfh)
                                             (current-oopp-post-chunk-tail-window dfw))
                                (%feat idwr-span-stream begin-chat-lcp-locked! st turns-str)))))
                (let* ((tl-ms (quotient (max 0 (- (%now-us) tl0)) 1000))
                       (ts0   (%now-us))
                       (rt   (full-rt-worker-ctx-rt st))
                       (prog (model-session-graph rt))
                       (_hs  (let ((c4-p (full-rt-worker-ctx-c4-stack st)))
                               (when (> ntoks 0) (full-rt-wave-session-sync-dflash-prefill! prog saved-toks))
                               (when (and (> ntoks 0) (c4-rewriter-stack? c4-p))
                                 (c4-rewriter-stack-sync-hologram-after-prefill! c4-p (make-metal-tape-encoder prog))
                                 (%feat idwr-span-stream sync-spine-anchors-locked! st slot saved-toks ntoks turns-str think-val)
                                 (%feat idwr-context-folding sync-anchors! (full-rt-worker-ctx-emmu-org-gql st) c4-p ntoks))))
                       (ts-ms (quotient (max 0 (- (%now-us) ts0)) 1000))
                       (_tlog (begin
                                (display (string-append "[turn-timing] slot=" (number->string slot)
                                                        " fold=" (number->string tf-ms) "ms"
                                                        " lcp_prefill=" (number->string tl-ms) "ms"
                                                        " saved=" (number->string saved-toks) "/" (number->string ntoks)
                                                        " sync=" (number->string ts-ms) "ms\n")
                                         (host-console-error-port))
                                (force-output (host-console-error-port))))
                       (vs   (model-session-vocab-size rt))
                       (dt   (max 1 (- (%now-us) t0)))
                       (rss0 (quotient (host-os-port-footprint-kb) 1024)))
                  (if (<= ntoks 0)
                    (begin
                      ;; `CB-ATOM-2`: Matched abort cleanup closes `topic-lifecycle` and
                      ;; aligns `DFlash` coordinates to `gpu-prog-pos` (`topicOpenDepth = 0`).
                      (when topic-open?
                        (topic-lifecycle-commit-turn! prog #f
                          sediment-path: (host-storage-path-expand "nd11-base-core-sediment.sexp" (path-directory gguf))
                          topic-sediment-path: (host-storage-path-expand "nd13-topic-sediment.sexp" (path-directory gguf))))
                      (when (fx= ntoks +oopp-prefill-rc-timeout+)
                        (set! (full-rt-worker-ctx-live-kv-rev st) '())
                        (set! (full-rt-worker-ctx-live-kv-len st) 0))
                      (full-rt-wave-session-rollback-dflash! prog (:- (gpu-prog-pos prog) :fixnum))
                      (display (string-append "[full-rt-worker] stream begin-chat failed ntoks=" (number->string ntoks) "\n") (host-console-error-port))
                      (force-output (host-console-error-port))
                      (cond
                        ((fx= ntoks +oopp-prefill-rc-timeout+)
                         (let* ((det (string-append "PREFILL_TIMEOUT: exceeded "
                                                    (number->string (inexact->exact (round pf-budget-ms)))
                                                    "ms prefill deadline (elapsed="
                                                    (number->string (quotient dt 1000))
                                                    "ms; aborted & rolled back cleanly)"))
                                (db  (string->utf8 det)) (dl (fxmin 1024 (u8vector-length db))))
                           (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq 2 (list 5 dl)) db dl)
                           (force-output conn)))
                        ((fx= ntoks -99)
                         (let* ((det (string-append "span-stream " (%frt-breaker-deny-detail)))
                                (db  (string->utf8 det)) (dl (fxmin 1024 (u8vector-length db))))
                           (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq 2 (list 2 dl)) db dl)
                           (force-output conn)))
                        (else
                         (host-port-write-subu8vector! (%enc-frame +op-idwr-full-stream+ seq 2 (list 3 (fxmax 0 (fx- 0 ntoks)))) 0 64 conn)
                         (force-output conn))))
                    (let* ((kv-rem       (fxmax 1 (fx- (fx- (:- (gpu-prog-max-seq prog) :fixnum)
                                                            (:- (gpu-prog-pos prog) :fixnum)) 1)))
                           (max-toks     (fxmax 1 (fxmin req-max kv-rem)))
                           (pos-before   (full-rt-worker-ctx-live-kv-len st))
                           (first-in-tok (:- (model-session-next-input-tok rt) :fixnum))
                           (emitted-rev  (make-atomic-box '()))
                           (out-u8   (make-u8vector 256 0))
                           (wave-buf (make-u8vector 24576 0))
                           (wave-pos (make-atomic-box 0))
                           (wave-rss (make-atomic-box rss0))
                           (step-box (make-atomic-box 0))
                           (broken?  (make-atomic-box #f))
                           (flush-wave!
                             (lambda ()
                               (let ((wlen (atomic-box-ref wave-pos)))
                                 (when (and (> wlen 0) (not (atomic-box-ref broken?)))
                                   (atomic-box-set! wave-pos 0)
                                   (with-catch
                                     (lambda (_) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (atomic-box-set! broken? #t))
                                     (lambda ()
                                       (host-port-write-subu8vector! wave-buf 0 wlen conn)
                                       (force-output conn))))))))
                      ;; 1. Send initial prefill ACK frame on the single open TCP stream
                      (host-port-write-subu8vector!
                        (%enc-frame +op-idwr-full-stream+ seq 1 (list slot vs ntoks dt rss0))
                        0 64 conn)
                      (force-output conn)
                      ;; 2. Stream tokens via Span-First, Epistemic, or K=1 StreamingNaturalFork + modular decode engine
                      (let* ((append-frame!
                              (lambda (tok-id buf off len (st-code +stream-status-token+))
                                (unless (atomic-box-ref broken?)
                                  (let* ((st-i (atomic-box-ref step-box)) (need (+ 64 len))
                                         (hdr  (%enc-frame +op-idwr-full-stream+ seq st-code (list tok-id st-i len (atomic-box-ref wave-rss)))))
                                    (atomic-box-set! step-box (+ st-i 1))
                                    (atomic-box-update! (.@ host step-cnt-box) (lambda (cur) (+ cur 1)))
                                    (when (> (+ (atomic-box-ref wave-pos) need) 24576) (flush-wave!))
                                    (unless (atomic-box-ref broken?)
                                      (let ((wo (atomic-box-ref wave-pos)))
                                        (subu8vector-move! hdr 0 64 wave-buf wo)
                                        (when (> len 0) (subu8vector-move! buf off (+ off len) wave-buf (+ wo 64)))
                                        (atomic-box-set! wave-pos (+ wo need))))))))
                             (emit-text-str! (lambda (txt) (%feat idwr-natural-fork emit-text! txt broken? (lambda (u8 off len) (append-frame! 0 u8 off len)) flush-wave!)))
                             (nf-box (make-atomic-box #f))
                             (tb-box (make-atomic-box (%feat idwr-natural-fork make-trigger-b-state prog turns-str max-toks temp think-val strat-nm)))
                             (gov-cfg (resolve-stream-cert-governance StreamCertGovernancePolicy.))
                             (span-pt? (and (stream-cert-governance-config-protect-thinking? gov-cfg) (not (%feat think-oopp allow-think-bkl?))))
                             (span-pc? (stream-cert-governance-config-protect-code-fence? gov-cfg))
                             (span-tr-box (make-atomic-box (make-initial-stream-span-tracker (and think-val span-pt?))))
                             (cb-box (make-atomic-box #f)) (tg-box (make-atomic-box #f)) (ans-cert-box (make-atomic-box #f))
                             (emit-token!
                              (lambda (tok-id)
                                (atomic-box-update! emitted-rev (lambda (cur) (cons tok-id cur)))
                                (let* ((plen  (if (atomic-box-ref broken?) 0 (model-session-decode-token->utf8! rt tok-id #f out-u8)))
                                       (piece (if (> plen 0) (utf8-decode-slice out-u8 0 plen) ""))
                                       (tg-cur (atomic-box-ref tg-box)))
                                  (let-values (((phase cl-now? eff-p)
                                                (if tg-cur
                                                  (%feat think-oopp classify-token! tg-cur tok-id piece)
                                                  (values 'content #f piece))))
                                    (when cl-now?
                                      (let ((cb-c (atomic-box-ref cb-box)) (ac (atomic-box-ref ans-cert-box)))
                                        (when (and cb-c ac) (entropy-certificate-bridge-reset! cb-c ac))))
                                    (unless (atomic-box-ref broken?)
                                      (when (> plen 0)
                                        (let* ((nxt-tr (stream-span-tracker-advance (atomic-box-ref span-tr-box) piece))
                                               (cb-cur (atomic-box-ref cb-box)))
                                          (atomic-box-set! span-tr-box nxt-tr)
                                          (when cb-cur (entropy-certificate-bridge-set-protected-span! cb-cur (stream-span-tracker-protected? nxt-tr span-pt? span-pc?)))
                                          (when (and (or (string=? strat-nm "natural-fork") (string=? strat-nm "mimo-fork"))
                                                     (atomic-box-ref tb-box))
                                            (%feat idwr-natural-fork observe-b1-token! (atomic-box-ref tb-box) tok-id piece))))
                                      (unless (eq? phase 'drop)
                                        (let ((st-c (if (eq? phase 'reasoning) +stream-status-reasoning+ +stream-status-token+)))
                                          (if (string=? eff-p piece)
                                            (append-frame! tok-id out-u8 0 plen st-c)
                                            (let ((eb (string->utf8 eff-p)))
                                              (append-frame! tok-id eb 0 (u8vector-length eb) st-c))))))))))
                             (use-pb? (or (string=? strat-nm "epistemic") (string=? strat-nm "forced-first")))
                             (use-ecc? (%feat idwr-nodecode-collapse strategy? strat-nm))
                             (tel-summary
                              (cond
                                (use-ecc? (%feat idwr-nodecode-collapse run-stream! rt prog bk strat-nm first-in-tok max-toks temp seed emit-text-str! emit-token! flush-wave!))
                                (use-span?
                                 (let-values (((tsum sp-brk?) (%feat idwr-span-stream run-span-first-stream! st bk conn seq +op-idwr-full-stream+ +stream-status-token+ %enc-frame %write-frame+payload! wave-buf out-u8 rss0 (.@ host step-cnt-box) max-toks temp seed)))
                                   (when sp-brk? (atomic-box-set! broken? #t)) tsum))
                                (use-pb?
                                 (let* ((prog (model-session-graph rt)) (tenc (make-metal-tape-encoder prog)) (guard (default-vsync-pre-wave-guard))
                                        (hooks (make-default-epistemic-hooks 2200000000 #f #f #f #f (lambda (toks-s32 n run-lm) (gpu-prog-sync-forced-span! prog tenc toks-s32 n run-lm)) #f (vsync-pre-wave-guard-bank guard)))
                                        (ep-tel (epistemic-decode-run! bk hooks (model-session-next-input-tok rt) (model-session-last-prompt-ids rt) max-toks temp seed (lambda (tk) (emit-token! tk) (flush-wave!)))))
                                   (vector (epistemic-decode-telemetry-tokens-emitted ep-tel) (fx+ (epistemic-decode-telemetry-l3-neural-waves ep-tel) (epistemic-decode-telemetry-lazy-kv-sync-waves ep-tel))
                                           (epistemic-decode-telemetry-tier0-forced-tokens ep-tel) (epistemic-decode-telemetry-l0-tlb-tokens ep-tel)
                                           (inexact->exact (round (* (epistemic-decode-telemetry-nsr ep-tel) 100.0))) (inexact->exact (round (epistemic-decode-telemetry-elapsed-ms ep-tel))))))
                                (else
                                 (let* ((tenc (make-metal-tape-encoder prog)) (c4 (full-rt-worker-ctx-c4-stack st))
                                        ;; Standard OpenAI chat streaming runs as ONE uninterrupted vLLM/SGLang-style
                                        ;; pass; mid-stream `idwr-natural-fork` is strictly opt-in via strategy name.
                                        (allow-nf? (or (string=? strat-nm "natural-fork") (string=? strat-nm "mimo-fork")))
                                        (pool (if allow-nf? (%feat idwr-natural-fork ensure-pool! (full-rt-worker-ctx-mimo-gdn-pool st)) (full-rt-worker-ctx-mimo-gdn-pool st)))
                                        (nf-a (and allow-nf? (%feat idwr-natural-fork try-trigger-a! rt prog tenc turns-str first-in-tok max-toks temp think-val strat-nm pool c4 emit-text-str!))))
                                   (set! (full-rt-worker-ctx-mimo-gdn-pool st) pool)
                                   (if (vector? nf-a)
                                     (begin (atomic-box-set! nf-box nf-a) (unless (vector-ref nf-a 11) (emit-text-str! (vector-ref nf-a 0))) (%feat idwr-natural-fork summary-vec nf-a 0 0 0.0 0 0 #f #f))
                                     (let* ((greedy? (fl<= temp 1e-4))
                                            (eng    (and (not greedy?) (make-decode-engine strat bk)))
                                            (pdrv-d (pre-wired-expert-slab-driver-for-prog prog))
                                            (inram-d? (and pdrv-d (pre-wired-expert-slab-driver-inram-strided? pdrv-d) #t))
                                            (coal-d?  (and pdrv-d (pre-wired-expert-slab-driver-coal-ready? pdrv-d) #t))
                                            (df-act?  (full-rt-wave-session-dflash-active? prog))
                                            (asym-wu? (and inram-d? df-act? coal-d?))
                                            (splan   (resolve-idwr-runtime-module-plan
                                                       inram-strided?: inram-d?
                                                       oopp-enabled?:  (and (oopp-prefill-enabled?) #t)))
                                            (rk->c  (lambda (rk) (cond ((fx>= rk 2) ZeroUlpExactCert.) ((fx= rk 1) ArgmaxInvariantCert.) (else BoundedKlCert.))))
                                            (caller-rk (stream-cert-governance-config-caller-floor-rank gov-cfg))
                                            (base-rk0 (wave-gov-residency-invariant-collapse-cert-rank
                                                        (and pdrv-d #t) #t 0
                                                        (fxmax caller-rk
                                                               (:- (.@ WaveExecutionGovernorSpec. prewired-decode-min-cert-rank) :fixnum))))
                                            (dec-rk0 (wavefront-inram-dflash-asymmetric-floor-rank inram-d? df-act? coal-d? caller-rk base-rk0))
                                            (wide-uma? (let ((pl (and pdrv-d (pre-wired-expert-slab-driver-pool pdrv-d))))
                                                         (or (not pdrv-d) inram-d? (not (pre-wired-pool-state? pl))
                                                             (live-slab-bridge-coupling-admissible? (pre-wired-pool-state-cap-per-layer pl) (pre-wired-pool-state-n-experts pl) 0 (:- (.@ ChatWaveConvergenceSpec. exact-min-cap-pct) :fixnum)))))
                                            (rec-min (if (gpu-prog-has-recurrent? prog) 1 0))
                                            (ans-rk (fxmax rec-min (if (and think-val (%feat think-oopp allow-think-bkl?) wide-uma? (not asym-wu?)) (fxmax dec-rk0 1) dec-rk0)))
                                            (tg     (%feat think-oopp create-stream-guard prog think-val ans-rk
                                                      (lambda (th?) (model-session-encode-chat-tokens rt (string-append (string (integer->char 1)) "user" (string (integer->char 2)) "hi") th?))
                                                      (lambda (toks) (model-session-decode-tokens->string rt toks))
                                                      reasoning-effort: effort-w))
                                            (dec-rk (fxmax rec-min (if think-val (%feat think-oopp prepare-phase-cert! tg) dec-rk0)))
                                            (dec-fl (rk->c dec-rk))
                                            (_sync  (when (and pdrv-d (or (not think-val) (fx> rec-min 0) asym-wu?)) (pre-wired-expert-slab-driver-set-certificate! pdrv-d dec-fl)))
                                            (dec-sl? (idwr-plan-decouple-slab-cert-bridge? splan think-val dec-rk0))
                                            (pdrv-cb (and pdrv-d (or asym-wu? (and (not dec-sl?) (or wide-uma? (fx>= dec-rk0 1)))) pdrv-d))
                                            (cb     (and (c4-rewriter-stack? c4)
                                                         (create-entropy-certificate-bridge caller-floor: dec-fl span-guard-cert: (rk->c (stream-cert-governance-config-span-guard-rank gov-cfg)) initial-protected-span?: (and think-val span-pt?) asym-root-exact?: asym-wu?
                                                           cs32-opt: (c4-rewriter-stack-active-certified-super32 c4) holo-opt: (c4-rewriter-stack-active-holographic-moe-corouter c4) tenc-opt: tenc slab-drv-opt: pdrv-cb)))
                                            (_tg (begin (atomic-box-set! tg-box tg) (atomic-box-set! ans-cert-box (rk->c ans-rk))))
                                            (tjb (%feat idwr-span-stream ensure-trace-jit-locked! st))
                                            (_tj (when eng (decode-engine-attach-trace-jit-bridge! eng tjb)))
                                            (_es (when (and eng (c4-rewriter-stack? c4)) (decode-engine-attach-entropy-sensor! eng (c4-rewriter-stack-active-logit-entropy-sensor c4))))
                                            (_cb (when cb (entropy-certificate-bridge-reset! cb dec-fl) (atomic-box-set! cb-box cb) (when eng (decode-engine-attach-cert-bridge! eng cb))))
                                            (hist-ids (let ((lrev (full-rt-worker-ctx-live-kv-rev st))) (if (pair? lrev) (reverse lrev) (model-session-last-prompt-ids rt))))
                                            (eos-ids (model-session-eos-ids rt))
                                            (run-pass!
                                              (lambda (tok0 hist0 rem0 sd0 sfn)
                                                (if greedy?
                                                  (full-rt-wave-session-run-stream! prog tenc tjb eos-ids tok0 hist0 rem0 emit-token! flush-wave! sfn (lambda () (atomic-box-ref broken?)) rt c4 tg (full-rt-worker-ctx-emmu-org-gql st) #f #f slot-pid cb)
                                                  (let-values (((obs-loop! loop-stop?) (full-rt-make-abliterated-loop-stopper slot-pid rt)))
                                                    (let ((t (decode-engine-run! eng tok0 hist0 rem0 temp sd0 (lambda (tk) (obs-loop! tk) (emit-token! tk)) flush-wave! #f (lambda () (or (sfn) (loop-stop?))))))
                                                      (vector (decode-telemetry-tokens-emitted t) (decode-telemetry-waves t) (decode-telemetry-draft-proposed t) (decode-telemetry-draft-accepted t) (decode-telemetry-elapsed-ms t))))))))
                                       (try
                                         (let* ((can-trigger-b?
                                                  (lambda ()
                                                    (and allow-nf?
                                                         (not (%feat think-oopp in-think-phase? tg))
                                                         (%feat idwr-natural-fork trigger-b-ready? (atomic-box-ref tb-box))
                                                         (let* ((st (full-rt-wave-session-stability-stats prog))
                                                                (lv (and (list? st)
                                                                         (or (fx> (cond ((assq 'escapes-used st) => cdr) (else 0)) 0)
                                                                             (fx> (cond ((assq 'vetoed-drafts-count st) => cdr) (else 0)) 0)))))
                                                           (fx> (shannon-bpat-safe-collapse-width (and st #t) lv 4) 1)))))
                                                (v0  (run-pass! first-in-tok hist-ids max-toks seed
                                                                (lambda () (or (can-trigger-b?) (%feat think-oopp force-close-ready? tg)))))
                                                (em0 (vector-ref v0 0)) (w0 (vector-ref v0 1)) (dp0 (vector-ref v0 2)) (da0 (vector-ref v0 3)) (ms0 (vector-ref v0 4))
                                                (tel2 (if (and (%feat think-oopp force-close-ready? tg) (not (atomic-box-ref broken?)) (fx> (fx- max-toks em0) 2))
                                                        (let-values (((cl-tok cl-n) (%feat think-oopp force-close! tg tenc emit-token!)))
                                                          (flush-wave!)
                                                          (if (and (fx>= cl-tok 0) (fx> cl-n 0))
                                                            (let* ((rem2 (fxmax 1 (fx- max-toks (fx+ em0 cl-n))))
                                                                   (_arm (atomic-box-set! tb-box (%feat idwr-natural-fork make-trigger-b-state prog turns-str rem2 temp #f strat-nm)))
                                                                   (v2   (run-pass! cl-tok (reverse (atomic-box-ref emitted-rev)) rem2 (+ seed 1000)
                                                                                    (lambda () (can-trigger-b?)))))
                                                              (vector (fx+ em0 (fx+ cl-n (vector-ref v2 0))) (fx+ w0 (fx+ 1 (vector-ref v2 1)))
                                                                      (fx+ dp0 (vector-ref v2 2)) (fx+ da0 (vector-ref v2 3)) (fl+ ms0 (vector-ref v2 4))))
                                                            #f))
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
                                             (begin (atomic-box-set! nf-box nf-b) (unless (vector-ref nf-b 11) (emit-text-str! (string-append "\n\n" (vector-ref nf-b 0))))
                                                    (%feat idwr-natural-fork summary-vec nf-b em-f w-f ms-f dp-f da-f egov cb))
                                             (vector em-f w-f dp-f da-f (inexact->exact (round (* av-f 100.0))) (inexact->exact (round ms-f)) egov cb)))
                                         (finally (%feat think-oopp finalize! tg)))))))))
                             (_kv-sync (unless (or use-span? use-ecc?) (%sync-stream-live-kv-locked! st pos-before first-in-tok (atomic-box-ref emitted-rev))))
                             (_tl-cmit (topic-lifecycle-commit-turn! prog (not (atomic-box-ref broken?))
                                         sediment-path: (host-storage-path-expand "nd11-base-core-sediment.sexp" (path-directory gguf))
                                         topic-sediment-path: (host-storage-path-expand "nd13-topic-sediment.sexp" (path-directory gguf))))
                             (eos-len (if (atomic-box-ref broken?) 0 (model-session-decode-token->utf8! rt 0 #t out-u8)))
                             (rss-end (quotient (host-os-port-footprint-kb) 1024)))
                        (%feat idwr-span-stream drain-evict-locked! st)
                        (flush-wave!)
                        (unless (atomic-box-ref broken?)
                          (when (> eos-len 0)
                            (with-catch
                              (lambda (_e) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (atomic-box-set! broken? #t) (void))
                              (lambda () (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq +stream-status-token+ (list 0 (atomic-box-ref step-box) eos-len rss-end)) out-u8 eos-len))))
                          (let* ((emitted-n (vector-ref tel-summary 0)) (em-rev (atomic-box-ref emitted-rev))
                                 (eos-hit? (and (pair? em-rev) (memv (car em-rev) (model-session-eos-ids rt))))
                                 (fr-code (if (and (not eos-hit?) (fx>= emitted-n max-toks)) 1 0))
                                 (egov-opt (and (fx>= (vector-length tel-summary) 7) (vector-ref tel-summary 6)))
                                 (cb-opt (and (fx>= (vector-length tel-summary) 8) (vector-ref tel-summary 7)))
                                 (meta-u8 (let-values (((adv tot cur res) (%feat idwr-span-stream wiring-stats st)) ((swp prs) (%live-swap-pressure)))
                                            (worker-collect-acceleration-json (full-rt-worker-ctx-c4-stack st) (full-rt-worker-ctx-trace-jit st) egov-opt adv tot cur res cb-opt swp prs (make-metal-tape-encoder prog) (atomic-box-ref nf-box) (full-rt-worker-ctx-spine-slab-ledger st) (topic-lifecycle-stats prog) (pre-wired-expert-slab-driver-for-prog prog) (%feat idwr-context-folding stats (full-rt-worker-ctx-emmu-org-gql st)) (full-rt-enabled-features) (full-rt-wave-session-stats prog) (full-rt-wave-session-dflash-stats prog) (full-rt-wave-session-stability-stats prog))))
                                 (meta-len (u8vector-length meta-u8)))
                            (%full-rt-rpc-step! "stream-done-reply" (lambda ()
                              (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq +stream-status-done+
                                (list emitted-n (vector-ref tel-summary 1) (vector-ref tel-summary 2) (vector-ref tel-summary 3) (vector-ref tel-summary 4) (vector-ref tel-summary 5) rss-end 0 fr-code meta-len)) meta-u8 meta-len)
                              (force-output conn)))
                            (when (fx= (release-turn-once!) 0)
                              (%feat idwr-natural-fork maybe-preload-quiescent!)
                              ;; SB-14-sound quiescent DFlash parity for cold `/v1/chat/completions` clients
                              ;; that never called `/v1/models/warm` (`quiescentColdStreamDflashAttachAdmissible`):
                              ;; zero live Turn-0 TTFT penalty, full Split-K DFlash on Turn-1+!
                              (when (not (full-rt-wave-session-dflash-stats prog))
                                (%full-rt-rpc-step! "quiescent-dflash" (lambda ()
                                  (let-values (((qplan qdfp)
                                                (%resolve-and-publish-slot-module-plan!
                                                  rt (pre-wired-expert-slab-driver-for-prog prog) slot-pid gguf)))
                                    (when (quiescent-cold-stream-dflash-attach-admissible?
                                            0
                                            (and (full-rt-wave-session-dflash-stats prog) #t)
                                            (eq? (idwr-plan-aux-drafter-kind qplan) 'dflash-speculation)
                                            (and qdfp #t))
                                      (full-rt-wave-session-ensure-dflash!
                                        prog (make-metal-tape-encoder prog) qdfp rt slot-pid))))))
                              (let-values (((swp prs) (%live-swap-pressure)))
                                (let ((af (%live-arena-floor-mb)))
                                  (%feat idwr-span-stream upgrade-arena-locked! st 0 (%live-avail-ram-mb) af swp prs (%slot-skip-certified-super32? prog))
                                  (let ((pdrv-q (pre-wired-expert-slab-driver-for-prog prog))
                                        (ap     (active-idwr-runtime-module-plan)))
                                    (when (and pdrv-q
                                               (not (pre-wired-expert-slab-driver-inram-strided? pdrv-q))
                                               (and ap (eq? (idwr-plan-stratum2-regime ap) 'overram-capsule-ring))
                                               (wave-gov-quiescent-promote-admissible? #t 0 prs))
                                      (pre-wired-expert-slab-driver-quiescent-promote! pdrv-q 4)))
                                  (unless (or (pre-wired-expert-slab-driver-for-prog prog) (let ((c4 (full-rt-worker-ctx-c4-stack st))) (and (c4-rewriter-stack? c4) (c4-rewriter-stack-q4gpu-arena c4))))
                                    (%feat idwr-span-stream resume-weight-wiring-locked! st (lambda () (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire))) %live-avail-ram-mb af %live-swap-pressure)))
                                (%feat silence-warm close-post-turn-resume! %full-rt-silence-warm slot 0
                                  (fxmax 0 (fx- (%feat silence-warm live-waiters %full-rt-silence-warm) 1))))))))))))))))))))
              (finally
                (%feat silence-warm leave-live-turn! %full-rt-silence-warm)
                (release-turn-once!)))))))))

;; Lightweight direct host for `moe-worker-main` handling all full-model Metal
;; chat / warm / No-Decode opcodes (`25..28`) without loading legacy sliding-MoE
;; or inline-router modules.
(def (make-full-rt-direct-host p-registry)
  (.o profile-registry: p-registry
      features:         FullRtWorkerFeatures.
      enabled-features: (full-rt-enabled-features)
      active-slot-box:  (make-atomic-box 0)
      swap-cnt-box:     (make-atomic-box 0)
      step-cnt-box:     (make-atomic-box 0)
      full-rt-state:    (make-full-rt-worker-state)))

(def (full-rt-direct-host-close! host)
  (let ((st (.@ host full-rt-state)))
    (when st
      (let ((rt (full-rt-worker-ctx-rt st)))
        (when rt (full-rt-wave-session-release! (model-session-graph rt))))
      (full-rt-worker-close! st)))
  (atomic-box-set! (.@ host active-slot-box) 0))

(def (full-rt-direct-dispatch-frame! host conn req op seq) => :boolean
  (let ((st (.@ host full-rt-state)))
    (cond
      ((fx= op +op-idwr-full-prefill+)
       (full-rt-worker-handle-prefill! host st conn req seq void) #t)
      ((fx= op +op-idwr-full-step+)
       (full-rt-worker-handle-step! host st conn req seq) #t)
      ((fx= op +op-idwr-full-stream+)
       (full-rt-worker-handle-stream! host st conn req seq void) #t)
      ((fx= op +op-idwr-full-warm+)
       (full-rt-worker-handle-warm! host st conn req seq void) #t)
      (else #f))))
