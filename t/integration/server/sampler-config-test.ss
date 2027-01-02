;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Unit Tests for `server/actor-protocol/features/epistemic-control/sampler-config.ss` and
;;; `runtime/residency/features/online-cut-policy/policy.ss`:
;;;   - OpenAI sampling parameter strict fail-closed validation (temperature,
;;;     top_p, top_k, repetition_penalty, seed, logprobs, top_logprobs)
;;;   - `parse-sampling-params` 64-bit seed masking, defaults & fast-path gate
;;;   - `build-openai-logprobs-obj` Chat vs Legacy Completions schema formatting
;;;   - `online-exec-plan->hash` & `online-solver-metrics` telemetry invariants

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :tao3k/kontinuum/kernel/tile-schedule/online-solver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/policy)

(export sampler-config-test)

(def sampler-config-test
  (test-suite "server/sampler-config & online-cut-policy unit invariants"
    (test-case "validate-sampling-request rejects out-of-range inputs fail-closed"
      (check (validate-sampling-request (hash ("temperature" 0.7) ("top_p" 0.9) ("top_k" 40)
                                              ("repetition_penalty" 1.1) ("seed" 42)
                                              ("logprobs" #t) ("top_logprobs" 5))) => #f)
      (check (string? (validate-sampling-request (hash ("temperature" -0.1)))) => #t)
      (check (string? (validate-sampling-request (hash ("temperature" 2.5)))) => #t)
      (check (string? (validate-sampling-request (hash ("top_p" 0.0)))) => #t)
      (check (string? (validate-sampling-request (hash ("top_p" 1.2)))) => #t)
      (check (string? (validate-sampling-request (hash ("top_k" -1)))) => #t)
      (check (string? (validate-sampling-request (hash ("repetition_penalty" 0.9)))) => #t)
      (check (string? (validate-sampling-request (hash ("repetition_penalty" 2.5)))) => #t)
      (check (string? (validate-sampling-request (hash ("seed" 1.5)))) => #t)
      (check (string? (validate-sampling-request (hash ("logprobs" 25)))) => #t)
      (check (string? (validate-sampling-request (hash ("top_logprobs" 21)))) => #t))

    (test-case "parse-sampling-params defaults, 64-bit seed masking & host-sampler gate"
      (let ((greedy (parse-sampling-params (hash) 77)))
        (check (sampling-params-needs-host-sampler? greedy) => #f)
        (check (sampling-params-temperature greedy) => 0.0)
        (check (sampling-params-top-p greedy) => 1.0)
        (check (sampling-params-top-k greedy) => 0)
        (check (sampling-params-seed greedy) => 77))
      (let ((stoch (parse-sampling-params
                     (hash ("temperature" 0.8) ("top_p" 0.95) ("top_k" 32)
                           ("repetition_penalty" 1.15) ("seed" -1)
                           ("logprobs" #t) ("top_logprobs" 4))
                     0)))
        (check (sampling-params-needs-host-sampler? stoch) => #t)
        (check (sampling-params-seed stoch) => #xffffffffffffffff)
        (check (sampling-params-logprobs? stoch) => #t)
        (check (sampling-params-top-logprobs stoch) => 4))
      (let ((lp-only (parse-sampling-params (hash ("logprobs" #t)) 0)))
        (check (sampling-params-needs-host-sampler? lp-only) => #t)))

    (test-case "build-openai-logprobs-obj formats Chat & Completions payloads"
      (check (build-openai-logprobs-obj #t '()) => #f)
      (let* ((e1 (hash ("token" "Paris") ("logprob" -0.05)
                       ("top_logprobs" (list (hash ("token" "Paris") ("logprob" -0.05))
                                             (hash ("token" "Lyon")  ("logprob" -3.10))))))
             (chat-obj (build-openai-logprobs-obj #t (list e1)))
             (comp-obj (build-openai-logprobs-obj #f (list e1))))
        (check (length (hash-ref chat-obj "content")) => 1)
        (check (hash-ref comp-obj "tokens") => '("Paris"))
        (check (hash-ref comp-obj "token_logprobs") => '(-0.05))
        (let ((tmap (car (hash-ref comp-obj "top_logprobs"))))
          (check (hash-ref tmap "Paris") => -0.05)
          (check (hash-ref tmap "Lyon") => -3.10))))

    (test-case "online-exec-plan->hash & online-solver-metrics expose structured telemetry"
      (let* ((plan (synthesize-device-exec-plan "cpu" 256 16 64 16))
             (h (online-exec-plan->hash plan))
             (m (online-solver-metrics)))
        (check (hash-ref h "backend") => "cpu")
        (check (hash-ref h "feasible") => #t)
        (check (string? (hash-ref h "cut_policy")) => #t)
        (check (integer? (hash-ref h "prefill_chunk")) => #t)
        (check (hash-key? m "solves") => #t)
        (check (string? (hash-ref m "mode")) => #t)))

    (test-case "persistent-pool fanout-sample-logits-f32! achieves W=1 == W=4 parity, NaN isolation & UNSAT fail-closed"
      (let* ((V 128)
             (R 12)
             (jobs (make-vector R #f))
             (empty-ids (make-s32vector 0 0))
             (empty-vals (make-f64vector 0 0.0))
             (unsat-bs (emmu-bitset-create V))
             (half-bs  (emmu-bitset-create V)))
        (emmu-bitset-clear-all! unsat-bs)
        (emmu-bitset-clear-all! half-bs)
        (let lp ((i 0))
          (when (< i V)
            (when (= (modulo i 2) 0) (emmu-bitset-allow! half-bs i))
            (lp (+ i 1))))
        (let ilp ((i 0))
          (when (< i R)
            (let ((lv (make-f32vector V 0.0)))
              (let vlp ((j 0))
                (when (< j V)
                  (f32vector-set! lv j (* 0.2 (exact->inexact (- (modulo (+ (* i 17) (* j 7)) 23) 11))))
                  (vlp (+ j 1))))
              ;; Inject stray NaN into slot 3 of every row to verify NaN isolation.
              (f32vector-set! lv 3 +nan.0)
              (vector-set! jobs i
                (vector lv
                        (cond ((= i 0) unsat-bs) ((= (modulo i 2) 1) half-bs) (else #f))
                        (list 2 4 2) #t
                        0.8 0.9 0.05 16 1.15 0.2 0.1
                        (+ 1000 (* i 31)) (+ i 1) 4
                        empty-ids empty-vals 0)))
            (ilp (+ i 1))))
        (let ((t1 (make-s32vector R -1)) (c1 (make-f64vector R 0.0))
              (n1 (make-s32vector R 0))  (i1 (make-s32vector (* R 20) 0))
              (l1 (make-f64vector (* R 20) 0.0))
              (t4 (make-s32vector R -1)) (c4 (make-f64vector R 0.0))
              (n4 (make-s32vector R 0))  (i4 (make-s32vector (* R 20) 0))
              (l4 (make-f64vector (* R 20) 0.0))
              (w0 (fanout-sample-waves-count)))
          (check (fanout-sample-logits-f32! V jobs t1 c1 n1 i1 l1 4 1) => 1)
          (check (fanout-sample-logits-f32! V jobs t4 c4 n4 i4 l4 4 4) => 4)
          (check (> (fanout-sample-waves-count) w0) => #t)
          (check (s32vector-ref t1 0) => -1)
          (check (equal? t1 t4) => #t)
          (check (equal? c1 c4) => #t)
          (check (equal? n1 n4) => #t)
          (check (equal? i1 i4) => #t)
          (check (equal? l1 l4) => #t)
          (let lp ((i 1))
            (when (< i R)
              (check (and (>= (s32vector-ref t4 i) 0) (< (s32vector-ref t4 i) V)) => #t)
              (check (finite? (f64vector-ref c4 i)) => #t)
              (when (= (modulo i 2) 1)
                (check (= (modulo (s32vector-ref t4 i) 2) 0) => #t))
              (lp (+ i 1))))
          (shutdown-default-actor-pool!)
          (emmu-bitset-destroy! unsat-bs)
          (emmu-bitset-destroy! half-bs))))))
