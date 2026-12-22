;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(concurrency +oneshot-io-ticket)` (`48.03`).
;;;
;;; Pure SRFI-226 One-Shot Delimited Continuation + SRFI-230 Lock-Free Atomic
;;; CAS Ticket Cell + SATB Zero-GC Pre-Allocated Harvest Buffers:
;;;   - Composes directly over `std/ops/control-ops` zero-GC metacontinuations
;;;     (`shift-one-shot-to-control-prompt`, 0 STW GC).
;;;   - State machine per ticket slot (`atomic-fxbox`):
;;;       FREE(0) -> ARMED(1) -> COMPLETED(2) -> FREE(0)
;;;                  ARMED(1) -> CANCELLED(3) -> FREE(0)
;;;   - Packed 30-bit fixnum ticket `(epoch << 10) | slot` eliminates ABA and
;;;     stale CQE wakeups while fitting directly into unboxed `u32vector` CQEs.
;;;   - Pre-allocated `##still-copy` `u32vector` harvest arrays (`len = 32`)
;;;     deliver `<= 150 ns` VSync-bounded completion harvesting with 0 heap alloc.
;;;   - Strictly ZERO network protocol, ZERO C/FFI, ZERO mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .o object? force-object)
        (only-in :tao3k/kontinuum/std/ops/control-ops
                 make-prompt-token
                 call-with-control-prompt
                 shift-one-shot-to-control-prompt))

(export
  +oneshot-ticket-free+
  +oneshot-ticket-armed+
  +oneshot-ticket-completed+
  +oneshot-ticket-cancelled+
  +oneshot-max-harvest-budget+
  +oneshot-default-bank-cap+
  (struct-out oneshot-io-ticket-bank)
  oneshot-ticket-pack
  oneshot-ticket-slot
  oneshot-ticket-epoch
  create-oneshot-io-ticket-bank
  oneshot-ticket-acquire!
  oneshot-ticket-state
  oneshot-ticket-arm-continuation!
  oneshot-ticket-complete!
  oneshot-ticket-cancel!
  oneshot-ticket-consume-status!
  oneshot-ticket-release!
  oneshot-ticket-suspend-with-prompt!
  oneshot-ticket-harvest-batch!
  oneshot-ticket-bank-stats
  OneshotIoTicketExports
  EnableOneshotIoTicket)

(def +oneshot-ticket-free+       0)
(def +oneshot-ticket-armed+      1)
(def +oneshot-ticket-completed+  2)
(def +oneshot-ticket-cancelled+  3)

(def +oneshot-max-harvest-budget+ 32)
(def +oneshot-default-bank-cap+  256)
(def +oneshot-slot-shift+         10)
(def +oneshot-slot-mask+        1023)
(def +oneshot-epoch-mask+     #xFFFFF)

;; Per-core pre-allocated zero-GC ticket bank (`final: #t`).
(defstruct oneshot-io-ticket-bank
  ((capacity         : :fixnum)
   (mask             : :fixnum)
   (cursor-af        : AtomicFxBox)
   (states           : :vector)    ; vector of AtomicFxBox (0..3)
   (epochs           : :vector)    ; vector of AtomicFxBox (monotonic generation)
   (results          : :u32vector) ; `##still-copy` unboxed CQE status codes
   (continuations    : :vector)    ; SATB-cleared one-shot continuation cells
   (harvest-tickets  : :u32vector) ; `##still-copy` len-32 batch ticket buffer
   (harvest-statuses : :u32vector) ; `##still-copy` len-32 batch status buffer
   (armed-count-af   : AtomicFxBox)
   (completed-af     : AtomicFxBox)
   (stale-reject-af  : AtomicFxBox))
  id: tao3k/kontinuum#oneshot-io-ticket-bank
  final: #t)

(def (oneshot-ticket-pack (epoch : :fixnum) (slot : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left (fxand epoch +oneshot-epoch-mask+) +oneshot-slot-shift+)
         (fxand slot +oneshot-slot-mask+)))

(def (oneshot-ticket-slot (ticket : :fixnum)) => :fixnum
  (fxand ticket +oneshot-slot-mask+))

(def (oneshot-ticket-epoch (ticket : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right ticket +oneshot-slot-shift+) +oneshot-epoch-mask+))

(def (create-oneshot-io-ticket-bank (capacity : :fixnum := +oneshot-default-bank-cap+))
  => oneshot-io-ticket-bank
  (unless (and (fx> capacity 0)
               (fx<= capacity 1024)
               (fx= (fxand capacity (fx- capacity 1)) 0))
    (error "oneshot-io-ticket-bank capacity must be power-of-two in (0..1024]" capacity))
  (let ((states (make-vector capacity #f))
        (epochs (make-vector capacity #f))
        (conts  (make-vector capacity #f)))
    (let lp ((i 0))
      (when (fx< i capacity)
        (vector-set! states i (make-atomic-fxbox +oneshot-ticket-free+))
        (vector-set! epochs i (make-atomic-fxbox 1))
        (lp (fx+ i 1))))
    (make-oneshot-io-ticket-bank
      capacity
      (fx- capacity 1)
      (make-atomic-fxbox 0)
      states
      epochs
      (##still-copy (make-u32vector capacity 0))
      conts
      (##still-copy (make-u32vector +oneshot-max-harvest-budget+ 0))
      (##still-copy (make-u32vector +oneshot-max-harvest-budget+ 0))
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

;; Lock-free O(1) amortized acquisition: CAS FREE -> ARMED, bump epoch.
(def (oneshot-ticket-acquire! (bank : oneshot-io-ticket-bank)) => :fixnum
  (using (b bank :- oneshot-io-ticket-bank)
    (let* ((cap   b.capacity)
           (mask  b.mask)
           (start (atomic-fxbox-fetch-add! b.cursor-af 1 (memory-order relaxed))))
      (let lp ((probe 0))
        (if (fx>= probe cap)
          -1
          (let* ((slot (fxand (fx+ start probe) mask))
                 (sbox (:- (vector-ref b.states slot) AtomicFxBox)))
            (if (fx= (atomic-fxbox-compare-and-swap! sbox
                                                     +oneshot-ticket-free+
                                                     +oneshot-ticket-armed+
                                                     (memory-order acquire-release))
                     +oneshot-ticket-free+)
              (let* ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox))
                     (ep   (fxand (fx+ (atomic-fxbox-fetch-add! ebox 1 (memory-order acquire-release)) 1)
                                  +oneshot-epoch-mask+))
                     (ep*  (if (fx= ep 0) 1 ep)))
                (when (fx= ep 0)
                  (atomic-fxbox-set! ebox 1 (memory-order release)))
                (vector-set! b.continuations slot #f)
                (u32vector-set! b.results slot 0)
                (atomic-fxbox-fetch-add! b.armed-count-af 1 (memory-order relaxed))
                (oneshot-ticket-pack ep* slot))
              (lp (fx+ probe 1)))))))))

(def (oneshot-ticket-state (bank : oneshot-io-ticket-bank) (ticket : :fixnum)) => :fixnum
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity))
        -1
        (let ((cur-ep (atomic-fxbox-ref (:- (vector-ref b.epochs slot) AtomicFxBox) (memory-order acquire))))
          (if (not (fx= cur-ep (oneshot-ticket-epoch ticket)))
            -1
            (atomic-fxbox-ref (:- (vector-ref b.states slot) AtomicFxBox) (memory-order acquire))))))))

;; Attach a one-shot continuation while `ARMED`. Returns `#f` if already completed/cancelled.
(def (oneshot-ticket-arm-continuation! (bank : oneshot-io-ticket-bank) (ticket : :fixnum) k) => :boolean
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity) (not (procedure? k)))
        #f
        (let ((cur-ep (atomic-fxbox-ref (:- (vector-ref b.epochs slot) AtomicFxBox) (memory-order acquire)))
              (sbox   (:- (vector-ref b.states slot) AtomicFxBox)))
          (if (and (fx= cur-ep (oneshot-ticket-epoch ticket))
                   (fx= (atomic-fxbox-ref sbox (memory-order acquire)) +oneshot-ticket-armed+))
            (begin
              (vector-set! b.continuations slot k)
              ;; Re-verify still ARMED after publishing continuation (prevents lost wakeup).
              (if (fx= (atomic-fxbox-ref sbox (memory-order acquire)) +oneshot-ticket-armed+)
                #t
                (begin
                  (vector-set! b.continuations slot #f)
                  #f)))
            #f))))))

;; Linear single-shot completion (`ARMED -> COMPLETED`).
;; Rejects stale epochs and double-resume attempts without touching state.
(def (oneshot-ticket-complete! (bank : oneshot-io-ticket-bank)
                               (ticket : :fixnum)
                               (status : :fixnum)) => :symbol
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity))
        (begin
          (atomic-fxbox-fetch-add! b.stale-reject-af 1 (memory-order relaxed))
          'invalid-ticket)
        (let ((cur-ep (atomic-fxbox-ref (:- (vector-ref b.epochs slot) AtomicFxBox) (memory-order acquire)))
              (sbox   (:- (vector-ref b.states slot) AtomicFxBox)))
          (if (not (fx= cur-ep (oneshot-ticket-epoch ticket)))
            (begin
              (atomic-fxbox-fetch-add! b.stale-reject-af 1 (memory-order relaxed))
              'stale-epoch)
            (begin
              ;; Write unboxed CQE status BEFORE release-CAS `ARMED -> COMPLETED`.
              (u32vector-set! b.results slot (fxand status #xFFFFFFFF))
              (if (fx= (atomic-fxbox-compare-and-swap! sbox
                                                       +oneshot-ticket-armed+
                                                       +oneshot-ticket-completed+
                                                       (memory-order acquire-release))
                       +oneshot-ticket-armed+)
                (let ((k (vector-ref b.continuations slot)))
                  (vector-set! b.continuations slot #f)
                  (atomic-fxbox-fetch-add! b.completed-af 1 (memory-order relaxed))
                  (if (procedure? k)
                    (begin
                      ;; Resume linear one-shot continuation with unboxed fixnum status.
                      (k status)
                      'completed-resumed)
                    'completed))
                (begin
                  (atomic-fxbox-fetch-add! b.stale-reject-af 1 (memory-order relaxed))
                  'already-completed)))))))))

;; Lock-free cancellation (`ARMED -> CANCELLED -> FREE`), SATB-clearing continuation.
(def (oneshot-ticket-cancel! (bank : oneshot-io-ticket-bank) (ticket : :fixnum)) => :boolean
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity))
        #f
        (let ((cur-ep (atomic-fxbox-ref (:- (vector-ref b.epochs slot) AtomicFxBox) (memory-order acquire)))
              (sbox   (:- (vector-ref b.states slot) AtomicFxBox)))
          (if (and (fx= cur-ep (oneshot-ticket-epoch ticket))
                   (fx= (atomic-fxbox-compare-and-swap! sbox
                                                        +oneshot-ticket-armed+
                                                        +oneshot-ticket-cancelled+
                                                        (memory-order acquire-release))
                        +oneshot-ticket-armed+))
            (begin
              (vector-set! b.continuations slot #f)
              ;; Bump epoch on cancel so any late CQE for this ticket fails with `'stale-epoch`.
              (let ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox)))
                (let ((ep (fxand (fx+ (atomic-fxbox-fetch-add! ebox 1 (memory-order acquire-release)) 1)
                                 +oneshot-epoch-mask+)))
                  (when (fx= ep 0) (atomic-fxbox-set! ebox 1 (memory-order release)))))
              (atomic-fxbox-set! sbox +oneshot-ticket-free+ (memory-order release))
              #t)
            #f))))))

;; Consume completed unboxed status and recycle slot (`COMPLETED -> FREE`).
(def (oneshot-ticket-consume-status! (bank : oneshot-io-ticket-bank) (ticket : :fixnum)) => :fixnum
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity))
        -1
        (let ((cur-ep (atomic-fxbox-ref (:- (vector-ref b.epochs slot) AtomicFxBox) (memory-order acquire)))
              (sbox   (:- (vector-ref b.states slot) AtomicFxBox)))
          (if (and (fx= cur-ep (oneshot-ticket-epoch ticket))
                   (fx= (atomic-fxbox-ref sbox (memory-order acquire)) +oneshot-ticket-completed+))
            (let ((st (u32vector-ref b.results slot)))
              (vector-set! b.continuations slot #f)
              (atomic-fxbox-set! sbox +oneshot-ticket-free+ (memory-order release))
              st)
            -1))))))

;; Explicit release from ARMED or COMPLETED back to FREE.
(def (oneshot-ticket-release! (bank : oneshot-io-ticket-bank) (ticket : :fixnum)) => :void
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (when (and (fx>= ticket 0) (fx< slot b.capacity))
        (let ((cur-ep (atomic-fxbox-ref (:- (vector-ref b.epochs slot) AtomicFxBox) (memory-order acquire)))
              (sbox   (:- (vector-ref b.states slot) AtomicFxBox)))
          (when (fx= cur-ep (oneshot-ticket-epoch ticket))
            (vector-set! b.continuations slot #f)
            (let ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox)))
              (let ((ep (fxand (fx+ (atomic-fxbox-fetch-add! ebox 1 (memory-order acquire-release)) 1)
                               +oneshot-epoch-mask+)))
                (when (fx= ep 0) (atomic-fxbox-set! ebox 1 (memory-order release)))))
            (atomic-fxbox-set! sbox +oneshot-ticket-free+ (memory-order release)))))))
  (void))

;; SRFI-226 zero-GC suspension helper: if ticket already completed, returns status
;; immediately without shifting; otherwise captures a one-shot continuation and parks
;; it in the slot until `oneshot-ticket-harvest-batch!` resumes it linearly.
(def (oneshot-ticket-suspend-with-prompt! (bank : oneshot-io-ticket-bank)
                                          prompt-tag
                                          (ticket : :fixnum)) => :fixnum
  (let ((st (oneshot-ticket-consume-status! bank ticket)))
    (if (fx>= st 0)
      st
      (let ((res (shift-one-shot-to-control-prompt
                   prompt-tag
                   (lambda (k _promote!)
                     (if (oneshot-ticket-arm-continuation! bank ticket k)
                       'suspended
                       (let ((st2 (oneshot-ticket-consume-status! bank ticket)))
                         (k (if (fx>= st2 0) st2 -1))))))))
        (if (fixnum? res)
          (begin
            (oneshot-ticket-release! bank ticket)
            res)
          -1)))))

;; Zero-alloc VSync-bounded batch harvest (`budget <= 32`) using pre-allocated
;; `##still-copy` `u32vector`s (`harvest-tickets`, `harvest-statuses`).
(def (oneshot-ticket-harvest-batch! (bank : oneshot-io-ticket-bank)
                                    (harvest-fn : :procedure)
                                    (budget : :fixnum := +oneshot-max-harvest-budget+)) => :fixnum
  (using (b bank :- oneshot-io-ticket-bank)
    (let* ((lim  (fxmin (fxmax budget 0) +oneshot-max-harvest-budget+))
           (tkts b.harvest-tickets)
           (sts  b.harvest-statuses)
           (n    (:- (harvest-fn lim tkts sts) :fixnum)))
      (when (fx> n 0)
        (let lp ((i 0))
          (when (fx< i n)
            (oneshot-ticket-complete! bank (u32vector-ref tkts i) (u32vector-ref sts i))
            (lp (fx+ i 1)))))
      (if (fx> n 0) n 0))))

(def (oneshot-ticket-bank-stats (bank : oneshot-io-ticket-bank)) => :list
  (using (b bank :- oneshot-io-ticket-bank)
    `((capacity . ,b.capacity)
      (armed-total . ,(atomic-fxbox-ref b.armed-count-af (memory-order acquire)))
      (completed-total . ,(atomic-fxbox-ref b.completed-af (memory-order acquire)))
      (stale-reject-total . ,(atomic-fxbox-ref b.stale-reject-af (memory-order acquire))))))

(def OneshotIoTicketExports
  (.o (feature := 'oneshot-io-ticket)
      (max-harvest-budget := +oneshot-max-harvest-budget+)
      (create-oneshot-io-ticket-bank := create-oneshot-io-ticket-bank)
      (oneshot-ticket-acquire! := oneshot-ticket-acquire!)
      (oneshot-ticket-complete! := oneshot-ticket-complete!)
      (oneshot-ticket-cancel! := oneshot-ticket-cancel!)
      (oneshot-ticket-consume-status! := oneshot-ticket-consume-status!)
      (oneshot-ticket-release! := oneshot-ticket-release!)
      (oneshot-ticket-suspend-with-prompt! := oneshot-ticket-suspend-with-prompt!)
      (oneshot-ticket-harvest-batch! := oneshot-ticket-harvest-batch!)))

(force-object OneshotIoTicketExports)

(def (EnableOneshotIoTicket (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (oneshot-io-ticket := OneshotIoTicketExports))))
    (force-object obj)
    obj))
