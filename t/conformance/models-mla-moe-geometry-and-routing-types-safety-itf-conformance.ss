;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/mla-moe/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/mla-moe/types)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ModelsMlaMoeTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "models-mla-moe-geometry-and-routing-types-safety"
  source-path:          "models/mla-moe/types.ss"
  boundary-probe-id:    "models-mla-moe-geometry-and-routing-types-safety:bounds"
  concurrency-probe-id: "models-mla-moe-geometry-and-routing-types-safety:p8-storm"
  attack-probe-id:      "models-mla-moe-geometry-and-routing-types-safety:attack:odd-rope-or-bad-k"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((kv   (cf-jint (cf-jref st "kvLoraRank")))
           (rope (cf-jint (cf-jref st "qkRopeDim")))
           (topk (cf-jint (cf-jref st "sparseTopk")))
           (e    (cf-jint (cf-jref st "nExperts")))
           (k    (cf-jint (cf-jref st "kPerTok")))
           (rk   (if (fx= (cf-jint (cf-jref st "routingKind")) 0) 'softmax 'sigmoid-bias))
           (mla  (make-mla-attention-config kv 128 rope 128 topk))
           (moe  (make-sparse-moe-config e k 1536 1536 rk #t)))
      (cf-assert-true! "replay-mla-valid" (mla-attention-config-valid? mla))
      (cf-assert-true! "replay-mla-type" (element? MlaAttentionConfigType mla))
      (cf-assert-eq! "replay-mla-validate" (validate-mla-attention-config! mla) mla)
      (cf-assert-true! "replay-moe-valid" (sparse-moe-config-valid? moe))
      (cf-assert-true! "replay-moe-type" (element? SparseMoeConfigType moe))
      (cf-assert-eq! "replay-moe-validate" (validate-sparse-moe-config! moe) moe)))

  boundary-check!:
  (lambda ()
    ;; 1. Closed routing alphabet, even RoPE dim, and DSA sparse-topk domain
    (for-each (lambda (s)
                (cf-assert-true! "rk-ok" (moe-routing-kind-sym? s))
                (cf-assert-true! "rk-type-ok" (element? MoeRoutingKindSymbol s)))
              '(softmax sigmoid-bias))
    (cf-assert-false! "rk-bad" (moe-routing-kind-sym? 'top1-greedy))
    (cf-assert-false! "rk-type-bad" (element? MoeRoutingKindSymbol 'top1-greedy))

    (for-each (lambda (d) (cf-assert-true! "rope-ok" (mla-rope-dim-valid? d))) '(2 32 64 128))
    (for-each (lambda (d) (cf-assert-false! "rope-bad" (mla-rope-dim-valid? d))) '(-4 0 1 3 63))

    (for-each (lambda (k) (cf-assert-true! "topk-ok" (mla-sparse-topk-blocks-valid? k))) '(0 2 8 16))
    (for-each (lambda (k) (cf-assert-false! "topk-bad" (mla-sparse-topk-blocks-valid? k))) '(-2 -1 1))

    ;; 2. Valid boundary MLA & Sparse MoE configs
    (let ((mla-dense (make-mla-attention-config 1 1 2 1 0))
          (mla-dsa   (make-mla-attention-config 512 128 64 128 2))
          (moe-min   (make-sparse-moe-config 1 1 1 0 'softmax #f))
          (moe-full  (make-sparse-moe-config 256 8 2048 2048 'sigmoid-bias #t)))
      (cf-assert-true! "mla-dense-ok" (mla-attention-config-valid? mla-dense))
      (cf-assert-true! "mla-dsa-ok" (mla-attention-config-valid? mla-dsa))
      (cf-assert-eq! "mla-validate-id" (validate-mla-attention-config! mla-dsa) mla-dsa)
      (cf-assert-true! "moe-min-ok" (sparse-moe-config-valid? moe-min))
      (cf-assert-true! "moe-full-ok" (sparse-moe-config-valid? moe-full))
      (cf-assert-eq! "moe-validate-id" (validate-sparse-moe-config! moe-full) moe-full))

    ;; 3. Exhaustive single-field invalidation on MLA configs
    (for-each (lambda (bad)
                (cf-assert-false! "bad-mla-pred" (mla-attention-config-valid? bad))
                (cf-assert-false! "bad-mla-type" (element? MlaAttentionConfigType bad))
                (cf-assert-rejects! "bad-mla-validate" (lambda () (validate-mla-attention-config! bad))))
              (list
                'not-a-mla
                (make-mla-attention-config 0 128 64 128 0)
                (make-mla-attention-config -1 128 64 128 0)
                (make-mla-attention-config 512 0 64 128 0)
                (make-mla-attention-config 512 128 0 128 0)
                (make-mla-attention-config 512 128 63 128 0)
                (make-mla-attention-config 512 128 64 0 0)
                (make-mla-attention-config 512 128 64 128 -1)
                (make-mla-attention-config 512 128 64 128 1)))

    ;; 4. Exhaustive single-field invalidation on Sparse MoE configs
    (for-each (lambda (bad)
                (cf-assert-false! "bad-moe-pred" (sparse-moe-config-valid? bad))
                (cf-assert-false! "bad-moe-type" (element? SparseMoeConfigType bad))
                (cf-assert-rejects! "bad-moe-validate" (lambda () (validate-sparse-moe-config! bad))))
              (list
                'not-a-moe
                (make-sparse-moe-config 0 1 1536 0 'softmax #t)
                (make-sparse-moe-config 8 0 1536 0 'softmax #t)
                (make-sparse-moe-config 8 9 1536 0 'softmax #t)
                (make-sparse-moe-config 8 2 0 0 'softmax #t)
                (make-sparse-moe-config 8 2 1536 -1 'softmax #t))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((k    (fxmodulo (fx+ tid iter) 3))
           (topk (cond ((fx= k 0) 0) ((fx= k 1) 2) (else 16)))
           (rk   (if (fx= (fxand k 1) 0) 'softmax 'sigmoid-bias))
           (mla  (make-mla-attention-config 512 128 64 128 topk))
           (moe  (make-sparse-moe-config 64 (fx+ 1 k) 1536 0 rk #t)))
      (cf-assert-true! "w-mla-ok" (mla-attention-config-valid? mla))
      (cf-assert-true! "w-moe-ok" (sparse-moe-config-valid? moe))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((kv   (cf-jint (cf-jref final-st "kvLoraRank")))
           (rope (cf-jint (cf-jref final-st "qkRopeDim")))
           (topk (cf-jint (cf-jref final-st "sparseTopk")))
           (e    (cf-jint (cf-jref final-st "nExperts")))
           (k    (cf-jint (cf-jref final-st "kPerTok")))
           (bad-mla (make-mla-attention-config kv 128 rope 128 topk))
           (bad-moe (make-sparse-moe-config e k 1536 0 'softmax #t)))
      (cf-assert-false! "attack-rope-odd" (mla-rope-dim-valid? rope))
      (cf-assert-false! "attack-topk-one" (mla-sparse-topk-blocks-valid? topk))
      (cf-assert-false! "attack-mla-invalid" (mla-attention-config-valid? bad-mla))
      (cf-assert-false! "attack-moe-invalid" (sparse-moe-config-valid? bad-moe))
      (cf-assert-rejects! "attack-mla-rejects" (lambda () (validate-mla-attention-config! bad-mla)))
      (cf-assert-rejects! "attack-moe-rejects" (lambda () (validate-sparse-moe-config! bad-moe))))))

(def (main . args)
  (conformance-funflow-main! ModelsMlaMoeTypesSpec. args))
