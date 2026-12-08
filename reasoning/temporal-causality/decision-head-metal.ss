;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXIX (M18): Generic Dimension-Agnostic Zero-Copy Metal UMA
;;; Accelerator for Model-Profile-Driven Decision Heads (`decision-head-metal.ss`).
;;;
;;; Strict Architectural Guarantees:
;;;   - ZERO hardcoded model dimensions or layer counts: reads `H`, `D`, `L`,
;;;     `NH`, `HD`, `F`, `ln-eps` directly from `decision-head` (resolved from
;;;     `DecisionHeadProfile.`), dynamically packing `(6 + 7 * L)` blind-tape
;;;     compute records into ONE single Metal command submission!
;;;   - ZERO new C/FFI: uses ONLY `runtime/decode/device-program.ss`
;;;     (`gpu-prog-compile-pso!`, `gpu-prog-alloc-raw-buf!`, `gpu-prog-write-f32!`,
;;;     `gpu-prog-submit-tape!`, `gpu-prog-wait-ticket!`, `gpu-prog-read-f32!`).
;;;   - Reset-Immune UMA Residency: allocates `storage-kind = 0` (`sharedResident`)
;;;     buffers immune to `gpu-prog-reset!`, with 256-byte aligned sub-buffer
;;;     packing and automatic CPU fallback for `K > max-k` or `HD > 256`.

(import :tao3k/kontinuum/runtime/decode/device-program
        "decision-head.ss")

(export
  (struct-out decision-head-metal-mount)
  decision-head-mount-metal!
  decision-head-eval-metal
  decision-head-verify-metal-parity!)

(declare (block) (standard-bindings) (extended-bindings))

(def +dh-metal-max-k+  32)
(def +dh-metal-max-hd+ 256)

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%align256 n)
  (fxand (fx+ n 255) (fxnot 255)))

;; ============================================================================
;; Dimension-Agnostic Inline MSL Kernels (Support ANY H, D, L, NH, HD <= 256, F)
;; ============================================================================

(def +dh-metal-msl-source+
"
#include <metal_stdlib>
using namespace metal;

inline float dh_gelu_exact(float x) {
    float z = x * 0.7071067811865475f;
    float az = fabs(z);
    float t = 1.0f / (1.0f + 0.3275911f * az);
    float poly = t * (0.254829592f + t * (-0.284496736f + t * (1.421413741f +
                 t * (-1.453152027f + t * 1.061405429f))));
    float erfa = 1.0f - poly * exp(-az * az);
    float erfv = (z < 0.0f) ? -erfa : erfa;
    return 0.5f * x * (1.0f + erfv);
}

// 1. Float4+Tail SIMDgroup Linear: C[M, N] = A[M, K] * B[N, K]^T + bias[N]
//    mode: 0 = plain write, 1 = fused exact GELU, 2 = residual add (C += val)
//    grid = (ceil(N/4), M, 1), block = (128, 1, 1) (4 simdgroups x 32 lanes)
kernel void dh_linear_f32(
    device const float* A     [[buffer(0)]],
    device const float* B     [[buffer(1)]],
    device const float* bias  [[buffer(2)]],
    device float*       C     [[buffer(3)]],
    constant uint&      M     [[buffer(4)]],
    constant uint&      N     [[buffer(5)]],
    constant uint&      K     [[buffer(6)]],
    constant uint&      has_b [[buffer(7)]],
    constant uint&      mode  [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    uint sg   = tid >> 5;
    uint lane = tid & 31u;
    uint m    = tgid.y;
    uint n    = (tgid.x << 2) + sg;
    if (m >= M || n >= N) return;

    device const float* a_row = A + m * K;
    device const float* b_row = B + n * K;
    float acc = 0.0f;
    if ((K & 3u) == 0u) {
        device const float4* a4 = reinterpret_cast<device const float4*>(a_row);
        device const float4* b4 = reinterpret_cast<device const float4*>(b_row);
        uint k4 = K >> 2;
        for (uint i = lane; i < k4; i += 32u) {
            acc += dot(a4[i], b4[i]);
        }
    } else {
        for (uint i = lane; i < K; i += 32u) {
            acc += a_row[i] * b_row[i];
        }
    }
    acc = simd_sum(acc);
    if (lane == 0u) {
        if (has_b != 0u) acc += bias[n];
        uint idx = m * N + n;
        if (mode == 1u) {
            C[idx] = dh_gelu_exact(acc);
        } else if (mode == 2u) {
            C[idx] += acc;
        } else {
            C[idx] = acc;
        }
    }
}

// 2. Broadcast add q_emb[D] into opts[K, D]
//    grid = (K, 1, 1), block = (256, 1, 1)
kernel void dh_add_broadcast_f32(
    device float*       opts  [[buffer(0)]],
    device const float* q_emb [[buffer(1)]],
    constant uint&      D     [[buffer(2)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    uint off = tgid.x * D;
    for (uint d = tid; d < D; d += 256u) {
        opts[off + d] += q_emb[d];
    }
}

// 3. Dimension-Agnostic Pre-LayerNorm (runtime eps) over M rows of dimension D
//    grid = (M, 1, 1), block = (256, 1, 1) (8 simdgroups)
kernel void dh_layernorm_f32(
    device const float* X   [[buffer(0)]],
    device const float* W   [[buffer(1)]],
    device const float* B   [[buffer(2)]],
    device float*       Out [[buffer(3)]],
    constant uint&      D   [[buffer(4)]],
    constant float&     eps [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    threadgroup float sm[8];
    uint sg   = tid >> 5;
    uint lane = tid & 31u;
    uint off  = tgid.x * D;

    float s = 0.0f;
    for (uint d = tid; d < D; d += 256u) s += X[off + d];
    s = simd_sum(s);
    if (lane == 0u) sm[sg] = s;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float tot = 0.0f;
        for (uint i = 0u; i < 8u; ++i) tot += sm[i];
        sm[0] = tot / float(D);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float mean = sm[0];

    float v = 0.0f;
    for (uint d = tid; d < D; d += 256u) {
        float diff = X[off + d] - mean;
        v += diff * diff;
    }
    v = simd_sum(v);
    if (lane == 0u) sm[sg] = v;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float tot = 0.0f;
        for (uint i = 0u; i < 8u; ++i) tot += sm[i];
        sm[0] = rsqrt(tot / float(D) + eps);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float inv_s = sm[0];

    for (uint d = tid; d < D; d += 256u) {
        float norm = (X[off + d] - mean) * inv_s;
        Out[off + d] = norm * W[d] + B[d];
    }
}

// 4. Dimension-Agnostic Bidirectional Multi-Head Option Set Attention (HD <= 256, K <= 32)
//    grid = (K, NH, 1), block = (HD, 1, 1)
kernel void dh_set_attn_f32(
    device const float* qkv      [[buffer(0)]],
    device float*       attn_out [[buffer(1)]],
    constant uint&      K        [[buffer(2)]],
    constant uint&      D        [[buffer(3)]],
    constant uint&      HD       [[buffer(4)]],
    constant float&     inv_shd  [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    threadgroup float partial[8];
    threadgroup float scores[32];
    uint i      = tgid.x;
    uint hd     = tgid.y;
    uint sg     = tid >> 5;
    uint lane   = tid & 31u;
    uint n_sg   = (HD + 31u) >> 5;
    uint stride = 3u * D;
    uint h_off  = hd * HD;
    float qv    = (tid < HD) ? qkv[i * stride + h_off + tid] : 0.0f;

    for (uint j = 0u; j < K; ++j) {
        float k_val = (tid < HD) ? qkv[j * stride + D + h_off + tid] : 0.0f;
        float dot = simd_sum(qv * k_val);
        if (lane == 0u && sg < 8u) partial[sg] = dot;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (tid == 0u) {
            float tot = 0.0f;
            for (uint s = 0u; s < n_sg; ++s) tot += partial[s];
            scores[j] = tot * inv_shd;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (tid == 0u) {
        float smax = -1e30f;
        for (uint j = 0u; j < K; ++j) smax = max(smax, scores[j]);
        float denom = 0.0f;
        for (uint j = 0u; j < K; ++j) {
            float e = exp(scores[j] - smax);
            scores[j] = e;
            denom += e;
        }
        float inv_d = (denom > 0.0f) ? (1.0f / denom) : (1.0f / float(K));
        for (uint j = 0u; j < K; ++j) scores[j] *= inv_d;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (tid < HD) {
        float out_v = 0.0f;
        for (uint j = 0u; j < K; ++j) {
            out_v += scores[j] * qkv[j * stride + 2u * D + h_off + tid];
        }
        attn_out[i * D + h_off + tid] = out_v;
    }
}

// 5. Bilinear Compatibility Logits: logits[k] = dot(qc, oc[k]) * scale
//    grid = (K, 1, 1), block = (256, 1, 1)
kernel void dh_bilinear_logits_f32(
    device const float* qc     [[buffer(0)]],
    device const float* oc     [[buffer(1)]],
    device float*       logits [[buffer(2)]],
    constant uint&      D      [[buffer(3)]],
    constant float&     scale  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    threadgroup float sm[8];
    uint sg   = tid >> 5;
    uint lane = tid & 31u;
    uint off  = tgid.x * D;
    float acc = 0.0f;
    for (uint d = tid; d < D; d += 256u) {
        acc += qc[d] * oc[off + d];
    }
    acc = simd_sum(acc);
    if (lane == 0u) sm[sg] = acc;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float tot = 0.0f;
        for (uint i = 0u; i < 8u; ++i) tot += sm[i];
        logits[tgid.x] = tot * scale;
    }
}
")

;; ============================================================================
;; Pure-Scheme Blind Tape Record Helpers (Match `kont_gpu_dispatch_t` 1:1)
;; ============================================================================

(def (%put-u32! u off val)
  (let ((v (bitwise-and val #xFFFFFFFF)))
    (u8vector-set! u off          (bitwise-and v #xFF))
    (u8vector-set! u (fx+ off 1)  (bitwise-and (arithmetic-shift v -8) #xFF))
    (u8vector-set! u (fx+ off 2)  (bitwise-and (arithmetic-shift v -16) #xFF))
    (u8vector-set! u (fx+ off 3)  (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (%encode-tg! tape idx pso gx gy gz bx by bz bufs imms)
  (let ((base (fx* idx +dev-disp-bytes+)))
    (do ((i 0 (fx+ i 1))) ((fx>= i +dev-disp-bytes+))
      (u8vector-set! tape (fx+ base i) 0))
    (%put-u32! tape base         +dev-disp-tg+)
    (%put-u32! tape (fx+ base 4) pso)
    (%put-u32! tape (fx+ base 8) gx)
    (%put-u32! tape (fx+ base 12) gy)
    (%put-u32! tape (fx+ base 16) gz)
    (%put-u32! tape (fx+ base 20) bx)
    (%put-u32! tape (fx+ base 24) by)
    (%put-u32! tape (fx+ base 28) bz)
    (let lp ((bs bufs) (j 0))
      (if (null? bs)
        (u8vector-set! tape (fx+ base 40) j)
        (let* ((e  (car bs))
               (sl (car e))
               (bh (cadr e))
               (bo (caddr e)))
          (%put-u32! tape (fx+ base 44 (fx* j 4)) bh)
          (%put-u32! tape (fx+ base 92 (fx* j 4)) bo)
          (u8vector-set! tape (fx+ base 140 j) sl)
          (lp (cdr bs) (fx+ j 1)))))
    (let lp ((is imms) (j 0) (io 0))
      (if (null? is)
        (u8vector-set! tape (fx+ base 41) j)
        (let ((sl (caar is)) (val (cadar is)))
          (u8vector-set! tape (fx+ base 152 j) sl)
          (u8vector-set! tape (fx+ base 160 j) io)
          (u8vector-set! tape (fx+ base 168 j) 4)
          (%put-u32! tape (fx+ base 176 io) val)
          (lp (cdr is) (fx+ j 1) (fx+ io 4)))))))

;; ============================================================================
;; Persistent Reset-Immune Metal UMA Mount Descriptor
;; ============================================================================

(defstruct decision-head-metal-mount
  (prog
   w-buf act-buf
   max-k
   pso-linear pso-add-q pso-ln pso-attn pso-bilinear
   off-qpw off-qpb off-opw off-opb off-qcw off-ocw
   blk-offs
   a-qh a-oh a-qemb a-opts a-norm a-qkv a-attn a-ffn a-qc a-oc a-logits
   tape-u8 logits-f32
   mount-ms)
  final: #t)

(def (%resolve-gpu-prog prog-or-sess)
  (cond
    ((gpu-program? prog-or-sess) prog-or-sess)
    ((and (vector? prog-or-sess) (> (vector-length prog-or-sess) 2)
          (gpu-program? (vector-ref prog-or-sess 2)))
     (vector-ref prog-or-sess 2))
    (else
     (error "decision-head-mount-metal!: expected gpu-program or model-session"
            prog-or-sess))))

;; Mount ANY `decision-head` (any H, D, L, NH, HD <= 256, F) onto an active Metal
;; `gpu-program` or `model-session`. Uses strictly `storage-kind = 0` (`sharedResident`)
;; UMA buffers immune to `gpu-prog-reset!` (M18 invariant).
(def (decision-head-mount-metal! head prog-or-sess (max-k +dh-metal-max-k+))
  (let* ((t0   (%now-ms))
         (prog (%resolve-gpu-prog prog-or-sess))
         (H    (decision-head-input-dim head))
         (D    (decision-head-set-dim head))
         (L    (decision-head-set-layers head))
         (F    (decision-head-ffn-dim head))
         (mk   (fxmin +dh-metal-max-k+ (fxmax 2 max-k)))
         (p-lin (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_linear_f32"))
         (p-add (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_add_broadcast_f32"))
         (p-ln  (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_layernorm_f32"))
         (p-att (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_set_attn_f32"))
         (p-bil (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_bilinear_logits_f32")))
    (when (or (< p-lin 0) (< p-add 0) (< p-ln 0) (< p-att 0) (< p-bil 0))
      (error "decision-head-mount-metal!: MSL compile failed"
             p-lin p-add p-ln p-att p-bil))
    (let* ((cur-off 0)
           (plan '())
           (add-w!
            (lambda (fv)
              (let* ((off cur-off)
                     (nb  (%align256 (fx* (f32vector-length fv) 4))))
                (set! cur-off (fx+ cur-off nb))
                (set! plan (cons (cons off fv) plan))
                off)))
           (off-qpw (add-w! (decision-head-q-proj-w head)))
           (off-qpb (add-w! (decision-head-q-proj-b head)))
           (off-opw (add-w! (decision-head-o-proj-w head)))
           (off-opb (add-w! (decision-head-o-proj-b head)))
           (off-qcw (add-w! (decision-head-q-compat-w head)))
           (off-ocw (add-w! (decision-head-o-compat-w head)))
           (blks    (decision-head-blocks head))
           (blk-offs (make-vector L #f)))
      (do ((l 0 (fx+ l 1))) ((fx>= l L))
        (let ((b (vector-ref blks l)))
          (vector-set! blk-offs l
            (vector
              (add-w! (decision-head-block-attn-norm-w b))
              (add-w! (decision-head-block-attn-norm-b b))
              (add-w! (decision-head-block-in-proj-w b))
              (add-w! (decision-head-block-in-proj-b b))
              (add-w! (decision-head-block-out-proj-w b))
              (add-w! (decision-head-block-out-proj-b b))
              (add-w! (decision-head-block-ffn-norm-w b))
              (add-w! (decision-head-block-ffn-norm-b b))
              (add-w! (decision-head-block-ffn0-w b))
              (add-w! (decision-head-block-ffn0-b b))
              (add-w! (decision-head-block-ffn2-w b))
              (add-w! (decision-head-block-ffn2-b b))))))
      (let ((w-buf (gpu-prog-alloc-raw-buf! prog cur-off 0)))
        (for-each
          (lambda (e)
            (gpu-prog-write-f32! prog w-buf (car e) (cdr e) (f32vector-length (cdr e))))
          (reverse plan))
        (let* ((a-cur 0)
               (alloc-a! (lambda (nfloats)
                           (let ((o a-cur))
                             (set! a-cur (fx+ a-cur (%align256 (fx* nfloats 4))))
                             o)))
               (a-qh     (alloc-a! H))
               (a-oh     (alloc-a! (fx* mk H)))
               (a-qemb   (alloc-a! D))
               (a-opts   (alloc-a! (fx* mk D)))
               (a-norm   (alloc-a! (fx* mk D)))
               (a-qkv    (alloc-a! (fx* mk (fx* 3 D))))
               (a-attn   (alloc-a! (fx* mk D)))
               (a-ffn    (alloc-a! (fx* mk F)))
               (a-qc     (alloc-a! D))
               (a-oc     (alloc-a! (fx* mk D)))
               (a-logits (alloc-a! mk))
               (act-buf  (gpu-prog-alloc-raw-buf! prog a-cur 0))
               (n-disps  (fx+ 6 (fx* 7 L)))
               (mnt
                (make-decision-head-metal-mount
                  prog w-buf act-buf mk
                  p-lin p-add p-ln p-att p-bil
                  off-qpw off-qpb off-opw off-opb off-qcw off-ocw
                  blk-offs
                  a-qh a-oh a-qemb a-opts a-norm a-qkv a-attn a-ffn a-qc a-oc a-logits
                  (make-u8vector (fx* n-disps +dev-disp-bytes+) 0)
                  (make-f32vector mk 0.0)
                  (- (%now-ms) t0))))
          (set-decision-head-metal-eval-fn!
            head
            (lambda (h qh ohs temp-ov)
              (decision-head-eval-metal mnt h qh ohs temp-ov)))
          mnt)))))

;; Single-Tape Metal UMA Forward Pass (supports ANY L, H, D, NH, HD <= 256, F).
;; Automatically falls back to pure-Scheme CPU if `K > max-k` or `HD > 256`.
(def (decision-head-eval-metal mnt head q-hidden opt-hiddens (temp-override #f))
  (let* ((H    (decision-head-input-dim head))
         (D    (decision-head-set-dim head))
         (L    (decision-head-set-layers head))
         (F    (decision-head-ffn-dim head))
         (NH   (decision-head-set-heads head))
         (HD   (decision-head-head-dim head))
         (K    (if (list? opt-hiddens)
                 (length opt-hiddens)
                 (fxquotient (f32vector-length opt-hiddens) H))))
    (cond
      ((fx< K 2)
       (error "decision-head-eval-metal: requires at least 2 options" K))
      ((or (fx> K (decision-head-metal-mount-max-k mnt))
           (fx> HD +dh-metal-max-hd+))
       (decision-head-eval-cpu head q-hidden opt-hiddens temp-override))
      (else
       (let* ((t0    (%now-ms))
              (prog  (decision-head-metal-mount-prog mnt))
              (wb    (decision-head-metal-mount-w-buf mnt))
              (ab    (decision-head-metal-mount-act-buf mnt))
              (tape  (decision-head-metal-mount-tape-u8 mnt))
              (p-lin (decision-head-metal-mount-pso-linear mnt))
              (p-add (decision-head-metal-mount-pso-add-q mnt))
              (p-ln  (decision-head-metal-mount-pso-ln mnt))
              (p-att (decision-head-metal-mount-pso-attn mnt))
              (p-bil (decision-head-metal-mount-pso-bilinear mnt))
              (a-qh  (decision-head-metal-mount-a-qh mnt))
              (a-oh  (decision-head-metal-mount-a-oh mnt))
              (a-qe  (decision-head-metal-mount-a-qemb mnt))
              (a-op  (decision-head-metal-mount-a-opts mnt))
              (a-nm  (decision-head-metal-mount-a-norm mnt))
              (a-qkv (decision-head-metal-mount-a-qkv mnt))
              (a-at  (decision-head-metal-mount-a-attn mnt))
              (a-ffn (decision-head-metal-mount-a-ffn mnt))
              (a-qc  (decision-head-metal-mount-a-qc mnt))
              (a-oc  (decision-head-metal-mount-a-oc mnt))
              (a-lg  (decision-head-metal-mount-a-logits mnt))
              (temp  (exact->inexact (or temp-override (decision-head-temperature head))))
              (eps-u32     (f32->u32-bits (decision-head-ln-eps head)))
              (inv-shd-u32 (f32->u32-bits (fl/ 1.0 (flsqrt (exact->inexact HD)))))
              (scale-u32   (f32->u32-bits (fl/ 1.0 (fl* (flsqrt (exact->inexact D)) temp))))
              (attn-bx     (fxmin +dh-metal-max-hd+ (fxmax 32 (fxand (fx+ HD 31) (fxnot 31)))))
              (enc-lin!
               (lambda (idx in-off w-off b-off out-off M N Kdim has-b mode)
                 (%encode-tg!
                   tape idx p-lin
                   (fxquotient (fx+ N 3) 4) M 1
                   128 1 1
                   (list (list 0 ab in-off)
                         (list 1 wb w-off)
                         (list 2 wb b-off)
                         (list 3 ab out-off))
                   (list (list 4 M) (list 5 N) (list 6 Kdim)
                         (list 7 has-b) (list 8 mode)))))
              (didx 0)
              (next! (lambda () (let ((r didx)) (set! didx (fx+ didx 1)) r))))
         (gpu-prog-write-f32! prog ab a-qh q-hidden H)
         (if (list? opt-hiddens)
           (let lp ((xs opt-hiddens) (i 0))
             (when (pair? xs)
               (gpu-prog-write-f32! prog ab (fx+ a-oh (fx* i (fx* H 4))) (car xs) H)
               (lp (cdr xs) (fx+ i 1))))
           (gpu-prog-write-f32! prog ab a-oh opt-hiddens (fx* K H)))
         ;; 1. Question & Option Projections + Broadcast `+ q_emb`
         (enc-lin! (next!) a-qh (decision-head-metal-mount-off-qpw mnt) (decision-head-metal-mount-off-qpb mnt) a-qe 1 D H 1 0)
         (enc-lin! (next!) a-oh (decision-head-metal-mount-off-opw mnt) (decision-head-metal-mount-off-opb mnt) a-op K D H 1 0)
         (%encode-tg! tape (next!) p-add K 1 1 256 1 1
                      (list (list 0 ab a-op) (list 1 ab a-qe))
                      (list (list 2 D)))
         ;; 2. L Permutation-Equivariant Bidirectional Interactor Blocks
         (let ((blks (decision-head-metal-mount-blk-offs mnt)))
           (do ((l 0 (fx+ l 1))) ((fx>= l L))
             (let ((bo (vector-ref blks l)))
               (%encode-tg! tape (next!) p-ln K 1 1 256 1 1
                            (list (list 0 ab a-op)
                                  (list 1 wb (vector-ref bo 0))
                                  (list 2 wb (vector-ref bo 1))
                                  (list 3 ab a-nm))
                            (list (list 4 D) (list 5 eps-u32)))
               (enc-lin! (next!) a-nm (vector-ref bo 2) (vector-ref bo 3) a-qkv K (fx* 3 D) D 1 0)
               (%encode-tg! tape (next!) p-att K NH 1 attn-bx 1 1
                            (list (list 0 ab a-qkv) (list 1 ab a-at))
                            (list (list 2 K) (list 3 D) (list 4 HD) (list 5 inv-shd-u32)))
               (enc-lin! (next!) a-at (vector-ref bo 4) (vector-ref bo 5) a-op K D D 1 2)
               (%encode-tg! tape (next!) p-ln K 1 1 256 1 1
                            (list (list 0 ab a-op)
                                  (list 1 wb (vector-ref bo 6))
                                  (list 2 wb (vector-ref bo 7))
                                  (list 3 ab a-nm))
                            (list (list 4 D) (list 5 eps-u32)))
               (enc-lin! (next!) a-nm (vector-ref bo 8) (vector-ref bo 9) a-ffn K F D 1 1)
               (enc-lin! (next!) a-ffn (vector-ref bo 10) (vector-ref bo 11) a-op K D F 1 2))))
         ;; 3. Bilinear Compatibility Projections + Dot Product
         (enc-lin! (next!) a-qe (decision-head-metal-mount-off-qcw mnt) 0 a-qc 1 D D 0 0)
         (enc-lin! (next!) a-op (decision-head-metal-mount-off-ocw mnt) 0 a-oc K D D 0 0)
         (%encode-tg! tape (next!) p-bil K 1 1 256 1 1
                      (list (list 0 ab a-qc) (list 1 ab a-oc) (list 2 ab a-lg))
                      (list (list 3 D) (list 4 scale-u32)))
         (let ((tk (gpu-prog-submit-tape! prog tape didx 0)))
           (when (< tk 0)
             (error "decision-head-eval-metal: submit-tape failed" tk))
           (gpu-prog-wait-ticket! prog tk))
         (let* ((lg-f32   (decision-head-metal-mount-logits-f32 mnt))
                (_rd      (gpu-prog-read-f32! prog ab a-lg lg-f32 K))
                (logits   (make-f64vector K 0.0))
                (probs    (make-f64vector K 0.0))
                (max-l    -1e300)
                (best-idx 0))
           (do ((k 0 (fx+ k 1))) ((fx>= k K))
             (let ((lg (f32vector-ref lg-f32 k)))
               (f64vector-set! logits k lg)
               (when (fl> lg max-l)
                 (set! max-l lg)
                 (set! best-idx k))))
           (let ((z (let zlp ((k 0) (acc 0.0))
                      (if (fx>= k K)
                        acc
                        (let ((e (flexp (fl- (f64vector-ref logits k) max-l))))
                          (f64vector-set! probs k e)
                          (zlp (fx+ k 1) (fl+ acc e)))))))
             (let ((inv-z (if (fl> z 0.0) (fl/ 1.0 z) (fl/ 1.0 (exact->inexact K)))))
               (do ((k 0 (fx+ k 1))) ((fx>= k K))
                 (f64vector-set! probs k (fl* (f64vector-ref probs k) inv-z)))))
           (values best-idx probs logits (- (%now-ms) t0))))))))

;; M18 Parity Verifier: runs Metal UMA tape vs Pure-Scheme CPU reference.
(def (decision-head-verify-metal-parity! mnt head q-hidden opt-hiddens (tol 1e-3))
  (let-values (((m-idx m-probs m-logits m-ms)
                (decision-head-eval-metal mnt head q-hidden opt-hiddens))
               ((c-idx c-probs c-logits c-ms)
                (decision-head-eval-cpu head q-hidden opt-hiddens)))
    (let* ((K (f64vector-length m-logits))
           (max-ldiff
            (let lp ((k 0) (acc 0.0))
              (if (fx>= k K)
                acc
                (lp (fx+ k 1)
                    (flmax acc (flabs (fl- (f64vector-ref m-logits k)
                                           (f64vector-ref c-logits k))))))))
           (max-pdiff
            (let lp ((k 0) (acc 0.0))
              (if (fx>= k K)
                acc
                (lp (fx+ k 1)
                    (flmax acc (flabs (fl- (f64vector-ref m-probs k)
                                           (f64vector-ref c-probs k))))))))
           (ok? (and (fx= m-idx c-idx) (fl<= max-ldiff (exact->inexact tol)))))
      (list (cons 'parity-ok? ok?)
            (cons 'metal-idx m-idx)
            (cons 'cpu-idx c-idx)
            (cons 'max-logit-diff max-ldiff)
            (cons 'max-prob-diff max-pdiff)
            (cons 'metal-ms m-ms)
            (cons 'cpu-ms c-ms)
            (cons 'speedup (fl/ c-ms (flmax 0.01 m-ms)))))))
