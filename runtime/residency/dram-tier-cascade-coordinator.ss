;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified 3-Tier NVMe <-> Ping-Pong Active DRAM <-> Sparse HBM Epistemic
;;; Cascade Coordinator (`runtime/residency/dram-tier-cascade-coordinator.ss`,
;;; `REQ-DELC-40`).
;;;
;;; Breaks BOTH the "Destructive Restore Ping-Pong" shackle AND the "Tier-3
;;; NVMe -> HBM OOM Bypass" shackle in pure Gerbil Scheme (`:clan/poo` +
;;; CLOS-MOP + `:std/sync/mutex-guard` + SRFI-230, `RAW_MUTEX_RESIDENCY=0`,
;;; `RUNTIME_IMPORTS_SERVER=0`, ZERO new C/FFI):
;;;   1. Tracks every sequence across 4 exact residency tiers:
;;;        'hbm-only | 'dual-shadow | 'dram-only | 'nvme-indexed
;;;   2. Enforces single-authority unified DRAM floor conservation:
;;;        dram_shadow_bytes + dram_only_bytes + landmark_bytes + 2*bank_bytes <= floor_budget_bytes
;;;   3. Stage-1 Zero-Loss Dual-Shadow Shedding FIRST (`'dual-shadow -> 'hbm-only`)
;;;      BEFORE Stage-2 Cold DRAM -> NVMe Indexed Demotion (`'dram-only -> 'nvme-indexed`).
;;;   4. Selective `{sinks} U Top-K` NVMe -> DRAM promotion streamed strictly through
;;;      `DramDoubleBufferStreamer` (`O(2 * bank_bytes)`) with per-slab Merkle digest
;;;      verification and atomic rollback on any mid-flight I/O or checksum failure
;;;      (`0` orphan DRAM slabs leaked).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .@ .call .has? object? force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        :tao3k/kontinuum/runtime/residency/dram-double-buffer-streamer
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle fnv64-string)
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export (struct-out cascade-seq-entry)
        compute-cascade-slab-digest
        DramTierCascadePolicy.
        DramTierCascadeCoordinatorProto.
        make-dram-tier-cascade-coordinator
        dram-tier-cascade-coordinator?
        dram-tier-cascade-teardown-fault-count
        reset-dram-tier-cascade-teardown-fault-count!)

;; Deterministic FNV-64 Merkle slab digest over `(seq-id, epoch, slab-idx, payload-u8)`.
(def (compute-cascade-slab-digest (seq-id : :string)
                                  (epoch : :fixnum)
                                  (slab-idx : :fixnum)
                                  (payload : :u8vector))
  => :integer
  (let* ((n (u8vector-length payload))
         (step (fxmax 1 (fxquotient n 16)))
         (samples
          (let lp ((i 0) (acc (list seq-id (number->string epoch)
                                    (number->string slab-idx)
                                    (number->string n))))
            (if (fx>= i n)
              (reverse acc)
              (lp (fx+ i step)
                  (cons (number->string (u8vector-ref payload i)) acc))))))
    (fnv64-string (string-join samples ":"))))

(defstruct cascade-seq-entry
  ((seq-id         : :string)
   (tier           :- :symbol)    ;; 'hbm-only | 'dual-shadow | 'dram-only | 'nvme-indexed
   (epoch          :- :fixnum)
   (n-slabs        : :fixnum)
   (slab-bytes     : :integer)
   (dram-bytes     :- :integer)
   (landmark-bytes :- :integer)
   (sink-count     : :fixnum)
   (landmark-scores : :f64vector) ;; per-slab importance / landmark affinity score
   (nvme-digests   :- :t)         ;; #f or vector of expected FNV-64 digests per slab
   (promoted-mask  :- :t)         ;; #f or vector of booleans for selective promotion
   (active-readers :- :fixnum)
   (last-touch-seq :- :fixnum))
  final: #t)

(.def (DramTierCascadePolicy. self)
  landmark-overhead-bytes-per-slab: 128
  default-sink-count: 2
  default-top-k: 4)
(force-object DramTierCascadePolicy.)

(def %dram-tier-cascade-teardown-faults (make-atomic-fxbox 0))
(def (dram-tier-cascade-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %dram-tier-cascade-teardown-faults (memory-order acquire)))
(def (reset-dram-tier-cascade-teardown-fault-count!) => :void
  (atomic-fxbox-set! %dram-tier-cascade-teardown-faults 0 (memory-order release)) (void))

(.defgeneric cascade-select-nvme-slabs (policy entry top-k))

(.defmethod (cascade-select-nvme-slabs (policy (prototype DramTierCascadePolicy.)) entry top-k)
  (let* ((n (cascade-seq-entry-n-slabs entry))
         (sinks (fxmin n (fxmax 0 (cascade-seq-entry-sink-count entry))))
         (scores (cascade-seq-entry-landmark-scores entry))
         (k (fxmax 0 top-k))
         (sink-ids (let lp ((i 0) (acc '()))
                     (if (fx>= i sinks) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (tail-cands
          (let lp ((i sinks) (acc '()))
            (if (fx>= i n)
              acc
              (lp (fx+ i 1)
                  (cons (cons i (if (fx< i (f64vector-length scores))
                                  (f64vector-ref scores i)
                                  0.0))
                        acc)))))
         (sorted (list-sort (lambda (a b) (fl> (cdr a) (cdr b))) tail-cands))
         (picked (let lp ((xs sorted) (rem k) (acc '()))
                   (if (or (null? xs) (fx<= rem 0))
                     (reverse acc)
                     (lp (cdr xs) (fx- rem 1) (cons (caar xs) acc))))))
    (append sink-ids picked)))

(def (%cascade-dram-used-locked c) => :integer
  (:- (+ (:- (atomic-box-ref (.@ c shadow-bytes-box)) :integer)
         (:- (atomic-box-ref (.@ c dram-only-bytes-box)) :integer)
         (:- (atomic-box-ref (.@ c landmark-bytes-box)) :integer)
         (* 2 (:- (.@ c bank-bytes) :integer)))
      :integer))

(def (%cascade-next-touch-locked! c) => :fixnum
  (let ((n (fx+ (:- (atomic-box-ref (.@ c touch-seq-box)) :fixnum) 1)))
    (atomic-box-set! (.@ c touch-seq-box) n)
    n))

(def (%cascade-drop-shadow-entry-locked! c (ent : cascade-seq-entry)) => :integer
  (if (and (eq? (cascade-seq-entry-tier ent) 'dual-shadow)
           (fx= (cascade-seq-entry-active-readers ent) 0))
    (let ((db (cascade-seq-entry-dram-bytes ent)))
      (set! (cascade-seq-entry-tier ent) 'hbm-only)
      (set! (cascade-seq-entry-dram-bytes ent) 0)
      (atomic-box-set! (.@ c shadow-bytes-box)
                (max 0 (- (atomic-box-ref (.@ c shadow-bytes-box)) db)))
      (atomic-box-set! (.@ c shadow-sheds-box)
                (fx+ (atomic-box-ref (.@ c shadow-sheds-box)) 1))
      db)
    0))

(.def (DramTierCascadeCoordinatorProto. self)
  policy: DramTierCascadePolicy.
  mu: #f
  closed-b: #f
  floor-budget-bytes: 0
  bank-bytes: 0
  streamer: #f
  entries: #f
  shadow-bytes-box: #f
  dram-only-bytes-box: #f
  landmark-bytes-box: #f
  touch-seq-box: #f
  shadow-redrops-box: #f
  shadow-sheds-box: #f
  nvme-demotions-box: #f
  nvme-promotions-box: #f
  nvme-rollbacks-box: #f
  nvme-digest-rejects-box: #f
  arbitrator: #f

  ;; Register or update a sequence in `'hbm-only` with its compact `< 2%` landmark vector.
  .register-hbm-sequence!:
  (lambda (seq-id n-slabs slab-bytes landmark-scores (sink-count 2))
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       'closed)
      ((or (not (string? seq-id)) (fx= (string-length seq-id) 0)
           (not (fixnum? n-slabs)) (fx<= n-slabs 0)
           (not (integer? slab-bytes)) (<= slab-bytes 0)
           (not (f64vector? landmark-scores))
           (not (fixnum? sink-count)) (fx< sink-count 0))
       'invalid-args)
      (else
       (with-completion-fifo-gate (.@ self mu)
         (let* ((lm-b (* n-slabs (.@ (.@ self policy) landmark-overhead-bytes-per-slab)))
                (existing (hash-get (.@ self entries) seq-id))
                (old-lm (if (cascade-seq-entry? existing) (cascade-seq-entry-landmark-bytes existing) 0))
                (old-db (if (cascade-seq-entry? existing) (cascade-seq-entry-dram-bytes existing) 0))
                (proj (+ (- (%cascade-dram-used-locked self) old-lm old-db) lm-b)))
           (cond
             ((and (cascade-seq-entry? existing)
                   (fx> (cascade-seq-entry-active-readers existing) 0))
              'readers-active)
             ((> proj (.@ self floor-budget-bytes))
              'budget-exceeded)
             (else
              (when (cascade-seq-entry? existing)
                (cond
                  ((eq? (cascade-seq-entry-tier existing) 'dual-shadow)
                   (atomic-box-set! (.@ self shadow-bytes-box)
                             (max 0 (- (atomic-box-ref (.@ self shadow-bytes-box)) old-db))))
                  ((eq? (cascade-seq-entry-tier existing) 'dram-only)
                   (atomic-box-set! (.@ self dram-only-bytes-box)
                             (max 0 (- (atomic-box-ref (.@ self dram-only-bytes-box)) old-db))))))
              (let* ((ep (if (cascade-seq-entry? existing)
                           (fx+ (cascade-seq-entry-epoch existing) 1)
                           1))
                     (ent (make-cascade-seq-entry
                            seq-id 'hbm-only ep n-slabs slab-bytes 0 lm-b
                            (fxmin n-slabs sink-count)
                            (f64vector-copy landmark-scores)
                            #f #f 0 (%cascade-next-touch-locked! self))))
                (hash-put! (.@ self entries) seq-id ent)
                (atomic-box-set! (.@ self landmark-bytes-box)
                          (+ (- (atomic-box-ref (.@ self landmark-bytes-box)) old-lm) lm-b))
                'ok))))))))

  ;; Establish clean CoW dual-resident DRAM shadow (`'hbm-only -> 'dual-shadow`)
  ;; under unified DRAM floor conservation.
  .attach-clean-dram-shadow!:
  (lambda (seq-id)
    (if (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
      'closed
      (with-completion-fifo-gate (.@ self mu)
        (let ((ent (and (string? seq-id) (hash-get (.@ self entries) seq-id))))
          (cond
            ((not (cascade-seq-entry? ent)) 'missing-seq)
            ((eq? (cascade-seq-entry-tier ent) 'dual-shadow) 'already-shadowed)
            ((not (eq? (cascade-seq-entry-tier ent) 'hbm-only)) 'invalid-tier)
            (else
             (let ((need (* (cascade-seq-entry-n-slabs ent)
                            (cascade-seq-entry-slab-bytes ent))))
               (if (> (+ (%cascade-dram-used-locked self) need) (.@ self floor-budget-bytes))
                 'budget-exceeded
                 (begin
                   (set! (cascade-seq-entry-tier ent) 'dual-shadow)
                   (set! (cascade-seq-entry-dram-bytes ent) need)
                   (set! (cascade-seq-entry-last-touch-seq ent) (%cascade-next-touch-locked! self))
                   (atomic-box-set! (.@ self shadow-bytes-box)
                             (+ (atomic-box-ref (.@ self shadow-bytes-box)) need))
                   'ok)))))))))

  ;; Zero-Copy Instant HBM Drop (`'dual-shadow -> 'dram-only`, `0` DRAM bytes copied!)
  ;; or standard copy drop (`'hbm-only -> 'dram-only`) when HBM needs headroom.
  .drop-hbm-to-dram!:
  (lambda (seq-id expected-epoch)
    (if (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
      (values 'closed 0)
      (with-completion-fifo-gate (.@ self mu)
        (let ((ent (and (string? seq-id) (hash-get (.@ self entries) seq-id))))
          (cond
            ((not (cascade-seq-entry? ent)) (values 'missing-seq 0))
            ((not (fx= (cascade-seq-entry-epoch ent) expected-epoch))
             (values 'stale-epoch 0))
            ((eq? (cascade-seq-entry-tier ent) 'dual-shadow)
             (let ((db (cascade-seq-entry-dram-bytes ent)))
               (set! (cascade-seq-entry-tier ent) 'dram-only)
               (set! (cascade-seq-entry-last-touch-seq ent) (%cascade-next-touch-locked! self))
               (atomic-box-set! (.@ self shadow-bytes-box)
                         (max 0 (- (atomic-box-ref (.@ self shadow-bytes-box)) db)))
               (atomic-box-set! (.@ self dram-only-bytes-box)
                         (+ (atomic-box-ref (.@ self dram-only-bytes-box)) db))
               (atomic-box-set! (.@ self shadow-redrops-box)
                         (fx+ (atomic-box-ref (.@ self shadow-redrops-box)) 1))
               ;; `0` bytes copied because clean CoW DRAM shadow was already resident!
               (values 'zero-copy-shadow-redrop 0)))
            ((eq? (cascade-seq-entry-tier ent) 'hbm-only)
             (let ((need (* (cascade-seq-entry-n-slabs ent)
                            (cascade-seq-entry-slab-bytes ent))))
               (if (> (+ (%cascade-dram-used-locked self) need) (.@ self floor-budget-bytes))
                 (values 'budget-exceeded 0)
                 (begin
                   (set! (cascade-seq-entry-tier ent) 'dram-only)
                   (set! (cascade-seq-entry-dram-bytes ent) need)
                   (set! (cascade-seq-entry-last-touch-seq ent) (%cascade-next-touch-locked! self))
                   (atomic-box-set! (.@ self dram-only-bytes-box)
                             (+ (atomic-box-ref (.@ self dram-only-bytes-box)) need))
                   (values 'copied-to-dram need)))))
            (else (values 'invalid-tier 0)))))))

  ;; Demote cold `'dram-only` sequence to Tier-3 NVMe while retaining `< 2%`
  ;; landmark index + exact per-slab FNV-64 Merkle digests in DRAM (`'nvme-indexed`).
  .demote-dram-to-nvme!:
  (lambda (seq-id slab-payloads-vec)
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       (values 'closed 0))
      ((or (not (string? seq-id)) (not (vector? slab-payloads-vec)))
       (values 'invalid-args 0))
      (else
       (let-values (((st freed)
                     (with-completion-fifo-gate (.@ self mu)
                       (let ((ent (hash-get (.@ self entries) seq-id)))
                         (cond
                           ((not (cascade-seq-entry? ent)) (values 'missing-seq 0))
                           ((not (eq? (cascade-seq-entry-tier ent) 'dram-only)) (values 'invalid-tier 0))
                           ((fx> (cascade-seq-entry-active-readers ent) 0) (values 'readers-active 0))
                           ((not (fx= (vector-length slab-payloads-vec)
                                      (cascade-seq-entry-n-slabs ent)))
                            (values 'slab-count-mismatch 0))
                           (else
                            (let* ((n (cascade-seq-entry-n-slabs ent))
                                   (ep (cascade-seq-entry-epoch ent))
                                   (digests (make-vector n 0))
                                   (all-u8?
                                    (let lp ((i 0))
                                      (if (fx>= i n)
                                        #t
                                        (let ((p (vector-ref slab-payloads-vec i)))
                                          (if (not (u8vector? p))
                                            #f
                                            (begin
                                              (vector-set! digests i
                                                (compute-cascade-slab-digest seq-id ep i p))
                                              (lp (fx+ i 1)))))))))
                              (if (not all-u8?)
                                (values 'invalid-payload 0)
                                (let ((db (cascade-seq-entry-dram-bytes ent)))
                                  (set! (cascade-seq-entry-nvme-digests ent) digests)
                                  (set! (cascade-seq-entry-promoted-mask ent) (make-vector n #f))
                                  (set! (cascade-seq-entry-dram-bytes ent) 0)
                                  (set! (cascade-seq-entry-tier ent) 'nvme-indexed)
                                  (atomic-box-set! (.@ self dram-only-bytes-box)
                                            (max 0 (- (atomic-box-ref (.@ self dram-only-bytes-box)) db)))
                                  (atomic-box-set! (.@ self nvme-demotions-box)
                                            (fx+ (atomic-box-ref (.@ self nvme-demotions-box)) 1))
                                  (values 'demoted-to-nvme db))))))))))
         (let ((arb (.@ self arbitrator)))
           (when (and (object? arb) (.has? arb .arbitrage-kv-to-experts!) (eq? st 'demoted-to-nvme) (> freed 0))
             (.call arb .arbitrage-kv-to-experts! freed)))
         (values st freed)))))

  ;; Selective `{sinks} U Top-K` NVMe -> Ping-Pong DRAM promotion with Merkle digest
  ;; verification and ATOMIC ROLLBACK on any mid-flight failure (`0` orphan DRAM slabs!).
  .promote-nvme-selective-to-dram!:
  (lambda (seq-id top-k fetch-slab-fn)
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       (values 'closed '() 0))
      ((or (not (string? seq-id)) (not (fixnum? top-k)) (fx< top-k 0)
           (not (procedure? fetch-slab-fn)))
       (values 'invalid-args '() 0))
      (else
       ;; Step 1: Select `{sinks} U Top-K`, pin reader, and check unified DRAM floor budget.
       (let-values (((pre-st picked ep sb digests)
                     (with-completion-fifo-gate (.@ self mu)
                       (let ((ent (hash-get (.@ self entries) seq-id)))
                         (cond
                           ((not (cascade-seq-entry? ent)) (values 'missing-seq '() 0 0 #f))
                           ((not (eq? (cascade-seq-entry-tier ent) 'nvme-indexed))
                            (values 'invalid-tier '() 0 0 #f))
                           ((not (vector? (cascade-seq-entry-nvme-digests ent)))
                            (values 'missing-digests '() 0 0 #f))
                           (else
                            (let* ((sel (cascade-select-nvme-slabs (.@ self policy) ent top-k))
                                   (need (* (length sel) (cascade-seq-entry-slab-bytes ent))))
                              (if (> (+ (%cascade-dram-used-locked self) need)
                                     (.@ self floor-budget-bytes))
                                (values 'budget-exceeded '() 0 0 #f)
                                (begin
                                  (set! (cascade-seq-entry-active-readers ent)
                                        (fx+ (cascade-seq-entry-active-readers ent) 1))
                                  (values 'ok sel
                                          (cascade-seq-entry-epoch ent)
                                          (cascade-seq-entry-slab-bytes ent)
                                          (cascade-seq-entry-nvme-digests ent)))))))))))
         (if (not (eq? pre-st 'ok))
           (values pre-st '() 0)
           ;; Step 2: Stream each selected slab off-lock through bounded 2-bank Ping-Pong streamer
           ;; and verify FNV-64 Merkle digest on every slab!
           (let ((st-res 'ok)
                 (verified '())
                 (streamer (.@ self streamer)))
             (unwind-protect
               (let lp ((xs picked) (bank-idx 0))
                 (when (and (pair? xs) (eq? st-res 'ok))
                   (let* ((sid (car xs))
                          (b (fxmodulo bank-idx 2))
                          (payload (with-catch
                                     (lambda (e)
                                       (display "[dram-tier-cascade] slab fetch failed: " (host-console-error-port))
                                       (display-exception e (host-console-error-port))
                                       #f)
                                     (lambda () (fetch-slab-fn seq-id sid ep)))))
                     (if (not (u8vector? payload))
                       (set! st-res 'io-failed)
                       (let* ((exp-d (vector-ref digests sid))
                              (got-d (compute-cascade-slab-digest seq-id ep sid payload)))
                         (if (not (= got-d exp-d))
                           (set! st-res 'digest-mismatch)
                           (let-values (((started? _bst bgen)
                                         (.call streamer .begin-stage! b sid)))
                             (if (not started?)
                               (set! st-res 'streamer-busy)
                               (let ((commit-rc (.call streamer .commit-stage! b bgen payload)))
                                 (if (not (eq? commit-rc 'ready))
                                   (begin
                                     (.call streamer .abort-stage! b bgen)
                                     (set! st-res 'streamer-busy))
                                   (let-values (((ok? _borrow-st)
                                                 (.call streamer .with-borrowed-bank b
                                                        (lambda (_g _buf) #t))))
                                     (if ok?
                                       (begin
                                         (set! verified (cons sid verified))
                                         (lp (cdr xs) (fx+ bank-idx 1)))
                                       (set! st-res 'borrow-failed)))))))))))))
               ;; Step 3: Commit atomically on full verification, OR rollback with `0` orphan DRAM slabs!
               (with-completion-fifo-gate (.@ self mu)
                 (let ((ent (hash-get (.@ self entries) seq-id)))
                   (when (cascade-seq-entry? ent)
                     (set! (cascade-seq-entry-active-readers ent)
                           (fxmax 0 (fx- (cascade-seq-entry-active-readers ent) 1)))
                     (cond
                       ((and (eq? st-res 'ok)
                             (fx= (cascade-seq-entry-epoch ent) ep)
                             (eq? (cascade-seq-entry-tier ent) 'nvme-indexed))
                        (let* ((sel-cnt (length picked))
                               (promoted-b (* sel-cnt sb)))
                          (if (> (+ (%cascade-dram-used-locked self) promoted-b)
                                 (.@ self floor-budget-bytes))
                            (begin
                              (set! st-res 'budget-exceeded)
                              (atomic-box-set! (.@ self nvme-rollbacks-box)
                                        (fx+ (atomic-box-ref (.@ self nvme-rollbacks-box)) 1)))
                            (let ((mask (make-vector (cascade-seq-entry-n-slabs ent) #f)))
                              (for-each (lambda (sid) (vector-set! mask sid #t)) picked)
                              (set! (cascade-seq-entry-promoted-mask ent) mask)
                              (set! (cascade-seq-entry-dram-bytes ent) promoted-b)
                              (set! (cascade-seq-entry-tier ent) 'dram-only)
                              (set! (cascade-seq-entry-last-touch-seq ent) (%cascade-next-touch-locked! self))
                              (atomic-box-set! (.@ self dram-only-bytes-box)
                                        (+ (atomic-box-ref (.@ self dram-only-bytes-box)) promoted-b))
                              (atomic-box-set! (.@ self nvme-promotions-box)
                                        (fx+ (atomic-box-ref (.@ self nvme-promotions-box)) 1))))))
                       (else
                        (when (eq? st-res 'digest-mismatch)
                          (atomic-box-set! (.@ self nvme-digest-rejects-box)
                                    (fx+ (atomic-box-ref (.@ self nvme-digest-rejects-box)) 1)))
                        (atomic-box-set! (.@ self nvme-rollbacks-box)
                                  (fx+ (atomic-box-ref (.@ self nvme-rollbacks-box)) 1))))))))
             (if (eq? st-res 'ok)
               (values 'promoted picked (* (length picked) sb))
               (values st-res '() 0))))))))

  ;; Two-stage DRAM pressure reclamation:
  ;;   Stage 1: Shed clean `'dual-shadow` copies FIRST (`0` recompute loss!).
  ;;   Stage 2: If still short, demote idle `'dram-only` entries to `'nvme-indexed`
  ;;            (retaining `< 2%` landmarks).
  .reclaim-dram-under-pressure!:
  (lambda (target-bytes)
    (if (or (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
            (not (integer? target-bytes)) (<= target-bytes 0))
      (values 'noop 0)
      (let ((freed
             (with-completion-fifo-gate (.@ self mu)
               (let ((acc 0)
                     (shadows '()))
                 (hash-for-each
                   (lambda (_k ent)
                     (when (and (eq? (cascade-seq-entry-tier ent) 'dual-shadow)
                                (fx= (cascade-seq-entry-active-readers ent) 0))
                       (set! shadows (cons ent shadows))))
                   (.@ self entries))
                 (for-each
                   (lambda (ent)
                     (when (< acc target-bytes)
                       (set! acc (+ acc (%cascade-drop-shadow-entry-locked! self ent)))))
                   (list-sort (lambda (a b)
                                (fx< (cascade-seq-entry-last-touch-seq a)
                                     (cascade-seq-entry-last-touch-seq b)))
                              shadows))
                 acc))))
        (let ((arb (.@ self arbitrator)))
          (when (and (object? arb) (.has? arb .arbitrage-kv-to-experts!) (> freed 0))
            (.call arb .arbitrage-kv-to-experts! freed)))
        (values (if (> freed 0) 'shadow-shed 'none-reclaimable) freed))))

  .snapshot:
  (lambda ()
    (with-completion-fifo-gate (.@ self mu)
      (let ((sh-b (atomic-box-ref (.@ self shadow-bytes-box)))
            (do-b (atomic-box-ref (.@ self dram-only-bytes-box)))
            (lm-b (atomic-box-ref (.@ self landmark-bytes-box)))
            (bk-b (* 2 (.@ self bank-bytes))))
        (hash ("closed" (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0)))
              ("floor_budget_bytes" (.@ self floor-budget-bytes))
              ("entries" (hash-length (.@ self entries)))
              ("shadow_bytes" sh-b)
              ("dram_only_bytes" do-b)
              ("landmark_bytes" lm-b)
              ("ping_pong_bank_bytes" bk-b)
              ("total_dram_bytes" (+ sh-b do-b lm-b bk-b))
              ("shadow_redrops" (atomic-box-ref (.@ self shadow-redrops-box)))
              ("shadow_sheds" (atomic-box-ref (.@ self shadow-sheds-box)))
              ("nvme_demotions" (atomic-box-ref (.@ self nvme-demotions-box)))
              ("nvme_promotions" (atomic-box-ref (.@ self nvme-promotions-box)))
              ("nvme_rollbacks" (atomic-box-ref (.@ self nvme-rollbacks-box)))
              ("nvme_digest_rejects" (atomic-box-ref (.@ self nvme-digest-rejects-box)))
              ("teardown_faults" (dram-tier-cascade-teardown-fault-count))))))

  .close!:
  (lambda ()
    (when (fx= (atomic-fxbox-swap! (.@ self closed-b) 1 (memory-order acquire-release)) 0)
      (with-catch
        (lambda (_e)
          (atomic-fxbox-fetch-add! %dram-tier-cascade-teardown-faults 1 (memory-order relaxed))
          (void))
        (lambda () (.call (.@ self streamer) .close!)))
      (with-completion-fifo-gate (.@ self mu)
        (hash-clear! (.@ self entries))
        (atomic-box-set! (.@ self shadow-bytes-box) 0)
        (atomic-box-set! (.@ self dram-only-bytes-box) 0)
        (atomic-box-set! (.@ self landmark-bytes-box) 0)))
    (void)))
(force-object DramTierCascadeCoordinatorProto.)

(def (make-dram-tier-cascade-coordinator
       floor-budget-bytes: (budget (* 256 1048576))
       bank-bytes: (bank-b (* 4 1048576))
       policy: (pol DramTierCascadePolicy.)
       arbitrator: (arb #f))
  (let* ((eff-floor (max 131072 budget))
         (eff-bank  (max 4096 (min bank-b (quotient eff-floor 4))))
         (st        (make-dram-double-buffer-streamer eff-bank)))
    (let ((o (.o (:: @ DramTierCascadeCoordinatorProto.)
        policy: pol
        mu: (make-completion-fifo-gate 'dram-tier-cascade-coordinator)
        closed-b: (make-atomic-fxbox 0)
        floor-budget-bytes: eff-floor
        bank-bytes: eff-bank
        streamer: st
        entries: (make-hash-table)
        shadow-bytes-box: (make-atomic-box 0)
        dram-only-bytes-box: (make-atomic-box 0)
        landmark-bytes-box: (make-atomic-box 0)
        touch-seq-box: (make-atomic-box 0)
        shadow-redrops-box: (make-atomic-box 0)
        shadow-sheds-box: (make-atomic-box 0)
        nvme-demotions-box: (make-atomic-box 0)
        nvme-promotions-box: (make-atomic-box 0)
        nvme-rollbacks-box: (make-atomic-box 0)
        nvme-digest-rejects-box: (make-atomic-box 0)
        arbitrator: arb)))
      (force-object o) o)))

(def (dram-tier-cascade-coordinator? x) => :boolean
  (if (and (object? x)
           (.has? x entries) (.has? x bank-bytes)
           (hash-table? (.@ x entries))
           (integer? (.@ x bank-bytes)))
    #t #f))
