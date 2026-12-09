;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIX (Wave-21) Hygienic `Std.Testing` Specification Suite:
;;; ARM64-Fenced Tombstone-Free EMMU Directory (Knuth Algorithm R),
;;; Single-Pass Atomic Slab+Dir Hydration with Wave-20 A/B Fallback,
;;; Exact-Once Probationary Graduation & Typed Lock-Free `ShortCircuitEmmu.`
;;; (Defects M38a-M38e).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@ .call .o)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)

(export wave-twentyone-emmu-spec-pbt-test
        wave-twentyone-emmu-directory-hydrate-and-mop-test)

(def (%make-temp-emmu-dir tag)
  (let ((dir (string-append "/tmp/kont-w21-pbt-" tag "-" (number->string (random-integer 1000000000)))))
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
    (u8vector-set! buf off (fxxor (u8vector-ref buf off) #x5A))
    (let ((p (open-output-file path)))
      (write-subu8vector buf 0 sz p)
      (force-output p)
      (close-output-port p))))

(def (%make-fwht5 (seed : :fixnum))
  (let ((v (make-u64vector 5 0)))
    (u64vector-set! v 0 (fxand (fx* seed 2654435761) #xFFFFFFF))
    (u64vector-set! v 1 (fxand (fx* (fx+ seed 1) 1597334677) #xFFFFFFF))
    (u64vector-set! v 2 (fxand (fx* (fx+ seed 2) 2246822519) #xFFFFFFF))
    (u64vector-set! v 3 (fxand (fx* (fx+ seed 3) 3266489917) #xFFFFFFF))
    (u64vector-set! v 4 (fxand seed #xFFFF))
    v))

(def (%make-test-eva (id : :fixnum) (legal-choices : :fixnum := 4))
  (make-eva (fx+ 10000 (fx* id 17))
            (fx+ 100 id)
            (fx+ 7 (fxremainder id 5))
            #xFF
            (%make-fwht5 id)
            legal-choices
            #f))

;; ============================================================================
;; Suite 1: Declarative `Std.Testing` Spec (Properties + O-const Complexity + Hot Bench)
;; ============================================================================

(define-algorithm-spec WaveTwentyOneEmmuSeqlockDirSpec. [AlgorithmVerificationSpec.]
  (engine: ShortCircuitEmmu.)
  (feature: 'short-circuit-emmu)
  (zero-ulp?: #t)

  (properties
    ;; M38a+M38b: Random install/overwrite/revoke sequences preserve exact 1-to-1 bijection!
    (property "knuth-backward-shift-dir-preserves-exact-bijection" (spec)
      (trials: 48)
      (seed: 39001)
      ((seed-val (gen-fixnum-range 1 100000)))
      (let ((slab (gambit-emmu-slab-create 4))
            (fw   (%make-fwht5 9))
            (fn   (lambda (c) c))
            (live (make-vector 4 0)))
        (let lp ((step 0) (rng seed-val))
          (when (fx< step 28)
            (let* ((nxt  (bitwise-and (+ (* rng 1103515245) 12345) #x7FFFFFFF))
                   (slot (fxand nxt 3))
                   (act  (fxremainder (fxarithmetic-shift-right nxt 4) 12)))
              (if (fx< act 4)
                (begin
                  (gambit-emmu-slab-revoke-with-dir! slab slot)
                  (vector-set! live slot 0))
                (let ((k (fx+ 1 (fx* act 2))))
                  (let lp-c ((j 0))
                    (when (fx< j 4)
                      (when (and (not (fx= j slot)) (fx= (vector-ref live j) k))
                        (vector-set! live j 0))
                      (lp-c (fx+ j 1))))
                  (gambit-emmu-slab-install-with-dir! slab slot k (fx+ 500 k) #xF 1 fw fn)
                  (vector-set! live slot k)))
              (lp (fx+ step 1) nxt))))
        (let ((expected-cnt 0) (ok? #t))
          (let lp-v ((s 0))
            (when (fx< s 4)
              (let ((k (vector-ref live s)))
                (when (fx> k 0)
                  (set! expected-cnt (fx+ expected-cnt 1))
                  (unless (fx= (gambit-emmu-slab-dir-lookup slab k) s)
                    (set! ok? #f))))
              (lp-v (fx+ s 1))))
          (and ok? (fx= (gambit-emmu-slab-dir-count slab) expected-cnt)))))

    ;; M38b: Revoking any installed slot cleanly restores L1SlcMicroCoreLevel (0 ghost L2 bypass).
    (property "revoked-slot-restores-l1-without-ghost-l2-bypass" (spec)
      (trials: 32)
      (seed: 39002)
      ((eid (gen-fixnum-range 1 500)))
      (let* ((emmu (make-short-circuit-emmu-instance "w21-l1-prop" 16))
             (eva  (%make-test-eva eid 4))
             (slot (fxremainder eid 16)))
        (.call emmu install-l0! slot eva (lambda (x) x))
        (let-values (((lv0 s0 _) (.call emmu translate eva)))
          (.call emmu subsumption-gc! (list slot))
          (let-values (((lv1 s1 _) (.call emmu translate eva)))
            (and (eq? (.@ lv0 level-name) 'l0-morphism-tlb)
                 (fx= s0 slot)
                 (eq? (.@ lv1 level-name) 'l1-slc-micro-core)
                 (fx= s1 -1)
                 (fx= (cdr (assq 'active-bytes (.call emmu stats))) 0)))))))

  (complexity
    (law "fenced-l0-emmu-translate-O1" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (setup: (n)
        (let* ((emmu (make-short-circuit-emmu-instance "w21-o1" (fxmin 1024 n)))
               (eva  (%make-test-eva 42 4)))
          (.call emmu install-l0! 5 eva (lambda (x) x))
          (cons emmu eva)))
      (op: (fx n)
        (let-values (((lvl _s _h) (.call (car fx) translate (cdr fx))))
          (.@ lvl level-name)))))

  (benchmarks
    (benchmark "arm-fenced-dir-lookup-and-l0-tlb-hot" (spec)
      (iters: 3000)
      (warmup: 300)
      (samples: 5)
      (setup: ()
        (let* ((slab (gambit-emmu-slab-create 64))
               (fw   (%make-fwht5 7)))
          (gambit-emmu-slab-install-with-dir! slab 5 12345 9999 #xFF 3 fw (lambda (x) x))
          (cons slab fw)))
      (op: (fx)
        (let* ((slab (car fx))
               (sl   (gambit-emmu-slab-dir-lookup slab 12345)))
          (and (fx>= sl 0)
               (gambit-emmu-slab-lookup-proc-fast slab sl 9999 #xFF 3 (cdr fx))))))))

(define-algorithm-test-suite wave-twentyone-emmu-spec-pbt-test
  "Ceiling XXXIX Std.Testing: ARM64-Fenced EMMU Directory, Bijection & O-const Translate"
  WaveTwentyOneEmmuSeqlockDirSpec.)

;; ============================================================================
;; Suite 2: Deterministic Collision Cluster, A/B Hydrate, Exact-Once Grad & CLOS-MOP
;; ============================================================================

(def wave-twentyone-emmu-directory-hydrate-and-mop-test
  (test-suite "Wave-21 Ceiling XXXIX: Collision Cluster, A/B Hydrate, Exact-Once Grad & CLOS-MOP"

    (test-case "M38b-1: Hash-collision cluster backward-shift delete preserves all surviving keys"
      (let* ((slab (gambit-emmu-slab-create 8))
             (fw   (%make-fwht5 1))
             (h0   (lambda (c) (cons 'h0 c)))
             (h1   (lambda (c) (cons 'h1 c)))
             (h2   (lambda (c) (cons 'h2 c)))
             (h3   (lambda (c) (cons 'h3 c))))
        (check (gambit-emmu-slab-install-with-dir! slab 0 1  101 #xF 1 fw h0) => #t)
        (check (gambit-emmu-slab-install-with-dir! slab 1 17 102 #xF 1 fw h1) => #t)
        (check (gambit-emmu-slab-install-with-dir! slab 2 33 103 #xF 1 fw h2) => #t)
        (check (gambit-emmu-slab-install-with-dir! slab 3 49 104 #xF 1 fw h3) => #t)
        (check (gambit-emmu-slab-dir-count slab) => 4)
        (check (gambit-emmu-slab-revoke-with-dir! slab 0) => #t)
        (check (gambit-emmu-slab-dir-count slab) => 3)
        (check (gambit-emmu-slab-dir-lookup slab 1)  => -1)
        (check (gambit-emmu-slab-dir-lookup slab 17) => 1)
        (check (gambit-emmu-slab-dir-lookup slab 33) => 2)
        (check (gambit-emmu-slab-dir-lookup slab 49) => 3)
        (check (gambit-emmu-slab-revoke-with-dir! slab 2) => #t)
        (check (gambit-emmu-slab-dir-count slab) => 2)
        (check (gambit-emmu-slab-dir-lookup slab 33) => -1)
        (check (gambit-emmu-slab-dir-lookup slab 17) => 1)
        (check (gambit-emmu-slab-dir-lookup slab 49) => 3)))

    (test-case "M38b-2: 400 install/revoke churn cycles NEVER saturate 16-cell directory + slot overwrite evicts old key"
      (let* ((emmu (make-short-circuit-emmu-instance "w21-churn" 16))
             (evaA (%make-test-eva 1 4))
             (evaB (%make-test-eva 2 4))
             (fnA  (lambda (x) (cons 'A x)))
             (fnB  (lambda (x) (cons 'B x))))
        (.call emmu install-l0! 1 evaA fnA)
        (.call emmu install-l0! 1 evaB fnB)
        (check (cdr (assq 'active-bytes (.call emmu stats))) => 128)
        (let-values (((lvlA _sA _ha) (.call emmu translate evaA))
                     ((lvlB slB _hb) (.call emmu translate evaB)))
          (check (.@ lvlA level-name) => 'l1-slc-micro-core)
          (check (.@ lvlB level-name) => 'l0-morphism-tlb)
          (check slB => 1))
        (.call emmu subsumption-gc! '(1))
        (let lp ((i 0))
          (when (fx< i 400)
            (let* ((ev (%make-test-eva (fx+ 100 i) 4))
                   (sl (fxremainder i 16)))
              (.call emmu install-l0! sl ev fnA)
              (let-values (((lv s _) (.call emmu translate ev)))
                (check (.@ lv level-name) => 'l0-morphism-tlb)
                (check s => sl))
              (.call emmu subsumption-gc! (list sl)))
            (lp (fx+ i 1))))
        (check (cdr (assq 'active-bytes (.call emmu stats))) => 0)
        (check (gambit-emmu-slab-dir-count (short-circuit-emmu-state-slab (.@ emmu rt-state))) => 0)))

    (test-case "M38c: Single-pass atomic hydrate with Wave-20 A/B fallback & stale warm-residual clearing"
      (let ((dir (%make-temp-emmu-dir "ab-hydrate")))
        (unwind-protect
          (let* ((seal (make-epistemic-provenance-seal 1001 2002 1 3003))
                 (emmu1 (make-short-circuit-emmu-instance "w21-src" 16))
                 (eva0 (%make-test-eva 10 4))
                 (eva1 (%make-test-eva 20 4))
                 (eva2 (%make-test-eva 30 4))
                 (fn0  (lambda (x) (cons 'r10 x)))
                 (fn1  (lambda (x) (cons 'r20 x)))
                 (fn2  (lambda (x) (cons 'r30 x)))
                 (resolve (lambda (rid _gid)
                            (cond ((fx= rid 10) fn0)
                                  ((fx= rid 20) fn1)
                                  ((fx= rid 30) fn2)
                                  (else #f)))))
            (.call emmu1 install-l0! 0 eva0 fn0 'warm-0 16 10 100)
            (.call emmu1 install-l0! 1 eva1 fn1 'warm-1 16 20 200)
            (let ((c1 (.call emmu1 commit-slab! dir seal)))
              (check (slab-commit-result-committed? c1) => #t)
              (check (slab-commit-result-generation c1) => 1))
            (.call emmu1 install-l0! 2 eva2 fn2 'warm-2 16 30 300)
            (let ((c2 (.call emmu1 commit-slab! dir seal)))
              (check (slab-commit-result-committed? c2) => #t)
              (check (slab-commit-result-generation c2) => 2))
            ;; Corrupt Gen 2's `.pack` file (`slab_2.pack`)
            (let ((pack-b (string-append dir "/slab_2.pack")))
              (check (file-exists? pack-b) => #t)
              (%corrupt-byte! pack-b 64))
            (let ((emmu2 (make-short-circuit-emmu-instance "w21-dst" 16)))
              (check (.call emmu2 boot-online!) => #f)
              (hash-put! (short-circuit-emmu-state-warm-residuals (.@ emmu2 rt-state)) 0 'stale-warm)
              (let ((hres (.call emmu2 hydrate-slab! dir seal resolve)))
                (check (.@ hres hydrated-from-disk?) => #t)
                (check (.@ hres fallback-used?) => #t)
                (check (.@ hres generation) => 1)
                (check (.@ hres rebound-closures) => 2)
                (check (.@ hres slab-ready?) => #t)
                (check (hash-length (short-circuit-emmu-state-warm-residuals (.@ emmu2 rt-state))) => 0)
                (check (cdr (assq 'active-bytes (.call emmu2 stats))) => 256)
                (check (.call emmu2 boot-online!) => #t)
                (let-values (((lv0 s0 _h0) (.call emmu2 translate eva0))
                             ((lv1 s1 _h1) (.call emmu2 translate eva1))
                             ((lv2 s2 _h2) (.call emmu2 translate eva2)))
                  (check (.@ lv0 level-name) => 'l0-morphism-tlb)
                  (check s0 => 0)
                  (check (.@ lv1 level-name) => 'l0-morphism-tlb)
                  (check s1 => 1)
                  (check (.@ lv2 level-name) => 'l1-slc-micro-core)
                  (check s2 => -1)))))
          (%rm-dir-recursive! dir))))

    (test-case "M38d: Concurrent multi-Actor confirm-hit! fires graduation & NVMe eviction EXACTLY ONCE"
      (let* ((emmu (make-short-circuit-emmu-instance "w21-grad" 16))
             (eva  (%make-test-eva 77 4))
             (fn   (lambda (x) x))
             (barrier (make-atomic-fxbox 0))
             (n-actors 4))
        (.call emmu install-l0! 3 eva fn 'warm-res-77)
        (let ((threads
                (let lp ((i 0) (acc '()))
                  (if (fx>= i n-actors)
                    acc
                    (lp (fx+ i 1)
                        (cons
                          (spawn
                            (lambda ()
                              (atomic-fxbox-fetch-add! barrier 1 (memory-order acquire-release))
                              (let spin ()
                                (when (fx< (atomic-fxbox-ref barrier (memory-order acquire)) n-actors)
                                  (thread-yield!) (spin)))
                              (let lp2 ((k 0))
                                (when (fx< k 100)
                                  (.call emmu confirm-hit! 3)
                                  (lp2 (fx+ k 1))))))
                          acc))))))
          (for-each thread-join! threads))
        (let ((st (.call emmu stats)))
          (check (cdr (assq 'graduations st)) => 1)
          (check (cdr (assq 'nvme-evictions st)) => 1)
          (check (gambit-emmu-slab-graduated? (short-circuit-emmu-state-slab (.@ emmu rt-state)) 3) => #t))
        (let-values (((new-r _w) (.call emmu record-deopt! 3 5)))
          (check new-r => 4)
          (check (gambit-emmu-slab-graduated? (short-circuit-emmu-state-slab (.@ emmu rt-state)) 3) => #f))
        (check (.call emmu confirm-hit! 3) => #f)
        (check (.call emmu confirm-hit! 3) => #f)
        (check (.call emmu confirm-hit! 3) => #t)
        (check (.call emmu confirm-hit! 3) => #t)
        (check (cdr (assq 'graduations (.call emmu stats))) => 2)))

    (test-case "M38e: Typed short-circuit-emmu-state & ADR-0203 defmethod/tracked CLOS-MOP"
      (let* ((emmu (make-short-circuit-emmu-instance "w21-mop" 16))
             (rs   (.@ emmu rt-state))
             (st   (.@ emmu state)))
        (check (short-circuit-emmu-state? rs) => #t)
        (check (eq? (short-circuit-emmu-state-slab rs) (hash-ref st 'slab)) => #t)
        (check (eq? (short-circuit-emmu-state-tx-ring rs) (hash-ref st 'tx-ring)) => #t)
        (check (engine-contract-admissible? ShortCircuitEmmu.
                 '((seqlock-fenced? . #t) (dir-tombstone-free? . #t)
                   (slab-ready? . #t) (active-bytes . 256) (quota-bytes . 4096)))
               => #t)
        (check (engine-contract-admissible? ShortCircuitEmmu.
                 '((seqlock-fenced? . #f) (dir-tombstone-free? . #t) (slab-ready? . #t)))
               => #f)
        (check (engine-contract-admissible? ShortCircuitEmmu.
                 '((active-bytes . 8192) (quota-bytes . 4096)))
               => #f)
        (let ((caps (engine-capabilities ShortCircuitEmmu.)))
          (check (and (memq 'arm-fenced-seqlock-slab caps) #t) => #t)
          (check (and (memq 'knuth-backward-shift-directory caps) #t) => #t)
          (check (and (memq 'exact-once-probationary-graduation caps) #t) => #t))
        (let ((pb (engine-specialize ShortCircuitEmmu. PostBandwidthServingRegime.))
              (cn (engine-specialize ShortCircuitEmmu. ColdNoveltyServingRegime.)))
          (check (cdr (assq 'strategy pb)) => 'lockfree-l0-morphism-tlb-short-circuit)
          (check (cdr (assq 'strategy cn)) => 'bypass-l0-l1-on-cold-novelty))))))
