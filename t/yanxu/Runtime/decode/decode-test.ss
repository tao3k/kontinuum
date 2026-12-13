;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu & Property Tests for the Modular Speculative Decode Engine
;;; (`t/yanxu/Runtime/decode/decode-test.ss`).
;;;
;;; Verifies:
;;;   1. Yuanxu `Runtime.decode` admission & `json-proto` POO strategy inheritance
;;;   2. Runtime JSON extensibility (`json-proto-text` + `.+` over `DecodeBase.`)
;;;   3. First-principles MoE Roofline & Coupon-Collector solver (Lean Theorems 2-4)
;;;   4. Tier-1 Suffix Automaton longest-match-first recall & ring-buffer safety
;;;   5. Adaptive Governor bounds (Lean Theorem 5 / Quint INV-4 & INV-7)
;;;   6. Bit-exact 0-ULP lossless parity & exact KV/state rollback across all lossless profiles

(import :std/test
        (only-in :clan/poo/object .get .@ .+ .call)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/algorithms/spec-roofline
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/runtime/decode/types
        :tao3k/kontinuum/runtime/decode/causal-spec
        :tao3k/kontinuum/runtime/decode/engine
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/contract
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/emmu-kv/objects
        :tao3k/kontinuum/server/delimited-control/streaming
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging)

(export decode-test)

(def (string-contains (hay : :string) (needle : :string))
  (let ((hlen (string-length hay)) (nlen (string-length needle)))
    (if (or (= nlen 0) (> nlen hlen))
      #f
      (let lp ((i 0))
        (cond ((> (+ i nlen) hlen) #f)
              ((string=? (substring hay i (+ i nlen)) needle) i)
              (else (lp (+ i 1))))))))

(def decode-test
  (test-suite "Runtime.decode"

    (test-case "Yuanxu Runtime.decode module admission & 6 built-in json-proto strategies"
      (let* ((mod (.get Runtime decode))
             (names ((.get mod registered-decode-strategies))))
        (for-each
          (lambda (nm)
            (check (and (member nm names) #t) => #t)
            (let ((p ((.get mod resolve-decode-strategy) nm)))
              (check (string=? (.@ p name) nm) => #t)
              (check (<= (.@ p max-batch) 64) => #t)))
          '("b1-baseline" "entropy-cascaded" "lossless-spec" "mtp-hybrid" "self-draft" "tree-spec" "turbo-graded-k"))
        ;; Verify inheritance from DecodeBase. (absent JSON fields inherit defaults cleanly!)
        (let ((mtp (resolve-decode-strategy "mtp-hybrid"))
              (trb (resolve-decode-strategy "turbo-graded-k")))
          (check (.@ mtp lossless?) => #t)
          (check (.@ mtp enable-mtp?) => #t)
          (check (.@ mtp persistent-rpc?) => #t)
          (check (.@ trb lossless?) => #f)
          (check (.@ trb graded-topk) => 4))))

    (test-case "Runtime user JSON-proto extension composes cleanly over DecodeBase."
      (let* ((custom-json "{\"name\":\"custom-eagle3\",\"max-gamma\":20,\"enable-tree?\":true,\"tree-branch\":3}")
             (layer (json-proto-text DecodeStrategyContract custom-json source: "inline-test"))
             (proto (.+ DecodeBase. layer)))
        (validate DecodeStrategyContract proto)
        (check (.@ proto name) => "custom-eagle3")
        (check (.@ proto max-gamma) => 20)
        (check (.@ proto enable-tree?) => #t)
        (check (.@ proto tree-branch) => 3)
        ;; Inherited untouched defaults from DecodeBase.
        (check (.@ proto lossless?) => #t)
        (check (.@ proto max-batch) => 32)
        (check (.@ proto enable-suffix?) => #t)))

    (test-case "First-principles MoE Roofline matches Lean Theorems 2-4 on Gemma-4-26B & Qwen4-35B"
      ;; Theorem 2: B=1 impossibility (< 300 tok/s even at 200 GB/s peak!)
      (let ((g1 (estimate-decode-roofline +hw-spec-gemma4-26b+ 1 0.8 0.0 200.0))
            (q1 (estimate-decode-roofline +hw-spec-qwen4-35b+  1 0.8 0.0 200.0)))
        (check (< (roofline-estimate-verify-roofline-tps g1) 100.0) => #t)
        (check (< (roofline-estimate-verify-roofline-tps q1) 160.0) => #t))
      ;; Theorem 3: B=32 coalesced verify exceeds 500 tok/s at 165 GB/s & detects sparse GEMV regime
      (let ((g32 (estimate-decode-roofline +hw-spec-gemma4-26b+ 32 0.92 0.5 165.0))
            (q32 (estimate-decode-roofline +hw-spec-qwen4-35b+  32 0.92 1.5 165.0)))
        (check (> (roofline-estimate-verify-roofline-tps g32) 500.0) => #t)
        (check (> (roofline-estimate-verify-roofline-tps q32) 500.0) => #t)
        (check (roofline-estimate-sparse-gemv-needed? g32) => #t)
        (check (roofline-estimate-sparse-gemv-needed? q32) => #t))
      ;; Optimal gamma selector prefers larger gamma under high acceptance & zero-cost suffix
      (let-values (((g-hi est-hi) (select-optimal-gamma +hw-spec-gemma4-26b+ 0.95 0.0 165.0 31))
                   ((g-lo est-lo) (select-optimal-gamma +hw-spec-gemma4-26b+ 0.20 1.0 165.0 31)))
        (check (> g-hi g-lo) => #t)
        (check (> (roofline-estimate-effective-tps est-hi) 300.0) => #t)))

    (test-case "Tier-1 Suffix Automaton longest-match-first recall and ring safety"
      (let ((sd (make-suffix-drafter 2 8 512)))
        (suffix-drafter-ingest-list! sd '(1 2 3 4 5 6 7 8 9 10 1 2 3))
        ;; Tail is (1 2 3), longest match predicts (4 5 6 7 8)
        (check (suffix-drafter-propose sd 5) => '(4 5 6 7 8))
        ;; Unknown tail yields empty list cleanly (zero false overhead)
        (suffix-drafter-ingest-list! sd '(999 998 997))
        (check (suffix-drafter-propose sd 4) => '())))

    (test-case "Governor clamp-gamma & next-governor-gamma strictly enforce Lean Thm 5 & Quint INV-7"
      ;; Batch never overflows max-seq
      (check (clamp-gamma 31 31 250 256) => 4)
      (check (clamp-gamma 31 31 254 256) => 0)
      ;; Full acceptance widens window (capped at max-gamma); 1-token reject shrinks to 1
      (check (next-governor-gamma 4 5 5 31) => 8)
      (check (next-governor-gamma 20 21 21 31) => 31)
      (check (next-governor-gamma 12 1 13 31) => 1))

    (test-case "Bit-exact 0-ULP lossless parity & exact rollback across all lossless strategies"
      (let ((mod (.get Runtime decode)))
        (for-each
          (lambda (strat-name)
            (let ((tel ((.get mod run-decode-lossless-parity-check) strat-name 40)))
              (check (decode-telemetry-tokens-emitted tel) => 40)
              (check (decode-telemetry-lossless? tel) => #t)
              ;; Speculative strategies must emit 40 tokens in strictly fewer waves than B=1 (40 waves)!
              (unless (string=? strat-name "b1-baseline")
                (check (< (decode-telemetry-waves tel) 40) => #t)
                (check (> (decode-telemetry-avg-accept-len tel) 1.5) => #t))))
          '("b1-baseline" "entropy-cascaded" "lossless-spec" "mtp-hybrid" "self-draft" "tree-spec"))))

    (test-case "Pillar 1: Scheme AMX Algebra synthesizes Audit0ULP BM=32/64 kernels"
      (for-each
        (lambda (q)
          (let ((k32 (compose-graph-amx-qmm q 32 'metal-amx))
                (k64 (compose-graph-amx-qmm q 64 'metal-amx))
                (l32 (compose-graph-amx-lmhead q 32 'metal-amx))
                (l64 (compose-graph-amx-lmhead q 64 'metal-amx)))
            (check (> (string-length (staged-msl-kernel-msl-source k32)) 200) => #t)
            (check (> (string-length (staged-msl-kernel-msl-source k64)) 200) => #t)
            (check (> (string-length (staged-msl-kernel-msl-source l32)) 200) => #t)
            (check (> (string-length (staged-msl-kernel-msl-source l64)) 200) => #t)
            (check (<= (staged-msl-kernel-param1 k32) 32768) => #t)))
        '(q4_0 q8_0 q6_k iq4_xs)))

    (test-case "Pillar 2+3: Multi-branch Suffix Tree + Live :gerbil-ascent Causal Speculation & Expert Governor"
      (let* ((sd (make-suffix-drafter 2 8 512))
             (toks (make-s32vector 32 0))
             (pars (make-s32vector 32 -1)))
        (suffix-drafter-ingest-list! sd '(10 20 30 40 99 10 20 31 41 98 10 20))
        (let ((n (suffix-drafter-propose-tree sd 20 16 3 toks pars)))
          (check (>= n 5) => #t)
          (let* ((cert (ascent-certify-spec-tree pars n))
                 (m0   (u64vector-ref (causal-spec-tree-cert-ancestor-masks cert) 0)))
            (check (causal-spec-tree-cert-ok? cert) => #t)
            (check (causal-spec-tree-cert-cycle-nodes cert) => '())
            (check m0 => 1))
          (let ((cert-ret (ascent-certify-spec-tree pars n '(1))))
            (check (and (memv 1 (causal-spec-tree-cert-retracted-nodes cert-ret)) #t) => #t)))
        (let* ((plan (ascent-govern-decode-experts
                       '(0 1 2 3 4 5 6 7) '(0 1) '(2) '((0 . 3) (3 . 4)) '(0) '(5) '(0 3) 4))
               (act  (causal-expert-budget-plan-causal-active plan))
               (pin  (causal-expert-budget-plan-must-pin plan))
               (ev   (causal-expert-budget-plan-safe-evict plan))
               (m8   (causal-expert-budget-plan-mask-u64-8 plan)))
          (check (and (memv 3 act) (memv 4 act) #t) => #t)
          (check (let lp ((xs ev))
                   (or (null? xs)
                       (and (not (memv (car xs) pin))
                            (not (memv (car xs) act))
                            (lp (cdr xs))))) => #t)
          (check (> (u64vector-ref m8 0) 0) => #t))))

    (test-case "Regression Gate: :gerbil-ascent tree topology memoization (<50ms for 100 hits) & cycle fail-closed"
      (let ((pars64 (make-s32vector 64 -1))
            (cyc    (make-s32vector 4 -1)))
        (let lp ((i 1))
          (when (< i 64)
            (s32vector-set! pars64 i (- i 1))
            (lp (+ i 1))))
        ;; Warm certification through live :gerbil-ascent Datalog
        (let ((c0 (ascent-certify-spec-tree pars64 64)))
          (check (causal-spec-tree-cert-ok? c0) => #t)
          (check (causal-spec-tree-cert-cycle-nodes c0) => '())
          ;; 100 cached hits MUST finish in < 50ms (catches uncached 60-110ms/call Datalog regression!)
          (let ((t0 (time->seconds (current-time))))
            (let lp ((i 0))
              (when (< i 100)
                (let ((ci (ascent-certify-spec-tree pars64 64)))
                  (check (causal-spec-tree-cert-ok? ci) => #t)
                  (check (u64vector-ref (causal-spec-tree-cert-ancestor-masks ci) 63)
                         => (u64vector-ref (causal-spec-tree-cert-ancestor-masks c0) 63)))
                (lp (+ i 1))))
            (let ((dt-ms (* 1000.0 (- (time->seconds (current-time)) t0))))
              (check (< dt-ms 50.0) => #t))))
        ;; Cyclic topology (1 -> 2, 2 -> 1) MUST fail-closed and NEVER be certified!
        (s32vector-set! cyc 1 2)
        (s32vector-set! cyc 2 1)
        (s32vector-set! cyc 3 0)
        (let ((c-bad (ascent-certify-spec-tree cyc 4)))
          (check (causal-spec-tree-cert-ok? c-bad) => #f)
          (check (pair? (causal-spec-tree-cert-cycle-nodes c-bad)) => #t))))

    (test-case "Regression Gate: Wave-coalesced on-wave-end-fn fires strictly once per wave (flushes == waves)"
      (let* ((flushes (box 0))
             (emitted (box 0))
             (pos     (box 10))
             (oracle  (lambda (p) (list-ref '(10 20 30 40 50) (modulo p 5))))
             (bk (make-decode-backend
                   (lambda (_tk _t _s)
                     (let ((nx (oracle (unbox pos))))
                       (set-box! pos (+ (unbox pos) 1))
                       (values nx 0)))
                   (lambda (toks n _t _s out)
                     (let ((sp (unbox pos)))
                       (let lp ((i 0))
                         (if (>= i n)
                           (begin (set-box! pos (+ sp n)) (values n 0))
                           (let ((pr (oracle (+ sp i))))
                             (s32vector-set! out i pr)
                             (if (and (< (+ i 1) n) (= pr (s32vector-ref toks (+ i 1))))
                               (lp (+ i 1))
                               (let ((na (+ i 1))) (set-box! pos (+ sp na)) (values na 0))))))))
                   #f #f #f #f
                   (lambda () (unbox pos))
                   (lambda () 256)
                   '(2)))
             (eng (make-decode-engine "lossless-spec" bk))
             (tel (decode-engine-run! eng 50 '(10 20 30 40 50 10 20 30 40 50) 32 0.0 42
                                      (lambda (_tk) (set-box! emitted (+ (unbox emitted) 1)))
                                      (lambda () (set-box! flushes (+ (unbox flushes) 1))))))
        (check (unbox emitted) => 32)
        ;; Strictly 1 coalesced flush per wave, and waves << emitted (eliminates per-token Nagle!)
        (check (unbox flushes) => (decode-telemetry-waves tel))
        (check (< (unbox flushes) 16) => #t)))

    (test-case "Regression Gate: Tail-resumptive streaming handler (<50ms for 96 emits + 0-waste early abort + finally)"
      (let ((strm (make-delimited-token-streamer)))
        ;; 96 emissions MUST complete in < 50ms (catches 10,454ms per-token cont-capture regression!)
        (let ((t0 (time->seconds (current-time))))
          (let ((r (with-token-stream-handler strm (lambda (_s _t _p) (void)) (lambda (_s _t _p) #f)
                     (lambda ()
                       (let lp ((i 0))
                         (when (< i 96)
                           (idwr-eff-emit-piece! strm i i "x")
                           (lp (+ i 1))))
                       'ok))))
            (let ((dt-ms (* 1000.0 (- (time->seconds (current-time)) t0))))
              (check (cdr (assq 'stopped-early r)) => #f)
              (check (cdr (assq 'pieces-emitted r)) => 96)
              (check (< dt-ms 50.0) => #t))))
        ;; Early stop-pred MUST unwind producer via abort-current-continuation with 0 wasted steps & run finally!
        (let* ((wasted (box 0))
               (cleaned? (box #f))
               (r2 (with-token-stream-handler strm (lambda (_s _t _p) (void)) (lambda (s _t _p) (= s 4))
                     (lambda ()
                       (try
                         (let lp ((i 0))
                           (when (< i 96)
                             (when (> i 4) (set-box! wasted (+ (unbox wasted) 1)))
                             (idwr-eff-emit-piece! strm i i "x")
                             (lp (+ i 1))))
                         (finally (set-box! cleaned? #t)))))))
          (check (cdr (assq 'stopped-early r2)) => #t)
          (check (cdr (assq 'pieces-emitted r2)) => 5)
          (check (unbox wasted) => 0)
          (check (unbox cleaned?) => #t))))

    (test-case "Pure-Scheme EMMU-KV Graph Tree: staging, greedy commit, monotonic compaction & 1120B POD (Lean Thm 6 & 16)"
      (let* ((st    (make-emmu-kv-tree 512))
             ;; 5-node branching tree: 0 -> {1(wrong=42), 2(right=100)} -> {3(wrong=99), 4(right=200)}
             (toks  (s32vector 10 42 100 99 200))
             (pars  (s32vector -1 0 0 2 2))
             (preds (s32vector 100 77 200 88 300))
             (out   (make-s32vector 8 0))
             (cert  (ascent-certify-spec-tree pars 5))
             (masks (causal-spec-tree-cert-ancestor-masks cert)))
        (check (u8vector-length (emmu-kv-tree-state-plan-u8 st)) => 1120)
        (check (emmu-kv-stage-tree! st 12 toks pars 5 masks #f) => #t)
        (let ((res (emmu-kv-commit-greedy-path! st preds out)))
          ;; Verified greedy path: node 0 -> node 2 -> node 4 => emits (100, 200, 300), needs compaction!
          (check (emmu-kv-commit-result-n-acc res) => 3)
          (check (emmu-kv-commit-result-needs-compact? res) => #t)
          (check (emmu-kv-commit-result-new-spine-len res) => 15)
          (check (s32vector-ref out 0) => 100)
          (check (s32vector-ref out 1) => 200)
          (check (s32vector-ref out 2) => 300)
          ;; Lean Thm 6: strictly monotonic acc_nodes = [0, 2, 4] >= [0, 1, 2]
          (let ((acc (emmu-kv-tree-state-acc-nodes st)))
            (check (u32vector-ref acc 0) => 0)
            (check (u32vector-ref acc 1) => 2)
            (check (u32vector-ref acc 2) => 4)))
        ;; Recurrent-only (GDN/PLE) mode projects deepest chain cleanly (`is-chain? == #t`)
        (check (emmu-kv-stage-tree! st 15 toks pars 5 #f #t) => #t)
        (check (emmu-kv-tree-state-is-chain? st) => #t)
        (check (emmu-kv-tree-state-eff-n st) => 3)
        ;; Invalid forward-parent DAG must fail-closed (`#f`)
        (check (emmu-kv-stage-tree! st 15 toks (s32vector -1 2 0 1 2) 5 #f #f) => #f)))

    (test-case "Architectural Boundary Gate: Zero C control-plane leaks, Zero C Metal shaders & Zero-Spill Scheme AMX (Quint INV-12/15/16)"
      (check (audit-c-scheme-boundary ".") => '())
      (check (assert-c-scheme-boundary! ".") => #t)
      ;; True POO prototype methods + incremental inheritance + 3-in-1 json-proto overrides!
      (check (.call ActuatorBoundaryPolicy. .audit ".") => '())
      (let ((stricter (actuator-boundary-override ActuatorBoundaryPolicy. "{\"metal-dir-max-files\": 0}")))
        ;; Inherited .audit method uses overridden slot (max-files=0 < 1) and catches violation!
        (check (pair? (.call stricter .audit ".")) => #t))
      (let* ((st-lin (.call EmmuKvLinearChain. .make-state 512))
             (toks   (s32vector 10 42 100 99 200))
             (pars   (s32vector -1 0 0 2 2)))
        (check (.call EmmuKvLinearChain. .stage! st-lin 15 toks pars 5 #f) => #t)
        (check (emmu-kv-tree-state-is-chain? st-lin) => #t)
        (check (.@ EmmuKvCausalGovernedTree. enable-causal-experts) => #t)
        (check (.@ EmmuKvCausalGovernedTree. default-expert-budget) => 16)
        (let ((custom-kv (emmu-kv-policy-override EmmuKvCausalGovernedTree. "{\"default-expert-budget\": 12}")))
          (check (.@ custom-kv enable-causal-experts) => #t)
          (check (.@ custom-kv default-expert-budget) => 12)))
      ;; Pure-Scheme POO JSON-Profile GraphKernelPipelineBase. + capability delta profiles synthesize validated c-ast CSTs!
      (let* ((base-p     (active-graph-pipeline-profile))
             (dense-p    (resolve-graph-pipeline-profile "dense-amx"))
             (rec-p      (resolve-graph-pipeline-profile "recurrent-ssm"))
             (base-msl   (.call base-p .emit-base-msl))
             (batch-msl  (.call base-p .emit-batch-msl))
             (dense-msl  (.call dense-p .emit-batch-msl))
             (rec-msl    (.call rec-p .emit-batch-msl))
             (hot-proto  (graph-pipeline-override base-p "{\"moe-csmall-cutoff\": 2, \"gdn-mode\": \"recurrent-serial\"}"))
             (hot-msl    (.call hot-proto .emit-batch-msl)))
        (check (.@ base-p name) => "default")
        (check (.@ dense-p moe-csmall-cutoff) => 1)
        (check (.@ rec-p gdn-mode) => "recurrent-serial")
        (check (and (string-contains base-msl "kernel void mg_gemv_q4_0") #t) => #t)
        (check (and (string-contains base-msl "kernel void mg_gdn_recurrence") #t) => #t)
        (check (and (string-contains base-msl "kernel void mg_broadcast_concat") #t) => #t)
        (check (and (string-contains batch-msl "rem <= 4u") #t) => #t)
        (check (and (string-contains dense-msl "rem <= 1u") #t) => #t)
        (check (and (string-contains hot-msl   "rem <= 2u") #t) => #t)
        ;; Default profile uses FP32 AMX Chunkwise WY GDN (`A_kk`); recurrent-ssm / hot-override switches AST!
        (check (and (string-contains batch-msl "A_kk") #t) => #t)
        (check (string-contains rec-msl "A_kk") => #f)
        (check (string-contains hot-msl "A_kk") => #f)
        (check (and (string-contains batch-msl "mg_q4_0_dot_csmall_v4") #t) => #t)
        (check (and (string-contains batch-msl "mg_iq4_xs_dot_csmall_v4") #t) => #t)
        (check (and (string-contains batch-msl "mg_q4_k_dot_csmall_v4") #t) => #t))
      (let* ((k16 (compose-graph-amx-qmm 'q4_0 16 'metal-amx))
             (k32 (compose-graph-amx-qmm 'q4_0 32 'metal-amx))
             (s16 (staged-msl-kernel-msl-source k16))
             (s32 (staged-msl-kernel-msl-source k32)))
        (check (and (string-contains s16 "uint2 tgid") #t) => #t)
        (check (and (string-contains s32 "uint2 tgid") #t) => #t)
        ;; Strictly <= 8 simdgroup_float8x8 accumulators (no d00..d31 16-acc AGX spill!)
        (check (string-contains s16 "d00") => #f)
        (check (string-contains s32 "d00") => #f)
        (check (string-contains s16 "c20") => #f)))))
