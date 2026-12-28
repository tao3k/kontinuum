;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/epistemic-cascade-router
;;; Feature:   Open-Cardinality HTTP Epistemic Cascade OpenAI Router:
;;;              - L0 Exact Short-Circuit & Complete Symbolic Fast-Weight
;;;              - Supervised Space-Like M-Cone Hole Fill
;;;              - Live Byte-DFA Forced-Span + Workspace Suffix Drafter
;;;              - Progressive `.kbp` Bit-Plane Zero-ULP Decoding
;;;              - Re-exports `epistemic-cascade-telemetry` & `epistemic-cascade-turns`
;;;                (`<think>`, `ThoughtGraphAST`, `JEPA` Duplex, `JEPA-WEAVE` Cluster/Gateway)
;;;
;;; Strictly `< 400` LOC, ZERO C/FFI imports, ZERO raw OS mutexes.

(import :tao3k/kontinuum/std/telemetry/objects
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
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/epistemic-wire-codec
        "features/short-circuit/bridge.ss"
        "./epistemic-cascade-telemetry.ss"
        "./epistemic-cascade-turns.ss")

(export
  (import: "./epistemic-cascade-telemetry.ss")
  (import: "./epistemic-cascade-turns.ss")
  try-serve-openai-mcone-fill!
  try-serve-openai-dfa-span!
  serve-openai-epistemic-cascade-direct!
  serve-openai-zero-gpu-under-pressure-core!)

(declare (block) (standard-bindings) (extended-bindings))

(def (try-serve-openai-mcone-fill! resp (is-chat? : :boolean) (stream? : :boolean)
                                   (req-id : :string) (model-name : :string)
                                   (prompt-str : :string) (regime-sym : :symbol)
                                   (cone-mask : :fixnum) (template-str : :string)
                                   (mcone-sup : mcone-hole-supervisor)
                                   (conv-sup : serving-convergence-supervisor)
                                   (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
                                   (batched-actuator #f) (decode-piece-fn #f)
                                   (begin-sse-fn : :procedure := begin-sse-stream!)
                                   (write-json-fn : :procedure := write-json-response!)
                                   (eos-ids : :list := '(-1)) (on-distill-fn #f)) => :boolean
  (if (fx<= (string-length template-str) 0)
    #f
    (let* ((rb0     (residency-wave-guard-snapshot-budget))
           (max-h   (fxmax 1 (residency-wave-budget-max-holes rb0)))
           (dred-ep (epistemic-backbone-dred-epoch (mcone-hole-supervisor-backbone mcone-sup)))
           (dag     (parse-template-into-hole-dag template-str regime-sym dred-ep max-h))
           (n-holes (vector-length (mcone-hole-dag-holes dag)))
           (rbudget (if (fx> n-holes 0) (residency-wave-guard-snapshot-budget n-holes #f #f) rb0)))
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
                    (record-http-epistemic-cascade-metrics!
                      'mcone-hole (fxmax (mcone-turn-receipt-total-tokens mrec) (estimate-cascade-tokens txt))
                      (mcone-turn-receipt-gpu-waves mrec)
                      (:- (mcone-turn-receipt-dram-bytes-read mrec) :fixnum)
                      (:- (mcone-turn-receipt-dram-bytes-saved mrec) :fixnum)
                      wm (eq? st 'dred-invalidated))
                    (when (and ok? (fx> (string-length txt) 0))
                      (when (procedure? on-distill-fn) (invoke-epistemic-distill-hook-accounted! on-distill-fn 'stop txt))
                      (serving-convergence-observe-completion-async!
                        conv-sup regime-sym prompt-str txt cone-mask start-wep start-pep start-rep))
                    #t)))
              (let* ((mreq (make-mcone-turn-request
                             req-id model-name is-chat? dag mreg (make-cascade-sync-emitter-iface) act
                             (make-msb-bitplane-interval-oracle-iface)
                             dec-f eos-ids lvec 4096 #f #f #f))
                     (mrec (execute-mcone-turn-actor! mcone-sup mreq))
                     (st   (mcone-turn-receipt-status mrec))
                     (ok?  (or (eq? st 'ok) (eq? st 'pure-skeleton)))
                     (txt  (mcone-turn-receipt-output-text mrec)))
                (if (not ok?) #f
                  (begin
                    (write-json-fn resp OK (make-openai-completion-json-payload req-id model-name is-chat? txt "stop"))
                    (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 2 1)
                    (record-http-epistemic-cascade-metrics!
                      'mcone-hole (fxmax (mcone-turn-receipt-total-tokens mrec) (estimate-cascade-tokens txt))
                      (mcone-turn-receipt-gpu-waves mrec)
                      (:- (mcone-turn-receipt-dram-bytes-read mrec) :fixnum)
                      (:- (mcone-turn-receipt-dram-bytes-saved mrec) :fixnum) 0 #f)
                    (when (fx> (string-length txt) 0)
                      (when (procedure? on-distill-fn) (invoke-epistemic-distill-hook-accounted! on-distill-fn 'stop txt))
                      (serving-convergence-observe-completion-async!
                        conv-sup regime-sym prompt-str txt cone-mask start-wep start-pep start-rep))
                    #t))))))))))

(def (try-serve-openai-dfa-span! resp (is-chat? : :boolean) (stream? : :boolean)
                                 (req-id : :string) (model-name : :string) (prompt-str : :string)
                                 (plan : turn-span-plan) (span-sup : span-kernel-supervisor)
                                 (conv-sup : serving-convergence-supervisor)
                                 (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
                                 (wave-actuator #f) (decode-piece-fn #f)
                                 (max-tokens : :fixnum := 64) (dense-turn-bytes : :fixnum := 20000000)
                                 (begin-sse-fn : :procedure := begin-sse-stream!)
                                 (write-json-fn : :procedure := write-json-response!)
                                 (first-tok : :fixnum := 0) (eos-ids : :list := '(-1))
                                 (stop-seqs : :list := '()) (on-distill-fn #f)) => :boolean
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
                (record-http-epistemic-cascade-metrics!
                  'dfa-span (fxmax (span-turn-receipt-total-tokens srcpt) (estimate-cascade-tokens txt))
                  (span-turn-receipt-gpu-waves srcpt)
                  (:- (span-turn-receipt-dram-bytes-read srcpt) :fixnum)
                  (:- (span-turn-receipt-dram-bytes-saved srcpt) :fixnum) wm #f)
                (when (and (fx= (span-turn-receipt-done-emitted-count srcpt) 1) (fx> (string-length txt) 0))
                  (serving-convergence-observe-completion-async!
                    conv-sup reg-sym prompt-str txt cmask start-wep start-pep start-rep))
                #t)))
          (let* ((sreq  (make-span-turn-request
                          req-id model-name is-chat? (fxmax 1 max-tokens) 1 first-tok plan
                          (make-cascade-sync-emitter-iface) wave-actuator dec-f #f on-distill-fn #f eos-ids stop-seqs
                          dense-turn-bytes 0 32 16 10.0 2.0 0.5))
                 (srcpt (execute-span-turn-actor! span-sup sreq))
                 (txt   (span-turn-receipt-output-text srcpt)))
            (if (not (fx= (span-turn-receipt-done-emitted-count srcpt) 1)) #f
              (begin
                (write-json-fn resp OK
                  (make-openai-completion-json-payload
                    req-id model-name is-chat? txt (symbol->string (span-turn-receipt-finish-reason srcpt))))
                (telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 3 1)
                (record-http-epistemic-cascade-metrics!
                  'dfa-span (fxmax (span-turn-receipt-total-tokens srcpt) (estimate-cascade-tokens txt))
                  (span-turn-receipt-gpu-waves srcpt)
                  (:- (span-turn-receipt-dram-bytes-read srcpt) :fixnum)
                  (:- (span-turn-receipt-dram-bytes-saved srcpt) :fixnum) 0 #f)
                (when (fx> (string-length txt) 0)
                  (serving-convergence-observe-completion-async!
                    conv-sup reg-sym prompt-str txt cmask start-wep start-pep start-rep))
                #t))))))))

(def (serve-openai-epistemic-cascade-direct! (conv-sup : serving-convergence-supervisor)
                                             resp (is-chat? : :boolean) (stream? : :boolean)
                                             (req-id : :string) (model-name : :string)
                                             (prompt-str : :string) (regime-sym : :symbol)
                                             (cone-mask : :fixnum) (max-tokens : :fixnum)
                                             (cold-bypass? : :boolean)
                                             (make-sse-emitter-fn : :procedure) (watermark-fn : :procedure)
                                             (dfa-oracle #f) (suffix-drafter #f)
                                             (wave-actuator #f) (batched-actuator #f)
                                             (kbp-decoder #f) (decode-piece-fn #f)
                                             (dense-turn-bytes : :fixnum := 20000000)
                                             (begin-sse-fn : :procedure := begin-sse-stream!)
                                             (write-json-fn : :procedure := write-json-response!))
  => serving-convergence-turn-receipt
  (let* ((dec-f  (if (procedure? decode-piece-fn) decode-piece-fn (lambda (_t) "")))
         (eff-mt (fxmax 1 (fxmin 4096 max-tokens)))
         (lvec   (s64vector 4 200 100 1))
         (tier->regime
          (lambda (t)
            (case t
              ((tier-0-l0-exact)         'l0-exact)
              ((tier-1-fastweight-full)  'symbolic-full)
              ((tier-2-fastweight-mcone) 'mcone-hole)
              ((tier-3-dfa-span-first)   'dfa-span)
              (else                      'progressive-kbp)))))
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
            (record-http-epistemic-cascade-metrics!
              (tier->regime (serving-convergence-turn-receipt-tier-served rcpt))
              (fxmax (serving-convergence-turn-receipt-dfa-forced-tokens rcpt) (estimate-cascade-tokens txt))
              (serving-convergence-turn-receipt-gpu-waves rcpt)
              (serving-convergence-turn-receipt-dram-bytes-read rcpt)
              (serving-convergence-turn-receipt-dram-bytes-saved rcpt)
              wm (eq? (serving-convergence-turn-receipt-status rcpt) 'aborted-dred))
            rcpt)))
      (let* ((treq (make-serving-convergence-turn-request
                     req-id model-name is-chat? prompt-str regime-sym cone-mask
                     #t cold-bypass? eff-mt (make-cascade-sync-emitter-iface)
                     dfa-oracle suffix-drafter kbp-decoder wave-actuator batched-actuator
                     dec-f '(-1) lvec dense-turn-bytes #t))
             (rcpt (execute-serving-convergence-turn-direct! conv-sup treq))
             (txt  (serving-convergence-turn-receipt-output-text rcpt)))
        (when (eq? (serving-convergence-turn-receipt-status rcpt) 'ok)
          (write-json-fn resp OK (make-openai-completion-json-payload req-id model-name is-chat? txt "stop")))
        (record-http-epistemic-cascade-metrics!
          (tier->regime (serving-convergence-turn-receipt-tier-served rcpt))
          (fxmax (serving-convergence-turn-receipt-dfa-forced-tokens rcpt) (estimate-cascade-tokens txt))
          (serving-convergence-turn-receipt-gpu-waves rcpt)
          (serving-convergence-turn-receipt-dram-bytes-read rcpt)
          (serving-convergence-turn-receipt-dram-bytes-saved rcpt)
          0 (eq? (serving-convergence-turn-receipt-status rcpt) 'aborted-dred))
        rcpt))))

(def (serve-openai-zero-gpu-under-pressure-core! obj resp (is-chat? : :boolean) (model-name : :string)
                                                 (match-fw-fn : :procedure) (make-sse-emitter-fn : :procedure)
                                                 (watermark-fn : :procedure)
                                                 (begin-sse-fn : :procedure := begin-sse-stream!)
                                                 (write-json-fn : :procedure := write-json-response!))
  => :boolean
  (let* ((temp-raw (and (hash-table? obj) (json-get obj "temperature")))
         (temp     (if (real? temp-raw) (exact->inexact temp-raw) 0.0))
         (n-raw    (and (hash-table? obj) (json-get obj "n")))
         (n-ch     (if (and (integer? n-raw) (exact? n-raw)) n-raw 1))
         (stream?  (and (hash-table? obj) (eq? (json-get obj "stream") #t)))
         (pstr     (extract-zero-gpu-canonical-prompt obj is-chat?)))
    (if (or (not (string? pstr)) (not (fx= n-ch 1)) (not (and (flfinite? temp) (fl= temp 0.0))))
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
                (record-http-epistemic-cascade-metrics! 'l0-exact toks 0 0 20000000 wm #f)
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
                    (record-http-epistemic-cascade-metrics! 'symbolic-full toks 0 0 20000000 wm #f)
                    #t))
                #f))))))))
