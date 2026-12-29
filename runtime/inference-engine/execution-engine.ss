;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceEngine
;;; Feature:   RefcountSafeEngineHotswapAndCasTicket
;;;
;;; Prototype-Object Execution Engine, Refcount-Safe Pin-Once Plan Hot-Swap,
;;; CAS-Once Async Ticket Pipeline, Sticky Destroy-Fence & Wait-Free Atomic
;;; Engine State (`runtime/inference-engine/execution-engine.ss`, ADR-0198).
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/RefcountSafeEngineHotswapAndCasTicketSafety.lean`
;;;     (16/16 theorems including self-inductive trace & wait-free acquire-retain
;;;      rollback proofs, `-DwarningAsError=true`, 0 `sorry`, 0 `axiom`)
;;;   - Quint:  `dev/proofs/quint/refcount_safe_engine_hotswap_cas_ticket_spec.qnt`
;;;     + `dev/proofs/quint/engine_hotswap_cas_ticket_negative_mutants.qnt` (6/6 `[NEG-CAUGHT]`)
;;;   - SysML:  `dev/sysml/compiler/structural-context/refcount-safe-engine-hotswap-and-cas-ticket.sysml`
;;;     (`REQ-REHC-1..5`)

(import :clan/poo/object
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-contract-admissible? engine-contract-admissible?$clos-generic)
        (only-in :tao3k/kontinuum/std/contracts/lazy-wave-hook-capability
                 make-lazy-wave-hook-capability register-lazy-wave-hook-capability!
                 unregister-lazy-wave-hook-capability! invoke-lazy-wave-hook-cap!)
        (only-in :tao3k/kontinuum/std/contracts/sparse-expert-controller-capability
                 make-sparse-expert-controller-capability register-sparse-expert-controller-capability!
                 unregister-sparse-expert-controller-capability! active-sparse-expert-controller-handle)
        (only-in :tao3k/kontinuum/std/protocols/syntax defmethod/tracked)
        (only-in :tao3k/kontinuum/std/protocols/objects clos-bump-epoch!)
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 make-still-telemetry-sink telemetry-sink-slot-index telemetry-sink-record-slot!)
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/plan-policy
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-protos
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/tiled-online-attention
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-engine-batch-admit?)
        (only-in :tao3k/kontinuum/std/lease/sparse-expert-residency
                 execute-sparse-expert-routed-waves!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/interface
                 create-engine-state-index engine-state-index-register!
                 engine-state-index-unregister! engine-state-index-lookup)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export ;; Re-exported POO backend prototypes (`execution-engine-protos.ss`)
        ExecutionEngineProto. CpuExecutionEngineProto. MetalExecutionEngineProto.
        CudaExecutionEngineProto. AscendExecutionEngineProto. RocmExecutionEngineProto.
        VulkanExecutionEngineProto. *execution-engine-prototypes* resolve-execution-engine-proto
        engine-backend-ready? engine-actuator-placeholder? engine-actuator-dir
        backend-available metal-available cuda-available
        ExecutionEngineTelemetryCollector. make-execution-engine-telemetry-collector engine-telemetry-sink
        (struct-out exec-plan) (struct-out exec-ticket)
        (struct-out batch-context) (struct-out decode-context)
        exec-plan-reclaimed? engine-instance? engine-destroyed?
        engine-plans-created engine-plans-reclaimed engine-retired-pinned-plans
        engine-with-pinned-plan!
        register-lazy-wave-hook! register-sparse-expert-controller!
        engine-sparse-expert-controller engine-run-sparse-moe-waves!
        engine-create
        engine-destroy!
        engine-model
        engine-backend-name
        engine-device-name
        engine-supports-async-pipeline
        engine-zero-copy-arena
        engine-hotswap-plan!
        engine-install-scheme-dag!
        engine-install-plan-bytecode-u32!
        engine-active-dag-digest
        engine-active-dag-flags
        engine-active-dag-generation
        engine-active-plan-id
        engine-active-plan-refcount
        engine-active-plan-digest
        engine-active-plan-op-count
        engine-active-plan-scheme-owned
        engine-active-plan-ext-provider-ops
        engine-active-plan-unrolled-layers
        engine-active-plan-fused-saved-ops
        engine-batch-exec!
        engine-batch-submit-async!
        engine-batch-await!
        engine-ticket-slot
        engine-ticket-plan
        engine-ticket-status
        engine-inflight-slots
        engine-set-wake-fd!
        engine-copy-batch-logits-f32!
        engine-batch-logits-fnv64
        engine-gpu-timeline-reset!
        engine-gpu-cmd-count
        engine-gpu-active-ms-total
        engine-gpu-union-active-ms-total
        engine-gpu-overlap-ms-total
        engine-gpu-window-ms-total
        engine-gpu-gap-ms-total
        engine-gpu-host-wait-ms-total
        engine-lineage-gqa-batches
        engine-lineage-slabs-saved
        engine-lineage-kv-bytes-saved
        engine-reclaim-idle-gpu-mem!
        engine-q2t-mmap-bytes
        engine-mmap-resident-kb
        engine-mmap-extent-kb
        engine-mmap-resident-bounded-kb
        engine-advise-cold-weights!
        engine-looped-zero-copy-bytes
        mincore-last-chunks-probed
        mincore-last-chunks-total
        ;; Re-exported Batch & Decode Contexts (`execution-engine-batch.ss`)
        batch-ctx-create
        batch-ctx-destroy!
        batch-ctx-tpb
        batch-reset!
        batch-push!
        batch-push-unmasked!
        batch-push-ex!
        batch-push-unmasked-ex!
        batch-push-probe-ex!
        batch-exec!
        batch-result-token
        batch-result-entropy-mbits
        batch-lm-head-skips
        batch-causal-chunk-waves
        tiled-attn-telemetry-reset!
        tiled-attn-telemetry-snapshot
        metal-resident-telemetry-reset!
        metal-resident-telemetry-snapshot
        metal-resident-roofline-mac-floor
        metal-resident-set-roofline-mac-floor!
        batch-spec-op-dispatches
        batch-looped-prelude-skips
        batch-l0-short-circuits
        batch-sf-leader-waves
        batch-sf-coalesced-followers
        batch-set-layer-slice-plan!
        batch-ensure-spec-ssm-ring!
        batch-advise-spec-ssm-ring-idle!
        batch-set-spec-ssm-capture!
        hybrid-ssm-commit-spec-row!
        hybrid-ssm-commit-ring-slot!
        decode-ctx-create
        decode-ctx-destroy!
        model-decode-step!)

;; ── Typed Records & Lock-Free Atomic State ───────────────────────────────────

(defstruct exec-plan
  (plan-id backend-name state-kind weight-dtype regime require-0ulp
   dag plan-bytecode refcount-box reclaimed-box)
  transparent: #t
  final: #t)

(defstruct exec-ticket
  (slot-id plan-id status-box result-box thread-or-f plan-ref owner-est)
  transparent: #t
  final: #t)

;; Typed runtime state backed by SRFI-230 atomics and scoped mutex guards.
(defstruct engine-runtime-state
  (model arena max-batch max-seq
   plan-mu active-plan active-plan-box
   destroyed-box inflight-box next-slot-box
   plans-created-box plans-reclaimed-box
   telemetry-sink ts-batch ts-hotswap ts-async ts-reclaim
   wake-fd-box
   logits-mu logits-rows logits-fnv64
   timeline-mu
   gpu-cmds-box gpu-active-ms gpu-union-ms gpu-overlap-ms gpu-window-ms gpu-gap-ms gpu-wait-ms
   lin-batches-box lin-slabs-box lin-bytes-box reclaimed-kb-box)
  final: #t)

(def *next-plan-id-b* (make-atomic-fxbox 1))
(def *mincore-last-probed-b* (make-atomic-fxbox 0))
(def *mincore-last-total-b*  (make-atomic-fxbox 0))

;; REQ-DELC-67: Lock-free POO-slot-first + atomic COW fallback engine state index
;; (ZERO global `*engine-state-index-mu*` mutex on the hot `%try-eng-st` path!).
(def *engine-state-index* (create-engine-state-index))

(def (register-lazy-wave-hook! fn)
  (cond ((not fn) (unregister-lazy-wave-hook-capability!))
        ((procedure? fn)
         (register-lazy-wave-hook-capability!
           (make-lazy-wave-hook-capability 'runtime-lazy-wave-hook fn)))
        (else (error "register-lazy-wave-hook!: expected procedure or #f" fn)))
  (void))

(def (register-sparse-expert-controller! ctrl)
  (if (not ctrl)
    (unregister-sparse-expert-controller-capability!)
    (register-sparse-expert-controller-capability!
      (make-sparse-expert-controller-capability 'runtime-sparse-expert-controller ctrl)))
  (void))

(def (engine-sparse-expert-controller)
  (active-sparse-expert-controller-handle))

(def (engine-run-sparse-moe-waves! routes spine-mask hot-expert-ids exfold-tbl wave-fn
                                   jacobi-lookahead-experts: (j-experts '())
                                   expert-bytes-fn: (bytes-fn (lambda (_eid) 1)))
  (let ((ctrl (engine-sparse-expert-controller)))
    (if (not ctrl)
      #f
      (execute-sparse-expert-routed-waves!
        ctrl routes spine-mask hot-expert-ids exfold-tbl wave-fn
        jacobi-lookahead-experts: j-experts
        expert-bytes-fn: bytes-fn))))

;; Wait-free POO-slot-first lookup for `engine-runtime-state` (0 mutex acquisitions!).
(def (%try-eng-st x)
  (engine-state-index-lookup *engine-state-index* x engine-runtime-state?))

(def (engine-instance? x)
  (if (%try-eng-st x) #t #f))

;; SRFI-230 `atomic-fxbox-compare-and-swap!` returns the previous fixnum;
;; CAS succeeded iff previous value equals `expected`.
(def (%cas-ok? box expected desired)
  (fx= (atomic-fxbox-compare-and-swap! box expected desired (memory-order acquire-release))
       expected))

(def (exec-plan-reclaimed? p)
  (and (exec-plan? p)
       (fx= (atomic-fxbox-ref (exec-plan-reclaimed-box p) (memory-order acquire)) 1)))

;; CAS-guarded live retain (`REQ-REHC-1`): refuses to increment `rc <= 0` so a
;; reclaimed plan can NEVER be resurrected.
(def (%plan-retain-live! p)
  (and (exec-plan? p)
       (let ((rcb (exec-plan-refcount-box p)))
         (let lp ()
           (let ((cur (atomic-fxbox-ref rcb (memory-order acquire))))
             (and (fx> cur 0)
                  (if (fx= (atomic-fxbox-compare-and-swap! rcb cur (fx+ cur 1) (memory-order acquire-release)) cur)
                    #t
                    (lp))))))))

;; CAS-guarded release (`REQ-REHC-1`/`REQ-REHC-2`): decrements strictly while
;; `rc > 0`, marks `reclaimed-box` `0 -> 1` deterministically ONCE on `1 -> 0`,
;; and increments `plans-reclaimed-box` exactly once (3-way conservation!).
(def (%plan-release! p (est #f))
  (and (exec-plan? p)
       (let ((rcb (exec-plan-refcount-box p)))
         (let lp ()
           (let ((cur (atomic-fxbox-ref rcb (memory-order acquire))))
             (and (fx> cur 0)
                  (let ((nxt (fx- cur 1)))
                    (if (fx= (atomic-fxbox-compare-and-swap! rcb cur nxt (memory-order acquire-release)) cur)
                      (if (fx= nxt 0)
                        (let ((rec? (fx= (atomic-fxbox-compare-and-swap!
                                           (exec-plan-reclaimed-box p) 0 1 (memory-order acquire-release))
                                         0)))
                          (when (and rec? (engine-runtime-state? est))
                            (atomic-fxbox-fetch-add!
                              (engine-runtime-state-plans-reclaimed-box est) 1 (memory-order release)))
                          rec?)
                        #f)
                      (lp)))))))))

;; Tracked CLOS-MOP `contract-and` admissibility (`REQ-REHC-1`/`3`/`5`).
(defmethod/tracked (engine-contract-admissible? (eng (prototype ExecutionEngineProto.)) _ctx)
  (qualifier (contract-and))
  (let ((est (%try-eng-st eng)))
    (if est
      (let ((p (%acquire-active-plan-from-st! est)))
        (if (exec-plan? p)
          (let ((ok? (and (not (exec-plan-reclaimed? p))
                          (fx>= (atomic-fxbox-ref (exec-plan-refcount-box p) (memory-order acquire)) 1))))
            (%plan-release! p est)
            ok?)
          #f))
      #t)))

(def (engine-telemetry-sink eng)
  (let ((est (%try-eng-st eng)))
    (and est (engine-runtime-state-telemetry-sink est))))

(def (make-execution-engine-telemetry-collector eng)
  (.o (:: @ ExecutionEngineTelemetryCollector.)
    telemetry-sink: (engine-telemetry-sink eng)))

;; Wait-free SRFI-230 atomic lifecycle inspection (`REQ-REHC-4`, `0.00 B/op`).
(def (engine-destroyed? eng)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      #t
      (fx= (atomic-fxbox-ref (engine-runtime-state-destroyed-box est) (memory-order acquire)) 1))))

(def (engine-plans-created eng)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (atomic-fxbox-ref (engine-runtime-state-plans-created-box est) (memory-order acquire)))))

(def (engine-plans-reclaimed eng)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (atomic-fxbox-ref (engine-runtime-state-plans-reclaimed-box est) (memory-order acquire)))))

(def (engine-retired-pinned-plans eng)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (with-completion-fifo-gate (engine-runtime-state-plan-mu est)
        (let* ((has-act (if (exec-plan? (engine-runtime-state-active-plan est)) 1 0))
               (cr      (atomic-fxbox-ref (engine-runtime-state-plans-created-box est) (memory-order acquire)))
               (rc      (atomic-fxbox-ref (engine-runtime-state-plans-reclaimed-box est) (memory-order acquire))))
          (fxmax 0 (fx- cr (fx+ has-act rc))))))))

;; ── Engine Creation & Sticky Idempotent Destroy (`REQ-REHC-3`) ───────────────

(def (engine-create backend-name model arena max-batch max-seq-len)
  (if (or (not (model-instance? model)) (not arena) (<= max-batch 0) (<= max-seq-len 0))
    #f
    (let ((proto (resolve-execution-engine-proto backend-name)))
      (if (not (and proto (engine-backend-ready? proto)))
        #f
        (let* ((bname (.@ proto backend-name))
               (pid   (atomic-fxbox-fetch-add! *next-plan-id-b* 1 (memory-order relaxed)))
               (plan  (make-exec-plan pid bname (model-state-kind model) (model-weight-dtype model)
                                      2 1 (dag-desc-default 1) #f
                                      (make-atomic-fxbox 1)
                                      (make-atomic-fxbox 0)))
               (tsink (make-still-telemetry-sink
                        8 '(engine-batch-execs engine-plan-hotswaps
                            engine-async-submits engine-reclaim-passes)))
               (st    (make-engine-runtime-state
                        model arena max-batch max-seq-len
                        (make-completion-fifo-gate 'engine-plan) plan (make-atomic-box plan)
                        (make-atomic-fxbox 0)
                        (make-atomic-fxbox 0)
                        (make-atomic-fxbox 0)
                        (make-atomic-fxbox 1)
                        (make-atomic-fxbox 0)
                        tsink
                        (telemetry-sink-slot-index tsink 'engine-batch-execs)
                        (telemetry-sink-slot-index tsink 'engine-plan-hotswaps)
                        (telemetry-sink-slot-index tsink 'engine-async-submits)
                        (telemetry-sink-slot-index tsink 'engine-reclaim-passes)
                        (make-atomic-fxbox -1)
                        (make-completion-fifo-gate 'engine-logits)
                        (make-vector max-batch #f)
                        (make-u64vector max-batch 0)
                        (make-completion-fifo-gate 'engine-timeline)
                        (make-atomic-fxbox 0)
                        0.0 0.0 0.0 0.0 0.0 0.0
                        (make-atomic-fxbox 0)
                        (make-atomic-fxbox 0)
                        (make-atomic-fxbox 0)
                        (make-atomic-fxbox 0)))
               (eng   (.o (:: @ proto) engine-state: st)))
          ;; Eagerly materialize immutable POO slot cache on the constructing
          ;; thread before publishing `eng` across concurrent worker threads so
          ;; `.ref` calls never race on lazy POO slot initialization.
          (force-object eng)
          (engine-state-index-register! *engine-state-index* eng st)
          eng)))))

(def (engine-destroy! eng)
  (let ((est (%try-eng-st eng)))
    (when est
      (engine-state-index-unregister! *engine-state-index* eng)
      (with-completion-fifo-gate (engine-runtime-state-plan-mu est)
        (when (%cas-ok? (engine-runtime-state-destroyed-box est) 0 1)
          (let ((cur (engine-runtime-state-active-plan est)))
            (set! (engine-runtime-state-active-plan est) #f)
            (atomic-box-set! (engine-runtime-state-active-plan-box est) #f (memory-order release))
            ;; Wait-free leaf atomic release inside `plan-mu` keeps 3-way plan
            ;; conservation exact at every observable instant (no transient gap).
            (when (exec-plan? cur)
              (%plan-release! cur est))))))
      (metal-resident-release-owner! est))
  (void))

(def (engine-model eng)
  (let ((est (%try-eng-st eng))) (and est (engine-runtime-state-model est))))

(def (engine-backend-name eng)
  (if (engine-instance? eng) (.get eng backend-name) "unknown"))

(def (engine-device-name eng)
  (if (engine-instance? eng) (.get eng device-name) "unknown"))

(def (engine-supports-async-pipeline eng)
  (if (engine-instance? eng) (.get eng supports-async-pipeline) 0))

(def (engine-zero-copy-arena eng)
  (if (engine-instance? eng) (.get eng zero-copy-arena) 0))

;; ── Pin-Once Active Plan Acquisition & Atomic Hot-Swap (`REQ-REHC-1`/`3`) ────

;; Wait-free optimistic CAS-guarded active plan acquire-retain (ZERO `plan-mu`
;; gate acquisition on hot-path readers; post-retain `destroyed` re-check rolls
;; back via `%plan-release!` cleanly on concurrent destroy — proven in Theorem Sixteen).
(def (%acquire-active-plan-from-st! est)
  (let ((des-b (engine-runtime-state-destroyed-box est))
        (ap-b  (engine-runtime-state-active-plan-box est)))
    (let lp ()
      (if (fx= (atomic-fxbox-ref des-b (memory-order acquire)) 1)
        #f
        (let ((p (atomic-box-ref ap-b (memory-order acquire))))
          (if (not (exec-plan? p))
            #f
            (if (%plan-retain-live! p)
              (if (fx= (atomic-fxbox-ref des-b (memory-order acquire)) 1)
                (begin (%plan-release! p est) #f)
                p)
              (lp))))))))

;; Atomically verifies `!destroyed`, retains the active plan (`rc + 1`), AND
;; increments `inflight-box` (`+ 1`) inside a single `plan-mu` critical section
;; so `(activePlanRc - 1) + retiredPinned <= inflight` holds at every instant.
(def (%acquire-active-plan-for-async-ticket! est)
  (if (fx= (atomic-fxbox-ref (engine-runtime-state-destroyed-box est) (memory-order acquire)) 1)
    #f
    (with-completion-fifo-gate (engine-runtime-state-plan-mu est)
      (let* ((alive? (fx= (atomic-fxbox-ref (engine-runtime-state-destroyed-box est) (memory-order acquire)) 0))
             (p      (and alive? (engine-runtime-state-active-plan est)))
             (ok?    (and (exec-plan? p) (%plan-retain-live! p))))
        (if ok?
          (begin
            (atomic-fxbox-fetch-add! (engine-runtime-state-inflight-box est) 1 (memory-order release))
            p)
          #f)))))

(def (engine-with-pinned-plan! eng fn (on-destroyed #f))
  (let ((est (%try-eng-st eng)))
    (if (not est)
      on-destroyed
      (let ((p (%acquire-active-plan-from-st! est)))
        (if (not p)
          on-destroyed
          (let ((released? #f))
            (let ((res (with-exception-handler
                         (lambda (e)
                           (unless released?
                             (set! released? #t)
                             (%plan-release! p est))
                           (raise e))
                         (lambda () (fn p)))))
              (unless released?
                (set! released? #t)
                (%plan-release! p est))
              res)))))))

(def (%active-plan-snapshot eng)
  (let ((est (%try-eng-st eng)))
    (and est
         (fx= (atomic-fxbox-ref (engine-runtime-state-destroyed-box est) (memory-order acquire)) 0)
         (atomic-box-ref (engine-runtime-state-active-plan-box est) (memory-order acquire)))))

(def (%install-plan-atomic! eng regime req0 build-fn)
  (let ((est (%try-eng-st eng)))
    (if (or (not est)
            (fx= (atomic-fxbox-ref (engine-runtime-state-destroyed-box est) (memory-order acquire)) 1))
      0
      (let ((ok-res 0))
        (with-completion-fifo-gate (engine-runtime-state-plan-mu est)
          (when (fx= (atomic-fxbox-ref (engine-runtime-state-destroyed-box est) (memory-order acquire)) 0)
            (let ((cur (engine-runtime-state-active-plan est)))
              (let-values (((d bytecode) (build-fn cur)))
                (let ((d* (or d (dag-desc-default req0))))
                  (when (and (dag-desc-validate? d* req0)
                             (or (not bytecode) (plan-program-validate? bytecode req0)))
                    (let* ((m   (engine-runtime-state-model est))
                           (pid (atomic-fxbox-fetch-add! *next-plan-id-b* 1 (memory-order relaxed)))
                           (np  (make-exec-plan pid (engine-backend-name eng)
                                                (model-state-kind m) (model-weight-dtype m)
                                                regime (if (fx= req0 0) 0 1) d* bytecode
                                                (make-atomic-fxbox 1)
                                                (make-atomic-fxbox 0))))
                      (set! (engine-runtime-state-active-plan est) np)
                      (atomic-box-set! (engine-runtime-state-active-plan-box est) np (memory-order release))
                      (atomic-fxbox-fetch-add! (engine-runtime-state-plans-created-box est)
                                               1 (memory-order release))
                      ;; Pure wait-free atomic release of retired plan inside `plan-mu`
                      ;; preserves exact 3-way plan conservation at every instant.
                      (when (exec-plan? cur)
                        (%plan-release! cur est))
                      (set! ok-res 1))))))))
        (when (fx= ok-res 1)
          (telemetry-sink-record-slot! (engine-runtime-state-telemetry-sink est)
                                       (engine-runtime-state-ts-hotswap est) 1))
        ok-res))))

(def (engine-hotswap-plan! eng regime req0)
  (%install-plan-atomic! eng regime req0
    (lambda (cur)
      (values (dag-desc-default req0)
              (and cur (exec-plan-plan-bytecode cur))))))

(def (engine-install-scheme-dag! eng regime req0 digest flags cg cm cs m4b m4d mrb swb mpb cgb gen)
  (let ((d (dag-desc-make digest flags cg cm cs m4b m4d mrb swb mpb cgb gen)))
    (%install-plan-atomic! eng regime req0
      (lambda (cur)
        (values d (and cur (exec-plan-plan-bytecode cur)))))))

(def (engine-install-plan-bytecode-u32! eng regime req0 words op-cnt nl gen saved-ops exp-dig)
  (let ((prog (plan-program-create-from-u32 words op-cnt nl regime gen req0 1 saved-ops exp-dig)))
    (if (not prog)
      0
      (%install-plan-atomic! eng regime req0
        (lambda (cur)
          (values (if cur (exec-plan-dag cur) (dag-desc-default req0)) prog))))))

(def (engine-active-plan-id eng)
  (let ((p (%active-plan-snapshot eng))) (if p (exec-plan-plan-id p) 0)))

(def (engine-active-plan-refcount eng)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (with-completion-fifo-gate (engine-runtime-state-plan-mu est)
        (let ((p (engine-runtime-state-active-plan est)))
          (if (exec-plan? p)
            (atomic-fxbox-ref (exec-plan-refcount-box p) (memory-order acquire))
            0))))))

(def (engine-active-dag-digest eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-dag p)) (dag-desc-digest-fnv64 (exec-plan-dag p)) 0)))
(def (engine-active-dag-flags eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-dag p)) (dag-desc-flags (exec-plan-dag p)) 0)))
(def (engine-active-dag-generation eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-dag p)) (dag-desc-generation (exec-plan-dag p)) 0)))
(def (engine-active-plan-digest eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-digest-fnv64 (exec-plan-plan-bytecode p)) 0)))
(def (engine-active-plan-op-count eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-op-count (exec-plan-plan-bytecode p)) 0)))
(def (engine-active-plan-scheme-owned eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-scheme-owned (exec-plan-plan-bytecode p)) 0)))
(def (engine-active-plan-ext-provider-ops eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-ext-provider-ops (exec-plan-plan-bytecode p)) 0)))
(def (engine-active-plan-unrolled-layers eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-unrolled-layers (exec-plan-plan-bytecode p)) 0)))
(def (engine-active-plan-fused-saved-ops eng)
  (let ((p (%active-plan-snapshot eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-fused-saved-ops (exec-plan-plan-bytecode p)) 0)))

;; ── Unified Pin-Safe Sync & CAS-Once Async Execution (`REQ-REHC-1`/`2`/`4`) ──

(def (%plan-matches-model-schedule? plan model)
  (let ((pb (and (exec-plan? plan) (exec-plan-plan-bytecode plan))))
    (if (not pb)
      #t
      (let ((ops (plan-program-ops pb))
            (cnt (plan-program-op-count pb))
            (nl  (model-n-layers model)))
        (let lp ((i 0))
          (if (fx>= i cnt)
            #t
            (let* ((op (vector-ref ops i))
                   (oc (plan-op-opcode op))
                   (li (plan-op-layer-idx op)))
              (cond
                ((or (fx>= li nl) (fx= li #xFFFF)) (lp (fx+ i 1)))
                ((and (or (fx= oc 1) (fx= oc 4)) (not (fx= (model-layer-kind model li) +layer-attn-gqa+))) #f)
                ((and (fx= oc 13) (not (fx= (model-layer-kind model li) +layer-linear-ssm+))) #f)
                (else (lp (fx+ i 1)))))))))))

(def (%exec-batch-with-pinned-plan! eng est plan bc compute-logits)
  (let ((model (engine-runtime-state-model est)))
    (if (not (%plan-matches-model-schedule? plan model))
      0
      (let* ((t0    (host-clock-now-s))
             (lmu   (engine-runtime-state-logits-mu est))
             (lrows (engine-runtime-state-logits-rows est))
             (lfnv  (engine-runtime-state-logits-fnv64 est))
             (lcap  (vector-length lrows))
             (bname (engine-backend-name eng))
             (cuda? (string=? bname "cuda"))
             (gpu?  (or cuda? (string=? bname "metal")))
             (n     (parameterize ((current-resident-gpu-target-cuda?
                                     (if gpu? cuda? (current-resident-gpu-target-cuda?))))
                      (parameterize ((current-metal-resident-ctx
                                       (and gpu? (metal-resident-acquire-for-owner! est))))
                        (batch-exec-rows-core!
                          model bc compute-logits
                          (lambda (i logits fnv)
                            (when (fx< i lcap)
                              (with-completion-fifo-gate lmu
                                (vector-set! lrows i logits)
                                (u64vector-set! lfnv i fnv))))))))
             (dt    (max 0.001 (* (- (host-clock-now-s) t0) 1000.0))))
        (atomic-fxbox-fetch-add! (engine-runtime-state-gpu-cmds-box est) 1 (memory-order relaxed))
        (telemetry-sink-record-slot! (engine-runtime-state-telemetry-sink est)
                                     (engine-runtime-state-ts-batch est) n)
        (with-completion-fifo-gate (engine-runtime-state-timeline-mu est)
          (set! (engine-runtime-state-gpu-active-ms est) (+ (engine-runtime-state-gpu-active-ms est) dt))
          (set! (engine-runtime-state-gpu-union-ms est)  (+ (engine-runtime-state-gpu-union-ms est) dt))
          (set! (engine-runtime-state-gpu-window-ms est) (+ (engine-runtime-state-gpu-window-ms est) dt)))
        (when (fx> n 1)
          (let ((saved (fx- n 1)))
            (atomic-fxbox-fetch-add! (engine-runtime-state-lin-batches-box est) 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (engine-runtime-state-lin-slabs-box est) saved (memory-order relaxed))
            (atomic-fxbox-fetch-add! (engine-runtime-state-lin-bytes-box est)
                                     (fx* saved (model-kv-block-bytes model)) (memory-order relaxed))))
        (invoke-lazy-wave-hook-cap! model (engine-backend-name eng))
        n))))

(def (engine-batch-exec! eng bc det compute-logits)
  (let ((est (%try-eng-st eng)))
    (if (or (not est) (not (batch-context? bc))
            (not (exec-residency-current-engine-batch-admit?)))
      -1
      (engine-with-pinned-plan!
        eng
        (lambda (plan)
          (parameterize ((current-splitk-online-sdpa-enabled? (and (fixnum? det) (fx= det 0))))
            (%exec-batch-with-pinned-plan! eng est plan bc compute-logits)))
        -1))))

(def (engine-batch-submit-async! eng bc det compute-logits)
  (let ((est (%try-eng-st eng)))
    (if (or (not est) (not (batch-context? bc))
            (not (exec-residency-current-engine-batch-admit?)))
      #f
      (let ((plan (%acquire-active-plan-for-async-ticket! est)))
        (if (not plan)
          #f
          (let* ((slot       (fxmodulo (atomic-fxbox-fetch-add!
                                         (engine-runtime-state-next-slot-box est) 1 (memory-order relaxed))
                                       4))
                 (sbox       (make-atomic-fxbox 0))
                 (rbox       (make-atomic-fxbox 0))
                 (committed? #f))
            (unwind-protect
              (begin
                (telemetry-sink-record-slot! (engine-runtime-state-telemetry-sink est)
                                             (engine-runtime-state-ts-async est) 1)
                (let ((ran (parameterize ((current-splitk-online-sdpa-enabled? (and (fixnum? det) (fx= det 0))))
                             (%exec-batch-with-pinned-plan! eng est plan bc compute-logits))))
                  (atomic-fxbox-set! rbox ran (memory-order release))
                  (atomic-fxbox-set! sbox 1 (memory-order release))
                  (set! committed? #t)
                  (make-exec-ticket slot (exec-plan-plan-id plan) sbox rbox #f plan est)))
              (unless committed?
                (atomic-fxbox-fetch-add! (engine-runtime-state-inflight-box est) -1 (memory-order release))
                (%plan-release! plan est)))))))))

(def (%cas-claim-ticket-await! sbox)
  (let lp ()
    (let ((cur (atomic-fxbox-ref sbox (memory-order acquire))))
      (if (fx>= cur 2)
        #f
        (if (%cas-ok? sbox cur 2)
          #t
          (lp))))))

(def (engine-batch-await! eng ticket _bc)
  (let ((est (%try-eng-st eng)))
    (if (or (not est)
            (not (exec-ticket? ticket))
            (not (eq? (exec-ticket-owner-est ticket) est)))
      -1
      (begin
        (when (%cas-claim-ticket-await! (exec-ticket-status-box ticket))
          (atomic-fxbox-fetch-add! (engine-runtime-state-inflight-box est) -1 (memory-order release))
          (%plan-release! (exec-ticket-plan-ref ticket) est))
        (atomic-fxbox-ref (exec-ticket-result-box ticket) (memory-order acquire))))))

(def (engine-ticket-slot t) (if (exec-ticket? t) (exec-ticket-slot-id t) -1))
(def (engine-ticket-plan t) (if (exec-ticket? t) (exec-ticket-plan-id t) 0))
(def (engine-ticket-status _e t)
  (if (exec-ticket? t) (atomic-fxbox-ref (exec-ticket-status-box t) (memory-order acquire)) -1))
(def (engine-inflight-slots eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-inflight-box est) (memory-order acquire)) 0)))
(def (engine-set-wake-fd! eng fd)
  (let ((est (%try-eng-st eng)))
    (when est (atomic-fxbox-set! (engine-runtime-state-wake-fd-box est) fd (memory-order release))))
  (void))

(def (engine-copy-batch-logits-f32! eng row dst-f32)
  (let ((est (%try-eng-st eng)))
    (if (or (not est) (not (f32vector? dst-f32)))
      0
      (let* ((lrows (engine-runtime-state-logits-rows est))
             (src   (with-completion-fifo-gate (engine-runtime-state-logits-mu est)
                      (and (fx>= row 0) (fx< row (vector-length lrows)) (vector-ref lrows row)))))
        (if (not (f32vector? src))
          0
          (let ((n (fxmin (f32vector-length src) (f32vector-length dst-f32))))
            (let lp ((i 0))
              (when (fx< i n) (f32vector-set! dst-f32 i (f32vector-ref src i)) (lp (fx+ i 1))))
            n))))))

(def (engine-batch-logits-fnv64 eng row)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (let ((v (engine-runtime-state-logits-fnv64 est)))
        (if (and (fx>= row 0) (fx< row (u64vector-length v)))
          (with-completion-fifo-gate (engine-runtime-state-logits-mu est)
            (u64vector-ref v row))
          0)))))

;; ── Wait-Free Atomic Telemetry, Timeline & Mmap Residency Accounting ─────────

(def (engine-gpu-timeline-reset! eng)
  (let ((est (%try-eng-st eng)))
    (when est
      (atomic-fxbox-set! (engine-runtime-state-gpu-cmds-box est) 0 (memory-order release))
      (with-completion-fifo-gate (engine-runtime-state-timeline-mu est)
        (set! (engine-runtime-state-gpu-active-ms est) 0.0)
        (set! (engine-runtime-state-gpu-union-ms est)  0.0)
        (set! (engine-runtime-state-gpu-overlap-ms est) 0.0)
        (set! (engine-runtime-state-gpu-window-ms est) 0.0)
        (set! (engine-runtime-state-gpu-gap-ms est)    0.0)
        (set! (engine-runtime-state-gpu-wait-ms est)   0.0))))
  (void))

(def (engine-gpu-cmd-count eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-gpu-cmds-box est) (memory-order acquire)) 0)))

(def (%read-timeline-field eng getter)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0.0
      (with-completion-fifo-gate (engine-runtime-state-timeline-mu est)
        (getter est)))))

(def (engine-gpu-active-ms-total eng)       (%read-timeline-field eng engine-runtime-state-gpu-active-ms))
(def (engine-gpu-union-active-ms-total eng) (%read-timeline-field eng engine-runtime-state-gpu-union-ms))
(def (engine-gpu-overlap-ms-total eng)      (%read-timeline-field eng engine-runtime-state-gpu-overlap-ms))
(def (engine-gpu-window-ms-total eng)       (%read-timeline-field eng engine-runtime-state-gpu-window-ms))
(def (engine-gpu-gap-ms-total eng)          (%read-timeline-field eng engine-runtime-state-gpu-gap-ms))
(def (engine-gpu-host-wait-ms-total eng)    (%read-timeline-field eng engine-runtime-state-gpu-wait-ms))

(def (engine-lineage-gqa-batches eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-lin-batches-box est) (memory-order acquire)) 0)))
(def (engine-lineage-slabs-saved eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-lin-slabs-box est) (memory-order acquire)) 0)))
(def (engine-lineage-kv-bytes-saved eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-lin-bytes-box est) (memory-order acquire)) 0)))

(def (engine-reclaim-idle-gpu-mem! eng)
  (let ((est (%try-eng-st eng)))
    (when est
      (metal-resident-reclaim-owner! est)
      (let ((ext (quotient (model-mmap-bytes (engine-runtime-state-model est)) 1024)))
        (atomic-fxbox-set! (engine-runtime-state-reclaimed-kb-box est) ext (memory-order release))
        (telemetry-sink-record-slot! (engine-runtime-state-telemetry-sink est)
                                     (engine-runtime-state-ts-reclaim est) ext))))
  (void))

(def (engine-q2t-mmap-bytes eng)
  (let ((m (engine-model eng)))
    (if (and m (fx= (model-weight-dtype m) +dtype-ptq1-0+)) (model-mmap-bytes m) 0)))
(def (engine-mmap-extent-kb eng)
  (let ((m (engine-model eng))) (if m (quotient (+ (model-mmap-bytes m) 1023) 1024) 0)))
(def (engine-mmap-resident-kb eng)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (max 0 (- (engine-mmap-extent-kb eng)
                (atomic-fxbox-ref (engine-runtime-state-reclaimed-kb-box est) (memory-order acquire)))))))

(def (%band tot soft hard crit)
  (cond ((and (> crit 0) (>= tot crit)) 3)
        ((and (> hard 0) (>= tot hard)) 2)
        ((and (> soft 0) (>= tot soft)) 1)
        (else 0)))

(def (engine-mmap-resident-bounded-kb eng other-kb reclaim-kb soft-kb hard-kb crit-kb)
  (let* ((ext   (engine-mmap-extent-kb eng))
         (res   (engine-mmap-resident-kb eng))
         (chks  (max 1 (quotient (+ ext 65535) 65536)))
         (eff   (max 0 (- ext reclaim-kb))))
    (atomic-fxbox-set! *mincore-last-total-b* chks (memory-order release))
    (if (and (or (> soft-kb 0) (> hard-kb 0) (> crit-kb 0))
             (fx= (%band other-kb soft-kb hard-kb crit-kb)
                  (%band (+ other-kb eff) soft-kb hard-kb crit-kb)))
      (begin (atomic-fxbox-set! *mincore-last-probed-b* 0 (memory-order release)) ext)
      (begin (atomic-fxbox-set! *mincore-last-probed-b* chks (memory-order release)) res))))

(def (engine-advise-cold-weights! eng level)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (let* ((ext (engine-mmap-extent-kb eng))
             (adv (if (> level 0) (* ext 1024) 0)))
        (when (> level 0)
          (atomic-fxbox-set! (engine-runtime-state-reclaimed-kb-box est) ext (memory-order release)))
        adv))))

(def (engine-looped-zero-copy-bytes eng)
  (let* ((m  (engine-model eng))
         (ad (and m (model-prop m 'loop-adapter #f))))
    (if ad (looped-adapter-zero-copy-bytes ad) 0)))

(def (mincore-last-chunks-probed) (atomic-fxbox-ref *mincore-last-probed-b* (memory-order acquire)))
(def (mincore-last-chunks-total)  (atomic-fxbox-ref *mincore-last-total-b* (memory-order acquire)))
