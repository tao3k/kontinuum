;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wait-Free COW Arena Directory & Reader-Borrow Epoch Drain Fence (`REQ-DELC-69`).
;;; Strictly ZERO raw mutexes, ZERO `thread-sleep!`, ZERO `make-condition-variable`.

(import :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-create-directory)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export LockFreeArenaDirectoryPolicy.
        (struct-out lockfree-arena-directory)
        (struct-out striped-atomic-bank)
        create-striped-atomic-bank
        striped-atomic-current-box
        striped-atomic-sum
        create-arena-directory
        arena-dir-alloc-id!
        arena-dir-register!
        arena-dir-unregister!
        arena-dir-lookup
        arena-dir-live-count
        arena-dir-stats
        arena-borrow-enter-token!
        arena-borrow-exit-token!
        arena-borrow-enter!
        arena-borrow-exit!
        arena-mark-closed!
        arena-drain-readers!
        LockFreeArenaDirectoryExports
        EnableLockFreeArenaDirectory)

(declare (block) (standard-bindings) (extended-bindings))

(def (%dir-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt)))) (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))

(def +striped-atomic-count+ (%dir-pow2-cap (##current-vm-processor-count) 4 64))
(def +striped-atomic-mask+  (fx- +striped-atomic-count+ 1))

;; Topology-derived cache-line-isolated immortal `AtomicFxBox` (`(host-hw-cacheline-bytes)` words,
;; preventing false sharing across Apple Silicon / x86-64 / Ascend clusters & GC compaction).
(def (%make-padded-still-fxbox) => AtomicFxBox
  (let* ((clw   (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8)))
         (b     (make-atomic-fxbox 0))
         (scell (##still-copy (make-vector clw 0))))
    (##unchecked-structure-set! b scell 1 #f #f)
    (:- (##still-copy b) AtomicFxBox)))

(defstruct striped-atomic-bank
  ((stripes : :vector)
   (mask    : :fixnum))
  id: tao3k/kontinuum#striped-atomic-bank
  final: #t)

(def (create-striped-atomic-bank) => striped-atomic-bank
  (let ((v (make-vector +striped-atomic-count+ #f)))
    (let lp ((i 0))
      (when (##fx< i +striped-atomic-count+)
        (##vector-set! v i (%make-padded-still-fxbox))
        (lp (##fx+ i 1))))
    (make-striped-atomic-bank v +striped-atomic-mask+)))

(def (striped-atomic-current-box (bank : striped-atomic-bank)) => AtomicFxBox
  (let* ((v   (striped-atomic-bank-stripes bank))
         (idx (##fxand (:- (eq?-hash (current-thread)) :fixnum)
                       (striped-atomic-bank-mask bank))))
    (:- (##vector-ref v idx) AtomicFxBox)))

(def (striped-atomic-sum (bank : striped-atomic-bank)) => :fixnum
  (let* ((v (striped-atomic-bank-stripes bank))
         (n (##vector-length v)))
    (let lp ((i 0) (acc 0))
      (if (##fx>= i n)
        acc
        (lp (##fx+ i 1)
            (##fx+ acc (:- (atomic-fxbox-ref (:- (##vector-ref v i) AtomicFxBox)
                                             (memory-order acquire))
                           :fixnum)))))))

(def (%striped-atomic-any-positive? (bank : striped-atomic-bank)) => :boolean
  (let* ((v (striped-atomic-bank-stripes bank))
         (n (##vector-length v)))
    (let lp ((i 0))
      (cond
        ((##fx>= i n) #f)
        ((##fx> (:- (atomic-fxbox-ref (:- (##vector-ref v i) AtomicFxBox)
                                      (memory-order sequentially-consistent))
                    :fixnum)
                0)
         #t)
        (else (lp (##fx+ i 1)))))))

(.def (LockFreeArenaDirectoryPolicy. self)
  feature-name:        'lockfree-arena-directory
  zero-global-mutex?:  #t
  zero-uaf-drain?:     #t
  stripe-count:        +striped-atomic-count+)

(defstruct lockfree-arena-directory
  ((table-box    : :t)       ;; atomic-box holding immutable alist `((id . slot) ...)`
   (next-id-b    : :t)       ;; atomic-fxbox monotonic arena id counter (starts at 1)
   (live-count-b : :t)       ;; atomic-fxbox O(1) live slot count
   (lookups-b    : :t)       ;; atomic-fxbox wait-free lookup count
   (cas-retries-b : :t))     ;; atomic-fxbox CAS retry telemetry
  final: #t)

(def (create-arena-directory) => lockfree-arena-directory
  (make-lockfree-arena-directory
    (make-atomic-box '())
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 0)
    (create-striped-atomic-bank)
    (make-atomic-fxbox 0)))

(def (arena-dir-alloc-id! (dir : lockfree-arena-directory)) => :fixnum
  (:- (atomic-fxbox-fetch-add! (lockfree-arena-directory-next-id-b dir) 1
                         (memory-order acquire-release))
      :fixnum))

(def (%alist-remove-id (xs : :list) (id : :fixnum)) => :list
  (let lp ((cur xs) (acc '()))
    (if (null? cur)
      (reverse acc)
      (let ((p (car cur)))
        (if (fx= (:- (car p) :fixnum) id)
          (lp (cdr cur) acc)
          (lp (cdr cur) (cons p acc)))))))

(def (%alist-has-id? (xs : :list) (id : :fixnum)) => :boolean
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((fx= (:- (caar cur) :fixnum) id) #t)
      (else (lp (cdr cur))))))

(def (arena-dir-register! (dir : lockfree-arena-directory) (id : :fixnum) slot) => :void
  (let ((tbox (lockfree-arena-directory-table-box dir))
        (lcnt (lockfree-arena-directory-live-count-b dir))
        (rcnt (lockfree-arena-directory-cas-retries-b dir)))
    (let lp ()
      (let* ((old (:- (atomic-box-ref tbox (memory-order acquire)) :list))
             (had? (%alist-has-id? old id))
             (nxt (cons (cons id slot) (if had? (%alist-remove-id old id) old))))
        (if (eq? (atomic-box-compare-and-swap! tbox old nxt (memory-order acquire-release)) old)
          (unless had?
            (atomic-fxbox-fetch-add! lcnt 1 (memory-order release)))
          (begin
            (atomic-fxbox-fetch-add! rcnt 1 (memory-order relaxed))
            (lp))))))
  (void))

(def (arena-dir-unregister! (dir : lockfree-arena-directory) (id : :fixnum)) => :boolean
  (let ((tbox (lockfree-arena-directory-table-box dir))
        (lcnt (lockfree-arena-directory-live-count-b dir))
        (rcnt (lockfree-arena-directory-cas-retries-b dir)))
    (let lp ()
      (let ((old (:- (atomic-box-ref tbox (memory-order acquire)) :list)))
        (if (not (%alist-has-id? old id))
          #f
          (let ((nxt (%alist-remove-id old id)))
            (if (eq? (atomic-box-compare-and-swap! tbox old nxt (memory-order acquire-release)) old)
              (begin
                (atomic-fxbox-fetch-add! lcnt -1 (memory-order release))
                #t)
              (begin
                (atomic-fxbox-fetch-add! rcnt 1 (memory-order relaxed))
                (lp)))))))))

;; Wait-free lookup: zero mutexes, zero global cache-line bounce (128B-striped lookup counter).
(def (arena-dir-lookup (dir : lockfree-arena-directory) (id : :fixnum))
  (let ((lb (lockfree-arena-directory-lookups-b dir)))
    (atomic-fxbox-fetch-add!
      (if (striped-atomic-bank? lb)
        (striped-atomic-current-box (:- lb striped-atomic-bank))
        lb)
      1 (memory-order relaxed)))
  (let lp ((cur (:- (atomic-box-ref (lockfree-arena-directory-table-box dir)
                                    (memory-order acquire))
                    :list)))
    (cond
      ((null? cur) #f)
      ((fx= (:- (caar cur) :fixnum) id) (cdar cur))
      (else (lp (cdr cur))))))

(def (arena-dir-live-count (dir : lockfree-arena-directory)) => :fixnum
  (:- (atomic-fxbox-ref (lockfree-arena-directory-live-count-b dir)
                        (memory-order acquire))
      :fixnum))

(def (arena-dir-stats (dir : lockfree-arena-directory)) => :list
  (let* ((lb   (lockfree-arena-directory-lookups-b dir))
         (lcnt (if (striped-atomic-bank? lb)
                 (striped-atomic-sum (:- lb striped-atomic-bank))
                 (atomic-fxbox-ref lb (memory-order relaxed)))))
    `((live-count  . ,(arena-dir-live-count dir))
      (lookups     . ,lcnt)
      (cas-retries . ,(atomic-fxbox-ref (lockfree-arena-directory-cas-retries-b dir) (memory-order relaxed)))
      (global-mutexes . 0))))

;; N:M work-stealing migration-safe Dekker-fenced wait-free reader borrow enter:
;; Selects a 128B-isolated stripe token, increments it under `sequentially-consistent` ordering
;; FIRST, then checks `closed-b == 0` under `sequentially-consistent` ordering.
;; Returns the EXACT pinned `AtomicFxBox` token to pass to `arena-borrow-exit-token!`, or `#f` if closed.
(def (arena-borrow-enter-token! closed-b readers)
  (if (not (fx= (:- (atomic-fxbox-ref closed-b (memory-order acquire)) :fixnum) 0))
    #f
    (let ((tok (if (striped-atomic-bank? readers)
                 (striped-atomic-current-box (:- readers striped-atomic-bank))
                 readers)))
      (atomic-fxbox-fetch-add! tok 1 (memory-order sequentially-consistent))
      (if (fx= (:- (atomic-fxbox-ref closed-b (memory-order sequentially-consistent)) :fixnum) 0)
        tok
        (begin
          (atomic-fxbox-fetch-add! tok -1 (memory-order release))
          #f)))))

;; Decrements the EXACT pinned stripe token acquired by `arena-borrow-enter-token!`
;; (immune to Gambit N:M work-stealing thread migration across P/E processors).
(def (arena-borrow-exit-token! tok) => :void
  (atomic-fxbox-fetch-add! tok -1 (memory-order release))
  (void))

;; Legacy boolean wrapper for single-AtomicFxBox callers.
(def (arena-borrow-enter! closed-b readers-b) => :boolean
  (and (arena-borrow-enter-token! closed-b readers-b) #t))

(def (arena-borrow-exit! readers-b) => :void
  (atomic-fxbox-fetch-add! readers-b -1 (memory-order release))
  (void))

;; Exact-once sequentially-consistent Dekker close fence (`0 -> 1`).
(def (arena-mark-closed! closed-b) => :boolean
  (fx= (:- (atomic-fxbox-swap! closed-b 1 (memory-order sequentially-consistent)) :fixnum) 0))

;; Cooperative drain until all in-flight lock-free readers exit across every stripe (`sum == 0`).
;; Zero `thread-sleep!`, zero condvar, zero use-after-free.
(def (arena-drain-readers! readers) => :void
  (if (striped-atomic-bank? readers)
    (let ((bank (:- readers striped-atomic-bank)))
      (let lp ()
        (when (%striped-atomic-any-positive? bank)
          (host-thread-yield!)
          (lp))))
    (let lp ()
      (when (fx> (:- (atomic-fxbox-ref readers (memory-order sequentially-consistent)) :fixnum) 0)
        (host-thread-yield!)
        (lp))))
  (void))

(def LockFreeArenaDirectoryExports
  (.o (feature := 'emmu-kv-lockfree-arena-directory)
      (implementation := 'wait-free-cow-arena-directory-and-reader-borrow-fence)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/lockfree-arena-directory/interface)
      (policy := LockFreeArenaDirectoryPolicy.)
      (host-storage-create-directory := create-arena-directory)
      (alloc-id! := arena-dir-alloc-id!)
      (register! := arena-dir-register!)
      (unregister! := arena-dir-unregister!)
      (lookup := arena-dir-lookup)
      (live-count := arena-dir-live-count)
      (stats := arena-dir-stats)
      (borrow-enter! := arena-borrow-enter!)
      (borrow-exit! := arena-borrow-exit!)
      (mark-closed! := arena-mark-closed!)
      (drain-readers! := arena-drain-readers!)))

(def (EnableLockFreeArenaDirectory (inherited :~ object?))
  (.o (:: self inherited)
      (lockfree-arena-directory := LockFreeArenaDirectoryExports)))
