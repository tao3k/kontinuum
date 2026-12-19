;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 21 Standalone Separate-OS-Process Metal GPU `fast-rpc` Evaluator Worker
;;; (`t/yanxu/Server/idwr-gpu-worker-proc.ss`):
;;;   Runs in an isolated OS process hosting `OpenJev-4B MXFP4` Metal GPU + EMMU Scope
;;;   + loopback TCP `fast-rpc` `OP_IDWR_DECIDE` (`opcode 16`) server, letting the
;;;   Coordinator OS process run with 0 MB local GPU weights.

(import :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/server/actor-protocol/idwr-formal-oracles)

(def (%resolve-openjev)
  (let lp ((ps '("" "../../../")))
    (if (null? ps)
      (error "OpenJev-4B weights not found in worker process")
      (let* ((p (car ps))
             (g (string-append p ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
             (h (string-append p ".cache/models/openjev-4b/decision_head.safetensors")))
        (if (and (file-exists? g) (file-exists? h))
          (values g h)
          (lp (cdr ps)))))))

(def (run-worker! (tcp-port : :fixnum) (stop-flag-file : :string))
  (let-values (((gguf head) (%resolve-openjev)))
    (let* ((rt (idwr-emmu-rt-open gguf head backend: "metal"
                                  max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
           (sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
           (gh (make-u8vector 16 42)))
      (unless (idwr-emmu-scope-publish!
                sc (string->bytes "p21-gpu-worker-root")
                (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)
                gh)
        (error "Worker EMMU scope publish failed"))
      (let ((bridge
              (spawn-idwr-tcp-bridge!
                tcp-port
                (lambda (dec)
                  (let ((seq (cdr (assq 'seqno dec))))
                    (let-values (((ok? op om _st)
                                  (idwr-emmu-scope-decide!
                                    sc 42 (s32vector 77)
                                    (s32vector 11 12 13 14) (u32vector 2 2) 2)))
                      (unless ok? (error "Worker GPU decide failed"))
                      (let ((slot (u32vector-ref om 0))
                            (conf-m (inexact->exact (round (* (f32vector-ref op 20) 1000.0)))))
                        (encode-fast-rpc-idwr-decide
                          "idwr-gpu-worker-proc" 42 77 2 slot conf-m 0 seq +frpc-flag-reply+))))))))
        (displayln "GPU_WORKER_READY port=" tcp-port)
        (force-output)
        (let wait-lp ()
          (if (file-exists? stop-flag-file)
            (begin
              (stop-idwr-tcp-bridge! bridge)
              (idwr-emmu-scope-close! sc)
              (idwr-emmu-rt-close! rt)
              (displayln "GPU_WORKER_STOPPED")
              (force-output))
            (begin
              (thread-sleep! 0.05)
              (wait-lp))))))))

(let* ((args (command-line))
       (port (if (> (length args) 2) (string->number (caddr args)) 19425))
       (sfile (if (> (length args) 3) (cadddr args) "/tmp/kont_p21_worker.stop")))
  (run-worker! port sfile))
