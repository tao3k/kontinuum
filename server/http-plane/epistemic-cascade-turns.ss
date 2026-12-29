;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/epistemic-cascade-turns
;;; Feature:   OpenAI JSON/SSE Epistemic Turn Dispatchers for Governed `<think>`
;;;            Continuation-Trap, `ThoughtGraphAST`, `Runtime.Jepa` Duplex, and
;;;            Live `JEPA-WEAVE` Cluster/Gateway Ingress (< 400 LOC, zero C/FFI).

(import :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        (except-in :tao3k/kontinuum/runtime/continuation/features/think-trap/interface Feature)
        (only-in :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
                 default-think-trap-governor-iface)
        (only-in :tao3k/kontinuum/runtime/residency/features/think-continuation-trap/trap
                 run-governed-think-loop!)
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/http-plane/jepa-duplex-serving
        :tao3k/kontinuum/server/http-plane/weave-compound-autotuner-ingress
        :tao3k/kontinuum/server/http-plane/weave-policy-pipeline-ingress
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/epistemic-wire-codec
        "./epistemic-cascade-telemetry.ss")

(export
  epistemic-extract-think-trap-policy
  serve-openai-governed-think-turn!
  serve-openai-thought-graph-turn!
  try-serve-openai-thought-graph-request!
  serve-openai-jepa-duplex-turn!
  try-serve-openai-jepa-duplex-request!
  serve-openai-jepa-cluster-turn!
  try-serve-openai-jepa-cluster-request!)

(declare (block) (standard-bindings) (extended-bindings))

(def (epistemic-extract-think-trap-policy req-obj (gov-iface default-think-trap-governor-iface))
  => think-trap-policy
  (using (g gov-iface :- ThinkTrapGovernorIface)
    (:- (g.resolve-request-policy req-obj) think-trap-policy)))

(def (serve-openai-governed-think-turn! resp req-obj (is-chat? : :boolean) (stream? : :boolean)
                                        (req-id : :string) (model-name : :string) oracle probe
                                        (step-producer : :procedure) (answer-render-fn : :procedure)
                                        (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
                                        (max-steps : :fixnum := 512)
                                        (gov-iface default-think-trap-governor-iface)
                                        (begin-sse-fn : :procedure := begin-sse-stream!)
                                        (write-json-fn : :procedure := write-json-response!))
  (let* ((pol     (epistemic-extract-think-trap-policy req-obj gov-iface))
         (outcome (run-governed-think-loop! pol oracle probe step-producer max-steps))
         (text    (:- (answer-render-fn outcome) :string))
         (payload (if stream? #f
                    (let ((base (make-openai-completion-json-payload req-id model-name is-chat? text "stop")))
                      (hash-put! base "kontinuum_think_trap"
                        (hash ("mode" (symbol->string (think-trap-policy-mode pol)))
                              ("status" (symbol->string (think-turn-outcome-status outcome)))
                              ("closed_via_shortcircuit" (think-turn-outcome-closed-via-shortcircuit? outcome))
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

(def (serve-openai-thought-graph-turn! resp req-obj (is-chat? : :boolean) (stream? : :boolean)
                                       (req-id : :string) (model-name : :string) spec (goal-id : :symbol)
                                       (initial-skeleton : :string) (thought-source : :string)
                                       (final-answer-text : :string)
                                       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
                                       meta-holes: (meta-holes : :list := '())
                                       feature-tokens: (feature-tokens : :list := '())
                                       clause-dirty-tokens: (clause-dirty-tokens : :fixnum := 24)
                                       risk-profile-opt: (risk-profile-opt #f)
                                       fwht-pool-opt: (fwht-pool-opt #f)
                                       packstore-dir-opt: (packstore-dir-opt #f)
                                       mesh-node-opt: (mesh-node-opt #f)
                                       frame-bank-opt: (frame-bank-opt #f)
                                       emmu-opt: (emmu-opt #f)
                                       min-logit-margin: (min-logit-margin : :fixnum := 52)
                                       begin-sse-fn: (begin-sse-fn : :procedure := begin-sse-stream!)
                                       write-json-fn: (write-json-fn : :procedure := write-json-response!))
  (let-values (((rcpt meta-h _env)
                (execute-server-thought-graph-turn!
                  req-obj spec goal-id initial-skeleton thought-source final-answer-text
                  meta-holes: meta-holes feature-tokens: feature-tokens
                  clause-dirty-tokens: clause-dirty-tokens risk-profile-opt: risk-profile-opt
                  fwht-pool-opt: fwht-pool-opt packstore-dir-opt: packstore-dir-opt
                  mesh-node-opt: mesh-node-opt frame-bank-opt: frame-bank-opt
                  emmu-opt: emmu-opt min-logit-margin: min-logit-margin)))
    (let* ((warm-l0? (eq? (hash-get meta-h "warm_l0_short_circuit") #t))
           (out-txt  (unified-epistemic-turn-receipt-emitted-text rcpt))
           (payload  (if stream? #f
                       (let ((base (make-openai-completion-json-payload req-id model-name is-chat? out-txt "stop")))
                         (hash-put! base "kontinuum_thought_graph" meta-h) base))))
      (let-values (((toks wm)
                    (emit-openai-direct-response!
                      resp is-chat? stream? req-id model-name out-txt
                      make-sse-emitter-fn watermark-fn payload begin-sse-fn write-json-fn)))
        (when warm-l0? (record-http-epistemic-cascade-metrics! 'l0-exact toks 0 0 20000000 wm #f))
        (values rcpt payload meta-h)))))

(def (try-serve-openai-thought-graph-request!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean) (req-id : :string) (model-name : :string)
       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
       zero-gpu-only?: (zero-gpu-only? : :boolean := #f)
       fwht-pool-opt: (fwht-pool-opt #f) mesh-node-opt: (mesh-node-opt #f)
       begin-sse-fn: (begin-sse-fn : :procedure := begin-sse-stream!)
       write-json-fn: (write-json-fn : :procedure := write-json-response!))
  => :boolean
  (let ((pl-opt (parse-thought-graph-turn-payload req-obj)))
    (if (not (thought-graph-turn-payload? pl-opt)) #f
      (using (pl pl-opt :- thought-graph-turn-payload)
        (if (and zero-gpu-only? (not (probe-server-thought-graph-l0-warm? req-obj pl pool-opt: fwht-pool-opt)))
          #f
          (begin
            (serve-openai-thought-graph-turn!
              resp req-obj is-chat? stream? req-id model-name
              pl.spec pl.goal-id pl.initial-skeleton pl.thought-source pl.final-answer-text
              make-sse-emitter-fn watermark-fn
              meta-holes: pl.meta-holes feature-tokens: pl.feature-tokens
              clause-dirty-tokens: pl.clause-dirty-tokens fwht-pool-opt: fwht-pool-opt
              mesh-node-opt: mesh-node-opt min-logit-margin: pl.min-logit-margin
              begin-sse-fn: begin-sse-fn write-json-fn: write-json-fn)
            #t))))))

(def (%emit-cascade-meta-turn! resp (is-chat? : :boolean) (stream? : :boolean)
                               (req-id : :string) (model-name : :string)
                               (out-txt : :string) (fin-reason : :string)
                               (meta-key : :string) meta-h
                               (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
                               (begin-sse-fn : :procedure) (write-json-fn : :procedure))
  (let ((payload (if stream? #f
                   (let ((base (make-openai-completion-json-payload req-id model-name is-chat? out-txt fin-reason)))
                     (hash-put! base meta-key meta-h) base))))
    (let-values (((toks wm)
                  (if stream?
                    (let ((writer (begin-sse-fn resp)))
                      (let-values (((em-iface raw-em) (make-sse-emitter-fn writer 0)))
                        (using (e em-iface :- SpanEmitterIface)
                          (when (fx> (string-length out-txt) 0)
                            (e.emit-delta! req-id model-name is-chat? out-txt))
                          (e.emit-final! req-id model-name is-chat? fin-reason #f #f)
                          (e.emit-done!))
                        (values (estimate-cascade-tokens out-txt) (:- (watermark-fn raw-em) :fixnum))))
                    (emit-openai-direct-response!
                      resp is-chat? #f req-id model-name out-txt
                      make-sse-emitter-fn watermark-fn payload begin-sse-fn write-json-fn))))
      (values payload toks wm))))

(def (serve-openai-jepa-duplex-turn!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean) (req-id : :string) (model-name : :string)
       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
       exact-seed-fn: (exact-seed-fn #f) session-opt: (session-opt #f)
       begin-sse-fn: (begin-sse-fn : :procedure := begin-sse-stream!)
       write-json-fn: (write-json-fn : :procedure := write-json-response!))
  (let-values (((out-txt fin-reason wakes dram-r dram-s meta-h)
                (execute-http-jepa-duplex-request! req-obj exact-seed-fn: exact-seed-fn session-opt: session-opt)))
    (let ((regime (cond ((fx= wakes 0) 'l0-exact)
                        ((equal? (hash-get meta-h "turn_mode") "coalesced-zero-lmhead") 'dfa-span)
                        (else 'progressive-kbp))))
      (let-values (((payload toks wm)
                    (%emit-cascade-meta-turn!
                      resp is-chat? stream? req-id model-name out-txt fin-reason
                      "kontinuum_jepa_duplex" meta-h make-sse-emitter-fn watermark-fn
                      begin-sse-fn write-json-fn)))
        (when (fx= wakes 0) (residency-wave-guard-record-zero-gpu-save!))
        (record-http-epistemic-cascade-metrics!
          regime (fxmax 1 toks) wakes dram-r (fxmax dram-s (if (fx= wakes 0) 65536 0)) wm #f)
        (values out-txt fin-reason payload meta-h)))))

(def (try-serve-openai-jepa-duplex-request!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean) (req-id : :string) (model-name : :string)
       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
       zero-gpu-only?: (zero-gpu-only? : :boolean := #f)
       exact-seed-fn: (exact-seed-fn #f) session-opt: (session-opt #f)
       begin-sse-fn: (begin-sse-fn : :procedure := begin-sse-stream!)
       write-json-fn: (write-json-fn : :procedure := write-json-response!))
  => :boolean
  (if (not (jepa-duplex-request-enabled? req-obj)) #f
    (if (and zero-gpu-only? (not (probe-http-jepa-zero-gpu-ready? req-obj session-opt))) #f
      (begin
        (serve-openai-jepa-duplex-turn!
          resp req-obj is-chat? stream? req-id model-name make-sse-emitter-fn watermark-fn
          exact-seed-fn: exact-seed-fn session-opt: session-opt
          begin-sse-fn: begin-sse-fn write-json-fn: write-json-fn)
        #t))))

(def (serve-openai-jepa-cluster-turn!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean) (req-id : :string) (model-name : :string)
       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
       model: (model #f) base-seq: (base-seq #f) base-pos: (base-pos : :fixnum := 0)
       jepa-runtime: (jrt-opt #f) calibrator: (cal-opt #f) fence: (fence-opt #f)
       landmark-pyramid: (pyr-opt #f) cluster-workers: (workers #f)
       weave-gateway: (gw-opt #f) session-opt: (session-opt #f)
       cluster-registry: (creg-opt #f) session-arena: (arena-opt #f)
       smp-workers: (smp-w : :fixnum := 4) verify-0ulp?: (verify-0ulp? #f)
       begin-sse-fn: (begin-sse-fn : :procedure := begin-sse-stream!)
       write-json-fn: (write-json-fn : :procedure := write-json-response!))
  (let-values (((out-txt fin-reason wakes dram-r dram-s meta-h)
                (execute-http-jepa-cluster-ingress!
                  req-obj model: model base-seq: base-seq base-pos: base-pos
                  jepa-runtime: jrt-opt calibrator: cal-opt fence: fence-opt
                  landmark-pyramid: pyr-opt cluster-workers: workers weave-gateway: gw-opt
                  session-opt: session-opt cluster-registry: creg-opt session-arena: arena-opt
                  smp-workers: smp-w verify-0ulp?: verify-0ulp?)))
    (let-values (((payload toks wm)
                  (%emit-cascade-meta-turn!
                    resp is-chat? stream? req-id model-name out-txt fin-reason
                    "kontinuum_jepa_cluster" meta-h make-sse-emitter-fn watermark-fn
                    begin-sse-fn write-json-fn)))
      (when (fx= wakes 0) (residency-wave-guard-record-zero-gpu-save!))
      (record-http-epistemic-cascade-metrics!
        'jepa-cluster-weave (fxmax 1 toks) wakes dram-r
        (fxmax dram-s (if (fx= wakes 0) 65536 0)) wm (equal? fin-reason "retracted"))
      (values out-txt fin-reason payload meta-h))))

(def (try-serve-openai-jepa-cluster-request!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean) (req-id : :string) (model-name : :string)
       (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
       zero-gpu-only?: (zero-gpu-only? : :boolean := #f)
       model: (model #f) base-seq: (base-seq #f) base-pos: (base-pos : :fixnum := 0)
       jepa-runtime: (jrt-opt #f) calibrator: (cal-opt #f) fence: (fence-opt #f)
       landmark-pyramid: (pyr-opt #f) cluster-workers: (workers #f)
       weave-gateway: (gw-opt #f) session-opt: (session-opt #f)
       cluster-registry: (creg-opt #f) session-arena: (arena-opt #f)
       smp-workers: (smp-w : :fixnum := 4) verify-0ulp?: (verify-0ulp? #f)
       begin-sse-fn: (begin-sse-fn : :procedure := begin-sse-stream!)
       write-json-fn: (write-json-fn : :procedure := write-json-response!))
  => :boolean
  (if (not (jepa-cluster-ingress-request-enabled? req-obj)) #f
    (if (and zero-gpu-only?
             (not (probe-http-jepa-cluster-zero-gpu-ready?
                    req-obj jepa-runtime: jrt-opt landmark-pyramid: pyr-opt
                    cluster-registry: creg-opt)))
      #f
      (begin
        (serve-openai-jepa-cluster-turn!
          resp req-obj is-chat? stream? req-id model-name make-sse-emitter-fn watermark-fn
          model: model base-seq: base-seq base-pos: base-pos jepa-runtime: jrt-opt
          calibrator: cal-opt fence: fence-opt landmark-pyramid: pyr-opt
          cluster-workers: workers weave-gateway: gw-opt session-opt: session-opt
          cluster-registry: creg-opt session-arena: arena-opt
          smp-workers: smp-w verify-0ulp?: verify-0ulp?
          begin-sse-fn: begin-sse-fn write-json-fn: write-json-fn)
        #t))))
