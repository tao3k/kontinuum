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
        encode-to-vector
        decode-token-list
        string-contains?
        string-prefix?
        string-suffix?
        hash-bytes-fnv1a
        hash-bytes-fnv1a-salted
        json-get
        strict-json-object-valid?
        read-request-json
        write-json-response!
        write-json-response-with-headers!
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

(def (write-completion-response! (resp : ResponseHandler)
                                 (is-chat? : :boolean)
                                 (req-id : :string)
                                 (model-name : :string)
                                 (reason : :symbol)
                                 (text : :string)
                                 (plen : :fixnum)
                                 (n-gen : :fixnum)
                                 kont-meta
                                 (tool-calls #f))
  => :void
  (cond
   ((eq? reason 'timeout)
    (write-json-response! resp Gateway-Timeout
      (hash ("error" "request_timeout") ("partial_tokens" n-gen))))
   ((eq? reason 'oom)
    (write-json-response! resp Service-Unavailable
      (hash ("error" "kv_arena_exhausted_or_seq_too_long"))))
   (is-chat?
    (let* ((has-tc? (and (list? tool-calls) (pair? tool-calls)))
           (msg (if has-tc?
                  (hash ("role" "assistant")
                        ("content" #!void)
                        ("tool_calls" tool-calls))
                  (hash ("role" "assistant")
                        ("content" text))))
           (fin (if has-tc? "tool_calls" (symbol->string reason))))
      (write-json-response! resp OK
        (hash ("id" req-id)
              ("object" "chat.completion")
              ("model" model-name)
              ("choices"
               (list (hash ("index" 0)
                           ("message" msg)
                           ("finish_reason" fin))))
              ("usage" (hash ("prompt_tokens" plen)
                             ("completion_tokens" n-gen)
                             ("total_tokens" (fx+ plen n-gen))))
              ("kontinuum" kont-meta)))))
   (else
    (write-json-response! resp OK
      (hash ("id" req-id)
            ("object" "text_completion")
            ("model" model-name)
            ("choices"
             (list (hash ("index" 0)
                         ("text" text)
                         ("finish_reason" (symbol->string reason)))))
            ("usage" (hash ("prompt_tokens" plen)
                           ("completion_tokens" n-gen)
                           ("total_tokens" (fx+ plen n-gen))))
            ("kontinuum" kont-meta))))))

(def (begin-sse-stream! (resp : ResponseHandler))
  => BufferedWriter
  (ResponseHandler-begin! resp OK
                          '(("Content-Type" . "text/event-stream")
                            ("Cache-Control" . "no-cache"))))

(def (write-sse-chunk! (writer : BufferedWriter) (req-id : :string) (piece : :string))
  => :void
  (let* ((chunk-obj
          (hash ("id" req-id)
                ("object" "chat.completion.chunk")
                ("choices"
                 (list (hash ("index" 0)
                             ("delta" (hash ("content" piece)))
                             ("finish_reason" #!void))))))
         (payload (string-append "data: " (json->string chunk-obj) "\n\n")))
    (BufferedWriter-write-string-utf8 writer payload)
    (BufferedWriter-flush writer)))

(def (write-sse-tool-call-deltas! (writer : BufferedWriter)
                                  (req-id : :string)
                                  (model-name : :string)
                                  (tool-calls : :list)
                                  (kont-meta #f))
  => :void
  (def (%emit-chunk! delta fin meta?)
    (let ((chunk-obj
           (if (and meta? kont-meta)
             (hash ("id" req-id)
                   ("object" "chat.completion.chunk")
                   ("model" model-name)
                   ("choices"
                    (list (hash ("index" 0)
                                ("delta" delta)
                                ("finish_reason" fin))))
                   ("kontinuum" kont-meta))
             (hash ("id" req-id)
                   ("object" "chat.completion.chunk")
                   ("model" model-name)
                   ("choices"
                    (list (hash ("index" 0)
                                ("delta" delta)
                                ("finish_reason" fin))))))))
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
                            kont-meta)
  => :void
  (let* ((chunk-obj
          (hash ("id" req-id)
                ("object" "chat.completion.chunk")
                ("choices"
                 (list (hash ("index" 0)
                             ("delta" (hash))
                             ("finish_reason" (symbol->string reason)))))
                ("kontinuum" kont-meta)))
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

(def (format-chat-prompt messages (tools-block #f))
  => :string
  (:- (call-with-output-string
        (lambda (p)
          (let* ((msgs (if (list? messages) messages '()))
                 (has-sys? (and (pair? msgs)
                                (equal? (json-get (car msgs) "role") "system"))))
            (when (and (string? tools-block) (fx> (string-length tools-block) 0) (not has-sys?))
              (display "<|im_start|>system\n" p)
              (display tools-block p)
              (display "<|im_end|>\n" p))
            (let lp ((xs msgs) (first? #t))
              (when (pair? xs)
                (let* ((m (car xs))
                       (role (or (json-get m "role") "user"))
                       (content (let ((c (json-get m "content"))) (if (string? c) c "")))
                       (tcalls (json-get m "tool_calls")))
                  (cond
                   ((and first? has-sys? (string? tools-block) (fx> (string-length tools-block) 0))
                    (display "<|im_start|>system\n" p)
                    (display content p)
                    (display "\n\n" p)
                    (display tools-block p)
                    (display "<|im_end|>\n" p))
                   ((string=? role "tool")
                    (display "<|im_start|>user\n<tool_response>\n" p)
                    (display content p)
                    (display "\n</tool_response><|im_end|>\n" p))
                   ((and (string=? role "assistant") (list? tcalls) (pair? tcalls))
                    (display "<|im_start|>assistant\n" p)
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
                    (display "<|im_end|>\n" p))
                   (else
                    (display "<|im_start|>" p)
                    (display role p)
                    (display "\n" p)
                    (display content p)
                    (display "<|im_end|>\n" p))))
                (lp (cdr xs) #f))))
          (display "<|im_start|>assistant\n" p)))
      :string))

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

(def (%fact-update-item? it)
  => :boolean
  (and (hash-table? it)
       (let ((fid (or (json-get it "id") (json-get it "subject_key"))))
         (or (and (string? fid) (fx> (string-length fid) 0))
             (and (integer? fid) (exact? fid))))
       (%opt-bool? it "valid")
       (%opt-bool? it "retract")
       (%opt-exact-int? it "valid_time")
       (%opt-exact-int? it "knowledge_time")))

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
                  (%opt-bool? cc "taint_clean"))))
    #t #f))

;;; Returns `#f` when `obj` conforms to the sealed canonical OpenAI request
;;; envelope contract, or an error detail string when a contract check fails.
(def (validate-canonical-generate-request obj)
  (cond
   ((not (hash-table? obj))
    "request body must be a JSON object")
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
   (else #f)))
