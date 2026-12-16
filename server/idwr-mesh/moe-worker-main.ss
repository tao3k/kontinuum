;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Single-Active-Big-MoE `fast-rpc` Worker Entrypoint
;;; (`server/idwr-mesh/moe-worker-main.ss`, invoked via `kontinuum worker <port>`
;;; or compiled `gxi` dev `load-module`).
;;;   - Binds TCP `fast-rpc`, arms the zero-polling parent-pipe EOF watchdog, and
;;;     emits `MOE_WORKER_READY` in ~1s without eagerly `dlopen()`-ing 1,400+
;;;     heavy GPU/decode `.o1` modules on the critical boot path.
;;;   - Immediately preloads `remote-moe-worker` + `full-rt-rpc` on a single-flight
;;;     background thread (`atomic-box-get-or-init!`) while answering `STATS` /
;;;     `VM_TELEMETRY` / `SHUTDOWN` instantaneously. In AOT (`kontinuum.ss`),
;;;     `(hash-key? __modules ...)` hits in O(1) with zero dynamic loading.
;;;   - Zero idle GPU memory at `MOE_WORKER_READY` (`lazy=1`); zero polling sleep.

(import :std/sync/atomic :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-get-or-init! atomic-fxbox-take-flag!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        (only-in :tao3k/kontinuum/std/algorithms/chat-turn-lifecycle-policy
                 +worker-pipe-arm-byte+ worker-usage-string
                 parse-worker-cli-args worker-parent-eof-should-stop?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-footprint-kb host-process-exit!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-path-expand
                 host-transport-open-tcp-server)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address host-models-root
                 host-port-close! host-port-read-subu8vector! host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-display host-console-displayln
                 host-console-emit-stderr! host-console-flush-stdout!
                 host-console-input-port))

(export
  +worker-pipe-arm-byte+
  worker-usage-string
  parse-worker-cli-args
  worker-parent-eof-should-stop?
  run-idwr-moe-worker!
  main moe-worker-main-fault-count reset-moe-worker-main-fault-count!)

(def +moe-rpc-magic+           #x4B4D4F45)
(def +moe-rpc-frame-bytes+     64)
(def +op-moe-stats+            19)
(def +op-moe-shutdown+         20)
(def +op-moe-vm-telemetry+     22)
(def +op-full-prefill+         25)
(def +op-full-step+            26)
(def +op-full-stream+          27)
(def +op-full-warm+            28)

(def +full-rt-rpc-mod+       "tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc")
(def +scope-rt-mod+          "tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope")
(def +remote-moe-worker-mod+ "tao3k/kontinuum/server/idwr-mesh/remote-moe-worker")

(def *moe-worker-main-fault-count* (make-atomic-fxbox 0))
(def (moe-worker-main-fault-count) => :fixnum (atomic-fxbox-ref *moe-worker-main-fault-count* (memory-order acquire)))
(def (reset-moe-worker-main-fault-count!) => :void (atomic-fxbox-set! *moe-worker-main-fault-count* 0 (memory-order release)) (void))
(def (%moe-worker-main-record-fault! _e) (atomic-fxbox-fetch-add! *moe-worker-main-fault-count* 1 (memory-order relaxed)) (void))
(def (%moe-worker-main-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *moe-worker-main-fault-count* 1 (memory-order relaxed)) #f)

(def (%resolve-worker-model-optional rel)
  (let* ((root (host-models-root))
         (c1   (and (string? root) (fx> (string-length root) 0)
                    (host-storage-path-expand rel root))))
    (and c1 (host-storage-file-exists? c1) c1)))

(def (%build-worker-profile-registry)
  (let ((g4-gguf (%resolve-worker-model-optional "Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
        (q4-gguf (%resolve-worker-model-optional "Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
        (q4-ple  (%resolve-worker-model-optional "Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf"))
        (oj-q4   (%resolve-worker-model-optional "openjev-4b/backbone-q4_0.gguf")))
    (append
      (if g4-gguf
        (list (cons 1 (list "Gemma-4-26B-A4B" g4-gguf (runtime-scratch-path "idwr_gemma26b.kidx") 30 832 5 128)))
        '())
      (if q4-gguf
        (list (cons 2 (if q4-ple
                        (list "Qwen4-35B-A3B" q4-gguf (runtime-scratch-path "idwr_qwen35b_s1.kidx") 40 600 8 256
                              q4-ple (runtime-scratch-path "idwr_qwen35b_s2_ple.kidx"))
                        (list "Qwen4-35B-A3B" q4-gguf (runtime-scratch-path "idwr_qwen35b_s1.kidx") 40 600 8 256))))
        '())
      (if oj-q4
        (list (cons 3 (list "OpenJEV-4B" oj-q4 (runtime-scratch-path "idwr_openjev4b.kidx") 32 256 8 0)))
        '()))))

(def (%encode-rpc-frame op seq status words)
  (let ((buf (make-u8vector +moe-rpc-frame-bytes+ 0)))
    (u8-put-u32-le! buf 0 +moe-rpc-magic+)
    (u8-put-u32-le! buf 4 op)
    (u8-put-u32-le! buf 8 seq)
    (u8-put-u32-le! buf 12 status)
    (let lp ((xs words) (i 4))
      (when (and (pair? xs) (fx< i 16))
        (u8-put-u32-le! buf (fx* i 4) (inexact->exact (max 0 (car xs))))
        (lp (cdr xs) (fx+ i 1))))
    buf))

(def (%read-exact-64 port)
  (let ((buf (make-u8vector +moe-rpc-frame-bytes+ 0)))
    (let lp ((got 0))
      (if (fx= got +moe-rpc-frame-bytes+)
        buf
        (let ((k (host-port-read-subu8vector! buf got +moe-rpc-frame-bytes+ port)))
          (if (or (not (fixnum? k)) (fx<= k 0)) #f (lp (fx+ got k))))))))

(def (%full-rt-op? (op : :fixnum)) => :boolean
  (or (fx= op +op-full-prefill+) (fx= op +op-full-step+)
      (fx= op +op-full-stream+)  (fx= op +op-full-warm+)))

(def (%load-full-rt-engine! registry)
  (unless (hash-key? __modules +full-rt-rpc-mod+)
    (load-module +full-rt-rpc-mod+))
  (let* ((mk-host   (eval 'tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc#make-full-rt-direct-host))
         (disp!     (eval 'tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc#full-rt-direct-dispatch-frame!))
         (close!    (eval 'tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc#full-rt-direct-host-close!))
         (host      (mk-host registry)))
    (vector host disp! close!)))

(def (%load-worker-rpc-engine! registry router-mu rt-box sc-box)
  (unless (hash-key? __modules +scope-rt-mod+)
    (load-module +scope-rt-mod+))
  (unless (hash-key? __modules +remote-moe-worker-mod+)
    (load-module +remote-moe-worker-mod+))
  (let* ((rt-open      (eval 'tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope#idwr-emmu-rt-open))
         (rt-close!    (eval 'tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope#idwr-emmu-rt-close!))
         (sc-open      (eval 'tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope#idwr-emmu-scope-open))
         (sc-close!    (eval 'tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope#idwr-emmu-scope-close!))
         (sc-publish!  (eval 'tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope#idwr-emmu-scope-publish!))
         (sc-decide!   (eval 'tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope#idwr-emmu-scope-decide!))
         (mk-host      (eval 'tao3k/kontinuum/server/idwr-mesh/remote-moe-worker#make-single-active-big-moe-host))
         (host-close!  (eval 'tao3k/kontinuum/server/idwr-mesh/remote-moe-worker#moe-host-close!))
         (dispatch!    (eval 'tao3k/kontinuum/server/idwr-mesh/remote-moe-worker#moe-fast-rpc-dispatch-frame!))
         (ensure-router!
           (lambda ()
             (with-completion-fifo-gate router-mu
               (or (atomic-box-ref sc-box)
                   (let* ((oj-gguf (%resolve-worker-model-optional "openjev-4b/backbone-mxfp4.gguf"))
                          (oj-head (%resolve-worker-model-optional "openjev-4b/decision_head.safetensors")))
                     (unless (and oj-gguf oj-head)
                       (error "Worker lazy inline router assets not found" oj-gguf oj-head))
                     (let* ((rt (rt-open oj-gguf oj-head backend: "metal"
                                         max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
                            (sc (sc-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
                            (gh (make-u8vector 16 42)))
                       (unless (sc-publish!
                                 sc (string->bytes "idwr-moe-worker-root")
                                 (s32vector 100 200 300 400 500 600 700 800
                                            900 1000 1100 1200 1300 1400 1500 1600)
                                 gh)
                         (sc-close! sc)
                         (rt-close! rt)
                         (error "Worker lazy OpenJev publish failed"))
                       (atomic-box-set! rt-box rt)
                       (atomic-box-set! sc-box sc)
                       sc))))))
         (oj-decide-fn
           (lambda (task-tok)
             (let ((sc (ensure-router!)))
               (let-values (((ok? op om _st)
                             (sc-decide!
                               sc 42 (s32vector (+ 70 task-tok))
                               (s32vector 11 12 13 14) (u32vector 2 2) 2)))
                 (unless ok? (error "Worker live OpenJev route decide failed"))
                 (values (u32vector-ref om 0)
                         (inexact->exact (round (* 1000.0 (f32vector-ref op 20)))))))))
         (host (mk-host registry 0 oj-decide-fn)))
    (vector host dispatch! host-close! sc-close! rt-close!)))

(def (run-idwr-moe-worker! (tcp-port : :fixnum))
  (let* ((registry   (%build-worker-profile-registry))
         (router-mu  (make-completion-fifo-gate 'idwr-lazy-inline-router))
         (rt-box     (make-atomic-box #f))
         (sc-box     (make-atomic-box #f))
         (frt-box    (make-atomic-box #f))
         (frt-gate   (make-completion-fifo-gate 'idwr-worker-frt-load))
         (eng-box    (make-atomic-box #f))
         (eng-gate   (make-completion-fifo-gate 'idwr-worker-eng-load))
         (ensure-frt!
           (lambda ()
             (or (atomic-box-ref frt-box (memory-order acquire))
                 (with-completion-fifo-gate frt-gate
                   (or (atomic-box-ref frt-box (memory-order acquire))
                       (let ((loaded (%load-full-rt-engine! registry)))
                         (atomic-box-set! frt-box loaded (memory-order release))
                         loaded))))))
         (ensure-eng!
           (lambda ()
             (or (atomic-box-ref eng-box (memory-order acquire))
                 (with-completion-fifo-gate eng-gate
                   (or (atomic-box-ref eng-box (memory-order acquire))
                       (begin
                         ;; Preserve `active_big <= 1` if switching from direct full-rt to legacy MoE host.
                         (let ((frt (atomic-box-swap! frt-box #f (memory-order acquire-release))))
                           (when frt (with-catch %moe-worker-main-record-fault! (lambda () ((vector-ref frt 2) (vector-ref frt 0))))))
                         (let ((loaded (%load-worker-rpc-engine! registry router-mu rt-box sc-box)))
                           (atomic-box-set! eng-box loaded (memory-order release))
                           loaded)))))))
         (done-cmp   (make-completion 'idwr-moe-worker-shutdown))
         (run-box    (make-atomic-fxbox 1))
         (srv        (host-transport-open-tcp-server
                       (list port-number: tcp-port
                             local-address: (host-default-loopback-address)
                             reuse-address: #t
                             coalesce: #f)))
         (_srv-th    (host-thread-spawn/name
                       (list 'kont-moe-fast-rpc-srv tcp-port)
                       (lambda ()
                         (let loop ()
                           (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1)
                             (let ((conn (with-catch %moe-worker-main-record-fault-false! (lambda () (read srv)))))
                               (when (and conn (port? conn))
                                 (let ((shutdown? #f))
                                   (try
                                     (let ((req (%read-exact-64 conn)))
                                       (when req
                                         (let ((op  (u8-ref-u32-le req 4))
                                               (seq (u8-ref-u32-le req 8))
                                               (eng (atomic-box-ref eng-box (memory-order acquire))))
                                           (with-catch
                                             (lambda (e)
                                               (%moe-worker-main-record-fault! e)
                                               (let ((os (open-output-string)))
                                                 (display "[moe-worker] dispatch fault op=" os) (display op os) (display ": " os)
                                                 (display-exception e os)
                                                 (host-console-emit-stderr! (get-output-string os)))
                                               (with-catch %moe-worker-main-record-fault!
                                                 (lambda ()
                                                   (let ((rep (%encode-rpc-frame op seq 2 '(0))))
                                                     (host-port-write-subu8vector! rep 0 +moe-rpc-frame-bytes+ conn)
                                                     (force-output conn)))))
                                             (lambda ()
                                               (cond
                                                 ((fx= op +op-moe-shutdown+)
                                                  (set! shutdown? #t)
                                                  (atomic-fxbox-take-flag! run-box)
                                                  (let ((rep (%encode-rpc-frame op seq 1 '(1))))
                                                    (host-port-write-subu8vector! rep 0 +moe-rpc-frame-bytes+ conn)
                                                    (force-output conn)))
                                                 ((and (not eng) (fx= op +op-moe-stats+))
                                                  (let* ((rss-mb (quotient (host-os-port-footprint-kb) 1024))
                                                         (rep (%encode-rpc-frame op seq 1 (list 0 0 rss-mb 0 0 0))))
                                                    (host-port-write-subu8vector! rep 0 +moe-rpc-frame-bytes+ conn)
                                                    (force-output conn)))
                                                 ((and (not eng) (fx= op +op-moe-vm-telemetry+))
                                                  (let* ((rss-mb (quotient (host-os-port-footprint-kb) 1024))
                                                         (rep (%encode-rpc-frame op seq 1 (list 32768 16384 0 rss-mb 0))))
                                                    (host-port-write-subu8vector! rep 0 +moe-rpc-frame-bytes+ conn)
                                                    (force-output conn)))
                                                 ((and (not eng) (%full-rt-op? op))
                                                  (let ((f (or (atomic-box-ref frt-box (memory-order acquire)) (ensure-frt!))))
                                                    ((vector-ref f 1) (vector-ref f 0) conn req op seq)))
                                                 (else
                                                  (let ((e (or eng (ensure-eng!))))
                                                    (set! shutdown?
                                                      ((vector-ref e 1) (vector-ref e 0) conn req op seq run-box))))))))))
                                     (finally (with-catch %moe-worker-main-record-fault! (lambda () (host-port-close! conn)))))
                                   (when shutdown? (completion-try-post! done-cmp #t)))
                                 (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1) (loop)))))))))
         ;; Zero-polling parent-pipe EOF watchdog (`chat_turn_prefix_and_worker_lifecycle_spec.qnt`).
         (_eof-th    (host-thread-spawn/name 'worker-parent-eof-watch
                       (lambda ()
                         (let ((armed? #f))
                           (with-catch
                             (lambda (e)
                               (host-console-emit-stderr!
                                 (string-append
                                   "[moe-worker] parent-pipe-watch fault: "
                                   (if (error? e) (error-message e) (object->string e))
                                   "\n"))
                               (when armed?
                                 (completion-try-post! done-cmp #t)))
                             (lambda ()
                               (let* ((inp (host-console-input-port))
                                      (b1  (make-u8vector 1 0))
                                      (k1  (host-port-read-subu8vector! b1 0 1 inp)))
                                 (when (and (fixnum? k1) (fx= k1 1)
                                            (fx= (u8vector-ref b1 0) +worker-pipe-arm-byte+))
                                   (set! armed? #t)
                                   (let ((b2 (make-u8vector 1 0)))
                                     (let lp ()
                                       (let ((k2 (host-port-read-subu8vector! b2 0 1 inp)))
                                         (if (worker-parent-eof-should-stop?
                                               +worker-pipe-arm-byte+
                                               (if (fixnum? k2) k2 0))
                                           (completion-try-post! done-cmp #t)
                                           (lp))))))))))))))
    (try
      (host-console-displayln "MOE_WORKER_READY port=" tcp-port " openjev_slot=0 lazy=1")
      (host-console-flush-stdout!)
      ;; Single-flight background preload of full-model Metal RPC stack (POO TileLang + C4).
      (host-thread-spawn/name 'worker-full-rt-preload
        (lambda ()
          (with-catch
            (lambda (e)
              (%moe-worker-main-record-fault! e)
              (let ((os (open-output-string)))
                (display "[moe-worker] preload fault: " os)
                (display-exception e os)
                (host-console-emit-stderr! (get-output-string os))))
            (lambda () (ensure-frt!)))))
      (completion-wait! done-cmp)
      (finally
        (atomic-fxbox-set! run-box 0 (memory-order release))
        (with-catch %moe-worker-main-record-fault! (lambda () (host-port-close! srv)))
        (let ((frt (atomic-box-ref frt-box (memory-order acquire))))
          (when frt
            (with-catch %moe-worker-main-record-fault! (lambda () ((vector-ref frt 2) (vector-ref frt 0))))))
        (let ((eng (atomic-box-ref eng-box (memory-order acquire))))
          (when eng
            (with-catch %moe-worker-main-record-fault! (lambda () ((vector-ref eng 2) (vector-ref eng 0))))
            (with-completion-fifo-gate router-mu
              (let ((sc (atomic-box-ref sc-box))
                    (rt (atomic-box-ref rt-box)))
                (when sc (with-catch %moe-worker-main-record-fault! (lambda () ((vector-ref eng 3) sc))) (atomic-box-set! sc-box #f))
                (when rt (with-catch %moe-worker-main-record-fault! (lambda () ((vector-ref eng 4) rt))) (atomic-box-set! rt-box #f))))))
        (host-console-displayln "MOE_WORKER_STOPPED")
        (host-console-flush-stdout!)))))

(def (main . args)
  (let ((parsed (parse-worker-cli-args args)))
    (cond
     ((eq? parsed 'help)
      (host-console-display (worker-usage-string))
      (host-console-flush-stdout!))
     ((and (pair? parsed) (eq? (car parsed) 'port))
      (run-idwr-moe-worker! (cdr parsed)))
     (else
      (host-console-emit-stderr!
        (string-append "kontinuum worker: "
                       (if (pair? parsed) (cdr parsed) "invalid arguments")
                       "\n" (worker-usage-string)))
      (host-process-exit! 2)))))
