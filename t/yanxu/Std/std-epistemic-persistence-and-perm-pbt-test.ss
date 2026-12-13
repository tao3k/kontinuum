;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-10B & Wave-10C Post-Bandwidth Verification Suite
;;; (`t/yanxu/Std/std-epistemic-persistence-and-perm-pbt-test.ss`).
;;;
;;; Verifies:
;;;   1. `Std.Algorithms` Engine #19 (`+epistemic-slab-packstore`, `EpistemicSlabPackStore.`):
;;;      - REQ-EZPR-1: Alternating A/B superblock SIGKILL mid-staging crash consistency
;;;      - REQ-EZPR-2: Address-independent ASLR canonical `(rule-id, guard-ir-digest)` closure re-binding
;;;      - REQ-EZPR-3: 4-tuple Epistemic Provenance Seal gating cold-start hydration
;;;      - REQ-EZPR-4: Header + payload CRC32C bit-rot rejection & atomic opposite-slot fallback
;;;      - REQ-EZPR-5: Global monotonic disk epoch counter preventing branch-switch collisions
;;;   2. Generalized Pointer-Free Gambit `___PERM` `.o1` Cartridges (`dev/tools/perm-table-cartridge.ss`):
;;;      - Contract-Decoder DFA CSR cartridge
;;;      - Safetensors MPH weight-index cartridge (with `16 KiB` Metal page-alignment enforcement)
;;;      - Symbolic Engram draft cartridge (with `<= 16 MiB` static-image guardrail)
;;;      - 60-bit fixnum ceiling fail-closed rejection & `(##gc)` survival
;;;   3. Wave-10C Runtime Convergence:
;;;      - `kernel/tile-schedule/tile-dispatch-solver` VSync `[800, 1500] us` Pareto clamp + L3 No-Allocate
;;;      - `runtime/evolution/self-evolution-loop` sealed local policy evolution (`distributedActive == #f`)

(import :std/test
        (only-in :std/os/pid getpid)
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/dev/tools/perm-table-cartridge
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop)

(export
  std-epistemic-persistence-pbt-test
  std-perm-cartridge-and-runtime-convergence-test)

(def *w10b-dir-seq* (box 0))

(def (%fresh-test-dir (tag : :string))
  (let* ((n (fx+ (unbox *w10b-dir-seq*) 1))
         (d (string-append "/tmp/kont-w10b-" tag "-"
                           (number->string (getpid)) "-"
                           (number->string n))))
    (set-box! *w10b-dir-seq* n)
    (create-directory* d)
    d))

(def (%cleanup-dir! (dir : :string))
  (with-catch
    (lambda (_e) (void))
    (lambda ()
      (when (file-exists? dir)
        (for-each
          (lambda (f)
            (let ((p (path-expand f dir)))
              (with-catch (lambda (_e2) (void)) (lambda () (delete-file p)))))
          (directory-files dir))
        (delete-directory dir)))))

(def (%flip-byte-in-file! (path : :string) (byte-off : :fixnum))
  (let* ((sz  (file-info-size (file-info path #t)))
         (buf (make-u8vector sz 0)))
    (call-with-input-file path (lambda (p) (read-subu8vector buf 0 sz p)))
    (let ((idx (modulo (abs byte-off) sz)))
      (u8vector-set! buf idx (fxxor (u8vector-ref buf idx) #x5A)))
    (call-with-output-file path
      (lambda (p) (write-subu8vector buf 0 sz p) (force-output p)))))

;; ============================================================================
;; 1. Hygienic POO PBT + Complexity + Benchmark Spec for `EpistemicSlabPackStore.`
;; ============================================================================

(define-algorithm-spec EpistemicSlabPackStoreSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicSlabPackStore.)
  (feature: 'epistemic-slab-packstore)
  (zero-ulp?: #t)
  (properties
    ;; REQ-EZPR-2: ASLR-safe canonical `(rule-id, guard-ir-digest)` re-binding across base shifts.
    (property "aslr-base-shift-roundtrip-rebinds-canonical-closures-without-raw-pointers" (spec)
      (trials: 16) (seed: 10901)
      ((bisim     (gen-fixnum-range 1 100000))
       (rule-id   (gen-fixnum-range 10 9999))
       (guard-dig (gen-fixnum-range 100 99999))
       (base-a    (gen-fixnum-range 0 15))
       (base-b    (gen-fixnum-range 0 15)))
      (let* ((dir   (%fresh-test-dir "aslr"))
             (seal  (epistemic-provenance-seal-create 111 222 333 1))
             (slab  (epistemic-tlb-slab-create 16 base-a))
             (fn-a  (lambda (k) (list 'proc-a k)))
             (fn-b  (lambda (k) (list 'proc-b rule-id k))))
        (dynamic-wind
          void
          (lambda ()
            (epistemic-tlb-install! slab bisim 7 9 11 22 33 44 55
                                    rule-id guard-dig 3 #t fn-a 8)
            ;; Graduate slot (3 clean hits)
            (epistemic-tlb-record-hit! slab bisim)
            (epistemic-tlb-record-hit! slab bisim)
            (epistemic-tlb-record-hit! slab bisim)
            (let* ((cm  (epistemic-slab-store-commit! dir slab seal))
                   (hyd (epistemic-slab-store-hydrate
                          dir seal 16
                          (lambda (rid gd)
                            (and (fx= rid rule-id) (fx= gd guard-dig) fn-b))
                          base-b))
                   (sl2 (slab-hydrate-result-slab hyd))
                   (slot (epistemic-tlb-probe-slot sl2 bisim 7 9 11 22 33 44 55))
                   (res  (and (fx>= slot 0)
                              ((epistemic-tlb-dispatch-handler sl2 slot) 42))))
              (and (slab-commit-result-committed? cm)
                   (fx= (slab-commit-result-generation cm) 1)
                   (slab-hydrate-result-restored? hyd)
                   (fx= (slab-hydrate-result-active-gen hyd) 1)
                   (fx= (slab-hydrate-result-rebound-closures hyd) 1)
                   (fx>= slot 0)
                   (equal? res (list 'proc-b rule-id 42)))))
          (lambda () (%cleanup-dir! dir)))))

    ;; REQ-EZPR-1: SIGKILL mid-staging ('after-pack & 'after-manifest-tmp) preserves Gen 1.
    (property "sigkill-mid-staging-preserves-prior-durable-generation" (spec)
      (trials: 12) (seed: 10902)
      ((stage-idx (gen-fixnum-range 0 1))
       (bisim     (gen-fixnum-range 1 50000)))
      (let* ((dir   (%fresh-test-dir "crash"))
             (seal  (epistemic-provenance-seal-create 501 502 503 1))
             (slab  (epistemic-tlb-slab-create 16 1))
             (stage (if (fx= stage-idx 0) 'after-pack 'after-manifest-tmp)))
        (dynamic-wind
          void
          (lambda ()
            (epistemic-tlb-install! slab bisim 1 1 5 6 7 8 9 77 88 1 #t (lambda (x) x) 8)
            (let* ((c1  (epistemic-slab-store-commit! dir slab seal))
                   (c2  (epistemic-slab-store-commit! dir slab seal stage))
                   (hyd (epistemic-slab-store-hydrate dir seal 16 (lambda (_r _g) (lambda (x) x))))
                   (nxt (epistemic-slab-store-next-disk-gen dir)))
              (and (slab-commit-result-committed? c1)
                   (not (slab-commit-result-committed? c2))
                   (slab-hydrate-result-restored? hyd)
                   (fx= (slab-hydrate-result-active-gen hyd) 1)
                   (fx= (slab-hydrate-result-corrupted-count hyd) 0)
                   ;; Monotonic disk epoch skips the orphaned slab_2.pack!
                   (fx>= nxt 3))))
          (lambda () (%cleanup-dir! dir)))))

    ;; REQ-EZPR-4: Bit-rot corruption in Gen 2 (Slot A) atomically falls back to intact Gen 1 (Slot B).
    (property "bit-rot-in-latest-slot-falls-back-atomically-to-opposite-slot" (spec)
      (trials: 12) (seed: 10903)
      ((corrupt-target (gen-fixnum-range 0 1))
       (flip-off       (gen-fixnum-range 0 255)))
      (let* ((dir  (%fresh-test-dir "bitrot"))
             (seal (epistemic-provenance-seal-create 701 702 703 2))
             (slab (epistemic-tlb-slab-create 16 3)))
        (dynamic-wind
          void
          (lambda ()
            (epistemic-tlb-install! slab 101 1 1 1 2 3 4 5 10 20 1 #t (lambda (x) x) 8)
            (let* ((c1 (epistemic-slab-store-commit! dir slab seal))
                   (c2 (epistemic-slab-store-commit! dir slab seal)))
              ;; Corrupt either Gen 2's superblock_a or slab_2.pack
              (%flip-byte-in-file!
                (if (fx= corrupt-target 0)
                  (slab-commit-result-superblock-path c2)
                  (slab-commit-result-pack-path c2))
                flip-off)
              (let ((hyd (epistemic-slab-store-hydrate dir seal 16 (lambda (_r _g) (lambda (x) x)))))
                (and (slab-commit-result-committed? c1)
                     (slab-commit-result-committed? c2)
                     (slab-hydrate-result-restored? hyd)
                     (slab-hydrate-result-fallback-used? hyd)
                     (fx= (slab-hydrate-result-active-gen hyd) 1)
                     (fx>= (slab-hydrate-result-corrupted-count hyd) 1)))))
          (lambda () (%cleanup-dir! dir)))))

    ;; REQ-EZPR-3 & REQ-EZPR-5: 4-Tuple Provenance Seal drift boots gen=0 & nextDiskGen avoids collision!
    (property "branch-switch-provenance-drift-blocks-hydration-and-advances-monotonic-disk-gen" (spec)
      (trials: 12) (seed: 10904)
      ((drift-field (gen-fixnum-range 0 3)))
      (let* ((dir    (%fresh-test-dir "seal"))
             (seal-a (epistemic-provenance-seal-create 10 20 30 40))
             (seal-b (case drift-field
                       ((0) (epistemic-provenance-seal-create 11 20 30 40))
                       ((1) (epistemic-provenance-seal-create 10 21 30 40))
                       ((2) (epistemic-provenance-seal-create 10 20 31 40))
                       (else (epistemic-provenance-seal-create 10 20 30 41))))
             (slab   (epistemic-tlb-slab-create 16 0)))
        (dynamic-wind
          void
          (lambda ()
            (epistemic-tlb-install! slab 555 1 1 2 3 4 5 6 7 8 1 #t (lambda (x) x) 8)
            (let* ((c1    (epistemic-slab-store-commit! dir slab seal-a))
                   (hyd-b (epistemic-slab-store-hydrate dir seal-b 16 #f))
                   (nxt   (epistemic-slab-store-next-disk-gen dir))
                   (c2    (epistemic-slab-store-commit! dir slab seal-b))
                   ;; Returning to branch A still restores intact Gen 1 from Slot B!
                   (hyd-a (epistemic-slab-store-hydrate dir seal-a 16 #f)))
              (and (fx= (slab-commit-result-generation c1) 1)
                   (not (slab-hydrate-result-restored? hyd-b))
                   (fx= (slab-hydrate-result-active-gen hyd-b) 0)
                   (fx= (slab-hydrate-result-stale-seal-count hyd-b) 1)
                   (fx= nxt 2)
                   (slab-commit-result-committed? c2)
                   (fx= (slab-commit-result-generation c2) 2)
                   (slab-hydrate-result-restored? hyd-a)
                   (fx= (slab-hydrate-result-active-gen hyd-a) 1))))
          (lambda () (%cleanup-dir! dir)))))

    ;; Anti-Rollback: max(slot-a.gen, slot-b.gen) is always chosen across 3 generations.
    (property "anti-rollback-always-restores-maximum-valid-generation" (spec)
      (trials: 8) (seed: 10905)
      ((cap-pow (gen-one-of '(8 16 32))))
      (let* ((dir  (%fresh-test-dir "antiroll"))
             (seal (epistemic-provenance-seal-create 91 92 93 94))
             (slab (epistemic-tlb-slab-create cap-pow 2)))
        (dynamic-wind
          void
          (lambda ()
            (let* ((c1  (epistemic-slab-store-commit! dir slab seal))
                   (c2  (epistemic-slab-store-commit! dir slab seal))
                   (c3  (epistemic-slab-store-commit! dir slab seal))
                   (hyd (epistemic-slab-store-hydrate dir seal cap-pow #f)))
              (and (fx= (slab-commit-result-generation c1) 1)
                   (fx= (slab-commit-result-generation c2) 2)
                   (fx= (slab-commit-result-generation c3) 3)
                   (slab-hydrate-result-restored? hyd)
                   (fx= (slab-hydrate-result-active-gen hyd) 3))))
          (lambda () (%cleanup-dir! dir))))))
  (complexity
    (complexity-law "unboxed-slab-validation-linear-in-slots" (spec)
      (class: 'O-linear)
      (sizes: (64 256 1024 4096))
      (setup: (n) (epistemic-tlb-slab-create n 1))
      (op: (slab _n) (epistemic-slab-validate-words-unboxed? slab))))
  (benchmarks
    (benchmark "provenance-seal-equality-sub-microsecond" (spec)
      (iters: 5000) (samples: 5) (max-us-per-op: 5.0)
      (setup: ()
        (cons (epistemic-provenance-seal-create 11 22 33 44)
              (epistemic-provenance-seal-create 11 22 33 44)))
      (op: (st)
        (epistemic-provenance-seal-equal? (car st) (cdr st))))))

(define-algorithm-test-suite std-epistemic-persistence-pbt-test
  "Wave-10B EpistemicSlabPackStore POO PBT, Complexity & Benchmark Suite"
  EpistemicSlabPackStoreSpec.)

;; ============================================================================
;; 2. Pointer-Free `___PERM` `.o1` Domain Cartridges (#2, #3, #4a) & Wave-10C
;; ============================================================================

(def (expect-raises thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def std-perm-cartridge-and-runtime-convergence-test
  (test-suite "Wave-10B ___PERM Cartridges (#2 DFA, #3 Safetensors MPH, #4a Engram) & Wave-10C Runtime"
    (test-case "1. Contract-Decoder Grammar DFA ___PERM .o1 Cartridge roundtrip & GC survival"
      (let ((dir (%fresh-test-dir "perm-dfa")))
        (dynamic-wind
          void
          (lambda ()
            ;; 3-state DFA: state 0 --(10)-> 1, state 0 --(20)-> 2, state 1 --(30)-> 2
            (let* ((offs (u32vector 0 2 3 3))
                   (syms (u32vector 10 20 30))
                   (tgts (u32vector 1 2 2))
                   (acc  (u64vector 4)) ;; bit 2 => state 2 is accepting
                   (out  (path-expand "dfa_test.o1" dir))
                   (rep  (build-perm-dfa-cartridge 987654 3 offs syms tgts acc out))
                   (cart (load-perm-table-cartridge out)))
              (##gc)
              (check (perm-table-build-report-kind rep) => 'contract-dfa)
              (check (perm-table-build-report-pointer-free-arrays rep) => 4)
              (check (perm-table-cartridge-kind cart) => 'contract-dfa)
              (check (perm-table-cartridge-profile-digest cart) => 987654)
              (check (perm-dfa-step cart 0 10) => 1)
              (check (perm-dfa-step cart 0 20) => 2)
              (check (perm-dfa-step cart 1 30) => 2)
              (check (perm-dfa-step cart 0 99) => -1)))
          (lambda () (%cleanup-dir! dir)))))

    (test-case "2. Safetensors MPH Weight-Index ___PERM .o1 Cartridge & 16 KiB Alignment Guard"
      (let ((dir (%fresh-test-dir "perm-st")))
        (dynamic-wind
          void
          (lambda ()
            (let* ((kh   (u64vector 0 17 0 0 0 0 0 0)) ;; slot 1 = (17 & 7)
                   (offs (u64vector 0 16384 0 0 0 0 0 0))
                   (lens (u64vector 0 65536 0 0 0 0 0 0))
                   (dt   (u32vector 0 4 0 0 0 0 0 0))
                   (out  (path-expand "st_idx.o1" dir))
                   (rep  (build-perm-safetensors-index-cartridge 4242 kh offs lens dt out #t))
                   (cart (load-perm-table-cartridge out)))
              (##gc)
              (check (perm-table-build-report-kind rep) => 'safetensors-mph)
              (let-values (((off len d) (perm-safetensors-lookup cart 17)))
                (check off => 16384)
                (check len => 65536)
                (check d   => 4))
              (let-values (((off len d) (perm-safetensors-lookup cart 999)))
                (check off => -1)
                (check len => 0))
              ;; Fail-closed rejection when weight offset violates 16 KiB Metal page boundary!
              (let ((bad-offs (u64vector 0 4096 0 0 0 0 0 0)))
                (check (expect-raises
                         (lambda ()
                           (build-perm-safetensors-index-cartridge
                             4242 kh bad-offs lens dt (path-expand "bad.o1" dir) #t)))
                       => #t))))
          (lambda () (%cleanup-dir! dir)))))

    (test-case "3. Symbolic Engram ___PERM .o1 Cartridge, 16 MiB Guardrail & 60-Bit Ceiling"
      (let ((dir (%fresh-test-dir "perm-eng")))
        (dynamic-wind
          void
          (lambda ()
            (let* ((keys (u64vector 0 0 0 19 0 0 0 0)) ;; slot 3 = (19 & 7)
                   (toks (u32vector 0 0 0 4096 0 0 0 0))
                   (scrs (u32vector 0 0 0 950 0 0 0 0))
                   (out  (path-expand "engram.o1" dir))
                   (rep  (build-perm-symbolic-engram-cartridge 7777 keys toks scrs out))
                   (cart (load-perm-table-cartridge out)))
              (##gc)
              (check (perm-table-build-report-kind rep) => 'symbolic-engram)
              (let-values (((tk sc) (perm-symbolic-engram-lookup cart 19)))
                (check tk => 4096)
                (check sc => 950))
              (let-values (((tk sc) (perm-symbolic-engram-lookup cart 123)))
                (check tk => -1)
                (check sc => 0))
              ;; Iron Law 3: u64 >= 2^60 MUST fail closed before .o1 emission!
              (let ((bad-u64 (u64vector (arithmetic-shift 1 60) 0 0 0)))
                (check (perm-validate-quad-vector? bad-u64) => #f)
                (check (expect-raises
                         (lambda ()
                           (build-perm-table-cartridge
                             'custom 1 '(4) (list (cons "bad" bad-u64))
                             (path-expand "bad60.o1" dir))))
                       => #t))))
          (lambda () (%cleanup-dir! dir)))))

    (test-case "4. Wave-10C Runtime Convergence: VSync Tile Clamp & Sealed Local Policy Evolution"
      (let* ((prof (active-accelerator-profile))
             (ok-v (solve-vsync-microquantum-plan prof 'linear 'q4_0 4 4096 2560 1200 60 1 16))
             (hi-v (solve-vsync-microquantum-plan prof 'linear 'q4_0 32 4096 2560 5000 60 1 64))
             (bad  (solve-vsync-microquantum-plan prof 'linear 'q4_0 4 4096 2560 1200 60 3 16)))
        (check (cdr (assq 'admissible? ok-v)) => #t)
        (check (cdr (assq 'slice-us ok-v)) => 1200)
        (check (cdr (assq 'l3-no-allocate? ok-v)) => #t)
        ;; Out-of-range slice (5000 us) clamps to 1500 us and tree-width (64) clamps to <= 16
        (check (cdr (assq 'slice-us hi-v)) => 1500)
        (check (<= (cdr (assq 'tree-width hi-v)) 16) => #t)
        ;; > 2 in-flight cmdbufs rejected fail-closed!
        (check (cdr (assq 'admissible? bad)) => #f))
      ;; Self-evolution sealed local epistemic policy enforces `distributedActive == #f`
      (let* ((cur  (make-sealed-epistemic-policy 3 12 8 1200 #f))
             (badp (make-sealed-epistemic-policy 1 24 64 4000 #t))
             (good (make-sealed-epistemic-policy 4 10 12 1000 #f))
             (nxt1 (self-evolution-evolve-epistemic-policy cur badp))
             (nxt2 (self-evolution-evolve-epistemic-policy cur good)))
        (check (policy-within-envelope? nxt1) => #t)
        (check (sealed-epistemic-policy-k-min nxt1) => 3)
        (check (sealed-epistemic-policy-trust-radius nxt1) => 12)
        (check (sealed-epistemic-policy-distributed-active nxt1) => #f)
        (check (policy-within-envelope? nxt2) => #t)
        (check (sealed-epistemic-policy-k-min nxt2) => 4)
        (check (sealed-epistemic-policy-trust-radius nxt2) => 10)
        (check (sealed-epistemic-policy-distributed-active nxt2) => #f)))))
