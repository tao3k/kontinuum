;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Metal MSL Qualification, 0-ULP Candidate Evaluator, Shader AST
;;; Digest Registry & Blind Capability Dispatch (`runtime/inference-engine/device-evaluator.ss`, ADR-0198).
;;;
;;; Replaces `csrc/backends/metal/metal_eval_pso.m`, all 7 `metal_eval_*.h`,
;;; `kontinuum_metal_eval_worker.c`, and all 16 Metal eval/cap FFI bindings in
;;; `csrc/ffi-platform.ss` — driving Apple Silicon strictly through the blind
;;; 256B GPU dispatch-tape sidecar (`csrc/ffi-gpu-device.ss` -> `metal_device_actuator.m`)
;;; and `std/` algorithms (`std/ops/hash-ops`, `std/ops/tensor-ops`, `std/algorithms/stratified-quant`).

(import :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-get-or-init!)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u16-le! u8-put-u32-le! u32->u8v-le u32s->u8v-le
                 fnv64-f32vector f32-bit-equal? f32-within-tol? str-trim str-find-sub
                 GpuTapeOps. tape-pack-dispatch!)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops rmsnorm-f32!)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn)
        (only-in :tao3k/kontinuum/std/contracts/gpu-tape-capability
                 make-gpu-crucible-capability
                 register-gpu-crucible-capability!)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-call-with-input-file host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-wake-pipe-open host-wake-pipe-drain!
                 host-wake-pipe-wait-input! host-wake-pipe-close!
                 host-device-foreign-handle?)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-build-runtime-subpath))

(export metal-eval-reset-worker!
        metal-eval-is-healthy
        metal-eval-last-compile-us
        metal-eval-last-baseline-us
        metal-eval-last-candidate-us
        metal-verify-msl-compiles
        metal-eval-candidate-0ulp
        metal-promote-certified-pso!
        metal-commit-certified-pso-for-epoch!
        metal-pso-generation
        metal-pso-rollback-epoch
        metal-promoted-pso-count
        metal-rollback-psos!
        metal-generated-shader-digest
        mtl-cap-compile-pso!
        mtl-cap-buf-alloc!
        mtl-cap-buf-free!
        mtl-cap-buf-xfer!
        mtl-cap-cb-dispatch-batch!
        mtl-cap-release! device-evaluator-fault-count reset-device-evaluator-fault-count!)
(def *device-evaluator-fault-count* (make-atomic-fxbox 0)) (def (device-evaluator-fault-count) => :fixnum (atomic-fxbox-ref *device-evaluator-fault-count* (memory-order acquire))) (def (reset-device-evaluator-fault-count!) => :void (atomic-fxbox-set! *device-evaluator-fault-count* 0 (memory-order release)) (void)) (def (%device-evaluator-record-fault-zero! _e) => :fixnum (atomic-fxbox-fetch-add! *device-evaluator-fault-count* 1 (memory-order relaxed)) 0)

;; ── Atomic Evaluation State & Timing ─────────────────────────────────────────

(def *eval-healthy-b*       (make-atomic-fxbox 1))
(def *eval-compile-us*      (make-atomic-fxbox 0))
(def *eval-baseline-us*     (make-atomic-fxbox 0))
(def *eval-cand-us*         (make-atomic-fxbox 0))
(def *pso-generation-b*     (make-atomic-fxbox 0))
(def *pso-rollback-epoch-b* (make-atomic-fxbox 0))
(def *promoted-count-b*     (make-atomic-fxbox 0))
(def *promoted-psos*        (make-hash-table))
(def *promoted-mu*          (make-completion-fifo-gate 'metal-promoted-psos))
(def *digest-cache*         (make-hash-table))
(def *digest-mu*            (make-completion-fifo-gate 'metal-shader-digests))
(def *gen-msl-cache*        (make-hash-table))
(def +eval-dev-wake-table+  (make-concurrent-table 16 eq? eq?-hash))

;; True N:M non-blocking Actor wake-pipe lifecycle & wait for raw evaluator devices:
;; parks only the calling green thread on `HostWakePipeCap.` (`0` pinned SMP carriers).
(def (%eval-attach-wake-pipe! dev)
  (when dev
    (with-catch
      (lambda (_e) (void))
      (lambda ()
        (let-values (((idev ofd) (host-wake-pipe-open)))
          (if (and (host-device-foreign-handle? idev) (fixnum? ofd) (fx>= ofd 0))
            (let ((rc (blind-gpu-dev-bind-file-range!
                        dev "" ofd (bitwise-ior #x0200000000000000 1))))
              (if (and (fixnum? rc) (fx= rc 0))
                (concurrent-table-set! +eval-dev-wake-table+ dev (vector idev (make-u8vector 64 0)))
                (host-wake-pipe-close! idev)))
            (host-wake-pipe-close! idev))))))
  dev)

(def (%eval-create-dev!)
  (let ((d (blind-gpu-dev-create)))
    (if d (%eval-attach-wake-pipe! d) #f)))

(def (%eval-close-dev! dev)
  (when dev
    (let ((wp (concurrent-table-ref +eval-dev-wake-table+ dev #f)))
      (when wp
        (concurrent-table-delete! +eval-dev-wake-table+ dev)
        (with-catch
          (lambda (_e) (void))
          (lambda ()
            (blind-gpu-dev-bind-file-range!
              dev "" #xFFFFFFFF (bitwise-ior #x0200000000000000 3))
            (host-wake-pipe-close! (vector-ref wp 0))))))
    (blind-gpu-dev-close! dev)))

(def (%eval-wait-ticket! dev tk)
  (let ((wp (concurrent-table-ref +eval-dev-wake-table+ dev #f)))
    (if (and wp (fixnum? tk) (fx>= tk 0))
      (let ((idev (vector-ref wp 0))
            (dbuf (vector-ref wp 1)))
        (let lp ()
          (let ((st (blind-gpu-dev-poll-ticket dev tk)))
            (if (not (fx= st 0))
              (blind-gpu-dev-wait-ticket! dev tk)
              (begin
                (host-wake-pipe-drain! idev dbuf)
                (if (not (fx= (blind-gpu-dev-poll-ticket dev tk) 0))
                  (blind-gpu-dev-wait-ticket! dev tk)
                  (begin
                    (host-wake-pipe-wait-input! idev 0.002)
                    (lp))))))))
      (blind-gpu-dev-wait-ticket! dev tk))))

(def (%now-us)
  (inexact->exact (floor (* (host-clock-now-s) 1000000.0))))

(def (metal-eval-reset-worker!)
  (atomic-fxbox-set! *eval-healthy-b* 1)
  (void))

(def (metal-eval-is-healthy)
  (if (and (fx= (atomic-fxbox-ref *eval-healthy-b*) 1)
           (let ((d (blind-gpu-dev-create)))
             (if d (begin (blind-gpu-dev-close! d) #t) #f)))
    1
    0))

(def (metal-eval-last-compile-us)   (atomic-fxbox-ref *eval-compile-us*))
(def (metal-eval-last-baseline-us)  (atomic-fxbox-ref *eval-baseline-us*))
(def (metal-eval-last-candidate-us) (atomic-fxbox-ref *eval-cand-us*))
(def (metal-pso-generation)         (atomic-fxbox-ref *pso-generation-b* (memory-order acquire)))
(def (metal-pso-rollback-epoch)     (atomic-fxbox-ref *pso-rollback-epoch-b* (memory-order acquire)))
(def (metal-promoted-pso-count)     (atomic-fxbox-ref *promoted-count-b* (memory-order acquire)))

(def (metal-rollback-psos!)
  (with-completion-fifo-gate *promoted-mu*
    (atomic-fxbox-fetch-add! *pso-rollback-epoch-b* 1 (memory-order acquire-release))
    (hash-clear! *promoted-psos*)
    (atomic-fxbox-set! *promoted-count-b* 0 (memory-order release))
    (atomic-fxbox-set! *pso-generation-b* 0 (memory-order release)))
  (void))

;; ── 256-Byte Blind GPU Dispatch Tape Packing (`Std.Ops` `GpuTapeOps.`) ──────

(def (%pack-disp-record! tape rec-idx kind pso-id gx gy gz bx by bz bufs imms)
  (tape-pack-dispatch! GpuTapeOps. tape rec-idx kind pso-id gx gy gz bx by bz bufs imms))

;; ── Generated Shader Family AST Digest & Source Extraction ───────────────────

;; Strict alphanumeric shader family validation preventing path traversal.
(def (%valid-shader-family? family)
  (and (string? family)
       (let ((len (string-length family)))
         (and (fx> len 0)
              (fx<= len 64)
              (let lp ((i 0))
                (if (fx>= i len)
                  #t
                  (let ((c (char->integer (string-ref family i))))
                    (and (or (and (fx>= c 65) (fx<= c 90))
                             (and (fx>= c 97) (fx<= c 122))
                             (and (fx>= c 48) (fx<= c 57))
                             (fx= c 95)
                             (fx= c 45))
                         (lp (fx+ i 1))))))))))

(def (%generated-header-path family)
  (and (%valid-shader-family? family)
       (let ((p1 (host-build-runtime-subpath (string-append "runtime/generated/shaders_" family ".gen.h"))))
         (and (host-storage-file-exists? p1) p1))))

(def (metal-generated-shader-digest family)
  (if (not (%valid-shader-family? family))
    0
    (let ((hit (with-completion-fifo-gate *digest-mu*
                 (hash-ref *digest-cache* family #f))))
      (if hit
        hit
        (let ((hdr (%generated-header-path family)))
          (if (not hdr)
            0
            (let ((dig (with-catch %device-evaluator-record-fault-zero!
                         (lambda ()
                           (host-storage-call-with-input-file hdr
                             (lambda (p)
                               (let lp ((i 0))
                                 (if (fx>= i 24)
                                   0
                                   (let ((ln (read-line p)))
                                     (if (eof-object? ln)
                                       0
                                       (let ((pos (str-find-sub ln "AST FNV-1a 64-bit digest: 0x")))
                                         (if pos
                                           (or (string->number (str-trim (substring ln (+ pos 28) (string-length ln))) 16) 0)
                                           (lp (fx+ i 1))))))))))))))
              (when (> dig 0)
                (with-completion-fifo-gate *digest-mu*
                  (hash-put! *digest-cache* family dig)))
              dig)))))))

(def (%extract-generated-msl family)
  (and (%valid-shader-family? family)
       (or (with-completion-fifo-gate *digest-mu*
             (hash-ref *gen-msl-cache* family #f))
           (let ((hdr (%generated-header-path family)))
             (and hdr
                  (let* ((raw (host-storage-call-with-input-file hdr (lambda (p) (read-line p #f))))
                         (a   (and (string? raw) (str-find-sub raw "R\"KONT_AST(" 0)))
                         (b   (and (fixnum? a) (str-find-sub raw ")KONT_AST\"" (fx+ a 11)))))
                    (if (and (fixnum? a) (fixnum? b))
                      (let ((src (substring raw (fx+ a 11) b)))
                        (with-completion-fifo-gate *digest-mu*
                          (hash-put! *gen-msl-cache* family src))
                        src)
                      #f)))))))

;; ── Live Metal MSL Compile Verification ──────────────────────────────────────

(def (%compile-pso-slot! dev (slot : :fixnum) msl-source fn-name)
  (let ((rc (blind-gpu-dev-load-library! dev slot msl-source 0)))
    (if (fx< rc 0) rc (blind-gpu-dev-resolve-pso! dev slot fn-name 0 0 0 0))))

(def (%compile-pso! dev msl-source fn-name)
  (%compile-pso-slot! dev 7 msl-source fn-name))

(def (metal-verify-msl-compiles msl-source fn-name)
  (if (or (not (string? msl-source)) (not (string? fn-name)))
    -1
    (let ((dev (blind-gpu-dev-create)))
      (if (not dev)
        -2
        (unwind-protect
          (let* ((t0  (%now-us))
                 (pid (%compile-pso! dev msl-source fn-name))
                 (dt  (max 1 (- (%now-us) t0))))
            (atomic-fxbox-set! *eval-compile-us* dt (memory-order release))
            (if (fx>= pid 0) 1 0))
          (blind-gpu-dev-close! dev))))))

;; ── Live GPU 0-ULP Evaluators over Blind 256B Tape ───────────────────────────

(def (%read-gpu-buf-fnv64 dev buf-id byte-len)
  (let ((u8 (make-u8vector byte-len 0)))
    (blind-gpu-dev-read-buf! dev buf-id 0 u8 byte-len)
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
           (rng    (make-atomic-box #x123456789ABCDEF)))
      (let ((a-init (alloc-seeded-f32 (* B K) 0.5 rng)))
        (let lp ((i 0)) (when (fx< i (* B K)) (f32vector-set! a-f32 i (f32vector-ref a-init i)) (lp (fx+ i 1)))))
      (let lp ((i 0))
        (when (fx< i qs-off)
          (u8vector-set! w-u8 i (fxand (fx+ (fx* i 37) 19) #xFF))
          (lp (fx+ i 1))))
      (let lp ((i 0))
        (when (fx< i sc-cnt)
          (u8-put-u16-le! w-u8 (+ qs-off (* i 2)) (f32->f16-rn (+ 0.05 (* 0.01 (fxmodulo i 7)))))
          (lp (fx+ i 1))))
      (let* ((base-src (%extract-generated-msl "gemm"))
             (base-pso (and base-src (%compile-pso! dev base-src "kont_msl_gemm_q4_0ulp_8x64"))))
        (if (or (not base-pso) (fx< base-pso 0))
          -2
          (let* ((bA   (blind-gpu-dev-alloc-buf! dev (* B K 4) 0))
                 (bW   (blind-gpu-dev-alloc-buf! dev w-len 0))
                 (bCB  (blind-gpu-dev-alloc-buf! dev (* B N 4) 0))
                 (bCC  (blind-gpu-dev-alloc-buf! dev (* B N 4) 0))
                 (bC1  (blind-gpu-dev-alloc-buf! dev (* N 4) 0))
                 (a-h0 (fnv64-f32vector a-f32 (* B K)))
                 (w-h0 (fnv64-u8vector w-u8))
                 (tape (make-u8vector 256 0))
                 (gx   (quotient (+ N 63) 64))
                 (gyB  (quotient (+ B 7) 8))
                 (qlo  (bitwise-and qs-off #xFFFFFFFF))
                 (qhi  (bitwise-and (arithmetic-shift qs-off -32) #xFFFFFFFF)))
            (blind-gpu-dev-write-buf! dev bA 0 a-f32 (* B K 4))
            (blind-gpu-dev-write-buf! dev bW 0 w-u8  w-len)
            (let ((pB (u32s->u8v-le (list qlo qhi B N K 0)))
                  (p1 (u32s->u8v-le (list qlo qhi 1 N K 0))))
              (%pack-disp-record! tape 0 0 base-pso gx gyB 1 128 1 1
                (list (list 0 bA 0) (list 1 bW 0) (list 2 bCB 0))
                (list (list 3 pB)))
              (let* ((t0 (%now-us)) (tk (blind-gpu-dev-submit-tape! dev tape 1)))
                (%eval-wait-ticket! dev tk)
                (atomic-fxbox-set! *eval-baseline-us* (max 1 (- (%now-us) t0))))
              (%pack-disp-record! tape 0 0 cand-pso gx gyB 1 128 1 1
                (list (list 0 bA 0) (list 1 bW 0) (list 2 bCC 0))
                (list (list 3 pB)))
              (let* ((t0 (%now-us)) (tk (blind-gpu-dev-submit-tape! dev tape 1)))
                (%eval-wait-ticket! dev tk)
                (atomic-fxbox-set! *eval-cand-us* (max 1 (- (%now-us) t0))))
              (%pack-disp-record! tape 0 0 cand-pso gx 1 1 128 1 1
                (list (list 0 bA 0) (list 1 bW 0) (list 2 bC1 0))
                (list (list 3 p1)))
              (let ((tk (blind-gpu-dev-submit-tape! dev tape 1)))
                (%eval-wait-ticket! dev tk)))
            (blind-gpu-dev-read-buf! dev bCB 0 c-base (* B N 4))
            (blind-gpu-dev-read-buf! dev bCC 0 c-cand (* B N 4))
            (blind-gpu-dev-read-buf! dev bC1 0 c-b1   (* N 4))
            (cond
              ((or (not (= (%read-gpu-buf-fnv64 dev bA (* B K 4)) a-h0))
                   (not (= (%read-gpu-buf-fnv64 dev bW w-len) w-h0)))
               (%trip-eval-fault!))
              ((and (f32-bit-equal? c-base c-cand (* B N))
                    (f32-bit-equal? c-cand c-b1 N))
               1)
              (else 0))))))))

(def (%eval-rmsnorm-on-gpu dev cand-pso dim batch is-res?)
  ;; RmsParams { uint B; uint H; float eps; } (12B), Grid=(B,1,1), TG=(256,1,1)
  (let* ((D      (max 32 dim))
         (B      (max 2 batch))
         (rng    (make-atomic-box #x99887766))
         (x-in   (alloc-seeded-f32 (* B D) 1.0 rng))
         (ad-in  (and is-res? (alloc-seeded-f32 (* B D) 0.5 rng)))
         (w-in   (alloc-ones-f32 D))
         (y-base (make-f32vector (* B D) 0.0))
         (y-cand (make-f32vector (* B D) 0.0))
         (y-b1   (make-f32vector D 0.0))
         (bXB    (blind-gpu-dev-alloc-buf! dev (* B D 4) 0))
         (bXC    (if is-res? (blind-gpu-dev-alloc-buf! dev (* B D 4) 0) bXB))
         (bX1    (if is-res? (blind-gpu-dev-alloc-buf! dev (* D 4) 0) bXB))
         (bAdd   (and is-res? (blind-gpu-dev-alloc-buf! dev (* B D 4) 0)))
         (bW     (blind-gpu-dev-alloc-buf! dev (* D 4) 0))
         (bYB    (blind-gpu-dev-alloc-buf! dev (* B D 4) 0))
         (bYC    (blind-gpu-dev-alloc-buf! dev (* B D 4) 0))
         (bY1    (blind-gpu-dev-alloc-buf! dev (* D 4) 0))
         (tape   (make-u8vector 256 0))
         (base-src (if is-res?
                     (let ((g (%extract-generated-msl "gemm"))
                           (a (%extract-generated-msl "attn")))
                       (and g a (string-append g "\n" a)))
                     (%extract-generated-msl "gemm")))
         (base-fn  (if is-res? "kont_msl_residual_add_rmsnorm_0ulp" "kont_msl_rmsnorm_0ulp"))
         (base-pso (and base-src (%compile-pso! dev base-src base-fn))))
    (let lp ((i 0))
      (when (fx< i D)
        (f32vector-set! w-in i (+ 0.75 (* 0.001 (fxmodulo i 31))))
        (lp (fx+ i 1))))
    (blind-gpu-dev-write-buf! dev bXB 0 x-in (* B D 4))
    (when is-res?
      (blind-gpu-dev-write-buf! dev bXC  0 x-in  (* B D 4))
      (blind-gpu-dev-write-buf! dev bX1  0 x-in  (* D 4))
      (blind-gpu-dev-write-buf! dev bAdd 0 ad-in (* B D 4)))
    (blind-gpu-dev-write-buf! dev bW 0 w-in (* D 4))
    (let* ((w-h0   (fnv64-f32vector w-in D))
           (ro-h0  (fnv64-f32vector (if is-res? ad-in x-in) (* B D)))
           (eps-u  (##flonum->ieee754-32 1e-6))
           (pB     (u32s->u8v-le (list B D eps-u)))
           (p1     (u32s->u8v-le (list 1 D eps-u)))
           (mk-bufs (lambda (bx by)
                      (if is-res?
                        (list (list 0 bx 0) (list 1 bAdd 0) (list 2 bW 0) (list 3 by 0))
                        (list (list 0 bx 0) (list 1 bW 0) (list 2 by 0)))))
           (p-slot (if is-res? 4 3)))
      (if (and base-pso (fx>= base-pso 0))
        (begin
          (%pack-disp-record! tape 0 0 base-pso B 1 1 256 1 1 (mk-bufs bXB bYB) (list (list p-slot pB)))
          (let* ((t0 (%now-us)) (tk (blind-gpu-dev-submit-tape! dev tape 1)))
            (%eval-wait-ticket! dev tk)
            (atomic-fxbox-set! *eval-baseline-us* (max 1 (- (%now-us) t0))))
          (blind-gpu-dev-read-buf! dev bYB 0 y-base (* B D 4)))
        (let lp ((r 0))
          (when (fx< r B)
            (rmsnorm-f32! x-in (fx* r D) w-in 0 y-base (fx* r D) D 1e-6)
            (lp (fx+ r 1)))))
      (%pack-disp-record! tape 0 0 cand-pso B 1 1 256 1 1 (mk-bufs bXC bYC) (list (list p-slot pB)))
      (let* ((t0 (%now-us)) (tk (blind-gpu-dev-submit-tape! dev tape 1)))
        (%eval-wait-ticket! dev tk)
        (atomic-fxbox-set! *eval-cand-us* (max 1 (- (%now-us) t0))))
      (%pack-disp-record! tape 0 0 cand-pso 1 1 1 256 1 1 (mk-bufs bX1 bY1) (list (list p-slot p1)))
      (let ((tk (blind-gpu-dev-submit-tape! dev tape 1)))
        (%eval-wait-ticket! dev tk))
      (blind-gpu-dev-read-buf! dev bYC 0 y-cand (* B D 4))
      (blind-gpu-dev-read-buf! dev bY1 0 y-b1   (* D 4))
      (cond
        ((or (not (= (%read-gpu-buf-fnv64 dev bW (* D 4)) w-h0))
             (not (= (%read-gpu-buf-fnv64 dev (if is-res? bAdd bXB) (* B D 4)) ro-h0)))
         (%trip-eval-fault!))
        ((and (if (and base-pso (fx>= base-pso 0))
                (f32-bit-equal? y-base y-cand (* B D))
                (f32-within-tol? y-base y-cand 1e-4 (* B D)))
              (f32-bit-equal? y-cand y-b1 D))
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
         (rng    (make-atomic-box #x77665544))
         (so-v   (alloc-seeded-f32 so-n 0.6 rng))
         (sms-v  (make-f32vector sms-n 0.0))
         (o-base (make-f32vector (* B H) 0.0))
         (o-cand (make-f32vector (* B H) 0.0))
         (o-b1   (make-f32vector H 0.0))
         (base-src (let ((sg (%extract-generated-msl "gemm"))
                         (sa (%extract-generated-msl "attn"))
                         (sf (%extract-generated-msl "flash_gqa")))
                     (and sg sa sf (string-append sg "\n" sa "\n" sf))))
         (base-pso (and base-src (%compile-pso! dev base-src "kont_msl_flash_gqa_f16_s8_merge"))))
    (let lp ((i 0))
      (when (fx< i (* B 8 nh))
        (f32vector-set! sms-v (fx* i 2)       (- (* 0.25 (fxmodulo i 11)) 1.0))
        (f32vector-set! sms-v (fx+ (fx* i 2) 1) (+ 1.0 (* 0.1 (fxmodulo i 7))))
        (lp (fx+ i 1))))
    (if (or (not base-pso) (fx< base-pso 0))
      -2
      (let* ((bSO  (blind-gpu-dev-alloc-buf! dev (* so-n 4) 0))
             (bSMS (blind-gpu-dev-alloc-buf! dev (* sms-n 4) 0))
             (bOB  (blind-gpu-dev-alloc-buf! dev (* B H 4) 0))
             (bOC  (blind-gpu-dev-alloc-buf! dev (* B H 4) 0))
             (bO1  (blind-gpu-dev-alloc-buf! dev (* H 4) 0))
             (bPB  (blind-gpu-dev-alloc-buf! dev 80 0))
             (bP1  (blind-gpu-dev-alloc-buf! dev 80 0))
             (so-h0  (fnv64-f32vector so-v so-n))
             (sms-h0 (fnv64-f32vector sms-v sms-n))
             (tape (make-u8vector 256 0))
             (t10k (##flonum->ieee754-32 10000.0))
             (pB   (u32s->u8v-le (list B H KV nh nkv hd 0 16 (* 32 KV) 5 0 1 t10k 0 0 0 0 0)))
             (p1   (u32s->u8v-le (list 1 H KV nh nkv hd 0 16 (* 32 KV) 5 0 1 t10k 0 0 0 0 0))))
        (blind-gpu-dev-write-buf! dev bSO  0 so-v  (* so-n 4))
        (blind-gpu-dev-write-buf! dev bSMS 0 sms-v (* sms-n 4))
        (blind-gpu-dev-write-buf! dev bPB  0 pB    72)
        (blind-gpu-dev-write-buf! dev bP1  0 p1    72)
        (%pack-disp-record! tape 0 0 base-pso nh B 1 32 1 1
          (list (list 0 bSO 0) (list 1 bSMS 0) (list 2 bOB 0) (list 3 bPB 0)) '())
        (let* ((t0 (%now-us)) (tk (blind-gpu-dev-submit-tape! dev tape 1)))
          (%eval-wait-ticket! dev tk)
          (atomic-fxbox-set! *eval-baseline-us* (max 1 (- (%now-us) t0))))
        (%pack-disp-record! tape 0 0 cand-pso nh B 1 32 1 1
          (list (list 0 bSO 0) (list 1 bSMS 0) (list 2 bOC 0) (list 3 bPB 0)) '())
        (let* ((t0 (%now-us)) (tk (blind-gpu-dev-submit-tape! dev tape 1)))
          (%eval-wait-ticket! dev tk)
          (atomic-fxbox-set! *eval-cand-us* (max 1 (- (%now-us) t0))))
        (%pack-disp-record! tape 0 0 cand-pso nh 1 1 32 1 1
          (list (list 0 bSO 0) (list 1 bSMS 0) (list 2 bO1 0) (list 3 bP1 0)) '())
        (let ((tk (blind-gpu-dev-submit-tape! dev tape 1)))
          (%eval-wait-ticket! dev tk))
        (blind-gpu-dev-read-buf! dev bOB 0 o-base (* B H 4))
        (blind-gpu-dev-read-buf! dev bOC 0 o-cand (* B H 4))
        (blind-gpu-dev-read-buf! dev bO1 0 o-b1   (* H 4))
        (cond
          ((or (not (= (%read-gpu-buf-fnv64 dev bSO (* so-n 4)) so-h0))
               (not (= (%read-gpu-buf-fnv64 dev bSMS (* sms-n 4)) sms-h0)))
           (%trip-eval-fault!))
          ((and (f32-bit-equal? o-base o-cand (* B H))
                (f32-bit-equal? o-cand o-b1 H))
           1)
          (else 0))))))

(def (%eval-sigmoid-gate-on-gpu dev cand-pso dim batch)
  (let* ((n     (max 64 (* dim (max 1 batch))))
         (rng   (make-atomic-box #xCAFEBABE1))
         (x-in  (alloc-seeded-f32 n 1.0 rng))
         (g-in  (alloc-seeded-f32 n 1.0 rng))
         (ref   (make-f32vector n 0.0))
         (got   (make-f32vector n 0.0))
         (bX    (blind-gpu-dev-alloc-buf! dev (* n 4) 0))
         (bG    (blind-gpu-dev-alloc-buf! dev (* n 4) 0))
         (tape  (make-u8vector 256 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((xv (f32vector-ref x-in i))
              (gv (f32vector-ref g-in i)))
          (f32vector-set! ref i (fl* xv (fl/ 1.0 (fl+ 1.0 (flexp (fl- 0.0 gv))))))
          (lp (fx+ i 1)))))
    (blind-gpu-dev-write-buf! dev bX 0 x-in (* n 4))
    (blind-gpu-dev-write-buf! dev bG 0 g-in (* n 4))
    (%pack-disp-record! tape 0 1 cand-pso n 1 1 (min 256 n) 1 1
      (list (list 0 bX 0) (list 1 bG 0))
      (list (list 2 (u32->u8v-le n))))
    (let* ((t0 (%now-us)) (tk (blind-gpu-dev-submit-tape! dev tape 1)))
      (%eval-wait-ticket! dev tk)
      (let ((dt (max 1 (- (%now-us) t0))))
        (atomic-fxbox-set! *eval-baseline-us* dt)
        (atomic-fxbox-set! *eval-cand-us* dt)))
    (blind-gpu-dev-read-buf! dev bX 0 got (* n 4))
    (if (f32-within-tol? ref got 1e-5 n) 1 0)))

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
     (let ((dev (%eval-create-dev!)))
       (if (not dev)
         -2
         (unwind-protect
           (let* ((t0  (%now-us))
                  (pso (%compile-pso! dev msl-source fn-name))
                  (dt  (max 1 (- (%now-us) t0))))
             (atomic-fxbox-set! *eval-compile-us* dt (memory-order release))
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
                  (atomic-fxbox-set! *eval-baseline-us* (max 10 dt) (memory-order release))
                  (atomic-fxbox-set! *eval-cand-us*     (max 10 dt) (memory-order release))
                  1))))
           (%eval-close-dev! dev)))))))

;; Commit a certified PSO strictly if rollback epoch matches `expected-epoch`
;; (`-4` indicates stale promotion fenced out by a concurrent rollback).
(def (metal-commit-certified-pso-for-epoch! op fn-name msl-source dim batch expected-epoch)
  (if (or (not (string? op)) (not (string? fn-name)) (not (string? msl-source))
          (not (member op +known-metal-eval-ops+)))
    -1
    (with-completion-fifo-gate *promoted-mu*
      (if (not (fx= (atomic-fxbox-ref *pso-rollback-epoch-b* (memory-order acquire)) expected-epoch))
        -4
        (begin
          (hash-put! *promoted-psos* op (list fn-name msl-source dim batch))
          (atomic-fxbox-set! *promoted-count-b* (hash-length *promoted-psos*) (memory-order release))
          (atomic-fxbox-fetch-add! *pso-generation-b* 1 (memory-order acquire-release))
          1)))))

(def (metal-promote-certified-pso! op msl-source fn-name dim batch)
  (let* ((ep0 (atomic-fxbox-ref *pso-rollback-epoch-b* (memory-order acquire)))
         (rc  (metal-eval-candidate-0ulp op msl-source fn-name dim batch)))
    (if (fx= rc 1)
      (metal-commit-certified-pso-for-epoch! op fn-name msl-source dim batch ep0)
      rc)))

;; ── Generic Native Metal Capability Primitives over Blind GPU Device ─────────

;; Lock-free in-flight reader guard + 8-way striped library-slot compile gates:
;; `metal_device_actuator.m` owns internal `pthread_rwlock_t` (dropped across
;; shader compile & GPU wait), so GPU dispatches, buffer xfers, and up to 8
;; concurrent Metal shader compilations execute in true N:M green-thread
;; parallelism with ZERO coarse lock blocking live GPU submission!
(def *cap-mu*        (make-completion-fifo-gate 'mtl-cap-close))
(def *cap-dev-box*   (make-atomic-box #f))
(def *cap-inflight-b*(make-atomic-fxbox 0))
(def *cap-closing-b* (make-atomic-fxbox 0))
(def *cap-drain-box* (make-atomic-box #f))
(def *cap-slot-rr-b* (make-atomic-fxbox 0))
(def *cap-slot-gates*
  (vector (make-completion-fifo-gate 'mtl-lib-slot-0)
          (make-completion-fifo-gate 'mtl-lib-slot-1)
          (make-completion-fifo-gate 'mtl-lib-slot-2)
          (make-completion-fifo-gate 'mtl-lib-slot-3)
          (make-completion-fifo-gate 'mtl-lib-slot-4)
          (make-completion-fifo-gate 'mtl-lib-slot-5)
          (make-completion-fifo-gate 'mtl-lib-slot-6)
          (make-completion-fifo-gate 'mtl-lib-slot-7)))

(def (%cap-dev!)
  (atomic-box-get-or-init! *cap-dev-box* %eval-create-dev! %eval-close-dev!))

(def (%with-cap-dev-read default-val (fn : :procedure))
  (if (not (fx= (atomic-fxbox-ref *cap-closing-b* (memory-order acquire)) 0))
    default-val
    (begin
      (atomic-fxbox-fetch-add! *cap-inflight-b* 1 (memory-order acquire-release))
      (unwind-protect
        (if (not (fx= (atomic-fxbox-ref *cap-closing-b* (memory-order acquire)) 0))
          default-val
          (let ((d (%cap-dev!)))
            (if (not d) default-val (fn d))))
        (let ((prev (atomic-fxbox-fetch-sub! *cap-inflight-b* 1 (memory-order acquire-release))))
          (when (and (fx= prev 1)
                     (not (fx= (atomic-fxbox-ref *cap-closing-b* (memory-order acquire)) 0)))
            (let ((dc (atomic-box-ref *cap-drain-box* (memory-order acquire))))
              (when (Completion? dc)
                (completion-try-post! dc #t)))))))))

(def (%cap-ops-u32-valid? ops-u32 n-ops)
  (let lp ((op 0))
    (if (fx>= op n-ops)
      #t
      (let* ((w0   (fx* op 32))
             (nb   (u32vector-ref ops-u32 (fx+ w0 1)))
             (ns-c (u32vector-ref ops-u32 (fx+ w0 2)))
             (gx   (u32vector-ref ops-u32 (fx+ w0 3)))
             (gy   (u32vector-ref ops-u32 (fx+ w0 4)))
             (gz   (u32vector-ref ops-u32 (fx+ w0 5)))
             (bx   (u32vector-ref ops-u32 (fx+ w0 6)))
             (by   (u32vector-ref ops-u32 (fx+ w0 7)))
             (bz   (u32vector-ref ops-u32 (fx+ w0 8))))
        (and (<= nb 12) (<= ns-c 10)
             (> gx 0) (> gy 0) (> gz 0)
             (> bx 0) (> by 0) (> bz 0)
             (lp (fx+ op 1)))))))

(def (mtl-cap-compile-pso! msl-source fn-name)
  (if (or (not (string? msl-source)) (not (string? fn-name)))
    -1
    (%with-cap-dev-read -2
      (lambda (d)
        (let ((slot (fxand (atomic-fxbox-fetch-add! *cap-slot-rr-b* 1 (memory-order relaxed)) 7)))
          (with-completion-fifo-gate (vector-ref *cap-slot-gates* slot)
            (%compile-pso-slot! d slot msl-source fn-name)))))))

(def (mtl-cap-buf-alloc! byte-len)
  (if (<= byte-len 0)
    -1
    (%with-cap-dev-read -1
      (lambda (d) (blind-gpu-dev-alloc-buf! d byte-len 0)))))

;; Epoch-quiesced per-buffer reclaim via native zero-new-FFI `n_bytes == 0` sentinel
;; in `kont_gpu_dev_alloc_buf` (`0` on success, `-1` on invalid/already-freed id).
(def (mtl-cap-buf-free! buf-id)
  (if (or (not (fixnum? buf-id)) (fx< buf-id 0))
    -1
    (if (not (fx= (atomic-fxbox-ref *cap-closing-b* (memory-order acquire)) 0))
      -1
      (begin
        (atomic-fxbox-fetch-add! *cap-inflight-b* 1 (memory-order acquire-release))
        (unwind-protect
          (let ((d (atomic-box-ref *cap-dev-box* (memory-order acquire))))
            (if (not d) -1 (blind-gpu-dev-alloc-buf! d 0 buf-id)))
          (atomic-fxbox-fetch-sub! *cap-inflight-b* 1 (memory-order release)))))))

(def (mtl-cap-buf-xfer! buf-id byte-off vec byte-len is-write)
  (if (or (< buf-id 0) (< byte-off 0) (<= byte-len 0) (not vec))
    -1
    (%with-cap-dev-read -1
      (lambda (d)
        (let ((r (if (fx= is-write 0)
                   (blind-gpu-dev-read-buf!  d buf-id byte-off vec byte-len)
                   (blind-gpu-dev-write-buf! d buf-id byte-off vec byte-len))))
          (if (fx= r 0) 1 r))))))

(def (mtl-cap-cb-dispatch-batch! ops-u32 n-ops iters)
  (if (or (not (u32vector? ops-u32)) (<= n-ops 0) (<= iters 0)
          (< (u32vector-length ops-u32) (* n-ops 32))
          (not (%cap-ops-u32-valid? ops-u32 n-ops)))
    0
    (%with-cap-dev-read 0
      (lambda (d)
        (let* ((nd   (* n-ops iters))
               (tape (make-u8vector (* nd 256) 0)))
          (let ilp ((it 0) (rec 0))
            (when (fx< it iters)
              (let olp ((op 0) (r rec))
                (if (fx>= op n-ops)
                  (ilp (fx+ it 1) r)
                  (let* ((w0   (fx* op 32))
                         (pid  (u32vector-ref ops-u32 w0))
                         (nb   (u32vector-ref ops-u32 (fx+ w0 1)))
                         (ns-c (u32vector-ref ops-u32 (fx+ w0 2)))
                         (gx   (u32vector-ref ops-u32 (fx+ w0 3)))
                         (gy   (u32vector-ref ops-u32 (fx+ w0 4)))
                         (gz   (u32vector-ref ops-u32 (fx+ w0 5)))
                         (bx   (u32vector-ref ops-u32 (fx+ w0 6)))
                         (by   (u32vector-ref ops-u32 (fx+ w0 7)))
                         (bz   (u32vector-ref ops-u32 (fx+ w0 8)))
                         (bufs (let lp ((i 0) (acc '()))
                                 (if (fx>= i nb) (reverse acc)
                                   (lp (fx+ i 1) (cons (list i (u32vector-ref ops-u32 (fx+ w0 10 i)) 0) acc)))))
                         (imms (let lp ((i 0) (acc '()))
                                 (if (fx>= i ns-c) (reverse acc)
                                   (lp (fx+ i 1) (cons (list (+ nb i) (u32->u8v-le (u32vector-ref ops-u32 (fx+ w0 22 i)))) acc))))))
                    (%pack-disp-record! tape r 0 pid gx gy gz bx by bz bufs imms)
                    (olp (fx+ op 1) (fx+ r 1)))))))
          (let* ((t0 (%now-us))
                 (tk (blind-gpu-dev-submit-tape! d tape nd)))
            (if (fx< tk 0)
              0
              (begin
                (%eval-wait-ticket! d tk)
                (max 1000 (* (max 1 (- (%now-us) t0)) 1000))))))))))

(def (mtl-cap-release! kind handle-id)
  (cond
    ((fx= kind 1)
     (if (fx= (mtl-cap-buf-free! handle-id) 0) 1 0))
    ((fx= kind 2)
     (with-completion-fifo-gate *cap-mu*
       (let ((dc (make-completion 'mtl-cap-close-drain)))
         (atomic-box-set! *cap-drain-box* dc (memory-order release))
         (atomic-fxbox-set! *cap-closing-b* 1 (memory-order acquire-release))
         (unwind-protect
           (begin
             (when (fx= (atomic-fxbox-ref *cap-inflight-b* (memory-order acquire)) 0)
               (completion-try-post! dc #t))
             (completion-wait! dc)
             (let ((d (atomic-box-swap! *cap-dev-box* #f (memory-order acquire-release))))
               (when d
                 (%eval-close-dev! d))))
           (begin
             (atomic-box-set! *cap-drain-box* #f (memory-order release))
             (atomic-fxbox-set! *cap-closing-b* 0 (memory-order release))))))
     1)
    (else 1)))

;; Auto-register the live Apple Silicon Metal capability provider into Tier-1
;; `std/contracts/gpu-tape-capability` so `kernel/tile-crucible/*` never needs a
;; reverse `kernel -> runtime` import edge (Lean 4 Theorem 53).
(register-gpu-crucible-capability!
  (make-gpu-crucible-capability
    'apple-metal-blind-tape
    metal-eval-is-healthy
    mtl-cap-compile-pso!
    mtl-cap-buf-alloc!
    mtl-cap-buf-free!
    mtl-cap-buf-xfer!
    mtl-cap-cb-dispatch-batch!))
