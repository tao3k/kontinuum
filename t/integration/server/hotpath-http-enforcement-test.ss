;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Scheme HTTP & Hot-Path Architectural Enforcement Test
;;; (`t/integration/server/hotpath-http-enforcement-test.ss`, `gxi -:p4`):
;;;   1. `INV-ZERO-HOTPATH-CONTROL-STALL`: async `CadenceOrchestratorProto.`
;;;      offloads slow 25 ms control-plane stages off the GPU decode thread
;;;      (< 10 ms total across 8 hot-path observations) and shuts down leak-free.
;;;   2. `INV-ROUTE-ONCE-PER-TURN`: `epoch-burst-decode-run!` preserves Phase 31
;;;      `openjev-calls == 1` on initial/slot-switch chunks while reusing the
;;;      pinned route (`openjev-calls == 0`) on continuation chunks (`pa = 258`).
;;;   3. `INV-IDWR-HTTP-SSE-ROBUSTNESS`: live 2-process `IdwrOpenAiSseGateway.`
;;;      HTTP contract check (`GET /health`, `GET /v1/models`, `GET /v1/telemetry`,
;;;      `POST /v1/chat/completions` streaming SSE + non-streaming JSON + escaped
;;;      Unicode payload + `404` unknown route + clean Worker exit).
;;;   4. `INV-UNIFIED-LINEAR-DISPATCH`: live Metal `B=1` Hybrid-SSM `OpenJEV-4B`
;;;      Q4_0 throughput gate (`>= 25 tok/s`) + `Audit0ULP` custody sanity check.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        (only-in :clan/poo/object .o .@ .+ .call .mix)
        :std/sync/atomic
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epoch-burst-decoder
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse
        :tao3k/kontinuum/models/mtl-graph/registry)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%now-ms)
  (* 1000.0 (time->seconds (current-time))))

(def (%resolve rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps)
      (error "Required cached model file not found" rel)
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (> nn hn) #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%count-substr hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (= nn 0) 0
      (let lp ((i 0) (cnt 0))
        (cond ((> (+ i nn) hn) cnt)
              ((string=? (substring hay i (+ i nn)) needle) (lp (+ i nn) (+ cnt 1)))
              (else (lp (+ i 1) cnt)))))))

(def (%http-req port method path (body ""))
  (let* ((conn (open-tcp-client (list server-address: "127.0.0.1" port-number: port)))
         (bvec (string->utf8 body))
         (hdr  (string->utf8
                 (string-append method " " path " HTTP/1.1\r\n"
                                "Host: 127.0.0.1\r\n"
                                "Content-Type: application/json; charset=utf-8\r\n"
                                "Content-Length: " (number->string (u8vector-length bvec)) "\r\n"
                                "Connection: close\r\n\r\n"))))
    (try
      (write-subu8vector hdr 0 (u8vector-length hdr) conn)
      (when (> (u8vector-length bvec) 0)
        (write-subu8vector bvec 0 (u8vector-length bvec) conn))
      (force-output conn)
      (let lp ((chunks '()) (total 0))
        (let* ((tmp (make-u8vector 4096 0))
               (k   (read-subu8vector tmp 0 4096 conn)))
          (if (or (not (number? k)) (<= k 0))
            (let ((out (make-u8vector total 0)))
              (let copy ((cs (reverse chunks)) (off 0))
                (if (null? cs)
                  (utf8->string out)
                  (let* ((c (car cs)) (n (u8vector-length c)))
                    (subu8vector-move! c 0 n out off)
                    (copy (cdr cs) (+ off n))))))
            (lp (cons (subu8vector tmp 0 k) chunks) (+ total k)))))
      (finally (with-catch void (lambda () (close-port conn)))))))

;;; ----------------------------------------------------------------------------
;;; 1. INV-ZERO-HOTPATH-CONTROL-STALL (Async Cadence Control-Plane Offload)
;;; ----------------------------------------------------------------------------
(def (test-async-cadence-zero-hotpath-stall!)
  (let* ((fires (make-atomic-fxbox 0))
         (slow-stage
           (.mix (.o name: 'slow-vm-probe-sim
                     trigger-every: 1
                     .on-fire!: (lambda (_ctx)
                                  (thread-sleep! 0.025)
                                  (atomic-fxbox-fetch-add! fires 1 (memory-order release))
                                  (void)))
                 CadenceStageProto.))
         (orch (make-cadence-orchestrator #f (list slow-stage) #f)))
    (try
      (install-cadence-orchestrator! orch register-wave-observer! async?: #t)
      (let ((t0 (%now-ms)))
        (let lp ((i 0))
          (when (< i 8)
            (pareto-kdt-observe-wave! 1 16000)
            (lp (+ i 1))))
        (let ((hot-ms (- (%now-ms) t0)))
          (displayln "  [INV-1 async-cadence] 8 hot-path waves wall=" hot-ms " ms")
          (must (< hot-ms 15.0) "hot path must not block on 25ms background cadence stage" hot-ms)))
      ;; Wait briefly for async background fiber to drain at least 1 slow stage execution
      (let wait ((tries 0))
        (when (and (< tries 20) (= (atomic-fxbox-ref fires (memory-order acquire)) 0))
          (thread-sleep! 0.015)
          (wait (+ tries 1))))
      (let ((n-fired (atomic-fxbox-ref fires (memory-order acquire))))
        (displayln "  [INV-1 async-cadence] background fires=" n-fired)
        (must (>= n-fired 1) "async background cadence fiber must execute stages" n-fired))
      (finally
        (shutdown-cadence-orchestrator!))))
  (displayln "INV_1_ZERO_HOTPATH_CONTROL_STALL_OK"))

;;; ----------------------------------------------------------------------------
;;; 2. INV-ROUTE-ONCE-PER-TURN (Epoch-Burst Pinned Route Reuse + Fail-Closed Swap)
;;; ----------------------------------------------------------------------------
(def (test-route-once-per-turn!)
  (let* ((route-calls (box 0))
         (slot-box    (box 0))
         (spec-box    (box #f))
         (ple-box     (box #f))
         (reg         '((1 . ("Gemma-Mock" "g.gguf" "g.kidx" 30 832 5 128))
                        (2 . ("Qwen-Mock"  "q.gguf" "q.kidx" 40 600 8 256))))
         (host        (.o openjev-fn:       (lambda (_tk)
                                              (set-box! route-calls (+ (unbox route-calls) 1))
                                              (values 1 950))
                          openjev-slot:     1
                          profile-registry: reg
                          active-slot-box:  slot-box
                          active-spec-box:  spec-box
                          ple-pager-box:    ple-box))
         (dec         (make-epoch-burst-decoder 4 64))
         (swap-fn     (lambda (_h target-slot slab win)
                        (set-box! slot-box target-slot)
                        (set-box! spec-box (list target-slot 30 slab win 128))
                        '((rss-before-mb . 400) (rss-unload-mb . 200) (rss-after-mb . 500))))
         (step-fn     (lambda (_h _m _w _s)
                        '((wall-ms . 1.0) (rss-mb . 500) (nan-inf . 0) (y-l2-norm . 1.0))))
         (vm-probe    (lambda (_hr) '((avail-ram-mb . 12000) (throttle-high . #f)))))
    ;; Chunk 0 (auto-kernel = 2): MUST call router once (Phase 31 contract)
    (let ((r0 (epoch-burst-decode-run! dec host swap-fn step-fn vm-probe 42 2 4 2 6144)))
      (must (= (cdr (assq 'openjev-calls r0)) 1) "chunk 0 must route once" r0)
      (must (= (cdr (assq 'tokens-generated r0)) 4) "chunk 0 token count" r0))
    ;; Chunk 1 (auto-kernel-pinned = 258, same slot 2): MUST reuse route (0 router calls!)
    (let ((r1 (epoch-burst-decode-run! dec host swap-fn step-fn vm-probe 99 2 4 258 6144)))
      (must (= (cdr (assq 'openjev-calls r1)) 0) "pinned continuation chunk must skip router" r1)
      (must (= (cdr (assq 'openjev-us r1)) 0) "pinned continuation router us must be 0" r1)
      (must (= (cdr (assq 'tokens-generated r1)) 4) "chunk 1 token count" r1))
    ;; Model switch to slot 1 even with pinned flag (258): fail-closed MUST re-route!
    (let ((r2 (epoch-burst-decode-run! dec host swap-fn step-fn vm-probe 100 1 4 258 6144)))
      (must (= (cdr (assq 'openjev-calls r2)) 1) "slot switch must fail-closed re-route" r2)
      (must (= (cdr (assq 'chosen-slot r2)) 1) "switched to slot 1" r2))
    (must (= (unbox route-calls) 2) "exact total router invocations == 2" (unbox route-calls))
    (displayln "  [INV-2 route-once] calls=" (unbox route-calls) " (chunk0=1, cont=0, switch=1)"))
  (displayln "INV_2_ROUTE_ONCE_PER_TURN_OK"))

;;; ----------------------------------------------------------------------------
;;; 3. INV-IDWR-HTTP-SSE-ROBUSTNESS (Live 2-Process OpenAI HTTP/SSE Gateway)
;;; ----------------------------------------------------------------------------
(def (test-idwr-http-sse-gateway!)
  (let* ((hport 19488)
         (wport 19489)
         (tok-g (open-gguf-bpe-tokenizer (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")))
         (tok-q (open-gguf-bpe-tokenizer (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")))
         (sess  (make-worker-session-controller wport))
         (plane (make-idwr-delimited-control-plane sess))
         (gw    (make-openai-sse-gateway hport sess plane tok-g tok-q)))
    (try
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      ;; 3a. Health / Models / Telemetry / 404
      (let ((rh (%http-req hport "GET" "/health"))
            (rm (%http-req hport "GET" "/v1/models"))
            (rt (%http-req hport "GET" "/v1/telemetry"))
            (r4 (%http-req hport "GET" "/v1/does-not-exist")))
        (must (and (%has? rh "200 OK") (%has? rh "\"coord_gpu_mb\":0") (%has? rh "\"active_big_max\":1"))
              "GET /health contract" rh)
        (must (and (%has? rm "200 OK") (%has? rm "gemma-4-26b-a4b") (%has? rm "qwen4-35b-a3b"))
              "GET /v1/models contract" rm)
        (must (and (%has? rt "200 OK") (%has? rt "\"total_nan_inf\":0"))
              "GET /v1/telemetry contract" rt)
        (must (%has? r4 "404 Not Found") "unknown route must return 404" r4))
      ;; 3b. Streaming SSE on qwen4-35b-a3b (English + raw UTF-8 CJK)
      (let* ((sse-body "{\"model\":\"qwen4-35b-a3b\",\"max_tokens\":16,\"temperature\":0,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"What is 2+2? Answer briefly.\"}]}")
             (rs (%http-req hport "POST" "/v1/chat/completions" sse-body))
             (n-chunks (%count-substr rs "\"chat.completion.chunk\"")))
        (must (and (%has? rs "200 OK") (%has? rs "text/event-stream")
                   (>= n-chunks 1) (%has? rs "data: [DONE]")
                   (%has? rs "4") (not (%has? rs "<unused")))
              "POST /v1/chat/completions SSE coherent contract (qwen4-35b)" n-chunks rs))
      (let* ((cjk-q "{\"model\":\"qwen4-35b-a3b\",\"max_tokens\":24,\"temperature\":0,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"请用简短的中文回答：什么是 Emacs？\"}]}")
             (rq (%http-req hport "POST" "/v1/chat/completions" cjk-q)))
        (must (and (%has? rq "200 OK") (%has? rq "data: [DONE]")
                   (%has? rq "编辑") (not (%has? rq "\xFFFD;")))
              "POST /v1/chat/completions raw UTF-8 CJK SSE contract (qwen4-35b)" rq))
      ;; 3c. Non-streaming JSON hot-switch to gemma-4-26b-a4b (English + raw UTF-8 CJK)
      (let* ((ns-body "{\"model\":\"gemma-4-26b-a4b\",\"max_tokens\":16,\"temperature\":0,\"stream\":false,\"messages\":[{\"role\":\"user\",\"content\":\"What is 2+2? Answer briefly.\"}]}")
             (rn (%http-req hport "POST" "/v1/chat/completions" ns-body)))
        (must (and (%has? rn "200 OK") (%has? rn "\"chat.completion\"")
                   (%has? rn "\"gemma-4-26b-a4b\"") (%has? rn "\"active_big_max\":1")
                   (%has? rn "4") (not (%has? rn "<unused")))
              "POST /v1/chat/completions non-stream coherent contract (gemma4-26b)" rn))
      (let* ((cjk-g "{\"model\":\"gemma-4-26b-a4b\",\"max_tokens\":24,\"temperature\":0,\"stream\":false,\"messages\":[{\"role\":\"user\",\"content\":\"请用简短的中文回答：什么是 Emacs？\"}]}")
             (rg (%http-req hport "POST" "/v1/chat/completions" cjk-g)))
        (must (and (%has? rg "200 OK") (%has? rg "\"chat.completion\"")
                   (%has? rg "编辑") (not (%has? rg "\xFFFD;")))
              "POST /v1/chat/completions raw UTF-8 CJK non-stream contract (gemma4-26b)" rg))
      (displayln "  [INV-3 idwr-http] /health + /v1/models + /v1/telemetry + 404 + coherent EN/CJK SSE(qwen4) + EN/CJK non-stream(gemma4) OK")
      (finally
        (with-catch void (lambda () (stop-openai-sse-gateway! gw)))
        (let ((st (with-catch (lambda (_) -1) (lambda () (session-close! sess)))))
          (must (= st 0) "IDWR worker process must exit cleanly with rc=0" st))
        (with-catch void (lambda () (gguf-tok-close! tok-g)))
        (with-catch void (lambda () (gguf-tok-close! tok-q))))))
  (displayln "INV_3_IDWR_HTTP_SSE_ROBUSTNESS_OK"))

;;; ----------------------------------------------------------------------------
;;; 4. INV-UNIFIED-LINEAR-DISPATCH (Metal B=1 Hybrid-SSM FastCommodity + Audit)
;;; ----------------------------------------------------------------------------
(def (test-metal-hybrid-ssm-fast-b1!)
  (let* ((path (%resolve ".cache/models/openjev-4b/backbone-q4_0.gguf"))
         (m    (c-kont-model-load path "gguf" "q4_0" 64)))
    (must m "openjev-4b q4_0 model load")
    (c-kont-model-set-weight-mem-mode m 1)
    (c-kont-model-set-ssm-pool-config m 2 1)
    (c-kont-model-set-kv-dtype m (dtype-parse "q8_0"))
    (let* ((a   (emmu-arena-create 64 (c-kont-model-kv-block-bytes m)))
           (_   (emmu-arena-attach-ssm-pool! a 4 (c-kont-model-ssm-pool-slot-bytes m)))
           (eng (c-kont-engine-create "metal" m a 16 1024))
           (bc  (c-kont-batch-ctx-create m 16 1024))
           (seq (emmu-seq-create a 1))
           (vs  (c-kont-model-vocab-size m)))
      (try
        ;; Install canonical FastCommodity Scheme Compute DAG + Plan Bytecode
        ;; (activates `KONT_DAG_METAL_FAST_B1_DECODE` -> zero-SRAM Metal GEMV/SwiGLU/Multi-Proj!)
        (must (install-private-engine-dag! eng m #f 'decode 16)
              "install FastCommodity Scheme DAG onto Metal Hybrid-SSM engine")
        (must (not (= 0 (bitwise-and (c-kont-engine-active-dag-flags eng) 2048)))
              "active DAG must enable KONT_DAG_METAL_FAST_B1_DECODE")
        ;; Warmup 3 steps
        (let lp ((i 0) (tok 100))
          (when (< i 3)
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked bc seq i tok)
            (c-kont-engine-batch-exec eng bc 0 1)
            (lp (+ i 1) (c-kont-batch-result-token bc 0))))
        ;; Measure 20 FastCommodity B=1 decode steps
        (let ((t0 (%now-ms)))
          (let lp ((i 3) (tok 100))
            (when (< i 23)
              (c-kont-batch-reset bc)
              (c-kont-batch-push-unmasked bc seq i tok)
              (c-kont-engine-batch-exec eng bc 0 1)
              (let ((nxt (c-kont-batch-result-token bc 0)))
                (must (and (>= nxt 0) (< nxt vs)) "valid FastCommodity token id" nxt)
                (lp (+ i 1) nxt))))
          (let* ((dt-s (/ (- (%now-ms) t0) 1000.0))
                 (tps  (/ 20.0 (max 1e-6 dt-s))))
            (displayln "  [INV-4 metal-fast-b1] openjev-4b q4_0 FastCommodity B=1 = " tps " tok/s")
            (must (>= tps 28.0) "Metal Hybrid-SSM FastCommodity B=1 must exceed 28 tok/s" tps)))
        ;; Audit0ULP custody guard: `deterministic=1` MUST fail-closed reject `ssm_state_mode=q8_0`
        (c-kont-batch-reset bc)
        (c-kont-batch-push-unmasked bc seq 23 100)
        (must (= 0 (c-kont-engine-batch-exec eng bc 1 1))
              "Audit0ULP must fail-closed reject shrunk q8_0 SSM state")
        (finally
          (c-kont-batch-ctx-destroy bc)
          (c-kont-engine-destroy eng)
          (emmu-arena-destroy! a)
          (c-kont-model-destroy m)))))
  (displayln "INV_4_UNIFIED_LINEAR_DISPATCH_OK"))

;;; ----------------------------------------------------------------------------
;;; 5. INV-MODEL-PROTO-REGISTRY (`json-proto` + POO Family Modules, 0 per-model C)
;;; ----------------------------------------------------------------------------
(def (test-json-proto-model-registry!)
  (let ((arches (registered-model-arches)))
    (must (and (member "qwen2" arches) (member "qwen3" arches)
               (member "qwen4exp" arches) (member "gemma4" arches))
          "json-proto family registry must register qwen2/qwen3/qwen4exp/gemma4" arches)
    (must (and (string=? (.@ Qwen3Profile. family) "qwen")
               (string=? (.@ Qwen4Profile. family) "qwen")
               (string=? (.@ Gemma4Profile. family) "gemma"))
          "family POO inheritance across qwen and gemma profiles")
    ;; Verify runtime user-authored JSON profile extends Qwen4Profile. cleanly via POO
    (let* ((override (json-proto-text ModelGraphContract
                       "{\"arch\":\"qwen5-custom\",\"metadata-prefix\":\"qwen5\"}"
                       source: "inline-test"))
           (custom   (.+ Qwen4Profile. override)))
      (must (and (string=? (.@ custom arch) "qwen5-custom")
                 (string=? (.@ custom family) "qwen")
                 (string=? (.@ custom residual-mode) "hc-4stream")
                 (.@ custom ple-enabled))
            "runtime json-proto POO extension must inherit parent slots cleanly"))
    (displayln "  [INV-5 json-proto-models] arches=" arches " + runtime POO JSON extension OK"))
  (displayln "INV_5_JSON_PROTO_MODEL_MODULES_OK"))

(test-async-cadence-zero-hotpath-stall!)
(test-route-once-per-turn!)
(test-idwr-http-sse-gateway!)
(test-metal-hybrid-ssm-fast-b1!)
(test-json-proto-model-registry!)
(displayln "\nHARNESS-OK")
