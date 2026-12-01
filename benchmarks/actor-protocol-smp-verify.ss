;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 8-core Gambit SMP verification driver for Kontinuum's native
;;; `:std/actor` protocol (`proto:/tao3k/kontinuum/engine/v1`), zero-hop
;;; `DirectReplyPeer` (`engine-actor-call` / `engine-actor-call-async`),
;;; `with-actor-context` (SRFI-226), `##wait-for-io!` hardware-fence wakeup,
;;; lock-free `:std/sync/completion` delivery, and zero-sleep COW reclaim.

(import :std/actor
        :std/os/pipe
        :std/os/fcntl
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :kontinuum-substrate/ffi
        :tao3k/kontinuum/kernel/tile-schedule/online-solver
        :tao3k/kontinuum/server/http-gateway/http-json
        :tao3k/kontinuum/server/http-gateway/fact-store
        :tao3k/kontinuum/server/http-gateway/plan-repair
        :tao3k/kontinuum/server/http-gateway/serve-types
        :tao3k/kontinuum/server/http-gateway/scheduler-loop
        :tao3k/kontinuum/server/actor-protocol/engine-actor)
(export main)

(def (main . _args)
  (let* ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
         (tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
         (model (c-kont-model-load-hf-dir-q4 mdir 16))
         (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create 256 kv-bytes))
         (ectx (c-kont-exec-ctx-create-by-name "auto" model arena 64 512))
         (bctx (c-kont-batch-ctx-create model 64 512))
         (bctx-pf (c-kont-batch-ctx-create model 64 512))
         (radix (c-kont-radix-create arena 64))
         (exec-plan (synthesize-device-exec-plan (c-kont-exec-backend-name ectx) 256 8 64 16))
         (wake-pair (let-values (((idev ofd) (pipe 'in)))
                      (fcntl-setfl! ofd O_NONBLOCK)
                      (c-kont-exec-ctx-set-wake-fd ectx ofd)
                      (cons idev ofd)))
         (st (make-server-state
               "Qwen2.5-0.5B-Instruct" model tok digit-tbl arena ectx bctx bctx-pf radix
               8 64 512 256 16 64 #t #f 0 "auto" "plas" 20 0 200
               (make-hash-table) (make-hash-table) (make-live-fact-store)
               (make-mutex 'tok) (make-mutex 'q) (make-condition-variable 'q) '() '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-vector 512 0) (make-atomic-fxbox 0) (make-mutex 'qw)
               (make-hash-table) (make-mutex 'dfa)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               exec-plan
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               "fast" "metal-0ulp-native" #t 0
               '() (car wake-pair) (cdr wake-pair) #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
         (_sched (spawn/name 'kont-sched (lambda () (scheduler-loop! st))))
         (peer (start-engine-actor! st)))
    ;; 1. Zero-hop DirectReplyPeer ['health]
    (let ((h (engine-actor-call peer ['health])))
      (unless (equal? (cdr (assq 'protocol h)) proto:/kontinuum-engine)
        (error "unexpected actor health protocol" h)))
    ;; 2. Pin COW root + concurrent async DirectReplyPeer ['generate ...] fan-out
    (let* ((_pin (engine-actor-call peer ['generate "p1" "The capital of France is" 1 #f "actor-sess-1" 60000 30000 #f #f default-sample-cfg]))
           (c1 (engine-actor-call-async peer ['generate "g1" "The capital of France is" 8 #f #f #f 30000 #f "actor-sess-1" default-sample-cfg]))
           (c2 (engine-actor-call-async peer ['generate "g2" "The capital of France is" 8 #f #f #f 30000 #f "actor-sess-1" default-sample-cfg]))
           (r1 (completion-wait! c1))
           (r2 (completion-wait! c2))
           ;; 3. Native actor-fanout-branches! with SRFI-226 context marks
           (ctx-checks
            (actor-fanout-branches!
              st '((tenant . "kontinuum") (audit . "phase15"))
              '(0 1 2 3)
              (lambda (i)
                (and (equal? (actor-context-ref 'tenant) "kontinuum")
                     (equal? (actor-context-ref 'audit) "phase15")
                     (equal? (actor-context-ref 'linear-mode) "fast")
                     i))))
           ;; 4. Zero-sleep completion-fenced ['release-sessions ...]
           (t-rel0 (##current-time-point))
           (rel-n (engine-actor-call peer ['release-sessions '("actor-sess-1")]))
           (rel-us (* (- (##current-time-point) t-rel0) 1e6))
           (stats (engine-actor-call peer ['stats])))
      (unless (and (equal? (cdr (assq 'text r1)) (cdr (assq 'text r2)))
                   (fx> (string-length (cdr (assq 'text r1))) 0)
                   (equal? ctx-checks '(0 1 2 3))
                   (fx= rel-n 1)
                   (fx= (cdr (assq 'live-cow-slabs stats)) 0)
                   (fx>= (cdr (assq 'zero-sleep-reclaims stats)) 1)
                   (fx>= (cdr (assq 'completion-fastpath-hits stats)) 3)
                   (fx>= (cdr (assq 'io-wake-events stats)) 1)
                   (fx= (cdr (assq 'actor-branch-spawns stats)) 4))
        (error "actor e2e verification failed" r1 r2 ctx-checks rel-n stats))
      (displayln "ENGINE_ACTOR_PROTOCOL_E2E_OK | proto=" proto:/kontinuum-engine
                 " | out=" (cdr (assq 'text r1))
                 " | parity=EXACT | srfi226_ctx=OK | reclaim_us=" (inexact->exact (round rel-us))
                 " | rpcs=" (cdr (assq 'actor-rpc-calls stats))
                 " | io_wakes=" (cdr (assq 'io-wake-events stats))
                 " | compl_hits=" (cdr (assq 'completion-fastpath-hits stats))
                 " | branches=" (cdr (assq 'actor-branch-spawns stats))
                 " | live_cow_slabs=" (cdr (assq 'live-cow-slabs stats)))
      (engine-actor-call peer 'stop)
      (exit 0))))
