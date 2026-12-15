;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXVIII (Wave-20) Hygienic `Std.Testing` Specification Suite:
;;; Seqlock-Consistent A/B Decision PackStore Snapshot, Dual-Generation Sidecar
;;; Fallback, Monotonic Bit-Epoch Atomic Hydration, Per-Directory Serialized
;;; Multi-Actor Commits & Tracked CLOS-MOP Specialization (Defects M37a-M37e).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-subu8vector)
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore)

(export wave-twenty-seqlock-ab-packstore-pbt-test
        wave-twenty-packstore-concurrency-and-mop-test)

(def (%make-temp-pack-dir tag)
  (let ((dir (string-append "/tmp/kont-w20-pbt-" tag "-" (number->string (random-integer 1000000000)))))
    (create-directory* dir)
    dir))

(def (%rm-dir-recursive! dir)
  (when (file-exists? dir)
    (for-each
      (lambda (f)
        (let ((p (string-append dir "/" f)))
          (when (file-exists? p) (delete-file p))))
      (directory-files dir))
    (delete-directory dir)))

(def (%corrupt-byte! path off)
  (let* ((info (file-info path))
         (sz   (file-info-size info))
         (buf  (make-u8vector sz 0)))
    (let ((p (open-input-file path)))
      (read-subu8vector buf 0 sz p)
      (close-input-port p))
    (u8vector-set! buf off (fxxor (u8vector-ref buf off) #xFF))
    (let ((p (open-output-file (list path: path create: 'maybe truncate: #t))))
      (write-subu8vector buf 0 sz p)
      (force-output p)
      (close-output-port p))))

(def (%truncate-file! path new-len)
  (let* ((info (file-info path))
         (sz   (fxmin new-len (file-info-size info)))
         (buf  (make-u8vector sz 0)))
    (let ((p (open-input-file path)))
      (read-subu8vector buf 0 sz p)
      (close-input-port p))
    (let ((p (open-output-file (list path: path create: 'maybe truncate: #t))))
      (write-subu8vector buf 0 sz p)
      (force-output p)
      (close-output-port p))))

(define-algorithm-spec WaveTwentySeqlockAbPackstoreSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicDecisionPackStore.)
  (feature: 'epistemic-decision-packstore)
  (zero-ulp?: #t)

  (properties
    ;; M37a: Odd in-flight seqlock slot MUST be skipped fail-closed (0 torn words).
    (property "seqlock-skips-inflight-odd-slot-and-captures-even-slot" (spec)
      (trials: 32)
      (seed: 38001)
      ((w-idx (gen-fixnum-range 0 2)))
      (let* ((dc   (epistemic-decision-collapse-create 32 0.75))
             (opts '("Alpha" "Beta" "Gamma"))
             (txt  (list-ref opts w-idx))
             (k    (decision-collapse-canonical-key "s" "d" "Q?" opts "m-seq" "bilinear" 1))
             (c    (decision-collapse-fact-labels->cone-mask '("fSeq"))))
        (epistemic-decision-collapse-seal! dc k c 1 1 w-idx 0.94 txt #f #f)
        (let* ((slot (fxand k (epistemic-decision-collapse-mask dc)))
               (sb   (vector-ref (epistemic-decision-collapse-slot-seqs dc) slot))
               (s0   (atomic-fxbox-ref sb (memory-order acquire))))
          ;; Simulate concurrent writer opening seqlock (odd seq) -> snapshot MUST skip slot!
          (atomic-fxbox-set! sb (fx+ s0 1) (memory-order release))
          (let-values (((_cap1 _w1 cnt-odd texts-odd) (decision-packstore-slab->words dc)))
            ;; Close seqlock (even seq) -> snapshot MUST capture exact slot!
            (atomic-fxbox-set! sb (fx+ s0 2) (memory-order release))
            (let-values (((_cap2 _w2 cnt-even texts-even) (decision-packstore-slab->words dc)))
              (and (fx= cnt-odd 0)
                   (null? texts-odd)
                   (fx= cnt-even 1)
                   (pair? texts-even)
                   (string=? (cdar texts-even) txt)))))))

    ;; M37b: Dual-generation A/B sidecar fallback on bit-rot, truncation, and deletion.
    (property "dual-gen-ab-fallback-recovers-older-gen-on-sidecar-corruption" (spec)
      (trials: 12)
      (seed: 38002)
      ((fault-kind (gen-fixnum-range 0 2))
       (w1 (gen-fixnum-range 0 1))
       (w2 (gen-fixnum-range 0 1)))
      (let* ((dir (%make-temp-pack-dir "abfb"))
             (dc1 (epistemic-decision-collapse-create 32 0.75))
             (dc2 (epistemic-decision-collapse-create 32 0.75))
             (dc3 (epistemic-decision-collapse-create 32 0.75))
             (dc4 (epistemic-decision-collapse-create 32 0.75)))
        (unwind-protect
          (let* ((opts '("ActZero" "ActOne"))
                 (t1   (list-ref opts w1))
                 (t2   (list-ref opts w2))
                 (k1   (decision-collapse-canonical-key "s" "g1" "Q?" opts "m-ab" "bilinear" 1))
                 (k2   (decision-collapse-canonical-key "s" "g2" "Q?" opts "m-ab" "bilinear" 1))
                 (c1   (decision-collapse-fact-labels->cone-mask '("fOne")))
                 (c2   (decision-collapse-fact-labels->cone-mask '("fTwo"))))
            (epistemic-decision-collapse-seal! dc1 k1 c1 1 1 w1 0.92 t1 #f #f)
            (let ((c1-rec (decision-packstore-commit! dir dc1 "m-ab" "bilinear")))
              (epistemic-decision-collapse-seal! dc2 k2 c2 1 1 w2 0.96 t2 #f #f)
              (let ((c2-rec (decision-packstore-commit! dir dc2 "m-ab" "bilinear")))
                ;; Inject sidecar corruption ONLY on newest gen=2 (`decision_texts_2.bin`)
                (let ((p2 (decision-packstore-texts-path dir 2)))
                  (cond
                    ((fx= fault-kind 0) (%corrupt-byte! p2 6))
                    ((fx= fault-kind 1) (%truncate-file! p2 7))
                    (else (delete-file p2))))
                ;; Hydrate MUST automatically fall back to intact gen=1!
                (let ((h-fb (decision-packstore-hydrate! dir dc3 "m-ab" "bilinear")))
                  (let-values (((hit1? _st1 rw1 _p1 rt1 _l1 _c1 _we1 _pe1)
                                (epistemic-decision-collapse-lookup! dc3 k1 0.75 #f c1)))
                    ;; Now corrupt gen=1 sidecar too -> MUST fail closed with 0 hydrated!
                    (%corrupt-byte! (decision-packstore-texts-path dir 1) 6)
                    (let ((h-both (decision-packstore-hydrate! dir dc4 "m-ab" "bilinear")))
                      (and (decision-packstore-commit-receipt-ok? c1-rec)
                           (fx= (decision-packstore-commit-receipt-generation c1-rec) 1)
                           (decision-packstore-commit-receipt-ok? c2-rec)
                           (fx= (decision-packstore-commit-receipt-generation c2-rec) 2)
                           (decision-packstore-hydrate-receipt-ok? h-fb)
                           (fx= (decision-packstore-hydrate-receipt-generation h-fb) 1)
                           (eq? (decision-packstore-hydrate-receipt-status h-fb) 'hydrated-ab-fallback)
                           (fx= (decision-packstore-hydrate-receipt-hydrated-count h-fb) 1)
                           hit1? (fx= rw1 w1) (string=? rt1 t1)
                           (not (decision-packstore-hydrate-receipt-ok? h-both))
                           (fx= (decision-packstore-hydrate-receipt-hydrated-count h-both) 0))))))))
          (%rm-dir-recursive! dir))))

    ;; M37c: Monotonic `bit-epochs` tombstone immunity & live `dirty-mask` preservation!
    (property "atomic-hydrate-preserves-bit-epochs-and-dirty-mask-zero-zombies" (spec)
      (trials: 16)
      (seed: 38003)
      ((wA (gen-fixnum-range 0 1))
       (wB (gen-fixnum-range 0 1)))
      (let* ((dir (%make-temp-pack-dir "zmb"))
             (dc1 (epistemic-decision-collapse-create 32 0.75))
             (dc-mut (epistemic-decision-collapse-create 32 0.75))
             (dc-dir (epistemic-decision-collapse-create 32 0.75)))
        (unwind-protect
          (let* ((opts '("Keep" "Drain"))
                 (tA   (list-ref opts wA))
                 (tB   (list-ref opts wB))
                 (kA   (decision-collapse-canonical-key "s" "A" "Q?" opts "m-z" "bilinear" 1))
                 (kB   (decision-collapse-canonical-key "s" "B" "Q?" opts "m-z" "bilinear" 1))
                 (cA   (decision-collapse-fact-labels->cone-mask '("factAlpha")))
                 (cB   (decision-collapse-fact-labels->cone-mask '("factBeta")))
                 (bA   (fxfirst-set-bit cA)))
            (epistemic-decision-collapse-seal! dc1 kA cA 1 1 wA 0.93 tA #f #f)
            (epistemic-decision-collapse-seal! dc1 kB cB 1 1 wB 0.91 tB #f #f)
            (decision-packstore-commit! dir dc1 "m-z" "bilinear")
            ;; Case 1: Live `dc-mut` mutated `factAlpha` -> bit-epoch(bA) = 2, dirty = 0!
            (epistemic-decision-collapse-commit-fact-change! dc-mut cA)
            (let* ((be-before (epistemic-decision-collapse-bit-epoch dc-mut bA))
                   (h-mut     (decision-packstore-hydrate! dir dc-mut "m-z" "bilinear"))
                   (be-after  (epistemic-decision-collapse-bit-epoch dc-mut bA)))
              ;; Case 2: Live `dc-dir` retracted `factAlpha` -> dirty-mask has cA set!
              (epistemic-decision-collapse-retract-facts! dc-dir cA)
              (let ((h-dir (decision-packstore-hydrate! dir dc-dir "m-z" "bilinear")))
                (let-values (((hitA-m? _s1 _w1 _p1 _t1 _l1 _c1 _we1 _pe1)
                              (epistemic-decision-collapse-lookup! dc-mut kA 0.75 #f cA))
                             ((hitB-m? _s2 rwB-m _p2 rtB-m _l2 _c2 _we2 _pe2)
                              (epistemic-decision-collapse-lookup! dc-mut kB 0.75 #f cB))
                             ((hitA-d? _s3 _w3 _p3 _t3 _l3 _c3 _we3 _pe3)
                              (epistemic-decision-collapse-lookup! dc-dir kA 0.75 #f cA))
                             ((hitB-d? _s4 rwB-d _p4 rtB-d _l4 _c4 _we4 _pe4)
                              (epistemic-decision-collapse-lookup! dc-dir kB 0.75 #f cB)))
                  (and (fx>= be-before 2)
                       (fx= be-after be-before) ;; bit-epoch NEVER wiped!
                       (decision-packstore-hydrate-receipt-ok? h-mut)
                       (fx= (decision-packstore-hydrate-receipt-hydrated-count h-mut) 1)
                       (fx= (decision-packstore-hydrate-receipt-skipped-dirty h-mut) 1)
                       (not hitA-m?) ;; ZERO zombie resurrection!
                       hitB-m? (fx= rwB-m wB) (string=? rtB-m tB)
                       (decision-packstore-hydrate-receipt-ok? h-dir)
                       (not (fx= (fxand (epistemic-decision-collapse-dirty-mask dc-dir) cA) 0))
                       (fx= (decision-packstore-hydrate-receipt-hydrated-count h-dir) 1)
                       (fx= (decision-packstore-hydrate-receipt-skipped-dirty h-dir) 1)
                       (not hitA-d?)
                       hitB-d? (fx= rwB-d wB) (string=? rtB-d tB))))))
          (%rm-dir-recursive! dir)))))

  (complexity
    (law "post-atomic-hydrate-fast-lookup-O1" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (setup: (n)
        (let* ((dc (epistemic-decision-collapse-create (fxmax 32 n) 0.75))
               (k  (decision-collapse-canonical-key "s" "c" "Q?" '("A" "B") "m-o1" "bilinear" 1))
               (c  (decision-collapse-fact-labels->cone-mask '("fC"))))
          (epistemic-decision-collapse-hydrate-slots-atomic!
            dc 1 (list (vector k c 1 1 0 9400 "A")))
          (vector dc k c)))
      (op: (fx n)
        (epistemic-decision-collapse-lookup-fast
          (vector-ref fx 0) (vector-ref fx 1) 7500 #f (vector-ref fx 2)))))

  (benchmarks
    (benchmark "seqlock-decision-slab-pack-words-hot" (spec)
      (iters: 2000)
      (warmup: 200)
      (samples: 5)
      (setup: ()
        (let ((dc (epistemic-decision-collapse-create 64 0.75)))
          (epistemic-decision-collapse-seal! dc 1234567 1 1 1 0 0.92 "Drain" #f #f)
          (epistemic-decision-collapse-seal! dc 2345678 2 1 1 1 0.89 "Keep" #f #f)
          dc))
      (op: (dc)
        (let-values (((cap _w cnt _t) (decision-packstore-slab->words dc)))
          (fx+ cap cnt))))))

(define-algorithm-test-suite wave-twenty-seqlock-ab-packstore-pbt-test
  "Ceiling XXXVIII Std.Testing: Seqlock A/B PackStore & Monotonic Atomic Hydrate"
  WaveTwentySeqlockAbPackstoreSpec.)

(def wave-twenty-packstore-concurrency-and-mop-test
  (test-suite "Ceiling XXXVIII Actor-Fanout Seqlock Snapshot, Multi-Actor Commit & CLOS-MOP"
    (test-case "M37a: Concurrent Actor-Fanout seqlock writer vs snapshot produces 0 torn verdicts"
      (let* ((dc    (epistemic-decision-collapse-create 32 0.75))
             (done? (make-atomic-fxbox 0))
             (torn  (make-atomic-fxbox 0))
             (snaps (make-atomic-fxbox 0))
             (k1    (decision-collapse-canonical-key "s" "t1" "Q?" '("Alpha" "Beta") "m-fanout" "bilinear" 1))
             (c1    (decision-collapse-fact-labels->cone-mask '("fFanout"))))
        (epistemic-decision-collapse-seal! dc k1 c1 1 1 0 0.95 "Alpha" #f #f)
        (let ((writer
               (spawn
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 600)
                       (if (fxeven? i)
                         (epistemic-decision-collapse-seal! dc k1 c1 1 1 0 0.95 "Alpha" #f #f)
                         (epistemic-decision-collapse-seal! dc k1 c1 1 1 1 0.91 "Beta" #f #f))
                       (lp (fx+ i 1))))
                   (atomic-fxbox-set! done? 1 (memory-order release)))))
              (reader
               (spawn
                 (lambda ()
                   (let lp ((it 0))
                     (when (or (fx= (atomic-fxbox-ref done? (memory-order acquire)) 0) (fx< it 200))
                       (let-values (((cap words cnt texts) (decision-packstore-slab->words dc)))
                         (atomic-fxbox-fetch-add! snaps 1 (memory-order relaxed))
                         (for-each
                           (lambda (p)
                             (let* ((sid  (car p))
                                    (txt  (cdr p))
                                    (base (fx* sid +words-per-cell+))
                                    (win  (u64vector-ref words (fx+ base 4)))
                                    (pbp  (u64vector-ref words (fx+ base 5))))
                               (unless (and (fx>= pbp 0) (fx<= pbp 10000)
                                            (or (and (fx= win 0) (string=? txt "Alpha"))
                                                (and (fx= win 1) (string=? txt "Beta"))))
                                 (atomic-fxbox-fetch-add! torn 1 (memory-order relaxed)))))
                           texts))
                       (lp (fx+ it 1))))))))
          (thread-join! writer)
          (thread-join! reader)
          (check (atomic-fxbox-ref torn (memory-order acquire)) => 0)
          (check (> (atomic-fxbox-ref snaps (memory-order acquire)) 100) => #t))))

    (test-case "M37d: 4 concurrent Actors committing to same store-dir yield 0 split-brain & 0 tmp leaks"
      (let* ((dir     (%make-temp-pack-dir "mcommit"))
             (opts    '("OptA" "OptB" "OptC" "OptD"))
             (gens-mu (make-mutex 'gens))
             (gens    '())
             (fails   (make-atomic-fxbox 0)))
        (unwind-protect
          (let ((actors
                 (let lp ((aid 0) (acc '()))
                   (if (fx>= aid 4)
                     acc
                     (lp (fx+ aid 1)
                         (cons
                           (spawn
                             (lambda ()
                               (let* ((dc  (epistemic-decision-collapse-create 32 0.75))
                                      (txt (list-ref opts aid))
                                      (k   (decision-collapse-canonical-key
                                             "s" (string-append "a" (number->string aid))
                                             "Q?" opts "m-mc" "bilinear" 1))
                                      (c   (decision-collapse-fact-labels->cone-mask
                                             (list (string-append "f" (number->string aid))))))
                                 (epistemic-decision-collapse-seal! dc k c 1 1 aid 0.94 txt #f #f)
                                 (let rep ((r 0))
                                   (when (fx< r 10)
                                     (let ((rec (decision-packstore-commit! dir dc "m-mc" "bilinear")))
                                       (if (decision-packstore-commit-receipt-ok? rec)
                                         (begin
                                           (mutex-lock! gens-mu)
                                           (set! gens (cons (decision-packstore-commit-receipt-generation rec) gens))
                                           (mutex-unlock! gens-mu))
                                         (atomic-fxbox-fetch-add! fails 1 (memory-order relaxed))))
                                     (rep (fx+ r 1)))))))
                           acc))))))
            (for-each thread-join! actors)
            (let* ((dc-hyd (epistemic-decision-collapse-create 32 0.75))
                   (h-rec  (decision-packstore-hydrate! dir dc-hyd "m-mc" "bilinear"))
                   (uniq   (let ((ht (make-hash-table)))
                             (for-each (lambda (g) (hash-put! ht g #t)) gens)
                             (hash-length ht)))
                   (tmps   (filter (lambda (f) (string-contains f ".tmp.")) (directory-files dir))))
              (check (atomic-fxbox-ref fails (memory-order acquire)) => 0)
              (check (length gens) => 40)
              (check uniq => 40)
              (check (null? tmps) => #t)
              (check (decision-packstore-hydrate-receipt-ok? h-rec) => #t)
              (check (decision-packstore-hydrate-receipt-generation h-rec) => 40)
              (check (decision-packstore-hydrate-receipt-hydrated-count h-rec) => 1)))
          (%rm-dir-recursive! dir))))

    (test-case "M37c+M37e: Atomic hydrate rejects out-of-range bounds/drift & CLOS-MOP defmethod/tracked works"
      (let ((dc (epistemic-decision-collapse-create 32 0.75)))
        ;; Out-of-bounds pbp=10001 and win=-1 skipped; valid entry admitted
        (let-values (((ok1 hyd1 skip1 _st1)
                      (epistemic-decision-collapse-hydrate-slots-atomic!
                        dc 1 (list (vector 111 1 1 1 0 10001 "BadProb")
                                   (vector 222 2 1 1 -1 9000 "BadWin")
                                   (vector 333 4 1 1 0 9200 "Good")))))
          (check ok1 => #t)
          (check hyd1 => 1)
          (check skip1 => 2))
        ;; Policy drift fails closed
        (epistemic-decision-collapse-bump-policy-epoch! dc)
        (let-values (((ok2 hyd2 _skip2 st2)
                      (epistemic-decision-collapse-hydrate-slots-atomic!
                        dc 1 (list (vector 444 1 1 1 0 9500 "StalePol")))))
          (check ok2 => #f)
          (check hyd2 => 0)
          (check st2 => 'policy-drifted))
        ;; Sealed contract & ADR-0203 defmethod/tracked CLOS-MOP checks
        (check (element? EpistemicDecisionPackStoreContract EpistemicDecisionPackStore.) => #t)
        (check (engine-contract-admissible?
                 EpistemicDecisionPackStore.
                 '((seqlock-consistent? . #t) (ab-sidecar-verified? . #t)
                   (policy-matched? . #t) (cone-fresh? . #t) (prob-bp . 9500)))
               => #t)
        (check (engine-contract-admissible?
                 EpistemicDecisionPackStore.
                 '((seqlock-consistent? . #f) (prob-bp . 9500)))
               => #f)
        (check (engine-contract-admissible?
                 EpistemicDecisionPackStore.
                 '((seqlock-consistent? . #t) (prob-bp . 10001)))
               => #f)
        (let ((caps (engine-capabilities EpistemicDecisionPackStore.))
              (spec-pb (engine-specialize EpistemicDecisionPackStore. EpistemicServingRegime.))
              (spec-cn (engine-specialize EpistemicDecisionPackStore. ColdNoveltyServingRegime.)))
          (check (and (memq 'seqlock-consistent-snapshot caps)
                      (memq 'dual-gen-ab-sidecar-fallback caps)
                      (memq 'monotonic-bit-epoch-atomic-hydrate caps)
                      (memq 'per-dir-serialized-paired-commit caps)
                      #t)
                 => #t)
          (check (cdr (assq 'strategy spec-pb)) => 'cold-start-zero-gpu-ab-hydrate)
          (check (cdr (assq 'strategy spec-cn)) => 'bypass-hydration-on-cold-novelty))))
    (test-case "60-bit unboxed-word invariant enforced in RAM validator and on-disk hydrate"
        (let* ((slab  (epistemic-tlb-slab-create 4))
               (pad   (epistemic-tlb-slab-pad-words slab))
               (words (epistemic-tlb-slab-words slab)))
          (check (epistemic-slab-validate-words-unboxed? slab) => #t)
          ;; Poison a word above 2^60 so validate-words-unboxed? MUST scan all words and reject.
          (u64vector-set! words (fx+ pad 1) #x1000000000000000)
          (check (epistemic-slab-validate-words-unboxed? slab) => #f))
        ;; Poison an on-disk pack word >= 2^60 with valid recomputed CRC32C headers so only
        ;; hydrate-time 60-bit unboxed word scan rejects it.
        (let* ((dir   (%make-temp-pack-dir "unboxed-61b"))
               (seal  (epistemic-provenance-seal-create 11 22 33 1))
               (clean (make-u64vector (fx* 4 16) 0))
               (put64 (lambda (bv off v)
                        (let lp ((b 0) (rem v))
                          (when (fx< b 8)
                            (u8vector-set! bv (fx+ off b) (bitwise-and rem 255))
                            (lp (fx+ b 1) (arithmetic-shift rem -8))))))
               (rd-u8 (lambda (p)
                        (call-with-input-file p
                          (lambda (port)
                            (let* ((sz (file-info-size (file-info p)))
                                   (bv (make-u8vector sz 0)))
                              (read-subu8vector bv 0 sz port)
                              bv)))))
               (wr-u8 (lambda (p bv)
                        (call-with-output-file [path: p create: 'maybe truncate: #t]
                          (lambda (port) (write-subu8vector bv 0 (u8vector-length bv) port))))))
          (try
            (let ((crec (epistemic-slab-store-commit-raw! dir 4 clean 0 seal 'none 1)))
              (check (slab-commit-result-committed? crec) => #t)
              (let* ((ppath (epistemic-slab-pack-path dir 1))
                     (spath (epistemic-slab-superblock-path dir 1))
                     (pbuf  (rd-u8 ppath))
                     (sbuf  (rd-u8 spath)))
                (u8vector-set! pbuf (fx+ +slab-pack-header-bytes+ 7) #x10)
                (let ((new-crc (crc32c-subu8vector pbuf +slab-pack-header-bytes+ (u8vector-length pbuf))))
                  (put64 pbuf 80 new-crc)
                  (put64 pbuf 120 (crc32c-subu8vector pbuf 0 120))
                  (put64 sbuf 80 new-crc)
                  (put64 sbuf 120 (crc32c-subu8vector sbuf 0 120))
                  (wr-u8 ppath pbuf)
                  (wr-u8 spath sbuf)
                  (let-values (((cands _stale corrupt)
                                (epistemic-slab-store-hydrate-raw-candidates dir seal)))
                    (check (null? cands) => #t)
                    (check (fx>= corrupt 1) => #t)))))
            (finally (%rm-dir-recursive! dir)))))))
