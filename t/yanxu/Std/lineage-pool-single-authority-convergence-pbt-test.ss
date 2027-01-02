;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Lineage Pool & Speculative Trajectory Session Convergence
;;; Verification Suite (`(algorithms +lineage-pool)`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/features/lineage-pool/types
        :tao3k/kontinuum/std/algorithms/features/lineage-pool/objects
        :tao3k/kontinuum/std/algorithms/features/lineage-pool/interface
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session)

(export lineage-pool-single-authority-core-spec-test
        lineage-pool-single-authority-convergence-pbt-test)

(define-algorithm-spec LineagePoolSingleAuthoritySpec. [AlgorithmVerificationSpec.]
  (engine: LineagePoolDrafter.)
  (feature: 'lineage-pool)
  (properties
    (property "producer-salted-key-nonzero-and-deterministic"
      (spec)
      (trials: 180)
      (seed: 9811)
      ((base (gen-fixnum-range 0 1000000))
       (salt (gen-fixnum-range 1 500)))
      (let* ((s1 (string-append "scope-" (number->string salt)))
             (s2 (string-append "scope-" (number->string (+ salt 1))))
             (k1 (salt-lineage-key-with-producer base s1))
             (k1b (salt-lineage-key-with-producer base s1))
             (k2 (salt-lineage-key-with-producer base s2)))
        (and (> k1 0) (= k1 k1b) (not (= k1 k2)))))

    (property "spec-phase-ctrl-window-always-clamped-within-two-to-six"
      (spec)
      (trials: 120)
      (seed: 9817)
      ((init-w (gen-fixnum-range -10 32)))
      (let* ((ledger (lineage-session-create 8 128 4))
             (ctrl   (lineage-session-get-or-init-spec-ctrl! ledger "req-pbt" init-w))
             (w      (spec-phase-ctrl-eff-w ctrl))
             (taken  (lineage-session-take-spec-ctrl! ledger "req-pbt"))
             (again  (lineage-session-take-spec-ctrl! ledger "req-pbt")))
        (and (>= w 2) (<= w 6)
             (eq? taken ctrl)
             (not again)
             (= (lineage-session-active-requests ledger) 0))))

    (property "exact-once-close-fence-idempotent-and-rejects-post-close-ops"
      (spec)
      (trials: 120)
      (seed: 9829)
      ((k (gen-fixnum-range 1 10000))
       (v (gen-fixnum-range 10 200)))
      (let* ((pool (lineage-pool-create 8 128))
             (toks (s32vector v (+ v 1) (+ v 2) (+ v 3) (+ v 4) (+ v 5)))
             (hist (s32vector v (+ v 1) (+ v 2)))
             (out  (make-s32vector 8 0))
             (w1   (lineage-pool-append! pool k toks 6 1))
             (ep0  (lineage-pool-policy-epoch pool))
             (c1   (lineage-pool-close! pool))
             (ep1  (lineage-pool-policy-epoch pool))
             (c2   (lineage-pool-close! pool))
             (w2   (lineage-pool-append! pool k toks 6 1))
             (p2   (lineage-pool-propose-ngram! pool k hist 3 4 2 out))
             (lnk  (lineage-pool-link-parent! pool (+ k 1) k)))
        (and (= w1 6)
             (eq? c1 #t)
             (eq? c2 #f)
             (lineage-pool-closed? pool)
             (> ep1 ep0)
             (= (lineage-pool-active-lineages pool) 0)
             (= w2 0)
             (= p2 0)
             (eq? lnk #f)))))
  (complexity
    (complexity-law "seqlock-single-branch-draft-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let* ((pool (lineage-pool-create 32 1024))
               (toks (s32vector 10 20 30 40 50 60 70 80 90 100))
               (hist (s32vector 10 20 30 40))
               (out  (make-s32vector 8 0)))
          (let lp ((i 1))
            (when (<= i (min n 30))
              (lineage-pool-append! pool (+ 1000 i) toks 10 1)
              (lp (+ i 1))))
          (vector pool 1001 hist out)))
      (op: (st _n)
        (let ((pool (vector-ref st 0))
              (k    (vector-ref st 1))
              (hist (vector-ref st 2))
              (out  (vector-ref st 3)))
          (lineage-pool-propose-ngram! pool k hist 4 4 2 out)))
      (samples: 5)
      (max-slope: 0.40)))
  (benchmarks
    (benchmark "seqlock-dual-fenced-draft-hot-path"
      (spec)
      (iters: 3000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (let* ((pool (lineage-pool-create 32 1024))
               (toks (s32vector 10 20 30 40 50 60 70 80 90 100))
               (hist (s32vector 10 20 30 40))
               (out  (make-s32vector 8 0)))
          (lineage-pool-append! pool 4242 toks 10 1)
          (vector pool 4242 hist out)))
      (op: (st)
        (lineage-pool-propose-ngram!
          (vector-ref st 0) (vector-ref st 1) (vector-ref st 2)
          4 4 2 (vector-ref st 3))))))

(define-algorithm-test-suite lineage-pool-single-authority-core-spec-test
  "Single-Authority LineagePoolDrafter Core PBT, O-const & Microsecond Benchmark"
  LineagePoolSingleAuthoritySpec.)

(def lineage-pool-single-authority-convergence-pbt-test
  (test-suite "Single-Authority Lineage Pool & Session Ledger Convergence"

    (test-case "Yuanxu Feature contract, prototype exports, and tracked CLOS-MOP specialization"
      (let* ((base    (.o (existing := #t)))
             (refined (EnableStdLineagePool base))
             (lp      (.@ refined lineage-pool))
             (cold    (engine-specialize LineagePoolDrafter. ColdNoveltyServingRegime.))
             (recurr  (engine-specialize LineagePoolDrafter. RecurrentBarrierServingRegime.))
             (caps    (engine-capabilities LineagePoolDrafter.)))
        (check (element? StdLineagePoolFeatureContract refined) => #t)
        (check (eq? (.@ lp prototype) LineagePoolDrafter.) => #t)
        (check (eq? (.@ Feature contract) StdLineagePoolFeatureContract) => #t)
        (check (engine-contract-admissible? LineagePoolDrafter. '((max-lineages . 32) (ring-cap . 4096) (pool-open? . #t))) => #t)
        (check (engine-contract-admissible? LineagePoolDrafter. '((max-lineages . 32) (ring-cap . 4096) (pool-open? . #f))) => #f)
        (check (and (memq 'dual-fenced-seqlock-trajectory-drafting caps) #t) => #t)
        (check (and (memq 'full-graph-acyclic-lineage-quarantine caps) #t) => #t)
        (check (cdr (assq 'strategy cold)) => 'conservative-high-precision-ngram-drafting)
        (check (cdr (assq 'strategy recurr)) => 'aggressive-multi-branch-trajectory-reuse)
        (check (> (cdr (assq 'max-draft-width recurr)) (cdr (assq 'max-draft-width cold))) => #t)))

    (test-case "Full-graph depth-24 cycle rejection and unbounded transitive quarantine closure"
      (let ((pool (lineage-pool-create 32 256))
            (toks (s32vector 7 8 9 10 11 12 13 14))
            (hist (s32vector 7 8 9 10))
            (out  (make-s32vector 8 0)))
        ;; Build a 24-hop lineage chain exceeding the former depth-16 truncation limit.
        (let lp ((i 2))
          (when (<= i 25)
            (check (lineage-pool-link-parent! pool i (- i 1)) => #t)
            (lp (+ i 1))))
        ;; Cycle back from root (1) to deep descendant (25) MUST be rejected!
        (check (lineage-pool-link-parent! pool 1 25) => #f)
        (check (length (lineage-pool-ancestors pool 25)) => 24)
        ;; Seed root (1) so deep descendant (25) can draft through full ancestor walk.
        (check (lineage-pool-append! pool 1 toks 8 1) => 8)
        (check (lineage-pool-propose-ngram! pool 25 hist 4 4 2 out) => 4)
        ;; Quarantine root (1): deep descendant (25) MUST immediately inherit quarantine
        ;; and fail closed on both propose and append.
        (let ((ep-before (lineage-pool-policy-epoch pool)))
          (lineage-pool-quarantine! pool 1)
          (check (> (lineage-pool-policy-epoch pool) ep-before) => #t))
        (check (lineage-pool-quarantined? pool 1) => #t)
        (check (lineage-pool-quarantined? pool 25) => #t)
        (check (lineage-pool-propose-ngram! pool 25 hist 4 4 2 out) => 0)
        (check (lineage-pool-append! pool 25 toks 8 1) => 0)
        (let-values (((tag n) (lineage-pool-propose-vsync! pool 25 hist 4 8 2 100 #f out)))
          (check tag => 'quarantined-dead-cone)
          (check n => 0))))

    (test-case "Serialized session ledger streaming seam overlap, incremental history, and zero-leak cleanup"
      (let* ((ledger (lineage-session-create 16 512 4))
             (pool   (lineage-session-pool ledger))
             (lkey   (salt-lineage-key-with-producer 777001 "tenant-a:prod-v1"))
             (pvec   (vector 10 20 30 40))
             ;; Reverse chronological gen-ids: oldest=101, ..., newest=108
             (gen4   (list 104 103 102 101))
             (gen8   (list 108 107 106 105 104 103 102 101))
             (out    (make-s32vector 8 0)))
        ;; Incremental history sync step 1 (4 gen tokens) -> step 2 (8 gen tokens)
        (let-values (((b1 len1) (lineage-session-sync-history-s32! ledger "req-s1" pvec gen4 32 #f)))
          (check len1 => 8)
          (check (s32vector-ref b1 0) => 10)
          (check (s32vector-ref b1 4) => 101)
          (check (s32vector-ref b1 7) => 104)
          (let-values (((b2 len2) (lineage-session-sync-history-s32! ledger "req-s1" pvec gen8 32 #f)))
            (check (eq? b1 b2) => #t)
            (check len2 => 12)
            (check (s32vector-ref b2 11) => 108)))
        ;; Monotonic streaming publication: step 2 ignored (< stride 4), step 4 publishes 4,
        ;; step 6 ignored (< 4+4), step 8 publishes 5 tokens with exact 1-token bigram seam [104, 105..108].
        (check (lineage-session-publish-stream-chunk! ledger "req-s1" lkey 2 (list 102 101)) => 0)
        (check (lineage-session-publish-stream-chunk! ledger "req-s1" lkey 4 gen4) => 4)
        (check (lineage-session-publish-stream-chunk! ledger "req-s1" lkey 6 (list 106 105 104 103 102 101)) => 0)
        (check (lineage-session-publish-stream-chunk! ledger "req-s1" lkey 8 gen8) => 5)
        ;; Seam token (104, 105) MUST match and draft 106, 107, 108!
        (check (lineage-pool-propose-ngram! pool lkey (s32vector 104 105) 2 4 2 out) => 3)
        (check (s32vector-ref out 0) => 106)
        (check (s32vector-ref out 2) => 108)
        (check (hash-ref (lineage-session-metrics ledger) "stream_chunks") => 2)
        ;; Full trajectory completion cleans up all per-request session records!
        (lineage-session-publish-trajectory! ledger "req-s1" lkey pvec 4 (list 101 102 103 104 105 106 107 108) #t)
        (check (lineage-session-active-requests ledger) => 0)
        ;; Aborted request MUST evict any uncommitted mid-stream chunks and clean up!
        (let ((abort-key (salt-lineage-key-with-producer 777009 "tenant-a:prod-v1")))
          (check (lineage-session-publish-stream-chunk! ledger "req-abort" abort-key 4 (list 204 203 202 201)) => 4)
          (check (> (lineage-pool-propose-ngram! pool abort-key (s32vector 201 202) 2 4 2 out) 0) => #t)
          (check (lineage-session-publish-trajectory! ledger "req-abort" abort-key pvec 4 (list 201 202 203 204) #f #t) => 0)
          (check (lineage-pool-propose-ngram! pool abort-key (s32vector 201 202) 2 4 2 out) => 0)
          (check (lineage-session-active-requests ledger) => 0))
        ;; Exact-once session close closes underlying pool too.
        (check (lineage-session-close! ledger) => #t)
        (check (lineage-session-close! ledger) => #f)
        (check (lineage-session-closed? ledger) => #t)
        (check (lineage-pool-closed? pool) => #t)
        (check (hash-ref (lineage-session-metrics ledger) "closed") => #t)))

    (test-case "Actor-Fanout concurrent Seqlock readers vs writer + quarantine + streaming session stress"
      (let* ((ledger (lineage-session-create 16 512 4))
             (pool   (lineage-session-pool ledger))
             (trajA  (s32vector 50 60 70 80 111 112 113 114))
             (trajB  (s32vector 50 60 70 80 211 212 213 214))
             (qkey   9009)
             (stop?  (make-atomic-fxbox 0))
             (qdone? (make-atomic-fxbox 0))
             (errs   (make-vector 6 #f)))
        (lineage-pool-append! pool 5001 trajA 8 1)
        (lineage-pool-append! pool 5002 trajA 8 1)
        (lineage-pool-append! pool qkey trajA 8 1)
        (let ((threads
               (list
                 ;; Thread 0: continuous writer alternating trajA/trajB on 5001/5002 + streaming chunks
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 0 e))
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 240)
                             (lineage-pool-append! pool 5001 (if (even? i) trajB trajA) 8 1)
                             (lineage-pool-append! pool 5002 (if (even? i) trajA trajB) 8 1)
                             (let ((rid (string-append "fanout-r-" (number->string (remainder i 8)))))
                               (lineage-session-publish-stream-chunk!
                                 ledger rid 5001 4 (list 114 113 112 111))
                               (lineage-session-cleanup-request! ledger rid))
                             (lp (+ i 1))))))))
                 ;; Thread 1: quarantines qkey mid-flight
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 1 e))
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 40)
                             (thread-yield!)
                             (lp (+ i 1))))
                         (lineage-pool-quarantine! pool qkey)
                         (atomic-fxbox-set! qdone? 1 (memory-order release))))))
                 ;; Threads 2..5: 4 concurrent Seqlock readers checking zero torn drafts & post-quarantine zero drafts
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 2 e))
                       (lambda ()
                         (let ((hist (s32vector 50 60 70 80))
                               (out  (make-s32vector 8 0)))
                           (let lp ((i 0))
                             (when (< i 1200)
                               (let ((n (lineage-pool-propose-ngram! pool 5001 hist 4 4 2 out)))
                                 (when (> n 0)
                                   (let ((t0 (s32vector-ref out 0)))
                                     (unless (or (= t0 111) (= t0 211))
                                       (error "torn draft leading token" t0))
                                     (let chk ((k 1))
                                       (when (< k n)
                                         (unless (= (s32vector-ref out k) (+ t0 k))
                                           (error "torn draft interior token" k (s32vector-ref out k)))
                                         (chk (+ k 1)))))))
                               (when (= (atomic-fxbox-ref qdone? (memory-order acquire)) 1)
                                 (let ((nq (lineage-pool-propose-ngram! pool qkey hist 4 4 2 out)))
                                   (when (> nq 0)
                                     (error "quarantined draft leaked" nq))))
                               (lp (+ i 1)))))))))
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 3 e))
                       (lambda ()
                         (let ((hist (s32vector 50 60 70 80))
                               (out  (make-s32vector 8 0)))
                           (let lp ((i 0))
                             (when (< i 1200)
                               (let ((n (lineage-pool-propose-ngram! pool 5002 hist 4 4 2 out)))
                                 (when (> n 0)
                                   (let ((t0 (s32vector-ref out 0)))
                                     (unless (or (= t0 111) (= t0 211))
                                       (error "torn draft leading token" t0)))))
                               (when (= (atomic-fxbox-ref qdone? (memory-order acquire)) 1)
                                 (let ((nq (lineage-pool-propose-ngram! pool qkey hist 4 4 2 out)))
                                   (when (> nq 0)
                                     (error "quarantined draft leaked" nq))))
                               (lp (+ i 1)))))))))
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 4 e))
                       (lambda ()
                         (let ((hist (s32vector 50 60 70 80))
                               (out  (make-s32vector 8 0)))
                           (let lp ((i 0))
                             (when (< i 800)
                               (lineage-pool-propose-ngram! pool qkey hist 4 4 2 out)
                               (lp (+ i 1)))))))))
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 5 e))
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 400)
                             (let ((rid (string-append "ctrl-fanout-" (number->string (remainder i 16)))))
                               (lineage-session-get-or-init-spec-ctrl! ledger rid (+ 1 (remainder i 10)))
                               (lineage-session-take-spec-ctrl! ledger rid))
                             (lp (+ i 1)))))))))))
          (for-each thread-join! threads)
          (atomic-fxbox-set! stop? 1 (memory-order release))
          (let chk ((i 0))
            (when (< i 6)
              (check (vector-ref errs i) => #f)
              (chk (+ i 1))))
          (check (lineage-pool-quarantined? pool qkey) => #t)
          (check (lineage-session-active-requests ledger) => 0)
          (check (lineage-session-close! ledger) => #t))))

    (test-case "Server leaf adapter delegates directly to single-authority session ledger"
      (clear-lineage-pool!)
      (let* ((ledger (lineage-pool-session-ledger))
             (pool   (ensure-lineage-pool!))
             (toks   (s32vector 31 32 33 34 35 36)))
        (check (eq? pool (lineage-session-pool ledger)) => #t)
        (check (lineage-pool-append! pool 8801 toks 6 1) => 6)
        (check (>= (hash-ref (lineage-pool-metrics) "active_lineages") 1) => #t)
        (check (hash-ref (lineage-pool-metrics) "closed") => #f)
        (clear-lineage-pool!)
        (check (hash-ref (lineage-pool-metrics) "active_lineages") => 0)
        (check (lineage-session-active-requests ledger) => 0)))))
