;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for Online White-Box
;;; Thinking Serving Ingress (`server/http-plane/whitebox-thinking-ingress.ss`).

(import :std/test
        :tao3k/kontinuum/server/http-plane/whitebox-thinking-ingress)

(export whitebox-thinking-ingress-pbt-test)

(def whitebox-thinking-ingress-pbt-test
  (test-suite "server/http-plane/whitebox-thinking-ingress-pbt"

    (test-case "automatic L0 short-circuit, warm cache hit, DRed anti-zombie retraction, and zero-mutation miss"
      (reset-whitebox-thinking-ingress-metrics!)
      (reset-whitebox-thinking-sessions!)
      (let ((q-req (hash ("session_id" "sess-l0-audit")
                         ("messages" (list (hash ("role" "user")
                                                 ("content" "A train at 50 km/h leaves 3 hours earlier; a second train at 80 km/h chases it. In how many hours will it catch up?"))))
                         ("whitebox_thinking" (hash ("action" "l0_distill"))))))
        ;; Cold automatic L0 distillation: 0 GPU wakes, 0 risk, exact DFA-bound answer = 5
        (let-values (((h1 txt1 fin1 w1 r1 s1 m1)
                      (execute-http-whitebox-thinking-request! q-req)))
          (check h1 => #t)
          (check txt1 => "FINAL_ANSWER: 5")
          (check fin1 => "zero_gpu_l0_crystal")
          (check w1 => 0)
          (check r1 => 0)
          (check (> s1 0) => #t)
          (check (hash-ref m1 "cache_hit") => #f)
          (check (hash-ref m1 "dfa_bound") => #t))
        ;; Warm cache hit
        (let-values (((h2 txt2 _f2 w2 r2 _s2 m2)
                      (execute-http-whitebox-thinking-request! q-req)))
          (check h2 => #t)
          (check txt2 => "FINAL_ANSWER: 5")
          (check w2 => 0)
          (check r2 => 0)
          (check (hash-ref m2 "cache_hit") => #t))
        ;; Monotonic DRed retraction invalidates stale epoch (0 zombies)
        (let ((ret-req (hash ("session_id" "sess-l0-audit")
                             ("whitebox_thinking" (hash ("action" "retract_epoch"))))))
          (let-values (((hr _tr finr wr rr _sr mr)
                        (execute-http-whitebox-thinking-request! ret-req)))
            (check hr => #t)
            (check finr => "retracted")
            (check wr => 0)
            (check rr => 0)
            (check (hash-ref mr "new_dred_epoch") => 2)))
        ;; Re-querying after retraction must re-distill cleanly (cache_hit = #f)
        (let-values (((h3 txt3 _f3 w3 _r3 _s3 m3)
                      (execute-http-whitebox-thinking-request! q-req)))
          (check h3 => #t)
          (check txt3 => "FINAL_ANSWER: 5")
          (check w3 => 0)
          (check (hash-ref m3 "cache_hit") => #f)))
      ;; Non-symbolic prompt must miss cleanly with zero mutation and admit neural fallback
      (let* ((miss-req (hash ("session_id" "sess-l0-audit")
                             ("prompt" "Explain the philosophical implications of Gödel's theorem.")
                             ("auto_l0_distill" #t)))
             (dist     (whitebox-thinking-session-distiller "sess-l0-audit"))
             (ep0      (hash-ref (let-values (((_h _t _f _w _r _s m)
                                               (execute-http-whitebox-thinking-request! miss-req)))
                                   m)
                                 "live_dred_epoch")))
        (let-values (((hm _tm finm wm rm _sm mm)
                      (execute-http-whitebox-thinking-request! miss-req)))
          (check hm => #f)
          (check finm => "l0_miss_neural_fallback")
          (check wm => 0)
          (check rm => 0)
          (check (hash-ref mm "fallback_to_neural") => #t)
          (check (hash-ref mm "state_mutated") => #f)
          (check (hash-ref mm "live_dred_epoch") => ep0))))

    (test-case "online UMA task-circuit admission enforces budget and zero Base-Core evictions"
      (let ((ok-req  (hash ("session_id" "sess-uma")
                           ("whitebox_thinking"
                             (hash ("action" "compile_uma_circuit")
                                   ("n_experts" 128)
                                   ("spine_mib" 2200.0)
                                   ("q4_expert_mib" 2.5)
                                   ("q2_expert_mib" 1.25)
                                   ("uma_budget_mib" 4608.0)
                                   ("layer_histograms"
                                     '(((0 . 60) (1 . 25) (2 . 10) (3 . 5))
                                       ((4 . 70) (5 . 20) (6 . 10))))))))
            (bad-req (hash ("session_id" "sess-uma")
                           ("whitebox_thinking"
                             (hash ("action" "compile_uma_circuit")
                                   ("n_experts" 128)
                                   ("spine_mib" 5000.0)
                                   ("q4_expert_mib" 2.5)
                                   ("q2_expert_mib" 1.25)
                                   ("uma_budget_mib" 4608.0))))))
        (let-values (((h1 t1 f1 w1 r1 _s1 m1)
                      (execute-http-whitebox-thinking-request! ok-req)))
          (check h1 => #t)
          (check t1 => "uma_task_circuit_admitted")
          (check f1 => "stop")
          (check w1 => 0)
          (check r1 => 0)
          (check (hash-ref m1 "admitted") => #t)
          (check (hash-ref m1 "base_core_evictions") => 0)
          (check (<= (hash-ref m1 "active_circuit_mib") 4608.0) => #t))
        (let-values (((h2 t2 f2 w2 _r2 _s2 m2)
                      (execute-http-whitebox-thinking-request! bad-req)))
          (check h2 => #t)
          (check t2 => "uma_task_circuit_rejected")
          (check f2 => "uma_budget_exceeded")
          (check w2 => 0)
          (check (hash-ref m2 "admitted") => #f))))

    (test-case "bounded orthogonal repulsion enforces retry cap, zero extra tokens, and 105 mnat gate"
      (let ((rep-req (hash ("session_id" "sess-rep")
                           ("whitebox_thinking"
                             (hash ("action" "bounded_repulsion")
                                   ("max_retries" 99)
                                   ("base_alpha" 1.5)
                                   ("conformal_risk_mnats" 22)
                                   ("dfa_bound" #t)))))
            (hi-risk (hash ("session_id" "sess-rep")
                           ("whitebox_thinking"
                             (hash ("action" "bounded_repulsion")
                                   ("conformal_risk_mnats" 140)
                                   ("dfa_bound" #t))))))
        ;; Clamps requested max_retries=99 down to constitutional cap=4
        (let-values (((h1 txt1 fin1 w1 r1 _s1 m1)
                      (execute-http-whitebox-thinking-request!
                        rep-req
                        repulsion-fn: (lambda (cap a0)
                                        (check cap => 4)
                                        (check a0 => 1.5)
                                        (values #t 2 1.85 "FINAL_ANSWER: 42" -4.8 2.9 43)))))
          (check h1 => #t)
          (check txt1 => "FINAL_ANSWER: 42")
          (check fin1 => "repulsion_escaped")
          (check w1 => 2)
          (check (<= r1 105) => #t)
          (check (hash-ref m1 "extra_prompt_toks") => 0)
          (check (hash-ref m1 "restored_pos") => 43))
        ;; Rejects conformal risk > 105 mnats before executing any GPU wave
        (let-values (((h2 _t2 fin2 w2 r2 _s2 m2)
                      (execute-http-whitebox-thinking-request! hi-risk)))
          (check h2 => #t)
          (check fin2 => "conformal_risk_rejected")
          (check w2 => 0)
          (check r2 => 140)
          (check (hash-ref m2 "admitted") => #f))))

    (test-case "single-wave M-Cone multi-branch probe conserves lineage and dominates serial cost"
      (let ((mc-req (hash ("session_id" "sess-mcone")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_probe")
                                  ("candidate_tokens" '(101 202 303 404 505 606 707 808))
                                  ("unit_wave_ms" 22.62))))))
        (let-values (((h txt fin w r s m)
                      (execute-http-whitebox-thinking-request!
                        mc-req
                        mcone-eval-fn: (lambda (cands)
                                         (check (length cands) => 8)
                                         (values 0 '(11 22 33 44 55 66 77 88)
                                                 '(1.2 4.9 2.1 0.8 3.3 1.9 2.4 0.5)
                                                 1 45.64 43 43)))))
          (check h => #t)
          (check txt => "22")
          (check fin => "mcone_single_wave_ok")
          (check w => 1)
          (check r => 0)
          (check (> s 0) => #t)
          (check (hash-ref m "lineage_conserved") => #t)
          (check (> (hash-ref m "effective_speedup") 3.5) => #t))))

    (test-case "OpenAI JSON response and zero-gpu-only memory-pressure rescue wiring"
      (let ((captured #f)
            (req (hash ("session_id" "sess-openai-wire")
                       ("prompt" "What is the remainder when 3^13 is divided by 11?")
                       ("whitebox_thinking" (hash ("action" "l0_distill"))))))
        (check (probe-http-whitebox-thinking-zero-gpu-ready? req) => #t)
        (let ((ok? (try-serve-openai-whitebox-thinking-request!
                     'mock-resp req #t #f "chatcmpl-wb-1" "openjev-4b"
                     zero-gpu-only?: #t
                     write-json-fn: (lambda (_r status body)
                                      (set! captured (cons status body))))))
          (check ok? => #t)
          (check (pair? captured) => #t)
          (let* ((body (cdr captured))
                 (meta (hash-ref body "kontinuum_whitebox_thinking")))
            (check (hash-ref meta "l0_hit") => #t)
            (check (hash-ref meta "gpu_wakes") => 0)
            (check (hash-ref meta "risk_mnats") => 0))))
      ;; Zero-GPU-only mode must reject GPU-requiring M-Cone probes without mutating response
      (let ((gpu-req (hash ("session_id" "sess-openai-wire")
                           ("whitebox_thinking"
                             (hash ("action" "mcone_probe")
                                   ("candidate_tokens" '(10 20)))))))
        (check (probe-http-whitebox-thinking-zero-gpu-ready? gpu-req) => #f)
        (check (try-serve-openai-whitebox-thinking-request!
                 'mock-resp gpu-req #t #f "chatcmpl-wb-2" "openjev-4b"
                 zero-gpu-only?: #t)
               => #f)))))
