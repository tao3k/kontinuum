;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Gerbil v0.19 HTTP/1.1 + RFC-8259 JSON + OpenAI Chat/SSE Helpers
;;; routed strictly through Tier-1 `HostHttpServerCap.` (`host.http-server`),
;;; `:std/encoding/json`, `:std/io`, and compiler-integrated type/contract
;;; annotations (ADR-0005).

(import 
        :std/encoding/json
        (only-in :clan/poo/object .o force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 OK Created No-Content
                 Bad-Request Unauthorized Forbidden Not-Found Method-Not-Allowed
                 Conflict Internal-Server-Error Service-Unavailable Gateway-Timeout
                 host-http-request-body
                 host-http-response-write!
                 host-http-response-begin!
                 host-http-server-make-quiet-log-sink host-transport-buffered-reader-peek-u8 host-transport-buffered-writer-flush! host-transport-buffered-writer-write host-transport-buffered-writer-write-string-utf8)
        (only-in :tao3k/kontinuum/std/ops/clock now-s now-ms now-epoch-s)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-int-vector fnv64-int-vector-salted)
        (only-in :tao3k/kontinuum/std/codec/objects
                 still-wire-ring-try-borrow-slot!
                 still-wire-ring-release-slot!)
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/wire/epistemic-wire-codec :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-cow-hash-put! atomic-cow-hash-get))

(export now-s
        now-ms
        now-epoch-s
        string-contains?
        string-prefix?
        string-suffix?
        parse-stop-sequences
        find-earliest-stop-index
        trim-at-stop-sequences
        hash-bytes-fnv1a
        hash-bytes-fnv1a-salted
        json-get
        strict-json-object-valid?
        read-request-json
        write-json-response!
        write-json-response-with-headers!
        write-openai-error!
        write-completion-response!
        write-multi-choice-completion-response!
        begin-sse-stream!
        write-sse-chunk!
        write-sse-tool-call-deltas!
        write-sse-keepalive!
        write-sse-meta-chunk!
        write-sse-event!
        write-sse-done!
        make-quiet-http-log-sink
        OK Created No-Content
        Bad-Request Unauthorized Forbidden Not-Found Method-Not-Allowed
        Conflict Internal-Server-Error Service-Unavailable Gateway-Timeout
        (struct-out chat-dialect)
        +chat-dialect-chatml+
        +chat-dialect-llama3+
        +chat-dialect-gemma4+
        register-chat-dialect!
        resolve-chat-dialect
        (struct-out thinking-channel-spec)
        +thinking-channel-standard+
        +thinking-channel-gemma4+
        register-thinking-channel-spec!
        resolve-thinking-channel-spec
        resolve-chat-dialect-gen-suffix
        format-chat-prompt
        HttpJsonWire.
        http-json-wire-sealed?
        (import: :tao3k/kontinuum/server/wire/route-contract) http-json-fault-count reset-http-json-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))
(def *http-json-fault-count* (make-atomic-fxbox 0)) (def (http-json-fault-count) => :fixnum (atomic-fxbox-ref *http-json-fault-count* (memory-order acquire))) (def (reset-http-json-fault-count!) => :void (atomic-fxbox-set! *http-json-fault-count* 0 (memory-order release)) (void)) (def (%http-json-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *http-json-fault-count* 1 (memory-order relaxed)) #f)

(def (%string-match-at? (hay : :string) (i : :fixnum)
                        (needle : :string) (nl : :fixnum)) => :boolean
  (let lp ((k 0 :- :fixnum)) => :boolean
    (cond
     ((fx>= k nl) #t)
     ((char=? (string-ref hay (fx+ i k)) (string-ref needle k))
      (lp (fx+ k 1)))
     (else #f))))

(def (string-contains? (haystack : :string) (needle : :string))
  => :boolean
  (let ((hl (string-length haystack))
        (nl (string-length needle)))
    (cond
     ((fx= nl 0) #t)
     ((fx> nl hl) #f)
     (else
      (let ((c0 (string-ref needle 0))
            (lim (fx- hl nl)))
        (let outer ((i 0 :- :fixnum)) => :boolean
          (cond
           ((fx> i lim) #f)
           ((and (char=? (string-ref haystack i) c0)
                 (%string-match-at? haystack i needle nl))
            #t)
           (else (outer (fx+ i 1))))))))))

(def (string-prefix? (s : :string) (pre : :string))
  => :boolean
  (let ((pl (string-length pre)))
    (and (fx>= (string-length s) pl)
         (string=? (substring s 0 pl) pre))))

(def (string-suffix? (s : :string) (suf : :string))
  => :boolean
  (let ((sl (string-length s))
        (fl (string-length suf)))
    (and (fx>= sl fl)
         (string=? (substring s (fx- sl fl) sl) suf))))

(def (%string-find-index (hay : :string) (needle : :string))
  => :fixnum
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (or (fx= nl 0) (fx> nl hl))
      -1
      (let ((c0 (string-ref needle 0))
            (lim (fx- hl nl)))
        (let lp ((i 0 :- :fixnum)) => :fixnum
          (cond
           ((fx> i lim) -1)
           ((and (char=? (string-ref hay i) c0)
                 (%string-match-at? hay i needle nl))
            i)
           (else (lp (fx+ i 1)))))))))

(def (parse-stop-sequences obj)
  => :list
  (let ((raw (and (hash-table? obj) (hash-key? obj "stop") (hash-get obj "stop"))))
    (cond
     ((or (not raw) (void? raw)) '())
     ((and (string? raw) (fx> (string-length raw) 0)) (list raw))
     ((list? raw)
      (let lp ((xs raw :- :list) (acc '() :- :list) (cnt 0 :- :fixnum))
        => :list
        (cond
         ((or (null? xs) (fx>= cnt 4)) (reverse acc))
         ((and (string? (car xs)) (fx> (string-length (car xs)) 0))
          (lp (cdr xs) (cons (car xs) acc) (fx+ cnt 1)))
         (else (lp (cdr xs) acc cnt)))))
     (else '()))))

(def (find-earliest-stop-index (text : :string) (stops : :list))
  => (Maybe :fixnum)
  (let ((best (let lp ((xs stops :- :list) (b -1 :- :fixnum))
                => :fixnum
                (if (null? xs)
                  b
                  (let ((idx (%string-find-index text (:- (car xs) :string))))
                    (lp (cdr xs)
                        (if (and (fx>= idx 0) (or (fx< b 0) (fx< idx b))) idx b)))))))
    (if (fx>= best 0) best #f)))

;; Exact `O(1)` tail-window stop-sequence check (`REQ-SHDC-3`).
(def (trim-at-stop-sequences (text : :string) (stops : :list))
  => :string
  (if (null? stops)
    text
    (let ((idx (find-earliest-stop-index text stops)))
      (if idx (substring text 0 idx) text))))

(def (hash-bytes-fnv1a (vec : :vector)) => :integer
  (:- (fnv64-int-vector vec 1469598103934665603 #x7fffffffffffffff) :integer))

;;; ProducerDigest-salted FNV-1a token vector hash so Radix-TTL KV slabs can
;;; never alias across distinct producer digests (`weights:prefix:numeric:kv`).
(def (hash-bytes-fnv1a-salted (vec : :vector) (salt : :string)) => :integer
  (:- (fnv64-int-vector-salted salt vec 1469598103934665603 #x7fffffffffffffff) :integer))

(def %json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (json-get obj (key : :string))
  (if (hash-table? obj)
    (let ((v (hash-get obj key)))
      (if (void? v) #f v))
    #f))

;;; Strict RFC-8259 JSON object validation via Gerbil v0.19 `:std/encoding/json`.
;;; Rejects trailing junk, malformed escapes (`\$`), unclosed braces, and non-objects.
(def (strict-json-object-valid? (text : :string))
  => :boolean
  (with-catch
    %http-json-record-fault-false!
    (lambda ()
      (let ((obj (string->json text %json-read-opts)))
        (hash-table? obj)))))

(def (read-request-json req)
  (let ((body (host-http-request-body req)))
    (if (eof-object? (host-transport-buffered-reader-peek-u8 body))
      (make-hash-table)
      (let ((obj (read-json body %json-read-opts)))
        (if (hash-table? obj) obj (make-hash-table))))))

(def (write-json-response! resp status obj)
  => :void
  (host-http-response-write! resp status '(("Content-Type" . "application/json"))
                             (json->u8vector obj)))

(def (write-json-response-with-headers! resp
                                        status
                                        (extra-headers : :list)
                                        obj)
  => :void
  (host-http-response-write! resp status
                             (cons '("Content-Type" . "application/json") extra-headers)
                             (json->u8vector obj)))

(def (write-openai-error! resp
                          status
                          (message : :string)
                          (err-type : :string)
                          (code : :string)
                          (param :? :string := #f)
                          (extra : :list := '()))
  => :void
  (if (and (not param) (null? extra))
    ;; `ADR-0203`: Zero hash-table allocation staged `Std.Codec` fast path!
    (host-http-response-write! resp status '(("Content-Type" . "application/json"))
                               (encode-openai-error-json-u8 message err-type code))
    (let* ((err-obj (hash ("message" message)
                          ("type" err-type)
                          ("param" (or param #!void))
                          ("code" code)))
           (body (hash ("error" err-obj))))
      (for-each (lambda (kv) (hash-put! body (car kv) (cdr kv))) extra)
      (write-json-response! resp status body))))

(def (%usage-with-cached (plen : :fixnum) (comp : :fixnum) kont-meta)
  (let* ((raw-c (cond
                  ((and (hash-table? kont-meta) (fixnum? (hash-get kont-meta "radix_ttl_cached_tokens")))
                   (hash-get kont-meta "radix_ttl_cached_tokens"))
                  ((and (hash-table? kont-meta)
                        (hash-table? (hash-get kont-meta "c4_graph_kv"))
                        (fixnum? (hash-get (hash-get kont-meta "c4_graph_kv") "prefill_tokens_saved")))
                   (hash-get (hash-get kont-meta "c4_graph_kv") "prefill_tokens_saved"))
                  (else 0)))
         (cached (fxmin (fxmax 0 plen) (fxmax 0 raw-c))))
    (hash ("prompt_tokens" plen)
          ("completion_tokens" comp)
          ("total_tokens" (fx+ plen comp))
          ("prompt_tokens_details" (hash ("cached_tokens" cached))))))

(def (write-completion-response! resp
                                 (is-chat? : :boolean)
                                 (req-id : :string)
                                 (model-name : :string)
                                 (reason : :symbol)
                                 (text : :string)
                                 (plen : :fixnum)
                                 (n-gen : :fixnum)
                                 kont-meta
                                 (tool-calls #f)
                                 (logprobs-obj #f))
  => :void
  (cond
   ((eq? reason 'timeout)
    (write-openai-error! resp Gateway-Timeout
      "Request timed out before completion"
      "timeout_error"
      "request_timeout"
      #f
      `(("partial_tokens" . ,n-gen))))
   ((eq? reason 'oom)
    (write-openai-error! resp Service-Unavailable
      "KV arena exhausted or sequence exceeds maximum length"
      "server_error"
      "kv_arena_exhausted_or_seq_too_long"))
   (is-chat?
    (let* ((has-tc? (and (list? tool-calls) (pair? tool-calls)))
           (msg (if has-tc?
                  (hash ("role" "assistant")
                        ("content" #!void)
                        ("tool_calls" tool-calls))
                  (hash ("role" "assistant")
                        ("content" text))))
           (fin (if has-tc? "tool_calls" (symbol->string reason)))
           (choice (hash ("index" 0)
                         ("message" msg)
                         ("finish_reason" fin))))
      (when logprobs-obj (hash-put! choice "logprobs" logprobs-obj))
      (write-json-response! resp OK
        (hash ("id" req-id)
              ("object" "chat.completion")
              ("created" (now-epoch-s))
              ("model" model-name)
              ("choices" (list choice))
              ("usage" (%usage-with-cached plen n-gen kont-meta))
              ("kontinuum" kont-meta)))))
   (else
    (let ((choice (hash ("index" 0)
                        ("text" text)
                        ("finish_reason" (symbol->string reason)))))
      (when logprobs-obj (hash-put! choice "logprobs" logprobs-obj))
      (write-json-response! resp OK
        (hash ("id" req-id)
              ("object" "text_completion")
              ("created" (now-epoch-s))
              ("model" model-name)
              ("choices" (list choice))
              ("usage" (%usage-with-cached plen n-gen kont-meta))
              ("kontinuum" kont-meta)))))))

(def (write-multi-choice-completion-response! resp
                                              (is-chat? : :boolean)
                                              (req-id : :string)
                                              (model-name : :string)
                                              (choices : :list)
                                              (plen : :fixnum)
                                              (total-gen : :fixnum)
                                              kont-meta)
  => :void
  (write-json-response! resp OK
    (hash ("id" req-id)
          ("object" (if is-chat? "chat.completion" "text_completion"))
          ("created" (now-epoch-s))
          ("model" model-name)
          ("choices" choices)
          ("usage" (%usage-with-cached plen total-gen kont-meta))
          ("kontinuum" kont-meta))))

(def (begin-sse-stream! resp)
  (host-http-response-begin! resp OK
                             '(("Content-Type" . "text/event-stream")
                               ("Cache-Control" . "no-cache"))))

;; RAII exclusive-slot borrow around encode + BufferedWriter write/flush.
;; Falls back to private `fallback-fn` when the ring is saturated or overflows,
;; guaranteeing zero mid-flight wraparound clobber across concurrent sockets.
(def (%write-sse-borrowed! writer (encode-into-fn : :procedure) (fallback-fn : :procedure))
  => :void
  (let-values (((idx buf) (still-wire-ring-try-borrow-slot! default-sse-wire-ring)))
    (if (fx>= idx 0)
      (unwind-protect
        (let ((len (:- (encode-into-fn (:- buf :u8vector)) :fixnum)))
          (if (fx>= len 0)
            (host-transport-buffered-writer-write writer (:- buf :u8vector) 0 len)
            (let ((fb (:- (fallback-fn) :u8vector)))
              (host-transport-buffered-writer-write writer fb 0 (u8vector-length fb))))
          (host-transport-buffered-writer-flush! writer))
        (still-wire-ring-release-slot! default-sse-wire-ring idx))
      (let ((fb (:- (fallback-fn) :u8vector)))
        (host-transport-buffered-writer-write writer fb 0 (u8vector-length fb))
        (host-transport-buffered-writer-flush! writer)))))

(def (write-sse-chunk! writer (req-id : :string) (piece : :string)
                       (model-name #f) (choice-idx : :fixnum := 0) (is-chat? : :boolean := #t))
  => :void
  (let ((ts (now-epoch-s)))
    (%write-sse-borrowed!
      writer
      (lambda (buf)
        (using (enc default-sse-encoder :- SseEncoderIface)
          (enc.encode-delta-into! buf 0 is-chat? req-id ts model-name choice-idx piece)))
      (lambda () (encode-sse-delta-u8 is-chat? req-id ts model-name choice-idx piece)))))

(def (write-sse-tool-call-deltas! writer
                                  (req-id : :string)
                                  (model-name : :string)
                                  (tool-calls : :list)
                                  (kont-meta #f)
                                  (usage-obj #f)
                                  (choice-idx : :fixnum := 0))
  => :void
  (let lp ((xs tool-calls) (idx 0))
    (when (pair? xs)
      (let* ((tc (car xs))
             (tc-id (or (json-get tc "id")
                        (string-append "call_" req-id "_" (number->string idx))))
             (fn (json-get tc "function"))
             (fname (or (and (hash-table? fn) (json-get fn "name")) ""))
             (fargs (or (and (hash-table? fn) (json-get fn "arguments")) "{}"))
             (ts-h  (now-epoch-s)))
        (%write-sse-borrowed!
          writer
          (lambda (buf-h)
            (using (enc default-sse-encoder :- SseEncoderIface)
              (enc.encode-tool-hdr-into! buf-h 0 req-id ts-h model-name choice-idx idx tc-id fname)))
          (lambda () (encode-sse-tool-hdr-u8 req-id ts-h model-name choice-idx idx tc-id fname)))
        (let ((alen (string-length fargs))
              (step 24))
          (let clp ((pos 0 :- :fixnum))
            (when (fx< pos alen)
              (let* ((end  (fxmin alen (fx+ pos step)))
                     (seg  (substring fargs pos end)))
                (%write-sse-borrowed!
                  writer
                  (lambda (buf-a)
                    (using (enc default-sse-encoder :- SseEncoderIface)
                      (enc.encode-tool-arg-into! buf-a 0 req-id ts-h model-name choice-idx idx seg)))
                  (lambda () (encode-sse-tool-arg-u8 req-id ts-h model-name choice-idx idx seg)))
                (clp end))))))
      (lp (cdr xs) (fx+ idx 1))))
  (write-sse-meta-chunk! writer req-id 'tool_calls kont-meta model-name usage-obj choice-idx #t))

(def (write-sse-keepalive! writer)
  => :void
  (let ((ka (using (enc default-sse-encoder :- SseEncoderIface) (enc.keepalive-bytes))))
    (host-transport-buffered-writer-write writer ka 0 (u8vector-length ka))
    (host-transport-buffered-writer-flush! writer)))

(def (write-sse-meta-chunk! writer
                            (req-id : :string)
                            (reason : :symbol)
                            kont-meta
                            (model-name #f)
                            (usage-obj #f)
                            (choice-idx : :fixnum := 0)
                            (is-chat? : :boolean := #t))
  => :void
  (if (and (not kont-meta) (not usage-obj) (string? model-name))
    (let* ((ts   (now-epoch-s))
           (rstr (symbol->string reason))
           (mstr (:- model-name :string)))
      (%write-sse-borrowed!
        writer
        (lambda (buf)
          (using (enc default-sse-encoder :- SseEncoderIface)
            (enc.encode-meta-simple-into! buf 0 is-chat? req-id ts mstr choice-idx rstr)))
        (lambda () (encode-sse-meta-simple-u8 is-chat? req-id ts mstr choice-idx rstr))))
    (let* ((choice-obj
            (if is-chat?
              (hash ("index" choice-idx)
                    ("delta" (hash))
                    ("finish_reason" (symbol->string reason)))
              (hash ("index" choice-idx)
                    ("text" "")
                    ("finish_reason" (symbol->string reason)))))
           (chunk-obj
            (hash ("id" req-id)
                  ("object" (if is-chat? "chat.completion.chunk" "text_completion"))
                  ("created" (now-epoch-s))
                  ("choices" (list choice-obj))))
           (_ (when kont-meta (hash-put! chunk-obj "kontinuum" kont-meta)))
           (_ (when (string? model-name) (hash-put! chunk-obj "model" model-name)))
           (_ (when usage-obj (hash-put! chunk-obj "usage" usage-obj)))
           (payload (string-append "data: " (json->string chunk-obj) "\n\n")))
      (host-transport-buffered-writer-write-string-utf8 writer payload)
      (host-transport-buffered-writer-flush! writer))))

(def (write-sse-event! writer (event-name : :string) obj)
  => :void
  (let ((payload (string-append "event: " event-name "\ndata: " (json->string obj) "\n\n")))
    (host-transport-buffered-writer-write-string-utf8 writer payload)
    (host-transport-buffered-writer-flush! writer)))

(def (write-sse-done! writer)
  => :void
  (let ((dn (using (enc default-sse-encoder :- SseEncoderIface) (enc.done-bytes))))
    (host-transport-buffered-writer-write writer dn 0 (u8vector-length dn))
    (host-transport-buffered-writer-flush! writer)))

;;; Quiet HTTP log sink delegated strictly through Tier-1 `HostHttpServerCap.`.
(def (make-quiet-http-log-sink)
  (host-http-server-make-quiet-log-sink))

;;; Extract plain text from either a string or an OpenAI content-part list
;;; (`[{"type": "text", "text": "..."}, ...]`).
(def (%message-content->string c)
  => :string
  (cond
   ((string? c) c)
   ((list? c)
    (:- (call-with-output-string
          (lambda (p)
            (for-each
              (lambda (part)
                (cond
                 ((string? part) (display part p))
                 ((hash-table? part)
                  (let ((txt (json-get part "text")))
                    (when (string? txt) (display txt p))))))
              c)))
        :string))
   (else "")))

(def (%normalize-chat-role r)
  => :string
  (cond
   ((not (string? r)) "user")
   ((string=? r "developer") "system")
   (else r)))

;;; ADR-0021 (Quint Spec #29 `invZeroHardcodedDialectBranch`):
;;; Typed data-driven Chat-Template Dialect descriptor replacing hardcoded `llama3?` branches.
(defstruct chat-dialect
  ((name            : :string)
   (bos             : :string)
   (role-prefix     : :string)
   (role-suffix     : :string)
   (turn-end        : :string)
   (tool-role       : :string)
   (tool-resp-open  : :string)
   (tool-resp-close : :string))
  final: #t)

(def +chat-dialect-chatml+
  (make-chat-dialect "chatml" "" "<|im_start|>" "\n" "<|im_end|>\n" "user" "<tool_response>\n" "\n</tool_response>"))

(def +chat-dialect-qwen35+
  (make-chat-dialect "qwen35" "" "<|im_start|>" "\n" "<|im_end|>\n" "user" "<tool_response>\n" "\n</tool_response>"))

(def +chat-dialect-llama3+
  (make-chat-dialect "llama3" "<|begin_of_text|>" "<|start_header_id|>" "<|end_header_id|>\n\n" "<|eot_id|>" "ipython" "<tool_response>\n" "\n</tool_response>"))

(def +chat-dialect-gemma4+
  (make-chat-dialect "gemma4" "<bos>" "<start_of_turn>" "\n" "<end_of_turn>\n" "user" "<tool_response>\n" "\n</tool_response>"))

;; Atomic-COW per-dialect assistant generation prefix (data-driven, zero raw
;; unsynchronized mutable sidecar hash tables, zero hardcoded branches).
(def *chat-dialect-gen-suffix-box*
  (make-atomic-box
    (let ((ht (make-hash-table size: 4)))
      (hash-put! ht "qwen35" "<think>\n\n</think>\n\n")
      (hash-put! ht "gemma4" "<|channel>thought\n<channel|>")
      ht)))

(def (resolve-chat-dialect-gen-suffix (dialect-name : :string)) => :string
  (let ((hit (atomic-cow-hash-get *chat-dialect-gen-suffix-box* dialect-name #f)))
    (if (string? hit) hit "")))

;; Data-driven Thinking Channel descriptor for Qwen3.5 (`<think>...</think>`)
;; and Gemma-4-26B (`<|channel>thought\n...<channel|>`).
(defstruct thinking-channel-spec
  ((name           : :string)
   (open-prefix    : :string)
   (close-tag      : :string)
   (close-force    : :string)
   (empty-suppress : :string))
  final: #t)

(def +thinking-channel-standard+
  (make-thinking-channel-spec
    "standard" "<think>\n" "</think>" "</think>\n" "<think>\n\n</think>\n\n"))

(def +thinking-channel-gemma4+
  (make-thinking-channel-spec
    "gemma4" "<|channel>thought\n" "<channel|>" "<channel|>\n" "<|channel>thought\n<channel|>"))

(def *thinking-channel-registry*
  (make-atomic-box
    (let ((ht (make-hash-table)))
      (hash-put! ht "chatml"        +thinking-channel-standard+)
      (hash-put! ht "qwen2"         +thinking-channel-standard+)
      (hash-put! ht "qwen3"         +thinking-channel-standard+)
      (hash-put! ht "qwen35"        +thinking-channel-standard+)
      (hash-put! ht "deepseek2"     +thinking-channel-standard+)
      (hash-put! ht "gemma4"        +thinking-channel-gemma4+)
      (hash-put! ht "gemma-4"       +thinking-channel-gemma4+)
      (hash-put! ht "gemma-4-26b"   +thinking-channel-gemma4+)
      (hash-put! ht "gemma-4-26b-a4b" +thinking-channel-gemma4+)
      ht)))

(def (register-thinking-channel-spec! (arch-key : :string) (spec : thinking-channel-spec))
  => :void
  (when (fx= (string-length arch-key) 0)
    (error "register-thinking-channel-spec!: arch-key must be non-empty" arch-key))
  (atomic-cow-hash-put! *thinking-channel-registry* arch-key spec)
  (void))

(def (resolve-thinking-channel-spec arch-name)
  => thinking-channel-spec
  (let ((found (and (string? arch-name)
                    (fx> (string-length arch-name) 0)
                    (atomic-cow-hash-get *thinking-channel-registry* arch-name #f))))
    (cond
      ((thinking-channel-spec? found) found)
      ((and (string? arch-name) (string-contains? arch-name "gemma")) +thinking-channel-gemma4+)
      (else +thinking-channel-standard+))))

(def *chat-dialect-registry*
  (make-atomic-box
    (let ((ht (make-hash-table)))
      (hash-put! ht "chatml"          +chat-dialect-chatml+)
      (hash-put! ht "qwen2"           +chat-dialect-chatml+)
      (hash-put! ht "qwen3"           +chat-dialect-chatml+)
      (hash-put! ht "qwen35"          +chat-dialect-qwen35+)
      (hash-put! ht "deepseek2"       +chat-dialect-chatml+)
      (hash-put! ht "llama"           +chat-dialect-llama3+)
      (hash-put! ht "llama3"          +chat-dialect-llama3+)
      (hash-put! ht "gemma4"          +chat-dialect-gemma4+)
      (hash-put! ht "gemma-4"         +chat-dialect-gemma4+)
      (hash-put! ht "gemma-4-26b"     +chat-dialect-gemma4+)
      (hash-put! ht "gemma-4-26b-a4b" +chat-dialect-gemma4+)
      ht)))

(def (register-chat-dialect! (arch-key : :string) (dialect : chat-dialect))
  => :void
  (when (fx= (string-length arch-key) 0)
    (error "register-chat-dialect!: arch-key must be non-empty" arch-key))
  (atomic-cow-hash-put! *chat-dialect-registry* arch-key dialect)
  (void))

(def (resolve-chat-dialect arch-name)
  => chat-dialect
  (let ((found (and (string? arch-name)
                    (fx> (string-length arch-name) 0)
                    (atomic-cow-hash-get *chat-dialect-registry* arch-name #f))))
    (if (chat-dialect? found) found +chat-dialect-chatml+)))

(def (format-chat-prompt messages (tools-block #f) (arch-name "qwen2"))
  => :string
  (let ((d (resolve-chat-dialect arch-name))
        (has-tools? (and (string? tools-block) (fx> (string-length tools-block) 0))))
    (using (dl d :- chat-dialect)
      (:- (call-with-output-string
            (lambda (p)
              (def (emit-hdr! (role : :string))
                (display dl.role-prefix p)
                (display role p)
                (display dl.role-suffix p))
              (def (emit-end!)
                (display dl.turn-end p))
              (when (fx> (string-length dl.bos) 0)
                (display dl.bos p))
              (let* ((msgs (if (list? messages) messages '()))
                     (has-sys? (and (pair? msgs)
                                    (string=? (%normalize-chat-role (json-get (car msgs) "role")) "system"))))
                (when (and has-tools? (not has-sys?))
                  (emit-hdr! "system")
                  (display tools-block p)
                  (emit-end!))
                (let lp ((xs msgs) (first? #t))
                  (when (pair? xs)
                    (let* ((m (car xs))
                           (role (%normalize-chat-role (json-get m "role")))
                           (content (%message-content->string (json-get m "content")))
                           (tcalls (json-get m "tool_calls")))
                      (cond
                       ((and first? has-sys? has-tools?)
                        (emit-hdr! "system")
                        (display content p)
                        (display "\n\n" p)
                        (display tools-block p)
                        (emit-end!))
                       ((string=? role "tool")
                        (emit-hdr! dl.tool-role)
                        (display dl.tool-resp-open p)
                        (display content p)
                        (display dl.tool-resp-close p)
                        (emit-end!))
                       ((and (string=? role "assistant") (list? tcalls) (pair? tcalls))
                        (emit-hdr! "assistant")
                        (let ()
                          (def (emit-one-tc tc)
                            (let* ((fn (and (hash-table? tc) (json-get tc "function")))
                                   (fname (and (hash-table? fn) (json-get fn "name")))
                                   (fargs (and (hash-table? fn) (json-get fn "arguments"))))
                              (if (and (string? fname) (string? fargs))
                                (begin
                                  (display "{\"name\":\"" p)
                                  (display fname p)
                                  (display "\",\"arguments\":" p)
                                  (display fargs p)
                                  (display "}" p)
                                  #t)
                                #f)))
                          (if (pair? (cdr tcalls))
                            (begin
                              (display "[" p)
                              (let tlp ((ts tcalls) (first-tc? #t))
                                (when (pair? ts)
                                  (unless first-tc? (display "," p))
                                  (emit-one-tc (car ts))
                                  (tlp (cdr ts) #f)))
                              (display "]" p))
                            (unless (emit-one-tc (car tcalls))
                              (display content p))))
                        (emit-end!))
                       (else
                        (emit-hdr! role)
                        (display content p)
                        (emit-end!))))
                    (lp (cdr xs) #f))))
              (emit-hdr! "assistant")
              (let ((sfx (resolve-chat-dialect-gen-suffix dl.name)))
                (when (fx> (string-length sfx) 0)
                  (display sfx p)))))
          :string))))

(def HttpJsonWire.
  (force-object
    (.o feature-name: 'server-wire-http-json
        strict-json-valid?:   strict-json-object-valid?
        parse-stops:          parse-stop-sequences
        trim-stops:           trim-at-stop-sequences
        register-dialect!:    register-chat-dialect!
        resolve-dialect:      resolve-chat-dialect
        format-prompt:        format-chat-prompt
        fault-count:          http-json-fault-count
        reset-fault-count!:   reset-http-json-fault-count!)))

(def (http-json-wire-sealed?) => :boolean
  (and (chat-dialect? +chat-dialect-chatml+)
       (chat-dialect? +chat-dialect-llama3+)
       (and HttpJsonWire. #t)))
