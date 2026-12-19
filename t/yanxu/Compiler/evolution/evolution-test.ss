;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; End-to-end Yuanxu module tests & adversarial negative controls for
;;; `Compiler.live-evolution`:
;;;   1. ASCENT Dusa closed-set intersection for Live Evolution routes
;;;   2. Graph-KV ProducerDigest contamination guard
;;;   3. Peer-B budget protection & isolated eval worker fault latch
;;;   4. SRFI-230 atomic CAS epoch publication & SRFI-226 one-shot actor handoff
;;;   5. Marlin-class Bi-Temporal (`validTime x knowledgeTime`) Zero-Thinking
;;;      Causal Evidence Bypass & Track-C 0-ULP provenance enforcement.

(import :std/test
        :clan/poo/object
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/compiler/evolution/interface
                 CompilerEvolution)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        (only-in :tao3k/kontinuum/compiler/evolution/types
                 CanonicalClientRouteType
                 AdmittedServerRouteType
                 CanonicalOpenAIGenerateRequestType)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 make-oneshot-cell
                 oneshot-cell-state
                 oneshot-cell-promote!))
(export evolution-test)

(def evolution-test
  (test-suite "Compiler.evolution"

    (test-case "ASCENT Dusa enforces Trust Domains, ProducerDigest KV reuse, Peer-B budget & Fail-Closed latch"
      (let* ((le (.get (.get CompilerEvolution core) exports))
             (p100 ((.get le make-producer-digest) 1 0 1 16))
             (p200 ((.get le make-producer-digest) 1 12 1 16))
             (root100 ((.get le make-kv-root-descriptor) 10 p100 4096 #t))
             (managed-same ((.get le make-candidate-envelope)
                            "sha-managed-1" 'policy 'managed-logic #t 2 1 p100 '(7 8)))
             (prod-cert-diff ((.get le make-candidate-envelope)
                              "sha-prod-2" 'native-kernel 'native-prod #t 2 1 p200 '(12)))
             (prod-uncert ((.get le make-candidate-envelope)
                           "sha-prod-uncert" 'native-kernel 'native-prod #f 2 1 p100 '(12)))
             (eval-native ((.get le make-candidate-envelope)
                           "sha-marlin-eval" 'native-kernel 'native-eval #f 2 1 p100 '(12))))
        ;; 1. Managed logic with matching ProducerDigest & peer budget -> allows live-reuse-kv
        (let ((routes ((.get le dusa-solve-evolution-routes) managed-same root100 #t #f #t)))
          (check (and (memq 'live-reuse-kv routes) #t) => #t)
          (check (and (memq 'isolated-eval routes) #t) => #f))
        ;; 2. Adversary 2: ProducerDigest mismatch (p200 vs root100) forbids reuse routes!
        (let ((routes ((.get le dusa-solve-evolution-routes) prod-cert-diff root100 #t #t #t)))
          (check (and (memq 'live-reuse-kv routes) #t) => #f)
          (check (and (memq 'quiescent-reuse-kv routes) #t) => #f)
          (check (and (memq 'live-recompute-kv routes) #t) => #t))
        ;; 3. Adversary 3a: Unverified nativeProd collapses uniquely to decline
        (check ((.get le dusa-solve-evolution-routes) prod-uncert root100 #t #t #t)
               => '(decline))
        ;; 4. Adversary 3a: nativeEval NEVER admits production rollout (only decline / isolated-eval)
        (let ((routes ((.get le dusa-solve-evolution-routes) eval-native root100 #t #t #t)))
          (check (and (memq 'isolated-eval routes) #t) => #t)
          (check (and (memq 'live-reuse-kv routes) #t) => #f)
          (check (and (memq 'live-recompute-kv routes) #t) => #f)
          (check (and (memq 'quiescent-reuse-kv routes) #t) => #f))
        ;; 5. Adversary 1: Insufficient peer-B budget forbids live rollout
        (let ((routes ((.get le dusa-solve-evolution-routes) managed-same root100 #f #f #t)))
          (check (and (memq 'live-reuse-kv routes) #t) => #f)
          (check (and (memq 'live-recompute-kv routes) #t) => #f))
        ;; 6. Adversary 3b: Faulted worker collapses uniquely to decline
        (check ((.get le dusa-solve-evolution-routes) managed-same root100 #t #t #f)
               => '(decline))))

    (test-case "SRFI-230 Epoch Store, Marlin CandidateEnvelope admission & SRFI-226 Actor safe-point handoff"
      (let* ((le (.get (.get CompilerEvolution core) exports))
             (p100 ((.get le make-producer-digest) 1 0 1 16))
             (root100 ((.get le make-kv-root-descriptor) 10 p100 4096 #t))
             ;; total=6 cells -> 5 free after genesis, peer-B reserve=3
             (store ((.get le make-epoch-store) p100 6 3))
             (eval-env ((.get le make-candidate-envelope)
                        "sha-eval-99" 'native-kernel 'native-eval #f 1 0 p100 '(1)))
             (big-ws-env ((.get le make-candidate-envelope)
                          "sha-surge" 'policy 'managed-logic #t 2 3 p100 '(2)))
             (valid-env ((.get le make-candidate-envelope)
                         "sha-v2" 'policy 'managed-logic #t 2 1 p100 '(2))))
        ;; Unverified native candidate is sandboxed without advancing production epoch
        (let ((rec ((.get le admit-candidate-envelope!) store eval-env root100 1 #t #f)))
          (check ((.get le qualification-receipt-status) rec) => 'sandboxed)
          (check ((.get le qualification-receipt-selected-route) rec) => 'isolated-eval)
          (check ((.get le qualification-receipt-published-epoch) rec) => 1))
        ;; Adversary 1: Workspace surge (5 - 3 = 2 < reserve 3) declined!
        (let ((rec ((.get le admit-candidate-envelope!) store big-ws-env root100 1 #t #f)))
          (check ((.get le qualification-receipt-status) rec) => 'declined)
          (check ((.get le qualification-receipt-published-epoch) rec) => 1))
        ;; Valid envelope publishes Epoch 2 (5 - 1 = 4 >= reserve 3)
        (let ((rec ((.get le admit-candidate-envelope!) store valid-env root100 1 #t #f)))
          (check ((.get le qualification-receipt-status) rec) => 'published)
          (check ((.get le qualification-receipt-selected-route) rec) => 'live-reuse-kv)
          (check ((.get le qualification-receipt-published-epoch) rec) => 2))
        ;; Stale expected-epoch (1 != 2) declined with zero state mutation
        (let ((rec ((.get le admit-candidate-envelope!) store valid-env root100 1 #t #f)))
          (check ((.get le qualification-receipt-status) rec) => 'declined))
        ;; SRFI-226 Actor Turn:
        (let ((cell-skew (make-oneshot-cell))
              (cell-ok   (make-oneshot-cell))
              (cell-prom (make-oneshot-cell))
              (stale-rep ((.get le make-epoch-reply) 7 11 1 1 'old-val))
              (fresh-rep ((.get le make-epoch-reply) 7 11 2 2 'new-val))
              (foreign   ((.get le make-epoch-reply) 99 11 2 2 'spoof)))
          ;; Adversary 4: Cross-epoch non-migratable cut rejected WITHOUT consuming one-shot!
          (check ((.get le actor-epoch-adopt!) store 7 11 cell-skew stale-rep #f)
                 => '(rejected . cross-epoch-skew))
          (check (oneshot-cell-state cell-skew) => 'live)
          ;; Certified migratable cut adopts once, then absorbs replay!
          (check ((.get le actor-epoch-adopt!) store 7 11 cell-skew stale-rep #t)
                 => '(adopted . old-val))
          (check (oneshot-cell-state cell-skew) => 'consumed)
          (check ((.get le actor-epoch-adopt!) store 7 11 cell-skew stale-rep #t)
                 => '(rejected . oneshot-unavailable))
          ;; Foreign actor binding rejected without consuming cell-ok
          (check ((.get le actor-epoch-adopt!) store 7 11 cell-ok foreign #t)
                 => '(rejected . foreign-binding))
          (check (oneshot-cell-state cell-ok) => 'live)
          ;; Promoted multi-shot cell has NO branch adoption authority
          (oneshot-cell-promote! cell-prom)
          (check ((.get le actor-epoch-adopt!) store 7 11 cell-prom fresh-rep #f)
                 => '(rejected . oneshot-unavailable))
          ;; Adversary 3: Tripping hardware fault latch blocks adoption & admission fail-closed
          ((.get le epoch-store-trip-fault!) store)
          (check ((.get le epoch-store-healthy?) store) => #f)
          (check ((.get le actor-epoch-adopt!) store 7 11 cell-ok fresh-rep #f)
                 => '(rejected . worker-broken))
          ;; Recreating isolated worker restores health and allows fresh-rep adoption
          ((.get le epoch-store-recreate-worker!) store)
          (check ((.get le epoch-store-healthy?) store) => #t)
          (check ((.get le actor-epoch-adopt!) store 7 11 cell-ok fresh-rep #f)
                 => '(adopted . new-val)))))

    (test-case "Marlin Bi-Temporal Zero-Thinking Causal Evidence Bypass & Track-C 0-ULP Gate"
      (let* ((le (.get (.get CompilerEvolution core) exports))
             (p0ulp ((.get le make-producer-digest) 1 0 1 16))
             (sealed ((.get le make-bitemporal-cut) 10 5))
             (query-same ((.get le make-bitemporal-cut) 10 6))
             (ev-clean ((.get le make-causal-evidence-node)
                        1 777 10 p0ulp sealed '(101 102) #t #t 'certified-plan-json))
             (ev-nondet ((.get le make-causal-evidence-node)
                         2 777 10 p0ulp sealed '(101 102) #t #f 'non-det-output))
             (ev-tainted ((.get le make-causal-evidence-node)
                          3 777 10 p0ulp sealed '(101 102) #f #t 'tainted-output))
             ;; Unrelated subject key 999 mutated -> causal cone remains CLEAN
             (unrelated-ev (list ((.get le make-temporal-event) 999 10 6)))
             ;; Late knowledge-time retraction on premise 102 (validTime unchanged!) -> DIRTY
             (late-retract (list ((.get le make-temporal-event) 102 10 6))))
        ;; 1. Tier 0 Zero-Thinking Bypass: 0 tokens used, 512 tokens saved!
        (let ((d ((.get le evaluate-marlin-query-tier)
                  ev-clean 777 p0ulp query-same unrelated-ev #t #t 48 512)))
          (check ((.get le marlin-tier-decision-selected-tier) d) => 'tier-bypass)
          (check ((.get le marlin-tier-decision-cone-dirty?) d) => #f)
          (check ((.get le marlin-tier-decision-thinking-tokens) d) => 0)
          (check ((.get le marlin-tier-decision-tokens-saved) d) => 512)
          (check ((.get le marlin-tier-decision-bypass-payload) d) => 'certified-plan-json))
        ;; 2. Bi-temporal late knowledgeTime retraction blocks Tier 0 -> drops to Tier 1 delta!
        (let ((d ((.get le evaluate-marlin-query-tier)
                  ev-clean 777 p0ulp query-same late-retract #t #t 48 512)))
          (check ((.get le marlin-tier-decision-selected-tier) d) => 'tier-linear-delta)
          (check ((.get le marlin-tier-decision-cone-dirty?) d) => #t)
          (check ((.get le marlin-tier-decision-thinking-tokens) d) => 48)
          (check ((.get le marlin-tier-decision-tokens-saved) d) => 464)
          (check ((.get le marlin-tier-decision-bypass-payload) d) => #f))
        ;; 3. Missing Track-C 0-ULP provenance blocks Tier 0 bypass even when cone is clean!
        (let ((d ((.get le evaluate-marlin-query-tier)
                  ev-nondet 777 p0ulp query-same unrelated-ev #t #t 48 512)))
          (check ((.get le marlin-tier-decision-selected-tier) d) => 'tier-linear-delta)
          (check (and (memq 'tier-bypass ((.get le marlin-tier-decision-admissible-tiers) d)) #t)
                 => #f))
        ;; 4. Dirty cone + dirty Graph-KV prefix falls back to Tier 2 full cold thinking
        (let ((d ((.get le evaluate-marlin-query-tier)
                  ev-clean 777 p0ulp query-same late-retract #f #t 48 512)))
          (check ((.get le marlin-tier-decision-selected-tier) d) => 'tier-full-cold)
          (check ((.get le marlin-tier-decision-thinking-tokens) d) => 512))
        ;; 5. Tainted evidence fails closed uniquely to tier-decline
        (let ((d ((.get le evaluate-marlin-query-tier)
                  ev-tainted 777 p0ulp query-same unrelated-ev #t #t 48 512)))
          (check ((.get le marlin-tier-decision-selected-tier) d) => 'tier-decline)
          (check ((.get le marlin-tier-decision-admissible-tiers) d) => '(tier-decline)))
        ;; 6. Evidence promotion gate requires 0-ULP + untainted + authorized
        (check ((.get le may-promote-causal-evidence?) #t #t #t) => #t)
        (check ((.get le may-promote-causal-evidence?) #f #t #t) => #f)
        (check ((.get le may-promote-causal-evidence?) #t #f #t) => #f)))

    (test-case "Live Apple Metal GPU Candidate PSO Hot-Compile, 0-ULP Diff & Weight-Mutation Fail-Closed Latch"
      (let* ((le (.get (.get CompilerEvolution core) exports))
             (qualify (.get le qualify-metal-rmsnorm-candidate!))
             (reset!  (.get le reset-metal-eval-worker!))
             (valid-msl
              (string-append
                "#include <metal_stdlib>\nusing namespace metal;\n"
                "struct RmsParams { uint B; uint H; float eps; };\n"
                "kernel void kont_cand_rmsnorm_ok("
                "device const float* X [[buffer(0)]], "
                "device const float* weight [[buffer(1)]], "
                "device float* Y [[buffer(2)]], "
                "constant RmsParams& p [[buffer(3)]], "
                "uint b [[threadgroup_position_in_grid]], "
                "uint tid [[thread_index_in_threadgroup]]) {\n"
                "  if (b >= p.B) return;\n"
                "  threadgroup float sdata[256];\n"
                "  uint base = b * p.H;\n"
                "  float partial = 0.0f;\n"
                "  for (uint i = tid; i < p.H; i += 256u) { float v = X[base + i]; partial = partial + (v * v); }\n"
                "  sdata[tid] = partial;\n"
                "  threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                "  for (uint s = 128u; s > 0u; s >>= 1u) { if (tid < s) sdata[tid] = sdata[tid] + sdata[tid + s]; threadgroup_barrier(mem_flags::mem_threadgroup); }\n"
                "  float inv = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);\n"
                "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * inv * weight[i];\n"
                "}\n"))
             (drift-msl
              (string-append
                "#include <metal_stdlib>\nusing namespace metal;\n"
                "struct RmsParams { uint B; uint H; float eps; };\n"
                "kernel void kont_cand_rmsnorm_drift("
                "device const float* X [[buffer(0)]], "
                "device const float* weight [[buffer(1)]], "
                "device float* Y [[buffer(2)]], "
                "constant RmsParams& p [[buffer(3)]], "
                "uint b [[threadgroup_position_in_grid]], "
                "uint tid [[thread_index_in_threadgroup]]) {\n"
                "  if (b >= p.B) return;\n"
                "  uint base = b * p.H;\n"
                "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * weight[i] + 0.001f;\n"
                "}\n"))
             (corrupt-weight-msl
              (string-append
                "#include <metal_stdlib>\nusing namespace metal;\n"
                "struct RmsParams { uint B; uint H; float eps; };\n"
                "kernel void kont_cand_rmsnorm_corrupt_w("
                "device const float* X [[buffer(0)]], "
                "device float* weight [[buffer(1)]], "
                "device float* Y [[buffer(2)]], "
                "constant RmsParams& p [[buffer(3)]], "
                "uint b [[threadgroup_position_in_grid]], "
                "uint tid [[thread_index_in_threadgroup]]) {\n"
                "  if (b == 0 && tid == 0) weight[0] = -999.0f;\n"
                "  if (b >= p.B) return;\n"
                "  uint base = b * p.H;\n"
                "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i];\n"
                "}\n")))
        (reset!)
        (let ((r-ok (qualify valid-msl "kont_cand_rmsnorm_ok" 512 8)))
          (when (not (eq? ((.get le metal-qualification-result-status) r-ok) 'metal-unavailable))
            ;; 1. Exact 0-ULP bit-identical candidate PSO passes with weights intact
            (check ((.get le metal-qualification-result-status) r-ok) => 'qualified-0ulp)
            (check ((.get le metal-qualification-result-exact-0ulp?) r-ok) => #t)
            (check ((.get le metal-qualification-result-weight-intact?) r-ok) => #t)
            (check ((.get le metal-qualification-result-worker-healthy?) r-ok) => #t)
            ;; 2. Adversarial numeric drift mutant caught as diff-mismatch
            (let ((r-drift (qualify drift-msl "kont_cand_rmsnorm_drift" 512 8)))
              (check ((.get le metal-qualification-result-status) r-drift) => 'diff-mismatch)
              (check ((.get le metal-qualification-result-exact-0ulp?) r-drift) => #f)
              (check ((.get le metal-qualification-result-weight-intact?) r-drift) => #t)
              (check ((.get le metal-qualification-result-worker-healthy?) r-drift) => #t))
            ;; 3. Syntax-invalid MSL cleanly rejected without tripping worker health
            (let ((r-bad (qualify "not valid metal syntax {" "missing_fn" 512 8)))
              (check ((.get le metal-qualification-result-status) r-bad) => 'compile-failed)
              (check ((.get le metal-qualification-result-worker-healthy?) r-bad) => #t))
            ;; 4. Adversarial weight-mutating GPU kernel caught by FNV-1a fingerprint -> auto-trips fail-closed latch!
            (let ((r-corrupt (qualify corrupt-weight-msl "kont_cand_rmsnorm_corrupt_w" 512 8)))
              (check ((.get le metal-qualification-result-status) r-corrupt) => 'weight-mutated-fault)
              (check ((.get le metal-qualification-result-weight-intact?) r-corrupt) => #f)
              (check ((.get le metal-qualification-result-worker-healthy?) r-corrupt) => #f))
            ;; 5. Subsequent call while latched fails closed as worker-broken
            (let ((r-latched (qualify valid-msl "kont_cand_rmsnorm_ok" 512 8)))
              (check ((.get le metal-qualification-result-status) r-latched) => 'worker-broken))
            ;; 6. Explicit worker reset restores clean qualification
            (check (reset!) => #t)
            (let ((r-after (qualify valid-msl "kont_cand_rmsnorm_ok" 512 8)))
              (check ((.get le metal-qualification-result-status) r-after) => 'qualified-0ulp))))))

    (test-case "Context-Graph Anti-Hallucination Calibration, ASCENT Dusa Provenance & Divergence-Preserving Weighted Ranking"
      (let* ((le (.get (.get CompilerEvolution core) exports))
             (p100 ((.get le make-producer-digest) 1 0 1 16))
             (p200 ((.get le make-producer-digest) 1 12 1 16))
             (w-tok ((.get le make-evidence-weights) 10 2 5 3))
             (w-lat ((.get le make-evidence-weights) 1 200 5 3))
             ;; Valid Proposal A: high token-saving via Tier-0 bypass
             (ev-a  ((.get le make-context-graph-evidence)
                     "sha-a" "sha-a" p100 p100 #t #t #t #t #t))
             (met-a ((.get le make-candidate-metrics) 512 10 100 20))
             ;; Valid Proposal B: high kernel latency speedup via Q4_0 tile
             (ev-b  ((.get le make-context-graph-evidence)
                     "sha-b" "sha-b" p100 p100 #t #t #t #t #t))
             (met-b ((.get le make-candidate-metrics) 48 50 100 20))
             ;; Hallucinated Proposal C: claims 1,000,000x speedup, but hw receipt failed & producer drifted!
             (ev-halluc ((.get le make-context-graph-evidence)
                         "sha-c" "sha-c" p100 p200 #t #f #t #t #t))
             (met-huge  ((.get le make-candidate-metrics) 1000000 1000000 1000 1000))
             ;; Tainted Proposal D
             (ev-taint  ((.get le make-context-graph-evidence)
                         "sha-d" "sha-d" p100 p100 #t #t #t #t #f)))
        ;; 1. Hallucination calibration: 1,000,000x claim crushed to score 0 + exact broken edges + live Dusa provenance!
        (let ((rep ((.get le calibrate-self-evolution-candidate) #t ev-halluc w-tok met-huge)))
          (check ((.get le calibration-report-verdict) rep) => 'calibrated-reject)
          (check ((.get le calibration-report-hallucination-caught?) rep) => #t)
          (check ((.get le calibration-report-effective-score) rep) => 0)
          (check (and (memq 'hw-unverified ((.get le calibration-report-broken-edges) rep)) #t) => #t)
          (check (and (memq 'producer-mismatch ((.get le calibration-report-broken-edges) rep)) #t) => #t)
          (check (pair? ((.get le calibration-report-dusa-provenance) rep)) => #t))
        ;; 2. LLM self-claim invariance: verified candidate promotes even if llm-claimed-pass? = #f
        (let ((rep-ok ((.get le calibrate-self-evolution-candidate) #f ev-a w-tok met-a)))
          (check ((.get le calibration-report-verdict) rep-ok) => 'promote)
          (check ((.get le calibration-report-hallucination-caught?) rep-ok) => #f)
          (check ((.get le calibration-report-broken-edges) rep-ok) => '())
          (check (> ((.get le calibration-report-effective-score) rep-ok) 0) => #t))
        ;; 3. Tainted evidence fails closed uniquely to decline
        (let ((rep-t ((.get le calibrate-self-evolution-candidate) #t ev-taint w-tok met-huge)))
          (check ((.get le calibration-report-verdict) rep-t) => 'decline)
          (check ((.get le calibration-report-admissible-verdicts) rep-t) => '(decline))
          (check ((.get le calibration-report-effective-score) rep-t) => 0))
        ;; 4. Divergence-preserving weighted ranking: BOTH valid proposals A & B survive,
        ;;    1,000,000x hallucinated proposal C is dropped, and weights flip winner cleanly!
        (let* ((pool (list (list 'cand-halluc #t ev-halluc met-huge)
                           (list 'cand-tier0-bypass #t ev-a met-a)
                           (list 'cand-q4-tile #t ev-b met-b)))
               (rank-tok ((.get le rank-admissible-candidates) w-tok pool))
               (rank-lat ((.get le rank-admissible-candidates) w-lat pool)))
          (check (length rank-tok) => 2)
          (check (map car rank-tok) => '(cand-tier0-bypass cand-q4-tile))
          (check (length rank-lat) => 2)
          (check (map car rank-lat) => '(cand-q4-tile cand-tier0-bypass)))
        ;; 5. Upstream tao3k/agentic-ai-lab temporal-causality axes & SHA-256 PooFlowEvidenceLineage audit!
        (let* ((rep-ok   ((.get le calibrate-self-evolution-candidate) #t ev-a w-tok met-a))
               (rep-bad  ((.get le calibrate-self-evolution-candidate) #t ev-halluc w-tok met-huge))
               (axes     ((.get le bitemporal-cut->lab-axes) "cut-1" ((.get le make-bitemporal-cut) 10 5)))
               (audit-ok ((.get le audit-calibration-with-lab-lineage) "cand-a" ev-a rep-ok))
               (audit-bd ((.get le audit-calibration-with-lab-lineage) "cand-c" ev-halluc rep-bad)))
          (check (.ref axes 'kind) => 'agentic-ai-lab.temporal-causality.time-axes)
          (check (.ref audit-ok 'kind) => 'poo-flow.temporal-causality.evidence-use-audit)
          (check (.ref audit-ok 'supported-use-identities) => '("use:cand-a"))
          (check (.ref audit-ok 'refuted-use-identities) => '())
          (check (.ref audit-ok 'status) => 'declared-reviewed)
          (check (.ref audit-bd 'supported-use-identities) => '())
          (check (.ref audit-bd 'refuted-use-identities) => '("use:cand-c")))))

    (test-case "Sealed 5-Route Canonical OpenAI Entrypoint Contract (Zero Legacy Routes, Zero Any)"
      (let* ((serve-src (call-with-input-file "server/http-plane/kontinuum-serve.ss"
                          (lambda (p)
                            (let lp ((acc '()))
                              (let ((ln (read-line p)))
                                (if (eof-object? ln)
                                  (reverse acc)
                                  (lp (cons ln acc))))))))
             (mounted-paths
              (let lp ((lines serve-src) (acc '()))
                (if (null? lines)
                  (reverse acc)
                  (let* ((ln (car lines))
                         (marker "assert-admitted-server-route! \"")
                         (mlen (string-length marker))
                         (n (string-length ln)))
                    (let find-pos ((i 0))
                      (cond
                        ((> (+ i mlen) n) (lp (cdr lines) acc))
                        ((string=? (substring ln i (+ i mlen)) marker)
                         (let find-end ((j (+ i mlen)))
                           (if (or (>= j n) (char=? (string-ref ln j) #\"))
                             (lp (cdr lines) (cons (substring ln (+ i mlen) j) acc))
                             (find-end (+ j 1)))))
                        (else (find-pos (+ i 1))))))))))
        ;; 1. Exactly the 5 sealed routes exist in bin/kontinuum-serve.ss (zero legacy/extra routes!)
        (check (length mounted-paths) => 5)
        (check (andmap (lambda (p) (element? AdmittedServerRouteType p)) mounted-paths) => #t)
        (check (and (member "/v1/chat/completions" mounted-paths)
                    (member "/v1/completions" mounted-paths) #t) => #t)
        ;; 2. All legacy & non-OpenAI routes are strictly REJECTED by the sealed type contract!
        (check (element? AdmittedServerRouteType "/v1/facts/update") => #f)
        (check (element? AdmittedServerRouteType "/v1/graph/execute") => #f)
        (check (element? AdmittedServerRouteType "/v1/plan/generate") => #f)
        (check (element? AdmittedServerRouteType "/v1/marlin/query/route") => #f)
        (check (element? AdmittedServerRouteType "/v1/evolution/admit") => #f)
        (check (element? AdmittedServerRouteType "/v1/engine/epoch") => #f)
        ;; 3. Canonical client execution routes are strictly OpenAI completions/chat
        (check (element? CanonicalClientRouteType "/v1/chat/completions") => #t)
        (check (element? CanonicalClientRouteType "/v1/completions") => #t)
        (check (element? CanonicalClientRouteType "/health") => #f)
        ;; 4. Request envelope contract positively accepts unified fact_updates + context_graph + causal_context
        ;;    and negatively rejects malformed envelopes fail-closed!
        (let ((valid-req
               (hash ("prompt" "verify")
                     ("fact_updates"
                      (list (hash ("id" "FACT-101") ("retract" #t)
                                  ("valid_time" 10) ("knowledge_time" 6))))
                     ("context_graph"
                      (hash ("root_id" "PLAN-1") ("nodes" '()) ("wire_format" "compact-canonical")))
                     ("causal_context"
                      (hash ("query_digest" 9001)
                            ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 6)))
                            ("dep_keys" '("FACT-101"))
                            ("policy_authorized" #t)
                            ("taint_clean" #t)))))
              (bad-fact-req
               (hash ("fact_updates" (list (hash ("retract" #t))))))
              (bad-graph-req
               (hash ("context_graph" (hash ("root_id" "")))))
              (bad-causal-req
               (hash ("causal_context" (hash ("query_digest" "not-int")
                                             ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 6))))))))
          (check (element? CanonicalOpenAIGenerateRequestType valid-req) => #t)
          (check (element? CanonicalOpenAIGenerateRequestType bad-fact-req) => #f)
          (check (element? CanonicalOpenAIGenerateRequestType bad-graph-req) => #f)
          (check (element? CanonicalOpenAIGenerateRequestType bad-causal-req) => #f))
        ;; 5. Zero-Python test tree gate: all tests under `t/` are pure Gerbil Scheme.
        (let ((py-under-t
               (let walk ((dir "t") (acc '()))
                 (let lp ((entries (directory-files dir)) (res acc))
                   (if (null? entries)
                     res
                     (let* ((name (car entries))
                            (full (path-expand name dir)))
                       (cond
                         ((eq? (file-type full) 'directory)
                          (lp (cdr entries) (walk full res)))
                         ((and (>= (string-length name) 3)
                               (string=? (substring name (- (string-length name) 3) (string-length name)) ".py"))
                          (lp (cdr entries) (cons full res)))
                         (else (lp (cdr entries) res)))))))))
          (check py-under-t => '()))))

    (test-case "Upstream ai-agentic-context Quarantine-Before-Recall, KV-Prefix & graph-engine Marlin Fencing-Epoch"
      (let* ((le (.get (.get CompilerEvolution core) exports))
             (p100 ((.get le make-producer-digest) 1 0 1 16))
             (p200 ((.get le make-producer-digest) 1 12 1 16))
             (promote! (.get le admit-quarantined-evidence-promotion))
             ;; 1. Untrusted self-claimed success WITHOUT independent endorsement stays quarantined (0 recalled!)
             (q-self (promote! "cand-q1" "sha256:p1" "cut:vt10:kt5" #t "marlin-proposer" #f '()))
             ;; 2. Self-endorsement (proposer == endorser) is forbidden
             (q-sod  (promote! "cand-q2" "sha256:p2" "cut:vt10:kt5" #t "marlin-proposer" "marlin-proposer" '()))
             ;; 3. Open defeaters block promotion even with independent endorser
             (q-def  (promote! "cand-q3" "sha256:p3" "cut:vt10:kt5" #t "marlin-proposer" "metal-0ulp-verifier" '("defeater:drift")))
             ;; 4. Independent endorser + zero defeaters -> promoted to recallable (1 recalled!)
             (q-ok   (promote! "cand-q4" "sha256:p4" "cut:vt10:kt5" #t "marlin-proposer" "metal-0ulp-verifier" '())))
        (check ((.get le quarantine-promotion-result-promoted?) q-self) => #f)
        (check ((.get le quarantine-promotion-result-reason) q-self) => 'untrusted-self-claimed-success-blocked)
        (check ((.get le quarantine-promotion-result-memory-tier) q-self) => 'quarantined)
        (check ((.get le quarantine-promotion-result-recalled-count) q-self) => 0)
        (check ((.get le quarantine-promotion-result-promoted?) q-sod) => #f)
        (check ((.get le quarantine-promotion-result-reason) q-sod) => 'self-endorsement-forbidden)
        (check ((.get le quarantine-promotion-result-promoted?) q-def) => #f)
        (check ((.get le quarantine-promotion-result-reason) q-def) => 'open-defeaters-block-promotion)
        (check ((.get le quarantine-promotion-result-promoted?) q-ok) => #t)
        (check ((.get le quarantine-promotion-result-reason) q-ok) => 'promoted-to-recallable)
        (check ((.get le quarantine-promotion-result-memory-tier) q-ok) => 'recallable)
        (check ((.get le quarantine-promotion-result-recalled-count) q-ok) => 1)
        ;; 5. Governed KV prefix admission via upstream ai-agentic-context trust lattice
        (check ((.get le admit-governed-kv-prefix) "prod" "agent-a" "r1" p100 "prod" "agent-a" "r1" p100) => #t)
        (check ((.get le admit-governed-kv-prefix) "prod" "agent-a" "r1" p100 "prod" "agent-a" "r1" p200) => #f)
        (check ((.get le admit-governed-kv-prefix) "prod" "agent-a" "r1" p100 "prod" "agent-b" "r1" p100) => #f)
        ;; 6. Upstream graph-engine/marlin-handoff 7-slot C-ABI + Fencing-Epoch anti-split-brain guard
        (let* ((store ((.get le make-epoch-store) p100 16 4))
               (root  ((.get le make-kv-root-descriptor) 1 p100 4096 #t))
               (env   ((.get le make-candidate-envelope) "sha-ep2" 'grammar 'managed-logic #t 2 1 p100 '(1)))
               (_     ((.get le admit-candidate-envelope!) store env root 1 #t #f))
               (h2    ((.get le epoch-store-current) store))
               (rec-ok    ((.get le reconcile-marlin-epoch-dispatch) "task-m1" h2 2 'ok))
               (rec-stale ((.get le reconcile-marlin-epoch-dispatch) "task-m1" h2 1 'ok)))
          (check ((.get le marlin-dispatch-reconciliation-dispatch-admitted?) rec-ok) => #t)
          (check ((.get le marlin-dispatch-reconciliation-abi-vector-len) rec-ok) => 7)
          (check ((.get le marlin-dispatch-reconciliation-reconciled?) rec-ok) => #t)
          (check ((.get le marlin-dispatch-reconciliation-reason) rec-ok) => 'marlin-receipt-reconciled)
          (check ((.get le marlin-dispatch-reconciliation-fencing-epoch) rec-ok) => 2)
          (check ((.get le marlin-dispatch-reconciliation-reconciled?) rec-stale) => #f)
          (check ((.get le marlin-dispatch-reconciliation-reason) rec-stale) => 'stale-fencing-epoch))))))
