;;; Complex Multi-Aspect Bi-Temporal Incident & Big-Thinking Benchmark Suite
;;; ("Project Meridian": Global Payment Clearing, RPO=0 Ledger, Raft/HSM Quorum,
;;; PCI-DSS Compliance Freeze, Retroactive WAL Corruption & Disjoint EU-West Cone)

(live-suite "project-meridian-complex-causality"
  (title "Project Meridian: Complex Multi-Constraint Bi-Temporal Causality vs Big-Thinking")
  (description "Evaluates real OpenJEV-4B Q4_0 on a multi-region financial clearing incident comparing raw autoregressive Big-Thinking (Test0) against Kontinuum 3-tier causal collapse, retroactive bi-temporal retraction, causal mutation, disjoint-cone continuity, live config scheduling, and prefix-anchored L1->L2 causal escalation (Test1..Test7).")
  (target-model "openjev-4b")
  (protocol openai)
  (dynamic-config-file "dynamic-config.json")
  (cases
    "cases/test-0-big-thinking-baseline.ss"
    "cases/test-1-complex-baseline-l1.ss"
    "cases/test-3-retroactive-wal-retraction.ss"
    "cases/test-4-disjoint-eu-analytics-cone.ss"
    "cases/test-2-l0-orchestrator-poll.ss"
    "cases/test-5-cascading-hsm-lag-pareto.ss"
    "cases/test-6-dynamic-config-scheduling-swap.ss"
    "cases/test-7-l1-l2-causal-escalation-sse.ss"))
