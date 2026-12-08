;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu-Managed LLM & Hardware Benchmark Registry and Runner for
;;; 3-Tier Epistemic Decision-Collapse (`benchmarks/decision-collapse/objects.ss`).
;;;
;;; Uses native `:clan/poo/object` `.mix` prototype composition checked against
;;; sealed `:clan/poo/type` `Record` + `Function.` contracts in `types.ss`.

(import (only-in :clan/poo/object .def .o .@ .ref .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        "types.ss")

(export
  DecisionCollapseScenarioBase.
  OpenJevThreeTierCollapseScenario.
  OpenJevPrefixMultiKindScenario.
  DecisionCollapseBenchmarkSuite.
  derive-benchmark-scenario
  list-registered-benchmark-scenarios
  filter-benchmark-scenarios
  run-synthetic-three-tier-collapse-benchmark)

(.def DecisionCollapseScenarioBase.
  scenario-id: 'unspecified-benchmark
  category: 'llm-task
  requires-model-weights?: #t
  excluded-from-prod-build?: #t
  entrypoint: ""
  description: "")

;; Pure `.mix` prototype overlay enforcing sealed `DecisionCollapseScenarioContract`.
(def (derive-benchmark-scenario base overlay)
  (let ((derived (.mix overlay base)))
    (unless (element? DecisionCollapseScenarioContract derived)
      (error "derived benchmark scenario violates DecisionCollapseScenarioContract" derived))
    derived))

(def OpenJevThreeTierCollapseScenario.
  (derive-benchmark-scenario
    DecisionCollapseScenarioBase.
    (.o scenario-id: 'openjev-three-tier-epistemic-collapse
        category: 'http-e2e
        entrypoint: "t/integration/server/live-decision-head-http-e2e-test.ss"
        description: "Live sealed-5-route HTTP/SSE + Apple Silicon Metal 3-tier decision collapse (L0 slab -> L1 DecisionHead + M29 prefix anchor -> L2 synthesis) with surgical bi-temporal fact retraction.")))

(def OpenJevPrefixMultiKindScenario.
  (derive-benchmark-scenario
    DecisionCollapseScenarioBase.
    (.o scenario-id: 'openjev-zerocopy-prefix-multikind-metal
        category: 'metal-hardware
        entrypoint: "benchmarks/openjev-ceiling30-zerocopy-prefix-multikind-bench.ss"
        description: "Real Apple Silicon Metal 5-turn incident triage with M29 monotonic ping-pong prefix promotion, M30 async GDN blits, and 3-kind DecisionHead CPU==Metal parity.")))

(def %registered-scenarios
  (list OpenJevThreeTierCollapseScenario.
        OpenJevPrefixMultiKindScenario.))

(def (list-registered-benchmark-scenarios)
  %registered-scenarios)

;; Filter registered LLM/hardware scenarios by category symbol and/or weights flag.
(def (filter-benchmark-scenarios (category-opt #f) (requires-weights-opt 'any))
  (filter
    (lambda (sc)
      (and (element? DecisionCollapseScenarioContract sc)
           (or (not category-opt)
               (eq? (.ref sc 'category) category-opt))
           (or (eq? requires-weights-opt 'any)
               (eq? (.ref sc 'requires-model-weights?) requires-weights-opt))))
    %registered-scenarios))

;; Deterministic weight-free qualification benchmark exercising the full 3-tier
;; collapse lifecycle (cold L1 -> auto-seal -> N hot L0 hits -> surgical fact
;; retraction -> disjoint-cone preservation -> policy-epoch bump).
(def (run-synthetic-three-tier-collapse-benchmark (repeat-hits : :fixnum := 1000))
  (let* ((dc   (epistemic-decision-collapse-create 256 0.75))
         (m-a  (decision-collapse-fact-labels->cone-mask '("node_a_quarantined")))
         (m-b  (decision-collapse-fact-labels->cone-mask '("cluster_b_storage")))
         (k-a  (decision-collapse-canonical-key
                 "Node A quarantined." "Traffic on Node B." "Which node handles primary?"
                 '("Node A" "Node B") "openjev-4b" "option-set-interactor-bilinear" 1))
         (k-b  (decision-collapse-canonical-key
                 "Cluster B storage healthy." "IOPS nominal." "Keep storage online?"
                 '("Keep online" "Drain") "openjev-4b" "option-set-interactor-bilinear" 1))
         (_e1  (epistemic-decision-collapse-record-eval! dc))
         (s-a  (epistemic-decision-collapse-seal!
                 dc k-a m-a 1 1 1 0.92 "Node B" #f #f))
         (_e2  (epistemic-decision-collapse-record-eval! dc))
         (s-b  (epistemic-decision-collapse-seal!
                 dc k-b m-b 1 1 0 0.96 "Keep online" #f #f)))
    ;; Repeat hot L0 hits on both decisions (0 GPU)
    (let lp ((i 0))
      (when (fx< i repeat-hits)
        (let-values (((ha _s1 _w1 _p1 _t1 _l1 _c1 _we1 _pe1) (epistemic-decision-collapse-lookup! dc k-a 0.5 #f))
                     ((hb _s2 _w2 _p2 _t2 _l2 _c2 _we2 _pe2) (epistemic-decision-collapse-lookup! dc k-b 0.5 #f)))
          (unless (and ha hb)
            (error "expected hot L0 hit before retraction" i)))
        (lp (fx+ i 1))))
    ;; Surgical retraction of node_a_quarantined MUST block k-a while keeping k-b hot!
    (epistemic-decision-collapse-retract-facts! dc m-a)
    (let-values (((ha-post st-a _wa _pa _ta _la _ca _wea _pea) (epistemic-decision-collapse-lookup! dc k-a 0.5 #f))
                 ((hb-post st-b _wb _pb _tb _lb _cb _web _peb) (epistemic-decision-collapse-lookup! dc k-b 0.5 #f)))
      (let* ((tel (epistemic-decision-collapse-telemetry dc))
             (stale (cdr (assq 'stale-serves tel)))
             (ok? (and s-a s-b (not ha-post) (eq? st-a 'cone-dirty)
                       hb-post (eq? st-b 'fast-hit) (fx= stale 0)
                       (epistemic-decision-collapse-safe? dc))))
        (.o scenario-id: 'openjev-three-tier-epistemic-collapse
            passed?: ok?
            stale-serves: stale
            fast-hits: (cdr (assq 'fast-hits tel))
            auto-seals: (cdr (assq 'auto-seals tel))
            cone-blocks: (cdr (assq 'cone-blocks tel))
            telemetry: tel)))))

(.def DecisionCollapseBenchmarkSuite.
  suite-name: 'decision-collapse-benchmarks
  excluded-from-prod-build?: #t
  scenarios: %registered-scenarios
  list-scenarios: list-registered-benchmark-scenarios
  filter-scenarios: filter-benchmark-scenarios
  derive-scenario: derive-benchmark-scenario
  run-qualification-bench: run-synthetic-three-tier-collapse-benchmark)
