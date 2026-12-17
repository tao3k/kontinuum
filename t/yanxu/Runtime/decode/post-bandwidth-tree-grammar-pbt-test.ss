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
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/epistemic-collapse/cegar-early-exit-driver
        :tao3k/kontinuum/runtime/wavefront/moe-certified-sparse-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/packs
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/grammar-frontends
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver)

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
      ;; Calibrated MoE sparse defaults (`ak=6, pert-coeff=0.30, min-margin=2.6, slack=7.5`)
      (check +moe-sparse-default-k+ => 6)
      (check (fl>= +moe-sparse-default-pert-coeff+ 0.30) => #t)
      (check (fl>= +moe-sparse-default-min-margin+ 2.6) => #t)
      (check (fl>= +moe-sparse-default-margin-slack+ 7.5) => #t)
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
      (check (.@ EpistemicWaveDriver. zero-ulp-exact?) => #t)
      (check (.@ EpistemicWaveDriver. feature-name) => 'decode-epistemic-tree-grammar-cegar-moe-driver))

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
              (check (fx>= (StructuralGrammarOracleIface-probe-forced-span! oracle 4 fbuf 8) 1) => #t))))))

    (test-case "7. Fused single-wave R1 forced-prefix + branching tree commit satisfies Lean Theorem 6"
      ;; Tree: 0(cur=10) -> 1(f0=20) -> 2(f1=30) -> { 3(specA=40)->4(specA2=41), 5(specB=50)->6(specB2=51) }
      (let* ((st    (make-emmu-kv-tree 512))
             (toks  (s32vector 10 20 30 40 41 50 51))
             (pars  (s32vector -1 0 1 2 3 2 5))
             ;; Even if model preds[0]=999, preds[1]=888 disagree, forced-prefix-len=2 unconditionally
             ;; commits f0=20, f1=30, then verifies preds[2]=50 (non-contiguous side branch slot 5!)
             ;; and preds[5]=51 (slot 6) -> preds[6]=77!
             (preds (s32vector 999 888 50 99 99 51 77))
             (out   (make-s32vector 8 -1)))
        (check (emmu-kv-stage-tree! st 100 toks pars 7) => #t)
        (let ((res (emmu-kv-commit-greedy-path! st preds out 7 2)))
          (check (emmu-kv-commit-result-n-acc res) => 5)
          (check (emmu-kv-commit-result-needs-compact? res) => #t)
          (check (emmu-kv-commit-result-new-spine-len res) => 105)
          ;; Emitted: [f0=20, f1=30, 50, 51, 77]
          (check (s32vector-ref out 0) => 20)
          (check (s32vector-ref out 1) => 30)
          (check (s32vector-ref out 2) => 50)
          (check (s32vector-ref out 3) => 51)
          (check (s32vector-ref out 4) => 77)
          ;; Monotonicity acc[i] >= i (`[0, 1, 2, 5, 6]`)
          (let ((acc (emmu-kv-tree-state-acc-nodes st)))
            (check (u32vector-ref acc 0) => 0)
            (check (u32vector-ref acc 1) => 1)
            (check (u32vector-ref acc 2) => 2)
            (check (u32vector-ref acc 3) => 5)
            (check (u32vector-ref acc 4) => 6)))))

    (test-case "8. gerbil-parser ANTLR4 + std/encoding/json Schema & Template R1 frontends"
      (let* ((reg (create-grammar-catalog-registry))
             (codec (make-closure-bpe-codec-iface
                      (lambda (s) (map (lambda (c) (fx+ 100 (char->integer c))) (string->list s)))
                      (lambda (xs) (list->string (map (lambda (x) (integer->char (fx- x 100))) xs))))))
        ;; Nested JSON Schema with `enum` + `const` lowered to ANTLR4 -> `gerbil-parser` LR(1)
        (let-values (((ok why entry)
                      (compile-json-schema-r1-grammar!
                        'nested-pbt-schema
                        "{\"type\":\"object\",\"properties\":{\"status\":{\"enum\":[\"ok\",\"err\"]},\"meta\":{\"type\":\"object\",\"properties\":{\"engine\":{\"const\":\"kontinuum\"},\"id\":{\"type\":\"integer\"}},\"required\":[\"engine\",\"id\"]}},\"required\":[\"status\",\"meta\"]}"
                        mode: 'stream reg: reg)))
          (check ok => #t)
          (check why => 'promoted-r1-hard)
          (check (compiled-grammar-entry-promotion-stage entry) => 'r1-hard-certified)
          (let ((snap (pin-turn-grammar-snapshot 'nested-pbt-schema 1 reg)))
            (let-values (((ora _raw) (make-lr-structural-oracle-iface snap codec)))
              (let* ((fbuf (make-s32vector 64 0))
                     (k0   (StructuralGrammarOracleIface-probe-forced-span! ora 0 fbuf 64))
                     (s0   (BpeCodecIface-decode-tokens codec
                             (let lp ((i 0) (a '())) (if (fx>= i k0) (reverse a) (lp (fx+ i 1) (cons (s32vector-ref fbuf i) a)))))))
                (check s0 => "{\"status\":")
                (do ((i 0 (fx+ i 1))) ((fx>= i k0))
                  (StructuralGrammarOracleIface-advance-token! ora (s32vector-ref fbuf i)))
                (for-each (lambda (c) (StructuralGrammarOracleIface-advance-token! ora (fx+ 100 (char->integer c))))
                          (string->list "\"ok\""))
                (let* ((k1 (StructuralGrammarOracleIface-probe-forced-span! ora 0 fbuf 64))
                       (s1 (BpeCodecIface-decode-tokens codec
                             (let lp ((i 0) (a '())) (if (fx>= i k1) (reverse a) (lp (fx+ i 1) (cons (s32vector-ref fbuf i) a)))))))
                  (check s1 => ",\"meta\":{\"engine\":\"kontinuum\",\"id\":"))))))
        ;; Auto-inferred JSON Template frontend
        (let-values (((ok2 why2 _e2)
                      (compile-json-template-r1-grammar!
                        'tpl-pbt-schema
                        "{\"status\":\"ok\",\"engine\":\"kontinuum\",\"id\":42}"
                        mode: 'stream reg: reg)))
          (check ok2 => #t)
          (check why2 => 'promoted-r1-hard))
        ;; Fail-closed on invalid JSON / broken ANTLR4
        (let-values (((bad1 _w1 _e1) (compile-json-schema-r1-grammar! 'bad-j "{not-json" reg: reg)))
          (check bad1 => #f))
        (let-values (((bad2 _w2 _e2) (compile-antlr4-r1-grammar! 'bad-g4 "not valid antlr4" reg: reg)))
          (check bad2 => #f))))

    (test-case "9. Native gerbil-parser incremental CST -> Six-Guard R0 Receipt Bridge (admit + fail-closed)"
      (let* ((reg (create-grammar-catalog-registry))
             (codec (make-closure-bpe-codec-iface
                      (lambda (s) (map (lambda (c) (fx+ 100 (char->integer c))) (string->list s)))
                      (lambda (xs) (list->string (map (lambda (x) (integer->char (fx- x 100))) xs)))))
             (snap (pin-turn-grammar-snapshot 'plan-dsl 1 reg))
             (ovl-ok (make-asp-marlin-turn-overlay-iface '() 1 100 1 1 '() '() '()))
             (ovl-dirty (make-asp-marlin-turn-overlay-iface '() 1 100 1 1 '("cone-plan") '() '()))
             (ovl-stale (make-asp-marlin-turn-overlay-iface '() 2 100 1 1 '() '() '()))
             (s1 "plan { budget = 250 ; step alpha = 100 ; step beta = 150 ; }"))
        (let-values (((rcpt inc-rcpt pfx)
                      (derive-incremental-r0-cst-receipt
                        plan-dsl-parser s1 46 4 "gamma" snap codec "cone-plan")))
          (check (cst-r0-reuse-receipt? rcpt) => #t)
          (check (pair? inc-rcpt) => #t)
          (check pfx => "plan { budget = 250 ; step alpha = 100 ; step ")
          ;; Clean 6-guard pass
          (let ((v1 (verify-six-guard-cst-r0-reuse rcpt snap ovl-ok)))
            (check (cst-r0-reuse-verdict-admitted? v1) => #t)
            (check (s32vector-length (cst-r0-reuse-verdict-tokens v1)) => 46))
          ;; Fail-closed on dirty cone & stale ASP generation
          (let ((v2 (verify-six-guard-cst-r0-reuse rcpt snap ovl-dirty)))
            (check (cst-r0-reuse-verdict-admitted? v2) => #f)
            (check (cst-r0-reuse-verdict-reason v2) => 'guard-cone-dirty))
          (let ((v3 (verify-six-guard-cst-r0-reuse rcpt snap ovl-stale)))
            (check (cst-r0-reuse-verdict-admitted? v3) => #f)
            (check (cst-r0-reuse-verdict-reason v3) => 'guard-asp-generation-stale)))))

    (test-case "10. 8K Suffix-Window Multi-Branch Drafter (B<=32 AMX / B<=8 GDN) & Fused R1+Tree"
      (let* ((sd   (create-suffix-window-drafter 1024))
             ;; Two overlapping code trajectories:
             ;; [10, 20, 30, 40, 41, 42, 43, ..., 59] and [10, 20, 30, 70, 71]
             (seq1 (let ((v (make-s32vector 26 0)))
                     (s32vector-set! v 0 10) (s32vector-set! v 1 20) (s32vector-set! v 2 30)
                     (do ((i 0 (fx+ i 1))) ((fx>= i 23) v)
                       (s32vector-set! v (fx+ i 3) (fx+ 40 i)))))
             (seq2 (s32vector 10 20 30 70 71))
             (vt   (make-s32vector 32 0))
             (vp   (make-s32vector 32 -1)))
        (suffix-drafter-seed-tokens! sd seq1)
        (suffix-drafter-seed-tokens! sd seq2)
        ;; Pure-attention wide AMX tree (`cap = 24`) extracts multi-branch spine + fork!
        (s32vector-set! vt 0 30)
        (s32vector-set! vp 0 -1)
        (let-values (((n br ml) (suffix-drafter-propose-from-root! sd (s32vector 10 20) 2 30 0 vt vp 1 24 2)))
          (%assert-valid-tree! vt vp n 24)
          (check (fx>= n 6) => #t)
          (check (fx>= br 1) => #t)
          (check ml => 3))
        ;; Fused R1 forced prefix `[20, 30]` rooted at `cur = 10` appends speculative suffix right after `30`!
        (let-values (((fn spec-n br2)
                      (build-fused-r1-suffix-tree! sd (s32vector 99) 1 10 (s32vector 20 30) 2 vt vp 24 #f)))
          (%assert-valid-tree! vt vp fn 24)
          (check (fx> spec-n 0) => #t)
          (check (s32vector-ref vt 0) => 10)
          (check (s32vector-ref vt 1) => 20)
          (check (s32vector-ref vt 2) => 30)
          (check (s32vector-ref vp 1) => 0)
          (check (s32vector-ref vp 2) => 1)
          (check (fx>= br2 1) => #t))
        ;; Zero-Blit GDN cap (`has-rec? = #t`) strictly clamps fused tree to `<= 8`!
        (let-values (((fn-r _sn _br)
                      (build-fused-r1-suffix-tree! sd (s32vector 99) 1 10 (s32vector 20 30) 2 vt vp 24 #t)))
          (%assert-valid-tree! vt vp fn-r 8))))

    (test-case "11. gerbil-parser ISO-BNF R1 Frontend & Incremental Prefix+Suffix R0 CST Reuse"
      (let* ((reg   (create-grammar-catalog-registry))
             (codec (make-closure-bpe-codec-iface
                      (lambda (s) (map (lambda (c) (fx+ 100 (char->integer c))) (string->list s)))
                      (lambda (xs) (list->string (map (lambda (x) (integer->char (fx- x 100))) xs))))))
        ;; 1. ISO/WG3 BNF grammar compiles via `:gerbil-parser/language-support/iso-bnf` to R1-hard!
        (let-values (((ok why entry)
                      (compile-iso-bnf-r1-grammar!
                        'iso-kv-pbt
                        "<doc> ::= <pair>\n<pair> ::= status = ok\n"
                        corpus-samples: '("status = ok")
                        reg: reg)))
          (check ok => #t)
          (check why => 'promoted-r1-hard)
          (check (compiled-grammar-entry-promotion-stage entry) => 'r1-hard-certified))
        ;; Fail-closed on invalid ISO-BNF
        (let-values (((bad _w _e) (compile-iso-bnf-r1-grammar! 'bad-bnf "not valid iso bnf" reg: reg)))
          (check bad => #f))
        ;; 2. Middle-of-file edit yields BOTH certified Prefix AND Converged Suffix R0 receipts!
        (let* ((snap   (pin-turn-grammar-snapshot 'plan-dsl 1 reg))
               (ovl-ok (make-asp-marlin-turn-overlay-iface '() 1 100 1 1 '() '() '()))
               (s1     "plan { budget = 250 ; step alpha = 100 ; step beta = 150 ; }"))
          ;; Edit `alpha` (offset 27, len 5) -> `delta` in the middle of the plan!
          (let-values (((pfx-r sfx-r inc-r pfx-s sfx-s)
                        (derive-incremental-r0-cst-spans
                          plan-dsl-parser s1 27 5 "delta" snap codec "cone-mid")))
            (check (cst-r0-reuse-receipt? pfx-r) => #t)
            (check (cst-r0-reuse-receipt? sfx-r) => #t)
            (check (pair? inc-r) => #t)
            (check pfx-s => "plan { budget = 250 ; step ")
            (check (fx> (string-length sfx-s) 0) => #t)
            (let ((vp (verify-six-guard-cst-r0-reuse pfx-r snap ovl-ok))
                  (vs (verify-six-guard-cst-r0-reuse sfx-r snap ovl-ok)))
              (check (cst-r0-reuse-verdict-admitted? vp) => #t)
              (check (cst-r0-reuse-verdict-admitted? vs) => #t))))))))
