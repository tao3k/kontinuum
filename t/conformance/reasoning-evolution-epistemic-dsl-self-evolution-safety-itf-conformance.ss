;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/epistemic-dsl-self-evolution.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution)

(include "conformance-funflow-runner.ss")

(def %rule-tenant-a-sexpr
  "(proto-rule (id \"se-rule-a\") (author \"proposer-1\") (authority 2) (tenant \"tenant-a\") (when (match-proto memory-node ((id ?id) (tag \"reactor\")))) (then (emit derived/open-defeater ?id 5 \"reactor-check\")) (witness stratified-defeater-derivation))")

(def %make-test-index
  (lambda ()
    (let* ((n1 (make-epistemic-org-node
                 "node-a1" #f "sub-a" 1 1 "Reactor A" '("tenant_a" "reactor") '() '() '() '() #t
                 +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 2 "tenant-a" 100 50 25 '()))
           (n2 (make-epistemic-org-node
                 "node-b1" #f "sub-b" 1 1 "Reactor B" '("TENANT_B" "reactor") '() '() '() '() #t
                 +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 2 "tenant-b" 100 50 25 '()))
           (nodes (list n1 n2))
           (ht (make-hash-table)))
      (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) nodes)
      (epistemic-build-org-graph-index (make-epistemic-org-graph nodes '() ht)))))

(.def (ReasoningEvolutionEpistemicDslSelfEvolutionSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-epistemic-dsl-self-evolution-safety"
  source-path:          "reasoning/evolution/epistemic-dsl-self-evolution.ss"
  boundary-probe-id:    "reasoning-evolution-epistemic-dsl-self-evolution-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-epistemic-dsl-self-evolution-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & tenant rule fence checks
    (cf-assert-true!  "sealed"    (epistemic-dsl-self-evolution-sealed?))
    (cf-assert-true!  "eng-obj"   (object? EpistemicHomoiconicRuleEngine.))
    (cf-assert-true!  "ctrt-obj"  (object? EpistemicDslSelfEvolutionContract.))
    (cf-assert-true!  "ten-glob1" (epistemic-tenant-rule-allows? #f "tenant-a"))
    (cf-assert-true!  "ten-glob2" (epistemic-tenant-rule-allows? "" "tenant-a"))
    (cf-assert-true!  "ten-ci"    (epistemic-tenant-rule-allows? "TENANT-A" "tenant-a"))
    (cf-assert-false! "ten-diff"  (epistemic-tenant-rule-allows? "tenant-a" "tenant-b"))
    (cf-assert-false! "ten-none"  (epistemic-tenant-rule-allows? "tenant-a" #f))

    ;; 2. Create engine & reject non-proto-rule / forbidden-eval sexpr
    (let ((eng (create-epistemic-homoiconic-rule-engine))
          (idx (%make-test-index))
          (ctx-a (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
          (ctx-all (make-epistemic-mvcc-query-ctx 10 10 0 #f 4)))
      (let-values (((ok1 rsn1 _c1 _v1 _m1) (epistemic-rule-engine-admit-sexpr! eng "(proto-rule (eval 1))")))
        (cf-assert-false! "rej-eval" ok1)
        (cf-assert-eq!    "rej-eval-r" rsn1 'forbidden-eval-or-reader-syntax))
      (let-values (((ok2 rsn2 _c2 _v2 _m2) (epistemic-rule-engine-admit-sexpr! eng "(org-workflow (id \"w1\"))")))
        (cf-assert-false! "rej-wf" ok2)
        (cf-assert-eq!    "rej-wf-r" rsn2 'not-a-proto-rule-dsl))

      ;; 3. Admit valid rule into QUARANTINE -> shadow hits only, ZERO active defeats
      (let-values (((ok3 rsn3 _c3 _v3 meta3) (epistemic-rule-engine-admit-sexpr! eng %rule-tenant-a-sexpr)))
        (cf-assert-true! "adm-ok"   ok3)
        (cf-assert-eq!   "adm-rsn"  rsn3 'admitted-to-quarantine)
        (cf-assert-true! "adm-meta" (homoiconic-rule-meta? meta3))
        (cf-assert-eq!   "adm-auth" (homoiconic-rule-meta-rule-authority meta3) 2)
        (cf-assert-eq!   "all-m1"   (length (epistemic-rule-engine-all-metas eng)) 1)
        (cf-assert-true! "get-m"    (homoiconic-rule-meta? (epistemic-rule-engine-meta eng "se-rule-a"))))

      (let ((rec-q (epistemic-rule-engine-evaluate! eng idx ctx-a)))
        (cf-assert-true! "recq-t"   (homoiconic-rule-eval-receipt? rec-q))
        (cf-assert-eq!   "recq-act" (homoiconic-rule-eval-receipt-active-rule-hits rec-q) 0)
        (cf-assert-true! "recq-def" (null? (homoiconic-rule-eval-receipt-active-external-defeats rec-q)))
        (cf-assert-eq!   "recq-shd" (homoiconic-rule-eval-receipt-shadow-rule-hits rec-q) 1)
        (cf-assert-eq!   "recq-qct" (homoiconic-rule-eval-receipt-quarantined-count rec-q) 1))

      ;; 4. Endorsement fail-closed: rank < 3, empty endorser, same-proposer rejected; independent rank 3 graduates
      (cf-assert-false! "end-r2"   (epistemic-rule-engine-endorse! eng "se-rule-a" "auditor-1" rank: 2))
      (cf-assert-false! "end-emp"  (epistemic-rule-engine-endorse! eng "se-rule-a" "   " rank: 3))
      (cf-assert-false! "end-self" (epistemic-rule-engine-endorse! eng "se-rule-a" "proposer-1" rank: 3))
      (cf-assert-true!  "end-ok"   (epistemic-rule-engine-endorse! eng "se-rule-a" "  auditor-1  " rank: 3))
      (let ((m (epistemic-rule-engine-meta eng "se-rule-a")))
        (cf-assert-true! "end-name" (string=? (homoiconic-rule-meta-endorser m) "auditor-1"))
        (cf-assert-eq!   "end-rank" (homoiconic-rule-meta-endorser-rank m) 3))

      ;; 5. Active evaluation across global view: fires on tenant-a node, blocks tenant-b node (cross-tenant fence!)
      (let ((rec-a (epistemic-rule-engine-evaluate! eng idx ctx-all)))
        (cf-assert-eq!   "reca-act" (homoiconic-rule-eval-receipt-active-rule-hits rec-a) 1)
        (cf-assert-eq!   "reca-shd" (homoiconic-rule-eval-receipt-shadow-rule-hits rec-a) 0)
        (cf-assert-eq!   "reca-xtb" (homoiconic-rule-eval-receipt-cross-tenant-blocked-count rec-a) 1)
        (cf-assert-eq!   "reca-len" (length (homoiconic-rule-eval-receipt-active-external-defeats rec-a)) 1))

      ;; 6. Telemetry, refutation, and GC
      (let ((tel (epistemic-rule-engine-telemetry eng)))
        (cf-assert-true! "tel-ht" (hash-table? tel))
        (cf-assert-eq!   "tel-ap" (hash-ref tel "active_persistent" 0) 1))
      (cf-assert-true! "ref-ok" (epistemic-rule-engine-refute! eng "se-rule-a"))
      (cf-assert-true! "gc-fx"  (fixnum? (epistemic-rule-engine-gc! eng)))
      (let ((rec-post (epistemic-rule-engine-evaluate! eng idx ctx-all)))
        (cf-assert-eq! "post-act" (homoiconic-rule-eval-receipt-active-rule-hits rec-post) 0))))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (let* ((idx (%make-test-index))
           (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4)))
      (cf-assert-true!  "p8-seal" (epistemic-dsl-self-evolution-sealed?))
      (cf-assert-false! "p8-ten"  (epistemic-tenant-rule-allows? "tenant-a" "tenant-b"))
      (let-values (((_slab vis) (epistemic-project-index->proto-slab idx ctx)))
        (cf-assert-true! "p8-vis" (hash-key? vis "node-a1")))))

  check-state!:
  (lambda (st tag)
    (let ((qcnt   (cf-st-get st "quarantinedRules" -1))
          (acnt   (cf-st-get st "activeRules" -1))
          (mrank  (cf-st-get st "minEndorserRank" 0))
          (shdmut (cf-st-get st "shadowMutationBypass" #t))
          (xtleak (cf-st-get st "crossTenantLeakBypass" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":rank")   (and (fixnum? mrank) (fx>= mrank 3)))
      (cf-assert-true!  (string-append tag ":cnts")   (and (fixnum? qcnt) (fixnum? acnt) (fx>= qcnt 0) (fx>= acnt 0)))
      (cf-assert-false! (string-append tag ":shdmut") shdmut)
      (cf-assert-false! (string-append tag ":xtleak") xtleak)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionEpistemicDslSelfEvolutionSafetySpec. args))
