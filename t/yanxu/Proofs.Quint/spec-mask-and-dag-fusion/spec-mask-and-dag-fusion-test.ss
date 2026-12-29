;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/spec-batch-oracles)
(export spec-mask-and-dag-fusion-test)

(def spec-mask-and-dag-fusion-test
  (test-suite "Proofs.Quint spec-mask-and-dag-fusion contract & ADR-0051 PBT"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0051 Quint, Lean & CBMC #36 scope"
      (def mod (.get Proofs.Quint spec-mask-and-dag-fusion))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'spec-mask-and-dag-fusion)
      (check (.get desc spec-file)
             => "dev/proofs/quint/spec-mask-and-dag-fusion/spec_mask_and_dag_fusion.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/spec-mask-and-dag-fusion/spec_mask_and_dag_fusion_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'spec-mask-and-dag-fusion)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("compiler/graph-ir/dag-lowerer.ss")) => #t)
      (check ((.get ff matches-paths?) '("server/scheduler-plane/features/speculative-cascade/spec-verify.ss")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))

    (test-case "ADR-0051 PBT: Unified 4-state speculative mask contract fail-closed invariants (80 cases)"
      (let* ((gen-m
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 1)   ;; has-dfa?
                      (gen.generator-integer-range 0 1)   ;; dfa-ok?
                      (gen.generator-integer-range 0 1)   ;; has-base?
                      (gen.generator-integer-range 0 1)   ;; inter-ok?
                      (gen.generator-integer-range 0 8)))) ;; popcount
             (spec-m
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 5)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-m
                (lambda (tup)
                  (let* ((hd (= (list-ref tup 0) 1))
                         (ok (= (list-ref tup 1) 1))
                         (hb (= (list-ref tup 2) 1))
                         (io (= (list-ref tup 3) 1))
                         (pp (list-ref tup 4))
                         (o1 (oracle-spec-mask-resolve hd ok hb io pp)))
                    (and (memq o1 '(unconstrained ready unsat mask-failed))
                         (if (and hd (not ok)) (eq? o1 'mask-failed) #t)
                         (if (and hd hb (not io)) (eq? o1 'mask-failed) #t)
                         (if (eq? o1 'unconstrained) (and (not hd) (not hb)) #t)
                         (if (eq? o1 'unsat) (and (or hd hb) (<= pp 0)) #t)
                         (if (eq? o1 'ready) (and (or hd hb) (> pp 0)) #t))))
                spec-m
                name: 'unified-4state-spec-mask-contract
                cases: 80 seed: 20260511)))
        (require-passed rep)))

    (test-case "ADR-0051 PBT: Sound DAG fusion edge rewriting (0 dangling deps) & fused/split QKV repair parity (80 cases)"
      (let* ((archs '#(gqa-dense gqa-moe mla-moe hybrid-ssm-moe looped-qwen35-ptq1))
             (bks   '#(cpu apple-metal cuda-sm90))
             (gen-d
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 4)   ;; arch index
                      (gen.generator-integer-range 0 2)   ;; backend index
                      (gen.generator-integer-range 1 4)   ;; n-layers
                      (gen.generator-integer-range 0 1)   ;; fused-qkv?
                      (gen.generator-integer-range 0 1)))) ;; audit-0ulp?
             (spec-d
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 5)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-d
                (lambda (tup)
                  (let* ((arch (vector-ref archs (list-ref tup 0)))
                         (bk   (vector-ref bks   (list-ref tup 1)))
                         (nl   (list-ref tup 2))
                         (fq?  (= (list-ref tup 3) 1))
                         (au?  (= (list-ref tup 4) 1))
                         (d1 (compile-scheme-dag bk au? 16 1 'mixed arch nl #f
                                                 (list (cons 'metal-fused-qkv? fq?))))
                         (d2 (repair-scheme-dag d1 'mixed 16 au? nl #f
                                                (list (cons 'metal-fused-qkv? (not fq?)))))
                         (d2-cold (compile-scheme-dag bk au? 16 2 'mixed arch nl #f
                                                      (list (cons 'metal-fused-qkv? (not fq?))))))
                    (and (eq? (validate-lowered-dag d1 au?) 'ok)
                         (eq? (validate-dag-closedness (lowered-dag-nodes d1)) 'ok)
                         (eq? (validate-lowered-dag d2 au?) 'ok)
                         (eq? (validate-dag-closedness (lowered-dag-nodes d2)) 'ok)
                         (lowered-dag-equivalent? d2 d2-cold))))
                spec-d
                name: 'sound-dag-fusion-closedness-and-qkv-repair
                cases: 80 seed: 20260512)))
        (require-passed rep)))))
