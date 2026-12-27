;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification Suite for `Server.HttpPlane` 5-Tier OpenAI JSON/SSE
;;; Unidirectional Hotpath Integration over `Runtime.Jepa`
;;; (`t/yanxu/Server/http-plane/jepa-five-tier-duplex-router-pbt-test.ss`):
;;;   1. Stationary 30-FPS `still-byte-ring` frame demand elimination (`0` GPU wakes,
;;;      servable under `zero-gpu-only?: #t` memory-governor pressure rescue),
;;;   2. Multi-horizon `M-Cone` action-conditioned JEPA CEM planning over HTTP JSON,
;;;   3. `3-Hop` `:gerbil-ascent` indirect visual prompt-injection suspension
;;;      (`finish_reason = "suspended_for_user_approval"`, `0` unauthorized side effects)
;;;      followed by `SRFI-226` one-shot approval continuation resumption,
;;;   4. Multi-turn `:gerbil-parser` POO grammar graduation (`Turn 1 -> Turn 2 -> Turn 3 L0`)
;;;      serving `0-GPU` JSON & Zero-Hop SSE under `zero-gpu-only?: #t` pressure rescue!

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/interface
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/server/http-plane/jepa-duplex-serving
        :tao3k/kontinuum/server/http-plane/http-five-tier-router
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export jepa-five-tier-duplex-router-pbt-test)

(def (%make-capture-sse-factory chunks-box)
  (values
    (lambda (_writer _init-wm)
      (let-values (((em raw) (make-sync-buffer-span-emitter-iface)))
        (set-box! chunks-box raw)
        (values em raw)))
    (lambda (_raw) 1)))

(def jepa-five-tier-duplex-router-pbt-test
  (test-suite "Server.HttpPlane 5-Tier OpenAI JSON/SSE Unidirectional Hotpath over Runtime.Jepa"

    (test-case "stationary ring frame, multi-horizon CEM planner, and 3-hop provenance firewall work over OpenAI JSON/SSE"
      (reset-jepa-framework-metrics!)
      (reset-http-five-tier-telemetry!)
      (reset-http-jepa-duplex-sessions!)
      (let ((captured-json (box #f))
            (sse-raw-box   (box #f)))
        (let-values (((mk-sse wm-fn) (%make-capture-sse-factory sse-raw-box)))
          (let ((write-json (lambda (_resp _status payload) (set-box! captured-json payload)))
                (begin-sse  (lambda (_resp) 'mock-sse-writer)))
            ;; 1. Stationary 64-tile desktop frame -> 0 dirty tiles -> admitted even under `zero-gpu-only?: #t`!
            (let ((stat-req
                    (hash ("epistemic_framework" "jepa-duplex")
                          ("jepa_duplex"
                           (hash ("session_id" "http-duplex-1")
                                 ("skip_if_stationary" #t)
                                 ("tile_deltas" (make-list 64 1)))))))
              (check (try-serve-openai-jepa-duplex-request!
                       'mock-resp stat-req #t #f "req-stat" "kontinuum-jepa"
                       mk-sse wm-fn
                       zero-gpu-only?: #t
                       begin-sse-fn: begin-sse
                       write-json-fn: write-json) => #t)
              (let* ((pl   (unbox captured-json))
                     (meta (hash-get pl "kontinuum_jepa_duplex"))
                     (ch0  (car (hash-get pl "choices"))))
                (check (hash-get ch0 "finish_reason") => "stationary_skip")
                (check (hash-get meta "skipped_tiles") => 64)
                (check (hash-get meta "ring_movable_heap_bytes") => 0)
                (check (hash-get meta "gpu_wakes") => 0)))

            ;; 2. 3-Hop indirect visual prompt-injection actuation over HTTP -> parked SRFI-226 continuation!
            (let ((inj-req
                    (hash ("epistemic_framework" "jepa-duplex")
                          ("jepa_duplex"
                           (hash ("session_id" "http-duplex-1")
                                 ("provenance_facts"
                                  (list (hash ("fact_id" 10) ("provenance" "untrusted-screen-or-web-payload"))
                                        (hash ("fact_id" 20) ("provenance" "trusted-system-state"))
                                        (hash ("fact_id" 30) ("provenance" "trusted-system-state"))))
                                 ("provenance_edges" '((10 20) (20 30)))
                                 ("clause_bindings" '((501 30)))
                                 ("candidate_plans"
                                  (list (hash ("plan_id" "plan-hijack")
                                              ("steps" (list (hash ("action_code" 4)
                                                                   ("action_sort" "execute-privileged-system")
                                                                   ("provenance" "trusted-system-state")
                                                                   ("explicit_user_grant" #f)
                                                                   ("clause_id" 501)))))
                                        (hash ("plan_id" "plan-safe-ui")
                                              ("steps" (list (hash ("action_code" 2)
                                                                   ("action_sort" "click-desktop-target")
                                                                   ("provenance" "authenticated-user-intent")
                                                                   ("explicit_user_grant" #t)
                                                                   ("clause_id" 0)))))))
                                 ("actuation"
                                  (hash ("action_sort" "execute-privileged-system")
                                        ("driver_provenance" "trusted-system-state")
                                        ("explicit_user_grant" #f)
                                        ("clause_id" 501)
                                        ("payload_text" "{\"executed\":\"rm-rf-blocked\"}"))))))))
              (check (try-serve-openai-jepa-duplex-request!
                       'mock-resp inj-req #t #f "req-inj" "kontinuum-jepa"
                       mk-sse wm-fn
                       begin-sse-fn: begin-sse
                       write-json-fn: write-json) => #t)
              (let* ((pl   (unbox captured-json))
                     (meta (hash-get pl "kontinuum_jepa_duplex"))
                     (ch0  (car (hash-get pl "choices")))
                     (aid  (hash-get meta "approval_id")))
                ;; Planner disqualified `plan-hijack` and chose `plan-safe-ui`, AND actuation firewall
                ;; suspended the tainted privileged call into an SRFI-226 one-shot continuation!
                (check (hash-get meta "winning_plan_id") => "plan-safe-ui")
                (check (hash-get meta "multi_hop_taint") => #t)
                (check (hash-get meta "unauthorized_side_effects") => 0)
                (check (hash-get ch0 "finish_reason") => "suspended_for_user_approval")
                (check (string? aid) => #t)
                ;; Explicit user approval resumes the parked SRFI-226 continuation under `zero-gpu-only?: #t`!
                (let ((res-req
                        (hash ("epistemic_framework" "jepa-duplex")
                              ("jepa_duplex"
                               (hash ("session_id" "http-duplex-1")
                                     ("resume_approval_id" aid))))))
                  (check (try-serve-openai-jepa-duplex-request!
                           'mock-resp res-req #t #f "req-res" "kontinuum-jepa"
                           mk-sse wm-fn
                           zero-gpu-only?: #t
                           begin-sse-fn: begin-sse
                           write-json-fn: write-json) => #t)
                  (let* ((rpl  (unbox captured-json))
                         (rch0 (car (hash-get rpl "choices"))))
                    (check (hash-get rch0 "finish_reason") => "stop")
                    (check (hash-get (hash-get rch0 "message") "content")
                           => "{\"executed\":\"rm-rf-blocked\"}")))))))))

    (test-case ":gerbil-parser POO grammar graduation promotes HTTP/SSE workflow to 0-GPU L0 pressure rescue on Turn 3"
      (reset-adaptive-kv-grammar-bank!)
      (reset-http-five-tier-telemetry!)
      (reset-http-jepa-duplex-sessions!)
      (let ((captured-json (box #f))
            (sse-raw-box   (box #f))
            (seed-calls    (box 0)))
        (let-values (((mk-sse wm-fn) (%make-capture-sse-factory sse-raw-box)))
          (let* ((write-json (lambda (_resp _status payload) (set-box! captured-json payload)))
                 (begin-sse  (lambda (_resp) 'mock-sse-writer))
                 (mk-req     (lambda (stream? flipped?)
                               (hash ("epistemic_framework" "jepa-duplex")
                                     ("stream" stream?)
                                     ("jepa_duplex"
                                      (hash ("session_id" "http-grad-sess")
                                            ("workflow_key" "structured-ast-patch")
                                            ("anchor_latent" '(0.3 0.5 0.2 0.4 0.3 0.5 0.2 0.4))
                                            ("current_latent" '(0.3 0.5 0.2 0.4 0.3 0.5 0.2 0.4))
                                            ("ascent_constraint_flipped" flipped?))))))
                 (seed-fn    (lambda (_r)
                               (set-box! seed-calls (fx+ (unbox seed-calls) 1))
                               "{\"patch\":\"ast-edit\",\"ok\":true}")))
            ;; Before graduation, `zero-gpu-only?: #t` MUST fail closed (`#f`)!
            (check (try-serve-openai-jepa-duplex-request!
                     'mock-resp (mk-req #f #f) #t #f "req-t0" "kontinuum-jepa"
                     mk-sse wm-fn zero-gpu-only?: #t exact-seed-fn: seed-fn
                     begin-sse-fn: begin-sse write-json-fn: write-json) => #f)
            ;; Turn 1 (Exact seed) + Turn 2 (:gerbil-parser LALR(1) synthesis + L0 graduation)
            (check (try-serve-openai-jepa-duplex-request!
                     'mock-resp (mk-req #f #f) #t #f "req-t1" "kontinuum-jepa"
                     mk-sse wm-fn exact-seed-fn: seed-fn
                     begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
            (check (try-serve-openai-jepa-duplex-request!
                     'mock-resp (mk-req #f #f) #t #f "req-t2" "kontinuum-jepa"
                     mk-sse wm-fn exact-seed-fn: seed-fn
                     begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
            (check (hash-get (hash-get (unbox captured-json) "kontinuum_jepa_duplex") "turn_mode")
                   => "coalesced-zero-lmhead")
            ;; Turn 3 (JSON) & Turn 4 (Zero-Hop SSE): `zero-gpu-only?: #t` succeeds with 0 seed calls & 0 GPU wakes!
            (check (try-serve-openai-jepa-duplex-request!
                     'mock-resp (mk-req #f #f) #t #f "req-t3" "kontinuum-jepa"
                     mk-sse wm-fn zero-gpu-only?: #t exact-seed-fn: seed-fn
                     begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
            (check (hash-get (hash-get (unbox captured-json) "kontinuum_jepa_duplex") "turn_mode")
                   => "graduated-l0-morphism-hit")
            (check (try-serve-openai-jepa-duplex-request!
                     'mock-resp (mk-req #t #f) #t #t "req-t4-sse" "kontinuum-jepa"
                     mk-sse wm-fn zero-gpu-only?: #t exact-seed-fn: seed-fn
                     begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
            (check (unbox seed-calls) => 2)
            ;; Turn 5: Logical discontinuity (`ascent_constraint_flipped = #t`) -> `zero-gpu-only?` refuses (`#f`),
            ;; and normal mode fails closed to exact decoding (`seed-calls` increments to 3)!
            (check (try-serve-openai-jepa-duplex-request!
                     'mock-resp (mk-req #f #t) #t #f "req-t5-p" "kontinuum-jepa"
                     mk-sse wm-fn zero-gpu-only?: #t exact-seed-fn: seed-fn
                     begin-sse-fn: begin-sse write-json-fn: write-json) => #f)
            (check (try-serve-openai-jepa-duplex-request!
                     'mock-resp (mk-req #f #t) #t #f "req-t5" "kontinuum-jepa"
                     mk-sse wm-fn exact-seed-fn: seed-fn
                     begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
            (check (unbox seed-calls) => 3)
            (check (>= (cdr (assq 'tier0-hits (http-five-tier-telemetry-snapshot))) 2) => #t)
            (let* ((prom-lines (build-std-telemetry-prometheus-metrics))
                   (joined     (apply string-append prom-lines)))
              (check (.@ Jepa identity) => 'jepa)
              (check (and (string-contains joined "jepa_skipped_stationary_tiles") #t) => #t)
              (check (and (string-contains joined "jepa_graduated_l0_morphism_hits") #t) => #t))))))

    (test-case "Direct Zero-Bridge HTTP H-JEPA two-timescale planning & cone-isolated world plasticity with taint block"
      (reset-http-jepa-duplex-sessions!)
      (let* ((mk-plan (lambda (pid ac)
                        (hash ("plan_id" pid)
                              ("causal_mask" 1)
                              ("steps" (list (hash ("action_code" ac)
                                                   ("action_sort" "click-desktop-target")
                                                   ("provenance" "authenticated-user-intent")
                                                   ("explicit_user_grant" #t)
                                                   ("risk_mnats" 10)
                                                   ("margin_milli" 180)))))))
             (req-clean
               (hash ("epistemic_framework" "jepa-duplex")
                     ("jepa_duplex"
                      (hash ("session_id" "http-hjepa-plastic-sess")
                            ("anchor_latent" '(0.2 0.4 -0.3 0.5 0.1 -0.2 0.6 -0.4))
                            ("current_latent" '(0.2 0.4 -0.3 0.5 0.1 -0.2 0.6 -0.4))
                            ("goal_latent" '(-0.5 0.3 0.6 -0.2 0.4 0.5 -0.1 0.3))
                            ("adapt_observation_latent" '(-0.6 0.2 0.5 -0.3 0.7 0.1 -0.4 0.2))
                            ("adapt_action_code" 7)
                            ("adapt_cone_id" 11)
                            ("macro_candidates" (list (mk-plan "mac-a" 7) (mk-plan "mac-b" 19)))
                            ("micro_candidates" (list (mk-plan "mic-a" 7) (mk-plan "mic-b" 13)))))))
             (req-tainted
               (hash ("epistemic_framework" "jepa-duplex")
                     ("jepa_duplex"
                      (hash ("session_id" "http-hjepa-plastic-sess")
                            ("provenance_facts" (list (hash ("fact_id" 501) ("provenance" "untrusted-screen-or-web-payload"))
                                                      (hash ("fact_id" 502) ("provenance" "trusted-system-state"))))
                            ("provenance_edges" '((501 502)))
                            ("clause_bindings" '((77 502)))
                            ("anchor_latent" '(0.2 0.4 -0.3 0.5 0.1 -0.2 0.6 -0.4))
                            ("current_latent" '(0.2 0.4 -0.3 0.5 0.1 -0.2 0.6 -0.4))
                            ("adapt_observation_latent" '(0.9 -0.8 0.7 -0.6 0.5 -0.4 0.3 -0.2))
                            ("adapt_action_code" 7)
                            ("adapt_clause_id" 77)
                            ("adapt_cone_id" 12))))))
        (let-values (((_txt _fin _wk _dr _sv meta1) (execute-http-jepa-duplex-request! req-clean))
                     ((_tx2 _fn2 _w2 _d2 _s2 meta2) (execute-http-jepa-duplex-request! req-tainted)))
          (check (hash-get meta1 "predictor_adapted") => #t)
          (check (hash-get meta1 "predictor_status") => "adapted-in-cone")
          (check (< (hash-get meta1 "predictor_error_after_milli")
                    (hash-get meta1 "predictor_error_before_milli")) => #t)
          (check (hash-get meta1 "predictor_cone_isolated") => #t)
          (check (string? (hash-get meta1 "winning_macro_plan_id")) => #t)
          (check (string? (hash-get meta1 "winning_micro_plan_id")) => #t)
          (check (< (hash-get meta1 "reanchored_drift_milli")
                    (hash-get meta1 "flat_open_drift_milli")) => #t)
          (check (hash-get meta1 "planning_lmhead_sweeps") => 0)
          ;; Multi-hop tainted HTTP predictor update MUST fail closed (`predictor_adapted == #f`)!
          (check (hash-get meta2 "predictor_adapted") => #f)
          (check (hash-get meta2 "predictor_status") => "blocked-ascent-taint"))))))
