;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme HTTP/1.1, SSE, and Isolated Metal Subprocess Test Helpers for
;;; `t/integration/http/sealed-*-e2e-test.ss` (ZERO Python dependencies).
;;; ADR-0013 Stage 3B: delegates all HTTP/1.1, SSE, port-allocation, health-poll,
;;; and POSIX SIGTERM helpers to the single canonical stdlib module
;;; `benchmarks/lib/eval-http.ss` (zero duplicated client boilerplate).

(import :std/encoding/json
        "../../../benchmarks/lib/eval-http.ss")

(export %string-contains?
        %string-join
        %kill-pid!
        %json-opts
        %hget
        %hpath
        %string-trim-cr
        %string-index
        %pick-free-port
        %http-json
        %http-sse
        %run-metal-eval-worker
        %wait-health
        %resolve-cache-model
        +valid-msl+
        +drift-msl+
        +corrupt-weight-msl+
        +valid-q4-sgmm-msl+
        +drift-q4-sgmm-msl+
        +valid-flash-gqa-msl+
        +drift-flash-gqa-msl+)

(def %kill-pid! kill-pid!)
(def %hget hget)
(def %hpath hpath)
(def %pick-free-port pick-free-port)
(def %http-json http-json)
(def %http-sse http-sse-frames)

(def (%wait-health port proc (timeout-s 25.0))
  (wait-health port proc timeout-s))

(def (%resolve-cache-model rel-path (env-var #f))
  (let* ((env-val (and env-var (getenv env-var #f)))
         (cands (filter string?
                        (list env-val
                              (string-append ".cache/models/" rel-path)
                              (string-append "../../kontinuum/.cache/models/" rel-path)))))
    (let lp ((xs cands))
      (cond
       ((null? xs) (string-append ".cache/models/" rel-path))
       ((file-exists? (car xs)) (car xs))
       (else (lp (cdr xs)))))))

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
