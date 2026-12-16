;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical OpenAI HTTP/1.1 + SSE Gateway Entrypoint for `Server.delimited-control`
;;; (`server/delimited-control/serve.ss`).
;;;   - Single unified `serve` lifecycle for both AOT (`kontinuum gateway`) and dev (`gxi`):
;;;     1. Spawns the `0-MB-GPU`-isolated Worker (`moe-worker-main`) in parallel,
;;;        binds HTTP port `hport`, awaits `MOE_WORKER_READY`, and arms the
;;;        zero-polling parent-pipe EOF watchdog (`'A'`).
;;;     2. Emits `KONTINUUM_OPENAI_SSE_READY` and serves `GET /health` immediately
;;;        while single-flight preloading the full route plane (`cli` + `http-sse`)
;;;        on a background thread (`atomic-box-get-or-init!`). In AOT binaries
;;;        (`kontinuum.ss`), `(hash-key? __modules ...)` hits in O(1).
;;;     3. Dispatches all routes through `http-sse`'s canonical handlers (zero
;;;        port re-bind, zero dropped connections, zero GPU imports in Coordinator).

(import :std/sync/atomic
        :std/sync/completion
        :std/encoding/json
        :std/cli/getopt
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/algorithms/chat-turn-lifecycle-policy +worker-pipe-arm-byte+)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-processor-count host-process-command-line host-process-spawn)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-path-expand host-transport-open-tcp-server)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-displayln host-console-flush-stdout!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address host-models-root host-port-close!
                 host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  parse-delimited-serve-args
  run-delimited-serve!
  main
  serve-fault-count
  reset-serve-fault-count!)

(def +cli-mod+ "tao3k/kontinuum/server/delimited-control/cli")

(def *serve-faults* (make-atomic-fxbox 0))
(def (serve-fault-count) => :fixnum
  (atomic-fxbox-ref *serve-faults* (memory-order acquire)))
(def (reset-serve-fault-count!) => :void
  (atomic-fxbox-set! *serve-faults* 0 (memory-order release))
  (void))
(def (%record-serve-fault! _e)
  (atomic-fxbox-fetch-add! *serve-faults* 1 (memory-order relaxed))
  (void))
(def (%record-serve-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *serve-faults* 1 (memory-order relaxed))
  #f)

(def (%ascii-downcase (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%trim-l (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (and (fx< i n) (or (char=? (string-ref s i) #\space) (char=? (string-ref s i) #\tab)))
        (lp (fx+ i 1))
        (substring s i n)))))

(def (%read-exact-str conn (n : :fixnum)) => :string
  (if (fx<= n 0)
    ""
    (let ((buf (make-u8vector n 0)))
      (let lp ((got 0))
        (if (fx>= got n)
          (utf8->string buf)
          (let ((k (host-port-read-subu8vector! buf got n conn)))
            (if (or (not (fixnum? k)) (fx<= k 0))
              (utf8->string (subu8vector buf 0 got))
              (lp (fx+ got k)))))))))

(def (%read-ascii-line conn)
  (let lp ((acc '()))
    (let ((b (read-u8 conn)))
      (cond
        ((eof-object? b)
         (if (null? acc) #!eof (utf8->string (list->u8vector (reverse acc)))))
        ((fx= b 10)
         (let ((bytes (if (and (pair? acc) (fx= (car acc) 13)) (cdr acc) acc)))
           (utf8->string (list->u8vector (reverse bytes)))))
        (else (lp (cons b acc)))))))

(def (%read-http-req conn)
  (let ((rl (%read-ascii-line conn)))
    (if (or (eof-object? rl) (not (string? rl)))
      #f
      (let ((req-line rl))
        (let lp ((clen 0) (auth ""))
          (let ((ln (%read-ascii-line conn)))
            (cond
              ((or (eof-object? ln) (not (string? ln)))
               (list req-line "" auth))
              ((fx= (string-length ln) 0)
               (list req-line (%read-exact-str conn clen) auth))
              (else
               (let ((sl (%ascii-downcase ln)))
                 (cond
                   ((string-prefix? "content-length:" sl)
                    (let ((v (string->number (%trim-l (substring ln 15 (string-length ln))))))
                      (lp (if (and (fixnum? v) (fx>= v 0)) v clen) auth)))
                   ((string-prefix? "authorization:" sl)
                    (lp clen (%trim-l (substring ln 14 (string-length ln)))))
                   (else (lp clen auth))))))))))))

(def (%send-health! conn)
  (let* ((body (json->string
                 (hash ("status" "ok")
                       ("coord_gpu_mb" 0)
                       ("active_big_max" 1)
                       ("hibernated" #f))))
         (bu8  (string->utf8 body))
         (hdr  (string->utf8
                 (string-append
                   "HTTP/1.1 200 OK\r\n"
                   "Content-Type: application/json\r\n"
                   "Content-Length: " (number->string (u8vector-length bu8)) "\r\n"
                   "Connection: close\r\n\r\n"))))
    (host-port-write-subu8vector! hdr 0 (u8vector-length hdr) conn)
    (host-port-write-subu8vector! bu8 0 (u8vector-length bu8) conn)
    (force-output conn)))

(def (%health-req? (rl : :string)) => :boolean
  (or (string-prefix? "GET /health " rl)
      (string-prefix? "GET /health?" rl)))

(def (%resolve-worker-bin raw)
  (if (and (string? raw) (string-suffix? "gxtest" raw))
    (host-storage-path-expand "gxi" (path-directory raw))
    raw))

(def (%gxi-bin? bin)
  (and (string? bin)
       (let ((bn (path-strip-directory bin)))
         (or (string=? bn "gxi")
             (string=? bn "gxtest")
             (string-prefix? "gxi-" bn)))))

(def (%spawn-worker-proc! (wport : :fixnum))
  (let* ((bin    (%resolve-worker-bin (car (host-process-command-line))))
         (p-opt  (string-append "-:p" (number->string (fxmax 1 (host-os-port-processor-count)))))
         (argv   (if (%gxi-bin? bin)
                   (list p-opt "-e"
                         (string-append
                           "(begin "
                           "(load-module \"tao3k/kontinuum/server/idwr-mesh/moe-worker-main\") "
                           "((eval (quote tao3k/kontinuum/server/idwr-mesh/moe-worker-main#main)) \""
                           (number->string wport) "\"))"))
                   (list p-opt "worker" (number->string wport)))))
    (host-process-spawn bin argv stdin?: #t stdout?: #t stderr?: #f)))

(def (%await-worker-ready-and-arm! proc)
  (let wait-ready ()
    (let ((line (read-line proc)))
      (when (eof-object? line)
        (error "delimited-serve: worker exited before MOE_WORKER_READY"))
      (unless (string-prefix? "MOE_WORKER_READY" line)
        (wait-ready))))
  (with-catch %record-serve-fault!
    (lambda ()
      (let ((arm (make-u8vector 1 +worker-pipe-arm-byte+)))
        (host-port-write-subu8vector! arm 0 1 proc)
        (force-output proc)))))

(def (%load-gateway! hport wport worker-proc model-root g-arg q-arg)
  (unless (hash-key? __modules +cli-mod+)
    (load-module +cli-mod+))
  (let* ((mk-bound!  (eval 'tao3k/kontinuum/server/delimited-control/cli#make-bound-openai-sse-gateway!))
         (disp-conn! (eval 'tao3k/kontinuum/server/delimited-control/http-sse#dispatch-openai-sse-connection!))
         (disp-req!  (eval 'tao3k/kontinuum/server/delimited-control/http-sse#dispatch-openai-sse-parsed-request!)))
    (let-values (((gw sess close!) (mk-bound! hport wport worker-proc model-root g-arg q-arg)))
      (vector gw disp-conn! disp-req! close! sess))))

(def %serve-cli
  (getopt
    (option 'model-root "--model-root" default: #f)
    (option 'gemma-gguf "--gemma-gguf" default: #f)
    (option 'qwen-gguf  "--qwen-gguf"  default: #f)
    (rest-arguments 'rest)))

(def (parse-delimited-serve-args rest)
  (let* ((lead-port (and (pair? rest) (string->number (car rest))))
         (cli-args  (if (fixnum? lead-port) (cdr rest) rest))
         (opt       (getopt-parse %serve-cli cli-args))
         (pos       (or (hash-get opt 'rest) '()))
         (hport     (if (fixnum? lead-port)
                      lead-port
                      (let lp ((xs pos))
                        (cond
                          ((null? xs) 19440)
                          ((string->number (car xs)) => values)
                          (else (lp (cdr xs)))))))
         (mroot     (or (hash-get opt 'model-root) (host-models-root))))
    (values hport mroot (hash-get opt 'gemma-gguf) (hash-get opt 'qwen-gguf))))

(def (run-delimited-serve! (hport : :fixnum) (model-root : :string) g-arg q-arg)
  (let* ((wport       (fx+ hport 1))
         (worker-proc (%spawn-worker-proc! wport))
         (worker-rdy  (make-completion 'delimited-serve-worker-ready))
         (run-box     (make-atomic-fxbox 1))
         (gw-box      (make-atomic-box #f))
         (gw-gate     (make-completion-fifo-gate 'delimited-serve-gw-load))
         (done-cmp    (make-completion 'delimited-serve-shutdown))
         (ensure-gw!
           (lambda ()
             (or (atomic-box-ref gw-box (memory-order acquire))
                 (with-completion-fifo-gate gw-gate
                   (or (atomic-box-ref gw-box (memory-order acquire))
                       (begin
                         (completion-wait! worker-rdy)
                         (let ((loaded (%load-gateway! hport wport worker-proc model-root g-arg q-arg)))
                           (atomic-box-set! gw-box loaded (memory-order release))
                           loaded)))))))
         (srv         (host-transport-open-tcp-server
                        (list port-number: hport
                              local-address: (host-default-loopback-address)
                              reuse-address: #t
                              coalesce: #f)))
         (accept-rdy  (make-completion 'delimited-serve-accept-ready)))
    (try
      (host-thread-spawn/name 'delimited-serve-worker-arm
        (lambda ()
          (with-catch
            (lambda (e)
              (%record-serve-fault! e)
              (completion-try-post! worker-rdy #f))
            (lambda ()
              (%await-worker-ready-and-arm! worker-proc)
              (completion-try-post! worker-rdy #t)))))
      (host-thread-spawn/name (list 'kont-http-accept hport)
        (lambda ()
          (completion-try-post! accept-rdy #t)
          (let lp ()
            (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1)
              (let ((conn (with-catch %record-serve-fault-false! (lambda () (read srv)))))
                (when (and conn (port? conn))
                  (let ((full (atomic-box-ref gw-box (memory-order acquire))))
                    (if full
                      ((vector-ref full 1) (vector-ref full 0) conn)
                      (host-thread-spawn/name 'kont-http-req
                        (lambda ()
                          (let ((req (with-catch %record-serve-fault-false! (lambda () (%read-http-req conn)))))
                            (cond
                              ((not req)
                               (with-catch %record-serve-fault! (lambda () (host-port-close! conn))))
                              ((%health-req? (car req))
                               (try
                                 (%send-health! conn)
                                 (finally
                                   (with-catch %record-serve-fault! (lambda () (host-port-close! conn))))))
                              (else
                               (with-catch
                                 (lambda (e)
                                   (%record-serve-fault! e)
                                   (let* ((os   (open-output-string))
                                          (_    (display-exception e os))
                                          (body (json->string (hash ("error" (get-output-string os)))))
                                          (bu8  (string->utf8 body))
                                          (hdr  (string->utf8
                                                  (string-append
                                                    "HTTP/1.1 500 Internal Server Error\r\n"
                                                    "Content-Type: application/json\r\n"
                                                    "Content-Length: " (number->string (u8vector-length bu8)) "\r\n"
                                                    "Connection: close\r\n\r\n"))))
                                     (with-catch %record-serve-fault!
                                       (lambda ()
                                         (host-port-write-subu8vector! hdr 0 (u8vector-length hdr) conn)
                                         (host-port-write-subu8vector! bu8 0 (u8vector-length bu8) conn)
                                         (force-output conn)))
                                     (with-catch %record-serve-fault! (lambda () (host-port-close! conn)))))
                                 (lambda ()
                                   (let ((f (ensure-gw!)))
                                     ((vector-ref f 2) (vector-ref f 0) conn (car req) (cadr req) (caddr req)))))))))))))
                (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1)
                  (lp)))))))
      (completion-wait! accept-rdy)
      (host-console-displayln "KONTINUUM_OPENAI_SSE_READY http://" (host-default-loopback-address) ":" hport " (0 MB GPU Coordinator)")
      (host-console-flush-stdout!)
      (host-thread-spawn/name 'coordinator-gateway-preload
        (lambda ()
          (with-catch %record-serve-fault!
            (lambda () (ensure-gw!)))))
      (completion-wait! done-cmp)
      (finally
        (atomic-fxbox-set! run-box 0 (memory-order release))
        (with-catch %record-serve-fault! (lambda () (host-port-close! srv)))
        (let ((full (atomic-box-ref gw-box (memory-order acquire))))
          (if full
            (with-catch %record-serve-fault! (lambda () ((vector-ref full 3))))
            (with-catch %record-serve-fault! (lambda () (host-port-close! worker-proc)))))))))

(def (main . args)
  (let ((rest (if (and (pair? args) (string=? (car args) "serve")) (cdr args) args)))
    (let-values (((hport model-root g-arg q-arg) (parse-delimited-serve-args rest)))
      (run-delimited-serve! hport model-root g-arg q-arg))))
