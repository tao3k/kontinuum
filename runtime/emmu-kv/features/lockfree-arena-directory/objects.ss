;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wait-Free COW Arena Directory & Reader-Borrow Epoch Drain Fence (`REQ-DELC-69`).
;;; Strictly ZERO raw mutexes, ZERO `thread-sleep!`, ZERO `make-condition-variable`.

(import :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-create-directory)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export LockFreeArenaDirectoryPolicy.
        (struct-out lockfree-arena-directory)
        create-arena-directory
        arena-dir-alloc-id!
        arena-dir-register!
        arena-dir-unregister!
        arena-dir-lookup
        arena-dir-live-count
        arena-dir-stats
        arena-borrow-enter!
        arena-borrow-exit!
        arena-mark-closed!
        arena-drain-readers!
        LockFreeArenaDirectoryExports
        EnableLockFreeArenaDirectory)

(declare (block) (standard-bindings) (extended-bindings))

(.def (LockFreeArenaDirectoryPolicy. self)
  feature-name:        'lockfree-arena-directory
  zero-global-mutex?:  #t
  zero-uaf-drain?:     #t
  stripe-count:        8)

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
    (make-atomic-fxbox 0)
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

;; Wait-free lookup: zero mutexes, single acquire read of immutable COW directory.
(def (arena-dir-lookup (dir : lockfree-arena-directory) (id : :fixnum))
  (atomic-fxbox-fetch-add! (lockfree-arena-directory-lookups-b dir) 1 (memory-order relaxed))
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
  `((live-count  . ,(arena-dir-live-count dir))
    (lookups     . ,(atomic-fxbox-ref (lockfree-arena-directory-lookups-b dir) (memory-order relaxed)))
    (cas-retries . ,(atomic-fxbox-ref (lockfree-arena-directory-cas-retries-b dir) (memory-order relaxed)))
    (global-mutexes . 0)))

;; Dekker-fenced wait-free reader borrow enter:
;; Increment `readers-b` FIRST, then verify `closed-b == 0` under acquire ordering.
;; If a concurrent close raced in, release immediately and fail closed (#f).
(def (arena-borrow-enter! closed-b readers-b) => :boolean
  (if (not (fx= (:- (atomic-fxbox-ref closed-b (memory-order acquire)) :fixnum) 0))
    #f
    (begin
      (atomic-fxbox-fetch-add! readers-b 1 (memory-order acquire-release))
      (if (fx= (:- (atomic-fxbox-ref closed-b (memory-order acquire)) :fixnum) 0)
        #t
        (begin
          (atomic-fxbox-fetch-add! readers-b -1 (memory-order release))
          #f)))))

(def (arena-borrow-exit! readers-b) => :void
  (atomic-fxbox-fetch-add! readers-b -1 (memory-order release))
  (void))

;; Exact-once acquire-release CAS close fence (`0 -> 1`).
(def (arena-mark-closed! closed-b) => :boolean
  (fx= (:- (atomic-fxbox-swap! closed-b 1 (memory-order acquire-release)) :fixnum) 0))

;; Cooperative drain until all in-flight lock-free readers exit (`readers-b == 0`).
;; Zero `thread-sleep!`, zero condvar, zero use-after-free.
(def (arena-drain-readers! readers-b) => :void
  (let lp ()
    (when (fx> (:- (atomic-fxbox-ref readers-b (memory-order acquire)) :fixnum) 0)
      (host-thread-yield!)
      (lp)))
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
