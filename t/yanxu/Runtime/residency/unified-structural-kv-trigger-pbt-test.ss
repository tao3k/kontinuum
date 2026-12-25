;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu Red-Blue Adversarial PBT Suite: Unified 5-Mode Structural KV Trigger
;;; Cascade (Org AST + C4 + DReD + EMUU-KV + Six-Law OOPP Uniform Geometry
;;; Coexistence + Cross-Experiment Shared Stratum-0 Anchor).
;;;
;;; Verifies ALL 6 Lean 4 Theorems in
;;; `dev/proofs/lean/Runtime/UnifiedStructuralKvTriggerSafety.lean`.

(import :std/test
        (only-in :std/list/list filter)
        (only-in :clan/poo/object .@ object? object-slot-assigned? compute-precedence-list!)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/runtime/inference-context/system
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
        :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/structural-kv-trigger
        :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/org-layer-slab-actuator
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-superwave-specs
        :tao3k/kontinuum/reasoning/evolution/optimizer)

(export unified-structural-kv-trigger-pbt-test)

(def (%wire-turns pairs) => :string
  (let ((p1 (string (integer->char 1))) (p2 (string (integer->char 2))))
    (apply string-append
           (map (lambda (kv) (string-append p1 (car kv) p2 (cdr kv))) pairs))))

(def unified-structural-kv-trigger-pbt-test
  (test-suite "Unified 5-Mode Structural KV Trigger & Six-Law OOPP Coexistence PBT"

    (test-case "1. Theorem 1: Cascade precedence & non-regression (Mode 0 vs Mode 1A/2/3 vs EMKV2 vs Cold)"
      ;; Mode 0 wins on ties (zero blit cost!)
      (let-values (((m sv) (structural-kv-select-cascade-mode 300 300 300 #t #t 'mode-2-reorder)))
        (check m => 'mode-0-prefix)
        (check sv => 300))
      ;; Mode 2 non-prefix beats Mode 0 strictly
      (let-values (((m sv) (structural-kv-select-cascade-mode 120 480 200 #t #t 'mode-2-reorder)))
        (check m => 'mode-2-reorder)
        (check sv => 480))
      ;; Inadmissible structural falls back cleanly to EMKV2 slab if it beats Mode 0
      (let-values (((m sv) (structural-kv-select-cascade-mode 64 500 256 #f #t 'mode-1a-star)))
        (check m => 'emkv2-slab)
        (check sv => 256))
      ;; Both inadmissible -> preserves Mode 0 (never < liveLcp)
      (let-values (((m sv) (structural-kv-select-cascade-mode 180 500 400 #f #f 'mode-3-diff)))
        (check m => 'mode-0-prefix)
        (check sv => 180))
      ;; All zero -> cold-prefill
      (let-values (((m sv) (structural-kv-select-cascade-mode 0 0 0 #f #f 'mode-1a-star)))
        (check m => 'cold-prefill)
        (check sv => 0)))

    (test-case "2. Theorems 2 & 3 ([RED-NEG 72]): Tenant/Anchor isolation & GDN non-commutative fail-closed"
      ;; Matching tenant + anchor + content + pure Attention reordered -> Mode 2 ADMITTED
      (check (structural-kv-admit-section-hit?
               'strict-bit-zero-ulp 7 7 "anc-1" "anc-1" "dig-A" "dig-A" #f #f #t)
             => #t)
      ;; RED-NEG: Cross-tenant leak strictly rejected
      (check (structural-kv-admit-section-hit?
               'strict-bit-zero-ulp 7 8 "anc-1" "anc-1" "dig-A" "dig-A" #f #f #f)
             => #f)
      ;; RED-NEG: Cross-anchor leak strictly rejected
      (check (structural-kv-admit-section-hit?
               'strict-bit-zero-ulp 7 7 "anc-1" "anc-2" "dig-A" "dig-A" #f #f #f)
             => #f)
      ;; RED-NEG: DReD invalidated slab strictly rejected
      (check (structural-kv-admit-section-hit?
               'strict-bit-zero-ulp 7 7 "anc-1" "anc-1" "dig-A" "dig-A" #t #f #f)
             => #f)
      ;; RED-NEG 72: Hybrid GDN reordered siblings under strict-bit-zero-ulp strictly rejected
      (check (structural-kv-admit-section-hit?
               'strict-bit-zero-ulp 7 7 "anc-1" "anc-1" "dig-A" "dig-A" #f #t #t)
             => #f)
      ;; Non-reordered GDN section admitted
      (check (structural-kv-admit-section-hit?
               'strict-bit-zero-ulp 7 7 "anc-1" "anc-1" "dig-A" "dig-A" #f #t #f)
             => #t))

    (test-case "3. Theorem 4 ([RED-NEG 96]): SWA arbitrary-offset guard vs origin-aligned EMKV2 anchor"
      ;; Pure Global (swa-win = 0): non-origin section mount admitted up to kv-cap
      (check (structural-kv-mount-geometry-admissible? 256 512 2048 8192 0) => #t)
      ;; SWA (swa-win = 1024): non-origin section mount admitted when total <= 1024
      (check (structural-kv-mount-geometry-admissible? 256 256 960 8192 1024) => #t)
      ;; RED-NEG 96: SWA non-origin section mount REJECTED when total > 1024
      (check (structural-kv-mount-geometry-admissible? 256 256 1500 8192 1024) => #f)
      ;; Origin-aligned Stratum-0 EMKV2 anchor (dst-pos = 0): ADMITTED even when len > swa-win!
      (check (structural-kv-mount-geometry-admissible? 0 2048 2048 8192 1024) => #t))

    (test-case "4. Theorem 5: Mode 3 DReD O(blast_radius) invalidates edited+dependents, preserves orthogonal sibling"
      (let* ((pool (create-structural-kv-pool))
             (mk-dummy-slab (lambda (n) (make-ics-emmu-kv-slab n 0 1024 '() #t)))
             (e-anc (make-structural-section-slab-entry -1 1 "ANC" "A0" "d0" "r0" #t '(1 2) 2 (mk-dummy-slab 2) 1024 #f 1))
             (e-a   (make-structural-section-slab-entry -1 1 "ANC" "S_A" "dA" "rA_v1" #f '(3 4) 2 (mk-dummy-slab 2) 1024 #f 2))
             (e-b   (make-structural-section-slab-entry -1 1 "ANC" "S_B" "dB" "rB_v1" #f '(5 6) 2 (mk-dummy-slab 2) 1024 #f 3))
             (e-c   (make-structural-section-slab-entry -1 1 "ANC" "S_C" "dC" "rC_v1" #f '(7 8) 2 (mk-dummy-slab 2) 1024 #f 4)))
        (set! (structural-kv-pool-section-slabs pool) (list e-anc e-a e-b e-c))
        (set! (structural-kv-pool-gpu-slab-bytes pool) 4096)
        ;; Incoming doc edits S_A (rA_v1 -> rA_v2); S_C depends on S_A; S_B is orthogonal!
        (let* ((s-a2 (make-ics-org-element-section-spec "S_A" "t.org" "A" 1 1 1 '() '() 'L3 #f 0 10 "dA2" "rA_v2" "* A v2\n"))
               (s-b  (make-ics-org-element-section-spec "S_B" "t.org" "B" 1 1 2 '() '() 'L3 #f 10 20 "dB" "rB_v1" "* B\n"))
               (s-c  (make-ics-org-element-section-spec "S_C" "t.org" "C" 1 1 3 '("S_A") '() 'L3 #f 20 30 "dC" "rC_v1" "* C\n"))
               (edges '(("S_A" . "S_C")))
               (inv  (structural-kv-pool-dred-invalidate! pool #f 1 "ANC" (list s-a2 s-b s-c) edges))
               (rem  (map structural-section-slab-entry-section-id (structural-kv-pool-section-slabs pool))))
          ;; Exactly S_A and dependent S_C invalidated (2); A0 and orthogonal sibling S_B preserved!
          (check inv => 2)
          (check (pair? (member "A0" rem)) => #t)
          (check (pair? (member "S_B" rem)) => #t)
          (check (member "S_A" rem) => #f)
          (check (member "S_C" rem) => #f))
        (structural-kv-pool-close! pool #f)))

    (test-case "5. Theorem 6 (SL-3/SL-4): Six-Law OOPP Uniform Geometry Coexistence"
      ;; Strict track NEVER compacts even when oopp-enabled? = #t and n-pids > cap
      (check (structural-kv-live-oopp-compaction-admitted? #t 'strict-bit-zero-ulp #f 16384 8192) => #f)
      ;; Reusable slab capture NEVER compacts even under measure-conserving-splice
      (check (structural-kv-live-oopp-compaction-admitted? #t 'measure-conserving-splice #t 16384 8192) => #f)
      ;; Standard multi-turn window (<= 8192 tokens) stays uniform & reusable
      (check (structural-kv-live-oopp-compaction-admitted? #t 'measure-conserving-splice #f 3200 8192) => #f)
      ;; Massive ephemeral overflow (> 8192) under measure-conserving-splice admits OOPP compaction
      (check (structural-kv-live-oopp-compaction-admitted? #t 'measure-conserving-splice #f 12000 8192) => #t)
      ;; Pillar 8A: Plain-Chat vs Structural-Org Six-Law OOPP Separation
      ;; Org turns (`has-org = #t`) preserve exact Theorem 6 uniform reuse up to 8192
      (check (structural-kv-turn-uniform-oopp-guard? #t #t 'strict-bit-zero-ulp 2677) => #t)
      (check (structural-kv-turn-uniform-oopp-guard? #t #t 'measure-conserving-splice 3200) => #t)
      (check (structural-kv-turn-uniform-oopp-guard? #t #t 'measure-conserving-splice 12000) => #f)
      ;; Short/medium plain non-Org chat (`<= 1024`) stays uniform for Mode-0 prefix reuse
      (check (structural-kv-turn-uniform-oopp-guard? #f #t 'strict-bit-zero-ulp 52) => #t)
      (check (structural-kv-turn-uniform-oopp-guard? #f #t 'strict-bit-zero-ulp 1024) => #t)
      ;; Long plain non-Org chat (`> 1024`, e.g. 2677t) unlocks native Star-Causal OOPP!
      (check (structural-kv-turn-uniform-oopp-guard? #f #t 'strict-bit-zero-ulp 2677) => #f)
      ;; OOPP disabled fails closed to uniform regardless of prompt length
      (check (structural-kv-turn-uniform-oopp-guard? #f #f 'strict-bit-zero-ulp 2677) => #t))

    (test-case "6. Structural Turn Envelope C4 Reorder Detection + Cross-Experiment Shared Stratum-0 Anchor"
      (let* ((doc-ab (string-append
                       "* Anchor\n:PROPERTIES:\n:ID: A0\n:EMUU_STRATUM: 0\n:C4_RANK: 0\n:END:\nShared domain rules.\n"
                       "* Sec A\n:PROPERTIES:\n:ID: S_A\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\nAlpha payload.\n"
                       "* Sec B\n:PROPERTIES:\n:ID: S_B\n:EMUU_STRATUM: 1\n:C4_RANK: 2\n:END:\nBeta payload.\n"))
             (doc-ba (string-append
                       "* Anchor\n:PROPERTIES:\n:ID: A0\n:EMUU_STRATUM: 0\n:C4_RANK: 0\n:END:\nShared domain rules.\n"
                       "* Sec B\n:PROPERTIES:\n:ID: S_B\n:EMUU_STRATUM: 1\n:C4_RANK: 2\n:END:\nBeta payload.\n"
                       "* Sec A\n:PROPERTIES:\n:ID: S_A\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\nAlpha payload.\n"))
             (env-ab (ics-build-structural-turn-envelope (%wire-turns (list (cons "user" doc-ab)))))
             (env-ba (ics-build-structural-turn-envelope (%wire-turns (list (cons "user" doc-ba))))))
        (check (ics-resolved-turn-envelope-has-org-structure? env-ab) => #t)
        (check (ics-resolved-turn-envelope-reordered? env-ab) => #f)
        (check (ics-resolved-turn-envelope-reordered? env-ba) => #t)
        (check (ics-resolved-turn-envelope-anchor-digest env-ab)
               => (ics-resolved-turn-envelope-anchor-digest env-ba))
        ;; Canonical C4 order matches identically across [A, B] and [B, A]!
        (check (map ics-org-element-section-spec-id (ics-resolved-turn-envelope-canonical-sections env-ab))
               => (map ics-org-element-section-spec-id (ics-resolved-turn-envelope-canonical-sections env-ba)))
        ;; Cross-experiment shared Stratum-0 Domain Anchor across 3 DIFFERENT operator specs!
        (let* ((prop  IcsStructuralContextSuperwaveOptimizer.)
               (s1    (create-opt-session STileGdnChunkWyAscendSpec.))
               (s2    (create-opt-session STilePersistentLayerSuperwaveSpec.))
               (s3    (create-opt-session STileMlaAbsorbedAscendSpec.))
               (m1    (optimizer-build-messages prop s1))
               (m2    (optimizer-build-messages prop s2))
               (m3    (optimizer-build-messages prop s3))
               (e1    (ics-build-structural-turn-envelope
                        (%wire-turns (list (cons "system" (hash-get (car m1) "content"))
                                           (cons "user"   (hash-get (cadr m1) "content"))))))
               (e2    (ics-build-structural-turn-envelope
                        (%wire-turns (list (cons "system" (hash-get (car m2) "content"))
                                           (cons "user"   (hash-get (cadr m2) "content"))))))
               (e3    (ics-build-structural-turn-envelope
                        (%wire-turns (list (cons "system" (hash-get (car m3) "content"))
                                           (cons "user"   (hash-get (cadr m3) "content")))))))
          (check (ics-resolved-turn-envelope-has-org-structure? e1) => #t)
          (check (ics-resolved-turn-envelope-anchor-digest e1) => (ics-resolved-turn-envelope-anchor-digest e2))
          (check (ics-resolved-turn-envelope-anchor-digest e2) => (ics-resolved-turn-envelope-anchor-digest e3))
          (check (ics-resolved-turn-envelope-anchor-prefix-wire e1) => (ics-resolved-turn-envelope-anchor-prefix-wire e2))
          (check (ics-resolved-turn-envelope-anchor-prefix-wire e2) => (ics-resolved-turn-envelope-anchor-prefix-wire e3)))))

    (test-case "7. Theorem 7 (90%+ Common Case): Plain Org Program as Native `:clan/poo` C4 Object Layers (P1..P4 hit on P5 edit; P1 hit + O(1) eviction on P2 edit)"
      (let* ((p1 "* Program Overview\nParagraph 1 defines the C4 precedence list and zero-ULP contract for Kontinuum.\n")
             (p2 "** Module 2: Memory Layout\nParagraph 2 specifies 32B DMA alignment and 512B fractal cube alignment.\n")
             (p2-edit "** Module 2: Memory Layout\nParagraph 2 specifies 64B DMA alignment and 1024B fractal cube alignment.\n")
             (p3 "** Module 3: Pipe Scheduler\nParagraph 3 runs deterministic ping-pong double buffering across 5 hardware pipes.\n")
             (p4 "** Module 4: Static Verifier\nParagraph 4 proves linear SetFlag/WaitFlag token conservation with zero deadlocks.\n")
             (p5 "** Module 5: Codegen Tail\nParagraph 5 emits bare-CCE instructions with factor=4 and tile=16.\n")
             (p5-edit "** Module 5: Codegen Tail\nParagraph 5 emits bare-CCE instructions with factor=8 and tile=32.\n")
             (env-orig (ics-build-structural-turn-envelope (%wire-turns (list (cons "user" (string-append p1 p2 p3 p4 p5))))))
             (env-p5   (ics-build-structural-turn-envelope (%wire-turns (list (cons "user" (string-append p1 p2 p3 p4 p5-edit))))))
             (env-p2   (ics-build-structural-turn-envelope (%wire-turns (list (cons "user" (string-append p1 p2-edit p3 p4 p5))))))
             (top-orig (ics-resolved-turn-envelope-top-org-layer env-orig))
             (l-orig   (org-layer-precedence-chain top-orig))
             (l-p5     (org-layer-precedence-chain (ics-resolved-turn-envelope-top-org-layer env-p5)))
             (l-p2     (org-layer-precedence-chain (ics-resolved-turn-envelope-top-org-layer env-p2))))
        ;; Plain Org (ZERO `:EMUU_STRATUM:` drawers!) composes into native `:clan/poo` C4 Object Layers!
        (check (ics-resolved-turn-envelope-has-org-c4-layers? env-orig) => #t)
        (check (object? top-orig) => #t)
        ;; Native `:clan/poo` `compute-precedence-list!` yields `[L_4, L_3, L_2, L_1, L_0, Root]` (6 objects -> 5 Org layers)!
        (check (length (compute-precedence-list! top-orig)) => 6)
        (check (length l-orig) => 5)
        ;; Lazy evaluation proof: final layer's `prefix-wire` is NOT materialized until explicitly touched!
        (check (object-slot-assigned? top-orig 'prefix-wire) => #f)
        ;; When P5 edits a few words: C4 layer digests of P1, P2, P3, P4 match 100%, P5 strictly differs!
        (do ((i 0 (fx+ i 1))) ((fx>= i 4))
          (check (.@ (list-ref l-orig i) layer-digest)
                 => (.@ (list-ref l-p5 i) layer-digest)))
        (check (not (string=? (.@ (list-ref l-orig 4) layer-digest)
                              (.@ (list-ref l-p5 4) layer-digest)))
               => #t)
        ;; When P2 edits a few words: P1 matches 100%, P2..P5 strictly differ (0 stale P2 pollution)!
        (check (.@ (list-ref l-orig 0) layer-digest)
               => (.@ (list-ref l-p2 0) layer-digest))
        (check (not (string=? (.@ (list-ref l-orig 1) layer-digest)
                              (.@ (list-ref l-p2 1) layer-digest)))
               => #t)
        ;; Checkpoint selection picks ALL 4 prefix C4 layers `[L_0, L_1, L_2, L_3]` for a 5-layer program!
        (check (length (org-layer-select-checkpoints top-orig)) => 4)
        ;; Surgical O(1) eviction removes stale P2..P4 checkpoints when P2 is edited while preserving P1!
        (let* ((pool (create-structural-kv-pool))
               (ttag (ics-resolved-turn-envelope-tenant-tag env-orig))
               (dkey (ics-resolved-turn-envelope-doc-key env-orig))
               (e1 (make-structural-anchor-emkv2-entry ttag (.@ (list-ref l-orig 0) layer-digest) '(1 2 3) 3 (make-u8vector 16 0) 16 1 dkey))
               (e2 (make-structural-anchor-emkv2-entry ttag (.@ (list-ref l-orig 1) layer-digest) '(1 2 3 4 5) 5 (make-u8vector 16 0) 16 2 dkey))
               (e3 (make-structural-anchor-emkv2-entry ttag (.@ (list-ref l-orig 2) layer-digest) '(1 2 3 4 5 6 7) 7 (make-u8vector 16 0) 16 3 dkey))
               (esib (make-structural-anchor-emkv2-entry ttag "sibling-op-b-digest" '(1 2 3 44 55) 5 (make-u8vector 16 0) 16 4 "OPT:SPEC:sibling-op-b")))
          (set! (structural-kv-pool-anchor-emkv2s pool) (list e1 e2 e3 esib))
          (set! (structural-kv-pool-host-anchor-bytes pool) 64)
          ;; P2 edited in SAME doc-key -> stale e2, e3 evicted (2), P1 AND sibling-op-b branch preserved (2)!
          (check (org-layer-evict-superseded-slabs! pool ttag l-p2 3 '(1 2 3 99 100 101) dkey) => 2)
          (check (length (structural-kv-pool-anchor-emkv2s pool)) => 2)
          (check (structural-kv-pool-host-anchor-bytes pool) => 32)
          ;; Theorem 15: Live-GPU `mode-0-prefix` rewind wrapper (`org-layer-evict-superseded-on-live-prefix!`):
          ;; (a) Monotone append (`live-lcp = 7 >= 5, 7`) triggers ZERO spurious evictions (`0`),
          ;; (b) Rewind on P2 edit (`live-lcp = 3`) surgically evicts `e2, e3` (`2`), updates
          ;;     `last-dred-inv = 2`, and preserves both `e1` and sibling operator `esib`!
          (set! (structural-kv-pool-anchor-emkv2s pool) (list e1 e2 e3 esib))
          (set! (structural-kv-pool-host-anchor-bytes pool) 64)
          (check (org-layer-evict-superseded-on-live-prefix! pool env-orig '(1 2 3 4 5 6 7 8 9) 7) => 0)
          (check (length (structural-kv-pool-anchor-emkv2s pool)) => 4)
          (let ((evc (org-layer-evict-superseded-on-live-prefix! pool env-p2 '(1 2 3 99 100 101) 3)))
            (check evc => 2)
            (structural-kv-pool-record-hit-mode! pool 'mode-0-prefix 0.0 evc)
            (check (structural-kv-pool-last-dred-inv pool) => 2)
            (check (length (structural-kv-pool-anchor-emkv2s pool)) => 2)
            (check (structural-kv-pool-host-anchor-bytes pool) => 32))
          (structural-kv-pool-close! pool #f))))

    (test-case "8. High-Complexity Coupled 8-Axis & 7-Axis Operator Specs + Multi-Turn Evolution POO C4 Object Layers"
      (let* ((prop  IcsStructuralContextSuperwaveOptimizer.)
             (s-gemm (create-opt-session STileCoupledQuantRingGemmAscendSpec.))
             (s-mla  (create-opt-session STileCoupledMlaSwaFlashAscendSpec.))
             ;; Real SRAM overflow cliff check: large tiles + db=2 + naive-flat MUST be rejected by real SRAM auditor!
             (bad-cfg '((topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                        (epilogue . silu-vrec-nr) (m-tile . 128) (n-tile . 128) (k-tile . 64)
                        (sram-lifetime . naive-flat)))
             (bad-rep (evaluate-operator-candidate STileCoupledQuantRingGemmAscendSpec. bad-cfg))
             ;; Synergistic feasible high-performance schedule with interval-graph UB reuse MUST pass & crush baseline!
             (good-cfg '((topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                         (epilogue . silu-vrec-nr) (m-tile . 64) (n-tile . 128) (k-tile . 64)
                         (sram-lifetime . interval-graph)))
             (good-rep (evaluate-operator-candidate STileCoupledQuantRingGemmAscendSpec. good-cfg))
             (base-rep (opt-session-baseline-report s-gemm)))
        ;; Verify real hardware SRAM cliff rejection + real speedup!
        (check (OperatorEvalReport-audit-ok? bad-rep) => #f)
        (check (OperatorEvalReport-audit-ok? good-rep) => #t)
        (check (< (OperatorEvalReport-latency-us good-rep)
                  (* 0.5 (OperatorEvalReport-latency-us base-rep)))
               => #t)
        ;; Verify Causal Action Frontier exposes BOTH single-factor moves AND synergistic 2-factor moves on 8-axis spec!
        (let ((front (causal-optimizer-action-frontier s-gemm max-moves: 12)))
          (check (length front) => 12)
          (check (pair? (filter (lambda (m) (eq? (causal-frontier-move-move-kind m) 'synergistic-two-factor)) front))
                 => #t))
        ;; Verify Native `:clan/poo` C4 Object Layers across DIFFERENT operators & multi-turn Evolution rounds!
        (let-values (((env-g0 lays-g0) (ics-structural-feed-c4-layer-stack prop s-gemm))
                     ((env-m0 lays-m0) (ics-structural-feed-c4-layer-stack prop s-mla)))
          (check (ics-resolved-turn-envelope-has-org-c4-layers? env-g0) => #t)
          (check (ics-resolved-turn-envelope-has-org-c4-layers? env-m0) => #t)
          ;; Layer 0 (Stratum-0 Shared Domain Anchor) is BIT-IDENTICAL across GEMM and MLA operators!
          (check (.@ (car lays-g0) layer-digest) => (.@ (car lays-m0) layer-digest))
          ;; Execute 1 Evolution step on GEMM -> multi-turn stack strictly extends C4 precedence chain!
          (let ((step-p (make-opt-proposal 'test '((topology . tri-core) (quant-prologue . q2_lm64))
                                           "synergistic-tri-core-q2" "{\"action\":\"M9\"}" #t)))
            (opt-step! s-gemm step-p)
            (let-values (((_env-g1 lays-g1) (ics-structural-feed-c4-layer-stack prop s-gemm)))
              (check (fx> (length lays-g1) (length lays-g0)) => #t)
              ;; ALL prior C4 layers `L_0 .. L_{k-1}` preserve 100% identical `layer-digest` across rounds!
              (do ((i 0 (fx+ i 1))) ((fx>= i (length lays-g0)))
                (check (.@ (list-ref lays-g1 i) layer-digest)
                       => (.@ (list-ref lays-g0 i) layer-digest))))))))))
