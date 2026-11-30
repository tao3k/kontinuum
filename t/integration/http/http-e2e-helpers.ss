;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme HTTP/1.1, SSE, and Isolated Metal Subprocess Test Helpers for
;;; `t/integration/http/sealed-openai-e2e-test.ss` (ZERO Python dependencies).

(import :std/encoding/json
        :std/misc/ports)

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
        +valid-msl+
        +drift-msl+
        +corrupt-weight-msl+
        +valid-q4-sgmm-msl+
        +drift-q4-sgmm-msl+
        +valid-flash-gqa-msl+
        +drift-flash-gqa-msl+)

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
