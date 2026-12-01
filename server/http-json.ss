;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Gerbil v0.19 HTTP/1.1 + RFC-8259 JSON + OpenAI Chat/SSE Helpers
;;; built directly on `:std/net/http/server`, `:std/encoding/json`, `:std/io`,
;;; `:std/log`, and Gerbil v0.19 compiler-integrated type/contract annotations
;;; (ADR-0005).

(import :std/interface
        :std/io
        :std/log
        :std/encoding/json
        :std/net/http/server
        :tao3k/kontinuum/csrc/ffi)

(export now-s
        now-ms
        now-epoch-s
        encode-to-vector
        decode-token-list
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
        begin-sse-stream!
        write-sse-chunk!
        write-sse-tool-call-deltas!
        write-sse-keepalive!
        write-sse-meta-chunk!
        write-sse-event!
        write-sse-done!
        make-quiet-http-log-sink
        format-chat-prompt
        canonical-client-route?
        admitted-server-route?
        assert-admitted-server-route!
        validate-canonical-generate-request)

(def (now-s)
  => :flonum
  (:- (##current-time-point) :flonum))

(def (now-ms)
  => :integer
  (:- (inexact->exact (floor (* (now-s) 1000.0))) :integer))

(def (now-epoch-s)
  => :integer
  (:- (inexact->exact (floor (now-s))) :integer))

(def (encode-to-vector (tok : :foreign) (text : :string))
  => :vector
  (:- (c-kont-tok-encode-vector tok text) :vector))

(def (decode-token-list (tok : :foreign) (ids : :list))
  => :string
  (:- (apply string-append (map (lambda ((id :- :fixnum)) (c-kont-tok-decode-piece tok id)) ids)) :string))

(def (string-contains? (haystack : :string) (needle : :string))
  => :boolean
  (let ((hl (string-length haystack))
        (nl (string-length needle)))
    (if (fx> nl hl) #f
      (let outer ((i 0 :- :fixnum))
        => :boolean
        (cond
         ((fx> (fx+ i nl) hl) #f)
         ((string=? (substring haystack i (fx+ i nl)) needle) #t)
         (else (outer (fx+ i 1))))))))

(def (string-prefix? (s : :string) (pre : :string))
  => :boolean
  (and (fx>= (string-length s) (string-length pre))
       (string=? (substring s 0 (string-length pre)) pre)))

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
      (let lp ((i 0 :- :fixnum))
        => :fixnum
        (cond
         ((fx> (fx+ i nl) hl) -1)
         ((string=? (substring hay i (fx+ i nl)) needle) i)
         (else (lp (fx+ i 1))))))))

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

(def (trim-at-stop-sequences (text : :string) (stops : :list))
  => :string
  (if (null? stops)
    text
    (let ((idx (find-earliest-stop-index text stops)))
      (if idx (substring text 0 idx) text))))

(def (hash-bytes-fnv1a (vec : :vector))
  => :integer
  (let ((n (vector-length vec)))
    (let loop ((i 0 :- :fixnum) (h 1469598103934665603 :- :integer))
      => :integer
      (if (fx< i n)
        (loop (fx+ i 1)
              (bitwise-and (* (bitwise-xor h (vector-ref vec i)) 1099511628211)
                           #x7fffffffffffffff))
        h))))

;;; ProducerDigest-salted FNV-1a token vector hash so Radix-TTL KV slabs can
;;; never alias across distinct producer digests (`weights:prefix:numeric:kv`).
(def (hash-bytes-fnv1a-salted (vec : :vector) (salt : :string))
  => :integer
  (let* ((sn (string-length salt))
         (seed (let slp ((i 0 :- :fixnum) (h 1469598103934665603 :- :integer))
                 => :integer
                 (if (fx< i sn)
                   (slp (fx+ i 1)
                        (bitwise-and (* (bitwise-xor h (char->integer (string-ref salt i))) 1099511628211)
                                     #x7fffffffffffffff))
                   (bitwise-and (* (bitwise-xor h 124) 1099511628211)
                                #x7fffffffffffffff))))
         (n (vector-length vec)))
    (let loop ((i 0 :- :fixnum) (h seed :- :integer))
      => :integer
      (if (fx< i n)
        (loop (fx+ i 1)
              (bitwise-and (* (bitwise-xor h (vector-ref vec i)) 1099511628211)
                           #x7fffffffffffffff))
        h))))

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
    (lambda (_e) #f)
    (lambda ()
      (let ((obj (string->json text %json-read-opts)))
        (hash-table? obj)))))

(def (read-request-json (req : Request))
  (let ((body (Request-body req)))
    (if (eof-object? (BufferedReader-peek-u8 body))
      (make-hash-table)
      (let ((obj (read-json body %json-read-opts)))
        (if (hash-table? obj) obj (make-hash-table))))))

(def (write-json-response! (resp : ResponseHandler) (status : Status) obj)
  => :void
  (ResponseHandler-write! resp status '(("Content-Type" . "application/json"))
                          (json->u8vector obj)))

(def (write-json-response-with-headers! (resp : ResponseHandler)
                                        (status : Status)
                                        (extra-headers : :list)
                                        obj)
  => :void
  (ResponseHandler-write! resp status
                          (cons '("Content-Type" . "application/json") extra-headers)
                          (json->u8vector obj)))

(def (write-openai-error! (resp : ResponseHandler)
                          (status : Status)
                          (message : :string)
                          (err-type : :string)
                          (code : :string)
                          (param :? :string := #f)
                          (extra : :list := '()))
  => :void
  (let* ((err-obj (hash ("message" message)
                        ("type" err-type)
                        ("param" (or param #!void))
                        ("code" code)))
         (body (hash ("error" err-obj))))
    (for-each (lambda (kv) (hash-put! body (car kv) (cdr kv))) extra)
    (write-json-response! resp status body)))

(def (write-completion-response! (resp : ResponseHandler)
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
              ("usage" (hash ("prompt_tokens" plen)
                             ("completion_tokens" n-gen)
                             ("total_tokens" (fx+ plen n-gen))))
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
              ("usage" (hash ("prompt_tokens" plen)
                             ("completion_tokens" n-gen)
                             ("total_tokens" (fx+ plen n-gen))))
              ("kontinuum" kont-meta)))))))

(def (begin-sse-stream! (resp : ResponseHandler))
  => BufferedWriter
  (ResponseHandler-begin! resp OK
                          '(("Content-Type" . "text/event-stream")
                            ("Cache-Control" . "no-cache"))))

(def (write-sse-chunk! (writer : BufferedWriter) (req-id : :string) (piece : :string)
                       (model-name #f))
  => :void
  (let* ((chunk-obj
          (hash ("id" req-id)
                ("object" "chat.completion.chunk")
                ("created" (now-epoch-s))
                ("choices"
                 (list (hash ("index" 0)
                             ("delta" (hash ("content" piece)))
                             ("finish_reason" #!void))))))
         (_ (when (string? model-name) (hash-put! chunk-obj "model" model-name)))
         (payload (string-append "data: " (json->string chunk-obj) "\n\n")))
    (BufferedWriter-write-string-utf8 writer payload)
    (BufferedWriter-flush writer)))

(def (write-sse-tool-call-deltas! (writer : BufferedWriter)
                                  (req-id : :string)
                                  (model-name : :string)
                                  (tool-calls : :list)
                                  (kont-meta #f)
                                  (usage-obj #f))
  => :void
  (def (%emit-chunk! delta fin meta?)
    (let ((chunk-obj
           (hash ("id" req-id)
                 ("object" "chat.completion.chunk")
                 ("created" (now-epoch-s))
                 ("model" model-name)
                 ("choices"
                  (list (hash ("index" 0)
                              ("delta" delta)
                              ("finish_reason" fin)))))))
      (when (and meta? kont-meta)
        (hash-put! chunk-obj "kontinuum" kont-meta))
      (when (and meta? usage-obj)
        (hash-put! chunk-obj "usage" usage-obj))
      (BufferedWriter-write-string-utf8
        writer (string-append "data: " (json->string chunk-obj) "\n\n"))
      (BufferedWriter-flush writer)))
  (let lp ((xs tool-calls) (idx 0))
    (when (pair? xs)
      (let* ((tc (car xs))
             (tc-id (or (json-get tc "id")
                        (string-append "call_" req-id "_" (number->string idx))))
             (fn (json-get tc "function"))
             (fname (or (and (hash-table? fn) (json-get fn "name")) ""))
             (fargs (or (and (hash-table? fn) (json-get fn "arguments")) "{}"))
             (tc-hdr (hash ("index" idx)
                           ("id" tc-id)
                           ("type" "function")
                           ("function" (hash ("name" fname)
                                             ("arguments" "")))))
             (hdr-delta (if (fx= idx 0)
                          (hash ("role" "assistant")
                                ("content" #!void)
                                ("tool_calls" (list tc-hdr)))
                          (hash ("tool_calls" (list tc-hdr))))))
        (%emit-chunk! hdr-delta #!void #f)
        (let ((alen (string-length fargs))
              (step 24))
          (let clp ((pos 0))
            (when (fx< pos alen)
              (let* ((end (fxmin alen (fx+ pos step)))
                     (seg (substring fargs pos end))
                     (arg-delta (hash ("tool_calls"
                                       (list (hash ("index" idx)
                                                   ("function" (hash ("arguments" seg)))))))))
                (%emit-chunk! arg-delta #!void #f)
                (clp end))))))
      (lp (cdr xs) (fx+ idx 1))))
  (%emit-chunk! (hash) "tool_calls" #t))

(def (write-sse-keepalive! (writer : BufferedWriter))
  => :void
  (BufferedWriter-write-string-utf8 writer ": keepalive\n\n")
  (BufferedWriter-flush writer))

(def (write-sse-meta-chunk! (writer : BufferedWriter)
                            (req-id : :string)
                            (reason : :symbol)
                            kont-meta
                            (model-name #f)
                            (usage-obj #f))
  => :void
  (let* ((chunk-obj
          (hash ("id" req-id)
                ("object" "chat.completion.chunk")
                ("created" (now-epoch-s))
                ("choices"
                 (list (hash ("index" 0)
                             ("delta" (hash))
                             ("finish_reason" (symbol->string reason)))))
                ("kontinuum" kont-meta)))
         (_ (when (string? model-name) (hash-put! chunk-obj "model" model-name)))
         (_ (when usage-obj (hash-put! chunk-obj "usage" usage-obj)))
         (payload (string-append "data: " (json->string chunk-obj) "\n\n")))
    (BufferedWriter-write-string-utf8 writer payload)
    (BufferedWriter-flush writer)))

(def (write-sse-event! (writer : BufferedWriter) (event-name : :string) obj)
  => :void
  (let ((payload (string-append "event: " event-name "\ndata: " (json->string obj) "\n\n")))
    (BufferedWriter-write-string-utf8 writer payload)
    (BufferedWriter-flush writer)))

(def (write-sse-done! (writer : BufferedWriter))
  => :void
  (BufferedWriter-write-string-utf8 writer "data: [DONE]\n\n")
  (BufferedWriter-flush writer))

;;; Lightweight LogSink for `:std/net/http/server` that suppresses per-request
;;; INFO chatter during benchmarks while retaining ERROR diagnostics on stderr.
(defstruct (quiet-http-sink BasicLogger) () final: #t)

(defmethod {log quiet-http-sink}
  (lambda (self record)
    (when (<= (Record-level record) ERROR)
      (displayln "[kontinuum-http ERROR] " (Record-msg record) (current-error-port))))
  interface: Logger)
(defmethod {start! quiet-http-sink} void interface: LogSink)
(defmethod {stop! quiet-http-sink} void interface: LogSink)
(@implement Logger quiet-http-sink)
(@implement LogSink quiet-http-sink)

(def (make-quiet-http-log-sink)
  => LogSink
  (LogSink (make-quiet-http-sink "/kontinuum/httpd" ERROR)))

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

(def (format-chat-prompt messages (tools-block #f) (arch-name "qwen2"))
  => :string
  (let ((llama3? (and (string? arch-name) (string=? arch-name "llama"))))
    (:- (call-with-output-string
          (lambda (p)
            (def (emit-hdr! role)
              (if llama3?
                (begin (display "<|start_header_id|>" p) (display role p) (display "<|end_header_id|>\n\n" p))
                (begin (display "<|im_start|>" p) (display role p) (display "\n" p))))
            (def (emit-end!)
              (display (if llama3? "<|eot_id|>" "<|im_end|>\n") p))
            (when llama3? (display "<|begin_of_text|>" p))
            (let* ((msgs (if (list? messages) messages '()))
                   (has-sys? (and (pair? msgs)
                                  (string=? (%normalize-chat-role (json-get (car msgs) "role")) "system"))))
              (when (and (string? tools-block) (fx> (string-length tools-block) 0) (not has-sys?))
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
                     ((and first? has-sys? (string? tools-block) (fx> (string-length tools-block) 0))
                      (emit-hdr! "system")
                      (display content p)
                      (display "\n\n" p)
                      (display tools-block p)
                      (emit-end!))
                     ((string=? role "tool")
                      (emit-hdr! (if llama3? "ipython" "user"))
                      (display "<tool_response>\n" p)
                      (display content p)
                      (display "\n</tool_response>" p)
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
            (emit-hdr! "assistant")))
        :string)))

;;; ── Sealed Canonical OpenAI Entrypoint Contract (Runtime Gate) ──────────
;;; Enforces that:
;;;   1. Canonical client execution routes are strictly `/v1/chat/completions`
;;;      and `/v1/completions` (`canonical-client-route?`).
;;;   2. The HTTP router surface is closed to `admitted-server-route?` (blocking
;;;      any ad-hoc `/v1/marlin/*`, `/v1/evolution/*`, or `/v1/engine/*` drift).
;;;   3. Optional structured extensions (`fact_updates`, `context_graph`,
;;;      `causal_context`) inside `/v1/chat/completions` and `/v1/completions`
;;;      are type-checked fail-closed before touching runtime state.

(def +canonical-client-routes+
  '("/v1/chat/completions" "/v1/completions"))

(def +admitted-server-routes+
  '("/health" "/v1/models" "/metrics"
    "/v1/chat/completions" "/v1/completions"))

(def (canonical-client-route? (path : :string))
  => :boolean
  (if (member path +canonical-client-routes+) #t #f))

(def (admitted-server-route? (path : :string))
  => :boolean
  (if (member path +admitted-server-routes+) #t #f))

(def (assert-admitted-server-route! (path : :string))
  => :string
  (unless (admitted-server-route? path)
    (error "HTTP route violates sealed Kontinuum canonical entrypoint contract" path))
  path)

(def (%opt-bool? obj (key : :string))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (boolean? (hash-get obj key))
    #t))

(def (%opt-exact-int? obj (key : :string))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (and (integer? v) (exact? v)))
    #t))

(def (%producer-digest-hash? pd)
  => :boolean
  (and (hash-table? pd)
       (%opt-exact-int? pd "weights_id")
       (%opt-exact-int? pd "prefix_layer")
       (%opt-exact-int? pd "numeric_mode")
       (%opt-exact-int? pd "kv_layout")))

(def (%opt-str? obj (key : :string))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (and (string? v) (fx> (string-length v) 0)))
    #t))

(def (%opt-str-list? obj (key : :string))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((xs (hash-get obj key)))
      (and (list? xs)
           (let lp ((rs xs))
             => :boolean
             (cond ((null? rs) #t)
                   ((and (string? (car rs)) (fx> (string-length (car rs)) 0)) (lp (cdr rs)))
                   (else #f)))))
    #t))

(def (%derivation-item? d)
  => :boolean
  (cond
   ((and (string? d) (fx> (string-length d) 0)) #t)
   ((hash-table? d)
    (let ((c (hash-get d "conclusion"))
          (ps (hash-get d "premises")))
      (and (string? c) (fx> (string-length c) 0)
           (list? ps)
           (let lp ((rs ps))
             => :boolean
             (cond ((null? rs) #t)
                   ((and (string? (car rs)) (fx> (string-length (car rs)) 0)) (lp (cdr rs)))
                   (else #f))))))
   (else #f)))

(def (%fact-update-item? it)
  => :boolean
  (and (hash-table? it)
       (let ((fid (or (json-get it "id") (json-get it "subject_key"))))
         (or (and (string? fid) (fx> (string-length fid) 0))
             (and (integer? fid) (exact? fid))))
       (%opt-bool? it "valid")
       (%opt-bool? it "retract")
       (%opt-exact-int? it "valid_time")
       (%opt-exact-int? it "knowledge_time")
       (%opt-str? it "valid_time_domain")
       (%opt-str? it "knowledge_time_domain")
       (%opt-str? it "modality")
       (%opt-str? it "supersedes")
       (%opt-str-list? it "derived_from")
       (if (hash-key? it "derivations")
         (let ((ds (hash-get it "derivations")))
           (and (list? ds)
                (let lp ((rs ds))
                  => :boolean
                  (cond ((null? rs) #t)
                        ((%derivation-item? (car rs)) (lp (cdr rs)))
                        (else #f)))))
         #t)))

(def (%context-graph-obj? g)
  => :boolean
  (if (and (hash-table? g)
           (let ((rid (json-get g "root_id")))
             (and (string? rid) (fx> (string-length rid) 0)))
           (if (hash-key? g "nodes") (list? (hash-get g "nodes")) #t)
           (if (hash-key? g "wire_format")
             (let ((wf (hash-get g "wire_format")))
               (and (string? wf)
                    (if (member wf '("compact-canonical" "sorted-json" "canonical-sexpr")) #t #f)))
             #t)
           (if (hash-key? g "producer_digest")
             (%producer-digest-hash? (hash-get g "producer_digest"))
             #t)
           (if (hash-key? g "mutated_ids")
             (let ((ms (hash-get g "mutated_ids")))
               (and (list? ms)
                    (let lp ((xs ms))
                      (cond ((null? xs) #t)
                            ((string? (car xs)) (lp (cdr xs)))
                            (else #f)))))
             #t))
    #t #f))

(def (%causal-context-obj? cc)
  => :boolean
  (if (and (hash-table? cc)
           (let ((qd (json-get cc "query_digest"))
                 (qc (json-get cc "query_cut"))
                 (dk (json-get cc "dep_keys")))
             (and (integer? qd) (exact? qd)
                  (hash-table? qc)
                  (integer? (json-get qc "valid_time")) (exact? (json-get qc "valid_time"))
                  (integer? (json-get qc "knowledge_time")) (exact? (json-get qc "knowledge_time"))
                  (%opt-str? qc "valid_time_domain")
                  (%opt-str? qc "knowledge_time_domain")
                  (%opt-str? qc "modality")
                  (if (hash-key? cc "dep_keys")
                    (and (list? dk)
                         (let lp ((xs dk))
                           (cond ((null? xs) #t)
                                 ((or (string? (car xs))
                                      (and (integer? (car xs)) (exact? (car xs))))
                                  (lp (cdr xs)))
                                 (else #f))))
                    #t)
                  (if (hash-key? cc "producer_digest")
                    (%producer-digest-hash? (hash-get cc "producer_digest"))
                    #t)
                  (%opt-bool? cc "policy_authorized")
                  (%opt-bool? cc "taint_clean")
                  (%opt-str? cc "origin_role")
                  (%opt-str? cc "origin_trust")
                  (%opt-bool? cc "quarantine")
                  (%opt-bool? cc "reject_quarantined")
                  (%opt-str? cc "proposer")
                  (%opt-str? cc "endorser")
                  (%opt-str? cc "endorsement_bound_cut")
                  (%opt-str? cc "endorsement_content_digest")
                  (%opt-str-list? cc "open_defeaters")
                  (%opt-bool? cc "llm_claimed_pass")
                  (%opt-bool? cc "self_claimed_success")
                  (if (hash-key? cc "endorsement")
                    (hash-table? (hash-get cc "endorsement"))
                    #t)
                  (if (hash-key? cc "calibration")
                    (hash-table? (hash-get cc "calibration"))
                    #t))))
    #t #f))

(def (%valid-stop-field? v)
  => :boolean
  (cond
   ((or (not v) (void? v)) #t)
   ((string? v) #t)
   ((list? v)
    (and (fx<= (length v) 4)
         (let lp ((xs v :- :list))
           => :boolean
           (or (null? xs) (and (string? (car xs)) (lp (cdr xs)))))))
   (else #f)))

(def (%valid-trust-role-name? s)
  => :boolean
  (and (string? s)
       (or (string=? s "untrusted-data")
           (string=? s "observed-fact")
           (string=? s "model-proposal")
           (string=? s "user-intent")
           (string=? s "system-policy"))))

(def (%opt-trust-role? obj (key : :string))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (%valid-trust-role-name? (hash-get obj key))
    #t))

(def (%restriction-envelope-obj? env)
  => :boolean
  (and (hash-table? env)
       (%opt-str? env "domain")
       (%opt-str-list? env "readers")
       (%opt-str-list? env "destinations")
       (%opt-str-list? env "capabilities")
       (%opt-str-list? env "obligations")
       (%opt-exact-int? env "lease_start")
       (%opt-exact-int? env "lease_end")
       (%opt-trust-role? env "trust_ceiling")))

(def (%governance-obj? g)
  => :boolean
  (and (hash-table? g)
       (%opt-str? g "domain")
       (%opt-str? g "principal")
       (%opt-str? g "restriction_digest")
       (%opt-trust-role? g "origin_role")
       (%opt-trust-role? g "requested_role")
       (%opt-str? g "content_digest")
       (%opt-str? g "live_cut")
       (%opt-str? g "proposer")
       (if (hash-key? g "restriction_envelope")
         (%restriction-envelope-obj? (hash-get g "restriction_envelope"))
         #t)
       (if (hash-key? g "endorsement")
         (let ((e (hash-get g "endorsement")))
           (and (hash-table? e)
                (%opt-str? e "proposer")
                (%opt-str? e "endorser")
                (%opt-str? e "bound_cut")
                (%opt-str? e "content_digest")
                (%opt-trust-role? e "target_role")))
         #t)))

(def (%opt-str-in? obj (key : :string) (allowed : :list))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (and (string? v) (if (member v allowed) #t #f)))
    #t))

(def (%marlin-dispatch-obj? md)
  => :boolean
  (and (hash-table? md)
       (%opt-str? md "task_id")
       (%opt-str? md "trunk_id")
       (%opt-str? md "apex_obligation_id")
       (%opt-exact-int? md "context_cut")
       (%opt-exact-int? md "fencing_epoch")
       (%opt-exact-int? md "reconcile_fencing_epoch")
       (%opt-str-in? md "operation" '("execute-frontier" "execute-branch" "continue-trunk" "commit-settlement"))
       (%opt-str-in? md "substrate_target" '("none" "sqlite-turso" "marlin-store"))
       (%opt-str-in? md "scope_mode" '("project" "detached"))
       (%opt-str-in? md "detour_mode" '("mainline" "blocker-active" "side-quest-active"))
       (%opt-str? md "join_node_id")
       (%opt-str? md "org_text")
       (%opt-bool? md "egress_allowed")
       (%opt-bool? md "auto_archive_enabled")
       (%opt-bool? md "sync_evolution_epoch")
       (%opt-str-list? md "active_defeaters")
       (%opt-str-list? md "capabilities")
       (%opt-str-list? md "denied_capabilities")
       (if (hash-key? md "sandbox")
         (let ((sbx (hash-get md "sandbox")))
           (and (hash-table? sbx)
                (%opt-str? sbx "env_digest")
                (%opt-bool? sbx "has_untrusted_input")
                (%opt-bool? sbx "has_private_data")
                (%opt-bool? sbx "egress_enabled")
                (%opt-bool? sbx "egress_endorsed")
                (%opt-bool? sbx "lease_valid")
                (%opt-bool? sbx "runtime_executed")
                (%opt-str-list? sbx "capabilities")))
         #t)
       (if (hash-key? md "cedar")
         (let ((ch (hash-get md "cedar")))
           (and (hash-table? ch)
                (%opt-str? ch "policy_id")
                (%opt-str? ch "policy_source")
                (%opt-bool? ch "runtime_executed")))
         #t)
       (if (hash-key? md "steer")
         (let ((st (hash-get md "steer")))
           (and (hash-table? st)
                (%opt-str-in? st "target" '("trunk" "branch"))
                (%opt-str? st "message_id")
                (%opt-str? st "payload")
                (%opt-str? st "anchor_node_id")
                (%opt-str? st "join_node_id")
                (%opt-str? st "branch_id")
                (%opt-bool? st "supersede_stale_branches")
                (%opt-str-list? st "requested_caps")))
         #t)
       (if (hash-key? md "detour")
         (let ((dt (hash-get md "detour")))
           (and (hash-table? dt)
                (%opt-str-in? dt "action" '("enter" "exit"))
                (%opt-str-in? dt "mode" '("blocker-active" "side-quest-active"))
                (%opt-str? dt "node_id")
                (%opt-str-in? dt "exit_kind" '("return-to-origin" "absorb-and-continue" "spawn-sibling-task" "abort-detour"))
                (%opt-str? dt "sibling_task_id")))
         #t)
       (if (hash-key? md "branch_outcomes")
         (list? (hash-get md "branch_outcomes"))
         #t)
       (if (hash-key? md "receipt_branch_outcomes")
         (list? (hash-get md "receipt_branch_outcomes"))
         #t)))

(def (%cut-obj? c)
  => :boolean
  (and (hash-table? c)
       (exact-integer? (json-get c "valid_time"))
       (exact-integer? (json-get c "knowledge_time"))
       (%opt-str? c "valid_time_domain")
       (%opt-str? c "knowledge_time_domain")))

(def (%evolution-calibration-obj? c)
  => :boolean
  (and (hash-table? c)
       (%opt-str? c "receipt_artifact_sha256")
       (%opt-bool? c "command_receipt_verified")
       (%opt-bool? c "hardware_receipt_verified")
       (%opt-bool? c "specification_verified")
       (%opt-bool? c "bitemporal_cone_clean")
       (%opt-bool? c "taint_clean")
       (%opt-bool? c "llm_claimed_pass")
       (%opt-exact-int? c "raw_score")
       (if (hash-key? c "receipt_producer_digest")
         (let ((rp (hash-get c "receipt_producer_digest")))
           (or (string? rp) (%producer-digest-hash? rp)))
         #t)))

(def (%evolution-candidate-obj? ec)
  => :boolean
  (and (hash-table? ec)
       (%opt-str-in? ec "action" '("admit" "reset_worker"))
       (%opt-str? ec "artifact_sha256")
       (%opt-str-in? ec "trust_domain" '("managed-logic" "native-prod" "native-eval"))
       (%opt-bool? ec "certified")
       (%opt-exact-int? ec "parser_rev")
       (%opt-exact-int? ec "expected_epoch")
       (%opt-exact-int? ec "extra_workspace_cells")
       (%opt-bool? ec "peer_b_protected")
       (%opt-bool? ec "quiescent")
       (%opt-bool? ec "llm_claimed_pass")
       (%opt-str? ec "msl_source")
       (%opt-str? ec "msl_fn_name")
       (%opt-str? ec "eval_op")
       (%opt-exact-int? ec "eval_dim")
       (%opt-exact-int? ec "eval_batch")
       (%opt-exact-int? ec "eval_timeout_s")
       (%opt-str-list? ec "dep_keys")
       (if (hash-key? ec "producer_digest")
         (%producer-digest-hash? (hash-get ec "producer_digest"))
         #t)
       (if (hash-key? ec "kv_root")
         (let ((kr (hash-get ec "kv_root")))
           (and (hash-table? kr)
                (%opt-exact-int? kr "token_count")
                (%opt-bool? kr "readable")
                (if (hash-key? kr "producer_digest")
                  (%producer-digest-hash? (hash-get kr "producer_digest"))
                  #t)))
         #t)
       (if (hash-key? ec "query_cut")
         (%cut-obj? (hash-get ec "query_cut"))
         #t)
       (if (hash-key? ec "sealed_cut")
         (%cut-obj? (hash-get ec "sealed_cut"))
         #t)
       (if (hash-key? ec "calibration")
         (%evolution-calibration-obj? (hash-get ec "calibration"))
         #t)))

;;; Returns `#f` when `obj` conforms to the sealed canonical OpenAI request
;;; envelope contract, or an error detail string when a contract check fails.
(def (validate-canonical-generate-request obj)
  (cond
   ((not (hash-table? obj))
    "request body must be a JSON object")
   ((and (hash-key? obj "stop") (not (%valid-stop-field? (hash-get obj "stop"))))
    "invalid stop: expected string or list of up to 4 strings")
   ((and (hash-key? obj "stream_options")
         (let ((so (hash-get obj "stream_options")))
           (not (or (void? so) (not so)
                    (and (hash-table? so) (%opt-bool? so "include_usage"))))))
    "invalid stream_options: expected object with optional boolean include_usage")
   ((and (hash-key? obj "fact_updates")
         (let ((fu (hash-get obj "fact_updates")))
           (not (and (list? fu)
                     (let lp ((xs fu))
                       (or (null? xs) (and (%fact-update-item? (car xs)) (lp (cdr xs)))))))))
    "invalid fact_updates: expected list of typed bi-temporal fact update objects")
   ((and (hash-key? obj "context_graph")
         (not (%context-graph-obj? (hash-get obj "context_graph"))))
    "invalid context_graph: requires non-empty root_id, optional nodes/wire_format/producer_digest")
   ((and (hash-key? obj "causal_context")
         (not (%causal-context-obj? (hash-get obj "causal_context"))))
    "invalid causal_context: requires integer query_digest, exact integer query_cut(valid_time,knowledge_time), typed dep_keys")
   ((and (hash-key? obj "governance")
         (not (%governance-obj? (hash-get obj "governance"))))
    "invalid governance: expected typed domain/principal/restriction_digest/trust_role/restriction_envelope/endorsement")
   ((and (hash-key? obj "marlin_dispatch")
         (not (%marlin-dispatch-obj? (hash-get obj "marlin_dispatch"))))
    "invalid marlin_dispatch: expected typed task_id/operation/substrate_target/scope_mode/detour_mode/fencing_epoch/sandbox/cedar/steer/detour")
   ((and (hash-key? obj "evolution_candidate")
         (not (%evolution-candidate-obj? (hash-get obj "evolution_candidate"))))
    "invalid evolution_candidate: expected typed trust_domain/artifact_sha256/producer_digest/calibration/query_cut")
   (else #f)))
