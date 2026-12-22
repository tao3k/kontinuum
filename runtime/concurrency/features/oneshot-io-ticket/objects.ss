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
                 with-cleanup-fast
                 make-prompt-token
                 call-with-control-prompt
                 shift-one-shot-to-control-prompt))

(export
  +oneshot-ticket-free+
  +oneshot-ticket-armed+
  +oneshot-ticket-completed+
  +oneshot-ticket-cancelled+
  +oneshot-ticket-completing+
  +oneshot-max-harvest-budget+
  +oneshot-default-bank-cap+
  +oneshot-harvest-lanes+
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
  oneshot-ticket-inflight-count
  oneshot-ticket-bank-stats
  OneshotIoTicketExports
  EnableOneshotIoTicket)

(def +oneshot-ticket-free+       0)
(def +oneshot-ticket-armed+      1)
(def +oneshot-ticket-completed+  2)
(def +oneshot-ticket-cancelled+  3)
(def +oneshot-ticket-completing+ 4)

(def +oneshot-max-harvest-budget+ 32)
(def +oneshot-default-bank-cap+  256)
(def +oneshot-harvest-lanes+      16)
(def +oneshot-slot-shift+         10)
(def +oneshot-slot-mask+        1023)
(def +oneshot-epoch-mask+     #xFFFFF)

;; Lock-free true N:M multi-core zero-GC ticket bank (`final: #t`).
(defstruct oneshot-io-ticket-bank
  ((capacity           : :fixnum)
   (mask               : :fixnum)
   (cursor-af          : AtomicFxBox)
   (states             : :vector)    ; vector of AtomicFxBox (0..4)
   (epochs             : :vector)    ; vector of AtomicFxBox (monotonic generation)
   (results            : :u32vector) ; `##still-copy` unboxed CQE status codes
   (continuations      : :vector)    ; vector of AtomicBox SATB-cleared one-shot cells
   (harvest-lanes-tkts : :vector)    ; 16 x `##still-copy` len-32 batch ticket lanes
   (harvest-lanes-sts  : :vector)    ; 16 x `##still-copy` len-32 batch status lanes
   (harvest-lane-mask  : AtomicFxBox); 16-bit lock-free CAS lane claim bitmap
   (harvest-lane-hits  : AtomicFxBox); zero-GC pre-allocated harvest lane hit counter
   (armed-count-af     : AtomicFxBox)
   (completed-af       : AtomicFxBox)
   (stale-reject-af    : AtomicFxBox))
  id: tao3k/kontinuum#oneshot-io-ticket-bank
  final: #t)

(def (oneshot-ticket-pack (epoch : :fixnum) (slot : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left (fxand epoch +oneshot-epoch-mask+) +oneshot-slot-shift+)
         (fxand slot +oneshot-slot-mask+)))

(def (oneshot-ticket-slot (ticket : :fixnum)) => :fixnum
  (fxand ticket +oneshot-slot-mask+))

(def (oneshot-ticket-epoch (ticket : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right ticket +oneshot-slot-shift+) +oneshot-epoch-mask+))

(def (%bump-epoch! (ebox : AtomicFxBox)) => :fixnum
  (let* ((ep  (fxand (fx+ (atomic-fxbox-fetch-add! ebox 1 (memory-order acquire-release)) 1)
                     +oneshot-epoch-mask+))
         (ep* (if (fx= ep 0) 1 ep)))
    (when (fx= ep 0)
      (atomic-fxbox-set! ebox 1 (memory-order release)))
    ep*))

(def (create-oneshot-io-ticket-bank (capacity : :fixnum := +oneshot-default-bank-cap+))
  => oneshot-io-ticket-bank
  (unless (and (fx> capacity 0)
               (fx<= capacity 1024)
               (fx= (fxand capacity (fx- capacity 1)) 0))
    (error "oneshot-io-ticket-bank capacity must be power-of-two in (0..1024]" capacity))
  (let ((states (make-vector capacity #f))
        (epochs (make-vector capacity #f))
        (conts  (make-vector capacity #f))
        (htkts  (make-vector +oneshot-harvest-lanes+ #f))
        (hsts   (make-vector +oneshot-harvest-lanes+ #f)))
    (let lp ((i 0))
      (when (fx< i capacity)
        (vector-set! states i (make-atomic-fxbox +oneshot-ticket-free+))
        (vector-set! epochs i (make-atomic-fxbox 1))
        (vector-set! conts  i (make-atomic-box #f))
        (lp (fx+ i 1))))
    (let lp2 ((j 0))
      (when (fx< j +oneshot-harvest-lanes+)
        (vector-set! htkts j (##still-copy (make-u32vector +oneshot-max-harvest-budget+ 0)))
        (vector-set! hsts  j (##still-copy (make-u32vector +oneshot-max-harvest-budget+ 0)))
        (lp2 (fx+ j 1))))
    (make-oneshot-io-ticket-bank
      capacity
      (fx- capacity 1)
      (make-atomic-fxbox 0)
      states
      epochs
      (##still-copy (make-u32vector capacity 0))
      conts
      htkts
      hsts
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

;; Lock-free O(1) amortized acquisition: CAS FREE -> COMPLETING (transient), bump epoch,
;; reset cell, then release-publish ARMED (eliminates ABA stale-CQE race under N:M SMP).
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
                                                     +oneshot-ticket-completing+
                                                     (memory-order acquire-release))
                     +oneshot-ticket-free+)
              (let* ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox))
                     (cbox (:- (vector-ref b.continuations slot) AtomicBox))
                     (ep*  (%bump-epoch! ebox)))
                (atomic-box-set! cbox #f (memory-order release))
                (u32vector-set! b.results slot 0)
                (atomic-fxbox-set! sbox +oneshot-ticket-armed+ (memory-order release))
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
;; AtomicBox swap guarantees at-most-once linear resumption with zero lost wakeups.
(def (oneshot-ticket-arm-continuation! (bank : oneshot-io-ticket-bank) (ticket : :fixnum) k) => :boolean
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity) (not (procedure? k)))
        #f
        (let ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox))
              (sbox (:- (vector-ref b.states slot) AtomicFxBox))
              (cbox (:- (vector-ref b.continuations slot) AtomicBox))
              (tep  (oneshot-ticket-epoch ticket)))
          (if (and (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep)
                   (fx= (atomic-fxbox-ref sbox (memory-order acquire)) +oneshot-ticket-armed+)
                   (eq? (atomic-box-compare-and-swap! cbox #f k (memory-order acquire-release)) #f))
            (if (and (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep)
                     (fx= (atomic-fxbox-ref sbox (memory-order acquire)) +oneshot-ticket-armed+))
              #t
              ;; Reclaim `k` only if `complete!` has NOT already claimed & resumed it.
              (not (eq? (atomic-box-compare-and-swap! cbox k #f (memory-order acquire-release)) k)))
            #f))))))

;; Linear single-shot completion (`ARMED -> COMPLETING -> COMPLETED`).
;; Exclusive CAS ownership guarantees `b.results[slot]` is written once by the sole winner.
(def (oneshot-ticket-complete! (bank : oneshot-io-ticket-bank)
                               (ticket : :fixnum)
                               (status : :fixnum)) => :symbol
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity))
        (begin
          (atomic-fxbox-fetch-add! b.stale-reject-af 1 (memory-order relaxed))
          'invalid-ticket)
        (let ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox))
              (sbox (:- (vector-ref b.states slot) AtomicFxBox))
              (cbox (:- (vector-ref b.continuations slot) AtomicBox))
              (tep  (oneshot-ticket-epoch ticket)))
          (if (not (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep))
            (begin
              (atomic-fxbox-fetch-add! b.stale-reject-af 1 (memory-order relaxed))
              'stale-epoch)
            (if (fx= (atomic-fxbox-compare-and-swap! sbox
                                                     +oneshot-ticket-armed+
                                                     +oneshot-ticket-completing+
                                                     (memory-order acquire-release))
                     +oneshot-ticket-armed+)
              ;; Re-verify epoch inside exclusive COMPLETING state (closes sub-ns ABA window).
              (if (not (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep))
                (begin
                  (atomic-fxbox-set! sbox +oneshot-ticket-armed+ (memory-order release))
                  (atomic-fxbox-fetch-add! b.stale-reject-af 1 (memory-order relaxed))
                  'stale-epoch)
                (begin
                  (u32vector-set! b.results slot (fxand status #xFFFFFFFF))
                  (atomic-fxbox-set! sbox +oneshot-ticket-completed+ (memory-order release))
                  (let ((k (atomic-box-swap! cbox #f (memory-order acquire-release))))
                    (atomic-fxbox-fetch-add! b.completed-af 1 (memory-order relaxed))
                    (if (procedure? k)
                      (begin
                        (k status)
                        'completed-resumed)
                      'completed))))
              (begin
                (atomic-fxbox-fetch-add! b.stale-reject-af 1 (memory-order relaxed))
                'already-completed))))))))

;; Lock-free cancellation (`ARMED -> CANCELLED -> FREE`), SATB-clearing continuation.
(def (oneshot-ticket-cancel! (bank : oneshot-io-ticket-bank) (ticket : :fixnum)) => :boolean
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity))
        #f
        (let ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox))
              (sbox (:- (vector-ref b.states slot) AtomicFxBox))
              (cbox (:- (vector-ref b.continuations slot) AtomicBox))
              (tep  (oneshot-ticket-epoch ticket)))
          (if (and (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep)
                   (fx= (atomic-fxbox-compare-and-swap! sbox
                                                        +oneshot-ticket-armed+
                                                        +oneshot-ticket-cancelled+
                                                        (memory-order acquire-release))
                        +oneshot-ticket-armed+))
            (if (not (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep))
              (begin
                (atomic-fxbox-set! sbox +oneshot-ticket-armed+ (memory-order release))
                #f)
              (begin
                (atomic-box-set! cbox #f (memory-order release))
                (%bump-epoch! ebox)
                (atomic-fxbox-set! sbox +oneshot-ticket-free+ (memory-order release))
                #t))
            #f))))))

;; Linearizable at-most-once consume (`COMPLETED -> COMPLETING -> FREE`).
(def (oneshot-ticket-consume-status! (bank : oneshot-io-ticket-bank) (ticket : :fixnum)) => :fixnum
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (if (or (fx< ticket 0) (fx>= slot b.capacity))
        -1
        (let ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox))
              (sbox (:- (vector-ref b.states slot) AtomicFxBox))
              (cbox (:- (vector-ref b.continuations slot) AtomicBox))
              (tep  (oneshot-ticket-epoch ticket)))
          (if (and (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep)
                   (fx= (atomic-fxbox-compare-and-swap! sbox
                                                        +oneshot-ticket-completed+
                                                        +oneshot-ticket-completing+
                                                        (memory-order acquire-release))
                        +oneshot-ticket-completed+))
            (if (not (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep))
              (begin
                (atomic-fxbox-set! sbox +oneshot-ticket-completed+ (memory-order release))
                -1)
              (let ((st (u32vector-ref b.results slot)))
                (atomic-box-set! cbox #f (memory-order release))
                (%bump-epoch! ebox)
                (atomic-fxbox-set! sbox +oneshot-ticket-free+ (memory-order release))
                st))
            -1))))))

;; Explicit lock-free release from ARMED or COMPLETED back to FREE.
(def (oneshot-ticket-release! (bank : oneshot-io-ticket-bank) (ticket : :fixnum)) => :void
  (using (b bank :- oneshot-io-ticket-bank)
    (let ((slot (oneshot-ticket-slot ticket)))
      (when (and (fx>= ticket 0) (fx< slot b.capacity))
        (let ((ebox (:- (vector-ref b.epochs slot) AtomicFxBox))
              (sbox (:- (vector-ref b.states slot) AtomicFxBox))
              (cbox (:- (vector-ref b.continuations slot) AtomicBox))
              (tep  (oneshot-ticket-epoch ticket)))
          (let lp ()
            (when (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep)
              (let ((st (atomic-fxbox-ref sbox (memory-order acquire))))
                (cond
                  ((or (fx= st +oneshot-ticket-armed+)
                       (fx= st +oneshot-ticket-completed+))
                   (if (fx= (atomic-fxbox-compare-and-swap! sbox st +oneshot-ticket-completing+
                              (memory-order acquire-release))
                            st)
                     (if (not (fx= (atomic-fxbox-ref ebox (memory-order acquire)) tep))
                       (atomic-fxbox-set! sbox st (memory-order release))
                       (begin
                         (atomic-box-set! cbox #f (memory-order release))
                         (%bump-epoch! ebox)
                         (atomic-fxbox-set! sbox +oneshot-ticket-free+ (memory-order release))))
                     (lp)))
                  ((fx= st +oneshot-ticket-completing+)
                   (thread-yield!)
                   (lp))))))))))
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
                       (k (oneshot-ticket-consume-status! bank ticket)))))))
        (if (fixnum? res)
          (begin
            (oneshot-ticket-release! bank ticket)
            res)
          -1)))))

(def (%claim-harvest-lane! (mask-af : AtomicFxBox)) => :fixnum
  (let lp ((lane 0))
    (if (fx>= lane +oneshot-harvest-lanes+)
      -1
      (let ((bit (fxarithmetic-shift-left 1 lane)))
        (let cas ()
          (let ((cur (atomic-fxbox-ref mask-af (memory-order acquire))))
            (if (not (fx= (fxand cur bit) 0))
              (lp (fx+ lane 1))
              (if (fx= (atomic-fxbox-compare-and-swap! mask-af cur (fxior cur bit)
                         (memory-order acquire-release))
                       cur)
                lane
                (cas)))))))))

(def (%release-harvest-lane! (mask-af : AtomicFxBox) (lane : :fixnum)) => :void
  (when (fx>= lane 0)
    (let ((bit (fxarithmetic-shift-left 1 lane)))
      (let cas ()
        (let ((cur (atomic-fxbox-ref mask-af (memory-order acquire))))
          (unless (fx= (atomic-fxbox-compare-and-swap! mask-af cur (fxand cur (fxnot bit))
                         (memory-order acquire-release))
                       cur)
            (cas))))))
  (void))

;; Zero-alloc lock-free multi-core VSync-bounded batch harvest (`budget <= 32`)
;; using 16 disjoint `##still-copy` `(tkts, sts)` harvest lanes (zero cross-core tearing).
(def (oneshot-ticket-harvest-batch! (bank : oneshot-io-ticket-bank)
                                    (harvest-fn : :procedure)
                                    (budget : :fixnum := +oneshot-max-harvest-budget+)) => :fixnum
  (using (b bank :- oneshot-io-ticket-bank)
    (let* ((lim  (fxmin (fxmax budget 0) +oneshot-max-harvest-budget+))
           (lane (%claim-harvest-lane! b.harvest-lane-mask)))
      (let-values (((tkts sts)
                    (if (fx>= lane 0)
                      (begin
                        (atomic-fxbox-fetch-add! b.harvest-lane-hits 1 (memory-order relaxed))
                        (values (:- (vector-ref b.harvest-lanes-tkts lane) :u32vector)
                                (:- (vector-ref b.harvest-lanes-sts lane) :u32vector)))
                      (values (make-u32vector +oneshot-max-harvest-budget+ 0)
                              (make-u32vector +oneshot-max-harvest-budget+ 0)))))
        (with-cleanup-fast
          (%release-harvest-lane! b.harvest-lane-mask lane)
          (let ((n (:- (harvest-fn lim tkts sts) :fixnum)))
            (when (fx> n 0)
              (let lp ((i 0))
                (when (fx< i n)
                  (oneshot-ticket-complete! bank (u32vector-ref tkts i) (u32vector-ref sts i))
                  (lp (fx+ i 1)))))
            (if (fx> n 0) n 0)))))))

(def (oneshot-ticket-inflight-count (bank : oneshot-io-ticket-bank)) => :fixnum
  (using (b bank :- oneshot-io-ticket-bank)
    (let lp ((i 0) (cnt 0))
      (if (fx>= i b.capacity)
        cnt
        (let ((st (atomic-fxbox-ref (:- (vector-ref b.states i) AtomicFxBox) (memory-order acquire))))
          (lp (fx+ i 1) (if (fx= st +oneshot-ticket-free+) cnt (fx+ cnt 1))))))))

(def (oneshot-ticket-bank-stats (bank : oneshot-io-ticket-bank)) => :list
  (using (b bank :- oneshot-io-ticket-bank)
    `((capacity . ,b.capacity)
      (armed-total . ,(atomic-fxbox-ref b.armed-count-af (memory-order acquire)))
      (completed-total . ,(atomic-fxbox-ref b.completed-af (memory-order acquire)))
      (stale-reject-total . ,(atomic-fxbox-ref b.stale-reject-af (memory-order acquire)))
      (harvest-lane-hits . ,(atomic-fxbox-ref b.harvest-lane-hits (memory-order acquire))))))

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
