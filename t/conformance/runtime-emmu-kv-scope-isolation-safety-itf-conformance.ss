;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/features/kv-scope/scope.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (RuntimeEmmuKvScopeIsolationSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-kv-scope-isolation-safety"
  source-path:          "runtime/emmu-kv/features/kv-scope/scope.ss"
  boundary-probe-id:    "runtime-emmu-kv-scope-isolation-safety:bounds"
  concurrency-probe-id: "runtime-emmu-kv-scope-isolation-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Component delimiter & control-byte fencing
    (cf-assert-true!  "comp-valid-ok"      (kv-scope-component-valid? "tenant-a"))
    (cf-assert-true!  "comp-valid-min32"   (kv-scope-component-valid? "a b"))
    (cf-assert-false! "comp-reject-empty"  (kv-scope-component-valid? ""))
    (cf-assert-false! "comp-reject-pipe"   (kv-scope-component-valid? "a|b"))
    (cf-assert-false! "comp-reject-ctrl"   (kv-scope-component-valid? "a\nb"))
    (cf-assert-false! "comp-reject-del"    (kv-scope-component-valid? (string #\a (integer->char 127))))
    (cf-assert-false! "comp-reject-non-str" (kv-scope-component-valid? 42))

    ;; 2. Fail-closed constructor & coherence checks
    (let* ((sc1 (make-checked-kv-scope "prod" "alice" "sha256:r1" "1:0:1:16" #t))
           (sc2 (make-checked-kv-scope "prod" "alice" "sha256:r1" "1:0:1:16" #t))
           (s-dom (make-checked-kv-scope "stage" "alice" "sha256:r1" "1:0:1:16" #t))
           (s-pri (make-checked-kv-scope "prod" "bob" "sha256:r1" "1:0:1:16" #t))
           (s-rst (make-checked-kv-scope "prod" "alice" "sha256:r2" "1:0:1:16" #t))
           (s-prd (kv-scope-with-producer sc1 "2:0:1:16"))
           (s-same (kv-scope-with-producer sc1 "1:0:1:16"))
           (s-def (default-kv-scope "1:0:1:16"))
           (forged-key (make-kv-scope "prod" "alice" "sha256:r1" "1:0:1:16" "bad|key" #t))
           (forged-dom (make-kv-scope "a|b" "alice" "sha256:r1" "1:0:1:16" "a|b|alice|sha256:r1|1:0:1:16" #t)))
      (cf-assert-true!  "sc1-coherent"       (kv-scope-coherent? sc1))
      (cf-assert-true!  "sc1-explicit"       (kv-scope-explicit? sc1))
      (cf-assert-false! "def-not-explicit"   (kv-scope-explicit? s-def))
      (cf-assert-true!  "with-prod-eq"       (eq? sc1 s-same))
      (cf-assert-eq! "with-prod-new"      (kv-scope-producer-key s-prd) "2:0:1:16")
      (cf-assert-false! "forged-key-incoh"   (kv-scope-coherent? forged-key))
      (cf-assert-false! "forged-dom-incoh"   (kv-scope-coherent? forged-dom))
      (cf-assert-false! "non-struct-incoh"   (kv-scope-coherent? 'not-a-scope))

      (cf-assert-rejects! "bad-dom-ctor"  (lambda () (make-checked-kv-scope "a|b" "u" "r" "p")))
      (cf-assert-rejects! "bad-pri-ctor"  (lambda () (make-checked-kv-scope "d" "" "r" "p")))
      (cf-assert-rejects! "bad-rst-ctor"  (lambda () (make-checked-kv-scope "d" "u" "r\r" "p")))
      (cf-assert-rejects! "bad-prd-ctor"  (lambda () (make-checked-kv-scope "d" "u" "r" "p|x")))
      (cf-assert-rejects! "bad-def-prod"  (lambda () (default-kv-scope "bad|prod")))
      (cf-assert-rejects! "bad-with-prod" (lambda () (kv-scope-with-producer sc1 "bad|prod")))

      ;; 3. parse-kv-scope top-level, nested context_graph, default fallback, and fail-closed injection
      (let* ((p-top (parse-kv-scope (hash ("kv_scope" (hash ("domain" "d1") ("principal" "u1") ("restriction_digest" "r1")))) "1:0:1:16"))
             (p-cg  (parse-kv-scope (hash ("context_graph" (hash ("kv_scope" (hash ("domain" "d2") ("principal" "")))))) "1:0:1:16"))
             (p-def (parse-kv-scope (hash ("prompt" "hi")) "1:0:1:16")))
        (cf-assert-eq! "parse-top-dom" (kv-scope-domain p-top) "d1")
        (cf-assert-eq! "parse-cg-dom"  (kv-scope-domain p-cg) "d2")
        (cf-assert-eq! "parse-cg-defp" (kv-scope-principal p-cg) default-kv-principal)
        (cf-assert-false! "parse-def-exp" (kv-scope-explicit? p-def)))
      (cf-assert-rejects! "parse-pipe-reject"
        (lambda () (parse-kv-scope (hash ("kv_scope" (hash ("domain" "evil|dom")))) "1:0:1:16")))

      ;; 4. Admission fast-path, cross-tuple blocks, forged rejection, and exact metrics
      (reset-kv-scope-metrics!)
      (let-values (((ok r) (kv-scope-admit-prefix sc1 sc1 "p1" "p1")))
        (cf-assert-true!  "admit-eq-fast-ok" ok)
        (cf-assert-eq! "admit-eq-fast-r"  r "isolated-prefix-reusable"))
      (let-values (((ok r) (kv-scope-admit-prefix sc1 sc2 "p1" "p1")))
        (cf-assert-true!  "admit-same-ok" ok)
        (cf-assert-eq! "admit-same-r"  r "isolated-prefix-reusable"))
      (let-values (((ok r) (kv-scope-admit-prefix sc1 s-dom "p1" "p1")))
        (cf-assert-false! "block-dom-ok" ok)
        (cf-assert-eq! "block-dom-r"  r "cross-domain-kv-blocked"))
      (let-values (((ok r) (kv-scope-admit-prefix sc1 s-pri "p1" "p1")))
        (cf-assert-false! "block-pri-ok" ok)
        (cf-assert-eq! "block-pri-r"  r "cross-principal-kv-blocked"))
      (let-values (((ok r) (kv-scope-admit-prefix sc1 s-rst "p1" "p1")))
        (cf-assert-false! "block-rst-ok" ok)
        (cf-assert-eq! "block-rst-r"  r "restriction-mismatch-kv-blocked"))
      (let-values (((ok r) (kv-scope-admit-prefix sc1 s-prd "p1" "p1")))
        (cf-assert-false! "block-prd-ok" ok)
        (cf-assert-eq! "block-prd-r"  r "prefix-mismatch"))
      (let-values (((ok r) (kv-scope-admit-prefix forged-key sc1 "p1" "p1")))
        (cf-assert-false! "block-forged-ok" ok)
        (cf-assert-eq! "block-forged-r"  r "invalid-kv-scope"))
      (let-values (((ok r) (kv-scope-admit-prefix sc1 sc1 "bad|pfx" "bad|pfx")))
        (cf-assert-false! "block-badpfx-ok" ok)
        (cf-assert-eq! "block-badpfx-r"  r "invalid-kv-scope"))
      (let ((m (kv-scope-metrics)))
        (cf-assert-eq! "m-adm" (hash-get m "kv_prefix_admitted") 2)
        (cf-assert-eq! "m-dom" (hash-get m "kv_prefix_blocked_domain") 1)
        (cf-assert-eq! "m-pri" (hash-get m "kv_prefix_blocked_principal") 1)
        (cf-assert-eq! "m-rst" (hash-get m "kv_prefix_blocked_restriction") 1)
        (cf-assert-eq! "m-pfx" (hash-get m "kv_prefix_blocked_prefix") 3))

      ;; 5. kv-scope->hash and KvScopeIface adapter
      (let* ((h1 (kv-scope->hash sc1 "isolated-prefix-reusable"))
             (h2 (kv-scope->hash sc1 ""))
             (iface (make-kv-scope-iface)))
        (cf-assert-eq! "hash-dom" (hash-get h1 "domain") "prod")
        (cf-assert-true!  "hash-dec" (hash-get (hash-get h1 "kv_prefix_decision") "reuse_admitted"))
        (cf-assert-false! "hash-no-dec" (hash-key? h2 "kv_prefix_decision"))
        (cf-assert-true!  "iface-ok" (kv-scope-coherent? (KvScopeIface-default-scope iface "1:0:1:16"))))))

  state-check!:
  (lambda (st _idx)
    (let* ((d  (cf-jint  (cf-jref st "domainId")))
           (p  (cf-jint  (cf-jref st "principalId")))
           (r  (cf-jint  (cf-jref st "restrictionId")))
           (pk (cf-jint  (cf-jref st "producerId")))
           (cl (cf-jbool (cf-jref st "delimClean")))
           (ad (cf-jbool (cf-jref st "admitted")))
           (uo (cf-jbool (cf-jref st "unsafeObserved")))
           (base (make-checked-kv-scope "d1" "p1" "r1" "pk1" #t))
           (req  (make-checked-kv-scope
                   (string-append "d" (number->string d))
                   (string-append "p" (number->string p))
                   (string-append "r" (number->string r))
                   (string-append "pk" (number->string pk))
                   #t)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-clean"     cl)
      (cf-assert-true!  "st-coherent"  (kv-scope-coherent? req))
      (let-values (((ok? _rsn) (kv-scope-admit-prefix base req "p" "p" #f)))
        (cf-assert-eq! "st-admit-match" ok? ad))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((sc-a (make-checked-kv-scope "prod" "alice" "r1" "1:0:1:16" #t))
           (sc-b (if (fx= (fxmodulo (fx+ wid it) 2) 0)
                   sc-a
                   (make-checked-kv-scope "other" "alice" "r1" "1:0:1:16" #t))))
      (cf-assert-true! "w-coh" (kv-scope-coherent? sc-b))
      (let-values (((ok? _r) (kv-scope-admit-prefix sc-a sc-b "" "" #f)))
        (cf-assert-eq! "w-adm" ok? (eq? sc-a sc-b)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((d  (cf-jint  (cf-jref final-st "domainId")))
          (cl (cf-jbool (cf-jref final-st "delimClean")))
          (ad (cf-jbool (cf-jref final-st "admitted"))))
      (cf-assert-false! "attack-delim-rejected"
        (and cl (kv-scope-component-valid? "tenant|spoof")))
      (let* ((base (make-checked-kv-scope "d1" "p1" "r1" "pk1" #t))
             (req  (make-checked-kv-scope (string-append "d" (number->string d)) "p1" "r1" "pk1" #t)))
        (let-values (((ok? _r) (kv-scope-admit-prefix base req "p" "p" #f)))
          (cf-assert-false! "attack-cross-domain-never-admitted" (and ad ok?)))))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuKvScopeIsolationSafetySpec. args))
