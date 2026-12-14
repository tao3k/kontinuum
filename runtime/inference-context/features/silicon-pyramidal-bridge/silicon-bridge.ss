;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
;;;
;;; Model-Blind Live GPU-Program Bridge for RFC-0006 Inference Context System:
;;;   - Inspects ANY compiled `gpu-program` (`OpenJEV-4B`, `Gemma-4`, `Qwen`,
;;;     `DeepSeek`, etc.) with ZERO hardcoded model constants to discover:
;;;       * `n-swa-layers`, `swa-window`, `n-global-layers`, `n-gdn-layers`,
;;;         `has-gdn-layers?`, per-layer `head-dim`, `h-q`, `h-kv`, `kv-cap`,
;;;         and `kv-dtype` (`'f16` vs `'f32`).
;;;   - Extracts REAL live Metal 3 RoPE-rotated Key tensors (`k-bid`) and Query
;;;     vectors (`q-bid`) from any global attention layer (pure IEEE-754 binary16
;;;     and FP32 decoding — ZERO C/FFI!) to construct a live 3-Level Hybrid
;;;     Frequency-Split `PyramidalSuperBlockIndex` and verify exact `0` false skips
;;;     on real silicon!

(import :tao3k/kontinuum/runtime/decode/device-program
        "../../ics-types.ss"
        "../structural-kv-hit-lattice/pyramidal-index.ss"
        "../org-gql-jump-materializer/residency-resonance.ss")

(export
  (struct-out ics-gpu-topology)
  (struct-out ics-gpu-attn-layer-info)
  ics-f16-bits->flonum
  ics-u32-bits->f32
  ics-discover-gpu-topology
  ics-extract-live-layer-keys-f32
  ics-extract-live-layer-query-f32
  ics-build-live-layer-pyramid)

(defstruct ics-gpu-attn-layer-info
  ((op-idx     : :fixnum)
   (q-bid      : :fixnum)
   (k-bid      : :fixnum)
   (h-q        : :fixnum)
   (h-kv       : :fixnum)
   (head-dim   : :fixnum)
   (rotary-dim : :fixnum)
   (rope-theta : :flonum)
   (kv-cap     : :fixnum)
   (swa-win    : :fixnum)
   (gated-q    : :fixnum)
   (scale-u32  : :integer)
   (dtype      : :symbol))
  transparent: #t
  final: #t)

(defstruct ics-gpu-topology
  ((n-swa-layers    : :fixnum)
   (swa-window      : :fixnum)
   (n-global-layers : :fixnum)
   (n-gdn-layers    : :fixnum)
   (has-gdn-layers? : :boolean)
   (max-head-dim    : :fixnum)
   (attn-layers     : :vector))
  transparent: #t
  final: #t)

;; Exact pure-Scheme IEEE-754 binary16 (`uint16`) -> Scheme flonum decoder.
(def (ics-f16-bits->flonum (bits : :fixnum)) => :flonum
  (let* ((sign (if (fx= (bitwise-and bits #x8000) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -10) #x1F))
         (mant (bitwise-and bits #x03FF)))
    (cond
     ((fx= exp 0)
      (if (fx= mant 0)
        0.0
        (fl* sign (fl* (exact->inexact mant) (flexpt 2.0 -24.0)))))
     ((fx= exp 31)
      (if (fx= mant 0) (fl* sign +inf.0) +nan.0))
     (else
      (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact mant) (flexpt 2.0 -10.0)))
                     (flexpt 2.0 (exact->inexact (fx- exp 15)))))))))

;; Exact pure-Scheme IEEE-754 binary32 (`uint32`) -> Scheme flonum decoder.
(def (ics-u32-bits->f32 (bits : :integer)) => :flonum
  (let* ((sign (if (= (bitwise-and bits #x80000000) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (mant (bitwise-and bits #x7FFFFF)))
    (cond
     ((= exp 0)
      (if (= mant 0)
        0.0
        (fl* sign (fl* (exact->inexact mant) (flexpt 2.0 -149.0)))))
     ((= exp 255)
      (if (= mant 0) (fl* sign +inf.0) +nan.0))
     (else
      (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact mant) (flexpt 2.0 -23.0)))
                     (flexpt 2.0 (exact->inexact (- exp 127)))))))))

(def +ics-gpu-op-meta-u32s+ 40)

;; Model-blind scan of any compiled `gpu-program` (ZERO hardcoded model assumptions).
;; Auto-discovers `rotary-dim` and `rope-theta` directly from `+mg-op-qkv-prep+` ops
;; paired with each `+mg-op-gqa-attn+` layer's `k-bid`, and derives global `kv-cap`
;; from the allocated `k-bid` byte size when `meta[28] == 0`.
(def (ics-discover-gpu-topology prog) => ics-gpu-topology
  (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
         (bb   (gpu-program-buf-bytes prog))
         (meta (make-u32vector +ics-gpu-op-meta-u32s+ 0))
         (prep-by-k (make-hash-table))
         (n-swa 0)
         (swa-w 0)
         (n-glob 0)
         (n-gdn 0)
         (max-d 0)
         (layers '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i meta)
      (let ((kind (u32vector-ref meta 0)))
        (cond
         ((fx= kind +mg-op-qkv-prep+)
          ;; `bufs = (q k v kv-k kv-v)`, `u-params = (n-q n-kv hd rot-dim ...)`, `f-params = (rope-base eps)`
          (let* ((kv-k-b (u32vector-ref meta 4))
                 (rdim   (u32vector-ref meta 28))
                 (rbase  (ics-u32-bits->f32 (u32vector-ref meta 33))))
            (hash-put! prep-by-k kv-k-b (cons rdim (if (fl> rbase 1.0) rbase 10000.0)))))
         ((fx= kind +mg-op-gdn-recurrence+)
          (set! n-gdn (fx+ n-gdn 1)))
         ((fx= kind +mg-op-gqa-attn+)
          (let* ((q-b      (u32vector-ref meta 1))
                 (k-b      (u32vector-ref meta 2))
                 (h-q      (u32vector-ref meta 25))
                 (h-kv     (u32vector-ref meta 26))
                 (d        (u32vector-ref meta 27))
                 (raw-kcap (u32vector-ref meta 28))
                 (gatedq   (u32vector-ref meta 29))
                 (swa      (u32vector-ref meta 30))
                 (sc32     (u32vector-ref meta 33))
                 (kbytes   (if (and (vector? bb) (fx>= k-b 0) (fx< k-b (vector-length bb)))
                             (:- (vector-ref bb k-b) :fixnum)
                             0))
                 (kcap     (if (fx> raw-kcap 0)
                             raw-kcap
                             (if (and (fx> h-kv 0) (fx> d 0) (fx> kbytes 0))
                               (fxquotient kbytes (fx* h-kv d 2))
                               0)))
                 (elems    (fx* kcap h-kv d))
                 (dtype    (if (and (fx> elems 0) (fx= kbytes (fx* elems 2))) 'f16 'f32))
                 (prep     (hash-get prep-by-k k-b))
                 (rdim     (if (and prep (fx> (car prep) 0)) (fxmin d (car prep)) d))
                 (rtheta   (if prep (cdr prep) 10000.0)))
            (when (and (fx> h-q 0) (fx> h-kv 0) (fx> d 0) (fx> kcap 0))
              (set! max-d (fxmax max-d d))
              (if (fx> swa 0)
                (begin (set! n-swa (fx+ n-swa 1))
                       (set! swa-w (fxmax swa-w swa)))
                (set! n-glob (fx+ n-glob 1)))
              (set! layers
                    (cons (make-ics-gpu-attn-layer-info
                            i q-b k-b h-q h-kv d rdim rtheta kcap swa gatedq sc32 dtype)
                          layers))))))))
    (make-ics-gpu-topology
      n-swa swa-w n-glob n-gdn (fx> n-gdn 0) max-d
      (list->vector (reverse layers)))))

;; Read `cnt` u32 words from `bid` at byte offset `off`, transparently staging
;; through a temporary Shared buffer (`storage_kind = 0`) when `bid` is GPU-Private.
(def (%read-gpu-u32-safe! prog (bid : :fixnum) (off : :fixnum) (dst : :u32vector) (cnt : :fixnum))
  (let ((rc (gpu-prog-read-u32! prog bid off dst cnt)))
    (when (fx< rc 0)
      (let* ((nb (fx* cnt 4))
             (stage (gpu-prog-alloc-raw-buf! prog nb 0)))
        (when (fx< stage 0)
          (error "ics-silicon-bridge: failed to allocate Shared staging buffer" nb))
        (dynamic-wind
          void
          (lambda ()
            (let ((crc (gpu-prog-copy-buf! prog bid off prog stage 0 nb)))
              (when (fx< crc 0)
                (error "ics-silicon-bridge: blit copy from Private buffer failed" bid off nb crc)))
            (let ((rrc (gpu-prog-read-u32! prog stage 0 dst cnt)))
              (when (fx< rrc 0)
                (error "ics-silicon-bridge: read from Shared staging buffer failed" rrc))))
          (lambda ()
            (gpu-prog-free-buf! prog stage)))))))

(def (%read-gpu-f32-safe! prog (bid : :fixnum) (off : :fixnum) (dst : :f32vector) (cnt : :fixnum))
  (let ((rc (gpu-prog-read-f32! prog bid off dst cnt)))
    (when (fx< rc 0)
      (let* ((nb (fx* cnt 4))
             (stage (gpu-prog-alloc-raw-buf! prog nb 0)))
        (when (fx< stage 0)
          (error "ics-silicon-bridge: failed to allocate Shared staging buffer" nb))
        (dynamic-wind
          void
          (lambda ()
            (let ((crc (gpu-prog-copy-buf! prog bid off prog stage 0 nb)))
              (when (fx< crc 0)
                (error "ics-silicon-bridge: blit copy from Private buffer failed" bid off nb crc)))
            (let ((rrc (gpu-prog-read-f32! prog stage 0 dst cnt)))
              (when (fx< rrc 0)
                (error "ics-silicon-bridge: read from Shared staging buffer failed" rrc))))
          (lambda ()
            (gpu-prog-free-buf! prog stage)))))))

;; Extract live `[n-toks * head-dim]` FP32 Key tensor for one `kv-head` from a
;; real Metal GPU buffer (`'f16` token-major `[t][h_kv][d]` or `'f32` head-major `[h_kv][cap][d]`).
(def (ics-extract-live-layer-keys-f32
       prog
       (layer : ics-gpu-attn-layer-info)
       (n-toks : :fixnum)
       kv-head: (kv-head 0)) => :f32vector
  (using (l layer :- ics-gpu-attn-layer-info)
    (let* ((nt (fxmin n-toks l.kv-cap))
           (d  l.head-dim)
           (out (make-f32vector (fx* nt d) 0.0)))
      (if (eq? l.dtype 'f16)
        ;; Token-major FP16 `[t][h_kv][d]`: read 2 FP16 elements per u32 word.
        (let* ((tok-stride-elems (fx* l.h-kv d))
               (total-elems (fx* nt tok-stride-elems))
               (n-u32 (fxquotient (fx+ total-elems 1) 2))
               (raw (make-u32vector n-u32 0)))
          (%read-gpu-u32-safe! prog l.k-bid 0 raw n-u32)
          (do ((t 0 (fx+ t 1))) ((fx>= t nt) out)
            (let ((src-base (fx+ (fx* t tok-stride-elems) (fx* kv-head d)))
                  (dst-base (fx* t d)))
              (do ((j 0 (fx+ j 1))) ((fx>= j d))
                (let* ((elem-idx (fx+ src-base j))
                       (word (u32vector-ref raw (fxquotient elem-idx 2)))
                       (bits (if (fx= (bitwise-and elem-idx 1) 0)
                               (bitwise-and word #xFFFF)
                               (bitwise-and (arithmetic-shift word -16) #xFFFF))))
                  (f32vector-set! out (fx+ dst-base j) (ics-f16-bits->flonum bits)))))))
        ;; Head-major FP32 `[h_kv][kv_cap][d]`.
        (let* ((head-off-bytes (fx* kv-head l.kv-cap d 4)))
          (%read-gpu-f32-safe! prog l.k-bid head-off-bytes out (fx* nt d))
          out)))))

;; Extract live FP32 Query vector `[head-dim]` for one `q-head` from `q-bid`.
;; Handles both normal Q (`[h_q][d]`) and gated Q (`[h_q][2*d]`, Q in first `d`).
(def (ics-extract-live-layer-query-f32
       prog
       (layer : ics-gpu-attn-layer-info)
       q-head: (q-head 0)) => :f32vector
  (using (l layer :- ics-gpu-attn-layer-info)
    (let* ((d l.head-dim)
           (stride-elems (if (fx> l.gated-q 0) (fx* 2 d) d))
           (off-bytes (fx* q-head stride-elems 4))
           (q-out (make-f32vector d 0.0)))
      (%read-gpu-f32-safe! prog l.q-bid off-bytes q-out d)
      q-out)))

;; Build a live Hybrid Frequency-Split 3-Level Pyramidal Index directly from a
;; compiled Metal `gpu-program` layer!
(def (ics-build-live-layer-pyramid
       prog
       (layer : ics-gpu-attn-layer-info)
       (n-toks : :fixnum)
       kv-head: (kv-head 0)
       rotary-dim: (rotary-dim (ics-gpu-attn-layer-info-rotary-dim layer))
       rope-theta: (rope-theta (ics-gpu-attn-layer-info-rope-theta layer))
       leaf-stride: (leaf-stride +ics-default-leaf-stride+)
       mid-fanout: (mid-fanout +ics-default-mid-fanout+)
       top-fanout: (top-fanout +ics-default-top-fanout+)
       subspace-dim: (subspace-dim +ics-default-subspace-dim+))
  (let* ((keys-f32 (ics-extract-live-layer-keys-f32 prog layer n-toks kv-head: kv-head))
         (idx (ics-build-pyramidal-index
                keys-f32 n-toks (ics-gpu-attn-layer-info-head-dim layer)
                rotary-dim: rotary-dim
                rope-theta: rope-theta
                leaf-stride: leaf-stride
                mid-fanout: mid-fanout
                top-fanout: top-fanout
                subspace-dim: subspace-dim)))
    (values idx keys-f32)))
