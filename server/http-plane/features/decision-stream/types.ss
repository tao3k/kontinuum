;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/decision-stream/types
;;; Feature:   DecoupledDecisionStream (`REQ-DELC-63`)
;;;
;;; Multi-family `:clan/poo` model architecture profile hierarchy and lock-free
;;; decoupled SSE frame-channel types. Eliminates Qwen-specific token/import
;;; hardcoding (`248069`, `151645`, `models/qwen/module`) and static option/
;;; session ceilings from `server/http-plane/`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO raw `mutex-lock!`, ZERO `thread-sleep!`.

(import (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 make-feature-scope-contract))

(export
  ModelArchitectureProfileBase.
  QwenArchitectureProfile.
  GemmaArchitectureProfile.
  LlamaArchitectureProfile.
  DecisionStreamPolicyBase.
  DecisionStreamFeatureContract
  (struct-out decoupled-sse-chunk)
  (struct-out decoupled-sse-channel))

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Multi-Family Model Architecture Profiles (`:clan/poo`)
;; ============================================================================

(.def (ModelArchitectureProfileBase. self [])
  family-id:           'generic
  eos-token-id:        -1
  think-end-token-id:  -1
  pretokenizer-family: 'unicode-generic
  max-sessions:        32
  max-options:         256
  max-chat-tokens:     4096
  vsync-min-slice-us:  800
  vsync-max-slice-us:  1500
  vsync-check-stride:  4)

(.def (QwenArchitectureProfile. self [ModelArchitectureProfileBase.])
  family-id:           'qwen
  eos-token-id:        151645
  think-end-token-id:  248069
  pretokenizer-family: 'cl100k-unicode)

(.def (GemmaArchitectureProfile. self [ModelArchitectureProfileBase.])
  family-id:           'gemma
  eos-token-id:        1
  think-end-token-id:  -1
  pretokenizer-family: 'sentencepiece)

(.def (LlamaArchitectureProfile. self [ModelArchitectureProfileBase.])
  family-id:           'llama
  eos-token-id:        128009
  think-end-token-id:  -1
  pretokenizer-family: 'tiktoken-unicode)

;; ============================================================================
;; 2. Decoupled Stream Policy & Lock-Free Channel Structures
;; ============================================================================

(.def (DecisionStreamPolicyBase. self [])
  policy-id:             'decoupled-decision-stream-policy
  allow-lock-held-io?:   #f
  max-buffered-chunks:   4096
  step-chunk-batch-size: 4)

(defstruct decoupled-sse-chunk
  ((kind    : :symbol)   ;; 'delta | 'meta | 'done | 'error
   (seq     : :fixnum)
   (payload : :t))
  final: #t)

;; Wait-free MPSC inbox stack (`inbox-box` atomic-box holding reversed chunk list)
;; paired with lock-free `EventLatch` wakeup and exact-once DONE fence.
(defstruct decoupled-sse-channel
  ((inbox-box            : :t)       ;; atomic-box of reversed `decoupled-sse-chunk` list
   (latch                : :t)       ;; `event-latch` from `runtime/concurrency/features/event-latch`
   (max-buffered         : :fixnum)
   (seq-box              : :t)       ;; atomic-fxbox monotonic sequence
   (pending-box          : :t)       ;; atomic-fxbox current queued count
   (closed-box           : :t)       ;; atomic-fxbox 0=open, 1=closed
   (done-emitted-box     : :t)       ;; atomic-fxbox 0=pending, 1=emitted (exact-once)
   (enqueued-box         : :t)       ;; atomic-fxbox total enqueued chunks
   (drained-box          : :t)       ;; atomic-fxbox total drained chunks
   (dropped-box          : :t)       ;; atomic-fxbox fail-closed drops after close/overflow
   (lock-held-io-box     : :t))      ;; atomic-fxbox invariant counter (must remain 0)
  final: #t)

;; ============================================================================
;; 3. Yuanxu Feature Scope Contract
;; ============================================================================

(def DecisionStreamFeatureContract
  (make-feature-scope-contract
    'http-plane/decision-stream-feature
    'decision-stream
    'decision-stream
    'decoupled-lockfree-decision-stream
    required-export-slot: 'decision-stream))

(for-each force-object
          (list ModelArchitectureProfileBase.
                QwenArchitectureProfile.
                GemmaArchitectureProfile.
                LlamaArchitectureProfile.
                DecisionStreamPolicyBase.))
