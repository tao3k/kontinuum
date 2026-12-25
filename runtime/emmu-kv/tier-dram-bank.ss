;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank`
;;; File: `runtime/emmu-kv/tier-dram-bank.ss`
;;;
;;; Authoritative Tier-2 Host-DRAM slab bank, COW HBM mirror deduplication,
;;; reconvergent restore, Sink-Tail transfer governance, and sliced ownership
;;; exclusion (`EmmuKvTierDramBankEngine.`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-dram-restore-admit?))

(export (struct-out dram-bank-state)
        (struct-out dram-offload-seq)
        dram-offload-seq-committed?
        dram-offload-seq-destroyed?
        emmu-arena-dram-live-blocks
        emmu-arena-dram-offloaded-blocks
        emmu-arena-dram-restored-blocks
        emmu-arena-dram-set-pool-config!
        emmu-arena-dram-trim-pool!
        emmu-arena-dram-pool-alloc-blocks
        emmu-arena-dram-pool-free-blocks
        emmu-arena-dram-pool-hits
        emmu-arena-dram-pool-misses
        emmu-arena-dram-set-cow-dedup!
        emmu-arena-dram-dedup-offload-hits
        emmu-arena-dram-reconverge-restore-hits
        emmu-arena-dram-mirror-entries
        emmu-seq-offload-to-dram
        emmu-seq-offload-begin
        emmu-seq-offload-copy-slice!
        emmu-seq-offload-commit!
        emmu-seq-reserve-for-restore
        emmu-seq-copy-dram-slice!
        emmu-seq-restore-from-dram
        emmu-offload-seq-destroy!
        emmu-offload-seq-block-count
        emmu-offload-seq-restore-new-hbm-blocks
        emmu-offload-seq-matches-hbm-seq?
        emmu-dram-slice-state-active?
        emmu-dram-slice-ownership-exclusive?
        emmu-dram-slice-can-begin-offload?
        emmu-dram-slice-can-begin-restore?
        emmu-dram-slice-cursor-advance
        EmmuKvTierDramBankEngine.)

;; Unwind-safe mutex guard macro for Tier-2 DRAM bank critical sections.
(defsyntax (with-dram-bank-lock stx)
  (syntax-case stx ()
    ((_ mu body ...)
     #'(with-completion-fifo-gate mu body ...))))

;; Authoritative sliced offload/restore ownership exclusion and bounded cursor progress.
(def (emmu-dram-slice-state-active? (st : :fixnum)) => :boolean
  (or (fx= st 1) (fx= st 4)))

(def (emmu-dram-slice-ownership-exclusive? (off-st : :fixnum) (pf-st : :fixnum)) => :boolean
  (not (and (emmu-dram-slice-state-active? off-st)
            (emmu-dram-slice-state-active? pf-st))))

(def (emmu-dram-slice-can-begin-offload? (closed? : :boolean) (off-st : :fixnum) (pf-st : :fixnum)) => :boolean
  (cond
    ((or closed? (delc-kv-transfer-closed?)) #f)
    ((emmu-dram-slice-state-active? pf-st) (delc-record-slice-overlap-block!) #f)
    (else (fx= off-st 0))))

(def (emmu-dram-slice-can-begin-restore? (closed? : :boolean) (off-st : :fixnum) (pf-st : :fixnum)) => :boolean
  (cond
    ((or closed? (delc-kv-transfer-closed?)) #f)
    ((emmu-dram-slice-state-active? off-st) (delc-record-slice-overlap-block!) #f)
    (else (fx= pf-st 0))))

(def (emmu-dram-slice-cursor-advance (cursor : :fixnum) (count : :fixnum) (total : :fixnum)) => :fixnum
  (let ((t (fxmax 0 total))
        (c (fxmax 0 cursor))
        (d (fxmax 0 count)))
    (fxmin t (fx+ (fxmin c t) d))))

(defstruct dram-slot
  ((data-u8    : :u8vector)
   (refcount   : :fixnum)
   (hbm-bid    : :fixnum)
   (hbm-gen    : :t)
   (mirror-key : :t))
  final: #t)

(defstruct dram-bank-state
  ((mu                    : :t)
   (bpb                   : :fixnum)
   (live-blocks           : :fixnum)
   (offloaded-blocks      : :fixnum)
   (restored-blocks       : :fixnum)
   (max-free-blocks       : :fixnum)
   (alloc-blocks          : :fixnum)
   (free-count            : :fixnum)
   (free-list             : :t)       ;; list of reusable u8vector slabs
   (pool-hits             : :fixnum)
   (pool-misses           : :fixnum)
   (cow-dedup?            : :boolean)
   (dedup-offload-hits    : :fixnum)
   (reconverge-hits       : :fixnum)
   (hbm-mirror-map        : :t))      ;; hash-table: (cons bid gen) -> live dram-slot
  final: #t)

(defstruct dram-offload-seq
  ((arena              : emmu-slab-arena)
   (bank               : dram-bank-state)
   (max-blocks         : :fixnum)
   (num-blocks         : :fixnum)
   (slots              : :t)          ;; vector of (#f | dram-slot)
   (ssm-u8             : :t)          ;; #f or u8vector SSM snapshot
   (src-seq            : :t)          ;; #f or source emmu-seq for sliced offload
   (copied-blocks      : :fixnum)
   (restore-new-hbm    : :fixnum)
   (destroyed-b        : :t)          ;; atomic-fxbox: 0 live, 1 destroyed
   (committed-b        : :t))         ;; atomic-fxbox: 0 open, 1 committed
  final: #t)

(def (dram-offload-seq-destroyed? (off : dram-offload-seq)) => :boolean
  (not (fx= (atomic-fxbox-ref (dram-offload-seq-destroyed-b off) (memory-order acquire)) 0)))

(def (dram-offload-seq-committed? (off : dram-offload-seq)) => :boolean
  (not (fx= (atomic-fxbox-ref (dram-offload-seq-committed-b off) (memory-order acquire)) 0)))

;; Double-checked lazy initialization serialized under `emmu-slab-arena-mu` so
;; concurrent Actors always converge onto a single `dram-bank-state` per arena.
;; Never acquires `dram-bank-state-mu`, keeping `arena.mu` and `ds.mu` disjoint.
(def (%ensure-dram-state! (a : emmu-slab-arena))
  (let ((ds (emmu-slab-arena-dram-state a)))
    (if (dram-bank-state? ds)
      ds
      (with-dram-bank-lock (emmu-slab-arena-mu a)
        (let ((cur (emmu-slab-arena-dram-state a)))
          (if (dram-bank-state? cur)
            cur
            (let ((nds (make-dram-bank-state
                        (make-completion-fifo-gate 'emmu-kv-tier-dram-bank)
                        (emmu-slab-arena-bytes-per-block a)
                        0 0 0 256 0 0 '() 0 0 #t 0 0 (make-hash-table))))
              (set! (emmu-slab-arena-dram-state a) nds)
              nds)))))))

(def (%acquire-dram-u8-locked! (ds : dram-bank-state))
  (let ((fl (dram-bank-state-free-list ds)))
    (if (pair? fl)
      (begin
        (set! (dram-bank-state-free-list ds) (cdr fl))
        (set! (dram-bank-state-free-count ds) (fx- (dram-bank-state-free-count ds) 1))
        (set! (dram-bank-state-pool-hits ds) (fx+ (dram-bank-state-pool-hits ds) 1))
        (car fl))
      (begin
        (set! (dram-bank-state-pool-misses ds) (fx+ (dram-bank-state-pool-misses ds) 1))
        (set! (dram-bank-state-alloc-blocks ds) (fx+ (dram-bank-state-alloc-blocks ds) 1))
        (make-u8vector (dram-bank-state-bpb ds) 0)))))

(def (%release-dram-u8-locked! (ds : dram-bank-state) (buf : :u8vector))
  (if (fx< (dram-bank-state-free-count ds) (dram-bank-state-max-free-blocks ds))
    (begin
      (set! (dram-bank-state-free-list ds) (cons buf (dram-bank-state-free-list ds)))
      (set! (dram-bank-state-free-count ds) (fx+ (dram-bank-state-free-count ds) 1)))
    (set! (dram-bank-state-alloc-blocks ds)
          (fxmax 0 (fx- (dram-bank-state-alloc-blocks ds) 1)))))

(def (%remove-slot-mirror-locked! (ds : dram-bank-state) (slot : dram-slot))
  (let ((mk (dram-slot-mirror-key slot)))
    (when mk
      (when (eq? (hash-get (dram-bank-state-hbm-mirror-map ds) mk) slot)
        (hash-remove! (dram-bank-state-hbm-mirror-map ds) mk))
      (set! (dram-slot-mirror-key slot) #f))))

(def (%release-dram-slot-locked! (ds : dram-bank-state) (slot : dram-slot))
  (let ((cur (dram-slot-refcount slot)))
    (when (fx> cur 0)
      (let ((nxt (fx- cur 1)))
        (set! (dram-slot-refcount slot) nxt)
        (when (fx= nxt 0)
          (%remove-slot-mirror-locked! ds slot)
          (set! (dram-bank-state-live-blocks ds)
                (fxmax 0 (fx- (dram-bank-state-live-blocks ds) 1)))
          (%release-dram-u8-locked! ds (dram-slot-data-u8 slot)))))))

;; Offload one live HBM slab block into the DRAM bank with:
;;   - atomic `(bid, gen)` live-slab pin (`emmu-slab-retain-if-live-gen!`) so
;;     unallocated/freed slabs fail closed and concurrent recycle cannot tear reads
;;   - direct path COW mirror dedup + post-read single-winner recheck under `ds.mu`
(def (%offload-one-block! (a : emmu-slab-arena) (ds : dram-bank-state) (bid : :fixnum))
  (if (or (fx< bid 0) (not (emmu-arena-open? a)))
    #f
    (let ((gen (emmu-slab-gen a bid)))
      (if (or (< gen 0) (not (fx= (emmu-slab-retain-if-live-gen! a bid gen) 1)))
        #f
        (unwind-protect
          (let* ((mkey (cons bid gen))
                 (existing
                  (with-dram-bank-lock (dram-bank-state-mu ds)
                    (and (dram-bank-state-cow-dedup? ds)
                         (let ((s (hash-get (dram-bank-state-hbm-mirror-map ds) mkey)))
                           (if (and (dram-slot? s) (fx> (dram-slot-refcount s) 0))
                             (begin
                               (set! (dram-slot-refcount s) (fx+ (dram-slot-refcount s) 1))
                               (set! (dram-bank-state-dedup-offload-hits ds)
                                     (fx+ (dram-bank-state-dedup-offload-hits ds) 1))
                               (set! (dram-bank-state-offloaded-blocks ds)
                                     (fx+ (dram-bank-state-offloaded-blocks ds) 1))
                               s)
                             #f))))))
            (if (dram-slot? existing)
              existing
              (let* ((buf (with-dram-bank-lock (dram-bank-state-mu ds)
                            (%acquire-dram-u8-locked! ds)))
                     (committed-buf? #f))
                (unwind-protect
                  (let ((rc (emmu-slab-read-bytes! a bid buf 0 (dram-bank-state-bpb ds))))
                    (if (fx< rc 0)
                      #f
                      (with-dram-bank-lock (dram-bank-state-mu ds)
                        (let ((winner (and (dram-bank-state-cow-dedup? ds)
                                           (hash-get (dram-bank-state-hbm-mirror-map ds) mkey))))
                          (if (and (dram-slot? winner) (fx> (dram-slot-refcount winner) 0))
                            (begin
                              (%release-dram-u8-locked! ds buf)
                              (set! committed-buf? #t)
                              (set! (dram-slot-refcount winner)
                                    (fx+ (dram-slot-refcount winner) 1))
                              (set! (dram-bank-state-dedup-offload-hits ds)
                                    (fx+ (dram-bank-state-dedup-offload-hits ds) 1))
                              (set! (dram-bank-state-offloaded-blocks ds)
                                    (fx+ (dram-bank-state-offloaded-blocks ds) 1))
                              winner)
                            (let* ((mk (if (dram-bank-state-cow-dedup? ds) mkey #f))
                                   (slot (make-dram-slot buf 1 bid gen mk)))
                              (when mk
                                (hash-put! (dram-bank-state-hbm-mirror-map ds) mk slot))
                              (set! (dram-bank-state-live-blocks ds)
                                    (fx+ (dram-bank-state-live-blocks ds) 1))
                              (set! (dram-bank-state-offloaded-blocks ds)
                                    (fx+ (dram-bank-state-offloaded-blocks ds) 1))
                              (set! committed-buf? #t)
                              slot))))))
                  (unless committed-buf?
                    (with-dram-bank-lock (dram-bank-state-mu ds)
                      (%release-dram-u8-locked! ds buf)))))))
          (emmu-slab-release! a bid))))))

;; Begin a sliced HBM -> Tier-2 DRAM offload sequence.
;; Fails closed (`#f`) on invalid/released `seq`, closed arena, or failed SSM read.
(def (emmu-seq-offload-begin (seq : :t))
  (if (or (delc-kv-transfer-closed?) (not (emmu-seq? seq)) (emmu-seq-released? seq))
    #f
    (let ((a (emmu-seq-arena seq)))
      (if (not (emmu-arena-open? a))
        #f
        (let* ((ds (%ensure-dram-state! a))
               (nb (emmu-seq-block-count seq))
               (sid (emmu-seq-ssm-slot-id seq))
               (sp (emmu-slab-arena-ssm-pool a))
               (ssm-ok? #t)
               (ssm-u8
                (if (fx>= sid 0)
                  (if (and (emmu-slab-arena? sp) (emmu-arena-open? sp))
                    (let* ((sbpb (emmu-slab-arena-bytes-per-block sp))
                           (buf (make-u8vector sbpb 0))
                           (rc (emmu-slab-read-bytes! sp sid buf 0 sbpb)))
                      (if (fx< rc 0)
                        (begin (set! ssm-ok? #f) #f)
                        buf))
                    (begin (set! ssm-ok? #f) #f))
                  #f)))
          (if (not ssm-ok?)
            #f
            (begin
              (when (fx> nb 0)
                (delc-record-sink-tail-transfer! nb (dram-bank-state-bpb ds)))
              (make-dram-offload-seq a ds (emmu-seq-max-blocks seq) nb
                                     (make-vector nb #f)
                                     ssm-u8 seq 0 0
                                     (make-atomic-fxbox 0)
                                     (make-atomic-fxbox 0)))))))))

;; Copy slice `[start-blk, start-blk + count)` from HBM sequence into DRAM bank.
;; Canonical contract: returns copied block count `>= 0` on success, `-1` on error.
(def (emmu-seq-offload-copy-slice! off seq (start-blk : :fixnum) (count : :fixnum))
  (if (or (not (dram-offload-seq? off))
          (dram-offload-seq-destroyed? off)
          (fx< start-blk 0)
          (fx< count 0))
    -1
    (let* ((a (dram-offload-seq-arena off))
           (ds (dram-offload-seq-bank off))
           (use-seq (if (emmu-seq? seq) seq (dram-offload-seq-src-seq off))))
      (if (or (not (emmu-arena-open? a))
              (not (emmu-seq? use-seq))
              (emmu-seq-released? use-seq)
              (not (eq? (emmu-seq-arena use-seq) a)))
        -1
        (let* ((nb (dram-offload-seq-num-blocks off))
               (end (fxmin nb (fx+ start-blk count)))
               (slots (dram-offload-seq-slots off)))
          (let lp ((i start-blk) (done 0))
            (if (fx>= i end)
              done
              (let ((already-copied?
                     (with-dram-bank-lock (dram-bank-state-mu ds)
                       (cond
                        ((dram-offload-seq-destroyed? off) 'destroyed)
                        ((dram-slot? (vector-ref slots i)) #t)
                        (else #f)))))
                (cond
                 ((eq? already-copied? 'destroyed) -1)
                 (already-copied? (lp (fx+ i 1) (fx+ done 1)))
                 (else
                  (let ((bid (emmu-seq-block-at use-seq i)))
                    (if (fx< bid 0)
                      -1
                      (let ((slot (%offload-one-block! a ds bid)))
                        (if (not (dram-slot? slot))
                          -1
                          (let ((published?
                                 (with-dram-bank-lock (dram-bank-state-mu ds)
                                   (cond
                                    ((dram-offload-seq-destroyed? off)
                                     (%release-dram-slot-locked! ds slot)
                                     #f)
                                    ((dram-slot? (vector-ref slots i))
                                     ;; Another worker published index `i` first.
                                     (%release-dram-slot-locked! ds slot)
                                     #t)
                                    (else
                                     (vector-set! slots i slot)
                                     (set! (dram-offload-seq-copied-blocks off)
                                           (fx+ (dram-offload-seq-copied-blocks off) 1))
                                     #t)))))
                            (if published?
                              (lp (fx+ i 1) (fx+ done 1))
                              -1))))))))))))))))

(def (%all-offload-slots-present-locked? (off : dram-offload-seq))
  (let ((slots (dram-offload-seq-slots off))
        (nb (dram-offload-seq-num-blocks off)))
    (and (fx= (dram-offload-seq-copied-blocks off) nb)
         (let lp ((i 0))
           (if (fx>= i nb)
             #t
             (if (dram-slot? (vector-ref slots i))
               (lp (fx+ i 1))
               #f))))))

;; Exact-once commit of a sliced HBM -> DRAM offload.
;; Canonical contract: returns `1` on success (releasing source HBM sequence
;; strictly after all `num-blocks` DRAM slots are durably populated), `0` on failure.
(def (emmu-seq-offload-commit! off (seq #f))
  (if (or (not (dram-offload-seq? off))
          (dram-offload-seq-destroyed? off)
          (dram-offload-seq-committed? off))
    0
    (let* ((ds (dram-offload-seq-bank off))
           (nb (dram-offload-seq-num-blocks off))
           (use-seq (if (emmu-seq? seq) seq (dram-offload-seq-src-seq off)))
           (need-copy?
            (with-dram-bank-lock (dram-bank-state-mu ds)
              (and (not (dram-offload-seq-destroyed? off))
                   (not (dram-offload-seq-committed? off))
                   (fx< (dram-offload-seq-copied-blocks off) nb)))))
      (if (and need-copy?
               (fx< (emmu-seq-offload-copy-slice! off use-seq 0 nb) 0))
        0
        (let ((release-target
               (with-dram-bank-lock (dram-bank-state-mu ds)
                 (if (and (not (dram-offload-seq-destroyed? off))
                          (%all-offload-slots-present-locked? off)
                          (fx= (atomic-fxbox-swap! (dram-offload-seq-committed-b off)
                                                   1 (memory-order acquire-release))
                               0))
                   (let ((s (or (and (emmu-seq? seq) seq)
                                (dram-offload-seq-src-seq off))))
                     (set! (dram-offload-seq-src-seq off) #f)
                     (if (emmu-seq? s) s 'committed-no-seq))
                   #f))))
          (if (not release-target)
            0
            (begin
              (when (emmu-seq? release-target)
                (emmu-seq-release-all! release-target))
              1)))))))

;; Synchronous HBM -> DRAM offload convenience helper.
;; Destroys transient `off` and returns `#f` if commit fails.
(def (emmu-seq-offload-to-dram seq)
  (let ((off (emmu-seq-offload-begin seq)))
    (if (not off)
      #f
      (if (fx= (emmu-seq-offload-commit! off seq) 1)
        off
        (begin
          (emmu-offload-seq-destroy! off)
          #f)))))

(def (emmu-seq-reserve-for-restore a off (max-blocks : :fixnum := 0))
  (if (or (delc-kv-transfer-closed?)
          (not (exec-residency-current-dram-restore-admit?))
          (not (emmu-slab-arena? a))
          (not (emmu-arena-open? a))
          (not (dram-offload-seq? off))
          (dram-offload-seq-destroyed? off))
    #f
    (let* ((ds (dram-offload-seq-bank off))
           (same-arena? (eq? a (dram-offload-seq-arena off)))
           (nb (dram-offload-seq-num-blocks off))
           (slots (dram-offload-seq-slots off))
           (cap (if (fx> max-blocks 0)
                  (fxmax max-blocks nb)
                  (fxmax 1 (dram-offload-seq-max-blocks off)))))
      (if (not (fx= (emmu-slab-arena-bytes-per-block a) (dram-bank-state-bpb ds)))
        #f
        (let ((seq (emmu-seq-create a cap))
              (new-hbm 0))
          (if (not seq)
            #f
            (let lp ((i 0))
              (if (fx>= i nb)
                (let ((ssm-u8 (dram-offload-seq-ssm-u8 off))
                      (sp (emmu-slab-arena-ssm-pool a)))
                  (if (u8vector? ssm-u8)
                    (if (and (emmu-slab-arena? sp)
                             (emmu-arena-open? sp)
                             (fx= (emmu-slab-arena-bytes-per-block sp) (u8vector-length ssm-u8)))
                      (let ((sid (emmu-slab-alloc! sp)))
                        (if (fx< sid 0)
                          (begin (emmu-seq-release-all! seq) #f)
                          (let ((wrc (emmu-slab-write-bytes! sp sid ssm-u8 0 (u8vector-length ssm-u8))))
                            (if (fx< wrc 0)
                              (begin
                                (emmu-slab-release! sp sid)
                                (emmu-seq-release-all! seq)
                                #f)
                              (begin
                                (set! (emmu-seq-ssm-slot-id seq) sid)
                                (when (fx> nb 0)
                                  (delc-record-sink-tail-transfer! nb (dram-bank-state-bpb ds)))
                                (with-dram-bank-lock (dram-bank-state-mu ds)
                                  (set! (dram-offload-seq-restore-new-hbm off) new-hbm))
                                seq)))))
                      (begin (emmu-seq-release-all! seq) #f))
                    (begin
                      (when (fx> nb 0)
                        (delc-record-sink-tail-transfer! nb (dram-bank-state-bpb ds)))
                      (with-dram-bank-lock (dram-bank-state-mu ds)
                        (set! (dram-offload-seq-restore-new-hbm off) new-hbm))
                      seq)))
                (let-values (((valid? dedup? hbm-bid hbm-gen)
                              (with-dram-bank-lock (dram-bank-state-mu ds)
                                (if (dram-offload-seq-destroyed? off)
                                  (values #f #f -1 -1)
                                  (let ((s (vector-ref slots i)))
                                    (if (and (dram-slot? s) (fx> (dram-slot-refcount s) 0))
                                      (values #t
                                              (dram-bank-state-cow-dedup? ds)
                                              (dram-slot-hbm-bid s)
                                              (dram-slot-hbm-gen s))
                                      (values #f #f -1 -1)))))))
                  (if (not valid?)
                    (begin (emmu-seq-release-all! seq) #f)
                    (let ((reconv?
                           (and same-arena?
                                dedup?
                                (fx>= hbm-bid 0)
                                (fx= (emmu-slab-retain-if-live-gen! a hbm-bid hbm-gen) 1))))
                      (if reconv?
                        (begin
                          (s32vector-set! (emmu-seq-block-ids seq) i hbm-bid)
                          (set! (emmu-seq-num-blocks seq) (fx+ i 1))
                          (with-dram-bank-lock (dram-bank-state-mu ds)
                            (set! (dram-bank-state-reconverge-hits ds)
                                  (fx+ (dram-bank-state-reconverge-hits ds) 1))
                            (set! (dram-bank-state-restored-blocks ds)
                                  (fx+ (dram-bank-state-restored-blocks ds) 1)))
                          (lp (fx+ i 1)))
                        (let ((bid (emmu-slab-alloc! a)))
                          (if (fx< bid 0)
                            (begin (emmu-seq-release-all! seq) #f)
                            (begin
                              (set! new-hbm (fx+ new-hbm 1))
                              (s32vector-set! (emmu-seq-block-ids seq) i bid)
                              (set! (emmu-seq-num-blocks seq) (fx+ i 1))
                              (lp (fx+ i 1)))))))))))))))))

;; Pin slot `i` under `ds.mu` before unlocked HBM write so concurrent
;; `emmu-offload-seq-destroy!` cannot recycle `data-u8` mid-copy.
(def (%pin-offload-slot! (ds : dram-bank-state) (off : dram-offload-seq) (idx : :fixnum))
  (with-dram-bank-lock (dram-bank-state-mu ds)
    (if (dram-offload-seq-destroyed? off)
      (values #f #f -1 -1)
      (let ((s (vector-ref (dram-offload-seq-slots off) idx)))
        (if (and (dram-slot? s) (fx> (dram-slot-refcount s) 0))
          (begin
            (set! (dram-slot-refcount s) (fx+ (dram-slot-refcount s) 1))
            (values s (dram-slot-data-u8 s) (dram-slot-hbm-bid s) (dram-slot-hbm-gen s)))
          (values #f #f -1 -1))))))

;; Copy slice `[start-blk, start-blk + count)` from DRAM bank into reserved HBM seq.
;; Canonical contract: returns `1` on success, `0` on error.
;; Performs zombie-free mirror-key rotation strictly when `targetArena eq? originArena`.
(def (emmu-seq-copy-dram-slice! (seq : :t) (off : :t)
                                (start-blk : :fixnum) (count : :fixnum))
  (if (or (not (emmu-seq? seq))
          (emmu-seq-released? seq)
          (not (dram-offload-seq? off))
          (dram-offload-seq-destroyed? off)
          (fx< start-blk 0)
          (fx< count 0))
    0
    (let* ((a (emmu-seq-arena seq))
           (ds (dram-offload-seq-bank off))
           (same-arena? (eq? a (dram-offload-seq-arena off))))
      (if (or (not (emmu-arena-open? a))
              (not (fx= (emmu-slab-arena-bytes-per-block a) (dram-bank-state-bpb ds))))
        0
        (let* ((nb (fxmin (emmu-seq-block-count seq) (dram-offload-seq-num-blocks off)))
               (end (fxmin nb (fx+ start-blk count)))
               (slots (dram-offload-seq-slots off)))
          (let lp ((i start-blk))
            (if (fx>= i end)
              1
              (let-values (((slot data-u8 snap-bid snap-gen) (%pin-offload-slot! ds off i)))
                (if (not (dram-slot? slot))
                  0
                  (let ((step-ok? #f))
                    (unwind-protect
                      (let ((bid (emmu-seq-block-at seq i)))
                        (when (fx>= bid 0)
                          (let ((already-live?
                                 (and same-arena?
                                      (fx= bid snap-bid)
                                      (fx>= snap-bid 0)
                                      (equal? (emmu-slab-gen a bid) snap-gen))))
                            (if already-live?
                              (set! step-ok? #t)
                              (let ((wrc (emmu-slab-write-bytes! a bid data-u8 0 (dram-bank-state-bpb ds))))
                                (when (fx>= wrc 0)
                                  (let ((ngen (if same-arena? (emmu-slab-gen a bid) -1)))
                                    (with-dram-bank-lock (dram-bank-state-mu ds)
                                      (set! (dram-bank-state-restored-blocks ds)
                                            (fx+ (dram-bank-state-restored-blocks ds) 1))
                                      ;; Rotate mirror key only while `off` is live and owns `slot`
                                      ;; in the same arena, removing the superseded key first.
                                      (when (and same-arena?
                                                 (dram-bank-state-cow-dedup? ds)
                                                 (fx>= ngen 0)
                                                 (not (dram-offload-seq-destroyed? off))
                                                 (eq? (vector-ref slots i) slot))
                                        (%remove-slot-mirror-locked! ds slot)
                                        (let ((mk (cons bid ngen)))
                                          (set! (dram-slot-hbm-bid slot) bid)
                                          (set! (dram-slot-hbm-gen slot) ngen)
                                          (set! (dram-slot-mirror-key slot) mk)
                                          (hash-put! (dram-bank-state-hbm-mirror-map ds) mk slot))))
                                    (set! step-ok? #t))))))))
                      (with-dram-bank-lock (dram-bank-state-mu ds)
                        (%release-dram-slot-locked! ds slot)))
                    (if step-ok?
                      (lp (fx+ i 1))
                      0)))))))))))

;; Synchronous DRAM -> HBM restore convenience helper.
;; Releases reserved `seq` and returns `#f` if slice copy fails.
(def (emmu-seq-restore-from-dram a off (max-blocks : :fixnum := 0))
  (let ((seq (emmu-seq-reserve-for-restore a off max-blocks)))
    (if (not seq)
      #f
      (if (fx= (emmu-seq-copy-dram-slice! seq off 0 (dram-offload-seq-num-blocks off)) 1)
        seq
        (begin
          (emmu-seq-release-all! seq)
          #f)))))

;; Exact-once atomic destruction of a `dram-offload-seq`.
;; Safe under concurrent slice transfers (pinned slots reclaim upon final unpin)
;; and safe even after the originating `emmu-slab-arena` has been destroyed.
(def (emmu-offload-seq-destroy! off)
  (when (and (dram-offload-seq? off)
             (fx= (atomic-fxbox-swap! (dram-offload-seq-destroyed-b off)
                                      1 (memory-order acquire-release))
                  0))
    (let* ((ds (dram-offload-seq-bank off))
           (slots (dram-offload-seq-slots off))
           (nb (vector-length slots)))
      (with-dram-bank-lock (dram-bank-state-mu ds)
        (set! (dram-offload-seq-src-seq off) #f)
        (let lp ((i 0))
          (when (fx< i nb)
            (let ((s (vector-ref slots i)))
              (when (dram-slot? s)
                (vector-set! slots i #f)
                (%release-dram-slot-locked! ds s)))
            (lp (fx+ i 1))))))))

(def (emmu-offload-seq-block-count off)
  (if (dram-offload-seq? off) (dram-offload-seq-num-blocks off) 0))

;; Exact read-only verification that DRAM shadow `off` matches live HBM `seq` 1:1
;; (same arena, block count, SSM presence, and every block `(bid, gen)` live mirror).
(def (emmu-offload-seq-matches-hbm-seq? a off seq) => :boolean
  (if (not (and (emmu-slab-arena? a) (emmu-arena-open? a)
                (dram-offload-seq? off) (not (dram-offload-seq-destroyed? off))
                (emmu-seq? seq) (not (emmu-seq-released? seq))
                (eq? a (dram-offload-seq-arena off)) (eq? a (emmu-seq-arena seq))
                (fx= (dram-offload-seq-num-blocks off) (emmu-seq-block-count seq))
                (eq? (u8vector? (dram-offload-seq-ssm-u8 off)) (fx>= (emmu-seq-ssm-slot-id seq) 0))))
    #f
    (let ((ds (dram-offload-seq-bank off)) (slots (dram-offload-seq-slots off))
          (nb (dram-offload-seq-num-blocks off)))
      (let lp ((i 0))
        => :boolean
        (if (fx>= i nb) #t
          (let-values (((ok? sbid sgen)
                        (with-dram-bank-lock (dram-bank-state-mu ds)
                          (let ((s (and (not (dram-offload-seq-destroyed? off)) (vector-ref slots i))))
                            (if (and (dram-slot? s) (fx> (dram-slot-refcount s) 0))
                              (values #t (dram-slot-hbm-bid s) (dram-slot-hbm-gen s))
                              (values #f -1 -1))))))
            (let ((bid (emmu-seq-block-at seq i)))
              (if (and ok? (fx>= bid 0) (fx= bid sbid)
                       (fx> (emmu-slab-refcount a bid) 0)
                       (equal? (emmu-slab-gen a bid) sgen))
                (lp (fx+ i 1))
                #f))))))))

;; Estimate new HBM blocks required to restore `off` into arena `a`.
(def (emmu-offload-seq-restore-new-hbm-blocks a off)
  (if (not (and (emmu-slab-arena? a) (emmu-arena-open? a)
                (dram-offload-seq? off) (not (dram-offload-seq-destroyed? off))))
    0
    (let* ((ds (dram-offload-seq-bank off)) (same-arena? (eq? a (dram-offload-seq-arena off)))
           (dedup? (with-dram-bank-lock (dram-bank-state-mu ds) (dram-bank-state-cow-dedup? ds)))
           (slots (dram-offload-seq-slots off)) (nb (dram-offload-seq-num-blocks off)))
      (if (or (not dedup?) (not same-arena?)) nb
        (let lp ((i 0) (need 0))
          (if (fx>= i nb) need
            (let-values (((has-mirror? bid gen)
                          (with-dram-bank-lock (dram-bank-state-mu ds)
                            (let ((s (and (not (dram-offload-seq-destroyed? off)) (vector-ref slots i))))
                              (if (and (dram-slot? s) (fx> (dram-slot-refcount s) 0))
                                (values #t (dram-slot-hbm-bid s) (dram-slot-hbm-gen s))
                                (values #f -1 -1))))))
              (let ((live? (and has-mirror? (fx>= bid 0)
                                (fx> (emmu-slab-refcount a bid) 0)
                                (equal? (emmu-slab-gen a bid) gen))))
                (lp (fx+ i 1) (if live? need (fx+ need 1)))))))))))

;; --- Arena DRAM Bank Telemetry & Pool Governance ---

(def (emmu-arena-dram-live-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (dram-bank-state-live-blocks ds))))

(def (emmu-arena-dram-offloaded-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (dram-bank-state-offloaded-blocks ds))))

(def (emmu-arena-dram-restored-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (dram-bank-state-restored-blocks ds))))

(def (emmu-arena-dram-set-pool-config! (a : emmu-slab-arena) (max-free-blocks : :fixnum) (prewarm : :fixnum := 0))
  (let ((ds (%ensure-dram-state! a))
        (cap (fxmax 0 max-free-blocks)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (set! (dram-bank-state-max-free-blocks ds) cap)
      ;; Immediately trim excess free blocks when lowering `max-free-blocks`.
      (let ((cur (dram-bank-state-free-count ds)))
        (when (fx> cur cap)
          (let ((drop (fx- cur cap)))
            (set! (dram-bank-state-free-list ds)
                  (list-tail (dram-bank-state-free-list ds) drop))
            (set! (dram-bank-state-free-count ds) cap)
            (set! (dram-bank-state-alloc-blocks ds)
                  (fxmax 0 (fx- (dram-bank-state-alloc-blocks ds) drop))))))
      ;; Bounded O(1)-per-block prewarm up to `cap`.
      (let lp ((k (fxmax 0 prewarm)))
        (when (and (fx> k 0)
                   (fx< (dram-bank-state-free-count ds) cap))
          (set! (dram-bank-state-free-list ds)
                (cons (make-u8vector (dram-bank-state-bpb ds) 0)
                      (dram-bank-state-free-list ds)))
          (set! (dram-bank-state-free-count ds)
                (fx+ (dram-bank-state-free-count ds) 1))
          (set! (dram-bank-state-alloc-blocks ds)
                (fx+ (dram-bank-state-alloc-blocks ds) 1))
          (lp (fx- k 1))))
      0)))

(def (emmu-arena-dram-trim-pool! (a : emmu-slab-arena) (keep-blocks : :fixnum := 0))
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (let* ((fl (dram-bank-state-free-list ds))
             (cur (dram-bank-state-free-count ds))
             (keep (fxmax 0 (fxmin cur keep-blocks)))
             (drop (fx- cur keep)))
        (when (fx> drop 0)
          (set! (dram-bank-state-free-list ds) (list-tail fl drop))
          (set! (dram-bank-state-free-count ds) keep)
          (set! (dram-bank-state-alloc-blocks ds)
                (fxmax 0 (fx- (dram-bank-state-alloc-blocks ds) drop))))
        drop))))

(def (emmu-arena-dram-pool-alloc-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (dram-bank-state-alloc-blocks ds))))

(def (emmu-arena-dram-pool-free-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (dram-bank-state-free-count ds))))

(def (emmu-arena-dram-pool-hits (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (dram-bank-state-pool-hits ds))))

(def (emmu-arena-dram-pool-misses (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (dram-bank-state-pool-misses ds))))

(def (emmu-arena-dram-set-cow-dedup! (a : emmu-slab-arena) enable)
  (let ((ds (%ensure-dram-state! a)))
    (with-dram-bank-lock (dram-bank-state-mu ds)
      (set! (dram-bank-state-cow-dedup? ds) (and enable (not (equal? enable 0))))
      0)))

(def (emmu-arena-dram-dedup-offload-hits (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a))) (with-dram-bank-lock (dram-bank-state-mu ds) (dram-bank-state-dedup-offload-hits ds))))
(def (emmu-arena-dram-reconverge-restore-hits (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a))) (with-dram-bank-lock (dram-bank-state-mu ds) (dram-bank-state-reconverge-hits ds))))
(def (emmu-arena-dram-mirror-entries (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a))) (with-dram-bank-lock (dram-bank-state-mu ds) (hash-length (dram-bank-state-hbm-mirror-map ds)))))

;; --- Tracked CLOS-MOP Prototype & Regime Specialization ---

(.def (EmmuKvTierDramBankEngine. self [AlgorithmEngineBase.])
  feature-name: 'emmu-kv-tier-dram-bank
  implementation-name: 'pure-scheme-emmu-kv-tier-dram-bank-cow-sliced
  zero-ffi?: #t
  zero-ulp-exact?: #t
  default-max-free-blocks: 256)

(def (%dram-bank-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EmmuKvTierDramBankEngine.)) ctx)
  (qualifier contract-and)
  (let ((bpb     (%dram-bank-ctx-get ctx 'bytes-per-block 4096))
        (maxfree (%dram-bank-ctx-get ctx 'max-free-blocks 256))
        (open?   (%dram-bank-ctx-get ctx 'arena-open? #t))
        (pin?    (%dram-bank-ctx-get ctx 'pin-safe-slices? #t)))
    (and (fixnum? bpb) (fx> bpb 0)
         (fixnum? maxfree) (fx>= maxfree 0)
         (boolean? open?) open?
         (boolean? pin?) pin?)))

(defmethod/tracked (engine-capabilities (eng (prototype EmmuKvTierDramBankEngine.)))
  (qualifier policy-append)
  '(single-bank-serialized-init
    exact-once-atomic-offload-destroy
    refcount-pinned-sliced-restore
    o-const-pool-buffer-conservation
    zombie-free-cow-mirror-rotation
    origin-arena-reconverge-isolation
    canonical-sliced-status-contracts))

(defmethod/tracked (engine-specialize (eng (prototype EmmuKvTierDramBankEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . cow-dedup-reconvergent-dram-bank)
    (sliced-transfer? . #t)
    (pin-safe-slices? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EmmuKvTierDramBankEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . reusable-slab-pool-dram-bank)
    (sliced-transfer? . #t)
    (pin-safe-slices? . #t)))
