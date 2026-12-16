;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Silicon Crucible Helpers
;;; (`kernel/tile-crucible/silicon-crucible-helpers.ss`).
;;;
;;; Consolidates deterministic synthetic seeding, `Q4_0` block generation,
;;; IEEE-754 `f32vector` parity checks, 32-word blind capability dispatch-op
;;; packing, device buffer upload helpers, and active accelerator core-count
;;; lookup (`profiles/platforms/platform-profile.ss`) for all silicon crucibles.
;;;
;;; Strictly ZERO C/FFI imports, ZERO hardcoded hardware core counts, ZERO mutexes.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u16-le!)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn)
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 active-accelerator-profile)
        (only-in :tao3k/kontinuum/std/contracts/gpu-tape-capability
                 gpu-cap-buf-alloc!
                 gpu-cap-buf-free!
                 gpu-cap-buf-xfer!
                 with-gpu-cap-buf-scope)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :std/sync/atomic)

(export
  crucible-active-gpu-cores
  crucible-f32->u32-bits
  crucible-now-us
  crucible-xorshift32!
  crucible-seed-f32-vec
  crucible-seed-q4-0-weights-u8
  crucible-f32-max-abs-diff
  crucible-f32-range-bit-equal?
  crucible-f32-all-finite-nonzero?
  crucible-pack-cap-op!
  crucible-alloc-buf!
  crucible-free-buf!
  with-crucible-buf-scope
  crucible-alloc-upload-f32!
  crucible-alloc-upload-u8!
  crucible-alloc-upload-u32!)

(def (crucible-active-gpu-cores) => :fixnum
  (:- (.@ (active-accelerator-profile) compute-units) :fixnum))

(def (crucible-f32->u32-bits x)
  (bitwise-and (##flonum->ieee754-32 (exact->inexact x)) #xFFFFFFFF))

(def (crucible-now-us)
  (inexact->exact (floor (* (host-clock-now-s) 1000000.0))))

(def (crucible-xorshift32! state-b)
  (let ((x3-out #x9E3779B9))
    (atomic-box-update! state-b
      (lambda (x)
        (let* ((raw (if (integer? x) (bitwise-and x #xFFFFFFFF) 0))
               (x0  (if (= raw 0) #x9E3779B9 raw))
               (x1  (bitwise-and (bitwise-xor x0 (arithmetic-shift x0 13)) #xFFFFFFFF))
               (x2  (bitwise-and (bitwise-xor x1 (arithmetic-shift x1 -17)) #xFFFFFFFF))
               (x3  (bitwise-and (bitwise-xor x2 (arithmetic-shift x2 5)) #xFFFFFFFF))
               (nxt (if (= x3 0) #x9E3779B9 x3)))
          (set! x3-out nxt)
          nxt)))
    x3-out))

(def (crucible-seed-f32-vec n scale rng-b)
  (unless (and (fixnum? n) (fx>= n 0))
    (error "crucible-seed-f32-vec: n must be a non-negative fixnum" n))
  (unless (and (real? scale) (finite? (exact->inexact scale)))
    (error "crucible-seed-f32-vec: scale must be a finite real" scale))
  (let ((v (make-f32vector n 0.0))
        (sc (exact->inexact scale)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((r (crucible-xorshift32! rng-b))
               (u (- (/ (exact->inexact (bitwise-and r #xFFFF)) 32768.0) 1.0)))
          (f32vector-set! v i (* u sc))
          (lp (fx+ i 1)))))
    v))

(def (crucible-seed-q4-0-weights-u8 n-rows cols scale rng-b)
  (unless (and (fixnum? n-rows) (fx>= n-rows 0)
               (fixnum? cols) (fx>= cols 0) (fx= (fxand cols 31) 0))
    (error "crucible-seed-q4-0-weights-u8: invalid geometry (cols must be multiple of 32)" n-rows cols))
  (unless (and (real? scale) (finite? (exact->inexact scale)) (>= (exact->inexact scale) 0.0))
    (error "crucible-seed-q4-0-weights-u8: scale must be finite and non-negative" scale))
  (let* ((nblk (fxarithmetic-shift-right cols 5))
         (tot  (* n-rows nblk))
         (sc   (exact->inexact scale))
         (u8   (make-u8vector (* tot 18) 0)))
    (let lp ((b 0))
      (when (fx< b tot)
        (let* ((off (* b 18))
               (r   (crucible-xorshift32! rng-b))
               (d   (* sc (+ 0.25 (* 0.75 (/ (exact->inexact (bitwise-and r #xFF)) 255.0))))))
          (u8-put-u16-le! u8 off (f32->f16-rn d))
          (let jlp ((j 0))
            (when (fx< j 16)
              (u8vector-set! u8 (fx+ off (fx+ 2 j)) (bitwise-and (crucible-xorshift32! rng-b) #xFF))
              (jlp (fx+ j 1))))
          (lp (fx+ b 1)))))
    u8))

(def (crucible-f32-max-abs-diff a b n)
  (unless (and (f32vector? a) (f32vector? b)
               (fixnum? n) (fx>= n 0)
               (fx<= n (f32vector-length a))
               (fx<= n (f32vector-length b)))
    (error "crucible-f32-max-abs-diff: invalid vector bounds" n))
  (let lp ((i 0) (mx 0.0))
    (if (fx>= i n)
      mx
      (let* ((ai (f32vector-ref a i))
             (bi (f32vector-ref b i))
             (d  (abs (- ai bi))))
        (if (or (nan? ai) (nan? bi) (nan? d))
          +nan.0
          (lp (fx+ i 1) (if (> d mx) d mx)))))))

(def (crucible-f32-range-bit-equal? a b start end)
  (unless (and (f32vector? a) (f32vector? b)
               (fixnum? start) (fixnum? end)
               (fx>= start 0) (fx<= start end)
               (fx<= end (f32vector-length a))
               (fx<= end (f32vector-length b)))
    (error "crucible-f32-range-bit-equal?: invalid range bounds" start end))
  (let lp ((i start))
    (or (fx>= i end)
        (and (= (##flonum->ieee754-32 (f32vector-ref a i))
                (##flonum->ieee754-32 (f32vector-ref b i)))
             (lp (fx+ i 1))))))

(def (crucible-f32-all-finite-nonzero? v n)
  (unless (and (f32vector? v) (fixnum? n) (fx>= n 0) (fx<= n (f32vector-length v)))
    (error "crucible-f32-all-finite-nonzero?: invalid vector bounds" n))
  (let lp ((i 0) (nz #f))
    (if (fx>= i n)
      nz
      (let ((x (f32vector-ref v i)))
        (if (or (nan? x) (infinite? x))
          #f
          (lp (fx+ i 1) (or nz (not (= x 0.0)))))))))

(def (crucible-pack-cap-op! ops op-idx pso gx gy gz bx by bz bufs imms)
  (unless (and (u32vector? ops) (fixnum? op-idx) (fx>= op-idx 0)
               (list? bufs) (list? imms))
    (error "crucible-pack-cap-op!: invalid container or op-idx" op-idx))
  (let ((base (fx* op-idx 32))
        (nb   (length bufs))
        (ni   (length imms)))
    (when (fx> (fx+ base 32) (u32vector-length ops))
      (error "crucible-pack-cap-op!: op-idx out of u32vector bounds" op-idx (u32vector-length ops)))
    (when (or (fx> nb 12) (fx> ni 10))
      (error "crucible-pack-cap-op!: slot count exceeds 32-word cap-op frame (max 12 bufs, 10 imms)" nb ni))
    (when (or (< pso 0) (< gx 0) (< gy 0) (< gz 0) (< bx 0) (< by 0) (< bz 0))
      (error "crucible-pack-cap-op!: negative dispatch parameter" pso gx gy gz bx by bz))
    (u32vector-set! ops (fx+ base 0) pso)
    (u32vector-set! ops (fx+ base 1) nb)
    (u32vector-set! ops (fx+ base 2) ni)
    (u32vector-set! ops (fx+ base 3) gx)
    (u32vector-set! ops (fx+ base 4) gy)
    (u32vector-set! ops (fx+ base 5) gz)
    (u32vector-set! ops (fx+ base 6) bx)
    (u32vector-set! ops (fx+ base 7) by)
    (u32vector-set! ops (fx+ base 8) bz)
    (u32vector-set! ops (fx+ base 9) 0)
    (let blp ((i 0) (bs bufs))
      (when (pair? bs)
        (u32vector-set! ops (fx+ base (fx+ 10 i)) (car bs))
        (blp (fx+ i 1) (cdr bs))))
    (let ilp ((i 0) (is imms))
      (when (pair? is)
        (u32vector-set! ops (fx+ base (fx+ 22 i)) (car is))
        (ilp (fx+ i 1) (cdr is))))))

(def (crucible-alloc-buf! (bytes : :integer)) => :fixnum
  (unless (> bytes 0)
    (error "crucible-alloc-buf!: bytes must be positive" bytes))
  (let ((bid (gpu-cap-buf-alloc! bytes)))
    (when (fx< bid 0) (error "gpu-cap-buf-alloc! failed" bytes))
    bid))

(def (crucible-free-buf! (bid : :fixnum)) => :fixnum
  (gpu-cap-buf-free! bid))

(def (with-crucible-buf-scope thunk)
  (with-gpu-cap-buf-scope thunk))

(def (crucible-alloc-upload-f32! vec)
  (let* ((bytes (* (f32vector-length vec) 4))
         (bid   (crucible-alloc-buf! bytes)))
    (gpu-cap-buf-xfer! bid 0 vec bytes 1)
    bid))

(def (crucible-alloc-upload-u8! vec)
  (let* ((bytes (u8vector-length vec))
         (bid   (crucible-alloc-buf! bytes)))
    (gpu-cap-buf-xfer! bid 0 vec bytes 1)
    bid))

(def (crucible-alloc-upload-u32! vec)
  (let* ((bytes (* (u32vector-length vec) 4))
         (bid   (crucible-alloc-buf! bytes)))
    (gpu-cap-buf-xfer! bid 0 vec bytes 1)
    bid))
