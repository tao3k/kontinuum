;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXVIII (Defect M15 / REQ-TCLR-3):
;;; Multi-Slot Refcounted Generation-Tagged Hybrid GDN+GQA Lineage Pool
;;; (`runtime/decode/gdn-lineage-pool.ss`).
;;;
;;; Upgrades single-slot `gpu-prog-recur-snapshot!` into an `S`-slot Metal
;;; recurrent checkpoint pool (`1 <= slot-cap <= 32`) supporting concurrent
;;; speculative branches and arbitrary multi-depth surgical rewind:
;;;   - Theorem 6 (`m15_live_gdn_slot_immune_from_overwrite`): a slot with
;;;     `allocated = #t` and `refcount > 0` MUST NEVER be overwritten or evicted.
;;;   - Theorem 7 (`m15_slot_allocation_frame_isolation`): snapshotting slot `s`
;;;     writes ONLY to slot `s`'s dedicated GPU buffer bank, preserving all `k != s`.
;;;   - Theorem 8 (`m15_m17_consume_wave_rewind_preserves_invariant`): restoring
;;;     slot `s` strictly enforces `slot.pos >= unified-floor` (`max(sse, tool)`)
;;;     and atomically restores BOTH Metal GDN recurrent buffers AND `gpu-prog-pos`.
;;;
;;; 100% pure Gerbil/Gambit Scheme over `device-program.ss` — ZERO direct C/FFI.

(import :tao3k/kontinuum/runtime/decode/device-program)

(export
  make-gdn-lineage-pool
  gdn-pool-slot-cap
  gdn-pool-soft-slot-limit
  gdn-pool-apply-config-limit!
  gdn-pool-draining-pinned-count
  gdn-pool-slot-info
  gdn-pool-snapshot-slot!
  gdn-pool-alloc-and-snapshot!
  gdn-pool-snapshot-slot-async!
  gdn-pool-alloc-and-snapshot-async!
  gdn-pool-retain-slot!
  gdn-pool-release-slot!
  gdn-pool-restore-slot!
  gdn-pool-restore-slot-async!
  gdn-pool-blit-copy-async!
  gdn-pool-drain-tickets!
  gdn-pool-stats)

(def +gdn-pool-async-soft-watermark+ 4)

(def (%gdn-put-u32! u off val)
  (let ((v (bitwise-and val #xFFFFFFFF)))
    (u8vector-set! u off       (bitwise-and v #xFF))
    (u8vector-set! u (+ off 1) (bitwise-and (arithmetic-shift v -8) #xFF))
    (u8vector-set! u (+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
    (u8vector-set! u (+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (%gdn-write-blit-copy! tape idx src-h dst-h (sz 0) (src-off 0) (dst-off 0))
  (let ((base (* idx +dev-disp-bytes+)))
    (do ((i 0 (+ i 1))) ((= i +dev-disp-bytes+)) (u8vector-set! tape (+ base i) 0))
    (%gdn-put-u32! tape base        +dev-disp-blit-copy+)
    (%gdn-put-u32! tape (+ base 8)  sz)
    (u8vector-set! tape (+ base 40) 2)
    (%gdn-put-u32! tape (+ base 44) src-h)
    (%gdn-put-u32! tape (+ base 48) dst-h)
    (%gdn-put-u32! tape (+ base 92) src-off)
    (%gdn-put-u32! tape (+ base 96) dst-off)))

;; Slot descriptor vector (7 fields):
;;   0: allocated?  (boolean)
;;   1: refcount    (fixnum >= 0)
;;   2: epoch       (fixnum)
;;   3: pos         (fixnum)
;;   4: parent-id   (fixnum, -1 for root)
;;   5: next-in-tok (fixnum)
;;   6: bank-handles (list of `(live-h . snap-h)` pairs dedicated to this slot)

;; Pool vector (5 fields):
;;   0: prog        (gpu-program)
;;   1: slot-cap    (fixnum)
;;   2: slots-vec   (vector of slot descriptors)
;;   3: counters    (s64vector 8):
;;        0: snapshots-ok
;;        1: restores-ok
;;        2: overwrite-blocked   (M15 fail-closed guard triggers)
;;        3: floor-blocked       (M15 floor guard triggers)
;;        4: live-slot-overwrites (MUST stay 0)
;;        5: floor-violations     (MUST stay 0)
;;        6: active-slots
;;        7: epoch-mismatches     (MUST stay 0)
;;   4: mu          (mutex)

(def (make-gdn-lineage-pool prog (slot-cap 4))
  (let* ((cap   (max 1 (min 32 slot-cap)))
         (rbufs (gpu-prog-runtime-bufs prog))
         (ents  (vector-ref rbufs 7))
         (svec  (make-vector cap #f))
         (ctrs  (make-s64vector 12 0)))
    (do ((s 0 (+ s 1))) ((>= s cap))
      (let ((bank
             (let lp ((xs ents) (acc '()))
               (if (null? xs)
                 (reverse acc)
                 (let* ((e      (car xs))
                        (live-h (vector-ref e 0))
                        (nbytes (gpu-prog-buf-byte-size prog live-h))
                        (snap-h (if (> nbytes 0)
                                  (gpu-prog-alloc-raw-buf! prog nbytes 1)
                                  -1)))
                   (lp (cdr xs)
                       (if (>= snap-h 0)
                         (cons (cons live-h snap-h) acc)
                         acc)))))))
        (vector-set! svec s (vector #f 0 0 0 -1 -1 bank))))
    (vector prog cap svec ctrs (make-mutex 'kont-gdn-lineage-pool) cap '())))

;; Caller must hold `mu`. Drains all pending async blit tickets cleanly so the
;; 16-slot hardware ticket ring (`KONT_DEV_MAX_TICKETS`) never overflows.
(def (%gdn-drain-tickets-locked! pool)
  (let ((prog (vector-ref pool 0))
        (ctrs (vector-ref pool 3))
        (tks  (vector-ref pool 6)))
    (when (pair? tks)
      (for-each (lambda (tk) (gpu-prog-wait-ticket! prog tk)) (reverse tks))
      (vector-set! pool 6 '())
      (s64vector-set! ctrs 11 (+ (s64vector-ref ctrs 11) 1)))
    0))

;; Drain all pending async tickets on this pool.
(def (gdn-pool-drain-tickets! pool)
  (let ((mu (vector-ref pool 4)))
    (mutex-lock! mu)
    (let ((rc (%gdn-drain-tickets-locked! pool)))
      (mutex-unlock! mu)
      rc)))

;; Caller must hold `mu`. Submits a blit-pairs tape asynchronously onto the
;; single serial Metal command queue without blocking the CPU.
(def (%gdn-submit-blit-pairs-async-locked! pool pairs)
  (if (null? pairs)
    0
    (let ((prog (vector-ref pool 0))
          (tks  (vector-ref pool 6)))
      (when (>= (length tks) +gdn-pool-async-soft-watermark+)
        (%gdn-drain-tickets-locked! pool))
      (let* ((nd   (length pairs))
             (tape (make-u8vector (* nd +dev-disp-bytes+) 0)))
        (let lp ((xs pairs) (i 0))
          (when (pair? xs)
            (%gdn-write-blit-copy! tape i (caar xs) (cdar xs))
            (lp (cdr xs) (+ i 1))))
        (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
          (if (< tk 0)
            -2
            (begin
              (vector-set! pool 6 (cons tk (vector-ref pool 6)))
              0)))))))

;; M30: Queue-ordered async GPU-to-GPU buffer copy on the same serial Metal
;; command queue (0 host roundtrips, 0 CPU wait).
(def (gdn-pool-blit-copy-async! pool src-buf src-off dst-buf dst-off nbytes)
  (let ((prog (vector-ref pool 0))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< src-buf 0) (< dst-buf 0) (<= nbytes 0))
      -1
      (begin
        (mutex-lock! mu)
        (when (>= (length (vector-ref pool 6)) +gdn-pool-async-soft-watermark+)
          (%gdn-drain-tickets-locked! pool))
        (let ((tape (make-u8vector +dev-disp-bytes+ 0)))
          (%gdn-write-blit-copy! tape 0 src-buf dst-buf nbytes src-off dst-off)
          (let ((tk (gpu-prog-submit-tape! prog tape 1 0)))
            (if (< tk 0)
              (begin (mutex-unlock! mu) -2)
              (begin
                (vector-set! pool 6 (cons tk (vector-ref pool 6)))
                (s64vector-set! ctrs 10 (+ (s64vector-ref ctrs 10) 1))
                (mutex-unlock! mu)
                0))))))))

(def (gdn-pool-slot-cap pool) (vector-ref pool 1))
(def (gdn-pool-soft-slot-limit pool) (vector-ref pool 5))

;; Ceiling XXX (M22a / REQ-TQCE-1): Watermark-guarded live `gdn-snapshot-slots`
;; shrink/grow without ever evicting or orphaning active refcounted Metal slots.
;; New allocations stay strictly within `[0, soft-limit)`, while any live pinned
;; slots in `[soft-limit, phys-cap)` remain intact and restorable until released.
(def (gdn-pool-apply-config-limit! pool new-target)
  (let* ((cap  (vector-ref pool 1))
         (svec (vector-ref pool 2))
         (mu   (vector-ref pool 4))
         (lim  (max 1 (min cap new-target))))
    (mutex-lock! mu)
    (vector-set! pool 5 lim)
    (let lp ((s lim) (draining 0))
      (if (>= s cap)
        (begin
          (mutex-unlock! mu)
          (values lim draining))
        (let ((sl (vector-ref svec s)))
          (lp (+ s 1)
              (if (and (vector-ref sl 0) (> (vector-ref sl 1) 0))
                (+ draining 1)
                draining)))))))

(def (gdn-pool-draining-pinned-count pool)
  (let ((cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (mu   (vector-ref pool 4)))
    (mutex-lock! mu)
    (let ((lim (vector-ref pool 5)))
      (let lp ((s lim) (draining 0))
        (if (>= s cap)
          (begin
            (mutex-unlock! mu)
            draining)
          (let ((sl (vector-ref svec s)))
            (lp (+ s 1)
                (if (and (vector-ref sl 0) (> (vector-ref sl 1) 0))
                  (+ draining 1)
                  draining))))))))

(def (gdn-pool-slot-info pool slot-id)
  (let ((cap  (vector-ref pool 1))
        (svec (vector-ref pool 2)))
    (if (or (< slot-id 0) (>= slot-id cap))
      #f
      (let ((sl (vector-ref svec slot-id)))
        (list (cons 'slot-id slot-id)
              (cons 'allocated? (vector-ref sl 0))
              (cons 'refcount (vector-ref sl 1))
              (cons 'epoch (vector-ref sl 2))
              (cons 'pos (vector-ref sl 3))
              (cons 'parent-id (vector-ref sl 4))
              (cons 'next-in-tok (vector-ref sl 5))
              (cons 'layer-bufs (length (vector-ref sl 6))))))))

;; Snapshot live Metal GDN recurrent state into explicit `slot-id`.
;; M15 Fail-Closed: returns `-1` if `slot-id` is already allocated with `refcount > 0`!
(def (gdn-pool-snapshot-slot! pool slot-id parent-id epoch next-in-tok)
  (let ((prog (vector-ref pool 0))
        (cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      -2
      (begin
        (mutex-lock! mu)
        (let* ((sl (vector-ref svec slot-id))
               (rc (cond
                    ((and (vector-ref sl 0) (> (vector-ref sl 1) 0))
                     (s64vector-set! ctrs 2 (+ (s64vector-ref ctrs 2) 1))
                     -1)
                    (else
                     (let* ((pairs (vector-ref sl 6))
                            (brc   (gpu-prog-blit-pairs! prog pairs)))
                       (if (= brc 0)
                         (begin
                           (vector-set! sl 0 #t)
                           (vector-set! sl 1 1)
                           (vector-set! sl 2 epoch)
                           (vector-set! sl 3 (gpu-prog-pos prog))
                           (vector-set! sl 4 parent-id)
                           (vector-set! sl 5 next-in-tok)
                           (s64vector-set! ctrs 0 (+ (s64vector-ref ctrs 0) 1))
                           (s64vector-set! ctrs 6 (+ (s64vector-ref ctrs 6) 1))
                           0)
                         brc))))))
          (mutex-unlock! mu)
          rc)))))

;; Find a free slot (`refcount == 0`) strictly within `[0, soft-slot-limit)`,
;; snapshot into it, and return `slot-id` (or `-1` if full).
(def (gdn-pool-alloc-and-snapshot! pool parent-id epoch next-in-tok)
  (let ((lim  (vector-ref pool 5))
        (svec (vector-ref pool 2)))
    (let lp ((s 0))
      (cond
       ((>= s lim) -1)
       ((let ((sl (vector-ref svec s)))
          (not (and (vector-ref sl 0) (> (vector-ref sl 1) 0))))
        (if (= (gdn-pool-snapshot-slot! pool s parent-id epoch next-in-tok) 0)
          s
          (lp (+ s 1))))
       (else (lp (+ s 1)))))))

(def (gdn-pool-retain-slot! pool slot-id)
  (let ((cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      #f
      (begin
        (mutex-lock! mu)
        (let* ((sl  (vector-ref svec slot-id))
               (ok? (and (vector-ref sl 0) (> (vector-ref sl 1) 0))))
          (when ok?
            (vector-set! sl 1 (+ (vector-ref sl 1) 1)))
          (mutex-unlock! mu)
          ok?)))))

(def (gdn-pool-release-slot! pool slot-id)
  (let ((cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      #f
      (begin
        (mutex-lock! mu)
        (let* ((sl  (vector-ref svec slot-id))
               (rc  (vector-ref sl 1))
               (ok? (and (vector-ref sl 0) (> rc 0))))
          (when ok?
            (let ((nr (- rc 1)))
              (vector-set! sl 1 nr)
              (when (<= nr 0)
                (vector-set! sl 0 #f)
                (s64vector-set! ctrs 6 (max 0 (- (s64vector-ref ctrs 6) 1))))))
          (mutex-unlock! mu)
          ok?)))))

;; Restore Metal GDN recurrent buffers + GQA attention position from `slot-id`.
;; M15 Fail-Closed: refuses if `!allocated || refcount <= 0` (`-2`) OR if
;; `slot.pos < unified-floor` (`-3`).
;; Returns `(values rc restored-pos restored-epoch restored-next-in-tok)`.
(def (gdn-pool-restore-slot! pool slot-id (unified-floor 0))
  (let ((prog (vector-ref pool 0))
        (cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      (values -2 0 0 -1)
      (begin
        (mutex-lock! mu)
        (let* ((sl (vector-ref svec slot-id)))
          (cond
           ((not (and (vector-ref sl 0) (> (vector-ref sl 1) 0)))
            (mutex-unlock! mu)
            (values -2 0 0 -1))
           ((< (vector-ref sl 3) unified-floor)
            (s64vector-set! ctrs 3 (+ (s64vector-ref ctrs 3) 1))
            (mutex-unlock! mu)
            (values -3 (vector-ref sl 3) (vector-ref sl 2) (vector-ref sl 5)))
           (else
            (let* ((rev-pairs (map (lambda (p) (cons (cdr p) (car p))) (vector-ref sl 6)))
                   (brc       (gpu-prog-blit-pairs! prog rev-pairs))
                   (rpos      (vector-ref sl 3))
                   (rep       (vector-ref sl 2))
                   (rtok      (vector-ref sl 5)))
              (when (= brc 0)
                (gpu-prog-set-pos! prog rpos)
                (s64vector-set! ctrs 1 (+ (s64vector-ref ctrs 1) 1)))
              (mutex-unlock! mu)
              (values brc rpos rep rtok)))))))))

;; M30: Async queue-ordered snapshot into explicit `slot-id` (0 CPU wait).
;; Enforces the exact same M15 fail-closed live-slot guard as `gdn-pool-snapshot-slot!`.
(def (gdn-pool-snapshot-slot-async! pool slot-id parent-id epoch next-in-tok)
  (let ((prog (vector-ref pool 0))
        (cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      -2
      (begin
        (mutex-lock! mu)
        (let* ((sl (vector-ref svec slot-id))
               (rc (cond
                    ((and (vector-ref sl 0) (> (vector-ref sl 1) 0))
                     (s64vector-set! ctrs 2 (+ (s64vector-ref ctrs 2) 1))
                     -1)
                    (else
                     (let* ((pairs (vector-ref sl 6))
                            (brc   (%gdn-submit-blit-pairs-async-locked! pool pairs)))
                       (if (= brc 0)
                         (begin
                           (vector-set! sl 0 #t)
                           (vector-set! sl 1 1)
                           (vector-set! sl 2 epoch)
                           (vector-set! sl 3 (gpu-prog-pos prog))
                           (vector-set! sl 4 parent-id)
                           (vector-set! sl 5 next-in-tok)
                           (s64vector-set! ctrs 0 (+ (s64vector-ref ctrs 0) 1))
                           (s64vector-set! ctrs 6 (+ (s64vector-ref ctrs 6) 1))
                           (s64vector-set! ctrs 8 (+ (s64vector-ref ctrs 8) 1))
                           0)
                         brc))))))
          (mutex-unlock! mu)
          rc)))))

;; M30: Find a free slot strictly within `[0, soft-slot-limit)`, snapshot
;; asynchronously onto the serial Metal queue, and return `slot-id` (or `-1`).
(def (gdn-pool-alloc-and-snapshot-async! pool parent-id epoch next-in-tok)
  (let ((lim  (vector-ref pool 5))
        (svec (vector-ref pool 2)))
    (let lp ((s 0))
      (cond
       ((>= s lim) -1)
       ((let ((sl (vector-ref svec s)))
          (not (and (vector-ref sl 0) (> (vector-ref sl 1) 0))))
        (if (= (gdn-pool-snapshot-slot-async! pool s parent-id epoch next-in-tok) 0)
          s
          (lp (+ s 1))))
       (else (lp (+ s 1)))))))

;; M30: Async queue-ordered restore from `slot-id` (0 CPU wait; strictly FIFO
;; ordered before the subsequent compute wave on the same `MTLCommandQueue`).
(def (gdn-pool-restore-slot-async! pool slot-id (unified-floor 0))
  (let ((prog (vector-ref pool 0))
        (cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      (values -2 0 0 -1)
      (begin
        (mutex-lock! mu)
        (let* ((sl (vector-ref svec slot-id)))
          (cond
           ((not (and (vector-ref sl 0) (> (vector-ref sl 1) 0)))
            (mutex-unlock! mu)
            (values -2 0 0 -1))
           ((< (vector-ref sl 3) unified-floor)
            (s64vector-set! ctrs 3 (+ (s64vector-ref ctrs 3) 1))
            (mutex-unlock! mu)
            (values -3 (vector-ref sl 3) (vector-ref sl 2) (vector-ref sl 5)))
           (else
            (let* ((rev-pairs (map (lambda (p) (cons (cdr p) (car p))) (vector-ref sl 6)))
                   (brc       (%gdn-submit-blit-pairs-async-locked! pool rev-pairs))
                   (rpos      (vector-ref sl 3))
                   (rep       (vector-ref sl 2))
                   (rtok      (vector-ref sl 5)))
              (when (= brc 0)
                (gpu-prog-set-pos! prog rpos)
                (s64vector-set! ctrs 1 (+ (s64vector-ref ctrs 1) 1))
                (s64vector-set! ctrs 9 (+ (s64vector-ref ctrs 9) 1)))
              (mutex-unlock! mu)
              (values brc rpos rep rtok)))))))))

(def (gdn-pool-stats pool)
  (let ((ctrs (vector-ref pool 3)))
    (list (cons 'slot-cap (vector-ref pool 1))
          (cons 'soft-slot-limit (vector-ref pool 5))
          (cons 'draining-pinned (gdn-pool-draining-pinned-count pool))
          (cons 'active-slots (s64vector-ref ctrs 6))
          (cons 'snapshots (s64vector-ref ctrs 0))
          (cons 'restores (s64vector-ref ctrs 1))
          (cons 'async-snapshots (s64vector-ref ctrs 8))
          (cons 'async-restores (s64vector-ref ctrs 9))
          (cons 'async-blits (s64vector-ref ctrs 10))
          (cons 'ticket-drains (s64vector-ref ctrs 11))
          (cons 'pending-tickets (length (vector-ref pool 6)))
          (cons 'overwrite-blocked (s64vector-ref ctrs 2))
          (cons 'floor-blocked (s64vector-ref ctrs 3))
          (cons 'live-slot-overwrites (s64vector-ref ctrs 4))
          (cons 'floor-violations (s64vector-ref ctrs 5))
          (cons 'epoch-mismatches (s64vector-ref ctrs 7)))))
