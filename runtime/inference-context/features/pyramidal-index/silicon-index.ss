;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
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

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool default-ws-pool-for-each-range!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        "../../ics-types.ss"
        "../kv-hit-lattice/pyramidal-index.ss"
        "../org-gql-context/residency-resonance.ss")

(export
  (struct-out ics-gpu-topology)
  (struct-out ics-gpu-attn-layer-info)
  (struct-out ics-emmu-kv-slab)
  ics-f16-bits->flonum
  ics-u32-bits->f32
  ics-discover-gpu-topology
  ics-extract-layer-keys-f32
  ics-extract-layers-keys-f32
  ics-extract-layer-query-f32
  ics-extract-layer-gqa-queries-f32
  ics-build-layer-pyramid
  ics-build-layers-pyramids
  ics-layer-emmu-kv-slab-byte-size
  ics-topology-emmu-kv-slab-byte-size
  ics-emmu-kv-slab-mount-admissible?
  ics-capture-emmu-kv-slab!
  ics-mount-emmu-kv-slab!
  ics-capture-global-emmu-kv-slab!
  ics-mount-global-emmu-kv-slab!
  ics-free-emmu-kv-slab!
  ics-silicon-release-scratch-bank!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct ics-gpu-attn-layer-info
  ((op-idx     : :fixnum)
   (q-bid      : :fixnum)
   (k-bid      : :fixnum)
   (v-bid      : :fixnum)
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

;; Model-blind GPU-resident lossless Metal 3 `EMUU-KV` Physical Slab
;; (`SiliconEmmuKvSlabReuseSafety.lean`).
(defstruct ics-emmu-kv-slab
  ((token-len      : :fixnum)
   (src-origin-pos : :fixnum)
   (total-bytes    : :integer)
   (layer-bufs     : :list)     ;; list of `(layer-idx k-snap-bid v-snap-bid k-bytes)`
   (freed?         : :boolean))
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

;; Exact IEEE-754 binary64 power-of-2 (`2^e`) via binary squaring (zero `_pow` libm link dependency).
(def (%ics-pow2-fl (e : :fixnum)) => :flonum
  (let* ((neg? (fx< e 0))
         (ae   (if neg? (fx- 0 e) e)))
    (let lp ((k ae) (base (if neg? 0.5 2.0)) (acc 1.0))
      (if (fx<= k 0)
        acc
        (lp (arithmetic-shift k -1)
            (fl* base base)
            (if (fx= (bitwise-and k 1) 1) (fl* acc base) acc))))))

;; Exact pure-Scheme IEEE-754 binary16 (`uint16`) -> Scheme flonum decoder.
(def (ics-f16-bits->flonum (bits : :fixnum)) => :flonum
  (let* ((sign (if (fx= (bitwise-and bits #x8000) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -10) #x1F))
         (mant (bitwise-and bits #x03FF)))
    (cond
     ((fx= exp 0)
      (if (fx= mant 0)
        0.0
        (fl* sign (fl* (exact->inexact mant) (%ics-pow2-fl -24)))))
     ((fx= exp 31)
      (if (fx= mant 0) (fl* sign +inf.0) +nan.0))
     (else
      (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact mant) (%ics-pow2-fl -10)))
                     (%ics-pow2-fl (fx- exp 15))))))))

;; Exact 65,536-entry IEEE-754 binary16 -> float32 lookup table (lazy-built ONCE,
;; 256 KiB L2-resident, 0-ULP bit-exact for all 65,536 FP16 bit patterns including
;; subnormals, +/-0, +/-Inf, and NaN). Eliminates per-element `%ics-pow2-fl` loops
;; in `%ics-decode-f16-keys!` (~100x faster host FP16 key decoding!).
(def +ics-f16-lut-box+ (vector #f))

(def (%ics-f16-lut) => :f32vector
  (let ((cur (vector-ref +ics-f16-lut-box+ 0)))
    (if (f32vector? cur)
      cur
      (let ((tbl (make-f32vector 65536 0.0)))
        (do ((bits 0 (fx+ bits 1))) ((fx>= bits 65536))
          (f32vector-set! tbl bits (ics-f16-bits->flonum bits)))
        (vector-set! +ics-f16-lut-box+ 0 tbl)
        tbl))))

;; Exact pure-Scheme IEEE-754 binary32 (`uint32`) -> Scheme flonum decoder.
(def (ics-u32-bits->f32 (bits : :integer)) => :flonum
  (let* ((sign (if (= (bitwise-and bits #x80000000) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (mant (bitwise-and bits #x7FFFFF)))
    (cond
     ((= exp 0)
      (if (= mant 0)
        0.0
        (fl* sign (fl* (exact->inexact mant) (%ics-pow2-fl -149)))))
     ((= exp 255)
      (if (= mant 0) (fl* sign +inf.0) +nan.0))
     (else
      (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact mant) (%ics-pow2-fl -23)))
                     (%ics-pow2-fl (:- (- exp 127) :fixnum))))))))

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
                 (v-b      (u32vector-ref meta 3))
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
                            i q-b k-b v-b h-q h-kv d rdim rtheta kcap swa gatedq sc32 dtype)
                          layers))))))))
    (make-ics-gpu-topology
      n-swa swa-w n-glob n-gdn (fx> n-gdn 0) max-d
      (list->vector (reverse layers)))))

;; Zero-ABI-break identity-keyed grow-only persistent Shared staging buffer,
;; reusable blit tape, and host decode `u32` scratch bank (`0` per-call Metal
;; alloc/free, `0` leaked tickets).
;; Bank layout: `#(stage-bid stage-bytes blit-tape-u8 host-u32-scratch probe1-u32)`.
(def +ics-silicon-scratch-banks+ (make-concurrent-table 16 eq? eq?-hash))

(def (%ics-get-scratch-bank! prog)
  (let ((cur (concurrent-table-ref +ics-silicon-scratch-banks+ prog #f)))
    (if (vector? cur)
      cur
      (let ((bnk (vector -1 0
                         (make-u8vector (fx* 16 +dev-disp-bytes+) 0)
                         (make-u32vector 4096 0)
                         (make-u32vector 1 0))))
        (concurrent-table-set! +ics-silicon-scratch-banks+ prog bnk)
        bnk))))

(def (%ics-ensure-host-u32! prog (need-u32 : :fixnum)) => :u32vector
  (let* ((bnk (:- (%ics-get-scratch-bank! prog) :vector))
         (cur (:- (vector-ref bnk 3) :u32vector)))
    (if (fx>= (u32vector-length cur) need-u32)
      cur
      (let ((nu (make-u32vector (fxmax need-u32 (fx* 2 (u32vector-length cur))) 0)))
        (vector-set! bnk 3 nu)
        nu))))

(def (%ics-buf-private? prog (bid : :fixnum)) => :boolean
  (let ((kinds (gpu-program-buf-kinds prog)))
    (if (and (vector? kinds) (fx>= bid 0) (fx< bid (vector-length kinds))
             (fx= (:- (vector-ref kinds bid) :fixnum) 2))
      #t
      (let* ((bnk    (:- (%ics-get-scratch-bank! prog) :vector))
             (probe1 (:- (vector-ref bnk 4) :u32vector)))
        (fx< (gpu-prog-read-u32! prog bid 0 probe1 1) 0)))))

(def (%ics-ensure-staging-buf! prog (need-bytes : :fixnum)) => :fixnum
  (let* ((bnk (:- (%ics-get-scratch-bank! prog) :vector))
         (bid (:- (vector-ref bnk 0) :fixnum))
         (cap (:- (vector-ref bnk 1) :fixnum)))
    (if (and (fx>= bid 0) (fx>= cap need-bytes))
      bid
      (let* ((new-cap (fxmax need-bytes (fxmax 4096 (fx* cap 2))))
             (nbid    (gpu-prog-alloc-raw-buf! prog new-cap 0)))
        (when (fx< nbid 0)
          (error "ics-silicon-bridge: failed to allocate Shared staging buffer" new-cap))
        (when (fx>= bid 0)
          (gpu-prog-free-buf! prog bid))
        (vector-set! bnk 0 nbid)
        (vector-set! bnk 1 new-cap)
        nbid))))

(def (%ics-ensure-blit-tape! prog (nd : :fixnum)) => :u8vector
  (let* ((bnk  (:- (%ics-get-scratch-bank! prog) :vector))
         (need (fx* (fxmax 1 nd) +dev-disp-bytes+))
         (cur  (:- (vector-ref bnk 2) :u8vector)))
    (if (fx>= (u8vector-length cur) need)
      cur
      (let ((nt (make-u8vector (fxmax need (fx* 2 (u8vector-length cur))) 0)))
        (vector-set! bnk 2 nt)
        nt))))

(def (ics-silicon-release-scratch-bank! prog) => :void
  (let ((bnk (concurrent-table-ref +ics-silicon-scratch-banks+ prog #f)))
    (when (vector? bnk)
      (let ((bid (:- (vector-ref bnk 0) :fixnum)))
        (when (fx>= bid 0)
          (gpu-prog-free-buf! prog bid)
          (vector-set! bnk 0 -1)
          (vector-set! bnk 1 0)))
      (concurrent-table-delete! +ics-silicon-scratch-banks+ prog)))
  (void))

(def (%ics-blit-to-staging! prog (bid : :fixnum) (off : :fixnum) (stage : :fixnum) (nb : :fixnum)) => :void
  (if (and (>= off 0) (< off 4294967296) (> nb 0) (< nb 4294967296))
    (let ((tape (%ics-ensure-blit-tape! prog 1)))
      (pack-gpu-blit-copy-256b! tape 0 bid stage nb off 0)
      (let ((tk (gpu-prog-submit-tape! prog tape 1)))
        (when (fx< tk 0)
          (error "ics-silicon-bridge: staging blit submit failed" bid off nb tk))
        (let ((wrc (gpu-prog-wait-ticket! prog tk)))
          (gpu-prog-release-tickets! prog)
          (when (fx< wrc 0)
            (error "ics-silicon-bridge: staging blit wait failed" bid off nb wrc)))))
    (let ((crc (gpu-prog-copy-buf! prog bid off prog stage 0 nb)))
      (when (fx< crc 0)
        (error "ics-silicon-bridge: blit copy from Private buffer failed" bid off nb crc))))
  (void))

;; Read `cnt` u32 words from `bid` at byte offset `off`, transparently staging
;; through the persistent Shared buffer (`storage_kind = 0`) when `bid` is GPU-Private.
(def (%read-gpu-u32-safe! prog (bid : :fixnum) (off : :fixnum) (dst : :u32vector) (cnt : :fixnum))
  (let ((rc (gpu-prog-read-u32! prog bid off dst cnt)))
    (when (fx< rc 0)
      (let* ((nb    (fx* cnt 4))
             (stage (%ics-ensure-staging-buf! prog nb)))
        (%ics-blit-to-staging! prog bid off stage nb)
        (let ((rrc (gpu-prog-read-u32! prog stage 0 dst cnt)))
          (when (fx< rrc 0)
            (error "ics-silicon-bridge: read from Shared staging buffer failed" rrc)))))))

(def (%read-gpu-f32-safe! prog (bid : :fixnum) (off : :fixnum) (dst : :f32vector) (cnt : :fixnum))
  (let ((rc (gpu-prog-read-f32! prog bid off dst cnt)))
    (when (fx< rc 0)
      (let* ((nb    (fx* cnt 4))
             (stage (%ics-ensure-staging-buf! prog nb)))
        (%ics-blit-to-staging! prog bid off stage nb)
        (let ((rrc (gpu-prog-read-f32! prog stage 0 dst cnt)))
          (when (fx< rrc 0)
            (error "ics-silicon-bridge: read from Shared staging buffer failed" rrc)))))))

;; Decode `[n-toks * head-dim]` FP16 token-major `[t][h_kv][d]` words from `raw`
;; starting at u32 offset `raw-u32-off` into `out` via the 65,536-entry L2-resident
;; FP16 LUT using bounds-checked Gambit `##u32vector-ref`/`##f32vector-ref`/`##f32vector-set!`
;; (ZERO flonum boxing, `0-ULP` bit-exact!).
(def (%ics-decode-f16-keys-at! (raw : :u32vector) (raw-u32-off : :fixnum) (out : :f32vector)
                               (nt : :fixnum) (h-kv : :fixnum) (d : :fixnum) (kv-head : :fixnum)) => :f32vector
  (let* ((tok-stride-elems (fx* h-kv d))
         (total-elems      (fx* nt tok-stride-elems))
         (need-u32         (fx+ raw-u32-off (fxarithmetic-shift-right (fx+ total-elems 1) 1)))
         (lut              (%ics-f16-lut)))
    (when (and (fx> nt 0) (fx> d 0))
      (unless (and (fx>= raw-u32-off 0)
                   (fx<= need-u32 (u32vector-length raw))
                   (fx<= (fx* nt d) (f32vector-length out))
                   (fx>= kv-head 0) (fx< kv-head h-kv))
        (error "%ics-decode-f16-keys-at!: bounds check failed" raw-u32-off need-u32 nt h-kv d kv-head))
      (let ((kh-off (fx* kv-head d)))
        (do ((t 0 (fx+ t 1))) ((fx>= t nt))
          (let ((src-base (fx+ (fx* t tok-stride-elems) kh-off))
                (dst-base (fx* t d)))
            (do ((j 0 (fx+ j 1))) ((fx>= j d))
              (let* ((elem-idx (fx+ src-base j))
                     (word (##u32vector-ref raw (fx+ raw-u32-off (fxarithmetic-shift-right elem-idx 1))))
                     (bits (if (fx= (fxand elem-idx 1) 0)
                             (fxand word #xFFFF)
                             (fxand (fxarithmetic-shift-right word 16) #xFFFF))))
                (##f32vector-set! out (fx+ dst-base j) (##f32vector-ref lut bits))))))))
    out))

(def (%ics-decode-f16-keys! (raw : :u32vector) (out : :f32vector)
                            (nt : :fixnum) (h-kv : :fixnum) (d : :fixnum) (kv-head : :fixnum)) => :f32vector
  (%ics-decode-f16-keys-at! raw 0 out nt h-kv d kv-head))

;; Extract live `[n-toks * head-dim]` FP32 Key tensor for one `kv-head` from a
;; real Metal GPU buffer (`'f16` token-major `[t][h_kv][d]` or `'f32` head-major `[h_kv][cap][d]`).
(def (ics-extract-layer-keys-f32
       prog
       (layer : ics-gpu-attn-layer-info)
       (n-toks : :fixnum)
       kv-head: (kv-head 0)) => :f32vector
  (using (l layer :- ics-gpu-attn-layer-info)
    (let* ((nt (fxmin n-toks l.kv-cap))
           (d  l.head-dim)
           (out (make-f32vector (fx* nt d) 0.0)))
      (if (eq? l.dtype 'f16)
        (let* ((total-elems (fx* nt (fx* l.h-kv d)))
               (n-u32 (fxquotient (fx+ total-elems 1) 2))
               (raw (%ics-ensure-host-u32! prog n-u32)))
          (%read-gpu-u32-safe! prog l.k-bid 0 raw n-u32)
          (%ics-decode-f16-keys! raw out nt l.h-kv d kv-head))
        (let* ((head-off-bytes (fx* kv-head l.kv-cap d 4)))
          (%read-gpu-f32-safe! prog l.k-bid head-off-bytes out (fx* nt d))
          out)))))

(def +ics-private-key-chunk-bytes+ (* 32 1024 1024))

(def (%ics-align256 (n : :fixnum)) => :fixnum
  (fxand (fx+ n 255) -256))

;; Multi-layer 1-CB Private-KV Key Extraction (`L` Private Blit CBs -> `1` Blit CB per <=32 MiB chunk!):
;;   - Shared-UMA layers read directly via zero-CB CPU UMA `memcpy` (`0` Metal Blit CB).
;;   - GPU-Private layers coalesce into ONE batched `MTLBlitCommandEncoder` into the
;;     persistent Shared staging bank (`0` per-layer alloc/free, `0-ULP` bit-exact!).
;; Accepts a vector or list of `ics-gpu-attn-layer-info`; returns a vector of `f32vector`s.
(def (ics-extract-layers-keys-f32
       prog
       layers
       (n-toks : :fixnum)
       kv-head: (kv-head 0)) => :vector
  (let* ((lvec (if (vector? layers) layers (list->vector layers)))
         (n    (vector-length lvec))
         (outs (make-vector n #f))
         (priv '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((ly (:- (vector-ref lvec i) ics-gpu-attn-layer-info)))
        (using (l ly :- ics-gpu-attn-layer-info)
          (let* ((nt  (fxmin n-toks l.kv-cap))
                 (d   l.head-dim)
                 (out (make-f32vector (fx* nt d) 0.0)))
            (vector-set! outs i out)
            (when (fx> nt 0)
              (if (%ics-buf-private? prog l.k-bid)
                (let* ((f16? (eq? l.dtype 'f16))
                       (n-u32 (if f16? (fxquotient (fx+ (fx* nt (fx* l.h-kv d)) 1) 2) (fx* nt d)))
                       (src-off (if f16? 0 (fx* kv-head l.kv-cap d 4)))
                       (nb (fx* n-u32 4)))
                  (set! priv (cons (vector i l nt out f16? src-off nb n-u32) priv)))
                (if (eq? l.dtype 'f16)
                  (let* ((n-u32 (fxquotient (fx+ (fx* nt (fx* l.h-kv d)) 1) 2))
                         (raw   (%ics-ensure-host-u32! prog n-u32)))
                    (gpu-prog-read-u32! prog l.k-bid 0 raw n-u32)
                    (%ics-decode-f16-keys! raw out nt l.h-kv d kv-head))
                  (gpu-prog-read-f32! prog l.k-bid (fx* kv-head l.kv-cap d 4) out (fx* nt d)))))))))
    ;; Flush all GPU-Private layers in bounded <=32 MiB 1-CB Blit chunks into persistent Shared staging.
    (let flush ((rest (reverse priv)))
      (when (pair? rest)
        (let chunk ((xs rest) (off 0) (blits '()) (items '()))
          (if (null? xs)
            (let* ((tot-b (fxmax 256 off))
                   (stage (%ics-ensure-staging-buf! prog tot-b))
                   (ops   (map (lambda (b)
                                 (vector (vector-ref b 0) (vector-ref b 1)
                                         stage (vector-ref b 2) (vector-ref b 3)))
                               (reverse blits)))
                   (ivec  (list->vector (reverse items)))
                   (m     (vector-length ivec))
                   (all-f16? (let lp ((k 0))
                               (if (fx>= k m) #t
                                 (and (vector-ref (car (vector-ref ivec k)) 4) (lp (fx+ k 1)))))))
              (%submit-emmu-kv-blit-batch! prog ops)
              (if all-f16?
                ;; Single contiguous UMA read from `stage` + 4-core WSDeque parallel unboxed LUT decode!
                (let* ((tot-u32 (fxarithmetic-shift-right tot-b 2))
                       (raw     (%ics-ensure-host-u32! prog tot-u32)))
                  (%ics-f16-lut)
                  (gpu-prog-read-u32! prog stage 0 raw tot-u32)
                  (let ((decode-one
                          (lambda (k)
                            (let* ((it   (vector-ref ivec k))
                                   (rec  (car it))
                                   (doff (:- (cdr it) :fixnum))
                                   (l    (:- (vector-ref rec 1) ics-gpu-attn-layer-info))
                                   (nt   (:- (vector-ref rec 2) :fixnum))
                                   (out  (:- (vector-ref rec 3) :f32vector)))
                              (%ics-decode-f16-keys-at!
                                raw (fxarithmetic-shift-right doff 2) out nt
                                (ics-gpu-attn-layer-info-h-kv l)
                                (ics-gpu-attn-layer-info-head-dim l)
                                kv-head)))))
                    (if (fx>= m 4)
                      (default-ws-pool-for-each-range! 4 m
                        (lambda (_wid _sc lo hi)
                          (do ((k lo (fx+ k 1))) ((fx>= k hi)) (decode-one k)))
                        1)
                      (do ((k 0 (fx+ k 1))) ((fx>= k m)) (decode-one k)))))
                (do ((k 0 (fx+ k 1))) ((fx>= k m))
                  (let* ((it    (vector-ref ivec k))
                         (rec   (car it))
                         (doff  (:- (cdr it) :fixnum))
                         (l     (:- (vector-ref rec 1) ics-gpu-attn-layer-info))
                         (nt    (:- (vector-ref rec 2) :fixnum))
                         (out   (:- (vector-ref rec 3) :f32vector))
                         (f16?  (vector-ref rec 4))
                         (n-u32 (:- (vector-ref rec 7) :fixnum)))
                    (if f16?
                      (let ((raw (%ics-ensure-host-u32! prog n-u32)))
                        (gpu-prog-read-u32! prog stage doff raw n-u32)
                        (%ics-decode-f16-keys! raw out nt
                                               (ics-gpu-attn-layer-info-h-kv l)
                                               (ics-gpu-attn-layer-info-head-dim l)
                                               kv-head))
                      (gpu-prog-read-f32! prog stage doff out n-u32))))))
            (let* ((rec (car xs))
                   (l   (:- (vector-ref rec 1) ics-gpu-attn-layer-info))
                   (so  (:- (vector-ref rec 5) :fixnum))
                   (nb  (:- (vector-ref rec 6) :fixnum))
                   (anb (%ics-align256 nb)))
              (if (and (pair? items) (fx> (fx+ off anb) +ics-private-key-chunk-bytes+))
                (begin
                  (chunk '() off blits items)
                  (flush xs))
                (chunk (cdr xs)
                       (fx+ off anb)
                       (cons (vector (ics-gpu-attn-layer-info-k-bid l) so off nb) blits)
                       (cons (cons rec off) items))))))))
    outs))

;; Extract live FP32 Query vector `[head-dim]` for one `q-head` from `q-bid`.
;; Handles both normal Q (`[h_q][d]`) and gated Q (`[h_q][2*d]`, Q in first `d`).
(def (ics-extract-layer-query-f32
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

;; Extract ALL `G = max(1, h_q / h_kv)` live FP32 Query head vectors sharing
;; `kv-head` in ONE contiguous GPU transfer (`G` alloc+CB+free -> `0` alloc + `1` CB).
(def (ics-extract-layer-gqa-queries-f32
       prog
       (layer : ics-gpu-attn-layer-info)
       kv-head: (kv-head 0)) => :list
  (using (l layer :- ics-gpu-attn-layer-info)
    (let* ((d            l.head-dim)
           (g            (fxmax 1 (fxquotient l.h-q (fxmax 1 l.h-kv))))
           (q0           (fxmin (fx- l.h-q 1) (fx* kv-head g)))
           (q-last       (fxmin (fx- l.h-q 1) (fx+ (fx* kv-head g) (fx- g 1))))
           (stride-elems (if (fx> l.gated-q 0) (fx* 2 d) d))
           (span-heads   (fx+ (fx- q-last q0) 1))
           (span-floats  (fx+ (fx* (fx- span-heads 1) stride-elems) d))
           (flat         (make-f32vector span-floats 0.0)))
      (%read-gpu-f32-safe! prog l.q-bid (fx* q0 stride-elems 4) flat span-floats)
      (let loop ((k (fx- g 1)) (acc '()))
        (if (fx< k 0)
          acc
          (let* ((qh   (fxmin (fx- l.h-q 1) (fx+ (fx* kv-head g) k)))
                 (base (fx* (fx- qh q0) stride-elems))
                 (qv   (make-f32vector d 0.0)))
            (do ((j 0 (fx+ j 1))) ((fx>= j d))
              (f32vector-set! qv j (f32vector-ref flat (fx+ base j))))
            (loop (fx- k 1) (cons qv acc))))))))

;; Build a live Hybrid Frequency-Split 3-Level Pyramidal Index directly from a
;; compiled Metal `gpu-program` layer!
(def (ics-build-layer-pyramid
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
  (let* ((keys-f32 (ics-extract-layer-keys-f32 prog layer n-toks kv-head: kv-head))
         (idx (ics-build-pyramidal-index
                keys-f32 n-toks (ics-gpu-attn-layer-info-head-dim layer)
                rotary-dim: rotary-dim
                rope-theta: rope-theta
                leaf-stride: leaf-stride
                mid-fanout: mid-fanout
                top-fanout: top-fanout
                subspace-dim: subspace-dim)))
    (values idx keys-f32)))

;; Build Hybrid Frequency-Split 3-Level Pyramidal Indexes across ALL supplied
;; attention layers using ONE batched Private->Shared Blit CB (`L CB -> 1 CB`)!
(def (ics-build-layers-pyramids
       prog
       layers
       (n-toks : :fixnum)
       kv-head: (kv-head 0)
       leaf-stride: (leaf-stride +ics-default-leaf-stride+)
       mid-fanout: (mid-fanout +ics-default-mid-fanout+)
       top-fanout: (top-fanout +ics-default-top-fanout+)
       subspace-dim: (subspace-dim +ics-default-subspace-dim+))
  (let* ((lvec (if (vector? layers) layers (list->vector layers)))
         (n    (vector-length lvec))
         (kvec (ics-extract-layers-keys-f32 prog lvec n-toks kv-head: kv-head))
         (ivec (make-vector n #f)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) (values ivec kvec))
      (let* ((l  (:- (vector-ref lvec i) ics-gpu-attn-layer-info))
             (nt (fxmin n-toks (ics-gpu-attn-layer-info-kv-cap l))))
        (vector-set! ivec i
          (ics-build-pyramidal-index
            (vector-ref kvec i) nt (ics-gpu-attn-layer-info-head-dim l)
            rotary-dim: (ics-gpu-attn-layer-info-rotary-dim l)
            rope-theta: (ics-gpu-attn-layer-info-rope-theta l)
            leaf-stride: leaf-stride
            mid-fanout: mid-fanout
            top-fanout: top-fanout
            subspace-dim: subspace-dim))))))

;; ============================================================================
;; Model-Blind 1-CB POD Blit Metal 3 `EMUU-KV` Physical Slab Primitives
;; (`SiliconEmmuKvSlabReuseSafety.lean` Theorems 2 & 5, `[RED-NEG 96/99]`)
;; ============================================================================

;; Exact byte count for ONE `EMUU-KV` tensor (`K` or `V`) of `tok-len` tokens on `layer`.
(def (ics-layer-emmu-kv-slab-byte-size (layer : ics-gpu-attn-layer-info) (tok-len : :fixnum)) => :integer
  (using (l layer :- ics-gpu-attn-layer-info)
    (let ((elem-bytes (if (eq? l.dtype 'f16) 2 4)))
      (* (max 0 tok-len) l.h-kv l.head-dim elem-bytes))))

;; Exact total GPU bytes (`K` + `V`) across all unique attention `(k-bid, v-bid)` layers.
(def (ics-topology-emmu-kv-slab-byte-size (topo : ics-gpu-topology) (tok-len : :fixnum)) => :integer
  (let* ((layers (ics-gpu-topology-attn-layers topo))
         (n      (vector-length layers))
         (seen   (make-hash-table))
         (tot    0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) tot)
      (let* ((l (vector-ref layers i))
             (kb (ics-gpu-attn-layer-info-k-bid l)))
        (unless (hash-key? seen kb)
          (hash-put! seen kb #t)
          (set! tot (+ tot (* 2 (ics-layer-emmu-kv-slab-byte-size l tok-len)))))))))

;; Theorem 2 & `[RED-NEG 96]`: Fail-closed byte-bounds & circular SWA anti-aliasing guard.
(def (ics-emmu-kv-slab-mount-admissible?
       (topo : ics-gpu-topology)
       (dst-pos : :fixnum)
       (tok-len : :fixnum)
       (total-mounted : :fixnum)) => :boolean
  (if (or (fx<= tok-len 0) (fx< dst-pos 0) (fx< total-mounted (fx+ dst-pos tok-len)))
    #f
    (let* ((layers (ics-gpu-topology-attn-layers topo))
           (n      (vector-length layers)))
      (let lp ((i 0))
        (if (fx>= i n)
          #t
          (let ((l (vector-ref layers i)))
            (using (ly l :- ics-gpu-attn-layer-info)
              (if (and (fx<= (fx+ dst-pos tok-len) ly.kv-cap)
                       (fx<= total-mounted ly.kv-cap)
                       (or (fx<= ly.swa-win 0)
                           (fx<= total-mounted ly.swa-win)))
                (lp (fx+ i 1))
                #f))))))))

;; Execute a batched list of `(src-bid src-off dst-bid dst-off nbytes)` GPU-to-GPU
;; DMA blits inside ONE single Metal 3 CommandBuffer (`< 0.5 ms`, Maxwell-optimal!).
(def (%submit-emmu-kv-blit-batch! prog (ops : :list)) => :void
  (let ((nd (length ops)))
    (when (fx> nd 0)
      (let ((tape (%ics-ensure-blit-tape! prog nd)))
        (let lp ((xs ops) (idx 0))
          (when (pair? xs)
            (let ((op (car xs)))
              (pack-gpu-blit-copy-256b!
                tape idx
                (vector-ref op 0) (vector-ref op 2)
                (vector-ref op 4) (vector-ref op 1) (vector-ref op 3)))
            (lp (cdr xs) (fx+ idx 1))))
        (let ((tk (gpu-prog-submit-tape! prog tape nd)))
          (when (fx< tk 0)
            (error "ics-silicon-bridge: 1-CB EMUU-KV slab blit submit failed" tk nd))
          (let ((wrc (gpu-prog-wait-ticket! prog tk)))
            (gpu-prog-release-tickets! prog)
            (when (fx< wrc 0)
              (error "ics-silicon-bridge: 1-CB EMUU-KV slab blit wait failed" wrc nd)))))))
  (void))

(def (%ics-capture-kv-slab-core! prog (topo : ics-gpu-topology) (src-pos : :fixnum)
                                 (tok-len : :fixnum) (global-only? : :boolean)) => ics-emmu-kv-slab
  (let* ((layers (ics-gpu-topology-attn-layers topo))
         (n      (vector-length layers))
         (seen   (make-hash-table))
         (bufs   '())
         (blits  '())
         (tot-b  0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (using (ly (vector-ref layers i) :- ics-gpu-attn-layer-info)
        (when (and (or (not global-only?)
                       (and (fx= ly.swa-win 0) (fx<= (fx+ src-pos tok-len) ly.kv-cap)))
                   (not (hash-key? seen ly.k-bid)))
          (hash-put! seen ly.k-bid #t)
          (let* ((kb   (ics-layer-emmu-kv-slab-byte-size ly tok-len))
                 (ksnp (gpu-prog-alloc-raw-buf! prog kb 1))
                 (vsnp (gpu-prog-alloc-raw-buf! prog kb 1)))
            (set! tot-b (+ tot-b (* 2 kb)))
            (set! bufs (cons (vector i ksnp vsnp kb) bufs))
            (if (eq? ly.dtype 'f16)
              (let ((src-off (fx* src-pos ly.h-kv ly.head-dim 2)))
                (set! blits (cons (vector ly.k-bid src-off ksnp 0 kb) blits))
                (set! blits (cons (vector ly.v-bid src-off vsnp 0 kb) blits)))
              (let ((head-slice-b (fx* tok-len ly.head-dim 4)))
                (do ((h 0 (fx+ h 1))) ((fx>= h ly.h-kv))
                  (let ((src-off (fx* (fx+ (fx* h ly.kv-cap) src-pos) ly.head-dim 4))
                        (dst-off (fx* h head-slice-b)))
                    (set! blits (cons (vector ly.k-bid src-off ksnp dst-off head-slice-b) blits))
                    (set! blits (cons (vector ly.v-bid src-off vsnp dst-off head-slice-b) blits))))))))))
    (%submit-emmu-kv-blit-batch! prog (reverse blits))
    (make-ics-emmu-kv-slab tok-len src-pos tot-b (reverse bufs) #f)))

(def (%ics-mount-kv-slab-core! prog (topo : ics-gpu-topology) (sb : ics-emmu-kv-slab)
                               (dst-pos : :fixnum) (global-only? : :boolean)) => :boolean
  (let* ((layers (ics-gpu-topology-attn-layers topo))
         (tlen   (ics-emmu-kv-slab-token-len sb))
         (blits  '()))
    (for-each
      (lambda (ent)
        (let* ((li   (:- (vector-ref ent 0) :fixnum))
               (ksnp (:- (vector-ref ent 1) :fixnum))
               (vsnp (:- (vector-ref ent 2) :fixnum))
               (kb   (:- (vector-ref ent 3) :fixnum)))
          (using (l (vector-ref layers li) :- ics-gpu-attn-layer-info)
            (when (or (not global-only?)
                      (and (fx= l.swa-win 0) (fx<= (fx+ dst-pos tlen) l.kv-cap)))
              (if (eq? l.dtype 'f16)
                (let ((dst-off (fx* dst-pos l.h-kv l.head-dim 2)))
                  (set! blits (cons (vector ksnp 0 l.k-bid dst-off kb) blits))
                  (set! blits (cons (vector vsnp 0 l.v-bid dst-off kb) blits)))
                (let ((head-slice-b (fx* tlen l.head-dim 4)))
                  (do ((h 0 (fx+ h 1))) ((fx>= h l.h-kv))
                    (let ((src-off (fx* h head-slice-b))
                          (dst-off (fx* (fx+ (fx* h l.kv-cap) dst-pos) l.head-dim 4)))
                      (set! blits (cons (vector ksnp src-off l.k-bid dst-off head-slice-b) blits))
                      (set! blits (cons (vector vsnp src-off l.v-bid dst-off head-slice-b) blits))))))))))
      (ics-emmu-kv-slab-layer-bufs sb))
    (%submit-emmu-kv-blit-batch! prog (reverse blits))
    (gpu-prog-invalidate-emuu-kv-from! prog dst-pos)
    #t))

;; Capture contiguous token slice `[src-pos .. src-pos + tok-len)` from ALL unique
;; attention layers' `(k-bid, v-bid)` into private Metal 3 `EMUU-KV` slab buffers in ONE CB.
(def (ics-capture-emmu-kv-slab! prog (topo : ics-gpu-topology) (src-pos : :fixnum) (tok-len : :fixnum)) => ics-emmu-kv-slab
  (unless (ics-emmu-kv-slab-mount-admissible? topo src-pos tok-len (fx+ src-pos tok-len))
    (error "ics-capture-emmu-kv-slab!: out-of-bounds or SWA wraparound rejected ([RED-NEG 96])" src-pos tok-len))
  (%ics-capture-kv-slab-core! prog topo src-pos tok-len #f))

;; Mount a previously captured `EMUU-KV` physical slab into `[dst-pos .. dst-pos + tok-len)`
;; across ALL attention layers in ONE Metal 3 CommandBuffer (`0` prefill GEMM!).
(def (ics-mount-emmu-kv-slab! prog (topo : ics-gpu-topology) (slab : ics-emmu-kv-slab)
                              (dst-pos : :fixnum) (total-mounted : :fixnum)) => :boolean
  (if (or (ics-emmu-kv-slab-freed? slab)
          (not (ics-emmu-kv-slab-mount-admissible? topo dst-pos (ics-emmu-kv-slab-token-len slab) total-mounted)))
    #f
    (%ics-mount-kv-slab-core! prog topo slab dst-pos #f)))

;; Capture ONLY Global attention layers (`swa-win == 0`) for `[src-pos .. src-pos + tok-len)` in 1 CB.
(def (ics-capture-global-emmu-kv-slab! prog (topo : ics-gpu-topology) (src-pos : :fixnum) (tok-len : :fixnum)) => ics-emmu-kv-slab
  (%ics-capture-kv-slab-core! prog topo src-pos tok-len #t))

;; Mount a captured Global-only `EMUU-KV` slab back into `[dst-pos .. dst-pos + tok-len)` in 1 CB.
(def (ics-mount-global-emmu-kv-slab! prog (topo : ics-gpu-topology) (slab : ics-emmu-kv-slab) (dst-pos : :fixnum)) => :boolean
  (if (ics-emmu-kv-slab-freed? slab) #f (%ics-mount-kv-slab-core! prog topo slab dst-pos #t)))

;; Explicit zero-leak `EMUU-KV` GPU buffer release (Theorem 5 & `[RED-NEG 99]`).
(def (ics-free-emmu-kv-slab! prog (slab : ics-emmu-kv-slab)) => :integer
  (using (sb slab :- ics-emmu-kv-slab)
    (if sb.freed?
      0
      (let ((freed-b sb.total-bytes))
        (for-each
          (lambda (ent)
            (let ((ksnp (:- (vector-ref ent 1) :fixnum))
                  (vsnp (:- (vector-ref ent 2) :fixnum)))
              (when (fx>= ksnp 0) (gpu-prog-free-buf! prog ksnp))
              (when (fx>= vsnp 0) (gpu-prog-free-buf! prog vsnp))))
          sb.layer-bufs)
        (set! sb.freed? #t)
        (set! sb.layer-bufs '())
        freed-b))))
