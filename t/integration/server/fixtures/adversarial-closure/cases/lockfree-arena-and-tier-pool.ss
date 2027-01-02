;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Blue Adversarial Closure Fixture for LockFreeArenaAndTierPool (`REQ-DELC-69`).

(import :std/sync/threads
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/features/lockfree-arena-directory/objects
        :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops
        :tao3k/kontinuum/runtime/recurrent-state/features/tier-block-pool/objects
        :tao3k/kontinuum/runtime/recurrent-state/objects)

(def (assert! cond msg)
  (unless cond (error "ASSERTION FAILED" msg)))

;; 1. Red-Team Arena Attack: concurrent striped atomic-u64 + lock-free reads + racing close (zero UAF)
(let* ((base-live (still-arena-live-count))
       (out (make-u64vector 2 0))
       (rc  (still-arena-open "" 65536 2 out)))
  (assert! (fx= rc 1) "still-arena-open mem mode failed")
  (let ((addr (u64vector-ref out 0)))
    (assert! (still-arena-slot-open? addr) "arena slot must be open")
    (assert! (fx= (still-arena-live-count) (fx+ base-live 1)) "live count +1")
    ;; Write pattern via copy-u8
    (let ((wbuf (make-u8vector 64 77))
          (rbuf (make-u8vector 64 0)))
      (assert! (fx= (still-arena-copy-u8 addr 128 wbuf 0 64 0) 1) "mem write ok")
      (assert! (fx= (still-arena-copy-u8 addr 128 rbuf 0 64 1) 1) "lock-free mem read ok")
      (assert! (fx= (u8vector-ref rbuf 0) 77) "read payload matches")
      ;; Concurrent multi-thread striped atomic-u64 fetch-add + concurrent reads + racing close
      (let* ((t1 (spawn (lambda ()
                          (let lp ((i 0))
                            (when (fx< i 200)
                              (still-arena-atomic-u64 addr 0 3 0 1)
                              (lp (fx+ i 1)))))))
             (t2 (spawn (lambda ()
                          (let lp ((i 0))
                            (when (fx< i 200)
                              (still-arena-atomic-u64 addr 8 3 0 1)
                              (lp (fx+ i 1)))))))
             (t3 (spawn (lambda ()
                          (let ((tmp (make-u8vector 32 0)))
                            (let lp ((i 0))
                              (when (fx< i 200)
                                (still-arena-copy-u8 addr 128 tmp 0 32 1)
                                (lp (fx+ i 1)))))))))
        (thread-join! t1)
        (thread-join! t2)
        (thread-join! t3)
        (assert! (= (still-arena-atomic-u64 addr 0 0 0 0) 200) "stripe 0 fetch-add exact 200")
        (assert! (= (still-arena-atomic-u64 addr 8 0 0 0) 200) "stripe 1 fetch-add exact 200"))
      ;; Race concurrent readers against exact-once close
      (let* ((reader (spawn (lambda ()
                              (let ((tmp (make-u8vector 32 0)))
                                (let lp ((i 0))
                                  (when (fx< i 500)
                                    (still-arena-copy-u8 addr 128 tmp 0 32 1)
                                    (lp (fx+ i 1))))))))
             (c1 (spawn (lambda () (still-arena-close addr 65536 "" 0))))
             (c2 (spawn (lambda () (still-arena-close addr 65536 "" 0)))))
        (thread-join! reader)
        (thread-join! c1)
        (thread-join! c2)
        (assert! (not (still-arena-slot-open? addr)) "slot closed after race")
        (assert! (fx= (still-arena-copy-u8 addr 128 rbuf 0 64 1) 0) "post-close read returns 0")
        (assert! (fx= (still-arena-live-count) base-live) "live count restored to baseline")))))

;; Verify directory reports 0 global mutexes
(let ((d (create-arena-directory)))
  (assert! (fx= (cdr (assq 'global-mutexes (arena-dir-stats d))) 0) "global-mutexes == 0"))

;; 2. Red-Team Tier KV Block Pool Attack: HBM cap spillover, O(1) conservation, ABA immunity, zero mutexes
(let* ((pool (create-kv-pool 2))
       (st0  (make-initial-state pool PagedKVState. "model-test"))
       (st1  (state-append-token st0 "tok-a"))
       (st2  (state-append-token st1 "tok-b"))
       (st3  (state-append-token st2 "tok-c"))
       (st4  (state-append-token st3 "tok-d"))
       (stats (kv-pool-stats pool)))
  (assert! (fx= (cdr (assq 'pool-mutexes stats)) 0) "kv-pool must use 0 mutexes")
  (assert! (fx= (cdr (assq 'hbm-blocks stats)) 2) "hbm-blocks capped at hbm-capacity=2")
  (assert! (fx= (cdr (assq 'dram-blocks stats)) 2) "overflow blocks spilled to dram")
  (assert! (fx= (cdr (assq 'live-blocks stats))
                (fx+ (cdr (assq 'hbm-blocks stats))
                     (fx+ (cdr (assq 'dram-blocks stats))
                          (cdr (assq 'rdma-blocks stats)))))
           "live == hbm + dram + rdma")
  ;; Attempt illegal HBM promotion while at capacity -> must stay dram
  (let ((blk3 (car (reverse (state-block-ids st3)))))
    (assert! (eq? (kv-pool-block-tier pool blk3) 'dram) "3rd block spilled to dram")
    (kv-pool-set-tier! pool blk3 'hbm)
    (assert! (eq? (kv-pool-block-tier pool blk3) 'dram) "HBM cap blocks over-capacity promotion"))
  ;; Offload 1st block -> now blk3 can promote cleanly
  (let ((blk1 (car (state-block-ids st1)))
        (blk3 (car (reverse (state-block-ids st3)))))
    (kv-pool-set-tier! pool blk1 'dram)
    (assert! (fx= (kv-pool-hbm-used pool) 1) "hbm-used decremented O(1)")
    (kv-pool-set-tier! pool blk3 'hbm)
    (assert! (eq? (kv-pool-block-tier pool blk3) 'hbm) "promotion succeeds once headroom opens")
    (assert! (fx= (kv-pool-hbm-used pool) 2) "hbm-used back to 2"))
  ;; Concurrent COW forks & reclaims across 4 threads
  (let ((ts (map (lambda (k)
                   (spawn (lambda ()
                            (let lp ((i 0))
                              (when (fx< i 30)
                                (let ((f (state-fork st4)))
                                  (kv-pool-stats pool)
                                  (state-reclaim! f))
                                (lp (fx+ i 1)))))))
                 '(1 2 3 4))))
    (for-each thread-join! ts))
  (state-reclaim! st4)
  (let ((s-end (kv-pool-stats pool)))
    (assert! (fx= (cdr (assq 'live-blocks s-end))
                  (fx+ (cdr (assq 'hbm-blocks s-end))
                       (fx+ (cdr (assq 'dram-blocks s-end))
                            (cdr (assq 'rdma-blocks s-end)))))
             "post-concurrent conservation holds")))

;; 3. Direct ID-guarded ABA test on tier-block-pool
(let* ((box (create-tier-pool-box 2))
       (id1 (tier-pool-alloc-or-reuse! box "hash-aba" 4096))
       (_   (tier-pool-release-blocks! box (list id1)))
       (id2 (tier-pool-alloc-or-reuse! box "hash-aba" 4096))
       (_   (tier-pool-release-blocks! box (list id1))) ;; stale duplicate release of id1!
       (id3 (tier-pool-alloc-or-reuse! box "hash-aba" 4096)))
  (assert! (not (fx= id1 id2)) "reallocated block gets fresh id")
  (assert! (fx= id2 id3) "stale release of id1 MUST NOT erase active id2 hash index!"))

(displayln "LOCKFREE_ARENA_AND_TIER_POOL_ADVERSARIAL_OK")
