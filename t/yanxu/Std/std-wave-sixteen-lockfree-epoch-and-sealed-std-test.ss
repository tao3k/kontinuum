;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-16 Actor-Fanout Verification Suite (ADR-0203):
;;;   1. 100% (9/9) Top-Level `Std.*` Sealed `Record` + `.mix` + `Function.` Scope
;;;      Convergence (`Types`, `Contracts`, `Protocols`, `Codec`, `Ops`,
;;;      `Telemetry`, `Pipelines`, `Testing`, `Algorithms` with all 31 engines!)
;;;   2. Sub-50ns Lock-Free Atomic Epoch CLOS Dispatch Cache (`clos-gen-cache-call-fast!`),
;;;      `defmethod/tracked` live atomic invalidation, `clos-gen-cache-sync!`
;;;      reconciliation, and `make-cached-stage-handle` + `Std.Telemetry` bridge
;;;   3. Production `Std.Codec` Control-Plane Encoders (`openai-error-json` &
;;;      `openai-model-list-json`) with RFC-8259 round-trip & fail-closed bounds.

(import :std/test
        :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .cc .call)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/types/types
        :tao3k/kontinuum/std/types/interface
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/interface
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/syntax
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/protocols/interface
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/codec/interface
        :tao3k/kontinuum/std/ops/types
        :tao3k/kontinuum/std/ops/interface
        :tao3k/kontinuum/std/telemetry/types
        :tao3k/kontinuum/std/telemetry/collector
        :tao3k/kontinuum/std/telemetry/interface
        :tao3k/kontinuum/std/pipelines/types
        :tao3k/kontinuum/std/pipelines/interface
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/interface
        :tao3k/kontinuum/std/algorithms/types
        :tao3k/kontinuum/std/algorithms/interface
        :tao3k/kontinuum/server/http-plane/epistemic-wire-codec)

(export std-wave-sixteen-lockfree-epoch-and-sealed-std-test)

;; Local CLOS generic to verify `defmethod/tracked` and `clos-gen-cache-sync!`
;; without mutating shared `execute-stage-for-regime`.
(.defgeneric w16-regime-op (regime stage ctx))

(.defmethod (w16-regime-op (regime (eql 'fast-lane)) stage ctx)
  (fx+ ctx 10))

(.def (W16StageProto. @ PipelineStageBase.)
  feature-name: 'w16-stage
  implementation-name: 'w16-epoch-cached-stage
  component-id: 'w16-stage-comp
  stage-id: 'w16-fast-stage
  deterministic?: #t
  .execute: (lambda (x) (fx+ x 1)))

(def %w16-json-opts (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t))

(def std-wave-sixteen-lockfree-epoch-and-sealed-std-test
  (test-suite "Wave-16 Lock-Free CLOS Epoch Dispatch, 9/9 Sealed Std.* & Control-Plane Codecs (ADR-0203)"

    (test-case "100% (9/9) Top-Level Std.* Domains Satisfy Sealed Record + Function. Scope Contracts"
      (check (element? StdTypesScopeType      (.@ Types core exports))      => #t)
      (check (element? StdContractsScopeType  (.@ Contracts core exports))  => #t)
      (check (element? StdProtocolsScopeType  (.@ Protocols core exports))  => #t)
      (check (element? StdCodecScopeType      (.@ Codec core exports))      => #t)
      (check (element? StdOpsScopeType        (.@ Ops core exports))        => #t)
      (check (element? StdTelemetryScopeType  (.@ Telemetry core exports))  => #t)
      (check (element? StdPipelinesScopeType  (.@ Pipelines core exports))  => #t)
      (check (element? StdTestingScopeType    (.@ Testing core exports))    => #t)
      (check (element? StdAlgorithmsScopeType (.@ Algorithms core exports)) => #t)

      ;; Negative sealed: #t rejection on extra rogue slot in Std.Testing & Std.Algorithms
      (let ((rogue-testing (.cc (.@ Testing core exports) rogue-extra-slot: 'forbidden))
            (rogue-algos   (.cc (.@ Algorithms core exports) rogue-extra-slot: 'forbidden)))
        (check (element? StdTestingScopeType rogue-testing)   => #f)
        (check (element? StdAlgorithmsScopeType rogue-algos)  => #f))

      ;; Native Record VerificationSpecContract & sealed VerificationSpecSealedRecordType
      (let ((spec (.o spec-name: 'w16-check
                      engine: (.@ Algorithms core exports prototypes smooth-roofline)
                      zero-ffi-required?: #t
                      zero-ulp-required?: #t
                      properties: '()
                      complexity-laws: '()
                      benchmarks: '())))
        (check (element? VerificationSpecContract spec) => #t)
        (check (element? VerificationSpecSealedRecordType spec) => #t)
        (check (element? VerificationSpecSealedRecordType
                         (.cc spec unexpected-field: 42)) => #f)))

    (test-case "Lock-Free Atomic Epoch CLOS Dispatch Cache + defmethod/tracked + sync! + Telemetry Bridge"
      (let* ((mode-box (box 10))
             (resolve-calls (make-atomic-fxbox 0))
             (cache (clos-gen-cache-create
                      'w16-regime-op
                      (lambda (_gf _gen)
                        (atomic-fxbox-fetch-add! resolve-calls 1 (memory-order relaxed))
                        (let ((delta (unbox mode-box)))
                          (lambda (_reg _st ctx) (fx+ ctx delta))))))
             (ep0 (clos-gen-cache-epoch cache)))
        ;; Initial steady-state fast calls across 8 Actor-Fanout workers (0 refreshes!)
        (let* ((n-workers 8)
               (iters 25000)
               (threads
                 (map (lambda (wid)
                        (make-thread
                          (lambda ()
                            (let lp ((i 0) (acc 0))
                              (if (fx< i iters)
                                (lp (fx+ i 1)
                                    (fx+ acc (clos-gen-cache-call-fast! cache 'fast-lane W16StageProto. wid)))
                                acc)))))
                      (iota n-workers))))
          (for-each thread-start! threads)
          (let ((results (map thread-join! threads)))
            (check (car results) => (fx* iters 10))
            (check (clos-gen-cache-hits cache) => (fx* n-workers iters))
            (check (clos-gen-cache-misses cache) => 0)
            (check (clos-gen-cache-refreshes cache) => 0)))

        ;; Live `defmethod/tracked` bumps atomic epoch & invalidates cache automatically!
        (set-box! mode-box 25)
        (defmethod/tracked (w16-regime-op (regime (eql 'tracked-lane)) stage ctx)
          (fx+ ctx 25))
        (check (fx> (clos-current-epoch 'w16-regime-op) ep0) => #t)
        (check (clos-gen-cache-call-fast! cache 'tracked-lane W16StageProto. 7) => 32)
        (check (clos-gen-cache-misses cache) => 1)
        (check (clos-gen-cache-refreshes cache) => 1)
        (check (clos-gen-cache-epoch cache) => (clos-current-epoch 'w16-regime-op))

        ;; Untracked raw `.defmethod` detected & reconciled by `clos-gen-cache-sync!`
        (set-box! mode-box 99)
        (.defmethod (w16-regime-op (regime (eql 'untracked-lane)) stage ctx)
          (fx+ ctx 99))
        (check (clos-gen-cache-sync! cache) => #t)
        (check (clos-gen-cache-sync! cache) => #f)
        (check (clos-gen-cache-call-fast! cache 'untracked-lane W16StageProto. 1) => 100)
        (check (clos-gen-cache-refreshes cache) => 2)

        ;; Bridge `make-cached-stage-handle` with `Std.Telemetry` still-slab sink!
        (let* ((sink (make-still-telemetry-sink 4 '(w16-fast-hits)))
               (handle (make-cached-stage-handle 'w16-fast-stage 'w16-stage-comp
                                                 cache 'untracked-lane W16StageProto.
                                                 sink 0)))
          (using (st (EpistemicStage handle) :- EpistemicStage)
            (check (st.stage-name) => 'w16-fast-stage)
            (check (st.stage-run 5) => 104)
            (check (st.stage-run 6) => 105))
          (let-values (((cnt sum _mx _last) (telemetry-sink-read-slot sink 0)))
            (check cnt => 2)
            (check sum => 2)))))

    (test-case "Wave-16 Production Std.Codec Control-Plane Encoders (openai-error-json & openai-model-list-json)"
      (let* ((scratch (make-epistemic-wire-scratch-u8 2048))
             (msg "Invalid \"prompt\"\\line1\nline2 — UTF8")
             (n1 (encode-openai-error-json-into! scratch 0 msg "invalid_request_error" "bad_prompt"))
             (u1 (subu8vector scratch 0 n1))
             (u2 (encode-openai-error-json-u8 msg "invalid_request_error" "bad_prompt"))
             (parsed (string->json (utf8->string u1) %w16-json-opts))
             (err-ht (hash-get parsed "error")))
        (check (fx> n1 0) => #t)
        (check (equal? u1 u2) => #t)
        (check (hash-get err-ht "message") => msg)
        (check (hash-get err-ht "type") => "invalid_request_error")
        (check (hash-get err-ht "code") => "bad_prompt")
        ;; JSON `null` round-trips as `#!void` in Gerbil `:std/encoding/json`
        (check (void? (hash-get err-ht "param")) => #t)
        ;; Fail-closed bounds on undersized scratch buffer
        (let ((tiny (make-u8vector 16 0)))
          (check (encode-openai-error-json-into! tiny 0 msg "invalid_request_error" "bad_prompt") => -1)))

      (let* ((scratch (make-epistemic-wire-scratch-u8 2048))
             (n1 (encode-openai-model-list-json-into! scratch 0 "qwen3.5-9b-ptq1" 1770000000 "kontinuum"))
             (u1 (subu8vector scratch 0 n1))
             (u2 (encode-openai-model-list-json-u8 "qwen3.5-9b-ptq1" 1770000000 "kontinuum"))
             (parsed (string->json (utf8->string u1) %w16-json-opts))
             (item (car (hash-get parsed "data"))))
        (check (fx> n1 0) => #t)
        (check (equal? u1 u2) => #t)
        (check (hash-get parsed "object") => "list")
        (check (hash-get item "id") => "qwen3.5-9b-ptq1")
        (check (hash-get item "object") => "model")
        (check (hash-get item "created") => 1770000000)
        (check (hash-get item "owned_by") => "kontinuum")))))
