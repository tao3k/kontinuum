;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXV Hygienic `Std.Testing` Specification Suite:
;;;   1. `EpistemicDecisionPackStore.` (A/B crash consistency, Castagnoli CRC32C
;;;      bit-rot rejection, 4-tuple provenance drift gating, text-hash verification,
;;;      dirty-cone filtering, hot snapshot micro-bench, sealed Record/.mix/Function.)
;;;   2. `DecisionHeadUmaLeaseEngine.` (exclusive CAS lease mutual exclusion,
;;;      O-const prefix-anchor validation complexity & hot micro-benchmark).

(import :std/test
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor)

(export decision-packstore-and-uma-lease-pbt-test
        decision-packstore-sealed-contract-test)

(def (%make-temp-pack-dir tag)
  (let ((dir (string-append "/tmp/kont-c35-pbt-" tag "-" (number->string (random-integer 1000000000)))))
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

(define-algorithm-spec DecisionPackstoreAndUmaLeaseSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicDecisionPackStore.)
  (feature: 'epistemic-decision-packstore)
  (zero-ulp?: #t)

  (properties
    (property "ab-packstore-roundtrip-and-cold-req1-zero-gpu" (spec)
      (trials: 16)
      (seed: 35001)
      ((w1 (gen-fixnum-range 0 2))
       (w2 (gen-fixnum-range 0 2)))
      (let* ((dir (%make-temp-pack-dir "rt"))
             (dc1 (epistemic-decision-collapse-create 64 0.75))
             (dc2 (epistemic-decision-collapse-create 64 0.75)))
        (unwind-protect
          (let* ((opts '("Act0" "Act1" "Act2"))
                 (t1   (list-ref opts w1))
                 (t2   (list-ref opts w2))
                 (kA   (decision-collapse-canonical-key "s" "a" "Q?" opts "m-rt" "bilinear" 1))
                 (kB   (decision-collapse-canonical-key "s" "b" "Q?" opts "m-rt" "bilinear" 1))
                 (cA   (decision-collapse-fact-labels->cone-mask '("fA")))
                 (cB   (decision-collapse-fact-labels->cone-mask '("fB"))))
            (epistemic-decision-collapse-seal! dc1 kA cA 1 1 w1 0.92 t1 #f #f)
            (epistemic-decision-collapse-seal! dc1 kB cB 1 1 w2 0.88 t2 #f #f)
            (let* ((c-rec (decision-packstore-commit! dir dc1 "m-rt" "bilinear"))
                   (h-rec (decision-packstore-hydrate! dir dc2 "m-rt" "bilinear")))
              (let-values (((hA? _sA rwA _pA rtA _lA _cA _weA _peA)
                            (epistemic-decision-collapse-lookup! dc2 kA 0.75 #f))
                           ((hB? _sB rwB _pB rtB _lB _cB _weB _peB)
                            (epistemic-decision-collapse-lookup! dc2 kB 0.75 #f)))
                (and (decision-packstore-commit-receipt-ok? c-rec)
                     (decision-packstore-hydrate-receipt-ok? h-rec)
                     (fx= (decision-packstore-hydrate-receipt-hydrated-count h-rec) 2)
                     hA? (fx= rwA w1) (string=? rtA t1)
                     hB? (fx= rwB w2) (string=? rtB t2)))))
          (%rm-dir-recursive! dir))))

    (property "provenance-drift-bitrot-and-crash-consistency" (spec)
      (trials: 12)
      (seed: 35002)
      ((w1 (gen-fixnum-range 0 1)))
      (let* ((dir (%make-temp-pack-dir "sec"))
             (dc1 (epistemic-decision-collapse-create 64 0.75)))
        (unwind-protect
          (let* ((opts '("X" "Y"))
                 (k1   (decision-collapse-canonical-key "s" "d1" "Q?" opts "m-v1" "bilinear" 1))
                 (c1   (decision-collapse-fact-labels->cone-mask '("f1"))))
            (epistemic-decision-collapse-seal! dc1 k1 c1 1 1 w1 0.95 (list-ref opts w1) #f #f)
            ;; Commit gen=1 cleanly, then simulate SIGKILL after pack on gen=2 -> fallback to gen=1!
            (let* ((c1-rec   (decision-packstore-commit! dir dc1 "m-v1" "bilinear" 'none))
                   (c2-rec   (decision-packstore-commit! dir dc1 "m-v1" "bilinear" 'after-pack))
                   (dc-bad-m (epistemic-decision-collapse-create 64 0.75))
                   (h-bad-m  (decision-packstore-hydrate! dir dc-bad-m "m-v2" "bilinear"))
                   (dc-bad-h (epistemic-decision-collapse-create 64 0.75))
                   (h-bad-h  (decision-packstore-hydrate! dir dc-bad-h "m-v1" "linear-probe"))
                   (dc-ok    (epistemic-decision-collapse-create 64 0.75))
                   (h-ok     (decision-packstore-hydrate! dir dc-ok "m-v1" "bilinear")))
              ;; Corrupt text sidecar of gen=1 -> MUST fail closed (0 hydrated)!
              (%corrupt-byte! (decision-packstore-texts-path dir 1) 8)
              (let* ((dc-rot (epistemic-decision-collapse-create 64 0.75))
                     (h-rot  (decision-packstore-hydrate! dir dc-rot "m-v1" "bilinear")))
                (and (decision-packstore-commit-receipt-ok? c1-rec)
                     (not (decision-packstore-commit-receipt-ok? c2-rec))
                     (not (decision-packstore-hydrate-receipt-ok? h-bad-m))
                     (not (decision-packstore-hydrate-receipt-ok? h-bad-h))
                     (decision-packstore-hydrate-receipt-ok? h-ok)
                     (fx= (decision-packstore-hydrate-receipt-generation h-ok) 1)
                     (not (decision-packstore-hydrate-receipt-ok? h-rot))
                     (fx= (decision-packstore-hydrate-receipt-hydrated-count h-rot) 0)))))
          (%rm-dir-recursive! dir))))

    (property "uma-lease-mutual-exclusion-and-prefix-epoch-validation" (spec)
      (trials: 160)
      (seed: 35003)
      ((a1 (gen-fixnum-range 1 50))
       (a2 (gen-fixnum-range 51 100))
       (ep (gen-fixnum-range 1 10)))
      (let ((ls (uma-lease-create)))
        (let-values (((ok1 g1) (uma-lease-try-acquire! ls a1))
                     ((ok2 g2) (uma-lease-try-acquire! ls a2)))
          (let* ((v1    (uma-lease-verify-resident! ls a1 g1))
                 (v2    (uma-lease-verify-resident! ls a2 g1))
                 (p-ok  (uma-lease-check-prefix-anchor! ls 2 8 #t ep ep 5 5 2 2))
                 (p-wep (uma-lease-check-prefix-anchor! ls 2 8 #t ep ep 6 5 2 2))
                 (p-pol (uma-lease-check-prefix-anchor! ls 2 8 #t ep ep 5 5 3 2))
                 (rel   (uma-lease-release! ls a1)))
            (let-values (((ok3 g3) (uma-lease-try-acquire! ls a2)))
              (uma-lease-release! ls a2)
              (and ok1 (fx> g1 0) (not ok2) (fx= g2 0) v1 (not v2)
                   (eq? p-ok 'hit-clean)
                   (eq? p-wep 'evict-epoch-drift)
                   (eq? p-pol 'evict-epoch-drift)
                   rel ok3 (fx> g3 g1) (uma-lease-safe? ls))))))))

  (complexity
    (law "uma-lease-prefix-anchor-check-O1" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (setup: (n) (cons (uma-lease-create) n))
      (op: (fx n)
        (uma-lease-check-prefix-anchor! (car fx) 1 16 #t 7 7 4 4 2 2))))

  (benchmarks
    (benchmark "uma-lease-hot-acquire-release" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 5)
      (setup: () (uma-lease-create))
      (op: (ls)
        (let-values (((_ok g) (uma-lease-try-acquire! ls 1)))
          (uma-lease-verify-resident! ls 1 g)
          (uma-lease-release! ls 1))))

    (benchmark "decision-slab-pack-words-hot" (spec)
      (iters: 1000)
      (warmup: 100)
      (samples: 5)
      (setup: ()
        (let ((dc (epistemic-decision-collapse-create 64 0.75)))
          (epistemic-decision-collapse-seal! dc 1234567 1 1 1 0 0.92 "Drain" #f #f)
          dc))
      (op: (dc)
        (let-values (((cap _w cnt _t) (decision-packstore-slab->words dc)))
          (fx+ cap cnt))))))

(define-algorithm-test-suite decision-packstore-and-uma-lease-pbt-test
  "Ceiling XXXV Std.Testing: EpistemicDecisionPackStore & DecisionHeadUmaLeaseEngine"
  DecisionPackstoreAndUmaLeaseSpec.)

(def decision-packstore-sealed-contract-test
  (test-suite "Ceiling XXXV Sealed Record + .mix + Function. Contract for EpistemicDecisionPackStore."
    (test-case "EpistemicDecisionPackStore. satisfies sealed EpistemicDecisionPackStoreContract and .mix derivation"
      (check (element? AlgorithmContract EpistemicDecisionPackStore.) => #t)
      (check (element? EpistemicDecisionPackStoreContract EpistemicDecisionPackStore.) => #t)
      (let ((derived (derive-epistemic-decision-packstore
                       (.o complexity-class: 'O-linear-slab-hydrate-custom))))
        (check (element? EpistemicDecisionPackStoreContract derived) => #t)
        (check (.@ derived zero-ffi?) => #t))
      ;; Tracked CLOS-MOP admissibility guards (`prob-bp <= 10000` and `slot-id < soft-limit`)
      (check (engine-contract-admissible? EpistemicDecisionPackStore. '((prob-bp . 9500))) => #t)
      (check (engine-contract-admissible? EpistemicDecisionPackStore. '((prob-bp . 10001))) => #f)
      (check (engine-contract-admissible? DecisionHeadUmaLeaseEngine.
               '((slot-id . 3) (soft-limit . 8))) => #t)
      (check (engine-contract-admissible? DecisionHeadUmaLeaseEngine.
               '((slot-id . 8) (soft-limit . 8))) => #f)
      ;; Still-slab prefix-seed clamping (`slot-id/slot-epoch/world-ep >= 0` preserved, negative clamped to 0)
      (let* ((ul  (uma-lease-create))
             (vec (uma-lease-slab-words ul))
             (pad (uma-lease-cell-slab-pad (uma-lease-cell ul))))
        (uma-lease-record-prefix-seed! ul 2 9 11 13)
        (check (u64vector-ref vec (fx+ pad 12)) => 2)
        (check (u64vector-ref vec (fx+ pad 13)) => 9)
        (check (u64vector-ref vec (fx+ pad 14)) => 11)
        (uma-lease-record-prefix-seed! ul -1 -5 -7 13)
        (check (u64vector-ref vec (fx+ pad 12)) => 0)
        (check (u64vector-ref vec (fx+ pad 13)) => 0)
        (check (u64vector-ref vec (fx+ pad 14)) => 0)))))
