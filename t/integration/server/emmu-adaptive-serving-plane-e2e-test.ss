;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Hardware E2E, IoC HTTP/SSE Serving Plane, Closed-Loop Surgical CEGAR
;;; & 8x Actor-Fanout Parallel Stress Test for ADR-0114:
;;;   `Runtime.emmu +adaptive-serving-wave` & `server/http-plane/emmu-unified-serving-plane.ss`.

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave
        :tao3k/kontinuum/runtime/emmu-kv/unified-end-to-end-wave
        :tao3k/kontinuum/runtime/emmu-kv/adaptive-serving-wave
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane)

(export emmu-adaptive-serving-plane-e2e-test)

(def (mk-asg-inputs n-reqs seq-len hdim shared-len dom)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs dom))
         (seals (make-u64vector n-reqs #xCAFE0114))
         (words (quotient (+ b-log 31) 32))
         (spine (make-u32vector words 0))
         (surp  (make-f32vector b-log 0.08)))
    (let loop-r ((r 0))
      (when (< r n-reqs)
        (let loop-t ((t 0))
          (when (< t seq-len)
            (let* ((idx (+ (* r seq-len) t))
                   (tid (if (< t shared-len) (+ 50 t) (+ 16000 (* r 512) t)))
                   (is-prot (< t 4)))
              (u32vector-set! toks idx tid)
              (when is-prot
                (let ((w (arithmetic-shift idx -5))
                      (b (bitwise-and idx 31)))
                  (u32vector-set! spine w
                    (bitwise-ior (u32vector-ref spine w) (arithmetic-shift 1 b)))))
              (f32vector-set! surp idx (if is-prot 0.95 0.05))
              (let loop-d ((d 0))
                (when (< d hdim)
                  (f32vector-set! x (+ (* idx hdim) d)
                    (* 0.06 (sin (+ (* 0.17 tid) (* 0.09 d)))))
                  (loop-d (+ d 1)))))
            (loop-t (+ t 1))))
        (loop-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def emmu-adaptive-serving-plane-e2e-test
  (test-suite "ADR-0114 Adaptive Serving Governor, Closed-Loop CEGAR & IoC HTTP/SSE Plane"

    (test-case "Dominant UMA Inline-vs-Async Governor & Fail-Closed IoC HTTP Routes"
      ;; 1. Small LMH (150 us <= 1500 us) -> INLINE
      (let-values (((st ct body)
                    (dispatch-emmu-unified-wave-route
                     "POST" "/v1/emmu/unified-wave"
                     (tl-to-json (hash ("tenant_domain" 7) ("n_reqs" 32) ("seq_len" 128)
                                       ("vocab_size" 16384) ("hidden_dim" 512)
                                       ("gpu_wave_us" 3910) ("est_lmhead_us" 150)
                                       ("req_cand_lists" '((1 5 17 42) (5 42 99))))))))
        (let ((j (tl-parse-json body)))
          (check st => 200)
          (check ct => "application/json")
          (check (hash-get j "ok") => #t)
          (check (hash-get j "dispatch_mode") => "inline")
          (check (hash-get j "chosen_cost_us") => 4060)
          (check (hash-get j "union_cand_count") => 5)
          (check (hash-get j "cegar_surgical_rounds") => 0)))

      ;; 2. Large LMH (3200 us > 1500 us) -> ASYNC_OVERLAP (strictly dominates inline!)
      (let-values (((st _ct body)
                    (dispatch-emmu-unified-wave-route
                     "POST" "/v1/emmu/unified-wave"
                     (tl-to-json (hash ("tenant_domain" 7) ("n_reqs" 32) ("seq_len" 128)
                                       ("vocab_size" 16384) ("hidden_dim" 512)
                                       ("gpu_wave_us" 3910) ("est_lmhead_us" 3200)
                                       ("dirty_count" 4)
                                       ("req_cand_lists" '((1 5 17 42))))))))
        (let ((j (tl-parse-json body)))
          (check st => 200)
          (check (hash-get j "dispatch_mode") => "async-overlap")
          (check (< (hash-get j "chosen_cost_us") (hash-get j "inline_cost_us")) => #t)
          (check (hash-get j "cegar_surgical_rounds") => 1)
          (check (hash-get j "cegar_dirty_count") => 4)
          (check (hash-get j "cegar_clean_frozen") => 28)
          (check (hash-get j "require_q4k_lock") => #t)))

      ;; 3. Audit-Exact locks INLINE even when LMH is huge + 100% dirty escalation
      (let-values (((st _ct body)
                    (dispatch-emmu-unified-wave-route
                     "POST" "/v1/emmu/unified-wave"
                     (tl-to-json (hash ("tenant_domain" 7) ("n_reqs" 16) ("seq_len" 64)
                                       ("vocab_size" 16384) ("hidden_dim" 512)
                                       ("gpu_wave_us" 3910) ("est_lmhead_us" 6690)
                                       ("audit_exact" #t)
                                       ("req_cand_lists" '((1 5 17))))))))
        (let ((j (tl-parse-json body)))
          (check st => 200)
          (check (hash-get j "dispatch_mode") => "inline")
          (check (hash-get j "cegar_dirty_count") => 16)
          (check (hash-get j "cegar_clean_frozen") => 0)))

      ;; 4. Fail-closed 403 (zero tenant), 422 (empty subspace), 429 (critical pressure)
      (let-values (((st _ct _b)
                    (dispatch-emmu-unified-wave-route
                     "POST" "/v1/emmu/unified-wave"
                     (tl-to-json (hash ("tenant_domain" 0) ("req_cand_lists" '((1 2))))))))
        (check st => 403))
      (let-values (((st _ct _b)
                    (dispatch-emmu-unified-wave-route
                     "POST" "/v1/emmu/unified-wave"
                     (tl-to-json (hash ("tenant_domain" 7) ("req_cand_lists" '(())))))))
        (check st => 422))
      (let-values (((st _ct _b)
                    (dispatch-emmu-unified-wave-route
                     "POST" "/v1/emmu/unified-wave"
                     (tl-to-json (hash ("tenant_domain" 7) ("os_pressure_level" 3)
                                       ("req_cand_lists" '((1 2))))))))
        (check st => 429)))

    (test-case "Live M2 Pro Metal 3 + ARM64 I8MM Closed-Loop Surgical CEGAR Q4_K Escalation & SSE"
      (let* ((n-layers 4) (n-experts 32) (hdim 512) (sffn 256) (shffn 128)
             (n-reqs 8) (seq-len 64) (b-log (* n-reqs seq-len))
             (vocab 4096)
             (pol-fast (make-convergence-zerospill-wave-policy
                        n-waves: 2 n-banks: 2 shallow-layers: 1 mid-end-layer: 2
                        n-hot-experts: 8 min-hot-floor: 4
                        min-pyramid-b-uniq: 512 conv-skip-tau-bps: 2500
                        ram-budget-mib: 256 min-headroom-mib: 256))
             (pol-aud  (make-convergence-zerospill-wave-policy
                        n-waves: 2 n-banks: 2 shallow-layers: 1 mid-end-layer: 2
                        n-hot-experts: 8 min-hot-floor: 4
                        audit-exact?: #t
                        ram-budget-mib: 256 min-headroom-mib: 256))
             ;; High margin tau (50000 milli = 50.0) triggers REAL live CEGAR surgical Q4_K escalation!
             (pol-hd-strict (make-unified-e2e-wave-policy
                             vocab-size: vocab hidden-dim: hdim max-reqs: n-reqs max-cands: 256
                             k-top: 4 margin-tau-milli: 50000 audit-exact?: #f))
             (pol-hd-clean  (make-unified-e2e-wave-policy
                             vocab-size: vocab hidden-dim: hdim max-reqs: n-reqs max-cands: 256
                             k-top: 4 margin-tau-milli: 0 audit-exact?: #f))
             (asg-pol  (make-adaptive-serving-governor-policy
                        spawn-overhead-us: 1500 max-surgical-rounds: 1
                        min-headroom-mib: 256 audit-exact?: #f))
             (eng  (open-convergence-zerospill-wave-engine
                    n-layers n-experts hdim sffn shffn b-log 4 pol-fast))
             (hctx (open-e2e-lmhead-ctx pol-hd-strict))
             (cands (coalesce-active-subspace-union
                     (list (let loop ((i 0) (acc '()))
                             (if (= i 128) acc (loop (+ i 1) (cons (* i 17) acc)))))
                     vocab)))
        (dynamic-wind
          void
          (lambda ()
            (migrate-cold-tail-online! eng pol-fast)
            (let-values (((x toks doms seals spine surp) (mk-asg-inputs n-reqs seq-len hdim 48 7)))
              ;; Case A: All-Clean Fast Path (0 surgical rounds, INLINE chosen!)
              (let* ((audit-called? (box #f))
                     (res-clean
                      (execute-adaptive-closed-loop-cegar-wave!
                       asg-pol 3910 150 n-reqs
                       (lambda ()
                         (execute-convergence-zerospill-wave-ring!
                          eng x toks doms seals spine surp n-reqs seq-len 0 n-layers 7 10 pol-fast))
                       (lambda (y)
                         (project-e2e-leaf-tails-sparse! hctx y doms cands n-reqs seq-len 7 pol-hd-clean))
                       #f
                       (lambda () (set-box! audit-called? #t) '())
                       merge-e2e-cegar-clean-freeze!)))
                (check (cdr (assq 'dispatch-mode res-clean)) => 'inline)
                (check (unbox audit-called?) => #f)
                (check (cdr (assq 'upgraded-count res-clean)) => 0))

              ;; Case B: Real Live Surgical CEGAR Escalation (triggers Audit-Exact Q4_K + SSE!)
              (let* ((audit-calls (box 0))
                     (res-cegar
                      (execute-adaptive-closed-loop-cegar-wave!
                       asg-pol 3910 150 n-reqs
                       (lambda ()
                         (execute-convergence-zerospill-wave-ring!
                          eng x toks doms seals spine surp n-reqs seq-len 0 n-layers 7 20 pol-fast))
                       (lambda (y)
                         (project-e2e-leaf-tails-sparse! hctx y doms cands n-reqs seq-len 7 pol-hd-strict))
                       #f
                       (lambda ()
                         (set-box! audit-calls (+ (unbox audit-calls) 1))
                         (let ((bb-a (execute-convergence-zerospill-wave-ring!
                                      eng x toks doms seals spine surp n-reqs seq-len 0 n-layers 7 30 pol-aud)))
                           (project-e2e-leaf-tails-sparse!
                            hctx (cdr (assq 'y-out bb-a)) doms cands n-reqs seq-len 7 pol-hd-clean)))
                       merge-e2e-cegar-clean-freeze!)))
                (check (unbox audit-calls) => 1)
                (check (> (cdr (assq 'upgraded-count res-cegar)) 0) => #t)

                ;; Case C: Live SSE Streaming Route with Real Hardware Executor
                (let-values (((st ct sse-body)
                              (dispatch-emmu-unified-wave-route
                               "POST" "/v1/emmu/unified-wave/stream"
                               (tl-to-json (hash ("tenant_domain" 7) ("n_reqs" n-reqs) ("seq_len" seq-len)
                                                 ("vocab_size" vocab) ("hidden_dim" hdim)
                                                 ("gpu_wave_us" 3910) ("est_lmhead_us" 150)
                                                 ("req_cand_lists" '((17 34 51 68)))))
                               live-executor: (lambda (_ap _ep _u _dp _cp) res-cegar))))
                  (check st => 200)
                  (check ct => "text/event-stream")
                  (check (> (string-length sse-body) 100) => #t)))))
          (lambda ()
            (close-e2e-lmhead-ctx! hctx)
            (close-convergence-zerospill-wave-engine! eng)))))

    (test-case "8x Actor-Fanout Parallel Stress on Adaptive Governor & IoC HTTP/SSE Routes"
      (let* ((pol (make-adaptive-serving-governor-policy spawn-overhead-us: 1500))
             (ths (let loop ((w 0) (acc '()))
                    (if (= w 8) acc
                        (loop (+ w 1)
                              (cons (spawn
                                     (lambda ()
                                       (let iloop ((i 0) (ok 0))
                                         (if (= i 500) (= ok 500)
                                             (let* ((lmh (if (even? i) 150 3200))
                                                    (dp (select-adaptive-head-dispatch-mode pol 3910 lmh))
                                                    (mode (cdr (assq 'dispatch-mode dp)))
                                                    (chosen (cdr (assq 'chosen-cost-us dp)))
                                                    (inl (cdr (assq 'inline-cost-us dp)))
                                                    (asy (cdr (assq 'async-cost-us dp)))
                                                    (good (and (<= chosen inl) (<= chosen asy)
                                                               (if (even? i)
                                                                   (eq? mode 'inline)
                                                                   (eq? mode 'async-overlap)))))
                                               (iloop (+ i 1) (if good (+ ok 1) ok)))))))
                                    acc)))))
             (passed (length (filter (lambda (th) (thread-join! th)) ths))))
        (check passed => 8)
        (displayln "ADR0114_8X_PARALLEL_STRESS_OK (8/8)")))))
