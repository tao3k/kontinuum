;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/live-serving-convergence-actor
;;; Feature:   Unified 5-Tier Post-Bandwidth Serving Convergence Actor:
;;;              - Native `:std/actor` protocol `proto:/kontinuum-live-convergence`
;;;              - Transparent 5-tier escalation over live pure-Scheme actuators:
;;;                  Tier 0: Exact L0 Epistemic Short-Circuit (`post-bandwidth-live-bridge`)
;;;                  Tier 1: Complete Wave F Symbolic Fast-Weight (0 GPU waves)
;;;                  Tier 2: Partial Wave F Fast-Weight -> Wave E M-Cone Batched Hole-Fill
;;;                  Tier 3: Wave B+C Byte-DFA Forced-Span + Suffix Span-First
;;;                  Tier 4: Wave F Live KBP Bilinear Progressive Bit-Plane + MoE + Local Exit
;;;              - Non-blocking fire-and-forget `(-> lane-b-peer ...)` async HTTP
;;;                Lane-B distillation worker with strict triple-epoch fencing
;;;                `(worldEpoch, policyEpoch, rewindEpoch)` (0 us Lane-A stall!)
;;;              - Atomic DRED `fact_updates` and causal rewind invalidation
;;;                propagation into Wave F symbolic fast-weight store
;;;              - Live Executable Quint Trace-Refinement on every served turn!
;;;
;;; Strictly pure-Scheme typed records and `.mix` prototype inheritance.

(import :std/actor
        :std/control
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        (only-in :tao3k/kontinuum/runtime/concurrency/control with-cleanup-fast)
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/epistemic-plane/mcone-hole-mop
        :tao3k/kontinuum/server/epistemic-plane/bitplane-fastweight-mop
        :tao3k/kontinuum/server/continuation-plane/serving-effects
        :tao3k/kontinuum/server/continuation-plane/hole-dag-effects
        :tao3k/kontinuum/server/continuation-plane/bitplane-fastweight-effects
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/scheduler-plane/live-kbp-bilinear-decoder
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard
        :tao3k/kontinuum/server/scheduler-plane/live-substrate-wave-actuator
        :tao3k/kontinuum/server/actor-protocol/span-serving-actor
        :tao3k/kontinuum/server/actor-protocol/mcone-hole-actor
        :tao3k/kontinuum/server/actor-protocol/bitplane-fastweight-actor)

(export
  proto:/kontinuum-live-convergence
  proto:/kontinuum-lane-b-distiller
  (struct-out live-convergence-supervisor)
  (struct-out live-convergence-turn-request)
  (struct-out live-convergence-turn-receipt)
  start-live-convergence-supervisor!
  stop-live-convergence-supervisor!
  live-convergence-supervisor-closed?
  live-convergence-supervisor-shard-count
  live-convergence-lane-b-shard-count
  live-convergence-supervisor-stats
  live-convergence-observe-completion-async!
  live-convergence-flush-lane-b!
  live-convergence-on-fact-mutation!
  live-convergence-on-causal-rewind!
  live-convergence-guarded-rewind!
  execute-live-convergence-turn-direct!
  serve-live-convergence-turn!
  default-live-convergence-telemetry-sink
  LiveConvergenceActorCollector.
  live-convergence-telemetry-snapshot
  reset-live-convergence-telemetry!)

(def proto:/kontinuum-live-convergence "/tao3k/kontinuum/live-convergence/v1")
(def proto:/kontinuum-lane-b-distiller "/tao3k/kontinuum/lane-b-distiller/v1")

;; ============================================================================
;; 1. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=tier0-l0-hits           1=tier1-fastweight-hits    2=tier2-mcone-hits
;;   3=tier3-dfa-span-turns    4=tier4-kbp-prog-turns     5=lane-b-async-enqueued
;;   6=lane-b-distill-admitted 7=lane-b-stale-rejected    8=dred-fact-evictions
;;   9=causal-rewind-evictions 10=refinement-ok          11=refinement-fail
(def default-live-convergence-telemetry-sink
  (make-still-telemetry-sink
    16
    '(live-conv-tier0-l0-hits
      live-conv-tier1-fastweight-hits
      live-conv-tier2-mcone-hits
      live-conv-tier3-dfa-span-turns
      live-conv-tier4-kbp-prog-turns
      live-conv-lane-b-async-enqueued
      live-conv-lane-b-distill-admitted
      live-conv-lane-b-stale-rejected
      live-conv-dred-fact-evictions
      live-conv-causal-rewind-evictions
      live-conv-refinement-ok
      live-conv-refinement-fail
      live-conv-dred-aborted-turns)))

(.def (LiveConvergenceActorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'live-convergence-actor-telemetry
  implementation-name: 'still-slab-backed-live-convergence-actor-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-live-convergence-telemetry-sink)

(def (reset-live-convergence-telemetry!) => :void
  (telemetry-sink-reset! default-live-convergence-telemetry-sink)
  (void))

(def (live-convergence-telemetry-snapshot) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-live-convergence-telemetry-sink idx)))
                s))))
    `((tier0-l0-hits           . ,(rd 0))
      (tier1-fastweight-hits   . ,(rd 1))
      (tier2-mcone-hits        . ,(rd 2))
      (tier3-dfa-span-turns    . ,(rd 3))
      (tier4-kbp-prog-turns    . ,(rd 4))
      (lane-b-async-enqueued   . ,(rd 5))
      (lane-b-distill-admitted . ,(rd 6))
      (lane-b-stale-rejected   . ,(rd 7))
      (dred-fact-evictions     . ,(rd 8))
      (causal-rewind-evictions . ,(rd 9))
      (refinement-ok           . ,(rd 10))
      (refinement-fail         . ,(rd 11))
      (dred-aborted-turns      . ,(rd 12)))))

;; ============================================================================
;; 2. Typed `final: #t` Supervisor, Request & Receipt Structs
;; ============================================================================

(defstruct live-convergence-supervisor
  ((peer               : :t)                       ;; LocalActor Peer (shard 0 / control)
   (thread             : :t)
   (serve-peers        : :vector)                  ;; NCPU-sharded LocalActor Peers
   (serve-threads      : :vector)
   (rr-box             : :t)                       ;; atomic-fxbox lock-free shard router
   (lane-b-peer        : :t)                       ;; LocalActor Peer (Lane-B shard 0)
   (lane-b-thread      : :t)
   (lane-b-peers       : :vector)                  ;; NCPU-sharded Lane-B distiller Peers
   (lane-b-threads     : :vector)
   (lane-b-rr-box      : :t)                       ;; atomic-fxbox lock-free Lane-B router
   (bridge             : post-bandwidth-live-bridge)
   (owns-bridge?       : :boolean)
   (span-sup           : span-kernel-supervisor)
   (owns-span-sup?     : :boolean)
   (wave-f-sup         : wave-f-kernel-supervisor)
   (owns-wave-f-sup?   : :boolean)
   (lease-ledger-raw   : resource-lease-ledger)
   (lease-ledger-iface : :t)
   (turns-box          : :t)                       ;; atomic-fxbox
   (lane-b-enq-box     : :t)                       ;; atomic-fxbox
   (lane-b-done-box    : :t)                       ;; atomic-fxbox
   (lane-b-stale-box   : :t)                       ;; atomic-fxbox
   (lane-b-admit-box   : :t)                       ;; atomic-fxbox
   (closed-box         : :t))                      ;; atomic-fxbox
  final: #t)

(defstruct live-convergence-turn-request
  ((req-id           : :string)
   (model-name       : :string)
   (is-chat?         : :boolean)
   (prompt-str       : :string)
   (regime-sym       : :symbol)   ;; 'coding-edit | 'tool-call | 'open-reasoning | 'cold-novelty
   (cone-mask        : :fixnum)
   (spec-complete?   : :boolean)
   (cold-bypass?     : :boolean)
   (max-tokens       : :fixnum)
   (emitter          : :t)        ;; SpanEmitterIface
   (dfa-oracle       : :t)        ;; #f or SpanOracleIface
   (suffix-drafter   : :t)        ;; #f or SpanDrafterIface
   (kbp-decoder      : :t)        ;; ProgressiveBitPlaneIface
   (wave-actuator    : :t)        ;; WaveActuatorIface
   (batched-actuator : :t)        ;; BatchedWaveActuatorIface
   (decode-piece-fn  : :procedure)
   (eos-ids          : :list)
   (lease-vec-4d     : :s64vector)
   (dense-turn-bytes : :fixnum)
   (auto-distill?    : :boolean)) ;; fire non-blocking Lane-B distillation on completion
  final: #t)

(defstruct live-convergence-turn-receipt
  ((req-id              : :string)
   (status              : :symbol)  ;; 'ok | 'aborted-dred | 'aborted-error
   (tier-served         : :symbol)  ;; 'tier-0-l0-exact | 'tier-1-fastweight-full | 'tier-2-fastweight-mcone | 'tier-3-dfa-span-first | 'tier-4-kbp-progressive
   (output-text         : :string)
   (gpu-waves           : :fixnum)
   (dram-bytes-read     : :fixnum)
   (dram-bytes-saved    : :fixnum)
   (dfa-forced-tokens   : :fixnum)
   (kbp-plane1-skipped? : :boolean)
   (plane0-recomp-ops   : :fixnum)
   (done-emitted-count  : :fixnum)
   (live-actors-after   : :fixnum)
   (lease-conserved?    : :boolean)
   (lane-b-enqueued?    : :boolean)
   (refinement-ok?      : :boolean)
   (refinement-reason   : :symbol))
  final: #t)

;; ============================================================================
;; 3. Internal Helpers
;; ============================================================================

(def (%conv-str-hash (s : :string)) => :fixnum
  (if (fx= (string-length s) 0)
    0
    (fxmax 1 (fnv32-string s +fnv32-offset+ #x00FFFFFFFFFFFFFF))))

(def (%emit-single-span-done! em-iface (req-id : :string) (model : :string)
                              (is-chat? : :boolean) (text : :string)) => :void
  (using (em em-iface :- SpanEmitterIface)
    (when (fx> (string-length text) 0)
      (em.emit-delta! req-id model is-chat? text))
    (em.emit-final! req-id model is-chat? "stop" #f #f)
    (em.emit-done!))
  (void))

;; Non-blocking fire-and-forget NCPU-sharded Lane-B distillation cast (`0 us` Lane-A wait!)
(def (live-convergence-observe-completion-async! (sup : live-convergence-supervisor)
                                                 (regime-sym : :symbol)
                                                 (prompt-str : :string)
                                                 (output-str : :string)
                                                 (cone-mask : :fixnum)
                                                 (start-wep : :fixnum)
                                                 (start-pep : :fixnum)
                                                 (start-rep : :fixnum)) => :boolean
  (using (sp sup :- live-convergence-supervisor)
    (if (or (live-convergence-supervisor-closed? sup)
            (fx<= (string-length prompt-str) 0)
            (fx<= (string-length output-str) 0))
      #f
      (let* ((lps sp.lane-b-peers)
             (idx (fxmodulo (atomic-fxbox-fetch-add! sp.lane-b-rr-box 1 (memory-order relaxed))
                            (vector-length lps))))
        (atomic-fxbox-fetch-add! sp.lane-b-enq-box 1 (memory-order relaxed))
        (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 5 1)
        (-> (:- (vector-ref lps idx) Peer)
            (list 'distill-obs regime-sym prompt-str output-str cone-mask
                  start-wep start-pep start-rep)
            proto:/kontinuum-lane-b-distiller)
        #t))))

;; Deterministic sync barrier across ALL Lane-B distiller shards (zero sleep flakes).
(def (live-convergence-flush-lane-b! (sup : live-convergence-supervisor)
                                     (timeout-s : :real := 10.0)) => :list
  (if (live-convergence-supervisor-closed? sup)
    '()
    (let* ((lps (live-convergence-supervisor-lane-b-peers sup))
           (n   (vector-length lps))
           (last-res '()))
      (let lp ((i 0))
        (when (fx< i n)
          (set! last-res
                (:- (actor-call (:- (vector-ref lps i) Peer)
                                (list 'flush)
                                proto:/kontinuum-lane-b-distiller
                                timeout: timeout-s)
                    :list))
          (lp (fx+ i 1))))
      last-res)))

;; ============================================================================
;; 4. 5-Tier Escalation Execution Core
;; ============================================================================

(def (%execute-five-tier-turn! (sup : live-convergence-supervisor)
                               (tr : live-convergence-turn-request))
  => live-convergence-turn-receipt
  (using ((sp  sup :- live-convergence-supervisor)
          (req tr  :- live-convergence-turn-request))
    (let* ((lg-if sp.lease-ledger-iface)
           (lvec  req.lease-vec-4d)
           (lkey  req.req-id))
      (let-values (((start-wep start-pep start-rep)
                    (post-bandwidth-bridge-epochs sp.bridge)))
        (let* ((ldec (using (lg lg-if :- LeaseLedgerIface)
                       (lg.acquire! lkey lvec #f '())))
               (lh   (and (lease-decision-admitted? ldec)
                          (lease-decision-handle ldec))))
          ;; Tier Probes: 0 -> 1 -> 2 -> 3 -> 4 (strictly exclusive: <= 1 tier serves!)
          (let* ((phash   (%conv-str-hash req.prompt-str))
                 (l0-ans  (if (or req.cold-bypass? (not req.spec-complete?))
                            #f
                            (post-bandwidth-try-http-short-circuit-val!
                              sp.bridge phash 0 req.cone-mask #t req.prompt-str 0 #f 0)))
                 (l0-hit? (string? l0-ans))
                 (fw-hit  (if (or l0-hit? req.cold-bypass?)
                            #f
                            (wave-f-supervisor-match-fastweight
                              sp.wave-f-sup req.prompt-str req.regime-sym)))
                 (fw-full? (and (fastweight-match-result? fw-hit)
                                (fx= (fastweight-match-result-residual-holes
                                       (:- fw-hit fastweight-match-result))
                                     0)))
                 (fw-part? (and (fastweight-match-result? fw-hit)
                                (fx> (fastweight-match-result-residual-holes
                                       (:- fw-hit fastweight-match-result))
                                     0)))
                 ;; Probe whether DFA forced-span or suffix drafter is mounted
                 (has-dfa? (and req.dfa-oracle #t))
                 (has-suf? (and req.suffix-drafter #t))
                 (tier     (select-live-serving-tier-inline
                             LiveSubstrateEngine. LiveKbpBitPlaneRegime.
                             l0-hit? fw-full? fw-part?
                             (if has-dfa? 1 0) has-suf? req.cold-bypass?))
                 (rbudget  (residency-wave-guard-snapshot-budget 8 8 12000))
                 (out-txt  "")
                 (g-waves  0)
                 (d-read   0)
                 (d-saved  0)
                 (dfa-toks 0)
                 (dfa-max-chunk 0)
                 (p1-skip? #f)
                 (p0-recomp 0)
                 (kbp-m    0)
                 (kbp-e    0)
                 (done-cnt 1)
                 (t-status 'ok))
            (with-cleanup-fast
              (when lh
                (using (lg lg-if :- LeaseLedgerIface)
                  (lg.release! lh)))
              (cond
                ;; TIER 0: Exact L0 Short-Circuit (0 GPU waves, 0 DRAM — immune to pressure!)
                ((eq? tier 'tier-0-l0-exact)
                 (let ((ans (:- l0-ans :string)))
                   (set! out-txt ans)
                   (set! g-waves 0)
                   (set! d-read 0)
                   (set! d-saved req.dense-turn-bytes)
                   (%emit-single-span-done! req.emitter req.req-id req.model-name req.is-chat? ans)
                   (unless (eq? (residency-wave-budget-pressure rbudget) 'nominal)
                     (residency-wave-guard-record-zero-gpu-save!))
                   (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 0 1)))

                ;; TIER 1: Complete Symbolic Fast-Weight (0 GPU waves, 0 DRAM — immune to pressure!)
                ((eq? tier 'tier-1-fastweight-full)
                 (let ((ans (fastweight-match-result-instantiated-text
                              (:- fw-hit fastweight-match-result))))
                   (set! out-txt ans)
                   (set! g-waves 0)
                   (set! d-read 0)
                   (set! d-saved req.dense-turn-bytes)
                   (%emit-single-span-done! req.emitter req.req-id req.model-name req.is-chat? ans)
                   (unless (eq? (residency-wave-budget-pressure rbudget) 'nominal)
                     (residency-wave-guard-record-zero-gpu-save!))
                   (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 1 1)))

                ;; TIER 2..4 GPU-touching tiers: strictly guarded by single-machine RAII
                ;; `residency-wave-guard-execute!` (borrow-fenced & desktop anti-stutter)!
                (else
                 (residency-wave-guard-execute!
                   (lambda ()
                     (cond
                       ;; TIER 2: Partial Fast-Weight -> Space-Like M-Cone Hole Fill
                       ((eq? tier 'tier-2-fastweight-mcone)
                        (let* ((tpl  (fastweight-match-result-instantiated-text
                                       (:- fw-hit fastweight-match-result)))
                               (wf-r (make-wave-f-turn-request
                                       req.req-id req.model-name req.is-chat? req.prompt-str
                                       req.regime-sym 1 (fxmax 1 (residency-wave-budget-max-holes rbudget))
                                       2 10 16 10
                                       req.emitter req.kbp-decoder req.batched-actuator
                                       req.decode-piece-fn req.lease-vec-4d #f #f))
                               (rcpt (execute-wave-f-turn-actor! sp.wave-f-sup wf-r))
                               (wfst (wave-f-turn-receipt-status rcpt)))
                          (set! out-txt (if (fx> (string-length (wave-f-turn-receipt-output-text rcpt)) 0)
                                          (wave-f-turn-receipt-output-text rcpt)
                                          (if (eq? wfst 'ok) tpl "")))
                          (set! g-waves (wave-f-turn-receipt-gpu-waves-executed rcpt))
                          (set! d-read  (wave-f-turn-receipt-dram-bytes-read rcpt))
                          (set! d-saved (fxmax 0 (fx- req.dense-turn-bytes d-read)))
                          (set! done-cnt (if (wave-f-turn-receipt-done-emitted? rcpt) 1 0))
                          (set! t-status (if (eq? wfst 'aborted-dred) 'aborted-dred (if (fx= done-cnt 1) 'ok 'aborted-error)))
                          (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 2 1)))

                       ;; TIER 3: Byte-DFA Forced-Span + Workspace Suffix Span-First
                       ((eq? tier 'tier-3-dfa-span-first)
                        (let* ((reg   (if (eq? req.regime-sym 'tool-call) ToolCallRegime. CodingEditRegime.))
                               (ora   (or req.dfa-oracle (make-noop-span-oracle-iface)))
                               (drf   (or req.suffix-drafter (make-bypass-span-drafter-iface)))
                               (eff-g (fxmax 1 (residency-wave-budget-max-gamma rbudget)))
                               (plan  (make-turn-span-plan
                                        req.regime-sym reg req.cone-mask 1 1 1 1
                                        #f #f #t #t #t #f 16 eff-g req.lease-vec-4d ora drf))
                               (sreq  (make-span-turn-request
                                        req.req-id req.model-name req.is-chat?
                                        (fxmax 1 req.max-tokens) 1 0 plan
                                        req.emitter req.wave-actuator
                                        req.decode-piece-fn #f #f #f req.eos-ids '()
                                        req.dense-turn-bytes 0 32 16 10.0 2.0 0.5))
                               (srcpt (execute-span-turn-actor! sp.span-sup sreq)))
                          (set! out-txt  (span-turn-receipt-output-text srcpt))
                          (set! g-waves  (span-turn-receipt-gpu-waves srcpt))
                          (set! d-read   (span-turn-receipt-dram-bytes-read srcpt))
                          (set! d-saved  (span-turn-receipt-dram-bytes-saved srcpt))
                          (set! dfa-toks (span-turn-receipt-r1-forced-tokens srcpt))
                          (set! dfa-max-chunk
                                (let ((unw (and req.dfa-oracle (interface-instance-object req.dfa-oracle))))
                                  (if (live-dfa-substrate-oracle? unw)
                                    (live-dfa-oracle-max-chunk (:- unw live-dfa-substrate-oracle))
                                    (if (fx> g-waves 0)
                                      (fxquotient (fx+ dfa-toks (fx- g-waves 1)) g-waves)
                                      dfa-toks))))
                          (set! done-cnt (span-turn-receipt-done-emitted-count srcpt))
                          (set! t-status (if (fx= done-cnt 1) 'ok 'aborted-error))
                          (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 3 1)))

                       ;; TIER 4: Live KBP Bilinear Progressive Bit-Plane + MoE + Local Exit
                       (else
                        (let* ((wfreq (make-wave-f-turn-request
                                        req.req-id req.model-name req.is-chat? req.prompt-str
                                        'cold-novelty (fxmax 1 (fxmin 4 req.max-tokens))
                                        (fxmax 1 (residency-wave-budget-max-holes rbudget))
                                        2 10 16 10
                                        req.emitter req.kbp-decoder req.batched-actuator
                                        req.decode-piece-fn req.lease-vec-4d #f #f))
                               (wrcpt (execute-wave-f-turn-actor! sp.wave-f-sup wfreq))
                               (wfst  (wave-f-turn-receipt-status wrcpt)))
                          (set! out-txt   (wave-f-turn-receipt-output-text wrcpt))
                          (set! g-waves   (wave-f-turn-receipt-gpu-waves-executed wrcpt))
                          (set! d-read    (wave-f-turn-receipt-dram-bytes-read wrcpt))
                          (set! d-saved   (wave-f-turn-receipt-dram-bytes-saved wrcpt))
                          (set! p1-skip?  (and (fx> (wave-f-turn-receipt-msb-skips wrcpt) 0)
                                               (fx= (wave-f-turn-receipt-lsb-upgrades wrcpt) 0)))
                          (let ((unw-dec (and req.kbp-decoder (interface-instance-object req.kbp-decoder))))
                            (if (live-kbp-progressive-bitplane-decoder? unw-dec)
                              (let ((raw-dec (:- unw-dec live-kbp-progressive-bitplane-decoder)))
                                (when (fx> (wave-f-turn-receipt-msb-skips wrcpt) 0)
                                  (live-kbp-decoder-record-plane1-skip!
                                    raw-dec (wave-f-turn-receipt-msb-skips wrcpt)))
                                (set! p0-recomp
                                      (atomic-fxbox-ref
                                        (live-kbp-progressive-bitplane-decoder-plane0-recomp-b raw-dec)
                                        (memory-order acquire))))
                              (set! p0-recomp 0)))
                          (set! kbp-m     (if p1-skip? 30 5))
                          (set! kbp-e     10)
                          (set! done-cnt  (if (wave-f-turn-receipt-done-emitted? wrcpt) 1 0))
                          (set! t-status  (if (eq? wfst 'aborted-dred) 'aborted-dred (if (fx= done-cnt 1) 'ok 'aborted-error)))
                          (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 4 1)))))
                   (lambda (_deny-reason)
                     (set! out-txt "")
                     (set! g-waves 0)
                     (set! d-read 0)
                     (set! d-saved 0)
                     (set! done-cnt 0)
                     (set! t-status 'aborted-residency-pressure))))))
            ;; Non-blocking async Lane-B distillation cast (`0 us` stall, paused under `'warn`/`'critical`!)
            (let* ((enq? (and (eq? t-status 'ok)
                              req.auto-distill?
                              (residency-wave-budget-allow-lane-b? rbudget)
                              (not req.cold-bypass?)
                              (not l0-hit?)
                              (not fw-full?)
                              (fx> (string-length out-txt) 0)
                              (live-convergence-observe-completion-async!
                                sup req.regime-sym req.prompt-str out-txt req.cone-mask
                                start-wep start-pep start-rep)))
                   (lcons?  (lease-ledger-conserved-fast? sp.lease-ledger-raw))
                   (ev-kind (if (or (eq? t-status 'aborted-dred)
                                    (eq? t-status 'aborted-residency-pressure))
                              'abort-dred 'serve-tier))
                   (p1-chk  (if (or (eq? ev-kind 'abort-dred)
                                    (and (eq? tier 'tier-4-kbp-progressive) p1-skip?))
                              0 d-read)))
              (when (eq? t-status 'aborted-dred)
                (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 12 1))
              (let-values (((ref-ok? ref-rsn)
                            (verify-live-convergence-turn-inline
                              ev-kind tier dfa-max-chunk 16 4 0
                              kbp-m kbp-e p0-recomp p1-chk 0 done-cnt 0 lcons?)))
                (telemetry-sink-record-slot!
                  default-live-convergence-telemetry-sink
                  (if ref-ok? 10 11) 1)
                (atomic-fxbox-fetch-add! sp.turns-box 1 (memory-order relaxed))
                (make-live-convergence-turn-receipt
                  req.req-id t-status tier out-txt g-waves d-read d-saved dfa-toks
                  p1-skip? p0-recomp done-cnt 0 lcons? enq? ref-ok? ref-rsn)))))))))

;; ============================================================================
;; 5. Native `:std/actor` Supervisor + Non-Blocking Lane-B Distillation Worker
;; ============================================================================

(def (start-live-convergence-supervisor! (bridge-opt #f)
                                         (span-sup-opt #f)
                                         (wave-f-sup-opt #f))
  => live-convergence-supervisor
  (let* ((owns-br? (not (post-bandwidth-live-bridge? bridge-opt)))
         (br       (if owns-br? (post-bandwidth-live-bridge-create) (:- bridge-opt post-bandwidth-live-bridge)))
         (_boot    (unless (post-bandwidth-serving-online? br)
                     (post-bandwidth-boot-serving-plane! br 1)))
         (owns-sp? (not (span-kernel-supervisor? span-sup-opt)))
         (sp-sup   (if owns-sp?
                     (start-span-kernel-supervisor! total-4d-vec: '(16777216 16777216 16777216 1048576))
                     (:- span-sup-opt span-kernel-supervisor)))
         (owns-wf? (not (wave-f-kernel-supervisor? wave-f-sup-opt)))
         (wf-sup   (if owns-wf?
                     (start-wave-f-kernel-supervisor! #f #f '(16777216 16777216 16777216 1048576))
                     (:- wave-f-sup-opt wave-f-kernel-supervisor)))
         (ledger   (make-lease-ledger
                     '(16777216 16777216 16777216 1048576) LeasePolicyBase. #f 'live-convergence-ledger))
         (lg-if    (cast LeaseLedgerIface ledger))
         (nshards  (fxmax 1 (##current-vm-processor-count)))
         (nlb      (fxmax 1 (fxquotient nshards 2)))
         (s-peers  (make-vector nshards #f))
         (s-ths    (make-vector nshards #f))
         (s-rdys   (make-vector nshards #f))
         (lb-peers (make-vector nlb #f))
         (lb-ths   (make-vector nlb #f))
         (lb-rdys  (make-vector nlb #f))
         (rr-b     (make-atomic-fxbox 0))
         (lb-rr-b  (make-atomic-fxbox 0))
         (turns-b  (make-atomic-fxbox 0))
         (enq-b    (make-atomic-fxbox 0))
         (done-b   (make-atomic-fxbox 0))
         (stale-b  (make-atomic-fxbox 0))
         (admit-b  (make-atomic-fxbox 0))
         (cls-b    (make-atomic-fxbox 0))
         (sup-box  (box #f))
         ;; NCPU-sharded parallel async Lane-B distillation actors (fire-and-forget `->` casts!)
         (spawn-lb!
          (lambda ((lid : :fixnum))
            (let* ((rdy (make-completion))
                   (th  (spawn/name (string-append "live-conv-lane-b-" (number->string lid))
                          (lambda ()
                            (completion-post! rdy #t)
                            (let loop ()
                              (<- protocol: proto:/kontinuum-lane-b-distiller
                                (['distill-obs reg-sym p-str o-str cmask s-wep s-pep s-rep]
                                 (let-values (((c-wep c-pep c-rep) (post-bandwidth-bridge-epochs br)))
                                   (if (and (fx= s-wep c-wep) (fx= s-pep c-pep) (fx= s-rep c-rep))
                                     (let ((res (with-catch
                                                  (lambda (_e) (cons #f 'distill-error))
                                                  (lambda ()
                                                    (execute-wave-f-distill-observation!
                                                      wf-sup reg-sym p-str o-str cmask 101 202)))))
                                       (when (and (pair? res) (car res))
                                         (atomic-fxbox-fetch-add! admit-b 1 (memory-order relaxed))
                                         (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 6 1)))
                                     (begin
                                       (atomic-fxbox-fetch-add! stale-b 1 (memory-order relaxed))
                                       (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 7 1))))
                                 (atomic-fxbox-fetch-add! done-b 1 (memory-order relaxed))
                                 (loop))
                                (['flush]
                                 (--> `((enqueued . ,(atomic-fxbox-ref enq-b (memory-order acquire)))
                                        (processed . ,(atomic-fxbox-ref done-b (memory-order acquire)))
                                        (admitted . ,(atomic-fxbox-ref admit-b (memory-order acquire)))
                                        (stale-rejected . ,(atomic-fxbox-ref stale-b (memory-order acquire)))))
                                 (loop))
                                (['shutdown]
                                 (--> 'lane-b-stopped))))))))
              (vector-set! lb-ths lid th)
              (vector-set! lb-peers lid (LocalActor th))
              (vector-set! lb-rdys lid rdy))))
         (_init-lb
          (let lp ((i 0))
            (when (fx< i nlb)
              (spawn-lb! i)
              (lp (fx+ i 1)))))
         (lb-th   (vector-ref lb-ths 0))
         (lb-peer (vector-ref lb-peers 0))
         ;; NCPU-sharded parallel `:std/actor` serving coordinator mesh!
         (spawn-coord!
          (lambda ((sid : :fixnum))
            (let* ((rdy (make-completion))
                   (th  (spawn/name (string-append "live-conv-coordinator-" (number->string sid))
                          (lambda ()
                            (completion-post! rdy #t)
                            (let loop ()
                              (<- protocol: proto:/kontinuum-live-convergence
                                (['serve-turn treq]
                                 (let ((env @envelope)
                                       (sp  (:- (unbox sup-box) live-convergence-supervisor)))
                                   (spawn/name "live-conv-turn-worker"
                                     (lambda ()
                                       (let ((ans (with-catch
                                                    (lambda (e) (cons 'error (error-message e)))
                                                    (lambda ()
                                                      (%execute-five-tier-turn!
                                                        sp (:- treq live-convergence-turn-request))))))
                                         (send-reply! ans env)))))
                                 (loop))
                                (['fact-mutation fid valid?]
                                 (let* ((cmask (if (and (string? fid) (fx> (string-length fid) 0))
                                                 (fact-id->cone-mask (:- fid :string))
                                                 1))
                                        (_br   (post-bandwidth-on-fact-mutation! br (:- fid :string) (and valid? #t))))
                                   (--> (cons cmask 'evicted)))
                                 (loop))
                                (['causal-rewind]
                                 (let* ((all-mask #x000FFFFFFFFFFFFF)
                                        (_br      (post-bandwidth-guarded-rewind! br 0 0 all-mask))
                                        (wfres    (wave-f-supervisor-trigger-dred-invalidation! wf-sup all-mask)))
                                   (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 9 1)
                                   (--> wfres))
                                 (loop))
                                (['guarded-rewind target-pos sse-flushed-pos rmask]
                                 (let* ((tp   (:- target-pos :fixnum))
                                        (sf   (:- sse-flushed-pos :fixnum))
                                        (mask (:- rmask :fixnum))
                                        (ok?  (post-bandwidth-guarded-rewind! br tp sf mask)))
                                   (when ok?
                                     (wave-f-supervisor-trigger-dred-invalidation! wf-sup mask)
                                     (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 9 1))
                                   (--> ok?))
                                 (loop))
                                (['stats]
                                 (let-values (((wep pep rep) (post-bandwidth-bridge-epochs br)))
                                   (--> `((turns-served       . ,(atomic-fxbox-ref turns-b (memory-order acquire)))
                                          (coordinator-shards . ,nshards)
                                          (lane-b-shards      . ,nlb)
                                          (lane-b-enqueued    . ,(atomic-fxbox-ref enq-b (memory-order acquire)))
                                          (lane-b-processed   . ,(atomic-fxbox-ref done-b (memory-order acquire)))
                                          (lane-b-admitted    . ,(atomic-fxbox-ref admit-b (memory-order acquire)))
                                          (lane-b-stale-rej   . ,(atomic-fxbox-ref stale-b (memory-order acquire)))
                                          (world-epoch        . ,wep)
                                          (policy-epoch       . ,pep)
                                          (rewind-epoch       . ,rep)
                                          (lease-conserved?   . ,(lease-ledger-conserved? ledger)))))
                                 (loop))
                                (['shutdown]
                                 (atomic-fxbox-set! cls-b 1 (memory-order release))
                                 (--> 'shutdown-ok))))))))
              (vector-set! s-ths sid th)
              (vector-set! s-peers sid (LocalActor th))
              (vector-set! s-rdys sid rdy))))
         (_init-shards
          (let lp ((i 0))
            (when (fx< i nshards)
              (spawn-coord! i)
              (lp (fx+ i 1)))))
         (co-th   (vector-ref s-ths 0))
         (co-peer (vector-ref s-peers 0))
         (sup (make-live-convergence-supervisor
                co-peer co-th s-peers s-ths rr-b lb-peer lb-th lb-peers lb-ths lb-rr-b
                br owns-br? sp-sup owns-sp? wf-sup owns-wf?
                ledger lg-if turns-b enq-b done-b stale-b admit-b cls-b)))
    (set-box! sup-box sup)
    ;; Auto-register bridge-scoped DRED observer so ANY `fact_updates` mutation
    ;; (including live HTTP `apply-fact-update-one!` -> `post-bandwidth-on-fact-mutation!`)
    ;; or semantic config reload synchronously invalidates overlapping symbolic fast-weights!
    (post-bandwidth-register-bridge-observer!
      br 'live-convergence-dred-sync
      (lambda (op mask _fact-id _wep)
        (unless (wave-f-kernel-supervisor-closed? wf-sup)
          (cond
            ((eq? op 'retract)
             (wave-f-supervisor-trigger-dred-invalidation! wf-sup (if (and (fixnum? mask) (fx> mask 0)) mask 1))
             (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 8 1))
            ((eq? op 'policy-bump)
             (wave-f-supervisor-trigger-dred-invalidation! wf-sup #x000FFFFFFFFFFFFF)
             (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 9 1))))))
    (let wait-lb ((i 0))
      (when (fx< i nlb)
        (completion-wait! (vector-ref lb-rdys i))
        (wait-lb (fx+ i 1))))
    (let wait-lp ((i 0))
      (when (fx< i nshards)
        (completion-wait! (vector-ref s-rdys i))
        (wait-lp (fx+ i 1))))
    sup))

(def (live-convergence-supervisor-closed? (sup : live-convergence-supervisor)) => :boolean
  (fx= (atomic-fxbox-ref (live-convergence-supervisor-closed-box sup) (memory-order acquire)) 1))

(def (live-convergence-supervisor-shard-count (sup : live-convergence-supervisor)) => :fixnum
  (vector-length (live-convergence-supervisor-serve-peers sup)))

(def (live-convergence-lane-b-shard-count (sup : live-convergence-supervisor)) => :fixnum
  (vector-length (live-convergence-supervisor-lane-b-peers sup)))

(def (stop-live-convergence-supervisor! (sup : live-convergence-supervisor)) => :void
  (unless (live-convergence-supervisor-closed? sup)
    (post-bandwidth-unregister-bridge-observer!
      (live-convergence-supervisor-bridge sup) 'live-convergence-dred-sync)
    (with-catch void (lambda () (live-convergence-flush-lane-b! sup 5.0)))
    (let* ((lpeers (live-convergence-supervisor-lane-b-peers sup))
           (nl     (vector-length lpeers)))
      (let lp ((i 0))
        (when (fx< i nl)
          (with-catch void
            (lambda ()
              (actor-call (:- (vector-ref lpeers i) Peer)
                          (list 'shutdown) proto:/kontinuum-lane-b-distiller timeout: 5.0)))
          (lp (fx+ i 1)))))
    (let* ((peers (live-convergence-supervisor-serve-peers sup))
           (n     (vector-length peers)))
      (let lp ((i 0))
        (when (fx< i n)
          (with-catch void
            (lambda ()
              (actor-call (:- (vector-ref peers i) Peer)
                          (list 'shutdown) proto:/kontinuum-live-convergence timeout: 5.0)))
          (lp (fx+ i 1)))))
    (atomic-fxbox-set! (live-convergence-supervisor-closed-box sup) 1 (memory-order release))
    (lease-ledger-close! (live-convergence-supervisor-lease-ledger-raw sup))
    (when (live-convergence-supervisor-owns-wave-f-sup? sup)
      (stop-wave-f-kernel-supervisor! (live-convergence-supervisor-wave-f-sup sup)))
    (when (live-convergence-supervisor-owns-span-sup? sup)
      (stop-span-kernel-supervisor! (live-convergence-supervisor-span-sup sup)))
    (when (live-convergence-supervisor-owns-bridge? sup)
      (post-bandwidth-bridge-close! (live-convergence-supervisor-bridge sup))))
  (void))

(def (live-convergence-supervisor-stats (sup : live-convergence-supervisor)) => :list
  (:- (actor-call (:- (live-convergence-supervisor-peer sup) Peer)
                  (list 'stats) proto:/kontinuum-live-convergence timeout: 5.0)
      :list))

(def (live-convergence-on-fact-mutation! (sup : live-convergence-supervisor)
                                         (fact-id : :string)
                                         (valid? : :boolean := #f))
  (actor-call (:- (live-convergence-supervisor-peer sup) Peer)
              (list 'fact-mutation fact-id valid?)
              proto:/kontinuum-live-convergence timeout: 5.0))

(def (live-convergence-on-causal-rewind! (sup : live-convergence-supervisor))
  (actor-call (:- (live-convergence-supervisor-peer sup) Peer)
              (list 'causal-rewind)
              proto:/kontinuum-live-convergence timeout: 5.0))

;; Watermark-fenced guarded causal rewind: fails closed (`#f`) when
;; `target-pos < max(sse-flushed-pos, tool-commit-floor)`!
(def (live-convergence-guarded-rewind! (sup : live-convergence-supervisor)
                                       (target-pos : :fixnum)
                                       (sse-flushed-pos : :fixnum)
                                       (rewind-mask : :fixnum := #x000FFFFFFFFFFFFF)) => :boolean
  (and (actor-call (:- (live-convergence-supervisor-peer sup) Peer)
                   (list 'guarded-rewind target-pos sse-flushed-pos rewind-mask)
                   proto:/kontinuum-live-convergence timeout: 5.0)
       #t))

;; Zero-extra-hop direct-actor 5-tier execution when caller is ALREADY an actor/HTTP thread!
(def (execute-live-convergence-turn-direct! (sup : live-convergence-supervisor)
                                            (treq : live-convergence-turn-request))
  => live-convergence-turn-receipt
  (%execute-five-tier-turn! sup treq))

(def (serve-live-convergence-turn! (sup : live-convergence-supervisor)
                                   (treq : live-convergence-turn-request)
                                   (timeout-s : :real := 15.0))
  => live-convergence-turn-receipt
  (let* ((peers (live-convergence-supervisor-serve-peers sup))
         (idx   (fxmodulo (atomic-fxbox-fetch-add!
                            (live-convergence-supervisor-rr-box sup) 1 (memory-order relaxed))
                          (vector-length peers)))
         (ans   (actor-call (:- (vector-ref peers idx) Peer)
                            (list 'serve-turn treq)
                            proto:/kontinuum-live-convergence timeout: timeout-s)))
    (if (live-convergence-turn-receipt? ans)
      (:- ans live-convergence-turn-receipt)
      (error "serve-live-convergence-turn!: unexpected reply" ans))))
