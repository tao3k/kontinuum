;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/interface :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor start-span-kernel-supervisor! stop-span-kernel-supervisor!)
        (only-in :tao3k/kontinuum/runtime/residency/features/span-serving-actors/turn-exec span-kernel-supervisor? execute-span-turn-actor! make-span-turn-request)
        (only-in :clan/poo/object .call .@) :tao3k/kontinuum/std/algorithms/suffix-automaton
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/prefix-lifecycle +dyadic-prefill-max-chunk+ full-rt-select-prefix-reuse-strategy full-rt-compute-async-prefetch-budget-mb)
        (only-in :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy breaker-open-should-refresh-host-telemetry?)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy trace-jit-slot-scope-valid?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy chat-context-multiturn-kv-reuse-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy wave-gov-snapshot-kv-coherent?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence live-prefill-gqa-anchor-split-needed? live-prefill-effective-chunk-cap)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-gg-batch-cap pre-wired-expert-slab-driver-staging)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging pre-wired-transient-staging? pre-wired-transient-staging-lumi-slab)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 lumi-nocache-slab lumi-nocache-slab? lumi-nocache-slab-surge-cap lumi-nocache-slab-q2-surge-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/rate-distortion-q3-surge-policy
                 rdq-calm-surge-gdn-snapshot-admissible?
                 rdq-recurrent-anchor-kv-coherent?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/decode-optimality-policy
                 shannon-bpat-inram-prefill-chunk-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-prefill-enabled?)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
                 current-structural-turn-envelope
                 ics-resolved-turn-envelope?
                 ics-resolved-turn-envelope-has-org-structure?
                 ics-resolved-turn-envelope-has-org-c4-layers?
                 ics-resolved-turn-envelope-verify-track
                 ics-resolved-turn-envelope-org-spine-spans
                 ics-resolved-turn-envelope-tenant-tag
                 ics-resolved-turn-envelope-anchor-digest
                 ics-resolved-turn-envelope-canonical-prefix-boundaries
                 ics-build-structural-turn-envelope)
        "weight-wiring-scheduler.ss" "../idwr-tape-prewarm/tape-prewarm.ss" "../idwr-natural-fork/natural-fork.ss" "spine-slab-ledger.ss" "structural-kv-trigger.ss" "org-layer-slab-actuator.ss" "../idwr-context-folding/context-folding.ss"
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
                 trace-jit-wave-bridge? create-trace-jit-wave-bridge trace-jit-bridge-set-eos-ids!)
        :tao3k/kontinuum/models/mtl-graph/registry :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-free-owned! c4-rewriter-stack-active-certified-super32 rewriter-stack-upgrade-deferred-arena!)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank? certified-super32-bank-acknowledge-prefix-rewind!)
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/serving-convergence-coordinator
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/core
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-file-exists? host-storage-file-size)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-current host-thread-join! host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update! atomic-fxbox-update! atomic-fxbox-try-transition!)
        "./span-stream-state.ss"
        "./span-stream-actuator.ss")

(export
  (struct-out full-rt-worker-ctx) make-full-rt-worker-state full-rt-worker-active? full-rt-worker-close!
  full-rt-worker-evict-prefix-cache! full-rt-worker-prefix-stats full-rt-worker-release-prefix-locked!
  full-rt-worker-drain-evict-locked! full-rt-select-prefix-reuse-strategy full-rt-worker-begin-chat-lcp-locked!
  full-rt-worker-sync-spine-anchors-locked! full-rt-worker-invalidate-trace-jit-locked!
  full-rt-worker-ensure-trace-jit-locked! full-rt-worker-cancel-and-drain-prefetch-locked!
  full-rt-worker-spawn-weight-wiring-locked! full-rt-worker-resume-weight-wiring-locked!
  full-rt-worker-wiring-stats full-rt-worker-upgrade-arena-locked! full-rt-worker-run-span-first-stream!
  current-preencoded-prompt-cache
  full-rt-prog-swa-ring-slack
  full-rt-span-cleanup-fault-count reset-full-rt-span-cleanup-fault-count!)


(def (full-rt-worker-close! st)
  (when (full-rt-worker-ctx? st)
    (using (w st :- full-rt-worker-ctx)
      (let ((prev-cb (atomic-box-swap! w.evict-cb-box #f (memory-order acquire-release))))
        (when (residency-circuit-breaker? prev-cb)
          (circuit-breaker-unregister-evict-hook!
            (:- prev-cb residency-breaker) w.evict-hook-id)))
      (.call w.conv-coord .clear-shadow-anchor!)
      (%with-frt-gate w
        (full-rt-worker-cancel-and-drain-prefetch-locked! w)
        (full-rt-worker-release-prefix-locked! w #f)
        (set! w.live-kv-rev '())
        (set! w.live-kv-len 0)
        (set! w.last-clean-pf-len 0)
        (when w.span-sup
          (when (span-kernel-supervisor? w.span-sup)
            (%full-rt-span-cleanup-step! "stop-span-sup" (lambda () (stop-span-kernel-supervisor! w.span-sup))))
          (set! w.span-sup #f))
        (when (c4-rewriter-stack? w.c4-stack)
          (let ((tenc (and w.rt (make-metal-tape-encoder (model-session-graph w.rt)))))
            (%full-rt-span-cleanup-step! "free-c4-stack" (lambda () (c4-rewriter-stack-free-owned! w.c4-stack tenc))))
          (set! w.c4-stack #f))
        (slot-spine-slab-ledger-clear! w.spine-slab-ledger)
        (structural-kv-pool-close! w.structural-kv (and w.rt (model-session-graph w.rt)))
        (slot-emmu-org-gql-close! w.emmu-org-gql) (set! w.emmu-org-gql #f)
        (slot-natural-fork-release-pool! w.mimo-gdn-pool)
        (set! w.mimo-gdn-pool #f)
        (set! w.actuator #f)
        (when w.rt
          (%full-rt-span-cleanup-step! "close-session" (lambda () (model-session-close! w.rt)))
          (set! w.rt #f))
        (set! w.active-slot 0)
        (set! w.backend #f)))))

(def (%frt-ack-super32-rewind! (w : full-rt-worker-ctx) (res-len : :fixnum)) => :void
  (let* ((c4   (full-rt-worker-ctx-c4-stack w))
         (cs32 (and (c4-rewriter-stack? c4)
                    (c4-rewriter-stack-active-certified-super32 c4))))
    (when (certified-super32-bank? cs32)
      (certified-super32-bank-acknowledge-prefix-rewind! cs32 res-len)))
  (void))

;; Zero-reset LCP KV+GDN multi-turn chat prefill inside `ResidencyWaveGuard`.
;; Returns `(values total-prompt-toks saved-toks)` or `(values -99 0)` on breaker denial.
(def (full-rt-prog-swa-ring-slack prog) => :fixnum
  (if (not prog)
    0
    (let ((nops (gpu-prog-op-count prog))
          (op   (make-u32vector 40 0))
          (min-s #x3FFFFFFF))
      (do ((i 0 (fx+ i 1))) ((fx>= i nops))
        (gpu-prog-read-op prog i op)
        (when (fx= (u32vector-ref op 0) +mg-op-gqa-attn+)
          (let ((kv-cap  (u32vector-ref op 28))
                (swa-win (u32vector-ref op 30)))
            (when (and (fx> kv-cap 0) (fx> swa-win 0))
              (set! min-s (fxmin min-s (fxmax 1 (fx- kv-cap swa-win))))))))
      (if (fx= min-s #x3FFFFFFF) 0 min-s))))

(def (full-rt-worker-begin-chat-lcp-locked! (w : full-rt-worker-ctx) (turns-str : :string))
  (full-rt-worker-drain-evict-locked! w)
  (let ((had-cb? (residency-circuit-breaker? (residency-wave-guard-circuit-breaker))))
    (%frt-sync-breaker-hook-locked! w)
    (let ((cb (residency-wave-guard-circuit-breaker)))
      (when (and had-cb?
                 (residency-circuit-breaker? cb)
                 (breaker-open-should-refresh-host-telemetry?
                   (circuit-breaker-state (:- cb residency-breaker))))
        (circuit-breaker-refresh-host-telemetry! (:- cb residency-breaker)))))
  (let ((budget (residency-wave-guard-snapshot-budget)))
    (if (not (residency-wave-budget-admit-gpu-wave? budget))
      (begin (let ((cb (residency-wave-guard-circuit-breaker))) (display (list '[span-stream-deny] 'pres (residency-wave-budget-pressure budget) 'cb (and (residency-circuit-breaker? cb) (circuit-breaker-state (:- cb residency-breaker)))) (host-console-error-port)) (newline (host-console-error-port)) (force-output (host-console-error-port))) (values -99 0))
      (let* ((rt        (full-rt-worker-ctx-rt w))
             (prog      (model-session-graph rt))
             (think?    (and (current-enable-thinking?) #t))
             (pids      (let ((pc (current-preencoded-prompt-cache)))
                          (if (and (vector? pc) (fx= (vector-length pc) 3)
                                   (eq? (vector-ref pc 1) think?)
                                   (string? (vector-ref pc 0))
                                   (string=? (vector-ref pc 0) turns-str)
                                   (list? (vector-ref pc 2)))
                            (vector-ref pc 2)
                            (model-session-encode-chat-tokens rt turns-str think?))))
             (n-pids    (length pids))
             (eph-tail  (if think?
                          (let ((v (full-rt-worker-ctx-eph-tail-th w)))
                            (if (fx>= v 0) v
                              (let ((c (:- (model-session-ephemeral-tail-len rt #t) :fixnum)))
                                (set! (full-rt-worker-ctx-eph-tail-th w) c) c)))
                          (let ((v (full-rt-worker-ctx-eph-tail-nt w)))
                            (if (fx>= v 0) v
                              (let ((c (:- (model-session-ephemeral-tail-len rt #f) :fixnum)))
                                (set! (full-rt-worker-ctx-eph-tail-nt w) c) c)))))
             (has-rec?  (and (gpu-prog-has-recurrent? prog) #t))
             (new-anc   (if (live-prefill-gqa-anchor-split-needed? has-rec?)
                          (fxmax 0 (fxmin (fx- n-pids 1) (fx- n-pids eph-tail)))
                          (fxmax 0 (fx- n-pids 1))))
             (bp0       (residency-wave-budget-pressure budget))
             (bp0-tier  (cond ((eq? bp0 'nominal) 0) ((eq? bp0 'critical) 2) (else 1)))
             (pdrv-pf0  (pre-wired-expert-slab-driver-for-prog prog))
             (inram-pf? (and pdrv-pf0 (pre-wired-expert-slab-driver-inram-strided? pdrv-pf0) #t))
             (surge-pf? (let ((stg0 (and pdrv-pf0 (pre-wired-expert-slab-driver-staging pdrv-pf0))))
                          (and (pre-wired-transient-staging? stg0)
                               (let ((ls0 (pre-wired-transient-staging-lumi-slab (:- stg0 pre-wired-transient-staging))))
                                 (and (lumi-nocache-slab? ls0)
                                      (or (fx> (lumi-nocache-slab-surge-cap (:- ls0 lumi-nocache-slab)) 0)
                                          (fx> (lumi-nocache-slab-q2-surge-cap (:- ls0 lumi-nocache-slab)) 0)))))))
             (tel-pf0   (and (fx= bp0-tier 1) (or inram-pf? surge-pf?) (host-os-detailed-memory-telemetry)))
             (os-prs0   (if tel-pf0 (host-memory-telemetry-kernel-pressure-level tel-pf0) 0))
             (os-swp0   (if tel-pf0 (host-memory-telemetry-swapout-pages-per-s tel-pf0) 0))
             ;; `RDQ-4`: Calm Elastic-Surge & In-RAM recurrent GDN snapshots (`~6 MiB`) stay
             ;; admissible under `'warn` iff OS pressure == 0 and swapout == 0 (fail-closed on `'critical`!).
             (nominal?  (rdq-calm-surge-gdn-snapshot-admissible? bp0-tier inram-pf? surge-pf? os-prs0 os-swp0))
             (cur-pos   (:- (gpu-prog-pos prog) :fixnum))
             (oopp-cmp? (and (gpu-prog-oopp-compacted? prog) #t))
             (clean-pf0 (full-rt-worker-ctx-last-clean-pf-len w))
             (live-ok?  (and (fx> (full-rt-worker-ctx-live-kv-len w) 0)
                             (fx= cur-pos (full-rt-worker-ctx-live-kv-len w))))
             (live-toks (if live-ok? (reverse (full-rt-worker-ctx-live-kv-rev w)) '()))
             (live-lcp  (if (and live-ok? (fx> n-pids 1))
                          (%frt-lcp-len live-toks pids (fx- n-pids 1))
                          0))
             (clen      (length (full-rt-worker-ctx-prefix-pf-toks w)))
             (mt-len    (length (full-rt-worker-ctx-mt-pf-toks w)))
             (sys-len   (length (full-rt-worker-ctx-sys-pf-toks w)))
             (sys-anc   (if (and has-rec? nominal?) (%frt-system-prefix-len rt turns-str think? pids n-pids) 0))
             (pf-ok?    (and (fx>= (full-rt-worker-ctx-prefix-slot-id w) 0)
                             (rdq-recurrent-anchor-kv-coherent?
                               live-ok? live-lcp clen has-rec? oopp-cmp? clean-pf0 cur-pos)
                             (%frt-prefix? (full-rt-worker-ctx-prefix-pf-toks w) pids)))
             (mt-ok?    (and (fx>= (full-rt-worker-ctx-mt-slot-id w) 0)
                             (rdq-recurrent-anchor-kv-coherent?
                               live-ok? live-lcp mt-len has-rec? oopp-cmp? clean-pf0 cur-pos)
                             (%frt-prefix? (full-rt-worker-ctx-mt-pf-toks w) pids)))
             (sys-ok?   (and has-rec? (fx>= (full-rt-worker-ctx-sys-slot-id w) 0) (fx> sys-len 0)
                             (%frt-prefix? (full-rt-worker-ctx-sys-pf-toks w) pids))))
        (let-values (((reuse-strat reuse-len)
                      (full-rt-select-prefix-reuse-strategy
                        n-pids clen (and pf-ok? (fx= clen (fx- n-pids 1))) pf-ok?
                        mt-len mt-ok? live-ok? (full-rt-worker-ctx-live-kv-len w) live-lcp has-rec?
                        swa-slack: (full-rt-prog-swa-ring-slack prog))))
          (let* ((kv-reuse-ok? (chat-context-multiturn-kv-reuse-admissible? (and (gpu-prog-oopp-compacted? prog) #t) n-pids (:- (gpu-prog-max-seq prog) :fixnum)))
                 (exact-sl? (and kv-reuse-ok? (eq? reuse-strat 'exact-slot))) (mt-sl? (and kv-reuse-ok? (eq? reuse-strat 'mt-slot)))
                 (live-ex?  (and kv-reuse-ok? (eq? reuse-strat 'live-exact))) (gqa-rw? (and kv-reuse-ok? (eq? reuse-strat 'gqa-rewind)))
                 (slot-ok?  (and kv-reuse-ok? (eq? reuse-strat 'prefix-slot))) (rl-slot (full-rt-worker-ctx-active-slot w))
                 (rl-ack    (full-rt-worker-ctx-prefix-evict-ack w))
                 (rl-evp?   (not (fx= (:- (atomic-fxbox-ref (full-rt-worker-ctx-prefix-evict-req-b w) (memory-order acquire)) :fixnum) rl-ack)))
                 (best-live (if (or (not kv-reuse-ok?) (eq? reuse-strat 'reset)) 0 (:- reuse-len :fixnum))) (wbox (make-atomic-box 0))
             (snap-sys!
                 (lambda ()
                   (when (and has-rec? nominal? (fx>= sys-anc 64) (fx< sys-anc n-pids)
                              (chat-context-multiturn-kv-reuse-admissible? (and (gpu-prog-oopp-compacted? prog) #t) n-pids (:- (gpu-prog-max-seq prog) :fixnum)))
                     (let* ((pool    (model-session-gdn-pool rt))
                            (old-sys (full-rt-worker-ctx-sys-slot-id w))
                            (nep     (fx+ (full-rt-worker-ctx-sys-slot-epoch w) 1))
                            (nsid    (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                                       (lambda ()
                                         (gdn-pool-alloc-and-snapshot-async!
                                           pool -1 nep (list-ref pids sys-anc))))))
                       (when (fx>= (:- nsid :fixnum) 0)
                         (when (fx>= old-sys 0)
                           (%full-rt-span-cleanup-step! "gdn-release-old-sys" (lambda () (gdn-pool-release-slot! pool old-sys))))
                         (set! (full-rt-worker-ctx-sys-slot-id w) (:- nsid :fixnum))
                         (set! (full-rt-worker-ctx-sys-slot-epoch w) nep)
                         (set! (full-rt-worker-ctx-sys-pf-toks w) (reverse (%frt-take-rev pids sys-anc))))))))
             (snap-mt!
                 (lambda ()
                   (when (and has-rec? nominal? (fx> new-anc 0) (fx> n-pids 1)
                              (chat-context-multiturn-kv-reuse-admissible? (and (gpu-prog-oopp-compacted? prog) #t) n-pids (:- (gpu-prog-max-seq prog) :fixnum)))
                   (let* ((pool   (model-session-gdn-pool rt))
                          (old-mt (full-rt-worker-ctx-mt-slot-id w))
                          (nep    (fx+ (full-rt-worker-ctx-mt-slot-epoch w) 1))
                          (nsid   (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                                    (lambda ()
                                      (gdn-pool-alloc-and-snapshot-async!
                                        pool -1 nep (list-ref pids new-anc))))))
                     (when (fx>= (:- nsid :fixnum) 0)
                       (when (fx>= old-mt 0)
                         (%full-rt-span-cleanup-step! "gdn-release-old-mt" (lambda () (gdn-pool-release-slot! pool old-mt))))
                       (set! (full-rt-worker-ctx-mt-slot-id w) (:- nsid :fixnum))
                       (set! (full-rt-worker-ctx-mt-slot-epoch w) nep)
                       (let ((atoks (reverse (%frt-take-rev pids new-anc))))
                         (set! (full-rt-worker-ctx-mt-pf-toks w) atoks)
                         (.call (full-rt-worker-ctx-conv-coord w) .record-live-anchor! atoks 0)))))))
             (res
              (residency-wave-guard-execute!
                (lambda ()
                  (let* ((pdrv-pf (pre-wired-expert-slab-driver-for-prog prog))
                         (inram?  (and pdrv-pf (pre-wired-expert-slab-driver-inram-strided? pdrv-pf)))
                         (bp      (residency-wave-budget-pressure budget))
                         (prs-lv  (cond ((eq? bp 'nominal) 0) ((eq? bp 'critical) 2) (else 1)))
                         (eff-nom (if inram? (fx<= prs-lv 1) nominal?))
                         (hi-cap  (shannon-bpat-inram-prefill-chunk-cap inram? prs-lv (:- (.@ ChatWaveConvergenceSpec. prefill-chunk-cap-prewired) :fixnum) (and (oopp-prefill-enabled?) #t)))
                         (gg-cap  (if inram? (pre-wired-expert-slab-driver-gg-batch-cap pdrv-pf) hi-cap))
                         (eff-cap (if inram?
                                    (if eff-nom (fxmax 64 (fxmin (fxmin hi-cap gg-cap) (fxmax 64 n-pids))) 64)
                                    (live-prefill-effective-chunk-cap (and pdrv-pf #t) eff-nom n-pids hi-cap)))
                         (sk-pool (full-rt-worker-ctx-structural-kv w))
                         (t-env   (or (current-structural-turn-envelope)
                                      (ics-build-structural-turn-envelope turns-str)))
                         (vtrack  (if (ics-resolved-turn-envelope? t-env)
                                    (ics-resolved-turn-envelope-verify-track t-env)
                                    'strict-bit-zero-ulp))
                         (sp-sps  (if (ics-resolved-turn-envelope? t-env)
                                    (ics-resolved-turn-envelope-org-spine-spans t-env)
                                    '()))
                         (org-anc-len (if (and (ics-resolved-turn-envelope? t-env)
                                               (ics-resolved-turn-envelope-has-org-structure? t-env))
                                        (structural-kv-compute-anchor-tok-len rt t-env think? pids n-pids)
                                        0))
                         (org-ttag (if (ics-resolved-turn-envelope? t-env)
                                     (ics-resolved-turn-envelope-tenant-tag t-env) 1))
                         (org-adig (if (ics-resolved-turn-envelope? t-env)
                                     (ics-resolved-turn-envelope-anchor-digest t-env) "")))
                  (with-structural-six-law-oopp
                    (lambda ()
                      (with-prefill-chunk-cap
                        eff-cap
                        (lambda ()
                          (let ((pool (model-session-gdn-pool rt)))
                            (slot-spine-slab-ledger-maybe-spill-branch!
                              (full-rt-worker-ctx-spine-slab-ledger w) prog pool rl-slot rl-slot rl-ack
                              nominal? live-ok? rl-evp? has-rec? eph-tail live-toks (full-rt-worker-ctx-live-kv-len w) live-lcp
                              (full-rt-worker-ctx-mt-slot-id w) (full-rt-worker-ctx-mt-slot-epoch w) (full-rt-worker-ctx-mt-pf-toks w) pids best-live
                              clean-pf-len: (full-rt-worker-ctx-last-clean-pf-len w))
                            ;; Tier B: Unified 5-Mode Structural Org+C4+EMUU-KV Section Assembly (Mode 1A / 2 / 3)
                            (let-values (((sk-ok? sk-tot sk-sv _sk-mode)
                                          (if (and eff-nom (not rl-evp?))
                                            (structural-kv-try-execute-turn!
                                              sk-pool rt prog t-env think? pids n-pids best-live has-rec?)
                                            (values #f 0 0 'cold-prefill))))
                              (if sk-ok?
                                (begin
                                  (%frt-ack-super32-rewind! w 0)
                                  (let ((dpf (fxmax 0 (fx- sk-tot sk-sv 1))))
                                    (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32))))
                                  (cons sk-tot sk-sv))
                                ;; Tier B2 / C: Native `:clan/poo` C4 Org Object-Layer Prefix (`P1..P4` hit on `P5` edit!),
                                ;; Origin-Aligned Stratum-0 `"EMKV2"` Anchor, or Spine Slab Ledger
                                (let-values (((c4-k _c4-lh _c4-lt)
                                              (if (and eff-nom (not rl-evp?)
                                                       (ics-resolved-turn-envelope? t-env)
                                                       (ics-resolved-turn-envelope-has-org-c4-layers? t-env))
                                                (org-layer-try-mount-longest-prefix!
                                                  sk-pool prog t-env pids n-pids best-live)
                                                (values 0 0 0))))
                                  (let* ((anc-k  (if (or (fx> c4-k 0) (not eff-nom) rl-evp? (fx<= org-anc-len best-live))
                                                   0
                                                   (structural-kv-try-mount-origin-anchor!
                                                     sk-pool prog org-ttag org-adig pids org-anc-len best-live)))
                                         (slab-k (if (or (fx> c4-k 0) (fx> anc-k 0))
                                                   0
                                                   (slot-spine-slab-ledger-try-restore-slab!
                                                     (full-rt-worker-ctx-spine-slab-ledger w) prog rl-slot rl-ack rl-evp?
                                                     pids n-pids best-live has-rec?))))
                                    (cond
                                       ((fx> c4-k 0)
                                        (%frt-ack-super32-rewind! w 0)
                                        (let ((dpf (fxmax 0 (fx- n-pids c4-k 1))))
                                          (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                          (let-values (((tot sv)
                                                        (org-layer-prefill-and-capture-boundaries!
                                                          sk-pool rt prog t-env think? pids n-pids c4-k new-anc
                                                          (and (fx> new-anc c4-k) snap-mt!))))
                                            (when (and (not has-rec?) eff-nom (fx> (:- tot :fixnum) 0))
                                              (org-layer-capture-completed-top! sk-pool prog t-env pids n-pids))
                                            (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                      ((fx> anc-k 0)
                                     (%frt-ack-super32-rewind! w 0)
                                     (let ((dpf (fxmax 0 (fx- n-pids anc-k 1))))
                                       (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                       (let-values (((tot sv) (model-session-continue-encoded-with-anchor!
                                                                rt pids anc-k new-anc (and (fx> new-anc anc-k) snap-mt!))))
                                         (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                    ((fx> slab-k 0)
                                     (structural-kv-pool-record-hit-mode! sk-pool 'emkv2-slab 0.0 0)
                                     (%frt-ack-super32-rewind! w 0)
                                     (let ((dpf (fxmax 0 (fx- n-pids slab-k 1))))
                                       (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                       (let-values (((tot sv) (model-session-continue-encoded-with-anchor!
                                                                rt pids slab-k new-anc (and (fx> new-anc slab-k) snap-mt!))))
                                         (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                    (exact-sl?
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     (let-values (((rc _rp _re _rt)
                                                   (gdn-pool-restore-slot-async!
                                                     pool (full-rt-worker-ctx-prefix-slot-id w) 0
                                                     (full-rt-worker-ctx-prefix-slot-epoch w))))
                                       (if (fx= (:- rc :fixnum) 0)
                                         (begin
                                           (%frt-ack-super32-rewind! w clen)
                                           (atomic-box-set! wbox 0)
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids clen clen #f)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum))))
                                         (begin
                                           (full-rt-worker-release-prefix-locked! w #f)
                                           (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                                    (mt-sl?
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     (let-values (((rc _rp _re _rt)
                                                   (gdn-pool-restore-slot-async!
                                                     pool (full-rt-worker-ctx-mt-slot-id w) 0
                                                     (full-rt-worker-ctx-mt-slot-epoch w))))
                                       (if (fx= (:- rc :fixnum) 0)
                                         (let ((dpf (fxmax 0 (fx- n-pids mt-len 1))))
                                           (%frt-ack-super32-rewind! w mt-len)
                                           (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                           (let-values (((tot sv)
                                                         (model-session-continue-encoded-with-anchor!
                                                           rt pids mt-len new-anc (and (fx> new-anc mt-len) snap-mt!))))
                                             (cons (:- tot :fixnum) (:- sv :fixnum))))
                                         (begin
                                           (full-rt-worker-release-prefix-locked! w #f)
                                           (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                                    ((or live-ex? gqa-rw?)
                                     (let ((dred-evc (if (and (not has-rec?) eff-nom)
                                                       (org-layer-evict-superseded-on-live-prefix!
                                                         sk-pool t-env pids live-lcp)
                                                       0)))
                                       (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 dred-evc))
                                     (when gqa-rw?
                                       (gpu-prog-set-pos! prog live-lcp)
                                       (%frt-ack-super32-rewind! w live-lcp))
                                     ;; Zero-extra-GEMM capture of completed C4 POO round layer at `live-lcp`
                                     ;; so interleaved multi-operator switches restore ALL prior rounds in 1 CB!
                                     (when (and (not has-rec?) eff-nom
                                                (ics-resolved-turn-envelope? t-env)
                                                (ics-resolved-turn-envelope-has-org-c4-layers? t-env))
                                       (org-layer-capture-live-boundary!
                                         sk-pool rt prog t-env think? pids n-pids live-lcp))
                                     (let ((dpf (fxmax 0 (fx- n-pids live-lcp 1))))
                                       (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                       (let-values (((tot sv)
                                                     (if (and (not has-rec?) eff-nom
                                                              (ics-resolved-turn-envelope? t-env)
                                                              (pair? (ics-resolved-turn-envelope-canonical-prefix-boundaries t-env)))
                                                       (org-layer-prefill-and-capture-boundaries!
                                                         sk-pool rt prog t-env think? pids n-pids live-lcp new-anc
                                                         (and (fx> new-anc live-lcp) snap-mt!))
                                                       (model-session-continue-encoded-with-anchor!
                                                         rt pids live-lcp new-anc (and (fx> new-anc live-lcp) snap-mt!)))))
                                         (when (and (not has-rec?) eff-nom (fx> (:- tot :fixnum) 0)
                                                    (ics-resolved-turn-envelope? t-env)
                                                    (ics-resolved-turn-envelope-has-org-c4-layers? t-env))
                                           (org-layer-capture-completed-top! sk-pool prog t-env pids n-pids))
                                         (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                    (slot-ok?
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     (let-values (((rc _rp _re _rt)
                                                   (gdn-pool-restore-slot-async!
                                                     pool (full-rt-worker-ctx-prefix-slot-id w) 0
                                                     (full-rt-worker-ctx-prefix-slot-epoch w))))
                                       (if (fx= (:- rc :fixnum) 0)
                                         (let ((dpf (fxmax 0 (fx- n-pids clen 1))))
                                           (%frt-ack-super32-rewind! w clen)
                                           (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                           (let-values (((tot sv)
                                                         (model-session-continue-encoded-with-anchor!
                                                           rt pids clen new-anc (and (fx> new-anc clen) snap-mt!))))
                                             (cons (:- tot :fixnum) (:- sv :fixnum))))
                                         (begin
                                           (full-rt-worker-release-prefix-locked! w #f)
                                           (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                                    ((and sys-ok? kv-reuse-ok? (fx> sys-len best-live))
                                     (structural-kv-pool-record-hit-mode! sk-pool 'mode-0-prefix 0.0 0)
                                     ;; `SB-56d` (`RED-NEG-SB-71`): Restore ~6 MiB system-boundary GDN snapshot!
                                     (let-values (((rc _rp _re _rt)
                                                   (gdn-pool-restore-slot-async!
                                                     pool (full-rt-worker-ctx-sys-slot-id w) 0
                                                     (full-rt-worker-ctx-sys-slot-epoch w))))
                                       (if (fx= (:- rc :fixnum) 0)
                                         (let ((dpf (fxmax 0 (fx- n-pids sys-len 1))))
                                           (%frt-ack-super32-rewind! w sys-len)
                                           (atomic-box-set! wbox (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                           (let-values (((tot sv)
                                                         (model-session-continue-encoded-with-anchor!
                                                           rt pids sys-len new-anc (and (fx> new-anc sys-len) snap-mt!))))
                                             (cons (:- tot :fixnum) (:- sv :fixnum))))
                                         (begin
                                           (full-rt-worker-release-prefix-locked! w #f)
                                           (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                           (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                             (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                                    (else
                                     (structural-kv-pool-record-hit-mode! sk-pool 'cold-prefill 0.0 0)
                                     (full-rt-worker-release-prefix-locked! w #f sys-ok?)
                                     (atomic-box-set! wbox (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                     (cond
                                       ((and has-rec? nominal? (not sys-ok?) (fx>= sys-anc 64) (fx< sys-anc new-anc))
                                        (let ((sys-sub (reverse (%frt-take-rev pids (fx+ sys-anc 1)))))
                                          (let-values (((s-tot _s-sv) (model-session-continue-encoded-with-anchor! rt sys-sub 0 sys-anc snap-sys!)))
                                            (if (fx<= (:- s-tot :fixnum) 0)
                                              (cons (:- s-tot :fixnum) 0)
                                              (let-values (((tot _sv) (model-session-continue-encoded-with-anchor! rt pids sys-anc new-anc snap-mt!)))
                                                (cons (:- tot :fixnum) 0))))))
                                       ;; Capture origin-aligned `"EMKV2"` checkpoints at `:clan/poo` C4 Org layer boundaries (0 extra GEMM!)
                                       ((and (not has-rec?) eff-nom
                                             (ics-resolved-turn-envelope? t-env)
                                             (ics-resolved-turn-envelope-has-org-c4-layers? t-env))
                                        (let-values (((tot sv)
                                                      (org-layer-prefill-and-capture-boundaries!
                                                        sk-pool rt prog t-env think? pids n-pids 0 new-anc snap-mt!)))
                                          (when (fx> (:- tot :fixnum) 0)
                                            (org-layer-capture-completed-top! sk-pool prog t-env pids n-pids))
                                          (cons (:- tot :fixnum) (:- sv :fixnum))))
                                       ((and (not has-rec?) eff-nom (fx>= org-anc-len 32) (fx< org-anc-len new-anc))
                                        (let* ((anc-toks (reverse (%frt-take-rev pids org-anc-len)))
                                               (snap-anc!
                                                 (lambda ()
                                                   (structural-kv-capture-origin-anchor!
                                                     sk-pool prog org-ttag org-adig anc-toks org-anc-len))))
                                          (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 org-anc-len snap-anc!)))
                                            (cons (:- tot :fixnum) (:- sv :fixnum)))))
                                       (else
                                        (let-values (((tot sv) (model-session-continue-encoded-with-anchor! rt pids 0 new-anc snap-mt!)))
                                          (cons (:- tot :fixnum) (:- sv :fixnum)))))))))))))))
                    verify-track: vtrack n-pids: n-pids org-spine-spans: sp-sps
                    has-structural-org?: (and (ics-resolved-turn-envelope? t-env)
                                              (or (ics-resolved-turn-envelope-has-org-structure? t-env)
                                                  (ics-resolved-turn-envelope-has-org-c4-layers? t-env))))))
                (lambda (_deny) (cons -99 0))
                #f 'primary-gen #f wbox))
             (ntok (:- (car res) :fixnum))
             (sv   (:- (cdr res) :fixnum)))
        (when (fx> ntok 0)
          (let* ((opids (model-session-last-prompt-ids rt))
                 (olen  (if (list? opids) (length opids) 0)))
            (if (fx> olen 1)
              (begin
                (set! (full-rt-worker-ctx-live-kv-rev w) (%frt-take-rev opids (fx- olen 1)))
                (set! (full-rt-worker-ctx-live-kv-len w) (fx- olen 1))
                (set! (full-rt-worker-ctx-last-clean-pf-len w) (fxmax 0 (fx- olen (fxmax 1 eph-tail)))))
              (begin
                (set! (full-rt-worker-ctx-live-kv-rev w) '())
                (set! (full-rt-worker-ctx-live-kv-len w) 0)
                (set! (full-rt-worker-ctx-last-clean-pf-len w) 0)))
            (if (fx> sv 0)
              (begin
                (set! (full-rt-worker-ctx-prefix-hits w) (fx+ (full-rt-worker-ctx-prefix-hits w) 1))
                (set! (full-rt-worker-ctx-prefix-saved w) (fx+ (full-rt-worker-ctx-prefix-saved w) sv)))
              (when (and nominal? (list? opids) (fx> olen 1)
                         (chat-context-multiturn-kv-reuse-admissible? (and (gpu-prog-oopp-compacted? prog) #t) olen (:- (gpu-prog-max-seq prog) :fixnum)))
                (let* ((pool   (model-session-gdn-pool rt))
                       (old-ex (full-rt-worker-ctx-prefix-slot-id w))
                       (nep    (fx+ (full-rt-worker-ctx-prefix-slot-epoch w) 1))
                       (sid    (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                                 (lambda ()
                                   (gdn-pool-alloc-and-snapshot-async!
                                     pool -1 nep (:- (model-session-next-input-tok rt) :fixnum))))))
                  (when (fx>= (:- sid :fixnum) 0)
                    (when (fx>= old-ex 0)
                      (%full-rt-span-cleanup-step! "gdn-release-old-prefix" (lambda () (gdn-pool-release-slot! pool old-ex))))
                    (set! (full-rt-worker-ctx-prefix-slot-id w) (:- sid :fixnum))
                    (set! (full-rt-worker-ctx-prefix-slot-epoch w) nep)
                    (let ((ptoks (reverse (%frt-take-rev opids (fx- olen 1)))))
                      (set! (full-rt-worker-ctx-prefix-pf-toks w) ptoks)
                      (.call (full-rt-worker-ctx-conv-coord w) .record-live-anchor! ptoks 0))))))))
        (full-rt-worker-drain-evict-locked! w)
        (values ntok sv)))))))
