;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Transport-Agnostic IDWR Worker Slot Core: Telemetry Probes, Breaker
;;; Guards, Session Lifecycle, Plan Resolution, Backend Setup & Live KV Sync
;;; (`runtime/residency/features/idwr-mesh/full-rt-slot-orchestrator-core.ss`).
;;;
;;; Strictly ZERO TCP/socket/wire-framing/opcode coupling, ZERO `server/`
;;; imports, ZERO hardcoded machine constants, ZERO C/FFI.

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .@ .call)
        "full-rt-feature-assembly.ss"
        "runtime-module-graph.ss"
        (only-in :tao3k/kontinuum/models/mtl-graph/compiler *mtp-shared-mmap-min-avail-mib*)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-mtp-draft-fn model-session-mtp-advance!
                 model-session-graph model-session-eos-ids
                 model-session-close! open-model-session)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 slab-pool-warm-stage-amx?)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-set-pos! gpu-prog-has-recurrent?
                 gpu-program-weight-dtypes gpu-program-n-weights)
        (only-in :tao3k/kontinuum/std/decoding/objects kv-sync-aligned-pos)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-quiescent-promote-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-staging
                 pre-wired-expert-slab-driver-quiescent-promote!
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-layers pre-wired-expert-slab-driver-dense-bytes
                 pre-wired-slab-layer-gu-stride pre-wired-slab-layer-up-stride
                 pre-wired-slab-layer-dn-stride pre-wired-slab-layer-n-experts
                 pre-wired-slab-layer-top-k pre-wired-expert-slab-driver-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging? pre-wired-transient-staging-lumi-slab)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab lumi-nocache-slab?)
        (only-in :tao3k/kontinuum/runtime/wavefront/ontology-intent-hot-loader
                 ontology-intent-loader-for-prog)
        (only-in :tao3k/kontinuum/runtime/wavefront/ontology-session-surge-lease
                 ontology-session-surge-quiescent-tick!
                 ontology-session-surge-close!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile model-profile-dflash-dir)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? create-c4-rewriter-stack
                 c4-rewriter-stack-attach-live-four-dim!
                 rewriter-stack-upgrade-deferred-arena!
                 c4-rewriter-stack-q4gpu-arena
                 c4-rewriter-stack-free-owned!)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner oopp-prefill-enabled?)
        "wave-session-runner.ss"
        (only-in "../idwr-span-stream/span-stream.ss"
                 full-rt-worker-ctx full-rt-worker-ctx-rt full-rt-worker-ctx-rt-set!
                 full-rt-worker-ctx-active-slot full-rt-worker-ctx-active-slot-set!
                 full-rt-worker-ctx-backend full-rt-worker-ctx-backend-set!
                 full-rt-worker-ctx-live-kv-rev full-rt-worker-ctx-live-kv-rev-set!
                 full-rt-worker-ctx-live-kv-len full-rt-worker-ctx-live-kv-len-set!
                 full-rt-worker-ctx-c4-stack full-rt-worker-ctx-c4-stack-set!
                 full-rt-worker-ctx-actuator full-rt-worker-ctx-actuator-set!
                 full-rt-worker-ctx-mimo-gdn-pool full-rt-worker-ctx-mimo-gdn-pool-set!
                 full-rt-worker-ctx-emmu-org-gql full-rt-worker-ctx-emmu-org-gql-set!)
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/engine make-actuator-decode-backend)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/core
                 residency-wave-guard-circuit-breaker)
        (only-in :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy
                 breaker-open-should-refresh-host-telemetry?)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
                 residency-circuit-breaker? residency-breaker circuit-breaker-state
                 circuit-breaker-refresh-host-telemetry! circuit-breaker-metrics)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-available-ram-bytes host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib host-memory-telemetry-gpu-working-set-cap-mib
                 host-memory-telemetry-effective-avail-mib host-memory-telemetry-swap-used-mib
                 host-memory-telemetry-swapout-pages-per-s
                 host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-file-exists? host-storage-file-size host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  full-rt-slot-now-us
  full-rt-live-avail-ram-mb
  full-rt-live-swap-pressure
  full-rt-live-arena-floor-mb
  full-rt-resolve-session-max-seq
  %live-delta-swapouts
  full-rt-slot-skip-certified-super32?
  full-rt-slot-phase1-allow-sync-pack?
  full-rt-ensure-slot-session-locked!
  full-rt-resolve-and-publish-slot-module-plan!
  full-rt-slot-resolved-dflash-path
  full-rt-slot-maybe-attach-dflash-immediate!
  full-rt-ensure-slot-backend-locked!
  full-rt-sync-stream-live-kv-locked!
  full-rt-refresh-open-breaker-locked!
  full-rt-breaker-deny-detail
  full-rt-post-turn-quiescent-maintenance!)

(declare (block) (standard-bindings) (extended-bindings))

(defrules %feat ()
  ((_ feat-slot member-slot arg ...)
   ((.@ (.@ FullRtWorkerFeatures. feat-slot) member-slot) arg ...)))

(def (full-rt-slot-now-us)
  (inexact->exact (round (* (host-clock-now-s) 1000000.0))))

(def (full-rt-live-avail-ram-mb) => :fixnum
  (let ((b (host-hw-available-ram-bytes)))
    (if (and (integer? b) (> b 0))
      (:- (quotient b 1048576) :fixnum)
      (fxmax 512 (host-memory-telemetry-effective-avail-mib (host-os-detailed-memory-telemetry))))))

(def (full-rt-live-swap-pressure)
  (let ((t (host-os-detailed-memory-telemetry)))
    (values (host-memory-telemetry-swap-used-mib t)
            (host-memory-telemetry-kernel-pressure-level t))))

(def (full-rt-live-arena-floor-mb) => :fixnum
  (adaptive-arena-floor-mib))

(def (full-rt-resolve-session-max-seq) => :fixnum
  (let* ((av   (full-rt-live-avail-ram-mb))
         (lbud (ewm.resolve-active-lumi-rss-budget-mib))
         (eff  (if (fx> lbud 0) (fxmin av lbud) av)))
    (:- (%feat idwr-context-folding resolve-max-seq eff) :fixnum)))

(def %orch-last-swap-mib-box (make-atomic-fxbox -1))
(def +full-rt-slot-dflash-meta+ (make-concurrent-table 8 eq? eq?-hash))

(def (full-rt-slot-resolved-dflash-path prog)
  (let (ent (and prog (concurrent-table-ref +full-rt-slot-dflash-meta+ prog #f)))
    (and (vector? ent) (vector-ref ent 0))))

;; Immediate `.kdfl` DFlash attach before Turn 1 prefill (`TTP-4a`):
;; only fires when fast `.kdfl` cache exists, calm UMA, and plan selects DFlash.
(def (full-rt-slot-maybe-attach-dflash-immediate!
       (st : full-rt-worker-ctx) rt prog slot-pid step-fn) => :boolean
  (let (ent (and prog (concurrent-table-ref +full-rt-slot-dflash-meta+ prog #f)))
    (if (not (and rt prog (vector? ent)))
      #f
      (let ()
        (def dfp        (vector-ref ent 0))
        (def fast-kdfl? (vector-ref ent 1))
        (def plan-df?   (vector-ref ent 2))
        (def esd-ok?    (vector-ref ent 3))
        (def act?       (and (full-rt-wave-session-dflash-stats prog) #t))
        (def tel        (host-os-detailed-memory-telemetry))
        (def prs        (host-memory-telemetry-kernel-pressure-level tel))
        (def swp        (host-memory-telemetry-swapout-pages-per-s tel))
        (if (and (string? dfp)
                 (ewm.ttp-live-http-dflash-attach-admissible?
                   act? plan-df? fast-kdfl? esd-ok? prs swp))
          (begin
            (step-fn "immediate-kdfl-dflash"
              (lambda ()
                (full-rt-wave-session-ensure-dflash!
                  prog (make-metal-tape-encoder prog) dfp rt slot-pid #f
                  c4-opt: (full-rt-worker-ctx-c4-stack st))))
            (and (full-rt-wave-session-dflash-stats prog) #t))
          #f)))))

(def (%live-delta-swapouts (cur-swp : :fixnum)) => :fixnum
  (let ((prev (atomic-fxbox-swap! %orch-last-swap-mib-box cur-swp (memory-order acquire-release))))
    (if (fx< prev 0) 0 (fxmax 0 (fx- cur-swp prev)))))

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

(def (full-rt-slot-skip-certified-super32? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and pdrv
         (or (pre-wired-expert-slab-driver-inram-strided? pdrv)
             (let ((stg (pre-wired-expert-slab-driver-staging pdrv)))
               (and (pre-wired-transient-staging? stg)
                    (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg)))))
         #t)))

;; Lean-bound Phase-1 synchronous `Q4GpuWeightArena` pack admission:
;; admits dense models (`has-pdrv? = #f`) and In-RAM Strided MoE (`inram-strided? = #t`)
;; when quiescent (`active-turns == 0`), while strictly rejecting Over-RAM MoE.
(def (full-rt-slot-phase1-allow-sync-pack?
       (has-pdrv? : :boolean)
       (inram-strided? : :boolean)
       (active-turns : :fixnum)) => :boolean
  (and (or (not has-pdrv?) inram-strided?)
       (fx= active-turns 0)))

(def (full-rt-refresh-open-breaker-locked!)
  (let ((cb (residency-wave-guard-circuit-breaker)))
    (when (and (residency-circuit-breaker? cb)
               (breaker-open-should-refresh-host-telemetry? (circuit-breaker-state (:- cb residency-breaker))))
      (circuit-breaker-refresh-host-telemetry! (:- cb residency-breaker)))))

(def (full-rt-breaker-deny-detail)
  (let ((cb (residency-wave-guard-circuit-breaker)))
    (if (not (residency-circuit-breaker? cb))
      "breaker=unbound"
      (let ((m (circuit-breaker-metrics (:- cb residency-breaker))))
        (string-append "state=" (symbol->string (cdr (assq 'state m)))
                       " reason=" (symbol->string (cdr (assq 'trip-reason m)))
                       " avail=" (number->string (cdr (assq 'last-avail-mib m)))
                       "MiB/trip=" (number->string (cdr (assq 'r-trip-mib m)))
                       "MiB sw=" (number->string (cdr (assq 'swapout-rate m)))
                       " po=" (number->string (cdr (assq 'pageout-rate m)))
                       " burn=" (number->string (cdr (assq 'burn-rate-mib-s m))))))))

(def (full-rt-ensure-slot-session-locked!
       host (st : full-rt-worker-ctx) (slot : :fixnum) gguf close-moe-fn
       silence-ctrl step-fn)
  (let ((cur-slot (full-rt-worker-ctx-active-slot st))
        (cur-rt   (full-rt-worker-ctx-rt st)))
    ;; Strict single-active-big-model invariant (`active_big <= 1`):
    ;; drain background PTE wiring and free owned rewriter stack BEFORE closing previous runtime.
    (when (or (not cur-rt) (not (fx= cur-slot slot)))
      (%feat idwr-span-stream cancel-and-drain-prefetch-locked! st)
      (%feat idwr-span-stream release-prefix-locked! st #f)
      (%feat idwr-span-stream invalidate-trace-jit-locked! st)
      (set! (full-rt-worker-ctx-live-kv-rev st) '())
      (set! (full-rt-worker-ctx-live-kv-len st) 0)
      (%feat idwr-context-folding close! (full-rt-worker-ctx-emmu-org-gql st))
      (set! (full-rt-worker-ctx-emmu-org-gql st) (%feat idwr-context-folding create-state))
      (let ((cur-c4 (full-rt-worker-ctx-c4-stack st)))
        (when (c4-rewriter-stack? cur-c4)
          (let ((tenc (and cur-rt (make-metal-tape-encoder (model-session-graph cur-rt)))))
            (step-fn "swap-c4-free" (lambda () (c4-rewriter-stack-free-owned! cur-c4 tenc))))
          (set! (full-rt-worker-ctx-c4-stack st) #f)))
      (%feat idwr-natural-fork release-pool! (full-rt-worker-ctx-mimo-gdn-pool st))
      (set! (full-rt-worker-ctx-mimo-gdn-pool st) #f)
      (set! (full-rt-worker-ctx-actuator st) #f)
      (when cur-rt
        (let ((obk (ontology-intent-loader-for-prog (model-session-graph cur-rt))))
          (when obk (ontology-session-surge-close! obk)))
        (concurrent-table-delete! +full-rt-slot-dflash-meta+ (model-session-graph cur-rt))
        (full-rt-wave-session-release! (model-session-graph cur-rt))
        (step-fn "swap-session-close" (lambda () (model-session-close! cur-rt)))
        (set! (full-rt-worker-ctx-rt st) #f))
      (close-moe-fn)
      (let* ((gdir    (path-directory gguf))
             (t1      (host-storage-path-expand "tokenizer/tokenizer.json" gdir))
             (t2      (host-storage-path-expand "tokenizer.json" gdir))
             (tokp    (cond ((host-storage-file-exists? t1) t1)
                            ((host-storage-file-exists? t2) t2)
                            (else #f)))
             (max-seq (full-rt-resolve-session-max-seq))
             (open-plan (let-values (((swp prs) (full-rt-live-swap-pressure)))
                          (resolve-idwr-runtime-module-plan
                            inram-strided?: #t
                            oopp-enabled?: (and (oopp-prefill-enabled?) #t)
                            has-nextn-mtp?: #t
                            avail-ram-mib: (full-rt-live-avail-ram-mb)
                            swap-used-mib: swp
                            pressure-level: prs)))
             (new-rt  (parameterize ((*mtp-shared-mmap-min-avail-mib* (idwr-plan-mtp-min-avail-mib open-plan)))
                        (if tokp (open-model-session gguf max-seq tokp) (open-model-session gguf max-seq)))))
        (unless new-rt (error "open-model-session failed" gguf))
        (set! (full-rt-worker-ctx-rt st) new-rt)
        (set! (full-rt-worker-ctx-active-slot st) slot)
        (set! (full-rt-worker-ctx-backend st) #f)
        (%feat silence-warm on-slot-switch! silence-ctrl slot)
        (atomic-box-set! (.@ host active-slot-box) slot)
        (atomic-box-update! (.@ host swap-cnt-box) (lambda (cur) (+ cur 1)))))))

(def (full-rt-resolve-and-publish-slot-module-plan! rt pdrv mname gguf)
  (let* ((inram? (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv) #t))
         (mprof  (and (string? mname) (resolve-model-profile (string->symbol mname))))
         (dfdir  (and mprof (model-profile-dflash-dir mprof)))
         (mroot  (and (string? gguf)
                      (path-directory (path-strip-trailing-directory-separator (path-directory gguf)))))
         (tel0   (host-os-detailed-memory-telemetry))
         (tram0  (fxmax 2048 (host-memory-telemetry-total-ram-mib tel0)))
         (gcap0  (host-memory-telemetry-gpu-working-set-cap-mib tel0))
         (av0    (host-memory-telemetry-effective-avail-mib tel0))
         (prs-t0 (host-memory-telemetry-kernel-pressure-level tel0))
         (swp-p0 (host-memory-telemetry-swapout-pages-per-s tel0))
         (lbud0  (ewm.resolve-active-lumi-rss-budget-mib tram0))
         (df-dir-abs (and dfdir mroot (host-storage-path-expand dfdir mroot)))
         (df-cand    (and df-dir-abs (host-storage-path-expand "model.safetensors" df-dir-abs)))
         (df-exists? (and (string? df-cand) (host-storage-file-exists? df-cand)))
         (df-kdfl-p  (and df-exists? (host-storage-path-expand "dflash-q4_0.kdfl" df-dir-abs)))
         (df-kdfl-sz (if (and df-kdfl-p (host-storage-file-exists? df-kdfl-p))
                       (host-storage-file-size df-kdfl-p)
                       0))
         (df-fast-kdfl? (and (integer? df-kdfl-sz) (> df-kdfl-sz 0)))
         (df-est-mib (if (not df-exists?)
                       0
                       (if df-fast-kdfl?
                         (fxmin 512 (fxmax 128 (fx+ 144 (:- (quotient (+ df-kdfl-sz 1048575) 1048576) :fixnum))))
                         384)))
         (esd-df-ok? (and df-exists?
                          (or (fx<= lbud0 0)
                              (ewm.esd-dflash-load-admissible?
                                #t tram0 av0 lbud0 df-est-mib prs-t0 swp-p0))))
         (dfp    (and esd-df-ok? df-cand))
         (plan   (let-values (((swp0 prs0) (full-rt-live-swap-pressure)))
                   (let* ((dswp0 (%live-delta-swapouts swp0))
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
    (let (prog0 (and rt (model-session-graph rt)))
      (when prog0
        (concurrent-table-set! +full-rt-slot-dflash-meta+ prog0
          (vector dfp df-fast-kdfl? (eq? (idwr-plan-aux-drafter-kind plan) 'dflash-speculation) esd-df-ok?))))
    (values plan dfp)))

(def (full-rt-ensure-slot-backend-locked!
       (st : full-rt-worker-ctx) strat (use-span? : :boolean)
       (allow-sync-pack? : :boolean := #f)
       (skip-prewarm? : :boolean := #f))
  (or (full-rt-worker-ctx-backend st)
      (let* ((rt   (full-rt-worker-ctx-rt st))
             (prog (model-session-graph rt))
             (pp   (active-graph-pipeline-profile)))
        (let ((prewired? (and (pre-wired-expert-slab-driver-for-prog prog) #t)))
          (when (slab-pool-warm-stage-amx? (and (.@ strat use-scheme-amx?) #t) prewired?)
            (.call pp .stage-all! prog #f (%prog-unique-weight-dtypes prog))))
        (let* ((tenc (make-metal-tape-encoder prog))
               (c4   (create-c4-rewriter-stack))
               (avail (full-rt-live-avail-ram-mb))
               (afloor (full-rt-live-arena-floor-mb))
               (_4d  (let-values (((swp prs) (full-rt-live-swap-pressure)))
                       (c4-rewriter-stack-attach-live-four-dim!
                         c4 prog tenc avail afloor allow-sync-arena-pack?: allow-sync-pack? swap-used-mb: swp pressure-level: prs)
                       (rewriter-stack-upgrade-deferred-arena!
                         c4 prog tenc 0 avail afloor allow-sync-pack?: allow-sync-pack? swap-used-mb: swp pressure-level: prs
                         skip-certified-super32?: (full-rt-slot-skip-certified-super32? prog))))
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

(def (full-rt-sync-stream-live-kv-locked!
       (st : full-rt-worker-ctx) (pos-before : :fixnum)
       (first-in-tok : :fixnum) emitted-rev)
  (let* ((rt        (full-rt-worker-ctx-rt st))
         (prog      (and rt (model-session-graph rt)))
         (has-rec?  (and prog (gpu-prog-has-recurrent? prog) #t))
         (pos-after (if prog (:- (gpu-prog-pos prog) :fixnum) 0))
         (fed-seq   (cons first-in-tok (reverse emitted-rev)))
         (fed-len   (length fed-seq))
         (aligned   (kv-sync-aligned-pos has-rec? pos-before pos-after fed-len)))
    ;; Stream-end KV alignment: on non-recurrent graphs, rewind pipelined Stage-1
    ;; overshoot back to `aligned` instead of wiping `live-kv-len` to `0`.
    (cond
      ((and (fx>= aligned pos-before) (fx<= (fx- aligned pos-before) fed-len))
       (when (and prog (not has-rec?) (fx< aligned pos-after))
         (gpu-prog-set-pos! prog aligned))
       (let ((delta (fx- aligned pos-before)))
         (let lp ((xs fed-seq) (k delta) (rev (full-rt-worker-ctx-live-kv-rev st)))
           (if (or (fx<= k 0) (null? xs))
             (begin
               (set! (full-rt-worker-ctx-live-kv-rev st) rev)
               (set! (full-rt-worker-ctx-live-kv-len st) aligned))
             (lp (cdr xs) (fx- k 1) (cons (car xs) rev))))))
      ((and (not has-rec?) (fx> aligned 0) (fx<= aligned (full-rt-worker-ctx-live-kv-len st)))
       (let ((drop-k (fx- (full-rt-worker-ctx-live-kv-len st) aligned)))
         (let lp ((cur (full-rt-worker-ctx-live-kv-rev st)) (k drop-k))
           (if (or (fx<= k 0) (null? cur))
             (begin
               (set! (full-rt-worker-ctx-live-kv-rev st) cur)
               (set! (full-rt-worker-ctx-live-kv-len st) aligned))
             (lp (cdr cur) (fx- k 1))))))
      (else
       (when (not (fx= pos-after (full-rt-worker-ctx-live-kv-len st)))
         (set! (full-rt-worker-ctx-live-kv-rev st) '())
         (set! (full-rt-worker-ctx-live-kv-len st) 0))))))

;; Transport-agnostic post-turn quiescent maintenance (only runs when `active_turns == 0`).
(def (full-rt-post-turn-quiescent-maintenance!
       (st : full-rt-worker-ctx) rt prog (slot : :fixnum) slot-pid gguf
       silence-ctrl active-turns-box step-fn) => :void
  (%feat idwr-natural-fork maybe-preload-quiescent!)
  (when (not (full-rt-wave-session-dflash-stats prog))
    (step-fn "quiescent-dflash" (lambda ()
      (let-values (((qplan qdfp)
                    (full-rt-resolve-and-publish-slot-module-plan!
                      rt (pre-wired-expert-slab-driver-for-prog prog) slot-pid gguf)))
        (when (quiescent-cold-stream-dflash-attach-admissible?
                0
                (and (full-rt-wave-session-dflash-stats prog) #t)
                (eq? (idwr-plan-aux-drafter-kind qplan) 'dflash-speculation)
                (and qdfp #t))
          (full-rt-wave-session-ensure-dflash!
            prog (make-metal-tape-encoder prog) qdfp rt slot-pid #f
            c4-opt: (full-rt-worker-ctx-c4-stack st)))))))
  (let-values (((swp prs) (full-rt-live-swap-pressure)))
    (let ((af (full-rt-live-arena-floor-mb)))
      (%feat idwr-span-stream upgrade-arena-locked! st 0 (full-rt-live-avail-ram-mb) af swp prs (full-rt-slot-skip-certified-super32? prog))
      (let ((pdrv-q (pre-wired-expert-slab-driver-for-prog prog))
            (ap     (active-idwr-runtime-module-plan)))
        (when (and pdrv-q (let ((sq (pre-wired-expert-slab-driver-staging pdrv-q)))
                            (and (pre-wired-transient-staging? sq)
                                 (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab sq)))))
          (let ((obk (ontology-intent-loader-for-prog prog)))
            (when obk
              (ontology-session-surge-quiescent-tick! obk))))
        (when (and pdrv-q
                   (not (pre-wired-expert-slab-driver-inram-strided? pdrv-q))
                   (and ap (idwr-plan-overram-quiescent-residency? ap))
                   (wave-gov-quiescent-promote-admissible? #t 0 prs))
          (pre-wired-expert-slab-driver-quiescent-promote! pdrv-q 4)))
      (unless (or (pre-wired-expert-slab-driver-for-prog prog)
                  (let ((c4 (full-rt-worker-ctx-c4-stack st))) (and (c4-rewriter-stack? c4) (c4-rewriter-stack-q4gpu-arena c4))))
        (%feat idwr-span-stream resume-weight-wiring-locked! st
               (lambda () (atomic-fxbox-ref active-turns-box (memory-order acquire)))
               full-rt-live-avail-ram-mb af full-rt-live-swap-pressure)))
    (%feat silence-warm close-post-turn-resume! silence-ctrl slot 0
      (fxmax 0 (fx- (%feat silence-warm live-waiters silence-ctrl) 1))))
  (void))
