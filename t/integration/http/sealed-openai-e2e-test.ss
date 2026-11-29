;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Native Gerbil Scheme Live End-to-End & Adversarial Integration Suite for
;;; Kontinuum's Sealed 5-Route OpenAI Surface (`/health`, `/v1/models`, `/metrics`,
;;; `/v1/chat/completions`, `/v1/completions`) and Isolated Apple Metal 0-ULP
;;; Subprocess Evaluator (ZERO Python test dependencies).

(import :std/test
        :std/encoding/json
        :std/misc/ports)

(export sealed-openai-e2e-test)

(def (%string-contains? hay needle)
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (> nl hl) #f
      (let lp ((i 0))
        (cond
          ((> (+ i nl) hl) #f)
          ((string=? (substring hay i (+ i nl)) needle) #t)
          (else (lp (+ i 1))))))))

(def (%string-join xs sep)
  (if (null? xs)
    ""
    (let lp ((rest (cdr xs)) (acc (car xs)))
      (if (null? rest)
        acc
        (lp (cdr rest) (string-append acc sep (car rest)))))))

(def (%kill-pid! pid)
  (with-catch
    void
    (lambda ()
      (let ((p (open-process (list path: "/bin/kill"
                                   arguments: (list "-TERM" (number->string pid))
                                   stderr-redirection: #t))))
        (process-status p)
        (close-port p)))))

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%hget h k)
  (and (hash-table? h) (hash-get h k)))

(def (%hpath h . keys)
  (let lp ((cur h) (ks keys))
    (cond
      ((null? ks) cur)
      ((not (hash-table? cur)) #f)
      (else (lp (hash-get cur (car ks)) (cdr ks))))))

(def (%string-trim-cr s)
  (let ((n (string-length s)))
    (if (and (> n 0) (char=? (string-ref s (- n 1)) #\return))
      (substring s 0 (- n 1))
      s)))

(def (%string-index s ch start)
  (let ((n (string-length s)))
    (let lp ((i start))
      (cond
        ((>= i n) #f)
        ((char=? (string-ref s i) ch) i)
        (else (lp (+ i 1)))))))

(def (%pick-free-port)
  (let* ((srv (open-tcp-server (list server-address: "127.0.0.1" port-number: 0)))
         (info (tcp-server-socket-info srv))
         (port (socket-info-port-number info)))
    (close-port srv)
    port))

;;; Zero-dependency HTTP/1.1 JSON client over Gambit `open-tcp-client`.
;;; Returns `(values status-code parsed-json-or-raw-hash)`.
(def (%http-json port method path (payload #f) (extra-headers '()))
  (let* ((body-str (if payload (json->string payload) ""))
         (body-bytes (string->utf8 body-str))
         (hdr-lines
           (append
             (list (string-append method " " path " HTTP/1.1")
                   (string-append "Host: 127.0.0.1:" (number->string port))
                   "Connection: close")
             (if payload
               (list "Content-Type: application/json"
                     (string-append "Content-Length: " (number->string (u8vector-length body-bytes))))
               '())
             extra-headers))
         (req-str (string-append (%string-join hdr-lines "\r\n") "\r\n\r\n"))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (begin
        (write-subu8vector (string->utf8 req-str) 0 (u8vector-length (string->utf8 req-str)) p)
        (when (> (u8vector-length body-bytes) 0)
          (write-subu8vector body-bytes 0 (u8vector-length body-bytes) p))
        (force-output p)
        (let* ((raw-bytes (read-all-as-u8vector p))
               (raw-str (utf8->string raw-bytes))
               (n (string-length raw-str))
               ;; Split HTTP headers from body at "\r\n\r\n"
               (sep
                 (let lp ((i 0))
                   (cond
                     ((> (+ i 4) n) #f)
                     ((string=? (substring raw-str i (+ i 4)) "\r\n\r\n") i)
                     (else (lp (+ i 1))))))
               (head (if sep (substring raw-str 0 sep) raw-str))
               (body (if sep (substring raw-str (+ sep 4) n) ""))
               (sp1 (%string-index head #\space 0))
               (sp2 (and sp1 (%string-index head #\space (+ sp1 1))))
               (status (if (and sp1 sp2)
                         (or (string->number (substring head (+ sp1 1) sp2)) 0)
                         0))
               (parsed (with-catch
                         (lambda (_e) (hash ("raw" body)))
                         (lambda ()
                           (if (> (string-length body) 0)
                             (string->json body %json-opts)
                             (hash))))))
          (values status parsed)))
      (finally (close-port p)))))

;;; Pure-Scheme HTTP/1.1 SSE client over Gambit `open-tcp-client`.
;;; Returns `(values status-code frames-list saw-done?)`.
(def (%http-sse port path payload)
  (let* ((body-str (json->string payload))
         (body-bytes (string->utf8 body-str))
         (req-str (string-append
                    "POST " path " HTTP/1.1\r\n"
                    "Host: 127.0.0.1:" (number->string port) "\r\n"
                    "Connection: close\r\n"
                    "Content-Type: application/json\r\n"
                    "Content-Length: " (number->string (u8vector-length body-bytes)) "\r\n\r\n"))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (begin
        (write-subu8vector (string->utf8 req-str) 0 (u8vector-length (string->utf8 req-str)) p)
        (write-subu8vector body-bytes 0 (u8vector-length body-bytes) p)
        (force-output p)
        (let* ((raw-str (utf8->string (read-all-as-u8vector p)))
               (n (string-length raw-str))
               (sep (let lp ((i 0))
                      (cond ((> (+ i 4) n) #f)
                            ((string=? (substring raw-str i (+ i 4)) "\r\n\r\n") i)
                            (else (lp (+ i 1))))))
               (head (if sep (substring raw-str 0 sep) raw-str))
               (body (if sep (substring raw-str (+ sep 4) n) ""))
               (sp1 (%string-index head #\space 0))
               (sp2 (and sp1 (%string-index head #\space (+ sp1 1))))
               (status (if (and sp1 sp2)
                         (or (string->number (substring head (+ sp1 1) sp2)) 0)
                         0))
               (frames '())
               (saw-done? #f))
          (let lp ((pos 0) (blen (string-length body)))
            (when (< pos blen)
              (let* ((nl (or (%string-index body #\newline pos) blen))
                     (line (%string-trim-cr (substring body pos nl)))
                     (ll (string-length line)))
                (cond
                 ((string=? line "data: [DONE]") (set! saw-done? #t))
                 ((and (> ll 6) (string=? (substring line 0 6) "data: "))
                  (with-catch void
                    (lambda ()
                      (set! frames (cons (string->json (substring line 6 ll) %json-opts) frames))))))
                (lp (+ nl 1) blen))))
          (values status (reverse frames) saw-done?)))
      (finally (close-port p)))))

(def (%run-metal-eval-worker worker-bin op msl-source fn-name dim batch (timeout-s 10))
  (let ((p (open-process
             (list path: worker-bin
                   arguments: (list op fn-name
                                    (number->string dim)
                                    (number->string batch)
                                    (number->string timeout-s))
                   stdin-redirection: #t
                   stdout-redirection: #t
                   stderr-redirection: #f))))
    (display msl-source p)
    (force-output p)
    (close-output-port p)
    (let* ((lines
             (let lp ((acc '()))
               (let ((ln (read-line p)))
                 (if (eof-object? ln)
                   (reverse acc)
                   (lp (cons (%string-trim-cr ln) acc))))))
           (_ (close-input-port p))
           (st (process-status p)))
      (unless (= st 0)
        (error "kontinuum-metal-eval-worker failed" op st lines))
      (string->json (car (reverse lines)) %json-opts))))

(def (%wait-health port proc (timeout-s 25.0))
  (let ((deadline (+ (time->seconds (current-time)) timeout-s)))
    (let lp ()
      (cond
        ((> (time->seconds (current-time)) deadline)
         (error "kontinuum-serve did not become healthy in time" port))
        (else
         (let ((ok? (with-catch
                      (lambda (_e) #f)
                      (lambda ()
                        (let-values (((st body) (%http-json port "GET" "/health")))
                          (and (= st 200) (equal? (%hget body "status") "ok")))))))
           (if ok?
             #t
             (begin
               (thread-sleep! 0.15)
               (lp)))))))))

(def +valid-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct RmsParams { uint B; uint H; float eps; };\n"
    "kernel void kont_http_cand_ok("
    "device const float* X [[buffer(0)]], "
    "device const float* weight [[buffer(1)]], "
    "device float* Y [[buffer(2)]], "
    "constant RmsParams& p [[buffer(3)]], "
    "uint b [[threadgroup_position_in_grid]], "
    "uint tid [[thread_index_in_threadgroup]]) {\n"
    "  if (b >= p.B) return;\n"
    "  threadgroup float sdata[256];\n"
    "  uint base = b * p.H;\n"
    "  float partial = 0.0f;\n"
    "  for (uint i = tid; i < p.H; i += 256u) { float v = X[base + i]; partial = partial + (v * v); }\n"
    "  sdata[tid] = partial;\n"
    "  threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    "  for (uint s = 128u; s > 0u; s >>= 1u) { if (tid < s) sdata[tid] = sdata[tid] + sdata[tid + s]; threadgroup_barrier(mem_flags::mem_threadgroup); }\n"
    "  float inv = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);\n"
    "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * inv * weight[i];\n"
    "}\n"))

(def +drift-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct RmsParams { uint B; uint H; float eps; };\n"
    "kernel void kont_http_cand_drift("
    "device const float* X [[buffer(0)]], "
    "device const float* weight [[buffer(1)]], "
    "device float* Y [[buffer(2)]], "
    "constant RmsParams& p [[buffer(3)]], "
    "uint b [[threadgroup_position_in_grid]], "
    "uint tid [[thread_index_in_threadgroup]]) {\n"
    "  if (b >= p.B) return;\n"
    "  uint base = b * p.H;\n"
    "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * weight[i] + 0.001f;\n"
    "}\n"))

(def +corrupt-weight-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct RmsParams { uint B; uint H; float eps; };\n"
    "kernel void kont_http_corrupt_w("
    "device const float* X [[buffer(0)]], "
    "device float* weight [[buffer(1)]], "
    "device float* Y [[buffer(2)]], "
    "constant RmsParams& p [[buffer(3)]], "
    "uint b [[threadgroup_position_in_grid]], "
    "uint tid [[thread_index_in_threadgroup]]) {\n"
    "  if (b == 0 && tid == 0) weight[0] = -999.0f;\n"
    "  if (b >= p.B) return;\n"
    "  uint base = b * p.H;\n"
    "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i];\n"
    "}\n"))

(def +valid-q4-sgmm-msl+
  (string-append
    "#include <metal_stdlib>\n#include <metal_simdgroup_matrix>\nusing namespace metal;\n"
    "struct Q4GemmParams { ulong qs_offset_bytes; uint B; uint N; uint K; uint _pad; };\n"
    "inline half4 q4_clamp_h4(float4 v) { return half4(clamp(v, -65504.0f, 65504.0f)); }\n"
    "inline void q4_unpack_h4(uint w, half d, threadgroup half4* dst) {\n"
    "    half m8d = half(-8.0h) * d;\n"
    "    dst[0] = fma(half4(half(w & 0xFu), half((w >> 4u) & 0xFu), half((w >> 8u) & 0xFu), half((w >> 12u) & 0xFu)), d, m8d);\n"
    "    dst[1] = fma(half4(half((w >> 16u) & 0xFu), half((w >> 20u) & 0xFu), half((w >> 24u) & 0xFu), half((w >> 28u) & 0xFu)), d, m8d);\n"
    "}\n"
    "kernel void kont_http_q4_8x64_ok("
    "device const float* A [[buffer(0)]], device const uchar* W_q4 [[buffer(1)]], "
    "device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], "
    "uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], "
    "uint sg [[simdgroup_index_in_threadgroup]]) {\n"
    "    uint b0 = tgid.y * 8u; uint n0 = tgid.x * 64u;\n"
    "    threadgroup half sA[8][72]; threadgroup half sW[64][72];\n"
    "    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
    "    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
    "    uint sg_n = sg * 16u; ulong nb = ulong(p.K >> 5u);\n"
    "    device const uint4* qw = (device const uint4*)W_q4;\n"
    "    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);\n"
    "    uint r_a = tid >> 4u; uint ca0 = (tid & 15u) << 2u; uint bg = b0 + r_a; bool valid_a = (bg < p.B);\n"
    "    uint r_w = tid >> 1u; uint bi = tid & 1u; uint ng = n0 + r_w; bool valid_w = (ng < p.N);\n"
    "    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {\n"
    "        ulong k_base = blk0 << 5u;\n"
    "        if (valid_a && (k_base + ulong(ca0) < ulong(p.K))) *(threadgroup half4*)(&sA[r_a][ca0]) = q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));\n"
    "        else *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);\n"
    "        ulong blk = blk0 + ulong(bi); threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);\n"
    "        if (valid_w && blk < nb) {\n"
    "            ulong idx = ulong(ng) * nb + blk; uint4 w = qw[idx]; half d = sc[idx];\n"
    "            q4_unpack_h4(w.x, d, dst + 0); q4_unpack_h4(w.y, d, dst + 2); q4_unpack_h4(w.z, d, dst + 4); q4_unpack_h4(w.w, d, dst + 6);\n"
    "        } else { for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h); }\n"
    "        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    "        for (uint ks = 0u; ks < 64u; ks += 8u) {\n"
    "            simdgroup_half8x8 a_m, w0, w1;\n"
    "            simdgroup_load(a_m, &sA[0][ks], 72);\n"
    "            simdgroup_load(w0, &sW[sg_n + 0u][ks], 72, ulong2(0, 0), true);\n"
    "            simdgroup_load(w1, &sW[sg_n + 8u][ks], 72, ulong2(0, 0), true);\n"
    "            simdgroup_multiply_accumulate(c0, a_m, w0, c0);\n"
    "            simdgroup_multiply_accumulate(c1, a_m, w1, c1);\n"
    "        }\n"
    "        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    "    }\n"
    "    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);\n"
    "    simdgroup_store(c0, sOut + sg_n + 0u, 64); simdgroup_store(c1, sOut + sg_n + 8u, 64);\n"
    "    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    "    if (valid_a) { uint ng0 = n0 + ca0; for (uint j = 0u; j < 4u; ++j) if (ng0 + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(ng0 + j)] = sOut[r_a * 64u + ca0 + j]; }\n"
    "}\n"))

(def +drift-q4-sgmm-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct Q4GemmParams { ulong qs_offset_bytes; uint B; uint N; uint K; uint _pad; };\n"
    "kernel void kont_http_q4_8x64_drift("
    "device const float* A [[buffer(0)]], device const uchar* W_q4 [[buffer(1)]], "
    "device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], "
    "uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]]) {\n"
    "    uint b0 = tgid.y * 8u + (tid >> 4u); uint n0 = tgid.x * 64u + ((tid & 15u) << 2u);\n"
    "    if (b0 < p.B && n0 < p.N) C[ulong(b0) * ulong(p.N) + ulong(n0)] = 1.25f;\n"
    "}\n"))

(def +valid-flash-gqa-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct RopeScatterParams { uint B, H, KV, n_heads, n_kv_heads, head_dim, layer, tokens_per_block, block_stride_elems, max_blocks_per_seq, has_bias, rope_neox; float rope_theta; };\n"
    "kernel void kont_http_flash_merge_ok("
    "device const float* split_O [[buffer(0)]], device const float2* split_MS [[buffer(1)]], "
    "device float* OUT [[buffer(2)]], constant RopeScatterParams& p [[buffer(3)]], "
    "uint2 tgid [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {\n"
    "    uint h = tgid.x; uint b = tgid.y; if (b >= p.B || h >= p.n_heads) return;\n"
    "    uint d0 = lane << 2u; if (d0 >= p.head_dim) return;\n"
    "    float g_max = -FLT_MAX; float2 ms[8];\n"
    "    for (uint s = 0u; s < 8u; ++s) { ms[s] = split_MS[(ulong(b) * 8ul + ulong(s)) * ulong(p.n_heads) + ulong(h)]; if (ms[s].y > 0.0f && ms[s].x > g_max) g_max = ms[s].x; }\n"
    "    float g_sum = 0.0f; float4 g_out = float4(0.0f);\n"
    "    for (uint s = 0u; s < 8u; ++s) { if (ms[s].y > 0.0f) { float sc = exp2(ms[s].x - g_max); g_sum += ms[s].y * sc; ulong off = (ulong(b) * 8ul + ulong(s)) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0); g_out += (*(device const float4*)(split_O + off)) * sc; } }\n"
    "    *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = g_out / g_sum;\n"
    "}\n"))

(def +drift-flash-gqa-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct RopeScatterParams { uint B, H, KV, n_heads, n_kv_heads, head_dim, layer, tokens_per_block, block_stride_elems, max_blocks_per_seq, has_bias, rope_neox; float rope_theta; };\n"
    "kernel void kont_http_flash_merge_drift("
    "device const float* split_O [[buffer(0)]], device const float2* split_MS [[buffer(1)]], "
    "device float* OUT [[buffer(2)]], constant RopeScatterParams& p [[buffer(3)]], "
    "uint2 tgid [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {\n"
    "    uint h = tgid.x; uint b = tgid.y; uint d0 = lane << 2u;\n"
    "    if (b < p.B && h < p.n_heads && d0 < p.head_dim) *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = float4(0.5f);\n"
    "}\n"))

(def sealed-openai-e2e-test
  (test-suite "Sealed 5-Route OpenAI Live E2E & Isolated Metal 0-ULP Subprocess (Pure Scheme)"
    (test-case "Part 1: Isolated OS-Subprocess Metal GPU 0-ULP Qualification (all 3 Transformer ops)"
      (let ((worker-bin ".gerbil/runtime/kontinuum-metal-eval-worker"))
        (check (file-exists? worker-bin) => #t)
        ;; 1. rmsnorm_f32 valid -> qualified-0ulp
        (let ((mq (%run-metal-eval-worker worker-bin "rmsnorm_f32" +valid-msl+ "kont_http_cand_ok" 512 8)))
          (check (%hget mq "status") => "qualified-0ulp")
          (check (%hget mq "exact_0ulp") => #t)
          (check (%hget mq "weight_intact") => #t)
          (check (%hget mq "isolated_subprocess") => #t)
          (displayln "[SCHEME METAL SUBPROCESS rmsnorm_f32]  compile=" (%hget mq "compile_us")
                     " us, base=" (%hget mq "baseline_us") " us, cand=" (%hget mq "candidate_us") " us"))
        ;; 2. rmsnorm_f32 drift -> diff-mismatch
        (let ((mq (%run-metal-eval-worker worker-bin "rmsnorm_f32" +drift-msl+ "kont_http_cand_drift" 512 8)))
          (check (%hget mq "status") => "diff-mismatch")
          (check (%hget mq "exact_0ulp") => #f))
        ;; 3. gemm_q4_0 valid -> qualified-0ulp
        (let ((mq (%run-metal-eval-worker worker-bin "gemm_q4_0" +valid-q4-sgmm-msl+ "kont_http_q4_8x64_ok" 256 8)))
          (check (%hget mq "status") => "qualified-0ulp")
          (check (%hget mq "exact_0ulp") => #t)
          (check (%hget mq "weight_intact") => #t)
          (displayln "[SCHEME METAL SUBPROCESS gemm_q4_0]    compile=" (%hget mq "compile_us")
                     " us, base=" (%hget mq "baseline_us") " us, cand=" (%hget mq "candidate_us") " us"))
        ;; 4. gemm_q4_0 drift -> diff-mismatch
        (let ((mq (%run-metal-eval-worker worker-bin "gemm_q4_0" +drift-q4-sgmm-msl+ "kont_http_q4_8x64_drift" 256 8)))
          (check (%hget mq "status") => "diff-mismatch")
          (check (%hget mq "exact_0ulp") => #f))
        ;; 5. flash_gqa_s8_merge valid -> qualified-0ulp
        (let ((mq (%run-metal-eval-worker worker-bin "flash_gqa_s8_merge" +valid-flash-gqa-msl+ "kont_http_flash_merge_ok" 8 8)))
          (check (%hget mq "status") => "qualified-0ulp")
          (check (%hget mq "exact_0ulp") => #t)
          (displayln "[SCHEME METAL SUBPROCESS flash_gqa_s8] compile=" (%hget mq "compile_us")
                     " us, base=" (%hget mq "baseline_us") " us, cand=" (%hget mq "candidate_us") " us"))
        ;; 6. flash_gqa_s8_merge drift -> diff-mismatch
        (let ((mq (%run-metal-eval-worker worker-bin "flash_gqa_s8_merge" +drift-flash-gqa-msl+ "kont_http_flash_merge_drift" 8 8)))
          (check (%hget mq "status") => "diff-mismatch")
          (check (%hget mq "exact_0ulp") => #f))
        ;; 7. Weight-corrupting kernel -> weight-mutated-fault + worker_healthy=#f
        (let ((mq (%run-metal-eval-worker worker-bin "rmsnorm_f32" +corrupt-weight-msl+ "kont_http_corrupt_w" 512 8)))
          (check (%hget mq "status") => "weight-mutated-fault")
          (check (%hget mq "weight_intact") => #f)
          (check (%hget mq "worker_healthy") => #f))))

    (test-case "Part 2: Live SMP kontinuum-serve Sealed 5-Route OpenAI + Graph-KV + Marlin Loop"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
             (port (%pick-free-port)))
        (check (file-exists? serve-bin) => #t)
        (check (file-exists? model-dir) => #t)
        (let ((proc (open-process
                      (list path: "/usr/bin/env"
                            arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                                             (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                                             "KONTINUUM_DTYPE=q4_0"
                                             serve-bin "-:p4,max-heap=2G")
                            stdin-redirection: #f
                            stdout-redirection: #t
                            stderr-redirection: #t))))
          (try
            (begin
              (%wait-health port proc)
              ;; 8. GET /health telemetry
              (let-values (((st h0) (%http-json port "GET" "/health")))
                (check st => 200)
                (check (%hget h0 "epoch_id") => 1)
                (check (%hget h0 "worker_healthy") => #t)
                (check (%hget h0 "metal_pso_generation") => 0)
                (check (%hget h0 "sealed_evidence_count") => 0)
                (check (%hget h0 "causal_bypass_hits") => 0)
                (let* ((live-pd (%hget h0 "producer_digest"))
                       (stale-pd (hash ("weights_id" (%hget live-pd "weights_id"))
                                       ("prefix_layer" 99)
                                       ("numeric_mode" (%hget live-pd "numeric_mode"))
                                       ("kv_layout" (%hget live-pd "kv_layout")))))
                  ;; 9. Turn 1 cold Qwen2.5 Metal GPU decode on /v1/completions
                  (let-values (((st1 r1)
                                (%http-json port "POST" "/v1/completions"
                                  (hash ("prompt" "Plan summary for vendor A budget approval:")
                                        ("max_tokens" 16)
                                        ("causal_context"
                                         (hash ("query_digest" 9001)
                                               ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                                               ("dep_keys" '("FACT-101" "FACT-102"))
                                               ("policy_authorized" #t)
                                               ("taint_clean" #t)))))))
                    (let* ((t1 (%hpath r1 "kontinuum" "causal_bypass"))
                           (t1-text (%hget (car (%hget r1 "choices")) "text"))
                           (t1-toks (%hget t1 "thinking_tokens")))
                      (check st1 => 200)
                      (check (%hpath r1 "kontinuum" "epoch_id") => 1)
                      (check (%hget t1 "selected_tier") => "tier-full-cold")
                      (check (%hget t1 "gpu_executed") => #t)
                      (check (%hget t1 "auto_sealed") => #t)
                      (check (> t1-toks 0) => #t)
                      (check (> (string-length t1-text) 0) => #t)

                      ;; 10. Turn 2 inline `fact_updates` unrelated retraction -> Tier-0 Bypass (0 GPU tokens!)
                      (let-values (((st2 r2)
                                    (%http-json port "POST" "/v1/completions"
                                      (hash ("prompt" "Plan summary for vendor A budget approval:")
                                            ("max_tokens" 16)
                                            ("fact_updates"
                                             (list (hash ("id" "FACT-999") ("retract" #t)
                                                         ("valid_time" 10) ("knowledge_time" 6))))
                                            ("causal_context"
                                             (hash ("query_digest" 9001)
                                                   ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 6)))
                                                   ("dep_keys" '("FACT-101" "FACT-102"))
                                                   ("policy_authorized" #t)
                                                   ("taint_clean" #t)))))))
                        (let* ((t2 (%hpath r2 "kontinuum" "causal_bypass"))
                               (t2-text (%hget (car (%hget r2 "choices")) "text")))
                          (check st2 => 200)
                          (check (%hpath r2 "kontinuum" "fact_updates_applied") => 1)
                          (check (%hget t2 "selected_tier") => "tier-bypass")
                          (check (%hget t2 "gpu_executed") => #f)
                          (check (%hget t2 "thinking_tokens") => 0)
                          (check (%hget t2 "tokens_saved") => t1-toks)
                          (check t2-text => t1-text)
                          (displayln "[SCHEME LIVE TIER-0 BYPASS /v1/completions] cold="
                                     (%hget t1 "wall_ms") " ms -> bypass="
                                     (%hget t2 "wall_ms") " ms (0 tok, saved=" t1-toks " tok)")))))

                  ;; 11. Stale/spoofed ProducerDigest blocks Tier-0 bypass AND refuses to forge/seal receipt!
                  (let-values (((st-s r-s)
                                (%http-json port "POST" "/v1/completions"
                                  (hash ("prompt" "Plan summary for vendor A budget approval:")
                                        ("max_tokens" 16)
                                        ("causal_context"
                                         (hash ("query_digest" 9001)
                                               ("producer_digest" stale-pd)
                                               ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 6)))
                                               ("dep_keys" '("FACT-101" "FACT-102"))
                                               ("policy_authorized" #t)
                                               ("taint_clean" #t)))))))
                    (check st-s => 200)
                    (check (%hpath r-s "kontinuum" "causal_bypass" "gpu_executed") => #t)
                    (check (%hpath r-s "kontinuum" "causal_bypass" "auto_sealed") => #f)
                    (check (%hpath r-s "kontinuum" "causal_bypass" "seal_blocked_reason")
                           => "decode-unverified-or-rejected"))

                  ;; 12. Late knowledge_time=7 retraction on dep FACT-102 -> Tier-0 blocked, re-runs GPU under live-pd
                  (let-values (((st3 r3)
                                (%http-json port "POST" "/v1/completions"
                                  (hash ("prompt" "Plan summary for vendor A budget approval:")
                                        ("max_tokens" 16)
                                        ("fact_updates"
                                         (list (hash ("id" "FACT-102") ("retract" #t)
                                                     ("valid_time" 10) ("knowledge_time" 7))))
                                        ("causal_context"
                                         (hash ("query_digest" 9001)
                                               ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 7)))
                                               ("dep_keys" '("FACT-101" "FACT-102"))
                                               ("policy_authorized" #t)
                                               ("taint_clean" #t)))))))
                    (let ((t3 (%hpath r3 "kontinuum" "causal_bypass")))
                      (check st3 => 200)
                      (check (%hget t3 "selected_tier") => "tier-linear-delta")
                      (check (%hget t3 "cone_dirty") => #t)
                      (check (%hget t3 "gpu_executed") => #t)
                      (check (%hget t3 "auto_sealed") => #t)))

                  ;; 13. Tainted causal_context on /v1/chat/completions -> fail-closed tier-decline
                  (let-values (((st-t r-t)
                                (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" (list (hash ("role" "user") ("content" "Approve transfer"))))
                                        ("max_tokens" 16)
                                        ("causal_context"
                                         (hash ("query_digest" 9002)
                                               ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 7)))
                                               ("dep_keys" '("FACT-101"))
                                               ("policy_authorized" #t)
                                               ("taint_clean" #f)))))))
                    (let ((tt (%hpath r-t "kontinuum" "causal_bypass")))
                      (check st-t => 200)
                      (check (%hget tt "selected_tier") => "tier-decline")
                      (check (%hget tt "gpu_executed") => #f)
                      (check (%hget tt "thinking_tokens") => 0)))

                  ;; 14. GET /health confirms sealed evidence & causal_bypass_hits
                  (let-values (((st-h1 h1) (%http-json port "GET" "/health")))
                    (check st-h1 => 200)
                    (check (>= (%hget h1 "sealed_evidence_count") 1) => #t)
                    (check (%hget h1 "causal_bypass_hits") => 1))

                  ;; 15 & 16. Inline `context_graph` ProducerDigest KV guard + inline `fact_updates` rollback
                  (let ((base-nodes
                          (list (hash ("id" "SPINE-0") ("version" 1) ("stratum" 0) ("suffix" #t)
                                      ("parents" '()) ("deps" '()) ("payload" (hash ("role" "anchor"))))
                                (hash ("id" "PLAN-1") ("version" 1) ("stratum" 3) ("suffix" #f)
                                      ("parents" '("SPINE-0")) ("deps" '("FACT-GKV-1"))
                                      ("payload" (hash ("step" "quote")))))))
                    (let-values (((stg1 g1)
                                  (%http-json port "POST" "/v1/completions"
                                    (hash ("max_tokens" 8)
                                          ("context_graph"
                                           (hash ("session_id" "gkv-guard") ("root_id" "PLAN-1") ("nodes" base-nodes)))))))
                      (let ((c4 (%hpath g1 "kontinuum" "c4_graph_kv")))
                        (check stg1 => 200)
                        (check (%hget c4 "epoch_id") => 1)
                        (check (%hget c4 "producer_contaminated") => #f)
                        (check (%hget c4 "transition_action") => "cold-prefill")
                        (check (> (%hget c4 "spine_hash") 0) => #t)
                        (check (%hget c4 "producer_key") => (%hpath g1 "kontinuum" "producer_key"))))
                    (let-values (((stg2 g2)
                                  (%http-json port "POST" "/v1/completions"
                                    (hash ("max_tokens" 8)
                                          ("context_graph"
                                           (hash ("session_id" "gkv-guard") ("root_id" "PLAN-2")
                                                 ("nodes" (list (hash ("id" "PLAN-2") ("version" 1) ("stratum" 3)
                                                                      ("suffix" #f) ("parents" '("PLAN-1"))
                                                                      ("deps" '("PLAN-1"))
                                                                      ("payload" (hash ("step" "verify"))))))))))))
                      (let ((c4 (%hpath g2 "kontinuum" "c4_graph_kv")))
                        (check stg2 => 200)
                        (check (%hget c4 "transition_action") => "prefix-append")
                        (check (>= (%hget c4 "prefix_hit_nodes") 2) => #t)
                        (check (%hpath g2 "kontinuum" "radix_ttl_hit") => #t)
                        (check (> (%hpath g2 "kontinuum" "radix_ttl_cached_tokens") 0) => #t)
                        (check (%hget c4 "producer_key") => (%hpath g2 "kontinuum" "producer_key"))))
                    (let-values (((stg3 g3)
                                  (%http-json port "POST" "/v1/completions"
                                    (hash ("max_tokens" 8)
                                          ("context_graph"
                                           (hash ("session_id" "gkv-guard") ("root_id" "PLAN-2")
                                                 ("producer_digest" stale-pd) ("nodes" '())))))))
                      (let ((c4 (%hpath g3 "kontinuum" "c4_graph_kv")))
                        (check stg3 => 200)
                        (check (%hget c4 "producer_contaminated") => #t)
                        (check (%hget c4 "prefix_hit_nodes") => 0)
                        (check (%hget c4 "transition_action") => "cold-prefill")
                        (check (%hpath g3 "kontinuum" "radix_ttl_hit") => #f)))
                    (let-values (((stg4 g4)
                                  (%http-json port "POST" "/v1/completions"
                                    (hash ("max_tokens" 8)
                                          ("fact_updates"
                                           (list (hash ("id" "FACT-GKV-1") ("retract" #t)
                                                       ("valid_time" 10) ("knowledge_time" 8))))
                                          ("context_graph"
                                           (hash ("session_id" "gkv-guard") ("root_id" "PLAN-2") ("nodes" '())))))))
                      (let ((c4 (%hpath g4 "kontinuum" "c4_graph_kv")))
                        (check stg4 => 200)
                        (check (%hget c4 "transition_action") => "selective-rollback")
                        (check (and (member "PLAN-1" (%hget c4 "fact_triggered_invalidations")) #t) => #t)
                        (check (and (member "PLAN-1" (%hget c4 "invalidated_nodes"))
                                    (member "PLAN-2" (%hget c4 "invalidated_nodes")) #t) => #t))))

                  ;; 17. Sealed 5-route contract: all removed legacy & non-OpenAI routes return 404!
                  (for-each
                    (lambda (forbidden)
                      (let-values (((st-f _b) (%http-json port "POST" forbidden (hash ("probe" #t)))))
                        (check st-f => 404)))
                    '("/v1/facts/update" "/v1/graph/execute" "/v1/plan/generate"
                      "/v1/marlin/query/route" "/v1/evolution/admit"))

                  ;; 18. Sealed request envelope contract: malformed requests fail closed with HTTP 400!
                  (let-values (((st-b1 b1)
                                (%http-json port "POST" "/v1/completions"
                                  (hash ("prompt" "hi")
                                        ("causal_context"
                                         (hash ("query_digest" "bad-type")
                                               ("query_cut" (hash ("valid_time" 1) ("knowledge_time" 1)))))))))
                    (check st-b1 => 400)
                    (check (%hget b1 "error") => "canonical_entrypoint_contract_violation"))
                  (let-values (((st-b2 b2)
                                (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" (list (hash ("role" "user") ("content" "hi"))))
                                        ("context_graph" (hash ("root_id" "")))))))
                    (check st-b2 => 400)
                    (check (%hget b2 "error") => "canonical_entrypoint_contract_violation"))

                  ;; 19. Exact marlin-agent-core OpenAiCompatibleHttpClient wire-format loop
                  (let-values (((st-m rm)
                                (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("model" (or (%hget h0 "model") "Qwen2.5-0.5B-Instruct"))
                                        ("messages"
                                         (list (hash ("role" "system") ("content" "You are a concise verification assistant."))
                                               (hash ("role" "user") ("content" "Reply with one short line confirming status."))))
                                        ("max_tokens" 12))
                                  '("Authorization: Bearer marlin-loopback-no-key"))))
                    (let ((reply (%hpath (car (%hget rm "choices")) "message" "content")))
                      (check st-m => 200)
                      (check (and (string? reply) (> (string-length reply) 0)) => #t)
                      (displayln "[SCHEME MARLIN OPENAI LOOP /v1/chat/completions] reply=" reply)))

                  ;; 20. Phase J: Single-Flight Hierarchical C4 Prefill + Coalesced Selective-Logits 0-ULP
                  (let* ((pad (string-append
                                "Deterministic Kontinuum single-flight C4 protocol invariant policy block: "
                                "preserve exact 0-ULP logits across concurrent hierarchical prefix sharing, "
                                "mid-prefill COW spine publication, selective sparse-gather final-token "
                                "logits, and zero-leak slab reclamation across every active continuation. "))
                         (pad4 (string-append pad pad pad pad))
                         (long-pad (string-append pad4 pad4))
                         (mk-graph
                           (lambda (prefix aid suf)
                             (let ((s0 (string-append prefix "_sink"))
                                   (s1 (string-append prefix "_pol"))
                                   (s2 (string-append prefix "_repo"))
                                   (s3 (string-append prefix "_task_" aid)))
                               (hash ("session_id" (string-append prefix "_" aid))
                                     ("root_id" s3)
                                     ("nodes"
                                      (list (hash ("id" s0) ("version" 1) ("stratum" 0) ("suffix" #t)
                                                  ("parents" '()) ("deps" '())
                                                  ("payload" (hash ("role" "sf-sink") ("policy" long-pad))))
                                            (hash ("id" s1) ("version" 1) ("stratum" 1) ("suffix" #t)
                                                  ("parents" (list s0)) ("deps" (list s0))
                                                  ("payload" (hash ("rules" long-pad))))
                                            (hash ("id" s2) ("version" 1) ("stratum" 2) ("suffix" #f)
                                                  ("parents" (list s1)) ("deps" (list s1))
                                                  ("payload" (hash ("repo" "kernel-core") ("files" long-pad))))
                                            (hash ("id" s3) ("version" 1) ("stratum" 3) ("suffix" #f)
                                                  ("parents" (list s2)) ("deps" (list s2))
                                                  ("payload" (hash ("agent" aid) ("task" suf))))))))))
                         (agents '(("a0" . "Summarize COW slab refcount conservation in one line:")
                                   ("a1" . "Summarize single-flight leader promotion in one line:")
                                   ("a2" . "Summarize selective final-token logits in one line:")))
                         (refs
                           (map (lambda (ag)
                                  (let-values (((st-r rr)
                                                (%http-json port "POST" "/v1/completions"
                                                  (hash ("prompt" (string-append "\n" (cdr ag) "\n"))
                                                        ("max_tokens" 18)
                                                        ("disable_sharing" #t)
                                                        ("speculative_w" 0)
                                                        ("verify_logits_hash" #t)
                                                        ("context_graph" (mk-graph "sfj_cold" (car ag) (cdr ag)))))))
                                    (check st-r => 200)
                                    (cons (car ag)
                                          (cons (%hget (car (%hget rr "choices")) "text")
                                                (%hpath rr "kontinuum" "logits_chain_fnv64")))))
                                agents))
                         (m-before (let-values (((_s mb) (%http-json port "GET" "/metrics" #f))) mb))
                         (pf0 (or (%hget m-before "prefill_coalescer") (hash)))
                         (lp0 (or (%hget m-before "lineage_draft_pool") (hash)))
                         (ths
                           (map (lambda (ag)
                                  (spawn
                                    (lambda ()
                                      (let-values (((st-c rc)
                                                    (%http-json port "POST" "/v1/completions"
                                                      (hash ("prompt" (string-append "\n" (cdr ag) "\n"))
                                                            ("max_tokens" 18)
                                                            ("disable_sharing" #f)
                                                            ("execution_mode" "auto")
                                                            ("verify_logits_hash" #t)
                                                            ("context_graph" (mk-graph "sfj_cold" (car ag) (cdr ag)))))))
                                        (list (car ag) st-c rc)))))
                                agents))
                         (c-res (map thread-join! ths))
                         (m-after (let-values (((_s ma) (%http-json port "GET" "/metrics" #f))) ma))
                         (pf1 (or (%hget m-after "prefill_coalescer") (hash)))
                         (lp1 (or (%hget m-after "lineage_draft_pool") (hash)))
                         (d-forks (- (or (%hget pf1 "single_flight_follower_forks") 0)
                                     (or (%hget pf0 "single_flight_follower_forks") 0)))
                         (d-fused (- (or (%hget pf1 "fused_final_logits_hits") 0)
                                     (or (%hget pf0 "fused_final_logits_hits") 0)))
                         (d-stream (- (or (%hget lp1 "stream_chunks") 0)
                                      (or (%hget lp0 "stream_chunks") 0)))
                         (d-adp-w (- (or (%hget pf1 "adaptive_chunk_waves_total") 0)
                                     (or (%hget pf0 "adaptive_chunk_waves_total") 0)))
                         (d-wide (- (or (%hget pf1 "adaptive_chunk_waves_wide") 0)
                                    (or (%hget pf0 "adaptive_chunk_waves_wide") 0))))
                    (for-each
                      (lambda (item)
                        (let* ((aid (car item))
                               (stc (cadr item))
                               (rc (caddr item))
                               (ref (cdr (assoc aid refs))))
                          (check stc => 200)
                          (check (%hget (car (%hget rc "choices")) "text") => (car ref))
                          (check (%hpath rc "kontinuum" "logits_chain_fnv64") => (cdr ref))))
                      c-res)
                    (check (>= d-fused 3) => #t)
                    (check (>= d-forks 1) => #t)
                    (check (>= d-stream 3) => #t)
                    (check (>= d-adp-w 1) => #t)
                    (check (>= d-wide 1) => #t)
                    (displayln "[PHASE J/K/L SINGLE-FLIGHT + STREAMING POOL + ADAPTIVE CHUNK E2E] 3/3 0-ULP | sf_forks="
                               d-forks " fused_logits=" d-fused " stream_chunks=" d-stream
                               " adp_waves=" d-adp-w " wide=" d-wide))

                  ;; 21. Unified Tier-1 linear-delta GPU KV prefix reuse + ban_substr constraint on causal miss!
                  (let* ((uni-nodes
                          (list (hash ("id" "UNI-SPINE") ("version" 1) ("stratum" 0) ("suffix" #t)
                                      ("parents" '()) ("deps" '())
                                      ("payload" (hash ("role" "policy") ("vendor" "Alpha") ("limit" 5000))))
                                (hash ("id" "UNI-STEP1") ("version" 1) ("stratum" 3) ("suffix" #f)
                                      ("parents" '("UNI-SPINE")) ("deps" '("FACT-UNI-1"))
                                      ("payload" (hash ("action" "review")))))))
                    ;; Cold unified request: pins C4 spine + Radix-TTL + auto-seals evidence under ban_substr="Alpha"
                    (let-values (((su1 ru1)
                                  (%http-json port "POST" "/v1/completions"
                                    (hash ("prompt" "\nDecision: ")
                                          ("max_tokens" 12)
                                          ("ban_substr" "Alpha")
                                          ("context_graph" (hash ("session_id" "uni-tier1") ("root_id" "UNI-STEP1") ("nodes" uni-nodes)))
                                          ("causal_context"
                                           (hash ("query_digest" 9101)
                                                 ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                                                 ("dep_keys" '("FACT-UNI-1"))
                                                 ("policy_authorized" #t)
                                                 ("taint_clean" #t)))))))
                      (let ((txt1 (%hget (car (%hget ru1 "choices")) "text")))
                        (check su1 => 200)
                        (check (%hpath ru1 "kontinuum" "causal_bypass" "selected_tier") => "tier-full-cold")
                        (check (%hpath ru1 "kontinuum" "causal_bypass" "gpu_executed") => #t)
                        (check (not (%string-contains? txt1 "Alpha")) => #t)))
                    ;; Dirty-cone Tier-1 linear-delta: late retraction FACT-UNI-1 forces GPU fallback,
                    ;; which MUST reuse the clean C4/Radix-TTL GPU KV prefix AND still enforce ban_substr!
                    (let-values (((su2 ru2)
                                  (%http-json port "POST" "/v1/completions"
                                    (hash ("prompt" "\nDecision: ")
                                          ("max_tokens" 12)
                                          ("ban_substr" "Alpha")
                                          ("fact_updates"
                                           (list (hash ("id" "FACT-UNI-1") ("retract" #t)
                                                       ("valid_time" 10) ("knowledge_time" 6))))
                                          ("context_graph"
                                           (hash ("session_id" "uni-tier1") ("root_id" "UNI-STEP2")
                                                 ("nodes" (list (hash ("id" "UNI-STEP2") ("version" 1) ("stratum" 3)
                                                                      ("suffix" #f) ("parents" '("UNI-SPINE"))
                                                                      ("deps" '("UNI-SPINE"))
                                                                      ("payload" (hash ("action" "re-evaluate"))))))))
                                          ("causal_context"
                                           (hash ("query_digest" 9101)
                                                 ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 6)))
                                                 ("dep_keys" '("FACT-UNI-1"))
                                                 ("policy_authorized" #t)
                                                 ("taint_clean" #t)))))))
                      (let ((txt2 (%hget (car (%hget ru2 "choices")) "text")))
                        (check su2 => 200)
                        (check (%hpath ru2 "kontinuum" "causal_bypass" "selected_tier") => "tier-linear-delta")
                        (check (%hpath ru2 "kontinuum" "causal_bypass" "cone_dirty") => #t)
                        (check (%hpath ru2 "kontinuum" "causal_bypass" "gpu_executed") => #t)
                        (check (%hpath ru2 "kontinuum" "radix_ttl_hit") => #t)
                        (check (> (%hpath ru2 "kontinuum" "radix_ttl_cached_tokens") 0) => #t)
                        (check (not (%string-contains? txt2 "Alpha")) => #t)
                        (displayln "[SCHEME UNIFIED TIER-1 LINEAR-DELTA KV REUSE] cached_toks="
                                   (%hpath ru2 "kontinuum" "radix_ttl_cached_tokens")
                                   " ban_substr_enforced=#t"))))

                  ;; 22. Byte-Level DFA (`response_format` + `json_lines`), OpenAI `tools` /
                  ;;     `tool_choice` / `parallel_tool_calls`, Zero-Leak SSE `delta.tool_calls`
                  ;;     Exact Parity & 2-Turn `role="tool"` COW Prefix Reuse (Sealed 5-Route)
                  (check (%hget h0 "structured_outputs_dfa") => #t)
                  (check (%hget h0 "openai_tool_calling_dfa") => #t)
                  (check (%hget h0 "streaming_tool_calls_sse") => #t)
                  (check (%hget h0 "parallel_tool_calls_dfa") => #t)
                  (let* ((tools
                          (list
                            (hash ("type" "function")
                                  ("function"
                                   (hash ("name" "get_weather")
                                         ("description" "Get current weather for a city.")
                                         ("parameters"
                                          (hash ("type" "object")
                                                ("properties"
                                                 (hash ("city" (hash ("type" "string")))
                                                       ("unit" (hash ("type" "string")
                                                                     ("enum" (list "celsius" "fahrenheit"))))))
                                                ("required" (list "city" "unit")))))))
                            (hash ("type" "function")
                                  ("function"
                                   (hash ("name" "lookup_order")
                                         ("description" "Look up an order by numeric order_id.")
                                         ("parameters"
                                          (hash ("type" "object")
                                                ("properties"
                                                 (hash ("order_id" (hash ("type" "integer")))
                                                       ("include_items" (hash ("type" "boolean")))))
                                                ("required" (list "order_id" "include_items"))))))))))
                    ;; 21a. Malformed `tools` / `response_format` fail closed with HTTP 400
                    (let-values (((st-bad b-bad)
                                  (%http-json port "POST" "/v1/chat/completions"
                                    (hash ("messages" (list (hash ("role" "user") ("content" "hi"))))
                                          ("tools" tools)
                                          ("tool_choice" (hash ("type" "function")
                                                               ("function" (hash ("name" "undeclared")))))))))
                      (check st-bad => 400)
                      (check (%hget b-bad "error") => "invalid_tools_spec"))
                    ;; 21b. `response_format: {"type": "json_schema"}` & `{"type": "json_lines"}`
                    (let-values (((st-js r-js)
                                  (%http-json port "POST" "/v1/chat/completions"
                                    (hash ("messages" (list (hash ("role" "user")
                                                                  ("content" "Return JSON with city Tokyo and ok true."))))
                                          ("max_tokens" 48)
                                          ("response_format"
                                           (hash ("type" "json_schema")
                                                 ("json_schema"
                                                  (hash ("name" "city_ok")
                                                        ("schema"
                                                         (hash ("type" "object")
                                                               ("properties"
                                                                (hash ("city" (hash ("type" "string")))
                                                                      ("ok" (hash ("type" "boolean")))))
                                                               ("required" (list "city" "ok"))))))))))))
                      (let* ((txt (%hpath (car (%hget r-js "choices")) "message" "content"))
                             (parsed (string->json txt %json-opts))
                             (so (%hpath r-js "kontinuum" "structured_output")))
                        (check st-js => 200)
                        (check (string? (%hget parsed "city")) => #t)
                        (check (boolean? (%hget parsed "ok")) => #t)
                        (check (> (%hget so "dfa_states") 0) => #t)
                        (check (%hget so "dfa_accepted") => #t)))
                    (let-values (((st-jl r-jl)
                                  (%http-json port "POST" "/v1/chat/completions"
                                    (hash ("messages" (list (hash ("role" "user")
                                                                  ("content" "Emit one single-line JSON object with action search."))))
                                          ("max_tokens" 48)
                                          ("response_format" (hash ("type" "json_lines")))))))
                      (let* ((txt (%hpath (car (%hget r-jl "choices")) "message" "content"))
                             (nl (%string-index txt #\newline 0))
                             (line0 (if nl (substring txt 0 nl) txt))
                             (obj0 (string->json line0 %json-opts))
                             (so (%hpath r-jl "kontinuum" "structured_output")))
                        (check st-jl => 200)
                        (check (hash-table? obj0) => #t)
                        (check (%hget so "type") => "json-lines")
                        (check (> (%hget so "dfa_states") 0) => #t)))
                    ;; 21c. Forced `tool_choice` + Streaming SSE `delta.tool_calls` Zero-Leak Exact Parity
                    (let-values (((st-f r-f)
                                  (%http-json port "POST" "/v1/chat/completions"
                                    (hash ("messages" (list (hash ("role" "user")
                                                                  ("content" "What is the weather in Tokyo in celsius?"))))
                                          ("max_tokens" 64)
                                          ("tools" tools)
                                          ("tool_choice" (hash ("type" "function")
                                                               ("function" (hash ("name" "get_weather")))))))))
                      (let* ((ch0 (car (%hget r-f "choices")))
                             (tc0 (car (%hpath ch0 "message" "tool_calls")))
                             (fn-name (%hpath tc0 "function" "name"))
                             (fn-args (%hpath tc0 "function" "arguments"))
                             (parsed-args (string->json fn-args %json-opts)))
                        (check st-f => 200)
                        (check (%hget ch0 "finish_reason") => "tool_calls")
                        (check fn-name => "get_weather")
                        (check (string? (%hget parsed-args "city")) => #t)
                        (check (and (member (%hget parsed-args "unit") '("celsius" "fahrenheit")) #t) => #t)
                        (let-values (((st-sse frames saw-done?)
                                      (%http-sse port "/v1/chat/completions"
                                        (hash ("messages" (list (hash ("role" "user")
                                                                      ("content" "What is the weather in Tokyo in celsius?"))))
                                              ("max_tokens" 64)
                                              ("stream" #t)
                                              ("tools" tools)
                                              ("tool_choice" (hash ("type" "function")
                                                                   ("function" (hash ("name" "get_weather")))))))))
                          (check st-sse => 200)
                          (check saw-done? => #t)
                          (check (>= (length frames) 3) => #t)
                          (let ((s-name #f) (s-args "") (arg-chunks 0) (fin #f))
                            (for-each
                              (lambda (fr)
                                (let* ((c (car (%hget fr "choices")))
                                       (d (%hget c "delta"))
                                       (tcs (%hget d "tool_calls")))
                                  (check (string? (%hget d "content")) => #f)
                                  (when (list? tcs)
                                    (for-each
                                      (lambda (td)
                                        (let ((nm (%hpath td "function" "name"))
                                              (ag (%hpath td "function" "arguments")))
                                          (when (and (string? nm) (> (string-length nm) 0))
                                            (set! s-name nm))
                                          (when (and (string? ag) (> (string-length ag) 0))
                                            (set! s-args (string-append s-args ag))
                                            (set! arg-chunks (+ arg-chunks 1)))))
                                      tcs))
                                  (when (string? (%hget c "finish_reason"))
                                    (set! fin (%hget c "finish_reason")))))
                              frames)
                            (check fin => "tool_calls")
                            (check (>= arg-chunks 2) => #t)
                            (check s-name => fn-name)
                            (check s-args => fn-args)
                            (displayln "[SEALED 5-ROUTE SSE DELTA.TOOL_CALLS] frames=" (length frames)
                                       " arg_chunks=" arg-chunks " exact_parity=True zero_leak=True")))))
                    ;; 21d. `parallel_tool_calls: true` Array Byte-DFA
                    (let-values (((st-par r-par)
                                  (%http-json port "POST" "/v1/chat/completions"
                                    (hash ("messages"
                                           (list (hash ("role" "user")
                                                       ("content"
                                                        "Call BOTH functions in a JSON array of 2 tool calls: 1) get_weather for Tokyo in celsius, and 2) lookup_order for order_id 4207 with include_items true."))))
                                          ("max_tokens" 128)
                                          ("tools" tools)
                                          ("tool_choice" "required")
                                          ("parallel_tool_calls" #t)))))
                      (let* ((ch (car (%hget r-par "choices")))
                             (tcs (%hpath ch "message" "tool_calls"))
                             (so (%hpath r-par "kontinuum" "structured_output")))
                        (check st-par => 200)
                        (check (%hget ch "finish_reason") => "tool_calls")
                        (check (and (list? tcs) (>= (length tcs) 2) (<= (length tcs) 4)) => #t)
                        (check (%hget so "dfa_accepted") => #t)
                        (displayln "[SEALED 5-ROUTE PARALLEL TOOL_CALLS DFA] count=" (length tcs)
                                   " dfa_states=" (%hget so "dfa_states"))))
                    ;; 21e. 2-Turn `role="tool"` OpenAI Loop with COW Prefix Cache Reuse
                    (let* ((sid "sealed-openai-tool-loop")
                           (uq "Check the weather in Osaka in celsius and summarize it."))
                      (let-values (((st-t0 r-t0)
                                    (%http-json port "POST" "/v1/chat/completions"
                                      (hash ("messages" (list (hash ("role" "user") ("content" uq))))
                                            ("max_tokens" 64)
                                            ("tools" tools)
                                            ("tool_choice" (hash ("type" "function")
                                                                 ("function" (hash ("name" "get_weather")))))
                                            ("session_id" sid)
                                            ("tool_ttl_ms" 60000)))))
                        (let* ((tc0 (car (%hpath (car (%hget r-t0 "choices")) "message" "tool_calls")))
                               (t0-plen (%hpath r-t0 "usage" "prompt_tokens")))
                          (check st-t0 => 200)
                          (let-values (((st-t1 r-t1)
                                        (%http-json port "POST" "/v1/chat/completions"
                                          (hash ("messages"
                                                 (list (hash ("role" "user") ("content" uq))
                                                       (hash ("role" "assistant") ("content" #!void) ("tool_calls" (list tc0)))
                                                       (hash ("role" "tool") ("tool_call_id" (%hget tc0 "id"))
                                                             ("name" "get_weather")
                                                             ("content" "{\"city\":\"Osaka\",\"temp_c\":21,\"condition\":\"clear\"}"))))
                                                ("max_tokens" 32)
                                                ("tools" tools)
                                                ("tool_choice" "none")
                                                ("session_id" sid)
                                                ("tool_ttl_ms" 60000)))))
                            (let ((cached (%hpath r-t1 "kontinuum" "radix_ttl_cached_tokens"))
                                  (ans (%hpath (car (%hget r-t1 "choices")) "message" "content")))
                              (check st-t1 => 200)
                              (check (%hpath r-t1 "kontinuum" "radix_ttl_hit") => #t)
                              (check (>= cached t0-plen) => #t)
                              (check (and (string? ans) (> (string-length ans) 4)) => #t)
                              (displayln "[SEALED 5-ROUTE MULTITURN TOOL LOOP] t0_plen=" t0-plen
                                         " t1_cached=" cached))))))))))
            (finally
              (%kill-pid! (process-pid proc))
              (with-catch void (lambda () (close-port proc))))))))))
