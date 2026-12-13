;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bounded 2-Bank Ping-Pong Direct-NVMe -> DRAM Streamer, Ada-KV Sink-Floor
;;; Conservative Head Budget Allocator & FlashDecoding LSE Merge
;;; (`runtime/residency/dram-double-buffer-streamer.ss`, `REQ-DELC-38`,
;;; `RT-106`, `RT-107`, `RT-108`).
;;;
;;; Strictly pure Gerbil Scheme (`:clan/poo`, `:std/sync/mutex-guard`, SRFI-230),
;;; ZERO C/FFI, ZERO raw mutexes, `RUNTIME_IMPORTS_SERVER=0`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .o .mix))

(export AdaKvHeadBudgetPolicy.
        DramDoubleBufferStreamerProto.
        allocate-ada-kv-head-budgets
        flash-lse-merge
        make-dram-double-buffer-streamer)

;; Exact numerically stable FlashDecoding online-softmax LSE merge of two partial
;; attention outputs `(o1, lse1)` (HBM hot window) and `(o2, lse2)` (DRAM sparse).
;; Returns `(values merged-f32vector merged-lse)`.
(def (flash-lse-merge (o1 : :f32vector) (lse1 : :flonum)
                      (o2 : :f32vector) (lse2 : :flonum))
  (let ((n1 (f32vector-length o1))
        (n2 (f32vector-length o2)))
    (cond
      ((or (nan? lse1) (nan? lse2) (not (fx= n1 n2)))
       (values (make-f32vector (fxmax 0 n1) 0.0) -inf.0))
      ((fl= lse1 -inf.0) (values o2 lse2))
      ((fl= lse2 -inf.0) (values o1 lse1))
      (else
       (let* ((m   (flmax lse1 lse2))
              (w1  (flexp (fl- lse1 m)))
              (w2  (flexp (fl- lse2 m)))
              (z   (fl+ w1 w2))
              (inv (if (fl> z 0.0) (fl/ 1.0 z) 0.0))
              (out (make-f32vector n1 0.0)))
         (let lp ((i 0))
           (when (fx< i n1)
             (f32vector-set! out i
               (fl* (fl+ (fl* w1 (f32vector-ref o1 i))
                         (fl* w2 (f32vector-ref o2 i)))
                    inv))
             (lp (fx+ i 1))))
         (values out (fl+ m (fllog (flmax 1e-30 z)))))))))

;; --- Ada-KV Sink-Floor Conservative Head Budget Allocator (RT-107) ---

(def AdaKvHeadBudgetPolicy.
  (.o (:: @ [])
      policy-id: 'ada-kv-sink-floor-allocator
      default-sink-min: 2))

;; Exact integer per-head budget allocator:
;;   - Every head receives at least `eff-sink = min(n-pages, max(1, sink-min))`.
;;   - Every head receives at most `n-pages`.
;;   - Total sum strictly respects `total-budget` whenever
;;     `total-budget >= n-heads * eff-sink`.
(def (allocate-ada-kv-head-budgets (n-heads : :fixnum)
                                   (total-budget : :fixnum)
                                   (sink-min : :fixnum)
                                   (n-pages : :fixnum)
                                   head-weights)
  => :vector
  (if (or (fx<= n-heads 0) (fx<= n-pages 0))
    '#()
    (let* ((eff-sink (fxmin n-pages (fxmax 1 sink-min)))
           (floor-sum (fx* n-heads eff-sink))
           (budgets (make-vector n-heads eff-sink))
           (weights (make-vector n-heads 1))
           (w-sum 0))
      (let lp ((h 0))
        (when (fx< h n-heads)
          (let* ((raw (cond
                        ((and (vector? head-weights) (fx< h (vector-length head-weights)))
                         (vector-ref head-weights h))
                        ((and (list? head-weights) (fx< h (length head-weights)))
                         (list-ref head-weights h))
                        (else 1)))
                 (w (if (and (fixnum? raw) (fx>= raw 0)) raw 0)))
            (vector-set! weights h w)
            (set! w-sum (fx+ w-sum w)))
          (lp (fx+ h 1))))
      (let ((surplus (fxmax 0 (fx- total-budget floor-sum))))
        (when (fx> surplus 0)
          (let ((rem surplus))
            (let lp ((h 0))
              (when (and (fx< h n-heads) (fx> rem 0))
                (let* ((cap-add (fxmax 0 (fx- n-pages (vector-ref budgets h))))
                       (share (if (fx> w-sum 0)
                                (quotient (* surplus (vector-ref weights h)) w-sum)
                                (quotient surplus n-heads)))
                       (give (fxmin rem (fxmin cap-add share))))
                  (when (fx> give 0)
                    (vector-set! budgets h (fx+ (vector-ref budgets h) give))
                    (set! rem (fx- rem give))))
                (lp (fx+ h 1))))
            (when (fx> rem 0)
              (let* ((order (let mk ((h 0) (acc '()))
                              (if (fx>= h n-heads)
                                (list-sort (lambda (a b)
                                             (let ((wa (vector-ref weights a))
                                                   (wb (vector-ref weights b)))
                                               (if (fx= wa wb) (fx< a b) (fx> wa wb))))
                                           acc)
                                (mk (fx+ h 1) (cons h acc))))))
                (let rlp ((xs order))
                  (when (and (pair? xs) (fx> rem 0))
                    (let* ((h (car xs))
                           (cur (vector-ref budgets h)))
                      (when (fx< cur n-pages)
                        (vector-set! budgets h (fx+ cur 1))
                        (set! rem (fx- rem 1))))
                    (rlp (cdr xs)))))))))
      budgets)))

;; --- Bounded 2-Bank Ping-Pong NVMe -> DRAM Streamer (RT-108) ---

(defstruct dram-pingpong-bank
  ((state     : :symbol)   ;; 'empty | 'staging | 'ready | 'error
   (gen       : :fixnum)
   (readers   : :fixnum)
   (layer-tag : :t)
   (payload   : :t))
  final: #t)

(defstruct dram-bank-borrow-lease
  ((bank-idx   : :fixnum)
   (bank-gen   : :fixnum)
   (released-b : :t))       ;; atomic-fxbox: 0 active, 1 released exact-once
  final: #t)

(def DramDoubleBufferStreamerProto.
  (.o (:: @ [])
      engine-id: 'dram-double-buffer-streamer
      bank-count: 2))

(def (make-dram-double-buffer-streamer (bank-bytes : :integer))
  (let* ((eff-bank-b (max 4096 bank-bytes))
         (mu         (make-completion-fifo-gate 'dram-double-buffer-streamer))
         (closed-b   (make-atomic-fxbox 0))
         (banks      (vector (make-dram-pingpong-bank 'empty 0 0 #f #f)
                             (make-dram-pingpong-bank 'empty 0 0 #f #f)))
         (stages-b   (make-atomic-fxbox 0))
         (commits-b  (make-atomic-fxbox 0))
         (aborts-b   (make-atomic-fxbox 0))
         (borrows-b  (make-atomic-fxbox 0))
         (blocks-b   (make-atomic-fxbox 0)))
    (def (%valid-idx? idx) (and (fixnum? idx) (or (fx= idx 0) (fx= idx 1))))
    (def (%closed?) (not (fx= (atomic-fxbox-ref closed-b (memory-order acquire)) 0)))
    (def (%total-readers-locked)
      (fx+ (dram-pingpong-bank-readers (vector-ref banks 0))
           (dram-pingpong-bank-readers (vector-ref banks 1))))

    (def (%release-borrow! lease)
      (if (not (dram-bank-borrow-lease? lease))
        'invalid-lease
        (if (not (fx= (atomic-fxbox-swap! (dram-bank-borrow-lease-released-b lease)
                                          1 (memory-order acquire-release))
                      0))
          'already-released
          (let ((idx (dram-bank-borrow-lease-bank-idx lease)))
            (with-completion-fifo-gate mu
              (let ((b (vector-ref banks idx)))
                (set! (dram-pingpong-bank-readers b)
                      (fxmax 0 (fx- (dram-pingpong-bank-readers b) 1)))
                'released))))))

    (def (%borrow-ready! bank-idx)
      (cond
        ((%closed?) (values #f 0 #f 'closed))
        ((not (%valid-idx? bank-idx)) (values #f 0 #f 'invalid-bank))
        (else
         (with-completion-fifo-gate mu
           (if (%closed?)
             (values #f 0 #f 'closed)
             (let ((b (vector-ref banks bank-idx)))
               (if (not (eq? (dram-pingpong-bank-state b) 'ready))
                 (begin
                   (atomic-fxbox-fetch-add! blocks-b 1 (memory-order relaxed))
                   (values #f 0 #f 'bank-not-ready))
                 (let ((g (dram-pingpong-bank-gen b)))
                   (set! (dram-pingpong-bank-readers b)
                         (fx+ (dram-pingpong-bank-readers b) 1))
                   (atomic-fxbox-fetch-add! borrows-b 1 (memory-order relaxed))
                   (values (make-dram-bank-borrow-lease bank-idx g (make-atomic-fxbox 0))
                           g
                           (dram-pingpong-bank-payload b)
                           'ok)))))))))

    (.mix (.o
            .total-bytes: (lambda () (* 2 eff-bank-b))
            .bank-bytes:  (lambda () eff-bank-b)
            .begin-stage!:
              (lambda (bank-idx layer-tag)
                (cond
                  ((%closed?) (values #f 'closed 0))
                  ((not (%valid-idx? bank-idx)) (values #f 'invalid-bank 0))
                  (else
                   (with-completion-fifo-gate mu
                     (if (%closed?)
                       (values #f 'closed 0)
                       (let ((b (vector-ref banks bank-idx)))
                         (cond
                           ((eq? (dram-pingpong-bank-state b) 'staging)
                            (atomic-fxbox-fetch-add! blocks-b 1 (memory-order relaxed))
                            (values #f 'already-staging 0))
                           ((fx> (dram-pingpong-bank-readers b) 0)
                            (atomic-fxbox-fetch-add! blocks-b 1 (memory-order relaxed))
                            (values #f 'readers-active 0))
                           (else
                            (let ((ng (fx+ (dram-pingpong-bank-gen b) 1)))
                              (set! (dram-pingpong-bank-state b) 'staging)
                              (set! (dram-pingpong-bank-gen b) ng)
                              (set! (dram-pingpong-bank-layer-tag b) layer-tag)
                              (set! (dram-pingpong-bank-payload b) #f)
                              (atomic-fxbox-fetch-add! stages-b 1 (memory-order relaxed))
                              (values #t 'staging-started ng))))))))))
            .commit-stage!:
              (lambda (bank-idx expected-gen payload)
                (if (not (%valid-idx? bank-idx))
                  'invalid-bank
                  (with-completion-fifo-gate mu
                    (let ((b (vector-ref banks bank-idx)))
                      (cond
                        ((not (eq? (dram-pingpong-bank-state b) 'staging)) 'not-staging)
                        ((not (fx= (dram-pingpong-bank-gen b) expected-gen)) 'stale-gen)
                        ((fx> (dram-pingpong-bank-readers b) 0) 'readers-active)
                        (else
                         (set! (dram-pingpong-bank-payload b) payload)
                         (set! (dram-pingpong-bank-state b) 'ready)
                         (atomic-fxbox-fetch-add! commits-b 1 (memory-order relaxed))
                         'ready))))))
            .abort-stage!:
              (lambda (bank-idx expected-gen)
                (if (not (%valid-idx? bank-idx))
                  'invalid-bank
                  (with-completion-fifo-gate mu
                    (let ((b (vector-ref banks bank-idx)))
                      (if (and (eq? (dram-pingpong-bank-state b) 'staging)
                               (fx= (dram-pingpong-bank-gen b) expected-gen))
                        (begin
                          (set! (dram-pingpong-bank-payload b) #f)
                          (set! (dram-pingpong-bank-state b) 'error)
                          (atomic-fxbox-fetch-add! aborts-b 1 (memory-order relaxed))
                          'aborted)
                        'noop)))))
            .borrow-ready!: %borrow-ready!
            .release-borrow!: %release-borrow!
            .with-borrowed-bank:
              (lambda (bank-idx fn)
                (let-values (((lease g payload st) (%borrow-ready! bank-idx)))
                  (if (not (eq? st 'ok))
                    (values #f st)
                    (unwind-protect
                      (values (fn g payload) 'ok)
                      (%release-borrow! lease)))))
            .close!:
              (lambda ()
                (atomic-fxbox-set! closed-b 1 (memory-order release))
                (with-completion-fifo-gate mu
                  (if (fx= (%total-readers-locked) 0)
                    (begin
                      (let lp ((i 0))
                        (when (fx< i 2)
                          (let ((b (vector-ref banks i)))
                            (set! (dram-pingpong-bank-state b) 'empty)
                            (set! (dram-pingpong-bank-payload b) #f))
                          (lp (fx+ i 1))))
                      'closed)
                    'draining)))
            .snapshot:
              (lambda ()
                (with-completion-fifo-gate mu
                  (let ((b0 (vector-ref banks 0))
                        (b1 (vector-ref banks 1)))
                    (hash ("closed" (%closed?))
                          ("total_bytes" (* 2 eff-bank-b))
                          ("bank0_state" (symbol->string (dram-pingpong-bank-state b0)))
                          ("bank0_gen" (dram-pingpong-bank-gen b0))
                          ("bank0_readers" (dram-pingpong-bank-readers b0))
                          ("bank1_state" (symbol->string (dram-pingpong-bank-state b1)))
                          ("bank1_gen" (dram-pingpong-bank-gen b1))
                          ("bank1_readers" (dram-pingpong-bank-readers b1))
                          ("stages" (atomic-fxbox-ref stages-b (memory-order acquire)))
                          ("commits" (atomic-fxbox-ref commits-b (memory-order acquire)))
                          ("aborts" (atomic-fxbox-ref aborts-b (memory-order acquire)))
                          ("borrows" (atomic-fxbox-ref borrows-b (memory-order acquire)))
                          ("safety_blocks" (atomic-fxbox-ref blocks-b (memory-order acquire))))))))
          DramDoubleBufferStreamerProto.)))
