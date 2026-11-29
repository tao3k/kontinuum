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
        :kontinuum-substrate/ffi)

(export now-s
        now-ms
        encode-to-vector
        decode-token-list
        string-contains?
        string-prefix?
        string-suffix?
        hash-bytes-fnv1a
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
        format-chat-prompt)

(def (now-s)
  => :flonum
  (:- (##current-time-point) :flonum))

(def (now-ms)
  => :integer
  (:- (inexact->exact (floor (* (now-s) 1000.0))) :integer))

(def (encode-to-vector (tok : :foreign) (text : :string))
  => :vector
  (let* ((n (c-kont-tok-encode-buf-len tok text))
         (v (make-vector n 0)))
    (let loop ((i 0 :- :fixnum))
      (when (fx< i n)
        (vector-set! v i (c-kont-tok-encode-buf-at tok i))
        (loop (fx+ i 1))))
    (:- v :vector)))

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
