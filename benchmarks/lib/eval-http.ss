;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Pure-Gerbil Live Evaluation HTTP/SSE & Telemetry Library.
;;; Built directly on upstream Gerbil v0.19 Standard Library primitives:
;;;   - `:std/net/http/client` (HTTP/1.1 framing, headers, chunked decoding)
;;;   - `:std/io` (`BufferedReader-read-line-utf8` for live SSE timestamping)
;;;   - `:std/os/signal` (`kill` / `SIGTERM`, zero `/bin/kill` subprocess)
;;;   - `:std/misc/process` (`run-process` for host load telemetry)
;;;   - `:std/string/misc` (`string-trim`) & Gerbil Core (`list-sort`, `hash-ref`)
;;;   - `:std/sync/wg` (structured concurrency workgroup)

(import :std/encoding/json
        :std/net/http/client
        :std/net/address
        :std/io
        :std/os/signal
        :std/misc/process
        :std/string/misc
        :std/sync/wg)

(export %json-opts
        json->string string->json
        now-ms r1 r2 r3 r4
        str-repeat hget hpath
        sort-nums percentile
        pick-free-port host-uptime kill-pid!
        http-json http-sse-frames http-sse-stream get-metrics
        wait-health launch-serve-env launch-serve-backend
        run-parallel)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (now-ms) (* (time->seconds (current-time)) 1000.0))
(def (r1 x) (/ (round (* x 10.0)) 10.0))
(def (r2 x) (/ (round (* x 100.0)) 100.0))
(def (r3 x) (/ (round (* x 1000.0)) 1000.0))
(def (r4 x) (/ (round (* x 10000.0)) 10000.0))

(def (str-repeat s n)
  (let lp ((k n) (acc '()))
    (if (<= k 0) (apply string-append acc) (lp (- k 1) (cons s acc)))))

(def (hget h k (default #f))
  (if (hash-table? h) (hash-ref h k default) default))

(def (hpath h . keys)
  (let lp ((cur h) (ks keys))
    (cond ((null? ks) cur)
          ((not (hash-table? cur)) #f)
          (else (lp (hash-get cur (car ks)) (cdr ks))))))

(def (sort-nums xs)
  (list-sort < xs))

(def (percentile sorted-xs pct)
  (if (null? sorted-xs)
    0.0
    (let* ((n (length sorted-xs))
           (idx (min (- n 1) (max 0 (inexact->exact (floor (* (/ pct 100.0) (- n 1))))))))
      (list-ref sorted-xs idx))))

(def (pick-free-port)
  (let* ((srv (open-tcp-server (list server-address: "127.0.0.1" port-number: 0)))
         (port (socket-info-port-number (tcp-server-socket-info srv))))
    (close-port srv)
    port))

(def (host-uptime)
  (with-catch (lambda (_e) "unknown")
    (lambda () (string-trim (run-process '("/usr/bin/uptime"))))))

(def (kill-pid! pid)
  (with-catch void (lambda () (kill pid SIGTERM))))

(def (parse-extra-header h)
  (cond
   ((pair? h) h)
   ((string? h)
    (let* ((n (string-length h))
           (colon (let lp ((i 0))
                    (cond ((>= i n) #f)
                          ((char=? (string-ref h i) #\:) i)
                          (else (lp (+ i 1)))))))
      (if colon
        (cons (string-trim (substring h 0 colon))
              (string-trim (substring h (+ colon 1) n)))
        (cons h ""))))
   (else (cons "" ""))))

(def (http-json port method path (payload #f) (extra-headers '()))
  (let* ((url (string-append "http://127.0.0.1:" (number->string port) path))
         (body-u8 (if payload (string->utf8 (json->string payload)) '#u8()))
         (base-hdrs (if payload
                      '(("Content-Type" . "application/json")
                        ("Connection" . "close"))
                      '(("Connection" . "close"))))
         (hdrs (append base-hdrs (map parse-extra-header extra-headers)))
         (req (cond
               ((string=? method "GET")    (http-get url headers: hdrs))
               ((string=? method "POST")   (http-post url headers: hdrs body: body-u8))
               ((string=? method "DELETE") (http-delete url headers: hdrs))
               (else (error "unsupported HTTP method" method))))
         (status (Request-status req))
         (body (utf8->string (Request-content req)))
         (parsed (with-catch (lambda (_e) (hash ("raw" body)))
                   (lambda ()
                     (if (> (string-length body) 0)
                       (string->json body %json-opts)
                       (hash))))))
    (values status parsed)))

(def (parse-http-status-line line)
  (if (not (string? line))
    0
    (let* ((n (string-length line))
           (sp1 (let lp ((i 0))
                  (cond ((>= i n) #f)
                        ((char=? (string-ref line i) #\space) i)
                        (else (lp (+ i 1))))))
           (sp2 (and sp1
                     (let lp ((i (+ sp1 1)))
                       (cond ((>= i n) n)
                             ((char=? (string-ref line i) #\space) i)
                             (else (lp (+ i 1))))))))
      (if (and sp1 sp2 (> sp2 (+ sp1 1)))
        (or (string->number (substring line (+ sp1 1) sp2)) 0)
        0))))

;; Pure-Gerbil `:std/io` HTTP/1.1 SSE Frame Client (shared by E2E tests and live benchmarks).
;; Returns `(values status-code frames-list saw-done?)`.
(def (http-sse-frames port path payload)
  (let* ((body-u8 (string->utf8 (json->string payload)))
         (req-str (string-append
                    "POST " path " HTTP/1.1\r\n"
                    "Host: 127.0.0.1:" (number->string port) "\r\n"
                    "Connection: close\r\n"
                    "Content-Type: application/json\r\n"
                    "Content-Length: " (number->string (u8vector-length body-u8)) "\r\n\r\n"))
         (sock (tcp-connect (make-InetAddress localhost4 port)))
         (wtr (open-buffered-writer (StreamSocket-writer sock)))
         (rdr (open-buffered-reader (StreamSocket-reader sock)))
         (status 0)
         (frames '())
         (saw-done? #f))
    (try
      (BufferedWriter-write wtr (string->utf8 req-str))
      (BufferedWriter-write wtr body-u8)
      (BufferedWriter-flush wtr)
      (let ((status-ln (BufferedReader-read-line-utf8 rdr)))
        (set! status (parse-http-status-line status-ln)))
      (let hdr-lp ()
        (let ((ln (BufferedReader-read-line-utf8 rdr)))
          (when (and (string? ln) (> (string-length (string-trim ln)) 0))
            (hdr-lp))))
      (let sse-lp ()
        (let ((ln (BufferedReader-read-line-utf8 rdr)))
          (unless (eof-object? ln)
            (let ((clean (string-trim ln)))
              (cond
               ((string=? clean "data: [DONE]") (set! saw-done? #t))
               ((and (>= (string-length clean) 6)
                     (string=? (substring clean 0 6) "data: "))
                (let ((d (substring clean 6 (string-length clean))))
                  (with-catch void
                    (lambda ()
                      (set! frames (cons (string->json d %json-opts) frames))))))))
            (sse-lp))))
      (values status (reverse frames) saw-done?)
      (finally
        (with-catch void (lambda () (BufferedReader-close rdr)))
        (with-catch void (lambda () (BufferedWriter-close wtr)))
        (with-catch void (lambda () (StreamSocket-close sock)))))))

;; Live SSE Streaming Client: uses upstream `:std/io` (`tcp-connect` + `BufferedReader-read-line-utf8`)
;; directly on the TCP stream rather than `:std/net/http/client`'s `open-chunked-reader`,
;; because upstream `std/net/http/common/chunked.ss:67` loops until filling the full 4 KB
;; buffer (or EOF) before returning, which would collapse live per-token SSE TTFT/ITL timing.
(def (http-sse-stream port path payload)
  (let* ((body-u8 (string->utf8 (json->string payload)))
         (req-str (string-append
                    "POST " path " HTTP/1.1\r\n"
                    "Host: 127.0.0.1:" (number->string port) "\r\n"
                    "Connection: close\r\n"
                    "Content-Type: application/json\r\n"
                    "Content-Length: " (number->string (u8vector-length body-u8)) "\r\n\r\n"))
         (t-start (now-ms))
         (sock (tcp-connect (make-InetAddress localhost4 port)))
         (wtr (open-buffered-writer (StreamSocket-writer sock)))
         (rdr (open-buffered-reader (StreamSocket-reader sock)))
         (tok-times '())
         (pieces '())
         (logits-hash #f))
    (try
      (BufferedWriter-write wtr (string->utf8 req-str))
      (BufferedWriter-write wtr body-u8)
      (BufferedWriter-flush wtr)
      ;; Consume HTTP status & headers line by line.
      (let hdr-lp ()
        (let ((ln (BufferedReader-read-line-utf8 rdr)))
          (when (and (string? ln) (> (string-length (string-trim ln)) 0))
            (hdr-lp))))
      ;; Stream SSE lines immediately as each token chunk arrives off the wire.
      (let sse-lp ()
        (let ((ln (BufferedReader-read-line-utf8 rdr)))
          (unless (eof-object? ln)
            (let ((clean (string-trim ln)))
              (when (and (>= (string-length clean) 6)
                         (string=? (substring clean 0 6) "data: "))
                (let ((d (substring clean 6 (string-length clean))))
                  (unless (string=? d "[DONE]")
                    (let ((obj (with-catch (lambda (_e) #f)
                                 (lambda () (string->json d %json-opts)))))
                      (when (hash-table? obj)
                        (let* ((chs (hget obj "choices"))
                               (txt (and (pair? chs)
                                         (or (hpath (car chs) "delta" "content")
                                             (hget (car chs) "text"))))
                               (kmeta (hget obj "kontinuum")))
                          (when (and (string? txt) (> (string-length txt) 0))
                            (set! tok-times (cons (now-ms) tok-times))
                            (set! pieces (cons txt pieces)))
                          (when (hash-table? kmeta)
                            (let ((lh (hget kmeta "logits_chain_fnv64")))
                              (when (string? lh) (set! logits-hash lh)))))))))))
            (sse-lp))))
      (let* ((ts (reverse tok-times))
             (ttft (if (pair? ts) (- (car ts) t-start) 0.0))
             (itls (let lp ((xs ts) (acc '()))
                     (if (or (null? xs) (null? (cdr xs)))
                       (reverse acc)
                       (lp (cdr xs) (cons (- (cadr xs) (car xs)) acc)))))
             (text (apply string-append (reverse pieces)))
             (wall (- (now-ms) t-start)))
        (hash ("wall_ms" wall) ("ttft_ms" ttft) ("itls" itls)
              ("n_chunks" (length ts)) ("text" text) ("logits" logits-hash)))
      (finally
        (with-catch void (lambda () (BufferedReader-close rdr)))
        (with-catch void (lambda () (BufferedWriter-close wtr)))
        (with-catch void (lambda () (StreamSocket-close sock)))))))

(def (get-metrics port)
  (let-values (((st m) (http-json port "GET" "/metrics" #f)))
    (unless (= st 200) (error "GET /metrics failed" st))
    m))

(def (wait-health port proc (timeout-s 180))
  (let ((deadline (+ (time->seconds (current-time)) timeout-s)))
    (let lp ()
      (if (> (time->seconds (current-time)) deadline)
        (begin
          (when proc (kill-pid! (process-pid proc)))
          (let ((out (if proc
                       (with-catch (lambda (_e) "") (lambda () (read-line proc #f)))
                       "")))
            (error "server health timeout" port out)))
        (let ((ok (with-catch (lambda (_e) #f)
                    (lambda ()
                      (let-values (((st body) (http-json port "GET" "/health" #f)))
                        (and (= st 200) (equal? (hget body "status") "ok")))))))
          (if ok #t (begin (thread-sleep! 0.15) (lp))))))))

(def (launch-serve-backend serve-bin port model-dir dtype backend arena-blocks max-seq
                           (extra-env '()) (timeout-s 180))
  (let* ((base-env
           (list (string-append "KONTINUUM_PORT=" (number->string port))
                 (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                 (string-append "KONTINUUM_DTYPE=" dtype)
                 "KONTINUUM_FORMAT=auto"
                 (string-append "KONTINUUM_BACKEND=" backend)
                 "KONTINUUM_MAX_BATCH=16"
                 (string-append "KONTINUUM_MAX_SEQ_LEN=" (number->string max-seq))
                 "KONTINUUM_PREFILL_CHUNK=64"
                 "KONTINUUM_PREFILL_CHUNK_MAX=256"
                 (string-append "KONTINUUM_ARENA_BLOCKS=" (number->string arena-blocks))
                 "PATH=/usr/bin:/bin:/opt/homebrew/bin"))
         (proc (open-process
                 (list path: serve-bin
                       arguments: '("-:p8,max-heap=2G")
                       environment: (append base-env extra-env)
                       stdout-redirection: #t
                       stderr-redirection: #t))))
    (wait-health port proc timeout-s)
    proc))

(def (launch-serve-env serve-bin port model-dir dtype arena-blocks max-seq
                       (extra-env '()) (timeout-s 180))
  (launch-serve-backend serve-bin port model-dir dtype "metal" arena-blocks max-seq extra-env timeout-s))

;; Execute a list of thunks concurrently via upstream `:std/sync/wg` workgroup,
;; returning their results in exact input order.
(def (run-parallel thunks)
  (if (null? thunks)
    '()
    (let* ((n (length thunks))
           (out (make-vector n #f))
           (wg (make-wg n)))
      (let lp ((i 0) (ts thunks))
        (unless (null? ts)
          (let ((idx i) (fn (car ts)))
            (wg-add! wg (lambda () (vector-set! out idx (fn)))))
          (lp (+ i 1) (cdr ts))))
      (wg-wait! wg)
      (vector->list out))))
