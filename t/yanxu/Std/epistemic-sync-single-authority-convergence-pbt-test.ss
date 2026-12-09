;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Std Epistemic Sync Governor & Total Zero-Raw-Mutex Std
;;; Convergence Verification Suite
;;; (`t/yanxu/Std/epistemic-sync-single-authority-convergence-pbt-test.ss`).
;;;
;;; Verifies:
;;;   1. Declarative `Std.Testing` Property-Based Tests, O-const complexity law,
;;;      and hotpath microbenchmark via `define-algorithm-spec`.
;;;   2. Yuanxu Feature `(algorithms +epistemic-sync-governor)` contract &
;;;      tracked CLOS-MOP specialization across serving regimes.
;;;   3. All six defect closures across `std/algorithms/` and `std/contracts/`:
;;;      - Overlap actor exception isolation & monotonic once-closed latch
;;;      - Lock-free CAS seqlock writer exclusion & acquire-fenced TLB probes
;;;      - Fixed-stripe PackStore commits & lstat no-follow bounded I/O
;;;      - Residency VM non-negative offset/budget, off-lock stats & clean close
;;;      - Epistemic fabric/algebra drained exact-once close & post-close fences
;;;      - Escape-safe idempotent CLOS contract bundle activation
;;;   4. Multi-actor concurrent contention stress tests on native `:std/sync`.

(export StdEpistemicSyncConvergenceSpec.
        epistemic-sync-single-authority-pbt-test
        epistemic-sync-single-authority-redteam-and-stress-test)

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        :std/sync/mutex-guard
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop .defmethod-bundle .defgeneric .defmethod prototype)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/content-packstore
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
        :tao3k/kontinuum/std/algorithms/epistemic-sync-governor
        :tao3k/kontinuum/std/algorithms/features/epistemic-sync-governor/types
        :tao3k/kontinuum/std/algorithms/features/epistemic-sync-governor/objects
        :tao3k/kontinuum/std/algorithms/features/epistemic-sync-governor/interface)

(def (%make-temp-dir tag)
  (let ((d (string-append "/tmp/kont-std-sync-" tag "-"
                          (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000)))))))
    (create-directory* d)
    d))

(def (%write-bytes! path u8v)
  (call-with-output-file path
    (lambda (p)
      (write-subu8vector u8v 0 (u8vector-length u8v) p)
      (force-output p))))

;; ============================================================================
;; 1. Declarative Std.Testing Algorithm Verification Specification
;; ============================================================================

(define-algorithm-spec StdEpistemicSyncConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicSyncGovernorCoordinator.)
  (feature: 'epistemic-sync-governor)

  (properties
    (property "pack-read-admission-rejects-symlinks-and-oversize"
      (spec)
      (trials: 64)
      (seed: 701)
      ((byte-len (gen-fixnum-range 0 200000))
       (max-cap  (gen-fixnum-range 1 100000)))
      (and (not (std-epistemic-sync-pack-read-admitted? #f byte-len max-cap))
           (eq? (std-epistemic-sync-pack-read-admitted? #t byte-len max-cap)
                (fx<= byte-len max-cap))))

    (property "pack-write-admission-rejects-existing-non-regular"
      (spec)
      (trials: 32)
      (seed: 702)
      ((ex?  (gen-bool))
       (reg? (gen-bool)))
      (eq? (std-epistemic-sync-pack-write-admitted? ex? reg?)
           (or (not ex?) reg?)))

    (property "vm-slot-and-budget-admission-enforce-non-negative-bounds"
      (spec)
      (trials: 64)
      (seed: 703)
      ((off      (gen-fixnum-range -4096 8192))
       (len      (gen-fixnum-range -64 4096))
       (budget   (gen-fixnum-range -1024 16384)))
      (and (if (fx< off 0)
             (not (std-epistemic-sync-vm-slot-admitted? #f off (fxmax 1 len) 65536))
             #t)
           (if (fx< budget 0)
             (not (std-epistemic-sync-vm-budget-admitted? #f budget))
             (std-epistemic-sync-vm-budget-admitted? #f budget))))

    (property "fixed-stripe-mapper-always-within-bounds"
      (spec)
      (trials: 64)
      (seed: 704)
      ((h (gen-fixnum-range -1000000 1000000)))
      (let ((idx (std-epistemic-sync-stripe-index h +std-sync-dir-lock-stripes+)))
        (and (fx>= idx 0) (fx< idx +std-sync-dir-lock-stripes+)))))

  (complexity
    (law "wait-free-tlb-seqlock-probe-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (sz)
        (let ((slab (epistemic-tlb-slab-create sz)))
          (epistemic-tlb-install! slab 42 7 9 1 2 3 4 5 101 202 15 #t (lambda (k) k) 16)
          slab))
      (op: (slab _sz)
        (epistemic-tlb-probe-slot slab 42 7 9 1 2 3 4 5))))

  (benchmarks
    (benchmark "wait-free-tlb-seqlock-acquire-fenced-probe"
      (spec)
      (iters: 4000)
      (warmup: 200)
      (samples: 3)
      (setup: ()
        (let ((slab (epistemic-tlb-slab-create 64)))
          (epistemic-tlb-install! slab 42 7 9 1 2 3 4 5 101 202 15 #t (lambda (k) k) 16)
          slab))
      (op: (slab)
        (epistemic-tlb-probe-slot slab 42 7 9 1 2 3 4 5)))))

(define-algorithm-test-suite epistemic-sync-single-authority-pbt-test
  "Std.Algorithms Single-Authority Epistemic Sync Governor PBT, O-const & Benchmark"
  StdEpistemicSyncConvergenceSpec.)

;; ============================================================================
;; 2. Feature Contract, CLOS-MOP, Red-Team Closures & Multi-Actor Stress Tests
;; ============================================================================

(.defgeneric %sync-test-bundle-tag (eng)
  (protocol +std-contract-protocol+)
  (method-combination policy-append))

(.defmethod-bundle %sync-test-bundle-tags +std-contract-protocol+
  (.defmethod (%sync-test-bundle-tag (e (prototype EpistemicSyncGovernorCoordinator.)))
    (qualifier policy-append)
    '(std-sync-bundle-verified)))

(def epistemic-sync-single-authority-redteam-and-stress-test
  (test-suite "StdEpistemicSync: Feature Contract, 6 Defect Closures & Multi-Actor Stress"

    (test-case "Yuanxu Feature (+epistemic-sync-governor) sealed contract & tracked CLOS-MOP dispatch"
      (check (element? StdEpistemicSyncContract EpistemicSyncGovernorCoordinator.) => #t)
      (let ((refined (EnableEpistemicSyncGovernor (.o))))
        (check (element? EpistemicSyncGovernorFeatureScopeType refined) => #t)
        (check (.@ (.@ refined epistemic-sync-governor) feature) => +epistemic-sync-governor-feature-id+)
        (check (eq? (.@ (.@ refined epistemic-sync-governor) engine) EpistemicSyncGovernorCoordinator.) => #t))
      (check (engine-contract-admissible? EpistemicSyncGovernorCoordinator.
                                          '((raw-std-mutexes . 0) (dir-lock-stripes . 64)
                                            (max-lock-depth . 1) (seqlock-fenced? . #t)))
             => #t)
      (check (engine-contract-admissible? EpistemicSyncGovernorCoordinator.
                                          '((raw-std-mutexes . 1) (dir-lock-stripes . 64)
                                            (max-lock-depth . 1) (seqlock-fenced? . #t)))
             => #f)
      (let ((cold-spec (engine-specialize EpistemicSyncGovernorCoordinator. ColdNoveltyServingRegime.))
            (barr-spec (engine-specialize EpistemicSyncGovernorCoordinator. RecurrentBarrierServingRegime.)))
        (check (cdr (assq 'strategy cold-spec)) => 'wait-free-seqlock-fast-probe-with-atomic-staging)
        (check (cdr (assq 'strategy barr-spec)) => 'drained-exact-once-close-with-strict-cas-exclusion))
      (let ((caps (engine-capabilities EpistemicSyncGovernorCoordinator.)))
        (check (and (memq 'zero-raw-std-mutexes caps)
                    (memq 'tlb-lockfree-cas-seqlock caps)
                    (memq 'fixed-stripe-packstore-commits caps)
                    (memq 'off-lock-residency-vm-stats caps)
                    #t)
               => #t)))

    (test-case "Closure 1: Latent overlap actor once-closed latch forbids resurrection & delivers wave-matched results"
      (let ((st (make-latent-propagator-core 16 64 #f)))
        (let* ((h1  (latent-propagator-launch-overlap! st 4 0.0 1))
               (r1  (latent-propagator-join-overlap! st h1)))
          (check (fx> (latent-overlap-handle-seq h1) 0) => #t)
          (check (list? r1) => #t)
          (check (latent-propagator-state-ov-spawns st) => 1))
        ;; Close permanently; post-close launches MUST fail closed without respawning.
        (latent-propagator-close-overlap! st)
        (check (latent-propagator-state-ov-closed? st) => #t)
        (check (latent-propagator-state-ov-actor st) => #f)
        (let* ((h2 (latent-propagator-launch-overlap! st 4 0.0 2))
               (r2 (latent-propagator-join-overlap! st h2)))
          (check (latent-overlap-handle-seq h2) => -1)
          (check r2 => '())
          (check (latent-propagator-state-ov-spawns st) => 1)
          (check (latent-propagator-state-ov-actor st) => #f))))

    (test-case "Closure 2: Epistemic TLB lock-free CAS seqlock survives 6-actor concurrent write/probe storm with zero tearing"
      (let* ((slab    (epistemic-tlb-slab-create 64))
             (err-box (box #f)))
        (epistemic-tlb-install! slab 77 15 11 1 2 3 4 5 501 601 7 #t (lambda (k) k) 16)
        (let ((actors
               (map (lambda (aid)
                      (spawn/name 'tlb-cas-stress
                        (lambda ()
                          (with-catch
                            (lambda (e) (set-box! err-box e))
                            (lambda ()
                              (let lp ((i 0))
                                (when (fx< i 60)
                                  (cond
                                    ((fx= (fxmodulo aid 3) 0)
                                     (epistemic-tlb-install!
                                       slab 77 15 11 1 2 3 4 5 (fx+ 500 i) 601 7 #t (lambda (k) k) 16))
                                    ((fx= (fxmodulo aid 3) 1)
                                     (epistemic-tlb-record-hit! slab (epistemic-tlb-slot-index slab 77))
                                     (epistemic-tlb-record-counterexample! slab (epistemic-tlb-slot-index slab 77) 12))
                                    (else
                                     (let ((res (epistemic-tlb-probe-slot slab 77 15 11 1 2 3 4 5)))
                                       (unless (or (fx>= res 0) (fx= res -1) (fx= res -3))
                                         (error "unexpected-tlb-probe-code" res)))))
                                  (lp (fx+ i 1)))))))))
                    '(0 1 2 3 4 5))))
          (for-each thread-join! actors)
          (check (unbox err-box) => #f)
          ;; Every slot seqlock MUST settle strictly even after all writers finish.
          (let* ((slot (epistemic-tlb-slot-index slab 77))
                 (cell (vector-ref (epistemic-tlb-slab-seqlocks slab) slot)))
            (check (fx= (fxand (atomic-fxbox-ref cell) 1) 0) => #t)))))

    (test-case "Closure 3: PackStore & Decision PackStore reject symlinks and serialize concurrent commits on fixed stripes"
      (let* ((dir      (%make-temp-dir "packstore"))
             (real-f   (string-append dir "/real.bin"))
             (sym-pack (string-append dir "/symlink.pack"))
             (sym-sb   (string-append dir "/superblock_a.bin"))
             (sym-txt  (string-append dir "/decision_texts_1.bin")))
        (%write-bytes! real-f (make-u8vector 64 7))
        (create-symbolic-link real-f sym-pack)
        ;; Content PackStore MUST reject symlink target on open!
        (check (packstore-open sym-pack 16 16 65536) => #f)
        ;; Slab PackStore MUST reject symlink superblock on read!
        (create-symbolic-link real-f sym-sb)
        (let ((sbi (epistemic-slab-store-read-superblock dir +superblock-slot-even+)))
          (check (slab-superblock-info-valid? sbi) => #f))
        ;; Decision PackStore MUST reject dangling symlink target on commit (bypassing file-exists?)
        ;; AND reject symlinked sidecar on hydrate, while 4 concurrent committers succeed on fixed stripes!
        (let* ((dir-sym (%make-temp-dir "dec-sym"))
               (dc      (epistemic-decision-collapse-create 16))
               (sym-t   (decision-packstore-texts-path dir-sym 1)))
          (create-symbolic-link (string-append dir-sym "/nonexistent-target.bin") sym-t)
          (let ((rcpt (decision-packstore-commit! dir-sym dc "model-a" "head-a")))
            (check (decision-packstore-commit-receipt-ok? rcpt) => #f)
            (check (decision-packstore-commit-receipt-status rcpt) => 'texts-write-failed)))
        (let* ((dir-conc (%make-temp-dir "dec-conc"))
               (dc       (epistemic-decision-collapse-create 16))
               (err-box  (box #f))
               (actors
                (map (lambda (_i)
                       (spawn/name 'packstore-stripe-stress
                         (lambda ()
                           (with-catch
                             (lambda (e) (set-box! err-box e))
                             (lambda ()
                               (let lp ((k 0))
                                 (when (fx< k 6)
                                   (let ((rcpt (decision-packstore-commit! dir-conc dc "model-s" "head-s")))
                                     (unless (decision-packstore-commit-receipt-ok? rcpt)
                                       (error "commit-failed" rcpt)))
                                   (lp (fx+ k 1)))))))))
                     '(0 1 2 3))))
          (for-each thread-join! actors)
          (check (unbox err-box) => #f))))

    (test-case "Closure 4: Residency VM rejects negative offset/budget & symlinks, runs stats off-lock, and resets close counters"
      (let* ((dir     (%make-temp-dir "resvm"))
             (shard   (string-append dir "/weights.bin"))
             (sym-sh  (string-append dir "/weights-link.bin"))
             (vm-box  (box #f))
             (reenter-ok? (box #f)))
        (%write-bytes! shard (make-u8vector 65536 42))
        (create-symbolic-link shard sym-sh)
        ;; Callback intentionally calls into `vm` (`slot-resident-bytes`) to PROVE off-lock stats!
        (let ((vm (residency-vm-create
                    16 32768
                    host-ram-fn: (lambda ()
                                   (let ((v (unbox vm-box)))
                                     (when v
                                       (residency-vm-slot-resident-bytes v 0)
                                       (set-box! reenter-ok? #t)))
                                   8192)
                    proc-rss-fn: (lambda () 4096))))
          (set-box! vm-box vm)
          (check (residency-vm-attach-shard! vm sym-sh) => -1)
          (let ((sh-idx (residency-vm-attach-shard! vm shard)))
            (check sh-idx => 0)
            (check (residency-vm-register-slot! vm sh-idx -4096 4096 0 0 #f) => -1)
            (check (residency-vm-set-budget! vm -1024 1 1) => -1)
            (let ((s0 (residency-vm-register-slot! vm sh-idx 0 16384 0 0 #f)))
              (check s0 => 0)
              (check (residency-vm-admit-slot! vm s0 1 1 #t) => 1)
              (let ((out14 (make-u64vector 14 0)))
                (check (residency-vm-stats! vm out14) => 1)
                (check (unbox reenter-ok?) => #t)
                (check (u64vector-ref out14 5) => 16384)
                (check (u64vector-ref out14 11) => 1))
              (residency-vm-close! vm)
              (let ((out14-closed (make-u64vector 14 0)))
                (check (residency-vm-stats! vm out14-closed) => 1)
                (check (u64vector-ref out14-closed 5) => 0)
                (check (u64vector-ref out14-closed 11) => 0)))))))

    (test-case "Closure 5 & 6: Fabric/Algebra drained close + post-close revoke fence & escape-safe idempotent bundle activation"
      (let ((efg (efg-store-create 16))
            (esa (esa-store-create 64 16 500 4096)))
        (check (efg-register-tenant-lease! efg 7 1 10 100) => #t)
        (check (efg-close! efg) => #t)
        (check (efg-close! efg) => #f)
        (check (efg-revoke-tenant-lease! efg 7) => #f)
        (let ((err-box (box #f)))
          (let ((w (spawn/name 'esa-close-drain
                     (lambda ()
                       (with-catch
                         (lambda (e) (set-box! err-box e))
                         (lambda ()
                           (let lp ((i 0))
                             (when (fx< i 40)
                               (esa-superpose-lane! esa (fxmodulo i 16) +ESA-STATE-CONDITIONAL+)
                               (lp (fx+ i 1)))))))))
                (c (spawn/name 'esa-closer
                     (lambda ()
                       (thread-yield!)
                       (esa-close! esa)))))
            (thread-join! w)
            (thread-join! c)
            (check (unbox err-box) => #f)
            (check (esa-closed? esa) => #t)
            (let-values (((ok? verdict _st _rep _ep)
                          (esa-superpose-lane! esa 0 +ESA-STATE-PROVED+)))
              (check ok? => #f)
              (check verdict => 'reject-closed)))))
      ;; Continuation escape inside owned-mutex guard + idempotent bundle activation
      (let ((mu (make-mutex 'std-sync-escape-check)))
        (call/cc (lambda (k) (with-owned-mutex-wait mu (k 'escaped))))
        (check (with-owned-mutex-wait mu 99) => 99))
      (let ((bid 'std-epistemic-sync-test-bundle))
        (check (activate-contract-bundle-once! bid %sync-test-bundle-tag$clos-generic %sync-test-bundle-tags) => #t)
        (check (contract-bundle-activated? bid) => #t)
        (check (activate-contract-bundle-once! bid %sync-test-bundle-tag$clos-generic %sync-test-bundle-tags) => #f)
        (check (and (memq 'std-sync-bundle-verified (%sync-test-bundle-tag EpistemicSyncGovernorCoordinator.)) #t) => #t)))))
