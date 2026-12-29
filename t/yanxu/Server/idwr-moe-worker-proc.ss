;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 27 Standalone Separate-OS-Process Single-Active-Big-MoE `fast-rpc` Worker
;;; (`t/yanxu/Server/idwr-moe-worker-proc.ss`, `REQ-IDWR-24`):
;;;   Hosts live `OpenJev-4B MXFP4` Metal GPU + `SingleActiveBigMoeHost.` (open profile
;;;   registry for `Gemma-4-26B-A4B Q4_0` 30L & `Qwen4-35B-A3B IQ4_XS+Q4_K` 40L) over
;;;   binary TCP `fast-rpc`, keeping Coordinator OS process at 0 MB GPU weights!

(import :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker)

(def (%resolve rel)
  (let* ((env-root (getenv "KONTINUUM_MODELS_ROOT" #f))
         (prefix ".cache/models/")
         (plen (string-length prefix))
         (env-cand (and (string? env-root)
                        (fx> (string-length env-root) 0)
                        (fx>= (string-length rel) plen)
                        (string=? (substring rel 0 plen) prefix)
                        (string-append env-root "/" (substring rel plen (string-length rel))))))
    (if (and env-cand (file-exists? env-cand))
      env-cand
      (let lp ((ps '("" "../../../" "../../kontinuum/")))
        (if (null? ps)
          (error "Worker model file not found" rel)
          (let ((p (string-append (car ps) rel)))
            (if (file-exists? p) p (lp (cdr ps)))))))))

(def (run-moe-worker! (tcp-port : :fixnum))
  (let* ((oj-gguf (%resolve ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
         (oj-q4   (with-catch (lambda (_) #f) (lambda () (%resolve ".cache/models/openjev-4b/backbone-q4_0.gguf"))))
         (oj-head (%resolve ".cache/models/openjev-4b/decision_head.safetensors"))
         (g4-gguf (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-gguf (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (q4-ple  (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf"))
         (rt (idwr-emmu-rt-open oj-gguf oj-head backend: "metal"
                                max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
         (sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
         (gh (make-u8vector 16 42)))
    (unless (idwr-emmu-scope-publish!
              sc (string->bytes "p27-moe-worker-root")
              (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)
              gh)
      (error "Worker OpenJev publish failed"))
    (let-values (((ok? _op om _st)
                  (idwr-emmu-scope-decide!
                    sc 42 (s32vector 77) (s32vector 11 12 13 14) (u32vector 2 2) 2)))
      (unless ok? (error "Worker OpenJev decide failed"))
      (let* ((oj-slot (u32vector-ref om 0))
             (registry
               (append
                 (list (cons 1 (list "Gemma-4-26B-A4B" g4-gguf "/tmp/idwr_p24_gemma26b.kidx" 30 832 5 128))
                       (cons 2 (list "Qwen4-35B-A3B"   q4-gguf "/tmp/idwr_p24_qwen35b_s1.kidx" 40 600 8 256
                                     q4-ple "/tmp/idwr_p30_qwen35b_s2_ple.kidx")))
                 (if oj-q4
                   (list (cons 3 (list "OpenJEV-4B" oj-q4 "/tmp/idwr_openjev4b.kidx" 32 256 8 0)))
                   '())))
             (oj-decide-fn
               (lambda (task-tok)
                 (let-values (((ok2? op2 om2 _st2)
                               (idwr-emmu-scope-decide!
                                 sc 42 (s32vector (+ 70 task-tok))
                                 (s32vector 11 12 13 14) (u32vector 2 2) 2)))
                   (unless ok2? (error "Worker live OpenJev route decide failed"))
                   (values (u32vector-ref om2 0)
                           (inexact->exact (round (* 1000.0 (f32vector-ref op2 20))))))))
             (host (make-single-active-big-moe-host registry oj-slot oj-decide-fn))
             (done-box (box #f))
             (srv (spawn-moe-fast-rpc-server! tcp-port host (lambda () (set-box! done-box #t)))))
        (displayln "MOE_WORKER_READY port=" tcp-port " openjev_slot=" oj-slot)
        (force-output)
        (let wait-lp ()
          (if (unbox done-box)
            (begin
              (thread-sleep! 0.05)
              (stop-moe-fast-rpc-server! srv)
              (moe-host-close! host)
              (idwr-emmu-scope-close! sc)
              (idwr-emmu-rt-close! rt)
              (displayln "MOE_WORKER_STOPPED")
              (force-output))
            (begin
              (thread-sleep! 0.02)
              (wait-lp))))))))

(let* ((args (command-line))
       (port (if (> (length args) 2) (string->number (caddr args)) 19427)))
  (run-moe-worker! port))
