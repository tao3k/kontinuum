;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Model-Agnostic Worker OS Process Entrypoint
;;; (`server/http-plane/features/cluster-gateway/worker-process.ss`, invoked via `kontinuum worker <port>`
;;; or compiled `gxi` dev `load-module`).
;;;   - Bootstraps `Runtime.config` from `--config-dir` / `KONTINUUM_CONFIG_DIR`
;;;     (default `(host-config-dir)` = `.data/config`) and dynamically projects
;;;     active model slots from `Profiles.Inference` JSON specs — ZERO hardcoded
;;;     model filenames, layer counts, or expert counts in `server/`.
;;;   - Binds TCP `fast-rpc`, arms the zero-polling parent-pipe EOF watchdog,
;;;     and emits `MOE_WORKER_READY` with zero idle GPU memory (`lazy=1`).

(import :std/sync/atomic :std/sync/completion
        (only-in :clan/poo/object .@ .has? object?)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-get-or-init! atomic-fxbox-take-flag!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile
                 model-profile-checkpoint-relpath
                 model-profile-decision-head-relpath)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 bootstrap-serve-dynamic-config!
                 active-serve-model-profile-ids)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc
                 make-full-rt-direct-host full-rt-direct-dispatch-frame! full-rt-direct-host-close!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope
                 idwr-emmu-rt-open idwr-emmu-rt-close! idwr-emmu-scope-open
                 idwr-emmu-scope-close! idwr-emmu-scope-publish! idwr-emmu-scope-decide!)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker
                 make-single-active-big-moe-host moe-host-close! moe-fast-rpc-dispatch-frame!)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/prefix-lifecycle
                 +worker-pipe-arm-byte+ worker-usage-string
                 parse-worker-cli-args worker-parent-eof-should-stop?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-footprint-kb host-process-exit!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-swap-used-mib)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-path-expand
                 host-transport-open-tcp-server)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address host-models-root host-config-dir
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
  run-idwr-worker-process!
  main worker-process-fault-count reset-worker-process-fault-count!)

(def +moe-rpc-magic+           #x4B4D4F45)
(def +moe-rpc-frame-bytes+     64)
(def +op-moe-stats+            19)
(def +op-moe-shutdown+         20)
(def +op-moe-vm-telemetry+     22)
(def +op-full-prefill+         25)
(def +op-full-step+            26)
(def +op-full-stream+          27)
(def +op-full-warm+            28)
(def +op-full-tier1-probe+     29)

(def *worker-process-fault-count* (make-atomic-fxbox 0))
(def (worker-process-fault-count) => :fixnum (atomic-fxbox-ref *worker-process-fault-count* (memory-order acquire)))
(def (reset-worker-process-fault-count!) => :void (atomic-fxbox-set! *worker-process-fault-count* 0 (memory-order release)) (void))
(def (%worker-record-fault! _e) (atomic-fxbox-fetch-add! *worker-process-fault-count* 1 (memory-order relaxed)) (void))
(def (%worker-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *worker-process-fault-count* 1 (memory-order relaxed)) #f)

(def (%resolve-worker-model-optional rel)
  (and (string? rel) (fx> (string-length rel) 0)
       (let* ((root (host-models-root))
              (c1   (and (string? root) (fx> (string-length root) 0)
                         (host-storage-path-expand rel root))))
         (and c1 (host-storage-file-exists? c1) c1))))

(def (%derive-secondary-shard-path path)
  (let* ((sfx "-00001-of-00002.gguf")
         (rep "-00002-of-00002.gguf")
         (n   (if (string? path) (string-length path) 0))
         (m   (string-length sfx)))
    (and (fx> n m)
         (string=? (substring path (fx- n m) n) sfx)
         (let ((cand (string-append (substring path 0 (fx- n m)) rep)))
           (and (host-storage-file-exists? cand) cand)))))

(def (%profile-slot-id (pid : :symbol) prof) => :fixnum
  (let* ((ps  (string-downcase (symbol->string pid)))
         (fam (if (and (object? prof) (.has? prof family))
                (string-downcase (symbol->string (.@ prof family)))
                ""))
         (sk  (and (object? prof) (.has? prof state-kind) (.@ prof state-kind))))
    (cond
      ((string-prefix? "openjev" ps) 3)
      ((or (eq? sk 'paged-kv) (string-prefix? "gemma" fam) (string-prefix? "gemma" ps)) 1)
      (else 2))))

(def (%profile->worker-registry-entry (pid : :symbol))
  (let* ((prof (resolve-model-profile pid))
         (rel  (and prof (model-profile-checkpoint-relpath prof)))
         (gguf (and rel (%resolve-worker-model-optional rel))))
    (and prof gguf
         (let* ((slot      (%profile-slot-id pid prof))
                (label     (symbol->string pid))
                (n-layers  (if (.has? prof n-layers) (:- (.@ prof n-layers) :fixnum) 32))
                (n-experts (if (.has? prof n-routed-experts) (:- (.@ prof n-routed-experts) :fixnum) 0))
                (top-k     (if (.has? prof n-experts-per-tok) (:- (.@ prof n-experts-per-tok) :fixnum) 8))
                (slab-mb   (cond ((fx= n-experts 0) 256)
                                 ((fx<= n-experts 128) 832)
                                 (else 600)))
                (k-min     (if (and (fx> n-experts 0) (fx<= n-experts 128)) 5 top-k))
                (kidx      (runtime-scratch-path (string-append "idwr_" label ".kidx")))
                (shard2    (%derive-secondary-shard-path gguf)))
           (cons slot
                 (if shard2
                   (list label gguf kidx n-layers slab-mb k-min n-experts
                         shard2 (runtime-scratch-path (string-append "idwr_" label "_s2.kidx")))
                   (list label gguf kidx n-layers slab-mb k-min n-experts)))))))

(def (%build-worker-profile-registry)
  (let ((pids (active-serve-model-profile-ids)))
    (let lp ((xs pids) (seen-slots '()) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let* ((raw (car xs))
               (pid (cond ((symbol? raw) raw)
                          ((string? raw) (string->symbol raw))
                          (else #f)))
               (ent (and pid (%profile->worker-registry-entry pid))))
          (if (and ent (not (memv (car ent) seen-slots)))
            (lp (cdr xs) (cons (car ent) seen-slots) (cons ent acc))
            (lp (cdr xs) seen-slots acc)))))))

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
      (fx= op +op-full-stream+)  (fx= op +op-full-warm+)
      (fx= op +op-full-tier1-probe+)))

(def (%load-full-rt-engine! registry)
  (let ((host (make-full-rt-direct-host registry)))
    (vector host full-rt-direct-dispatch-frame! full-rt-direct-host-close!)))

(def (%load-worker-rpc-engine! registry router-mu rt-box sc-box)
  (let* ((ensure-router!
           (lambda ()
             (with-completion-fifo-gate router-mu
               (or (atomic-box-ref sc-box)
                   (let* ((dprof   (resolve-model-profile 'openjev-4b-decision))
                          (oj-gguf (and dprof (%resolve-worker-model-optional (model-profile-checkpoint-relpath dprof))))
                          (oj-head (and dprof (%resolve-worker-model-optional (model-profile-decision-head-relpath dprof)))))
                     (unless (and oj-gguf oj-head)
                       (error "Worker inline decision router assets not found" oj-gguf oj-head))
                     (let* ((rt (idwr-emmu-rt-open oj-gguf oj-head backend: "metal"
                                         max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
                            (sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
                            (gh (make-u8vector 16 42)))
                       (unless (idwr-emmu-scope-publish!
                                 sc (string->bytes "idwr-moe-worker-root")
                                 (s32vector 100 200 300 400 500 600 700 800
                                            900 1000 1100 1200 1300 1400 1500 1600)
                                 gh)
                         (idwr-emmu-scope-close! sc)
                         (idwr-emmu-rt-close! rt)
                         (error "Worker inline decision router publish failed"))
                       (atomic-box-set! rt-box rt)
                       (atomic-box-set! sc-box sc)
                       sc))))))
         (oj-decide-fn
           (lambda (task-tok)
             (let ((sc (ensure-router!)))
               (let-values (((ok? op om _st)
                             (idwr-emmu-scope-decide!
                               sc 42 (s32vector (+ 70 task-tok))
                               (s32vector 11 12 13 14) (u32vector 2 2) 2)))
                 (unless ok? (error "Worker live decision route decide failed"))
                 (values (u32vector-ref om 0)
                         (inexact->exact (round (* 1000.0 (f32vector-ref op 20)))))))))
         (host (make-single-active-big-moe-host registry 0 oj-decide-fn)))
    (vector host moe-fast-rpc-dispatch-frame! moe-host-close! idwr-emmu-scope-close! idwr-emmu-rt-close!)))

(def (run-idwr-worker-process! (tcp-port : :fixnum))
  (bootstrap-serve-dynamic-config! (host-config-dir))
  (let* ((registry   (%build-worker-profile-registry))
         (router-mu  (make-completion-fifo-gate 'idwr-inline-router))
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
                         ;; Preserve `active_big <= 1` when switching direct full-rt to legacy RPC host.
                         (let ((frt (atomic-box-swap! frt-box #f (memory-order acquire-release))))
                           (when frt (with-catch %worker-record-fault! (lambda () ((vector-ref frt 2) (vector-ref frt 0))))))
                         (let ((loaded (%load-worker-rpc-engine! registry router-mu rt-box sc-box)))
                           (atomic-box-set! eng-box loaded (memory-order release))
                           loaded)))))))
         (done-cmp   (make-completion 'idwr-worker-process-shutdown))
         (run-box    (make-atomic-fxbox 1))
         (srv        (host-transport-open-tcp-server
                       (list port-number: tcp-port
                             local-address: (host-default-loopback-address)
                             reuse-address: #t
                             coalesce: #f)))
         (_srv-th    (host-thread-spawn/name
                       (list 'kont-worker-fast-rpc-srv tcp-port)
                       (lambda ()
                         (let loop ()
                           (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1)
                             (let ((conn (with-catch %worker-record-fault-false! (lambda () (read srv)))))
                               (when (and conn (port? conn))
                                 (host-thread-spawn/name 'worker-rpc-conn
                                   (lambda ()
                                     (let ((shutdown? #f))
                                       (try
                                         (let ((req (%read-exact-64 conn)))
                                           (when req
                                             (let ((op  (u8-ref-u32-le req 4))
                                                   (seq (u8-ref-u32-le req 8))
                                                   (eng (atomic-box-ref eng-box (memory-order acquire))))
                                               (with-catch
                                                 (lambda (e)
                                                   (%worker-record-fault! e)
                                                   (let ((os (open-output-string)))
                                                     (display "[worker] dispatch fault op=" os) (display op os) (display ": " os)
                                                     (display-exception e os)
                                                     (host-console-emit-stderr! (get-output-string os)))
                                                   (with-catch %worker-record-fault!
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
                                                      (let* ((mem      (host-os-detailed-memory-telemetry))
                                                             (tot-mib  (host-memory-telemetry-total-ram-mib mem))
                                                             (avail-mb (host-memory-telemetry-effective-avail-mib mem))
                                                             (swap-mb  (host-memory-telemetry-swap-used-mib mem))
                                                             (rss-mb   (quotient (host-os-port-footprint-kb) 1024))
                                                             (rep      (%encode-rpc-frame op seq 1 (list tot-mib avail-mb swap-mb rss-mb 0))))
                                                        (host-port-write-subu8vector! rep 0 +moe-rpc-frame-bytes+ conn)
                                                        (force-output conn)))
                                                     ((and (not eng) (%full-rt-op? op))
                                                      (let ((f (or (atomic-box-ref frt-box (memory-order acquire)) (ensure-frt!))))
                                                        ((vector-ref f 1) (vector-ref f 0) conn req op seq)))
                                                     (else
                                                      (let ((e (or eng (ensure-eng!))))
                                                        (set! shutdown?
                                                          ((vector-ref e 1) (vector-ref e 0) conn req op seq run-box))))))))))
                                         (finally (with-catch %worker-record-fault! (lambda () (host-port-close! conn)))))
                                       (when shutdown? (completion-try-post! done-cmp #t)))))
                                 (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1) (loop)))))))))
         ;; Zero-polling parent-pipe EOF watchdog (`chat_turn_prefix_and_worker_lifecycle_spec.qnt`).
         (_eof-th    (host-thread-spawn/name 'worker-parent-eof-watch
                       (lambda ()
                         (let ((armed? #f))
                           (with-catch
                             (lambda (e)
                               (host-console-emit-stderr!
                                 (string-append
                                   "[worker] parent-pipe-watch fault: "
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
      (host-thread-spawn/name 'worker-full-rt-preload
        (lambda ()
          (with-catch
            (lambda (e)
              (%worker-record-fault! e)
              (let ((os (open-output-string)))
                (display "[worker] preload fault: " os)
                (display-exception e os)
                (host-console-emit-stderr! (get-output-string os))))
            (lambda () (ensure-frt!)))))
      (completion-wait! done-cmp)
      (finally
        (atomic-fxbox-set! run-box 0 (memory-order release))
        (with-catch %worker-record-fault! (lambda () (host-port-close! srv)))
        (let ((frt (atomic-box-ref frt-box (memory-order acquire))))
          (when frt
            (with-catch %worker-record-fault! (lambda () ((vector-ref frt 2) (vector-ref frt 0))))))
        (let ((eng (atomic-box-ref eng-box (memory-order acquire))))
          (when eng
            (with-catch %worker-record-fault! (lambda () ((vector-ref eng 2) (vector-ref eng 0))))
            (with-completion-fifo-gate router-mu
              (let ((sc (atomic-box-ref sc-box))
                    (rt (atomic-box-ref rt-box)))
                (when sc (with-catch %worker-record-fault! (lambda () ((vector-ref eng 3) sc))) (atomic-box-set! sc-box #f))
                (when rt (with-catch %worker-record-fault! (lambda () ((vector-ref eng 4) rt))) (atomic-box-set! rt-box #f))))))
        (host-console-displayln "MOE_WORKER_STOPPED")
        (host-console-flush-stdout!)))))

(def (main . args)
  (let ((parsed (parse-worker-cli-args args)))
    (cond
     ((eq? parsed 'help)
      (host-console-display (worker-usage-string))
      (host-console-flush-stdout!))
     ((and (pair? parsed) (eq? (car parsed) 'port))
      (run-idwr-worker-process! (cdr parsed)))
     (else
      (host-console-emit-stderr!
        (string-append "kontinuum worker: "
                       (if (pair? parsed) (cdr parsed) "invalid arguments")
                       "\n" (worker-usage-string)))
      (host-process-exit! 2)))))
