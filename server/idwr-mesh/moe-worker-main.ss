;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified AOT Production Single-Active-Big-MoE `fast-rpc` Worker Entrypoint
;;; (`server/idwr-mesh/moe-worker-main.ss`, invoked via `kontinuum worker <port>`).
;;;   - Zero `gxi` `dlopen` overhead when spawned from the unified `kontinuum` binary.
;;;   - Zero idle GPU memory at `MOE_WORKER_READY`: the sliding-MoE inline router
;;;     (`OpenJev-4B MXFP4`) is initialized strictly on demand if/when a sliding-MoE
;;;     routing RPC arrives, never blocking full-model chat startup.
;;;   - Zero polling sleep: awaits shutdown via native `:std/sync/completion`.

(import :std/sync/atomic :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        (only-in :tao3k/kontinuum/std/algorithms/chat-turn-lifecycle-policy
                 +worker-pipe-arm-byte+ worker-usage-string
                 parse-worker-cli-args worker-parent-eof-should-stop?)
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-exit!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-models-root host-port-read-subu8vector!)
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

(def *moe-worker-main-fault-count* (make-atomic-fxbox 0))
(def (moe-worker-main-fault-count) => :fixnum (atomic-fxbox-ref *moe-worker-main-fault-count* (memory-order acquire)))
(def (reset-moe-worker-main-fault-count!) => :void (atomic-fxbox-set! *moe-worker-main-fault-count* 0 (memory-order release)) (void))
(def (%moe-worker-main-record-fault! _e) (atomic-fxbox-fetch-add! *moe-worker-main-fault-count* 1 (memory-order relaxed)) (void))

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

(def (run-idwr-moe-worker! (tcp-port : :fixnum))
  (let* ((registry   (%build-worker-profile-registry))
         (router-mu  (make-completion-fifo-gate 'idwr-lazy-inline-router))
         (rt-box     (make-atomic-box #f))
         (sc-box     (make-atomic-box #f))
         (ensure-router!
           (lambda ()
             (with-completion-fifo-gate router-mu
               (or (atomic-box-ref sc-box)
                   (let* ((oj-gguf (%resolve-worker-model-optional "openjev-4b/backbone-mxfp4.gguf"))
                          (oj-head (%resolve-worker-model-optional "openjev-4b/decision_head.safetensors")))
                     (unless (and oj-gguf oj-head)
                       (error "Worker lazy inline router assets not found" oj-gguf oj-head))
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
                         (error "Worker lazy OpenJev publish failed"))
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
                 (unless ok? (error "Worker live OpenJev route decide failed"))
                 (values (u32vector-ref om 0)
                         (inexact->exact (round (* 1000.0 (f32vector-ref op 20)))))))))
         (host     (make-single-active-big-moe-host registry 0 oj-decide-fn))
         (done-cmp (make-completion 'idwr-moe-worker-shutdown))
         (srv      (spawn-moe-fast-rpc-server! tcp-port host
                     (lambda () (completion-try-post! done-cmp #t))))
         ;; Zero-polling parent-pipe EOF watchdog (`chat_turn_prefix_and_worker_lifecycle_spec.qnt`):
         ;; if parent gateway sends arm byte 'A' (65) on stdin pipe, OS pipe EOF on parent exit
         ;; or SIGKILL instantaneously triggers clean shutdown + GPU teardown (zero orphans!).
         (_eof-th  (host-thread-spawn/name 'worker-parent-eof-watch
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
      (completion-wait! done-cmp)
      (finally
        (stop-moe-fast-rpc-server! srv)
        (moe-host-close! host)
        (with-completion-fifo-gate router-mu
          (let ((sc (atomic-box-ref sc-box))
                (rt (atomic-box-ref rt-box)))
            (when sc (with-catch %moe-worker-main-record-fault! (lambda () (idwr-emmu-scope-close! sc))) (atomic-box-set! sc-box #f))
            (when rt (with-catch %moe-worker-main-record-fault! (lambda () (idwr-emmu-rt-close! rt))) (atomic-box-set! rt-box #f))))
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
