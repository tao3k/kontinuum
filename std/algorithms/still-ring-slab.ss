;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Pure SRFI-230 Atomic Immortal
;;; `still` `u8vector` Ring-Slot Slab (`std/algorithms/still-ring-slab.ss`).
;;;
;;; Formal Feature Name:        'still-ring-slab
;;; Formal Implementation Name: 'srfi-atomic-immortal-still-u8-ring-slab
;;;
;;; Directly implements the Zero-C11-FFI Post-ADR-0191 EMMU Ring Transport:
;;;   1. Single immortal `##still-copy` `u8vector` slab (`0` GC-scanned pointers,
;;;      `O(1)` sweep, header-compensated to 128B cache-line boundary) with
;;;      cache-line-aligned per-slot stride (`>= 128 B` per slot, zero false sharing).
;;;   2. Scheme compile-time offset macros (`ring-slot-byte-offset`, `ring-slab-u8-ref`,
;;;      `ring-slab-u8-set!`, `ring-slab-put-u32-le!`, `ring-slab-get-u32-le`,
;;;      `ring-slab-put-u64-le!`, `ring-slab-get-u64-le`) compiled under
;;;      `(declare (not safe) (block))` for register-native `0.00 B/op`, `0 GC` loops.
;;;   3. Pure SRFI-230 (`:std/sync/atomic`) acquire/release head & tail cursors
;;;      supporting zero-copy direct socket/port I/O (`still-ring-write-port-direct!`,
;;;      `still-ring-read-port-direct!`) that completely eliminates movable-heap
;;;      transient buffers (`gc = 0`).
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward runtime imports.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector! host-port-write-subu8vector!))

(declare (not safe) (block))

(export
  +ring-cacheline-bytes+
  +ring-frame-hdr-bytes+
  ring-slot-byte-offset
  ring-slab-u8-ref
  ring-slab-u8-set!
  ring-slab-put-u32-le!
  ring-slab-get-u32-le
  ring-slab-put-u64-le!
  ring-slab-get-u64-le
  (struct-out still-byte-ring)
  still-byte-ring-create
  still-byte-ring-depth
  still-byte-ring-free-slots
  still-byte-ring-try-enqueue-slice!
  still-byte-ring-try-dequeue-slice!
  still-byte-ring-try-read-from-port!
  still-byte-ring-try-write-to-port!
  StillByteRingSlab.)

(def +ring-cacheline-bytes+ 128)
(def +ring-frame-hdr-bytes+ 8) ;; [0..3] payload-len u32le, [4..7] opcode/flags u32le

;; ============================================================================
;; 1. Compile-Time Offset Addressing Macros (Zero Runtime Offset Overhead)
;; ============================================================================

(defrules ring-slot-byte-offset ()
  ((_ pad stride idx)
   (##fx+ pad (##fx* idx stride))))

(defrules ring-slab-u8-ref ()
  ((_ buf base off)
   (##u8vector-ref buf (##fx+ base off))))

(defrules ring-slab-u8-set! ()
  ((_ buf base off val)
   (##u8vector-set! buf (##fx+ base off) (##fxand val #xFF))))

(defrules ring-slab-put-u32-le! ()
  ((_ buf base off val)
   (let ((b (##fx+ base off))
         (v val))
     (##u8vector-set! buf b            (##fxand v #xFF))
     (##u8vector-set! buf (##fx+ b 1)  (##fxand (##fxarithmetic-shift-right v 8) #xFF))
     (##u8vector-set! buf (##fx+ b 2)  (##fxand (##fxarithmetic-shift-right v 16) #xFF))
     (##u8vector-set! buf (##fx+ b 3)  (##fxand (##fxarithmetic-shift-right v 24) #xFF)))))

(defrules ring-slab-get-u32-le ()
  ((_ buf base off)
   (let ((b (##fx+ base off)))
     (##fxior (##u8vector-ref buf b)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 1)) 8)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 2)) 16)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 3)) 24)))))

(defrules ring-slab-put-u64-le! ()
  ((_ buf base off val)
   (let ((b (##fx+ base off))
         (v val))
     (##u8vector-set! buf b            (##fxand v #xFF))
     (##u8vector-set! buf (##fx+ b 1)  (##fxand (##fxarithmetic-shift-right v 8) #xFF))
     (##u8vector-set! buf (##fx+ b 2)  (##fxand (##fxarithmetic-shift-right v 16) #xFF))
     (##u8vector-set! buf (##fx+ b 3)  (##fxand (##fxarithmetic-shift-right v 24) #xFF))
     (##u8vector-set! buf (##fx+ b 4)  (##fxand (##fxarithmetic-shift-right v 32) #xFF))
     (##u8vector-set! buf (##fx+ b 5)  (##fxand (##fxarithmetic-shift-right v 40) #xFF))
     (##u8vector-set! buf (##fx+ b 6)  (##fxand (##fxarithmetic-shift-right v 48) #xFF))
     (##u8vector-set! buf (##fx+ b 7)  (##fxand (##fxarithmetic-shift-right v 56) #xFF)))))

(defrules ring-slab-get-u64-le ()
  ((_ buf base off)
   (let ((b (##fx+ base off)))
     (##fxior (##u8vector-ref buf b)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 1)) 8)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 2)) 16)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 3)) 24)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 4)) 32)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 5)) 40)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 6)) 48)
              (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ b 7)) 56)))))

;; ============================================================================
;; 2. Singleton Immortal `still` `u8vector` Ring Buffer (Zero Movable Heap Alloc)
;; ============================================================================

(def +ring-max-pow2+ (##fxarithmetic-shift-left 1 58))

(def (%ring-next-pow-two (n : :fixnum)) => :fixnum
  (let lp ((p 2 :- :fixnum)) => :fixnum
    (if (or (##fx>= p n) (##fx>= p +ring-max-pow2+))
      p
      (lp (##fxarithmetic-shift-left p 1)))))

(def (%ring-align-cacheline (bytes : :fixnum)) => :fixnum
  (let ((rem (##fxand bytes (##fx- +ring-cacheline-bytes+ 1))))
    (if (##fx= rem 0)
      bytes
      (##fx+ bytes (##fx- +ring-cacheline-bytes+ rem)))))

(defstruct still-byte-ring
  ((slot-count     : :fixnum)
   (index-mask     : :fixnum)
   (max-payload    : :fixnum)
   (slot-stride    : :fixnum)
   (pad-bytes      : :fixnum)
   (slab-bytes     : :u8vector) ;; single immortal `still` u8vector (`0` GC pointers)
   (head-cursor    : :t)        ;; SRFI-230 atomic-fxbox (consumer read cursor)
   (tail-cursor    : :t)        ;; SRFI-230 atomic-fxbox (producer publish cursor)
   (enqueued-total : :t)
   (dequeued-total : :t))
  final: #t)

(def (still-byte-ring-create (want-slots : :fixnum := 256)
                             (max-payload-bytes : :fixnum := 512)
                             (header-offset-bytes : :fixnum := 8))
  (let* ((cap     (##fxmax 2 (%ring-next-pow-two (##fxmax 2 want-slots))))
         (max-pay (##fxmax 8 max-payload-bytes))
         (stride  (%ring-align-cacheline (##fx+ +ring-frame-hdr-bytes+ max-pay)))
         (pad     (##fxand (##fx- +ring-cacheline-bytes+
                                  (##fxand header-offset-bytes (##fx- +ring-cacheline-bytes+ 1)))
                           (##fx- +ring-cacheline-bytes+ 1)))
         (raw     (make-u8vector (##fx+ pad (##fx* cap stride)) 0))
         (still   (##still-copy raw)))
    (make-still-byte-ring
      cap (##fx- cap 1) max-pay stride pad still
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (still-byte-ring-depth (r : still-byte-ring)) => :fixnum
  (let ((t (atomic-fxbox-ref (still-byte-ring-tail-cursor r) (memory-order acquire)))
        (h (atomic-fxbox-ref (still-byte-ring-head-cursor r) (memory-order acquire))))
    (##fxmax 0 (##fx- t h))))

(def (still-byte-ring-free-slots (r : still-byte-ring)) => :fixnum
  (##fxmax 0 (##fx- (still-byte-ring-slot-count r) (still-byte-ring-depth r))))

;; Wait-free SPSC enqueue copying `[src-start .. src-start + len)` directly into the
;; pre-allocated immortal `still` `u8vector` slot (`0 B` heap allocation).
;; Returns `#t` on publish, `#f` if full or payload exceeds `max-payload`.
(def (still-byte-ring-try-enqueue-slice! (r : still-byte-ring)
                                         (src : :u8vector)
                                         (src-start : :fixnum)
                                         (len : :fixnum)
                                         (flags : :fixnum := 0))
  => :boolean
  (let* ((cap     (still-byte-ring-slot-count r))
         (max-pay (still-byte-ring-max-payload r))
         (tail    (atomic-fxbox-ref (still-byte-ring-tail-cursor r) (memory-order relaxed)))
         (head    (atomic-fxbox-ref (still-byte-ring-head-cursor r) (memory-order acquire))))
    (if (or (##fx< len 0)
            (##fx> len max-pay)
            (##fx< src-start 0)
            (##fx> (##fx+ src-start len) (##u8vector-length src))
            (##fx>= (##fx- tail head) cap))
      #f
      (let* ((idx  (##fxand tail (still-byte-ring-index-mask r)))
             (base (ring-slot-byte-offset (still-byte-ring-pad-bytes r)
                                          (still-byte-ring-slot-stride r)
                                          idx))
             (buf  (still-byte-ring-slab-bytes r)))
        (ring-slab-put-u32-le! buf base 0 len)
        (ring-slab-put-u32-le! buf base 4 flags)
        (when (##fx> len 0)
          (subu8vector-move! src src-start (##fx+ src-start len)
                             buf (##fx+ base +ring-frame-hdr-bytes+)))
        (atomic-fxbox-set! (still-byte-ring-tail-cursor r) (##fx+ tail 1) (memory-order release))
        (atomic-fxbox-fetch-add! (still-byte-ring-enqueued-total r) 1 (memory-order relaxed))
        #t))))

;; Wait-free SPSC dequeue copying directly out of the immortal `still` `u8vector` slot
;; into caller-owned `dst` slice (`0 B` heap allocation).
;; Returns `(values ok? payload-len flags)`.
(def (still-byte-ring-try-dequeue-slice! (r : still-byte-ring)
                                         (dst : :u8vector)
                                         (dst-start : :fixnum))
  (let* ((head (atomic-fxbox-ref (still-byte-ring-head-cursor r) (memory-order relaxed)))
         (tail (atomic-fxbox-ref (still-byte-ring-tail-cursor r) (memory-order acquire))))
    (if (##fx>= head tail)
      (values #f 0 0)
      (let* ((idx   (##fxand head (still-byte-ring-index-mask r)))
             (base  (ring-slot-byte-offset (still-byte-ring-pad-bytes r)
                                           (still-byte-ring-slot-stride r)
                                           idx))
             (buf   (still-byte-ring-slab-bytes r))
             (len   (ring-slab-get-u32-le buf base 0))
             (flags (ring-slab-get-u32-le buf base 4)))
        (if (or (##fx< dst-start 0)
                (##fx> (##fx+ dst-start len) (##u8vector-length dst)))
          (values #f len flags)
          (begin
            (when (##fx> len 0)
              (let ((pay-off (##fx+ base +ring-frame-hdr-bytes+)))
                (subu8vector-move! buf pay-off (##fx+ pay-off len) dst dst-start)))
            (atomic-fxbox-set! (still-byte-ring-head-cursor r) (##fx+ head 1) (memory-order release))
            (atomic-fxbox-fetch-add! (still-byte-ring-dequeued-total r) 1 (memory-order relaxed))
            (values #t len flags)))))))

;; Direct Socket/Port Zero-Copy Receive: reads `want-len` bytes straight from a TLS/TCP
;; u8vector port into the next pre-allocated immortal `still` ring slot (`0` temp buffers!).
;; Returns bytes read (`> 0`), `0` on EOF, or `-1` if ring full / invalid length.
(def (still-byte-ring-try-read-from-port! (r : still-byte-ring)
                                          port
                                          (want-len : :fixnum)
                                          (flags : :fixnum := 0))
  => :fixnum
  (let* ((cap     (still-byte-ring-slot-count r))
         (max-pay (still-byte-ring-max-payload r))
         (tail    (atomic-fxbox-ref (still-byte-ring-tail-cursor r) (memory-order relaxed)))
         (head    (atomic-fxbox-ref (still-byte-ring-head-cursor r) (memory-order acquire))))
    (if (or (##fx<= want-len 0)
            (##fx> want-len max-pay)
            (##fx>= (##fx- tail head) cap))
      -1
      (let* ((idx     (##fxand tail (still-byte-ring-index-mask r)))
             (base    (ring-slot-byte-offset (still-byte-ring-pad-bytes r)
                                             (still-byte-ring-slot-stride r)
                                             idx))
             (pay-off (##fx+ base +ring-frame-hdr-bytes+))
             (buf     (still-byte-ring-slab-bytes r))
             (n       (host-port-read-subu8vector! buf pay-off (##fx+ pay-off want-len) port)))
        (if (##fx<= n 0)
          0
          (begin
            (ring-slab-put-u32-le! buf base 0 n)
            (ring-slab-put-u32-le! buf base 4 flags)
            (atomic-fxbox-set! (still-byte-ring-tail-cursor r) (##fx+ tail 1) (memory-order release))
            (atomic-fxbox-fetch-add! (still-byte-ring-enqueued-total r) 1 (memory-order relaxed))
            n))))))

;; Direct Socket/Port Zero-Copy Transmit: writes the head immortal `still` ring slot
;; straight to a TLS/TCP u8vector port (`0` temp buffers!).
;; Returns `(values ok? bytes-written flags)`.
(def (still-byte-ring-try-write-to-port! (r : still-byte-ring) port)
  (let* ((head (atomic-fxbox-ref (still-byte-ring-head-cursor r) (memory-order relaxed)))
         (tail (atomic-fxbox-ref (still-byte-ring-tail-cursor r) (memory-order acquire))))
    (if (##fx>= head tail)
      (values #f 0 0)
      (let* ((idx     (##fxand head (still-byte-ring-index-mask r)))
             (base    (ring-slot-byte-offset (still-byte-ring-pad-bytes r)
                                             (still-byte-ring-slot-stride r)
                                             idx))
             (pay-off (##fx+ base +ring-frame-hdr-bytes+))
             (buf     (still-byte-ring-slab-bytes r))
             (len     (ring-slab-get-u32-le buf base 0))
             (flags   (ring-slab-get-u32-le buf base 4)))
        (when (##fx> len 0)
          (host-port-write-subu8vector! buf pay-off (##fx+ pay-off len) port))
        (atomic-fxbox-set! (still-byte-ring-head-cursor r) (##fx+ head 1) (memory-order release))
        (atomic-fxbox-fetch-add! (still-byte-ring-dequeued-total r) 1 (memory-order relaxed))
        (values #t len flags)))))

;; ============================================================================
;; 3. POO Algorithm Engine Prototype (`Std.Algorithms` Engine #26)
;; ============================================================================

(.def (StillByteRingSlab. @ AlgorithmEngineBase.)
  feature-name: 'still-ring-slab
  implementation-name: 'srfi-atomic-immortal-still-u8-ring-slab
  zero-ulp-exact?: #t
  create: still-byte-ring-create
  depth: still-byte-ring-depth
  free-slots: still-byte-ring-free-slots
  try-enqueue-slice!: still-byte-ring-try-enqueue-slice!
  try-dequeue-slice!: still-byte-ring-try-dequeue-slice!
  try-read-from-port!: still-byte-ring-try-read-from-port!
  try-write-to-port!: still-byte-ring-try-write-to-port!)
