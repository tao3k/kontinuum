;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme IEEE-754 Binary Codec & Parallel N-Gram PLE Gatherer
;;; (`runtime/wavefront/ple-host-gather.ss`).
;;;
;;; Replaces C `kont_mg_ple_gather_host` (`metal_graph_store.m`): reads cold
;;; host-only PLE lookup rows directly from the multi-shard GGUF file via
;;; dedicated per-worker read-only Scheme ports (`W = 8` parallel QD on batch
;;; prefill, zero mutex contention, zero `flexpt` via 65536-entry IEEE-754
;;; `f16->f32` LUT) and decodes `IQ4_NL` / `Q4_1` / `Q5_0` / `Q4_0` / `Q8_0` /
;;; `BF16` / `F16` / `F32` bit-exact to 0-ULP in pure Gerbil Scheme.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u16-le u8-ref-u32-le u8-ref-f32-le)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-open-input-file)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-close-input! host-port-read-subu8vector!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn host-thread-join!)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store)

(export
  f32->u32-bits
  f16-u16->f32
  bf16-u16->f32
  (struct-out ple-host-state)
  make-ple-host-binding
  ple-host-binding-close!
  ple-parallel-batch-admissible?
  ple-gather-slot!
  ple-gather-batch!)

(declare (block) (standard-bindings) (extended-bindings))

;; Exact IEEE-754 float32 bit encoding in pure Scheme (0-ULP round-to-nearest-even).
(def (f32->u32-bits x)
  (let ((v (exact->inexact x)))
    (cond
      ((fl= v 0.0) (if (fl< (fl/ 1.0 v) 0.0) #x80000000 0))
      ((not (flfinite? v))
       (cond ((flnan? v) #x7FC00000)
             ((fl< v 0.0) #xFF800000)
             (else #x7F800000)))
      (else
       (let* ((sign (if (fl< v 0.0) #x80000000 0))
              (a    (flabs v))
              (e0   (inexact->exact (flfloor (fl/ (fllog a) (fllog 2.0))))))
         (let adj ((e e0))
           (let ((p (flexpt 2.0 (exact->inexact e))))
             (cond
               ((fl>= a (fl* 2.0 p)) (adj (+ e 1)))
               ((fl< a p)            (adj (- e 1)))
               ((< (+ e 127) 1)
                (let ((mant (inexact->exact (flround (fl* a (flexpt 2.0 149.0))))))
                  (bitwise-ior sign (min #x007FFFFF (max 0 mant)))))
               ((>= (+ e 127) 255)
                (bitwise-ior sign #x7F800000))
               (else
                (let* ((frac (fl- (fl/ a p) 1.0))
                       (mant (inexact->exact (flround (fl* frac 8388608.0)))))
                  (if (>= mant 8388608)
                    (let ((e2 (+ e 128)))
                      (if (>= e2 255) (bitwise-ior sign #x7F800000)
                        (bitwise-ior sign (arithmetic-shift e2 23))))
                    (bitwise-ior sign (arithmetic-shift (+ e 127) 23) mant))))))))))))

(def (%f16-u16->f32-slow (u16 : :fixnum)) => :flonum
  (let* ((sign (if (fx= (fxand u16 #x8000) 0) 1.0 -1.0))
         (exp  (fxand (fxarithmetic-shift-right u16 10) #x1F))
         (mant (fxand u16 #x3FF)))
    (cond
      ((fx= exp 0)
       (if (fx= mant 0) (fl* sign 0.0)
         (fl* sign (fl* (exact->inexact mant) (flexpt 2.0 -24.0)))))
      ((fx= exp 31)
       (if (fx= mant 0) (fl* sign +inf.0) +nan.0))
      (else
       (fl* sign (fl* (fl+ 1.0 (fl/ (exact->inexact mant) 1024.0))
                      (flexpt 2.0 (exact->inexact (fx- exp 15)))))))))

;; 65536-entry 0-ULP IEEE-754 f16 -> f32 LUT (`256 KiB`, initialized once lazily).
(def *f16-lut-box* (make-atomic-box #f))
(def (%ensure-f16-lut) => :f32vector
  (let ((cur (atomic-box-ref *f16-lut-box* (memory-order acquire))))
    (if (f32vector? cur)
      (:- cur :f32vector)
      (let ((lut (make-f32vector 65536 0.0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 65536))
          (f32vector-set! lut i (%f16-u16->f32-slow i)))
        (atomic-box-set! *f16-lut-box* lut (memory-order release))
        lut))))

(def (f16-u16->f32 u16)
  (f32vector-ref (%ensure-f16-lut) (fxand u16 #xFFFF)))

(def (bf16-u16->f32 u16)
  (let* ((sign (if (fx= (fxand u16 #x8000) 0) 1.0 -1.0))
         (exp  (fxand (fxarithmetic-shift-right u16 7) #xFF))
         (mant (fxand u16 #x7F)))
    (cond
      ((fx= exp 0)
       (if (fx= mant 0) (fl* sign 0.0)
         (fl* sign (fl* (exact->inexact mant) (flexpt 2.0 -133.0)))))
      ((fx= exp 255) (if (fx= mant 0) (fl* sign +inf.0) +nan.0))
      (else
       (fl* sign (fl* (fl+ 1.0 (fl/ (exact->inexact mant) 128.0))
                      (flexpt 2.0 (exact->inexact (fx- exp 127)))))))))

(def +iq4-nl-f32-lut+
  (f32vector -127.0 -104.0 -83.0 -65.0 -49.0 -35.0 -22.0 -10.0
                1.0   13.0  25.0  38.0  53.0  69.0  89.0 113.0))
(def +u4-f32-lut+
  (f32vector 0.0 1.0 2.0 3.0 4.0 5.0 6.0 7.0 8.0 9.0 10.0 11.0 12.0 13.0 14.0 15.0))
(def +s4-f32-lut+
  (f32vector -8.0 -7.0 -6.0 -5.0 -4.0 -3.0 -2.0 -1.0 0.0 1.0 2.0 3.0 4.0 5.0 6.0 7.0))

(def +ple-io-workers+ 8)
(def +ple-parallel-min-batch+ 32)

;; Lean-bound predicate: parallel batch PLE gather is admissible iff `n >= min_batch`,
;; worker count `w in [1, 8]`, `n-heads > 0`, `rbytes > 0`, and dedicated read-only ports are open.
(def (ple-parallel-batch-admissible? (n : :fixnum) (n-workers : :fixnum)
                                     (n-heads : :fixnum) (rbytes : :fixnum)
                                     (ports-ready? : :boolean)) => :boolean
  (and ports-ready?
       (fx>= n +ple-parallel-min-batch+)
       (fx>= n-workers 1) (fx<= n-workers +ple-io-workers+)
       (fx> n-heads 0) (fx> rbytes 0)))

(defstruct ple-host-state
  (tensor-name target-buf-id n-heads head-dim ggml-type vocab-rows row-bytes
   eos-id mults head-vsizes head-offsets
   x-tm1 x-tm2 saved-x-tm1 saved-x-tm2 wave-x-tm1 wave-x-tm2
   row-u8 out-f32
   tensor-abs-off tensor-n-bytes io-ports io-bufs)
  transparent: #t)

(def (make-ple-host-binding store tensor-name target-buf n-heads head-dim
                            eos-id params-u64 max-batch)
  (let ((info5 (gguf-mmap-store-tensor-info store tensor-name)))
    (if (not info5)
      #f
      (let-values (((spath abs-off _gt tnbytes) (gguf-mmap-store-tensor-span store tensor-name)))
        (let* ((gt     (u64vector-ref info5 0))
               (ne0    (u64vector-ref info5 1))
               (vrows  (u64vector-ref info5 2))
               (rbytes (cond ((or (= gt 20) (= gt 2)) (* (arithmetic-shift ne0 -5) 18))
                             ((= gt 3)                (* (arithmetic-shift ne0 -5) 20))
                             ((= gt 6)                (* (arithmetic-shift ne0 -5) 22))
                             ((= gt 8)                (* (arithmetic-shift ne0 -5) 34))
                             ((or (= gt 30) (= gt 1)) (* ne0 2))
                             (else (* ne0 4))))
               (mults  (make-u64vector 3 0))
               (vsizes (make-u64vector n-heads 0))
               (offs   (make-u64vector n-heads 0))
               (ports  (make-vector +ple-io-workers+ #f))
               (bufs   (make-vector +ple-io-workers+ #f)))
          (%ensure-f16-lut)
          (do ((i 0 (fx+ i 1))) ((fx>= i 3))
            (u64vector-set! mults i (u64vector-ref params-u64 i)))
          (let lp ((h 0) (acc 0))
            (when (fx< h n-heads)
              (let ((sz (u64vector-ref params-u64 (fx+ 3 h))))
                (u64vector-set! vsizes h sz)
                (u64vector-set! offs h acc)
                (lp (fx+ h 1) (+ acc sz)))))
          (when (string? spath)
            (do ((w 0 (fx+ w 1))) ((fx>= w +ple-io-workers+))
              (vector-set! bufs w (make-u8vector (fxmax 1 rbytes) 0))
              (with-catch
                (lambda (_e) (vector-set! ports w #f))
                (lambda () (vector-set! ports w (host-storage-open-input-file spath))))))
          (make-ple-host-state
            tensor-name target-buf n-heads head-dim gt vrows rbytes
            eos-id mults vsizes offs
            eos-id eos-id eos-id eos-id eos-id eos-id
            (make-u8vector (fxmax 1 rbytes) 0)
            (make-f32vector (fx* max-batch (fx* n-heads head-dim)) 0.0)
            abs-off tnbytes ports bufs))))))

(def (ple-host-binding-close! ple) => :void
  (when (ple-host-state? ple)
    (let ((ports (ple-host-state-io-ports ple)))
      (when (vector? ports)
        (do ((w 0 (fx+ w 1))) ((fx>= w (vector-length ports)))
          (let ((p (vector-ref ports w)))
            (when p
              (with-catch (lambda (_e) (void)) (lambda () (host-port-close-input! p)))
              (vector-set! ports w #f)))))))
  (void))

(def (%ple-read-port-exact! port abs-off buf (len : :fixnum)) => :boolean
  (input-port-byte-position port abs-off)
  (let lp ((got 0))
    (if (fx>= got len)
      #t
      (let ((n (host-port-read-subu8vector! buf got len port)))
        (if (or (not (fixnum? n)) (fx<= n 0))
          #f
          (lp (fx+ got n)))))))

(def (%ple-decode-row! (gt : :fixnum) (hd : :fixnum) (row-u8 : :u8vector)
                       (out-f32 : :f32vector) (base : :fixnum) (f16-lut : :f32vector)) => :void
  (cond
    ((fx= gt 3) ;; Q4_1 (20B / 32 weights: f16 d, f16 m, 16B qs) — Qwen4-35B primary PLE dtype!
     (let ((nb (fxarithmetic-shift-right hd 5)))
       (do ((b 0 (fx+ b 1))) ((fx>= b nb))
         (let* ((bp (fx* b 20))
                (d  (f32vector-ref f16-lut (fxior (u8vector-ref row-u8 bp)
                                                  (fxarithmetic-shift-left (u8vector-ref row-u8 (fx+ bp 1)) 8))))
                (m  (f32vector-ref f16-lut (fxior (u8vector-ref row-u8 (fx+ bp 2))
                                                  (fxarithmetic-shift-left (u8vector-ref row-u8 (fx+ bp 3)) 8))))
                (ob (fx+ base (fxarithmetic-shift-left b 5)))
                (qp (fx+ bp 4)))
           (do ((j 0 (fx+ j 1))) ((fx>= j 16))
             (let ((q (u8vector-ref row-u8 (fx+ qp j))))
               (f32vector-set! out-f32 (fx+ ob j)
                               (fl+ (fl* d (f32vector-ref +u4-f32-lut+ (fxand q #xF))) m))
               (f32vector-set! out-f32 (fx+ ob (fx+ j 16))
                               (fl+ (fl* d (f32vector-ref +u4-f32-lut+ (fxarithmetic-shift-right q 4))) m))))))))
    ((fx= gt 20) ;; IQ4_NL (18B / 32 weights)
     (let ((nb (fxarithmetic-shift-right hd 5)))
       (do ((b 0 (fx+ b 1))) ((fx>= b nb))
         (let* ((bp (fx* b 18))
                (d  (f32vector-ref f16-lut (fxior (u8vector-ref row-u8 bp)
                                                  (fxarithmetic-shift-left (u8vector-ref row-u8 (fx+ bp 1)) 8))))
                (ob (fx+ base (fxarithmetic-shift-left b 5)))
                (qp (fx+ bp 2)))
           (do ((j 0 (fx+ j 1))) ((fx>= j 16))
             (let ((q (u8vector-ref row-u8 (fx+ qp j))))
               (f32vector-set! out-f32 (fx+ ob j)
                               (fl* d (f32vector-ref +iq4-nl-f32-lut+ (fxand q #xF))))
               (f32vector-set! out-f32 (fx+ ob (fx+ j 16))
                               (fl* d (f32vector-ref +iq4-nl-f32-lut+ (fxarithmetic-shift-right q 4))))))))))
    ((fx= gt 2) ;; Q4_0 (18B / 32 weights)
     (let ((nb (fxarithmetic-shift-right hd 5)))
       (do ((b 0 (fx+ b 1))) ((fx>= b nb))
         (let* ((bp (fx* b 18))
                (d  (f32vector-ref f16-lut (fxior (u8vector-ref row-u8 bp)
                                                  (fxarithmetic-shift-left (u8vector-ref row-u8 (fx+ bp 1)) 8))))
                (ob (fx+ base (fxarithmetic-shift-left b 5)))
                (qp (fx+ bp 2)))
           (do ((j 0 (fx+ j 1))) ((fx>= j 16))
             (let ((q (u8vector-ref row-u8 (fx+ qp j))))
               (f32vector-set! out-f32 (fx+ ob j)
                               (fl* d (f32vector-ref +s4-f32-lut+ (fxand q #xF))))
               (f32vector-set! out-f32 (fx+ ob (fx+ j 16))
                               (fl* d (f32vector-ref +s4-f32-lut+ (fxarithmetic-shift-right q 4))))))))))
    ((fx= gt 6) ;; Q5_0 (22B / 32 weights)
     (let ((nb (fxarithmetic-shift-right hd 5)))
       (do ((b 0 (fx+ b 1))) ((fx>= b nb))
         (let* ((bp (fx* b 22))
                (d  (f32vector-ref f16-lut (fxior (u8vector-ref row-u8 bp)
                                                  (fxarithmetic-shift-left (u8vector-ref row-u8 (fx+ bp 1)) 8))))
                (qh (u8-ref-u32-le row-u8 (fx+ bp 2)))
                (ob (fx+ base (fxarithmetic-shift-left b 5))))
           (do ((j 0 (fx+ j 1))) ((fx>= j 16))
             (let* ((q   (u8vector-ref row-u8 (fx+ bp (fx+ 6 j))))
                    (xh0 (fxarithmetic-shift-left (bitwise-and (arithmetic-shift qh (fx- j)) 1) 4))
                    (xh1 (fxarithmetic-shift-left (bitwise-and (arithmetic-shift qh (fx- (fx+ j 16))) 1) 4))
                    (v0  (fx- (fxior (fxand q #xF) xh0) 16))
                    (v1  (fx- (fxior (fxarithmetic-shift-right q 4) xh1) 16)))
               (f32vector-set! out-f32 (fx+ ob j) (fl* d (exact->inexact v0)))
               (f32vector-set! out-f32 (fx+ ob (fx+ j 16)) (fl* d (exact->inexact v1)))))))))
    ((fx= gt 8) ;; Q8_0 (34B / 32 weights)
     (let ((nb (fxarithmetic-shift-right hd 5)))
       (do ((b 0 (fx+ b 1))) ((fx>= b nb))
         (let* ((bp (fx* b 34))
                (d  (f32vector-ref f16-lut (fxior (u8vector-ref row-u8 bp)
                                                  (fxarithmetic-shift-left (u8vector-ref row-u8 (fx+ bp 1)) 8))))
                (ob (fx+ base (fxarithmetic-shift-left b 5)))
                (qp (fx+ bp 2)))
           (do ((j 0 (fx+ j 1))) ((fx>= j 32))
             (let* ((raw (u8vector-ref row-u8 (fx+ qp j)))
                    (s8  (if (fx>= raw 128) (fx- raw 256) raw)))
               (f32vector-set! out-f32 (fx+ ob j) (fl* d (exact->inexact s8)))))))))
    ((fx= gt 0) ;; F32
     (do ((j 0 (fx+ j 1))) ((fx>= j hd))
       (f32vector-set! out-f32 (fx+ base j) (u8-ref-f32-le row-u8 (fx* 4 j)))))
    ((fx= gt 30) ;; BF16
     (do ((j 0 (fx+ j 1))) ((fx>= j hd))
       (f32vector-set! out-f32 (fx+ base j) (bf16-u16->f32 (u8-ref-u16-le row-u8 (fx* 2 j))))))
    (else ;; F16
     (do ((j 0 (fx+ j 1))) ((fx>= j hd))
       (f32vector-set! out-f32 (fx+ base j) (f32vector-ref f16-lut (u8-ref-u16-le row-u8 (fx* 2 j)))))))
  (void))

(def (%ple-gather-triple! store ple s0 s1 s2 out-f32 (out-off : :fixnum) port row-u8 (f16-lut : :f32vector)) => :void
  (let* ((n-h    (ple-host-state-n-heads ple))
         (hd     (ple-host-state-head-dim ple))
         (H      (fx* n-h hd))
         (vrows  (ple-host-state-vocab-rows ple))
         (tname  (ple-host-state-tensor-name ple))
         (rbytes (ple-host-state-row-bytes ple))
         (gt     (ple-host-state-ggml-type ple))
         (mults  (ple-host-state-mults ple))
         (vsizes (ple-host-state-head-vsizes ple))
         (offs   (ple-host-state-head-offsets ple))
         (aoff   (ple-host-state-tensor-abs-off ple))
         (mask64 #xFFFFFFFFFFFFFFFF))
    (if (= vrows 0)
      (do ((i 0 (fx+ i 1))) ((fx>= i H)) (f32vector-set! out-f32 (fx+ out-off i) 0.0))
      (let* ((m0   (u64vector-ref mults 0))
             (m1   (u64vector-ref mults 1))
             (m2   (u64vector-ref mults 2))
             (mix2 (bitwise-xor (bitwise-and (* s0 m0) mask64)
                                (bitwise-and (* s1 m1) mask64)))
             (mix3 (bitwise-xor mix2 (bitwise-and (* s2 m2) mask64)))
             (half (fxarithmetic-shift-right n-h 1)))
        (do ((h 0 (fx+ h 1))) ((fx>= h n-h))
          (let* ((m    (if (fx< h half) mix2 mix3))
                 (hsz  (u64vector-ref vsizes h))
                 (r0   (if (> hsz 0) (+ (modulo m hsz) (u64vector-ref offs h)) 0))
                 (r    (if (>= r0 vrows) (modulo r0 vrows) r0))
                 (base (fx+ out-off (fx* h hd)))
                 (boff (* r rbytes)))
            (if port
              (%ple-read-port-exact! port (+ aoff boff) row-u8 rbytes)
              (gguf-mmap-store-read-bytes! store tname boff row-u8 rbytes))
            (%ple-decode-row! gt hd row-u8 out-f32 base f16-lut))))))
  (void))

(def (ple-gather-slot! store ple tok out-f32 out-off)
  (let* ((eos (ple-host-state-eos-id ple))
         (x1  (ple-host-state-x-tm1 ple))
         (x2  (ple-host-state-x-tm2 ple))
         (s0  (if (< tok 0) eos tok))
         (s1  (if (or (< x1 0) (= x1 eos)) eos x1))
         (s2  (if (or (= s1 eos) (< x2 0) (= x2 eos)) eos x2))
         (pts (ple-host-state-io-ports ple))
         (p0  (and (vector? pts) (vector-ref pts 0))))
    (%ple-gather-triple! store ple s0 s1 s2 out-f32 out-off p0
                         (ple-host-state-row-u8 ple) (%ensure-f16-lut))))

;; Parallel QD=8 bit-exact batch PLE gather:
;;   1. Deterministic O(n) sequential N-gram state pass computes exact `(s0, s1, s2)` for every
;;      slot `0..n-1` and records final `(wave-x-tm1, wave-x-tm2)` without mutating `(x-tm1, x-tm2)`.
;;   2. For `n >= 32` with open per-worker ports, `W = 8` SMP workers concurrently read & decode
;;      disjoint token ranges `[lo, hi)` into disjoint `out-f32` slices (zero races, 0-ULP exact!).
(def (ple-gather-batch! store ple (toks-s32 : :s32vector) (n : :fixnum)
                        (out-f32 : :f32vector) (stride-f : :fixnum)) => :void
  (when (fx> n 0)
    (let* ((eos     (ple-host-state-eos-id ple))
           (orig1   (ple-host-state-x-tm1 ple))
           (orig2   (ple-host-state-x-tm2 ple))
           (f16-lut (%ensure-f16-lut))
           (pts     (ple-host-state-io-ports ple))
           (bufs    (ple-host-state-io-bufs ple))
           (n-open  (if (vector? pts)
                      (let lp ((w 0) (c 0))
                        (if (fx>= w (vector-length pts)) c
                          (lp (fx+ w 1) (if (vector-ref pts w) (fx+ c 1) c))))
                      0))
           (s0v     (make-s32vector n 0))
           (s1v     (make-s32vector n 0))
           (s2v     (make-s32vector n 0)))
      ;; Pass 1: Strict sequential N-gram recurrence `(x1, x2)` -> `(s0v[b], s1v[b], s2v[b])`
      (let lp ((b 0) (x1 orig1) (x2 orig2))
        (if (fx>= b n)
          (begin
            (set! (ple-host-state-wave-x-tm1 ple) x1)
            (set! (ple-host-state-wave-x-tm2 ple) x2))
          (let* ((tk (s32vector-ref toks-s32 b))
                 (s0 (if (fx< tk 0) eos tk))
                 (s1 (if (or (fx< x1 0) (fx= x1 eos)) eos x1))
                 (s2 (if (or (fx= s1 eos) (fx< x2 0) (fx= x2 eos)) eos x2)))
            (s32vector-set! s0v b s0)
            (s32vector-set! s1v b s1)
            (s32vector-set! s2v b s2)
            (lp (fx+ b 1) tk x1))))
      ;; Pass 2: Parallel QD=8 gather for prefill (`n >= 32`) or zero-alloc inline for decode (`n < 32`)
      (if (ple-parallel-batch-admissible?
            n n-open (ple-host-state-n-heads ple) (ple-host-state-row-bytes ple) (fx= n-open +ple-io-workers+))
        (let* ((nw    (fxmin +ple-io-workers+ (fxmax 1 (fxquotient n 4))))
               (chunk (fxquotient (fx+ n (fx- nw 1)) nw))
               (ths   '()))
          (do ((w 1 (fx+ w 1))) ((fx>= w nw))
            (let* ((lo (fx* w chunk))
                   (hi (fxmin n (fx+ lo chunk)))
                   (pw (vector-ref pts w))
                   (bw (vector-ref bufs w)))
              (when (fx< lo hi)
                (set! ths
                  (cons (host-thread-spawn
                          (lambda ()
                            (do ((b lo (fx+ b 1))) ((fx>= b hi))
                              (%ple-gather-triple!
                                store ple (s32vector-ref s0v b) (s32vector-ref s1v b) (s32vector-ref s2v b)
                                out-f32 (fx* b stride-f) pw bw f16-lut))))
                        ths)))))
          ;; Worker 0 runs on caller thread (zero extra spawn latency)
          (let ((hi0 (fxmin n chunk))
                (p0  (vector-ref pts 0))
                (b0  (vector-ref bufs 0)))
            (do ((b 0 (fx+ b 1))) ((fx>= b hi0))
              (%ple-gather-triple!
                store ple (s32vector-ref s0v b) (s32vector-ref s1v b) (s32vector-ref s2v b)
                out-f32 (fx* b stride-f) p0 b0 f16-lut)))
          (for-each host-thread-join! ths))
        (let ((p0 (and (vector? pts) (vector-ref pts 0)))
              (b0 (ple-host-state-row-u8 ple)))
          (do ((b 0 (fx+ b 1))) ((fx>= b n))
            (%ple-gather-triple!
              store ple (s32vector-ref s0v b) (s32vector-ref s1v b) (s32vector-ref s2v b)
              out-f32 (fx* b stride-f) p0 b0 f16-lut))))))
  (void))
