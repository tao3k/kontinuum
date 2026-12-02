;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/graph-ir/dag-lower
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/server/smp-prep
        :tao3k/kontinuum/csrc/ffi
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

    (test-case "Official :clan/poo/testing/property PBT (120 cases): ADR-0039 Scheme DAG lowering + live C11 hotswap round-trip"
      (let* ((m     (c-kont-model-create 2 64 4 2 128 64 16 39001))
             (arena (c-kont-arena-create 32 (c-kont-model-kv-block-bytes m)))
             (eng   (c-kont-engine-create "cpu" m arena 8 64))
             (prev-pid (c-kont-engine-active-plan-id eng))
             (epoch-box (box 1))
             (gen-bool  (gen.generator-elements '(#f #t)))
             (gen-ov    (gen.generator-elements '(#f 0 1)))
             (gen-dag
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 4)              ;; attn-kind
                      (gen.generator-integer-range 0 1)              ;; ffn-kind
                      (gen.generator-integer-range 1 8)              ;; n-layers
                      (gen.generator-elements '("cpu" "metal" "cuda"))
                      gen-bool                                       ;; require-0ulp?
                      (gen.generator-integer-range 4 32)             ;; hw-b-ridge
                      (gen.generator-integer-range 0 2)              ;; regime
                      gen-ov                                         ;; fast-b1-decode override (adversarial!)
                      gen-ov                                         ;; fused-qkv override
                      gen-ov                                         ;; metal-moe-4sg override
                      (gen.generator-integer-range 0 255))))         ;; raw bucket mask (tests 0x3F clamp)
             (spec-dag
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 11)))
                (lambda (v) (+ (list-ref v 2) (list-ref v 5)))))
             (rep-dag
              (pbt.check-property gen-dag
                (lambda (tup)
                  (let* ((attn  (list-ref tup 0))
                         (ffn   (list-ref tup 1))
                         (nl    (list-ref tup 2))
                         (bk    (list-ref tup 3))
                         (req0? (list-ref tup 4))
                         (ridge (list-ref tup 5))
                         (reg   (list-ref tup 6))
                         (ov-f  (list-ref tup 7))
                         (ov-q  (list-ref tup 8))
                         (ov-4  (list-ref tup 9))
                         (bmask (list-ref tup 10))
                         (ep    (unbox epoch-box))
                         (_     (set-box! epoch-box (+ ep 1)))
                         (ovs   (filter cdr
                                        (list (cons 'fast-b1-decode ov-f)
                                              (cons 'fused-qkv ov-q)
                                              (cons 'metal-moe-4sg ov-4)
                                              (cons 'graph-bucket-mask bmask))))
                         (pol   (compile-dag-policy attn ffn nl 64 0 bk req0? ridge reg ep ovs))
                         (flags (compiled-dag-policy-fusion-flags pol))
                         (dg    (compiled-dag-policy-dag-ir-digest pol))
                         (orig  (compiled-dag-policy-original-dispatches pol))
                         (fused (compiled-dag-policy-fused-dispatches pol))
                         (saved (compiled-dag-policy-saved-dispatches pol))
                         (rc    (c-kont-engine-hotswap-compiled-plan
                                  eng
                                  (compiled-dag-policy-regime pol)
                                  (if req0? 1 0)
                                  flags
                                  (compiled-dag-policy-graph-bucket-mask pol)
                                  (compiled-dag-policy-moe-4sg-min-b pol)
                                  (compiled-dag-policy-moe-4sg-min-n pol)
                                  (compiled-dag-policy-moe-fused-rms-min-b pol)
                                  (compiled-dag-policy-fused-qkv-max-b pol)
                                  (compiled-dag-policy-cpu-parallel-min-work pol)
                                  ep
                                  dg))
                         (new-pid (c-kont-engine-active-plan-id eng))
                         (c-flags (c-kont-engine-active-policy-flags eng))
                         (c-epoch (c-kont-engine-active-policy-epoch eng))
                         (c-dg    (c-kont-engine-active-policy-digest eng))
                         (c-rc    (c-kont-engine-active-plan-refcount eng))
                         (ok?
                          (and (= rc 1)
                               (> new-pid prev-pid)
                               (= c-rc 1)
                               (= c-flags flags)
                               (= c-epoch ep)
                               (= c-dg dg)
                               (> dg 0)
                               ;; Fail-closed AuditNonDowngrade: require-0ulp? ALWAYS clears FAST_B1_DECODE
                               (or (not req0?)
                                   (= (bitwise-and c-flags +pol-fast-b1-decode+) 0))
                               (<= (compiled-dag-policy-graph-bucket-mask pol) +pol-default-graph-buckets+)
                               (> (compiled-dag-policy-moe-4sg-min-b pol) 0)
                               (> (compiled-dag-policy-cpu-parallel-min-work pol) 0)
                               (= saved (- orig fused))
                               (> fused 0))))
                    (set! prev-pid new-pid)
                    ok?))
                spec-dag
                name: 'scheme-dag-policy-lowering-and-c11-hotswap
                cases: 120 seed: 20260439)))
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)
        (c-kont-model-destroy m)
        (require-passed rep-dag)))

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
                           (cn (c-kont-spec-propose-ngram-s32 hs32 hlen max-w min-n cbuf))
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
                           (cbr (c-kont-spec-propose-tree-s32 hs32 hlen max-w min-n max-br tbuf tlens))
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

    (test-case "ADR-0040 PBT: Gambit-SMP concurrent host prep is bit-exact across workers=1 vs workers=4 (40 cases)"
      (let* ((gen-smp
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 16)    ;; batch-n
                      (gen.generator-integer-range 1 99999))))
             (spec-smp
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 2)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-smp
                (lambda (tup)
                  (let* ((bn (list-ref tup 0))
                         (sd (list-ref tup 1))
                         (hists (make-vector bn '#()))
                         (s32s (make-vector bn (make-s32vector 1 0)))
                         (bs-specs (make-vector bn '(() . ())))
                         (ojobs (make-vector bn #f)))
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
                                               (+ 1 i))))
                        (lp (+ i 1))))
                    (let ((p1 (smp-parallel-propose-drafts hists 4 2 1))
                          (p4 (smp-parallel-propose-drafts hists 4 2 4))
                          (c1 (smp-parallel-propose-drafts-c11 s32s 4 2 1))
                          (c4 (smp-parallel-propose-drafts-c11 s32s 4 2 4))
                          (b1 (smp-parallel-compile-bitsets 1024 bs-specs 1))
                          (b4 (smp-parallel-compile-bitsets 1024 bs-specs 4))
                          (o1 (smp-parallel-eval-oracles ojobs 1))
                          (o4 (smp-parallel-eval-oracles ojobs 4)))
                      (and (equal? p1 p4)
                           (equal? p1 c1)
                           (equal? c1 c4)
                           (equal? b1 b4)
                           (equal? o1 o4)))))
                spec-smp
                name: 'gambit-smp-host-prep-determinism
                cases: 40 seed: 20260442)))
        (require-passed rep)))

    (test-case "ADR-0041 PBT: live spec-batch smp-parallel-stage-spec-drafts! matches serial 100% bit-exact (80 cases)"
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
                    (let* ((w1 (smp-parallel-stage-spec-drafts! jobs d1 l1 16 4 1))
                           (w4 (smp-parallel-stage-spec-drafts! jobs d4 l4 16 4 4))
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
                name: 'live-spec-batch-smp-stage-parity
                cases: 80 seed: 20260443)))
        (require-passed rep)))))
