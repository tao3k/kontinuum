;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed 5-Route OpenAI Post-Bandwidth Epistemic Short-Circuit Adapter
;;; (`server/http-plane/epistemic-short-circuit-adapter.ss`, ADR-0195 Wave-12).
;;;
;;; Preserves the closed 5-route HTTP contract (`route-contract.ss`: `/health`,
;;; `/v1/models`, `/metrics`, `/v1/chat/completions`, `/v1/completions`) while
;;; transparently short-circuiting verified `SpecComplete` deterministic requests
;;; directly from the unified `PostBandwidthLiveBridge` (`still` L0 Morphism TLB
;;; + `EpistemicSlabPackStore` warm hydration + Defect M9 dirty-cone fence)
;;; BEFORE waking the GPU or allocating KV cache pages (`0 B` DRAM, `0` GPU!).
;;;
;;; Strictly ZERO direct C/FFI imports.

(import :std/net/http/server
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge)

(export
  epistemic-string-hash-unboxed
  epistemic-extract-cone-mask
  epistemic-request-spec-complete?
  build-epistemic-short-circuit-openai-payload
  evaluate-epistemic-http-short-circuit
  try-serve-epistemic-short-circuit!)

;; Unboxed 56-bit deterministic FNV-1a string hash for prompt/contract EVA keys.
(def (epistemic-string-hash-unboxed (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (if (fx= n 0)
      0
      (let lp ((i 0 :- :fixnum) (h 2166136261 :- :fixnum)) => :fixnum
        (if (fx>= i n)
          (fxmax 1 (fxand h #x00FFFFFFFFFFFFFF))
          (lp (fx+ i 1)
              (fxand (fx* (fxxor h (char->integer (string-ref s i))) 16777619)
                     #x00FFFFFFFFFFFFFF)))))))

;; Extract surgical 52-bit fact-cone mask from an OpenAI request JSON hash table:
;; combines optional `epistemic_cone_mask` integer and optional `fact_ids` list.
(def (epistemic-extract-cone-mask obj) => :fixnum
  (if (not (hash-table? obj))
    0
    (let* ((raw-m (json-get obj "epistemic_cone_mask"))
           (base  (if (and (fixnum? raw-m) (fx>= raw-m 0))
                    (fxand raw-m (fx- (fxarithmetic-shift-left 1 52) 1))
                    0))
           (fids  (json-get obj "fact_ids")))
      (if (not (list? fids))
        base
        (let lp ((xs fids) (acc base :- :fixnum)) => :fixnum
          (if (null? xs)
            acc
            (let ((fid (car xs)))
              (lp (cdr xs)
                  (if (and (string? fid) (fx> (string-length fid) 0))
                    (fxior acc (fact-id->cone-mask fid))
                    acc)))))))))

;; Strict 0-ULP Determinism / SpecComplete Gate:
;;   - `temperature <= 0.0` (greedy deterministic; never short-circuits stochastic sampling)
;;   - `n-choices == 1`
;;   - `not contaminated?`
;;   - `prompt-str` non-empty
;;   - explicit `epistemic_bypass` not `#f`
(def (epistemic-request-spec-complete? (prompt-str : :string)
                                       (temperature : :flonum)
                                       (n-choices : :fixnum)
                                       (contaminated? : :boolean)
                                       (obj #f)) => :boolean
  (and (fx> (string-length prompt-str) 0)
       (fl<= temperature 0.0)
       (fx= n-choices 1)
       (not contaminated?)
       (not (and (hash-table? obj)
                 (hash-key? obj "epistemic_short_circuit")
                 (eq? (json-get obj "epistemic_short_circuit") #f)))))

;; Build a 100% OpenAI-compliant JSON completion response for an L0 short-circuit hit.
(def (build-epistemic-short-circuit-openai-payload (req-id : :string)
                                                   (model-name : :string)
                                                   (is-chat? : :boolean)
                                                   (answer-text : :string)
                                                   (meta-alist : :list))
  (let* ((al   (lambda (k d) (let ((p (assq k meta-alist))) (if p (cdr p) d))))
         (kont (hash ("post_bandwidth_short_circuit" #t)
                     ("tier" "l0-short-circuit")
                     ("gpu_invoked" #f)
                     ("dram_bytes_avoided" (al 'dram-bytes-avoided 20000000))
                     ("tlb_slot" (al 'slot -1))
                     ("graduated" (al 'graduated #f))
                     ("world_epoch" (al 'world-epoch 1))
                     ("slab_generation" (al 'slab-generation 0))))
         (choice (if is-chat?
                   (hash ("index" 0)
                         ("message" (hash ("role" "assistant")
                                          ("content" answer-text)))
                         ("finish_reason" "stop"))
                   (hash ("index" 0)
                         ("text" answer-text)
                         ("finish_reason" "stop")))))
    (hash ("id" req-id)
          ("object" (if is-chat? "chat.completion" "text_completion"))
          ("created" (now-epoch-s))
          ("model" model-name)
          ("choices" (list choice))
          ("usage" (hash ("prompt_tokens" 0)
                         ("completion_tokens" 0)
                         ("total_tokens" 0)))
          ("kontinuum" kont))))

;; Pure socket-free evaluator for unit/integration tests and live HTTP handler.
;; Returns `(values hit? status payload-or-#f meta-alist)`.
(def (evaluate-epistemic-http-short-circuit (br : post-bandwidth-live-bridge)
                                            (req-id : :string)
                                            (model-name : :string)
                                            (is-chat? : :boolean)
                                            (prompt-str : :string)
                                            contract-dig
                                            (temperature : :flonum)
                                            (n-choices : :fixnum)
                                            (contaminated? : :boolean)
                                            (obj #f))
  (let* ((spec-ok? (epistemic-request-spec-complete?
                     prompt-str temperature n-choices contaminated? obj))
         (phash    (epistemic-string-hash-unboxed prompt-str))
         (chash    (if (and (string? contract-dig) (fx> (string-length contract-dig) 0))
                     (epistemic-string-hash-unboxed contract-dig)
                     0))
         (cmask    (epistemic-extract-cone-mask obj))
         (seal-ep  (if (hash-table? obj)
                     (let ((v (json-get obj "seal_world_epoch")))
                       (if (and (fixnum? v) (fx> v 0)) v 0))
                     0)))
    (let-values (((status ans meta)
                  (post-bandwidth-try-http-short-circuit!
                    br phash chash cmask spec-ok? prompt-str seal-ep #f)))
      (if (and (eq? status 'l0-short-circuit) (string? ans))
        (values #t status
                (build-epistemic-short-circuit-openai-payload
                  req-id model-name is-chat? ans meta)
                meta)
        (values #f status #f meta)))))

;; Live HTTP/SSE entrypoint invoked inside `kontinuum-serve.ss` BEFORE `submit-and-serve!`.
;; Returns `#t` if answered directly at `0 B` DRAM / `0` GPU wakeup; `#f` to fall through
;; transparently to normal GPU batch execution.
(def (try-serve-epistemic-short-circuit! (resp : ResponseHandler)
                                         (is-chat? : :boolean)
                                         (stream? : :boolean)
                                         (req-id : :string)
                                         (model-name : :string)
                                         (prompt-str : :string)
                                         contract-dig
                                         (temperature : :flonum)
                                         (n-choices : :fixnum)
                                         (contaminated? : :boolean)
                                         (obj #f)
                                         (br-opt #f)) => :boolean
  (let ((br (if (post-bandwidth-live-bridge? br-opt)
              br-opt
              (default-post-bandwidth-live-bridge))))
    (let-values (((hit? _status payload meta)
                  (evaluate-epistemic-http-short-circuit
                    br req-id model-name is-chat? prompt-str contract-dig
                    temperature n-choices contaminated? obj)))
      (if (not hit?)
        #f
        (begin
          (if stream?
            (let* ((writer  (begin-sse-stream! resp))
                   (choices (json-get payload "choices"))
                   (c0      (and (pair? choices) (car choices)))
                   (text    (if is-chat?
                              (or (and (hash-table? c0)
                                       (hash-table? (json-get c0 "message"))
                                       (json-get (json-get c0 "message") "content"))
                                  "")
                              (or (and (hash-table? c0) (json-get c0 "text")) "")))
                   (kont    (json-get payload "kontinuum"))
                   (usage   (json-get payload "usage")))
              (write-sse-chunk! writer req-id text model-name 0 is-chat?)
              (write-sse-meta-chunk! writer req-id 'stop kont model-name usage 0 is-chat?)
              (write-sse-done! writer))
            (write-json-response! resp OK payload))
          #t)))))
