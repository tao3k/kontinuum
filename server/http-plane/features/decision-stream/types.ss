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

(import (only-in :clan/poo/object .def .@ .slot? object? force-object)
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
  (struct-out decoupled-sse-channel)
  model-architecture-profile-known?
  lookup-model-architecture-profile
  decoupled-sse-chunk-kind-valid?
  decoupled-sse-chunk-valid?
  make-checked-decoupled-sse-chunk
  model-architecture-profile-valid?
  decision-stream-policy-valid?
  decision-stream-types-sealed?)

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
  ((kind    : :symbol)   ;; 'delta | 'meta | 'tool | 'final | 'done | 'error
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
                DecisionStreamPolicyBase.
                DecisionStreamFeatureContract))

;; ============================================================================
;; 4. Load-Time Immutable O(1) LUTs & Fail-Closed Contract Validators
;; ============================================================================

;; Immutable load-time `eq?` LUT mapping canonical family-id -> materialized profile.
(def +model-architecture-profile-lut+
  (let ((ht (make-hash-table-eq size: 8)))
    (hash-put! ht 'generic ModelArchitectureProfileBase.)
    (hash-put! ht 'qwen    QwenArchitectureProfile.)
    (hash-put! ht 'gemma   GemmaArchitectureProfile.)
    (hash-put! ht 'llama   LlamaArchitectureProfile.)
    ht))

;; Immutable load-time `eq?` set for valid decoupled SSE chunk kinds.
(def +decoupled-sse-chunk-kinds+
  (let ((ht (make-hash-table-eq size: 8)))
    (hash-put! ht 'delta #t)
    (hash-put! ht 'meta  #t)
    (hash-put! ht 'tool  #t)
    (hash-put! ht 'final #t)
    (hash-put! ht 'done  #t)
    (hash-put! ht 'error #t)
    ht))

(def (model-architecture-profile-known? family) => :boolean
  (if (and (symbol? family) (hash-key? +model-architecture-profile-lut+ family)) #t #f))

(def (lookup-model-architecture-profile family)
  (let ((p (and (symbol? family) (hash-get +model-architecture-profile-lut+ family))))
    (if p
      p
      (error "unknown model architecture profile family" family))))

(def (decoupled-sse-chunk-kind-valid? kind) => :boolean
  (if (and (symbol? kind) (hash-key? +decoupled-sse-chunk-kinds+ kind)) #t #f))

(def (decoupled-sse-chunk-valid? chunk) => :boolean
  (if (and (decoupled-sse-chunk? chunk)
           (decoupled-sse-chunk-kind-valid? (decoupled-sse-chunk-kind chunk))
           (let ((s (decoupled-sse-chunk-seq chunk)))
             (and (fixnum? s) (fx>= s 0))))
    #t
    #f))

(def (make-checked-decoupled-sse-chunk kind seq payload)
  (unless (decoupled-sse-chunk-kind-valid? kind)
    (error "invalid decoupled SSE chunk kind" kind))
  (unless (and (fixnum? seq) (fx>= seq 0))
    (error "decoupled SSE chunk seq must be non-negative fixnum" seq))
  (make-decoupled-sse-chunk kind seq payload))

(def (model-architecture-profile-valid? prof) => :boolean
  (if (and (object? prof)
           (.slot? prof 'family-id)
           (.slot? prof 'eos-token-id)
           (.slot? prof 'think-end-token-id)
           (.slot? prof 'pretokenizer-family)
           (.slot? prof 'max-sessions)
           (.slot? prof 'max-options)
           (.slot? prof 'max-chat-tokens)
           (.slot? prof 'vsync-min-slice-us)
           (.slot? prof 'vsync-max-slice-us)
           (.slot? prof 'vsync-check-stride)
           (let ((fid  (.@ prof family-id))
                 (eos  (.@ prof eos-token-id))
                 (thk  (.@ prof think-end-token-id))
                 (ptok (.@ prof pretokenizer-family))
                 (ms   (.@ prof max-sessions))
                 (mo   (.@ prof max-options))
                 (mct  (.@ prof max-chat-tokens))
                 (vmin (.@ prof vsync-min-slice-us))
                 (vmax (.@ prof vsync-max-slice-us))
                 (vstr (.@ prof vsync-check-stride)))
             (and (symbol? fid)
                  (fixnum? eos) (fx>= eos -1)
                  (fixnum? thk) (fx>= thk -1)
                  (symbol? ptok)
                  (fixnum? ms) (fx> ms 0)
                  (fixnum? mo) (fx> mo 0)
                  (fixnum? mct) (fx> mct 0)
                  (fixnum? vmin) (fx> vmin 0)
                  (fixnum? vmax) (fx>= vmax vmin)
                  (fixnum? vstr) (fx> vstr 0))))
    #t
    #f))

(def (decision-stream-policy-valid? pol) => :boolean
  (if (and (object? pol)
           (.slot? pol 'policy-id)
           (.slot? pol 'allow-lock-held-io?)
           (.slot? pol 'max-buffered-chunks)
           (.slot? pol 'step-chunk-batch-size)
           (let ((pid   (.@ pol policy-id))
                 (lio   (.@ pol allow-lock-held-io?))
                 (mbuf  (.@ pol max-buffered-chunks))
                 (batch (.@ pol step-chunk-batch-size)))
             (and (symbol? pid)
                  (eq? lio #f)
                  (fixnum? mbuf) (fx> mbuf 0)
                  (fixnum? batch) (fx> batch 0) (fx<= batch mbuf))))
    #t
    #f))

(def (decision-stream-types-sealed?) => :boolean
  (and (model-architecture-profile-valid? ModelArchitectureProfileBase.)
       (model-architecture-profile-valid? QwenArchitectureProfile.)
       (model-architecture-profile-valid? GemmaArchitectureProfile.)
       (model-architecture-profile-valid? LlamaArchitectureProfile.)
       (decision-stream-policy-valid? DecisionStreamPolicyBase.)
       (object? DecisionStreamFeatureContract)))
