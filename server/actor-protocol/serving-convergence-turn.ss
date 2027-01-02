;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/serving-convergence-turn
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Five-tier entropy-law serving escalation engine, non-blocking background
;;; distiller enqueue/flush helpers, typed records, and telemetry sink.

(import :std/actor
        :std/control
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/effects
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/runtime/epistemic-collapse/features/kbp-bilinear-decoder/decoder
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/substrate-wave-actuator
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor)

(export
  proto:/kontinuum-serving-convergence
  proto:/kontinuum-lane-b-distiller
  default-serving-convergence-telemetry-sink
  (struct-out serving-convergence-supervisor)
  (struct-out serving-convergence-turn-request)
  (struct-out serving-convergence-turn-receipt)
  serving-convergence-supervisor-closed?
  serving-convergence-observe-completion-async!
  serving-convergence-flush-lane-b!
  %execute-epistemic-cascade-turn!)

(def proto:/kontinuum-serving-convergence "/tao3k/kontinuum/live-convergence/v1")
(def proto:/kontinuum-lane-b-distiller "/tao3k/kontinuum/lane-b-distiller/v1")

;; Slots:
;;   0=tier0-l0-hits           1=tier1-fastweight-hits    2=tier2-mcone-hits
;;   3=tier3-dfa-span-turns    4=tier4-kbp-prog-turns     5=lane-b-async-enqueued
;;   6=lane-b-distill-admitted 7=lane-b-stale-rejected    8=dred-fact-evictions
;;   9=causal-rewind-evictions 10=refinement-ok          11=refinement-fail
;;  12=dred-aborted-turns     13=shutdown-faults
(def default-serving-convergence-telemetry-sink
  (make-still-telemetry-sink
    16
    '(serving-conv-tier0-l0-hits
      serving-conv-tier1-fastweight-hits
      serving-conv-tier2-mcone-hits
      serving-conv-tier3-dfa-span-turns
      serving-conv-tier4-kbp-prog-turns
      serving-conv-lane-b-async-enqueued
      serving-conv-lane-b-distill-admitted
      serving-conv-lane-b-stale-rejected
      serving-conv-dred-fact-evictions
      serving-conv-causal-rewind-evictions
      serving-conv-refinement-ok
      serving-conv-refinement-fail
      serving-conv-dred-aborted-turns
      serving-conv-shutdown-faults)))

(defstruct serving-convergence-supervisor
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
   (bridge             : epistemic-bridge)
   (owns-bridge?       : :boolean)
   (span-sup           : span-kernel-supervisor)
   (owns-span-sup?     : :boolean)
   (bitplane-fw-sup         : bitplane-fw-kernel-supervisor)
   (owns-bitplane-fw-sup?   : :boolean)
   (lease-ledger-raw   : resource-lease-ledger)
   (lease-ledger-iface : :t)
   (turns-box          : :t)                       ;; atomic-fxbox
   (lane-b-enq-box     : :t)                       ;; atomic-fxbox
   (lane-b-done-box    : :t)                       ;; atomic-fxbox
   (lane-b-stale-box   : :t)                       ;; atomic-fxbox
   (lane-b-admit-box   : :t)                       ;; atomic-fxbox
   (closed-box         : :t)                       ;; atomic-fxbox
   (dispatch-pool      : :t))                      ;; persistent actor-dispatch-pool
  final: #t)

(defstruct serving-convergence-turn-request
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

(defstruct serving-convergence-turn-receipt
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

(def (serving-convergence-supervisor-closed? (sup : serving-convergence-supervisor)) => :boolean
  (fx= (atomic-fxbox-ref (serving-convergence-supervisor-closed-box sup) (memory-order acquire)) 1))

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
(def (serving-convergence-observe-completion-async! (sup : serving-convergence-supervisor)
                                                 (regime-sym : :symbol)
                                                 (prompt-str : :string)
                                                 (output-str : :string)
                                                 (cone-mask : :fixnum)
                                                 (start-wep : :fixnum)
                                                 (start-pep : :fixnum)
                                                 (start-rep : :fixnum)) => :boolean
  (using (sp sup :- serving-convergence-supervisor)
    (if (or (serving-convergence-supervisor-closed? sup)
            (fx<= (string-length prompt-str) 0)
            (fx<= (string-length output-str) 0))
      #f
      (let* ((lps sp.lane-b-peers)
             (idx (fxmodulo (atomic-fxbox-fetch-add! sp.lane-b-rr-box 1 (memory-order relaxed))
                            (vector-length lps))))
        (atomic-fxbox-fetch-add! sp.lane-b-enq-box 1 (memory-order relaxed))
        (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 5 1)
        (-> (:- (vector-ref lps idx) Peer)
            (list 'distill-obs regime-sym prompt-str output-str cone-mask
                  start-wep start-pep start-rep)
            proto:/kontinuum-lane-b-distiller)
        #t))))

;; Deterministic sync barrier across ALL Lane-B distiller shards (zero sleep flakes).
(def (serving-convergence-flush-lane-b! (sup : serving-convergence-supervisor)
                                     (timeout-s : :real := 10.0)) => :list
  (if (serving-convergence-supervisor-closed? sup)
    '()
    (let* ((lps (serving-convergence-supervisor-lane-b-peers sup))
           (n   (vector-length lps))
           (last-res '()))
      (let lp ((i 0))
        (when (fx< i n)
          (set! last-res
                (:- (actor-direct-call (:- (vector-ref lps i) Peer)
                                              (list 'flush)
                                              proto:/kontinuum-lane-b-distiller
                                              timeout: timeout-s)
                    :list))
          (lp (fx+ i 1))))
      last-res)))

;; ============================================================================
;; 4. Adaptive Epistemic Cascade Execution Core
;; ============================================================================

(def (%execute-epistemic-cascade-turn! (sup : serving-convergence-supervisor)
                               (tr : serving-convergence-turn-request))
  => serving-convergence-turn-receipt
  (using ((sp  sup :- serving-convergence-supervisor)
          (req tr  :- serving-convergence-turn-request))
    (let* ((lg-if sp.lease-ledger-iface)
           (lvec  req.lease-vec-4d)
           (lkey  req.req-id))
      (let-values (((start-wep start-pep start-rep)
                    (epistemic-bridge-epochs sp.bridge)))
        (let* ((ldec (using (lg lg-if :- LeaseLedgerIface)
                       (lg.acquire! lkey lvec #f '())))
               (lh   (and (lease-decision-admitted? ldec)
                          (lease-decision-handle ldec))))
          ;; Tier Probes: 0 -> 1 -> 2 -> 3 -> 4 (strictly exclusive: <= 1 tier serves!)
          (let* ((phash   (%conv-str-hash req.prompt-str))
                 (l0-ans  (if (or req.cold-bypass? (not req.spec-complete?))
                            #f
                            (epistemic-try-http-short-circuit-val!
                              sp.bridge phash 0 req.cone-mask #t req.prompt-str 0 #f 0)))
                 (l0-hit? (string? l0-ans))
                 (fw-hit  (if (or l0-hit? req.cold-bypass?)
                            #f
                            (bitplane-fw-supervisor-match-fastweight
                              sp.bitplane-fw-sup req.prompt-str req.regime-sym)))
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
                 (tier     (select-serving-tier-inline
                             SubstrateEngine. KbpBitPlaneRegime.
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
                   (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 0 1)))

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
                   (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 1 1)))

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
                               (wf-r (make-bitplane-fw-turn-request
                                       req.req-id req.model-name req.is-chat? req.prompt-str
                                       req.regime-sym 1 (fxmax 1 (residency-wave-budget-max-holes rbudget))
                                       2 10 16 10
                                       req.emitter req.kbp-decoder req.batched-actuator
                                       req.decode-piece-fn req.lease-vec-4d #f #f))
                               (rcpt (execute-bitplane-fw-turn-actor! sp.bitplane-fw-sup wf-r))
                               (wfst (bitplane-fw-turn-receipt-status rcpt)))
                          (set! out-txt (if (fx> (string-length (bitplane-fw-turn-receipt-output-text rcpt)) 0)
                                          (bitplane-fw-turn-receipt-output-text rcpt)
                                          (if (eq? wfst 'ok) tpl "")))
                          (set! g-waves (bitplane-fw-turn-receipt-gpu-waves-executed rcpt))
                          (set! d-read  (bitplane-fw-turn-receipt-dram-bytes-read rcpt))
                          (set! d-saved (fxmax 0 (fx- req.dense-turn-bytes d-read)))
                          (set! done-cnt (if (bitplane-fw-turn-receipt-done-emitted? rcpt) 1 0))
                          (set! t-status (if (eq? wfst 'aborted-dred) 'aborted-dred (if (fx= done-cnt 1) 'ok 'aborted-error)))
                          (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 2 1)))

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
                                  (if (dfa-substrate-oracle? unw)
                                    (dfa-oracle-max-chunk (:- unw dfa-substrate-oracle))
                                    (if (fx> g-waves 0)
                                      (fxquotient (fx+ dfa-toks (fx- g-waves 1)) g-waves)
                                      dfa-toks))))
                          (set! done-cnt (span-turn-receipt-done-emitted-count srcpt))
                          (set! t-status (if (fx= done-cnt 1) 'ok 'aborted-error))
                          (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 3 1)))

                       ;; TIER 4: Live KBP Bilinear Progressive Bit-Plane + MoE + Local Exit
                       (else
                        (let* ((wfreq (make-bitplane-fw-turn-request
                                        req.req-id req.model-name req.is-chat? req.prompt-str
                                        'cold-novelty (fxmax 1 (fxmin 4 req.max-tokens))
                                        (fxmax 1 (residency-wave-budget-max-holes rbudget))
                                        2 10 16 10
                                        req.emitter req.kbp-decoder req.batched-actuator
                                        req.decode-piece-fn req.lease-vec-4d #f #f))
                               (wrcpt (execute-bitplane-fw-turn-actor! sp.bitplane-fw-sup wfreq))
                               (wfst  (bitplane-fw-turn-receipt-status wrcpt)))
                          (set! out-txt   (bitplane-fw-turn-receipt-output-text wrcpt))
                          (set! g-waves   (bitplane-fw-turn-receipt-gpu-waves-executed wrcpt))
                          (set! d-read    (bitplane-fw-turn-receipt-dram-bytes-read wrcpt))
                          (set! d-saved   (bitplane-fw-turn-receipt-dram-bytes-saved wrcpt))
                          (set! p1-skip?  (and (fx> (bitplane-fw-turn-receipt-msb-skips wrcpt) 0)
                                               (fx= (bitplane-fw-turn-receipt-lsb-upgrades wrcpt) 0)))
                          (let ((unw-dec (and req.kbp-decoder (interface-instance-object req.kbp-decoder))))
                            (if (kbp-progressive-bitplane-decoder? unw-dec)
                              (let ((raw-dec (:- unw-dec kbp-progressive-bitplane-decoder)))
                                (when (fx> (bitplane-fw-turn-receipt-msb-skips wrcpt) 0)
                                  (kbp-decoder-record-plane1-skip!
                                    raw-dec (bitplane-fw-turn-receipt-msb-skips wrcpt)))
                                (set! p0-recomp
                                      (atomic-fxbox-ref
                                        (kbp-progressive-bitplane-decoder-plane0-recomp-b raw-dec)
                                        (memory-order acquire))))
                              (set! p0-recomp 0)))
                          (set! kbp-m     (if p1-skip? 30 5))
                          (set! kbp-e     10)
                          (set! done-cnt  (if (bitplane-fw-turn-receipt-done-emitted? wrcpt) 1 0))
                          (set! t-status  (if (eq? wfst 'aborted-dred) 'aborted-dred (if (fx= done-cnt 1) 'ok 'aborted-error)))
                          (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 4 1)))))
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
                              (serving-convergence-observe-completion-async!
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
                (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 12 1))
              (let-values (((ref-ok? ref-rsn)
                            (verify-serving-convergence-turn-inline
                              ev-kind tier dfa-max-chunk 16 4 0
                              kbp-m kbp-e p0-recomp p1-chk 0 done-cnt 0 lcons?)))
                (telemetry-sink-record-slot!
                  default-serving-convergence-telemetry-sink
                  (if ref-ok? 10 11) 1)
                (atomic-fxbox-fetch-add! sp.turns-box 1 (memory-order relaxed))
                (make-serving-convergence-turn-receipt
                  req.req-id t-status tier out-txt g-waves d-read d-saved dfa-toks
                  p1-skip? p0-recomp done-cnt 0 lcons? enq? ref-ok? ref-rsn)))))))))
