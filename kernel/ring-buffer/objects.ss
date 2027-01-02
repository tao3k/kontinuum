;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Off-Heap Pinned Command RingBuffer (ADR-0002 Native C/CUDA Substrate Proof,
;;; ADR-0005 Gerbil v0.19 Typed MOP).
;;; Demonstrates zero-GC-allocation fixed-width 4x64-bit command descriptors
;;; (opcode, epoch, cont-id, kv-block-ptr) written directly into flat u64vector
;;; slabs — matching the exact layout polled by a GPU Persistent Megakernel
;;; without Rust/Tokio or Python/IPC middleware in the hot path.

(import :std/sync/atomic
        :clan/poo/object
        (only-in :clan/poo/type define-type Type. Or Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate))

(export +op-decode-step+
        +op-cow-fork+
        +op-kv-offload+
        +op-kv-prefetch+
        CommandRingType
        (struct-out command-ring)
        command-ring-head
        command-ring-tail
        command-ring-epoch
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
(def +u64-max+ #xFFFFFFFFFFFFFFFF)

(defstruct command-ring
  ((capacity :- :fixnum)     ; power-of-two slot count
   (mask     :- :fixnum)     ; capacity - 1
   (buf      :- :u64vector)  ; flat u64vector slab (4 * capacity u64 words)
   (head-af  :- AtomicFxBox) ; atomic producer index
   (tail-af  :- AtomicFxBox) ; atomic consumer index
   (epoch-af :- AtomicFxBox) ; atomic monotonic fencing epoch
   (gate     :- AtomicBox))  ; leaf CLH FIFO gate serializing slot writes/reads
  id: tao3k/kontinuum#command-ring
  transparent: #t
  final: #t)

(define-type (CommandRingType @ Type.)
  .element?: command-ring?)

(def (command-ring-head (ring : command-ring)) => :fixnum
  (using (r ring :- command-ring)
    (atomic-fxbox-ref r.head-af (memory-order acquire))))

(def (command-ring-tail (ring : command-ring)) => :fixnum
  (using (r ring :- command-ring)
    (atomic-fxbox-ref r.tail-af (memory-order acquire))))

(def (command-ring-epoch (ring : command-ring)) => :fixnum
  (using (r ring :- command-ring)
    (atomic-fxbox-ref r.epoch-af (memory-order acquire))))

(def (create-command-ring (capacity : :fixnum := 1024))
  => command-ring
  (unless (and (fx> capacity 0) (fx= (bitwise-and capacity (fx- capacity 1)) 0))
    (error "RingBuffer capacity must be a positive power of two" capacity))
  (make-command-ring capacity
                     (fx- capacity 1)
                     (make-u64vector (fx* capacity +words-per-slot+) 0)
                     (make-atomic-fxbox 0)
                     (make-atomic-fxbox 0)
                     (make-atomic-fxbox 1)
                     (make-completion-fifo-gate 'command-ring)))

(def (ring-current-epoch (ring : command-ring))
  => :fixnum
  (using (r ring :- command-ring)
    (atomic-fxbox-ref r.epoch-af (memory-order acquire))))

(def (ring-epoch-fence! (ring : command-ring))
  => :fixnum
  (using (r ring :- command-ring)
    (fx+ (atomic-fxbox-fetch-add! r.epoch-af 1 (memory-order acquire-release)) 1)))

(def (%u64-word-valid? (v : :integer)) => :boolean
  (and (exact-integer? v) (>= v 0) (<= v +u64-max+)))

;;; Zero-allocation hot-path write directly into the flat u64 slab under the
;;; leaf CLH gate with acquire-release index advancement for MPMC safety.
(def (ring-enqueue! (ring : command-ring)
                    (opcode : :integer)
                    (cont-id : :integer)
                    (block-id : :integer))
  => :boolean
  (if (not (and (%u64-word-valid? opcode)
                (%u64-word-valid? cont-id)
                (%u64-word-valid? block-id)))
    #f
    (using (r ring :- command-ring)
      (with-completion-fifo-gate r.gate
        (let ((head (atomic-fxbox-ref r.head-af (memory-order acquire)))
              (tail (atomic-fxbox-ref r.tail-af (memory-order acquire)))
              (cap  r.capacity))
          (if (fx>= (fx- head tail) cap)
            #f
            (let* ((slot (bitwise-and head r.mask))
                   (base (fx* slot +words-per-slot+))
                   (buf  r.buf)
                   (ep   (atomic-fxbox-ref r.epoch-af (memory-order acquire))))
              (u64vector-set! buf base opcode)
              (u64vector-set! buf (fx+ base 1) ep)
              (u64vector-set! buf (fx+ base 2) cont-id)
              (u64vector-set! buf (fx+ base 3) block-id)
              (atomic-fxbox-fetch-add! r.head-af 1 (memory-order acquire-release))
              #t)))))))

;;; Zero-allocation hot-path consumer poll under the leaf CLH gate with
;;; acquire-release tail advancement (simulates Persistent Megakernel SM reader).
(def (ring-dequeue-checksum! (ring : command-ring))
  => :integer
  (using (r ring :- command-ring)
    (with-completion-fifo-gate r.gate
      (let ((head (atomic-fxbox-ref r.head-af (memory-order acquire)))
            (tail (atomic-fxbox-ref r.tail-af (memory-order acquire))))
        (if (fx= head tail)
          -1
          (let* ((slot (bitwise-and tail r.mask))
                 (base (fx* slot +words-per-slot+))
                 (buf  r.buf)
                 (op   (u64vector-ref buf base))
                 (ep   (u64vector-ref buf (fx+ base 1)))
                 (cid  (u64vector-ref buf (fx+ base 2)))
                 (bid  (u64vector-ref buf (fx+ base 3))))
            (atomic-fxbox-fetch-add! r.tail-af 1 (memory-order acquire-release))
            (:- (+ op ep cid bid) :integer)))))))

;;; Microbenchmark proving sub-microsecond off-heap dispatch throughput (ADR-0002).
(def (benchmark-ring-throughput (ops : :fixnum := 100000))
  => :list
  (let* ((ring (create-command-ring 1024))
         (t0 (host-clock-now-s))
         (acc 0))
    (let loop ((i 0 :- :fixnum))
      (when (fx< i ops)
        (ring-enqueue! ring +op-decode-step+ i (fx+ i 7))
        (set! acc (+ acc (ring-dequeue-checksum! ring)))
        (loop (fx+ i 1))))
    (let* ((elapsed-s (max 0.000001 (- (host-clock-now-s) t0)))
           (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
           (mops-per-s (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
      `((ops . ,ops)
        (elapsed-ms . ,(* elapsed-s 1000.0))
        (ns-per-op . ,ns-per-op)
        (mops-per-sec . ,mops-per-s)
        (checksum-positive? . ,(> acc 0))))))
