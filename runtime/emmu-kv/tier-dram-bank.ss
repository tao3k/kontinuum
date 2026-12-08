;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Tier-2 Host-DRAM Reusable Slab Bank & COW-Dedup Offload Engine
;;; (`runtime/emmu-kv/tier-dram-bank.ss`, ADR-0191).
;;;
;;; Zero FFI imports! Replaces `csrc/core/arena_dram.c` completely:
;;;   - Reusable `u8vector` slab bank with configurable soft/hard byte limits & trim.
;;;   - Phase Q1 lazy per-slot refcount + HBM mirror `(hbm-bid, hbm-gen)` COW-dedup
;;;     & reconvergent restore (0 duplicate DRAM copies for shared prefix blocks!).
;;;   - Stage-3A sliced non-blocking offload (`begin`/`copy-slice`/`commit`) and
;;;     sliced restore (`reserve-for-restore`/`copy-dram-slice`/`restore-from-dram`).

(import :std/sync/threads
        :tao3k/kontinuum/runtime/emmu-kv/emmu-slab-arena)

(export (struct-out dram-bank-state)
        (struct-out dram-offload-seq)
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
        emmu-seq-offload-to-dram
        emmu-seq-offload-begin
        emmu-seq-offload-copy-slice!
        emmu-seq-offload-commit!
        emmu-seq-reserve-for-restore
        emmu-seq-copy-dram-slice!
        emmu-seq-restore-from-dram
        emmu-offload-seq-destroy!
        emmu-offload-seq-block-count
        emmu-offload-seq-restore-new-hbm-blocks)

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
   (free-list             : :t)       ;; list of u8vector
   (pool-hits             : :fixnum)
   (pool-misses           : :fixnum)
   (cow-dedup?            : :boolean)
   (dedup-offload-hits    : :fixnum)
   (reconverge-hits       : :fixnum)
   (hbm-mirror-map        : :t))      ;; hash-table: (cons bid gen) -> dram-slot
  final: #t)

(defstruct dram-offload-seq
  ((arena              : emmu-slab-arena)
   (max-blocks         : :fixnum)
   (num-blocks         : :fixnum)
   (slots              : :t)       ;; vector of dram-slot
   (ssm-u8             : :t)       ;; #f or u8vector
   (src-seq            : :t)       ;; for sliced offload
   (copied-blocks      : :fixnum)
   (committed?         : :boolean)
   (restore-new-hbm    : :fixnum)
   (destroyed?         : :boolean))
  final: #t)

(def (%ensure-dram-state! (a : emmu-slab-arena))
  (let ((ds (emmu-slab-arena-dram-state a)))
    (if (dram-bank-state? ds)
      ds
      (let ((nds (make-dram-bank-state
                  (make-mutex 'dram-bank)
                  (emmu-slab-arena-bytes-per-block a)
                  0 0 0 256 0 '() 0 0 #t 0 0 (make-hash-table))))
        (set! (emmu-slab-arena-dram-state a) nds)
        nds))))

(def (%acquire-dram-u8-locked! (ds : dram-bank-state))
  (let ((fl (dram-bank-state-free-list ds)))
    (if (pair? fl)
      (begin
        (set! (dram-bank-state-free-list ds) (cdr fl))
        (set! (dram-bank-state-pool-hits ds) (fx+ (dram-bank-state-pool-hits ds) 1))
        (car fl))
      (begin
        (set! (dram-bank-state-pool-misses ds) (fx+ (dram-bank-state-pool-misses ds) 1))
        (set! (dram-bank-state-alloc-blocks ds) (fx+ (dram-bank-state-alloc-blocks ds) 1))
        (make-u8vector (dram-bank-state-bpb ds) 0)))))

(def (%release-dram-u8-locked! (ds : dram-bank-state) (buf : :u8vector))
  (if (fx< (length (dram-bank-state-free-list ds)) (dram-bank-state-max-free-blocks ds))
    (set! (dram-bank-state-free-list ds) (cons buf (dram-bank-state-free-list ds)))
    (set! (dram-bank-state-alloc-blocks ds) (fxmax 0 (fx- (dram-bank-state-alloc-blocks ds) 1)))))

(def (%release-dram-slot-locked! (ds : dram-bank-state) (slot : dram-slot))
  (let ((nxt (fx- (dram-slot-refcount slot) 1)))
    (set! (dram-slot-refcount slot) nxt)
    (when (fx<= nxt 0)
      (let ((mk (dram-slot-mirror-key slot)))
        (when (and mk (eq? (hash-get (dram-bank-state-hbm-mirror-map ds) mk) slot))
          (hash-remove! (dram-bank-state-hbm-mirror-map ds) mk)))
      (set! (dram-bank-state-live-blocks ds) (fxmax 0 (fx- (dram-bank-state-live-blocks ds) 1)))
      (%release-dram-u8-locked! ds (dram-slot-data-u8 slot)))))

(def (%offload-one-block! (a : emmu-slab-arena) (ds : dram-bank-state) (bid : :fixnum))
  (let* ((gen (emmu-slab-gen a bid))
         (mkey (cons bid gen)))
    (let ((existing
           (with-lock (dram-bank-state-mu ds)
             (lambda ()
               (and (dram-bank-state-cow-dedup? ds)
                    (let ((s (hash-get (dram-bank-state-hbm-mirror-map ds) mkey)))
                      (when (dram-slot? s)
                        (set! (dram-slot-refcount s) (fx+ (dram-slot-refcount s) 1))
                        (set! (dram-bank-state-dedup-offload-hits ds)
                              (fx+ (dram-bank-state-dedup-offload-hits ds) 1))
                        (set! (dram-bank-state-offloaded-blocks ds)
                              (fx+ (dram-bank-state-offloaded-blocks ds) 1)))
                      s))))))
      (if (dram-slot? existing)
        existing
        (let ((buf (with-lock (dram-bank-state-mu ds) (lambda () (%acquire-dram-u8-locked! ds)))))
          (emmu-slab-read-bytes! a bid buf 0 (dram-bank-state-bpb ds))
          (with-lock (dram-bank-state-mu ds)
            (lambda ()
              (let ((slot (make-dram-slot buf 1 bid gen mkey)))
                (when (dram-bank-state-cow-dedup? ds)
                  (hash-put! (dram-bank-state-hbm-mirror-map ds) mkey slot))
                (set! (dram-bank-state-live-blocks ds) (fx+ (dram-bank-state-live-blocks ds) 1))
                (set! (dram-bank-state-offloaded-blocks ds) (fx+ (dram-bank-state-offloaded-blocks ds) 1))
                slot))))))))

(def (emmu-seq-offload-begin (seq : emmu-seq))
  (if (or (not (emmu-seq? seq)) (emmu-seq-released? seq))
    #f
    (let* ((a (emmu-seq-arena seq))
           (_ (%ensure-dram-state! a))
           (nb (emmu-seq-block-count seq))
           (ssm-u8
            (let ((sid (emmu-seq-ssm-slot-id seq))
                  (sp (emmu-slab-arena-ssm-pool a)))
              (if (and (fx>= sid 0) (emmu-slab-arena? sp))
                (let ((buf (make-u8vector (emmu-slab-arena-bytes-per-block sp) 0)))
                  (emmu-slab-read-bytes! sp sid buf 0 (u8vector-length buf))
                  buf)
                #f))))
      (make-dram-offload-seq a (emmu-seq-max-blocks seq) nb (make-vector nb #f)
                             ssm-u8 seq 0 #f 0 #f))))

(def (emmu-seq-offload-copy-slice! off seq (start-blk : :fixnum) (count : :fixnum))
  (if (or (not (dram-offload-seq? off)) (dram-offload-seq-destroyed? off)
          (not (or (emmu-seq? seq) (emmu-seq? (dram-offload-seq-src-seq off)))))
    0
    (let* ((a (dram-offload-seq-arena off))
           (ds (%ensure-dram-state! a))
           (use-seq (if (emmu-seq? seq) seq (dram-offload-seq-src-seq off)))
           (nb (dram-offload-seq-num-blocks off))
           (end (fxmin nb (fx+ start-blk count)))
           (slots (dram-offload-seq-slots off)))
      (let lp ((i (fxmax 0 start-blk)) (done 0))
        (if (fx>= i end)
          done
          (begin
            (unless (vector-ref slots i)
              (let ((bid (emmu-seq-block-at use-seq i)))
                (vector-set! slots i (%offload-one-block! a ds bid))
                (set! (dram-offload-seq-copied-blocks off)
                      (fx+ (dram-offload-seq-copied-blocks off) 1))))
            (lp (fx+ i 1) (fx+ done 1))))))))

(def (emmu-seq-offload-commit! off (seq #f))
  (if (or (not (dram-offload-seq? off)) (dram-offload-seq-destroyed? off))
    -1
    (let ((use-seq (if (emmu-seq? seq) seq (dram-offload-seq-src-seq off))))
      (let ((nb (dram-offload-seq-num-blocks off)))
        (when (fx< (dram-offload-seq-copied-blocks off) nb)
          (emmu-seq-offload-copy-slice! off use-seq 0 nb)))
      (when (emmu-seq? use-seq)
        (emmu-seq-release-all! use-seq)
        (set! (dram-offload-seq-src-seq off) #f))
      (set! (dram-offload-seq-committed? off) #t)
      (dram-offload-seq-num-blocks off))))

(def (emmu-seq-offload-to-dram seq)
  (let ((off (emmu-seq-offload-begin seq)))
    (if (not off)
      #f
      (begin
        (emmu-seq-offload-commit! off seq)
        off))))

(def (emmu-seq-reserve-for-restore a off (max-blocks : :fixnum := 0))
  (if (or (not (emmu-slab-arena? a)) (not (dram-offload-seq? off)) (dram-offload-seq-destroyed? off))
    #f
    (let* ((ds (%ensure-dram-state! a))
           (nb (dram-offload-seq-num-blocks off))
           (slots (dram-offload-seq-slots off))
           (cap (if (fx> max-blocks 0) (fxmax max-blocks nb) (dram-offload-seq-max-blocks off)))
           (seq (emmu-seq-create a cap))
           (new-hbm 0))
      (if (not seq)
        #f
        (let lp ((i 0))
          (if (fx>= i nb)
            (begin
              (set! (dram-offload-seq-restore-new-hbm off) new-hbm)
              ;; Restore SSM slot if present
              (let ((ssm-u8 (dram-offload-seq-ssm-u8 off))
                    (sp (emmu-slab-arena-ssm-pool a)))
                (when (and (u8vector? ssm-u8) (emmu-slab-arena? sp))
                  (let ((sid (emmu-slab-alloc! sp)))
                    (when (fx>= sid 0)
                      (emmu-slab-write-bytes! sp sid ssm-u8 0 (u8vector-length ssm-u8))
                      (set! (emmu-seq-ssm-slot-id seq) sid)))))
              seq)
            (let* ((slot (vector-ref slots i))
                   (reconv? (and (dram-slot? slot)
                                 (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-cow-dedup? ds)))
                                 (fx= (emmu-slab-retain-if-live-gen! a (dram-slot-hbm-bid slot) (dram-slot-hbm-gen slot)) 1))))
              (if reconv?
                (begin
                  (s32vector-set! (emmu-seq-block-ids seq) i (dram-slot-hbm-bid slot))
                  (set! (emmu-seq-num-blocks seq) (fx+ i 1))
                  (with-lock (dram-bank-state-mu ds)
                    (lambda ()
                      (set! (dram-bank-state-reconverge-hits ds) (fx+ (dram-bank-state-reconverge-hits ds) 1))
                      (set! (dram-bank-state-restored-blocks ds) (fx+ (dram-bank-state-restored-blocks ds) 1))))
                  (lp (fx+ i 1)))
                (let ((bid (emmu-slab-alloc! a)))
                  (if (fx< bid 0)
                    (begin (emmu-seq-release-all! seq) #f)
                    (begin
                      (set! new-hbm (fx+ new-hbm 1))
                      (s32vector-set! (emmu-seq-block-ids seq) i bid)
                      (set! (emmu-seq-num-blocks seq) (fx+ i 1))
                      (lp (fx+ i 1)))))))))))))

(def (emmu-seq-copy-dram-slice! (seq : emmu-seq) (off : dram-offload-seq)
                                (start-blk : :fixnum) (count : :fixnum))
  (if (or (not (emmu-seq? seq)) (not (dram-offload-seq? off)) (dram-offload-seq-destroyed? off))
    0
    (let* ((a (emmu-seq-arena seq))
           (ds (%ensure-dram-state! a))
           (nb (fxmin (emmu-seq-block-count seq) (dram-offload-seq-num-blocks off)))
           (end (fxmin nb (fx+ start-blk count)))
           (slots (dram-offload-seq-slots off)))
      (let lp ((i (fxmax 0 start-blk)) (done 0))
        (if (fx>= i end)
          done
          (let ((slot (vector-ref slots i))
                (bid (emmu-seq-block-at seq i)))
            (when (and (dram-slot? slot)
                       (not (and (fx= bid (dram-slot-hbm-bid slot))
                                 (= (emmu-slab-gen a bid) (dram-slot-hbm-gen slot)))))
              (emmu-slab-write-bytes! a bid (dram-slot-data-u8 slot) 0 (dram-bank-state-bpb ds))
              (with-lock (dram-bank-state-mu ds)
                (lambda ()
                  (set! (dram-bank-state-restored-blocks ds) (fx+ (dram-bank-state-restored-blocks ds) 1))
                  ;; Update HBM mirror to the freshly restored block for subsequent reconvergent restores!
                  (when (dram-bank-state-cow-dedup? ds)
                    (let ((ngen (emmu-slab-gen a bid)))
                      (set! (dram-slot-hbm-bid slot) bid)
                      (set! (dram-slot-hbm-gen slot) ngen)
                      (let ((mk (cons bid ngen)))
                        (set! (dram-slot-mirror-key slot) mk)
                        (hash-put! (dram-bank-state-hbm-mirror-map ds) mk slot)))))))
            (lp (fx+ i 1) (fx+ done 1))))))))

(def (emmu-seq-restore-from-dram a off (max-blocks : :fixnum := 0))
  (let ((seq (emmu-seq-reserve-for-restore a off max-blocks)))
    (if (not seq)
      #f
      (begin
        (emmu-seq-copy-dram-slice! seq off 0 (dram-offload-seq-num-blocks off))
        seq))))

(def (emmu-offload-seq-destroy! off)
  (when (and (dram-offload-seq? off) (not (dram-offload-seq-destroyed? off)))
    (set! (dram-offload-seq-destroyed? off) #t)
    (let* ((a (dram-offload-seq-arena off))
           (ds (%ensure-dram-state! a))
           (slots (dram-offload-seq-slots off))
           (nb (vector-length slots)))
      (with-lock (dram-bank-state-mu ds)
        (lambda ()
          (let lp ((i 0))
            (when (fx< i nb)
              (let ((s (vector-ref slots i)))
                (when (dram-slot? s)
                  (%release-dram-slot-locked! ds s)
                  (vector-set! slots i #f)))
              (lp (fx+ i 1)))))))))

(def (emmu-offload-seq-block-count off)
  (if (dram-offload-seq? off) (dram-offload-seq-num-blocks off) 0))

(def (emmu-offload-seq-restore-new-hbm-blocks a off)
  (if (not (and (emmu-slab-arena? a) (dram-offload-seq? off) (not (dram-offload-seq-destroyed? off))))
    0
    (let* ((ds (%ensure-dram-state! a))
           (dedup? (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-cow-dedup? ds))))
           (slots (dram-offload-seq-slots off))
           (nb (dram-offload-seq-num-blocks off)))
      (if (not dedup?)
        nb
        (let lp ((i 0) (need 0))
          (if (fx>= i nb)
            need
            (let* ((s (vector-ref slots i))
                   (live? (and (dram-slot? s)
                               (fx>= (dram-slot-hbm-bid s) 0)
                               (fx> (emmu-slab-refcount a (dram-slot-hbm-bid s)) 0)
                               (= (emmu-slab-gen a (dram-slot-hbm-bid s)) (dram-slot-hbm-gen s)))))
              (lp (fx+ i 1) (if live? need (fx+ need 1))))))))))

;; --- Arena DRAM Bank Telemetry & Config ---
(def (emmu-arena-dram-live-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-live-blocks ds)))))

(def (emmu-arena-dram-offloaded-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-offloaded-blocks ds)))))

(def (emmu-arena-dram-restored-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-restored-blocks ds)))))

(def (emmu-arena-dram-set-pool-config! (a : emmu-slab-arena) (max-free-blocks : :fixnum) (prewarm : :fixnum := 0))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds)
      (lambda ()
        (set! (dram-bank-state-max-free-blocks ds) (fxmax 0 max-free-blocks))
        (let lp ((k (fxmax 0 prewarm)))
          (when (and (fx> k 0) (fx< (length (dram-bank-state-free-list ds)) (dram-bank-state-max-free-blocks ds)))
            (set! (dram-bank-state-free-list ds)
                  (cons (make-u8vector (dram-bank-state-bpb ds) 0) (dram-bank-state-free-list ds)))
            (set! (dram-bank-state-alloc-blocks ds) (fx+ (dram-bank-state-alloc-blocks ds) 1))
            (lp (fx- k 1))))
        0))))

(def (emmu-arena-dram-trim-pool! (a : emmu-slab-arena) (keep-blocks : :fixnum := 0))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds)
      (lambda ()
        (let* ((fl (dram-bank-state-free-list ds))
               (cur (length fl))
               (keep (fxmax 0 (fxmin cur keep-blocks)))
               (drop (fx- cur keep)))
          (set! (dram-bank-state-free-list ds) (list-tail fl drop))
          (set! (dram-bank-state-alloc-blocks ds) (fxmax 0 (fx- (dram-bank-state-alloc-blocks ds) drop)))
          drop)))))

(def (emmu-arena-dram-pool-alloc-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-alloc-blocks ds)))))

(def (emmu-arena-dram-pool-free-blocks (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (length (dram-bank-state-free-list ds))))))

(def (emmu-arena-dram-pool-hits (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-pool-hits ds)))))

(def (emmu-arena-dram-pool-misses (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-pool-misses ds)))))

(def (emmu-arena-dram-set-cow-dedup! (a : emmu-slab-arena) enable)
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds)
      (lambda ()
        (set! (dram-bank-state-cow-dedup? ds) (and enable (not (equal? enable 0))))
        0))))

(def (emmu-arena-dram-dedup-offload-hits (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-dedup-offload-hits ds)))))

(def (emmu-arena-dram-reconverge-restore-hits (a : emmu-slab-arena))
  (let ((ds (%ensure-dram-state! a)))
    (with-lock (dram-bank-state-mu ds) (lambda () (dram-bank-state-reconverge-hits ds)))))
