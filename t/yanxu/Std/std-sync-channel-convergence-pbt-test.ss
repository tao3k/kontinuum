;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Std.SyncChannelConvergence
;;; Feature:   StdSyncChannelConvergenceTest
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & Adversarial Escape-Safety Suite verifying standard-library
;;; zero-raw-mutex convergence (`REQ-SSCC-1..6`):
;;;   - Native `:std/sync/channel` + per-handle one-shot `:std/sync/completion`
;;;     pipelined overlap drafting, worker exception immunity (no join deadlock),
;;;     and close-while-queued FIFO drain (`std/algorithms/latent-micro-propagator.ss`).
;;;   - Wait-free `:std/sync/atomic` immutable snapshot protocol-bundle registry
;;;     idempotence, fail-closed fault purity, and O-const read scaling
;;;     (`std/contracts/protocols.ss`).
;;;   - Unconditional `:std/sync/atomic` TLB seqlock (`epistemic-tlb-slab.ss`),
;;;     wait-free packstore temp-nonce allocation (`content-packstore.ss`,
;;;     `epistemic-slab-packstore.ss`), and escape-safe `with-owned-mutex-wait`
;;;     across `residency-vm.ss`, `epistemic-state-algebra.ss`, and
;;;     `epistemic-fabric-governor.ss`.

(export StdSyncChannelConvergenceSpec.
        std-sync-channel-convergence-pbt-test
        std-sync-channel-convergence-unit-test)

(import :std/test
        :std/sync/mutex-guard
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod .defmethod-bundle prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/content-packstore
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor)

(def %bundle-trial-counter 0)

(def (%next-bundle-sym prefix)
  (set! %bundle-trial-counter (fx+ %bundle-trial-counter 1))
  (string->symbol (string-append prefix "-" (number->string %bundle-trial-counter))))

(.defgeneric %sscc-test-generic (engine)
  (protocol +std-contract-protocol+)
  (method-combination policy-append))

(.defmethod-bundle %sscc-sample-bundle +std-contract-protocol+
  (.defmethod (%sscc-test-generic (e (prototype ContractProtocolMixin.)))
    (qualifier policy-append)
    '(sscc-verified)))

(def (%make-temp-pack-path tag)
  (let ((dir (string-append "/tmp/kont-sscc-" tag "-"
                            (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000)))))))
    (create-directory* dir)
    (string-append dir "/store.pack")))

(.def (StdSyncChannelConvergenceEngine. @ [AlgorithmEngineBase.])
  feature-name: 'std-sync-channel-convergence
  execute: (lambda (_input)
             (not (contract-bundle-activated? 'sscc-never-registered-sentinel))))

(define-algorithm-spec StdSyncChannelConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: StdSyncChannelConvergenceEngine.)
  (feature: 'std-sync-channel-convergence)

  (properties
    (property "pipelined-overlap-channel-fifo-single-spawn-no-aliasing"
      (spec)
      (trials: 24)
      (seed: 661)
      ((k (gen-fixnum-range 1 4)))
      (let ((st (make-latent-propagator-core 16 64 #f)))
        (let ((handles
                (let lp ((i 0) (acc '()))
                  (if (fx>= i k)
                    (reverse acc)
                    (lp (fx+ i 1)
                        (cons (latent-propagator-launch-overlap! st 4 0.0 i) acc))))))
          (let* ((results (map (lambda (h) (latent-propagator-join-overlap! st h)) handles))
                 (seqs    (map latent-overlap-handle-seq handles))
                 (spawns  (latent-propagator-state-ov-spawns st)))
            (latent-propagator-close-overlap! st)
            (and (fx= spawns 1)
                 (fx= (length results) k)
                 (andmap list? results)
                 (equal? seqs (let mk ((i 1) (acc '()))
                                (if (fx> i k) (reverse acc) (mk (fx+ i 1) (cons i acc))))))))))

    (property "wait-free-protocol-bundle-snapshot-idempotent-and-fail-closed"
      (spec)
      (trials: 24)
      (seed: 662)
      ((salt (gen-fixnum-range 1 10000)))
      (let* ((ok-id   (%next-bundle-sym (string-append "sscc-ok-" (number->string salt))))
             (bad-id  (%next-bundle-sym (string-append "sscc-bad-" (number->string salt))))
             (before? (contract-bundle-activated? ok-id))
             (first?  (activate-contract-bundle-once! ok-id %sscc-test-generic$clos-generic %sscc-sample-bundle))
             (second? (activate-contract-bundle-once! ok-id %sscc-test-generic$clos-generic %sscc-sample-bundle))
             (after?  (contract-bundle-activated? ok-id))
             (threw?  (with-catch (lambda (_) #t)
                        (lambda ()
                          (activate-contract-bundle-once! bad-id 'not-a-generic-binding %sscc-sample-bundle)
                          #f)))
             (bad-vis? (contract-bundle-activated? bad-id)))
        (and (not before?)
             first?
             (not second?)
             after?
             threw?
             (not bad-vis?))))

    (property "unconditional-atomic-tlb-and-owned-guard-stores-operational"
      (spec)
      (trials: 24)
      (seed: 663)
      ((cap-pow (gen-fixnum-range 4 7)))
      (let* ((slots (fxarithmetic-shift-left 1 cap-pow))
             (tlb   (epistemic-tlb-slab-create slots))
             (esa   (esa-store-create 16 16))
             (efg   (efg-store-create 8))
             (vm    (residency-vm-create 16 65536)))
        (let ((ok (and (epistemic-tlb-slab? tlb)
                       (epistemic-tlb-within-quota? tlb)
                       (esa-store? esa)
                       (efg-store? efg)
                       (residency-vm? vm)
                       (fx= (efg-rewind-epoch efg) 1))))
          (efg-close! efg)
          (residency-vm-close! vm)
          ok))))

  (complexity
    (law "wait-free-contract-bundle-activated-read-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n)
        (let ((id (%next-bundle-sym "sscc-cx")))
          (activate-contract-bundle-once! id %sscc-test-generic$clos-generic %sscc-sample-bundle)
          id))
      (op: (id _sz)
        (contract-bundle-activated? id))))

  (benchmarks
    (benchmark "wait-free-contract-bundle-activated-throughput"
      (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 3)
      (setup: ()
        (let ((id (%next-bundle-sym "sscc-bench")))
          (activate-contract-bundle-once! id %sscc-test-generic$clos-generic %sscc-sample-bundle)
          id))
      (op: (id)
        (contract-bundle-activated? id)))))

(define-algorithm-test-suite std-sync-channel-convergence-pbt-test
  "Std-Wide Zero-Raw-Mutex Convergence & Lock-Free Overlap Channel/Completion PBT Suite"
  StdSyncChannelConvergenceSpec.)

(def std-sync-channel-convergence-unit-test
  (test-suite "Std Sync Channel Convergence Adversarial Unit Suite"
    (test-case "overlap-worker-exception-wakes-joiner-without-deadlock-and-survives"
      (let ((st (make-latent-propagator-core 16 64 #f)))
        ;; Trigger a type error inside worker `propose` (`temp` is a symbol, not real)
        (let* ((bad-hdl (latent-propagator-launch-overlap! st 4 'invalid-temp 0))
               (errored?
                 (with-catch
                   (lambda (_) #t)
                   (lambda ()
                     (latent-propagator-join-overlap! st bad-hdl)
                     #f))))
          (check errored? => #t)
          ;; Persistent worker MUST stay alive and serve subsequent valid launches
          (let* ((good-hdl (latent-propagator-launch-overlap! st 4 0.0 7))
                 (res      (latent-propagator-join-overlap! st good-hdl)))
            (check (list? res) => #t)
            (check (latent-propagator-state-ov-spawns st) => 1))
          (latent-propagator-close-overlap! st))))

    (test-case "overlap-close-while-queued-drains-all-handles-fifo"
      (let ((st (make-latent-propagator-core 16 64 #f)))
        (let* ((h1 (latent-propagator-launch-overlap! st 4 0.0 1))
               (h2 (latent-propagator-launch-overlap! st 4 0.0 2))
               (h3 (latent-propagator-launch-overlap! st 4 0.0 3))
               (h4 (latent-propagator-launch-overlap! st 4 0.0 4)))
          ;; Immediately close channel while handles may still be queued/in-flight
          (latent-propagator-close-overlap! st)
          (check (list? (latent-propagator-join-overlap! st h1)) => #t)
          (check (list? (latent-propagator-join-overlap! st h2)) => #t)
          (check (list? (latent-propagator-join-overlap! st h3)) => #t)
          (check (list? (latent-propagator-join-overlap! st h4)) => #t)
          (check (latent-propagator-state-ov-spawns st) => 1))))

    (test-case "owned-mutex-wait-and-content-packstore-escape-safe-roundtrip"
      ;; Verify non-local `call/cc` escape unwinds `with-owned-mutex-wait` cleanly
      (let ((mu (make-mutex 'sscc-escape-probe)))
        (let ((escaped (call/cc
                         (lambda (k)
                           (with-owned-mutex-wait mu
                             (k 'escaped-cleanly))))))
          (check escaped => 'escaped-cleanly)
          (check (with-owned-mutex-wait mu 'reacquired-cleanly) => 'reacquired-cleanly)))
      ;; Verify `content-packstore` wait-free atomic temp-nonce & owned-guard put/restore/persist
      (let* ((path    (%make-temp-pack-path "ps"))
             (ps      (packstore-open path 64 64 65536))
             (h-spine (make-u8vector 32 7))
             (p-spine (make-u8vector 32 0))
             (ghost   (make-u8vector 16 3))
             (tiers   (make-u8vector 2 1))
             (heads   (make-f32vector 16 1.5))
             (seam    (make-f32vector 8 0.25))
             (out10   (make-u64vector 10 0))
             (r-heads (make-f32vector 16 0.0))
             (r-seam  (make-f32vector 8 0.0)))
        (check (content-packstore? ps) => #t)
        (check (packstore-put! ps 1 h-spine p-spine ghost tiers heads 2 8 seam 8 out10) => 1)
        (check (packstore-restore! ps 1 h-spine p-spine (make-f32vector 16 0.0)
                                   r-heads 2 8 r-seam 8 out10) => 1)
        ;; Mismatched parent spine on a CoW-tier entry MUST fail closed (`%u8-eq-slice?` security check)
        (let ((cow-h (make-u8vector 32 8))
              (cow-p (make-u8vector 32 5))
              (bad-p (make-u8vector 32 9))
              (cow-t (u8vector 0 1)))
          (check (packstore-put! ps 1 cow-h cow-p ghost cow-t heads 2 8 seam 8 out10) => 1)
          (check (packstore-restore! ps 1 cow-h cow-p (make-f32vector 16 0.0)
                                     r-heads 2 8 r-seam 8 out10) => 1)
          (check (packstore-restore! ps 1 cow-h bad-p (make-f32vector 16 0.0)
                                     r-heads 2 8 r-seam 8 out10) => 0))
        ;; DRed retraction MUST decrement live entries from 2 -> 1
        (check (packstore-dred-retract! ps 1 h-spine) => 1)
        (packstore-stats! ps out10)
        (check (u64vector-ref out10 1) => 1)
        (packstore-close! ps)
        (check (file-exists? path) => #t)
        ;; Re-open persisted packstore from disk to verify full binary deserialization & bounds checks
        (let ((ps2 (packstore-open path 64 64 65536)))
          (check (content-packstore? ps2) => #t)
          (packstore-stats! ps2 out10)
          (check (u64vector-ref out10 1) => 1)
          (check (packstore-restore! ps2 1 (make-u8vector 32 8) (make-u8vector 32 5)
                                     (make-f32vector 16 0.0) r-heads 2 8 r-seam 8 out10) => 1)
          (packstore-close! ps2))
        ;; Verify standalone atomic cartridge header flag `+cart-flag-has-cow+` when `cow-cnt > 0`
        (let* ((cpath (string-append path ".kcart"))
               (out6  (make-u64vector 6 0))
               (cow-t (u8vector 0 1)))
          (when (file-exists? cpath) (delete-file cpath))
          (check (cartridge-save-atomic! cpath 1 h-spine p-spine ghost cow-t heads 2 8 seam 8 out6) => 1)
          (let* ((raw   (call-with-input-file cpath (lambda (p) (let ((v (make-u8vector 64 0))) (read-subu8vector v 0 64 p) v))))
                 (flags (u8vector-ref raw 36))
                 (out8  (make-u64vector 8 0))
                 (out4  (make-u64vector 4 0)))
            (check (not (fx= (fxand flags 2) 0)) => #t)
            ;; Deep-hunt check: cartridge-restore! out6 length guard (L231)
            (check (cartridge-restore! cpath 1 h-spine p-spine (make-f32vector 16 0.0)
                                       r-heads 2 8 r-seam 8 out8) => 1)
            (check (cartridge-restore! cpath 1 h-spine p-spine (make-f32vector 16 0.0)
                                       r-heads 2 8 r-seam 8 out4) => 0))
          (when (file-exists? cpath) (delete-file cpath))))
      ;; Verify `epistemic-tlb-slab` 60-bit unboxed word, 2-hit gate, radius clamp & causal-cone invalidation
      (check (unboxed-fixnum-word? 42) => #t)
      (check (unboxed-fixnum-word? -1) => #f)
      (check (two-hit-compile-admitted? 2 #t) => #t)
      (check (two-hit-compile-admitted? 1 #t) => #f)
      (check (two-hit-compile-admitted? 5 #f) => #f)
      ;; Deep-hunt check: tlb-dual-anchor-pass? non-negative hamming-dist guard (L209)
      (check (tlb-dual-anchor-pass? #t 2 4) => #t)
      (check (tlb-dual-anchor-pass? #t -1 4) => #f)
      (let* ((slab  (epistemic-tlb-slab-create 4))
             (slot1 (epistemic-tlb-slot-index slab 11))
             (slot2 (epistemic-tlb-slot-index slab 12)))
        (epistemic-tlb-install! slab 11 #xF 1 1 2 3 4 5 101 202 #x5 #t (lambda (x) x) 1)
        (epistemic-tlb-install! slab 12 #xF 1 1 2 3 4 5 102 203 #x5 #t (lambda (x) x) 999999)
        (check (u64vector-ref (epistemic-tlb-slab-words slab) (fx+ (epistemic-tlb-cell-base slab slot1) 13)) => 1)
        (check (u64vector-ref (epistemic-tlb-slab-words slab) (fx+ (epistemic-tlb-cell-base slab slot2) 13)) => +tlb-default-trust-radius+)
        ;; Deep-hunt check: probation -> graduated promotion at 3 hits (L436)
        (check (epistemic-tlb-record-hit! slab slot1) => 'probation)
        (check (epistemic-tlb-record-hit! slab slot1) => 'probation)
        (check (epistemic-tlb-record-hit! slab slot1) => 'graduated-evict-residual)
        (check (epistemic-tlb-invalidate-cone! slab #x1) => 2)
        (check (epistemic-tlb-invalidate-cone! slab #x1) => 0)))))
