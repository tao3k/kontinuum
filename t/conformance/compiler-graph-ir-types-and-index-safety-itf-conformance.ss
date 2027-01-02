;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/graph-ir/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/graph-ir/types)

(include "conformance-funflow-runner.ss")

(def (%make-sample-nodes n unique-ids)
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (let ((id (if (fx< i unique-ids) i 0)))
        (lp (fx+ i 1)
            (cons (make-ir-node id 'kont.ir.linear 'qkv-proj '(x) '(y)
                                '(batch-size dtype) #f 1)
                  acc))))))

(.def (CompilerGraphIrTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-graph-ir-types-and-index-safety"
  source-path:          "compiler/graph-ir/types.ss"
  boundary-probe-id:    "compiler-graph-ir-types-and-index-safety:bounds"
  concurrency-probe-id: "compiler-graph-ir-types-and-index-safety:p8-storm"
  attack-probe-id:      "compiler-graph-ir-types-and-index-safety:attack:dup-id-or-bad-adm"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((nc   (cf-jint (cf-jref st "nodeCount")))
           (uid  (cf-jint (cf-jref st "uniqueIds")))
           (orig (cf-jint (cf-jref st "origDispatches")))
           (fusd (cf-jint (cf-jref st "fusedDispatches")))
           (savd (cf-jint (cf-jref st "savedDispatches")))
           (adm  (cf-jbool (cf-jref st "admittedFlag")))
           (rc   (cf-jint (cf-jref st "reasonCode")))
           (rsn  (if (fx= rc 1) 'admitted-c-abi-layer4 'fast-math-prohibited))
           (g    (make-compute-graph (%make-sample-nodes nc uid)
                                     '((batch-size . 4) (dtype . f16))
                                     1 0))
           (ffr  (make-frontier-fusion-report g 'apple-metal 4 orig fusd savd 1 1 0 #t))
           (ear  (make-external-admission-result 'art-1 adm rsn)))
      (cf-assert-true! "replay-graph-valid" (compute-graph-valid? g))
      (cf-assert-true! "replay-index-present" (hash-table? (compute-graph-node-index g)))
      (cf-assert-true! "replay-ffr-valid" (frontier-fusion-report-valid? ffr))
      (cf-assert-true! "replay-ear-valid" (external-admission-result-valid? ear))))

  boundary-check!:
  (lambda ()
    ;; 1. Closed O(1) eq-hash domain sets & POO types
    (for-each (lambda (d)
                (cf-assert-true! "dialect-ok" (ir-dialect-symbol? d))
                (cf-assert-true! "dialect-type-ok" (element? IrDialectSymbol d)))
              '(kont.ir.embed kont.ir.norm kont.ir.linear kont.ir.rope
                kont.ir.attention kont.ir.ssm kont.ir.ffn kont.ir.moe
                kont.ir.fused kont.ir.mask))
    (cf-assert-false! "dialect-bad" (ir-dialect-symbol? 'kont.ir.bogus))
    (cf-assert-false! "dialect-non-sym" (ir-dialect-symbol? "kont.ir.linear"))

    (for-each (lambda (b)
                (cf-assert-true! "dev-ok" (device-cap-symbol? b))
                (cf-assert-true! "dev-type-ok" (element? DeviceCapSymbol b)))
              '(cpu-c11 apple-amx apple-metal cuda-sm90))
    (cf-assert-false! "dev-bad" (device-cap-symbol? 'vulkan))

    (for-each (lambda (s)
                (cf-assert-true! "sdim-ok" (sensitive-dim-symbol? s))
                (cf-assert-true! "sdim-type-ok" (element? SensitiveDimSymbol s)))
              '(batch-size dtype kv-tier deterministic-mode vocab-size device-cap))
    (cf-assert-false! "sdim-bad" (sensitive-dim-symbol? 'unknown-dim))

    (for-each (lambda (a)
                (cf-assert-true! "arch-ok" (frontier-arch-symbol? a))
                (cf-assert-true! "arch-type-ok" (element? FrontierArchSymbol a)))
              '(gqa-dense mla-moe hybrid-ssm-moe looped-qwen35-ptq1))
    (cf-assert-false! "arch-bad" (frontier-arch-symbol? 'rnn-legacy))

    (for-each (lambda (k)
                (cf-assert-true! "ck-ok" (compiler-kind-symbol? k))
                (cf-assert-true! "ck-type-ok" (element? CompilerKindSymbol k)))
              '(offline-mlir sonicboom-mlir cute-dsl native-c11))
    (cf-assert-false! "ck-bad" (compiler-kind-symbol? 'jit-unsafe))

    ;; 2. IR node & single-pass O(N) unique-ID compute-graph index
    (let* ((n0 (make-ir-node 0 'kont.ir.norm 'rmsnorm '(x) '(h0) '(dtype) '(plan-0) 0))
           (n1 (make-ir-node 1 'kont.ir.fused 'qkv-fused '(h0) '(qkv) '(batch-size) #f 2))
           (g  (make-compute-graph (list n0 n1) '((batch-size . 8) (dtype . f16)) 3 1))
           (idx (compute-graph-node-index g)))
      (cf-assert-true! "n0-valid" (element? IrNodeType n0))
      (cf-assert-true! "n1-valid" (element? IrNodeType n1))
      (cf-assert-true! "g-valid" (element? ComputeGraphType g))
      (cf-assert-true! "idx-hit-0" (eq? (hash-get idx 0) n0))
      (cf-assert-true! "idx-hit-1" (eq? (hash-get idx 1) n1))
      (cf-assert-eq! "idx-len" (hash-length idx) 2))

    ;; Reject bad IR nodes (neg id, bad dialect, empty op, bad sensitive-dim, neg version)
    (cf-assert-false! "node-neg-id"
      (ir-node-valid? (make-ir-node -1 'kont.ir.norm 'rmsnorm '() '() '() #f 0)))
    (cf-assert-false! "node-bad-dial"
      (ir-node-valid? (make-ir-node 0 'bad.dialect 'rmsnorm '() '() '() #f 0)))
    (cf-assert-false! "node-empty-op"
      (ir-node-valid? (make-ir-node 0 'kont.ir.norm '|| '() '() '() #f 0)))
    (cf-assert-false! "node-bad-sdim"
      (ir-node-valid? (make-ir-node 0 'kont.ir.norm 'rmsnorm '() '() '(bad-dim) #f 0)))
    (cf-assert-false! "node-neg-ver"
      (ir-node-valid? (make-ir-node 0 'kont.ir.norm 'rmsnorm '() '() '() #f -1)))

    ;; Reject duplicate node IDs, duplicate env keys, negative generation/rebuild
    (let* ((a (make-ir-node 7 'kont.ir.norm 'rmsnorm '() '() '() #f 0))
           (b (make-ir-node 7 'kont.ir.ffn 'swiglu '() '() '() #f 0)))
      (cf-assert-false! "dup-id-idx" (compute-graph-node-index (make-compute-graph (list a b) '() 0 0)))
      (cf-assert-false! "dup-id-graph" (compute-graph-valid? (make-compute-graph (list a b) '() 0 0)))
      (cf-assert-false! "dup-env-graph" (compute-graph-valid? (make-compute-graph (list a) '((k . 1) (k . 2)) 0 0)))
      (cf-assert-false! "neg-gen-graph" (compute-graph-valid? (make-compute-graph (list a) '() -1 0)))
      (cf-assert-false! "neg-reb-graph" (compute-graph-valid? (make-compute-graph (list a) '() 0 -1))))

    ;; 3. DagOverrideListType fail-closed checks
    (cf-assert-true! "override-ok" (element? DagOverrideListType '((a . 1) (b . #t))))
    (cf-assert-false! "override-dup" (dag-override-alist-valid? '((a . 1) (a . 2))))
    (cf-assert-false! "override-nonpair" (dag-override-alist-valid? '(a b)))
    (cf-assert-false! "override-empty-key" (dag-override-alist-valid? '((|| . 1))))

    ;; 4. GraphRepairReportType & FrontierFusionReportType conservation
    (cf-assert-true! "rep-ok" (element? GraphRepairReportType (make-graph-repair-report 10 3 7 70 #t)))
    (cf-assert-false! "rep-bad-sum" (graph-repair-report-valid? (make-graph-repair-report 10 3 8 70 #t)))
    (cf-assert-false! "rep-bad-pct" (graph-repair-report-valid? (make-graph-repair-report 10 3 7 101 #t)))
    (cf-assert-false! "rep-neg-dirty" (graph-repair-report-valid? (make-graph-repair-report 10 -1 11 70 #t)))

    (let ((g (make-compute-graph (%make-sample-nodes 2 2) '() 1 0)))
      (cf-assert-true! "ffr-ok"
        (element? FrontierFusionReportType (make-frontier-fusion-report g 'apple-metal 4 12 5 7 2 3 0 #t)))
      (cf-assert-false! "ffr-bad-backend"
        (frontier-fusion-report-valid? (make-frontier-fusion-report g 'bad-bk 4 12 5 7 2 3 0 #t)))
      (cf-assert-false! "ffr-zero-batch"
        (frontier-fusion-report-valid? (make-frontier-fusion-report g 'apple-metal 0 12 5 7 2 3 0 #t)))
      (cf-assert-false! "ffr-fused-gt-orig"
        (frontier-fusion-report-valid? (make-frontier-fusion-report g 'apple-metal 4 5 6 -1 0 0 0 #t)))
      (cf-assert-false! "ffr-bad-saved"
        (frontier-fusion-report-valid? (make-frontier-fusion-report g 'apple-metal 4 12 5 6 0 0 0 #t))))

    ;; 5. ExternalCompilerArtifactType & ExternalAdmissionResultType
    (let ((art (make-external-compiler-artifact 'k1 'native-c11 'apple-metal 'kont_k1 #f #t #f #f)))
      (cf-assert-true! "art-ok" (element? ExternalCompilerArtifactType art)))
    (cf-assert-false! "art-bad-ck"
      (external-compiler-artifact-valid?
        (make-external-compiler-artifact 'k1 'bad-ck 'apple-metal 'kont_k1 #f #t #f #f)))
    (cf-assert-false! "art-empty-abi"
      (external-compiler-artifact-valid?
        (make-external-compiler-artifact 'k1 'native-c11 'apple-metal '|| #f #t #f #f)))

    (cf-assert-true! "adm-ok-true"
      (element? ExternalAdmissionResultType (make-external-admission-result 'k1 #t 'admitted-c-abi-layer4)))
    (cf-assert-true! "adm-ok-false"
      (element? ExternalAdmissionResultType (make-external-admission-result 'k1 #f 'fast-math-prohibited)))
    (cf-assert-false! "adm-true-bad-reason"
      (external-admission-result-valid? (make-external-admission-result 'k1 #t 'fast-math-prohibited)))
    (cf-assert-false! "adm-false-admitted-reason"
      (external-admission-result-valid? (make-external-admission-result 'k1 #f 'admitted-c-abi-layer4)))
    (cf-assert-false! "adm-true-empty-id"
      (external-admission-result-valid? (make-external-admission-result '|| #t 'admitted-c-abi-layer4))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((n (fx+ 2 (fxmodulo (fx+ tid iter) 5)))
           (g (make-compute-graph (%make-sample-nodes n n) '((batch-size . 4)) iter 0))
           (idx (compute-graph-node-index g)))
      (cf-assert-true! "w-graph-valid" (compute-graph-valid? g))
      (cf-assert-eq! "w-idx-len" (hash-length idx) n)
      (cf-assert-true! "w-dial" (ir-dialect-symbol? 'kont.ir.fused))
      (cf-assert-true! "w-adm" (external-admission-result-valid?
                                 (make-external-admission-result 'art #t 'admitted-c-abi-layer4)))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((nc  (cf-jint (cf-jref final-st "nodeCount")))
           (uid (cf-jint (cf-jref final-st "uniqueIds")))
           (adm (cf-jbool (cf-jref final-st "admittedFlag")))
           (rc  (cf-jint (cf-jref final-st "reasonCode")))
           (rsn (if (fx= rc 1) 'admitted-c-abi-layer4 'fast-math-prohibited))
           (g   (make-compute-graph (%make-sample-nodes nc uid) '() 1 0))
           (ear (make-external-admission-result 'art-bad adm rsn)))
      (cf-assert-false! "attack-dup-id-graph" (compute-graph-valid? g))
      (cf-assert-false! "attack-dup-id-index" (compute-graph-node-index g))
      (cf-assert-false! "attack-bad-admission" (external-admission-result-valid? ear)))))

(def (main . args)
  (conformance-funflow-main! CompilerGraphIrTypesSpec. args))
