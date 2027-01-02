;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/merkle-hybrid-graph.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(.def (RuntimeEmmuMerkleHybridGraphSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-merkle-hybrid-graph-safety"
  source-path:          "runtime/emmu-kv/merkle-hybrid-graph.ss"
  boundary-probe-id:    "runtime-emmu-merkle-hybrid-graph-safety:bounds"
  concurrency-probe-id: "runtime-emmu-merkle-hybrid-graph-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing
    (cf-assert-true! "sealed" (merkle-hybrid-graph-sealed?))
    (cf-assert-true! "facade" (object? MerkleHybridGraphContract.))
    (cf-assert-eq!   "max-l"  (.@ MerkleHybridGraphContract. max-layers) 128)

    ;; 2. Periodic hybrid layer schedule: pure GQA (gdn-per-gqa=0), 3:1 hybrid, boundaries 1 & 128
    (let ((pure-gqa (make-periodic-hybrid-layer-schedule 4 0))
          (hyb-3-1  (make-periodic-hybrid-layer-schedule 8 3))
          (min-1    (make-periodic-hybrid-layer-schedule 1 0))
          (max-128  (make-periodic-hybrid-layer-schedule 128 3)))
      (cf-assert-eq! "gqa-len" (u8vector-length pure-gqa) 4)
      (cf-assert-eq! "gqa-0"   (u8vector-ref pure-gqa 0) +emmu-layer-kind-gqa-mix1024x+)
      (cf-assert-eq! "gqa-3"   (u8vector-ref pure-gqa 3) +emmu-layer-kind-gqa-mix1024x+)
      (cf-assert-eq! "hyb-0"   (u8vector-ref hyb-3-1 0) +emmu-layer-kind-gdn-5tier+)
      (cf-assert-eq! "hyb-2"   (u8vector-ref hyb-3-1 2) +emmu-layer-kind-gdn-5tier+)
      (cf-assert-eq! "hyb-3"   (u8vector-ref hyb-3-1 3) +emmu-layer-kind-gqa-mix1024x+)
      (cf-assert-eq! "hyb-7"   (u8vector-ref hyb-3-1 7) +emmu-layer-kind-gqa-mix1024x+)
      (cf-assert-eq! "min-len" (u8vector-length min-1) 1)
      (cf-assert-eq! "max-len" (u8vector-length max-128) 128))
    (%assert-throws! "sched-0"   (lambda () (make-periodic-hybrid-layer-schedule 0 0)))
    (%assert-throws! "sched-129" (lambda () (make-periodic-hybrid-layer-schedule 129 0)))
    (%assert-throws! "sched-neg" (lambda () (make-periodic-hybrid-layer-schedule 4 -1)))

    ;; 3. Merkle prefix sealing & exact deduplication conservation
    ;;    batch=2, n-blocks=4, blk-tokens=2 -> 16 u32 tokens.
    ;;    First 2 blocks identical across both branches; block 2 diverges.
    (let* ((toks (u32vector 10 11 20 21 30 31 40 41
                            10 11 20 21 99 31 40 41))
           (doms (u32vector 7 7))
           (rec  (seal-and-dedup-emmu-merkle-prefix! toks doms 2 4 2 +emmu-layer-kind-gdn-5tier+)))
      (cf-assert-true! "rec-ok"  (emmu-merkle-prefix-receipt? rec))
      (cf-assert-true! "cons-ok" (emmu-merkle-prefix-conservation-valid? rec))
      (cf-assert-eq!   "lcp-2"   (emmu-merkle-prefix-receipt-lcp-blocks rec) 2)
      (cf-assert-eq!   "naive-8" (emmu-merkle-prefix-receipt-naive-blocks rec) 8)
      (cf-assert-eq!   "dedup-6" (emmu-merkle-prefix-receipt-dedup-blocks rec) 6)
      (cf-assert-eq!   "saved-2" (emmu-merkle-prefix-receipt-saved-blocks rec) 2)
      ;; Shared prefix slots match (`blk < lcp`); divergent slots strictly disjoint
      (let ((pm (emmu-merkle-prefix-receipt-phys-slot-map rec)))
        (cf-assert-eq!   "sh-0" (u32vector-ref pm 0) (u32vector-ref pm 4))
        (cf-assert-eq!   "sh-1" (u32vector-ref pm 1) (u32vector-ref pm 5))
        (cf-assert-true! "dv-2" (not (fx= (u32vector-ref pm 2) (u32vector-ref pm 6)))))
      ;; Cross-tenant isolation: different branch domains force lcp=0
      (let ((rec-x (seal-and-dedup-emmu-merkle-prefix! toks (u32vector 7 8) 2 4 2 +emmu-layer-kind-gqa-mix1024x+)))
        (cf-assert-true! "x-cons" (emmu-merkle-prefix-conservation-valid? rec-x))
        (cf-assert-eq!   "x-lcp0" (emmu-merkle-prefix-receipt-lcp-blocks rec-x) 0)
        (cf-assert-eq!   "x-sav0" (emmu-merkle-prefix-receipt-saved-blocks rec-x) 0))
      ;; Fail-closed dimension, buffer, layer-kind, and zero-domain rejections
      (%assert-throws! "seal-b0"   (lambda () (seal-and-dedup-emmu-merkle-prefix! toks doms 0 4 2 0)))
      (%assert-throws! "seal-b65"  (lambda () (seal-and-dedup-emmu-merkle-prefix! toks doms 65 4 2 0)))
      (%assert-throws! "seal-nb0"  (lambda () (seal-and-dedup-emmu-merkle-prefix! toks doms 2 0 2 0)))
      (%assert-throws! "seal-nbhi" (lambda () (seal-and-dedup-emmu-merkle-prefix! toks doms 2 1025 2 0)))
      (%assert-throws! "seal-bt0"  (lambda () (seal-and-dedup-emmu-merkle-prefix! toks doms 2 4 0 0)))
      (%assert-throws! "seal-lk2"  (lambda () (seal-and-dedup-emmu-merkle-prefix! toks doms 2 4 2 2)))
      (%assert-throws! "seal-short-t" (lambda () (seal-and-dedup-emmu-merkle-prefix! (u32vector 1 2) doms 2 4 2 0)))
      (%assert-throws! "seal-short-d" (lambda () (seal-and-dedup-emmu-merkle-prefix! toks (u32vector 7) 2 4 2 0)))
      (%assert-throws! "seal-dom0"    (lambda () (seal-and-dedup-emmu-merkle-prefix! toks (u32vector 0 7) 2 4 2 0))))

    ;; 4. Hybrid graph plan compilation & ping-pong execution + unknown mode fail-closed
    (let* ((kinds (make-periodic-hybrid-layer-schedule 4 1))
           (rdoms (u32vector 7 7))
           (plan  (compile-emmu-hybrid-layer-graph-plan kinds 2 1 7 rdoms 2 2 2))
           (pool  (create-worker-slab-pool 2))
           (gdn-c 0)
           (gqa-c 0)
           (ffn-c 0))
      (cf-assert-true! "plan-ok" (emmu-hybrid-graph-plan? plan))
      (cf-assert-eq!   "p-nl"    (emmu-hybrid-graph-plan-n-layers plan) 4)
      (cf-assert-eq!   "p-gdn"   (emmu-hybrid-graph-plan-n-gdn-layers plan) 2)
      (cf-assert-eq!   "p-gqa"   (emmu-hybrid-graph-plan-n-gqa-layers plan) 2)
      (let ((rc1 (execute-emmu-hybrid-graph-pingpong-fanout!
                   plan pool
                   (lambda (_L _mb _s) (set! gdn-c (fx+ gdn-c 1)))
                   (lambda (_L _mb _s) (set! gqa-c (fx+ gqa-c 1)))
                   (lambda _           (set! ffn-c (fx+ ffn-c 1)))
                   'async-dual))
            (rc2 (execute-emmu-hybrid-graph-pingpong-fanout!
                   plan pool
                   (lambda (_L _mb _s) (void))
                   (lambda (_L _mb _s) (void))
                   (lambda _           (void))
                   'unified-steal)))
        (cf-assert-true! "exec-1" (fx> rc1 0))
        (cf-assert-true! "exec-2" (fx> rc2 0))
        (cf-assert-true! "gdn-ran" (fx> gdn-c 0))
        (cf-assert-true! "gqa-ran" (fx> gqa-c 0))
        (cf-assert-true! "ffn-ran" (fx> ffn-c 0)))
      (%assert-throws! "bad-mode"
        (lambda () (execute-emmu-hybrid-graph-pingpong-fanout! plan pool void void void 'bogus-mode)))
      (%assert-throws! "bad-kind"
        (lambda () (compile-emmu-hybrid-layer-graph-plan (u8vector 0 9) 2 1 7 rdoms 2 2 2)))
      (%assert-throws! "bad-nl0"
        (lambda () (compile-emmu-hybrid-layer-graph-plan (make-u8vector 0) 2 1 7 rdoms 2 2 2)))
      (%assert-throws! "bad-nl129"
        (lambda () (compile-emmu-hybrid-layer-graph-plan (make-u8vector 129 0) 2 1 7 rdoms 2 2 2)))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (merkle-hybrid-graph-sealed?))
    (let* ((toks (u32vector 1 2 3 4 1 2 (fx+ 5 wid) 4))
           (doms (u32vector (fx+ wid 1) (fx+ wid 1)))
           (rec  (seal-and-dedup-emmu-merkle-prefix! toks doms 2 2 2 +emmu-layer-kind-gdn-5tier+)))
      (cf-assert-true! "p8-cons" (emmu-merkle-prefix-conservation-valid? rec))
      (cf-assert-eq!   "p8-lcp"  (emmu-merkle-prefix-receipt-lcp-blocks rec) 1)))

  check-state!:
  (lambda (st tag)
    (let ((b      (cf-st-get st "batchSize" 2))
          (nb     (cf-st-get st "nBlocks" 4))
          (lcp    (cf-st-get st "lcpBlocks" 0))
          (naive  (cf-st-get st "naiveBlocks" 8))
          (dedup  (cf-st-get st "dedupBlocks" 8))
          (saved  (cf-st-get st "savedBlocks" 0))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":lcp-lo") (and (fixnum? lcp) (fx>= lcp 0)))
      (cf-assert-true!  (string-append tag ":lcp-hi") (and (fixnum? nb) (fx<= lcp nb)))
      (cf-assert-eq!    (string-append tag ":naive")  naive (fx* b nb))
      (cf-assert-eq!    (string-append tag ":sum")    (fx+ dedup saved) naive)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe)
      (let ((rec (make-emmu-merkle-prefix-receipt
                   b nb lcp naive dedup saved (make-u32vector naive 0) (make-u64vector naive 0))))
        (cf-assert-true! (string-append tag ":live") (emmu-merkle-prefix-conservation-valid? rec))))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuMerkleHybridGraphSafetySpec. args))
