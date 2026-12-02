;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/graph-ir/dag-lower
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
        (require-passed rep-dag)))))
