;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXVIII (Defect M15 / REQ-TCLR-3):
;;; Multi-Slot Refcounted Generation-Tagged Hybrid GDN+GQA Lineage Pool
;;; (`runtime/wavefront/gdn-lineage-pool.ss`).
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

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/std/contracts/decision-head-device-capability
                 make-decision-head-gdn-pool-capability
                 register-decision-head-gdn-pool-capability!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves)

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

(def (%gdn-write-blit-copy! tape idx src-h dst-h (sz 0) (src-off 0) (dst-off 0))
  (pack-gpu-blit-copy-256b! tape idx src-h dst-h sz src-off dst-off))

;; Slot descriptor vector (9 fields):
;;   0: allocated?  (boolean)
;;   1: refcount    (fixnum >= 0)
;;   2: epoch       (fixnum)
;;   3: pos         (fixnum)
;;   4: parent-id   (fixnum, -1 for root)
;;   5: next-in-tok (fixnum)
;;   6: bank-handles (list of `(live-h . snap-h)` pairs dedicated to this slot)
;;   7: layer-kv-pos (u32vector copy of per-layer compacted KV watermarks)
;;   8: oopp-compacted? (boolean)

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

;; Lazy on-demand GPU bank materialization (`ResidencySlimmingAndBatchedTopMSafety` Thm 3):
;; unused slots allocate `0` GPU bytes until their first snapshot!
(def (%gdn-ensure-slot-bank-locked! pool sl)
  (let ((existing (vector-ref sl 6)))
    (if (list? existing)
      existing
      (let* ((prog (vector-ref pool 0))
             (ctrs (vector-ref pool 3))
             (ents (if (> (vector-length pool) 7) (vector-ref pool 7) '()))
             (bank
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
        (vector-set! sl 6 bank)
        (when (and (> (s64vector-length ctrs) 12))
          (s64vector-set! ctrs 12 (+ (s64vector-ref ctrs 12) 1)))
        bank))))

(def (make-gdn-lineage-pool prog (slot-cap 4))
  (let* ((cap   (max 1 (min 32 slot-cap)))
         (rbufs (gpu-prog-runtime-bufs prog))
         (ents  (vector-ref rbufs 7))
         (svec  (make-vector cap #f))
         (tvec  (make-vector cap #f))
         (ctrs  (make-s64vector 13 0)))
    (do ((s 0 (+ s 1))) ((>= s cap))
      (vector-set! svec s (vector #f 0 0 0 -1 -1 #f #f #f)))
    (vector prog cap svec ctrs (make-completion-fifo-gate 'kont-gdn-lineage-pool)
            cap '() ents tvec (make-u8vector +dev-disp-bytes+ 0))))

;; Pre-pack and cache immutable `(snap-tape, rest-tape, nd)` per materialized slot
;; (`0` per-call heap allocation, `0` list reversal, `0` record repacking on hot snapshots/restores).
;; Distinct-buffer Metal blit DMA runs barrier-free across disjoint `MTLBuffer` pairs
;; (empirically faster than compute-copy at both 6.4 MiB and 76.5 MiB).
(def (%gdn-ensure-slot-tapes-locked! pool slot-id sl)
  (let* ((tvec (and (> (vector-length pool) 8) (vector-ref pool 8)))
         (hit  (and (vector? tvec) (vector-ref tvec slot-id))))
    (if (vector? hit)
      hit
      (let* ((pairs (%gdn-ensure-slot-bank-locked! pool sl))
             (nd    (length pairs))
             (stape (and (> nd 0) (make-u8vector (* nd +dev-disp-bytes+) 0)))
             (rtape (and (> nd 0) (make-u8vector (* nd +dev-disp-bytes+) 0))))
        (when (> nd 0)
          (let lp ((xs pairs) (i 0))
            (when (pair? xs)
              (let ((lh (caar xs)) (sh (cdar xs)))
                (%gdn-write-blit-copy! stape i lh sh)
                (%gdn-write-blit-copy! rtape i sh lh))
              (lp (cdr xs) (+ i 1)))))
        (let ((ent (vector stape rtape nd)))
          (when (vector? tvec) (vector-set! tvec slot-id ent))
          ent)))))

;; Caller holds `mu`. Submits a pre-packed slot copy tape (sync or async) with zero allocation.
(def (%gdn-submit-cached-tape-locked! pool tape nd async?)
  (if (or (not tape) (<= nd 0))
    0
    (let ((prog (vector-ref pool 0)))
      (when (and async? (>= (length (vector-ref pool 6)) +gdn-pool-async-soft-watermark+))
        (%gdn-drain-tickets-locked! pool))
      (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
        (if (< tk 0)
          -2
          (if async?
            (begin (vector-set! pool 6 (cons tk (vector-ref pool 6))) 0)
            (begin (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog) 0)))))))

;; Caller must hold `mu`. Drains all pending async copy tickets cleanly newest-first
;; (1 blocking wait on the last FIFO CB + `0 us` non-blocking reaps for prior CBs)
;; and releases completed ticket slots so the hardware ring never leaks.
(def (%gdn-drain-tickets-locked! pool)
  (let ((prog (vector-ref pool 0))
        (ctrs (vector-ref pool 3))
        (tks  (vector-ref pool 6)))
    (when (pair? tks)
      (vector-set! pool 6 '())
      (unwind-protect
        (for-each (lambda (tk) (gpu-prog-wait-ticket! prog tk)) tks)
        (begin
          (gpu-prog-release-tickets! prog)
          (s64vector-set! ctrs 11 (+ (s64vector-ref ctrs 11) 1)))))
    0))

(defrule (%with-pool-lock mu thunk)
  (with-completion-fifo-gate mu
    (thunk)))

;; Drain all pending async tickets on this pool.
(def (gdn-pool-drain-tickets! pool)
  (%with-pool-lock (vector-ref pool 4)
    (lambda () (%gdn-drain-tickets-locked! pool))))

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
      (%with-pool-lock mu
        (lambda ()
          (when (>= (length (vector-ref pool 6)) +gdn-pool-async-soft-watermark+)
            (%gdn-drain-tickets-locked! pool))
          (let ((tape (if (> (vector-length pool) 9)
                        (vector-ref pool 9)
                        (make-u8vector +dev-disp-bytes+ 0))))
            (%gdn-write-blit-copy! tape 0 src-buf dst-buf nbytes src-off dst-off)
            (let ((tk (gpu-prog-submit-tape! prog tape 1 0)))
              (if (< tk 0)
                -2
                (begin
                  (vector-set! pool 6 (cons tk (vector-ref pool 6)))
                  (s64vector-set! ctrs 10 (+ (s64vector-ref ctrs 10) 1))
                  0)))))))))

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
    (%with-pool-lock mu
      (lambda ()
        (vector-set! pool 5 lim)
        (let lp ((s lim) (draining 0))
          (if (>= s cap)
            (values lim draining)
            (let ((sl (vector-ref svec s)))
              (lp (+ s 1)
                  (if (and (vector-ref sl 0) (> (vector-ref sl 1) 0))
                    (+ draining 1)
                    draining)))))))))

(def (%gdn-draining-pinned-locked pool)
  (let ((cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (lim  (vector-ref pool 5)))
    (let lp ((s lim) (draining 0))
      (if (>= s cap)
        draining
        (let ((sl (vector-ref svec s)))
          (lp (+ s 1)
              (if (and (vector-ref sl 0) (> (vector-ref sl 1) 0))
                (+ draining 1)
                draining)))))))

(def (gdn-pool-draining-pinned-count pool)
  (%with-pool-lock (vector-ref pool 4)
    (lambda () (%gdn-draining-pinned-locked pool))))

;; Snapshot slot metadata under `mu` for tear-free Actor-Fanout inspection.
(def (gdn-pool-slot-info pool slot-id)
  (let ((cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      #f
      (%with-pool-lock mu
        (lambda ()
          (let ((sl (vector-ref svec slot-id)))
            (list (cons 'slot-id slot-id)
                  (cons 'allocated? (vector-ref sl 0))
                  (cons 'refcount (vector-ref sl 1))
                  (cons 'epoch (vector-ref sl 2))
                  (cons 'pos (vector-ref sl 3))
                  (cons 'parent-id (vector-ref sl 4))
                  (cons 'next-in-tok (vector-ref sl 5))
                  (cons 'layer-bufs (if (list? (vector-ref sl 6)) (length (vector-ref sl 6)) 0)))))))))

;; Caller holds `mu`. Performs sync or async snapshot into `slot-id`.
;; Enforces `slot-id < soft-slot-limit` so explicit snapshots can never
;; re-allocate a slot inside the shrinking draining zone `[soft-limit, cap)`.
(def (%gdn-snapshot-slot-locked! pool slot-id parent-id epoch next-in-tok async?)
  (let* ((prog (vector-ref pool 0))
         (svec (vector-ref pool 2))
         (ctrs (vector-ref pool 3))
         (lim  (vector-ref pool 5))
         (sl   (vector-ref svec slot-id)))
    (cond
     ((>= slot-id lim)
      (s64vector-set! ctrs 2 (+ (s64vector-ref ctrs 2) 1))
      -5)
     ((and (vector-ref sl 0) (> (vector-ref sl 1) 0))
      (s64vector-set! ctrs 2 (+ (s64vector-ref ctrs 2) 1))
      -1)
     (else
      (let* ((tents (%gdn-ensure-slot-tapes-locked! pool slot-id sl))
             (brc   (%gdn-submit-cached-tape-locked! pool (vector-ref tents 0) (vector-ref tents 2) async?)))
        (if (= brc 0)
          (let-values (((p-snap lkv-snap comp?) (gpu-prog-snapshot-oopp-cursors prog)))
            (vector-set! sl 0 #t)
            (vector-set! sl 1 1)
            (vector-set! sl 2 epoch)
            (vector-set! sl 3 p-snap)
            (vector-set! sl 4 parent-id)
            (vector-set! sl 5 next-in-tok)
            (vector-set! sl 7 lkv-snap)
            (vector-set! sl 8 comp?)
            (s64vector-set! ctrs 0 (+ (s64vector-ref ctrs 0) 1))
            (s64vector-set! ctrs 6 (+ (s64vector-ref ctrs 6) 1))
            (when async?
              (s64vector-set! ctrs 8 (+ (s64vector-ref ctrs 8) 1)))
            0)
          brc))))))

;; Snapshot live Metal GDN recurrent state into explicit `slot-id`.
;; M15 Fail-Closed: returns `-1` if `slot-id` is already allocated with `refcount > 0`!
(def (gdn-pool-snapshot-slot! pool slot-id parent-id epoch next-in-tok)
  (let ((cap (vector-ref pool 1))
        (mu  (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      -2
      (%with-pool-lock mu
        (lambda () (%gdn-snapshot-slot-locked! pool slot-id parent-id epoch next-in-tok #f))))))

;; Atomically find a free slot (`refcount == 0`) strictly within `[0, soft-slot-limit)`
;; UNDER `mu` (TOCTOU hardening!), snapshot into it, and return `slot-id` (or `-1`).
(def (gdn-pool-alloc-and-snapshot! pool parent-id epoch next-in-tok)
  (let ((svec (vector-ref pool 2))
        (mu   (vector-ref pool 4)))
    (%with-pool-lock mu
      (lambda ()
        (let ((lim (vector-ref pool 5)))
          (let lp ((s 0))
            (cond
             ((>= s lim) -1)
             ((let ((sl (vector-ref svec s)))
                (not (and (vector-ref sl 0) (> (vector-ref sl 1) 0))))
              (if (= (%gdn-snapshot-slot-locked! pool s parent-id epoch next-in-tok #f) 0)
                s
                (lp (+ s 1))))
             (else (lp (+ s 1))))))))))

(def (gdn-pool-retain-slot! pool slot-id)
  (let ((cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      #f
      (%with-pool-lock mu
        (lambda ()
          (let* ((sl  (vector-ref svec slot-id))
                 (ok? (and (vector-ref sl 0) (> (vector-ref sl 1) 0))))
            (when ok?
              (vector-set! sl 1 (+ (vector-ref sl 1) 1)))
            ok?))))))

(def (gdn-pool-release-slot! pool slot-id)
  (let ((cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      #f
      (%with-pool-lock mu
        (lambda ()
          (let* ((sl  (vector-ref svec slot-id))
                 (rc  (vector-ref sl 1))
                 (ok? (and (vector-ref sl 0) (> rc 0))))
            (when ok?
              (let ((nr (- rc 1)))
                (vector-set! sl 1 nr)
                (when (<= nr 0)
                  ;; & hardening: unwind-safe ticket drain + guaranteed
                  ;; slot deallocation so a failed blit wait never leaves a zombie slot.
                  (unwind-protect
                    (when (pair? (vector-ref pool 6))
                      (%gdn-drain-tickets-locked! pool))
                    (begin
                      (vector-set! sl 0 #f)
                      (s64vector-set! ctrs 6 (max 0 (- (s64vector-ref ctrs 6) 1))))))))
            ok?))))))

;; Restore Metal GDN recurrent buffers + GQA attention position from `slot-id`.
;; M15 Fail-Closed: refuses if `!allocated || refcount <= 0` (`-2`), if
;; `slot.pos < unified-floor` (`-3`), OR if `expected-epoch` is provided and
;; mismatches `slot.epoch` (`-4` ABA guard!).
;; Returns `(values rc restored-pos restored-epoch restored-next-in-tok)`.
(def (gdn-pool-restore-slot! pool slot-id (unified-floor 0) (expected-epoch #f))
  (let ((prog (vector-ref pool 0))
        (cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      (values -2 0 0 -1)
      (%with-pool-lock mu
        (lambda ()
          (let* ((sl (vector-ref svec slot-id)))
            (cond
             ((not (and (vector-ref sl 0) (> (vector-ref sl 1) 0)))
              (values -2 0 0 -1))
             ((and expected-epoch (not (= (vector-ref sl 2) expected-epoch)))
              (s64vector-set! ctrs 7 (+ (s64vector-ref ctrs 7) 1))
              (values -4 (vector-ref sl 3) (vector-ref sl 2) (vector-ref sl 5)))
             ((< (vector-ref sl 3) unified-floor)
              (s64vector-set! ctrs 3 (+ (s64vector-ref ctrs 3) 1))
              (values -3 (vector-ref sl 3) (vector-ref sl 2) (vector-ref sl 5)))
             (else
              (when (pair? (vector-ref pool 6))
                (%gdn-drain-tickets-locked! pool))
              (let* ((tents (%gdn-ensure-slot-tapes-locked! pool slot-id sl))
                     (brc   (%gdn-submit-cached-tape-locked! pool (vector-ref tents 1) (vector-ref tents 2) #f))
                     (rpos  (vector-ref sl 3))
                     (rep   (vector-ref sl 2))
                     (rtok  (vector-ref sl 5)))
                (when (= brc 0)
                  (gpu-prog-restore-oopp-cursors! prog rpos (vector-ref sl 7) (vector-ref sl 8))
                  (s64vector-set! ctrs 1 (+ (s64vector-ref ctrs 1) 1)))
                (values brc rpos rep rtok))))))))))

;; M30: Async queue-ordered snapshot into explicit `slot-id` (0 CPU wait).
(def (gdn-pool-snapshot-slot-async! pool slot-id parent-id epoch next-in-tok)
  (let ((cap (vector-ref pool 1))
        (mu  (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      -2
      (%with-pool-lock mu
        (lambda () (%gdn-snapshot-slot-locked! pool slot-id parent-id epoch next-in-tok #t))))))

;; M30: Atomically find a free slot strictly within `[0, soft-slot-limit)` UNDER `mu`,
;; snapshot asynchronously onto the serial Metal queue, and return `slot-id` (or `-1`).
(def (gdn-pool-alloc-and-snapshot-async! pool parent-id epoch next-in-tok)
  (let ((svec (vector-ref pool 2))
        (mu   (vector-ref pool 4)))
    (%with-pool-lock mu
      (lambda ()
        (let ((lim (vector-ref pool 5)))
          (let lp ((s 0))
            (cond
             ((>= s lim) -1)
             ((let ((sl (vector-ref svec s)))
                (not (and (vector-ref sl 0) (> (vector-ref sl 1) 0))))
              (if (= (%gdn-snapshot-slot-locked! pool s parent-id epoch next-in-tok #t) 0)
                s
                (lp (+ s 1))))
             (else (lp (+ s 1))))))))))

;; M30: Async queue-ordered restore from `slot-id` with optional `expected-epoch` ABA guard.
(def (gdn-pool-restore-slot-async! pool slot-id (unified-floor 0) (expected-epoch #f))
  (let ((prog (vector-ref pool 0))
        (cap  (vector-ref pool 1))
        (svec (vector-ref pool 2))
        (ctrs (vector-ref pool 3))
        (mu   (vector-ref pool 4)))
    (if (or (< slot-id 0) (>= slot-id cap))
      (values -2 0 0 -1)
      (%with-pool-lock mu
        (lambda ()
          (let* ((sl (vector-ref svec slot-id)))
            (cond
             ((not (and (vector-ref sl 0) (> (vector-ref sl 1) 0)))
              (values -2 0 0 -1))
             ((and expected-epoch (not (= (vector-ref sl 2) expected-epoch)))
              (s64vector-set! ctrs 7 (+ (s64vector-ref ctrs 7) 1))
              (values -4 (vector-ref sl 3) (vector-ref sl 2) (vector-ref sl 5)))
             ((< (vector-ref sl 3) unified-floor)
              (s64vector-set! ctrs 3 (+ (s64vector-ref ctrs 3) 1))
              (values -3 (vector-ref sl 3) (vector-ref sl 2) (vector-ref sl 5)))
             (else
              (let* ((tents (%gdn-ensure-slot-tapes-locked! pool slot-id sl))
                     (brc   (%gdn-submit-cached-tape-locked! pool (vector-ref tents 1) (vector-ref tents 2) #t))
                     (rpos  (vector-ref sl 3))
                     (rep   (vector-ref sl 2))
                     (rtok  (vector-ref sl 5)))
                (when (= brc 0)
                  (gpu-prog-restore-oopp-cursors! prog rpos (vector-ref sl 7) (vector-ref sl 8))
                  (s64vector-set! ctrs 1 (+ (s64vector-ref ctrs 1) 1))
                  (s64vector-set! ctrs 9 (+ (s64vector-ref ctrs 9) 1)))
                (values brc rpos rep rtok))))))))))

;; Tear-free locked snapshot of pool telemetry counters & draining count.
(def (gdn-pool-stats pool)
  (%with-pool-lock (vector-ref pool 4)
    (lambda ()
      (let ((ctrs (vector-ref pool 3)))
        (list (cons 'slot-cap (vector-ref pool 1))
              (cons 'soft-slot-limit (vector-ref pool 5))
              (cons 'draining-pinned (%gdn-draining-pinned-locked pool))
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
              (cons 'epoch-mismatches (s64vector-ref ctrs 7))
              (cons 'materialized-slots (if (> (s64vector-length ctrs) 12) (s64vector-ref ctrs 12) 0)))))))

;; Dock authentic Tier-1 `:clan/poo/mop` `DecisionHeadGdnPoolCap.` downward into `Std.Contracts`.
(register-decision-head-gdn-pool-capability!
  (make-decision-head-gdn-pool-capability
    'runtime-gdn-lineage-pool
    gdn-pool-release-slot!
    gdn-pool-slot-info
    gdn-pool-soft-slot-limit
    gdn-pool-restore-slot-async!
    gdn-pool-drain-tickets!
    gdn-pool-alloc-and-snapshot-async!))
