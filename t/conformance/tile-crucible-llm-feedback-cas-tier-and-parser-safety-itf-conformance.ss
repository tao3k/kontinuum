;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/llm-feedback.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/llm-feedback)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def +tier-order+
  (vector 'gate-blocked 'empty-gate 'l1-std-cache 'l2-disk-cas 'cold-executed 'mixed-cas))

(def (make-fg ok? tot l1 l2 exec)
  (.o admitted?: ok?
      policy: 'strict-formal
      dag-digest: "fnv64:deadbeef"
      total-formal-nodes: tot
      l1-hits: l1
      l2-hits: l2
      skipped-count: 0
      executed-count: exec
      premise-bridge-ok?: ok?))

(def (make-trial pso bneck us dram comp res)
  (.o pso-name: pso
      dominant-bottleneck: bneck
      measured-us: us
      dram-roof-pct: dram
      compute-roof-pct: comp
      residual-ratio: res))

(def +valid-feedback-json+
  (json->string
    (hash ("schema" +tile-crucible-llm-feedback-schema-id+)
          ("crucible_id" "fused-rmsnorm-gemm")
          ("admitted" #t)
          ("next_action" "crystallize-pareto-front")
          ("formal_gate" (hash ("admitted" #t) ("cas_tier" "l1-std-cache")))
          ("boundary_ledger" (hash ("entropy_expansion_ratio" 1.0)))
          ("epistemic_ledger" (hash ("vcv_bits_per_ms" 12.5))))))

(.def (TileCrucibleLlmFeedbackSpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-crucible-llm-feedback-cas-tier-and-parser-safety"
  source-path:          "kernel/tile-crucible/llm-feedback.ss"
  boundary-probe-id:    "tile-crucible-llm-feedback-cas-tier-and-parser-safety:bounds"
  concurrency-probe-id: "tile-crucible-llm-feedback-cas-tier-and-parser-safety:p8-storm"
  attack-probe-id:      "tile-crucible-llm-feedback-cas-tier-and-parser-safety:attack:overcount-or-forged-json"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((ok?  (cf-jbool (cf-jref st "gateAdmitted")))
           (tot  (cf-jint (cf-jref st "totalNodes")))
           (l1   (cf-jint (cf-jref st "l1Hits")))
           (l2   (cf-jint (cf-jref st "l2Hits")))
           (ex   (cf-jint (cf-jref st "executedCount")))
           (tidx (cf-jint (cf-jref st "casTierIdx")))
           (fg   (make-fg ok? tot l1 l2 ex))
           (got  (classify-formal-cas-tier fg)))
      (cf-assert-true! "replay-accounting-valid" (formal-gate-accounting-valid? tot l1 l2 ex))
      (cf-assert-true! "replay-tier-valid" (formal-cas-tier-valid? got))
      (cf-assert-eq! "replay-tier-match" got (vector-ref +tier-order+ tidx))))

  boundary-check!:
  (lambda ()
    ;; 1. Closed enums & accounting invariants
    (for-each (lambda (s) (cf-assert-true! "tier-sym-valid" (formal-cas-tier-valid? s)))
              '(l1-std-cache l2-disk-cas cold-executed mixed-cas empty-gate gate-blocked))
    (cf-assert-false! "tier-sym-bad" (formal-cas-tier-valid? 'bogus-tier))
    (for-each (lambda (s) (cf-assert-true! "action-sym-valid" (crucible-next-action-valid? s)))
              '(crystallize-pareto-front mutate-schedule-axes mutate-wave-boundary-cut
                repair-formal-or-premises repair-operator-invariants))
    (cf-assert-false! "action-sym-bad" (crucible-next-action-valid? 'bogus-action))

    ;; 2. CAS tier exact classification & forged overcount / negative rejections
    (cf-assert-eq! "tier-blocked" (classify-formal-cas-tier (make-fg #f 4 4 0 0)) 'gate-blocked)
    (cf-assert-eq! "tier-empty" (classify-formal-cas-tier (make-fg #t 0 0 0 0)) 'empty-gate)
    (cf-assert-eq! "tier-l1" (classify-formal-cas-tier (make-fg #t 4 4 0 0)) 'l1-std-cache)
    (cf-assert-eq! "tier-l2" (classify-formal-cas-tier (make-fg #t 4 0 4 0)) 'l2-disk-cas)
    (cf-assert-eq! "tier-cold" (classify-formal-cas-tier (make-fg #t 4 0 0 4)) 'cold-executed)
    (cf-assert-eq! "tier-mixed" (classify-formal-cas-tier (make-fg #t 4 2 1 1)) 'mixed-cas)
    (cf-assert-false! "acct-neg-tot" (formal-gate-accounting-valid? -1 0 0 0))
    (cf-assert-false! "acct-neg-l1" (formal-gate-accounting-valid? 4 -1 0 0))
    (cf-assert-false! "acct-neg-l2" (formal-gate-accounting-valid? 4 0 -1 0))
    (cf-assert-false! "acct-neg-exec" (formal-gate-accounting-valid? 4 0 0 -1))
    (cf-assert-false! "acct-overflow" (formal-gate-accounting-valid? 4 2 2 1))
    (cf-assert-rejects! "classify-rejects-overflow"
      (lambda () (classify-formal-cas-tier (make-fg #t 2 2 1 0))))
    (cf-assert-rejects! "classify-rejects-nonbool"
      (lambda () (classify-formal-cas-tier (make-fg 'yes 2 2 0 0))))

    ;; 3. Mutation hints canonical bottleneck ordering, worst-PSO selection, and non-finite rejection
    (let* ((trials (list (make-trial "pso-mem" 'memory-transfer-bound 4.5 80.0 30.0 1.05)
                         (make-trial "pso-bank-fast" 'bank-conflict-layout 12.0 40.0 20.0 1.30)
                         (make-trial "pso-bank-slow" 'bank-conflict-layout 25.0 35.0 18.0 1.40)
                         (make-trial "pso-sram" 'sram-warp-occupancy-starved 9.0 45.0 25.0 1.20)
                         (make-trial "pso-burst" 'sub-128b-dram-burst-scatter 8.0 50.0 22.0 1.15)
                         (make-trial "pso-cu" 'grid-cu-starvation 7.0 55.0 28.0 1.10)
                         (make-trial "pso-mma" 'compute-mma-bound 6.0 60.0 75.0 1.08)))
           (hints (derive-crucible-mutation-hints trials)))
      (cf-assert-eq! "hints-count" (length hints) 6)
      (cf-assert-eq! "hints-first-bottleneck" (.@ (car hints) bottleneck) 'bank-conflict-layout)
      (cf-assert-eq! "hints-first-count" (.@ (car hints) occurrence-count) 2)
      (cf-assert-true! "hints-first-worst-pso" (string=? (.@ (car hints) worst-pso) "pso-bank-slow"))
      (for-each (lambda (h) (cf-assert-true! "hint-contract" (element? CrucibleMutationHintContract h))) hints))
    (cf-assert-rejects! "hints-rejects-nan-us"
      (lambda () (derive-crucible-mutation-hints (list (make-trial "p" 'compute-mma-bound +nan.0 50.0 50.0 1.0)))))
    (cf-assert-rejects! "hints-rejects-neg-us"
      (lambda () (derive-crucible-mutation-hints (list (make-trial "p" 'compute-mma-bound -1.0 50.0 50.0 1.0)))))

    ;; 4. Parser schema validation & atomic fault counter accounting
    (reset-llm-feedback-fault-count!)
    (cf-assert-eq! "fault-reset-zero" (llm-feedback-fault-count) 0)
    (let ((ok-al (parse-crucible-llm-feedback-json +valid-feedback-json+)))
      (cf-assert-true! "valid-json-parsed" (pair? ok-al))
      (cf-assert-eq! "valid-json-zero-faults" (llm-feedback-fault-count) 0))
    (cf-assert-false! "parse-bad-syntax" (parse-crucible-llm-feedback-json "{bad-json"))
    (cf-assert-false! "parse-wrong-schema"
      (parse-crucible-llm-feedback-json "{\"schema\":\"other\",\"crucible_id\":\"x\",\"admitted\":true,\"next_action\":\"mutate-schedule-axes\",\"formal_gate\":{\"a\":1},\"boundary_ledger\":{\"a\":1},\"epistemic_ledger\":{\"a\":1}}"))
    (cf-assert-false! "parse-bad-action"
      (parse-crucible-llm-feedback-json "{\"schema\":\"crucible/llm-feedback\",\"crucible_id\":\"x\",\"admitted\":true,\"next_action\":\"evil-action\",\"formal_gate\":{\"a\":1},\"boundary_ledger\":{\"a\":1},\"epistemic_ledger\":{\"a\":1}}"))
    (cf-assert-false! "parse-scalar-ledger"
      (parse-crucible-llm-feedback-json "{\"schema\":\"crucible/llm-feedback\",\"crucible_id\":\"x\",\"admitted\":true,\"next_action\":\"mutate-schedule-axes\",\"formal_gate\":{\"a\":1},\"boundary_ledger\":42,\"epistemic_ledger\":{\"a\":1}}"))
    (cf-assert-eq! "four-faults-recorded" (llm-feedback-fault-count) 4))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((tot (fx+ 1 (fxmodulo (fx+ tid iter) 4)))
           (fg  (make-fg #t tot tot 0 0)))
      (cf-assert-eq! "worker-l1-tier" (classify-formal-cas-tier fg) 'l1-std-cache)
      (cf-assert-true! "worker-parse-ok" (pair? (parse-crucible-llm-feedback-json +valid-feedback-json+)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((tot (cf-jint (cf-jref final-st "totalNodes")))
          (l1  (cf-jint (cf-jref final-st "l1Hits")))
          (l2  (cf-jint (cf-jref final-st "l2Hits")))
          (ex  (cf-jint (cf-jref final-st "executedCount"))))
      (cf-assert-false! "attack-overcounted-invalid" (formal-gate-accounting-valid? tot l1 l2 ex))
      (cf-assert-rejects! "attack-classify-rejects"
        (lambda () (classify-formal-cas-tier (make-fg #t tot l1 l2 ex))))
      (cf-assert-false! "attack-forged-json-rejected"
        (parse-crucible-llm-feedback-json "{\"schema\":\"crucible/llm-feedback\",\"boundary_ledger\":1,\"epistemic_ledger\":2}")))))

(def (main . args)
  (conformance-funflow-main! TileCrucibleLlmFeedbackSpec. args))
