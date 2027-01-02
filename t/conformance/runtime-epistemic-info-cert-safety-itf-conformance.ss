;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/epistemic-attention/information-certificate.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEpistemicInfoCertSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-epistemic-info-cert-safety"
  source-path:          "runtime/epistemic-attention/information-certificate.ss"
  boundary-probe-id:    "runtime-epistemic-info-cert-safety:bounds"
  concurrency-probe-id: "runtime-epistemic-info-cert-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Seal, O(1) LUT symbol coercion, fail-closed unknown fallback
    (cf-assert-true!  "lattice-sealed" (cert-lattice-sealed?))
    (cf-assert-true!  "sym-zero"       (cert-known-symbol? 'zero-ulp-exact))
    (cf-assert-true!  "sym-argmax"     (cert-known-symbol? 'argmax-invariant))
    (cf-assert-true!  "sym-kl"         (cert-known-symbol? 'bounded-kl))
    (cf-assert-true!  "sym-quot"       (cert-known-symbol? 'canonical-quotient))
    (cf-assert-true!  "sym-star"       (cert-known-symbol? 'star-causal-routed-top-m))
    (cf-assert-false! "sym-unk"        (cert-known-symbol? 'bogus-cert))
    (cf-assert-false! "sym-notsym"     (cert-known-symbol? "zero-ulp-exact"))
    (cf-assert-eq!    "coerce-zero"    (coerce-information-certificate 'zero-ulp-exact) ZeroUlpExactCert.)
    (cf-assert-eq!    "coerce-argmax"  (coerce-information-certificate 'argmax-invariant) ArgmaxInvariantCert.)
    (cf-assert-eq!    "coerce-kl"      (coerce-information-certificate 'bounded-kl) BoundedKlCert.)
    (cf-assert-eq!    "coerce-quot"    (coerce-information-certificate 'canonical-quotient) CanonicalQuotientCert.)
    (cf-assert-eq!    "coerce-unk"     (coerce-information-certificate 'does-not-exist) ZeroUlpExactCert.)
    (cf-assert-eq!    "coerce-non-sym" (coerce-information-certificate 42) ZeroUlpExactCert.)

    ;; 2. Finite positive predicate & NaN/Inf fail-closed sanitization
    (cf-assert-true!  "fin-pos-ok"   (cert-finite-positive? 0.5))
    (cf-assert-false! "fin-pos-zero" (cert-finite-positive? 0.0))
    (cf-assert-false! "fin-pos-neg"  (cert-finite-positive? -1.0))
    (cf-assert-false! "fin-pos-nan"  (cert-finite-positive? +nan.0))
    (cf-assert-false! "fin-pos-inf"  (cert-finite-positive? +inf.0))

    (let ((am-nan (make-argmax-invariant-cert eps-mass: +nan.0 z-alpha: +inf.0 max-slack-nats: -inf.0))
          (kl-nan (make-bounded-kl-cert delta: +nan.0 z-alpha: +nan.0 max-slack-nats: +inf.0)))
      (cf-assert-true! "am-nan-valid" (information-certificate? am-nan))
      (cf-assert-true! "kl-nan-valid" (information-certificate? kl-nan))
      (cf-assert-eq!   "am-nan-eps"   (cert-effective-super32-eps-mass am-nan) 5.0e-4)
      (cf-assert-eq!   "am-nan-z"     (cert-effective-super32-z-alpha am-nan) 3.5)
      (cf-assert-eq!   "kl-nan-eps"   (cert-effective-super32-eps-mass kl-nan) 2.0e-2)
      (cf-assert-eq!   "kl-nan-z"     (cert-effective-super32-z-alpha kl-nan) 2.5))

    ;; 3. Exact log2 & precomputed cutoff LUT + lattice strictness meet
    (cf-assert-eq! "log2-1"    (cert-ceil-log2 1) 0)
    (cf-assert-eq! "log2-2"    (cert-ceil-log2 2) 1)
    (cf-assert-eq! "log2-1024" (cert-ceil-log2 1024) 10)
    (cf-assert-eq! "cut-1"     (cert-cumulative-exact-cutoff 1) 26.0)
    (cf-assert-true! "cut-mono"
      (fl> (cert-cumulative-exact-cutoff 4096) (cert-cumulative-exact-cutoff 64)))
    (cf-assert-true! "cut-exact-ge-argmax"
      (fl>= (cert-effective-super32-cutoff ZeroUlpExactCert. 2048)
            (cert-effective-super32-cutoff ArgmaxInvariantCert. 2048)))
    (cf-assert-true! "cut-argmax-ge-kl"
      (fl>= (cert-effective-super32-cutoff ArgmaxInvariantCert. 2048)
            (cert-effective-super32-cutoff BoundedKlCert. 2048)))

    (cf-assert-eq! "rank-zero"   (cert-strictness-rank ZeroUlpExactCert.) 2)
    (cf-assert-eq! "rank-argmax" (cert-strictness-rank ArgmaxInvariantCert.) 1)
    (cf-assert-eq! "rank-kl"     (cert-strictness-rank BoundedKlCert.) 0)
    (cf-assert-eq! "meet-keep-0" (cert-meet-strictest ZeroUlpExactCert. BoundedKlCert.) ZeroUlpExactCert.)
    (cf-assert-eq! "meet-keep-1" (cert-meet-strictest BoundedKlCert. ArgmaxInvariantCert.) ArgmaxInvariantCert.)

    ;; 4. Crest, topology divisor, lossy flags, and fail-closed admission gates
    (cf-assert-eq!   "crest-nan"   (cert-crest-effective-z-alpha 3.5 +nan.0) 5.568)
    (cf-assert-eq!   "crest-flat"  (cert-crest-effective-z-alpha 3.5 1.2) 3.5)
    (cf-assert-eq!   "topo-rec"    (cert-topology-union-divisor 48 16 #t 0.0625 256) 1.0)
    (cf-assert-eq!   "topo-swa"    (cert-topology-union-divisor 48 16 #f 0.0625 256) 3.0)
    (cf-assert-eq!   "topo-eps-0"  (cert-topology-adapted-eps-mass ZeroUlpExactCert. 48 16 #f) 0.0)
    (cf-assert-false! "lossy-bl-0" (cert-admit-lossy-blocklist? ZeroUlpExactCert.))
    (cf-assert-true!  "lossy-bl-1" (cert-admit-lossy-blocklist? ArgmaxInvariantCert.))
    (cf-assert-false! "lossy-op-0" (cert-admit-lossy-oopp-drop? ZeroUlpExactCert.))

    (let ((cut1024 (cert-effective-super32-cutoff ZeroUlpExactCert. 1024)))
      (cf-assert-true!  "af-ok"
        (cert-admit-anchor-first-super32? ZeroUlpExactCert. 0 1 0 1024 4096 2 4 7 7 3 3 1024 cut1024 4096 128))
      (cf-assert-false! "af-rej-nan-cut"
        (cert-admit-anchor-first-super32? ZeroUlpExactCert. 0 1 0 1024 4096 2 4 7 7 3 3 1024 +nan.0 4096 128))
      (cf-assert-false! "af-rej-neg-sink"
        (cert-admit-anchor-first-super32? ZeroUlpExactCert. 0 1 0 1024 4096 -1 4 7 7 3 3 1024 cut1024 4096 128))
      (cf-assert-false! "af-rej-neg-env"
        (cert-admit-anchor-first-super32? ZeroUlpExactCert. 0 1 0 1024 4096 2 4 7 7 3 3 1024 cut1024 4096 -4)))

    (cf-assert-true!  "batched-ok"
      (cert-admit-batched-certified-super32? ArgmaxInvariantCert. 0 4 1024 4096 2 4 5 5 1 1 1024 4096 128))
    (cf-assert-false! "batched-rej-neg-loc"
      (cert-admit-batched-certified-super32? ArgmaxInvariantCert. 0 4 1024 4096 2 -1 5 5 1 1 1024 4096 128))

    (cf-assert-true!  "env-sync-ok"
      (cert-admit-envelope-sync? ArgmaxInvariantCert. 32 2 4 4096 128))
    (cf-assert-false! "env-sync-rej-zero-ulp"
      (cert-admit-envelope-sync? ZeroUlpExactCert. 32 2 4 4096 128))
    (cf-assert-false! "env-sync-rej-neg-sink"
      (cert-admit-envelope-sync? ArgmaxInvariantCert. 20 -10 4 4096 128))

    ;; 5. BPAT & MoE co-routing projections
    (cf-assert-eq! "bpat-admit" (cert-effective-kv-bpat-bytes #t 32 10 4096 128) (+ (* 22 4096) (* 32 128)))
    (cf-assert-eq! "bpat-rej"   (cert-effective-kv-bpat-bytes #f 32 10 4096 128) (* 32 4096))
    (cf-assert-eq! "alpha-0"    (cert-moe-corouting-alpha ZeroUlpExactCert.) 1.0)
    (cf-assert-eq! "aq16-0"     (cert-moe-corouting-alpha-q16 ZeroUlpExactCert.) 0)
    (cf-assert-eq! "budget-0"   (cert-moe-corouting-budget ZeroUlpExactCert. 8 8 64 1) 0)
    (cf-assert-eq! "floor-0"    (cert-moe-corouting-mass-floor-q16 ZeroUlpExactCert.) 65536)
    (cf-assert-eq! "res-fl-0"   (cert-residency-mass-floor-q16 ZeroUlpExactCert.) 65536)
    (cf-assert-true! "aq16-mono"
      (fx>= (cert-moe-corouting-alpha-q16 ArgmaxInvariantCert.)
            (cert-moe-corouting-alpha-q16 BoundedKlCert.)))
    (cf-assert-true! "budget-mono"
      (fx>= (cert-moe-corouting-budget ArgmaxInvariantCert. 8 8 64 1)
            (cert-moe-corouting-budget BoundedKlCert. 8 8 64 1)))
    (let ((fl-am (cert-moe-corouting-mass-floor-q16 ArgmaxInvariantCert.))
          (fl-kl (cert-moe-corouting-mass-floor-q16 BoundedKlCert.)))
      (cf-assert-true! "floor-am-strict-lt-cap" (and (fx> fl-am 22938) (fx< fl-am 64225)))
      (cf-assert-true! "floor-kl-strict-lt-cap" (and (fx> fl-kl 22938) (fx< fl-kl 64225)))
      (cf-assert-true! "floor-mono"             (fx> fl-am fl-kl))))

  state-check!:
  (lambda (st _idx)
    (let* ((rk (cf-jint  (cf-jref st "certRank")))
           (sl (cf-jint  (cf-jref st "seqLen")))
           (ls (cf-jint  (cf-jref st "lutSize")))
           (co (cf-jbool (cf-jref st "cutoffOk")))
           (se (cf-jbool (cf-jref st "latticeSealed")))
           (uo (cf-jbool (cf-jref st "unsafeObserved")))
           (c  (cond ((fx= rk 2) ZeroUlpExactCert.)
                     ((fx= rk 1) ArgmaxInvariantCert.)
                     (else BoundedKlCert.))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and se (cert-lattice-sealed?)))
      (cf-assert-eq!    "st-lut"       ls 5)
      (cf-assert-true!  "st-cut-ok"    co)
      (cf-assert-eq!    "st-rank"      (cert-strictness-rank c) rk)
      (cf-assert-true!  "st-sl-pos"    (fx>= sl 1))
      (cf-assert-true!  "st-cut-fin"   (cert-finite-positive? (cert-effective-super32-cutoff c sl)))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((sl  (fx+ 64 (fx* (fxmodulo (fx+ wid it) 16) 64)))
           (c   (if (fx= (fxmodulo (fx+ wid it) 2) 0) ZeroUlpExactCert. ArgmaxInvariantCert.))
           (cut (cert-effective-super32-cutoff c sl)))
      (cf-assert-true! "w-sealed" (cert-lattice-sealed?))
      (cf-assert-true! "w-fin"    (cert-finite-positive? cut))
      (cf-assert-eq!   "w-meet"   (cert-meet-strictest ZeroUlpExactCert. c) ZeroUlpExactCert.)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((sl (cf-jint  (cf-jref final-st "seqLen")))
           (co (cf-jbool (cf-jref final-st "cutoffOk"))))
      (cf-assert-false! "atk-bad-sl"     (cert-admit-anchor-first-super32? ZeroUlpExactCert. 0 1 0 sl 4096 2 4 1 1 1 1 sl 30.0 4096 128))
      (cf-assert-false! "atk-bad-nan"    (cert-admit-anchor-first-super32? ZeroUlpExactCert. 0 1 0 1024 4096 2 4 1 1 1 1 1024 +nan.0 4096 128))
      (cf-assert-false! "atk-cut-false"  co)
      (cf-assert-eq!    "atk-no-downgrade" (cert-meet-strictest ZeroUlpExactCert. BoundedKlCert.) ZeroUlpExactCert.))))

(def (main . args)
  (conformance-funflow-main! RuntimeEpistemicInfoCertSafetySpec. args))
