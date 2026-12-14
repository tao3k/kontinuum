;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.Wire
;;; Feature:   EpistemicWireCodec
;;;
;;; Staged `:std/encoding/json` OpenAI JSON & SSE Wire Codec
;;; (`server/wire/epistemic-wire-codec.ss`, ADR-0200 / ADR-0202).
;;;
;;; Refactored directly onto top-level `Std.Codec` (`defstaged-json-codec` +
;;; `StagedJsonCodecBase.` + Gerbil `interface StagedWireCodec`!):
;;;   - ZERO raw JSON string literals (`RAW_JSON_STRINGS=0`)
;;;   - ZERO duplicated byte-splicing/escaping loops (all generalized in `Std.Codec`)
;;;   - Pure declarative `:std/list/walist` schemas compiled ONCE via `:std/encoding/json`
;;;     into immutable `still` byte-slice plans with compile-time unrolled `0 B/op` encoders!
;;;   - Strictly ZERO direct C/FFI imports.

(declare (not safe))

(import :std/interface
        :std/sync/atomic
        :std/list/walist
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/codec/objects)

(export
  make-epistemic-wire-scratch-u8
  build-epistemic-short-circuit-openai-walist
  ;; Native `:std/interface` Unboxed Live Streaming SSE Encoder (`0 B/op`, `0 GC`)
  (interface-out LiveSseEncoderIface)
  (struct-out staged-live-sse-encoder)
  LiveSseWireCodecEngine.
  default-live-sse-wire-ring
  default-live-sse-encoder
  encode-live-sse-delta-batch!
  +sse-done-still-u8+
  +sse-keepalive-still-u8+
  encode-live-sse-delta-into!
  encode-live-sse-delta-u8
  encode-live-sse-tool-hdr-into!
  encode-live-sse-tool-hdr-u8
  encode-live-sse-tool-arg-into!
  encode-live-sse-tool-arg-u8
  encode-live-sse-meta-simple-into!
  encode-live-sse-meta-simple-u8
  ;; Extensible POO Codec Prototypes & Plane-3 `StagedWireCodec` Plans (from `defstaged-json-codec`)
  openai-chat-jsonProto.
  openai-text-jsonProto.
  openai-chat-sseProto.
  openai-text-sseProto.
  openai-chat-json-plan
  openai-text-json-plan
  openai-chat-sse-plan
  openai-text-sse-plan
  openai-chat-json-wire-codec
  openai-text-json-wire-codec
  openai-chat-sse-wire-codec
  openai-text-sse-wire-codec
  ;; Control-Plane Staged JSON Codecs (`/v1/models` & OpenAI Errors, `ADR-0203`)
  openai-error-jsonProto.
  openai-error-json-plan
  openai-error-json-wire-codec
  openai-model-list-jsonProto.
  openai-model-list-json-plan
  openai-model-list-json-wire-codec
  ;; Zero-Alloc Tier-Zero Decision-Hit Staged Codecs & Still Wire Ring
  decision-hit-chat-jsonProto.
  decision-hit-text-jsonProto.
  decision-hit-chat-json-plan
  decision-hit-text-json-plan
  decision-hit-chat-json-wire-codec
  decision-hit-text-json-wire-codec
  default-decision-hit-wire-ring
  ;; Zero-Alloc & Single-Alloc Production OpenAI Encoders
  encode-epistemic-short-circuit-json-into!
  encode-epistemic-short-circuit-json-u8
  encode-epistemic-short-circuit-sse-into!
  encode-epistemic-short-circuit-sse-u8
  encode-openai-error-json-into!
  encode-openai-error-json-u8
  encode-openai-model-list-json-into!
  encode-openai-model-list-json-u8
  encode-decision-hit-json-into!
  encode-decision-hit-json-into-ring!
  encode-decision-hit-json-u8)

;; -------------------------------------------------------------------------
;; 1. Shared Declarative OpenAI `walist` Schema Builders (Zero Raw JSON!)
;; -------------------------------------------------------------------------

(def (make-epistemic-wire-scratch-u8 (cap : :fixnum := 4096)) => :u8vector
  (make-still-wire-scratch-u8 cap))

(def (%build-kont-meta-walist dram-avoided slot graduated? wep gen)
  (walist
    (list
      (cons "epistemic_short_circuit" #t)
      (cons "tier"                         "l0-short-circuit")
      (cons "gpu_invoked"                  #f)
      (cons "dram_bytes_avoided"           dram-avoided)
      (cons "tlb_slot"                     slot)
      (cons "graduated"                    graduated?)
      (cons "world_epoch"                  wep)
      (cons "slab_generation"              gen))))

(def (build-epistemic-short-circuit-openai-walist req-id model-name is-chat? answer-text
                                                  created-s dram-avoided slot graduated? wep gen)
  (let ((choice
          (if is-chat?
            (walist
              (list (cons "index" 0)
                    (cons "message" (walist (list (cons "role" "assistant")
                                                  (cons "content" answer-text))))
                    (cons "finish_reason" "stop")))
            (walist
              (list (cons "index" 0)
                    (cons "text" answer-text)
                    (cons "finish_reason" "stop"))))))
    (walist
      (list
        (cons "id"      req-id)
        (cons "object"  (if is-chat? "chat.completion" "text_completion"))
        (cons "created" created-s)
        (cons "model"   model-name)
        (cons "choices" (list choice))
        (cons "usage"   (walist (list (cons "prompt_tokens" 0)
                                      (cons "completion_tokens" 0)
                                      (cons "total_tokens" 0))))
        (cons "kontinuum" (%build-kont-meta-walist dram-avoided slot graduated? wep gen))))))

(def (%build-sse-delta-walist req-id model-name is-chat? answer-text created-s)
  (let ((choice
          (if is-chat?
            (walist
              (list (cons "index" 0)
                    (cons "delta" (walist (list (cons "role" "assistant")
                                                (cons "content" answer-text))))
                    (cons "finish_reason" (void))))
            (walist
              (list (cons "index" 0)
                    (cons "text" answer-text)
                    (cons "finish_reason" (void)))))))
    (walist
      (list
        (cons "id"      req-id)
        (cons "object"  (if is-chat? "chat.completion.chunk" "text_completion"))
        (cons "created" created-s)
        (cons "model"   model-name)
        (cons "choices" (list choice))))))

(def (%build-sse-meta-walist req-id model-name is-chat? created-s
                             dram-avoided slot graduated? wep gen)
  (let ((choice
          (if is-chat?
            (walist (list (cons "index" 0) (cons "delta" (walist '())) (cons "finish_reason" "stop")))
            (walist (list (cons "index" 0) (cons "text" "") (cons "finish_reason" "stop"))))))
    (walist
      (list
        (cons "id"      req-id)
        (cons "object"  (if is-chat? "chat.completion.chunk" "text_completion"))
        (cons "created" created-s)
        (cons "model"   model-name)
        (cons "choices" (list choice))
        (cons "kontinuum" (%build-kont-meta-walist dram-avoided slot graduated? wep gen))))))

;; -------------------------------------------------------------------------
;; 2. Four Compile-Time Staged Codecs Generated via `defstaged-json-codec`!
;; -------------------------------------------------------------------------

(defstaged-json-codec openai-chat-json
  format: 'json
  slots: ((req-id :str) (model-name :str) (answer-text :str) (created-s :fx)
          (dram-avoided :fx) (slot :fx) (graduated? :bool) (wep :fx) (gen :fx))
  schema:
    (lambda (s)
      (build-epistemic-short-circuit-openai-walist
        (s 'req-id) (s 'model-name) #t (s 'answer-text) (s 'created-s)
        (s 'dram-avoided) (s 'slot) (s 'graduated?) (s 'wep) (s 'gen))))

(defstaged-json-codec openai-text-json
  format: 'json
  slots: ((req-id :str) (model-name :str) (answer-text :str) (created-s :fx)
          (dram-avoided :fx) (slot :fx) (graduated? :bool) (wep :fx) (gen :fx))
  schema:
    (lambda (s)
      (build-epistemic-short-circuit-openai-walist
        (s 'req-id) (s 'model-name) #f (s 'answer-text) (s 'created-s)
        (s 'dram-avoided) (s 'slot) (s 'graduated?) (s 'wep) (s 'gen))))

(defstaged-json-codec openai-chat-sse
  format: 'sse
  slots: ((req-id :str) (model-name :str) (answer-text :str) (created-s :fx)
          (dram-avoided :fx) (slot :fx) (graduated? :bool) (wep :fx) (gen :fx))
  schema:
    (lambda (s)
      (list (%build-sse-delta-walist (s 'req-id) (s 'model-name) #t (s 'answer-text) (s 'created-s))
            (%build-sse-meta-walist  (s 'req-id) (s 'model-name) #t (s 'created-s)
                                     (s 'dram-avoided) (s 'slot) (s 'graduated?) (s 'wep) (s 'gen)))))

(defstaged-json-codec openai-text-sse
  format: 'sse
  slots: ((req-id :str) (model-name :str) (answer-text :str) (created-s :fx)
          (dram-avoided :fx) (slot :fx) (graduated? :bool) (wep :fx) (gen :fx))
  schema:
    (lambda (s)
      (list (%build-sse-delta-walist (s 'req-id) (s 'model-name) #f (s 'answer-text) (s 'created-s))
            (%build-sse-meta-walist  (s 'req-id) (s 'model-name) #f (s 'created-s)
                                     (s 'dram-avoided) (s 'slot) (s 'graduated?) (s 'wep) (s 'gen)))))

;; Declarative OpenAI Error & `/v1/models` Staged JSON Codecs (`ADR-0203`)
;; (zero hash-table allocations, zero raw JSON strings, RFC-8259 exact via `:std/encoding/json`!)
(defstaged-json-codec openai-error-json
  format: 'json
  slots: ((message :str) (err-type :str) (code :str))
  schema:
    (lambda (s)
      (walist
        (list
          (cons "error"
                (walist
                  (list
                    (cons "message" (s 'message))
                    (cons "type"    (s 'err-type))
                    (cons "param"   #!void)
                    (cons "code"    (s 'code)))))))))

(defstaged-json-codec openai-model-list-json
  format: 'json
  slots: ((model-id :str) (created-s :fx) (owned-by :str))
  schema:
    (lambda (s)
      (walist
        (list
          (cons "object" "list")
          (cons "data"
                (list
                  (walist
                    (list
                      (cons "id"       (s 'model-id))
                      (cons "object"   "model")
                      (cons "created"  (s 'created-s))
                      (cons "owned_by" (s 'owned-by))))))))))

;; -------------------------------------------------------------------------
;; 3. Production Entrypoints (100% API-Compatible, Zero-Alloc `into!`)
;; -------------------------------------------------------------------------

(def (encode-epistemic-short-circuit-json-into! (dst : :u8vector) (off : :fixnum)
                                                (req-id : :string) (model-name : :string)
                                                (is-chat? : :boolean) (answer-text : :string)
                                                (created-s : :fixnum) (dram-avoided : :fixnum)
                                                (slot : :fixnum) (graduated? : :boolean)
                                                (wep : :fixnum) (gen : :fixnum)) => :fixnum
  (if is-chat?
    (openai-chat-json-encode-into! dst off req-id model-name answer-text created-s dram-avoided slot graduated? wep gen)
    (openai-text-json-encode-into! dst off req-id model-name answer-text created-s dram-avoided slot graduated? wep gen)))

(def (encode-epistemic-short-circuit-json-u8 (req-id : :string) (model-name : :string)
                                             (is-chat? : :boolean) (answer-text : :string)
                                             (created-s : :fixnum) (dram-avoided : :fixnum)
                                             (slot : :fixnum) (graduated? : :boolean)
                                             (wep : :fixnum) (gen : :fixnum)) => :u8vector
  (if is-chat?
    (openai-chat-json-encode-u8 req-id model-name answer-text created-s dram-avoided slot graduated? wep gen)
    (openai-text-json-encode-u8 req-id model-name answer-text created-s dram-avoided slot graduated? wep gen)))

(def (encode-epistemic-short-circuit-sse-into! (dst : :u8vector) (off : :fixnum)
                                               (req-id : :string) (model-name : :string)
                                               (is-chat? : :boolean) (answer-text : :string)
                                               (created-s : :fixnum) (dram-avoided : :fixnum)
                                               (slot : :fixnum) (graduated? : :boolean)
                                               (wep : :fixnum) (gen : :fixnum)) => :fixnum
  (if is-chat?
    (openai-chat-sse-encode-into! dst off req-id model-name answer-text created-s dram-avoided slot graduated? wep gen)
    (openai-text-sse-encode-into! dst off req-id model-name answer-text created-s dram-avoided slot graduated? wep gen)))

(def (encode-epistemic-short-circuit-sse-u8 (req-id : :string) (model-name : :string)
                                            (is-chat? : :boolean) (answer-text : :string)
                                            (created-s : :fixnum) (dram-avoided : :fixnum)
                                            (slot : :fixnum) (graduated? : :boolean)
                                            (wep : :fixnum) (gen : :fixnum)) => :u8vector
  (if is-chat?
    (openai-chat-sse-encode-u8 req-id model-name answer-text created-s dram-avoided slot graduated? wep gen)
    (openai-text-sse-encode-u8 req-id model-name answer-text created-s dram-avoided slot graduated? wep gen)))

(def (encode-openai-error-json-into! (dst : :u8vector) (off : :fixnum)
                                     (message : :string) (err-type : :string)
                                     (code : :string)) => :fixnum
  (openai-error-json-encode-into! dst off message err-type code))

(def (encode-openai-error-json-u8 (message : :string) (err-type : :string)
                                  (code : :string)) => :u8vector
  (openai-error-json-encode-u8 message err-type code))

(def (encode-openai-model-list-json-into! (dst : :u8vector) (off : :fixnum)
                                          (model-id : :string) (created-s : :fixnum)
                                          (owned-by : :string)) => :fixnum
  (openai-model-list-json-encode-into! dst off model-id created-s owned-by))

(def (encode-openai-model-list-json-u8 (model-id : :string) (created-s : :fixnum)
                                       (owned-by : :string)) => :u8vector
  (openai-model-list-json-encode-u8 model-id created-s owned-by))

;; -------------------------------------------------------------------------
;; 4. Zero-Alloc Tier-Zero Decision-Hit Codecs
;;    & Preallocated SRFI-230 `still-wire-ring`
;; -------------------------------------------------------------------------

(def (%build-decision-hit-walist is-chat? req-id model-name winner-text created-s
                                 wep pol cone hkind hprof mounted? win-idx prob-bp
                                 win-lbl sid proj-mode)
  (let ((choice
          (if is-chat?
            (walist
              (list (cons "index" 0)
                    (cons "message" (walist (list (cons "role" "assistant")
                                                  (cons "content" winner-text))))
                    (cons "finish_reason" "stop")))
            (walist
              (list (cons "index" 0)
                    (cons "text" winner-text)
                    (cons "finish_reason" "stop"))))))
    (walist
      (list
        (cons "id"      req-id)
        (cons "object"  (if is-chat? "chat.completion" "text_completion"))
        (cons "created" created-s)
        (cons "model"   model-name)
        (cons "choices" (list choice))
        (cons "usage"   (walist (list (cons "prompt_tokens" 0)
                                      (cons "completion_tokens" 0)
                                      (cons "total_tokens" 0))))
        (cons "kontinuum"
              (walist
                (list
                  (cons "decision_head"
                        (walist
                          (list
                            (cons "tier"                  "l0-epistemic-decision-hit")
                            (cons "gpu_invoked"           #f)
                            (cons "sealed_to_l0"          #t)
                            (cons "lockfree_tier_zero"    #t)
                            (cons "world_epoch"           wep)
                            (cons "policy_epoch"          pol)
                            (cons "cone_mask"             cone)
                            (cons "head_kind"             hkind)
                            (cons "head_profile_id"       hprof)
                            (cons "metal_mounted"         mounted?)
                            (cons "winner_index"          win-idx)
                            (cons "winner_probability_bp" prob-bp)
                            (cons "winner_label"          win-lbl)
                            (cons "head_gpu_ms"           0)
                            (cons "zero_copy_handoffs"    0)
                            (cons "host_roundtrips"       0)
                            (cons "lmhead_calls"          0)
                            (cons "session_id"            sid)
                            (cons "fact_projection_mode"  proj-mode)))))))))))

(defstaged-json-codec decision-hit-chat-json
  format: 'json
  slots: ((req-id :str) (model-name :str) (winner-text :str) (created-s :fx)
          (wep :fx) (pol :fx) (cone :fx) (hkind :str) (hprof :str)
          (mounted? :bool) (win-idx :fx) (prob-bp :fx) (win-lbl :str)
          (sid :str) (proj-mode :str))
  schema:
    (lambda (s)
      (%build-decision-hit-walist
        #t (s 'req-id) (s 'model-name) (s 'winner-text) (s 'created-s)
        (s 'wep) (s 'pol) (s 'cone) (s 'hkind) (s 'hprof)
        (s 'mounted?) (s 'win-idx) (s 'prob-bp) (s 'win-lbl)
        (s 'sid) (s 'proj-mode))))

(defstaged-json-codec decision-hit-text-json
  format: 'json
  slots: ((req-id :str) (model-name :str) (winner-text :str) (created-s :fx)
          (wep :fx) (pol :fx) (cone :fx) (hkind :str) (hprof :str)
          (mounted? :bool) (win-idx :fx) (prob-bp :fx) (win-lbl :str)
          (sid :str) (proj-mode :str))
  schema:
    (lambda (s)
      (%build-decision-hit-walist
        #f (s 'req-id) (s 'model-name) (s 'winner-text) (s 'created-s)
        (s 'wep) (s 'pol) (s 'cone) (s 'hkind) (s 'hprof)
        (s 'mounted?) (s 'win-idx) (s 'prob-bp) (s 'win-lbl)
        (s 'sid) (s 'proj-mode))))

(def default-decision-hit-wire-ring
  (still-wire-ring-create 16 4096))

(def (encode-decision-hit-json-into! (dst : :u8vector) (off : :fixnum)
                                     (is-chat? : :boolean)
                                     (req-id : :string) (model-name : :string)
                                     (winner-text : :string) (created-s : :fixnum)
                                     (wep : :fixnum) (pol : :fixnum) (cone : :fixnum)
                                     (hkind : :string) (hprof : :string)
                                     (mounted? : :boolean) (win-idx : :fixnum)
                                     (prob-bp : :fixnum) (win-lbl : :string)
                                     (sid : :string) (proj-mode : :string)) => :fixnum
  (if is-chat?
    (decision-hit-chat-json-encode-into!
      dst off req-id model-name winner-text created-s wep pol cone
      hkind hprof mounted? win-idx prob-bp win-lbl sid proj-mode)
    (decision-hit-text-json-encode-into!
      dst off req-id model-name winner-text created-s wep pol cone
      hkind hprof mounted? win-idx prob-bp win-lbl sid proj-mode)))

;; Exclusively borrows a wire-ring slot via `still-wire-ring-try-borrow-slot!`
;; (or falls back to a private buffer with `idx = -1` when saturated).
;; Returns `(values idx dst len)`. On overflow (`len < 0`), any borrowed slot
;; is released immediately and `(values -1 #f -1)` is returned fail-closed.
;; When `idx >= 0`, the caller MUST release via `(still-wire-ring-release-slot! ring idx)`.
(def (encode-decision-hit-json-into-ring! (ring : still-wire-ring)
                                          (is-chat? : :boolean)
                                          (req-id : :string) (model-name : :string)
                                          (winner-text : :string) (created-s : :fixnum)
                                          (wep : :fixnum) (pol : :fixnum) (cone : :fixnum)
                                          (hkind : :string) (hprof : :string)
                                          (mounted? : :boolean) (win-idx : :fixnum)
                                          (prob-bp : :fixnum) (win-lbl : :string)
                                          (sid : :string) (proj-mode : :string))
  (let-values (((idx slot-buf) (still-wire-ring-try-borrow-slot! ring)))
    (let* ((dst (if (fx>= idx 0)
                  (:- slot-buf :u8vector)
                  (make-u8vector (still-wire-ring-slot-bytes ring) 0)))
           (len (encode-decision-hit-json-into!
                  dst 0 is-chat? req-id model-name winner-text created-s
                  wep pol cone hkind hprof mounted? win-idx prob-bp
                  win-lbl sid proj-mode)))
      (if (fx< len 0)
        (begin
          (when (fx>= idx 0)
            (still-wire-ring-release-slot! ring idx))
          (atomic-fxbox-fetch-add!
            (still-wire-ring-overflows-box ring) 1 (memory-order relaxed))
          (values -1 #f -1))
        (begin
          (atomic-fxbox-fetch-add!
            (still-wire-ring-dispatches-box ring) 1 (memory-order relaxed))
          (values idx dst len))))))

(def (encode-decision-hit-json-u8 (is-chat? : :boolean)
                                  (req-id : :string) (model-name : :string)
                                  (winner-text : :string) (created-s : :fixnum)
                                  (wep : :fixnum) (pol : :fixnum) (cone : :fixnum)
                                  (hkind : :string) (hprof : :string)
                                  (mounted? : :boolean) (win-idx : :fixnum)
                                  (prob-bp : :fixnum) (win-lbl : :string)
                                  (sid : :string) (proj-mode : :string)) => :u8vector
  (if is-chat?
    (decision-hit-chat-json-encode-u8
      req-id model-name winner-text created-s wep pol cone
      hkind hprof mounted? win-idx prob-bp win-lbl sid proj-mode)
    (decision-hit-text-json-encode-u8
      req-id model-name winner-text created-s wep pol cone
      hkind hprof mounted? win-idx prob-bp win-lbl sid proj-mode)))

;; -------------------------------------------------------------------------
;; 5. Zero-Alloc Live Streaming OpenAI SSE Wire Codecs & `LiveSseEncoderIface`
;;    Replaces per-token heap hash-table + `json->string` churn in `http-json.ss`
;;    with compiled `Std.Codec` `still` byte-slice plans (`0 B/op`, `0 GC`).
;; -------------------------------------------------------------------------

(def +sse-done-still-u8+      (##still-copy (string->utf8 "data: [DONE]\n\n")))
(def +sse-keepalive-still-u8+ (##still-copy (string->utf8 ": keepalive\n\n")))

(defstaged-json-codec live-chat-sse-delta
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (model-name :str) (choice-idx :fx) (piece :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "chat.completion.chunk")
                (cons "created" (s 'created-s))
                (cons "model"   (s 'model-name))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index"         (s 'choice-idx))
                                (cons "delta"         (walist (list (cons "content" (s 'piece)))))
                                (cons "finish_reason" #!void))))))))))

(defstaged-json-codec live-chat-sse-delta-nomodel
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (choice-idx :fx) (piece :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "chat.completion.chunk")
                (cons "created" (s 'created-s))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index"         (s 'choice-idx))
                                (cons "delta"         (walist (list (cons "content" (s 'piece)))))
                                (cons "finish_reason" #!void))))))))))

(defstaged-json-codec live-text-sse-delta
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (model-name :str) (choice-idx :fx) (piece :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "text_completion")
                (cons "created" (s 'created-s))
                (cons "model"   (s 'model-name))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index"         (s 'choice-idx))
                                (cons "text"          (s 'piece))
                                (cons "finish_reason" #!void))))))))))

(defstaged-json-codec live-text-sse-delta-nomodel
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (choice-idx :fx) (piece :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "text_completion")
                (cons "created" (s 'created-s))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index"         (s 'choice-idx))
                                (cons "text"          (s 'piece))
                                (cons "finish_reason" #!void))))))))))

(defstaged-json-codec live-tool-hdr-first-sse
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (model-name :str) (choice-idx :fx)
          (tool-idx :fx) (tool-id :str) (fn-name :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "chat.completion.chunk")
                (cons "created" (s 'created-s))
                (cons "model"   (s 'model-name))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index" (s 'choice-idx))
                                (cons "delta"
                                      (walist
                                        (list (cons "role"    "assistant")
                                              (cons "content" #!void)
                                              (cons "tool_calls"
                                                    (list
                                                      (walist
                                                        (list (cons "index" (s 'tool-idx))
                                                              (cons "id"    (s 'tool-id))
                                                              (cons "type"  "function")
                                                              (cons "function"
                                                                    (walist
                                                                      (list (cons "name"      (s 'fn-name))
                                                                            (cons "arguments" "")))))))))))
                                (cons "finish_reason" #!void))))))))))

(defstaged-json-codec live-tool-hdr-next-sse
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (model-name :str) (choice-idx :fx)
          (tool-idx :fx) (tool-id :str) (fn-name :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "chat.completion.chunk")
                (cons "created" (s 'created-s))
                (cons "model"   (s 'model-name))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index" (s 'choice-idx))
                                (cons "delta"
                                      (walist
                                        (list (cons "tool_calls"
                                                    (list
                                                      (walist
                                                        (list (cons "index" (s 'tool-idx))
                                                              (cons "id"    (s 'tool-id))
                                                              (cons "type"  "function")
                                                              (cons "function"
                                                                    (walist
                                                                      (list (cons "name"      (s 'fn-name))
                                                                            (cons "arguments" "")))))))))))
                                (cons "finish_reason" #!void))))))))))

(defstaged-json-codec live-tool-arg-sse
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (model-name :str) (choice-idx :fx)
          (tool-idx :fx) (arg-seg :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "chat.completion.chunk")
                (cons "created" (s 'created-s))
                (cons "model"   (s 'model-name))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index" (s 'choice-idx))
                                (cons "delta"
                                      (walist
                                        (list (cons "tool_calls"
                                                    (list
                                                      (walist
                                                        (list (cons "index" (s 'tool-idx))
                                                              (cons "function"
                                                                    (walist
                                                                      (list (cons "arguments" (s 'arg-seg))))))))))))
                                (cons "finish_reason" #!void))))))))))

(defstaged-json-codec live-chat-meta-simple-sse
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (model-name :str) (choice-idx :fx) (reason :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "chat.completion.chunk")
                (cons "created" (s 'created-s))
                (cons "model"   (s 'model-name))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index"         (s 'choice-idx))
                                (cons "delta"         (walist '()))
                                (cons "finish_reason" (s 'reason)))))))))))

(defstaged-json-codec live-text-meta-simple-sse
  format: 'sse
  include-done?: #f
  slots: ((req-id :str) (created-s :fx) (model-name :str) (choice-idx :fx) (reason :str))
  schema:
    (lambda (s)
      (list
        (walist
          (list (cons "id"      (s 'req-id))
                (cons "object"  "text_completion")
                (cons "created" (s 'created-s))
                (cons "model"   (s 'model-name))
                (cons "choices"
                      (list
                        (walist
                          (list (cons "index"         (s 'choice-idx))
                                (cons "text"          "")
                                (cons "finish_reason" (s 'reason)))))))))))

(def default-live-sse-wire-ring
  (still-wire-ring-create 32 8192))

(def (encode-live-sse-delta-into! (dst : :u8vector) (off : :fixnum)
                                  (is-chat? : :boolean) (req-id : :string)
                                  (created-s : :fixnum) model-name
                                  (choice-idx : :fixnum) (piece : :string)) => :fixnum
  (if (string? model-name)
    (if is-chat?
      (live-chat-sse-delta-encode-into! dst off req-id created-s (:- model-name :string) choice-idx piece)
      (live-text-sse-delta-encode-into! dst off req-id created-s (:- model-name :string) choice-idx piece))
    (if is-chat?
      (live-chat-sse-delta-nomodel-encode-into! dst off req-id created-s choice-idx piece)
      (live-text-sse-delta-nomodel-encode-into! dst off req-id created-s choice-idx piece))))

(def (encode-live-sse-delta-u8 (is-chat? : :boolean) (req-id : :string)
                               (created-s : :fixnum) model-name
                               (choice-idx : :fixnum) (piece : :string)) => :u8vector
  (if (string? model-name)
    (if is-chat?
      (live-chat-sse-delta-encode-u8 req-id created-s (:- model-name :string) choice-idx piece)
      (live-text-sse-delta-encode-u8 req-id created-s (:- model-name :string) choice-idx piece))
    (if is-chat?
      (live-chat-sse-delta-nomodel-encode-u8 req-id created-s choice-idx piece)
      (live-text-sse-delta-nomodel-encode-u8 req-id created-s choice-idx piece))))

(def (encode-live-sse-tool-hdr-into! (dst : :u8vector) (off : :fixnum)
                                     (req-id : :string) (created-s : :fixnum)
                                     (model-name : :string) (choice-idx : :fixnum)
                                     (tool-idx : :fixnum) (tool-id : :string)
                                     (fn-name : :string)) => :fixnum
  (if (fx= tool-idx 0)
    (live-tool-hdr-first-sse-encode-into! dst off req-id created-s model-name choice-idx tool-idx tool-id fn-name)
    (live-tool-hdr-next-sse-encode-into!  dst off req-id created-s model-name choice-idx tool-idx tool-id fn-name)))

(def (encode-live-sse-tool-hdr-u8 (req-id : :string) (created-s : :fixnum)
                                  (model-name : :string) (choice-idx : :fixnum)
                                  (tool-idx : :fixnum) (tool-id : :string)
                                  (fn-name : :string)) => :u8vector
  (if (fx= tool-idx 0)
    (live-tool-hdr-first-sse-encode-u8 req-id created-s model-name choice-idx tool-idx tool-id fn-name)
    (live-tool-hdr-next-sse-encode-u8  req-id created-s model-name choice-idx tool-idx tool-id fn-name)))

(def (encode-live-sse-tool-arg-into! (dst : :u8vector) (off : :fixnum)
                                     (req-id : :string) (created-s : :fixnum)
                                     (model-name : :string) (choice-idx : :fixnum)
                                     (tool-idx : :fixnum) (arg-seg : :string)) => :fixnum
  (live-tool-arg-sse-encode-into! dst off req-id created-s model-name choice-idx tool-idx arg-seg))

(def (encode-live-sse-tool-arg-u8 (req-id : :string) (created-s : :fixnum)
                                  (model-name : :string) (choice-idx : :fixnum)
                                  (tool-idx : :fixnum) (arg-seg : :string)) => :u8vector
  (live-tool-arg-sse-encode-u8 req-id created-s model-name choice-idx tool-idx arg-seg))

(def (encode-live-sse-meta-simple-into! (dst : :u8vector) (off : :fixnum)
                                        (is-chat? : :boolean) (req-id : :string)
                                        (created-s : :fixnum) (model-name : :string)
                                        (choice-idx : :fixnum) (reason : :string)) => :fixnum
  (if is-chat?
    (live-chat-meta-simple-sse-encode-into! dst off req-id created-s model-name choice-idx reason)
    (live-text-meta-simple-sse-encode-into! dst off req-id created-s model-name choice-idx reason)))

(def (encode-live-sse-meta-simple-u8 (is-chat? : :boolean) (req-id : :string)
                                     (created-s : :fixnum) (model-name : :string)
                                     (choice-idx : :fixnum) (reason : :string)) => :u8vector
  (if is-chat?
    (live-chat-meta-simple-sse-encode-u8 req-id created-s model-name choice-idx reason)
    (live-text-meta-simple-sse-encode-u8 req-id created-s model-name choice-idx reason)))

;; Gerbil v0.19 native `:std/interface` unboxed hot-path SSE encoder vtable.
(interface LiveSseEncoderIface
  (encode-delta-into! dst off is-chat? req-id created-s model-name choice-idx piece) => :fixnum
  (encode-tool-hdr-into! dst off req-id created-s model-name choice-idx tool-idx tool-id fn-name) => :fixnum
  (encode-tool-arg-into! dst off req-id created-s model-name choice-idx tool-idx arg-seg) => :fixnum
  (encode-meta-simple-into! dst off is-chat? req-id created-s model-name choice-idx reason) => :fixnum
  (done-bytes) => :u8vector
  (keepalive-bytes) => :u8vector)

(defstruct staged-live-sse-encoder
  ((ring : still-wire-ring))
  final: #t)

(implement LiveSseEncoderIface staged-live-sse-encoder
  (encode-delta-into!
    (lambda (self dst off is-chat? req-id created-s model-name choice-idx piece)
      (encode-live-sse-delta-into! dst off is-chat? req-id created-s model-name choice-idx piece)))
  (encode-tool-hdr-into!
    (lambda (self dst off req-id created-s model-name choice-idx tool-idx tool-id fn-name)
      (encode-live-sse-tool-hdr-into! dst off req-id created-s model-name choice-idx tool-idx tool-id fn-name)))
  (encode-tool-arg-into!
    (lambda (self dst off req-id created-s model-name choice-idx tool-idx arg-seg)
      (encode-live-sse-tool-arg-into! dst off req-id created-s model-name choice-idx tool-idx arg-seg)))
  (encode-meta-simple-into!
    (lambda (self dst off is-chat? req-id created-s model-name choice-idx reason)
      (encode-live-sse-meta-simple-into! dst off is-chat? req-id created-s model-name choice-idx reason)))
  (done-bytes
    (lambda (_self) (:- +sse-done-still-u8+ :u8vector)))
  (keepalive-bytes
    (lambda (_self) (:- +sse-keepalive-still-u8+ :u8vector))))

(def default-live-sse-encoder
  (LiveSseEncoderIface (make-staged-live-sse-encoder default-live-sse-wire-ring)))

(def (encode-live-sse-delta-batch! (buf : :u8vector) (iters : :fixnum)
                                   (is-chat? : :boolean) (req-id : :string)
                                   (created-s : :fixnum) model-name
                                   (choice-idx : :fixnum) (piece : :string)) => :fixnum
  (using (enc default-live-sse-encoder :- LiveSseEncoderIface)
    (let lp ((i 0) (acc 0))
      (if (fx>= i iters)
        acc
        (lp (fx+ i 1)
            (fx+ acc (enc.encode-delta-into! buf 0 is-chat? req-id created-s model-name choice-idx piece)))))))

(.def (LiveSseWireCodecEngine. self [AlgorithmEngineBase.])
  feature-name:        'live-sse-zero-alloc-wire-codec
  implementation-name: 'staged-still-wire-ring-live-sse-encoder
  zero-ulp-exact?:     #t
  encoder:             default-live-sse-encoder
  wire-ring:           default-live-sse-wire-ring)
