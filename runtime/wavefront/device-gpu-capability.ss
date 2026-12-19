;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0157 / REQ-IDWR-108 Domain #3 (`metal-objc-gpu`): Pure-Scheme Capability
;;; Driver over the 5 Domain-Blind Native Objective-C Metal Primitives
;;; (`runtime/wavefront/device-gpu-capability.ss`).
;;;
;;; Architectural Mandate:
;;;   - ZERO per-component FFI, ZERO domain/operator semantics in C/ObjC.
;;;   - ALL c-ast compilation, UMA buffer lifecycles, multi-kernel 1-CB batch
;;;     dispatch encoding, 0-ULP differential verification, BPAT telemetry
;;;     measurement, and CEGAR live-buffer continuation control live in Scheme!

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime (only-in :clan/poo/object .def .o .@)
)

(export
  +mtl-cap-op-words+
  mtl-cap-available?
  mtl-cap-compile-pso!
  mtl-cap-buf-alloc!
  mtl-cap-write-u8!
  mtl-cap-read-u8!
  mtl-cap-write-f32!
  mtl-cap-read-f32!
  mtl-cap-write-u32!
  mtl-cap-read-u32!
  mtl-cap-make-ops-buf
  mtl-cap-pack-op!
  mtl-cap-dispatch-batch!
  mtl-cap-release-buf!
  mtl-cap-release-pso!
  mtl-cap-release-all!
  f32vector-0ulp-equal?
  f32vector-max-abs-diff
  u32vector-exact-equal?
  MetalGpuCapability.)

(def +mtl-cap-op-words+ 32)

(def (mtl-cap-available?) => :boolean
  (let ((b (c-kont-mtl-cap-buf-alloc 16)))
    (if (fx>= b 0)
      (begin (c-kont-mtl-cap-release 0 b) #t)
      #f)))

(def (mtl-cap-compile-pso! (msl-src : :string) (fn-name : :string)) => :fixnum
  (let ((id (c-kont-mtl-cap-compile-pso msl-src fn-name)))
    (when (fx< id 0)
      (error "metal-objc-gpu capability compile-pso failed" fn-name id))
    id))

(def (mtl-cap-buf-alloc! (byte-len : :fixnum)) => :fixnum
  (let ((id (c-kont-mtl-cap-buf-alloc byte-len)))
    (when (fx< id 0)
      (error "metal-objc-gpu capability buf-alloc failed" byte-len id))
    id))

(def (mtl-cap-write-u8! (buf-id : :fixnum) (byte-off : :fixnum) (v : :u8vector)) => :void
  (let ((rc (c-kont-mtl-cap-buf-xfer buf-id byte-off v (u8vector-length v) 1)))
    (unless (fx= rc 1)
      (error "metal-objc-gpu capability write-u8 failed" buf-id rc))))

(def (mtl-cap-read-u8! (buf-id : :fixnum) (byte-off : :fixnum) (v : :u8vector)) => :void
  (let ((rc (c-kont-mtl-cap-buf-xfer buf-id byte-off v (u8vector-length v) 0)))
    (unless (fx= rc 1)
      (error "metal-objc-gpu capability read-u8 failed" buf-id rc))))

(def (mtl-cap-write-f32! (buf-id : :fixnum) (byte-off : :fixnum) (v : :f32vector)) => :void
  (let ((rc (c-kont-mtl-cap-buf-xfer buf-id byte-off v (fx* (f32vector-length v) 4) 1)))
    (unless (fx= rc 1)
      (error "metal-objc-gpu capability write-f32 failed" buf-id rc))))

(def (mtl-cap-read-f32! (buf-id : :fixnum) (byte-off : :fixnum) (v : :f32vector)) => :void
  (let ((rc (c-kont-mtl-cap-buf-xfer buf-id byte-off v (fx* (f32vector-length v) 4) 0)))
    (unless (fx= rc 1)
      (error "metal-objc-gpu capability read-f32 failed" buf-id rc))))

(def (mtl-cap-write-u32! (buf-id : :fixnum) (byte-off : :fixnum) (v : :u32vector)) => :void
  (let ((rc (c-kont-mtl-cap-buf-xfer buf-id byte-off v (fx* (u32vector-length v) 4) 1)))
    (unless (fx= rc 1)
      (error "metal-objc-gpu capability write-u32 failed" buf-id rc))))

(def (mtl-cap-read-u32! (buf-id : :fixnum) (byte-off : :fixnum) (v : :u32vector)) => :void
  (let ((rc (c-kont-mtl-cap-buf-xfer buf-id byte-off v (fx* (u32vector-length v) 4) 0)))
    (unless (fx= rc 1)
      (error "metal-objc-gpu capability read-u32 failed" buf-id rc))))

(def (mtl-cap-make-ops-buf (n-ops : :fixnum)) => :u32vector
  (make-u32vector (fx* n-ops +mtl-cap-op-words+) 0))

(def (mtl-cap-pack-op! (ops : :u32vector)
                       (op-idx : :fixnum)
                       (pso-id : :fixnum)
                       (buf-ids : :list)
                       (u32-scalars : :list)
                       (gx : :fixnum) (gy : :fixnum) (gz : :fixnum)
                       (tx : :fixnum) (ty : :fixnum) (tz : :fixnum)) => :void
  (let ((base (fx* op-idx +mtl-cap-op-words+))
        (nb   (length buf-ids))
        (ns   (length u32-scalars)))
    (when (or (fx> nb 12) (fx> ns 8))
      (error "metal-objc-gpu op exceeds max 12 buffers / 8 scalars" nb ns))
    (u32vector-set! ops (fx+ base 0) pso-id)
    (u32vector-set! ops (fx+ base 1) nb)
    (u32vector-set! ops (fx+ base 2) ns)
    (u32vector-set! ops (fx+ base 3) gx)
    (u32vector-set! ops (fx+ base 4) gy)
    (u32vector-set! ops (fx+ base 5) gz)
    (u32vector-set! ops (fx+ base 6) tx)
    (u32vector-set! ops (fx+ base 7) ty)
    (u32vector-set! ops (fx+ base 8) tz)
    (u32vector-set! ops (fx+ base 9) 0)
    (let blp ((rem buf-ids) (i 0))
      (unless (null? rem)
        (u32vector-set! ops (fx+ base (fx+ 10 i)) (car rem))
        (blp (cdr rem) (fx+ i 1))))
    (let slp ((rem u32-scalars) (i 0))
      (unless (null? rem)
        (u32vector-set! ops (fx+ base (fx+ 22 i)) (car rem))
        (slp (cdr rem) (fx+ i 1))))))

(def (mtl-cap-dispatch-batch! (ops : :u32vector) (n-ops : :fixnum) (iters : :fixnum)) => :fixnum
  (let ((ns (c-kont-mtl-cap-cb-dispatch-batch ops n-ops iters)))
    (when (<= ns 0)
      (error "metal-objc-gpu capability cb-dispatch-batch failed" n-ops iters ns))
    ns))

(def (mtl-cap-release-buf! (buf-id : :fixnum)) => :void
  (c-kont-mtl-cap-release 0 buf-id) (void))

(def (mtl-cap-release-pso! (pso-id : :fixnum)) => :void
  (c-kont-mtl-cap-release 1 pso-id) (void))

(def (mtl-cap-release-all!) => :void
  (c-kont-mtl-cap-release 2 0) (void))

(def (f32vector-0ulp-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0)) => :boolean
           (if (fx>= i n)
             #t
             (let ((va (f32vector-ref a i))
                   (vb (f32vector-ref b i)))
               (if (and (flfinite? va) (flfinite? vb) (fl= va vb))
                 (lp (fx+ i 1))
                 #f)))))))

(def (f32vector-max-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0 :- :fixnum) (m 0.0 :- :flonum)) => :flonum
      (if (fx>= i n)
        m
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d m) d m)))))))

(def (u32vector-exact-equal? (a : :u32vector) (b : :u32vector)) => :boolean
  (let ((n (u32vector-length a)))
    (and (fx= n (u32vector-length b))
         (let lp ((i 0)) => :boolean
           (if (fx>= i n)
             #t
             (if (fx= (u32vector-ref a i) (u32vector-ref b i))
               (lp (fx+ i 1))
               #f))))))

(.def (MetalGpuCapability. self)
  domain-id: 3
  domain-name: "metal-objc-gpu"
  generic-primitive-count: 5
  per-component-ffi-count: 0
  domain-semantics-in-c?: #f
  .available?:      mtl-cap-available?
  .compile-pso!:    mtl-cap-compile-pso!
  .buf-alloc!:      mtl-cap-buf-alloc!
  .write-u8!:       mtl-cap-write-u8!
  .read-u8!:        mtl-cap-read-u8!
  .write-f32!:      mtl-cap-write-f32!
  .read-f32!:       mtl-cap-read-f32!
  .write-u32!:      mtl-cap-write-u32!
  .read-u32!:       mtl-cap-read-u32!
  .make-ops-buf:    mtl-cap-make-ops-buf
  .pack-op!:        mtl-cap-pack-op!
  .dispatch-batch!: mtl-cap-dispatch-batch!
  .release-buf!:    mtl-cap-release-buf!
  .release-pso!:    mtl-cap-release-pso!
  .release-all!:    mtl-cap-release-all!)
