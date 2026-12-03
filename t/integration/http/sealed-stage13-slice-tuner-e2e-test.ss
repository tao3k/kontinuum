;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XIII-1 + XIII-3 (ADR-0059 / ADR-0062 / ADR-0063) Sealed Live E2E Suite:
;;;   1. Cross-Backend Plan-VM 0-ULP Layer-Slice Conformance across BOTH Apple
;;;      Metal and Portable C11 CPU over ALL 3 model architectures (`GQA`,
;;;      `Hybrid-SSM`, `MLA-MoE`) with interleaved hot waves (`memcmp == 0`).
;;;   2. Live `kontinuum-serve` binary booted on a real file-backed `mmap`
;;;      Hybrid-SSM GGUF under `KONTINUUM_MAX_MEM_MB=4608` (4.5 GB envelope)
;;;      and `KONTINUUM_ROLLING_COLD_LAYERS=2` (live SRFI-226 rolling cold-layer
;;;      continuation + Stage XI/XII POO online tuner):
;;;        - Verifies `/health`, `/metrics` (`layer_slice_continuation`,
;;;          `online_profile_tuner`, `memory_governor`, `smp_executor`).
;;;        - Verifies greedy non-streaming, bit-identical SSE streaming,
;;;          O(1) COW multi-choice `n=4` shared-prefix fan-out, Byte-DFA
;;;          `json_object`, live `slice_segments_executed > 0`, exact
;;;          `Metal == CPU` generated text parity, `live_cow_slabs == 0`,
;;;          and clean `SIGTERM` shutdown (`rc == 0`).

(import :std/test
        :std/encoding/json
        :std/os/pid
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-stage13-slice-tuner-e2e-test)

(def (%rm-rf! path)
  (when (file-exists? path)
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def (%stop-clean! proc)
  (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
  (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 10.0 -1)))))
    (with-catch void (lambda () (close-port proc)))
    rc))

(def (%launch-stage13-server serve-bin model-path backend port)
  (let ((env-args
          (list (string-append "KONTINUUM_PORT=" (number->string port))
                (string-append "KONTINUUM_MODEL_DIR=" model-path)
                "KONTINUUM_FORMAT=gguf"
                "KONTINUUM_DTYPE=q8_0"
                (string-append "KONTINUUM_BACKEND=" backend)
                "KONTINUUM_KV_DTYPE=q8_0"
                "KONTINUUM_MAX_MEM_MB=4608"
                "KONTINUUM_ROLLING_COLD_LAYERS=2"
                "KONTINUUM_ARENA_BLOCKS=128"
                "KONTINUUM_MAX_SEQ_LEN=256"
                serve-bin "-:p4,max-heap=1G")))
    (open-process
      (list path: "/usr/bin/env"
            arguments: env-args
            stdin-redirection: #f
            stdout-redirection: #t
            stderr-redirection: #t))))

(def (%run-live-stage13-backend! serve-bin model-path backend)
  (let* ((port (%pick-free-port))
         (proc (%launch-stage13-server serve-bin model-path backend port))
         (prompt
           (string-append
             "Kontinuum Stage XIII live 4.5GB rolling cold-layer SRFI-226 "
             "continuation and POO online tuner verification over Hybrid-SSM "
             "with shared prefix COW multi-branch fanout. Report concise status."))
         (greedy-txt ""))
    (try
      (begin
        (%wait-health port proc 45.0)

        ;; 1. /health verifies backend, 0-ULP, and POO 4.5 GB rolling-cold-layers envelope
        (let-values (((st h) (%http-json port "GET" "/health")))
          (check st => 200)
          (check (%hget h "status") => "ok")
          (check (%hget h "backend") => backend)
          (check (%hget h "batch_invariant_0ulp") => #t)
          (let ((menv (%hpath h "runtime_profile" "memory_envelope")))
            (check (hash-table? menv) => #t)
            (check (%hget menv "max_unified_mb") => 4608)
            (check (%hget menv "rolling_cold_layers") => 2)))

        ;; 2. Non-streaming greedy decode under live rolling cold-layer slicing
        (let-values (((st1 r1)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                              ("max_completion_tokens" 10)
                              ("temperature" 0.0)
                              ("stream" #f)))))
          (check st1 => 200)
          (let* ((ch0 (car (%hget r1 "choices")))
                 (txt (%hget (%hget ch0 "message") "content")))
            (check (string? txt) => #t)
            (check (> (string-length txt) 0) => #t)
            (set! greedy-txt txt)))

        ;; 3. Bit-identical SSE streaming parity under live rolling slicing
        (let-values (((st2 chunks done?)
                      (%http-sse port "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                              ("max_completion_tokens" 10)
                              ("temperature" 0.0)
                              ("stream" #t)))))
          (check st2 => 200)
          (check done? => #t)
          (let ((sse-txt
                 (apply string-append
                   (map (lambda (c)
                          (let ((cs (%hget c "choices")))
                            (if (and (pair? cs) (hash-table? (%hget (car cs) "delta")))
                              (or (%hget (%hget (car cs) "delta") "content") "")
                              "")))
                        chunks))))
            (check sse-txt => greedy-txt)))

        ;; 4. O(1) COW multi-choice n=4 shared-prefix fanout (exact deterministic parity)
        (let-values (((st3 r3)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                              ("max_completion_tokens" 8)
                              ("n" 4)
                              ("temperature" 0.0)
                              ("stream" #f)))))
          (check st3 => 200)
          (let ((choices (%hget r3 "choices")))
            (check (length choices) => 4)
            (let ((c0 (%hget (%hget (car choices) "message") "content")))
              (for-each
                (lambda (c)
                  (check (%hget (%hget c "message") "content") => c0))
                (cdr choices)))))

        ;; 5. Lock-Free CAS Byte-DFA json_object constrained decode
        (let-values (((st4 r4)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                              ("max_completion_tokens" 16)
                              ("temperature" 0.0)
                              ("response_format" (hash ("type" "json_object")))
                              ("stream" #f)))))
          (check st4 => 200)
          (let* ((ch0 (car (%hget r4 "choices")))
                 (txt (%hget (%hget ch0 "message") "content")))
            (check (string? txt) => #t)
            (check (> (string-length txt) 0) => #t)))

        ;; 5b. Stage XIV-1 (ADR-0059 Lever 1 x Lever 3): live speculative_w=4 amortized
        ;;     across SRFI-226 rolling cold-layer slices with exact spec == greedy parity
        (let-values (((st5 r5)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                              ("max_completion_tokens" 10)
                              ("temperature" 0.0)
                              ("speculative_w" 4)
                              ("stream" #f)))))
          (check st5 => 200)
          (let* ((ch0 (car (%hget r5 "choices")))
                 (spec-txt (%hget (%hget ch0 "message") "content")))
            (check spec-txt => greedy-txt)))

        ;; 6. /metrics proves live SRFI-226 rolling slices + speculative slice waves executed, 0 leaks
        (let-values (((stm m) (%http-json port "GET" "/metrics")))
          (check stm => 200)
          (let ((lsc (%hget m "layer_slice_continuation"))
                (tun (%hget m "online_profile_tuner"))
                (gov (%hget m "memory_governor"))
                (exe (%hget m "smp_executor")))
            (check (hash-table? lsc) => #t)
            (check (hash-table? tun) => #t)
            (check (hash-table? gov) => #t)
            (check (hash-table? exe) => #t)
            (check (> (%hget lsc "slice_segments_executed") 0) => #t)
            (check (> (%hget lsc "slice_yields_total") 0) => #t)
            (check (> (%hget lsc "live_sliced_spec_waves") 0) => #t)
            (check (> (%hget lsc "live_sliced_spec_rows") 0) => #t)
            (check (%hget m "inflight_engine_slots") => 0)
            (check (%hget m "live_cow_slabs") => 0))))
      (finally
        (let ((rc (%stop-clean! proc)))
          (check rc => 0))))
    greedy-txt))

(def sealed-stage13-slice-tuner-e2e-test
  (test-suite "Stage XIII (ADR-0063): Cross-Backend Plan-VM Slicing & Live 4.5GB HTTP/SSE E2E"

    (test-case "1. Cross-Backend Plan-VM 0-ULP Layer Slicing (CPU + Metal x GQA/Hybrid-SSM/MLA-MoE)"
      (for-each
        (lambda (backend)
          (for-each
            (lambda (kind)
              (check (c-kont-verify-layer-slice-backend-0ulp backend 4 2 kind) => 1))
            '(0 1 2)))
        '("cpu" "metal")))

    (test-case "2. Live kontinuum-serve 4.5GB rolling cold-layer SRFI-226 + POO tuner HTTP/SSE E2E (Metal == CPU)"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (tmp-dir (string-append "/tmp/kont-stage13-e2e-" (number->string (getpid)))))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! tmp-dir)
        (try
          (begin
            (check (c-kont-emit-hybrid-ssm-e2e-fixture tmp-dir 6) => 1)
            (let* ((gguf-path (string-append tmp-dir "/model.gguf"))
                   (txt-metal (%run-live-stage13-backend! serve-bin gguf-path "metal"))
                   (txt-cpu   (%run-live-stage13-backend! serve-bin gguf-path "cpu")))
              (check txt-metal => txt-cpu)))
          (finally
            (%rm-rf! tmp-dir)))))))
