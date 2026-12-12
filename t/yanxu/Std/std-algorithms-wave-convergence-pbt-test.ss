;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Hygienic POO Property-Based Testing, Empirical Asymptotic
;;; Time-Complexity Verification, Zero-Alloc Benchmarks & Gambit `___PERM`
;;; `.o1` Vocab Cartridge Roundtrip Suite for Wave-9 (`Std.Algorithms`
;;; Engines #15 `utf-bpe-normalizer` & #16 `lossless-gemv-cegar-planner`).

(import :std/test
        (only-in :std/os/pid getpid)
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/utf-bpe-normalizer
        :tao3k/kontinuum/std/algorithms/lossless-gemv-cegar-planner
        :tao3k/kontinuum/dev/tools/vocab-perm-cartridge)

(export
  std-algorithms-wave-convergence-pbt-test
  perm-vocab-cartridge-roundtrip-test)

;; =========================================================================
;; Helpers: Deterministic Synthetic Vocab & Quantized Tensor Fixtures
;; =========================================================================

(def (%make-synthetic-vocab (n-extra : :fixnum))
  ;; Includes ASCII, CJK 3-byte chars, split UTF-8 fragments, and multi-byte words
  (let* ((base (vector
                 (string->utf8 "a")
                 (string->utf8 "b")
                 (string->utf8 "c")
                 (string->utf8 "ab")
                 (string->utf8 "abc")
                 (string->utf8 " ")
                 (string->utf8 "你好")
                 (string->utf8 "世界")
                 (string->utf8 "你")
                 (string->utf8 "好")
                 (u8vector #xE4 #xBD)       ;; incomplete leading CJK (debt 1)
                 (u8vector #xA0)            ;; pure continuation byte (all-cont 1)
                 (u8vector #xE4 #xBD #xA0)  ;; complete CJK scalar
                 (u8vector #xF0 #x9F)       ;; 4-byte emoji prefix (debt 2)
                 (u8vector #x98 #x80)       ;; 2 continuation bytes (all-cont 2)
                 (string->utf8 "hello")))
         (base-n (vector-length base))
         (v (make-vector (fx+ base-n n-extra) #f)))
    (do ((i 0 (fx+ i 1))) ((fx>= i base-n))
      (vector-set! v i (vector-ref base i)))
    (do ((j 0 (fx+ j 1))) ((fx>= j n-extra) v)
      (vector-set! v (fx+ base-n j)
                   (string->utf8 (string-append "tok_" (number->string j)))))))

(def (%make-byte-vec (n : :fixnum) (seed : :fixnum))
  (let ((u (make-u8vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u)
      (##u8vector-set! u i (fxand (fx+ (fx* i 31) seed) 255)))))

(def (%make-f32-mat (rows : :fixnum) (cols : :fixnum) (seed : :fixnum))
  (let* ((tot (fx* rows cols))
         (v   (make-f32vector tot 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i tot) v)
      (let ((x (fx- (fxand (fx+ (fx* i 37) seed) 255) 128)))
        (##f32vector-set! v i (fl* (fixnum->flonum x) 0.015625))))))

(def (%exact-argmax-row (weights : :f32vector) (h : :f32vector) (rows : :fixnum) (hd : :fixnum))
  (let lp ((r 0) (best-r 0) (best-v -1e30))
    (if (fx>= r rows)
      (values best-r best-v)
      (let* ((off (fx* r hd))
             (dot (let dlp ((d 0) (s 0.0))
                    (if (fx>= d hd) s
                      (dlp (fx+ d 1)
                           (fl+ s (fl* (##f32vector-ref weights (fx+ off d))
                                       (##f32vector-ref h d))))))))
        (if (fl> dot best-v)
          (lp (fx+ r 1) r dot)
          (lp (fx+ r 1) best-r best-v))))))

;; =========================================================================
;; 1. Declarative POO Spec: UtfBpeNormalizerSpec. (Engine #15)
;; =========================================================================

(define-algorithm-spec UtfBpeNormalizerSpec. [AlgorithmVerificationSpec.]
  (engine: UtfBpeNormalizer.)
  (feature: 'utf-bpe-normalizer)
  (zero-ulp?: #t)
  (properties
    (property "utf8-phase-split-cjk-and-emoji-transitions-exact" (spec)
      (trials: 32) (seed: 1501)
      ((extra (gen-fixnum-range 0 64)))
      (let* ((v   (%make-synthetic-vocab extra))
             (tbl (build-utf8-phase-table v))
             ;; Token 10 (#xE4 #xBD -> debt 1) + Token 11 (#xA0 -> debt 0)
             (d1  (utf8-phase-run-tokens tbl 0 '(10 11)))
             ;; Token 13 (4-byte prefix -> debt 2) + Token 14 (2 cont -> debt 0)
             (d2  (utf8-phase-run-tokens tbl 0 '(13 14)))
             ;; Illegal: leading cont byte at debt 0 MUST be rejected (#f)
             (bad (utf8-phase-step 0 (##u8vector-ref tbl 11))))
        (and (fx= d1 0) (fx= d2 0) (not bad))))

    (property "u8vector-lex-strict-weak-order-irreflexive-antisymmetric" (spec)
      (trials: 48) (seed: 1502)
      ((sa (gen-fixnum-range 1 500))
       (sb (gen-fixnum-range 1 500))
       (la (gen-fixnum-range 1 16))
       (lb (gen-fixnum-range 1 16)))
      (let ((a (%make-byte-vec la sa))
            (b (%make-byte-vec lb sb)))
        (and (not (u8vector-lex<? a a))
             (not (and (u8vector-lex<? a b) (u8vector-lex<? b a)))
             (or (equal? a b) (u8vector-lex<? a b) (u8vector-lex<? b a)))))

    (property "mask-draft-probs-zeroes-all-illegal-transitions-only" (spec)
      (trials: 32) (seed: 1503)
      ((debt (gen-fixnum-range 0 2)))
      (let* ((v   (%make-synthetic-vocab 16))
             (tbl (build-utf8-phase-table v))
             (n   (u8vector-length tbl))
             (q   (make-vector n 1.0)))
        (let-values (((masked cnt) (mask-draft-probs-utf8 q tbl debt)))
          (let lp ((i 0) (zeroed 0))
            (if (fx>= i n)
              (fx= zeroed cnt)
              (let ((valid? (utf8-phase-valid-token? tbl debt i))
                    (val    (vector-ref masked i)))
                (and (if valid? (fl= val 1.0) (fx= val 0))
                     (lp (fx+ i 1) (if valid? zeroed (fx+ zeroed 1))))))))))

    (property "flat-vocab-atlas-60bit-valid-and-bit-exact-with-dynamic-bpe" (spec)
      (trials: 24) (seed: 1504)
      ((n-extra (gen-fixnum-range 8 96)))
      (let* ((v     (%make-synthetic-vocab n-extra))
             (dyn   (build-bpe-coalesce-index v 64))
             (atlas (build-flat-vocab-atlas v 64))
             (raw   (string->utf8 "hello abc 你好世界 tok_3 ab"))
             (out   (make-s32vector 64 0)))
        (let-values (((d-toks d-ok?) (bpe-maximal-munch-coalesce dyn raw))
                     ((f-toks f-ok?) (flat-vocab-maximal-munch-coalesce atlas raw))
                     ((cnt    i-ok?) (flat-vocab-maximal-munch-into! atlas raw out)))
          (and (flat-vocab-validate-atlas atlas)
               d-ok? f-ok? i-ok?
               (equal? d-toks f-toks)
               (fx= cnt (length f-toks))
               ;; First-byte CSR completeness
               (let-values (((lo hi) (flat-vocab-first-byte-range atlas (char->integer #\t))))
                 (fx= (fx- hi lo) n-extra)))))))

  (complexity
    (complexity-law "utf8-phase-step-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (pack-utf8-phase #f #f 0 (fxand n 3)))
      (op: (ph _n) (utf8-phase-step 0 ph)))

    (complexity-law "flat-vocab-lookup-slice-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let* ((v     (%make-synthetic-vocab n))
               (atlas (build-flat-vocab-atlas v 64))
               (raw   (string->utf8 "tok_12")))
          (cons atlas raw)))
      (op: (fx _n)
        (flat-vocab-lookup-slice (car fx) (cdr fx) 0 (u8vector-length (cdr fx)))))

    (complexity-law "mask-draft-probs-linear-in-vocab" (spec)
      (class: 'O-linear)
      (sizes: (256 512 1024 2048))
      (setup: (n)
        (let ((tbl (make-u8vector n (pack-utf8-phase #f #t 1 0)))
              (q   (make-vector n 0.5)))
          (cons q tbl)))
      (op: (fx _n)
        (mask-draft-probs-utf8! (car fx) (cdr fx) 0))))

  (benchmarks
    (benchmark "utf8-phase-step-hot" (spec)
      (iters: 20000) (samples: 5) (max-us-per-op: 2.0)
      (setup: () (pack-utf8-phase #f #f 0 1))
      (op: (ph) (utf8-phase-step 0 ph)))

    (benchmark "flat-vocab-lookup-slice-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 5.0)
      (setup: ()
        (let* ((v     (%make-synthetic-vocab 512))
               (atlas (build-flat-vocab-atlas v 64))
               (raw   (string->utf8 "你好")))
          (cons atlas raw)))
      (op: (fx) (flat-vocab-lookup-slice (car fx) (cdr fx) 0 6)))

    (benchmark "u8vector-lex-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 5.0)
      (setup: () (cons (%make-byte-vec 32 7) (%make-byte-vec 32 7)))
      (op: (fx) (u8vector-lex<? (car fx) (cdr fx))))

    (benchmark "mask-draft-probs-hot" (spec)
      (iters: 1000) (samples: 5) (max-us-per-op: 40.0)
      (setup: ()
        (cons (make-vector 256 0.5)
              (make-u8vector 256 (pack-utf8-phase #f #t 1 0))))
      (op: (fx) (mask-draft-probs-utf8! (car fx) (cdr fx) 0)))))

;; Child POO spec proving additive inheritance for zero-copy FlatVocabAtlas adapter
(define-algorithm-spec FlatCartridgeNormalizerSpec. [UtfBpeNormalizerSpec.]
  (engine: UtfBpeNormalizer.)
  (feature: 'utf-bpe-normalizer)
  (properties
    (property "normalizer-from-atlas-zero-copy-step-and-lookup" (spec)
      (trials: 16) (seed: 1550)
      ((extra (gen-fixnum-range 4 32)))
      (let* ((atlas (build-flat-vocab-atlas (%make-synthetic-vocab extra) 64))
             (norm  (make-utf-bpe-normalizer-from-atlas atlas))
             (raw   (string->utf8 "你好世界"))
             (out   (make-s32vector 16 0)))
        (let-values (((cnt ok?) (.call norm .coalesce-into! raw out)))
          (and ok?
               (fx= cnt 2)
               (fx= (.call norm .step-debt 0 10) 1)
               (fx= (.call norm .step-debt 1 11) 0)
               (fx= (.call norm .lookup-slice raw 0 6) 6)))))))

;; =========================================================================
;; 2. Declarative POO Spec: LosslessGemvCegarSpec. (Engine #16)
;; =========================================================================

(define-algorithm-spec LosslessGemvCegarSpec. [AlgorithmVerificationSpec.]
  (engine: LosslessGemvCegarPlanner.)
  (feature: 'lossless-gemv-cegar-planner)
  (zero-ulp?: #t)
  (properties
    (property "q6k-and-iq4xs-soa-repack-bijective-roundtrip" (spec)
      (trials: 32) (seed: 1601)
      ((nsb  (gen-fixnum-range 1 16))
       (seed (gen-fixnum-range 1 999)))
      (let* ((raw-q6  (%make-byte-vec (fx* nsb +q6k-raw-sb-bytes+) seed))
             (soa-q6  (repack-q6k-to-soa raw-q6))
             (rt-q6   (unpack-q6k-from-soa soa-q6))
             (raw-iq4 (%make-byte-vec (fx* nsb +iq4xs-raw-sb-bytes+) (fx+ seed 17)))
             (soa-iq4 (repack-iq4xs-to-soa raw-iq4))
             (rt-iq4  (unpack-iq4xs-from-soa soa-iq4)))
        (and (fx= (u8vector-length soa-q6) (fx* nsb +q6k-soa-sb-bytes+))
             (equal? raw-q6 rt-q6)
             (fx= (u8vector-length soa-iq4) (fx* nsb +iq4xs-soa-sb-bytes+))
             (equal? raw-iq4 rt-iq4))))

    (property "coalesce-wave-experts-conserves-pairs-and-sorts-monotonically" (spec)
      (trials: 32) (seed: 1602)
      ((wtoks (gen-fixnum-range 2 32))
       (topk  (gen-fixnum-range 2 8))
       (seed  (gen-fixnum-range 1 500)))
      (let* ((n-exp 64)
             (tot   (fx* wtoks topk))
             (eids  (make-u32vector tot 0))
             (addrs (make-u32vector n-exp 0)))
        (do ((e 0 (fx+ e 1))) ((fx>= e n-exp))
          (##u32vector-set! addrs e (fxmodulo (fx* (fx+ e 1) 29) 32)))
        (do ((i 0 (fx+ i 1))) ((fx>= i tot))
          (##u32vector-set! eids i (fxmodulo (fx+ (fx* i 13) seed) n-exp)))
        (let* ((plan (coalesce-wave-experts-page-order wtoks topk eids addrs))
               (bkts (coalesced-wave-plan-buckets plan))
               (sum-slots (let lp ((xs bkts) (s 0))
                            (if (null? xs) s
                              (lp (cdr xs) (fx+ s (moe-micro-bucket-slot-count (car xs))))))))
          (and (coalesced-wave-plan-page-order-monotonic? plan)
               (fx= sum-slots tot)
               (fx= (fx+ (coalesced-wave-plan-unique-active-experts plan)
                         (coalesced-wave-plan-dram-reads-saved plan))
                    tot)
               ;; Verify strict (page-addr, expert-id) tie-break order
               (let chk ((xs bkts))
                 (or (null? xs) (null? (cdr xs))
                     (let ((a (car xs)) (b (cadr xs)))
                       (and (or (fx< (moe-micro-bucket-page-addr a)
                                     (moe-micro-bucket-page-addr b))
                                (and (fx= (moe-micro-bucket-page-addr a)
                                          (moe-micro-bucket-page-addr b))
                                     (fx< (moe-micro-bucket-expert-id a)
                                          (moe-micro-bucket-expert-id b))))
                            (chk (cdr xs))))))))))

    (property "cauchy-schwarz-cone-pruner-zero-ulp-never-prunes-argmax" (spec)
      (trials: 24) (seed: 1603)
      ((seed (gen-fixnum-range 1 500)))
      (let* ((vocab 64) (hd 16) (nc 8)
             (w   (%make-f32-mat vocab hd seed))
             (h   (%make-f32-mat 1 hd (fx+ seed 99)))
             (idx (build-spherical-cone-index w vocab hd nc 0.001)))
        (let-values (((win-row win-val) (%exact-argmax-row w h vocab hd)))
          (let* ((tau  (make-f32vector 1 (fl- win-val 0.0001)))
                 (res  (prune-lmhead-cones-cauchy-schwarz idx h 1 tau))
                 (rpc  (spherical-cone-index-rows-per-cone idx))
                 (wc   (fxquotient win-row rpc)))
            (and (fx= (##u32vector-ref (cone-prune-result-active-mask res) wc) 1)
                 (fx= (fx+ (cone-prune-result-active-cones res)
                           (cone-prune-result-pruned-cones res))
                      nc))))))

    (property "cegar-surgical-plan-partitions-wave-with-zero-prefix-recomp" (spec)
      (trials: 32) (seed: 1604)
      ((wb   (gen-fixnum-range 4 16))
       (mask (gen-fixnum-range 0 65535))
       (el   (gen-fixnum-range 1 20)))
      (let* ((tl   (fx+ el 12))
             (plan (plan-cegar-surgical-refinement wb mask el tl)))
        (and (fx= (cegar-surgical-plan-prefix-recomp plan) 0)
             (fx= (fx+ (cegar-surgical-plan-dirty-count plan)
                       (cegar-surgical-plan-clean-count plan))
                  wb)
             (fx= (cegar-surgical-plan-tail-layers plan) 12)))))

  (complexity
    (complexity-law "select-quant-alignment-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (fx* n +q6k-raw-sb-bytes+))
      (op: (bytes _n) (select-quant-alignment-mode 'q6_k bytes #t 1000000)))

    (complexity-law "repack-q6k-soa-linear-in-superblocks" (spec)
      (class: 'O-linear)
      (sizes: (32 64 128 256))
      (setup: (n) (%make-byte-vec (fx* n +q6k-raw-sb-bytes+) 11))
      (op: (raw _n) (repack-q6k-to-soa raw)))

    (complexity-law "coalesce-wave-experts-n-log-n-merge-sort" (spec)
      (class: 'O-n-log-n)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let ((eids  (make-u32vector (fx* n 4) 0))
              (addrs (make-u32vector (fx* n 4) 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i (fx* n 4)))
            (##u32vector-set! eids i i)
            (##u32vector-set! addrs i (fx- (fx* n 4) i)))
          (cons eids addrs)))
      (op: (fx n)
        (coalesce-wave-experts-page-order n 4 (car fx) (cdr fx)))))

  (benchmarks
    (benchmark "select-quant-alignment-hot" (spec)
      (iters: 5000) (samples: 5) (max-us-per-op: 10.0)
      (setup: () (fx* 16 +q6k-raw-sb-bytes+))
      (op: (bytes) (select-quant-alignment-mode 'q6_k bytes #t 65536)))

    (benchmark "repack-q6k-soa-subu8vector-move" (spec)
      (iters: 1000) (samples: 5) (max-us-per-op: 100.0)
      (setup: () (%make-byte-vec (fx* 32 +q6k-raw-sb-bytes+) 23))
      (op: (raw) (repack-q6k-to-soa raw)))

    (benchmark "coalesce-wave-experts-merge-sort" (spec)
      (iters: 500) (samples: 5) (max-us-per-op: 250.0)
      (setup: ()
        (let ((eids  (make-u32vector 128 0))
              (addrs (make-u32vector 64 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i 64))
            (##u32vector-set! addrs i (fx- 64 i)))
          (do ((i 0 (fx+ i 128))) ((fx>= i 128))
            (##u32vector-set! eids i (fxand (fx* i 7) 63)))
          (cons eids addrs)))
      (op: (fx) (coalesce-wave-experts-page-order 16 8 (car fx) (cdr fx))))))

;; =========================================================================
;; 3. Declarative Hygienic Suite + Wave-9B PERM `.o1` Cartridge Test
;; =========================================================================

(define-algorithm-test-suite std-algorithms-wave-convergence-pbt-test
  "Std.Algorithms Wave Convergence POO PBT, Complexity & Benchmark Suite"
  UtfBpeNormalizerSpec.
  FlatCartridgeNormalizerSpec.
  LosslessGemvCegarSpec.)

(def perm-vocab-cartridge-roundtrip-test
  (test-suite "Gambit Actor-Fanout Pointer-Free PERM .o1 Vocab Cartridge"
    (test-case "Build, load, survive GC, verify 0-GC & bit-exact parity"
      (let* ((v      (%make-synthetic-vocab 128))
             (atlas  (build-flat-vocab-atlas v 64))
             (o1     (string-append "/tmp/kont_perm_vocab_test_" (number->string (getpid)) ".o1")))
        (try
          (let ((rep (build-perm-vocab-cartridge-o1 atlas o1 "kont_test_perm_vocab")))
            (check (perm-cartridge-build-report-pointer-free-arrays rep) => 6)
            (check (perm-cartridge-build-report-vocab-size rep) => (vector-length v))
            (check (> (perm-cartridge-build-report-o1-bytes rep) 0) => #t)
            (##gc)
            (let* ((st0    (##process-statistics))
                   (loaded (load-perm-vocab-cartridge-o1 o1))
                   (st1    (##process-statistics)))
              (##gc)
              (##gc)
              (check (flat-vocab-validate-atlas loaded) => #t)
              (check (fl= (fl- (f64vector-ref st1 6) (f64vector-ref st0 6)) 0.0) => #t)
              (check (equal? (flat-vocab-atlas-vocab-bytes loaded)
                             (flat-vocab-atlas-vocab-bytes atlas)) => #t)
              (check (equal? (flat-vocab-atlas-vocab-offs loaded)
                             (flat-vocab-atlas-vocab-offs atlas)) => #t)
              (check (equal? (flat-vocab-atlas-phase-table loaded)
                             (flat-vocab-atlas-phase-table atlas)) => #t)
              (check (equal? (flat-vocab-atlas-bpe-hash-slots loaded)
                             (flat-vocab-atlas-bpe-hash-slots atlas)) => #t)
              (check (equal? (flat-vocab-atlas-first-byte-csr-offs loaded)
                             (flat-vocab-atlas-first-byte-csr-offs atlas)) => #t)
              (check (equal? (flat-vocab-atlas-first-byte-csr-ids loaded)
                             (flat-vocab-atlas-first-byte-csr-ids atlas)) => #t)
              (let* ((sample (string->utf8 "hello abc 你好世界 tok_77"))
                     (out    (make-s32vector 64 0))
                     (norm   (make-utf-bpe-normalizer-from-atlas loaded)))
                (let-values (((d-toks d-ok?) (flat-vocab-maximal-munch-coalesce atlas sample))
                             ((p-toks p-ok?) (flat-vocab-maximal-munch-coalesce loaded sample))
                             ((cnt    i-ok?) (.call norm .coalesce-into! sample out)))
                  (check (and d-ok? p-ok? i-ok?) => #t)
                  (check (equal? d-toks p-toks) => #t)
                  (check cnt => (length p-toks))
                  (check-benchmark "perm-cartridge-lookup-hot"
                    (iters: 10000) (max-us-per-op: 5.0)
                    (setup: () (cons loaded (string->utf8 "你好")))
                    (op: (fx) (flat-vocab-lookup-slice (car fx) (cdr fx) 0 6)))))))
          (finally
            (when (file-exists? o1)
              (delete-file o1))))))))
