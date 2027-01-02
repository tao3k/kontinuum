;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF conformance, attack-replay, boundary, and 8-thread SMP
;;; concurrency oracle for `compiler/graph-ir/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/compiler/graph-ir/types
        :tao3k/kontinuum/compiler/graph-ir/objects)

(include "itf-harness.ss")

(def (itf-not-unsafe st)
  (let ((u (jref st "unsafeObserved")))
    (when (eq? u #t)
      (error "ITF unsafeObserved=true"))))

(def (itf-assert-true label v)
  (unless v (error (string-append "assertion failed: " label))))

(def (itf-assert-false label v)
  (when v (error (string-append "assertion failed (expected #f): " label))))

(def (itf-assert-eq label a b)
  (unless (equal? a b)
    (error (string-append "assertion failed: " label) a b)))

(def (itf-rejects-error? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (code->arch c)
  (case c
    ((0) 'gqa-dense)
    ((1) 'mla-moe)
    ((2) 'hybrid-ssm-moe)
    ((3) 'looped-qwen35-ptq1)
    (else 'bogus-arch)))

(def (code->backend c)
  (case c
    ((1) 'cpu-c11)
    ((2) 'apple-metal)
    ((3) 'cuda-sm90)
    (else 'unknown-gpu)))

(def (check-boundary-guards!)
  ;; 1. Transformer decode graph & cold/incremental repair + benchmark
  (let ((g0 (make-transformer-decode-graph 0)))
    (itf-assert-eq "decode-0-nodes" (graph-node-count g0) 4)
    (itf-assert-eq "decode-0-gen" (graph-generation g0) 1))
  (let* ((g2 (make-transformer-decode-graph 2))
         (rep (graph-incremental-repair! g2 'kv-tier 1))
         (rep2 (graph-incremental-repair! g2 'custom-dim 7))
         (brep (benchmark-incremental-vs-cold-repair 2)))
    (itf-assert-eq "decode-2-nodes" (graph-node-count g2) 18)
    (itf-assert-eq "decode-2-gen" (graph-generation g2) 3)
    (itf-assert-eq "rep-total" (graph-repair-report-total-nodes rep) 18)
    (itf-assert-eq "rep-dirty" (graph-repair-report-dirty-nodes rep) 2)
    (itf-assert-eq "rep-preserved" (graph-repair-report-preserved-nodes rep) 16)
    (itf-assert-true "rep-equiv" (graph-repair-report-equivalent-to-cold? rep))
    (itf-assert-true "rep-reused-pct" (fx> (graph-repair-report-reused-ratio-pct rep) 80))
    (itf-assert-eq "rep2-dirty" (graph-repair-report-dirty-nodes rep2) 0)
    (itf-assert-true "rep2-equiv" (graph-repair-report-equivalent-to-cold? rep2))
    (itf-assert-true "bench-equiv" (graph-repair-report-equivalent-to-cold? brep))
    (itf-assert-eq "cold-recompile" (graph-cold-compile! g2) 18))
  (itf-assert-true "neg-decode-layers-rejected"
    (itf-rejects-error? (lambda () (make-transformer-decode-graph -1))))

  ;; 2. Frontier unfused graphs across all 4 valid arch kinds & closed-set rejection
  (for-each
    (lambda (ak)
      (let* ((ug (make-frontier-unfused-graph ak 2))
             (rf-m8  (graph-fuse-frontier-ops ug 'apple-metal 8 #t))
             (rf-m16 (graph-fuse-frontier-ops ug 'apple-metal 16 #t))
             (rf-m32 (graph-fuse-frontier-ops ug 'apple-metal 32 #t))
             (rf-m64 (graph-fuse-frontier-ops ug 'apple-metal 64 #f))
             (rf-cu  (graph-fuse-frontier-ops ug 'cuda-sm90 32 #t))
             (rf-cpu (graph-fuse-frontier-ops ug 'cpu-c11 8 #t))
             (rf-amx (graph-fuse-frontier-ops ug 'apple-amx 8 #t)))
        (itf-assert-true "m8-audit" (frontier-fusion-report-audit-0ulp-preserved? rf-m8))
        (itf-assert-true "m8-saved" (fx> (frontier-fusion-report-saved-dispatches rf-m8) 0))
        (itf-assert-true "m16-saved" (fx> (frontier-fusion-report-saved-dispatches rf-m16) 0))
        (when (eq? ak 'gqa-dense)
          (let ((ops-m8  (map ir-node-op-name (compute-graph-nodes (frontier-fusion-report-fused-graph rf-m8))))
                (ops-m16 (map ir-node-op-name (compute-graph-nodes (frontier-fusion-report-fused-graph rf-m16)))))
            (itf-assert-true "m8-swiglu-8x32"
              (and (memq 'metal-fused-gate-up-swiglu-8x32-bk64 ops-m8)
                   (not (memq 'metal-fused-gate-up-swiglu-16x64 ops-m8))))
            (itf-assert-true "m16-swiglu-16x64"
              (and (memq 'metal-fused-gate-up-swiglu-16x64 ops-m16)
                   (not (memq 'metal-fused-gate-up-swiglu-8x32-bk64 ops-m16))))))
        (itf-assert-true "m32-mp" (fx= (frontier-fusion-report-multi-proj-fusions rf-m32) 2))
        (itf-assert-true "m64-mp0" (fx= (frontier-fusion-report-multi-proj-fusions rf-m64) 0))
        (itf-assert-true "cu-saved" (fx> (frontier-fusion-report-saved-dispatches rf-cu) 0))
        (itf-assert-eq "cpu-saved0" (frontier-fusion-report-saved-dispatches rf-cpu) 0)
        (itf-assert-eq "amx-saved0" (frontier-fusion-report-saved-dispatches rf-amx) 0)
        ;; Incremental repair on fused graph stays equivalent to cold compile
        (let ((frep (graph-incremental-repair! (frontier-fusion-report-fused-graph rf-m8) 'batch-size 4)))
          (itf-assert-true "fused-repair-equiv" (graph-repair-report-equivalent-to-cold? frep)))))
    '(gqa-dense mla-moe hybrid-ssm-moe looped-qwen35-ptq1))
  (let ((ug0 (make-frontier-unfused-graph 'gqa-dense 0)))
    (itf-assert-eq "frontier-0-nodes" (graph-node-count ug0) 4))
  (itf-assert-true "unknown-arch-rejected"
    (itf-rejects-error? (lambda () (make-frontier-unfused-graph 'bogus-franken-arch 2))))
  (itf-assert-true "neg-frontier-layers-rejected"
    (itf-rejects-error? (lambda () (make-frontier-unfused-graph 'gqa-dense -1))))
  (let ((ug (make-frontier-unfused-graph 'gqa-dense 1)))
    (itf-assert-true "zero-batch-rejected"
      (itf-rejects-error? (lambda () (graph-fuse-frontier-ops ug 'apple-metal 0 #t))))
    (itf-assert-true "neg-batch-rejected"
      (itf-rejects-error? (lambda () (graph-fuse-frontier-ops ug 'cuda-sm90 -4 #t))))
    (itf-assert-true "unknown-backend-rejected"
      (itf-rejects-error? (lambda () (graph-fuse-frontier-ops ug 'unknown-gpu 8 #t)))))

  ;; 3. Layer-4 C-ABI external compiler artifact admission gate (all 6 branches)
  ;; Fields: (id compiler backend c-abi fast-math? has-0ulp? crosses-cont? touches-cow?)
  (let ((ok-art (make-external-compiler-artifact 'art-ok 'mlir 'cuda-sm90 'kont_linear_ops_t #f #t #f #f))
        (empty-id (make-external-compiler-artifact (string->symbol "") 'mlir 'cuda-sm90 'kont_linear_ops_t #f #t #f #f))
        (bad-be (make-external-compiler-artifact 'art-be 'mlir 'apple-metal 'kont_linear_ops_t #f #t #f #f))
        (bad-cont (make-external-compiler-artifact 'art-cont 'mlir 'cuda-sm90 'kont_linear_ops_t #f #t #t #f))
        (bad-cow (make-external-compiler-artifact 'art-cow 'mlir 'cuda-sm90 'kont_linear_ops_t #f #t #f #t))
        (bad-fm (make-external-compiler-artifact 'art-fm 'mlir 'cuda-sm90 'kont_linear_ops_t #t #t #f #f))
        (bad-rcpt (make-external-compiler-artifact 'art-nr 'mlir 'cuda-sm90 'kont_linear_ops_t #f #f #f #f)))
    (let ((r-ok (admit-external-compiler-artifact ok-art 'cuda-sm90 #t))
          (r-empty (admit-external-compiler-artifact empty-id 'cuda-sm90 #t))
          (r-unsup (admit-external-compiler-artifact ok-art 'unknown-gpu #t))
          (r-be (admit-external-compiler-artifact bad-be 'cuda-sm90 #t))
          (r-cont (admit-external-compiler-artifact bad-cont 'cuda-sm90 #t))
          (r-cow (admit-external-compiler-artifact bad-cow 'cuda-sm90 #t))
          (r-fm-audit (admit-external-compiler-artifact bad-fm 'cuda-sm90 #t))
          (r-fm-fast (admit-external-compiler-artifact bad-fm 'cuda-sm90 #f))
          (r-nr-audit (admit-external-compiler-artifact bad-rcpt 'cuda-sm90 #t))
          (r-nr-fast (admit-external-compiler-artifact bad-rcpt 'cuda-sm90 #f)))
      (itf-assert-true "admit-ok" (external-admission-result-admitted? r-ok))
      (itf-assert-eq "admit-ok-reason" (external-admission-result-reason r-ok) 'admitted-c-abi-layer4)
      (itf-assert-false "reject-empty" (external-admission-result-admitted? r-empty))
      (itf-assert-eq "reject-empty-r" (external-admission-result-reason r-empty) 'empty-artifact-id)
      (itf-assert-false "reject-unsup" (external-admission-result-admitted? r-unsup))
      (itf-assert-eq "reject-unsup-r" (external-admission-result-reason r-unsup) 'unsupported-backend)
      (itf-assert-false "reject-be" (external-admission-result-admitted? r-be))
      (itf-assert-eq "reject-be-r" (external-admission-result-reason r-be) 'backend-mismatch)
      (itf-assert-false "reject-cont" (external-admission-result-admitted? r-cont))
      (itf-assert-eq "reject-cont-r" (external-admission-result-reason r-cont) 'continuation-boundary-violation)
      (itf-assert-false "reject-cow" (external-admission-result-admitted? r-cow))
      (itf-assert-eq "reject-cow-r" (external-admission-result-reason r-cow) 'cow-refcount-violation)
      (itf-assert-false "reject-fm" (external-admission-result-admitted? r-fm-audit))
      (itf-assert-eq "reject-fm-r" (external-admission-result-reason r-fm-audit) 'fast-math-prohibited)
      (itf-assert-true "admit-fm-non-audit" (external-admission-result-admitted? r-fm-fast))
      (itf-assert-false "reject-nr" (external-admission-result-admitted? r-nr-audit))
      (itf-assert-eq "reject-nr-r" (external-admission-result-reason r-nr-audit) 'missing-0ulp-receipt)
      (itf-assert-true "admit-nr-non-audit" (external-admission-result-admitted? r-nr-fast))))

  (emit-refute-probe! "boundary"
    "graph-ir-frontier-fusion-and-admission-safety:arch-enum-repair-fusion-and-c-abi-bounds"))

(def (check-concurrency-storm!)
  (let ((threads
         (let lp ((tid 0) (acc '()))
           (if (fx>= tid 8)
             acc
             (let ((t (spawn
                        (lambda ()
                          (let ((archs (vector 'gqa-dense 'mla-moe 'hybrid-ssm-moe 'looped-qwen35-ptq1)))
                            (let iter ((k 0))
                              (when (fx< k 10)
                                (let* ((ak (vector-ref archs (fxmodulo (fx+ tid k) 4)))
                                       (be (if (fx= (fxand k 1) 0) 'apple-metal 'cuda-sm90))
                                       (ug (make-frontier-unfused-graph ak 2))
                                       (rf (graph-fuse-frontier-ops ug be 8 #t))
                                       (rep (graph-incremental-repair! (frontier-fusion-report-fused-graph rf) 'kv-tier 1))
                                       (art (make-external-compiler-artifact 'art-mt 'mlir be 'kont_linear_ops_t #f #t #f #f))
                                       (adm (admit-external-compiler-artifact art be #t)))
                                  (unless (and (frontier-fusion-report-audit-0ulp-preserved? rf)
                                               (graph-repair-report-equivalent-to-cold? rep)
                                               (external-admission-result-admitted? adm))
                                    (error "concurrent graph-ir invariant failed" tid k)))
                                (iter (fx+ k 1)))))))))
               (lp (fx+ tid 1) (cons t acc)))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency"
    "graph-ir-frontier-fusion-and-admission-safety:concurrent-8thread-repair-fusion-and-admission-storm"))

(def (replay-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jref doc "schema") "leanpoo.attack-trace.v1")
      (verify-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (itf-assert-true "trace-nonempty" (pair? states))
        (for-each
          (lambda (st)
            (itf-not-unsafe st)
            (let* ((ac (jint (jref st "archKind")))
                   (nl (jint (jref st "nLayers")))
                   (bc (jint (jref st "backendCode")))
                   (bs (jint (jref st "batchSize")))
                   (au (eq? (jref st "audit0Ulp") #t))
                   (ug (make-frontier-unfused-graph (code->arch ac) nl))
                   (rf (graph-fuse-frontier-ops ug (code->backend bc) bs au)))
              (itf-assert-true "trace-audit" (frontier-fusion-report-audit-0ulp-preserved? rf))
              (itf-assert-true "trace-saved-nonneg" (fx>= (frontier-fusion-report-saved-dispatches rf) 0))))
          states)))))

(def (verify-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (final-st (jref (car (reverse steps)) "state")))
    (itf-assert-true "attack-final-unsafe" (eq? (jref final-st "unsafeObserved") #t))
    (itf-assert-true "attack-unknown-arch-blocked"
      (itf-rejects-error? (lambda () (make-frontier-unfused-graph 'bogus-arch 2))))
    (let ((ug (make-frontier-unfused-graph 'gqa-dense 1)))
      (itf-assert-true "attack-zero-batch-blocked"
        (itf-rejects-error? (lambda () (graph-fuse-frontier-ops ug 'apple-metal 0 #t)))))
    (let ((bad-art (make-external-compiler-artifact (string->symbol "") 'mlir 'cuda-sm90 'kont_linear_ops_t #f #f #t #f)))
      (itf-assert-false "attack-c-abi-blocked"
        (external-admission-result-admitted? (admit-external-compiler-artifact bad-art 'cuda-sm90 #t))))
    (emit-refute-probe! "backward-refute"
      "graph-ir-frontier-fusion-and-admission-safety:attack:unknown-arch-negative-batch-or-unverified-c-abi-bypass")
    (displayln "[ATTACK-REJECTED] graph-ir-frontier-fusion-and-admission-safety")
    (exit 1)))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (verify-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
    ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
     (for-each replay-trace! (cdr args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK graph-ir-frontier-fusion-and-admission-safety"))
    ((pair? args)
     (replay-trace! (car args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK graph-ir-frontier-fusion-and-admission-safety"))
    (else
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK graph-ir-frontier-fusion-and-admission-safety"))))
