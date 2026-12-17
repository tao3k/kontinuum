;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/decision-stream/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/decision-stream/types)

(include "conformance-funflow-runner.ss")

(def (%family-sym code)
  (case code
    ((0) 'generic)
    ((1) 'qwen)
    ((2) 'gemma)
    ((3) 'llama)
    (else 'unknown-family)))

(.def (ServerHttpDecisionStreamTypesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-http-decision-stream-types-safety"
  source-path:          "server/http-plane/features/decision-stream/types.ss"
  boundary-probe-id:    "server-http-decision-stream-types-safety:bounds"
  concurrency-probe-id: "server-http-decision-stream-types-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed prototypes, contract, and O(1) family profile LUT
    (cf-assert-true!  "types-sealed"     (decision-stream-types-sealed?))
    (cf-assert-true!  "contract-obj"     (object? DecisionStreamFeatureContract))
    (for-each
      (lambda (fam)
        (cf-assert-true! "fam-known"     (model-architecture-profile-known? fam))
        (let ((p (resolve-model-architecture-profile fam)))
          (cf-assert-true! "fam-valid"   (model-architecture-profile-valid? p))
          (cf-assert-eq!   "fam-id-eq"   (.@ p family-id) fam)))
      '(generic qwen gemma llama))
    (cf-assert-eq!    "qwen-eos"         (.@ QwenArchitectureProfile. eos-token-id) 151645)
    (cf-assert-eq!    "qwen-think"       (.@ QwenArchitectureProfile. think-end-token-id) 248069)
    (cf-assert-eq!    "gemma-eos"        (.@ GemmaArchitectureProfile. eos-token-id) 1)
    (cf-assert-eq!    "llama-eos"        (.@ LlamaArchitectureProfile. eos-token-id) 128009)
    (cf-assert-false! "fam-unknown"      (model-architecture-profile-known? 'mistral))
    (cf-assert-false! "fam-non-sym"      (model-architecture-profile-known? "qwen"))
    (cf-assert-true!  "resolve-rej-unk"  (cf-rejects-error? (lambda () (resolve-model-architecture-profile 'mistral))))
    (cf-assert-true!  "resolve-rej-str"  (cf-rejects-error? (lambda () (resolve-model-architecture-profile "qwen"))))

    ;; 2. Decoupled SSE chunk kind LUT & checked smart constructor
    (for-each
      (lambda (k)
        (cf-assert-true! "kind-ok"       (decoupled-sse-chunk-kind-valid? k))
        (let ((c (make-checked-decoupled-sse-chunk k 0 "payload")))
          (cf-assert-true! "chunk-ok"    (decoupled-sse-chunk-valid? c))
          (cf-assert-eq!   "chunk-k"     (decoupled-sse-chunk-kind c) k)
          (cf-assert-eq!   "chunk-s"     (decoupled-sse-chunk-seq c) 0)))
      '(delta meta done error))
    (cf-assert-false! "kind-bad-sym"     (decoupled-sse-chunk-kind-valid? 'ping))
    (cf-assert-false! "kind-bad-str"     (decoupled-sse-chunk-kind-valid? "delta"))
    (cf-assert-false! "chunk-non"        (decoupled-sse-chunk-valid? 'not-a-chunk))
    (cf-assert-false! "chunk-bad-kind"   (decoupled-sse-chunk-valid? (make-decoupled-sse-chunk 'ping 1 "x")))
    (cf-assert-false! "chunk-neg-seq"    (decoupled-sse-chunk-valid? (make-decoupled-sse-chunk 'delta -1 "x")))
    (cf-assert-true!  "mk-rej-kind"      (cf-rejects-error? (lambda () (make-checked-decoupled-sse-chunk 'ping 0 "x"))))
    (cf-assert-true!  "mk-rej-neg"       (cf-rejects-error? (lambda () (make-checked-decoupled-sse-chunk 'delta -1 "x"))))
    (cf-assert-true!  "mk-rej-nonfx"     (cf-rejects-error? (lambda () (make-checked-decoupled-sse-chunk 'delta "0" "x"))))

    ;; 3. Model architecture profile validator fail-closed boundaries
    (cf-assert-false! "prof-non-obj"     (model-architecture-profile-valid? 42))
    (cf-assert-false! "prof-partial"     (model-architecture-profile-valid? (.o family-id: 'x)))
    (cf-assert-false! "prof-bad-eos"     (model-architecture-profile-valid? (.mix (.o eos-token-id: -2) ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-thk"     (model-architecture-profile-valid? (.mix (.o think-end-token-id: -2) ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-ms"      (model-architecture-profile-valid? (.mix (.o max-sessions: 0) ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-mo"      (model-architecture-profile-valid? (.mix (.o max-options: 0) ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-mct"     (model-architecture-profile-valid? (.mix (.o max-chat-tokens: 0) ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-vmin"    (model-architecture-profile-valid? (.mix (.o vsync-min-slice-us: 0) ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-vmax"    (model-architecture-profile-valid? (.mix (.o vsync-min-slice-us: 1000 vsync-max-slice-us: 900) ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-stride"  (model-architecture-profile-valid? (.mix (.o vsync-check-stride: 0) ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-fid"     (model-architecture-profile-valid? (.mix (.o family-id: "qwen") ModelArchitectureProfileBase.)))
    (cf-assert-false! "prof-bad-ptok"    (model-architecture-profile-valid? (.mix (.o pretokenizer-family: "sp") ModelArchitectureProfileBase.)))

    ;; 4. Decision stream policy validator & channel struct
    (cf-assert-true!  "pol-base-ok"      (decision-stream-policy-valid? DecisionStreamPolicyBase.))
    (cf-assert-false! "pol-non-obj"      (decision-stream-policy-valid? #f))
    (cf-assert-false! "pol-partial"      (decision-stream-policy-valid? (.o policy-id: 'x)))
    (cf-assert-false! "pol-lock-io-t"    (decision-stream-policy-valid? (.mix (.o allow-lock-held-io?: #t) DecisionStreamPolicyBase.)))
    (cf-assert-false! "pol-mbuf-0"       (decision-stream-policy-valid? (.mix (.o max-buffered-chunks: 0) DecisionStreamPolicyBase.)))
    (cf-assert-false! "pol-batch-0"      (decision-stream-policy-valid? (.mix (.o step-chunk-batch-size: 0) DecisionStreamPolicyBase.)))
    (cf-assert-false! "pol-batch-gt"     (decision-stream-policy-valid? (.mix (.o max-buffered-chunks: 4 step-chunk-batch-size: 8) DecisionStreamPolicyBase.)))
    (cf-assert-false! "pol-bad-pid"      (decision-stream-policy-valid? (.mix (.o policy-id: "bad") DecisionStreamPolicyBase.)))
    (let ((ch (make-decoupled-sse-channel #f #f 64 #f #f #f #f #f #f #f #f)))
      (cf-assert-true! "chan-pred"       (decoupled-sse-channel? ch))
      (cf-assert-eq!   "chan-max"        (decoupled-sse-channel-max-buffered ch) 64)))

  state-check!:
  (lambda (st _idx)
    (let* ((fc     (cf-jint  (cf-jref st "familyCode")))
           (seq    (cf-jint  (cf-jref st "chunkSeq")))
           (mbuf   (cf-jint  (cf-jref st "maxBuffered")))
           (bsz    (cf-jint  (cf-jref st "batchSize")))
           (lio    (cf-jbool (cf-jref st "allowLockHeldIo")))
           (sealed (cf-jbool (cf-jref st "typesSealed")))
           (uo     (cf-jbool (cf-jref st "unsafeObserved")))
           (fam    (%family-sym fc))
           (prof   (resolve-model-architecture-profile fam))
           (chk    (make-checked-decoupled-sse-chunk 'delta seq "ok"))
           (pol    (.mix (.o allow-lock-held-io?: lio
                             max-buffered-chunks: mbuf
                             step-chunk-batch-size: bsz)
                         DecisionStreamPolicyBase.)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and sealed (decision-stream-types-sealed?)))
      (cf-assert-true!  "st-prof-ok"   (model-architecture-profile-valid? prof))
      (cf-assert-true!  "st-chunk-ok"  (decoupled-sse-chunk-valid? chk))
      (cf-assert-true!  "st-pol-ok"    (decision-stream-policy-valid? pol))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((fam  (%family-sym (fxmodulo (fx+ wid it) 4)))
           (prof (resolve-model-architecture-profile fam))
           (chk  (make-checked-decoupled-sse-chunk 'delta (fx+ (fx* wid 16) it) "tok")))
      (cf-assert-true! "w-sealed"   (decision-stream-types-sealed?))
      (cf-assert-true! "w-prof-ok"  (model-architecture-profile-valid? prof))
      (cf-assert-true! "w-chunk-ok" (decoupled-sse-chunk-valid? chk))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((fc   (cf-jint  (cf-jref final-st "familyCode")))
           (seq  (cf-jint  (cf-jref final-st "chunkSeq")))
           (mbuf (cf-jint  (cf-jref final-st "maxBuffered")))
           (bsz  (cf-jint  (cf-jref final-st "batchSize")))
           (lio  (cf-jbool (cf-jref final-st "allowLockHeldIo")))
           (pol  (.mix (.o allow-lock-held-io?: lio
                           max-buffered-chunks: mbuf
                           step-chunk-batch-size: bsz)
                       DecisionStreamPolicyBase.)))
      (cf-assert-false! "atk-fam-rej"   (model-architecture-profile-known? (%family-sym fc)))
      (cf-assert-true!  "atk-chunk-err" (cf-rejects-error? (lambda () (make-checked-decoupled-sse-chunk 'delta seq "x"))))
      (cf-assert-false! "atk-pol-rej"   (decision-stream-policy-valid? pol)))))

(def (main . args)
  (conformance-funflow-main! ServerHttpDecisionStreamTypesSafetySpec. args))
