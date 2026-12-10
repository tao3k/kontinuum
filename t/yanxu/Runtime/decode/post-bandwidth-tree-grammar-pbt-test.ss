;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Unified Post-Bandwidth Tree-First `V ∪ J`,
;;; `R1` Structural Grammar Zero-DRAM Integration, Campaign 2A CEGAR Bounds,
;;; and Campaign 2B Calibrated MoE Sparse Bounds (`post-bandwidth-tree-grammar-pbt-test.ss`).
;;;
;;; Pure Scheme (zero GPU hardware required, zero `Any`, zero `ObjectContract.`).

(import :std/test
        :std/interface
        :clan/poo/object
        :tao3k/kontinuum/runtime/decode/cegar-early-exit-driver
        :tao3k/kontinuum/runtime/decode/moe-certified-sparse-driver
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/types
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/packs
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/engine
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/types
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/metal-driver
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/tree-grammar-driver)

(export post-bandwidth-tree-grammar-pbt-test)

;; Deterministic pure-Scheme mock BPE codec over ASCII words/punct for PBT testing
(def (%make-word-bpe-codec)
  (let* ((s2i (make-hash-table))
         (i2s (make-hash-table-eqv))
         (nxt (box 100))
         (intern!
           (lambda (s)
             (or (hash-get s2i s)
                 (let ((id (unbox nxt)))
                   (set-box! nxt (fx+ id 1))
                   (hash-put! s2i s id)
                   (hash-put! i2s id s)
                   id)))))
    (make-closure-bpe-codec-iface
      (lambda (text)
        (let ((n (string-length text)))
          (let lp ((i 0) (acc '()))
            (if (fx>= i n)
              (reverse acc)
              (let ((c (string-ref text i)))
                (cond
                  ((char-whitespace? c)
                   (lp (fx+ i 1) acc))
                  ((or (char-alphabetic? c) (char-numeric? c) (char=? c #\_))
                   (let scan ((j (fx+ i 1)))
                     (if (and (fx< j n)
                              (let ((cj (string-ref text j)))
                                (or (char-alphabetic? cj) (char-numeric? cj) (char=? cj #\_))))
                       (scan (fx+ j 1))
                       (lp j (cons (intern! (substring text i j)) acc)))))
                  (else
                   (lp (fx+ i 1) (cons (intern! (string c)) acc)))))))))
      (lambda (toks)
        (let lp ((xs toks) (acc ""))
          (if (null? xs)
            acc
            (let* ((s (or (hash-get i2s (car xs)) ""))
                   (sep (if (and (fx> (string-length acc) 0)
                                 (fx> (string-length s) 0)
                                 (char-alphabetic? (string-ref acc (fx- (string-length acc) 1)))
                                 (char-alphabetic? (string-ref s 0)))
                          " "
                          "")))
              (lp (cdr xs) (string-append acc sep s)))))))))

;; Verify strict topological DAG & zero-duplicate-sibling invariants on `V`
(def (%assert-valid-tree! (toks : :s32vector) (pars : :s32vector) (n : :fixnum) (max-cap : :fixnum))
  (check (and (fx>= n 1) (fx<= n max-cap)) => #t)
  (check (s32vector-ref pars 0) => -1)
  (let ((seen (make-hash-table)))
    (do ((i 1 (fx+ i 1))) ((fx>= i n))
      (let* ((p (s32vector-ref pars i))
             (t (s32vector-ref toks i))
             (k (cons p t)))
        (check (and (fx>= p 0) (fx< p i)) => #t)
        (check (fx>= t 0) => #t)
        (check (hash-get seen k) => #f)
        (hash-put! seen k #t)))))

(def post-bandwidth-tree-grammar-pbt-test
  (test-suite "Post-Bandwidth Multi-Branch Tree `V ∪ J`, `R1` Grammar, CEGAR & Sparse MoE PBT"

    (test-case "1. Multi-branch draft pool retains top-3 competing bigram branches + exact trigram spine"
      (let ((pool (create-multi-branch-draft-pool 256)))
        ;; Seed multi-turn JSON/code-like context with competing branches after `(10, 20)`
        (mb-pool-seed-tokens! pool '#s32(1 10 20 30 31 32 9 10 20 40 41 42 8 10 20 50 51 52))
        (let ((bgs (mb-pool-query-bigram-branches pool 10 20))
              (tg1 (mb-pool-query-trigram pool 1 10 20))
              (tg2 (mb-pool-query-trigram pool 9 10 20))
              (tg3 (mb-pool-query-trigram pool 8 10 20)))
          (check (length bgs) => 3)
          ;; Distinct branch roots `{50, 40, 30}` in MRU order
          (check (s32vector-ref (car bgs) 0) => 50)
          (check (s32vector-ref (cadr bgs) 0) => 40)
          (check (s32vector-ref (caddr bgs) 0) => 30)
          ;; Exact trigram disambiguates each context cleanly!
          (check (s32vector-ref tg1 0) => 30)
          (check (s32vector-ref tg2 0) => 40)
          (check (s32vector-ref tg3 0) => 50))))

    (test-case "2. True multi-branch tree builder (`is_tree=1`) enforces DAG + Zero-Blit GDN<=8 & pure-attn<=16"
      (let ((pool (create-multi-branch-draft-pool 256))
            (vt   (make-s32vector 16 0))
            (vp   (make-s32vector 16 -1)))
        (mb-pool-seed-tokens! pool '#s32(5 10 20 30 31 32 33 34 6 10 20 40 41 42 7 10 20 50 51))
        ;; Recurrent GDN mode (`has-rec? = #t`): strictly bounded by `<= 8` with real forks!
        (let-values (((n-gdn br-gdn _gn)
                      (jacobi-build-multibranch-tree-v! pool 5 10 20 vt vp 16 #t #f #f 0)))
          (%assert-valid-tree! vt vp n-gdn 8)
          (check (fx> n-gdn 4) => #t)
          (check (fx> br-gdn 0) => #t))
        ;; Pure-attention mode (`has-rec? = #f`): expands up to `<= 16` with forks!
        (let-values (((n-att br-att _gn)
                      (jacobi-build-multibranch-tree-v! pool 5 10 20 vt vp 16 #f #f #f 0)))
          (%assert-valid-tree! vt vp n-att 16)
          (check (fx> n-att 6) => #t)
          (check (fx> br-att 0) => #t))))

    (test-case "3. StructuralGrammarOracleIface (`tool-call-json`) integrates with multi-branch tree & R1 forced spans"
      (let* ((reg   (create-grammar-catalog-registry))
             (codec (%make-word-bpe-codec)))
        (register-operator-grammar! 'tool-call-pbt tool-call-json-grammar 'domain-json reg)
        (let-values (((ok? _why _e)
                      (promote-grammar-to-r1-hard!
                        'tool-call-pbt
                        '("{ name : \"sum\" , arguments : { \"a\" : 1 } }")
                        "" "" reg)))
          (check ok? => #t)
          (let ((snap (pin-turn-grammar-snapshot 'tool-call-pbt 1 reg)))
            (check (grammar-turn-snapshot? snap) => #t)
            (let-values (((oracle _raw) (make-lr-structural-oracle-iface snap codec #f "default" 8)))
              ;; At initial state of `tool-call-json`, `{ name :` is deterministically forced!
              (let* ((fbuf (make-s32vector 8 0))
                     (fk   (StructuralGrammarOracleIface-probe-forced-span! oracle 0 fbuf 8)))
                (check (fx>= fk 2) => #t)
                ;; Soft-speculative tree build uses the grammar oracle without duplicating siblings
                (let ((pool (create-multi-branch-draft-pool 128))
                      (vt   (make-s32vector 16 0))
                      (vp   (make-s32vector 16 -1)))
                  (let-values (((vn _br gn)
                                (jacobi-build-multibranch-tree-v! pool -1 -1 999 vt vp 8 #t oracle #f 0)))
                    (%assert-valid-tree! vt vp vn 8)
                    (check (fx>= gn 2) => #t)))))))))

    (test-case "4. Randomized PBT: 200 multi-branch trees satisfy DAG, unique-sibling, & zero-blit bounds"
      (let ((pool (create-multi-branch-draft-pool 256))
            (vt   (make-s32vector 16 0))
            (vp   (make-s32vector 16 -1))
            (seed 1234567))
        (let ((next-rand
                (lambda (m)
                  (set! seed (fxand (fx+ (fx* (fxand seed #xFFFF) 31337) 12345) #x3FFFFFFF))
                  (fxmodulo seed m))))
          (do ((trial 0 (fx+ trial 1))) ((fx>= trial 200))
            (let* ((a (fx+ 10 (next-rand 12)))
                   (b (fx+ 10 (next-rand 12)))
                   (c (fx+ 10 (next-rand 12)))
                   (rec? (fx= (fxand trial 1) 0))
                   (cap  (fx+ 1 (next-rand 16))))
              (mb-pool-observe-token! pool a)
              (mb-pool-observe-token! pool b)
              (mb-pool-observe-token! pool c)
              (let-values (((n _br _gn)
                            (jacobi-build-multibranch-tree-v! pool a b c vt vp cap rec? #f #f 1)))
                (%assert-valid-tree! vt vp n (fxmin cap (if rec? 8 16)))))))))

    (test-case "5. Campaign 2A/2B calibrated bounds & canonical Gap G5 flush ordering"
      ;; Calibrated MoE sparse defaults (`ak=5, pert-coeff=0.25, min-margin=2.2, slack=7.0`)
      (check +moe-sparse-default-k+ => 5)
      (check (fl>= +moe-sparse-default-pert-coeff+ 0.25) => #t)
      (check (fl>= +moe-sparse-default-min-margin+ 2.2) => #t)
      (check (fl>= +moe-sparse-default-margin-slack+ 7.0) => #t)
      ;; Sound rejection of low-margin / high-rho borderline tokens
      (check (moe-margin-certified? 2.0 6.27 +moe-sparse-default-pert-coeff+ +moe-sparse-default-min-margin+) => #f)
      (check (moe-margin-certified? 3.1 6.27 +moe-sparse-default-pert-coeff+ +moe-sparse-default-min-margin+) => #f)
      (check (moe-margin-certified? 4.0 6.27 +moe-sparse-default-pert-coeff+ +moe-sparse-default-min-margin+) => #t)
      ;; Canonical Gap G5 flush ordering (`early-exit-tail -> r1-lazy-sync -> bifurcation-wave`)
      (let ((plan (compute-canonical-flush-plan 10 2 5 4)))
        (check (canonical-flush-plan-valid? plan) => #t)
        (check (canonical-flush-plan-next-pos plan) => 21)
        (check (verify-canonical-flush-order (canonical-flush-plan-stages plan) 10) => #t))
      ;; POO descriptor identity
      (check (.@ PostBandwidthWaveDriver. zero-ulp-exact?) => #t)
      (check (.@ PostBandwidthWaveDriver. feature-name) => 'decode-post-bandwidth-tree-grammar-cegar-moe-driver))

    (test-case "6. Maximal-munch streaming LR boundary prevents premature R1 truncation of multi-token numbers"
      (let* ((reg (create-grammar-catalog-registry))
             ;; Split multi-digit number across two tokens ("2" then "50" then ";")
             (tbl '((1 . "plan{budget=") (2 . "2") (3 . "50") (4 . ";")))
             (codec (make-closure-bpe-codec-iface
                      (lambda (s)
                        (cond
                          ((string=? s "plan{budget=") '(1))
                          ((string=? s "step") '(5))
                          (else '(9))))
                      (lambda (toks)
                        (apply string-append
                          (map (lambda (t)
                                 (cond ((assv t tbl) => cdr)
                                       ((fx= t 5) "step")
                                       (else "")))
                               toks))))))
        (register-operator-grammar! 'plan-munch-pbt plan-dsl-grammar 'domain-json reg)
        (promote-grammar-to-r1-hard! 'plan-munch-pbt '("plan { budget = 250 ; step a = 1 ; }") "" "" reg)
        (let ((snap (pin-turn-grammar-snapshot 'plan-munch-pbt 1 reg)))
          (let-values (((oracle _raw) (make-lr-structural-oracle-iface snap codec #f "default" 8)))
            (let ((fbuf (make-s32vector 8 0)))
              ;; Initial forced span fires cleanly (`plan{budget=`)
              (check (fx>= (StructuralGrammarOracleIface-probe-forced-span! oracle 0 fbuf 8) 1) => #t)
              (StructuralGrammarOracleIface-advance-token! oracle 1)
              ;; Model emits first digit `"2"` of `"250"` -> MUST NOT prematurely force `;`!
              (StructuralGrammarOracleIface-advance-token! oracle 2)
              (check (StructuralGrammarOracleIface-probe-forced-span! oracle 2 fbuf 8) => 0)
              ;; Model emits `"50"` -> still open number -> MUST NOT force yet!
              (StructuralGrammarOracleIface-advance-token! oracle 3)
              (check (StructuralGrammarOracleIface-probe-forced-span! oracle 3 fbuf 8) => 0)
              ;; Model emits `";"` -> closes `"250;"` -> LR shifts `250` + `;` -> R1 fires `"step"`!
              (StructuralGrammarOracleIface-advance-token! oracle 4)
              (check (fx>= (StructuralGrammarOracleIface-probe-forced-span! oracle 4 fbuf 8) 1) => #t))))))))
