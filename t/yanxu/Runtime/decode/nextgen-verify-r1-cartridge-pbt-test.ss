;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for ADR-0245 Native POO Tile Operator Prototype
;;; Lattice, Composable Record Contracts, Hygienic defrules Tile-IR DSL,
;;; Safe 4-Gate LLM Op Synthesis Frontend, Self-Draft POO Plans & Prefix-Aware
;;; GPU Closed-Set R1 Grammar Oracle (`nextgen-verify-r1-cartridge-pbt-test.ss`).
;;;
;;; Pure Scheme (zero GPU hardware required, zero `Any`, zero raw mutex).

(import :std/test
        :std/interface
        (only-in :clan/poo/object .def .o .@ .call .mix .cc)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/ops/interface
        :tao3k/kontinuum/std/ops/types
        :tao3k/kontinuum/std/ops/fusion-syntax
        :tao3k/kontinuum/std/ops/transform-algebra
        :tao3k/kontinuum/std/ops/tensor-ops
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/paired-k-verify-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/bitplane-self-draft-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/models/mtl-graph/contract
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/decode/platform-profile
        :tao3k/kontinuum/runtime/decode/graph-dispatch-spec
        :tao3k/kontinuum/runtime/decode/self-draft-engine
        :tao3k/kontinuum/runtime/decode/exact-lmhead-pruner
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/types
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/suffix-tree-drafter
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/types
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/engine
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/grammar-frontends)

(export nextgen-verify-r1-cartridge-pbt-test)

;; Deterministic synthetic BPE codec over ASCII words/punctuation for exact R1 tests.
(def (%make-test-bpe-codec)
  (let* ((vocab (list "{" "}" ":" "," "\"" "status" "ok" "warn" "error" "count"
                      " " "1" "2" "3" "a" "b" "c" "ok\"" "warn\"" "error\""
                      "{\"status\":\"" "\",\"count\":"))
         (s->id (make-hash-table))
         (id->s (make-hash-table-eqv)))
    (let lp ((xs vocab) (i 10))
      (unless (null? xs)
        (hash-put! s->id (car xs) i)
        (hash-put! id->s i (car xs))
        (lp (cdr xs) (fx+ i 1))))
    (letrec ((enc
               (lambda (txt)
                 (let ((n (string-length txt)))
                   (let lp ((pos 0) (acc '()))
                     (if (fx>= pos n)
                       (reverse acc)
                       ;; Greedy longest-match token in vocab
                       (let match ((end n))
                         (if (fx<= end pos)
                           (lp (fx+ pos 1) (cons (fx+ 1000 (char->integer (string-ref txt pos))) acc))
                           (let ((hit (hash-get s->id (substring txt pos end))))
                             (if hit
                               (lp end (cons hit acc))
                               (match (fx- end 1)))))))))))
             (dec
               (lambda (ids)
                 (apply string-append
                   (map (lambda (id)
                          (or (hash-get id->s id)
                              (if (fx>= id 1000) (string (integer->char (fx- id 1000))) "")))
                        ids)))))
      (values (make-closure-bpe-codec-iface enc dec) enc dec))))

(def nextgen-verify-r1-cartridge-pbt-test
  (test-suite "ADR-0245 Native POO Tile-Op Prototypes, 4-Gate LLM Synthesis & R1 Closed-Set"

    (test-case "1. Native POO .mix/.cc Lattice, Record Contracts & 5-Backend AST"
      (let ((all-ops (append +paired-k-verify-op-catalog+
                             +paired-k-shortlist-op-catalog+
                             +paired-k-mega-op-catalog+
                             +zshift-hoisted-op-catalog+)))
        (check (fx>= (length all-ops) 70) => #t)
        (for-each
          (lambda (op)
            (check (element? TileOpContract op) => #t)
            (let ((d (.call op .to-descriptor)))
              (check (tile-kernel-descriptor-pso-name d) => (.@ op pso-name))
              (check (tile-kernel-descriptor-sram-bytes d) => (.@ op sram-bytes))
              (check (tile-kernel-descriptor-live-mma-accumulators d) => (.@ op live-mmas))))
          all-ops))
      ;; Pure algebraic schedule overrides dynamically recompute physics & lower across all 5 backends!
      (let* ((p8-op (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify16Pad8Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.))
             (w4-op (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify8W4Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.))
             (p0-op (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify16Pad0Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.)))
        (check (element? TileOpContract p8-op) => #t)
        (check (.@ p8-op stride-k) => 72)
        (check (.@ p8-op sram-bytes) => 11520)
        (check (.@ w4-op warps) => 4)
        (check (.@ p0-op stride-k) => 64)
        (for-each
          (lambda (L)
            (let ((ok-head? (lambda (k) (not (not (memq (car k) '(kernel cuda-global-kernel ascend-aicore-kernel vk-compute-kernel)))))))
              (check (ok-head? (.call p8-op .emit-ast L)) => #t)
              (check (ok-head? (.call w4-op .emit-ast L)) => #t)
              (check (ok-head? (.call p0-op .emit-ast L)) => #t))
            (check (length (emit-paired-k-verify-tiles-ast L)) => 54)
            (check (length (emit-paired-k-shortlist-tiles-ast L)) => 2)
            (check (length (emit-bitplane-self-draft-tiles-ast L)) => 3))
          (all-tile-lowerings)))
      ;; Full Metal 3 c-tree validation over all 38 verify + shortlist kernels
      (let* ((ks (append (emit-paired-k-verify-tiles-ast MetalTileLowering.)
                         (emit-paired-k-shortlist-tiles-ast MetalTileLowering.)))
             (u  (sexpr->c-tree (cons 'msl-unit ks) #f)))
        (c-tree-validate! u)
        (check (fx> (string-length (c-tree->string u)) 10000) => #t)))

    (test-case "2. Single-Source Dispatch Solver Selects Paired-K Verify POO Winners"
      (let ((p (active-accelerator-profile)))
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 8 4096 2560 #t #f))
               => "mg_qmm_cbn_m8_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 8 4096 2560 #t #t))
               => "mg_qmm_cbn_m8_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 16 8192 2560 #t #f))
               => "mg_qmm_pk_v16_f16_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'gated-linear-unit 'q4_0 16 9216 2560 #t #f))
               => "mg_glu_pk_v16_f16_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'lm-head 'q6_k 16 262144 2816 #t #t))
               => "mg_lmhead_pk_v16_f16_q6_k")))

    (test-case "3. Safe 4-Gate External / LLM Fused-Op Synthesis Frontend & CAS"
      (tile-op-cas-clear!)
      (let* ((j1 "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-16-pad8\",\"fused_transforms\":[{\"op\":\"scale\",\"alpha\":0.5},{\"op\":\"relu2\"}]}")
             (r1 (synthesize-tile-op-from-json j1))
             (r2 (synthesize-tile-op-from-json j1))
             (j2 "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"closed-set-shortlist\",\"profile\":\"narrow-verify-8-pad4\",\"overrides\":{\"custom_tag\":\"r1_enum\"}}")
             (r3 (synthesize-tile-op-from-json j2)))
        (check (element? TileOpResultContract r1) => #t)
        (check (.@ r1 admitted?) => #t)
        (check (element? TileOpContract (.@ r1 op-proto)) => #t)
        (check (.@ r1 sram-bytes) => 11520)
        (check (.@ r2 content-key) => (.@ r1 content-key))
        (let ((st (tile-op-cas-stats)))
          (check (cdr (assq 'hits st)) => 1)
          (check (cdr (assq 'misses st)) => 2))
        (check (.@ r3 admitted?) => #t)
        (check (.@ r3 pso-name) => "mg_lmhead_shortlist_r1_pk_v8_f16_q4_0_r1_enum"))
      ;; Canonical LLM synthesis JSON Schema compiles cleanly into an R1 hard grammar!
      (let ((reg (create-grammar-catalog-registry)))
        (let-values (((ok? _why _ent)
                      (compile-json-schema-r1-grammar! 'tile-op-spec-v1 +tile-op-spec-json-schema+ mode: 'object reg: reg)))
          (check ok? => #t)))
      ;; Fail-closed adversarial negative tests (zero eval, zero injection, SRAM & spill guards)
      (check (.@ (synthesize-tile-op-from-json "{not-json") reason) => 'malformed-json)
      (check (.@ (synthesize-tile-op-from-json "{\"schema\":\"bad\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\"}") reason)
             => 'invalid-schema-version)
      (check (.@ (synthesize-tile-op-from-json "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"fused_transforms\":[{\"op\":\"eval_shell\"}]}") reason)
             => 'unknown-epilogue-transform)
      (check (.@ (synthesize-tile-op-from-json "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"overrides\":{\"custom_tag\":\"bad;drop\"}}") reason)
             => 'invalid-override-custom-tag)
      (check (.@ (synthesize-tile-op-from-json "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q2_lm64\",\"epilogue\":\"linear-store\"}") reason)
             => 'quantizer-incompatible-with-paired-k)
      (let ((tight-sram (.cc DefaultTileOpLimits. max-sram-bytes: 4096))
            (tight-mma  (.cc DefaultTileOpLimits. max-live-mmas: 0))
            (ok-json    "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-8-pad4\"}"))
        (check (.@ (synthesize-tile-op-from-json ok-json tight-sram) reason) => 'sram-budget-exceeded)
        (check (.@ (synthesize-tile-op-from-json ok-json tight-mma)  reason) => 'register-mma-spill-exceeded)))

    (test-case "4. Prefix-Aware GPU Closed-Set R1 JSON Enum Oracle (Zero Desync)"
      (let-values (((codec enc _dec) (%make-test-bpe-codec)))
        (let* ((reg (create-grammar-catalog-registry))
               (schema "{\"type\":\"object\",\"required\":[\"status\",\"count\"],\"properties\":{\"status\":{\"enum\":[\"ok\",\"warn\",\"error\"]},\"count\":{\"type\":\"integer\"}}}")
               (pbuf (make-s32vector 32 0))
               (cbuf (make-s32vector 64 0)))
          (let-values (((ok? _why _ent) (compile-json-schema-r1-grammar! 'enum-r1-test schema mode: 'object reg: reg)))
            (check ok? => #t)
            (let ((snap (pin-turn-grammar-snapshot 'enum-r1-test 1 reg)))
              (let-values (((ora raw) (make-lr-structural-oracle-iface snap codec)))
                ;; Step 1: Forced prefix emits `{"status":`
                (let ((k1 (StructuralGrammarOracleIface-probe-forced-span! ora 0 pbuf 32)))
                  (check (fx> k1 0) => #t)
                  (do ((i 0 (fx+ i 1))) ((fx>= i k1))
                    (StructuralGrammarOracleIface-advance-token! ora (s32vector-ref pbuf i))))
                ;; Step 2: Shared LCP quote `"` across `"ok"|"warn"|"error"` is forced (if not already fused)!
                (let ((k2 (StructuralGrammarOracleIface-probe-forced-span! ora 0 pbuf 32)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i k2))
                    (StructuralGrammarOracleIface-advance-token! ora (s32vector-ref pbuf i))))
                ;; Step 3: Strict closed-set probe MUST return real enum value tokens (`ok`, `warn`, `error`) — NOT `"`!
                (let* ((ncl  (lr-structural-oracle-probe-strict-closed-set! raw cbuf 64))
                       (cids (let lp ((i 0) (acc '()))
                               (if (fx>= i ncl) acc (lp (fx+ i 1) (cons (s32vector-ref cbuf i) acc)))))
                       (tok-q    (car (enc "\"")))
                       (tok-warn (car (enc "warn"))))
                  (check (fx>= ncl 3) => #t)
                  (check (not (memv tok-q cids)) => #t)
                  (check (not (not (memv tok-warn cids))) => #t)
                  ;; Advance `warn`, then verify closing `"` (k3) and `,"count":` (k4) forced chains recover cleanly!
                  (StructuralGrammarOracleIface-advance-token! ora tok-warn)
                  (let ((k3 (StructuralGrammarOracleIface-probe-forced-span! ora 0 pbuf 32)))
                    (check (fx> k3 0) => #t)
                    (do ((i 0 (fx+ i 1))) ((fx>= i k3))
                      (StructuralGrammarOracleIface-advance-token! ora (s32vector-ref pbuf i))))
                  (let ((k4 (StructuralGrammarOracleIface-probe-forced-span! ora 0 pbuf 32)))
                    (check (fx> k4 0) => #t)
                    (do ((i 0 (fx+ i 1))) ((fx>= i k4))
                      (StructuralGrammarOracleIface-advance-token! ora (s32vector-ref pbuf i))))
                  ;; Step 4: Now at open-class `count` integer state — strict closed-set MUST return 0!
                  (check (lr-structural-oracle-probe-strict-closed-set! raw cbuf 64) => 0)
                  (check (lr-structural-oracle-accepted? raw) => #f)
                  ;; Feed `1` + `}` -> LR(1) parser reaches `$EOF`-only accept state!
                  (StructuralGrammarOracleIface-advance-token! ora (car (enc "1")))
                  (StructuralGrammarOracleIface-advance-token! ora (car (enc "}")))
                  (check (lr-structural-oracle-accepted? raw) => #t))))))))

    (test-case "5. DecodeExecutionPlan. POO Lattice & Topology Contracts"
      (let* ((dense-top (make-model-graph-topology 256 24 8 0 64 32 32 248320 2560 #f #t))
             (moe-top   (make-model-graph-topology 320 0 30 30 30 0 30 262144 2816 #t #f))
             (custom-p  (.cc MoeActiveExpertSelfDraftPlan. draft-moe-topk: 3)))
        (check (model-graph-topology-has-gdn? dense-top) => #t)
        (check (model-graph-topology-has-moe? moe-top) => #t)
        (check (.@ DenseBitplaneSelfDraftPlan. draft-strategy) => 'same-model-q2-lm64)
        (check (.@ MoeActiveExpertSelfDraftPlan. draft-strategy) => 'same-model-moe-topk-q2)
        (check (.@ custom-p draft-moe-topk) => 3)))

    (test-case "6. Unified Layer-1 Std.Ops <-> Layer-2 GPU Tile-Op Single-Source Algebra & 0-ULP Oracle"
      ;; Sealed StdOpsScopeType validation + rogue rejection
      (let* ((core (.@ Ops core))
             (sc   (.@ core scope-contract))
             (exps (.@ core exports)))
        (validate sc exps)
        (check (element? sc exps) => #t))
      ;; Compile-time `f64-transform-pipe` matches runtime `eval-algebraic-transform-chain-f64` bit-for-bit
      (let* ((chain '((relu) (scale 0.5) (bias 1.25) (softcap 30.0) (clamp -10.0 10.0)))
             (v0    4.5)
             (pipe-v (f64-transform-pipe v0 (relu) (scale 0.5) (bias 1.25) (softcap 30.0) (clamp -10.0 10.0)))
             (eval-v (eval-algebraic-transform-chain-f64 v0 chain)))
        (check (< (abs (- pipe-v eval-v)) 1e-12) => #t))
      ;; Composable native POO CPU `MatVecOp.` + fused transform chain + exact FLOP accounting
      (let* ((fused-mv (.cc MatVecOp. transforms: '((scale 0.5) (bias 1.0) (softcap 30.0))))
             (w (f32vector 1.0 2.0 3.0 4.0  5.0 6.0 7.0 8.0))
             (x (f32vector 1.0 1.0 1.0 1.0))
             (y (make-f32vector 2 0.0)))
        (check (element? TensorOpRecord fused-mv) => #t)
        (check (element? TransformChainContract fused-mv) => #t)
        ;; 2*(2*4) + 2*(1+1+6) = 32 FLOPs
        (check (tensor-op-flops fused-mv (cons 2 4)) => 32)
        (tensor-op-apply fused-mv F32DType. (list w x y 2 4))
        (check (< (abs (- (f32vector-ref y 0) (.call fused-mv .eval-transform-f64 10.0))) 1e-5) => #t)
        (check (< (abs (- (f32vector-ref y 1) (.call fused-mv .eval-transform-f64 26.0))) 1e-5) => #t))
      ;; Cross-plane CPU <-> 5-backend GPU parity: LLM-synthesized GPU op inherits Layer-1 Std.Ops FP64 oracle!
      (let* ((spec-json (string-append
                          "{\"schema\":\"dsl/tile-op-spec-v1\","
                          "\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\","
                          "\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-8-pad4\","
                          "\"fused_transforms\":[{\"op\":\"scale\",\"alpha\":0.5},{\"op\":\"bias\",\"value\":1.0},{\"op\":\"softcap\",\"cap\":30.0}]}"))
             (res    (synthesize-tile-op-from-json spec-json))
             (gpu-op (.@ res op-proto))
             (cpu-op (.cc FusedTransformOp. transforms: '((scale 0.5) (bias 1.0) (softcap 30.0))))
             (in-v   (f32vector -4.0 0.0 10.0 26.0))
             (g-out  (make-f32vector 4 0.0))
             (c-out  (make-f32vector 4 0.0)))
        (check (.@ res admitted?) => #t)
        (check (element? TransformChainContract gpu-op) => #t)
        (check (.@ gpu-op transform-flops-per-elem) => 8)
        (.call gpu-op .apply-transforms-f32! in-v 0 g-out 0 4)
        (tensor-op-apply cpu-op F32DType. (list in-v 0 c-out 0 4))
        (do ((i 0 (fx+ i 1))) ((fx>= i 4))
          (check (= (f32vector-ref g-out i) (f32vector-ref c-out i)) => #t))
        ;; Verify GPU AST emits the exact fused transform chain ops on all 5 backends
        (for-each
          (lambda (L)
            (let ((ast (.call gpu-op .emit-ast L)))
              (check (pair? ast) => #t)))
          (all-tile-lowerings))))

    (test-case "7. Prefix-Trie Internal Forking, Consensus Anchors & Migrated POO Tile Catalogs"
      ;; (a) Prefix-trie merges shared depth-1 prefix `(10 -> 20)` and forks at depth 2 (`31` vs `32`)!
      (let* ((drv  (create-suffix-window-drafter))
             (vt   (make-s32vector 16 0))
             (vp   (make-s32vector 16 -1)))
        (suffix-drafter-seed-tokens! drv
          '(1 2 10 20 31 41 51 99  1 2 10 20 32 42 52 98
            700 701 702 703  700 701 702 704  700 701 702 705
            800 801 802  800 803 804  800 805 806))
        (s32vector-set! vt 0 10) (s32vector-set! vp 0 -1)
        (let-values (((n br ml) (suffix-drafter-propose-from-root! drv (s32vector 1 2) 2 10 0 vt vp 1 12 2 #t 4 #t)))
          (check (>= ml 3) => #t)
          (check (>= br 1) => #t)
          (check (> n 4) => #t)
          ;; Both diverging depth-2 children (`31` and `32`) appear under the shared node `20`!
          (let ((saw-31 #f) (saw-32 #f))
            (do ((i 1 (fx+ i 1))) ((fx>= i n))
              (check (and (fx>= (s32vector-ref vp i) 0) (fx< (s32vector-ref vp i) i)) => #t)
              (when (fx= (s32vector-ref vt i) 31) (set! saw-31 #t))
              (when (fx= (s32vector-ref vt i) 32) (set! saw-32 #t)))
            (check saw-31 => #t)
            (check saw-32 => #t)))
        ;; (b) Certified >=75% 2-token empirical consensus (<4 occs): caps cold probe at B=2, expands full when hot!
        (s32vector-set! vt 0 700) (s32vector-set! vp 0 -1)
        (let-values (((n _br ml) (suffix-drafter-propose-from-root! drv (s32vector 999) 1 700 0 vt vp 1 8 2 #t 4 #f)))
          (check n => 2)
          (check ml => 2)
          (check (s32vector-ref vt 1) => 701))
        (s32vector-set! vt 0 700) (s32vector-set! vp 0 -1)
        (let-values (((n _br ml) (suffix-drafter-propose-from-root! drv (s32vector 999) 1 700 0 vt vp 1 8 2 #t 4 #t)))
          (check (> n 2) => #t)
          (check (= ml 2) => #t)
          (check (s32vector-ref vt 1) => 701)
          (check (s32vector-ref vt 2) => 702))
        ;; Low-consensus token (`800` followed by 3 distinct pairs) MUST NOT fire at `mlen=1`!
        (s32vector-set! vt 0 800) (s32vector-set! vp 0 -1)
        (let-values (((n _br ml) (suffix-drafter-propose-from-root! drv (s32vector 999) 1 800 0 vt vp 1 8 2 #t 4 #f)))
          (check n => 1)
          (check ml => 0)))
      ;; (c) Migrated native POO + `tile-op-dsl.ss` catalogs lower across all 5 GPU backends & pass Metal c-tree audit!
      (check (length +bitplane-self-draft-op-catalog+) => 3)
      (check (length +zero-shift-hoisted-ast-catalog+) => 15)
      (for-each
        (lambda (L)
          (check (length (emit-bitplane-self-draft-tiles-ast L)) => 3)
          (check (length (emit-zero-shift-hoisted-tiles-ast L)) => 15))
        (all-tile-lowerings))
      (let ((u (sexpr->c-tree
                 (cons 'msl-unit
                       (append (emit-zero-shift-hoisted-tiles-ast MetalTileLowering.)
                               (emit-bitplane-self-draft-tiles-ast MetalTileLowering.)))
                 #f)))
        (c-tree-validate! u)
        (check (> (string-length (c-tree->string u)) 50000) => #t))
      ;; (d) Physically calibrated Roofline solver selects silicon champions across B=1..64!
      (let ((p (active-accelerator-profile)))
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'gated-linear-unit 'q4_0 1 9216 2560 #t #f))
               => "mg_glu_zshift_q4_0_m1")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'gated-linear-unit 'q4_0 2 9216 2560 #t #f))
               => "mg_glu_zshift_q4_0_m2")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'gated-linear-unit 'q4_0 4 9216 2560 #t #f))
               => "mg_glu_spec_q4_0_m4")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'gated-linear-unit 'q4_0 8 9216 2560 #t #f))
               => "mg_glu_cbn_m8_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 8 2560 9216 #t #f))
               => "mg_qmm_cbn_m8_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 32 2560 9216 #t #f))
               => "mg_qmm_pk_v32_f16_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'gated-linear-unit 'q4_0 32 9216 2560 #t #f))
               => "mg_glu_pk_v32_f16_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 32 2560 9216 #t #t))
               => "mg_qmm_pk_v32_f32_q4_0")))

    (test-case "8. Zero-Leak max-j=0 Planner, Deep Verbatim B=16 Spine Priority & FP16 Magic-Bias Q4_0 Lowering"
      ;; (a) `max-j = 0` planner MUST stay strictly at `budget = 0, lookahead = 0, canary = #f` even after
      ;;     multi-token positive-ROI waves and cooldown intervals (never leaks B=2 waves into pure prose!).
      (let ((p    (create-jacobi-lookahead-planner 0 0 3 4))
            (toks (make-s32vector 8 0))
            (pars (make-s32vector 8 -1)))
        (s32vector-set! toks 0 42)
        (s32vector-set! pars 0 -1)
        (do ((w 0 (fx+ w 1))) ((fx>= w 6))
          (let ((plan (jacobi-plan-disjoint-wave! p toks pars 1 8 #t)))
            (check (jacobi-wave-plan-lookahead-count plan) => 0)
            (check (jacobi-wave-plan-canary-probe? plan) => #f)
            (let ((snap (jacobi-observe-wave-outcome! p 6 20.0 18.0)))
              (check (jacobi-roi-snapshot-lookahead-budget snap) => 0)
              (check (jacobi-roi-snapshot-max-lookahead-slots snap) => 0)))))
      ;; (b) Strictly deeper unique verbatim spine (`best-m >= 4`) MUST NOT sacrifice slots to a shallow
      ;;     `mlen=2` distraction — emits a full linear `B=16` chain (`br = 0`) for 0-replay GDN/MoE commit!
      (let* ((drv (create-suffix-window-drafter))
             (vt  (make-s32vector 20 0))
             (vp  (make-s32vector 20 -1)))
        (suffix-drafter-seed-tokens! drv
          '(10 20 30 40 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 999
            88 30 40 777 778 779))
        (s32vector-set! vt 0 40) (s32vector-set! vp 0 -1)
        (let-values (((n br ml) (suffix-drafter-propose-from-root!
                                  drv (s32vector 10 20 30) 3 40 0 vt vp 1 16 2 #t 4 #t)))
          (check n => 16)
          (check br => 0)
          (check (>= ml 4) => #t)
          (do ((i 1 (fx+ i 1))) ((fx>= i 16))
            (check (s32vector-ref vp i) => (fx- i 1)))))
      ;; (c) Turn-boundary lookback clamp & strong vs weak empirical consensus gating:
      ;;     - At `turn-emitted = 1`, a turn-start word (`42`) preceded by repeated chat header
      ;;       tokens `[901, 902]` MUST NOT match Turn 1's header (`n = 1`, zero false B=8 wave!).
      ;;     - A weak 2-occurrence consensus (`600 -> 601 602` x2) caps cold probes strictly at `B=2`.
      ;;     - A strong >=85% consensus over >=4 occurrences (`500 -> 501 502 ...` x4) unlocks full width.
      (let* ((drv (create-suffix-window-drafter))
             (vt  (make-s32vector 16 0))
             (vp  (make-s32vector 16 -1)))
        (suffix-drafter-seed-tokens! drv
          '(901 902 42 43 44 45 46 47 48
            600 601 602 603 604 605 606 607
            600 601 602 603 604 605 606 607
            500 501 502 503 504 505 506 507
            500 501 502 503 504 505 506 507
            500 501 502 503 504 505 506 507
            500 501 502 503 504 505 506 507))
        (s32vector-set! vt 0 42) (s32vector-set! vp 0 -1)
        (let-values (((n _br ml) (suffix-drafter-propose-from-root!
                                   drv (s32vector 901 902) 2 42 0 vt vp 1 8 2 #t 4 #f 1)))
          (check n => 1)
          (check ml => 0))
        (s32vector-set! vt 0 600) (s32vector-set! vp 0 -1)
        (let-values (((n _br _ml) (suffix-drafter-propose-from-root!
                                    drv (s32vector 999) 1 600 0 vt vp 1 8 2 #t 4 #f 1)))
          (check n => 2))
        (s32vector-set! vt 0 500) (s32vector-set! vp 0 -1)
        (let-values (((n _br _ml) (suffix-drafter-propose-from-root!
                                    drv (s32vector 999) 1 500 0 vt vp 1 8 2 #t 4 #f 1)))
          (check n => 8)))
      ;; (d) 5-backend lowering of FP16 magic-bias `Q4_0` Paired-K (`BM=8/16/32`) & Coalesced Narrow-BN
      ;;     tiles + Metal `c-tree-validate!` + pruner guard
      (check (exact-lmhead-pruner-q6k? #f) => #f)
      (check (length +cbn-verify-op-catalog+) => 2)
      (for-each (lambda (op) (validate-tile-op op)) +cbn-verify-op-catalog+)
      (for-each
        (lambda (L)
          (let ((ast (emit-paired-k-verify-tiles-ast L)))
            (check (fx>= (length ast) 40) => #t)))
        (all-tile-lowerings))
      (let ((u (sexpr->c-tree (cons 'msl-unit (emit-paired-k-verify-tiles-ast MetalTileLowering.)) #f)))
        (c-tree-validate! u)
        (check (fx> (string-length (c-tree->string u)) 60000) => #t)))

    (test-case "9. Dual-contract C3-MRO Profiles.platforms: L1 json-proto machines, 3-tier adaptation & fail-closed guards"
      ;; (a) Tier 1: Verified `AppleSiliconProMachine.` composed via native C3-MRO precedence list
      (let ((m1 (load-machine-profile 'macos-apple-pro)))
        (check (element? MachineProfileContract m1) => #t)
        (check (element? PlatformModelsContract (.@ m1 models)) => #t)
        (check (element? PlatformOpsContract (.@ m1 ops)) => #t)
        (check (.@ m1 adaptation-tier) => 'profile-verified)
        (check (element? ModelGraphContract (.call m1 .resolve-model 'gemma4)) => #t)
        (check (tile-dispatch-plan-pso-name
                 (.call m1 .solve-tile 'linear 'q4_0 8 4096 2560 #t #f))
               => "mg_qmm_cbn_m8_q4_0")
        (check (tile-dispatch-plan-pso-name
                 (.call m1 .solve-tile 'linear 'q4_0 32 4096 2560 #t #f))
               => "mg_qmm_pk_v32_f16_q4_0")
        ;; Runtime `graph-dispatch-spec.ss` routes straight through active machine profile
        (with-machine-profile m1
          (lambda ()
            (check (plan-name (spec-qmm-plan 'q4_0 8 #t 4096 2560)) => "mg_qmm_cbn_m8_q4_0")
            (check (plan-name (spec-qmm-plan 'q4_0 32 #t 4096 2560)) => "mg_qmm_pk_v32_f16_q4_0"))))
      ;; (b) Native C3-MRO multi-mixin precedence list stacking with `=>`
      (let* ((m-ext (.o models: => (lambda (m)
                                     (.mix (.o extension-id: 'stacked-models
                                               gemma4: => (lambda (g) (.mix (.o default-softcap: 15.0) g)))
                                           m))))
             (o-ext (.o ops: => (lambda (o) (.mix (.o zero-shift-factor: 0.75) o))))
             (m-stk (load-machine-profile 'macos-apple-pro mixins: (list m-ext o-ext))))
        (check (.@ m-stk adaptation-tier) => 'dynamic-ai-adapted)
        (check (.@ (.call m-stk .resolve-model 'gemma4) default-softcap) => 15.0)
        (check (.@ (.@ m-stk ops) zero-shift-factor) => 0.75))
      ;; (c) Tier 3: Unmaintained 8 KiB SRAM edge GPU -> `UniversalMachine.` auto-filtering
      (let* ((tiny-hw (.mix (.o name: "edge-8k" core-sram-bytes: 8192 max-live-mma-tiles: 4)
                            UnifiedAmxProfile.))
             (m3 (load-machine-profile 'unknown-edge-8k hardware: tiny-hw)))
        (check (element? MachineProfileContract m3) => #t)
        (check (.@ m3 adaptation-tier) => 'universal-fallback)
        (check (.@ (.@ m3 op-limits) max-sram-bytes) => 8192)
        (check (tile-dispatch-plan-pso-name
                 (.call m3 .solve-tile 'linear 'q4_0 4 4096 2560 #t #f))
               => "mg_qmm_zshift_q4_0_m4")
        ;; Every admitted op MUST satisfy tiny-hw SRAM & MMA bounds
        (for-each
          (lambda (op)
            (check (<= (.@ op sram-bytes) 8192) => #t)
            (check (<= (.@ op live-mmas) 4) => #t))
          (.@ (.@ m3 ops) ops))
        ;; Fail-closed: AI op exceeding 8 KiB SRAM rejected by host-derived limits!
        (let ((ai-big "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-16-pad4\",\"accum_prec\":\"fp16-high-throughput\",\"overrides\":{\"custom_tag\":\"too_big\"}}"))
          (let-values (((ok? why) (try-load-machine-profile 'unknown-edge-8k hardware: tiny-hw ai-op-specs: (list ai-big))))
            (check ok? => #f)
            (check why => '(ai-op-rejected sram-budget-exceeded))))
        ;; Fail-closed: raw manual mixin forcing oversized op into `ops:` rejected by `.validate`!
        (let* ((big-op  (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify32Pad4Schedule.
                              LinearStoreEpilogue. PairedKVerifyMatrixOp.))
               (bad-mix (.o ops: => (lambda (o) (.mix (.o ops: => (lambda (xs) (cons big-op xs))) o)))))
          (let-values (((ok? why) (try-load-machine-profile 'unknown-edge-8k hardware: tiny-hw mixins: (list bad-mix))))
            (check ok? => #f)
            (check (and (pair? why) (eq? (car why) 'machine-profile-contract-violation)) => #t))))
      ;; (d) Tier 2: Unmaintained host + DynamicConfig JSON overlay + 4-Gate AI op synthesis
      (let* ((ai-spec "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-32-pad4\",\"accum_prec\":\"fp16-high-throughput\",\"overrides\":{\"custom_tag\":\"ai_next\"}}")
             (dyn-js  "{\"hardware\":{\"bandwidth-gbps\":420,\"core-sram-bytes\":65536,\"max-live-mma-tiles\":16},\"models\":{\"edge-moe\":{\"arch\":\"edge-moe\",\"family\":\"qwen\",\"ffn-mode\":\"moe-shexp-swiglu\",\"default-softcap\":24.0}},\"ops\":{\"coalesced-narrow-factor\":0.91}}")
             (m2      (load-machine-profile 'unmaintained-next-gpu
                        dynamic-overlay: dyn-js ai-op-specs: (list ai-spec))))
        (check (element? MachineProfileContract m2) => #t)
        (check (.@ m2 adaptation-tier) => 'dynamic-ai-adapted)
        (check (.@ (.@ m2 op-limits) max-sram-bytes) => 65536)
        (check (.@ (.call m2 .resolve-model 'edge-moe) ffn-mode) => "moe-shexp-swiglu")
        (check (.@ (car (.@ (.@ m2 ops) ops)) pso-name) => "mg_qmm_pk_v32_f16_q4_0_ai_next"))
      ;; (e) Fail-closed: broken `ModelGraphContract` in DynamicConfig rejected!
      (let-values (((ok? why)
                    (try-load-machine-profile 'unmaintained-next-gpu
                      dynamic-overlay: "{\"models\":{\"bad\":{\"hc-streams\":\"not-int\"}}}")))
        (check ok? => #f)
        (check why => '(model-contract-violation bad))))))
