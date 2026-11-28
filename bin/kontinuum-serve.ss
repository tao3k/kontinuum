;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum MVP-2C Native True-SMP OpenAI-Compatible HTTP/1.1 + SSE Inference Server
;;; & Live Tool-Call Suspend/Resume Agent Gateway (Zero Python, Zero Rust Sidecar).
;;;
;;; Endpoints:
;;;   GET  /health               — Readiness, Metal GPU info, zero-copy COW & 0-ULP flags
;;;   GET  /v1/models            — Standard OpenAI model listing
;;;   GET  /metrics              — Live COW KV slabs, Radix-TTL hits/pins, semantic rollbacks
;;;   POST /v1/chat/completions  — OpenAI Chat Completions (JSON & SSE `stream: true`)
;;;                                + optional `"ban_substr":"price"` live GPU bitset rollback
;;;                                + optional `"session_id"` & `"tool_ttl_ms"` Radix-TTL pinning
;;;   POST /v1/completions       — OpenAI Completions (drop-in for `vllm bench serve` / `curl`)

(import :std/control
        :std/sync/atomic
        :std/sync/fiber
        :kontinuum-native/kontinuum-ffi)
(export main)

;;; Self-contained RFC-8259 JSON reader (works across any Gerbil SMP toolchain build).
(def (string->json-object str)
  (let ((len (string-length str))
        (pos 0))
    (def (skip-ws!)
      (let loop ()
        (when (and (fx< pos len)
                   (let ((c (string-ref str pos)))
                     (or (char=? c #\space) (char=? c #\tab)
                         (char=? c #\newline) (char=? c #\return))))
          (set! pos (fx+ pos 1))
          (loop))))
    (def (read-str!)
      (set! pos (fx+ pos 1)) ;; skip opening quote
      (call-with-output-string
        (lambda (out)
          (let loop ()
            (when (fx< pos len)
              (let ((c (string-ref str pos)))
                (set! pos (fx+ pos 1))
                (cond
                 ((char=? c #\") (void))
                 ((and (char=? c #\\) (fx< pos len))
                  (let ((esc (string-ref str pos)))
                    (set! pos (fx+ pos 1))
                    (cond
                     ((char=? esc #\") (write-char #\" out))
                     ((char=? esc #\\) (write-char #\\ out))
                     ((char=? esc #\/) (write-char #\/ out))
                     ((char=? esc #\n) (write-char #\newline out))
                     ((char=? esc #\r) (write-char #\return out))
                     ((char=? esc #\t) (write-char #\tab out))
                     (else (write-char esc out))))
                  (loop))
                 (else
                  (write-char c out)
                  (loop)))))))))
    (def (read-val!)
      (skip-ws!)
      (if (fx>= pos len) #f
        (let ((c (string-ref str pos)))
          (cond
           ((char=? c #\") (read-str!))
           ((char=? c #\{)
            (set! pos (fx+ pos 1))
            (let ((ht (make-hash-table)))
              (skip-ws!)
              (if (and (fx< pos len) (char=? (string-ref str pos) #\}))
                (begin (set! pos (fx+ pos 1)) ht)
                (let loop ()
                  (skip-ws!)
                  (let ((k (read-str!)))
                    (skip-ws!)
                    (when (and (fx< pos len) (char=? (string-ref str pos) #\:))
                      (set! pos (fx+ pos 1)))
                    (let ((v (read-val!)))
                      (hash-put! ht k v))
                    (skip-ws!)
                    (cond
                     ((and (fx< pos len) (char=? (string-ref str pos) #\,))
                      (set! pos (fx+ pos 1))
                      (loop))
                     ((and (fx< pos len) (char=? (string-ref str pos) #\}))
                      (set! pos (fx+ pos 1))
                      ht)
                     (else ht)))))))
           ((char=? c #\[)
            (set! pos (fx+ pos 1))
            (skip-ws!)
            (if (and (fx< pos len) (char=? (string-ref str pos) #\]))
              (begin (set! pos (fx+ pos 1)) '())
              (let loop ((acc '()))
                (let ((v (read-val!)))
                  (skip-ws!)
                  (cond
                   ((and (fx< pos len) (char=? (string-ref str pos) #\,))
                    (set! pos (fx+ pos 1))
                    (loop (cons v acc)))
                   ((and (fx< pos len) (char=? (string-ref str pos) #\]))
                    (set! pos (fx+ pos 1))
                    (reverse (cons v acc)))
                   (else (reverse (cons v acc))))))))
           ((and (fx<= (fx+ pos 4) len) (string=? (substring str pos (fx+ pos 4)) "true"))
            (set! pos (fx+ pos 4)) #t)
           ((and (fx<= (fx+ pos 5) len) (string=? (substring str pos (fx+ pos 5)) "false"))
            (set! pos (fx+ pos 5)) #f)
           ((and (fx<= (fx+ pos 4) len) (string=? (substring str pos (fx+ pos 4)) "null"))
            (set! pos (fx+ pos 4)) #f)
           (else
            (let ((start pos))
              (let loop ()
                (when (and (fx< pos len)
                           (let ((ch (string-ref str pos)))
                             (or (char-numeric? ch) (char=? ch #\-) (char=? ch #\+)
                                 (char=? ch #\.) (char=? ch #\e) (char=? ch #\E))))
                  (set! pos (fx+ pos 1))
                  (loop)))
              (or (string->number (substring str start pos)) 0)))))))
    (read-val!)))

(def (now-s) (##current-time-point))
(def (now-ms) (inexact->exact (floor (* (now-s) 1000.0))))

(def (encode-to-vector tok text)
  (let* ((n (c-kont-tok-encode-buf-len tok text))
         (v (make-vector n 0)))
    (let loop ((i 0))
      (when (fx< i n)
        (vector-set! v i (c-kont-tok-encode-buf-at tok i))
        (loop (fx+ i 1))))
    v))

(def (decode-token-list tok ids)
  (apply string-append (map (lambda (id) (c-kont-tok-decode-piece tok id)) ids)))

(def (string-contains? haystack needle)
  (let ((hl (string-length haystack))
        (nl (string-length needle)))
    (if (fx> nl hl) #f
      (let outer ((i 0))
        (cond
         ((fx> (fx+ i nl) hl) #f)
         ((string=? (substring haystack i (fx+ i nl)) needle) #t)
         (else (outer (fx+ i 1))))))))

(def (string-prefix? s pre)
  (and (fx>= (string-length s) (string-length pre))
       (string=? (substring s 0 (string-length pre)) pre)))

(def (string-trim-ws s)
  (let* ((n (string-length s))
         (lo (let l ((i 0))
               (if (and (fx< i n)
                        (let ((c (string-ref s i)))
                          (or (char=? c #\space) (char=? c #\tab) (char=? c #\return) (char=? c #\newline))))
                 (l (fx+ i 1))
                 i)))
         (hi (let r ((j n))
               (if (and (fx> j lo)
                        (let ((c (string-ref s (fx- j 1))))
                          (or (char=? c #\space) (char=? c #\tab) (char=? c #\return) (char=? c #\newline))))
                 (r (fx- j 1))
                 j))))
    (substring s lo hi)))

(def (string-trim-cr s)
  (let ((n (string-length s)))
    (if (and (fx> n 0) (char=? (string-ref s (fx- n 1)) #\return))
      (substring s 0 (fx- n 1))
      s)))

(def (split-first-space s)
  (let ((n (string-length s)))
    (let loop ((i 0))
      (cond
       ((fx>= i n) (values s ""))
       ((char=? (string-ref s i) #\space)
        (values (substring s 0 i) (substring s (fx+ i 1) n)))
       (else (loop (fx+ i 1)))))))

(def (json-escape s)
  (call-with-output-string
    (lambda (p)
      (write-char #\" p)
      (let ((n (string-length s)))
        (let loop ((i 0))
          (when (fx< i n)
            (let ((c (string-ref s i)))
              (cond
               ((char=? c #\") (display "\\\"" p))
               ((char=? c #\\) (display "\\\\" p))
               ((char=? c #\newline) (display "\\n" p))
               ((char=? c #\return) (display "\\r" p))
               ((char=? c #\tab) (display "\\t" p))
               (else (write-char c p))))
            (loop (fx+ i 1)))))
      (write-char #\" p))))

(def (hash-bytes-fnv1a vec)
  (let ((n (vector-length vec)))
    (let loop ((i 0) (h 1469598103934665603))
      (if (fx< i n)
        (loop (fx+ i 1)
              (bitwise-and (* (bitwise-xor h (vector-ref vec i)) 1099511628211)
                           #x7fffffffffffffff))
        h))))

(def (read-http-request port)
  (let ((req-line (read-line port)))
    (if (eof-object? req-line)
      (values #f #f "")
      (let* ((line (string-trim-cr req-line)))
        (let-values (((method rest) (split-first-space line)))
          (let-values (((path _ver) (split-first-space rest)))
            (let ((content-length 0))
              (let hloop ()
                (let ((hl (read-line port)))
                  (unless (or (eof-object? hl) (string=? (string-trim-cr hl) ""))
                    (let ((s (string-trim-cr hl)))
                      (when (or (string-prefix? s "Content-Length:")
                                (string-prefix? s "content-length:"))
                        (let ((num (string->number (string-trim-ws (substring s 15 (string-length s))))))
                          (when num (set! content-length num)))))
                    (hloop))))
              (let ((body (if (fx> content-length 0)
                            (let ((buf (make-string content-length)))
                              (let rloop ((got 0))
                                (if (fx< got content-length)
                                  (let ((ch (read-char port)))
                                    (if (eof-object? ch)
                                      (substring buf 0 got)
                                      (begin (string-set! buf got ch) (rloop (fx+ got 1)))))
                                  buf)))
                            "")))
                (values method path body)))))))))

(def (send-http-json port status-str json-body)
  (let ((len (string-length json-body)))
    (display (string-append "HTTP/1.1 " status-str "\r\n"
                            "Content-Type: application/json\r\n"
                            "Content-Length: " (number->string len) "\r\n"
                            "Connection: close\r\n\r\n"
                            json-body)
             port)
    (force-output port)))

(def (format-chat-prompt messages)
  (call-with-output-string
    (lambda (p)
      (for-each
        (lambda (m)
          (let ((role (or (and (hash-table? m) (hash-get m "role")) "user"))
                (content (or (and (hash-table? m) (hash-get m "content")) "")))
            (display "<|im_start|>" p)
            (display role p)
            (display "\n" p)
            (display content p)
            (display "<|im_end|>\n" p)))
        messages)
      (display "<|im_start|>assistant\n" p))))

;;; Stateful Engine Context protected by a lightweight mutex around Metal GPU dispatch
;;; (keeps zero-copy COW KV arena, Continuum Radix-TTL cache, and live server metrics!)
(defstruct server-state
  (model-name
   model
   tok
   arena
   mctx
   bctx
   radix
   session-seqs     ;; hash-table: session-id -> (cons seq prefix-len)
   gpu-mutex
   reqs-served
   toks-generated
   ttl-hits
   ttl-pins
   rollbacks
   wasted-saved))

(def (generate-metal! st prompt-str max-tokens ban-substr session-id tool-ttl-ms stream-cb)
  (mutex-lock! (server-state-gpu-mutex st))
  (let-values (((text plen n-gen ttl-hit?)
                (with-catch
                  (lambda (e)
                    (mutex-unlock! (server-state-gpu-mutex st))
                    (raise e))
                  (lambda ()
                    (let* ((tok (server-state-tok st))
                           (model (server-state-model st))
                           (arena (server-state-arena st))
                           (mctx (server-state-mctx st))
                           (bctx (server-state-bctx st))
                           (radix (server-state-radix st))
                           (eos (c-kont-tok-eos-id tok))
                           (V (c-kont-model-vocab-size model))
                           (pvec (encode-to-vector tok prompt-str))
                           (plen (vector-length pvec))
                           (phash (hash-bytes-fnv1a pvec))
                           (now (now-ms))
                           (bs #f)
                           (reused-entry (and session-id (hash-get (server-state-session-seqs st) session-id)))
                           (seq #f)
                           (first-tok 0)
                           (ttl-hit? #f))
                      (when (and ban-substr (string? ban-substr) (fx> (string-length ban-substr) 0))
                        (set! bs (c-kont-bitset-create V))
                        (c-kont-bitset-set-all bs)
                        (c-kont-tok-filter-bitset-ban-substr tok bs ban-substr)
                        (atomic-fxbox-fetch-add! (server-state-rollbacks st) 1 (memory-order relaxed)))

                      ;; Check Continuum Radix-TTL cache for paused agent session resume!
                      (if (and reused-entry (fx>= (c-kont-radix-lookup radix phash now) 0))
                        (begin
                          (set! ttl-hit? #t)
                          (atomic-fxbox-fetch-add! (server-state-ttl-hits st) 1 (memory-order relaxed))
                          (set! seq (c-kont-seq-fork (car reused-entry)))
                          ;; Run only the final prompt token to emit first response token!
                          (c-kont-batch-reset bctx)
                          (if bs
                            (c-kont-batch-push bctx seq (fx- plen 1) (vector-ref pvec (fx- plen 1)) bs)
                            (c-kont-batch-push-unmasked bctx seq (fx- plen 1) (vector-ref pvec (fx- plen 1))))
                          (c-kont-metal-batch-exec-ex mctx bctx 1 1)
                          (set! first-tok (c-kont-batch-result-token bctx 0)))
                        (begin
                          (set! seq (c-kont-seq-create arena 64))
                          (let pfill ((p 0))
                            (when (fx< p plen)
                              (let ((last? (fx= p (fx- plen 1))))
                                (c-kont-batch-reset bctx)
                                (if (and last? bs)
                                  (c-kont-batch-push bctx seq p (vector-ref pvec p) bs)
                                  (c-kont-batch-push-unmasked bctx seq p (vector-ref pvec p)))
                                (c-kont-metal-batch-exec-ex mctx bctx 1 (if last? 1 0))
                                (when last?
                                  (set! first-tok (c-kont-batch-result-token bctx 0))))
                              (pfill (fx+ p 1))))
                          ;; If tool_ttl_ms > 0, pin prefix COW slab in Continuum Radix-TTL!
                          (when (and session-id tool-ttl-ms (fx> tool-ttl-ms 0))
                            (let ((bid (c-kont-seq-block-at seq 0)))
                              (when (fx>= bid 0)
                                (c-kont-radix-insert radix phash bid now)
                                (c-kont-radix-pin-ttl radix phash now tool-ttl-ms)
                                (let ((old (hash-get (server-state-session-seqs st) session-id)))
                                  (when old (c-kont-seq-release-all (car old))))
                                (hash-put! (server-state-session-seqs st) session-id (cons (c-kont-seq-fork seq) plen))
                                (atomic-fxbox-fetch-add! (server-state-ttl-pins st) 1 (memory-order relaxed)))))))

                      ;; Decode loop (streams token chunks immediately when stream-cb is provided!)
                      (let ((gen-ids '()))
                        (unless (fx= first-tok eos)
                          (set! gen-ids (list first-tok))
                          (when stream-cb (stream-cb (c-kont-tok-decode-piece tok first-tok))))
                        (let dloop ((step 1) (cur first-tok))
                          (when (and (fx< step max-tokens) (not (fx= cur eos)))
                            (c-kont-batch-reset bctx)
                            (if bs
                              (c-kont-batch-push bctx seq (fx+ plen step -1) cur bs)
                              (c-kont-batch-push-unmasked bctx seq (fx+ plen step -1) cur))
                            (c-kont-metal-batch-exec-ex mctx bctx 1 1)
                            (let ((nt (c-kont-batch-result-token bctx 0)))
                              (unless (fx= nt eos)
                                (set! gen-ids (cons nt gen-ids))
                                (when stream-cb (stream-cb (c-kont-tok-decode-piece tok nt))))
                              (dloop (fx+ step 1) nt))))
                        (let* ((ordered (reverse gen-ids))
                               (text (decode-token-list tok ordered))
                               (n-gen (length ordered)))
                          (when bs (c-kont-bitset-destroy bs))
                          (c-kont-seq-release-all seq)
                          (atomic-fxbox-fetch-add! (server-state-reqs-served st) 1 (memory-order relaxed))
                          (atomic-fxbox-fetch-add! (server-state-toks-generated st) n-gen (memory-order relaxed))
                          (values text plen n-gen ttl-hit?))))))))
    (mutex-unlock! (server-state-gpu-mutex st))
    (values text plen n-gen ttl-hit?)))

(def (handle-connection st port)
  (with-catch
    (lambda (e)
      (with-catch (lambda (_) (void))
        (lambda ()
          (send-http-json port "500 Internal Server Error"
                          (string-append "{\"error\":" (json-escape (call-with-output-string (lambda (p) (display-exception e p)))) "}"))))
      (close-port port))
    (lambda ()
      (let-values (((method path body) (read-http-request port)))
        (cond
         ((not method) (void))
         ((string=? path "/health")
          (send-http-json port "200 OK"
            (string-append "{\"status\":\"ok\",\"engine\":\"kontinuum\",\"backend\":\"metal\","
                           "\"device\":" (json-escape (c-kont-metal-device-name)) ","
                           "\"model\":" (json-escape (server-state-model-name st)) ","
                           "\"zero_copy_cow\":true,\"batch_invariant_0ulp\":true}")))
         ((string=? path "/v1/models")
          (send-http-json port "200 OK"
            (string-append "{\"object\":\"list\",\"data\":[{\"id\":"
                           (json-escape (server-state-model-name st))
                           ",\"object\":\"model\",\"owned_by\":\"kontinuum\"}]}")))
         ((string=? path "/metrics")
          (send-http-json port "200 OK"
            (string-append "{\"requests_served\":" (number->string (atomic-fxbox-ref (server-state-reqs-served st) (memory-order acquire)))
                           ",\"tokens_generated\":" (number->string (atomic-fxbox-ref (server-state-toks-generated st) (memory-order acquire)))
                           ",\"live_cow_slabs\":" (number->string (c-kont-arena-live-blocks (server-state-arena st)))
                           ",\"radix_ttl_hits\":" (number->string (atomic-fxbox-ref (server-state-ttl-hits st) (memory-order acquire)))
                           ",\"radix_ttl_pins\":" (number->string (atomic-fxbox-ref (server-state-ttl-pins st) (memory-order acquire)))
                           ",\"semantic_bitset_guards\":" (number->string (atomic-fxbox-ref (server-state-rollbacks st) (memory-order acquire))) "}")))
         ((or (string=? path "/v1/chat/completions") (string=? path "/v1/completions"))
          (let* ((obj (if (fx> (string-length body) 0) (string->json-object body) (make-hash-table)))
                 (is-chat? (string=? path "/v1/chat/completions"))
                 (prompt-str (if is-chat?
                               (format-chat-prompt (or (hash-get obj "messages") '()))
                               (or (hash-get obj "prompt") "")))
                 (max-toks (or (hash-get obj "max_tokens") 32))
                 (stream? (eq? (hash-get obj "stream") #t))
                 (ban-substr (hash-get obj "ban_substr"))
                 (session-id (hash-get obj "session_id"))
                 (tool-ttl-ms (hash-get obj "tool_ttl_ms"))
                 (req-id (string-append "kont-" (number->string (now-ms)))))
            (if stream?
              (begin
                (display (string-append "HTTP/1.1 200 OK\r\n"
                                        "Content-Type: text/event-stream\r\n"
                                        "Cache-Control: no-cache\r\n"
                                        "Connection: close\r\n\r\n")
                         port)
                (force-output port)
                (generate-metal! st prompt-str max-toks ban-substr session-id tool-ttl-ms
                  (lambda (piece)
                    (display (string-append "data: {\"id\":" (json-escape req-id)
                                            ",\"object\":\"chat.completion.chunk\",\"choices\":[{\"index\":0,\"delta\":{\"content\":"
                                            (json-escape piece) "},\"finish_reason\":null}]}\n\n")
                             port)
                    (force-output port)))
                (display "data: [DONE]\n\n" port)
                (force-output port))
              (let-values (((text plen n-gen ttl-hit?)
                            (generate-metal! st prompt-str max-toks ban-substr session-id tool-ttl-ms #f)))
                (if is-chat?
                  (send-http-json port "200 OK"
                    (string-append "{\"id\":" (json-escape req-id)
                                   ",\"object\":\"chat.completion\",\"model\":" (json-escape (server-state-model-name st))
                                   ",\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":" (json-escape text)
                                   "},\"finish_reason\":\"stop\"}]"
                                   ",\"usage\":{\"prompt_tokens\":" (number->string plen)
                                   ",\"completion_tokens\":" (number->string n-gen)
                                   ",\"total_tokens\":" (number->string (fx+ plen n-gen)) "}"
                                   ",\"kontinuum\":{\"radix_ttl_hit\":" (if ttl-hit? "true" "false")
                                   ",\"batch_invariant_0ulp\":true}}"))
                  (send-http-json port "200 OK"
                    (string-append "{\"id\":" (json-escape req-id)
                                   ",\"object\":\"text_completion\",\"model\":" (json-escape (server-state-model-name st))
                                   ",\"choices\":[{\"index\":0,\"text\":" (json-escape text) ",\"finish_reason\":\"stop\"}]"
                                   ",\"usage\":{\"prompt_tokens\":" (number->string plen)
                                   ",\"completion_tokens\":" (number->string n-gen)
                                   ",\"total_tokens\":" (number->string (fx+ plen n-gen)) "}}")))))))
         (else
          (send-http-json port "404 Not Found" "{\"error\":\"not found\"}"))))
      (close-port port))))

(def (main . _args)
  (let* ((port-num (or (and (getenv "KONTINUUM_PORT" #f) (string->number (getenv "KONTINUUM_PORT" #f))) 8080))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
         (use-q4? (equal? (getenv "KONTINUUM_QUANT" "q4") "q4"))
         (tok-path (string-append model-dir "/tokenizer.json"))
         (model-name (if (string-contains? model-dir "3B") "Qwen/Qwen2.5-3B-Instruct" "Qwen/Qwen2.5-0.5B-Instruct")))
    (unless (= (c-kont-metal-available) 1) (error "Metal GPU backend unavailable"))
    (displayln "=== Kontinuum OpenAI-Compatible True-SMP Metal Inference Server ===")
    (displayln "  Loading " model-name " (" (if use-q4? "Q4_0" "FP16") ") from " model-dir " ...")
    (let* ((t0 (now-s))
           (tok (c-kont-tok-load tok-path))
           (model (if use-q4? (c-kont-model-load-hf-dir-q4 model-dir 8) (c-kont-model-load-hf-dir model-dir 8)))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (arena (c-kont-arena-create 256 kv-bytes))
           (mctx (c-kont-metal-ctx-create model arena 32 256))
           (bctx (c-kont-batch-ctx-create model 32 256))
           (radix (c-kont-radix-create arena 128))
           (st (make-server-state
                 model-name model tok arena mctx bctx radix
                 (make-hash-table) (make-mutex 'kont-gpu)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
           (srv (open-tcp-server (list server-address: "127.0.0.1" port-number: port-num reuse-address: #t))))
      (displayln "  READY on http://127.0.0.1:" port-num
                 " | GPU: " (c-kont-metal-device-name)
                 " | Loaded in " (inexact->exact (round (* (- (now-s) t0) 1000.0))) " ms")
      (force-output)
      (let accept-loop ()
        (let ((client (read srv)))
          (thread-start! (make-thread (lambda () (handle-connection st client))))
          (accept-loop))))))
