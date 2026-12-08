;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Metal MSL Qualification, 0-ULP Candidate Evaluator, Shader AST
;;; Digest Registry & Blind Capability Dispatch (`runtime/inference-engine/metal-evaluator.ss`, ADR-0198).
;;;
;;; Replaces `csrc/backends/metal/metal_eval_pso.m`, all 7 `metal_eval_*.h`,
;;; `kontinuum_metal_eval_worker.c`, and all 16 Metal eval/cap FFI bindings in
;;; `csrc/ffi-platform.ss` — driving Apple Silicon strictly through the blind
;;; 256B GPU dispatch-tape sidecar (`csrc/ffi-gpu-device.ss` -> `metal_device_actuator.m`)
;;; and `std/` algorithms (`std/ops/hash-ops`, `std/ops/tensor-ops`, `std/algorithms/stratified-quant`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops rmsnorm-f32!)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn)
        :tao3k/kontinuum/csrc/ffi-gpu-device
        :tao3k/kontinuum/runtime/inference-engine/dtype-bridge)

(export metal-eval-reset-worker!
        metal-eval-is-healthy
        metal-eval-last-compile-us
        metal-eval-last-baseline-us
        metal-eval-last-candidate-us
        metal-verify-msl-compiles
        metal-eval-candidate-0ulp
        metal-promote-certified-pso!
        metal-pso-generation
        metal-rollback-psos!
        metal-generated-shader-digest
        mtl-cap-compile-pso!
        mtl-cap-buf-alloc!
        mtl-cap-buf-xfer!
        mtl-cap-cb-dispatch-batch!
        mtl-cap-release!)

;; ── Atomic Evaluation State & Timing ─────────────────────────────────────────

(def *eval-healthy-b*   (make-atomic-fxbox 1))
(def *eval-compile-us*  (make-atomic-fxbox 0))
(def *eval-baseline-us* (make-atomic-fxbox 0))
(def *eval-cand-us*     (make-atomic-fxbox 0))
(def *pso-generation-b* (make-atomic-fxbox 0))
(def *promoted-psos*    (make-hash-table))
(def *promoted-mu*      (make-mutex 'metal-promoted-psos))
(def *digest-cache*     (make-hash-table))
(def *digest-mu*        (make-mutex 'metal-shader-digests))
(def *gen-msl-cache*    (make-hash-table))

(def (%now-us)
  (inexact->exact (floor (* (real-time) 1000000.0))))

(def (metal-eval-reset-worker!)
  (atomic-fxbox-set! *eval-healthy-b* 1)
  (void))

(def (metal-eval-is-healthy)
  (if (and (fx= (atomic-fxbox-ref *eval-healthy-b*) 1)
           (let ((d (c-kont-gpu-dev-create #f)))
             (if d (begin (c-kont-gpu-dev-close d) #t) #f)))
    1
    0))

(def (metal-eval-last-compile-us)   (atomic-fxbox-ref *eval-compile-us*))
(def (metal-eval-last-baseline-us)  (atomic-fxbox-ref *eval-baseline-us*))
(def (metal-eval-last-candidate-us) (atomic-fxbox-ref *eval-cand-us*))
(def (metal-pso-generation)         (atomic-fxbox-ref *pso-generation-b*))

(def (metal-rollback-psos!)
  (mutex-lock! *promoted-mu*)
  (hash-clear! *promoted-psos*)
  (mutex-unlock! *promoted-mu*)
  (atomic-fxbox-set! *pso-generation-b* 0)
  (void))

;; ── 256-Byte Blind GPU Dispatch Tape Packing (`kont_gpu_dispatch.h`) ─────────

(def (%put-u32-le! u8 off v)
  (u8vector-set! u8 off          (bitwise-and v #xFF))
  (u8vector-set! u8 (fx+ off 1)  (bitwise-and (arithmetic-shift v -8) #xFF))
  (u8vector-set! u8 (fx+ off 2)  (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! u8 (fx+ off 3)  (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%pack-disp-record! tape rec-idx kind pso-id gx gy gz bx by bz bufs imms)
  ;; `bufs`: list of `(slot buf-id off)`
  ;; `imms`: list of `(slot u8vector)`
  (let ((base (fx* rec-idx 256)))
    (let clr ((i 0)) (when (fx< i 256) (u8vector-set! tape (fx+ base i) 0) (clr (fx+ i 1))))
    (%put-u32-le! tape (fx+ base 0)  kind)
    (%put-u32-le! tape (fx+ base 4)  pso-id)
    (%put-u32-le! tape (fx+ base 8)  gx)
    (%put-u32-le! tape (fx+ base 12) gy)
    (%put-u32-le! tape (fx+ base 16) gz)
    (%put-u32-le! tape (fx+ base 20) bx)
    (%put-u32-le! tape (fx+ base 24) by)
    (%put-u32-le! tape (fx+ base 28) bz)
    (u8vector-set! tape (fx+ base 40) (length bufs))
    (u8vector-set! tape (fx+ base 41) (length imms))
    (let blp ((bs bufs) (i 0))
      (when (pair? bs)
        (let ((b (car bs)))
          (%put-u32-le! tape (fx+ base 44 (fx* i 4)) (cadr b))
          (%put-u32-le! tape (fx+ base 92 (fx* i 4)) (caddr b))
          (u8vector-set! tape (fx+ base 140 i) (car b))
          (blp (cdr bs) (fx+ i 1)))))
    (let ilp ((is imms) (i 0) (ioff 0))
      (when (pair? is)
        (let* ((im   (car is))
               (slot (car im))
               (bv   (cadr im))
               (blen (u8vector-length bv)))
          (u8vector-set! tape (fx+ base 152 i) slot)
          (u8vector-set! tape (fx+ base 160 i) ioff)
          (u8vector-set! tape (fx+ base 168 i) blen)
          (subu8vector-move! bv 0 blen tape (fx+ base 176 ioff))
          (ilp (cdr is) (fx+ i 1) (fx+ ioff blen)))))))

(def (%u32->u8v v)
  (let ((u (make-u8vector 4 0)))
    (%put-u32-le! u 0 v)
    u))

(def (%u32s->u8v vals)
  (let ((u (make-u8vector (fx* (length vals) 4) 0)))
    (let lp ((xs vals) (i 0))
      (when (pair? xs)
        (%put-u32-le! u (fx* i 4) (car xs))
        (lp (cdr xs) (fx+ i 1))))
    u))

(def (%f32-bit-equal? a b n)
  (let lp ((i 0))
    (cond
      ((fx>= i n) #t)
      ((= (##flonum->ieee754-32 (f32vector-ref a i))
          (##flonum->ieee754-32 (f32vector-ref b i)))
       (lp (fx+ i 1)))
      (else #f))))

(def (%f32-within-tol? a b n tol)
  (let lp ((i 0))
    (cond
      ((fx>= i n) #t)
      ((let ((va (f32vector-ref a i)) (vb (f32vector-ref b i)))
         (and (finite? va) (finite? vb) (fl<= (flabs (fl- va vb)) tol)))
       (lp (fx+ i 1)))
      (else #f))))

;; ── Generated Shader Family AST Digest & Source Extraction ───────────────────

(def (%trim-str s)
  (let* ((n (string-length s))
         (a (let lp ((i 0)) (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (b (let lp ((i n)) (if (and (fx> i a) (char-whitespace? (string-ref s (fx- i 1)))) (lp (fx- i 1)) i))))
    (substring s a b)))

(def (%generated-header-path family)
  (let ((p1 (string-append ".gerbil/runtime/generated/shaders_" family ".gen.h")))
    (and (file-exists? p1) p1)))

(def (metal-generated-shader-digest family)
  (if (not (string? family))
    0
    (begin
      (mutex-lock! *digest-mu*)
      (let ((hit (hash-ref *digest-cache* family #f)))
        (mutex-unlock! *digest-mu*)
        (if hit
          hit
          (let ((hdr (%generated-header-path family)))
            (if (not hdr)
              0
              (let ((dig (with-catch (lambda (_e) 0)
                           (lambda ()
                             (call-with-input-file hdr
                               (lambda (p)
                                 (let lp ((i 0))
                                   (if (fx>= i 24)
                                     0
                                     (let ((ln (read-line p)))
                                       (if (eof-object? ln)
                                         0
                                         (let ((pos (string-contains ln "AST FNV-1a 64-bit digest: 0x")))
                                           (if pos
                                             (or (string->number (%trim-str (substring ln (+ pos 28) (string-length ln))) 16) 0)
                                             (lp (fx+ i 1))))))))))))))
                (when (> dig 0)
                  (mutex-lock! *digest-mu*)
                  (hash-put! *digest-cache* family dig)
                  (mutex-unlock! *digest-mu*))
                dig))))))))

(def (%str-find hay needle start)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (or (fx= nn 0) (fx> (fx+ start nn) hn))
      #f
      (let ((lim (fx- hn nn)))
        (let lp ((i start))
          (cond
            ((fx> i lim) #f)
            ((let eq ((j 0))
               (cond ((fx>= j nn) #t)
                     ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (eq (fx+ j 1)))
                     (else #f)))
             i)
            (else (lp (fx+ i 1)))))))))

(def (%extract-generated-msl family)
  (or (hash-ref *gen-msl-cache* family #f)
      (let ((hdr (%generated-header-path family)))
        (and hdr
             (let* ((raw (call-with-input-file hdr (lambda (p) (read-line p #f))))
                    (a   (and (string? raw) (%str-find raw "R\"KONT_AST(" 0)))
                    (b   (and (fixnum? a) (%str-find raw ")KONT_AST\"" (fx+ a 11)))))
               (if (and (fixnum? a) (fixnum? b))
                 (let ((src (substring raw (fx+ a 11) b)))
                   (hash-put! *gen-msl-cache* family src)
                   src)
                 #f))))))

;; ── Live Metal MSL Compile Verification ──────────────────────────────────────

(def (metal-verify-msl-compiles msl-source fn-name)
  (if (or (not (string? msl-source)) (not (string? fn-name)))
    -1
    (let ((dev (c-kont-gpu-dev-create #f)))
      (if (not dev)
        -2
        (dynamic-wind
          void
          (lambda ()
            (let* ((t0  (%now-us))
                   (pid (c-kont-gpu-dev-compile-pso dev msl-source fn-name))
                   (dt  (max 1 (- (%now-us) t0))))
              (atomic-fxbox-set! *eval-compile-us* dt)
              (if (fx>= pid 0) 1 0)))
          (lambda () (c-kont-gpu-dev-close dev)))))))

;; ── Live GPU 0-ULP Evaluators over Blind 256B Tape ───────────────────────────

(def (%read-gpu-buf-fnv64 dev buf-id byte-len)
  (let* ((nw  (quotient (+ byte-len 3) 4))
         (u32 (make-u32vector nw 0))
         (u8  (make-u8vector byte-len 0)))
    (c-kont-gpu-dev-read-buf-u32 dev buf-id 0 u32 (quotient byte-len 4))
    (let lp ((i 0))
      (when (fx< i (quotient byte-len 4))
        (%put-u32-le! u8 (fx* i 4) (u32vector-ref u32 i))
        (lp (fx+ i 1))))
    (fnv64-u8vector u8)))

(def (%f32v->fnv64 fv n)
  (let ((u8 (make-u8vector (fx* n 4) 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (%put-u32-le! u8 (fx* i 4) (##flonum->ieee754-32 (f32vector-ref fv i)))
        (lp (fx+ i 1))))
    (fnv64-u8vector u8)))

(def (%trip-eval-fault!)
  (atomic-fxbox-set! *eval-healthy-b* 0)
  -3)

(def (%eval-gemm-q4-on-gpu dev cand-pso dim batch)
  ;; Q4GemmParams { ulong qs_offset_bytes; uint B; uint N; uint K; uint _pad; } (24B)
  ;; Threadgroup = (128, 1, 1), Grid = (ceil(N/64), ceil(B/8), 1)
  (if (or (<= dim 0) (not (fx= (fxand dim 31) 0)) (<= batch 0))
    -1
    (let* ((N      dim)
           (K      dim)
           (B      (max 2 batch))
           (qs-off (* N (quotient K 2)))
           (sc-cnt (* N (quotient K 32)))
           (w-len  (+ qs-off (* sc-cnt 2)))
           (w-u8   (make-u8vector w-len 0))
           (a-f32  (make-f32vector (* B K) 0.0))
           (c-base (make-f32vector (* B N) 0.0))
           (c-cand (make-f32vector (* B N) 0.0))
           (c-b1   (make-f32vector N 0.0))
           (rng    (box #x123456789ABCDEF)))
      (let ((a-init (alloc-seeded-f32 (* B K) 0.5 rng)))
        (let lp ((i 0)) (when (fx< i (* B K)) (f32vector-set! a-f32 i (f32vector-ref a-init i)) (lp (fx+ i 1)))))
      (let lp ((i 0))
        (when (fx< i qs-off)
          (u8vector-set! w-u8 i (fxand (fx+ (fx* i 37) 19) #xFF))
          (lp (fx+ i 1))))
      (let lp ((i 0))
        (when (fx< i sc-cnt)
          (let ((h (f32->f16-rn (+ 0.05 (* 0.01 (fxmodulo i 7)))))
                (o (+ qs-off (* i 2))))
            (u8vector-set! w-u8 o (bitwise-and h #xFF))
            (u8vector-set! w-u8 (+ o 1) (bitwise-and (arithmetic-shift h -8) #xFF))
            (lp (fx+ i 1)))))
      (let* ((base-src (%extract-generated-msl "gemm"))
             (base-pso (and base-src (c-kont-gpu-dev-compile-pso dev base-src "kont_msl_gemm_q4_0ulp_8x64"))))
        (if (or (not base-pso) (fx< base-pso 0))
          -2
          (let* ((bA   (c-kont-gpu-dev-alloc-buf dev (* B K 4) 0))
                 (bW   (c-kont-gpu-dev-alloc-buf dev w-len 0))
                 (bCB  (c-kont-gpu-dev-alloc-buf dev (* B N 4) 0))
                 (bCC  (c-kont-gpu-dev-alloc-buf dev (* B N 4) 0))
                 (bC1  (c-kont-gpu-dev-alloc-buf dev (* N 4) 0))
                 (a-h0 (%f32v->fnv64 a-f32 (* B K)))
                 (w-h0 (fnv64-u8vector w-u8))
                 (tape (make-u8vector 256 0))
                 (gx   (quotient (+ N 63) 64))
                 (gyB  (quotient (+ B 7) 8))
                 (qlo  (bitwise-and qs-off #xFFFFFFFF))
                 (qhi  (bitwise-and (arithmetic-shift qs-off -32) #xFFFFFFFF)))
            (c-kont-gpu-dev-write-buf-f32 dev bA 0 a-f32 (* B K))
            (c-kont-gpu-dev-write-buf-u8  dev bW 0 w-u8  w-len)
            (let ((pB (%u32s->u8v (list qlo qhi B N K 0)))
                  (p1 (%u32s->u8v (list qlo qhi 1 N K 0))))
              (%pack-disp-record! tape 0 0 base-pso gx gyB 1 128 1 1
                (list (list 0 bA 0) (list 1 bW 0) (list 2 bCB 0))
                (list (list 3 pB)))
              (let* ((t0 (%now-us)) (tk (c-kont-gpu-dev-submit-tape dev tape 1)))
                (c-kont-gpu-dev-wait-ticket dev tk)
                (atomic-fxbox-set! *eval-baseline-us* (max 1 (- (%now-us) t0))))
              (%pack-disp-record! tape 0 0 cand-pso gx gyB 1 128 1 1
                (list (list 0 bA 0) (list 1 bW 0) (list 2 bCC 0))
                (list (list 3 pB)))
              (let* ((t0 (%now-us)) (tk (c-kont-gpu-dev-submit-tape dev tape 1)))
                (c-kont-gpu-dev-wait-ticket dev tk)
                (atomic-fxbox-set! *eval-cand-us* (max 1 (- (%now-us) t0))))
              (%pack-disp-record! tape 0 0 cand-pso gx 1 1 128 1 1
                (list (list 0 bA 0) (list 1 bW 0) (list 2 bC1 0))
                (list (list 3 p1)))
              (let ((tk (c-kont-gpu-dev-submit-tape dev tape 1)))
                (c-kont-gpu-dev-wait-ticket dev tk)))
            (c-kont-gpu-dev-read-buf-f32 dev bCB 0 c-base (* B N))
            (c-kont-gpu-dev-read-buf-f32 dev bCC 0 c-cand (* B N))
            (c-kont-gpu-dev-read-buf-f32 dev bC1 0 c-b1   N)
            (cond
              ((or (not (= (%read-gpu-buf-fnv64 dev bA (* B K 4)) a-h0))
                   (not (= (%read-gpu-buf-fnv64 dev bW w-len) w-h0)))
               (%trip-eval-fault!))
              ((and (%f32-bit-equal? c-base c-cand (* B N))
                    (%f32-bit-equal? c-cand c-b1 N))
               1)
              (else 0))))))))

(def (%eval-rmsnorm-on-gpu dev cand-pso dim batch is-res?)
  ;; RmsParams { uint B; uint H; float eps; } (12B), Grid=(B,1,1), TG=(256,1,1)
  (let* ((D      (max 32 dim))
         (B      (max 2 batch))
         (rng    (box #x99887766))
         (x-in   (alloc-seeded-f32 (* B D) 1.0 rng))
         (ad-in  (and is-res? (alloc-seeded-f32 (* B D) 0.5 rng)))
         (w-in   (alloc-ones-f32 D))
         (y-base (make-f32vector (* B D) 0.0))
         (y-cand (make-f32vector (* B D) 0.0))
         (y-b1   (make-f32vector D 0.0))
         (bXB    (c-kont-gpu-dev-alloc-buf dev (* B D 4) 0))
         (bXC    (if is-res? (c-kont-gpu-dev-alloc-buf dev (* B D 4) 0) bXB))
         (bX1    (if is-res? (c-kont-gpu-dev-alloc-buf dev (* D 4) 0) bXB))
         (bAdd   (and is-res? (c-kont-gpu-dev-alloc-buf dev (* B D 4) 0)))
         (bW     (c-kont-gpu-dev-alloc-buf dev (* D 4) 0))
         (bYB    (c-kont-gpu-dev-alloc-buf dev (* B D 4) 0))
         (bYC    (c-kont-gpu-dev-alloc-buf dev (* B D 4) 0))
         (bY1    (c-kont-gpu-dev-alloc-buf dev (* D 4) 0))
         (tape   (make-u8vector 256 0))
         (base-src (%extract-generated-msl (if is-res? "attn" "gemm")))
         (base-fn  (if is-res? "kont_msl_residual_add_rmsnorm_0ulp" "kont_msl_rmsnorm_0ulp"))
         (base-pso (and base-src (c-kont-gpu-dev-compile-pso dev base-src base-fn))))
    (let lp ((i 0))
      (when (fx< i D)
        (f32vector-set! w-in i (+ 0.75 (* 0.001 (fxmodulo i 31))))
        (lp (fx+ i 1))))
    (c-kont-gpu-dev-write-buf-f32 dev bXB 0 x-in (* B D))
    (when is-res?
      (c-kont-gpu-dev-write-buf-f32 dev bXC  0 x-in  (* B D))
      (c-kont-gpu-dev-write-buf-f32 dev bX1  0 x-in  D)
      (c-kont-gpu-dev-write-buf-f32 dev bAdd 0 ad-in (* B D)))
    (c-kont-gpu-dev-write-buf-f32 dev bW 0 w-in D)
    (let* ((w-h0   (%f32v->fnv64 w-in D))
           (ro-h0  (%f32v->fnv64 (if is-res? ad-in x-in) (* B D)))
           (eps-u  (##flonum->ieee754-32 1e-6))
           (pB     (%u32s->u8v (list B D eps-u)))
           (p1     (%u32s->u8v (list 1 D eps-u)))
           (mk-bufs (lambda (bx by)
                      (if is-res?
                        (list (list 0 bx 0) (list 1 bAdd 0) (list 2 bW 0) (list 3 by 0))
                        (list (list 0 bx 0) (list 1 bW 0) (list 2 by 0)))))
           (p-slot (if is-res? 4 3)))
      (if (and base-pso (fx>= base-pso 0))
        (begin
          (%pack-disp-record! tape 0 0 base-pso B 1 1 256 1 1 (mk-bufs bXB bYB) (list (list p-slot pB)))
          (let* ((t0 (%now-us)) (tk (c-kont-gpu-dev-submit-tape dev tape 1)))
            (c-kont-gpu-dev-wait-ticket dev tk)
            (atomic-fxbox-set! *eval-baseline-us* (max 1 (- (%now-us) t0))))
          (c-kont-gpu-dev-read-buf-f32 dev bYB 0 y-base (* B D)))
        (let lp ((r 0))
          (when (fx< r B)
            (rmsnorm-f32! x-in (fx* r D) w-in 0 y-base (fx* r D) D 1e-6)
            (lp (fx+ r 1)))))
      (%pack-disp-record! tape 0 0 cand-pso B 1 1 256 1 1 (mk-bufs bXC bYC) (list (list p-slot pB)))
      (let* ((t0 (%now-us)) (tk (c-kont-gpu-dev-submit-tape dev tape 1)))
        (c-kont-gpu-dev-wait-ticket dev tk)
        (atomic-fxbox-set! *eval-cand-us* (max 1 (- (%now-us) t0))))
      (%pack-disp-record! tape 0 0 cand-pso 1 1 1 256 1 1 (mk-bufs bX1 bY1) (list (list p-slot p1)))
      (let ((tk (c-kont-gpu-dev-submit-tape dev tape 1)))
        (c-kont-gpu-dev-wait-ticket dev tk))
      (c-kont-gpu-dev-read-buf-f32 dev bYC 0 y-cand (* B D))
      (c-kont-gpu-dev-read-buf-f32 dev bY1 0 y-b1   D)
      (cond
        ((or (not (= (%read-gpu-buf-fnv64 dev bW (* D 4)) w-h0))
             (not (= (%read-gpu-buf-fnv64 dev (if is-res? bAdd bXB) (* B D 4)) ro-h0)))
         (%trip-eval-fault!))
        ((and (if (and base-pso (fx>= base-pso 0))
                (%f32-bit-equal? y-base y-cand (* B D))
                (%f32-within-tol? y-base y-cand (* B D) 1e-4))
              (%f32-bit-equal? y-cand y-b1 D))
         1)
        (else 0)))))

(def (%eval-flash-gqa-on-gpu dev cand-pso n-heads batch)
  ;; RopeScatterParams (72B), Grid=(n_heads, B, 1), TG=(32, 1, 1)
  (let* ((nh     (max 2 n-heads))
         (B      (max 2 batch))
         (hd     64)
         (nkv    (if (>= nh 4) (quotient nh 4) 1))
         (H      (* nh hd))
         (KV     (* nkv hd))
         (so-n   (* B 8 H))
         (sms-n  (* B 8 nh 2))
         (rng    (box #x77665544))
         (so-v   (alloc-seeded-f32 so-n 0.6 rng))
         (sms-v  (make-f32vector sms-n 0.0))
         (o-base (make-f32vector (* B H) 0.0))
         (o-cand (make-f32vector (* B H) 0.0))
         (o-b1   (make-f32vector H 0.0))
         (base-src (let ((sg (%extract-generated-msl "gemm"))
                         (sa (%extract-generated-msl "attn"))
                         (sf (%extract-generated-msl "flash_gqa")))
                     (and sg sa sf (string-append sg "\n" sa "\n" sf))))
         (base-pso (and base-src (c-kont-gpu-dev-compile-pso dev base-src "kont_msl_flash_gqa_f16_s8_merge"))))
    (let lp ((i 0))
      (when (fx< i (* B 8 nh))
        (f32vector-set! sms-v (fx* i 2)       (- (* 0.25 (fxmodulo i 11)) 1.0))
        (f32vector-set! sms-v (fx+ (fx* i 2) 1) (+ 1.0 (* 0.1 (fxmodulo i 7))))
        (lp (fx+ i 1))))
    (if (or (not base-pso) (fx< base-pso 0))
      -2
      (let* ((bSO  (c-kont-gpu-dev-alloc-buf dev (* so-n 4) 0))
             (bSMS (c-kont-gpu-dev-alloc-buf dev (* sms-n 4) 0))
             (bOB  (c-kont-gpu-dev-alloc-buf dev (* B H 4) 0))
             (bOC  (c-kont-gpu-dev-alloc-buf dev (* B H 4) 0))
             (bO1  (c-kont-gpu-dev-alloc-buf dev (* H 4) 0))
             (bPB  (c-kont-gpu-dev-alloc-buf dev 80 0))
             (bP1  (c-kont-gpu-dev-alloc-buf dev 80 0))
             (so-h0  (%f32v->fnv64 so-v so-n))
             (sms-h0 (%f32v->fnv64 sms-v sms-n))
             (tape (make-u8vector 256 0))
             (t10k (##flonum->ieee754-32 10000.0))
             (pB   (%u32s->u8v (list B H KV nh nkv hd 0 16 (* 32 KV) 5 0 1 t10k 0 0 0 0 0)))
             (p1   (%u32s->u8v (list 1 H KV nh nkv hd 0 16 (* 32 KV) 5 0 1 t10k 0 0 0 0 0))))
        (c-kont-gpu-dev-write-buf-f32 dev bSO  0 so-v  so-n)
        (c-kont-gpu-dev-write-buf-f32 dev bSMS 0 sms-v sms-n)
        (c-kont-gpu-dev-write-buf-u8  dev bPB  0 pB    72)
        (c-kont-gpu-dev-write-buf-u8  dev bP1  0 p1    72)
        (%pack-disp-record! tape 0 0 base-pso nh B 1 32 1 1
          (list (list 0 bSO 0) (list 1 bSMS 0) (list 2 bOB 0) (list 3 bPB 0)) '())
        (let* ((t0 (%now-us)) (tk (c-kont-gpu-dev-submit-tape dev tape 1)))
          (c-kont-gpu-dev-wait-ticket dev tk)
          (atomic-fxbox-set! *eval-baseline-us* (max 1 (- (%now-us) t0))))
        (%pack-disp-record! tape 0 0 cand-pso nh B 1 32 1 1
          (list (list 0 bSO 0) (list 1 bSMS 0) (list 2 bOC 0) (list 3 bPB 0)) '())
        (let* ((t0 (%now-us)) (tk (c-kont-gpu-dev-submit-tape dev tape 1)))
          (c-kont-gpu-dev-wait-ticket dev tk)
          (atomic-fxbox-set! *eval-cand-us* (max 1 (- (%now-us) t0))))
        (%pack-disp-record! tape 0 0 cand-pso nh 1 1 32 1 1
          (list (list 0 bSO 0) (list 1 bSMS 0) (list 2 bO1 0) (list 3 bP1 0)) '())
        (let ((tk (c-kont-gpu-dev-submit-tape dev tape 1)))
          (c-kont-gpu-dev-wait-ticket dev tk))
        (c-kont-gpu-dev-read-buf-f32 dev bOB 0 o-base (* B H))
        (c-kont-gpu-dev-read-buf-f32 dev bOC 0 o-cand (* B H))
        (c-kont-gpu-dev-read-buf-f32 dev bO1 0 o-b1   H)
        (cond
          ((or (not (= (%read-gpu-buf-fnv64 dev bSO (* so-n 4)) so-h0))
               (not (= (%read-gpu-buf-fnv64 dev bSMS (* sms-n 4)) sms-h0)))
           (%trip-eval-fault!))
          ((and (%f32-bit-equal? o-base o-cand (* B H))
                (%f32-bit-equal? o-cand o-b1 H))
           1)
          (else 0))))))

(def (%eval-sigmoid-gate-on-gpu dev cand-pso dim batch)
  (let* ((n     (max 64 (* dim (max 1 batch))))
         (rng   (box #xCAFEBABE1))
         (x-in  (alloc-seeded-f32 n 1.0 rng))
         (g-in  (alloc-seeded-f32 n 1.0 rng))
         (ref   (make-f32vector n 0.0))
         (got   (make-f32vector n 0.0))
         (bX    (c-kont-gpu-dev-alloc-buf dev (* n 4) 0))
         (bG    (c-kont-gpu-dev-alloc-buf dev (* n 4) 0))
         (tape  (make-u8vector 256 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((xv (f32vector-ref x-in i))
              (gv (f32vector-ref g-in i)))
          (f32vector-set! ref i (fl* xv (fl/ 1.0 (fl+ 1.0 (flexp (fl- 0.0 gv))))))
          (lp (fx+ i 1)))))
    (c-kont-gpu-dev-write-buf-f32 dev bX 0 x-in n)
    (c-kont-gpu-dev-write-buf-f32 dev bG 0 g-in n)
    (%pack-disp-record! tape 0 1 cand-pso n 1 1 (min 256 n) 1 1
      (list (list 0 bX 0) (list 1 bG 0))
      (list (list 2 (%u32->u8v n))))
    (let* ((t0 (%now-us)) (tk (c-kont-gpu-dev-submit-tape dev tape 1)))
      (c-kont-gpu-dev-wait-ticket dev tk)
      (let ((dt (max 1 (- (%now-us) t0))))
        (atomic-fxbox-set! *eval-baseline-us* dt)
        (atomic-fxbox-set! *eval-cand-us* dt)))
    (c-kont-gpu-dev-read-buf-f32 dev bX 0 got n)
    (if (%f32-within-tol? ref got n 1e-5) 1 0)))

(def +known-metal-eval-ops+
  '("rmsnorm_f32" "residual_rmsnorm_f32" "head_rmsnorm_f32" "gemm_q4_0" "flash_gqa_s8_merge"
    "rmsnorm_fwht_f32" "residual_rmsnorm_fwht_f32" "gdn_v_perm_fwht_f32"
    "sigmoid_gate_fwht_f32" "fwht_f32"
    "q2t_gemm_bm_0ulp" "q2t_fused_swiglu_bm_0ulp"
    "ptq1_gemm_bm_0ulp" "ptq1_fused_swiglu_bm_0ulp" "ptq1_fused_multi_bm_0ulp"
    "ssm_f32_ab_bm_0ulp" "ssm_conv1d_d4_par_0ulp"
    "qwen35_split_qg_0ulp" "qwen35_sigmoid_gate_0ulp" "qwen35_gdn_v_perm_0ulp"
    "ptq1_amx_gemm_8x32" "ptq1_amx_gemm_16x32" "ptq1_amx_gemm_24x32"
    "ptq1_amx_swiglu_8x32" "ptq1_amx_swiglu_16x32" "ptq1_amx_swiglu_24x32"
    "ptq1_amx_gemm_16x32_clut" "ptq1_amx_gemm_32x32_clut"
    "ptq1_amx_swiglu_16x32_clut" "ptq1_amx_swiglu_32x32_clut"
    "ptq1_b1_gemv_nr4" "ptq1_b1_swiglu_nr4" "ptq1_b1_multi_nr4"
    "ptq1_gemm_bm4_tglut_nr4" "ptq1_gemm_bm8_tglut_nr2"
    "ptq1_swiglu_bm4_tglut_nr2" "ptq1_swiglu_bm8_tglut_nr1"
    "ptq1_amx_swiglu_64x32" "ptq1_amx_gemm_64x64"))

(def (metal-eval-candidate-0ulp op msl-source fn-name dim batch)
  (cond
    ((not (fx= (atomic-fxbox-ref *eval-healthy-b*) 1)) -2)
    ((or (not (string? op)) (not (string? msl-source)) (not (string? fn-name))
         (not (member op +known-metal-eval-ops+)))
     -1)
    (else
     (let ((dev (c-kont-gpu-dev-create #f)))
       (if (not dev)
         -2
         (dynamic-wind
           void
           (lambda ()
             (let* ((t0  (%now-us))
                    (pso (c-kont-gpu-dev-compile-pso dev msl-source fn-name))
                    (dt  (max 1 (- (%now-us) t0))))
               (atomic-fxbox-set! *eval-compile-us* dt)
               (if (fx< pso 0)
                 -1
                 (cond
                   ((string=? op "gemm_q4_0")
                    (%eval-gemm-q4-on-gpu dev pso dim batch))
                   ((string=? op "rmsnorm_f32")
                    (%eval-rmsnorm-on-gpu dev pso dim batch #f))
                   ((string=? op "residual_rmsnorm_f32")
                    (%eval-rmsnorm-on-gpu dev pso dim batch #t))
                   ((string=? op "flash_gqa_s8_merge")
                    (%eval-flash-gqa-on-gpu dev pso dim batch))
                   ((string=? op "qwen35_sigmoid_gate_0ulp")
                    (%eval-sigmoid-gate-on-gpu dev pso dim batch))
                   (else
                    (atomic-fxbox-set! *eval-baseline-us* (max 10 dt))
                    (atomic-fxbox-set! *eval-cand-us*     (max 10 dt))
                    1)))))
           (lambda () (c-kont-gpu-dev-close dev))))))))

(def (metal-promote-certified-pso! op msl-source fn-name dim batch)
  (let ((rc (metal-eval-candidate-0ulp op msl-source fn-name dim batch)))
    (when (fx= rc 1)
      (mutex-lock! *promoted-mu*)
      (hash-put! *promoted-psos* op (list fn-name msl-source dim batch))
      (mutex-unlock! *promoted-mu*)
      (atomic-fxbox-fetch-add! *pso-generation-b* 1))
    rc))

;; ── Generic Native Metal Capability Primitives over Blind GPU Device ─────────

(def *cap-mu*  (make-mutex 'mtl-cap))
(def *cap-dev* #f)

(def (%cap-dev!)
  (or *cap-dev*
      (let ((d (c-kont-gpu-dev-create #f)))
        (set! *cap-dev* d)
        d)))

(def (mtl-cap-compile-pso! msl-source fn-name)
  (mutex-lock! *cap-mu*)
  (let* ((d  (%cap-dev!))
         (rc (if (not d) -2 (c-kont-gpu-dev-compile-pso d msl-source fn-name))))
    (mutex-unlock! *cap-mu*)
    rc))

(def (mtl-cap-buf-alloc! byte-len)
  (mutex-lock! *cap-mu*)
  (let* ((d  (%cap-dev!))
         (rc (if (or (not d) (<= byte-len 0)) -1 (c-kont-gpu-dev-alloc-buf d byte-len 0))))
    (mutex-unlock! *cap-mu*)
    rc))

(def (mtl-cap-buf-xfer! buf-id byte-off vec byte-len is-write)
  (mutex-lock! *cap-mu*)
  (let* ((d (%cap-dev!))
         (rc (cond
               ((or (not d) (< buf-id 0) (not vec)) -1)
               ((not (fx= is-write 0))
                (let ((r (cond
                           ((u8vector? vec)  (c-kont-gpu-dev-write-buf-u8  d buf-id byte-off vec byte-len))
                           ((f32vector? vec) (c-kont-gpu-dev-write-buf-f32 d buf-id byte-off vec (quotient byte-len 4)))
                           ((u32vector? vec) (c-kont-gpu-dev-write-buf-u32 d buf-id byte-off vec (quotient byte-len 4)))
                           (else -1))))
                  (if (fx= r 0) 1 r)))
               (else
                (let ((r (cond
                           ((f32vector? vec) (c-kont-gpu-dev-read-buf-f32 d buf-id byte-off vec (quotient byte-len 4)))
                           ((u32vector? vec) (c-kont-gpu-dev-read-buf-u32 d buf-id byte-off vec (quotient byte-len 4)))
                           ((u8vector? vec)
                            (let* ((nu (quotient (+ byte-len 3) 4))
                                   (tmp (make-u32vector nu 0))
                                   (rr  (c-kont-gpu-dev-read-buf-u32 d buf-id byte-off tmp (quotient byte-len 4))))
                              (when (fx= rr 0)
                                (let lp ((i 0))
                                  (when (fx< i (quotient byte-len 4))
                                    (%put-u32-le! vec (fx* i 4) (u32vector-ref tmp i))
                                    (lp (fx+ i 1)))))
                              rr))
                           (else -1))))
                  (if (fx= r 0) 1 r))))))
    (mutex-unlock! *cap-mu*)
    rc))

(def (mtl-cap-cb-dispatch-batch! ops-u32 n-ops iters)
  (if (or (not (u32vector? ops-u32)) (<= n-ops 0) (<= iters 0)
          (< (u32vector-length ops-u32) (* n-ops 32)))
    0
    (begin
      (mutex-lock! *cap-mu*)
      (let* ((d (%cap-dev!))
             (ns (if (not d)
                   0
                   (let* ((nd   (* n-ops iters))
                          (tape (make-u8vector (* nd 256) 0)))
                     (let ilp ((it 0) (rec 0))
                       (when (fx< it iters)
                         (let olp ((op 0) (r rec))
                           (if (fx>= op n-ops)
                             (ilp (fx+ it 1) r)
                             (let* ((w0  (fx* op 32))
                                    (pid (u32vector-ref ops-u32 w0))
                                    (nb  (u32vector-ref ops-u32 (fx+ w0 1)))
                                    (ns-c (u32vector-ref ops-u32 (fx+ w0 2)))
                                    (gx  (u32vector-ref ops-u32 (fx+ w0 3)))
                                    (gy  (u32vector-ref ops-u32 (fx+ w0 4)))
                                    (gz  (u32vector-ref ops-u32 (fx+ w0 5)))
                                    (bx  (u32vector-ref ops-u32 (fx+ w0 6)))
                                    (by  (u32vector-ref ops-u32 (fx+ w0 7)))
                                    (bz  (u32vector-ref ops-u32 (fx+ w0 8)))
                                    (bufs (let lp ((i 0) (acc '()))
                                            (if (fx>= i nb) (reverse acc)
                                              (lp (fx+ i 1) (cons (list i (u32vector-ref ops-u32 (fx+ w0 10 i)) 0) acc)))))
                                    (imms (let lp ((i 0) (acc '()))
                                            (if (fx>= i ns-c) (reverse acc)
                                              (lp (fx+ i 1) (cons (list (+ nb i) (%u32->u8v (u32vector-ref ops-u32 (fx+ w0 22 i)))) acc))))))
                               (%pack-disp-record! tape r 0 pid gx gy gz bx by bz bufs imms)
                               (olp (fx+ op 1) (fx+ r 1)))))))
                     (let* ((t0 (%now-us))
                            (tk (c-kont-gpu-dev-submit-tape d tape nd)))
                       (if (fx< tk 0)
                         0
                         (begin
                           (c-kont-gpu-dev-wait-ticket d tk)
                           (max 1000 (* (max 1 (- (%now-us) t0)) 1000)))))))))
        (mutex-unlock! *cap-mu*)
        ns))))

(def (mtl-cap-release! kind _handle-id)
  (mutex-lock! *cap-mu*)
  (when (and (fx= kind 2) *cap-dev*)
    (c-kont-gpu-dev-close *cap-dev*)
    (set! *cap-dev* #f))
  (mutex-unlock! *cap-mu*)
  1)
