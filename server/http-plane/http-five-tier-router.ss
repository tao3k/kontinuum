;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/http-five-tier-router
;;; Feature:   Unified HTTP 5-Tier Epistemic OpenAI Router & 128B `still`
;;;            Amplification Telemetry:
;;;              - Tier 0: Exact L0 Epistemic Short-Circuit (zero actor hop!)
;;;              - Tier 1: Complete Symbolic Fast-Weight (0 GPU waves, 0 DRAM)
;;;              - Tier 2: Partial Symbolic Fast-Weight / `hole_template` ->
;;;                        Supervised Space-Like M-Cone Hole Fill
;;;              - Tier 3: Live Byte-DFA Forced-Span + Workspace Suffix Drafter
;;;              - Tier 4: Progressive `.kbp` Bit-Plane Zero-ULP Decoding
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`, ZERO raw
;;; `mutex-lock!`.

(import 
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store
        (except-in :tao3k/kontinuum/runtime/continuation/features/think-trap/interface Feature)
        (only-in :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
                 default-think-trap-governor-iface)
        (only-in :tao3k/kontinuum/runtime/residency/features/think-continuation-trap/trap
                 run-governed-think-loop!)
        :tao3k/kontinuum/server/epistemic-plane/thought-graph-transducer-plane
        :tao3k/kontinuum/server/http-plane/jepa-duplex-serving
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/epistemic-wire-codec
        "features/short-circuit/bridge.ss")

(export
  ;; 1. 128B `still`-Slab 5-Tier HTTP Amplification Telemetry
  default-http-five-tier-telemetry-sink
  HttpFiveTierRouterCollector.
  reset-http-five-tier-telemetry!
  http-five-tier-telemetry-snapshot
  http-five-tier-telemetry-hash
  http-five-tier-distill-fault-count
  record-http-five-tier-metrics!

  ;; 2. Direct OpenAI JSON & Zero-Hop SSE Response Helpers
  make-openai-completion-json-payload
  emit-openai-direct-response!

  ;; 3. Live HTTP Tier 2 (M-Cone), Tier 3 (Byte-DFA + Suffix), & Unified 5-Tier Router
  extract-zero-gpu-canonical-prompt
  try-serve-openai-tier2-mcone!
  try-serve-openai-tier3-dfa-span!
  serve-openai-five-tier-http-direct!
  serve-openai-zero-gpu-under-pressure-core!

  ;; 4. Platform-Agnostic `<think>` Continuation-Trap & `ThoughtGraphAST` Turn Governance
  epistemic-extract-think-trap-policy
  serve-openai-governed-think-turn!
  serve-openai-thought-graph-turn!
  try-serve-openai-thought-graph-request!
  serve-openai-jepa-duplex-turn!
  try-serve-openai-jepa-duplex-request!)

;; ============================================================================
;; 1. 128B `still`-Slab 5-Tier HTTP Amplification Telemetry
;; ============================================================================

;; Slots:
;;   0=tier0-hits  1=tier1-hits  2=tier2-hits  3=tier3-hits  4=tier4-hits
;;   5=tokens-emitted  6=gpu-waves  7=dram-bytes-read  8=dram-bytes-saved
;;   9=sse-watermark-sum  10=dred-aborts  11=fallback-misses
(def default-http-five-tier-telemetry-sink
  (make-still-telemetry-sink
    16
    '(http-tier0-l0-exact-hits
      http-tier1-fastweight-full-hits
      http-tier2-mcone-hole-hits
      http-tier3-dfa-span-hits
      http-tier4-kbp-progressive-hits
      http-total-tokens-emitted
      http-total-gpu-waves
      http-total-dram-bytes-read
      http-total-dram-bytes-saved
      http-sse-flushed-watermark-sum
      http-dred-aborts
      http-fallback-misses
      http-distill-hook-faults)))

(.def (HttpFiveTierRouterCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'http-five-tier-router-telemetry
  implementation-name: 'still-slab-backed-http-five-tier-amplification-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-http-five-tier-telemetry-sink)
(force-object HttpFiveTierRouterCollector.)

(def (reset-http-five-tier-telemetry!) => :void
  (telemetry-sink-reset! default-http-five-tier-telemetry-sink)
  (void))

(def (%read-slot (idx : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-http-five-tier-telemetry-sink idx)))
    s))

(def (record-http-five-tier-metrics! (tier-slot : :fixnum)
                                     (tokens : :fixnum)
                                     (gpu-waves : :fixnum)
                                     (dram-read : :fixnum)
                                     (dram-saved : :fixnum)
                                     (sse-watermark : :fixnum := 0)
                                     (dred-abort? : :boolean := #f)) => :void
  (when (and (fx>= tier-slot 0) (fx<= tier-slot 4))
    (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink tier-slot 1))
  (when (fx> tokens 0)
    (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 5 tokens))
  (when (fx> gpu-waves 0)
    (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 6 gpu-waves))
  (when (fx> dram-read 0)
    (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 7 dram-read))
  (when (fx> dram-saved 0)
    (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 8 dram-saved))
  (when (fx> sse-watermark 0)
    (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 9 sse-watermark))
  (when dred-abort?
    (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 10 1))
  (void))

(def (http-five-tier-distill-fault-count) => :fixnum
  (%read-slot 12))

(def (%invoke-distill-hook-accounted! (fn : :procedure) tag txt) => :void
  (with-catch
    (lambda (_e)
      (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 12 1)
      (void))
    (lambda ()
      (fn tag txt)
      (void))))

(def (http-five-tier-telemetry-snapshot) => :list
  (let* ((t0   (%read-slot 0))
         (t1   (%read-slot 1))
         (t2   (%read-slot 2))
         (t3   (%read-slot 3))
         (t4   (%read-slot 4))
         (toks (%read-slot 5))
         (wavs (%read-slot 6))
         (dr   (%read-slot 7))
         (ds   (%read-slot 8))
         (wm   (%read-slot 9))
         (ab   (%read-slot 10))
         (miss (%read-slot 11))
         (df   (%read-slot 12))
         (amp-x100 (fxquotient (fx* toks 100) (fxmax 1 wavs))))
    `((tier0-hits            . ,t0)
      (tier1-hits            . ,t1)
      (tier2-hits            . ,t2)
      (tier3-hits            . ,t3)
      (tier4-hits            . ,t4)
      (total-served          . ,(fx+ t0 (fx+ t1 (fx+ t2 (fx+ t3 t4)))))
      (tokens-emitted        . ,toks)
      (gpu-waves             . ,wavs)
      (amplification-x100    . ,amp-x100)
      (dram-bytes-read       . ,dr)
      (dram-bytes-saved      . ,ds)
      (sse-watermark-sum     . ,wm)
      (dred-aborts           . ,ab)
      (fallback-misses       . ,miss)
      (distill-hook-faults   . ,df))))

(def (http-five-tier-telemetry-hash)
  (let ((s (http-five-tier-telemetry-snapshot)))
    (hash ("tier0_hits"          (cdr (assq 'tier0-hits s)))
          ("tier1_hits"          (cdr (assq 'tier1-hits s)))
          ("tier2_hits"          (cdr (assq 'tier2-hits s)))
          ("tier3_hits"          (cdr (assq 'tier3-hits s)))
          ("tier4_hits"          (cdr (assq 'tier4-hits s)))
          ("total_served"        (cdr (assq 'total-served s)))
          ("tokens_emitted"      (cdr (assq 'tokens-emitted s)))
          ("gpu_waves"           (cdr (assq 'gpu-waves s)))
          ("amplification_x100"  (cdr (assq 'amplification-x100 s)))
          ("dram_bytes_read"     (cdr (assq 'dram-bytes-read s)))
          ("dram_bytes_saved"    (cdr (assq 'dram-bytes-saved s)))
          ("sse_watermark_sum"   (cdr (assq 'sse-watermark-sum s)))
          ("dred_aborts"         (cdr (assq 'dred-aborts s)))
          ("fallback_misses"     (cdr (assq 'fallback-misses s)))
          ("distill_hook_faults" (cdr (assq 'distill-hook-faults s))))))

;; ============================================================================
;; 2. Direct OpenAI JSON & Zero-Hop SSE Response Helpers
;; ============================================================================

(def (%make-sync-emitter-iface)
  (let-values (((em _raw) (make-sync-buffer-span-emitter-iface)))
    em))

(def (make-openai-completion-json-payload (req-id : :string)
                                          (model-name : :string)
                                          (is-chat? : :boolean)
                                          (text : :string)
                                          (finish-reason : :string := "stop"))
  (if is-chat?
    (hash ("id" req-id)
          ("object" "chat.completion")
          ("model" model-name)
          ("choices" (list (hash ("index" 0)
                                 ("message" (hash ("role" "assistant")
                                                  ("content" text)))
                                 ("finish_reason" finish-reason)))))
    (hash ("id" req-id)
          ("object" "text_completion")
          ("model" model-name)
          ("choices" (list (hash ("index" 0)
                                 ("text" text)
                                 ("finish_reason" finish-reason)))))))

(def (%estimate-tokens (text : :string)) => :fixnum
  (let ((n (string-length text)))
    (if (fx<= n 0) 0 (fxmax 1 (fxquotient (fx+ n 3) 4)))))

;; Zero-hop direct OpenAI emission for Tier 0 (L0 Exact) and Tier 1 (Complete
;; Symbolic Fast-Weight): writes directly through the commit-barrier-protected
;; `SpanEmitterIface` when `stream? = #t` (no actor mailbox hop!) or sends one
;; clean JSON payload when `stream? = #f`.
(def (emit-openai-direct-response! resp
                                   (is-chat? : :boolean)
                                   (stream? : :boolean)
                                   (req-id : :string)
                                   (model-name : :string)
                                   (text : :string)
                                   (make-sse-emitter-fn : :procedure)
                                   (watermark-fn : :procedure)
                                   (json-override #f)
                                   (begin-sse-fn : :procedure := begin-sse-stream!)
                                   (write-json-fn : :procedure := write-json-response!))
  (let ((est-toks (%estimate-tokens text)))
    (if stream?
      (let ((writer (begin-sse-fn resp)))
        (let-values (((em-iface raw-em) (make-sse-emitter-fn writer 0)))
          (using (e em-iface :- SpanEmitterIface)
            (when (fx> (string-length text) 0)
              (e.emit-delta! req-id model-name is-chat? text))
            (e.emit-final! req-id model-name is-chat? "stop" #f #f)
            (e.emit-done!))
          (values est-toks (:- (watermark-fn raw-em) :fixnum))))
      (begin
        (write-json-fn
          resp OK
          (or json-override
              (make-openai-completion-json-payload req-id model-name is-chat? text "stop")))
        (values est-toks 0)))))

;; ============================================================================
;; 3. Tier 2 (M-Cone), Tier 3 (Byte-DFA + Suffix), & Unified 5-Tier HTTP Router
;; ============================================================================

;; Tier 2 HTTP handler: serves partial symbolic fast-weights (`residual-holes > 0`)
;; or explicit `hole_template` requests through the supervised space-like M-Cone
;; hole-filling actor. Pure 0-hole skeletons require ZERO GPU waves (works even
;; when `batched-actuator` is `#f`); multi-hole DAGs execute when `batched-actuator`
;; is supplied and fail-closed (`#f`) otherwise.
(def (try-serve-openai-tier2-mcone! resp
                                    (is-chat? : :boolean)
                                    (stream? : :boolean)
                                    (req-id : :string)
                                    (model-name : :string)
                                    (prompt-str : :string)
                                    (regime-sym : :symbol)
                                    (cone-mask : :fixnum)
                                    (template-str : :string)
                                    (mcone-sup : mcone-hole-supervisor)
                                    (conv-sup : serving-convergence-supervisor)
                                    (make-sse-emitter-fn : :procedure)
                                    (watermark-fn : :procedure)
                                    (batched-actuator #f)
                                    (decode-piece-fn #f)
                                    (begin-sse-fn : :procedure := begin-sse-stream!)
                                    (write-json-fn : :procedure := write-json-response!)
                                    (eos-ids : :list := '(-1))
                                    (on-distill-fn #f)) => :boolean
  (if (fx<= (string-length template-str) 0)
    #f
    (let* ((rb0     (residency-wave-guard-snapshot-budget))
           (max-h   (fxmax 1 (residency-wave-budget-max-holes rb0)))
           (dred-ep (epistemic-backbone-dred-epoch (mcone-hole-supervisor-backbone mcone-sup)))
           (dag     (parse-template-into-hole-dag template-str regime-sym dred-ep max-h))
           (n-holes (vector-length (mcone-hole-dag-holes dag)))
           (rbudget (if (fx> n-holes 0)
                      (residency-wave-guard-snapshot-budget n-holes #f #f)
                      rb0)))
      (if (or (and (fx> n-holes 0) (not batched-actuator))
              (and (fx> n-holes 0) (not (residency-wave-budget-admit-gpu-wave? rbudget))))
        #f
        (let-values (((start-wep start-pep start-rep)
                      (epistemic-bridge-epochs (serving-convergence-supervisor-bridge conv-sup))))
          (let* ((mreg  (if (eq? regime-sym 'tool-call) MConeToolCallRegime. MConeCodingEditRegime.))
                 (dec-f (if (procedure? decode-piece-fn) decode-piece-fn (lambda (_t) "")))
                 (act   (or batched-actuator
                            (make-closure-batched-wave-actuator-iface
                              (lambda (_h _s _sl _d _dl _cm n _mf)
                                (vector (make-vector n (vector 0 -1 0 #f 0)) 0)))))
                 (lvec  (s64vector 4 200 100 1)))
            (if stream?
              (let ((writer (begin-sse-fn resp)))
                (let-values (((em-iface raw-em) (make-sse-emitter-fn writer 0)))
                  (let* ((mreq (make-mcone-turn-request
                                 req-id model-name is-chat? dag mreg em-iface act
                                 (make-msb-bitplane-interval-oracle-iface)
                                 dec-f eos-ids lvec 4096 #f #f #f))
                         (mrec (execute-mcone-turn-actor! mcone-sup mreq))
                         (st   (mcone-turn-receipt-status mrec))
                         (ok?  (or (eq? st 'ok) (eq? st 'pure-skeleton)))
                         (txt  (mcone-turn-receipt-output-text mrec))
                         (wm   (:- (watermark-fn raw-em) :fixnum)))
                    (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 2 1)
                    (record-http-five-tier-metrics!
                      2 (fxmax (mcone-turn-receipt-total-tokens mrec) (%estimate-tokens txt))
                      (mcone-turn-receipt-gpu-waves mrec)
                      (:- (mcone-turn-receipt-dram-bytes-read mrec) :fixnum)
                      (:- (mcone-turn-receipt-dram-bytes-saved mrec) :fixnum)
                      wm (eq? st 'dred-invalidated))
                    (when (and ok? (fx> (string-length txt) 0))
                      (when (procedure? on-distill-fn)
                        (%invoke-distill-hook-accounted! on-distill-fn 'stop txt))
                      (serving-convergence-observe-completion-async!
                        conv-sup regime-sym prompt-str txt cone-mask start-wep start-pep start-rep))
                    #t)))
              (let* ((mreq (make-mcone-turn-request
                             req-id model-name is-chat? dag mreg (%make-sync-emitter-iface) act
                             (make-msb-bitplane-interval-oracle-iface)
                             dec-f eos-ids lvec 4096 #f #f #f))
                     (mrec (execute-mcone-turn-actor! mcone-sup mreq))
                     (st   (mcone-turn-receipt-status mrec))
                     (ok?  (or (eq? st 'ok) (eq? st 'pure-skeleton)))
                     (txt  (mcone-turn-receipt-output-text mrec)))
                (if (not ok?)
                  #f
                  (begin
                    (write-json-fn
                      resp OK (make-openai-completion-json-payload req-id model-name is-chat? txt "stop"))
                    (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 2 1)
                    (record-http-five-tier-metrics!
                      2 (fxmax (mcone-turn-receipt-total-tokens mrec) (%estimate-tokens txt))
                      (mcone-turn-receipt-gpu-waves mrec)
                      (:- (mcone-turn-receipt-dram-bytes-read mrec) :fixnum)
                      (:- (mcone-turn-receipt-dram-bytes-saved mrec) :fixnum)
                      0 #f)
                    (when (fx> (string-length txt) 0)
                      (when (procedure? on-distill-fn)
                        (%invoke-distill-hook-accounted! on-distill-fn 'stop txt))
                      (serving-convergence-observe-completion-async!
                        conv-sup regime-sym prompt-str txt cone-mask start-wep start-pep start-rep))
                    #t))))))))))

;; Tier 3 HTTP handler: executes live Byte-DFA forced-span + workspace suffix
;; drafter through `execute-span-turn-actor!` when a live `WaveActuatorIface`
;; is mounted on the request path.
(def (try-serve-openai-tier3-dfa-span! resp
                                       (is-chat? : :boolean)
                                       (stream? : :boolean)
                                       (req-id : :string)
                                       (model-name : :string)
                                       (prompt-str : :string)
                                       (plan : turn-span-plan)
                                       (span-sup : span-kernel-supervisor)
                                       (conv-sup : serving-convergence-supervisor)
                                       (make-sse-emitter-fn : :procedure)
                                       (watermark-fn : :procedure)
                                       (wave-actuator #f)
                                       (decode-piece-fn #f)
                                       (max-tokens : :fixnum := 64)
                                       (dense-turn-bytes : :fixnum := 20000000)
                                       (begin-sse-fn : :procedure := begin-sse-stream!)
                                       (write-json-fn : :procedure := write-json-response!)
                                       (first-tok : :fixnum := 0)
                                       (eos-ids : :list := '(-1))
                                       (stop-seqs : :list := '())
                                       (on-distill-fn #f)) => :boolean
  (if (or (not wave-actuator)
          (not (residency-wave-budget-admit-gpu-wave? (residency-wave-guard-snapshot-budget))))
    #f
    (let-values (((start-wep start-pep start-rep)
                  (epistemic-bridge-epochs (serving-convergence-supervisor-bridge conv-sup))))
      (let* ((reg-sym (turn-span-plan-regime-name plan))
             (cmask   (turn-span-plan-cone-mask plan))
             (dec-f   (if (procedure? decode-piece-fn) decode-piece-fn (lambda (_t) ""))))
        (if stream?
          (let ((writer (begin-sse-fn resp)))
            (let-values (((em-iface raw-em) (make-sse-emitter-fn writer 0)))
              (let* ((sreq  (make-span-turn-request
                              req-id model-name is-chat? (fxmax 1 max-tokens) 1 first-tok plan
                              em-iface wave-actuator dec-f #f on-distill-fn #f eos-ids stop-seqs
                              dense-turn-bytes 0 32 16 10.0 2.0 0.5))
                     (srcpt (execute-span-turn-actor! span-sup sreq))
                     (txt   (span-turn-receipt-output-text srcpt))
                     (wm    (:- (watermark-fn raw-em) :fixnum)))
                (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 3 1)
                (record-http-five-tier-metrics!
                  3 (fxmax (span-turn-receipt-total-tokens srcpt) (%estimate-tokens txt))
                  (span-turn-receipt-gpu-waves srcpt)
                  (:- (span-turn-receipt-dram-bytes-read srcpt) :fixnum)
                  (:- (span-turn-receipt-dram-bytes-saved srcpt) :fixnum)
                  wm #f)
                (when (and (fx= (span-turn-receipt-done-emitted-count srcpt) 1)
                           (fx> (string-length txt) 0))
                  (serving-convergence-observe-completion-async!
                    conv-sup reg-sym prompt-str txt cmask start-wep start-pep start-rep))
                #t)))
          (let* ((sreq  (make-span-turn-request
                          req-id model-name is-chat? (fxmax 1 max-tokens) 1 first-tok plan
                          (%make-sync-emitter-iface) wave-actuator dec-f #f on-distill-fn #f eos-ids stop-seqs
                          dense-turn-bytes 0 32 16 10.0 2.0 0.5))
                 (srcpt (execute-span-turn-actor! span-sup sreq))
                 (txt   (span-turn-receipt-output-text srcpt)))
            (if (not (fx= (span-turn-receipt-done-emitted-count srcpt) 1))
              #f
              (begin
                (write-json-fn
                  resp OK (make-openai-completion-json-payload
                            req-id model-name is-chat? txt
                            (symbol->string (span-turn-receipt-finish-reason srcpt))))
                (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 3 1)
                (record-http-five-tier-metrics!
                  3 (fxmax (span-turn-receipt-total-tokens srcpt) (%estimate-tokens txt))
                  (span-turn-receipt-gpu-waves srcpt)
                  (:- (span-turn-receipt-dram-bytes-read srcpt) :fixnum)
                  (:- (span-turn-receipt-dram-bytes-saved srcpt) :fixnum)
                  0 #f)
                (when (fx> (string-length txt) 0)
                  (serving-convergence-observe-completion-async!
                    conv-sup reg-sym prompt-str txt cmask start-wep start-pep start-rep))
                #t))))))))

;; Unified direct 5-tier (`0 -> 1 -> 2 -> 3 -> 4`) HTTP OpenAI entrypoint:
;; executes zero-hop `execute-serving-convergence-turn-direct!` over the supervised
;; `serving-convergence-supervisor` with commit-barrier-protected SSE streaming or
;; non-streaming JSON and full 128B `still`-slab amplification telemetry.
(def (serve-openai-five-tier-http-direct! (conv-sup : serving-convergence-supervisor)
                                          resp
                                          (is-chat? : :boolean)
                                          (stream? : :boolean)
                                          (req-id : :string)
                                          (model-name : :string)
                                          (prompt-str : :string)
                                          (regime-sym : :symbol)
                                          (cone-mask : :fixnum)
                                          (max-tokens : :fixnum)
                                          (cold-bypass? : :boolean)
                                          (make-sse-emitter-fn : :procedure)
                                          (watermark-fn : :procedure)
                                          (dfa-oracle #f)
                                          (suffix-drafter #f)
                                          (wave-actuator #f)
                                          (batched-actuator #f)
                                          (kbp-decoder #f)
                                          (decode-piece-fn #f)
                                          (dense-turn-bytes : :fixnum := 20000000)
                                          (begin-sse-fn : :procedure := begin-sse-stream!)
                                          (write-json-fn : :procedure := write-json-response!))
  => serving-convergence-turn-receipt
  (let* ((dec-f (if (procedure? decode-piece-fn) decode-piece-fn (lambda (_t) "")))
         (eff-mt (fxmax 1 (fxmin 4096 max-tokens)))
         (lvec  (s64vector 4 200 100 1))
         (tier->slot
          (lambda (t)
            (case t
              ((tier-0-l0-exact)        0)
              ((tier-1-fastweight-full) 1)
              ((tier-2-fastweight-mcone) 2)
              ((tier-3-dfa-span-first)  3)
              (else                     4)))))
    (if stream?
      (let ((writer (begin-sse-fn resp)))
        (let-values (((em-iface raw-em) (make-sse-emitter-fn writer 0)))
          (let* ((treq (make-serving-convergence-turn-request
                         req-id model-name is-chat? prompt-str regime-sym cone-mask
                         #t cold-bypass? eff-mt em-iface
                         dfa-oracle suffix-drafter kbp-decoder wave-actuator batched-actuator
                         dec-f '(-1) lvec dense-turn-bytes #t))
                 (rcpt (execute-serving-convergence-turn-direct! conv-sup treq))
                 (txt  (serving-convergence-turn-receipt-output-text rcpt))
                 (wm   (:- (watermark-fn raw-em) :fixnum)))
            (record-http-five-tier-metrics!
              (tier->slot (serving-convergence-turn-receipt-tier-served rcpt))
              (fxmax (serving-convergence-turn-receipt-dfa-forced-tokens rcpt) (%estimate-tokens txt))
              (serving-convergence-turn-receipt-gpu-waves rcpt)
              (serving-convergence-turn-receipt-dram-bytes-read rcpt)
              (serving-convergence-turn-receipt-dram-bytes-saved rcpt)
              wm
              (eq? (serving-convergence-turn-receipt-status rcpt) 'aborted-dred))
            rcpt)))
      (let* ((treq (make-serving-convergence-turn-request
                     req-id model-name is-chat? prompt-str regime-sym cone-mask
                     #t cold-bypass? eff-mt (%make-sync-emitter-iface)
                     dfa-oracle suffix-drafter kbp-decoder wave-actuator batched-actuator
                     dec-f '(-1) lvec dense-turn-bytes #t))
             (rcpt (execute-serving-convergence-turn-direct! conv-sup treq))
             (txt  (serving-convergence-turn-receipt-output-text rcpt)))
        (when (eq? (serving-convergence-turn-receipt-status rcpt) 'ok)
          (write-json-fn
            resp OK (make-openai-completion-json-payload req-id model-name is-chat? txt "stop")))
        (record-http-five-tier-metrics!
          (tier->slot (serving-convergence-turn-receipt-tier-served rcpt))
          (fxmax (serving-convergence-turn-receipt-dfa-forced-tokens rcpt) (%estimate-tokens txt))
          (serving-convergence-turn-receipt-gpu-waves rcpt)
          (serving-convergence-turn-receipt-dram-bytes-read rcpt)
          (serving-convergence-turn-receipt-dram-bytes-saved rcpt)
          0
          (eq? (serving-convergence-turn-receipt-status rcpt) 'aborted-dred))
        rcpt))))

(def (%frame-seg (s : :string)) => :string
  (string-append (number->string (string-length s)) ":" s ";"))

;; Injective length-prefixed multi-turn + tenant-scoped canonical key
;; extraction. Single `"user"` turn without tenant isolation preserves exact
;; `content` string for backwards compatibility; multi-turn chats, system/assistant
;; roles, or tenant-scoped requests fold EVERY `(role, content)` pair injectively
;; so distinct system prompts, histories, or tenants NEVER alias!
(def (extract-zero-gpu-canonical-prompt obj (is-chat? : :boolean))
  (cond
    ((not (hash-table? obj)) #f)
    ((or (json-get obj "fact_updates") (json-get obj "causal_context")
         (json-get obj "decision_request") (json-get obj "inference_program")
         (json-get obj "rlvr_rollout") (json-get obj "context_graph")) #f)
    (else
     (let* ((ten-raw (or (json-get obj "tenant_id") (json-get obj "user")))
            (tenant  (and (string? ten-raw) (fx> (string-length ten-raw) 0) ten-raw))
            (ten-pfx (if tenant (string-append "[T:" (%frame-seg tenant) "]") "")))
       (if is-chat?
         (let ((msgs (json-get obj "messages")))
           (if (not (and (list? msgs) (pair? msgs)))
             #f
             (if (and (not tenant)
                      (null? (cdr msgs))
                      (hash-table? (car msgs))
                      (let ((r (json-get (car msgs) "role"))
                            (c (json-get (car msgs) "content")))
                        (and (string? c) (fx> (string-length c) 0)
                             (or (not (string? r)) (string=? r "user")))))
               (json-get (car msgs) "content")
               (let lp ((xs msgs) (parts '()))
                 (if (null? xs)
                   (if (null? parts)
                     #f
                     (apply string-append (cons ten-pfx (reverse parts))))
                   (let* ((m (car xs))
                          (r (and (hash-table? m) (json-get m "role")))
                          (c (and (hash-table? m) (json-get m "content"))))
                     (if (not (and (string? r) (string? c)))
                       #f
                       (lp (cdr xs)
                           (cons (string-append "[M:" (%frame-seg r) (%frame-seg c) "]") parts)))))))))
         (let ((p (json-get obj "prompt")))
           (and (string? p) (fx> (string-length p) 0)
                (if tenant (string-append ten-pfx (%frame-seg p)) p))))))))

(def (%extract-zero-gpu-prompt obj (is-chat? : :boolean))
  (extract-zero-gpu-canonical-prompt obj is-chat?))

;; Strictly 0-GPU / 0-DRAM deterministic Tier 0/1 rescue path when single-machine
;; UMA memory is critically saturated (`(not (memory-governor-admit-allowed?))`):
;; serves pre-certified L0 Exact or complete Symbolic Fast-Weight hits in ~10 us
;; without touching Metal/GPU or mmap weights, and returns `#f` for anything
;; requiring GPU so the caller fails closed with HTTP 503.
(def (serve-openai-zero-gpu-under-pressure-core! obj
                                                 resp
                                                 (is-chat? : :boolean)
                                                 (model-name : :string)
                                                 (match-fw-fn : :procedure)
                                                 (make-sse-emitter-fn : :procedure)
                                                 (watermark-fn : :procedure)
                                                 (begin-sse-fn : :procedure := begin-sse-stream!)
                                                 (write-json-fn : :procedure := write-json-response!))
  => :boolean
  (let* ((temp-raw (and (hash-table? obj) (json-get obj "temperature")))
         (temp     (if (real? temp-raw) (exact->inexact temp-raw) 0.0))
         (n-raw    (and (hash-table? obj) (json-get obj "n")))
         (n-ch     (if (and (integer? n-raw) (exact? n-raw)) n-raw 1))
         (stream?  (and (hash-table? obj) (eq? (json-get obj "stream") #t)))
         (pstr     (%extract-zero-gpu-prompt obj is-chat?)))
    (if (or (not (string? pstr))
            (not (fx= n-ch 1))
            (not (and (flfinite? temp) (fl= temp 0.0))))
      #f
      (let* ((rid (string-append "kont-0gpu-" (number->string (now-ms))))
             (br  (default-epistemic-bridge)))
        (let-values (((hit? _st payload _meta)
                      (evaluate-epistemic-http-short-circuit
                        br rid model-name is-chat? pstr "" temp 1 #f obj)))
          (if hit?
            (let* ((choices (and (hash-table? payload) (json-get payload "choices")))
                   (c0      (and (pair? choices) (car choices)))
                   (msg     (and (hash-table? c0) (json-get c0 "message")))
                   (ans     (or (and (hash-table? msg) (json-get msg "content"))
                                (and (hash-table? c0) (json-get c0 "text")) "")))
              (let-values (((toks wm)
                            (emit-openai-direct-response!
                              resp is-chat? stream? rid model-name ans
                              make-sse-emitter-fn watermark-fn payload begin-sse-fn write-json-fn)))
                (residency-wave-guard-record-zero-gpu-save!)
                (record-http-five-tier-metrics! 0 toks 0 0 20000000 wm #f)
                #t))
            (let ((fw (match-fw-fn pstr)))
              (if (and (fastweight-match-result? fw)
                       (fx= (fastweight-match-result-residual-holes (:- fw fastweight-match-result)) 0))
                (let ((ans (fastweight-match-result-instantiated-text (:- fw fastweight-match-result))))
                  (let-values (((toks wm)
                                (emit-openai-direct-response!
                                  resp is-chat? stream? rid model-name ans
                                  make-sse-emitter-fn watermark-fn #f begin-sse-fn write-json-fn)))
                    (residency-wave-guard-record-zero-gpu-save!)
                    (record-http-five-tier-metrics! 1 toks 0 0 20000000 wm #f)
                    #t))
                #f))))))))

;; ============================================================================
;; 4. Live Platform-Agnostic `<think>` Continuation-Trap Turn Governance
;; ============================================================================

;; Resolve effective `<think>` trap policy for an OpenAI JSON request object
;; through `ThinkTrapGovernorIface` (defaults strictly to `'exact-lossless` and
;; fails closed on invalid mode/floor overrides).
(def (epistemic-extract-think-trap-policy req-obj
                                          (gov-iface default-think-trap-governor-iface))
  => think-trap-policy
  (using (g gov-iface :- ThinkTrapGovernorIface)
    (:- (g.resolve-request-policy req-obj) think-trap-policy)))

;; Execute a live governed `<think>` turn on the serving HTTP/SSE path through
;; `(continuation +think-trap)` and `run-governed-think-loop!`:
;;   - Preserves default `'exact-lossless` zero-edit firewall unless opt-in
;;     `'certified-shortcircuit` is active via Dynamic Config or valid request
;;     override.
;;   - Attaches certified `<think>` trap telemetry metadata to JSON responses
;;     and emits zero-hop SSE frames when `stream? = #t`.
;;   - Returns `(values outcome payload-or-#f)`.
(def (serve-openai-governed-think-turn! resp
                                        req-obj
                                        (is-chat? : :boolean)
                                        (stream? : :boolean)
                                        (req-id : :string)
                                        (model-name : :string)
                                        oracle
                                        probe
                                        (step-producer : :procedure)
                                        (answer-render-fn : :procedure)
                                        (make-sse-emitter-fn : :procedure)
                                        (watermark-fn : :procedure)
                                        (max-steps : :fixnum := 512)
                                        (gov-iface default-think-trap-governor-iface)
                                        (begin-sse-fn : :procedure := begin-sse-stream!)
                                        (write-json-fn : :procedure := write-json-response!))
  (let* ((pol     (epistemic-extract-think-trap-policy req-obj gov-iface))
         (outcome (run-governed-think-loop! pol oracle probe step-producer max-steps))
         (text    (:- (answer-render-fn outcome) :string))
         (payload (if stream?
                    #f
                    (let ((base (make-openai-completion-json-payload
                                  req-id model-name is-chat? text "stop")))
                      (hash-put!
                        base "kontinuum_think_trap"
                        (hash ("mode" (symbol->string (think-trap-policy-mode pol)))
                              ("status" (symbol->string (think-turn-outcome-status outcome)))
                              ("closed_via_shortcircuit"
                               (think-turn-outcome-closed-via-shortcircuit? outcome))
                              ("close_text" (think-turn-outcome-close-text outcome))
                              ("think_steps" (think-turn-outcome-think-steps outcome))
                              ("stable_count" (think-turn-outcome-stable-count outcome))
                              ("facts_injected" (think-turn-outcome-facts-injected outcome))
                              ("facts_declined" (think-turn-outcome-facts-declined outcome))))
                      base))))
    (emit-openai-direct-response!
      resp is-chat? stream? req-id model-name text
      make-sse-emitter-fn watermark-fn payload begin-sse-fn write-json-fn)
    (values outcome payload)))

;; Execute an RFC-0004 `ThoughtGraphAST` epistemic decode turn over the OpenAI
;; JSON/SSE serving plane (`"thinking_grammar": "thought-graph-ast"`):
;;   - Routes through `execute-server-thought-graph-turn!` (zero-mutex shared
;;     5-Lane FWHT `EpistemicTlbSlab.` + A/B `PackStore` + Two-Tier WY/CoW +
;;     `R1-Hard` `</think>\n\n` short-circuit + Autonomy Firewall).
;;   - Attaches `"kontinuum_thought_graph"` receipt metadata to JSON responses
;;     and streams zero-hop SSE frames via `SpanEmitterIface` when `stream? = #t`.
;;   - Records Tier-0 amplification metrics on zero-GPU warm capsule hits.
;;   - Returns `(values receipt payload-or-#f metadata-hash)`.
(def (serve-openai-thought-graph-turn! resp
                                       req-obj
                                       (is-chat? : :boolean)
                                       (stream? : :boolean)
                                       (req-id : :string)
                                       (model-name : :string)
                                       spec
                                       (goal-id : :symbol)
                                       (initial-skeleton : :string)
                                       (thought-source : :string)
                                       (final-answer-text : :string)
                                       (make-sse-emitter-fn : :procedure)
                                       (watermark-fn : :procedure)
                                       meta-holes:          (meta-holes          : :list   := '())
                                       feature-tokens:      (feature-tokens      : :list   := '())
                                       clause-dirty-tokens: (clause-dirty-tokens : :fixnum := 24)
                                       risk-profile-opt:    (risk-profile-opt    #f)
                                       fwht-pool-opt:       (fwht-pool-opt       #f)
                                       packstore-dir-opt:   (packstore-dir-opt   #f)
                                       mesh-node-opt:       (mesh-node-opt       #f)
                                       frame-bank-opt:      (frame-bank-opt      #f)
                                       emmu-opt:            (emmu-opt            #f)
                                       min-logit-margin:    (min-logit-margin    : :fixnum := 52)
                                       begin-sse-fn:        (begin-sse-fn        : :procedure := begin-sse-stream!)
                                       write-json-fn:       (write-json-fn       : :procedure := write-json-response!))
  (let-values (((rcpt meta-h _env)
                (execute-server-thought-graph-turn!
                  req-obj spec goal-id initial-skeleton thought-source final-answer-text
                  meta-holes: meta-holes
                  feature-tokens: feature-tokens
                  clause-dirty-tokens: clause-dirty-tokens
                  risk-profile-opt: risk-profile-opt
                  fwht-pool-opt: fwht-pool-opt
                  packstore-dir-opt: packstore-dir-opt
                  mesh-node-opt: mesh-node-opt
                  frame-bank-opt: frame-bank-opt
                  emmu-opt: emmu-opt
                  min-logit-margin: min-logit-margin)))
    (let* ((warm-l0? (eq? (hash-get meta-h "warm_l0_short_circuit") #t))
           (out-txt  (unified-epistemic-turn-receipt-emitted-text rcpt))
           (payload  (if stream?
                       #f
                       (let ((base (make-openai-completion-json-payload
                                     req-id model-name is-chat? out-txt "stop")))
                         (hash-put! base "kontinuum_thought_graph" meta-h)
                         base))))
      (let-values (((toks wm)
                    (emit-openai-direct-response!
                      resp is-chat? stream? req-id model-name out-txt
                      make-sse-emitter-fn watermark-fn payload begin-sse-fn write-json-fn)))
        (when warm-l0?
          (record-http-five-tier-metrics! 0 toks 0 0 20000000 wm #f))
        (values rcpt payload meta-h)))))

;; Unified OpenAI request-object dispatcher for `"thinking_grammar": "thought-graph-ast"`:
;; parses `"thought_graph"` fail-closed; when `zero-gpu-only?` is `#t` (pressure rescue),
;; verifies an active warm L0 / Byzantine-gossip-seeded FWHT capsule hit BEFORE serving.
;; Returns `#t` iff the response was emitted directly.
(def (try-serve-openai-thought-graph-request!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean)
       (req-id : :string) (model-name : :string)
       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
       zero-gpu-only?: (zero-gpu-only? : :boolean := #f)
       fwht-pool-opt:  (fwht-pool-opt  #f)
       mesh-node-opt:  (mesh-node-opt  #f)
       begin-sse-fn:   (begin-sse-fn   : :procedure := begin-sse-stream!)
       write-json-fn:  (write-json-fn  : :procedure := write-json-response!))
  => :boolean
  (let ((pl-opt (parse-thought-graph-turn-payload req-obj)))
    (if (not (thought-graph-turn-payload? pl-opt))
      #f
      (using (pl pl-opt :- thought-graph-turn-payload)
        (if (and zero-gpu-only?
                 (not (probe-server-thought-graph-l0-warm?
                        req-obj pl pool-opt: fwht-pool-opt)))
          #f
          (begin
            (serve-openai-thought-graph-turn!
              resp req-obj is-chat? stream? req-id model-name
              pl.spec pl.goal-id pl.initial-skeleton pl.thought-source pl.final-answer-text
              make-sse-emitter-fn watermark-fn
              meta-holes: pl.meta-holes
              feature-tokens: pl.feature-tokens
              clause-dirty-tokens: pl.clause-dirty-tokens
              fwht-pool-opt: fwht-pool-opt
              mesh-node-opt: mesh-node-opt
              min-logit-margin: pl.min-logit-margin
              begin-sse-fn: begin-sse-fn
              write-json-fn: write-json-fn)
            #t))))))

;; Execute a live OpenAI/SSE `Runtime.Jepa` Duplex + Multi-Horizon Planner +
;; `:gerbil-ascent` Multi-Hop Provenance + `:gerbil-parser` Graduation turn:
(def (serve-openai-jepa-duplex-turn!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean)
       (req-id : :string) (model-name : :string)
       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
       exact-seed-fn: (exact-seed-fn #f)
       session-opt:   (session-opt #f)
       begin-sse-fn:  (begin-sse-fn : :procedure := begin-sse-stream!)
       write-json-fn: (write-json-fn : :procedure := write-json-response!))
  (let-values (((out-txt fin-reason wakes dram-r dram-s meta-h)
                (execute-http-jepa-duplex-request!
                  req-obj exact-seed-fn: exact-seed-fn session-opt: session-opt)))
    (let* ((tier-slot (cond
                        ((fx= wakes 0) 0)
                        ((equal? (hash-get meta-h "turn_mode") "coalesced-zero-lmhead") 3)
                        (else 4)))
           (payload   (if stream?
                        #f
                        (let ((base (make-openai-completion-json-payload
                                      req-id model-name is-chat? out-txt fin-reason)))
                          (hash-put! base "kontinuum_jepa_duplex" meta-h)
                          base))))
      (let-values (((toks wm)
                    (if stream?
                      (let ((writer (begin-sse-fn resp)))
                        (let-values (((em-iface raw-em) (make-sse-emitter-fn writer 0)))
                          (using (e em-iface :- SpanEmitterIface)
                            (when (fx> (string-length out-txt) 0)
                              (e.emit-delta! req-id model-name is-chat? out-txt))
                            (e.emit-final! req-id model-name is-chat? fin-reason #f #f)
                            (e.emit-done!))
                          (values (%estimate-tokens out-txt) (:- (watermark-fn raw-em) :fixnum))))
                      (emit-openai-direct-response!
                        resp is-chat? #f req-id model-name out-txt
                        make-sse-emitter-fn watermark-fn payload begin-sse-fn write-json-fn))))
        (when (fx= wakes 0)
          (residency-wave-guard-record-zero-gpu-save!))
        (record-http-five-tier-metrics!
          tier-slot (fxmax 1 toks) wakes dram-r (fxmax dram-s (if (fx= wakes 0) 65536 0)) wm #f)
        (values out-txt fin-reason payload meta-h)))))

(def (try-serve-openai-jepa-duplex-request!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean)
       (req-id : :string) (model-name : :string)
       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
       zero-gpu-only?: (zero-gpu-only? : :boolean := #f)
       exact-seed-fn:  (exact-seed-fn  #f)
       session-opt:    (session-opt    #f)
       begin-sse-fn:   (begin-sse-fn   : :procedure := begin-sse-stream!)
       write-json-fn:  (write-json-fn  : :procedure := write-json-response!))
  => :boolean
  (if (not (jepa-duplex-request-enabled? req-obj))
    #f
    (if (and zero-gpu-only?
             (not (probe-http-jepa-zero-gpu-ready? req-obj session-opt)))
      #f
      (begin
        (serve-openai-jepa-duplex-turn!
          resp req-obj is-chat? stream? req-id model-name
          make-sse-emitter-fn watermark-fn
          exact-seed-fn: exact-seed-fn
          session-opt: session-opt
          begin-sse-fn: begin-sse-fn
          write-json-fn: write-json-fn)
        #t))))
