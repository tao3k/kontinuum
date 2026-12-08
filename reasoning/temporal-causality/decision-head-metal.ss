;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceilings XXIX-XXX (M18, M22, M24): Universal Dimension-Agnostic Zero-Copy
;;; Metal UMA Accelerator for All `Models.profile` `DecisionHeadKindSymbol`s
;;; (`reasoning/temporal-causality/decision-head-metal.ss`).
;;;
;;; Strict Architectural Guarantees:
;;;   - ZERO hardcoded model dimensions or layer counts: dynamically supports
;;;     ALL THREE `DecisionHeadKindSymbol` architectures:
;;;       1. `'option-set-interactor-bilinear` (`6 + 7 * L` dispatches, ANY L/H/D/NH/HD/F)
;;;       2. `'linear-probe` (`1-3` dispatches, option-only OR `[q; opt]` concat)
;;;       3. `'mlp-verifier` (`2-4` dispatches, `'gelu-exact | 'silu | 'relu`)
;;;   - ZERO new C/FFI: uses ONLY `runtime/decode/device-program.ss`.
;;;   - M22 Zero-Copy Resident Execution (`decision-head-eval-metal-resident!`):
;;;     executes directly over GPU-resident `a-qh` / `a-oh` slices populated by
;;;     `model-session-copy-hidden-to-buf!`, reading back ONLY `K` scalar floats!
;;;   - Reset-Immune UMA Residency: strictly `storage-kind = 0` (`sharedResident`)
;;;     buffers immune to `gpu-prog-reset!`, with automatic CPU fallback.

(import :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        "decision-head.ss")

(export
  (struct-out decision-head-metal-mount)
  decision-head-mount-metal!
  with-decision-head-metal-lease!
  decision-head-metal-mount-lease-telemetry
  decision-head-eval-metal
  decision-head-eval-metal-resident!
  decision-head-verify-metal-parity!)

(declare (block) (standard-bindings) (extended-bindings))

(def +dh-metal-max-k+  32)
(def +dh-metal-max-hd+ 256)

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%align256 n)
  (fxand (fx+ n 255) (fxnot 255)))

(def (%act->linear-mode act)
  (case act
    ((silu) 3)
    ((relu) 4)
    (else   1)))

;; ============================================================================
;; Dimension-Agnostic Multi-Kind Inline MSL Kernels (ZERO new C/FFI)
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
//    mode: 0 = plain, 1 = gelu-exact, 2 = residual add, 3 = silu, 4 = relu
//    grid = (ceil(N/4), M, 1), block = (128, 1, 1)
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
        } else if (mode == 3u) {
            C[idx] = acc / (1.0f + exp(-acc));
        } else if (mode == 4u) {
            C[idx] = (acc > 0.0f) ? acc : 0.0f;
        } else {
            C[idx] = acc;
        }
    }
}

// 2. Broadcast add q_emb[D] into opts[K, D]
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

// 6. M24 Concat [q_hidden; opt_hiddens[k]] into out[K, 2*H] on GPU (0 host copy!)
kernel void dh_concat_qo_f32(
    device const float* q_h  [[buffer(0)]],
    device const float* o_h  [[buffer(1)]],
    device float*       out  [[buffer(2)]],
    constant uint&      H    [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    uint k = tgid.x;
    uint dst = k * (2u * H);
    uint src = k * H;
    for (uint d = tid; d < H; d += 256u) {
        out[dst + d]     = q_h[d];
        out[dst + H + d] = o_h[src + d];
    }
}

// 7. M24 Temperature scaling in-place over K <= 32 logits
kernel void dh_scale_logits_f32(
    device float*   logits [[buffer(0)]],
    constant uint&  K      [[buffer(1)]],
    constant float& inv_t  [[buffer(2)]],
    uint tid [[thread_index_in_threadgroup]])
{
    if (tid < K) logits[tid] *= inv_t;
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
;; Persistent Reset-Immune Metal UMA Mount Descriptor (Multi-Kind)
;; ============================================================================

(defstruct decision-head-metal-mount
  (prog
   head-kind
   w-buf act-buf
   max-k
   pso-linear pso-add-q pso-ln pso-attn pso-bilinear pso-concat pso-scale
   ;; Option-set-interactor-bilinear offsets
   off-qpw off-qpb off-opw off-opb off-qcw off-ocw
   blk-offs
   ;; Linear-probe & MLP-verifier offsets + bias flags
   off-pw off-pb has-pb?
   off-m0w off-m0b has-m0b?
   off-m2w off-m2b has-m2b?
   ;; Scratch activation offsets
   a-qh a-oh a-concat a-qemb a-opts a-norm a-qkv a-attn a-ffn a-qc a-oc a-logits
   tape-u8 logits-f32
   mount-ms
   mount-mu uma-lease)
  final: #t)

(def (%dh-actor-id)
  (fxmax 1 (fxand (##object->serial-number (current-thread)) #x3FFFFFFF)))

;; M29b: Exclusive True-SMP Metal UMA mount lease spanning zero-copy blits + tape eval.
(def (with-decision-head-metal-lease! mnt thunk)
  (let ((mu  (decision-head-metal-mount-mount-mu mnt))
        (ul  (decision-head-metal-mount-uma-lease mnt))
        (aid (%dh-actor-id)))
    (when (fx> (uma-lease-owner ul) 0)
      (uma-lease-record-wait-contention! ul))
    (mutex-lock! mu)
    (unwind-protect
      (let-values (((ok? lgen) (uma-lease-try-acquire! ul aid)))
        (unless ok?
          (error "with-decision-head-metal-lease!: exclusive UMA lease violation" aid))
        (unwind-protect (thunk aid lgen)
          (uma-lease-release! ul aid)))
      (mutex-unlock! mu))))

(def (decision-head-metal-mount-lease-telemetry mnt)
  (uma-lease-telemetry (decision-head-metal-mount-uma-lease mnt)))

(def (%resolve-gpu-prog prog-or-sess)
  (cond
    ((gpu-program? prog-or-sess) prog-or-sess)
    ((and (vector? prog-or-sess) (> (vector-length prog-or-sess) 2)
          (gpu-program? (vector-ref prog-or-sess 2)))
     (vector-ref prog-or-sess 2))
    (else
     (error "decision-head-mount-metal!: expected gpu-program or model-session"
            prog-or-sess))))

;; Mount ANY `decision-head` (all 3 `DecisionHeadKindSymbol`s, ANY geometry)
;; onto an active Metal `gpu-program` or `model-session`. Uses strictly
;; `storage-kind = 0` (`sharedResident`) buffers immune to `gpu-prog-reset!`.
(def (decision-head-mount-metal! head prog-or-sess (max-k +dh-metal-max-k+))
  (let* ((t0    (%now-ms))
         (prog  (%resolve-gpu-prog prog-or-sess))
         (kind  (decision-head-head-kind head))
         (H     (decision-head-input-dim head))
         (D     (decision-head-set-dim head))
         (L     (decision-head-set-layers head))
         (F     (decision-head-ffn-dim head))
         (cq?   (decision-head-concat-query? head))
         (mk    (fxmin +dh-metal-max-k+ (fxmax 2 max-k)))
         (p-lin (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_linear_f32"))
         (p-add (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_add_broadcast_f32"))
         (p-ln  (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_layernorm_f32"))
         (p-att (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_set_attn_f32"))
         (p-bil (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_bilinear_logits_f32"))
         (p-cat (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_concat_qo_f32"))
         (p-scl (gpu-prog-compile-pso! prog +dh-metal-msl-source+ "dh_scale_logits_f32")))
    (when (or (< p-lin 0) (< p-add 0) (< p-ln 0) (< p-att 0) (< p-bil 0) (< p-cat 0) (< p-scl 0))
      (error "decision-head-mount-metal!: MSL compile failed"
             p-lin p-add p-ln p-att p-bil p-cat p-scl))
    (let* ((cur-off 0)
           (plan '())
           (add-w!
            (lambda (fv)
              (let* ((off cur-off)
                     (nb  (%align256 (fx* (f32vector-length fv) 4))))
                (set! cur-off (fx+ cur-off nb))
                (set! plan (cons (cons off fv) plan))
                off)))
           (off-qpw 0) (off-qpb 0) (off-opw 0) (off-opb 0) (off-qcw 0) (off-ocw 0)
           (blk-offs #f)
           (off-pw 0) (off-pb 0) (has-pb? #f)
           (off-m0w 0) (off-m0b 0) (has-m0b? #f)
           (off-m2w 0) (off-m2b 0) (has-m2b? #f)
           (n-disps 4))
      (case kind
        ((linear-probe)
         (set! off-pw (add-w! (decision-head-probe-w head)))
         (let ((pb (decision-head-probe-b head)))
           (when pb
             (set! has-pb? #t)
             (set! off-pb (add-w! pb))))
         (set! n-disps 3))
        ((mlp-verifier)
         (set! off-m0w (add-w! (decision-head-mlp0-w head)))
         (let ((b0 (decision-head-mlp0-b head)))
           (when b0
             (set! has-m0b? #t)
             (set! off-m0b (add-w! b0))))
         (set! off-m2w (add-w! (decision-head-mlp2-w head)))
         (let ((b2 (decision-head-mlp2-b head)))
           (when b2
             (set! has-m2b? #t)
             (set! off-m2b (add-w! b2))))
         (set! n-disps 4))
        (else
         (set! off-qpw (add-w! (decision-head-q-proj-w head)))
         (set! off-qpb (add-w! (decision-head-q-proj-b head)))
         (set! off-opw (add-w! (decision-head-o-proj-w head)))
         (set! off-opb (add-w! (decision-head-o-proj-b head)))
         (set! off-qcw (add-w! (decision-head-q-compat-w head)))
         (set! off-ocw (add-w! (decision-head-o-compat-w head)))
         (let ((blks (decision-head-blocks head)))
           (set! blk-offs (make-vector L #f))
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
                   (add-w! (decision-head-block-ffn2-b b)))))))
         (set! n-disps (fx+ 6 (fx* 7 L)))))
      (let ((w-buf (gpu-prog-alloc-raw-buf! prog (fxmax 256 cur-off) 0)))
        (for-each
          (lambda (e)
            (gpu-prog-write-f32! prog w-buf (car e) (cdr e) (f32vector-length (cdr e))))
          (reverse plan))
        (let* ((a-cur 0)
               (alloc-a! (lambda (nfloats)
                           (if (fx<= nfloats 0)
                             0
                             (let ((o a-cur))
                               (set! a-cur (fx+ a-cur (%align256 (fx* nfloats 4))))
                               o))))
               (a-qh     (alloc-a! H))
               (a-oh     (alloc-a! (fx* mk H)))
               (a-concat (if cq? (alloc-a! (fx* mk (fx* 2 H))) 0))
               (a-qemb   (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! D) 0))
               (a-opts   (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk D)) 0))
               (a-norm   (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk D)) 0))
               (a-qkv    (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk (fx* 3 D))) 0))
               (a-attn   (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk D)) 0))
               (a-ffn    (if (fx> F 0) (alloc-a! (fx* mk F)) 0))
               (a-qc     (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! D) 0))
               (a-oc     (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk D)) 0))
               (a-logits (alloc-a! mk))
               (act-buf  (gpu-prog-alloc-raw-buf! prog (fxmax 256 a-cur) 0))
               (mnt
                (make-decision-head-metal-mount
                  prog kind w-buf act-buf mk
                  p-lin p-add p-ln p-att p-bil p-cat p-scl
                  off-qpw off-qpb off-opw off-opb off-qcw off-ocw
                  blk-offs
                  off-pw off-pb has-pb?
                  off-m0w off-m0b has-m0b?
                  off-m2w off-m2b has-m2b?
                  a-qh a-oh a-concat a-qemb a-opts a-norm a-qkv a-attn a-ffn a-qc a-oc a-logits
                  (make-u8vector (fx* n-disps +dev-disp-bytes+) 0)
                  (make-f32vector mk 0.0)
                  (- (%now-ms) t0)
                  (make-mutex 'decision-head-metal-mount)
                  (uma-lease-create))))
          (set-decision-head-metal-eval-fn!
            head
            (lambda (h qh ohs temp-ov)
              (decision-head-eval-metal mnt h qh ohs temp-ov)))
          (set-decision-head-metal-resident-hooks!
            head
            (lambda (h k temp-ov (aid #f) (lgen #f))
              (decision-head-eval-metal-resident! mnt h k temp-ov aid lgen))
            (lambda ()
              (values prog act-buf a-qh a-oh mk))
            (lambda (thunk)
              (with-decision-head-metal-lease! mnt thunk)))
          mnt)))))

;; Shared core: executes ONE Metal blind tape over already-populated `a-qh` and
;; `a-oh[0..K-1]` inside `act-buf` for ANY of the 3 `DecisionHeadKindSymbol`s.
(def (%eval-metal-core! mnt head K temp-override t0)
  (let* ((kind  (decision-head-head-kind head))
         (act   (decision-head-activation head))
         (H     (decision-head-input-dim head))
         (D     (decision-head-set-dim head))
         (L     (decision-head-set-layers head))
         (F     (decision-head-ffn-dim head))
         (NH    (decision-head-set-heads head))
         (HD    (decision-head-head-dim head))
         (cq?   (decision-head-concat-query? head))
         (prog  (decision-head-metal-mount-prog mnt))
         (wb    (decision-head-metal-mount-w-buf mnt))
         (ab    (decision-head-metal-mount-act-buf mnt))
         (tape  (decision-head-metal-mount-tape-u8 mnt))
         (p-lin (decision-head-metal-mount-pso-linear mnt))
         (p-add (decision-head-metal-mount-pso-add-q mnt))
         (p-ln  (decision-head-metal-mount-pso-ln mnt))
         (p-att (decision-head-metal-mount-pso-attn mnt))
         (p-bil (decision-head-metal-mount-pso-bilinear mnt))
         (p-cat (decision-head-metal-mount-pso-concat mnt))
         (p-scl (decision-head-metal-mount-pso-scale mnt))
         (a-qh  (decision-head-metal-mount-a-qh mnt))
         (a-oh  (decision-head-metal-mount-a-oh mnt))
         (a-cat (decision-head-metal-mount-a-concat mnt))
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
         (inv-t-u32 (f32->u32-bits (fl/ 1.0 temp)))
         (act-mode  (%act->linear-mode act))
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
    (case kind
      ((linear-probe)
       (let ((in-off (if cq? a-cat a-oh))
             (d-in   (if cq? (fx* 2 H) H)))
         (when cq?
           (%encode-tg! tape (next!) p-cat K 1 1 256 1 1
                        (list (list 0 ab a-qh) (list 1 ab a-oh) (list 2 ab a-cat))
                        (list (list 3 H))))
         (enc-lin! (next!) in-off
                   (decision-head-metal-mount-off-pw mnt)
                   (decision-head-metal-mount-off-pb mnt)
                   a-lg K 1 d-in
                   (if (decision-head-metal-mount-has-pb? mnt) 1 0) 0)
         (%encode-tg! tape (next!) p-scl 1 1 1 32 1 1
                      (list (list 0 ab a-lg))
                      (list (list 1 K) (list 2 inv-t-u32)))))
      ((mlp-verifier)
       (let ((in-off (if cq? a-cat a-oh))
             (d-in   (if cq? (fx* 2 H) H)))
         (when cq?
           (%encode-tg! tape (next!) p-cat K 1 1 256 1 1
                        (list (list 0 ab a-qh) (list 1 ab a-oh) (list 2 ab a-cat))
                        (list (list 3 H))))
         (enc-lin! (next!) in-off
                   (decision-head-metal-mount-off-m0w mnt)
                   (decision-head-metal-mount-off-m0b mnt)
                   a-ffn K F d-in
                   (if (decision-head-metal-mount-has-m0b? mnt) 1 0) act-mode)
         (enc-lin! (next!) a-ffn
                   (decision-head-metal-mount-off-m2w mnt)
                   (decision-head-metal-mount-off-m2b mnt)
                   a-lg K 1 F
                   (if (decision-head-metal-mount-has-m2b? mnt) 1 0) 0)
         (%encode-tg! tape (next!) p-scl 1 1 1 32 1 1
                      (list (list 0 ab a-lg))
                      (list (list 1 K) (list 2 inv-t-u32)))))
      (else
       (let ((eps-u32     (f32->u32-bits (decision-head-ln-eps head)))
             (inv-shd-u32 (f32->u32-bits (fl/ 1.0 (flsqrt (exact->inexact HD)))))
             (scale-u32   (f32->u32-bits (fl/ 1.0 (fl* (flsqrt (exact->inexact D)) temp))))
             (attn-bx     (fxmin +dh-metal-max-hd+ (fxmax 32 (fxand (fx+ HD 31) (fxnot 31)))))
             (blks        (decision-head-metal-mount-blk-offs mnt)))
         (enc-lin! (next!) a-qh (decision-head-metal-mount-off-qpw mnt) (decision-head-metal-mount-off-qpb mnt) a-qe 1 D H 1 0)
         (enc-lin! (next!) a-oh (decision-head-metal-mount-off-opw mnt) (decision-head-metal-mount-off-opb mnt) a-op K D H 1 0)
         (%encode-tg! tape (next!) p-add K 1 1 256 1 1
                      (list (list 0 ab a-op) (list 1 ab a-qe))
                      (list (list 2 D)))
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
             (enc-lin! (next!) a-nm (vector-ref bo 8) (vector-ref bo 9) a-ffn K F D 1 act-mode)
             (enc-lin! (next!) a-ffn (vector-ref bo 10) (vector-ref bo 11) a-op K D F 1 2)))
         (enc-lin! (next!) a-qe (decision-head-metal-mount-off-qcw mnt) 0 a-qc 1 D D 0 0)
         (enc-lin! (next!) a-op (decision-head-metal-mount-off-ocw mnt) 0 a-oc K D D 0 0)
         (%encode-tg! tape (next!) p-bil K 1 1 256 1 1
                      (list (list 0 ab a-qc) (list 1 ab a-oc) (list 2 ab a-lg))
                      (list (list 3 D) (list 4 scale-u32))))))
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
      (values best-idx probs logits (- (%now-ms) t0)))))

;; M22+M29b Zero-Copy Resident Evaluator: enforces exclusive UMA lease & generation fence.
(def (decision-head-eval-metal-resident! mnt head K (temp-override #f) (actor-id #f) (lease-gen #f))
  (let ((HD (decision-head-head-dim head)))
    (when (or (fx< K 2)
              (fx> K (decision-head-metal-mount-max-k mnt))
              (and (eq? (decision-head-head-kind head) 'option-set-interactor-bilinear)
                   (fx> HD +dh-metal-max-hd+)))
      (error "decision-head-eval-metal-resident!: out-of-bounds K or HD" K HD))
    (if (and (fixnum? actor-id) (fixnum? lease-gen))
      (let ((ul (decision-head-metal-mount-uma-lease mnt)))
        (unless (uma-lease-verify-resident! ul actor-id lease-gen)
          (error "decision-head-eval-metal-resident!: stale or unowned UMA lease" actor-id lease-gen))
        (%eval-metal-core! mnt head K temp-override (%now-ms)))
      (with-decision-head-metal-lease!
        mnt (lambda (_aid _lg) (%eval-metal-core! mnt head K temp-override (%now-ms)))))))

;; Standard Host-Input Metal Evaluator (auto-fallback to CPU if K > max-k or HD > 256).
(def (decision-head-eval-metal mnt head q-hidden opt-hiddens (temp-override #f))
  (let* ((H  (decision-head-input-dim head))
         (HD (decision-head-head-dim head))
         (K  (if (list? opt-hiddens)
               (length opt-hiddens)
               (fxquotient (f32vector-length opt-hiddens) H))))
    (cond
      ((fx< K 2)
       (error "decision-head-eval-metal: requires at least 2 options" K))
      ((or (fx> K (decision-head-metal-mount-max-k mnt))
           (and (eq? (decision-head-head-kind head) 'option-set-interactor-bilinear)
                (fx> HD +dh-metal-max-hd+)))
       (decision-head-eval-cpu head q-hidden opt-hiddens temp-override))
      (else
       (with-decision-head-metal-lease!
         mnt
         (lambda (_aid _lg)
           (let ((t0   (%now-ms))
                 (prog (decision-head-metal-mount-prog mnt))
                 (ab   (decision-head-metal-mount-act-buf mnt))
                 (a-qh (decision-head-metal-mount-a-qh mnt))
                 (a-oh (decision-head-metal-mount-a-oh mnt)))
             (gpu-prog-write-f32! prog ab a-qh q-hidden H)
             (if (list? opt-hiddens)
               (let lp ((xs opt-hiddens) (i 0))
                 (when (pair? xs)
                   (gpu-prog-write-f32! prog ab (fx+ a-oh (fx* i (fx* H 4))) (car xs) H)
                   (lp (cdr xs) (fx+ i 1))))
               (gpu-prog-write-f32! prog ab a-oh opt-hiddens (fx* K H)))
             (%eval-metal-core! mnt head K temp-override t0))))))))

;; M18/M24 Parity Verifier: runs Metal UMA tape vs Pure-Scheme CPU reference.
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
