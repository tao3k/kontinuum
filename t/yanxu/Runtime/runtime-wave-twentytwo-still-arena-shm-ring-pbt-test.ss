;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XL (Wave-Twenty-Two) Hygienic `Std.Testing` Specification Suite:
;;; Still-Arena Pin-Safe Lifecycle, Exception-Safe Lock/Flock/FD Reclamation,
;;; 32-Bit Synthetic Address Isolation, Checked SHM Slab-Ring Transactions &
;;; ADR-0203 `StillArenaEngine.` CLOS-MOP (Defects M39a-M39e).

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
        :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops)

(export wave-twentytwo-still-arena-spec-pbt-test
        wave-twentytwo-still-arena-and-shm-ring-adversarial-test)

(def (%temp-shm-path tag)
  (string-append "/tmp/kont-w-twentytwo-" tag "-"
                 (number->string (##os-getpid)) "-"
                 (number->string (random-integer 1000000000)) ".shm"))

(def (%make-fault-ops fail-on-call-idx)
  (let ((calls (make-atomic-fxbox 0)))
    (make-shm-mmap-ops
      still-arena-open
      still-arena-close
      still-arena-atomic-u64
      (lambda (addr off u8v u8off len dir)
        (let ((n (atomic-fxbox-fetch-add! calls 1 (memory-order acquire-release))))
          (if (fx= n fail-on-call-idx)
            0
            (still-arena-copy-u8 addr off u8v u8off len dir))))
      still-arena-memcpy-addr)))

;; ============================================================================
;; Suite 1: Declarative `Std.Testing` Spec (PBT + O-const Complexity + Hot Bench)
;; ============================================================================

(define-algorithm-spec WaveTwentyTwoStillArenaSpec. [AlgorithmVerificationSpec.]
  (engine: StillArenaEngine.)
  (feature: 'still-arena-ops)
  (zero-ulp?: #t)

  (properties
    ;; M39a+M39c: Random offset/value roundtrips & exact-once close preserve isolation and zero UAF.
    (property "mem-arena-roundtrip-exact-once-close-and-zero-uaf" (spec)
      (trials: 32)
      (seed: 40001)
      ((off (gen-fixnum-range 0 2000))
       (val (gen-fixnum-range 1 1000000)))
      (let* ((base-live (still-arena-live-count))
             (out (make-u64vector 2 0))
             (ok (still-arena-open "" 16384 2 out))
             (addr (u64vector-ref out 0))
             (sz (u64vector-ref out 1))
             (aoff (fx* off 8))
             (src (make-u8vector 16 (fxand val #xFF)))
             (dst (make-u8vector 16 0)))
        (let ((res
                (and (fx= ok 1)
                     (> addr 0)
                     (= sz 16384)
                     (still-arena-slot-open? addr)
                     (fx= (still-arena-live-count) (fx+ base-live 1))
                     (= (still-arena-atomic-u64 addr aoff 1 0 val) val)
                     (= (still-arena-atomic-u64 addr aoff 2 val (fx+ val 7)) val)
                     (= (still-arena-atomic-u64 addr aoff 3 0 3) (fx+ val 7))
                     (= (still-arena-atomic-u64 addr aoff 0 0 0) (fx+ val 10))
                     (fx= (still-arena-copy-u8 addr 16300 src 0 16 0) 1)
                     (fx= (still-arena-copy-u8 addr 16300 dst 0 16 1) 1)
                     (equal? dst src))))
          (still-arena-close addr sz "" 0)
          (still-arena-close addr sz "" 0)
          (and res
               (not (still-arena-slot-open? addr))
               (fx= (still-arena-live-count) base-live)
               (= (still-arena-atomic-u64 addr aoff 0 0 0) 0)
               (fx= (still-arena-copy-u8 addr 16300 dst 0 16 1) 0)
               (fx= (still-arena-copy-u8 addr 16300 dst 0 0 1) 0)
               (fx= (still-arena-memcpy-addr addr addr 8) 0)))))

    ;; M39d: Random SHM slab-ring seal/pin/verify/recycle cycles maintain exact stats & 0-ULP digest.
    (property "shm-ring-seal-pin-verify-and-recycle-conservation" (spec)
      (trials: 16)
      (seed: 40002)
      ((seed-byte (gen-fixnum-range 1 250))
       (blen (gen-fixnum-range 16 512)))
      (let* ((base-live (still-arena-live-count))
             (path (%temp-shm-path "pbt-ring"))
             (h (shm-engine-open! %still-shm-mmap-ops path 5 4 1024 #t)))
        (unwind-protect
          (and h
               (let-values (((sl ep) (shm-engine-acquire-write! h)))
                 (let* ((dig (and sl (shm-engine-fill-seal! h sl ep seed-byte blen 1 0 #t)))
                        (dst (make-u8vector blen 0)))
                   (and sl dig
                        (shm-engine-try-pin! h sl ep)
                        (fx= (shm-engine-read-copy! h sl ep dst blen) blen)
                        (shm-engine-verify-digest64? h sl ep dig #t)
                        (shm-engine-unpin! h sl +shm-unpin-recycle+)
                        (let ((st (shm-engine-stats h)))
                          (and (= (cdr (assq 'published st)) 1)
                               (= (cdr (assq 'recycled st)) 1)
                               (fx= (cdr (assq 'active-sealed st)) 0)
                               (fx= (cdr (assq 'total-pins st)) 0)))))))
          (when h (shm-engine-close! h #t)))
        (and (not (file-exists? path))
             (fx= (still-arena-live-count) base-live)))))

  (complexity
    (law "still-arena-atomic-and-copy-O1" (spec)
      (class: 'O-const)
      (sizes: (16384 65536 262144 1048576))
      (setup: (n)
        (let ((out (make-u64vector 2 0))
              (src (make-u8vector 64 #x2A)))
          (still-arena-open "" n 2 out)
          (vector (u64vector-ref out 0) src)))
      (op: (fx n)
        (let ((addr (vector-ref fx 0))
              (src  (vector-ref fx 1)))
          (still-arena-atomic-u64 addr 0 3 0 1)
          (still-arena-copy-u8 addr 64 src 0 64 0)))))

  (benchmarks
    (benchmark "still-arena-atomic-cas-and-copy-hot" (spec)
      (iters: 3000)
      (warmup: 300)
      (samples: 5)
      (setup: ()
        (let ((out (make-u64vector 2 0))
              (src (make-u8vector 64 #x77))
              (dst (make-u8vector 64 0)))
          (still-arena-open "" 65536 2 out)
          (vector (u64vector-ref out 0) src dst)))
      (op: (fx)
        (let ((addr (vector-ref fx 0))
              (src  (vector-ref fx 1))
              (dst  (vector-ref fx 2)))
          (still-arena-atomic-u64 addr 0 3 0 1)
          (still-arena-copy-u8 addr 64 src 0 64 0)
          (still-arena-copy-u8 addr 64 dst 0 64 1))))))

(define-algorithm-test-suite wave-twentytwo-still-arena-spec-pbt-test
  "Ceiling XL Std.Testing: Still-Arena Lifecycle, SHM Ring Conservation & O-const Ops"
  WaveTwentyTwoStillArenaSpec.)

;; ============================================================================
;; Suite 2: Deterministic Adversarial Tests (M39a-M39e)
;; ============================================================================

(def wave-twentytwo-still-arena-and-shm-ring-adversarial-test
  (test-suite "Wave-Twenty-Two Ceiling XL: Adversarial M39a-M39e Verification"

    (test-case "M39c: Rejects >=4GiB arena sizes, unknown modes, and preserves strict cross-arena isolation"
      (let* ((base-live (still-arena-live-count))
             (out-a (make-u64vector 2 0))
             (out-b (make-u64vector 2 0))
             (out-bad (make-u64vector 2 0))
             (oversize (+ +arena-max-bytes+ 16384)))
        (check (still-arena-open "" oversize 2 out-bad) => 0)
        (check (still-arena-open "" -16 2 out-bad) => 0)
        (check (still-arena-open "/tmp/unused.shm" 16384 9 out-bad) => 0)
        (check (still-arena-open (%temp-shm-path "over") oversize 1 out-bad) => 0)
        (check (still-arena-live-count) => base-live)
        (check (still-arena-open "" 16384 2 out-a) => 1)
        (check (still-arena-open "" 16384 2 out-b) => 1)
        (let ((addr-a (u64vector-ref out-a 0))
              (addr-b (u64vector-ref out-b 0)))
          (unwind-protect
            (begin
              (check (still-arena-atomic-u64 addr-a 16376 1 0 #x1122334455667788) => #x1122334455667788)
              (check (still-arena-atomic-u64 addr-b 0 1 0 #xAABBCCDDEEFF0011) => #xAABBCCDDEEFF0011)
              ;; Out-of-bounds offset on A must fail cleanly and never wrap into B
              (check (still-arena-atomic-u64 addr-a 16384 1 0 #xDEAD) => 0)
              (check (still-arena-copy-u8 addr-a 16380 (make-u8vector 8 7) 0 8 0) => 0)
              (check (still-arena-atomic-u64 addr-a -8 0 0 0) => 0)
              (check (still-arena-memcpy-addr (+ addr-b 64) (+ addr-a 16376) 8) => 1)
              (check (still-arena-atomic-u64 addr-b 0 0 0 0) => #xAABBCCDDEEFF0011)
              (check (still-arena-atomic-u64 addr-b 64 0 0 0) => #x1122334455667788))
            (begin
              (still-arena-close addr-a 16384 "" 0)
              (still-arena-close addr-b 16384 "" 0))))
        (check (still-arena-live-count) => base-live)))

    (test-case "M39b/M39d: File-backed flocked arena roundtrip, bad-path rollback & double-close"
      (let* ((base-live (still-arena-live-count))
             (bad-out (make-u64vector 2 0))
             (path (%temp-shm-path "file-rt"))
             (out (make-u64vector 2 0)))
        (check (still-arena-open "/nonexistent-dir-kontinuum/x.shm" 16384 1 bad-out) => 0)
        (check (still-arena-open path 16384 1 out) => 1)
        (let ((addr (u64vector-ref out 0))
              (src (u8vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16))
              (dst (make-u8vector 16 0))
              (chk (make-u8vector 8 0)))
          (unwind-protect
            (begin
              (check (still-arena-atomic-u64 addr 0 1 0 777) => 777)
              (check (still-arena-atomic-u64 addr 0 2 777 888) => 777)
              (check (still-arena-atomic-u64 addr 0 0 0 0) => 888)
              (check (still-arena-copy-u8 addr 128 src 0 16 0) => 1)
              (check (still-arena-copy-u8 addr 128 dst 0 16 1) => 1)
              (check dst => src)
              (check (still-arena-copy-u8 addr 256 #f #x5A 8 2) => 1)
              (check (still-arena-copy-u8 addr 256 chk 0 8 1) => 1)
              (check (u8vector-ref chk 0) => #x5A)
              (check (u8vector-ref chk 7) => #x5A))
            (begin
              (still-arena-close addr 16384 path 1)
              (still-arena-close addr 16384 path 1))))
        (check (file-exists? path) => #f)
        (check (still-arena-live-count) => base-live)))

    (test-case "M39d: ShmSlabRing rejects closed handles, corrupt header doff, failed copy seals & aborts failed batch"
      (let* ((base-live (still-arena-live-count))
             (path (%temp-shm-path "ring-adv"))
             (h (shm-engine-open! %still-shm-mmap-ops path 7 4 4096 #t)))
        (check (if h #t #f) => #t)
        ;; Valid attach passes
        (let ((h-att (shm-engine-open! %still-shm-mmap-ops path 7 4 4096 #f)))
          (check (if h-att #t #f) => #t)
          (check (shm-engine-n-slots h-att) => 4)
          (shm-engine-close! h-att #f))
        ;; Corrupt header data-offset (off=24) to 0 -> attach MUST reject!
        (still-arena-atomic-u64 (shm-ring-handle-base-addr h) 24 1 0 0)
        (check (shm-engine-open! %still-shm-mmap-ops path 7 4 4096 #f) => #f)
        ;; Close handle -> every post-close op MUST reject cleanly!
        (shm-engine-close! h #t)
        (let-values (((sl2 _ep2) (shm-engine-acquire-write! h)))
          (check sl2 => #f))
        (check (shm-engine-try-pin! h 0 1) => #f)
        (check (shm-engine-read-copy! h 0 1 (make-u8vector 16 0) 16) => -1)
        (check (shm-engine-fill-batch! h 2 1 16 1 0 #t (make-u64vector 8 0)) => #f)
        (check (shm-engine-consume-batch! h 2 (make-u64vector 8 0) #t +shm-unpin-recycle+) => 0)
        ;; Fault-injected copy failure on batch index 2 -> returns #f AND aborts slots 2 & 3 back to FREE
        (let* ((f-path (%temp-shm-path "ring-fault"))
               (f-ops (%make-fault-ops 2))
               (fh (shm-engine-open! f-ops f-path 9 4 1024 #t))
               (batch-out (make-u64vector 16 0)))
          (unwind-protect
            (begin
              (check (if fh #t #f) => #t)
              (check (shm-engine-fill-batch! fh 4 10 64 1 0 #t batch-out) => #f)
              ;; Exactly 2 slots were sealed (0 & 1), so 2 slots MUST be FREE (0 leaked WRITING!)
              (let-values (((a1 ep1) (shm-engine-acquire-write! fh))
                           ((a2 ep2) (shm-engine-acquire-write! fh))
                           ((a3 _ep3) (shm-engine-acquire-write! fh)))
                (check (if a1 #t #f) => #t)
                (check (if a2 #t #f) => #t)
                (check a3 => #f)
                (check (shm-engine-abort-write! fh a1 ep1) => #t)
                (check (shm-engine-abort-write! fh a2 ep2) => #t)))
            (when fh (shm-engine-close! fh #t))))
        (check (still-arena-live-count) => base-live)))

    (test-case "M39e: ADR-0203 defmethod/tracked StillArenaEngine. CLOS-MOP"
      (let ((caps (engine-capabilities StillArenaEngine.))
            (pb (engine-specialize StillArenaEngine. EpistemicServingRegime.))
            (cn (engine-specialize StillArenaEngine. ColdNoveltyServingRegime.)))
        (check (engine-contract-admissible?
                 StillArenaEngine.
                 '((arena-bytes . 65536) (arena-open? . #t) (unwind-protected? . #t)))
               => #t)
        (check (engine-contract-admissible?
                 StillArenaEngine.
                 `((arena-bytes . ,(+ +arena-max-bytes+ 16384))
                   (arena-open? . #t) (unwind-protected? . #t)))
               => #f)
        (check (engine-contract-admissible?
                 StillArenaEngine.
                 '((arena-bytes . 16384) (arena-open? . #f) (unwind-protected? . #t)))
               => #f)
        (check (if (memq 'exact-once-cas-arena-close caps) #t #f) => #t)
        (check (if (memq 'bounded-synthetic-address-isolation caps) #t #f) => #t)
        (check (cdr (assq 'strategy pb)) => 'still-heap-zero-syscall-arena)
        (check (cdr (assq 'strategy cn)) => 'still-heap-zero-syscall-arena)))))
