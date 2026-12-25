;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/types
;;; Feature:   Typed `:std/interface` hot-path vtables and `final: #t` structs
;;;            for the `(decode +serving-regime-mop)` Yuanxu Feature.

(import :std/interface
        (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly)
        :tao3k/kontinuum/std/algorithms/byte-dfa)

(export
  (interface-out SpanOracleIface)
  (interface-out SpanDrafterIface)
  (interface-out WaveActuatorIface)
  (interface-out SpanEmitterIface)
  (interface-out ServingRegimeEngineIface)

  (struct-out noop-span-oracle)
  (struct-out byte-dfa-span-oracle)
  (struct-out suffix-automaton-span-drafter)
  (struct-out closed-set-l2-span-drafter)
  (struct-out bypass-span-drafter)
  (struct-out closure-wave-actuator)
  (struct-out sync-buffer-span-emitter)
  (struct-out request-signal-summary)
  (struct-out turn-span-plan)
  (struct-out wave-admission-request)
  (struct-out serving-regime-engine-adapter)

  DecodeServingRegimeMopFeatureContract)

;; Deterministic forced-span (`|O(C)| = 1`) and closed-set (`2 <= |C| <= 16`)
;; oracle interface backed by CSR Byte-DFA or noop bypass.
(interface SpanOracleIface
  (probe-forced-span! cur-tok out-s32 cap) => :fixnum
  (probe-closed-set! cur-tok out-s32 cap) => :fixnum
  (advance-token! tok) => :void
  (reset-oracle!) => :void)

;; Zero-DRAM context/copy and closed-set L2 span drafter interface.
(interface SpanDrafterIface
  (draft-span! ctx-s32 ctx-len out-s32 cap) => :fixnum
  (ingest-token! tok) => :void
  (record-accept! drafted accepted) => :void
  (drafter-kind) => :symbol)

;; Coalesced device/oracle wave execution interface: accepts lazy-synced forced
;; tokens + draft tokens and returns `#(accepted next-tok entropy-cb depth-exited? dram-bytes)`.
(interface WaveActuatorIface
  (exec-coalesced-wave! sync-s32 sync-n draft-s32 draft-n mcde-ok?) => :vector)

;; Zero-alloc SSE or sync-buffer span emission interface.
(interface SpanEmitterIface
  (emit-delta! req-id model is-chat? text) => :fixnum
  (emit-tool-delta! req-id model tcalls meta usage) => :fixnum
  (emit-final! req-id model is-chat? reason meta usage) => :fixnum
  (emit-done!) => :fixnum)

(defstruct noop-span-oracle
  ((tag : :symbol))
  final: #t)

(defstruct byte-dfa-span-oracle
  ((ops         : dfa-tok-ops)
   dfa
   tok
   (vocab-size  : :fixnum)
   (start-state : :fixnum)
   (cur-state   : :fixnum)
   (eos-id      : :fixnum)
   (meta-buf    : :s32vector))
  final: #t)

;; Confidence-gated + zero-regret neural span drafter:
;; Suffix -> Diamond Salvage -> L2 4-Gram Engram -> Neural ROI Gate.
(defstruct suffix-automaton-span-drafter
  (sd (max-gamma : :fixnum) (drafted-b : :t) (accepted-b : :t)
   (hits : :fixnum) (miss-streak : :fixnum)
   (last-draft : :s32vector) (last-dn : :fixnum)
   (salvage-vec : :s32vector) (salvage-len : :fixnum)
   engram-opt (ctx-ring : :s32vector) (ctx-len : :fixnum)
   (eng-toks : :u32vector) (eng-scores : :u16vector)
   neural-fn (neural-mode : :fixnum) (neural-probes : :fixnum)
   (last-neural? : :boolean) (last-neural-us : :fixnum))
  final: #t)

(defstruct closed-set-l2-span-drafter
  (ranker-core
   (temp       : :flonum)
   (seed       : :fixnum)
   (drafted-b  : :t)
   (accepted-b : :t))
  final: #t)

(defstruct bypass-span-drafter
  ((tag : :symbol))
  final: #t)

(defstruct closure-wave-actuator
  ((fn : :procedure))
  final: #t)

(defstruct sync-buffer-span-emitter
  ((chunks-rev  : :list)
   (frame-count : :fixnum)
   (byte-count  : :fixnum)
   (done-b      : :t)
   (final-meta  : :t)
   (tool-calls  : :t))
  final: #t)

(defstruct request-signal-summary
  ((has-tools?           : :boolean)
   (has-response-format? : :boolean)
   (code-fence-count     : :fixnum)
   (has-diff-markers?    : :boolean)
   (enable-thinking?     : :boolean)
   (explicit-cold?       : :boolean)
   (message-count        : :fixnum)
   (prompt-bytes         : :fixnum)
   (temperature          : :flonum)
   (n-choices            : :fixnum))
  transparent: #t
  final: #t)

(defstruct turn-span-plan
  ((regime-name        : :symbol)
   (regime-proto       : :t)
   (cone-mask          : :fixnum)
   (system-cone-hash   : :fixnum)
   (file-cone-hash     : :fixnum)
   (history-cone-hash  : :fixnum)
   (intent-cone-hash   : :fixnum)
   (cold-bypass?       : :boolean)
   (r0-enabled?        : :boolean)
   (r1-forced-enabled? : :boolean)
   (r2-draft-enabled?  : :boolean)
   (mcde-enabled?      : :boolean)
   (recurrent-model?   : :boolean)
   (max-sync-chunk     : :fixnum)
   (max-draft-gamma    : :fixnum)
   (lease-vec-4d       : :s64vector)
   (span-oracle        : :t)
   (span-drafter       : :t))
  final: #t)

(defstruct wave-admission-request
  ((uma-mib         : :fixnum)
   (vsync-us        : :fixnum)
   (thermal-mw      : :fixnum)
   (slots           : :fixnum)
   (dred-epoch      : :fixnum)
   (expected-epoch  : :fixnum)
   (backbone-safe?  : :boolean))
  transparent: #t
  final: #t)

(defstruct serving-regime-engine-adapter
  ((engine : :t)
   (policy : :t))
  final: #t)

;; High-level typed `:std/interface` facade for the serving regime engine.
(interface ServingRegimeEngineIface
  (classify-fast summary) => :t
  (compile-plan regime turn-ctx) => turn-span-plan
  (admit-wave? lease-ledger wave-req) => :boolean
  (diagnostics state) => :list)

(define-type (ServingRegimeProcType @ Type.)
  identity: 'decode-serving-regime-mop/procedure
  .element?: procedure?)

(define-type (ServingRegimeProtoType @ Type.)
  identity: 'decode-serving-regime-mop/prototype
  .element?: (lambda (x) (and x #t)))

(define-type DecodeServingRegimeMopFeatureContract
  (.cc (Record feature: [(Exactly 'serving-regime-mop)]
               make-serving-regime-engine-iface: [ServingRegimeProcType]
               classify-serving-regime-fast: [ServingRegimeProcType]
               admit-serving-wave?-fast: [ServingRegimeProcType]
               compile-turn-span-plan: [ServingRegimeProcType]
               default-engine: [ServingRegimeProtoType]
               telemetry-collector: [ServingRegimeProtoType])
       identity: 'decode-serving-regime-mop/feature-contract))
