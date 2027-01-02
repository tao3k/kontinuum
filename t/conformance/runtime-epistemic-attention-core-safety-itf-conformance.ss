;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/epistemic-attention/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/epistemic-attention/objects)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEpistemicAttentionCoreSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-epistemic-attention-core-safety"
  source-path:          "runtime/epistemic-attention/objects.ss"
  boundary-probe-id:    "runtime-epistemic-attention-core-safety:bounds"
  concurrency-probe-id: "runtime-epistemic-attention-core-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state & head-dim validation
    (cf-assert-true!  "sealed"    (epistemic-attention-sealed?))
    (cf-assert-eq!    "ver"       +epistemic-attn-contract-version+ 1)
    (cf-assert-eq!    "max-h"     +epistemic-attn-max-heads+ 64)
    (cf-assert-true!  "dim-64"    (epistemic-attn-head-dim-valid? 64))
    (cf-assert-true!  "dim-128"   (epistemic-attn-head-dim-valid? 128))
    (cf-assert-true!  "dim-256"   (epistemic-attn-head-dim-valid? 256))
    (cf-assert-true!  "dim-512"   (epistemic-attn-head-dim-valid? 512))
    (cf-assert-false! "dim-96"    (epistemic-attn-head-dim-valid? 96))
    (cf-assert-false! "dim-0"     (epistemic-attn-head-dim-valid? 0))
    (cf-assert-false! "dim-sym"   (epistemic-attn-head-dim-valid? 'bad))

    ;; 2. SuperWarpSparseAttention eligibility, block admission (incl. negative idx & NaN/Inf)
    (cf-assert-true!  "elig-ok"   (.call SuperWarpSparseAttention. .eligible? 7 7 8))
    (cf-assert-false! "elig-w0"   (.call SuperWarpSparseAttention. .eligible? 0 0 0))
    (cf-assert-false! "elig-mis"  (.call SuperWarpSparseAttention. .eligible? 6 7 0))
    (cf-assert-false! "elig-seq"  (.call SuperWarpSparseAttention. .eligible? 7 7 1))
    (cf-assert-true!  "adm-sink"  (.call SuperWarpSparseAttention. .admit-block? 5 5 4 0 32 -9.0 1.0))
    (cf-assert-true!  "adm-loc"   (.call SuperWarpSparseAttention. .admit-block? 5 5 4 30 32 -9.0 1.0))
    (cf-assert-true!  "adm-ub"    (.call SuperWarpSparseAttention. .admit-block? 5 5 4 10 32 2.5 2.0))
    (cf-assert-false! "adm-low"   (.call SuperWarpSparseAttention. .admit-block? 5 5 4 10 32 1.5 2.0))
    (cf-assert-false! "adm-neg"   (.call SuperWarpSparseAttention. .admit-block? 5 5 4 -1 32 9.0 1.0))
    (cf-assert-false! "adm-oob"   (.call SuperWarpSparseAttention. .admit-block? 5 5 4 32 32 9.0 1.0))
    (cf-assert-false! "adm-nan"   (.call SuperWarpSparseAttention. .admit-block? 5 5 4 0 32 +nan.0 1.0))
    (cf-assert-false! "adm-inf"   (.call SuperWarpSparseAttention. .admit-block? 5 5 4 0 32 +inf.0 1.0))
    (cf-assert-eq!    "km-dec"    (.call SuperWarpSparseAttention. .select-kernel-mode 4) 'decode-scalar)
    (cf-assert-eq!    "km-pre"    (.call SuperWarpSparseAttention. .select-kernel-mode 8) 'prefill-amx-b32)

    ;; 3. Super32 / GDN / Batched-GDN specs & EpistemicAttentionBoundaryContract
    (let ((s1 (make-super32-attention-spec 16 32 8 1024 128 3))
          (g1 (make-chunked-gdn-spec 16 32 0 128 128 #t))
          (bg (make-batched-gdn-spec 4 16 16 8 64 128 #f)))
      (cf-assert-true!  "s1-ok"   (epistemic-attn-spec-valid? s1))
      (cf-assert-eq!    "s1-km"   (epistemic-attn-dispatch-spec-kernel-mode s1) 'prefill-amx-b32)
      (cf-assert-true!  "g1-ok"   (epistemic-attn-spec-valid? g1))
      (cf-assert-true!  "bg-ok"   (epistemic-attn-spec-valid? bg))
      (cf-assert-eq!    "bg-nq"   (epistemic-attn-dispatch-spec-n-q-heads bg) 64)
      (cf-assert-eq!    "sw-sav"  (.call ChunkedWyGdnRecurrence. .sweeps-saved 8) 30)
      (cf-assert-eq!    "sw-z"    (.call ChunkedWyGdnRecurrence. .sweeps-saved 0) 0)
      (cf-assert-eq!    "cow-b"   (.call ChunkedWyGdnRecurrence. .cow-saved-bytes 2 64 64) 32768)
      (cf-assert-eq!    "cow-0"   (.call ChunkedWyGdnRecurrence. .cow-saved-bytes 0 64 64) 0))
    (cf-assert-false! "sp-non"    (epistemic-attn-spec-valid? 'not-a-spec))
    (cf-assert-false! "sp-kind"   (epistemic-attn-spec-valid?
                                    (make-epistemic-attn-dispatch-spec 'bogus 1 8 8 128 4 1 'decode-scalar #t 0)))
    (cf-assert-false! "sp-sync"   (epistemic-attn-spec-valid?
                                    (make-epistemic-attn-dispatch-spec 'super32-sparse-attn 1 8 8 128 4 1 'decode-scalar #t 1)))
    (cf-assert-false! "sp-kvgt"   (epistemic-attn-spec-valid?
                                    (make-epistemic-attn-dispatch-spec 'super32-sparse-attn 1 4 8 128 4 1 'decode-scalar #t 0)))
    (cf-assert-true!  "bad-s32"   (cf-rejects-error? (lambda () (make-super32-attention-spec 0 16 4 32 128 1))))
    (cf-assert-true!  "bad-gdn"   (cf-rejects-error? (lambda () (make-chunked-gdn-spec 16 32 4 128 128 #t))))
    (cf-assert-true!  "bad-bgdn"  (cf-rejects-error? (lambda () (make-batched-gdn-spec 32 32 16 0 128 128 #t))))
    (cf-assert-true!  "act-s32"   (cf-rejects-error? (lambda () (.call EpistemicAttentionActuatorPort. .dispatch-super32! #f))))
    (cf-assert-true!  "act-gdn"   (cf-rejects-error? (lambda () (.call EpistemicAttentionActuatorPort. .dispatch-gdn-wy! #f))))

    ;; 4. AnchorFirst short-circuit safety (finite guard) & HeadRoleSplitPolicy
    (cf-assert-true!  "sc-ok"     (.call AnchorFirstSuperWarpAttention. .short-circuit-safe? 1.0 20.0))
    (cf-assert-false! "sc-no"     (.call AnchorFirstSuperWarpAttention. .short-circuit-safe? 5.0 20.0))
    (cf-assert-false! "sc-nan"    (.call AnchorFirstSuperWarpAttention. .short-circuit-safe? +nan.0 20.0))
    (cf-assert-false! "sc-inf"    (.call AnchorFirstSuperWarpAttention. .short-circuit-safe? -inf.0 20.0))
    (let ((p1 (plan-head-role-split 16 4 64 2 2 #b10101))
          (p2 (plan-head-role-split 64 8 64 2 2 (arithmetic-shift 1 63))))
      (cf-assert-eq! "hrs-ret1"   (head-role-split-plan-retrieval-head-count p1) 3)
      (cf-assert-eq! "hrs-loc1"   (head-role-split-plan-local-head-count p1) 13)
      (cf-assert-true! "hrs-bp"   (< (head-role-split-plan-kv-bpat-bps p1) 10000))
      (cf-assert-eq! "hrs-ret64"  (head-role-split-plan-retrieval-head-count p2) 1))
    (cf-assert-true!  "hrs-bad"   (cf-rejects-error? (lambda () (plan-head-role-split 8 4 64 2 2 256))))
    (cf-assert-eq!    "hrs-b0"    (.call HeadRoleSplitPolicy. .estimate-kv-bpat-bps 0 0 64 2 2) 10000)

    ;; 5. Single-pass Epistemic Epilogue & Spectral Replay Horizon
    (let ((ep1 (evaluate-epistemic-epilogue '(10 50 200 0 9000) 8500))
          (ep2 (evaluate-epistemic-epilogue '(100) 8501)))
      (cf-assert-eq!    "ep1-cnt" (epistemic-epilogue-summary-token-count ep1) 5)
      (cf-assert-eq!    "ep1-act" (epistemic-epilogue-summary-jtms-active-count ep1) 3)
      (cf-assert-false! "ep1-col" (epistemic-epilogue-summary-sink-collapse-trap? ep1))
      (cf-assert-true!  "ep2-col" (epistemic-epilogue-summary-sink-collapse-trap? ep2)))
    (cf-assert-true! "ep-neg-s"   (cf-rejects-error? (lambda () (evaluate-epistemic-epilogue '(50) -1))))
    (cf-assert-true! "ep-big-s"   (cf-rejects-error? (lambda () (evaluate-epistemic-epilogue '(50) 10001))))
    (cf-assert-true! "ep-bad-t"   (cf-rejects-error? (lambda () (evaluate-epistemic-epilogue '(-5) 100))))
    (cf-assert-eq!   "srh-3"      (compute-spectral-replay-horizon '(6.0 6.0 6.0 6.0) 18.0) 3)
    (cf-assert-eq!   "srh-end"    (compute-spectral-replay-horizon '(2.0 3.0) 18.0) 2)
    (cf-assert-eq!   "srh-t0"     (compute-spectral-replay-horizon '(6.0) 0.0) 0)
    (cf-assert-eq!   "srh-tnan"   (compute-spectral-replay-horizon '(6.0) +nan.0) 0)
    (cf-assert-true! "srh-neg"    (cf-rejects-error? (lambda () (compute-spectral-replay-horizon '(-1.0) 18.0))))
    (cf-assert-true! "srh-nan"    (cf-rejects-error? (lambda () (compute-spectral-replay-horizon '(+nan.0) 18.0))))

    ;; 6. Intensional visibility, Hot-Tail ExFold-2, Surprisal & Stages
    (cf-assert-true!  "vis-ok"    (intensional-token-visible? 5 8 1 2 10 2))
    (cf-assert-false! "vis-dusa"  (intensional-token-visible? 5 8 1 2 10 1))
    (cf-assert-false! "vis-neg"   (intensional-token-visible? -1 8 0 -2 10 0))
    (cf-assert-false! "vis-mask"  (intensional-token-visible? 5 8 4 2 10 0))
    (cf-assert-true!  "exf-ok"    (hot-tail-exfold-eligible? 1 2 8 2 0 4 10 8 100 500 0 4))
    (cf-assert-false! "exf-neg-l" (hot-tail-exfold-eligible? 1 2 8 2 0 4 10 8 -1 500 0 4))
    (cf-assert-false! "exf-neg-f" (hot-tail-exfold-eligible? 1 2 8 2 0 4 10 8 100 500 -1 4))
    (cf-assert-false! "exf-prot"  (hot-tail-exfold-eligible? 1 2 8 2 1 4 10 8 100 500 0 4))
    (cf-assert-false! "exf-same"  (hot-tail-exfold-eligible? 2 2 8 2 0 4 10 8 100 500 0 4))
    (cf-assert-eq!    "surp-emp"  (compute-wave-epistemic-surprisal-bps '()) 10000)
    (cf-assert-eq!    "surp-avg"  (compute-wave-epistemic-surprisal-bps '(100 300)) 200)
    (let ((st1 (make-super32-attention-stage trigger-every: 2))
          (st2 (make-chunked-gdn-stage trigger-every: 3)))
      (cf-assert-true!  "st1-f"   (.call st1 .should-fire? #f 4))
      (cf-assert-false! "st1-nf"  (.call st1 .should-fire? #f 5))
      (cf-assert-true!  "st1-b"   (epistemic-attn-spec-valid? (.call st1 .build-spec! 8 16 4 64 128 1)))
      (cf-assert-true!  "st2-f"   (.call st2 .should-fire? #f 6))
      (cf-assert-true!  "st2-b"   (epistemic-attn-spec-valid? (.call st2 .build-spec! 8 16 0 128 128 #t)))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((b   (fx+ 1 (fxmodulo (fx+ wid iter) 16)))
           (s   (make-super32-attention-spec b 16 4 128 128 (fx+ 1 wid)))
           (ep  (evaluate-epistemic-epilogue '(10 60 120) 5000)))
      (cf-assert-true! "p8-sealed" (epistemic-attention-sealed?))
      (cf-assert-true! "p8-spec"   (epistemic-attn-spec-valid? s))
      (cf-assert-eq!   "p8-act"    (epistemic-epilogue-summary-jtms-active-count ep) 2)
      (cf-assert-false! "p8-neg"   (.call SuperWarpSparseAttention. .admit-block? 1 1 0 -1 32 5.0 1.0))))

  check-state!:
  (lambda (st tag)
    (let ((dims  (cf-state-int  st "headDimCount"))
          (bad?  (cf-state-bool st "negBlockOrBadSpecAdmitted"))
          (seal? (cf-state-bool st "epistemicAttentionSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":dims") dims 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (epistemic-attention-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeEpistemicAttentionCoreSafetySpec. args))
