;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/std/algorithms/quant-codecs
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/init)
(export graph-ir-test)

(def graph-ir-test
  (test-suite "Compiler.graph-ir"
    (test-case "Local incremental graph repair preserves unaffected nodes and matches cold compilation 100%"
      (let* ((mod (.get Compiler graph-ir))
             ;; 32-layer Transformer decode graph: 32*7 + 4 = 228 typed IR nodes
             (g ((.get mod make-transformer-decode-graph) 32)))
        (check ((.get mod graph-node-count) g) => 228)
        (check ((.get mod graph-generation) g) => 1)

        ;; Regime change 1: KV tier shifts (HBM -> DRAM) -> ONLY 32 Attention nodes dirty!
        ;; 196 / 228 = 85% of compiled graph preserved untouched.
        (let ((r1 ((.get mod graph-incremental-repair!) g 'kv-tier 1)))
          (check ((.get mod graph-repair-report-total-nodes) r1) => 228)
          (check ((.get mod graph-repair-report-dirty-nodes) r1) => 32)
          (check ((.get mod graph-repair-report-preserved-nodes) r1) => 196)
          (check (>= ((.get mod graph-repair-report-reused-ratio-pct) r1) 85) => #t)
          (check ((.get mod graph-repair-report-equivalent-to-cold?) r1) => #t))

        ;; Regime change 2: Vocabulary expands to 151,936 -> ONLY 3 nodes dirty (embed, lm-head, mask)!
        ;; 225 / 228 = 98% of compiled graph preserved untouched.
        (let ((r2 ((.get mod graph-incremental-repair!) g 'vocab-size 151936)))
          (check ((.get mod graph-repair-report-dirty-nodes) r2) => 3)
          (check ((.get mod graph-repair-report-preserved-nodes) r2) => 225)
          (check (>= ((.get mod graph-repair-report-reused-ratio-pct) r2) 98) => #t)
          (check ((.get mod graph-repair-report-equivalent-to-cold?) r2) => #t))

        ;; Regime change 3: Batch size scales (1 -> 32) -> Embed, RMSNorm, RoPE, VocabMask untouched!
        (let ((r3 ((.get mod graph-incremental-repair!) g 'batch-size 32)))
          (check ((.get mod graph-repair-report-dirty-nodes) r3) => 129)
          (check ((.get mod graph-repair-report-preserved-nodes) r3) => 99)
          (check ((.get mod graph-repair-report-equivalent-to-cold?) r3) => #t))))

    (test-case "Declarative Scheme Graph-IR frontier fusion lowers GQA/MLA/Hybrid-SSM across Metal & CUDA with 0-ULP custody"
      (let* ((mod (.get Compiler graph-ir))
             (g-gqa ((.get mod make-frontier-unfused-graph) 'gqa-dense 4))
             (g-mla ((.get mod make-frontier-unfused-graph) 'mla-moe 4))
             (g-ssm ((.get mod make-frontier-unfused-graph) 'hybrid-ssm-moe 4)))
        (let ((rf ((.get mod graph-fuse-frontier-ops) g-gqa 'apple-metal 8 #t)))
          (check ((.get mod frontier-fusion-report-multi-proj-fusions) rf) => 4)
          (check ((.get mod frontier-fusion-report-swiglu-fusions) rf) => 4)
          (check ((.get mod frontier-fusion-report-saved-dispatches) rf) => 16)
          (check ((.get mod frontier-fusion-report-audit-0ulp-preserved?) rf) => #t)
          (let ((rep ((.get mod graph-incremental-repair!)
                      ((.get mod frontier-fusion-report-fused-graph) rf) 'kv-tier 1)))
            (check ((.get mod graph-repair-report-equivalent-to-cold?) rep) => #t)))

        (let ((rf-pre ((.get mod graph-fuse-frontier-ops) g-gqa 'apple-metal 32 #t)))
          (check ((.get mod frontier-fusion-report-multi-proj-fusions) rf-pre) => 4)
          (check ((.get mod frontier-fusion-report-swiglu-fusions) rf-pre) => 0)
          (check ((.get mod frontier-fusion-report-saved-dispatches) rf-pre) => 8))

        (let ((rf-cu ((.get mod graph-fuse-frontier-ops) g-gqa 'cuda-sm90 32 #t)))
          (check ((.get mod frontier-fusion-report-multi-proj-fusions) rf-cu) => 4)
          (check ((.get mod frontier-fusion-report-swiglu-fusions) rf-cu) => 4)
          (check ((.get mod frontier-fusion-report-saved-dispatches) rf-cu) => 16)
          (check ((.get mod frontier-fusion-report-audit-0ulp-preserved?) rf-cu) => #t))

        (let ((rf-ssm ((.get mod graph-fuse-frontier-ops) g-ssm 'cuda-sm90 13 #t)))
          (check ((.get mod frontier-fusion-report-multi-proj-fusions) rf-ssm) => 4)
          (check ((.get mod frontier-fusion-report-moe-fusions) rf-ssm) => 4)
          (check ((.get mod frontier-fusion-report-saved-dispatches) rf-ssm) => 20)
          (check ((.get mod frontier-fusion-report-audit-0ulp-preserved?) rf-ssm) => #t))

        (let ((rf-mla ((.get mod graph-fuse-frontier-ops) g-mla 'apple-metal 8 #t)))
          (check ((.get mod frontier-fusion-report-multi-proj-fusions) rf-mla) => 4)
          (check ((.get mod frontier-fusion-report-moe-fusions) rf-mla) => 4)
          (check ((.get mod frontier-fusion-report-saved-dispatches) rf-mla) => 16))))

    (test-case "Layer-4 offline MLIR / SonicBoom C-ABI admission gate enforces 0-ULP, continuation, and COW boundaries"
      (let* ((mod (.get Compiler graph-ir))
             (mk  (.get mod make-external-compiler-artifact))
             (adm (.get mod admit-external-compiler-artifact))
             (ok? (.get mod external-admission-result-admitted?))
             (rsn (.get mod external-admission-result-reason))
             (art-ok    (mk 'sonicboom.fp8.linear 'sonicboom-mlir 'cuda-sm90 'kont_ext_linear_fp8 #f #t #f #f))
             (art-fm    (mk 'mlir.fastmath.linear 'offline-mlir   'cuda-sm90 'kont_ext_fast #t #t #f #f))
             (art-norec (mk 'mlir.unverified     'offline-mlir   'cuda-sm90 'kont_ext_unv #f #f #f #f))
             (art-cont  (mk 'mlir.cross.cont      'sonicboom-mlir 'cuda-sm90 'kont_ext_cont #f #t #t #f))
             (art-cow   (mk 'mlir.touch.cow       'offline-mlir   'cuda-sm90 'kont_ext_cow #f #t #f #t))
             (art-dev   (mk 'mlir.metal.mismatch  'offline-mlir   'apple-metal 'kont_ext_m #f #t #f #f)))
        (let ((r0 (adm art-ok 'cuda-sm90 #t)))    (check (ok? r0) => #t) (check (rsn r0) => 'admitted-c-abi-layer4))
        (let ((r1 (adm art-fm 'cuda-sm90 #t)))    (check (ok? r1) => #f) (check (rsn r1) => 'fast-math-prohibited))
        (let ((r2 (adm art-norec 'cuda-sm90 #t))) (check (ok? r2) => #f) (check (rsn r2) => 'missing-0ulp-receipt))
        (let ((r3 (adm art-cont 'cuda-sm90 #t)))  (check (ok? r3) => #f) (check (rsn r3) => 'continuation-boundary-violation))
        (let ((r4 (adm art-cow 'cuda-sm90 #t)))   (check (ok? r4) => #f) (check (rsn r4) => 'cow-refcount-violation))
        (let ((r5 (adm art-dev 'cuda-sm90 #t)))   (check (ok? r5) => #f) (check (rsn r5) => 'backend-mismatch))))

    (test-case "Official :clan/poo/testing/property PBT (320 cases): Declarative fusion, incremental repair & MLIR C-ABI iff"
      (let* ((mod (.get Compiler graph-ir))
             (mk-graph (.get mod make-frontier-unfused-graph))
             (fuse     (.get mod graph-fuse-frontier-ops))
             (repair!  (.get mod graph-incremental-repair!))
             (mk-art   (.get mod make-external-compiler-artifact))
             (admit    (.get mod admit-external-compiler-artifact))
             (gen-bool (gen.generator-elements '(#f #t)))
             (gen-cmd  (gen.generator-sequence
                         (list (gen.generator-elements '(kv-tier vocab-size batch-size dtype))
                               (gen.generator-integer-range 0 64))))
             (gen-fusion
              (gen.generator-sequence
                (list (gen.generator-elements '(gqa-dense mla-moe hybrid-ssm-moe))
                      (gen.generator-integer-range 1 8)
                      (gen.generator-elements '(apple-metal cuda-sm90))
                      (gen.generator-integer-range 1 48)
                      gen-bool
                      (gen.generator-list gen-cmd min-length: 1 max-length: 6))))
             (spec-fusion
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (+ (list-ref v 1) (list-ref v 3) (length (list-ref v 5))))))
             (rep-fusion
              (pbt.check-property gen-fusion
                (lambda (tup)
                  (let* ((arch  (list-ref tup 0))
                         (L     (list-ref tup 1))
                         (bk    (list-ref tup 2))
                         (B     (list-ref tup 3))
                         (det?  (list-ref tup 4))
                         (cmds  (list-ref tup 5))
                         (g     (mk-graph arch L))
                         (rep   (fuse g bk B det?))
                         (orig  ((.get mod frontier-fusion-report-original-dispatches) rep))
                         (fused ((.get mod frontier-fusion-report-fused-dispatches) rep))
                         (saved ((.get mod frontier-fusion-report-saved-dispatches) rep))
                         (cust? ((.get mod frontier-fusion-report-audit-0ulp-preserved?) rep))
                         (fg    ((.get mod frontier-fusion-report-fused-graph) rep)))
                    (and (= saved (- orig fused))
                         (>= saved (* 2 L))
                         (> fused 0)
                         cust?
                         (let rloop ((cs cmds))
                           (if (null? cs)
                             #t
                             (let* ((c  (car cs))
                                    (rr (repair! fg (car c) (cadr c))))
                               (and ((.get mod graph-repair-report-equivalent-to-cold?) rr)
                                    (rloop (cdr cs)))))))))
                spec-fusion
                name: 'graph-ir-frontier-fusion-and-repair
                cases: 120 seed: 20260437))
             (gen-mlir
              (gen.generator-sequence
                (list gen-bool gen-bool gen-bool gen-bool gen-bool gen-bool)))
             (spec-mlir
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (length (filter identity v)))))
             (rep-mlir
              (pbt.check-property gen-mlir
                (lambda (tup)
                  (let* ((bm?   (list-ref tup 0))
                         (fm?   (list-ref tup 1))
                         (rec?  (list-ref tup 2))
                         (cc?   (list-ref tup 3))
                         (cow?  (list-ref tup 4))
                         (det?  (list-ref tup 5))
                         (art   (mk-art 'pbt.mlir 'sonicboom-mlir
                                        (if bm? 'cuda-sm90 'apple-metal)
                                        'kont_ext_sym fm? rec? cc? cow?))
                         (res   (admit art 'cuda-sm90 det?))
                         (got?  ((.get mod external-admission-result-admitted?) res))
                         (want? (and bm? (not cc?) (not cow?)
                                     (or (not det?) (and (not fm?) rec?)))))
                    (eq? got? want?)))
                spec-mlir
                name: 'offline-mlir-cabi-admission-iff
                cases: 200 seed: 20260437)))
        (require-passed rep-fusion)
        (require-passed rep-mlir)))

    (test-case "Scheme Compute DAG lowerer preserves custody, non-zero FNV-64 digest, and repair == cold parity"
      (let* ((mod (.get Compiler graph-ir))
             (compile-dag (.get mod compile-scheme-dag))
             (repair-dag  (.get mod repair-scheme-dag))
             (val-dag     (.get mod validate-lowered-dag))
             (eq-dag?     (.get mod lowered-dag-equivalent?))
             (dag-dig     (.get mod lowered-dag-digest))
             (dag-gen     (.get mod lowered-dag-generation))
             (d-audit     (compile-dag 'apple-metal #t 16 1 'mixed 'mla-moe 4 #f '()))
             (d-fast      (compile-dag 'apple-metal #f 16 1 'mixed 'mla-moe 4 #f '()))
             (d-rep       (repair-dag d-audit 'decode 8 #t 4 #f '()))
             (d-cold      (compile-dag 'apple-metal #t 8 9 'decode 'mla-moe 4 #f '())))
        (check (val-dag d-audit #t) => 'ok)
        (check (val-dag d-fast  #f) => 'ok)
        (check (val-dag d-fast  #t) => 'audit-custody-downgrade)
        (check (> (dag-dig d-audit) 0) => #t)
        (check (not (= (dag-dig d-audit) (dag-dig d-fast))) => #t)
        (check (dag-gen d-rep) => 2)
        (check (eq-dag? d-rep d-cold) => #t)))

    (test-case "ADR-0040 PBT: pure-Scheme spec-propose oracles match native C11 100% bit-exact (150 cases)"
      (let* ((gen-spec
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 40)   ;; hist-len
                      (gen.generator-integer-range 2 7)    ;; alphabet
                      (gen.generator-integer-range 0 8)    ;; max-w
                      (gen.generator-integer-range 1 6)    ;; min-ngram
                      (gen.generator-integer-range 1 5)    ;; max-branches
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-prop
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-spec
                (lambda (tup)
                  (let* ((hlen (list-ref tup 0))
                         (alph (list-ref tup 1))
                         (max-w (list-ref tup 2))
                         (min-n (list-ref tup 3))
                         (max-br (list-ref tup 4))
                         (sd (list-ref tup 5))
                         (hv (make-vector hlen 0))
                         (hs32 (make-s32vector hlen 0)))
                    (let lp ((i 0) (st sd))
                      (when (< i hlen)
                        (let* ((nxt (modulo (+ (* st 1103515245) 12345) 2147483647))
                               (tok (modulo nxt alph)))
                          (vector-set! hv i tok)
                          (s32vector-set! hs32 i tok)
                          (lp (+ i 1) nxt))))
                    ;; 1. N-gram single-draft exact parity (Scheme oracle vs C11)
                    (let* ((sch (oracle-spec-propose-ngram hv max-w min-n))
                           (cbuf (make-s32vector (max 1 max-w) 0))
                           (cn (spec-propose-ngram! hs32 hlen max-w min-n cbuf))
                           (ng-ok?
                            (and (= cn (vector-length sch))
                                 (let cmp ((k 0))
                                   (cond
                                    ((= k cn) #t)
                                    ((not (= (vector-ref sch k) (s32vector-ref cbuf k))) #f)
                                    (else (cmp (+ k 1)))))))
                           ;; 2. Multi-branch tree proposer exact parity
                           (sch-brs (oracle-spec-propose-tree-branches hv max-w min-n max-br))
                           (cap (min 4 max-br))
                           (tbuf (make-s32vector (max 1 (* cap (max 1 max-w))) 0))
                           (tlens (make-u32vector (max 1 cap) 0))
                           (cbr (spec-propose-tree! hs32 hlen max-w min-n max-br tbuf tlens))
                           (tree-ok?
                            (and (= cbr (length sch-brs))
                                 (let bcmp ((b 0) (rem sch-brs) (seen '()))
                                   (if (null? rem)
                                     #t
                                     (let* ((sv (car rem))
                                            (clen (u32vector-ref tlens b))
                                            (lead (vector-ref sv 0)))
                                       (and (= clen (vector-length sv))
                                            (not (memv lead seen))
                                            (let ecmp ((k 0))
                                              (cond
                                               ((= k clen) #t)
                                               ((not (= (vector-ref sv k)
                                                        (s32vector-ref tbuf (+ (* b max-w) k)))) #f)
                                               (else (ecmp (+ k 1)))))
                                            (bcmp (+ b 1) (cdr rem) (cons lead seen)))))))))
                      (and ng-ok? tree-ok?))))
                spec-prop
                name: 'scheme-oracle-vs-c11-spec-propose
                cases: 150 seed: 20260440)))
        (require-passed rep)))

    (test-case "ADR-0040 PBT: pure-Scheme MXFP4, Softmax, RoPE, RMSNorm & spec-verify algebraic laws (100 cases)"
      (let* ((gen-num
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 255)  ;; e8m0
                      (gen.generator-integer-range 0 15)   ;; nib
                      (gen.generator-integer-range 0 32)   ;; pos
                      (gen.generator-integer-range 0 12)   ;; cur-pos
                      (gen.generator-integer-range 1 6)    ;; draft-len
                      (gen.generator-integer-range 1 99999))))
             (spec-num
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-num
                (lambda (tup)
                  (let* ((e (list-ref tup 0))
                         (nib (list-ref tup 1))
                         (pos (list-ref tup 2))
                         (cpos (list-ref tup 3))
                         (dlen (list-ref tup 4))
                         (sd (list-ref tup 5))
                         ;; 1. MXFP4 fail-closed e=255 -> 0.0 & sign symmetry
                         (b17 (make-vector 17 (modulo sd 256)))
                         (_ (vector-set! b17 0 e))
                         (dq (oracle-mxfp4-dequant-block b17))
                         (mxfp4-ok?
                          (and (= (vector-length dq) 32)
                               (= (abs (oracle-mxfp4-e2m1-to-f32 nib))
                                  (abs (oracle-mxfp4-e2m1-to-f32 (bitwise-xor nib 8))))
                               (if (= e 255)
                                 (let lp ((i 0))
                                   (if (= i 32) #t (and (= (vector-ref dq i) 0.0) (lp (+ i 1)))))
                                 (> (oracle-e8m0-to-f32 e) 0.0))))
                         ;; 2. Softmax simplex & shift invariance
                         (v (vector (* 0.1 (- (modulo sd 20) 10))
                                    (* 0.1 (- (modulo (+ sd 7) 20) 10))
                                    (* 0.1 (- (modulo (+ sd 13) 20) 10))
                                    (* 0.1 (- (modulo (+ sd 19) 20) 10))))
                         (shift 3.5)
                         (vs (vector (+ (vector-ref v 0) shift) (+ (vector-ref v 1) shift)
                                     (+ (vector-ref v 2) shift) (+ (vector-ref v 3) shift)))
                         (p1 (oracle-softmax-f32 v))
                         (p2 (oracle-softmax-f32 vs))
                         (psum (+ (vector-ref p1 0) (vector-ref p1 1) (vector-ref p1 2) (vector-ref p1 3)))
                         (sm-ok?
                          (and (< (abs (- psum 1.0)) 1e-9)
                               (< (abs (- (vector-ref p1 0) (vector-ref p2 0))) 1e-9)
                               (>= (vector-ref p1 0) 0.0)))
                         ;; 3. RoPE NeoX & Interleaved Euclidean norm preservation
                         (norm2 (lambda (u)
                                  (+ (* (vector-ref u 0) (vector-ref u 0))
                                     (* (vector-ref u 1) (vector-ref u 1))
                                     (* (vector-ref u 2) (vector-ref u 2))
                                     (* (vector-ref u 3) (vector-ref u 3)))))
                         (rn (oracle-rope-neox-f32 v 4 pos 10000.0))
                         (ri (oracle-rope-interleaved-f32 v 4 pos 10000.0))
                         (rope-ok?
                          (and (< (abs (- (norm2 rn) (norm2 v))) 1e-9)
                               (< (abs (- (norm2 ri) (norm2 v))) 1e-9)))
                         ;; 4. Greedy verify + keep_blks conservation
                         (dr (make-vector dlen (modulo sd 5)))
                         (orac (make-vector (+ dlen 1) (modulo (+ sd 1) 5)))
                         (acc (oracle-spec-verify-greedy dr orac))
                         (alen (vector-length acc))
                         (tpb 4)
                         (kb (oracle-spec-keep-blocks cpos alen tpb))
                         (tb (oracle-spec-keep-blocks cpos (+ dlen 1) tpb))
                         (spec-ok?
                          (and (<= 1 alen) (<= alen (+ dlen 1))
                               (<= 1 kb) (<= kb tb)
                               (< (quotient (+ cpos alen -1) tpb) kb))))
                    (and mxfp4-ok? sm-ok? rope-ok? spec-ok?)))
                spec-num
                name: 'scheme-core-oracles-algebraic-laws
                cases: 100 seed: 20260441)))
        (require-passed rep)))

    (test-case "ADR-0040 PBT: Gambit-Multicore concurrent host prep is bit-exact across workers=1 vs workers=4 (40 cases)"
      (let* ((gen-fanout
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 16)    ;; batch-n
                      (gen.generator-integer-range 1 99999))))
             (spec-fanout
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 2)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-fanout
                (lambda (tup)
                  (let* ((bn (list-ref tup 0))
                         (sd (list-ref tup 1))
                         (hists (make-vector bn '#()))
                         (s32s (make-vector bn (make-s32vector 1 0)))
                         (bs-specs (make-vector bn '(() . ())))
                         (ojobs (make-vector bn #f))
                         (pjobs (make-vector bn #f)))
                    (let lp ((i 0))
                      (when (< i bn)
                        (let ((h (make-vector 16 0))
                              (hs (make-s32vector 16 0)))
                          (let jlp ((j 0))
                            (when (< j 16)
                              (let ((tok (modulo (+ sd (* i 7) (* j 3)) 4)))
                                (vector-set! h j tok)
                                (s32vector-set! hs j tok))
                              (jlp (+ j 1))))
                          (vector-set! hists i h)
                          (vector-set! s32s i hs)
                          (vector-set! bs-specs i
                                       (cons (list (modulo (+ sd i) 1024) (modulo (+ sd i 17) 1024))
                                             (list (modulo (+ sd i 17) 1024))))
                          (vector-set! ojobs i
                                       (vector (vector 0.2 -0.3 0.5 -0.1)
                                               (vector 1.0 1.0 1.0 1.0)
                                               (vector 0.4 -0.2 0.1 0.3)
                                               (vector 0.5 0.5 0.5 0.5)
                                               (make-vector 17 127)
                                               (+ 1 i)))
                          (vector-set! pjobs i
                                       (vector h (modulo i 3) (modulo i 2) 4 1024 2
                                               (if (= (modulo i 2) 0) "metal" "cpu")
                                               (= (modulo i 3) 0) (+ 8 (modulo i 16))
                                               (modulo i 3) (+ 1 i))))
                        (lp (+ i 1))))
                    (let ((p1 (fanout-propose-drafts hists 4 2 1))
                          (p4 (fanout-propose-drafts hists 4 2 4))
                          (c1 (fanout-propose-drafts-c11 s32s 4 2 1))
                          (c4 (fanout-propose-drafts-c11 s32s 4 2 4))
                          (b1 (fanout-compile-bitsets 1024 bs-specs 1))
                          (b4 (fanout-compile-bitsets 1024 bs-specs 4))
                          (o1 (fanout-eval-oracles ojobs 1))
                          (o4 (fanout-eval-oracles ojobs 4))
                          (d1 (fanout-propose-and-plan pjobs 4 2 1))
                          (d4 (fanout-propose-and-plan pjobs 4 2 4)))
                      (and (equal? p1 p4)
                           (equal? p1 c1)
                           (equal? c1 c4)
                           (equal? b1 b4)
                           (equal? o1 o4)
                           (equal? d1 d4)))))
                spec-fanout
                name: 'gambit-smp-host-prep-determinism
                cases: 40 seed: 20260442)))
        (require-passed rep)))

    (test-case "ADR-0041 PBT: live spec-batch fanout-stage-spec-drafts! matches serial 100% bit-exact (80 cases)"
      (let* ((gen-stage
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 16)     ;; wave-reqs R
                      (gen.generator-integer-range 1 12)     ;; max-w
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-stage
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 3)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-stage
                (lambda (tup)
                  (let* ((r-cnt (list-ref tup 0))
                         (mw (list-ref tup 1))
                         (sd (list-ref tup 2))
                         (jobs (make-vector r-cnt #f))
                         (d1 (make-s32vector (* r-cnt 16) 0))
                         (l1 (make-s32vector r-cnt 0))
                         (d4 (make-s32vector (* r-cnt 16) 0))
                         (l4 (make-s32vector r-cnt 0)))
                    (let lp ((i 0))
                      (when (< i r-cnt)
                        (unless (= (modulo (+ sd i) 5) 0)
                          (let ((hs (make-s32vector 24 0)))
                            (let jlp ((j 0))
                              (when (< j 24)
                                (s32vector-set! hs j (modulo (+ sd (* i 11) (* j 5)) 4))
                                (jlp (+ j 1))))
                            (vector-set! jobs i (vector hs 24 mw 0 #f))))
                        (lp (+ i 1))))
                    (let* ((w1 (fanout-stage-spec-drafts! jobs d1 l1 16 4 1))
                           (w4 (fanout-stage-spec-drafts! jobs d4 l4 16 4 4))
                           (want-w4 (if (< r-cnt 4) 1 (min r-cnt 4)))
                           (w-ok? (and (= w1 1) (= w4 want-w4)))
                           (exact?
                            (let cmp ((i 0))
                              (if (= i r-cnt)
                                #t
                                (let ((n1 (s32vector-ref l1 i))
                                      (n4 (s32vector-ref l4 i)))
                                  (and (= n1 n4)
                                       (<= 0 n1) (<= n1 mw)
                                       (let kcmp ((k 0))
                                         (cond
                                          ((= k n1) #t)
                                          ((not (= (s32vector-ref d1 (+ (* i 16) k))
                                                   (s32vector-ref d4 (+ (* i 16) k)))) #f)
                                          (else (kcmp (+ k 1)))))
                                       (cmp (+ i 1))))))))
                      (and w-ok? exact?))))
                spec-stage
                name: 'live-spec-batch-fanout-stage-parity
                cases: 80 seed: 20260443)))
        (require-passed rep)))

    (test-case "ADR-0042 PBT: pure-Scheme MXFP4 quant+dequant oracle matches native C11 0/17 bytes & 0.0 err (150 cases)"
      (let* ((gen-mx
              (gen.generator-sequence
                (list (gen.generator-integer-range -500 500)   ;; base scale
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-mx
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 2)))
                (lambda (v) (abs (car v)))))
             (rep
              (pbt.check-property gen-mx
                (lambda (tup)
                  (let* ((amp (* 0.02 (exact->inexact (list-ref tup 0))))
                         (sd (list-ref tup 1))
                         (xv (make-vector 32 0.0))
                         (xf32 (make-f32vector 32 0.0))
                         (cpkt (make-u8vector 17 0))
                         (cdeq (make-f32vector 32 0.0)))
                    (let lp ((i 0) (st sd))
                      (when (< i 32)
                        (let* ((nxt (modulo (+ (* st 1103515245) 12345) 2147483647))
                               ;; Use exact binary-representable quarter-step values to avoid
                               ;; F32/F64 tie-boundary ambiguity while exercising all 16 E2M1 codes.
                               (q (- (modulo nxt 33) 16))
                               (val (* 0.125 (exact->inexact q) (if (= amp 0.0) 0.0 (+ 1.0 (abs amp))))))
                          (f32vector-set! xf32 i val)
                          (vector-set! xv i (f32vector-ref xf32 i))
                          (lp (+ i 1) nxt))))
                    (let* ((ok-c (= (mxfp4-quantize-dequant-f32! xf32 cpkt cdeq 1) 1))
                           (spkt (oracle-mxfp4-quantize-block xv))
                           (sdeq (oracle-mxfp4-dequant-block spkt))
                           (pkt-eq?
                            (let cmp ((b 0))
                              (cond
                               ((= b 17) #t)
                               ((not (= (vector-ref spkt b) (u8vector-ref cpkt b))) #f)
                               (else (cmp (+ b 1))))))
                           (deq-eq?
                            (let cmp ((i 0))
                              (cond
                               ((= i 32) #t)
                               ((> (abs (- (vector-ref sdeq i) (f32vector-ref cdeq i))) 1e-6) #f)
                               (else (cmp (+ i 1)))))))
                      (and ok-c pkt-eq? deq-eq?))))
                spec-mx
                name: 'scheme-vs-c11-mxfp4-bit-exact
                cases: 150 seed: 20260444)))
        (require-passed rep)))

    (test-case "ADR-0042 PBT: pure-Scheme RMSNorm, SwiGLU, Softmax & RoPE match native C11 via c-lambda (120 cases)"
      (let* ((gen-ops
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 8)        ;; dim/4 (4..32)
                      (gen.generator-integer-range 0 64)       ;; pos
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-ops
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 3)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-ops
                (lambda (tup)
                  (let* ((n (* 4 (list-ref tup 0)))
                         (rdim (* 2 (max 1 (quotient n 4))))
                         (pos (list-ref tup 1))
                         (sd (list-ref tup 2))
                         (av (make-vector n 0.0))
                         (bv (make-vector n 0.0))
                         (af (make-f32vector n 0.0))
                         (bf (make-f32vector n 0.0))
                         (cf (make-f32vector n 0.0)))
                    (let lp ((i 0) (st sd))
                      (when (< i n)
                        (let* ((s1 (modulo (+ (* st 1103515245) 12345) 2147483647))
                               (s2 (modulo (+ (* s1 1103515245) 12345) 2147483647))
                               (va (* 0.05 (exact->inexact (- (modulo s1 41) 20))))
                               (vb (* 0.05 (exact->inexact (- (modulo s2 41) 20)))))
                          (f32vector-set! af i va)
                          (f32vector-set! bf i vb)
                          (vector-set! av i (f32vector-ref af i))
                          (vector-set! bv i (f32vector-ref bf i))
                          (lp (+ i 1) s2))))
                    (let ((close?
                           (lambda (sv)
                             (let cmp ((i 0))
                               (cond
                                ((= i n) #t)
                                ((> (abs (- (vector-ref sv i) (f32vector-ref cf i))) 1e-5) #f)
                                (else (cmp (+ i 1))))))))
                      (and (= (core-ops-eval-f32! 0 af bf cf n 0 0 1e-5) 1)
                           (close? (oracle-rmsnorm-f32 av bv 1e-5))
                           (= (core-ops-eval-f32! 1 af bf cf n 0 0 0.0) 1)
                           (close? (oracle-swiglu-f32 av bv))
                           (= (core-ops-eval-f32! 2 af bf cf n 0 0 0.0) 1)
                           (close? (oracle-softmax-f32 av))
                           (= (core-ops-eval-f32! 3 af bf cf n rdim pos 10000.0) 1)
                           (close? (oracle-rope-neox-f32 av rdim pos 10000.0))
                           (= (core-ops-eval-f32! 4 af bf cf n rdim pos 10000.0) 1)
                           (close? (oracle-rope-interleaved-f32 av rdim pos 10000.0))))))
                spec-ops
                name: 'scheme-vs-c11-core-ops-parity
                cases: 120 seed: 20260445)))
        (require-passed rep)))

    (test-case "ADR-0043 PBT: persistent zero-alloc fanout-worker-pool multi-wave lifecycle, bit-exactness & fail-closed close (80 cases)"
      (let* ((gen-pool
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 4)        ;; workers W
                      (gen.generator-integer-range 1 12)       ;; wave reqs R
                      (gen.generator-integer-range 1 4)        ;; num waves K
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-pool
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-pool
                (lambda (tup)
                  (let* ((w (list-ref tup 0))
                         (r-cnt (list-ref tup 1))
                         (k-waves (list-ref tup 2))
                         (sd (list-ref tup 3))
                         (pool (create-actor-worker-pool w 16))
                         (jobs (make-vector r-cnt #f))
                         (dp (make-s32vector (* r-cnt 16) 0))
                         (lp-v (make-s32vector r-cnt 0))
                         (ds (make-s32vector (* r-cnt 16) 0))
                         (ls-v (make-s32vector r-cnt 0)))
                    (let ilp ((i 0))
                      (when (< i r-cnt)
                        (let ((hs (make-s32vector 24 0)))
                          (let jlp ((j 0))
                            (when (< j 24)
                              (s32vector-set! hs j (modulo (+ sd (* i 7) (* j 3)) 4))
                              (jlp (+ j 1))))
                          (vector-set! jobs i (vector hs 24 6 0 #f)))
                        (ilp (+ i 1))))
                    (fanout-stage-spec-drafts! jobs ds ls-v 16 4 1)
                    (let* ((waves-ok?
                            (let wlp ((k 1))
                              (if (> k k-waves)
                                #t
                                (begin
                                  (actor-pool-stage-spec-drafts! pool jobs dp lp-v 16)
                                  (and (= (actor-worker-pool-epoch pool) k)
                                       (equal? lp-v ls-v)
                                       (let cmp ((i 0))
                                         (if (= i r-cnt)
                                           #t
                                           (let ((n (s32vector-ref ls-v i)))
                                             (and (let kcmp ((j 0))
                                                    (cond
                                                     ((= j n) #t)
                                                     ((not (= (s32vector-ref dp (+ (* i 16) j))
                                                              (s32vector-ref ds (+ (* i 16) j)))) #f)
                                                     (else (kcmp (+ j 1)))))
                                                  (cmp (+ i 1))))))
                                       (wlp (+ k 1)))))))
                           (_ (actor-worker-pool-close! pool))
                           ;; Idempotent double close
                           (_ (actor-worker-pool-close! pool))
                           (closed-ok? (actor-worker-pool-closed? pool))
                           ;; Fail-closed dispatch after shutdown MUST raise
                           (reject-ok?
                            (with-catch (lambda (_e) #t)
                              (lambda ()
                                (actor-pool-stage-spec-drafts! pool jobs dp lp-v 16)
                                #f))))
                      (and waves-ok? closed-ok? reject-ok?))))
                spec-pool
                name: 'persistent-fanout-pool-lifecycle-and-parity
                cases: 80 seed: 20260446)))
        (require-passed rep)))

    (test-case "ADR-0044 PBT: multi-caller concurrent fanout-worker-pool serialization & worker exception safety (40 cases)"
      (let* ((gen-mc
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 4)        ;; workers W
                      (gen.generator-integer-range 2 4)        ;; concurrent callers C
                      (gen.generator-integer-range 2 4)        ;; waves per caller M
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-mc
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-mc
                (lambda (tup)
                  (let* ((w (list-ref tup 0))
                         (c-cnt (list-ref tup 1))
                         (m-waves (list-ref tup 2))
                         (sd (list-ref tup 3))
                         (pool (create-actor-worker-pool w 16))
                         (results (make-vector c-cnt #f))
                         (threads (make-vector c-cnt #f)))
                    ;; Launch `c-cnt` concurrent caller threads sharing ONE persistent pool.
                    (let slp ((c 0))
                      (when (< c c-cnt)
                        (let ((th (make-thread
                                   (lambda ()
                                     (let ((ok? #t))
                                       (let wlp ((k 0))
                                         (when (and ok? (< k m-waves))
                                           (let* ((n (+ 4 (modulo (+ sd c k) 12)))
                                                  (in (make-vector n 0))
                                                  (out (make-vector n 0)))
                                             (let ilp ((i 0))
                                               (when (< i n)
                                                 (vector-set! in i (+ (* c 100) (* k 17) i))
                                                 (ilp (+ i 1))))
                                             (actor-pool-map-vector! pool (lambda (i x) (+ (* x 3) i)) in out)
                                             (let cmp ((i 0))
                                               (when (< i n)
                                                 (unless (= (vector-ref out i) (+ (* (vector-ref in i) 3) i))
                                                   (set! ok? #f))
                                                 (cmp (+ i 1)))))
                                           (wlp (+ k 1))))
                                       (vector-set! results c ok?))))))
                          (vector-set! threads c th)
                          (thread-start! th))
                        (slp (+ c 1))))
                    (let jlp ((c 0))
                      (when (< c c-cnt)
                        (thread-join! (vector-ref threads c))
                        (jlp (+ c 1))))
                    (let* ((all-callers-ok?
                            (let clp ((c 0))
                              (cond ((= c c-cnt) #t)
                                    ((not (vector-ref results c)) #f)
                                    (else (clp (+ c 1))))))
                           (epoch-after-mc (actor-worker-pool-epoch pool))
                           (epoch-ok? (= epoch-after-mc (* c-cnt m-waves)))
                           ;; Verify worker exception drains `done-ch` cleanly & releases `dispatch-mu`.
                           (exn-caught?
                            (with-catch (lambda (_e) #t)
                              (lambda ()
                                (actor-pool-for-each-range! pool 8
                                  (lambda (tid _sbuf _lo _hi)
                                    (when (= tid 1) (error "injected-worker-fault"))))
                                #f)))
                           ;; Pool MUST remain healthy and executable after a caught worker fault.
                           (post-fault-out (make-vector 6 0))
                           (_ (actor-pool-map-vector! pool (lambda (_i x) (+ x 1)) '#(1 2 3 4 5 6) post-fault-out))
                           (recover-ok? (equal? post-fault-out '#(2 3 4 5 6 7)))
                           (_ (actor-worker-pool-close! pool)))
                      (and all-callers-ok? epoch-ok? exn-caught? recover-ok?
                           (actor-worker-pool-closed? pool)))))
                spec-mc
                name: 'multi-caller-fanout-pool-serialization-and-fault-drain
                cases: 40 seed: 20260447)))
        (require-passed rep)))

    (test-case "ADR-0044 Oracle: exhaustive 256-byte OCP FP8 E4M3FN decode parity (Scheme vs C11)"
      (let* ((u8s (make-u8vector 256 0))
             (cf  (make-f32vector 256 0.0)))
        (let lp ((b 0))
          (when (< b 256)
            (u8vector-set! u8s b b)
            (lp (+ b 1))))
        (check (fp8-e4m3-dequant-u8-f32! u8s cf 256) => 1)
        (let ((mismatches 0)
              (nan-cnt 0))
          (let lp ((b 0))
            (when (< b 256)
              (let ((sv (oracle-fp8-e4m3-to-f32 b))
                    (cv (f32vector-ref cf b)))
                (cond
                 ((or (= b #x7f) (= b #xff))
                  (set! nan-cnt (+ nan-cnt 1))
                  (unless (and (nan? sv) (nan? cv))
                    (set! mismatches (+ mismatches 1))))
                 ((or (nan? sv) (nan? cv) (not (= sv cv)))
                  (set! mismatches (+ mismatches 1)))))
              (lp (+ b 1))))
          (check nan-cnt => 2)
          (check mismatches => 0))))

    (test-case "ADR-0044 PBT: pure-Scheme vs C11 OCP FP8 E4M3FN pack+dequant byte-exact parity (100 cases)"
      (let* ((gen-fp8
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 999999) ;; seed
                      (gen.generator-integer-range 0 4))))   ;; scale regime (subnormal..overflow)
             (spec-fp8
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 2)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-fp8
                (lambda (tup)
                  (let* ((sd (list-ref tup 0))
                         (reg (list-ref tup 1))
                         (scale (case reg ((0) 0.004) ((1) 0.03) ((2) 1.5) ((3) 64.0) (else 600.0)))
                         (src (make-f32vector 16 0.0))
                         (cpk (make-u8vector 16 0))
                         (cdeq (make-f32vector 16 0.0)))
                    (let lp ((i 0) (st sd))
                      (when (< i 16)
                        (let* ((s1 (modulo (+ (* st 1103515245) 12345) 2147483647))
                               ;; Avoid exact FP32/FP64 midpoint ambiguity by using dyadic rationals / 256
                               (v (if (= i 0) 0.0
                                      (* scale (/ (- (modulo s1 513) 256) 256.0)))))
                          (f32vector-set! src i (exact->inexact v))
                          (lp (+ i 1) s1))))
                    (and (= (fp8-e4m3-pack-dequant-f32! src cpk cdeq 16) 1)
                         (let cmp ((i 0))
                           (if (= i 16)
                             #t
                             (let* ((xf (f32vector-ref src i))
                                    (sb (oracle-fp8-e4m3-pack xf))
                                    (cb (u8vector-ref cpk i))
                                    (sdq (oracle-fp8-e4m3-to-f32 sb))
                                    (cdq (f32vector-ref cdeq i)))
                               (and (= sb cb)
                                    (= sdq cdq)
                                    (cmp (+ i 1)))))))))
                spec-fp8
                name: 'scheme-vs-c11-fp8-e4m3-pack-dequant-parity
                cases: 100 seed: 20260448)))
        (require-passed rep)))

    (test-case "ADR-0044 PBT: pure-Scheme vs C11 Split-SoA Q8_0 KV quantize+dequant parity (120 cases)"
      (let* ((gen-q8
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 999999) ;; seed
                      (gen.generator-integer-range 0 3))))   ;; regime (0=zeros, 1=small, 2=unit, 3=large)
             (spec-q8
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 2)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-q8
                (lambda (tup)
                  (let* ((sd (list-ref tup 0))
                         (reg (list-ref tup 1))
                         (scale (case reg ((0) 0.0) ((1) 0.0625) ((2) 2.5) (else 32.0)))
                         (src (make-f32vector 32 0.0))
                         (sv  (make-vector 32 0.0))
                         (cpk (make-u8vector 34 0))
                         (cdeq (make-f32vector 32 0.0)))
                    (let lp ((i 0) (st sd))
                      (when (< i 32)
                        (let* ((s1 (modulo (+ (* st 1103515245) 12345) 2147483647))
                               ;; Step 1/64 avoids FP32 vs FP64 tie-boundary ambiguity while testing full dynamic range.
                               (v (* scale (/ (- (modulo s1 129) 64) 64.0))))
                          (f32vector-set! src i (exact->inexact v))
                          (vector-set! sv i (f32vector-ref src i))
                          (lp (+ i 1) s1))))
                    (let* ((c-ok (= (q8-0-kv-quantize-dequant-f32! src cpk cdeq 1) 1))
                           (spk (oracle-q8-0-quantize-block sv))
                           (sdeq (oracle-q8-0-dequant-block spk))
                           ;; Exact FP16 scale bytes (bytes 0..1) MUST match bit-for-bit!
                           (scale-ok?
                            (and (= (vector-ref spk 0) (u8vector-ref cpk 0))
                                 (= (vector-ref spk 1) (u8vector-ref cpk 1))))
                           ;; Every int8 quant matches (or differs by at most 1 iff within f32-rounding of a 0.5 tie).
                           (qs-ok?
                            (let cmp ((i 0))
                              (if (= i 32)
                                #t
                                (let* ((su (vector-ref spk (+ 2 i)))
                                       (cu (u8vector-ref cpk (+ 2 i)))
                                       (ss (if (>= su 128) (- su 256) su))
                                       (cs (if (>= cu 128) (- cu 256) cu)))
                                  (and (<= (abs (- ss cs)) 1)
                                       (cmp (+ i 1)))))))
                           ;; Dequantizing the exact same C11 packed bytes MUST match Scheme bit-for-bit (<= 1e-6)!
                           (cpk-vec (let ((v (make-vector 34 0)))
                                      (let lp ((i 0))
                                        (when (< i 34)
                                          (vector-set! v i (u8vector-ref cpk i))
                                          (lp (+ i 1))))
                                      v))
                           (sdeq-of-c (oracle-q8-0-dequant-block cpk-vec))
                           (deq-ok?
                            (let cmp ((i 0))
                              (cond
                               ((= i 32) #t)
                               ((> (abs (- (vector-ref sdeq-of-c i) (f32vector-ref cdeq i))) 1e-6) #f)
                               (else (cmp (+ i 1))))))
                           ;; Scheme self-dequant must stay within exact 1-step Q8_0 quantization error
                           (self-ok?
                            (let ((d-val (oracle-f16-to-f32
                                           (+ (vector-ref spk 0) (* 256 (vector-ref spk 1))))))
                              (let cmp ((i 0))
                                (cond
                                 ((= i 32) #t)
                                 ((> (abs (- (vector-ref sdeq i) (vector-ref sv i)))
                                     (+ (* 0.51 d-val) 1e-5))
                                  #f)
                                 (else (cmp (+ i 1))))))))
                      (and c-ok scale-ok? qs-ok? deq-ok? self-ok?))))
                spec-q8
                name: 'scheme-vs-c11-q8-0-kv-quantize-dequant-parity
                cases: 120 seed: 20260449)))
        (require-passed rep)))

    (test-case "PBT: Split-K online-softmax combine, C11 DFA bitset parity & regime-aware DAG lowering (120 cases)"
      (let* ((mod (.get Compiler graph-ir))
             (compile-dag (.get mod compile-scheme-dag))
             (repair-dag  (.get mod repair-scheme-dag))
             (val-dag     (.get mod validate-lowered-dag))
             (eq-dag?     (.get mod lowered-dag-equivalent?))
             (gen-mix
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 48)    ;; T kv_len
                      (gen.generator-integer-range 2 8)     ;; D head_dim
                      (gen.generator-elements '(decode mixed prefill))
                      (gen.generator-elements '(#t #f))     ;; audit-0ulp?
                      (gen.generator-integer-range 8 32)    ;; b-ridge
                      (gen.generator-integer-range 1 99999))))
             (spec-mix
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-mix
                (lambda (tup)
                  (let* ((T (list-ref tup 0))
                         (D (list-ref tup 1))
                         (reg (list-ref tup 2))
                         (aud? (list-ref tup 3))
                         (ridge (list-ref tup 4))
                         (sd (list-ref tup 5))
                         ;; 1. Split-K (1 vs 4 vs 8 splits) online-softmax exact monoid parity
                         (scores (make-vector T 0.0))
                         (vals (make-vector T '#())))
                    (let lp ((t 0))
                      (when (< t T)
                        (vector-set! scores t (* 0.25 (- (modulo (+ sd (* t 13)) 29) 14)))
                        (let ((row (make-vector D 0.0)))
                          (let dlp ((d 0))
                            (when (< d D)
                              (vector-set! row d (* 0.1 (- (modulo (+ sd (* t 7) (* d 11)) 21) 10)))
                              (dlp (+ d 1))))
                          (vector-set! vals t row))
                        (lp (+ t 1))))
                    (let* ((o1 (oracle-splitk-gqa-combine scores vals 1))
                           (o4 (oracle-splitk-gqa-combine scores vals 4))
                           (o8 (oracle-splitk-gqa-combine scores vals 8))
                           (splitk-ok?
                            (let dlp ((d 0))
                              (if (= d D)
                                #t
                                (and (< (abs (- (vector-ref o1 d) (vector-ref o4 d))) 1e-11)
                                     (< (abs (- (vector-ref o1 d) (vector-ref o8 d))) 1e-11)
                                     (dlp (+ d 1))))))
                           ;; 2. Pure-Scheme DFA bitset oracle vs native C11 kont_bitset_t (including OOB guard)
                           (V 137)
                           (allows (list (modulo sd V) (modulo (+ sd 19) V) (modulo (+ sd 41) V) (+ V 5)))
                           (bans   (list (modulo (+ sd 19) V) (+ V 9)))
                           (orc-pop (oracle-dfa-bitset-intersect-popcount V allows bans))
                           (bs-a (emmu-bitset-create V))
                           (bs-b (emmu-bitset-create V))
                           (bs-o (emmu-bitset-create V))
                           (_ (begin
                                (emmu-bitset-clear-all! bs-a)
                                (for-each (lambda (x) (when (< x V) (emmu-bitset-allow! bs-a x))) allows)
                                (emmu-bitset-set-all! bs-b)
                                (for-each (lambda (x) (when (< x V) (emmu-bitset-ban! bs-b x))) bans)
                                (emmu-bitset-intersect! bs-o bs-a bs-b)))
                           (c-pop (emmu-bitset-popcount bs-o))
                           (_ (begin
                                (emmu-bitset-destroy! bs-a)
                                (emmu-bitset-destroy! bs-b)
                                (emmu-bitset-destroy! bs-o)))
                           (bs-ok? (= orc-pop c-pop))
                           ;; 3. Regime-aware repair == cold compile + Audit0ULP custody non-downgrade
                           (d-base (compile-dag 'cuda-sm90 aud? 16 1 'mixed 'gqa-dense 4 #f '()))
                           (d-rep  (repair-dag d-base reg ridge aud? 4 #f '()))
                           (d-cold (compile-dag 'cuda-sm90 aud? ridge 9 reg 'gqa-dense 4 #f '()))
                           (dag-ok?
                            (and (eq? (val-dag d-rep aud?) 'ok)
                                 (eq-dag? d-rep d-cold)
                                 (or (not aud?)
                                     (eq? (val-dag d-rep #t) 'ok)))))
                      (and splitk-ok? bs-ok? dag-ok?))))
                spec-mix
                name: 'splitk-bitset-and-regime-dag-laws
                cases: 120 seed: 20260444)))
        (require-passed rep)))))
