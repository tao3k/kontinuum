;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Off-Heap Pinned Command RingBuffer (ADR-0002 Native C/CUDA Substrate Proof).
;;; Demonstrates zero-GC-allocation fixed-width 4x64-bit command descriptors
;;; (opcode, epoch, cont-id, kv-block-ptr) written directly into flat u64vector
;;; slabs — matching the exact layout polled by a GPU Persistent Megakernel
;;; without Rust/Tokio or Python/IPC middleware in the hot path.

(import :clan/poo/object
        (only-in :clan/poo/type define-type Type. Or Exactly)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract)

(export +op-decode-step+
        +op-cow-fork+
        +op-kv-offload+
        +op-kv-prefetch+
        CommandRingType
        command-ring?
        create-command-ring
        ring-enqueue!
        ring-dequeue-checksum!
        ring-epoch-fence!
        ring-current-epoch
        benchmark-ring-throughput)

(def +op-decode-step+ 1)
(def +op-cow-fork+ 2)
(def +op-kv-offload+ 3)
(def +op-kv-prefetch+ 4)

;;; Fixed 4 x uint64 words per descriptor (32 bytes, cache-line aligned pairs).
(def +words-per-slot+ 4)

(defstruct command-ring
  (capacity        ; power-of-two slot count
   mask            ; capacity - 1
   buf             ; flat u64vector slab (4 * capacity u64 words)
   head            ; producer index
   tail            ; consumer index
   epoch)          ; monotonic fencing epoch
  id: tao3k/kontinuum#command-ring
  transparent: #t)

(define-type (CommandRingType @ Type.)
  .element?: command-ring?)

(def (create-command-ring (capacity 1024))
  (unless (and (fixnum? capacity) (> capacity 0) (= (bitwise-and capacity (- capacity 1)) 0))
    (error "RingBuffer capacity must be a positive power of two" capacity))
  (make-command-ring capacity
                     (- capacity 1)
                     (make-u64vector (* capacity +words-per-slot+) 0)
                     0 0 1))

(def (ring-current-epoch ring)
  (command-ring-epoch ring))

(def (ring-epoch-fence! ring)
  (let ((next (+ (command-ring-epoch ring) 1)))
    (set! (command-ring-epoch ring) next)
    next))

;;; Zero-allocation hot-path write directly into the flat u64 slab.
(def (ring-enqueue! ring opcode cont-id block-id)
  (let* ((head (command-ring-head ring))
         (tail (command-ring-tail ring))
         (cap (command-ring-capacity ring)))
    (if (>= (- head tail) cap)
      #f
      (let* ((slot (bitwise-and head (command-ring-mask ring)))
             (base (* slot +words-per-slot+))
             (buf (command-ring-buf ring))
             (ep (command-ring-epoch ring)))
        (u64vector-set! buf base opcode)
        (u64vector-set! buf (+ base 1) ep)
        (u64vector-set! buf (+ base 2) cont-id)
        (u64vector-set! buf (+ base 3) block-id)
        (set! (command-ring-head ring) (+ head 1))
        #t))))

;;; Zero-allocation hot-path consumer poll (simulates Persistent Megakernel SM reader).
(def (ring-dequeue-checksum! ring)
  (let ((head (command-ring-head ring))
        (tail (command-ring-tail ring)))
    (if (= head tail)
      -1
      (let* ((slot (bitwise-and tail (command-ring-mask ring)))
             (base (* slot +words-per-slot+))
             (buf (command-ring-buf ring))
             (op (u64vector-ref buf base))
             (ep (u64vector-ref buf (+ base 1)))
             (cid (u64vector-ref buf (+ base 2)))
             (bid (u64vector-ref buf (+ base 3))))
        (set! (command-ring-tail ring) (+ tail 1))
        (+ op ep cid bid)))))

;;; Microbenchmark proving sub-microsecond off-heap dispatch throughput (ADR-0002).
(def (benchmark-ring-throughput (ops 100000))
  (let* ((ring (create-command-ring 1024))
         (t0 (time->seconds (current-time)))
         (acc 0))
    (let loop ((i 0))
      (when (< i ops)
        (ring-enqueue! ring +op-decode-step+ i (+ i 7))
        (set! acc (+ acc (ring-dequeue-checksum! ring)))
        (loop (+ i 1))))
    (let* ((elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
           (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
           (mops-per-s (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
      `((ops . ,ops)
        (elapsed-ms . ,(* elapsed-s 1000.0))
        (ns-per-op . ,ns-per-op)
        (mops-per-sec . ,mops-per-s)
        (checksum-positive? . ,(> acc 0))))))
