;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/t/yanxu/Runtime/emmu-kv-tier-dram-bank-offload-restore-pbt-test`
;;; Target Runtime Module: `:tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank`
;;;
;;; Feature Verification Scope:
;;;   Hygienic `Std.Testing` Specification, Property-Based, Complexity, Hot-Path
;;;   Benchmark & Deterministic Adversarial Suite for the Pure-Scheme Tier-2
;;;   Host-DRAM Reusable Slab Bank, COW HBM Mirror Deduplication, Reconvergent
;;;   Restore, Sliced Offload/Restore Return Contracts & Tracked CLOS-MOP Engine.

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
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank)

(export emmu-kv-tier-dram-bank-spec-pbt-test
        emmu-kv-tier-dram-bank-adversarial-test)

;; Fault-injecting `shm-mmap-ops` normalized to `emmu-slab-arena`'s `0 | -1` convention.
;; When `fail-dir` matches (`+dir-from-mmap+` for reads, `+dir-to-mmap+` for writes)
;; on the `fail-at`-th transfer in that direction, returns `-1` to exercise rollback paths.
(def (%make-fault-dram-arena-ops fail-dir fail-at)
  (let ((dir-calls (make-atomic-fxbox 0)))
    (make-shm-mmap-ops
      (lambda (path sz mode out-u64)
        (if (fx= (still-arena-open path sz mode out-u64) 1) 0 -1))
      (lambda (addr sz)
        (still-arena-close addr sz "" 0))
      still-arena-atomic-u64
      (lambda (addr u8v u8off len dir)
        (let ((hit? (and (fx>= fail-at 0)
                         (fx= dir fail-dir)
                         (fx= (atomic-fxbox-fetch-add! dir-calls 1 (memory-order acquire-release))
                              fail-at))))
          (if hit?
            -1
            (if (fx= (still-arena-copy-u8 addr 0 u8v u8off len dir) 1) 0 -1))))
      (lambda (dst src len)
        (if (fx= (still-arena-memcpy-addr dst src len) 1) 0 -1)))))

(def (%fill-seq-pattern! (a : emmu-slab-arena) (seq : emmu-seq) (nb : :fixnum)
                         (bpb : :fixnum) (seed : :fixnum))
  (let ((buf (make-u8vector bpb 0)))
    (let lp ((i 0))
      (when (fx< i nb)
        (let ((bid (emmu-seq-append-new-block! seq))
              (pat (fxmodulo (fx+ seed (fx* i 17)) 251)))
          (u8vector-fill! buf pat)
          (emmu-slab-write-bytes! a bid buf 0 bpb))
        (lp (fx+ i 1))))))

(def (%verify-seq-pattern? (a : emmu-slab-arena) (seq : emmu-seq) (nb : :fixnum)
                           (bpb : :fixnum) (seed : :fixnum))
  (let ((buf (make-u8vector bpb 0)))
    (and (fx= (emmu-seq-block-count seq) nb)
         (let lp ((i 0))
           (if (fx>= i nb)
             #t
             (let ((bid (emmu-seq-block-at seq i))
                   (pat (fxmodulo (fx+ seed (fx* i 17)) 251)))
               (and (fx>= bid 0)
                    (fx>= (emmu-slab-read-bytes! a bid buf 0 bpb) 0)
                    (fx= (u8vector-ref buf 0) pat)
                    (fx= (u8vector-ref buf (fx- bpb 1)) pat)
                    (lp (fx+ i 1)))))))))

(def (%bank-conserved? (a : emmu-slab-arena))
  (fx= (emmu-arena-dram-pool-alloc-blocks a)
       (fx+ (emmu-arena-dram-live-blocks a)
            (emmu-arena-dram-pool-free-blocks a))))

;; ============================================================================
;; Suite 1: Declarative `Std.Testing` Spec (PBT + O-const Complexity + Hot Bench)
;; ============================================================================

(define-algorithm-spec EmmuKvTierDramBankSpec. [AlgorithmVerificationSpec.]
  (engine: EmmuKvTierDramBankEngine.)
  (feature: 'emmu-kv-tier-dram-bank)
  (zero-ulp?: #t)

  (properties
    ;; Random multi-block COW-dedup offload, reconvergent restore, destroy & shrink conservation.
    (property "cow-dedup-offload-restore-reconverge-and-pool-conservation" (spec)
      (trials: 28)
      (seed: 42001)
      ((nb     (gen-fixnum-range 2 6))
       (seed   (gen-fixnum-range 1 200))
       (newcap (gen-fixnum-range 0 4)))
      (let* ((bpb 128)
             (a (emmu-arena-create 32 bpb))
             (s1 (emmu-seq-create a 8)))
        (unwind-protect
          (begin
            (emmu-arena-dram-set-pool-config! a 8 2)
            (%fill-seq-pattern! a s1 nb bpb seed)
            (let* ((s2 (emmu-seq-fork s1))
                   (off1 (emmu-seq-offload-to-dram s1))
                   (off2 (emmu-seq-offload-to-dram s2)))
              (and (dram-offload-seq? off1)
                   (dram-offload-seq? off2)
                   (fx= (emmu-arena-live-blocks a) 0)
                   (fx= (emmu-arena-dram-live-blocks a) nb)
                   (fx>= (emmu-arena-dram-dedup-offload-hits a) nb)
                   (fx= (emmu-arena-dram-mirror-entries a) nb)
                   (%bank-conserved? a)
                   (let* ((r1 (emmu-seq-restore-from-dram a off1))
                          ;; After r1 restores & rotates mirror keys, r2 reconverges 100%!
                          (r2 (emmu-seq-restore-from-dram a off2)))
                     (let ((ok (and (emmu-seq? r1)
                                    (emmu-seq? r2)
                                    (%verify-seq-pattern? a r1 nb bpb seed)
                                    (%verify-seq-pattern? a r2 nb bpb seed)
                                    (fx= (emmu-arena-dram-mirror-entries a) nb)
                                    (fx>= (emmu-arena-dram-reconverge-restore-hits a) nb)
                                    (%bank-conserved? a))))
                       (when r1 (emmu-seq-release-all! r1))
                       (when r2 (emmu-seq-release-all! r2))
                       (emmu-offload-seq-destroy! off1)
                       (emmu-offload-seq-destroy! off2)
                       (emmu-arena-dram-set-pool-config! a newcap 0)
                       (and ok
                            (fx= (emmu-arena-live-blocks a) 0)
                            (fx= (emmu-arena-dram-live-blocks a) 0)
                            (fx= (emmu-arena-dram-mirror-entries a) 0)
                            (fx<= (emmu-arena-dram-pool-free-blocks a) newcap)
                            (%bank-conserved? a)))))))
          (emmu-arena-destroy! a))))

    ;; Multi-block sliced offload + sliced restore with SSM snapshot parity.
    (property "sliced-offload-and-sliced-restore-with-ssm-parity" (spec)
      (trials: 24)
      (seed: 42002)
      ((nb       (gen-fixnum-range 2 6))
       (slice-sz (gen-fixnum-range 1 3))
       (seed     (gen-fixnum-range 5 220)))
      (let* ((bpb 128)
             (a (emmu-arena-create 24 bpb))
             (s0 (emmu-seq-create a 8))
             (ssm-w (make-u8vector 64 (fxmodulo seed 251)))
             (ssm-r (make-u8vector 64 0)))
        (unwind-protect
          (begin
            (emmu-arena-attach-ssm-pool! a 8 64)
            (let ((sp (emmu-slab-arena-ssm-pool a)))
              (%fill-seq-pattern! a s0 nb bpb seed)
              (let ((sid (emmu-seq-ensure-writable-ssm-slot! s0)))
                (emmu-slab-write-bytes! sp sid ssm-w 0 64))
              (let ((off (emmu-seq-offload-begin s0)))
                (let copy-lp ((pos 0) (copy-ok? #t))
                  (if (or (not copy-ok?) (fx>= pos nb))
                    (let ((crc (and copy-ok? (emmu-seq-offload-commit! off s0))))
                      (and (fx= crc 1)
                           (emmu-seq-released? s0)
                           (fx= (emmu-arena-live-blocks a) 0)
                           (fx= (emmu-arena-ssm-live-slots a) 0)
                           (let ((rseq (emmu-seq-reserve-for-restore a off nb)))
                             (and (emmu-seq? rseq)
                                  (let rlp ((rpos 0) (rok? #t))
                                    (if (or (not rok?) (fx>= rpos nb))
                                      (let* ((rsid (emmu-seq-ssm-slot-id rseq))
                                             (srd (and (fx>= rsid 0)
                                                       (fx>= (emmu-slab-read-bytes! sp rsid ssm-r 0 64) 0)))
                                             (ok (and rok?
                                                      (%verify-seq-pattern? a rseq nb bpb seed)
                                                      srd
                                                      (fx= (u8vector-ref ssm-r 0) (u8vector-ref ssm-w 0))
                                                      (fx= (u8vector-ref ssm-r 63) (u8vector-ref ssm-w 63)))))
                                        (emmu-seq-release-all! rseq)
                                        (emmu-offload-seq-destroy! off)
                                        (and ok
                                             (fx= (emmu-arena-live-blocks a) 0)
                                             (fx= (emmu-arena-ssm-live-slots a) 0)
                                             (fx= (emmu-arena-dram-live-blocks a) 0)
                                             (fx= (emmu-arena-dram-mirror-entries a) 0)
                                             (%bank-conserved? a)))
                                      (let ((rc (emmu-seq-copy-dram-slice! rseq off rpos slice-sz)))
                                        (rlp (fx+ rpos slice-sz) (and rok? (fx= rc 1))))))))))
                    (let ((rc (emmu-seq-offload-copy-slice! off s0 pos slice-sz)))
                      (copy-lp (fx+ pos slice-sz) (and copy-ok? (fx>= rc 0)))))))))
          (emmu-arena-destroy! a)))))

  (complexity
    ;; O(1) pool free-count query independent of free-list depth.
    (law "dram-pool-free-count-and-alloc-query-O1" (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (let ((a (emmu-arena-create 8 64)))
          (emmu-arena-dram-set-pool-config! a (fx+ n 16) n)
          a))
      (op: (fx n)
        (fx+ (emmu-arena-dram-pool-free-blocks fx)
             (emmu-arena-dram-pool-alloc-blocks fx)))))

  (benchmarks
    ;; Pooled single-block COW offload + destroy hot-path throughput.
    (benchmark "dram-bank-pooled-offload-and-destroy-hot" (spec)
      (iters: 2000)
      (warmup: 100)
      (samples: 3)
      (setup: ()
        (let* ((a (emmu-arena-create 16 128))
               (root (emmu-seq-create a 4)))
          (emmu-arena-dram-set-pool-config! a 16 4)
          (emmu-seq-append-new-block! root)
          (cons a root)))
      (op: (fx)
        (let* ((root (cdr fx))
               (c (emmu-seq-fork root))
               (off (emmu-seq-offload-to-dram c)))
          (emmu-offload-seq-destroy! off)
          1)))))

(define-algorithm-test-suite emmu-kv-tier-dram-bank-spec-pbt-test
  "runtime/emmu-kv/tier-dram-bank declarative PBT, complexity and benchmark suite"
  EmmuKvTierDramBankSpec.)

;; ============================================================================
;; Suite 2: Deterministic Adversarial Security & Contract Regression Suite
;; ============================================================================

(def emmu-kv-tier-dram-bank-adversarial-test
  (test-suite "runtime/emmu-kv/tier-dram-bank adversarial safety and return-contract suite"

    (test-case "multi-block sliced offload commit and restore return canonical status 1/0"
      (let* ((bpb 128)
             (a (emmu-arena-create 16 bpb))
             (s (emmu-seq-create a 8)))
        (unwind-protect
          (begin
            (%fill-seq-pattern! a s 4 bpb 33)
            (let ((off (emmu-seq-offload-begin s)))
              (check (dram-offload-seq? off) => #t)
              ;; Copy in two 2-block slices -> returns copied counts >= 0.
              (check (emmu-seq-offload-copy-slice! off s 0 2) => 2)
              (check (emmu-seq-offload-copy-slice! off s 2 2) => 2)
              ;; Multi-block commit MUST return 1 (not 4!), and second commit MUST return 0!
              (check (emmu-seq-offload-commit! off s) => 1)
              (check (emmu-seq-offload-commit! off s) => 0)
              (check (emmu-seq-released? s) => #t)
              (check (emmu-arena-live-blocks a) => 0)
              ;; Multi-block sliced restore copy MUST return 1 (not 2 or 4!).
              (let ((r (emmu-seq-reserve-for-restore a off 4)))
                (check (emmu-seq? r) => #t)
                (check (emmu-seq-copy-dram-slice! r off 0 2) => 1)
                (check (emmu-seq-copy-dram-slice! r off 2 2) => 1)
                (check (%verify-seq-pattern? a r 4 bpb 33) => #t)
                ;; Negative ranges rejected cleanly.
                (check (emmu-seq-copy-dram-slice! r off -1 2) => 0)
                (check (emmu-seq-copy-dram-slice! r off 0 -1) => 0)
                (emmu-seq-release-all! r))
              ;; Destroy is idempotent and rejects subsequent slice/restore calls.
              (emmu-offload-seq-destroy! off)
              (emmu-offload-seq-destroy! off)
              (check (emmu-seq-offload-copy-slice! off s 0 1) => -1)
              (check (emmu-seq-offload-commit! off s) => 0)
              (check (emmu-seq-reserve-for-restore a off 4) => #f)
              (check (emmu-arena-dram-live-blocks a) => 0)
              (check (emmu-arena-dram-mirror-entries a) => 0)
              (check (%bank-conserved? a) => #t)))
          (emmu-arena-destroy! a))))

    (test-case "incomplete offload or HBM read fault never releases source seq or leaks DRAM buffers"
      ;; Fail on the 2nd HBM read (`+dir-from-mmap+`, index 1) during a 3-block offload.
      (let* ((bpb 128)
             (ops (%make-fault-dram-arena-ops +dir-from-mmap+ 1))
             (a (emmu-arena-create 16 bpb ops))
             (s (emmu-seq-create a 8)))
        (unwind-protect
          (begin
            (emmu-arena-dram-set-pool-config! a 4 0)
            (%fill-seq-pattern! a s 3 bpb 77)
            (let ((off (emmu-seq-offload-begin s)))
              (check (dram-offload-seq? off) => #t)
              ;; Block 0 reads OK, block 1 fails -> copy-slice returns -1 and rolls back block 1 buffer!
              (check (emmu-seq-offload-copy-slice! off s 0 3) => -1)
              ;; Pool conservation exact (`live=1`, `free=1`, `alloc=2`), mirror has only block 0!
              (check (emmu-arena-dram-live-blocks a) => 1)
              (check (emmu-arena-dram-mirror-entries a) => 1)
              (check (%bank-conserved? a) => #t)
              ;; Destroy partial offload -> 0 live DRAM blocks, 0 mirror entries, source `s` STILL ALIVE!
              (emmu-offload-seq-destroy! off)
              (check (emmu-seq-released? s) => #f)
              (check (emmu-arena-live-blocks a) => 3)
              (check (emmu-arena-dram-live-blocks a) => 0)
              (check (emmu-arena-dram-mirror-entries a) => 0)
              (check (%bank-conserved? a) => #t))
            (emmu-seq-release-all! s)
            (check (emmu-arena-live-blocks a) => 0))
          (emmu-arena-destroy! a))))

    (test-case "failed HBM write during restore rolls back reserved seq and leaves zero corrupt mirrors"
      ;; First 3 writes are `%fill-seq-pattern!`, plus 3 zero-fills on alloc -> fail on restore write!
      (let* ((bpb 128)
             ;; Count writes: 2 blocks * (1 zero-fill + 1 pattern write) = 4 writes during setup;
             ;; restore allocates 2 blocks (2 zero-fills = writes 4,5), then copy-dram-slice writes 6,7.
             ;; Fail at write #6 (`+dir-to-mmap+`).
             (ops (%make-fault-dram-arena-ops +dir-to-mmap+ 6))
             (a (emmu-arena-create 16 bpb ops))
             (s (emmu-seq-create a 4)))
        (unwind-protect
          (begin
            (%fill-seq-pattern! a s 2 bpb 91)
            (let ((off (emmu-seq-offload-to-dram s)))
              (check (dram-offload-seq? off) => #t)
              (check (emmu-arena-live-blocks a) => 0)
              ;; `emmu-seq-restore-from-dram` must fail and release the reserved HBM blocks!
              (check (emmu-seq-restore-from-dram a off 4) => #f)
              (check (emmu-arena-live-blocks a) => 0)
              (emmu-offload-seq-destroy! off)
              (check (emmu-arena-dram-live-blocks a) => 0)
              (check (emmu-arena-dram-mirror-entries a) => 0)
              (check (%bank-conserved? a) => #t)))
          (emmu-arena-destroy! a))))

    (test-case "SSM snapshot read failure and SSM restore OOM fail closed with full rollback"
      (let* ((bpb 128)
             (a (emmu-arena-create 16 bpb))
             (s (emmu-seq-create a 4))
             (ssm-buf (make-u8vector 64 42)))
        (unwind-protect
          (begin
            (emmu-arena-attach-ssm-pool! a 1 64)
            (let ((sp (emmu-slab-arena-ssm-pool a)))
              (%fill-seq-pattern! a s 2 bpb 19)
              (let ((sid (emmu-seq-ensure-writable-ssm-slot! s)))
                (emmu-slab-write-bytes! sp sid ssm-buf 0 64))
              (let ((off (emmu-seq-offload-to-dram s)))
                (check (dram-offload-seq? off) => #t)
                (check (emmu-arena-ssm-live-slots a) => 0)
                ;; Exhaust the 1-slot SSM pool so restore SSM allocation fails!
                (let ((hog (emmu-slab-alloc! sp)))
                  (check (fx>= hog 0) => #t)
                  (check (emmu-seq-reserve-for-restore a off 4) => #f)
                  ;; All HBM blocks reserved prior to SSM alloc must be rolled back!
                  (check (emmu-arena-live-blocks a) => 0)
                  (check (emmu-arena-ssm-live-slots a) => 1)
                  (emmu-slab-release! sp hog))
                ;; Once SSM pool has room again, restore succeeds cleanly!
                (let ((r (emmu-seq-restore-from-dram a off 4)))
                  (check (emmu-seq? r) => #t)
                  (check (fx>= (emmu-seq-ssm-slot-id r) 0) => #t)
                  (emmu-seq-release-all! r))
                (emmu-offload-seq-destroy! off)
                (check (emmu-arena-live-blocks a) => 0)
                (check (emmu-arena-ssm-live-slots a) => 0)
                (check (emmu-arena-dram-live-blocks a) => 0))))
          (emmu-arena-destroy! a))))

    (test-case "cross-arena restore never aliases unrelated HBM blocks or overwrites origin mirror"
      (let* ((bpb 128)
             (a1 (emmu-arena-create 8 bpb))
             (a2 (emmu-arena-create 8 bpb))
             (s1 (emmu-seq-create a1 4))
             (s2 (emmu-seq-create a2 4))
             (b-a1 (make-u8vector bpb 111))
             (b-a2 (make-u8vector bpb 222))
             (rd (make-u8vector bpb 0)))
        (unwind-protect
          (begin
            ;; Both arenas allocate bid=0 with identical gen=1 but different bytes!
            (let ((bid1 (emmu-seq-append-new-block! s1))
                  (bid2 (emmu-seq-append-new-block! s2)))
              (emmu-slab-write-bytes! a1 bid1 b-a1 0 bpb)
              (emmu-slab-write-bytes! a2 bid2 b-a2 0 bpb)
              (let ((off (emmu-seq-offload-to-dram s1)))
                (check (dram-offload-seq? off) => #t)
                ;; Estimate for a2 MUST require 1 new HBM block (no cross-arena reconverge!).
                (check (emmu-offload-seq-restore-new-hbm-blocks a2 off) => 1)
                (let ((r2 (emmu-seq-restore-from-dram a2 off 4)))
                  (check (emmu-seq? r2) => #t)
                  ;; Restored block in a2 MUST NOT alias s2's bid2!
                  (check (not (fx= (emmu-seq-block-at r2 0) bid2)) => #t)
                  ;; Verify both s2 and r2 carry their exact distinct payloads!
                  (emmu-slab-read-bytes! a2 bid2 rd 0 bpb)
                  (check (u8vector-ref rd 0) => 222)
                  (emmu-slab-read-bytes! a2 (emmu-seq-block-at r2 0) rd 0 bpb)
                  (check (u8vector-ref rd 0) => 111)
                  ;; Zero reconverge hits and a1's mirror map stayed clean!
                  (check (emmu-arena-dram-reconverge-restore-hits a1) => 0)
                  (check (emmu-arena-dram-mirror-entries a1) => 1)
                  (emmu-seq-release-all! r2))
                (emmu-offload-seq-destroy! off)
                (check (emmu-arena-dram-mirror-entries a1) => 0)))
            (emmu-seq-release-all! s2))
          (emmu-arena-destroy! a1)
          (emmu-arena-destroy! a2))))

    (test-case "pool config shrink and trim enforce O(1) free-count and exact buffer conservation"
      (let ((a (emmu-arena-create 8 128)))
        (unwind-protect
          (begin
            (emmu-arena-dram-set-pool-config! a 12 10)
            (check (emmu-arena-dram-pool-free-blocks a) => 10)
            (check (emmu-arena-dram-pool-alloc-blocks a) => 10)
            ;; Shrinking max-free-blocks immediately trims excess free buffers.
            (emmu-arena-dram-set-pool-config! a 4 0)
            (check (emmu-arena-dram-pool-free-blocks a) => 4)
            (check (emmu-arena-dram-pool-alloc-blocks a) => 4)
            ;; Trim down to 1 free block drops 3.
            (check (emmu-arena-dram-trim-pool! a 1) => 3)
            (check (emmu-arena-dram-pool-free-blocks a) => 1)
            (check (emmu-arena-dram-pool-alloc-blocks a) => 1)
            (check (%bank-conserved? a) => #t))
          (emmu-arena-destroy! a))))

    (test-case "tracked CLOS-MOP EmmuKvTierDramBankEngine contracts and specialization"
      (check (engine-contract-admissible?
               EmmuKvTierDramBankEngine.
               '((bytes-per-block . 4096) (max-free-blocks . 256)
                 (arena-open? . #t) (pin-safe-slices? . #t)))
             => #t)
      (check (engine-contract-admissible?
               EmmuKvTierDramBankEngine.
               '((bytes-per-block . 0) (max-free-blocks . 256)
                 (arena-open? . #t) (pin-safe-slices? . #t)))
             => #f)
      (let ((caps (engine-capabilities EmmuKvTierDramBankEngine.))
            (pb   (engine-specialize EmmuKvTierDramBankEngine. EpistemicServingRegime.))
            (cn   (engine-specialize EmmuKvTierDramBankEngine. ColdNoveltyServingRegime.)))
        (check (and (memq 'single-bank-serialized-init caps) #t) => #t)
        (check (and (memq 'refcount-pinned-sliced-restore caps) #t) => #t)
        (check (and (memq 'zombie-free-cow-mirror-rotation caps) #t) => #t)
        (check (and (memq 'canonical-sliced-status-contracts caps) #t) => #t)
        (check (cdr (assq 'strategy pb)) => 'cow-dedup-reconvergent-dram-bank)
        (check (cdr (assq 'strategy cn)) => 'reusable-slab-pool-dram-bank)))))
