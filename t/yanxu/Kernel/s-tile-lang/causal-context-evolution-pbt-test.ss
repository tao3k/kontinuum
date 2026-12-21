;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT Suite: Unified 3-Pillar Reasoning Causality (`TemporalCausality` +
;;; `Evidence` + `Lineage` with `:gerbil-ascent` DAG & Seam-3 Immortal `noneOf`)
;;; <-> `Runtime.InferenceContext` (`+reasoning-causality` + `+structural-context-feed`
;;; + `org-context-snapshot` + `org-packstore` + `ics-org-gql-store` + `orgize`)
;;; <-> `Evolution.Optimizing` (`+optimizer` Dynamic `oneOf` Byte-DFA Projection).
;;;
;;; Verifies ALL 6 Lean 4 Theorems in
;;; `dev/proofs/lean/STileLang/CausalContextEvolutionSoundness.lean`.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/std/algorithms/byte-dfa
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-schema-compiler
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-superwave-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-metal-coupled-spec
        :tao3k/kontinuum/reasoning/evolution/optimizer
        :tao3k/kontinuum/runtime/inference-context/system)

(export causal-context-evolution-pbt-test)

(def (%msg-equal? a b)
  (and (equal? (hash-get a "role") (hash-get b "role"))
       (equal? (hash-get a "content") (hash-get b "content"))))

(def (%exact-msg-prefix? shorter longer)
  (let lp ((xs shorter) (ys longer))
    (cond ((null? xs) #t)
          ((null? ys) #f)
          ((%msg-equal? (car xs) (car ys)) (lp (cdr xs) (cdr ys)))
          (else #f))))

(def (%c-dfa-accepts-string? cdfa (s : :string)) => :boolean
  (fx= (byte-dfa-match-utf8 cdfa s) 1))

(def causal-context-evolution-pbt-test
  (test-suite "Unified 3-Pillar Causality, ICS Prefix Feed & Frontier Byte-DFA PBT"

    (test-case "1. TemporalCausality DReD + Evidence SHA-256 + Lineage Ascent DAG/Immortal noneOf + Prefix Invariance"
      (let* ((sess  (create-opt-session STileGdnChunkWyAscendSpec.))
             (prop  IcsStructuralContextSuperwaveOptimizer.)
             (msgs0 (optimizer-build-messages prop sess))
             (s0    (hash-get (cadr msgs0) "content"))
             (tel0  (causal-opt-lineage-telemetry sess))
             (gref  (lambda (al k) (cdr (assq k al)))))
        ;; Pillar 1+2+3 telemetry via converged facade (zero deep submodule imports!)
        (check (fx>= (gref tel0 'graph-nodes) 3) => #t)
        (check (gref tel0 'evidence-sealed-count) => 1)
        (check (gref tel0 'lineage-immortal-bans) => 1)
        (check (gref tel0 'lineage-ascent-dag-valid?) => #t)
        (check (causal-opt-config-tried? sess (opt-session-incumbent-config sess)) => #t)
        ;; Stratum-0 Domain Anchor + Stratum-1 Operator Spec & Frontier (3 sections, shared Stratum-0!)
        (let* ((sc0   (org-scan-projection-document s0))
               (secs0 (ics-extract-org-element-sections-from-scanned sc0 "turn-0.org")))
          (check (fx>= (length secs0) 3) => #t)
          (check (and (string-contains s0 ":EMUU_STRATUM: 0") #t) => #t)
          (check (and (string-contains s0 ":EMUU_STRATUM: 1") #t) => #t)
          (check (and (string-contains s0 "#+BEGIN_SRC gql") #t) => #t))
        ;; Step 1: Promote fusion-mode -> fused (1 AIC : 2 AIV Chunked-WY Cube super-wave)
        (let* ((p1    (make-opt-proposal 'test '((fusion-mode . fused))
                        "fuse gdn wy into tri-core cube superwave"
                        "{\"factor_overrides\":{\"fusion-mode\":\"fused\"},\"hypothesis\":\"fuse gdn wy into tri-core cube superwave\"}"
                        #t))
               (r1    (opt-step! sess p1))
               (msgs1 (optimizer-build-messages prop sess))
               (d1    (hash-get (list-ref msgs1 3) "content"))
               (tel1  (causal-opt-lineage-telemetry sess)))
          (check (opt-step-record-promoted? r1) => #t)
          (check (opt-session-incumbent-node-id sess) => "OPT:INCUMBENT:1")
          (check (gref tel1 'evidence-sealed-count) => 2)
          (check (pair? (member "OPT:INCUMBENT:0" (causal-opt-retracted-incumbents sess))) => #t)
          (check (and (string-contains d1 ":SUPERSEDES: OPT:INCUMBENT:0") #t) => #t)
          (let* ((sc1   (org-scan-projection-document d1))
                 (secs1 (ics-extract-org-element-sections-from-scanned sc1 "turn-1.org")))
            (check (fx>= (length secs1) 1) => #t))
          (check (length msgs1) => 4)
          (check (%exact-msg-prefix? msgs0 msgs1) => #t)
          ;; Step 2: Regression -> dead-branch excision + immortal `noneOf` taboo ban!
          (let* ((p2    (make-opt-proposal 'test '((chunk-size . 16))
                          "probe smaller chunk 16"
                          "{\"factor_overrides\":{\"chunk-size\":16},\"hypothesis\":\"probe smaller chunk 16\"}"
                          #t))
                 (r2    (opt-step! sess p2))
                 (msgs2 (optimizer-build-messages prop sess))
                 (tel2  (causal-opt-lineage-telemetry sess)))
            (check (opt-step-record-promoted? r2) => #f)
            (check (causal-opt-axis-taboo? sess 'chunk-size 16) => #t)
            (check (fx>= (gref tel2 'lineage-immortal-bans) 3) => #t)
            (check (fx>= (gref tel2 'lineage-dead-excisions) 1) => #t)
            (check (gref tel2 'lineage-ascent-dag-valid?) => #t)
            ;; Monotone EMUU-KV Prefix Invariance across Turn 0 -> Turn 1 -> Turn 2!
            (check (length msgs2) => 6)
            (check (%exact-msg-prefix? msgs0 msgs2) => #t)
            (check (%exact-msg-prefix? msgs1 msgs2) => #t)))))

    (test-case "2. Runtime.InferenceContext +reasoning-causality correlates org-context-snapshot, F14 org-packstore, GQL & Ascent DAG"
      (let* ((sess (create-opt-session STilePersistentLayerSuperwaveSpec.))
             (_r1  (opt-step! sess (make-opt-proposal 'test '((execution-mode . persistent-superwave))
                                     "fuse 3 stages into persistent arena" "" #t)))
             (view (ics-build-unified-causality-view sess)))
        (check (ics-unified-causality-view? view) => #t)
        (check (ics-unified-causality-view-scc-zero? view) => #t)
        (check (ics-unified-causality-view-lineage-dag-valid? view) => #t)
        (check (fx>= (ics-unified-causality-view-evidence-sealed-count view) 2) => #t)
        (check (fx>= (ics-unified-causality-view-lineage-immortal-bans view) 2) => #t)
        ;; F14 Non-destructive demotion: OPT:INCUMBENT:0 moved from hot snapshot to `org-packstore`!
        (check (ics-unified-causality-view-demoted-incumbent-count view) => 1)
        (check (org-snapshot-find-atom (ics-unified-causality-view-snapshot view) "OPT:INCUMBENT:0") => #f)
        (check (org-packstore-contains? (ics-unified-causality-view-packstore view) "OPT:INCUMBENT:0") => #t)
        ;; Stratum-0 spec remains strictly immutable inside hot `org-context-snapshot`!
        (check (org-context-atom?
                 (org-snapshot-find-atom (ics-unified-causality-view-snapshot view)
                                         (causal-opt-spec-node-id STilePersistentLayerSuperwaveSpec.)))
               => #t)
        ;; Grounded `.org` SSOT & `ics-org-gql-store` exclude retired OPT:INCUMBENT:0!
        (check (string-contains (ics-unified-causality-view-org-ssot-doc view) ":ID: OPT:INCUMBENT:0") => #f)
        (check (and (string-contains (ics-unified-causality-view-org-ssot-doc view) ":ID: OPT:INCUMBENT:1") #t) => #t)
        (check (fx>= (ics-org-gql-node-count (ics-unified-causality-view-gql-store view)) 3) => #t)))

    (test-case "3. Causal Action Frontier soundness & live Byte-DFA structural non-duplication"
      (let* ((sess (create-opt-session STileGdnChunkWyAscendSpec.))
             (_r1  (opt-step! sess (make-opt-proposal 'test '((fusion-mode . fused))
                                     "fuse gdn wy into cube" "" #t)))
             (_r2  (opt-step! sess (make-opt-proposal 'test '((chunk-size . 16))
                                     "probe chunk 16" "" #t)))
             (frontier (causal-optimizer-action-frontier sess))
             (rf       (build-causal-frontier-json-schema sess)))
        (check (pair? frontier) => #t)
        (check (hash-table? rf) => #t)
        (for-each
          (lambda (m)
            (check (causal-opt-config-tried? sess (causal-frontier-move-target-config m)) => #f)
            (for-each
              (lambda (kv) (check (causal-opt-axis-taboo? sess (car kv) (cdr kv)) => #f))
              (causal-frontier-move-overrides m)))
          frontier)
        (let* ((rf-spec (parse-response-format rf))
               (pay     (canonical-json-string (response-format-spec-payload rf-spec)))
               (lr-snap (slot-dfa-normalize-and-compile-lr-snapshot "json-schema" pay))
               (cdfa    (compile-response-format->c-dfa rf-spec))
               (m1-id   (causal-frontier-move-move-id (car frontier)))
               (parsed  (parse-llm-opt-proposal
                          (.@ STileGdnChunkWyAscendSpec. factor-axes)
                          (string-append "{\"action\":\"" m1-id "\",\"hypothesis\":\"check ascend 910b latency\"}")
                          'test frontier: frontier)))
          ;; Dual-admissible: BOTH Kontinuum LALR(1) Structural Collapse AND Byte-DFA!
          (check (and lr-snap #t) => #t)
          (check (and cdfa #t) => #t)
          (check (opt-proposal-valid-proposal? parsed) => #t)
          (check (opt-proposal-factor-overrides parsed) => (causal-frontier-move-overrides (car frontier)))
          (try
            (check (%c-dfa-accepts-string? cdfa
                     (string-append "{\"action\":\"" m1-id "\",\"hypothesis\":\"check ascend 910b latency\"}"))
                   => #t)
            (check (%c-dfa-accepts-string? cdfa
                     "{\"action\":\"M99\",\"hypothesis\":\"out of frontier move\"}")
                   => #f)
            (check (%c-dfa-accepts-string? cdfa
                     "{\"factor_overrides\":{\"chunk-size\":16},\"hypothesis\":\"repeat taboo\"}")
                   => #f)
            (check (%c-dfa-accepts-string? cdfa
                     (string-append "{\"action\":\"" m1-id "\",\"hypothesis\":\"A-HBM-Cuts-Cuts-Cuts-Cuts-Cuts-Cuts-Cuts-Cuts-Cuts-Cuts-Overflow\"}"))
                   => #f)
            (finally
              (byte-dfa-destroy! cdfa))))))

    (test-case "4. Top-level InferenceContextSystem composes all 8 orthogonal zero-bridge features"
      (check (.@ InferenceContextSystem. reasoning-causality unifies-temporal-evidence-lineage?) => #t)
      (check (.@ InferenceContextSystem. context-feed multimode-c4-org-native?) => #t)
      (check (.@ InferenceContextSystem. context-feed orgize-ast-verified?) => #t)
      (check (ics-structural-context-feed-sealed?) => #t)
      (check (superwave-optimizer-sealed?) => #t)
      (check (causal-context-sealed?) => #t)
      (check (.@ IcsStructuralContextSuperwaveOptimizer. use-json-schema?) => #t))

    (test-case "5. Context-Conditioned DReD Belief Revision unlocks coupled 176KiB UB cliff (Lean Theorems 1-5)"
      (let* ((sess  (create-opt-session STileCoupledQuantRingGemmAscendSpec.))
             ;; Step 1: Promote db=2 + m-tile=64 + k-tile=64 under naive-flat -> OPT:INCUMBENT:1
             (r1    (opt-step! sess (make-opt-proposal 'test '((double-buffer . 2) (m-tile . 64) (k-tile . 64))
                                      "enable db=2 m=64 k=64" "" #t)))
             ;; Step 2: Single-factor n-tile=128 under naive-flat hits real 196KiB > 176KiB UB SRAM cliff!
             (r2    (opt-step! sess (make-opt-proposal 'test '((n-tile . 128))
                                      "try 512B n-tile=128 under naive-flat" "" #t)))
             (cliff-cfg (opt-step-record-config-alist r2)))
        (check (opt-step-record-promoted? r1) => #t)
        (check (opt-step-record-promoted? r2) => #f)
        (check (OperatorEvalReport-audit-ok? (opt-step-record-report r2)) => #f)
        ;; Theorem 2: n-tile=128 is actively taboo under current incumbent OPT:INCUMBENT:1!
        (check (causal-opt-axis-taboo? sess 'n-tile 128) => #t)
        (check (opt-session-taboo? sess 'n-tile 128) => #t)
        ;; Theorem 1: exact failing cliff config is immortally banned in Lineage noneOf!
        (check (causal-opt-config-tried? sess cliff-cfg) => #t)
        ;; Step 3: Promote enabling axis sram-lifetime=interval-graph + n-tile=64
        (let* ((r3 (opt-step! sess (make-opt-proposal 'test
                                     '((sram-lifetime . interval-graph) (n-tile . 64))
                                     "enable interval-graph UB reuse and widen n-tile=64" "" #t)))
               (rtabs (causal-opt-retracted-taboos sess))
               (front (causal-optimizer-action-frontier sess max-moves: 12)))
          (check (opt-step-record-promoted? r3) => #t)
          ;; Theorem 3: Kleene LFP DReD transitively retracts conditioned taboo `n-tile=128`!
          (check (causal-opt-axis-taboo? sess 'n-tile 128) => #f)
          (check (opt-session-taboo? sess 'n-tile 128) => #f)
          (check (pair? (member "n-tile=128" rtabs)) => #t)
          ;; Theorem 1 STILL holds: exact failing `(naive-flat, n-tile=128)` stays immortally banned!
          (check (causal-opt-config-tried? sess cliff-cfg) => #t)
          ;; Theorem 4: `(n-tile . 128)` re-enters the Causal Frontier and hits 512B Fixpipe Pareto breakthrough!
          (check (pair? (filter (lambda (m) (equal? (causal-frontier-move-overrides m) '((n-tile . 128)))) front)) => #t)
          (let ((r4 (opt-step! sess (make-opt-proposal 'test '((n-tile . 128))
                                      "retry DReD-unlocked n-tile=128 under interval-graph" "" #t))))
            (check (opt-step-record-promoted? r4) => #t)
            (check (OperatorEvalReport-audit-ok? (opt-step-record-report r4)) => #t)
            (check (and (string-contains (OperatorEvalReport-diagnostics (opt-step-record-report r4)) "l2_512b=aligned") #t) => #t)))))

    (test-case "6. Live Apple Silicon Metal 3 6-Axis Coupled Spec (STileCoupledMetalRmsSwiGluSpec.)"
      (check (s-tile-lang-metal-coupled-spec-sealed?) => #t)
      (check (length (.@ STileCoupledMetalRmsSwiGluSpec. factor-axes)) => 6)
      (let ((base-rep (evaluate-operator-candidate STileCoupledMetalRmsSwiGluSpec. '()))
            (fast-rep (evaluate-operator-candidate STileCoupledMetalRmsSwiGluSpec.
                        '((fusion-mode . fused-regcache)
                          (silu-mode . exp2-clamped)
                          (vec-width . 2)
                          (tg-size . 256)
                          (weight-cache . global-w)
                          (reduce-mode . warp-smem)))))
        (check (OperatorEvalReport-compile-ok? base-rep) => #t)
        (check (OperatorEvalReport-parity-ok? base-rep) => #t)
        (check (OperatorEvalReport-compile-ok? fast-rep) => #t)
        (check (OperatorEvalReport-parity-ok? fast-rep) => #t)
        (check (fl< (OperatorEvalReport-latency-us fast-rep)
                    (OperatorEvalReport-latency-us base-rep)) => #t)))))
