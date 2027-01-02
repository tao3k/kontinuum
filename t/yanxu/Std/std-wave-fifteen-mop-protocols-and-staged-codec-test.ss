;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-15 Actor-Fanout Verification Suite (ADR-0202):
;;;   - Native `:clan/poo/type` `Record` + `.mix` + `Function.` + `sealed: #t` contracts
;;;   - Construction-time fail-closed `.new/checked` across `Std.{Contracts,Protocols,Codec}`
;;;   - Deep `:clan/poo/mop` single-receiver & multi-arg CLOS generics,
;;;     `(qualifier before/around/after)` + `call-next-method`, and
;;;     Generation-Checked O(1) CLOS Dispatch Cache (`clos-gen-cache`)
;;;   - High-level Gerbil syntax (`defprotocol-snapshot`, `defpipeline-chain`,
;;;     `defstaged-json-codec`), native `interface` + `using` + `{:json ...}`
;;;   - Open-recursive `DTypeRegistry.` POO extension & refactored `epistemic-wire-codec.ss`

(import :std/test
        :std/encoding/json
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .call .cc .mix)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop .defmethod .new/checked clos-find-generic-function clos-generic-generation)
        :tao3k/kontinuum/std/types/types
        :tao3k/kontinuum/std/types/objects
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
        :tao3k/kontinuum/server/wire/epistemic-wire-codec)

(export std-wave-fifteen-mop-protocols-and-staged-codec-test)

;; Test snapshot generated via `defprotocol-snapshot` (struct + auto `:json` + `/checked`)
(defprotocol-snapshot wave-fifteen-telemetry-snap
  ((node-id   "node_id"   symbol?)
   (hits      "hits"      fixnum?)
   (online?   "online"    boolean?)
   (internal  #f          procedure?))
  invariant: (lambda (s) (fx>= (wave-fifteen-telemetry-snap-hits s) 0)))

;; Test zero-closure short-circuit pipeline generated via `defpipeline-chain`
(defpipeline-chain (demo-epistemic-pipeline ctx)
  (if (eq? ctx 'bad-input)
    (cons 'reject 'invalid-input)
    (cons 'validated ctx))
  (if (eq? (cdr ctx) 'l0-hit)
    (cons 'short-circuit 'instant-l0-answer)
    (cons 'l2-fallback (cdr ctx))))

;; Custom multi-frame SSE codec with repeated slot (`req-id`) via `defstaged-json-codec`
(defstaged-json-codec demo-sse-envelope
  format: 'sse
  slots: ((req-id :str) (seq :fx) (ok? :bool))
  schema:
    (lambda (s)
      (list (walist (list (cons "id" (s 'req-id)) (cons "seq" (s 'seq))))
            (walist (list (cons "id" (s 'req-id)) (cons "ok" (s 'ok?)))))))

;; Derived POO prototypes for MOP & open-recursion tests
(.def (DetStage. @ PipelineStageBase.)
  feature-name: 'wave-fifteen-stage
  implementation-name: 'det-stage
  component-id: 'det-stage-component
  stage-id: 'det-stage
  deterministic?: #t
  .admit?: (lambda (x) (and (fixnum? x) (fx>= x 0)))
  .execute: (lambda (x) (fx* x 3)))

(.def (NonDetStage. @ PipelineStageBase.)
  feature-name: 'wave-fifteen-stage
  implementation-name: 'nondet-stage
  component-id: 'nondet-stage-component
  stage-id: 'nondet-stage
  deterministic?: #f
  .execute: (lambda (x) (fx+ x 1)))

(.def (ExtendedDTypeRegistry. @ DTypeRegistry.)
  specs: => (lambda (xs) (cons (make-dtype-spec 'nf4 99 64 36 4.5 #t) xs)))

(def %json-read-hash (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t))

(def std-wave-fifteen-mop-protocols-and-staged-codec-test
  (test-suite "Wave-15 Deep POO/MOP, Native Record/.mix/Function./sealed: #t & Std.Codec (ADR-0202)"

    (test-case "Native :clan/poo/type Record + .mix + Function. + sealed: #t contracts"
      ;; Positive sealed Record validation
      (let ((ok-stage (.o feature-name: 'f1
                          implementation-name: 'i1
                          zero-ulp-exact?: #t
                          component-id: 'comp-a
                          protocol-version: 1
                          zero-ffi?: #t
                          stage-id: 'st-a
                          deterministic?: #t
                          .execute: (lambda (x) x)))
            ;; Rogue extra field rejected by `sealed: #t`
            (extra-stage (.o feature-name: 'f1
                             implementation-name: 'i1
                             zero-ulp-exact?: #t
                             component-id: 'comp-a
                             protocol-version: 1
                             zero-ffi?: #t
                             stage-id: 'st-a
                             deterministic?: #t
                             .execute: (lambda (x) x)
                             rogue-extra: 42))
            ;; Non-procedure `.execute` rejected by `Function.` signature
            (bad-fn-stage (.o feature-name: 'f1
                              implementation-name: 'i1
                              zero-ulp-exact?: #t
                              component-id: 'comp-a
                              protocol-version: 1
                              zero-ffi?: #t
                              stage-id: 'st-a
                              deterministic?: #t
                              .execute: "not-a-fn")))
        (check (element? PipelineStageSealedRecordType ok-stage) => #t)
        (check (element? PipelineStageSealedRecordType extra-stage) => #f)
        (check (element? PipelineStageRecordType extra-stage) => #t)
        (check (element? PipelineStageSealedRecordType bad-fn-stage) => #f)
        (check (element? PipelineStageRecordType bad-fn-stage) => #f))
      ;; All 4 top-level Yuanxu Std.* module exports satisfy their `sealed: #t` scope contracts!
      (check (element? StdTypesScopeType (.@ Types core exports)) => #t)
      (check (element? StdContractsScopeType (.@ Contracts core exports)) => #t)
      (check (element? StdProtocolsScopeType (.@ Protocols core exports)) => #t)
      (check (element? StdCodecScopeType (.@ Codec core exports)) => #t))

    (test-case "Construction-time fail-closed .new/checked across Std classes"
      (let ((c (.new/checked ProtocolComponentClass
                 component-id: 'checked-comp
                 protocol-version: 2
                 zero-ffi?: #t))
            (st (.new/checked PipelineStageClass
                  component-id: 'checked-stage-comp
                  stage-id: 'checked-stage
                  deterministic?: #t
                  .execute: (lambda (x) (fx+ x 10))))
            (cd (.new/checked StagedJsonCodecClass
                  component-id: 'checked-codec
                  codec-id: 'checked-codec
                  wire-format: 'json
                  slot-specs: (list (cons 'k ':str))
                  .build-schema: (lambda (s) (walist (list (cons "k" (s 'k))))))))
        (check (protocol-component-id c) => 'checked-comp)
        (check (eq? (protocol-validated c) c) => #t)
        (check ((.@ st .execute) 5) => 15)
        (check (staged-json-plan? (.call cd .lowered)) => #t))
      ;; Fail-closed negative `.new/checked` tests
      (check-exception (.new/checked ProtocolComponentClass
                         component-id: 'bad-ver protocol-version: 0 zero-ffi?: #t) true)
      (check-exception (.new/checked ProtocolComponentClass
                         component-id: 'bad-ffi protocol-version: 1 zero-ffi?: #f) true)
      (check-exception (.new/checked PipelineStageClass
                         component-id: 'bad-st stage-id: 'unspecified-stage) true)
      (check-exception (.new/checked StagedJsonCodecClass
                         component-id: 'bad-fmt codec-id: 'bad-fmt wire-format: 'xml) true)
      (check-exception (.new/checked StagedJsonCodecClass
                         component-id: 'dup-slots codec-id: 'dup-slots
                         slot-specs: (list (cons 'a ':str) (cons 'a ':fx))) true))

    (test-case "Deep :clan/poo/mop CLOS dispatch, before/around/after qualifiers & O(1) gen-cache"
      (reset-stage-qualifier-audit-stats!)
      (check (execute-stage-for-regime 'spec-complete DetStage. 7) => 21)
      (let ((st (stage-qualifier-audit-stats)))
        (check (cdr (assq 'before st)) => 1)
        (check (cdr (assq 'around st)) => 1)
        (check (cdr (assq 'after  st)) => 1))
      ;; Non-deterministic stage rejected fail-closed under 'spec-complete, allowed under 'exploratory
      (check (execute-stage-for-regime 'spec-complete NonDetStage. 7)
             => '(reject . non-deterministic-stage-blocked))
      (check (execute-stage-for-regime 'exploratory NonDetStage. 7) => 8)
      ;; Cross-module CLOS `lower-protocol` dispatch (`Std.Protocols` + `Std.Codec`)
      (let ((snap (lower-protocol 'snapshot DetStage.))
            (ju8  (lower-protocol 'json-u8 DetStage.))
            (plan (lower-protocol 'wire-plan openai-chat-jsonProto.)))
        (check (compiled-stage-handle? snap) => #t)
        (check (u8vector? ju8) => #t)
        (check (staged-json-plan? plan) => #t)
        ;; Gerbil v0.19 native `interface EpistemicStage` + `using` unboxed dispatch!
        (let ((iface (EpistemicStage snap)))
          (using (iface :- EpistemicStage)
            (check (iface.stage-name) => 'det-stage)
            (check (iface.stage-run 9) => 27)
            (check (iface.stage-run -1) => '(reject . stage-not-admitted)))))
      ;; Lock-free atomic-epoch O(1) CLOS dispatch cache invalidation on live `defmethod/tracked` extension!
      (let* ((gf-name 'execute-stage-for-regime)
             (g0      (clos-generic-generation (clos-find-generic-function gf-name)))
             (cache   (clos-gen-cache-create
                        gf-name
                        (lambda (_gf _gen)
                          (lambda (reg stg ctx) (execute-stage-for-regime reg stg ctx))))))
        (let lp ((i 0))
          (when (fx< i 25)
            (check (clos-gen-cache-call-fast! cache 'spec-complete DetStage. 4) => 12)
            (lp (fx+ i 1))))
        (check (clos-gen-cache-hits cache) => 25)
        (check (clos-gen-cache-refreshes cache) => 0)
        ;; Register a new CLOS method live -> bumps generation & atomic epoch, refreshing O(1) cache!
        (defmethod/tracked (execute-stage-for-regime (regime (eql 'wave-fifteen-custom))
                                                     (stage (prototype PipelineStageBase.))
                                                     ctx)
          (fx+ 1000 ((.@ stage .execute) ctx)))
        (let ((g1 (clos-generic-generation (clos-find-generic-function gf-name))))
          (check (fx> g1 g0) => #t)
          (check (clos-gen-cache-call-fast! cache 'wave-fifteen-custom DetStage. 5) => 1015)
          (check (clos-gen-cache-refreshes cache) => 1)
          (check (clos-gen-cache-generation cache) => g1)
          (check (clos-gen-cache-call-fast! cache 'wave-fifteen-custom DetStage. 6) => 1018)
          (check (clos-gen-cache-hits cache) => 26))))

    (test-case "High-level Gerbil syntax: defprotocol-snapshot, defpipeline-chain & defstaged-json-codec"
      ;; 1. `defprotocol-snapshot`: checked constructor + automatic `{:json ...}` (omitting #f proc slot)
      (let* ((snap (make-wave-fifteen-telemetry-snap/checked 'm2-pro 42 #t (lambda () 0)))
             (jstr (json->string snap))
             (parsed (string->json jstr %json-read-hash)))
        (check (hash-ref parsed "node_id") => "m2-pro")
        (check (hash-ref parsed "hits") => 42)
        (check (hash-ref parsed "online") => #t)
        (check (hash-key? parsed "internal") => #f))
      (check-exception (make-wave-fifteen-telemetry-snap/checked 'm2-pro -1 #t (lambda () 0)) true)
      (check-exception (make-wave-fifteen-telemetry-snap/checked "not-sym" 1 #t (lambda () 0)) true)
      ;; 2. `defpipeline-chain`: short-circuit, reject, and fallthrough
      (check (demo-epistemic-pipeline 'l0-hit) => 'instant-l0-answer)
      (check (demo-epistemic-pipeline 'bad-input) => '(reject . invalid-input))
      (check (demo-epistemic-pipeline 'cold-query) => '(l2-fallback . cold-query))
      ;; 3. `defstaged-json-codec` SSE with repeated slot (`req-id`) + RFC-8259 escaping + `StagedWireCodec`
      (let* ((rid   "req-\"quote\"\n\\中文")
             (scratch (make-still-wire-scratch-u8 512))
             (n     (demo-sse-envelope-encode-into! scratch 0 rid 77 #t))
             (u8    (demo-sse-envelope-encode-u8 rid 77 #t)))
        (check (fx> n 0) => #t)
        (check n => (u8vector-length u8))
        (check (subu8vector scratch 0 n) => u8)
        ;; Fail-closed `-1` on tiny buffer
        (check (demo-sse-envelope-encode-into! (make-u8vector 8 0) 0 rid 77 #t) => -1)
        ;; Verify Gerbil `StagedWireCodec` interface `using` dispatch & CLOS `encode-wire-frame`
        (using (wc demo-sse-envelope-wire-codec :- StagedWireCodec)
          (check (wc.slot-count) => 3)
          (check (wc.encode-into scratch 0 (vector rid 77 #t)) => n))
        (check (encode-wire-frame 'sse demo-sse-envelopeProto. scratch 0 (vector rid 77 #t)) => n)
        ;; Verify exact SSE framing & JSON round-trip
        (let ((txt (utf8->string u8)))
          (check (string-suffix? "data: [DONE]\n\n" txt) => #t)))
      ;; 4. Open-recursive `DTypeRegistry.` POO extension + CLOS `dtype-byte-footprint` + `{:json dtype-spec}`
      (check (dtype-known? 'nf4) => #f)
      (check (.call ExtendedDTypeRegistry. known? 'nf4) => #t)
      (check (dtype-byte-footprint ExtendedDTypeRegistry. 'nf4 128) => 72)
      (check (dtype-byte-footprint DTypeRegistry. 'ptq1_0 128) => 28)
      (check (ggml-wire-dtype->symbol 143) => 'ptq1_0)
      (check (symbol->ggml-wire-dtype 'ptq1_0) => 143)
      (let* ((sp (dtype-lookup 'ptq1_0))
             (parsed (string->json (json->string sp) %json-read-hash)))
        (check (hash-ref parsed "name") => "ptq1_0")
        (check (hash-ref parsed "block_bytes") => 28))
      ;; 5. Refactored `epistemic-wire-codec.ss` exposes POO prototypes & `StagedWireCodec` interfaces
      (check (staged-json-plan? openai-chat-json-plan) => #t)
      (check (staged-json-plan? openai-chat-sse-plan) => #t)
      (using (cw openai-chat-json-wire-codec :- StagedWireCodec)
        (check (cw.slot-count) => 9)
        (check (fx> (cw.min-bytes) 100) => #t)))))
