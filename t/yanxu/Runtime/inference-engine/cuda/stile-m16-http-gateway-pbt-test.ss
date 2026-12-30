;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for `s-tile-lang +cuda` Primitives, Proof-Carrying
;;; Pre-NVRTC CST Firewall, Single-Weight-Read `M16` Fused Batch Ops, Dynamic
;;; L2-Physics MoE Routing, & `HostHttpServerCap.` OpenAI HTTP/SSE Gateway
;;; (`t/yanxu/Runtime/inference-engine/cuda/stile-m16-http-gateway-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 OK Bad-Request Conflict Method-Not-Allowed
                 make-hermetic-host-http-server-capability
                 with-host-http-server-capability
                 host-http-server-start! host-http-server-stop!
                 hermetic-http-server-dispatch!
                 hermetic-http-response-status
                 hermetic-http-response-body-string)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/profiles/platforms/cuda-formal-policy cfp.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe probe.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/nvrtc-certify nvrtc.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/m16-fused-batch-ops m16-ast.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/multisess-batch-serve msess.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/openai-serve-adapter oai.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/http-gateway gw.))

(export stile-m16-http-gateway-pbt-test)

(def (%str-has? hay ndl)
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def stile-m16-http-gateway-pbt-test
  (test-suite "s-tile-lang +cuda M16 Firewall, Proof-Carrying NVRTC & Hermetic HTTP Gateway PBT"

    (test-case "M16 fused batch AST satisfies s-tile-lang +cuda high-occ SMEM cliff (<= 12 KiB) & 0-ULP"
      (let* ((cst  (m16-ast.build-cuda-m16-fused-batch-ops-cst))
             (caps (probe.make-cuda-silicon-caps 8 9 58 101376 102400 50331648 32 23034 192 6251000 2040000 12040 0 0 0))
             (phys (nvrtc.cuda-silicon-caps->stile-physics caps))
             (rec  (stl-cuda.certify-cuda-kernel-cst cst physics: phys sram-tier: 'high-occ-cta max-barriers: 10)))
        (check (.@ rec admitted?) => #t)
        (check (.@ rec zero-ulp-ok?) => #t)
        (check (.@ rec smem-hazards) => '())
        (check (fx<= (.@ rec sram-bytes) 6208) => #t)
        (check (fx<= (.@ rec sram-bytes) (.@ phys high-occ-cta-sram-cap-bytes)) => #t)
        (check (.@ phys l2-cache-bytes) => 50331648)
        ;; Verify all 5 M16 kernels appear in proof-carrying NVRTC bundle output
        (let-values (((src recs) (nvrtc.cuda-certify-and-render-nvrtc-bundle!
                                   phys (list (list 'm16-fused-batch-ops 'high-occ-cta 10 cst)))))
          (check (length recs) => 1)
          (check (%str-has? src "kont_cuda_q8_0_fused4_m16_f32") => #t)
          (check (%str-has? src "kont_cuda_dp4a_gemm_q8_0_m16_f32") => #t)
          (check (%str-has? src "kont_cuda_router_logits_m16_f32") => #t)
          (check (%str-has? src "kont_cuda_shexp_q8_0_gu_m16_f32") => #t)
          (check (%str-has? src "kont_cuda_shexp_q8_0_down_m16_f32") => #t))
        ;; Red-team mutant (> 12 KiB high-occ SMEM) MUST fail closed BEFORE NVRTC!
        (let ((bad-cst (gpu-dsl-unit portable #t
                         (kernel mutant_nvrtc_sram_cliff
                           (((device float*) Y (buffer 0)) (uint tid thread_index_in_threadgroup))
                           (tg-array float sBig 4096)
                           (set! (ref sBig tid) (f 1.0))
                           (tg-barrier)
                           (set! (ref Y tid) (ref sBig tid))))))
          (check-exception
            (nvrtc.cuda-certify-and-render-nvrtc-bundle!
              phys (list (list 'mutant-bad 'high-occ-cta 4 bad-cst)))
            error?))))

    (test-case "Dynamic s-tile-lang +cuda M4/M8/M16 tile, L2 spillover Q5_K, Shannon gate & B=1..16 slots"
      (let ((phys-l4   (stl-cuda.derive-cuda-physics-from-hw-caps 8 9 58 101376 102400 32 300 l2-cache-bytes: 50331648))
            (phys-tiny (stl-cuda.derive-cuda-physics-from-hw-caps 8 0 16 16384 16384 32 200 l2-cache-bytes: 4194304)))
        (check (stl-cuda.cuda-select-multisess-q80-tile 1 phys-l4) => 'm4)
        (check (stl-cuda.cuda-select-multisess-q80-tile 4 phys-l4) => 'm4)
        (check (stl-cuda.cuda-select-multisess-q80-tile 8 phys-l4) => 'm8)
        (check (stl-cuda.cuda-select-multisess-q80-tile 9 phys-l4) => 'm16)
        (check (stl-cuda.cuda-select-multisess-q80-tile 16 phys-l4) => 'm16)
        ;; Constrained SMEM chip automatically falls back from M16 -> M8 (ZERO SKU hardcoding!)
        (check (stl-cuda.cuda-select-multisess-q80-tile 12 phys-tiny) => 'm8)
        ;; L2-physics + 0-ULP Q5_K down grouping: strict 0-ULP always keeps inline-l2-q5k;
        ;; relaxed mode engages grouped-q5k-spillover when effective unique working set (0.5*nslots*bytes) > L2!
        (check (stl-cuda.cuda-select-moe-down-grouping 96 737280 phys-l4) => 'inline-l2-q5k)
        (check (stl-cuda.cuda-select-moe-down-grouping 96 737280 phys-l4 zero-ulp-strict?: #f) => 'inline-l2-q5k)
        (check (stl-cuda.cuda-select-moe-down-grouping 160 737280 phys-l4 zero-ulp-strict?: #f) => 'grouped-q5k-spillover)
        (check (stl-cuda.cuda-select-moe-down-grouping 64 737280 phys-tiny zero-ulp-strict?: #f) => 'grouped-q5k-spillover)
        ;; Exact Shannon breakeven gate `hits * (K - 1) > B`
        (check (stl-cuda.cuda-multisess-spec-shannon-admit? 2 4 3) => #f)
        (check (stl-cuda.cuda-multisess-spec-shannon-admit? 3 4 3) => #t)
        (check (stl-cuda.cuda-multisess-spec-shannon-admit? 2 3 4) => #t)
        ;; Dynamic graph slot keeps 1..11 disjoint [4..14] and maps 12..16 to slot 14 (leaving 15 for spec!)
        (let lp ((b 1))
          (when (fx<= b 16)
            (let ((sl (msess.cuda-multisess-dynamic-graph-slot b)))
              (check (and (fx>= sl 4) (fx<= sl 14)) => #t))
            (lp (fx+ b 1))))
        (check-exception (msess.cuda-multisess-dynamic-graph-slot 0) error?)
        (check-exception (msess.cuda-multisess-dynamic-graph-slot 17) error?)))

    (test-case "HostHttpServerCap. OpenAI Gateway serves /health, /v1/models, JSON, SSE & DRed 409"
      (dock-formal-proof-kernel-capability!)
      (let* ((caps (probe.make-cuda-silicon-caps 8 9 58 101376 102400 50331648 32 23034 192 6251000 2040000 12040 0 0 0))
             (phys (nvrtc.cuda-silicon-caps->stile-physics caps))
             (cert (cfp.cuda-profile-certify-policy! max-batch: 12 max-spec-k: 4 page-size: 16 csrc-cuda-edits: 0))
             (mock-serve
               (lambda (_mctx _pfx reqs tok->piece use-graph?: (ug? #t))
                 (let* ((r   (car reqs))
                        (ep  (oai.cuda-openai-req-dred-epoch r))
                        (rid (oai.cuda-openai-req-req-id r))
                        (mdl (oai.cuda-openai-req-model r)))
                   (if (not (fx= ep 1))
                     (values (list (oai.make-cuda-openai-resp
                                     rid mdl (oai.cuda-openai-req-tenant-id r) #f "dred_epoch_rejected"
                                     512 0 '() "" '()
                                     (oai.cuda-openai-format-completion-json rid mdl "" 512 0 0 0 finish-reason: "dred_epoch_rejected")))
                             0.001 #f)
                     (let* ((c1 (oai.cuda-openai-format-sse-chunk rid mdl (tok->piece 42)))
                            (c2 (oai.cuda-openai-format-sse-chunk rid mdl "" finish-reason: "length"))
                            (c3 (oai.cuda-openai-format-sse-chunk rid mdl "" finish-reason: 'done)))
                       (values (list (oai.make-cuda-openai-resp
                                       rid mdl (oai.cuda-openai-req-tenant-id r) #t "length"
                                       512 1 '(42) (tok->piece 42) (list c1 c2 c3)
                                       (oai.cuda-openai-format-completion-json rid mdl (tok->piece 42) 512 1 512 167772160)))
                               0.002 #f))))))
             (cfg (gw.make-cuda-http-gateway-cfg
                    "qwen35-35b-a3b-q4km" caps phys cert #f #f (lambda (_t) "hello") 42 #t mock-serve))
             (cap (make-hermetic-host-http-server-capability)))
        (with-host-http-server-capability cap
          (lambda ()
            (let ((srv (gw.cuda-http-start-server! "127.0.0.1:18089" cfg)))
              ;; 1. GET /health
              (let ((rh (hermetic-http-server-dispatch! srv "GET" "/health")))
                (check (hermetic-http-response-status rh) => OK)
                (let ((b (hermetic-http-response-body-string rh)))
                  (check (%str-has? b "\"status\":\"ok\"") => #t)
                  (check (%str-has? b "\"sm_count\":58") => #t)
                  (check (%str-has? b "\"admitted\":true") => #t)
                  (check (%str-has? b "\"stile_firewall\"") => #t)))
              ;; 2. GET /v1/models
              (let ((rm (hermetic-http-server-dispatch! srv "GET" "/v1/models")))
                (check (hermetic-http-response-status rm) => OK)
                (check (%str-has? (hermetic-http-response-body-string rm) "qwen35-35b-a3b-q4km") => #t))
              ;; 3. POST /v1/chat/completions (JSON)
              (let ((rj (hermetic-http-server-dispatch!
                          srv "POST" "/v1/chat/completions"
                          "{\"model\":\"qwen35-35b-a3b-q4km\",\"max_tokens\":8,\"stream\":false,\"dred_epoch\":1}")))
                (check (hermetic-http-response-status rj) => OK)
                (check (%str-has? (hermetic-http-response-body-string rj) "\"content\":\"hello\"") => #t))
              ;; 4. POST /v1/chat/completions (SSE stream)
              (let ((rs (hermetic-http-server-dispatch!
                          srv "POST" "/v1/chat/completions"
                          "{\"model\":\"qwen35-35b-a3b-q4km\",\"max_tokens\":8,\"stream\":true,\"dred_epoch\":1}")))
                (check (hermetic-http-response-status rs) => OK)
                (let ((sb (hermetic-http-response-body-string rs)))
                  (check (%str-has? sb "data: {\"id\":") => #t)
                  (check (%str-has? sb "data: [DONE]\n\n") => #t)))
              ;; 5. Stale DRed epoch -> HTTP 409 Conflict (fail-closed!)
              (let ((rc (hermetic-http-server-dispatch!
                          srv "POST" "/v1/chat/completions"
                          "{\"model\":\"qwen35-35b-a3b-q4km\",\"max_tokens\":8,\"dred_epoch\":99}")))
                (check (hermetic-http-response-status rc) => Conflict)
                (check (%str-has? (hermetic-http-response-body-string rc) "dred_epoch_rejected") => #t))
              ;; 6. Invalid JSON -> 400 & Wrong method -> 405
              (let ((rb (hermetic-http-server-dispatch! srv "POST" "/v1/chat/completions" "{bad"))
                    (rw (hermetic-http-server-dispatch! srv "GET" "/v1/chat/completions")))
                (check (hermetic-http-response-status rb) => Bad-Request)
                (check (hermetic-http-response-status rw) => Method-Not-Allowed))
              (gw.cuda-http-stop-server! srv))))))))
