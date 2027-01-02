;;; Declarative Live-Server Testing Suite Manifest (Ceiling XXXVI)
;;; Edit this file, `dynamic-config.json`, or `cases/test-*.ss` and re-run
;;; directly against the running OpenAI-compatible server with ZERO restarts.

(live-suite "temporal-causality-live-openai"
  (title "Real-LLM Bi-Temporal Causality Live Qualification Suite")
  (description "Validates L1 grounding, L0 epistemic collapse, bi-temporal fact retraction, disjoint causal cone immunity, zero-restart Dynamic Config JSON hot-swap, and SSE L1->L2 causal explanation against a persistent OpenAI-compatible server.")
  (target-model "openjev-4b")
  (protocol openai)
  (dynamic-config-file "dynamic-config.json")
  (cases
    "cases/test-1-baseline-causal-decision.ss"
    "cases/test-2-l0-epistemic-collapse-hit.ss"
    "cases/test-3-surgical-fact-retraction.ss"
    "cases/test-4-disjoint-cone-preservation.ss"
    "cases/test-5-dynamic-config-hot-reload.ss"
    "cases/test-6-l2-real-llm-causal-escalation.ss"))
