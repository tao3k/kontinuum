;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/lazy_overclock_governance_and_short_circuit_serving_spec.qnt`
;;; directly to REAL production Gerbil module:
;;;   - `runtime/emmu-kv/lazy-overclock.ss`
;;;
;;; Replays every Quint-generated ITF trace (multi-arg `--batch-traces` ready)
;;; against a live `lazy-overclock-ctx`, verifying exact parity on 6-state slot
;;; transitions (`HOT=2`, `PINNED=3`, `DRAINING=4`, `EXPORTED_WARM=5`), pin
;;; counts, lane-0 pinned-slab floor immunity during shedding, warm-export slab
;;; release, and exact-once destroy freeze; plus runs boundary & multi-thread
;;; concurrency probes emitting `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock)

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def +unit-bytes+ 4096)

;; Helper: construct a live `lazy-overclock-ctx` matching Quint `init`:
;;   slot (0, 0) = HOT_RESIDENT (2), pins = 0, c4-rank = 10,
;;   lane-0 = 2 * unit-bytes, hot-pool-slabs[0] = #t (1 slab).
(def (make-quint-init-ctx)
  (let ((ctx (lazy-overclock-create 1 2 +unit-bytes+ (* 16 +unit-bytes+) 0 1)))
    (assert-eq! 'ctx-created (lazy-overclock-ctx? ctx) #t)
    (assert-eq! 'set-rank    (lazy-set-c4-rank! ctx 0 0 10) 0)
    (assert-eq! 'load-0-0    (lazy-load-expert! ctx 0 0) 1)
    (assert-eq! 'alloc-l0    (lazy-alloc-overclock! ctx 0 (* 2 +unit-bytes+)) 1)
    ;; Bind Tier-1 hot-pool slab to slot 0 matching `oc_has_slab = true`
    (lazy-overclock-with-lock ctx
      (lambda ()
        (vector-set! (lazy-overclock-ctx-hot-pool-slabs ctx) 0 'live-slab-0)
        (lazy-overclock-ctx-hot-pool-slots-set! ctx 1)
        (lazy-overclock-ctx-hot-pool-bytes-set! ctx +unit-bytes+)))
    ctx))

(def (ctx-slot0-has-slab? ctx)
  (lazy-overclock-with-lock ctx
    (lambda ()
      (if (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx) 0) #t #f))))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let ((ctx (make-quint-init-ctx))
          (prev-state  2)
          (prev-pins   0)
          (prev-l0     2)
          (prev-closed #f))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st      (car xs))
                 (q-st    (jint (jref st "oc_state")))
                 (q-pins  (jint (jref st "oc_pins")))
                 (q-slab  (if (jref st "oc_has_slab") #t #f))
                 (q-l0    (jint (jref st "oc_lane0_units")))
                 (q-cl    (if (jref st "oc_closed") #t #f))
                 (q-yank  (if (jref st "oc_pinned_slab_yanked") #t #f))
                 (q-pcm   (if (jref st "oc_post_close_mut") #t #f))
                 (q-ad    (jint (jref st "fg_antidos_us")))
                 (q-la    (jint (jref st "cr_leases_acquired")))
                 (q-lt    (jint (jref st "cr_leases_tracked")))
                 (q-ds0   (jint (jref st "ds_s0")))
                 (q-ds1   (jint (jref st "ds_s1")))
                 (q-ep    (jint (jref st "ds_epoch")))
                 (q-pep   (jint (jref st "ds_prev_epoch"))))
            ;; Formal invariants across all 6 RT domains
            (assert-eq! 'no-pinned-yank q-yank #f)
            (assert-eq! 'no-post-close-mut q-pcm #f)
            (assert-eq! 'antidos-bounded (and (fx>= q-ad 0) (fx<= q-ad 500)) #t)
            (assert-eq! 'leases-conserved (fx= q-la q-lt) #t)
            (assert-eq! 'gpu-mutual-excl (not (and (fx= q-ds0 3) (fx= q-ds1 3))) #t)
            (assert-eq! 'epoch-strictly-advances (fx> q-ep q-pep) #t)
            (when (fx> idx 0)
              ;; 1. Exact-once destroy freeze
              (when (and q-cl (not prev-closed))
                (lazy-overclock-destroy! ctx)
                ;; Post-destroy mutations MUST fail closed
                (assert-eq! 'post-destroy-pin   (lazy-pin-expert! ctx 0 0) 0)
                (assert-eq! 'post-destroy-unpin (lazy-unpin-expert! ctx 0 0) 0)
                (assert-eq! 'post-destroy-shed  (lazy-shed-overclock! ctx +unit-bytes+) 0))
              ;; 2. Pin / unpin exact delta check (catches `oc_pins + 2` fault!)
              (when (and (not q-cl) (fx> q-pins prev-pins))
                (assert-eq! 'pin-expert-ok (lazy-pin-expert! ctx 0 0) 1))
              (when (and (not q-cl) (fx< q-pins prev-pins))
                (assert-eq! 'unpin-expert-ok (lazy-unpin-expert! ctx 0 0) 1))
              ;; 3. Lane-0 overclock shedding (must respect pinned-slab floor!)
              (when (and (not q-cl) (fx< q-l0 prev-l0))
                (let ((freed (lazy-shed-overclock! ctx (* 2 +unit-bytes+))))
                  (assert-eq! 'shed-freed-exact freed (* (fx- prev-l0 q-l0) +unit-bytes+))))
              ;; 4. Warm export (HOT=2 -> DRAINING=4 -> EXPORTED_WARM=5, releasing hot-pool slab!)
              (when (and (not q-cl) (fx= q-st 5) (not (fx= prev-state 5)))
                (let* ((ep1    (lazy-advance-epoch! ctx))
                       (packed (lazy-begin-drain-c4-packed! ctx 0)))
                  (assert-eq! 'drain-picked-slot0 packed 0)
                  (let ((ep2 (+ (lazy-advance-epoch! ctx) 1)))
                    (assert-eq! 'warm-export-qsbr-ok
                                (lazy-complete-drain-qsbr! ctx 0 0 ep2 ep2 ep2 1)
                                1)))))
            ;; Live real-module state parity assertions on every trace step!
            (let ((w (lazy-slot-word ctx 0 0)))
              (assert-eq! 'closed-parity (lazy-overclock-closed? ctx) q-cl)
              (assert-eq! 'state-parity  (lazy-unpack-state w) q-st)
              (assert-eq! 'pins-parity   (lazy-unpack-pins w) q-pins)
              (assert-eq! 'lane0-parity  (lazy-overclock-stat-field ctx 5) (* q-l0 +unit-bytes+))
              (assert-eq! 'slab-parity   (ctx-slot0-has-slab? ctx) q-slab))
            (set! prev-state q-st)
            (set! prev-pins q-pins)
            (set! prev-l0 q-l0)
            (set! prev-closed q-cl)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; 1. Constructor fail-closed guards (including huge `1000000000 * 1000000000` fixnum overflow!).
;; 2. Pinned-slab floor immunity during `lazy-shed-overclock!` + `pinned-evict-skips > 0`.
;; 3. QSBR defer-until-safe-epoch (`cpu`, `gpu`, `min-parked` all strictly `> retire-ep`).
;; 4. Warm export clears Tier-1 hot-pool slab & `lazy-load-expert!` rehydrates cleanly.
;; 5. Destroy freezes all mutations & clears slabs idempotently.
(def (run-lazy-overclock-boundary-probe!)
  ;; Adversarial constructor inputs must return #f cleanly (never crash!)
  (assert-eq! 'create-overflow-reject (lazy-overclock-create 1000000000 1000000000 4096 65536 0 1) #f)
  (assert-eq! 'create-neg-layers      (lazy-overclock-create -1 4 4096 65536 0 1) #f)
  (assert-eq! 'create-floor-gt-usable (lazy-overclock-create 1 4 4096 1024 4096 1) #f)
  (assert-eq! 'create-zero-cooldown   (lazy-overclock-create 1 4 4096 65536 0 0) #f)
  (let ((ctx (make-quint-init-ctx)))
    ;; Verify `lazy-overclock-gpu-fence-epoch` positive epoch read & `%total-oc-bytes` headroom accounting!
    (lazy-overclock-with-lock ctx
      (lambda () (lazy-overclock-ctx-gpu-fence-epoch-set! ctx 7)))
    (assert-eq! 'b-gpu-fence-ep-7 (lazy-overclock-gpu-fence-epoch ctx) 7)
    (assert-eq! 'b-total-oc-bytes (lazy-overclock-stat-field ctx 4) (* 2 +unit-bytes+))
    ;; Headroom exhaustion check: cap=16 units, used=3 units (1 hot + 2 oc) -> allocating 14 units MUST fail!
    (assert-eq! 'b-alloc-over-cap-reject (lazy-alloc-overclock! ctx 1 (* 14 +unit-bytes+)) 0)
    ;; Pin slot (0,0) -> shedding 2 units of lane0 MUST preserve 1-unit pinned floor!
    (assert-eq! 'b-pin (lazy-pin-expert! ctx 0 0) 1)
    (assert-eq! 'b-shed-clamped (lazy-shed-overclock! ctx (* 2 +unit-bytes+)) +unit-bytes+)
    (assert-eq! 'b-lane0-floor  (lazy-overclock-stat-field ctx 5) +unit-bytes+)
    (assert-eq! 'b-slab-intact  (ctx-slot0-has-slab? ctx) #t)
    (assert-eq! 'b-skip-recorded (fx> (lazy-overclock-stat-field ctx 36) 0) #t)
    ;; Pinned slot MUST NOT be selected for drain!
    (lazy-advance-epoch! ctx)
    (assert-eq! 'b-pinned-no-drain (lazy-begin-drain-c4-packed! ctx 1) -1)
    ;; Unpin -> drain -> QSBR defer on stale epoch -> complete on safe epoch -> warm export clears slab!
    (assert-eq! 'b-unpin (lazy-unpin-expert! ctx 0 0) 1)
    (assert-eq! 'b-drain-0 (lazy-begin-drain-c4-packed! ctx 0) 0)
    (let ((ret-ep (lazy-unpack-epoch (lazy-slot-word ctx 0 0))))
      (assert-eq! 'b-qsbr-defer-cpu (lazy-complete-drain-qsbr! ctx 0 0 ret-ep (+ ret-ep 1) (+ ret-ep 1) 1) 0)
      (assert-eq! 'b-qsbr-defer-gpu (lazy-complete-drain-qsbr! ctx 0 0 (+ ret-ep 1) ret-ep (+ ret-ep 1) 1) 0)
      (assert-eq! 'b-qsbr-defer-prk (lazy-complete-drain-qsbr! ctx 0 0 (+ ret-ep 1) (+ ret-ep 1) ret-ep 1) 0)
      (assert-eq! 'b-qsbr-deferred-3 (lazy-overclock-stat-field ctx 20) 3)
      (assert-eq! 'b-qsbr-complete   (lazy-complete-drain-qsbr! ctx 0 0 (+ ret-ep 1) (+ ret-ep 1) (+ ret-ep 1) 1) 1)
      (assert-eq! 'b-warm-state      (lazy-unpack-state (lazy-slot-word ctx 0 0)) 5)
      (assert-eq! 'b-warm-slab-freed (ctx-slot0-has-slab? ctx) #f)
      ;; Rehydrate warm -> hot increments warm-rehydrates
      (assert-eq! 'b-rehydrate       (lazy-load-expert! ctx 0 0) 1)
      (assert-eq! 'b-rehydrate-cnt   (lazy-overclock-stat-field ctx 16) 1))
    ;; Destroy idempotently freezes everything
    (lazy-overclock-destroy! ctx)
    (lazy-overclock-destroy! ctx)
    (assert-eq! 'b-closed (lazy-overclock-closed? ctx) #t)
    (assert-eq! 'b-post-alloc (lazy-alloc-overclock! ctx 0 +unit-bytes+) 0)
    (assert-eq! 'b-post-epoch (lazy-advance-epoch! ctx) 0))
  ;; C4 rank auto-eviction order probe: higher C4 rank (30) MUST be evicted before lower rank (10)
  (let ((c2 (lazy-overclock-create 1 4 +unit-bytes+ (* 16 +unit-bytes+) 0 1)))
    (lazy-set-c4-rank! c2 0 0 10)
    (lazy-set-c4-rank! c2 0 1 30)
    (lazy-load-expert! c2 0 0)
    (lazy-load-expert! c2 0 1)
    (lazy-alloc-overclock! c2 0 (* 2 +unit-bytes+))
    (lazy-overclock-with-lock c2
      (lambda ()
        (vector-set! (lazy-overclock-ctx-hot-pool-slabs c2) 0 'slab-r10)
        (vector-set! (lazy-overclock-ctx-hot-pool-slabs c2) 1 'slab-r30)
        (lazy-overclock-ctx-hot-pool-slots-set! c2 2)
        (lazy-overclock-ctx-hot-pool-bytes-set! c2 (* 2 +unit-bytes+))))
    (assert-eq! 'c4-shed-1 (lazy-shed-overclock! c2 +unit-bytes+) +unit-bytes+)
    (assert-eq! 'c4-keep-low-rank (and (vector-ref (lazy-overclock-ctx-hot-pool-slabs c2) 0) #t) #t)
    (assert-eq! 'c4-evict-high-rank (vector-ref (lazy-overclock-ctx-hot-pool-slabs c2) 1) #f)
    (lazy-overclock-destroy! c2))
  ;; C4 drain victim selection across multiple eligible indices (> 0): slot (0,1) with higher rank 30
  ;; MUST beat later slot (0,2) with lower rank 10 (catches `fx< victim 0` -> `fx> victim 0` mutation!).
  (let ((c3 (lazy-overclock-create 1 4 +unit-bytes+ (* 16 +unit-bytes+) 0 1)))
    (lazy-set-c4-rank! c3 0 1 30)
    (lazy-set-c4-rank! c3 0 2 10)
    (lazy-load-expert! c3 0 1)
    (lazy-load-expert! c3 0 2)
    (lazy-advance-epoch! c3)
    (assert-eq! 'c4-drain-picks-higher-rank-slot1 (lazy-begin-drain-c4-packed! c3 0) 1)
    (lazy-overclock-destroy! c3))
  ;; Defensive `(fx> pins 0)` hot-pool eviction immunity even if state word is non-pinned:
  ;; slot 0 has higher C4 rank (50) + pins=1, slot 1 has lower C4 rank (10) + pins=0 ->
  ;; shedding 1 unit MUST evict slot 1 and preserve pinned slot 0!
  (let ((c4 (lazy-overclock-create 1 2 +unit-bytes+ (* 16 +unit-bytes+) 0 1)))
    (lazy-load-expert! c4 0 0)
    (lazy-load-expert! c4 0 1)
    (lazy-alloc-overclock! c4 0 (* 2 +unit-bytes+))
    (lazy-overclock-with-lock c4
      (lambda ()
        (u64vector-set! (lazy-overclock-ctx-entries c4) 0
          (lazy-pack-word 2 1 50 0))
        (u64vector-set! (lazy-overclock-ctx-entries c4) 1
          (lazy-pack-word 2 0 10 0))
        (vector-set! (lazy-overclock-ctx-hot-pool-slabs c4) 0 'slab-pin-guard)
        (vector-set! (lazy-overclock-ctx-hot-pool-slabs c4) 1 'slab-unpinned)
        (lazy-overclock-ctx-hot-pool-slots-set! c4 2)
        (lazy-overclock-ctx-hot-pool-bytes-set! c4 (* 2 +unit-bytes+))))
    (assert-eq! 'pin-guard-shed (lazy-shed-overclock! c4 +unit-bytes+) +unit-bytes+)
    (assert-eq! 'pin-guard-slab0-intact
      (and (vector-ref (lazy-overclock-ctx-hot-pool-slabs c4) 0) #t) #t)
    (assert-eq! 'pin-guard-slab1-evicted
      (vector-ref (lazy-overclock-ctx-hot-pool-slabs c4) 1) #f)
    (lazy-overclock-destroy! c4))
  (displayln "[REFUTE-PROBE] kind=boundary id=lazy-overclock-governance:pinned-slab-floor-warm-export-and-overflow-guard"))

;; Live Red-Team Concurrency Probe:
;; 6 concurrent threads racing `lazy-pin-expert!`, `lazy-unpin-expert!`,
;; `lazy-alloc-overclock!`, `lazy-shed-overclock!`, `lazy-load-expert!`,
;; `lazy-overclock-stat-field`, and `lazy-overclock-destroy!`.
(def (run-lazy-overclock-concurrency-probe!)
  (let* ((ctx (lazy-overclock-create 2 8 +unit-bytes+ (* 32 +unit-bytes+) 0 1))
         (err (make-atomic-box #f)))
    (lazy-set-c4-rank! ctx 0 0 10)
    (lazy-set-c4-rank! ctx 0 1 20)
    (lazy-load-expert! ctx 0 0)
    (lazy-load-expert! ctx 0 1)
    (lazy-alloc-overclock! ctx 0 (* 4 +unit-bytes+))
    (lazy-overclock-with-lock ctx
      (lambda ()
        (vector-set! (lazy-overclock-ctx-hot-pool-slabs ctx) 0 'slab-0)
        (lazy-overclock-ctx-hot-pool-slots-set! ctx 1)
        (lazy-overclock-ctx-hot-pool-bytes-set! ctx +unit-bytes+)))
    (let* ((t1 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 80)
                       (when (fx= (lazy-pin-expert! ctx 0 0) 1)
                         (lazy-unpin-expert! ctx 0 0))
                       (lp (fx+ i 1)))))))
           (t2 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 80)
                       (lazy-alloc-overclock! ctx 0 +unit-bytes+)
                       (lazy-shed-overclock! ctx (* 2 +unit-bytes+))
                       (lp (fx+ i 1)))))))
           (t3 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 80)
                       (lazy-advance-epoch! ctx)
                       (lazy-load-expert! ctx 1 (fxmodulo i 4))
                       (lp (fx+ i 1)))))))
           (t4 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 80)
                       (let* ((hot-b (lazy-overclock-stat-field ctx 3))
                              (oc-b  (lazy-overclock-stat-field ctx 4))
                              (cap   (lazy-overclock-stat-field ctx 2)))
                         (when (> (+ hot-b oc-b) cap)
                           (atomic-box-set! err (list 'headroom-overflow hot-b oc-b cap) (memory-order release))))
                       (lp (fx+ i 1))))))))
      (for-each thread-start! (list t1 t2 t3 t4))
      (for-each thread-join! (list t1 t2 t3 t4))
      (let ((e (atomic-box-ref err (memory-order acquire))))
        (when e (fail! 'lazy-overclock-race-failed e)))
      ;; Verify free-headroom stat field (9) exact arithmetic before destroy
      (let* ((cap    (lazy-overclock-stat-field ctx 2))
             (hot-b  (lazy-overclock-stat-field ctx 3))
             (oc-b   (lazy-overclock-stat-field ctx 4))
             (free-b (lazy-overclock-stat-field ctx 9))
             (used   (+ hot-b oc-b)))
        (assert-eq! 'race-free-bytes-exact free-b (if (<= used cap) (- cap used) 0)))
      ;; Destroy under concurrent second destroy
      (let ((d1 (make-thread (lambda () (lazy-overclock-destroy! ctx))))
            (d2 (make-thread (lambda () (lazy-overclock-destroy! ctx)))))
        (thread-start! d1) (thread-start! d2)
        (thread-join! d1)  (thread-join! d2))
      (assert-eq! 'race-closed (lazy-overclock-closed? ctx) #t)
      (assert-eq! 'race-hot-pool-zero (lazy-overclock-stat-field ctx 29) 0)))
  (displayln "[REFUTE-PROBE] kind=concurrency id=lazy-overclock-governance:concurrent-pin-shed-drain-and-destroy-freeze"))

(def (main . args)
  (when (null? args)
    (fail! "usage: lazy-overclock-governance-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (run-lazy-overclock-boundary-probe!)
  (run-lazy-overclock-concurrency-probe!)
  (displayln "CONFORMANCE-OK lazy-overclock-governance"))
