;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0175: Native Scheme Epoch-Pinned Continuation Command Ring
;;; (`runtime/emmu-kv/epoch-continuation-ring.ss`).
;;;
;;; Completely replaces all 7 `c-kont-ring-*` FFI bindings (`csrc/ffi-arena.ss`)
;;; and deletes `kont_ring_*` from `csrc/core/arena.c` (zero legacy shims).
;;; Backed by flat unboxed `u64vector` slot storage and Gambit native fixnum
;;; power-of-2 bitmasking.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/substrate-capability
                 make-substrate-ring-capability
                 register-substrate-ring-capability!))

(export
  epoch-ring
  epoch-ring?
  epoch-ring-destroyed?
  epoch-ring-create
  epoch-ring-destroy!
  epoch-ring-enqueue!
  epoch-ring-dequeue-checksum!
  epoch-ring-dequeue-fresh-checksum!
  epoch-ring-fence-epoch!
  epoch-ring-current-epoch
  epoch-ring-bench)

(def +u64-max+ #xFFFFFFFFFFFFFFFF)
(def +epoch-ring-max-cap+ 1048576)

(defstruct epoch-ring
  (capacity mask mu head tail epoch slots closed? closed-b)
  final: #t)

(def (%valid-u64? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +u64-max+)))

(def (%with-ring-lock (r : epoch-ring) thunk)
  (with-completion-fifo-gate (epoch-ring-mu r) (thunk)))

(def (%pow2? (n : :fixnum)) => :boolean
  (and (fx> n 0) (fx= (fxand n (fx- n 1)) 0)))

(def (epoch-ring-create (capacity-pow2 : :fixnum))
  (if (or (not (%pow2? capacity-pow2))
          (fx> capacity-pow2 +epoch-ring-max-cap+))
    #f
    (make-epoch-ring
      capacity-pow2
      (fx- capacity-pow2 1)
      (make-completion-fifo-gate 'kont-epoch-ring)
      0
      0
      1
      (make-u64vector (fx* capacity-pow2 4) 0)
      #f
      (make-atomic-fxbox 0))))

(def (epoch-ring-destroyed? r) => :boolean
  (or (not (epoch-ring? r))
      (not (fx= (atomic-fxbox-ref (epoch-ring-closed-b r) (memory-order acquire)) 0))))

(def (%ring-closed-locked? (r : epoch-ring)) => :boolean
  (or (epoch-ring-closed? r)
      (not (fx= (atomic-fxbox-ref (epoch-ring-closed-b r) (memory-order acquire)) 0))))

(def (epoch-ring-destroy! r) => :void
  (when (and (epoch-ring? r)
             (fx= (atomic-fxbox-swap! (epoch-ring-closed-b r) 1 (memory-order acquire-release)) 0))
    (%with-ring-lock r
      (lambda ()
        (epoch-ring-closed?-set! r #t)
        (epoch-ring-head-set! r 0)
        (epoch-ring-tail-set! r 0)
        (let* ((slots (epoch-ring-slots r))
               (n     (u64vector-length slots)))
          (let lp ((i 0))
            (when (fx< i n)
              (u64vector-set! slots i 0)
              (lp (fx+ i 1))))))))
  (void))

(def (epoch-ring-enqueue! r opcode cont-id block-id)
  (if (or (epoch-ring-destroyed? r)
          (not (%valid-u64? opcode))
          (not (%valid-u64? cont-id))
          (not (%valid-u64? block-id)))
    0
    (%with-ring-lock r
      (lambda ()
        (if (%ring-closed-locked? r)
          0
          (let* ((head (epoch-ring-head r))
                 (tail (epoch-ring-tail r))
                 (cap  (epoch-ring-capacity r)))
            (if (>= (- head tail) cap)
              0
              (let* ((idx   (fxand (if (fixnum? head) head (bitwise-and head (epoch-ring-mask r)))
                                   (epoch-ring-mask r)))
                     (base  (fx* idx 4))
                     (slots (epoch-ring-slots r)))
                (u64vector-set! slots base opcode)
                (u64vector-set! slots (fx+ base 1) (epoch-ring-epoch r))
                (u64vector-set! slots (fx+ base 2) cont-id)
                (u64vector-set! slots (fx+ base 3) block-id)
                (epoch-ring-head-set! r (+ head 1))
                1))))))))

(def (epoch-ring-dequeue-checksum! r)
  (if (epoch-ring-destroyed? r)
    -1
    (%with-ring-lock r
      (lambda ()
        (if (%ring-closed-locked? r)
          -1
          (let ((head (epoch-ring-head r))
                (tail (epoch-ring-tail r)))
            (if (= head tail)
              -1
              (let* ((idx   (fxand (if (fixnum? tail) tail (bitwise-and tail (epoch-ring-mask r)))
                                   (epoch-ring-mask r)))
                     (base  (fx* idx 4))
                     (slots (epoch-ring-slots r))
                     (sum   (+ (u64vector-ref slots base)
                               (u64vector-ref slots (fx+ base 1))
                               (u64vector-ref slots (fx+ base 2))
                               (u64vector-ref slots (fx+ base 3)))))
                (u64vector-set! slots base 0)
                (u64vector-set! slots (fx+ base 1) 0)
                (u64vector-set! slots (fx+ base 2) 0)
                (u64vector-set! slots (fx+ base 3) 0)
                (epoch-ring-tail-set! r (+ tail 1))
                sum))))))))

;; Epoch-fenced dequeue: rejects stale slots recorded before the current epoch
;; with `-2` (while still advancing `tail`), returns `-1` when empty/destroyed.
(def (epoch-ring-dequeue-fresh-checksum! r)
  (if (epoch-ring-destroyed? r)
    -1
    (%with-ring-lock r
      (lambda ()
        (if (%ring-closed-locked? r)
          -1
          (let ((head (epoch-ring-head r))
                (tail (epoch-ring-tail r)))
            (if (= head tail)
              -1
              (let* ((idx   (fxand (if (fixnum? tail) tail (bitwise-and tail (epoch-ring-mask r)))
                                   (epoch-ring-mask r)))
                     (base  (fx* idx 4))
                     (slots (epoch-ring-slots r))
                     (op    (u64vector-ref slots base))
                     (ep    (u64vector-ref slots (fx+ base 1)))
                     (cid   (u64vector-ref slots (fx+ base 2)))
                     (bid   (u64vector-ref slots (fx+ base 3))))
                (u64vector-set! slots base 0)
                (u64vector-set! slots (fx+ base 1) 0)
                (u64vector-set! slots (fx+ base 2) 0)
                (u64vector-set! slots (fx+ base 3) 0)
                (epoch-ring-tail-set! r (+ tail 1))
                (if (< ep (epoch-ring-epoch r))
                  -2
                  (+ op ep cid bid))))))))))

(def (epoch-ring-fence-epoch! r)
  (if (epoch-ring-destroyed? r)
    0
    (%with-ring-lock r
      (lambda ()
        (if (or (%ring-closed-locked? r)
                (>= (epoch-ring-epoch r) +u64-max+))
          0
          (let ((next (+ (epoch-ring-epoch r) 1)))
            (epoch-ring-epoch-set! r next)
            next))))))

(def (epoch-ring-current-epoch r)
  (if (epoch-ring-destroyed? r)
    0
    (%with-ring-lock r
      (lambda ()
        (if (%ring-closed-locked? r)
          0
          (epoch-ring-epoch r))))))

(def (epoch-ring-bench (ops : :fixnum))
  (if (fx<= ops 0)
    0
    (let ((r (epoch-ring-create 1024)))
      (if (not r)
        0
        (let lp ((i 0) (acc 0))
          (if (fx>= i ops)
            (begin
              (epoch-ring-destroy! r)
              acc)
            (begin
              (epoch-ring-enqueue! r 1 i (fx+ i 7))
              (lp (fx+ i 1) (+ acc (epoch-ring-dequeue-checksum! r))))))))))

;; Register epoch-ring slice into Tier-1 blind substrate registry (Theorem 61).
(register-substrate-ring-capability!
  (make-substrate-ring-capability
    'runtime-emmu-kv-epoch-continuation-ring
    epoch-ring?
    epoch-ring-create
    epoch-ring-destroy!
    epoch-ring-enqueue!
    epoch-ring-dequeue-checksum!
    epoch-ring-fence-epoch!
    epoch-ring-current-epoch
    epoch-ring-bench))
