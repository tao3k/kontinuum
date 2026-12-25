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
        (only-in :clan/poo/object .@ .cc)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/std/algorithms/byte-dfa
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-schema-compiler
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-superwave-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-metal-coupled-spec
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-joint-arena-spec
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-registry
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-call-with-output-file
                 host-storage-read-file-string)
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
                    (OperatorEvalReport-latency-us base-rep)) => #t)))

    (test-case "7. Live Hardware Constraint Revision (176KiB -> 64KiB UB) + Kleene LFP DReD + L_0 Preserved / L_1 Revised"
      (let* ((sess  (create-opt-session STileCoupledQuantRingGemmAscendSpec.))
             (prop  IcsStructuralContextSuperwaveOptimizer.)
             ;; Reach 176KiB UB champion `(interval-graph, db=2, m=64, n=128, k=64)` (uses ~140 KiB UB -> valid at 176 KiB!)
             (r1    (opt-step! sess (make-opt-proposal 'test
                                      '((topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                                        (m-tile . 64) (n-tile . 128) (k-tile . 64) (sram-lifetime . interval-graph))
                                      "jump to 512B aligned 176KiB optimum" "" #t)))
             (msgs0 (optimizer-build-messages prop sess))
             (s0-before (hash-get (cadr msgs0) "content"))
             (ev-before (cdr (assq 'evidence-sealed-count (causal-opt-lineage-telemetry sess))))
             ;; Tighten hardware UB budget mid-Evolution: 176 KiB -> 64 KiB!
             (tight-spec (make-coupled-quant-ring-gemm-ascend-spec ub-cap-bytes: 65536))
             (rev-rec    (opt-session-revise-constraint! sess tight-spec constraint-label: "ub-tighten-64kib"))
             (msgs1      (optimizer-build-messages prop sess))
             (s0-after   (hash-get (cadr msgs1) "content"))
             (tel-after  (causal-opt-lineage-telemetry sess))
             (gref       (lambda (al k) (cdr (assq k al)))))
        (check (opt-step-record-promoted? r1) => #t)
        (check (length msgs1) => 2)
        (check (causal-opt-constraint-rev sess) => 1)
        (check (causal-opt-constraint-label sess) => "ub-tighten-64kib")
        ;; Old 176KiB incumbent violates 64KiB UB -> automatically defeated & fell back to admissible 64KiB schedule!
        (check (gref rev-rec 'old-incumbent-admitted?) => #f)
        (check (OperatorEvalReport-audit-ok? (opt-session-incumbent-report sess)) => #t)
        (check (pair? (member "OPT:INCUMBENT:1" (causal-opt-retracted-incumbents sess))) => #t)
        ;; Rank-3 Evidence seals strictly grow & Lineage Ascent DAG remains acyclic!
        (check (fx> (gref tel-after 'evidence-sealed-count) ev-before) => #t)
        (check (gref tel-after 'lineage-ascent-dag-valid?) => #t)
        ;; Native C4 Org Object Layer check: L_0 (Stratum-0 Domain Anchor) is BIT-IDENTICAL, L_1 carries CONSTRAINT_REV: 1!
        (let-values (((env0 chain0) (ics-structural-feed-c4-layer-stack prop sess)))
          (check (ics-resolved-turn-envelope-has-org-c4-layers? env0) => #t)
          (check (fx>= (length chain0) 3) => #t)
          (check (and (string-contains s0-after ":CONSTRAINT_REV: 1") #t) => #t)
          (check (string-contains s0-before ":CONSTRAINT_REV: 1") => #f)
          ;; L_0 section header & content match identically across constraint revisions!
          (let* ((secs-b (ics-structural-feed-extract-org-sections s0-before "before.org"))
                 (secs-a (ics-structural-feed-extract-org-sections s0-after "after.org")))
            (check (ics-org-element-section-spec-content-digest (car secs-b))
                   => (ics-org-element-section-spec-content-digest (car secs-a)))
            (check (not (string=? (ics-org-element-section-spec-content-digest (cadr secs-b))
                                  (ics-org-element-section-spec-content-digest (cadr secs-a))))
                   => #t)))))

    (test-case "8. Coupled Synergistic 2-Factor Frontier + Saddle-Escape + Fail-Closed S-Tile-Lang Champion Crystallization"
      (check (s-tile-lang-crystallize-sealed?) => #t)
      (let* ((sess  (create-opt-session STileCoupledQuantRingGemmAscendSpec.))
             (front (causal-optimizer-action-frontier sess max-moves: 12))
             (synm  (filter (lambda (m)
                              (memq (causal-frontier-move-move-kind m)
                                    '(attribution-synthesized synergistic-three-factor synergistic-two-factor)))
                            front)))
        ;; Unified attribution-guided multi-factor frontier surfaces high-leverage coupled moves!
        (check (fx>= (length synm) 3) => #t)
        ;; Hit cliff first (`n-tile=128` under `db=2 m=64 k=64 naive-flat`) -> explicit saddle-escape pair proposes `(interval-graph, n-tile=128)`!
        (opt-step! sess (make-opt-proposal 'test '((double-buffer . 2) (m-tile . 64) (k-tile . 64)) "widen" "" #t))
        (opt-step! sess (make-opt-proposal 'test '((n-tile . 128)) "cliff" "" #t))
        (let* ((escapes (causal-optimizer-saddle-escape-moves sess max-moves: 4))
               (jump    (let lp ((xs escapes))
                          (cond ((null? xs) #f)
                                ((let ((ovs (causal-frontier-move-overrides (car xs))))
                                   (and (equal? (assq 'sram-lifetime ovs) '(sram-lifetime . interval-graph))
                                        (equal? (assq 'n-tile ovs) '(n-tile . 128))))
                                 (car xs))
                                (else (lp (cdr xs)))))))
          (check (causal-frontier-move? jump) => #t)
          (check (causal-opt-config-tried? sess (causal-frontier-move-target-config jump)) => #f)
          ;; Executing the single saddle-escape move jumps straight across the cliff to 512B Fixpipe alignment!
          (let* ((r-jump (opt-step! sess (make-opt-proposal 'test (causal-frontier-move-overrides jump)
                                           "saddle escape jump" "" #t)))
                 (summ   (opt-session-summary sess))
                 (art    (crystallize-s-tile-lang-champion-from-summary
                           STileCoupledQuantRingGemmAscendSpec. summ
                           (opt-session-incumbent-report sess)
                           (opt-session-baseline-report sess))))
            (check (opt-step-record-promoted? r-jump) => #t)
            (check (verify-crystallized-champion-reproducible? STileCoupledQuantRingGemmAscendSpec. art) => #t)
            (check (fl> (.@ art speedup) 5.0) => #t)
            (check (and (string-contains (.@ art module-source) "(.def Crystallized") #t) => #t)
            ;; Red-team negative check: fail-closed rejects champion with audit-ok? = #f!
            (let ((bad-rep (make-operator-eval-report 's-tile-coupled-quant-ring-gemm-ascend 'ascend-npu
                                                      (opt-session-incumbent-config sess)
                                                      compile-ok?: #t audit-ok?: #f parity-ok?: #t latency-us: 100.0)))
              (check (s-tile-lang-champion-admissible? bad-rep (opt-session-baseline-report sess)) => #f))))))

    (test-case "9. Source-Level Lowered Kernel Crystallization & Tamper-Rejection Gate (Lean Theorem 1)"
      ;; 9a. Ascend bare-CCE lowered source embedded + verified + tamper rejected!
      (let* ((spec  STileCoupledQuantRingGemmAscendSpec.)
             (b-rep (evaluate-operator-candidate spec '()))
             (c-cfg '((topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                      (epilogue . silu-vrec-nr) (m-tile . 64) (n-tile . 128)
                      (k-tile . 64) (sram-lifetime . interval-graph)))
             (c-rep (evaluate-operator-candidate spec c-cfg))
             (art   (crystallize-s-tile-lang-champion spec c-cfg c-rep b-rep)))
        (check (.@ art kernel-language) => 'ascend-bare-cce)
        (check (fx> (string-length (.@ art kernel-source)) 200) => #t)
        (check (and (string-contains (.@ art kernel-source) "__aicore__") #t) => #t)
        (check (verify-crystallized-champion-source-integrity? spec art) => #t)
        (check (verify-crystallized-champion-reproducible? spec art) => #t)
        ;; Red-team: tamper 1 byte of embedded bare-CCE source -> fail-closed rejection!
        (let ((tampered (.cc art kernel-source: (string-append (.@ art kernel-source) " /*tamper*/"))))
          (check (verify-crystallized-champion-source-integrity? spec tampered) => #f)
          (check (verify-crystallized-champion-reproducible? spec tampered) => #f)))
      ;; 9b. Live Apple Silicon Metal 3 lowered MSL embedded + live MTLDevice PSO compile + tamper rejected!
      (let* ((mspec STileCoupledMetalRmsSwiGluSpec.)
             (mb    (evaluate-operator-candidate mspec '()))
             (mcfg  '((fusion-mode . fused-regcache) (silu-mode . exp2-clamped)
                      (vec-width . 2) (tg-size . 256) (weight-cache . global-w) (reduce-mode . warp-smem)))
             (mc    (evaluate-operator-candidate mspec mcfg))
             (mart  (crystallize-s-tile-lang-champion mspec mcfg mc mb)))
        (check (.@ mart kernel-language) => 'apple-metal-msl)
        (check (fx> (string-length (.@ mart kernel-source)) 200) => #t)
        (check (and (string-contains (.@ mart kernel-source) "kernel void") #t) => #t)
        (check (verify-crystallized-champion-source-integrity? mspec mart) => #t)
        (check (verify-crystallized-champion-reproducible? mspec mart) => #t)
        (let ((mtamp (.cc mart kernel-source: (string-append (.@ mart kernel-source) "//tamper"))))
          (check (verify-crystallized-champion-source-integrity? mspec mtamp) => #f))))

    (test-case "10. Multi-Operator Joint Persistent Super-Wave Arena Co-Evolution (Lean Theorems 2 & 3)"
      (check (s-tile-lang-joint-arena-spec-sealed?) => #t)
      ;; 10a. Ascend 2-stage coupled decoder arena: flat UB cliff -> interval-colored + L1 zero-HBM-roundtrip breakthrough!
      (let* ((aspec   STileJointDecoderArenaAscendSpec.)
             (a-base  (evaluate-operator-candidate aspec '()))
             (a-flat  (evaluate-operator-candidate aspec
                        '((arena-mode . persistent-flat) (handoff-tier . l1-resident)
                          (topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                          (epilogue . silu-vrec-nr) (m-tile . 64) (n-tile . 128))))
             (a-col   (evaluate-operator-candidate aspec
                        '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                          (topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                          (epilogue . silu-vrec-nr) (m-tile . 64) (n-tile . 128)))))
        (check (OperatorEvalReport-audit-ok? a-base) => #t)
        (check (OperatorEvalReport-launch-count a-base) => 2)
        ;; Theorem 3: persistent-flat overflows 176 KiB UB cliff!
        (check (OperatorEvalReport-audit-ok? a-flat) => #f)
        ;; Theorem 2 & 3: persistent-colored + l1-resident fits UB, cuts launches 2->1 & eliminates 2*actBytes HBM round-trip!
        (check (OperatorEvalReport-audit-ok? a-col) => #t)
        (check (OperatorEvalReport-launch-count a-col) => 1)
        (check (fx< (OperatorEvalReport-memory-bytes a-col) (OperatorEvalReport-memory-bytes a-base)) => #t)
        (check (fl< (OperatorEvalReport-latency-us a-col) (OperatorEvalReport-latency-us a-base)) => #t))
      ;; 10b. Live Apple Silicon Metal 3 2-stage coupled persistent arena (`STileJointMetalTwoStageArenaSpec.`)
      (let* ((mspec   STileJointMetalTwoStageArenaSpec.)
             (m-base  (evaluate-operator-candidate mspec '()))
             (m-reg   (evaluate-operator-candidate mspec
                        '((arena-mode . persistent-reg-arena) (silu-mode . exp2-clamped)
                          (vec-width . 2) (tg-size . 256) (weight-cache . global-w) (reduce-mode . warp-smem))))
             (m-art   (crystallize-s-tile-lang-champion mspec
                        (OperatorEvalReport-config-alist m-reg) m-reg m-base)))
        (check (OperatorEvalReport-parity-ok? m-base) => #t)
        (check (OperatorEvalReport-launch-count m-base) => 2)
        (check (OperatorEvalReport-parity-ok? m-reg) => #t)
        (check (OperatorEvalReport-launch-count m-reg) => 1)
        (check (fx< (OperatorEvalReport-memory-bytes m-reg) (OperatorEvalReport-memory-bytes m-base)) => #t)
        (check (fl< (OperatorEvalReport-latency-us m-reg) (OperatorEvalReport-latency-us m-base)) => #t)
        (check (verify-crystallized-champion-reproducible? mspec m-art) => #t)))

    (test-case "11. Lock-Free POO Champion Registry: Atomic Promotion, Monotonic Epoch & Constraint Rollback (Lean Theorems 4 & 5)"
      (check (s-tile-lang-champion-registry-sealed?) => #t)
      (let* ((reg     (create-s-tile-champion-registry 'test-reg))
             (spec176 (make-joint-decoder-arena-ascend-spec ub-cap-bytes: 180224))
             (spec64  (make-joint-decoder-arena-ascend-spec ub-cap-bytes: 65536))
             (b-rep   (evaluate-operator-candidate spec176 '()))
             ;; Small 64KiB-safe champion (rev 0)
             (c-small '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                        (topology . tri-core) (double-buffer . 1) (quant-prologue . q2_lm64)
                        (epilogue . silu-vrec-nr) (m-tile . 16) (n-tile . 64)))
             (r-small (evaluate-operator-candidate spec176 c-small))
             (a-small (crystallize-s-tile-lang-champion spec176 c-small r-small b-rep constraint-rev: 0))
             ;; Large 176KiB champion (rev 0, violates 64KiB UB!)
             (c-wide  '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                        (topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                        (epilogue . silu-vrec-nr) (m-tile . 64) (n-tile . 128)))
             (r-wide  (evaluate-operator-candidate spec176 c-wide))
             (a-wide  (crystallize-s-tile-lang-champion spec176 c-wide r-wide b-rep constraint-rev: 0))
             (gref    (lambda (al k) (cdr (assq k al)))))
        ;; Promote small -> then promote faster wide champion
        (check (gref (champion-registry-promote! reg spec176 a-small) 'admitted?) => #t)
        (check (gref (champion-registry-promote! reg spec176 a-wide) 'admitted?) => #t)
        (check (.@ (champion-registry-lookup reg 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
               => (.@ a-wide proto-name))
        ;; Red-team: tampered source artifact rejected fail-closed!
        (let ((tamp (.cc a-wide kernel-source: (string-append (.@ a-wide kernel-source) "/*x*/"))))
          (check (gref (champion-registry-promote! reg spec176 tamp) 'admitted?) => #f))
        ;; Theorem 5: Tighten UB 176 KiB -> 64 KiB! Wide champion auto-demoted to history & small champion restored!
        (let ((rev-res (champion-registry-revise-constraint! reg spec64 constraint-label: "ub-tighten-64kib")))
          (check (gref rev-res 'revised?) => #t)
          (check (gref rev-res 'constraint-rev) => 1)
          (check (gref rev-res 'active-retained?) => #f)
          (check (gref rev-res 'status) => 'rolled-back-to-admissible-history)
          (check (gref rev-res 'active-proto) => (.@ a-small proto-name))
          (check (gref rev-res 'demoted-proto) => (.@ a-wide proto-name))
          (check (.@ (champion-registry-lookup reg 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                 => (.@ a-small proto-name))
          ;; Theorem 4: Stale rev=0 promotion is strictly rejected when registry is at rev=1!
          (let ((stale (champion-registry-promote! reg spec64 a-small)))
            (check (gref stale 'admitted?) => #f)
            (check (gref stale 'reason) => 'stale-constraint-rev))
          ;; Snapshot JSON renders cleanly
          (check (and (string-contains (champion-registry-snapshot-json reg) "s-tile-lang-champion-registry-v1") #t) => #t))))

    (test-case "12. Turn-Quiescent Zero-Tear Champion Hot-Bind Coordinator (Lean Theorems 1 & 2)"
      (check (s-tile-lang-champion-hotbind-sealed?) => #t)
      (let* ((reg     (create-s-tile-champion-registry 'hotbind-pbt-reg))
             (spec176 (make-joint-decoder-arena-ascend-spec ub-cap-bytes: 180224))
             (spec64  (make-joint-decoder-arena-ascend-spec ub-cap-bytes: 65536))
             (b-rep   (evaluate-operator-candidate spec176 '()))
             (c-small '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                        (topology . tri-core) (double-buffer . 1) (quant-prologue . q2_lm64)
                        (epilogue . silu-vrec-nr) (m-tile . 16) (n-tile . 64)))
             (r-small (evaluate-operator-candidate spec176 c-small))
             (a-small (crystallize-s-tile-lang-champion spec176 c-small r-small b-rep constraint-rev: 0))
             (c-wide  '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                        (topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                        (epilogue . silu-vrec-nr) (m-tile . 64) (n-tile . 128)))
             (r-wide  (evaluate-operator-candidate spec176 c-wide))
             (a-wide  (crystallize-s-tile-lang-champion spec176 c-wide r-wide b-rep constraint-rev: 0))
             (gref    (lambda (al k) (cdr (assq k al))))
             (_p0     (champion-registry-promote! reg spec176 a-small))
             (disp    (create-quiescent-champion-dispatcher reg))
             ;; Start 2 overlapping in-flight inference turns pinning `a-small`
             (t1      (dispatcher-begin-turn! disp))
             (t2      (dispatcher-begin-turn! disp)))
        (check (.@ (dispatcher-turn-lookup t1 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
               => (.@ a-small proto-name))
        ;; Stage BOTH a wide promotion AND a 64KiB constraint revision MID-TURN!
        (let ((st1 (dispatcher-stage-promotion! disp spec176 a-wide))
              (st2 (dispatcher-stage-constraint-revision! disp spec64 constraint-label: "mid-turn-64kib")))
          (check (gref st1 'staged?) => #t)
          (check (gref st1 'committed?) => #f)
          (check (gref st2 'staged?) => #t)
          (check (gref st2 'committed?) => #f)
          ;; Theorem 1: ZERO torn reads! Both in-flight turns & live active snapshot STILL see `a-small`!
          (check (.@ (dispatcher-turn-lookup t1 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                 => (.@ a-small proto-name))
          (check (.@ (dispatcher-turn-lookup t2 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                 => (.@ a-small proto-name))
          (check (.@ (dispatcher-active-champion disp 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                 => (.@ a-small proto-name))
          ;; End turn 1 -> still 1 in flight, MUST NOT drain yet!
          (let ((e1 (dispatcher-end-turn! disp)))
            (check (gref e1 'quiescent-drained?) => #f)
            (check (gref e1 'remaining-in-flight) => 1))
          ;; Theorem 2: End turn 2 (`1 -> 0`) -> drains atomically!
          ;; FIFO replay: promotes `a-wide`, then 64KiB revision demotes `a-wide` & recovers `a-small` at `rev=1`!
          (let* ((e2 (dispatcher-end-turn! disp))
                 (st (dispatcher-status disp))
                 (t3 (dispatcher-begin-turn! disp)))
            (check (gref e2 'quiescent-drained?) => #t)
            (check (gref e2 'committed-ops) => 2)
            (check (gref st 'zero-tear-deferred-count) => 2)
            (check (champion-registry-constraint-rev reg 'STileJointDecoderArenaAscendSpec. 'ascend-npu) => 1)
            (check (.@ (dispatcher-turn-lookup t3 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                   => (.@ a-small proto-name))
            (check (fx> (dispatcher-turn-epoch t3) (dispatcher-turn-epoch t1)) => #t)
            (dispatcher-end-turn! disp)))))

    (test-case "13. Cold-Boot Crash-Atomic Disk Bundle Persistence & Tamper-Closed Reload (Lean Theorem 3)"
      (let* ((reg     (create-s-tile-champion-registry 'bundle-pbt-reg))
             (aspec   STileJointDecoderArenaAscendSpec.)
             (mspec   STileJointMetalTwoStageArenaSpec.)
             (ab      (evaluate-operator-candidate aspec '()))
             (ac      '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                        (topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                        (epilogue . exp2-poly) (m-tile . 64) (n-tile . 128)))
             (ar      (evaluate-operator-candidate aspec ac))
             (a-art   (crystallize-s-tile-lang-champion aspec ac ar ab))
             (mb      (evaluate-operator-candidate mspec '()))
             (mc      '((arena-mode . persistent-reg-arena) (silu-mode . exp2-clamped)
                        (vec-width . 2) (tg-size . 256) (weight-cache . global-w) (reduce-mode . warp-smem)))
             (mr      (evaluate-operator-candidate mspec mc))
             (m-art   (crystallize-s-tile-lang-champion mspec mc mr mb))
             (gref    (lambda (al k) (cdr (assq k al))))
             (bdir    "/tmp/kontinuum-b5-bundle-pbt"))
        (check (gref (champion-registry-promote! reg aspec a-art) 'admitted?) => #t)
        (check (gref (champion-registry-promote! reg mspec m-art) 'admitted?) => #t)
        ;; Persist both Ascend bare-CCE & LIVE Apple Metal 3 champions to disk bundle
        (let* ((pres (persist-champion-registry-bundle! reg bdir))
               (rres (reload-champion-registry-from-bundle! bdir (list aspec mspec))))
          (check (gref pres 'ok?) => #t)
          (check (gref pres 'slot-count) => 2)
          (check (gref rres 'ok?) => #t)
          (check (gref rres 'reloaded-count) => 2)
          (let* ((reg2 (gref rres 'registry))
                 (a2   (champion-registry-lookup reg2 (.@ aspec operator-name) (.@ aspec backend)))
                 (m2   (champion-registry-lookup reg2 (.@ mspec operator-name) (.@ mspec backend))))
            (check (string=? (.@ a2 certificate-digest) (.@ a-art certificate-digest)) => #t)
            (check (string=? (.@ a2 kernel-source-digest) (.@ a-art kernel-source-digest)) => #t)
            (check (string=? (.@ m2 certificate-digest) (.@ m-art certificate-digest)) => #t)
            (check (string=? (.@ m2 kernel-source-digest) (.@ m-art kernel-source-digest)) => #t))
          ;; Red-team 1: Tamper 1 byte of persisted `.ss` module -> MUST fail closed!
          (let* ((ss-path (string-append bdir "/STileJointDecoderArenaAscendSpec.__ascend-npu__r0.ss"))
                 (orig-ss (host-storage-read-file-string ss-path)))
            (host-storage-call-with-output-file ss-path
              (lambda (p) (display orig-ss p) (display ";;tamper\n" p)))
            (let ((bad1 (reload-champion-registry-from-bundle! bdir (list aspec mspec))))
              (check (gref bad1 'ok?) => #f)
              (check (gref bad1 'reason) => 'module-file-tampered))
            ;; Restore `.ss`, then Red-team 2: Tamper `bundle_digest` in `registry-bundle.json` -> MUST fail closed!
            (host-storage-call-with-output-file ss-path (lambda (p) (display orig-ss p)))
            (let* ((mpath (string-append bdir "/registry-bundle.json"))
                   (origm (host-storage-read-file-string mpath))
                   (bdig  (gref pres 'bundle-digest))
                   (badm  (let ((i (string-contains origm bdig)))
                            (string-append (substring origm 0 i)
                                           "deadbeef00000000"
                                           (substring origm (fx+ i (string-length bdig)) (string-length origm))))))
              (host-storage-call-with-output-file mpath (lambda (p) (display badm p)))
              (let ((bad2 (reload-champion-registry-from-bundle! bdir (list aspec mspec))))
                (check (gref bad2 'ok?) => #f)
                (check (gref bad2 'reason) => 'bundle-digest-tampered)))))))

    (test-case "14. Multi-Objective Pareto Dominance & Coupled 3-Factor Joint-Arena Escape (Lean Theorems 4 & 5)"
      (check (pareto-frontier-sealed?) => #t)
      (let* ((spec STileJointDecoderArenaAscendSpec.)
             (sess (create-opt-session spec))
             (base-us (OperatorEvalReport-latency-us (opt-session-baseline-report sess)))
             ;; 14a. Pareto structural collapse: `persistent-colored + l1-resident` at `n-tile=32`
             ;;      improves latency by only ~1.015x (< 1.05x scalar threshold), YET cuts launches 2->1
             ;;      AND eliminates 22.2% HBM traffic -> MUST be promoted via Pareto dominance!
             (rec1 (opt-step! sess
                     (make-opt-proposal 'pareto-test
                       '((arena-mode . persistent-colored) (handoff-tier . l1-resident))
                       "pareto-structural-collapse" "" #t)))
             ;; 14b. Frontier MUST emit domain-agnostic `'synergistic-three-factor` moves!
             (front (causal-optimizer-action-frontier sess max-moves: 12))
             (has-3f? (let lp ((ms front))
                        (cond ((null? ms) #f)
                              ((eq? (causal-frontier-move-move-kind (car ms)) 'synergistic-three-factor) #t)
                              (else (lp (cdr ms))))))
             ;; 14c. Coupled 3-factor arena leap unlocks >35x certified speedup with 1 launch!
             (rec2 (opt-step! sess
                     (make-opt-proposal 'pareto-test
                       '((topology . tri-core) (quant-prologue . q2_lm64) (n-tile . 128))
                       "coupled-3f-tri-q2-n128" "" #t)))
             (rec3 (opt-step! sess
                     (make-opt-proposal 'pareto-test
                       '((double-buffer . 2) (epilogue . exp2-poly) (m-tile . 64))
                       "coupled-3f-db2-exp2-m64" "" #t)))
             (pf   (pareto-session-frontier-summary sess))
             (ch-r (opt-session-incumbent-report sess))
             (sp   (fl/ (exact->inexact base-us) (exact->inexact (OperatorEvalReport-latency-us ch-r)))))
        (check (opt-step-record-promoted? rec1) => #t)
        (check has-3f? => #t)
        (check (opt-step-record-promoted? rec2) => #t)
        (check (opt-step-record-promoted? rec3) => #t)
        (check (OperatorEvalReport-launch-count ch-r) => 1)
        (check (fl> sp 30.0) => #t)
        (check (cdr (assq 'incumbent-on-frontier? pf)) => #t)
        (check (fx>= (cdr (assq 'frontier-size pf)) 1) => #t)))

    (test-case "15. Runtime Telemetry Circuit-Breaker, Zero-Tear Rollback & Permanent Quarantine (Lean Theorem 3)"
      (let* ((reg   (create-s-tile-champion-registry 'circuit-breaker-pbt-reg))
             (spec  STileJointDecoderArenaAscendSpec.)
             (b-rep (evaluate-operator-candidate spec '()))
             (c-s   '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                      (topology . tri-core) (double-buffer . 1) (quant-prologue . q2_lm64)
                      (epilogue . silu-vrec-nr) (m-tile . 16) (n-tile . 64)))
             (a-s   (crystallize-s-tile-lang-champion spec c-s (evaluate-operator-candidate spec c-s) b-rep))
             (c-w   '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                      (topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                      (epilogue . exp2-poly) (m-tile . 64) (n-tile . 128)))
             (a-w   (crystallize-s-tile-lang-champion spec c-w (evaluate-operator-candidate spec c-w) b-rep))
             (gref  (lambda (al k) (cdr (assq k al))))
             (_p1   (champion-registry-promote! reg spec a-s))
             (_p2   (champion-registry-promote! reg spec a-w))
             (disp  (create-quiescent-champion-dispatcher reg))
             (t1    (dispatcher-begin-turn! disp))
             (t2    (dispatcher-begin-turn! disp)))
        ;; Healthy telemetry does NOT trip circuit breaker
        (let ((ok-res (dispatcher-record-turn-telemetry!
                        disp 'STileJointDecoderArenaAscendSpec. 'ascend-npu 125.0
                        parity-ok?: #t nan-inf-count: 0)))
          (check (gref ok-res 'tripped?) => #f)
          (check (gref ok-res 'reason) => 'healthy))
        ;; Mid-turn NaN/Inf anomaly on `a-w` -> quarantined immediately, rollback deferred!
        (let ((trip1 (dispatcher-record-turn-telemetry!
                       disp 'STileJointDecoderArenaAscendSpec. 'ascend-npu 130.0
                       parity-ok?: #t nan-inf-count: 2)))
          (check (gref trip1 'tripped?) => #t)
          (check (gref trip1 'staged?) => #t)
          (check (gref trip1 'committed?) => #f)
          (check (gref trip1 'reason) => 'runtime-nan-inf-anomaly)
          (check (dispatcher-quarantined? disp (.@ a-w kernel-source-digest)) => #t)
          ;; Zero torn reads: BOTH in-flight turns & live active snapshot still see `a-w`!
          (check (.@ (dispatcher-turn-lookup t1 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                 => (.@ a-w proto-name))
          (check (.@ (dispatcher-turn-lookup t2 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                 => (.@ a-w proto-name))
          (check (.@ (dispatcher-active-champion disp 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                 => (.@ a-w proto-name))
          ;; Drain turn 1 -> still 1 in flight, must not drain yet
          (check (gref (dispatcher-end-turn! disp) 'quiescent-drained?) => #f)
          ;; Drain turn 2 -> quiescent atomic rollback to verified non-quarantined `a-s`!
          (let ((e2 (dispatcher-end-turn! disp)))
            (check (gref e2 'quiescent-drained?) => #t)
            (check (.@ (dispatcher-active-champion disp 'STileJointDecoderArenaAscendSpec. 'ascend-npu) proto-name)
                   => (.@ a-s proto-name)))
          ;; Fail-closed re-promotion ban: `a-w` CANNOT be re-promoted once quarantined!
          (let ((reprom (dispatcher-stage-promotion! disp spec a-w)))
            (check (gref reprom 'staged?) => #f)
            (check (gref reprom 'committed?) => #f)
            (check (gref reprom 'reason) => 'champion-quarantined))
          ;; Quiescent parity breach on `a-s` -> immediate atomic fallback to `#f` baseline
          (let* ((trip2 (dispatcher-record-turn-telemetry!
                          disp 'STileJointDecoderArenaAscendSpec. 'ascend-npu 180.0
                          parity-ok?: #f nan-inf-count: 0))
                 (st    (dispatcher-status disp)))
            (check (gref trip2 'tripped?) => #t)
            (check (gref trip2 'committed?) => #t)
            (check (gref trip2 'status) => 'fallback-baseline)
            (check (dispatcher-active-champion disp 'STileJointDecoderArenaAscendSpec. 'ascend-npu) => #f)
            (check (gref st 'quarantined-count) => 2)
            (check (gref st 'circuit-breaker-trips) => 2)))))

    (test-case "16. Bottleneck-Conditioned Synergy Avoids Metal 3 smem-w Trap (Lean Theorems 1 & 2)"
      (let* ((spec    STileJointMetalTwoStageArenaSpec.)
             (sess    (create-opt-session spec))
             (base-us (OperatorEvalReport-latency-us (opt-session-baseline-report sess)))
             (front   (causal-optimizer-action-frontier sess max-moves: 12))
             (m3      (let lp ((ms front))
                        (cond ((null? ms) #f)
                              ((eq? (causal-frontier-move-move-kind (car ms)) 'synergistic-three-factor)
                               (car ms))
                              (else (lp (cdr ms)))))))
        (check (and m3 #t) => #t)
        ;; First bottleneck-conditioned 3-factor Metal 3 move MUST NOT force `weight-cache=smem-w`!
        (check (assq 'weight-cache (causal-frontier-move-overrides m3)) => #f)
        (let* ((rec (opt-step! sess
                      (make-opt-proposal 'b6-metal3-test
                        (causal-frontier-move-overrides m3)
                        "bottleneck-conditioned-metal3-3f" "" #t)))
               (rep (opt-step-record-report rec))
               (sp  (fl/ (exact->inexact base-us) (exact->inexact (OperatorEvalReport-latency-us rep)))))
          (check (opt-step-record-promoted? rec) => #t)
          (check (OperatorEvalReport-parity-ok? rep) => #t)
          (check (OperatorEvalReport-launch-count rep) => 1)
          (check (fl> sp 1.50) => #t))))

    (test-case "17. Attribution Composite & Non-Downgrading Multi-Round Ascend Convergence (Lean Theorems 1 & 4)"
      (let* ((spec    STileJointDecoderArenaAscendSpec.)
             (sess    (create-opt-session spec))
             (base-us (OperatorEvalReport-latency-us (opt-session-baseline-report sess)))
             (f0      (causal-optimizer-action-frontier sess max-moves: 12))
             (has-c0? (let lp ((ms f0))
                        (cond ((null? ms) #f)
                              ((eq? (causal-frontier-move-move-kind (car ms)) 'attribution-synthesized) #t)
                              (else (lp (cdr ms))))))
             (m0      (let lp ((ms f0))
                        (cond ((null? ms) #f)
                              ((eq? (causal-frontier-move-move-kind (car ms)) 'synergistic-three-factor) (car ms))
                              (else (lp (cdr ms)))))))
        (check has-c0? => #t)
        (check (and m0 #t) => #t)
        ;; Round 1: Apply frontier's first 3-factor move (`persistent-colored + l1-resident + n-tile=128`)
        (let ((r1 (opt-step! sess (make-opt-proposal 'b6-ascend-r1 (causal-frontier-move-overrides m0) "r1" "" #t))))
          (check (opt-step-record-promoted? r1) => #t)
          ;; Round 2 frontier MUST NOT downgrade already-promoted `arena-mode` or `handoff-tier`!
          (let* ((f1 (causal-optimizer-action-frontier sess max-moves: 12))
                 (m1 (let lp ((ms f1))
                       (cond ((null? ms) #f)
                             ((eq? (causal-frontier-move-move-kind (car ms)) 'synergistic-three-factor) (car ms))
                             (else (lp (cdr ms)))))))
            (check (and m1 #t) => #t)
            (check (assq 'arena-mode (causal-frontier-move-overrides m1)) => #f)
            (check (assq 'handoff-tier (causal-frontier-move-overrides m1)) => #f)
            (let* ((r2 (opt-step! sess (make-opt-proposal 'b6-ascend-r2 (causal-frontier-move-overrides m1) "r2" "" #t)))
                   (f2 (causal-optimizer-action-frontier sess max-moves: 12))
                   (m2 (let lp ((ms f2))
                         (cond ((null? ms) #f)
                               ((memq (causal-frontier-move-move-kind (car ms))
                                      '(attribution-synthesized synergistic-three-factor))
                                (car ms))
                               (else (lp (cdr ms))))))
                   (r3 (and m2 (opt-step! sess (make-opt-proposal 'b6-ascend-r3
                                                 (causal-frontier-move-overrides m2) "r3" "" #t))))
                   (inc-us (OperatorEvalReport-latency-us (opt-session-incumbent-report sess)))
                   (sp     (fl/ (exact->inexact base-us) (exact->inexact inc-us))))
              (check (opt-step-record-promoted? r2) => #t)
              (check (and r3 (opt-step-record-promoted? r3)) => #t)
              ;; 3 automatic frontier-selected moves hit > 30x certified speedup (`120.62 us`)!
              (check (fl> sp 30.0) => #t))))))

    (test-case "18. Agentic-AI-Lab Epistemic Graph Loop Halting & Bitemporal Selective Reopen (Lean Theorems 1–4)"
      (check (graph-loop-projection-sealed?) => #t)
      (let* ((spec176 (make-joint-decoder-arena-ascend-spec ub-cap-bytes: 180224))
             (spec64  (make-joint-decoder-arena-ascend-spec ub-cap-bytes: 65536))
             (sess    (create-opt-session spec176)))
        ;; 18a. Deterministic-First + Obligation-Discharged halts scientifically with 0 oracle calls!
        (let-values (((_s1 rcpt1 _sum1)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 10.0
                        deterministic-first?: #t
                        safety-fuse-cap: 20)))
          (check (.@ rcpt1 converged?) => #t)
          (check (.@ rcpt1 halt-decision) => 'obligation-discharged)
          (check (fx= (.@ rcpt1 oracle-steps) 0) => #t)
          (check (fx>= (.@ rcpt1 deterministic-steps) 1) => #t)
          (check (fx< (.@ rcpt1 total-steps) 10) => #t)
          ;; 18b. Clean bitemporal mutation on unrelated subject MUST NOT reopen!
          (let-values (((reop-clean? _st-c _cone-c)
                        (opt-reopen-graph-loop-on-perturbation!
                          rcpt1 sess spec176 '("ascend-ub-cap") "unrelated-subject" 5 10)))
            (check reop-clean? => #f))
          ;; 18c. Dirty bitemporal mutation tightening UB 176KiB -> 64KiB MUST selectively reopen!
          (let-values (((reop-dirty? st-reop _cone-d)
                        (opt-reopen-graph-loop-on-perturbation!
                          rcpt1 sess spec64 '("ascend-ub-cap") "ascend-ub-cap" 5 20
                          constraint-label: "bitemporal-ub-64kib"
                          target-speedup: 3.0
                          deterministic-first?: #t)))
            (check reop-dirty? => #t)
            (check (.@ st-reop perturbation-epoch) => 1)
            (check (.@ st-reop reopen-count) => 1)
            (let-values (((_s2 rcpt2 _sum2)
                          (opt-run-epistemic-graph-loop!
                            sess KernelFactorGuidedOptimizer.
                            target-speedup: 3.0
                            deterministic-first?: #t
                            safety-fuse-cap: 20
                            initial-state: st-reop)))
              (check (.@ rcpt2 converged?) => #t)
              (check (.@ rcpt2 halt-decision) => 'obligation-discharged)
              (check (fx= (.@ rcpt2 reopen-count) 1) => #t)
              ;; 18d. Agentic-AI-Lab OrgContextSession Two-Zone KV-Prefix invariance + Circuit-Breaker reopen!
              (let-values (((_os1 pkt1) (opt-session->lab-turn-packet sess target-speedup: 3.0))
                           ((reop-cb? st-cb imp-cb _cone-cb)
                            (opt-reopen-graph-loop-on-circuit-breaker!
                              rcpt2 sess (opt-session-incumbent-config sess) 20 30 target-speedup: 3.0))
                           ((_os2 pkt2) (opt-session->lab-turn-packet sess target-speedup: 3.0)))
                (check (string? (.@ pkt1 zone1-prefix-digest)) => #t)
                (check (string=? (.@ pkt1 zone1-prefix-digest) (.@ pkt2 zone1-prefix-digest)) => #t)
                (check reop-cb? => #t)
                (check (and (member "ev-goal-certified" (.@ imp-cb affected-node-ids)) #t) => #t)
                (check (.@ st-cb reopen-count) => 2)))))))))
