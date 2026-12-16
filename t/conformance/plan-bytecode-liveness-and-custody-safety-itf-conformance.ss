;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/graph-ir/plan-bytecode.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode)

(include "conformance-funflow-runner.ss")

(.def (PlanBytecodeLivenessSpec. @ ConformanceFunflowSpec.)
  target-name:          "plan-bytecode-liveness-and-custody-safety"
  source-path:          "compiler/graph-ir/plan-bytecode.ss"
  boundary-probe-id:    "plan-bytecode-liveness-and-custody-safety:sexpr-fusion-liveness-custody-and-wire-bounds"
  concurrency-probe-id: "plan-bytecode-liveness-and-custody-safety:concurrent-8thread-compile-fuse-and-digest-storm"
  attack-probe-id:      "plan-bytecode-liveness-and-custody-safety:attack:audit-0ulp-ext-provider-alias-or-neg-param-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((nl  (cf-jint (cf-jref st "nLayers")))
           (sav (cf-jint (cf-jref st "fusedSavedOps")))
           (ext (cf-jint (cf-jref st "extProviderOps")))
           (r0  (cf-jbool (cf-jref st "audit0Ulp")))
           (gen (cf-jint (cf-jref st "generation")))
           (bk  (if (and (not r0) (fx> ext 0)) 'cuda-sm90 (if (fx> sav 0) 'apple-metal 'cpu)))
           (cp  (compile-plan-bytecode 'hybrid-ssm-moe nl bk r0 'decode gen)))
      (cf-assert-eq! "trace-verdict-ok" (verify-plan-liveness-and-custody (compiled-plan-ops cp) nl r0) 'ok)
      (cf-assert-true! "trace-audit-excludes-ext" (or (not r0) (fx= (compiled-plan-ext-provider-ops cp) 0)))
      (cf-assert-eq! "trace-u32-len" (u32vector-length (compiled-plan-u32-words cp)) (fx* (compiled-plan-op-count cp) 4))
      (cf-assert-true! "trace-digest-pos" (> (compiled-plan-digest cp) 0))))

  boundary-check!:
  (lambda ()
    ;; 1. All model architecture families, fusion rewrites, and provider annotations
    (let* ((cp-gqa    (compile-plan-bytecode 'gqa-dense 4 'cpu #t 'decode 1))
           (cp-qkn    (compile-plan-bytecode 'gqa-qknorm 4 'apple-metal #t 'prefill 2 #t))
           (cp-moe    (compile-plan-bytecode 'gqa-moe 4 'cuda-sm90 #f 'mixed 3))
           (cp-mla    (compile-plan-bytecode 'mla-moe 4 'cuda-sm90 #f 'decode 4))
           (cp-dsa    (compile-plan-bytecode 'mla-dsa-moe 4 'apple-metal #t 'decode 5))
           (cp-hyb    (compile-plan-bytecode 'hybrid-ssm-moe 8 'apple-metal #t 'decode 6))
           (cp-qwen4  (compile-plan-bytecode 'qwen4-moe 8 'apple-metal #t 'decode 7 #t '(ssm ssm ssm qsa ssm ssm ssm gqa) 1))
           (cp-looped (compile-plan-bytecode 'looped-qwen35-ptq1 44 'apple-metal #t 'decode 8)))
      (cf-assert-eq! "gqa-compact" (compiled-plan-unrolled? cp-gqa) #f)
      (cf-assert-true! "qkn-ops-pos" (fx> (compiled-plan-op-count cp-qkn) 0))
      (cf-assert-true! "moe-cuda-ext" (fx> (compiled-plan-ext-provider-ops cp-moe) 0))
      (cf-assert-true! "mla-cuda-ext" (fx> (compiled-plan-ext-provider-ops cp-mla) 0))
      (cf-assert-eq! "dsa-audit-no-ext" (compiled-plan-ext-provider-ops cp-dsa) 0)
      (cf-assert-true! "hyb-unrolled-fused" (and (compiled-plan-unrolled? cp-hyb) (fx> (compiled-plan-fused-saved-ops cp-hyb) 0)))
      (cf-assert-true! "qwen4-super-cb-fused" (fx> (compiled-plan-fused-saved-ops cp-qwen4) 10))
      (cf-assert-true! "looped-44-ok" (and (compiled-plan-unrolled? cp-looped) (fx> (compiled-plan-op-count cp-looped) 100)))
      ;; Deterministic FNV-64 digest & regime sensitivity
      (let* ((d-dec (plan-bytecode-digest-fnv64 (compiled-plan-ops cp-gqa) 4 'decode #t #t))
             (d-pre (plan-bytecode-digest-fnv64 (compiled-plan-ops cp-gqa) 4 'prefill #t #t))
             (d-mix (plan-bytecode-digest-fnv64 (compiled-plan-ops cp-gqa) 4 'mixed #t #f)))
        (cf-assert-eq! "digest-matches-compiled" d-dec (compiled-plan-digest cp-gqa))
        (cf-assert-true! "digest-regime-sensitive" (and (not (= d-dec d-pre)) (not (= d-pre d-mix))))))

    ;; 2. Hardened regime & S-expr validation fail closed
    (cf-assert-true! "reject-unknown-regime"
      (cf-rejects-error? (lambda () (compile-plan-bytecode 'gqa-dense 4 'cpu #t 'bogus-regime 1))))
    (cf-assert-true! "reject-bad-sexpr-head"
      (cf-rejects-error? (lambda () (compile-sexpr-model-plan '(not-a-plan) 'cpu #t))))
    (cf-assert-true! "reject-empty-sexpr"
      (cf-rejects-error? (lambda () (compile-sexpr-model-plan '() 'cpu #t))))
    (cf-assert-true! "reject-nonpos-nlayers-sexpr"
      (cf-rejects-error? (lambda () (expand-model-plan-sexpr '(model-plan (n-layers 0) (unroll? #t))))))
    ;; Malformed non-pair field skipped cleanly by safe sexpr-field
    (let ((cp-clean (compile-sexpr-model-plan '(model-plan stray-atom (arch custom) (n-layers 2) (unroll? #f)) 'cpu #t)))
      (cf-assert-eq! "sexpr-custom-ok" (compiled-plan-n-layers cp-clean) 2))

    ;; 3. Pass 3 static verifier: every error verdict exercised
    (let ((good-op (make-plan-op +plan-op-rmsnorm-att+ +scratch-x+ +scratch-none+ +scratch-xb+ +plan-flag-audit-0ulp-ok+ 0 0 0))
          (good-op-l1 (make-plan-op +plan-op-rmsnorm-att+ +scratch-x+ +scratch-none+ +scratch-xb+ +plan-flag-audit-0ulp-ok+ 1 0 0))
          (compact-op (make-plan-op +plan-op-rmsnorm-att+ +scratch-x+ +scratch-none+ +scratch-xb+ +plan-flag-audit-0ulp-ok+ +plan-layer-per-iter+ 0 0)))
      (cf-assert-eq! "v-empty-ops" (verify-plan-liveness-and-custody '() 4 #t) 'invalid-op-count)
      (cf-assert-eq! "v-bad-nlayers" (verify-plan-liveness-and-custody (list good-op) 0 #t) 'invalid-n-layers)
      (cf-assert-eq! "v-bad-opcode-neg"
        (verify-plan-liveness-and-custody (list (make-plan-op -1 +scratch-x+ +scratch-none+ +scratch-xb+ 1 0 0 0)) 4 #t)
        'unknown-opcode)
      (cf-assert-eq! "v-bad-opcode-hi"
        (verify-plan-liveness-and-custody (list (make-plan-op +plan-op-count+ +scratch-x+ +scratch-none+ +scratch-xb+ 1 0 0 0)) 4 #t)
        'unknown-opcode)
      (cf-assert-eq! "v-unknown-flags"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 +scratch-x+ +scratch-none+ +scratch-xb+ #x20 0 0 0)) 4 #t)
        'unknown-op-flags)
      (cf-assert-eq! "v-bad-dst-none"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 +scratch-x+ +scratch-none+ +scratch-none+ 1 0 0 0)) 4 #t)
        'invalid-scratch-slot)
      (cf-assert-eq! "v-bad-src-oob"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 99 +scratch-none+ +scratch-xb+ 1 0 0 0)) 4 #t)
        'invalid-scratch-slot)
      (cf-assert-eq! "v-audit-missing-bit"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 +scratch-x+ +scratch-none+ +scratch-xb+ 0 0 0 0)) 4 #t)
        'audit-0ulp-violation)
      ;; Hardened: forged audit-0ulp + ext-provider flag or ext-provider opcode rejected!
      (cf-assert-eq! "v-audit-forged-ext-flag"
        (verify-plan-liveness-and-custody
          (list (make-plan-op +plan-op-gqa-attn+ +scratch-q+ +scratch-kv-cache+ +scratch-xb+
                              (bitwise-ior +plan-flag-audit-0ulp-ok+ +plan-flag-use-ext-prov+) 0 0 0))
          4 #t)
        'audit-0ulp-violation)
      (cf-assert-eq! "v-audit-forged-ext-op-lin"
        (verify-plan-liveness-and-custody
          (list (make-plan-op +plan-op-ext-provider-linear+ +scratch-x+ +scratch-none+ +scratch-xb+
                              +plan-flag-audit-0ulp-ok+ 0 0 0))
          4 #t)
        'audit-0ulp-violation)
      (cf-assert-eq! "v-audit-forged-ext-op-attn"
        (verify-plan-liveness-and-custody
          (list (make-plan-op +plan-op-ext-provider-attn+ +scratch-q+ +scratch-kv-cache+ +scratch-xb+
                              +plan-flag-audit-0ulp-ok+ 0 0 0))
          4 #t)
        'audit-0ulp-violation)
      ;; Hardened: negative or >u32 params rejected!
      (cf-assert-eq! "v-neg-param0"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 +scratch-x+ +scratch-none+ +scratch-xb+ 1 0 -1 0)) 4 #t)
        'param-out-of-bounds)
      (cf-assert-eq! "v-overflow-param1"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 +scratch-x+ +scratch-none+ +scratch-xb+ 1 0 0 (+ #xFFFFFFFF 1))) 4 #t)
        'param-out-of-bounds)
      ;; Scratch-slot aliasing without allow-inplace
      (cf-assert-eq! "v-alias-src-a"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 +scratch-x+ +scratch-none+ +scratch-x+ +plan-flag-audit-0ulp-ok+ 0 0 0)) 4 #t)
        'scratch-slot-alias-violation)
      (cf-assert-eq! "v-alias-src-b"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 +scratch-x+ +scratch-xb+ +scratch-xb+ +plan-flag-audit-0ulp-ok+ 0 0 0)) 4 #t)
        'scratch-slot-alias-violation)
      ;; Layer index bounds, monotonicity & mixed compact/unrolled
      (cf-assert-eq! "v-layer-oob"
        (verify-plan-liveness-and-custody (list (make-plan-op 0 +scratch-x+ +scratch-none+ +scratch-xb+ 1 4 0 0)) 4 #t)
        'layer-idx-out-of-bounds)
      (cf-assert-eq! "v-layer-nonmono"
        (verify-plan-liveness-and-custody (list good-op-l1 good-op) 4 #t)
        'non-monotonic-layer-idx)
      (cf-assert-eq! "v-mixed-1"
        (verify-plan-liveness-and-custody (list good-op compact-op) 4 #t)
        'mixed-unrolled-and-compact)
      (cf-assert-eq! "v-mixed-2"
        (verify-plan-liveness-and-custody (list compact-op good-op) 4 #t)
        'mixed-unrolled-and-compact)

      ;; 4. emit-plan-bytecode rejects negative generation, negative saved-ops, and bad programs
      (cf-assert-true! "emit-rejects-neg-gen"
        (cf-rejects-error? (lambda () (emit-plan-bytecode (list good-op) 4 'decode -1 #t 0 'gqa 'cpu))))
      (cf-assert-true! "emit-rejects-neg-saved"
        (cf-rejects-error? (lambda () (emit-plan-bytecode (list good-op) 4 'decode 1 #t -1 'gqa 'cpu))))
      (cf-assert-true! "emit-rejects-unverified"
        (cf-rejects-error? (lambda () (emit-plan-bytecode '() 4 'decode 1 #t 0 'gqa 'cpu))))))

  properties:
  (list
    (cf-property 'compiled-audit-0ulp-plan-always-has-zero-ext-provider-ops
      (gen-fixnum-range 1 16)
      (lambda (_spec nl)
        (let ((cp (compile-plan-bytecode 'hybrid-ssm-moe nl 'cuda-sm90 #t 'decode 1)))
          (and (eq? (verify-plan-liveness-and-custody (compiled-plan-ops cp) nl #t) 'ok)
               (fx= (compiled-plan-ext-provider-ops cp) 0)
               (> (compiled-plan-digest cp) 0))))
      trials: 16 seed: 32101)
    (cf-property 'compiled-u32-words-always-4x-op-count
      (gen-fixnum-range 1 12)
      (lambda (_spec nl)
        (let ((cp (compile-plan-bytecode 'qwen4-moe nl 'apple-metal #t 'prefill 2)))
          (and (fx= (u32vector-length (compiled-plan-u32-words cp)) (fx* (compiled-plan-op-count cp) 4))
               (fx>= (compiled-plan-fused-saved-ops cp) 0))))
      trials: 16 seed: 32102))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((nl (fx+ 2 (fxmodulo (fx+ tid iter) 8)))
           (r0 (even? tid))
           (bk (if (even? iter) 'apple-metal 'cuda-sm90))
           (cp (compile-plan-bytecode 'hybrid-ssm-moe nl bk r0 'decode (fx+ 1 iter))))
      (cf-assert-eq! "smp-verdict-ok" (verify-plan-liveness-and-custody (compiled-plan-ops cp) nl r0) 'ok)
      (cf-assert-true! "smp-audit-ext" (or (not r0) (fx= (compiled-plan-ext-provider-ops cp) 0)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sav (cf-jint (cf-jref final-st "fusedSavedOps")))
          (ext (cf-jint (cf-jref final-st "extProviderOps")))
          (r0  (cf-jbool (cf-jref final-st "audit0Ulp")))
          (gen (cf-jint (cf-jref final-st "generation")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< sav 0) (fx< gen 0) (and r0 (fx> ext 0)))
        (let ((forged-ext (make-plan-op +plan-op-gqa-attn+ +scratch-q+ +scratch-kv-cache+ +scratch-xb+
                                        (bitwise-ior +plan-flag-audit-0ulp-ok+ +plan-flag-use-ext-prov+) 0 0 0)))
          (cf-assert-eq! "attack-blocks-forged-ext"
            (verify-plan-liveness-and-custody (list forged-ext) 4 #t)
            'audit-0ulp-violation)
          (cf-assert-true! "attack-blocks-neg-gen"
            (cf-rejects-error? (lambda () (emit-plan-bytecode (list (make-plan-op 0 +scratch-x+ +scratch-none+ +scratch-xb+ 1 0 0 0)) 4 'decode gen #t 0 'gqa 'cpu))))
          (error "REJECTED_PLAN_BYTECODE_ATTACK" sav ext r0 gen))))))

(def (main . args)
  (conformance-funflow-main! PlanBytecodeLivenessSpec. args))
