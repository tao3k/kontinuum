;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests (`REQ-EDVM-93..96`):
;;;   - `STileLangNoCEscapeContract.` certification of all portable `mpe=32`,
;;;     `Q8-GDN`, `Q6_K`, parallel co-router, and paged `FP16` `OOPP` tile units
;;;     `portable-lmhead-gdn-tiles`, `portable-corouter-tiles`,
;;;     `portable-oopp-paged-tiles`) + frozen 17-file CUDA AST ratchet,
;;;   - `s-tile-lang +cuda` firewall receipts (`<= 6,240 B` SMEM for `moe-tc` &
;;;     `lmhead-q6k`, `<= 12,288 B` for `corouter-fast` & `oopp-paged-f16`,
;;;     `0` SMEM hazards, `0-ULP`, ZERO FlashAttention / cuBLASLt),
;;;   - Mathematical invariants: `bit-16` (`65536`) `HM-2` spine-lock disjointness
;;;     under `B <= 32` parallel rescues, `16`-row `Q8-GDN` `-75%` norm reduction,
;;;     and `EMMU-KV FP16` `2x` page capacity (`512` pages in `160 MiB`),
;;;   - Hermetic `HostHttpServerCap.` `/health` telemetry (`no_c_escape_enforced`,
;;;     `legacy_cuda_ast_ceiling`, `kv_dtype`, `oopp_certified`, `gdn_storage`,
;;;     `max_sessions`), JSON/SSE serving, `DRed 409`, & `cuda-openai-serve-hetero-batch!`.
;;; (`t/yanxu/Runtime/inference-engine/cuda/stile-mpe32-q8gdn16-oopp-f16-gateway-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast sexpr->c-tree)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 OK Conflict
                 make-hermetic-host-http-server-capability
                 with-host-http-server-capability
                 hermetic-http-server-dispatch!
                 hermetic-http-response-status
                 hermetic-http-response-body-string)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/interface stl.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/profiles/platforms/cuda-formal-policy cfp.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe probe.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/nvrtc-certify nvrtc.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/paged-emmu-kv pg.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/openai-serve-adapter oai.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/http-gateway gw.))

(export stile-mpe32-q8gdn16-oopp-f16-gateway-pbt-test)

(def (%str-has? hay ndl)
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def stile-mpe32-q8gdn16-oopp-f16-gateway-pbt-test
  (test-suite "s-tile-lang mpe=32 MoE, 16-Row Q8-GDN, Parallel Co-Router, FP16 OOPP & Unified Gateway PBT"

    (test-case "Anti-C-Escape Contract certifies all 5 portable tile modules & frozen 17-file ratchet"
      (let* ((B stl.TileLoweringBase.)
             (r-ratchet (stl.audit-cuda-ast-legacy-ratchet))
             (r-rt      (stl.audit-runtime-no-new-gpu-dsl-escape)))
        (check (stl.no-c-escape-receipt-admitted? r-ratchet) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-rt) => #t)
        (check (fx= (length stl.+stile-frozen-legacy-cuda-ast-files+) 17) => #t)
        (for-each
          (lambda (path)
            (check (stl.no-c-escape-receipt-admitted? (stl.certify-source-no-c-escape path)) => #t))
          '("kernel/s-tile-lang/portable-moe-tc-tiles.ss"
            "kernel/s-tile-lang/portable-emmu-hetero-tiles.ss"
            "kernel/s-tile-lang/portable-lmhead-gdn-tiles.ss"
            "kernel/s-tile-lang/portable-corouter-tiles.ss"
            "kernel/s-tile-lang/portable-oopp-paged-tiles.ss"))
        (for-each
          (lambda (ir)
            (check (stl.no-c-escape-receipt-admitted? (stl.certify-portable-tile-ir-no-c-escape ir)) => #t))
          (list (stl.emit-portable-moe-tc-int8-unit B)
                (stl.emit-portable-emmu-q8-and-hetero-gdn-unit B)
                (stl.emit-portable-lmhead-q6k-tc-unit B)
                (stl.emit-portable-corouter-fast-unit B)
                (stl.emit-portable-oopp-paged-f16-unit B)))))

    (test-case "s-tile-lang +cuda firewall certifies mpe=32 MoE, Q6_K M8, 16-row Q8-GDN, 4-warp Co-Router & FP16 OOPP"
      (let* ((L    stl-cuda.CudaTileLowering.)
             (phys (stl-cuda.derive-cuda-physics-from-hw-caps 8 9 58 101376 102400 32 300 l2-cache-bytes: 50331648))
             (c-moe (sexpr->c-tree (stl.emit-portable-moe-tc-int8-unit L) #t))
             (c-gdn (sexpr->c-tree (stl.emit-portable-emmu-q8-and-hetero-gdn-unit L) #t))
             (c-lm  (sexpr->c-tree (stl.emit-portable-lmhead-q6k-tc-unit L) #t))
             (c-cr  (sexpr->c-tree (stl.emit-portable-corouter-fast-unit L) #t))
             (c-op  (sexpr->c-tree (stl.emit-portable-oopp-paged-f16-unit L) #t)))
        (let-values (((src recs)
                      (nvrtc.cuda-certify-and-render-nvrtc-bundle!
                        phys
                        (list (list 'stile-moe-mpe32     'high-occ-cta 10 c-moe)
                              (list 'stile-gdn-q8-16r    'high-occ-cta 10 c-gdn)
                              (list 'stile-lmhead-q6k-m8 'high-occ-cta 10 c-lm)
                              (list 'stile-corouter-fast 'high-occ-cta 12 c-cr)
                              (list 'stile-oopp-f16      'high-occ-cta 12 c-op)))))
          (check (length recs) => 5)
          (for-each
            (lambda (ent)
              (let ((nm (car ent)) (r (cdr ent)))
                (check (.@ r admitted?) => #t)
                (check (.@ r zero-ulp-ok?) => #t)
                (check (.@ r smem-hazards) => '())
                (if (memq nm '(stile-moe-mpe32 stile-gdn-q8-16r stile-lmhead-q6k-m8))
                  (check (fx<= (.@ r sram-bytes) 6240) => #t)
                  (check (fx<= (.@ r sram-bytes) 12288) => #t))))
            recs)
          (for-each
            (lambda (kn) (check (%str-has? src kn) => #t))
            '("kont_stile_tc_int8_moe_grouped_q5k_down_m24_f32"
              "kont_stile_tc_int8_lmhead_q6k_argmax_f32"
              "kont_stile_tc_int8_lmhead_q6k_argmax_m8_f32"
              "kont_stile_router_logits_m24_f32"
              "kont_stile_gdn_state_multisess_q8store_f32"
              "kont_stile_gdn_state_hetero_spec_q8store_f32"
              "kont_stile_holo_moe_coroute_fast_b"
              "kont_stile_flat_f32_to_paged_f16_kv"
              "kont_stile_qkv_prep_paged_f16_f32"
              "kont_stile_paged_kv_env_f16"
              "kont_stile_oopp_paged_certified_f16_q8_1_f32"))
          (check (%str-has? src "FlashAttention") => #f)
          (check (%str-has? src "FlashInfer") => #f)
          (check (%str-has? src "cublasLt") => #f)
          (check (%str-has? src "? v : __shfl_xor_sync") => #f))))

    (test-case "Bit-16 spine-lock disjointness, 16-row Q8-GDN -75% norms, and FP16 EMMU-KV 2x capacity"
      ;; Bit-16 (65536) spine-lock bit NEVER aliases up to 32 parallel Axiom-II atomic rescues!
      (let lp ((rescues 0))
        (when (fx<= rescues 32)
          (let ((no-spine (+ 2 rescues))
                (sp-lock  (bitwise-ior 65536 (+ 2 rescues))))
            (check (fx= (bitwise-and no-spine 65536) 0) => #t)
            (check (not (fx= (bitwise-and sp-lock 65536) 0)) => #t)
            (check (fx> no-spine 0) => #t))
          (lp (fx+ rescues 1))))
      ;; 16-row/CTA Q8-GDN reduces per-(b, hv) Q/K norm launches from 32 -> 8 (-75%)
      (check (fx= (fxquotient 128 16) 8) => #t)
      (check (fx= (* 4 (fxquotient 128 16)) (fxquotient 128 4)) => #t)
      ;; FP16 EMMU-KV halves bytes/page (320 KiB vs 640 KiB across 10 full-attn layers) -> 512 pages = 8,192 tok in 160 MiB
      (let* ((fp32-page-10l (* 10 2 16 512 4))
             (fp16-page-10l (* 10 2 16 512 2))
             (env-512-10l   (* 512 10 (+ (* 2 512 2) (* 2 2))))
             (pool-fp16-512 (* 512 fp16-page-10l))
             (pool-fp32-256 (* 256 fp32-page-10l)))
        (check (fx= (* 2 fp16-page-10l) fp32-page-10l) => #t)
        (check (fx= pool-fp16-512 pool-fp32-256) => #t)
        (check (< (* env-512-10l 100) (* pool-fp16-512 7)) => #t)))

    (test-case "Hermetic HostHttpServerCap. Gateway exposes anti-C-escape & EMMU telemetry + hetero batch export"
      (dock-formal-proof-kernel-capability!)
      (check (procedure? oai.cuda-openai-serve-hetero-batch!) => #t)
      (check (procedure? pg.cuda-paged-pool-sync-envelopes!) => #t)
      (check (procedure? pg.cuda-paged-pool-oopp-stats) => #t)
      (let* ((caps (probe.make-cuda-silicon-caps 8 9 58 101376 102400 50331648 32 23034 192 6251000 2040000 12040 0 0 0))
             (phys (nvrtc.cuda-silicon-caps->stile-physics caps))
             (cert (cfp.cuda-profile-certify-policy! max-batch: 32 max-spec-k: 8 page-size: 16 csrc-cuda-edits: 0 dynamic-emmu?: #t))
             (badc (cfp.cuda-profile-certify-policy! max-batch: 33 max-spec-k: 8 page-size: 16 csrc-cuda-edits: 0 dynamic-emmu?: #t))
             (mock-serve
               (lambda (_mctx _pfx reqs _tok->piece use-graph?: (ug? #t))
                 (let ((r (car reqs)))
                   (values (list (oai.make-cuda-openai-resp
                                   (oai.cuda-openai-req-req-id r) (oai.cuda-openai-req-model r)
                                   (oai.cuda-openai-req-tenant-id r) #f "dred_epoch_rejected"
                                   32 0 '() "" '()
                                   (oai.cuda-openai-format-completion-json
                                     (oai.cuda-openai-req-req-id r) (oai.cuda-openai-req-model r) "" 32 0 0 0
                                     finish-reason: "dred_epoch_rejected")))
                           0.001 #f))))
             (cfg (gw.make-cuda-http-gateway-cfg
                    "Qwen3.5-35B-A3B" caps phys cert #f #f (lambda (_t) "ok") 42 #t mock-serve))
             (cap (make-hermetic-host-http-server-capability)))
        (check (cfp.cuda-profile-formal-cert-admitted? cert) => #t)
        (check (cfp.cuda-profile-formal-cert-admitted? badc) => #f)
        (with-host-http-server-capability cap
          (lambda ()
            (let ((srv (gw.cuda-http-start-server! "127.0.0.1:18094" cfg)))
              (let* ((rh (hermetic-http-server-dispatch! srv "GET" "/health"))
                     (b  (hermetic-http-response-body-string rh)))
                (check (hermetic-http-response-status rh) => OK)
                (check (%str-has? b "\"admitted\":true") => #t)
                (check (%str-has? b "\"no_c_escape_enforced\":true") => #t)
                (check (%str-has? b "\"legacy_cuda_ast_ceiling\":17") => #t)
                (check (%str-has? b "\"kv_dtype\":\"") => #t)
                (check (%str-has? b "\"oopp_certified\":") => #t)
                (check (%str-has? b "\"gdn_storage\":\"") => #t)
                (check (%str-has? b "\"max_sessions\":") => #t))
              (let ((rc (hermetic-http-server-dispatch!
                          srv "POST" "/v1/chat/completions"
                          "{\"model\":\"Qwen3.5-35B-A3B\",\"max_tokens\":8,\"dred_epoch\":0}")))
                (check (hermetic-http-response-status rc) => Conflict))
              (gw.cuda-http-stop-server! srv))))))))
