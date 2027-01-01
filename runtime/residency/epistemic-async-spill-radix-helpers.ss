;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-async-spill-radix-helpers
;;;
;;; Transparent Records, Accounted Worker-Fault Telemetry, Lock-Free Atomic
;;; Tenant-Fence Helpers, and GPU-Zero Background `KONTSLB1` Spill Worker for
;;; `EpistemicAsyncSpillRadixPipeline.`.

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name
                 host-thread-join!)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
        "epistemic-prefix-floor-disk-tier-closure.ss"
        "epistemic-radix-batch-tenant-closure.ss")

(export
  +async-spill-worker-faults+
  async-spill-worker-fault-count
  reset-async-spill-worker-fault-count!
  (struct-out async-spill-job)
  (struct-out async-spill-radix-hub)
  (struct-out async-radix-batch-execution-receipt)
  %now-ms
  %list->s32
  %concat-cone-tokens
  %pair-key-member?
  %alist-upsert-str
  %alist-ref-str
  %atomic-cas-update!
  %sync-tenant-fence!
  %join-worker-quiet!
  %check-job-live-fence
  %record-cancelled-verdict!
  %run-one-async-spill-job!
  %wake-async-spill-worker!)

;; ============================================================================
;; 1. Accounted Worker Fault Telemetry & Records (ZERO Raw `box` / Raw Mutex)
;; ============================================================================

(def +async-spill-worker-faults+ (make-atomic-fxbox 0))
(def (async-spill-worker-fault-count) => :fixnum
  (atomic-fxbox-ref +async-spill-worker-faults+ (memory-order acquire)))
(def (reset-async-spill-worker-fault-count!) => :void
  (atomic-fxbox-swap! +async-spill-worker-faults+ 0 (memory-order acquire-release)) (void))

(defstruct async-spill-job
  ((job-id          : :fixnum)
   (kport           : :t)
   (slab-key        : :t)
   (payload         : :u8vector)
   (host-bytes      : :fixnum)
   (gpu-handles     : :fixnum)
   (fence           : async-spill-fence-spec)
   (policy          : :t))
  transparent: #t
  final: #t)

(defstruct async-spill-radix-hub
  ((base-hub                : multi-tenant-radix-hub)
   (max-inflight-host-bytes : :integer)
   (tenant-fence-box        : :t)
   (pending-jobs-box        : :t)
   (worker-state-box        : :t)
   (worker-thread-box       : :t)
   (next-job-id-box         : :t)
   (inflight-count-box      : :t)
   (inflight-host-bytes-box : :t)
   (enqueued-count-box      : :t)
   (committed-count-box     : :t)
   (cancelled-dred-box      : :t)
   (cancelled-epoch-box     : :t)
   (cancelled-other-box     : :t)
   (backpressure-drains-box : :t)
   (parents-promoted-box    : :t)
   (bg-spill-us-box         : :t)
   (fg-sync-spill-bytes-box : :t))
  transparent: #t
  final: #t)

(defstruct async-radix-batch-execution-receipt
  ((schedule                      : radix-batch-schedule)
   (query-receipts                : :list)
   (steiner-roots-materialized    : :fixnum)
   (steiner-prefill-tokens        : :integer)
   (steiner-compose-ms            : :flonum)
   (total-prefix-tokens-reused    : :integer)
   (total-delta-prefill-tokens    : :integer)
   (total-batch-compose-ms        : :flonum)
   (total-batch-decode-ms         : :flonum)
   (total-fg-disk-read-bytes      : :integer)
   (total-fg-sync-spill-bytes     : :integer)
   (host-radix-cache-hits-delta   : :fixnum)
   (parents-promoted-delta        : :fixnum)
   (async-spills-enqueued-delta   : :fixnum)
   (async-spills-committed-delta  : :fixnum)
   (async-spills-cancelled-delta  : :fixnum)
   (async-bg-spill-ms-delta       : :flonum)
   (async-enqueue-fg-ms           : :flonum)
   (cross-tenant-rejects-delta    : :fixnum)
   (cross-tenant-hits             : :fixnum)
   (cross-tenant-drafter-bleed    : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Lock-Free Atomic Helpers & GPU-Zero Background Spill Worker (`AS-1a..1d`)
;; ============================================================================

(def (%now-ms) => :flonum (* 1000.0 (host-clock-now-s)))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((r xs) (i 0))
      (when (pair? r) (s32vector-set! v i (:- (car r) :fixnum)) (lp (cdr r) (fx+ i 1))))
    v))

(def (%concat-cone-tokens (ws : three-tier-disk-uma-workspace) (ordered-ids : :list)) => :list
  (let ((etht (three-tier-disk-uma-workspace-entity-tokens-by-id ws)))
    (let lp ((rem ordered-ids) (acc (three-tier-disk-uma-workspace-spine-tokens ws)))
      (if (null? rem)
        acc
        (lp (cdr rem) (append acc (hash-ref etht (:- (car rem) :string) '())))))))

(def (%pair-key-member? (tid : :string) (cid : :string) (xs : :list)) => :boolean
  (let lp ((r xs))
    (cond
      ((null? r) #f)
      ((and (string=? (caar r) tid) (string=? (cdar r) cid)) #t)
      (else (lp (cdr r))))))

(def (%alist-upsert-str (xs : :list) (k : :string) v) => :list
  (let lp ((r xs) (acc '()) (found? #f))
    (cond
      ((null? r)
       (reverse (if found? acc (cons (cons k v) acc))))
      ((string=? (caar r) k)
       (lp (cdr r) (cons (cons k v) acc) #t))
      (else
       (lp (cdr r) (cons (car r) acc) found?)))))

(def (%alist-ref-str (xs : :list) (k : :string))
  (let lp ((r xs))
    (cond
      ((null? r) #f)
      ((string=? (caar r) k) (cdar r))
      (else (lp (cdr r))))))

(def (%atomic-cas-update! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (%sync-tenant-fence!
       (ahub : async-spill-radix-hub)
       (tenant-id : :string)
       (epoch : :fixnum)
       (defeated-ids : :list)) => :void
  (let ((def-copy (append defeated-ids '())))
    (%atomic-cas-update!
      (async-spill-radix-hub-tenant-fence-box ahub)
      (lambda (al) (%alist-upsert-str al tenant-id (cons epoch def-copy)))))
  (void))

(def (%join-worker-quiet! th) => :void
  (when th
    (with-catch
      (lambda (_exn)
        (atomic-fxbox-fetch-add! +async-spill-worker-faults+ 1 (memory-order acquire-release))
        (void))
      (lambda () (host-thread-join! th) (void)))))

(def (%check-job-live-fence (ahub : async-spill-radix-hub) (job : async-spill-job))
  => async-spill-commit-verdict
  (let* ((fence (async-spill-job-fence job))
         (tid   (async-spill-fence-spec-tenant-id fence))
         (al    (atomic-box-ref (async-spill-radix-hub-tenant-fence-box ahub) (memory-order acquire)))
         (pair  (%alist-ref-str al tid)))
    (if (not (pair? pair))
      (make-async-spill-commit-verdict #f 'reject-cross-tenant-hijack #f)
      (async-spill-evaluate-commit-fence
        (async-spill-job-policy job)
        fence
        tid
        (:- (car pair) :fixnum)
        (:- (cdr pair) :list)
        (async-spill-job-gpu-handles job)))))

(def (%record-cancelled-verdict! (ahub : async-spill-radix-hub) (verdict : async-spill-commit-verdict))
  => :void
  (let ((rsn (async-spill-commit-verdict-reason verdict)))
    (cond
      ((eq? rsn 'cancel-dred-defeated)
       (atomic-fxbox-fetch-add! (async-spill-radix-hub-cancelled-dred-box ahub) 1 (memory-order acquire-release)))
      ((eq? rsn 'cancel-stale-epoch)
       (atomic-fxbox-fetch-add! (async-spill-radix-hub-cancelled-epoch-box ahub) 1 (memory-order acquire-release)))
      (else
       (atomic-fxbox-fetch-add! (async-spill-radix-hub-cancelled-other-box ahub) 1 (memory-order acquire-release)))))
  (void))

(def (%run-one-async-spill-job! (ahub : async-spill-radix-hub) (job : async-spill-job)) => :void
  (let* ((t0      (%now-ms))
         (kport   (async-spill-job-kport job))
         (skey    (async-spill-job-slab-key job))
         (pay     (async-spill-job-payload job))
         (sz      (async-spill-job-host-bytes job))
         (pre-v   (%check-job-live-fence ahub job)))
    (if (not (async-spill-commit-verdict-commit-allowed? pre-v))
      (%record-cancelled-verdict! ahub pre-v)
      (let ((dig (and kport ((.@ kport put-slab!) skey pay))))
        (if (not (string? dig))
          (atomic-fxbox-fetch-add! (async-spill-radix-hub-cancelled-other-box ahub) 1 (memory-order acquire-release))
          (let ((post-v (%check-job-live-fence ahub job)))
            (if (async-spill-commit-verdict-commit-allowed? post-v)
              (atomic-fxbox-fetch-add! (async-spill-radix-hub-committed-count-box ahub) 1 (memory-order acquire-release))
              (begin
                (when kport ((.@ kport evict-slab!) skey))
                (%record-cancelled-verdict! ahub post-v)))))))
    (let ((us (inexact->exact (round (fl* 1000.0 (flmax 0.0 (fl- (%now-ms) t0)))))))
      (atomic-fxbox-fetch-add! (async-spill-radix-hub-bg-spill-us-box ahub) us (memory-order acquire-release))
      (atomic-fxbox-fetch-add! (async-spill-radix-hub-inflight-host-bytes-box ahub) (fx- 0 sz) (memory-order acquire-release))
      (atomic-fxbox-fetch-add! (async-spill-radix-hub-inflight-count-box ahub) -1 (memory-order acquire-release))))
  (void))

(def (%wake-async-spill-worker! (ahub : async-spill-radix-hub)) => :void
  (let ((st-box (async-spill-radix-hub-worker-state-box ahub))
        (th-box (async-spill-radix-hub-worker-thread-box ahub))
        (pq-box (async-spill-radix-hub-pending-jobs-box ahub)))
    (when (eq? (atomic-box-compare-and-swap! st-box 'idle 'running (memory-order acquire-release)) 'idle)
      (let ((prev (atomic-box-swap! th-box #f (memory-order acquire-release))))
        (when prev (%join-worker-quiet! prev)))
      (let ((th (host-thread-spawn/name
                  'ics-async-kontslb-gpu-zero-spill
                  (lambda ()
                    (with-catch
                      (lambda (_exn)
                        (atomic-fxbox-fetch-add! +async-spill-worker-faults+ 1 (memory-order acquire-release))
                        (atomic-box-swap! st-box 'idle (memory-order acquire-release))
                        (void))
                      (lambda ()
                        (let drain-loop ()
                          (let ((batch (reverse (atomic-box-swap! pq-box '() (memory-order acquire-release)))))
                            (if (pair? batch)
                              (begin
                                (for-each (lambda (jb) (%run-one-async-spill-job! ahub jb)) batch)
                                (drain-loop))
                              (begin
                                (atomic-box-swap! st-box 'idle (memory-order acquire-release))
                                (when (and (pair? (atomic-box-ref pq-box (memory-order acquire)))
                                           (eq? (atomic-box-compare-and-swap! st-box 'idle 'running (memory-order acquire-release)) 'idle))
                                  (drain-loop))))))))))))
        (atomic-box-swap! th-box th (memory-order acquire-release)))))
  (void))
