;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Unit Tests for `server/sampler-config.ss` and
;;; `server/online-cut-policy.ss`:
;;;   - OpenAI sampling parameter strict fail-closed validation (temperature,
;;;     top_p, top_k, repetition_penalty, seed, logprobs, top_logprobs)
;;;   - `parse-sampling-params` 64-bit seed masking, defaults & fast-path gate
;;;   - `build-openai-logprobs-obj` Chat vs Legacy Completions schema formatting
;;;   - `online-exec-plan->hash` & `online-solver-metrics` telemetry invariants

(import :std/test
        :tao3k/kontinuum/kernel/tile-schedule/online-solver
        :tao3k/kontinuum/server/sampler-config
        :tao3k/kontinuum/server/online-cut-policy)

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
        (check (string? (hash-ref m "mode")) => #t)))))
