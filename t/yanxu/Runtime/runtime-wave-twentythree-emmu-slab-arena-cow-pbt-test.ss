;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XLI (Wave-Twenty-Three) Hygienic `Std.Testing` Specification Suite:
;;; Atomic EMMU Slab Arena Lifecycle, Persistent pt-seg COW Conservation,
;;; Atomic Sequence Adopt, Race-Free SSM Sole-Owner Borrow & ADR-0203
;;; `EmmuSlabArenaEngine.` CLOS-MOP (Defects M40a-M40e).

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-contract-admissible? engine-capabilities engine-specialize
                 EpistemicServingRegime. ColdNoveltyServingRegime.)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/substrate-bridge/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-storage
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-arena)

(export wave-twentythree-emmu-slab-arena-spec-pbt-test
        wave-twentythree-emmu-slab-arena-adversarial-test)

;; Fault-injecting `shm-mmap-ops` normalized to emmu-slab-arena's `0 | -1` convention.
(def (%make-fault-arena-ops fail-copy-at fail-memcpy-at)
  (let ((copy-calls (make-atomic-fxbox 0))
        (memcpy-calls (make-atomic-fxbox 0)))
    (make-shm-mmap-ops
      (lambda (path sz mode out-u64)
        (if (fx= (still-arena-open path sz mode out-u64) 1) 0 -1))
      (lambda (addr sz)
        (still-arena-close addr sz "" 0))
      still-arena-atomic-u64
      (lambda (addr u8v u8off len dir)
        (let ((n (atomic-fxbox-fetch-add! copy-calls 1 (memory-order acquire-release))))
          (if (and (fx>= fail-copy-at 0) (fx= n fail-copy-at))
            -1
            (if (fx= (still-arena-copy-u8 addr 0 u8v u8off len dir) 1) 0 -1))))
      (lambda (dst src len)
        (let ((n (atomic-fxbox-fetch-add! memcpy-calls 1 (memory-order acquire-release))))
          (if (and (fx>= fail-memcpy-at 0) (fx= n fail-memcpy-at))
            -1
            (if (fx= (still-arena-memcpy-addr dst src len) 1) 0 -1)))))))

;; ============================================================================
;; Suite 1: Declarative `Std.Testing` Spec (PBT + O-const Complexity + Hot Bench)
;; ============================================================================

(define-algorithm-spec WaveTwentyThreeEmmuSlabArenaSpec. [AlgorithmVerificationSpec.]
  (engine: EmmuSlabArenaEngine.)
  (feature: 'emmu-slab-arena)
  (zero-ulp?: #t)

  (properties
    ;; M40b+M40c: Random fork/COW/adopt/release sequences preserve exact block & prefix-seg conservation.
    (property "cow-fork-write-adopt-and-release-conservation" (spec)
      (trials: 32)
      (seed: 41001)
      ((n-init (gen-fixnum-range 1 6))
       (val-a  (gen-fixnum-range 1 250))
       (val-b  (gen-fixnum-range 1 250)))
      (let* ((a (emmu-arena-create 32 128))
             (root (emmu-seq-create a 16))
             (buf-a (make-u8vector 128 val-a))
             (buf-b (make-u8vector 128 val-b))
             (rd-a (make-u8vector 128 0))
             (rd-b (make-u8vector 128 0)))
        (unwind-protect
          (begin
            (let lp ((i 0))
              (when (fx< i n-init)
                (let ((bid (emmu-seq-append-new-block! root)))
                  (emmu-slab-write-bytes! a bid buf-a 0 128))
                (lp (fx+ i 1))))
            (let* ((child (emmu-seq-fork root))
                   (target-idx (fxmodulo val-a n-init))
                   (orig-bid (emmu-seq-block-at root target-idx))
                   (cow-bid (emmu-seq-ensure-writable-block! child target-idx)))
              (emmu-slab-write-bytes! a cow-bid buf-b 0 128)
              (emmu-slab-read-bytes! a orig-bid rd-a 0 128)
              (emmu-slab-read-bytes! a cow-bid rd-b 0 128)
              (let* ((adopted? (fx= (emmu-seq-adopt! root child) 1))
                     (after-adopt-live (emmu-arena-live-blocks a))
                     (root-blk-after (emmu-seq-block-at root target-idx))
                     (rd-root (make-u8vector 128 0)))
                (emmu-slab-read-bytes! a root-blk-after rd-root 0 128)
                (emmu-seq-release-all! root)
                (emmu-seq-release-all! root)
                (and child
                     (not (fx= orig-bid cow-bid))
                     (equal? rd-a buf-a)
                     (equal? rd-b buf-b)
                     adopted?
                     (fx= after-adopt-live n-init)
                     (equal? rd-root buf-b)
                     (fx= (emmu-arena-live-blocks a) 0)
                     (fx= (emmu-arena-prefix-seg-live a) 0)))))
          (emmu-arena-destroy! a))))

    ;; M40d: Random SSM attach/alloc/sole-owner take/restore cycles preserve exact SSM live count.
    (property "ssm-sole-owner-borrow-and-restore-conservation" (spec)
      (trials: 24)
      (seed: 41002)
      ((seed-byte (gen-fixnum-range 1 250)))
      (let ((a (emmu-arena-create 16 128)))
        (unwind-protect
          (let* ((att (emmu-arena-attach-ssm-pool! a 8 64))
                 (s1 (emmu-seq-create a 8))
                 (s2 (emmu-seq-create a 8))
                 (slot1 (emmu-seq-ensure-writable-ssm-slot! s1))
                 (slot2 (emmu-seq-ensure-writable-ssm-slot! s2))
                 (sole-before (emmu-seq-ssm-is-sole-owner s1))
                 (b0 (emmu-arena-ssm-inplace-borrows))
                 (taken (emmu-seq-take-sole-ssm-slot! s2 s1))
                 (b1 (emmu-arena-ssm-inplace-borrows))
                 (restored (emmu-seq-restore-ssm-slot! s1 s2)))
            (emmu-seq-release-all! s1)
            (emmu-seq-release-all! s2)
            (and (fx= att 0)
                 (fx>= slot1 0) (fx>= slot2 0)
                 sole-before
                 (fx= taken 1)
                 (fx= b1 (fx+ b0 1))
                 (fx= restored 1)
                 (fx= (emmu-arena-ssm-live-slots a) 0)
                 (fx= (emmu-arena-live-blocks a) 0)))
          (emmu-arena-destroy! a)))))

  (complexity
    ;; Persistent pt-seg `emmu-seq-fork` on an already-sealed prefix is O(1) independent of prefix depth!
    (law "emmu-seq-persistent-pt-seg-fork-O1" (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (let* ((a (emmu-arena-create (fx+ n 16) 64))
               (root (emmu-seq-create a (fx+ n 16))))
          (let lp ((i 0))
            (when (fx< i n)
              (emmu-seq-append-new-block! root)
              (lp (fx+ i 1))))
          ;; Seal root's pt-seg once so subsequent forks exercise the O(1) persistent reuse path
          (let ((anchor (emmu-seq-fork root)))
            (vector a root anchor))))
      (op: (fx n)
        (let* ((root (vector-ref fx 1))
               (c (emmu-seq-fork root))
               (b (emmu-seq-block-at c (fx- n 1))))
          (emmu-seq-release-all! c)
          b))))

  (benchmarks
    (benchmark "emmu-seq-o1-fork-and-release-hot" (spec)
      (iters: 3000)
      (warmup: 200)
      (samples: 3)
      (setup: ()
        (let* ((a (emmu-arena-create 64 256))
               (root (emmu-seq-create a 32)))
          (emmu-seq-append-new-block! root)
          (emmu-seq-append-new-block! root)
          (let ((anchor (emmu-seq-fork root)))
            (vector a root anchor))))
      (op: (fx)
        (let* ((root (vector-ref fx 1))
               (c (emmu-seq-fork root))
               (b (emmu-seq-block-at c 0)))
          (emmu-seq-release-all! c)
          b)))))

(define-algorithm-test-suite wave-twentythree-emmu-slab-arena-spec-pbt-test
  "Ceiling XLI Std.Testing: EMMU Slab Arena COW Lifecycle, SSM Sole-Borrow & O-const Fork"
  WaveTwentyThreeEmmuSlabArenaSpec.)

;; ============================================================================
;; Suite 2: Deterministic Adversarial Red-Team Tests (M40a-M40e)
;; ============================================================================

(def wave-twentythree-emmu-slab-arena-adversarial-test
  (test-suite "Wave-Twenty-Three EMMU Slab Arena COW & SSM Borrow Adversarial Tests"

    ;; M40a: Exact-once atomic destroy, closed-arena I/O/bounds rejection & alloc zero-fill rollback.
    (test-case "M40a: exact-once destroy, closed I/O rejection, bounds check & alloc write-fail rollback"
      (let* ((free-count (make-atomic-fxbox 0))
             (a (emmu-arena-create 8 128))
             (bid (emmu-slab-alloc! a))
             (small-buf (make-u8vector 16 0)))
        (set! (emmu-slab-arena-c-view a) 'mock-view)
        (set! (emmu-slab-arena-c-view-free-fn a)
              (lambda (_v) (atomic-fxbox-fetch-add! free-count 1 (memory-order acquire-release))))
        (check (emmu-arena-open? a) => #t)
        ;; Out-of-bounds buffer slice must fail cleanly with -1
        (check (emmu-slab-read-bytes! a bid small-buf 0 128) => -1)
        (check (emmu-slab-write-bytes! a bid small-buf -1 8) => -1)
        (check (emmu-slab-write-bytes! a bid small-buf 10 8) => -1)
        (check (emmu-slab-write-bytes! a bid small-buf 0 16) => 0)
        ;; Double destroy calls c-view-free-fn exact-once
        (emmu-arena-destroy! a)
        (emmu-arena-destroy! a)
        (check (emmu-arena-open? a) => #f)
        (check (atomic-fxbox-ref free-count (memory-order acquire)) => 1)
        ;; Post-close ops fail cleanly without crashing on `#f` slab-u8
        (check (emmu-slab-alloc! a) => -1)
        (check (emmu-slab-retain! a bid) => -1)
        (check (emmu-slab-retain-if-live-gen! a bid 1) => 0)
        (check (emmu-slab-read-bytes! a bid small-buf 0 16) => -1)
        (check (emmu-slab-write-bytes! a bid small-buf 0 16) => -1)
        (check (emmu-slab-copy-block! a bid bid) => -1)
        (check (emmu-seq-create a 4) => #f))
      ;; Fault-injected zero-fill failure on alloc must roll back block with 0 leak!
      (let* ((fops (%make-fault-arena-ops 0 -1))
             (fa (emmu-arena-create 4 64 fops)))
        (unwind-protect
          (begin
            (check (emmu-slab-alloc! fa) => -1)
            (check (emmu-arena-live-blocks fa) => 0)
            ;; Next alloc succeeds (call index 1)
            (let ((b (emmu-slab-alloc! fa)))
              (check (fx>= b 0) => #t)
              (check (emmu-arena-live-blocks fa) => 1)
              (emmu-slab-release! fa b)
              (check (emmu-arena-live-blocks fa) => 0)))
          (emmu-arena-destroy! fa)))
      ;; Excessive arena size (> +slab-arena-max-bytes+) rejected
      (check (emmu-arena-create 1048576 16384) => #f))

    ;; M40b: Self-adopt rejection, released-endpoint adopt rejection & exact-once seq release.
    (test-case "M40b: adopt rejects self and released endpoints with zero block leak"
      (let* ((a (emmu-arena-create 16 64))
             (s1 (emmu-seq-create a 8))
             (s2 (emmu-seq-create a 8))
             (c-freed (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            (emmu-seq-append-new-block! s1)
            (emmu-seq-append-new-block! s1)
            (emmu-seq-append-new-block! s2)
            (set! (emmu-seq-c-handle s2) 'h)
            (set! (emmu-seq-c-free-fn s2)
                  (lambda (_x) (atomic-fxbox-fetch-add! c-freed 1 (memory-order acquire-release))))
            ;; Self-adopt must fail and preserve s1 intact!
            (check (emmu-seq-adopt! s1 s1) => 0)
            (check (emmu-seq-block-count s1) => 2)
            (check (emmu-arena-live-blocks a) => 3)
            ;; Release s2 exact-once
            (check (emmu-seq-release-all! s2) => 1)
            (check (emmu-seq-release-all! s2) => 0)
            (check (atomic-fxbox-ref c-freed (memory-order acquire)) => 1)
            ;; Adopting released s2 into live s1 must be rejected (0 leak!)
            (check (emmu-seq-adopt! s1 s2) => 0)
            (check (emmu-seq-block-count s1) => 2)
            (check (emmu-arena-live-blocks a) => 2)
            ;; Adopting live s1 into released s2 must be rejected (0 leak!)
            (check (emmu-seq-adopt! s2 s1) => 0)
            (check (emmu-seq-block-count s1) => 2)
            (check (emmu-arena-live-blocks a) => 2)
            ;; Forking a released sequence returns #f
            (check (emmu-seq-fork s2) => #f)
            (check (emmu-seq-fork-prefix s2 1) => #f)
            (emmu-seq-release-all! s1)
            (check (emmu-arena-live-blocks a) => 0))
          (emmu-arena-destroy! a))))

    ;; M40c: COW copy-failure rollback & grow OOM rollback leave zero leaked blocks & sibling intact.
    (test-case "M40c: COW copy failure and partial grow OOM roll back cleanly"
      ;; 1) Fault-injected memcpy failure during COW ensure-writable-block!
      (let* ((fops (%make-fault-arena-ops -1 0))
             (a (emmu-arena-create 8 64 fops))
             (root (emmu-seq-create a 4)))
        (unwind-protect
          (let* ((b0 (emmu-seq-append-new-block! root))
                 (pat (make-u8vector 64 77))
                 (rd (make-u8vector 64 0)))
            (emmu-slab-write-bytes! a b0 pat 0 64)
            (let ((child (emmu-seq-fork root)))
              ;; First COW hits fault-injected memcpy #0 -> must fail & roll back new-bid!
              (check (emmu-seq-ensure-writable-block! child 0) => -1)
              (check (emmu-arena-live-blocks a) => 1)
              (check (emmu-seq-block-at child 0) => b0)
              (emmu-slab-read-bytes! a b0 rd 0 64)
              (check (equal? rd pat) => #t)
              ;; Second COW succeeds (memcpy #1)
              (let ((b1 (emmu-seq-ensure-writable-block! child 0)))
                (check (and (fx>= b1 0) (not (fx= b1 b0))) => #t)
                (check (emmu-arena-live-blocks a) => 2))
              (emmu-seq-release-all! child)
              (emmu-seq-release-all! root)
              (check (emmu-arena-live-blocks a) => 0)))
          (emmu-arena-destroy! a)))
      ;; 2) Partial grow OOM in ensure-writable-block! rolls back partially allocated blocks
      (let* ((a (emmu-arena-create 2 64))
             (seq (emmu-seq-create a 8)))
        (unwind-protect
          (begin
            (check (fx>= (emmu-seq-append-new-block! seq) 0) => #t)
            (check (emmu-arena-live-blocks a) => 1)
            ;; Asking for blk-idx=4 needs 4 more blocks, arena only has 1 free -> full rollback!
            (check (emmu-seq-ensure-writable-block! seq 4) => -1)
            (check (emmu-seq-block-count seq) => 1)
            (check (emmu-arena-live-blocks a) => 1)
            (emmu-seq-release-all! seq)
            (check (emmu-arena-live-blocks a) => 0))
          (emmu-arena-destroy! a))))

    ;; M40d: SSM self-transfer, cross-arena mismatch, shared-slot & released-seq rejection.
    (test-case "M40d: SSM sole-owner borrow rejects self, cross-arena, shared, and released seqs"
      (let ((a1 (emmu-arena-create 8 64))
            (a2 (emmu-arena-create 8 64)))
        (unwind-protect
          (begin
            (check (emmu-arena-attach-ssm-pool! a1 4 64) => 0)
            (check (emmu-arena-attach-ssm-pool! a2 4 64) => 0)
            (let* ((s1 (emmu-seq-create a1 4))
                   (s2 (emmu-seq-create a1 4))
                   (s-other (emmu-seq-create a2 4))
                   (slot1 (emmu-seq-ensure-writable-ssm-slot! s1)))
              (check (fx>= slot1 0) => #t)
              ;; Re-attaching SSM pool while live slots > 0 must be rejected!
              (check (emmu-arena-attach-ssm-pool! a1 8 64) => -1)
              ;; Self-take & self-restore must be rejected and preserve slot1!
              (check (emmu-seq-take-sole-ssm-slot! s1 s1) => 0)
              (check (emmu-seq-restore-ssm-slot! s1 s1) => 0)
              (check (emmu-arena-ssm-live-slots a1) => 1)
              ;; Cross-arena take & restore must be rejected!
              (check (emmu-seq-take-sole-ssm-slot! s-other s1) => 0)
              (check (emmu-seq-restore-ssm-slot! s-other s1) => 0)
              ;; Shared SSM slot (after fork, rc == 2) cannot be sole-taken!
              (let ((forked (emmu-seq-fork s1)))
                (check (emmu-seq-ssm-is-sole-owner s1) => #f)
                (check (emmu-seq-take-sole-ssm-slot! s2 s1) => 0)
                (emmu-seq-release-all! forked))
              ;; Now rc == 1 again; releasing s2 prevents taking into released dst!
              (emmu-seq-release-all! s2)
              (check (emmu-seq-take-sole-ssm-slot! s2 s1) => 0)
              (check (emmu-arena-ssm-live-slots a1) => 1)
              (emmu-seq-release-all! s1)
              (emmu-seq-release-all! s-other)
              (check (emmu-arena-ssm-live-slots a1) => 0)
              ;; Now live slots == 0 -> re-attach succeeds cleanly!
              (check (emmu-arena-attach-ssm-pool! a1 6 64) => 0)
              (check (emmu-arena-ssm-capacity a1) => 6)))
          (emmu-arena-destroy! a1)
          (emmu-arena-destroy! a2))))

    ;; M40e: Validated `assemble-from-blocks` (OOB, dead, duplicate-bid) + ADR-0203 `EmmuSlabArenaEngine.`.
    (test-case "M40e: validated assemble-from-blocks & ADR-0203 EmmuSlabArenaEngine. CLOS-MOP"
      (let ((a (emmu-arena-create 8 64)))
        (unwind-protect
          (let* ((b0 (emmu-slab-alloc! a))
                 (b1 (emmu-slab-alloc! a))
                 ;; Malicious array: [b0, b0 (duplicate with rc=1!), b1 (trailing valid)]
                 (dup-arr (s32vector b0 b0 b1))
                 (seq (emmu-seq-assemble-from-blocks a 4 dup-arr 3)))
            ;; Prefix stops before duplicate b0 -> seq owns only [b0]; trailing b1 released cleanly!
            (check (emmu-seq? seq) => #t)
            (check (emmu-seq-block-count seq) => 1)
            (check (emmu-seq-block-at seq 0) => b0)
            (check (emmu-slab-refcount a b0) => 1)
            (check (emmu-slab-refcount a b1) => 0)
            (check (emmu-arena-live-blocks a) => 1)
            (emmu-seq-release-all! seq)
            (check (emmu-arena-live-blocks a) => 0)
            ;; Out-of-range or dead block at index 0 returns #f cleanly
            (check (emmu-seq-assemble-from-blocks a 4 (s32vector 99 0) 2) => #f)
            (check (emmu-seq-assemble-from-blocks a 4 (s32vector b0) 1) => #f))
          (emmu-arena-destroy! a)))
      ;; ADR-0203 defmethod/tracked CLOS-MOP checks
      (check (engine-contract-admissible?
              EmmuSlabArenaEngine.
              '((max-blocks . 64) (bytes-per-block . 4096)
                (arena-open? . #t) (atomic-cow-enabled? . #t)))
             => #t)
      (check (engine-contract-admissible?
              EmmuSlabArenaEngine.
              '((max-blocks . 64) (bytes-per-block . 4096) (arena-open? . #f)))
             => #f)
      (let ((caps (engine-capabilities EmmuSlabArenaEngine.))
            (pb   (engine-specialize EmmuSlabArenaEngine. EpistemicServingRegime.))
            (cn   (engine-specialize EmmuSlabArenaEngine. ColdNoveltyServingRegime.)))
        (check (and (memq 'exact-once-atomic-arena-destroy caps)
                    (memq 'lock-atomic-cow-copy-rollback caps)
                    (memq 'race-free-ssm-sole-owner-borrow caps) #t)
               => #t)
        (check (cdr (assq 'strategy pb)) => 'persistent-pt-seg-cow-slab-arena)
        (check (cdr (assq 'atomic-cow? cn)) => #t)))))
