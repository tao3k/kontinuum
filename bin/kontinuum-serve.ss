;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum True-SMP OpenAI-Compatible HTTP/1.1 + SSE Inference Server
;;; with Step-Level Continuous Batching, 0-ULP Chunked Causal Prefill,
;;; Immediate Client-Disconnect Cancellation, Per-Request Timeouts, and
;;; Zero-Leak COW KV Slab Reclamation.
;;;
;;; Endpoints:
;;;   GET  /health               — Readiness, Metal GPU info, batch/context limits
;;;   GET  /v1/models            — Standard OpenAI model listing
;;;   GET  /metrics              — Live/peak COW KV slabs, copy bytes, RSS, active/cancelled/timed-out
;;;   POST /v1/chat/completions  — OpenAI Chat Completions (JSON & SSE `stream: true`)
;;;                                + optional `"ban_substr"`, `"session_id"`, `"tool_ttl_ms"`, `"timeout_ms"`
;;;   POST /v1/completions       — OpenAI Completions (JSON & SSE)

(import :std/control
        :std/sync/atomic
        :std/sync/fiber
        :kontinuum-substrate/ffi
        :kontinuum-serve/http-json)
(export main)

(def (env-int name default-val)
  (let ((s (getenv name #f)))
    (or (and s (string->number s)) default-val)))

(def (remove-eq x xs)
  (let lp ((cur xs) (acc '()))
    (if (null? cur)
      (reverse acc)
      (lp (cdr cur) (if (eq? (car cur) x) acc (cons (car cur) acc))))))

;;; Per-request state owned by the step-level continuous-batching GPU scheduler.
(defstruct gen-req
  (id
   pvec           ;; vector of prompt token IDs
   plen           ;; fixnum prompt length
   phash          ;; FNV-1a prompt hash
   max-tokens     ;; max completion tokens
   ban-substr     ;; optional substring ban
   session-id     ;; optional Radix-TTL session ID
   tool-ttl-ms    ;; optional Radix-TTL pin duration
   deadline-ms    ;; #f or epoch ms timeout deadline
   stream?        ;; #t for SSE streaming
   cancelled?     ;; atomic-fxbox (0 = live, 1 = client disconnected / cancelled)
   ;; Scheduler-owned mutable fields (touched only on scheduler thread once admitted):
   seq            ;; kont_seq_t*
   bitset         ;; kont_bitset_t* or #f
   prefill-pos    ;; next prompt token index to process
   decode-step    ;; tokens generated so far
   last-tok       ;; last generated token
   gen-ids        ;; reversed list of emitted token IDs
   ttl-hit?       ;; #t if resumed from Radix-TTL
   ;; Thread-safe event mailbox from scheduler -> HTTP connection thread:
   ev-mutex
   ev-cv
   ev-queue       ;; list of events: (token . piece) | (done . alist)
   ev-closed?))

(def (req-push-event! req ev)
  (mutex-lock! (gen-req-ev-mutex req))
  (set! (gen-req-ev-queue req) (append (gen-req-ev-queue req) (list ev)))
  (when (eq? (car ev) 'done)
    (set! (gen-req-ev-closed? req) #t))
  (condition-variable-broadcast! (gen-req-ev-cv req))
  (mutex-unlock! (gen-req-ev-mutex req)))

(def (req-pop-event! req)
  (mutex-lock! (gen-req-ev-mutex req))
  (let loop ()
    (let ((q (gen-req-ev-queue req)))
      (cond
       ((pair? q)
        (let ((ev (car q)))
          (set! (gen-req-ev-queue req) (cdr q))
          (mutex-unlock! (gen-req-ev-mutex req))
          ev))
       ((gen-req-ev-closed? req)
        (mutex-unlock! (gen-req-ev-mutex req))
        #f)
       (else
        (mutex-unlock! (gen-req-ev-mutex req) (gen-req-ev-cv req))
        (mutex-lock! (gen-req-ev-mutex req))
        (loop))))))

(def (req-cancel! req)
  (atomic-fxbox-set! (gen-req-cancelled? req) 1 (memory-order release)))

(def (req-cancelled-now? req)
  (fx> (atomic-fxbox-ref (gen-req-cancelled? req) (memory-order acquire)) 0))

;;; Global Continuous-Batching Server Engine State
(defstruct server-state
  (model-name
   model
   tok
   arena
   mctx
   bctx
   radix
   max-batch
   max-seq-len
   arena-blocks
   tokens-per-block
   prefill-chunk
   session-seqs        ;; hash-table: session-id -> (cons seq plen) (scheduler-owned)
   ;; Pending request submission queue (HTTP threads -> scheduler thread):
   tok-mutex
   q-mutex
   q-cv
   pending-reqs        ;; list of gen-req
   ;; Atomic telemetry counters:
   active-reqs
   queued-reqs
   reqs-served
   reqs-cancelled
   reqs-timed-out
   reqs-oom
   toks-generated
   ttl-hits
   ttl-pins
   bitset-guards))

(def (enqueue-request! st req)
  (mutex-lock! (server-state-q-mutex st))
  (set! (server-state-pending-reqs st) (append (server-state-pending-reqs st) (list req)))
  (atomic-fxbox-fetch-add! (server-state-queued-reqs st) 1 (memory-order relaxed))
  (condition-variable-signal! (server-state-q-cv st))
  (mutex-unlock! (server-state-q-mutex st)))

(def (reclaim-req-resources! req)
  (when (gen-req-bitset req)
    (c-kont-bitset-destroy (gen-req-bitset req))
    (set! (gen-req-bitset req) #f))
  (when (gen-req-seq req)
    (c-kont-seq-release-all (gen-req-seq req))
    (set! (gen-req-seq req) #f)))

(def (finish-req! st req reason)
  (let* ((tok (server-state-tok st))
         (ordered (reverse (gen-req-gen-ids req)))
         (n-gen (length ordered))
         (text (if (gen-req-stream? req) "" (decode-token-list tok ordered))))
    (reclaim-req-resources! req)
    (cond
     ((eq? reason 'cancelled)
      (atomic-fxbox-fetch-add! (server-state-reqs-cancelled st) 1 (memory-order relaxed)))
     ((eq? reason 'timeout)
      (atomic-fxbox-fetch-add! (server-state-reqs-timed-out st) 1 (memory-order relaxed)))
     ((eq? reason 'oom)
      (atomic-fxbox-fetch-add! (server-state-reqs-oom st) 1 (memory-order relaxed)))
     (else
      (atomic-fxbox-fetch-add! (server-state-reqs-served st) 1 (memory-order relaxed))))
    (atomic-fxbox-fetch-add! (server-state-toks-generated st) n-gen (memory-order relaxed))
    (req-push-event! req
      (cons 'done
            `((reason . ,reason)
              (text . ,text)
              (plen . ,(gen-req-plen req))
              (n-gen . ,n-gen)
              (ttl-hit? . ,(gen-req-ttl-hit? req)))))))

(def (admit-req! st req)
  (let* ((tok (server-state-tok st))
         (model (server-state-model st))
         (arena (server-state-arena st))
         (radix (server-state-radix st))
         (V (c-kont-model-vocab-size model))
         (max-blks (fx+ (fxquotient (fx+ (server-state-max-seq-len st)
                                         (server-state-tokens-per-block st) -1)
                                    (server-state-tokens-per-block st))
                        2))
         (ban (gen-req-ban-substr req))
         (sid (gen-req-session-id req))
         (now (now-ms))
         (reused (and sid (hash-get (server-state-session-seqs st) sid))))
    (when (and ban (string? ban) (fx> (string-length ban) 0))
      (let ((bs (c-kont-bitset-create V)))
        (c-kont-bitset-set-all bs)
        (c-kont-tok-filter-bitset-ban-substr tok bs ban)
        (set! (gen-req-bitset req) bs)
        (atomic-fxbox-fetch-add! (server-state-bitset-guards st) 1 (memory-order relaxed))))
    (if (and reused
             (fx= (cdr reused) (gen-req-plen req))
             (fx>= (c-kont-radix-lookup radix (gen-req-phash req) now) 0))
      (begin
        (set! (gen-req-ttl-hit? req) #t)
        (set! (gen-req-seq req) (c-kont-seq-fork (car reused)))
        (set! (gen-req-prefill-pos req) (max 0 (fx- (gen-req-plen req) 1)))
        (atomic-fxbox-fetch-add! (server-state-ttl-hits st) 1 (memory-order relaxed)))
      (begin
        (set! (gen-req-seq req) (c-kont-seq-create arena max-blks))
        (set! (gen-req-prefill-pos req) 0)))
    #t))

(def (maybe-pin-radix-ttl! st req)
  (let ((sid (gen-req-session-id req))
        (ttl (gen-req-tool-ttl-ms req)))
    (when (and sid ttl (fx> ttl 0) (not (gen-req-ttl-hit? req)))
      (let ((bid (c-kont-seq-block-at (gen-req-seq req) 0)))
        (when (fx>= bid 0)
          (let ((now (now-ms))
                (radix (server-state-radix st)))
            (c-kont-radix-insert radix (gen-req-phash req) bid now)
            (c-kont-radix-pin-ttl radix (gen-req-phash req) now ttl)
            (let ((old (hash-get (server-state-session-seqs st) sid)))
              (when old (c-kont-seq-release-all (car old))))
            (hash-put! (server-state-session-seqs st) sid
                       (cons (c-kont-seq-fork (gen-req-seq req)) (gen-req-plen req)))
            (atomic-fxbox-fetch-add! (server-state-ttl-pins st) 1 (memory-order relaxed))))))))

(def (scheduler-loop! st)
  (let ((active '())
        (prefill-rr 0)
        (eos (c-kont-tok-eos-id (server-state-tok st)))
        (tok (server-state-tok st))
        (mctx (server-state-mctx st))
        (bctx (server-state-bctx st))
        (max-b (server-state-max-batch st))
        (max-len (server-state-max-seq-len st))
        (pchunk (server-state-prefill-chunk st)))
    (let loop ()
      ;; 1. Admit pending requests (wait on condvar if completely idle)
      (mutex-lock! (server-state-q-mutex st))
      (when (and (null? active) (null? (server-state-pending-reqs st)))
        (mutex-unlock! (server-state-q-mutex st) (server-state-q-cv st))
        (mutex-lock! (server-state-q-mutex st)))
      (let ((now (now-ms))
            (still-pending '()))
        (for-each
          (lambda (r)
            (let ((dl (gen-req-deadline-ms r)))
              (cond
               ((req-cancelled-now? r)
                (atomic-fxbox-fetch-add! (server-state-queued-reqs st) -1 (memory-order relaxed))
                (finish-req! st r 'cancelled))
               ((and dl (fx>= now dl))
                (atomic-fxbox-fetch-add! (server-state-queued-reqs st) -1 (memory-order relaxed))
                (finish-req! st r 'timeout))
               ((fx>= (gen-req-plen r) max-len)
                (atomic-fxbox-fetch-add! (server-state-queued-reqs st) -1 (memory-order relaxed))
                (finish-req! st r 'oom))
               ((fx< (length active) max-b)
                (atomic-fxbox-fetch-add! (server-state-queued-reqs st) -1 (memory-order relaxed))
                (admit-req! st r)
                (set! active (append active (list r))))
               (else
                (set! still-pending (append still-pending (list r)))))))
          (server-state-pending-reqs st))
        (set! (server-state-pending-reqs st) still-pending))
      (mutex-unlock! (server-state-q-mutex st))

      ;; 2. Sweep active requests for cancellation or timeout BEFORE GPU dispatch
      (let ((now (now-ms))
            (survivors '()))
        (for-each
          (lambda (r)
            (let ((dl (gen-req-deadline-ms r)))
              (cond
               ((req-cancelled-now? r) (finish-req! st r 'cancelled))
               ((and dl (fx>= now dl)) (finish-req! st r 'timeout))
               (else (set! survivors (cons r survivors))))))
          active)
        (set! active (reverse survivors)))
      (atomic-fxbox-set! (server-state-active-reqs st) (length active) (memory-order release))

      ;; 3. Advance one chunked causal prefill slice (round-robin among prefilling reqs)
      ;;    so short prompts finish prefill rapidly and long prompts never starve decode!
      (let ((prefillers (let lp ((xs active) (acc '()))
                          (if (null? xs) (reverse acc)
                            (let ((r (car xs)))
                              (lp (cdr xs)
                                  (if (fx< (gen-req-prefill-pos r) (fx- (gen-req-plen r) 1))
                                    (cons r acc)
                                    acc)))))))
        (when (pair? prefillers)
          (let* ((idx (modulo prefill-rr (length prefillers)))
                 (r (list-ref prefillers idx))
                 (ppos (gen-req-prefill-pos r))
                 (rem (fx- (fx- (gen-req-plen r) 1) ppos))
                 (cnt (min pchunk rem)))
            (set! prefill-rr (fx+ prefill-rr 1))
            (when (fx> cnt 0)
              (c-kont-batch-reset bctx)
              (let fill ((i 0))
                (when (fx< i cnt)
                  (c-kont-batch-push-unmasked
                    bctx (gen-req-seq r) (fx+ ppos i) (vector-ref (gen-req-pvec r) (fx+ ppos i)))
                  (fill (fx+ i 1))))
              (let ((ran (c-kont-metal-batch-exec-ex mctx bctx 1 0)))
                (if (fx= ran cnt)
                  (set! (gen-req-prefill-pos r) (fx+ ppos cnt))
                  (begin
                    (set! active (remove-eq r active))
                    (finish-req! st r 'oom))))))))

      ;; 4. Coalesced decode + final-prompt-token wave across ALL ready active requests
      (let ((ready (let lp ((xs active) (acc '()))
                     (if (null? xs) (reverse acc)
                       (let ((r (car xs)))
                         (lp (cdr xs)
                             (if (fx>= (gen-req-prefill-pos r) (fx- (gen-req-plen r) 1))
                               (cons r acc)
                               acc)))))))
        (when (pair? ready)
          (c-kont-batch-reset bctx)
          (let ((wave '()))
            (for-each
              (lambda (r)
                (let* ((first-step? (fx< (gen-req-prefill-pos r) (gen-req-plen r)))
                       (pos (if first-step?
                              (fx- (gen-req-plen r) 1)
                              (fx+ (gen-req-plen r) (gen-req-decode-step r) -1)))
                       (in-tok (if first-step?
                                 (vector-ref (gen-req-pvec r) (fx- (gen-req-plen r) 1))
                                 (gen-req-last-tok r)))
                       (bs (gen-req-bitset r)))
                  (if (fx>= pos max-len)
                    (begin
                      (set! active (remove-eq r active))
                      (finish-req! st r 'length))
                    (begin
                      (if bs
                        (c-kont-batch-push bctx (gen-req-seq r) pos in-tok bs)
                        (c-kont-batch-push-unmasked bctx (gen-req-seq r) pos in-tok))
                      (set! wave (cons (cons r first-step?) wave))))))
              ready)
            (let* ((ordered-wave (reverse wave))
                   (wlen (length ordered-wave)))
              (when (fx> wlen 0)
                (let ((ran (c-kont-metal-batch-exec-ex mctx bctx 1 1)))
                  (if (not (fx= ran wlen))
                    (for-each
                      (lambda (pair)
                        (let ((r (car pair)))
                          (set! active (remove-eq r active))
                          (finish-req! st r 'oom)))
                      ordered-wave)
                    (let res-loop ((idx 0) (ws ordered-wave))
                      (when (pair? ws)
                        (let* ((r (caar ws))
                               (first-step? (cdar ws))
                               (nt (c-kont-batch-result-token bctx idx)))
                          (when first-step?
                            (set! (gen-req-prefill-pos r) (gen-req-plen r))
                            (maybe-pin-radix-ttl! st r))
                          (cond
                           ((req-cancelled-now? r)
                            (set! active (remove-eq r active))
                            (finish-req! st r 'cancelled))
                           ((fx= nt eos)
                            (set! active (remove-eq r active))
                            (finish-req! st r 'stop))
                           (else
                            (set! (gen-req-gen-ids r) (cons nt (gen-req-gen-ids r)))
                            (set! (gen-req-last-tok r) nt)
                            (set! (gen-req-decode-step r) (fx+ (gen-req-decode-step r) 1))
                            (when (gen-req-stream? r)
                              (req-push-event! r (cons 'token (c-kont-tok-decode-piece tok nt))))
                            (when (fx>= (gen-req-decode-step r) (gen-req-max-tokens r))
                              (set! active (remove-eq r active))
                              (finish-req! st r 'length)))))
                        (res-loop (fx+ idx 1) (cdr ws)))))))))))

      (atomic-fxbox-set! (server-state-active-reqs st) (length active) (memory-order release))
      (loop))))

(def (encode-prompt-safe! st prompt-str)
  (mutex-lock! (server-state-tok-mutex st))
  (let ((res (with-catch
               (lambda (e)
                 (mutex-unlock! (server-state-tok-mutex st))
                 (raise e))
               (lambda () (encode-to-vector (server-state-tok st) prompt-str)))))
    (mutex-unlock! (server-state-tok-mutex st))
    res))

(def (submit-and-serve! st port is-chat? req-id prompt-str max-toks stream? ban-substr session-id tool-ttl-ms timeout-ms)
  (let* ((pvec (encode-prompt-safe! st prompt-str))
         (plen (max 1 (vector-length pvec)))
         (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector (c-kont-tok-eos-id (server-state-tok st)))))
         (dl (and timeout-ms (number? timeout-ms) (> timeout-ms 0)
                  (fx+ (now-ms) (inexact->exact (floor timeout-ms)))))
         (req (make-gen-req
                req-id pvec-safe plen (hash-bytes-fnv1a pvec-safe)
                (max 1 max-toks) ban-substr session-id tool-ttl-ms dl stream?
                (make-atomic-fxbox 0)
                #f #f 0 0 0 '() #f
                (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f)))
    (enqueue-request! st req)
    (if stream?
      (with-catch
        (lambda (_e)
          ;; Client disconnected mid-stream: signal immediate COW KV cancellation!
          (req-cancel! req)
          (void))
        (lambda ()
          (send-sse-headers port)
          (let sloop ()
            (let ((ev (req-pop-event! req)))
              (when ev
                (cond
                 ((eq? (car ev) 'token)
                  (send-sse-chunk port req-id (cdr ev))
                  (sloop))
                 ((eq? (car ev) 'done)
                  (send-sse-done port))))))))
      (let wait-done ()
        (let ((ev (req-pop-event! req)))
          (cond
           ((not ev) (send-http-json port "500 Internal Server Error" "{\"error\":\"aborted\"}"))
           ((eq? (car ev) 'done)
            (let* ((info (cdr ev))
                   (reason (cdr (assq 'reason info)))
                   (text (cdr (assq 'text info)))
                   (n-gen (cdr (assq 'n-gen info)))
                   (ttl-hit? (cdr (assq 'ttl-hit? info))))
              (cond
               ((eq? reason 'timeout)
                (send-http-json port "504 Gateway Timeout"
                  (string-append "{\"error\":\"request_timeout\",\"partial_tokens\":" (number->string n-gen) "}")))
               ((eq? reason 'oom)
                (send-http-json port "503 Service Unavailable"
                  "{\"error\":\"kv_arena_exhausted_or_seq_too_long\"}"))
               (is-chat?
                (send-http-json port "200 OK"
                  (string-append "{\"id\":" (json-escape req-id)
                                 ",\"object\":\"chat.completion\",\"model\":" (json-escape (server-state-model-name st))
                                 ",\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":" (json-escape text)
                                 "},\"finish_reason\":" (json-escape (symbol->string reason)) "}]"
                                 ",\"usage\":{\"prompt_tokens\":" (number->string plen)
                                 ",\"completion_tokens\":" (number->string n-gen)
                                 ",\"total_tokens\":" (number->string (fx+ plen n-gen)) "}"
                                 ",\"kontinuum\":{\"radix_ttl_hit\":" (if ttl-hit? "true" "false")
                                 ",\"batch_invariant_0ulp\":true}}")))
               (else
                (send-http-json port "200 OK"
                  (string-append "{\"id\":" (json-escape req-id)
                                 ",\"object\":\"text_completion\",\"model\":" (json-escape (server-state-model-name st))
                                 ",\"choices\":[{\"index\":0,\"text\":" (json-escape text)
                                 ",\"finish_reason\":" (json-escape (symbol->string reason)) "}]"
                                 ",\"usage\":{\"prompt_tokens\":" (number->string plen)
                                 ",\"completion_tokens\":" (number->string n-gen)
                                 ",\"total_tokens\":" (number->string (fx+ plen n-gen)) "}}"))))))
           (else (wait-done))))))))

(def (handle-connection st port)
  (with-catch
    (lambda (e)
      (with-catch (lambda (_) (void))
        (lambda ()
          (send-http-json port "500 Internal Server Error"
            (string-append "{\"error\":" (json-escape (call-with-output-string (lambda (p) (display-exception e p)))) "}"))))
      (with-catch (lambda (_) (void)) (lambda () (close-port port))))
    (lambda ()
      (let-values (((method path body) (read-http-request port)))
        (cond
         ((not method) (void))
         ((string=? path "/health")
          (send-http-json port "200 OK"
            (string-append "{\"status\":\"ok\",\"engine\":\"kontinuum\",\"backend\":\"metal\","
                           "\"device\":" (json-escape (c-kont-metal-device-name)) ","
                           "\"model\":" (json-escape (server-state-model-name st)) ","
                           "\"continuous_batching\":true,"
                           "\"max_batch\":" (number->string (server-state-max-batch st)) ","
                           "\"max_seq_len\":" (number->string (server-state-max-seq-len st)) ","
                           "\"zero_copy_cow\":true,\"batch_invariant_0ulp\":true}")))
         ((string=? path "/v1/models")
          (send-http-json port "200 OK"
            (string-append "{\"object\":\"list\",\"data\":[{\"id\":"
                           (json-escape (server-state-model-name st))
                           ",\"object\":\"model\",\"owned_by\":\"kontinuum\"}]}")))
         ((string=? path "/metrics")
          (let ((rss-kb (c-kont-process-rss-kb))
                (peak-rss-kb (c-kont-process-peak-rss-kb))
                (arena (server-state-arena st)))
            (send-http-json port "200 OK"
              (string-append "{\"requests_served\":" (number->string (atomic-fxbox-ref (server-state-reqs-served st) (memory-order acquire)))
                             ",\"active_requests\":" (number->string (atomic-fxbox-ref (server-state-active-reqs st) (memory-order acquire)))
                             ",\"queued_requests\":" (number->string (atomic-fxbox-ref (server-state-queued-reqs st) (memory-order acquire)))
                             ",\"cancelled_requests\":" (number->string (atomic-fxbox-ref (server-state-reqs-cancelled st) (memory-order acquire)))
                             ",\"timed_out_requests\":" (number->string (atomic-fxbox-ref (server-state-reqs-timed-out st) (memory-order acquire)))
                             ",\"oom_rejected_requests\":" (number->string (atomic-fxbox-ref (server-state-reqs-oom st) (memory-order acquire)))
                             ",\"tokens_generated\":" (number->string (atomic-fxbox-ref (server-state-toks-generated st) (memory-order acquire)))
                             ",\"live_cow_slabs\":" (number->string (c-kont-arena-live-blocks arena))
                             ",\"peak_cow_slabs\":" (number->string (c-kont-arena-peak-live-blocks arena))
                             ",\"cow_copy_blocks\":" (number->string (c-kont-arena-cow-copy-blocks arena))
                             ",\"cow_copy_bytes\":" (number->string (c-kont-arena-cow-copy-bytes arena))
                             ",\"radix_ttl_hits\":" (number->string (atomic-fxbox-ref (server-state-ttl-hits st) (memory-order acquire)))
                             ",\"radix_ttl_pins\":" (number->string (atomic-fxbox-ref (server-state-ttl-pins st) (memory-order acquire)))
                             ",\"semantic_bitset_guards\":" (number->string (atomic-fxbox-ref (server-state-bitset-guards st) (memory-order acquire)))
                             ",\"rss_kb\":" (number->string rss-kb)
                             ",\"peak_rss_kb\":" (number->string peak-rss-kb) "}"))))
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
                 (timeout-ms (hash-get obj "timeout_ms"))
                 (req-id (string-append "kont-" (number->string (now-ms)))))
            (submit-and-serve! st port is-chat? req-id prompt-str max-toks stream?
                               ban-substr session-id tool-ttl-ms timeout-ms)))
         (else
          (send-http-json port "404 Not Found" "{\"error\":\"not found\"}"))))
      (with-catch (lambda (_) (void)) (lambda () (close-port port))))))

(def (detect-model-name model-dir)
  (cond
   ((string-contains? model-dir "3B") "Qwen/Qwen2.5-3B-Instruct")
   ((string-contains? model-dir "1.5B") "Qwen/Qwen2.5-1.5B-Instruct")
   (else "Qwen/Qwen2.5-0.5B-Instruct")))

(def (main . _args)
  (let* ((port-num (env-int "KONTINUUM_PORT" 8080))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
         (use-q4? (equal? (getenv "KONTINUUM_QUANT" "q4") "q4"))
         (max-seq-len (env-int "KONTINUUM_MAX_SEQ_LEN" 4096))
         (max-batch (env-int "KONTINUUM_MAX_BATCH" 16))
         (tpb (env-int "KONTINUUM_TOKENS_PER_BLOCK" 16))
         (arena-blocks (env-int "KONTINUUM_ARENA_BLOCKS" 1024))
         (prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK" 64))
         (gpu-batch (max max-batch prefill-chunk))
         (tok-path (string-append model-dir "/tokenizer.json"))
         (model-name (detect-model-name model-dir)))
    (unless (= (c-kont-metal-available) 1) (error "Metal GPU backend unavailable"))
    (displayln "=== Kontinuum Continuous-Batching True-SMP Metal Inference Server ===")
    (displayln "  Loading " model-name " (" (if use-q4? "Q4_0" "FP16") ") from " model-dir
               " | max_batch=" max-batch " prefill_chunk=" prefill-chunk " max_seq=" max-seq-len " arena_blocks=" arena-blocks " tpb=" tpb)
    (let* ((t0 (now-s))
           (tok (c-kont-tok-load tok-path))
           (model (if use-q4?
                    (c-kont-model-load-hf-dir-q4 model-dir tpb)
                    (c-kont-model-load-hf-dir model-dir tpb)))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (arena (c-kont-arena-create arena-blocks kv-bytes))
           (mctx (c-kont-metal-ctx-create model arena gpu-batch max-seq-len))
           (bctx (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (radix (c-kont-radix-create arena 256))
           (st (make-server-state
                 model-name model tok arena mctx bctx radix
                 max-batch max-seq-len arena-blocks tpb prefill-chunk
                 (make-hash-table)
                 (make-mutex 'kont-tok)
                 (make-mutex 'kont-q) (make-condition-variable 'kont-q) '()
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0)))
           (srv (open-tcp-server (list server-address: "127.0.0.1" port-number: port-num reuse-address: #t))))
      (thread-start! (make-thread (lambda () (scheduler-loop! st)) 'kont-gpu-sched))
      (displayln "  READY on http://127.0.0.1:" port-num
                 " | GPU: " (c-kont-metal-device-name)
                 " | RSS: " (quotient (c-kont-process-rss-kb) 1024) " MB"
                 " | Loaded in " (inexact->exact (round (* (- (now-s) t0) 1000.0))) " ms")
      (force-output)
      (let accept-loop ()
        (let ((client (read srv)))
          (thread-start! (make-thread (lambda () (handle-connection st client))))
          (accept-loop))))))
