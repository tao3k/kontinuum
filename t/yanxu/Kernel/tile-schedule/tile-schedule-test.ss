;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/kernel/tile-schedule/objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        "../../../../kernel/tile-schedule/ascend-davinci-ub-cube-router.ss")
(export tile-schedule-test)

(def tile-schedule-test
  (test-suite "Kernel.tile-schedule"
    (test-case "synthesizes transitive Persistent Megakernel barriers, DAG acyclicity, and wave depths"
      (let* ((mod (.get Kernel tile-schedule))
             (tasks (list RMSNormTile. QKVProjectionTile. TreeAttentionTile. SSMStepTile.))
             (plan ((.get mod synthesize-megakernel-schedule) tasks)))
        (check (.@ plan backend-tier) => 'persistent-megakernel)
        (check (.@ plan deterministic-reduction?) => #t)
        (check (.@ plan acyclic?) => #t)
        (check (.@ plan task-count) => 4)
        (check (length (.@ plan barrier-edges)) => 4)
        (check (length (.@ plan execution-waves)) => 4)))

    (test-case "Exo 2 composable schedule library reuses rules across W1/W2/W3 and Ascent verifies legality"
      (let* ((mod (.get Kernel tile-schedule))
             ;; W1: single-clause rollback with region fusion + keep cut
             (w1 ((.get mod make-canonical-clause-program) 8))
             (c-pref ((.get mod find-cursor) w1 'prefix-prefill))
             (c-cl1  ((.get mod find-cursor) w1 'clause1-decode))
             (c-ver  ((.get mod find-cursor) w1 'clause1-verify))
             (sched-w1 (compose-schedules
                         (lambda (p) ((.get mod sched-fuse-region) p c-pref c-cl1 'r-fused-prefix))
                         (lambda (p) ((.get mod sched-place-cut) p c-ver 'cut-clause1 'keep))
                         (lambda (p) ((.get mod sched-pack-shared-prefix) p 8))
                         (lambda (p) ((.get mod sched-select-tile) p c-cl1 32 64))))
             (w1-out (sched-w1 w1))
             (rep-w1 ((.get mod verify-schedule-legality) w1-out))
             ;; W2: mixed-family COW decode packed into 8-row Split-8 FlashGQA groups
             (w2 ((.get mod make-mixed-family-decode-program) 16))
             (c-a0 ((.get mod find-cursor) w2 'famA-norm))
             (c-a1 ((.get mod find-cursor) w2 'famA-gqa))
             (c-b0 ((.get mod find-cursor) w2 'famB-norm))
             (c-b1 ((.get mod find-cursor) w2 'famB-gqa))
             (w2-out ((compose-schedules
                        (lambda (p) ((.get mod sched-fuse-region) p c-a0 c-a1 'r-famA-fused))
                        (lambda (p) ((.get mod sched-fuse-region) p c-b0 c-b1 'r-famB-fused))
                        (lambda (p) ((.get mod sched-pack-shared-prefix) p 8))
                        (lambda (p) ((.get mod sched-set-dispatch-width) p 'paired)))
                      w2))
             (rep-w2 ((.get mod verify-schedule-legality) w2-out)))
        ;; Cursors remain inspectable after rewrites
        (check (sched-op-region-id ((.get mod inspect-cursor) w1-out c-cl1)) => 'r-fused-prefix)
        (check (sched-op-tile-m ((.get mod inspect-cursor) w1-out c-cl1)) => 32)
        (check (length ((.get mod inspect-cuts) w1-out)) => 1)
        (check (legality-report-legal? rep-w1) => #t)
        (check (legality-report-acyclic? rep-w1) => #t)
        (check (legality-report-hazard-pairs rep-w1) => '())
        (check (legality-report-illegal-replay-ops rep-w1) => '())
        (check (legality-report-legal? rep-w2) => #t)
        (check (legality-report-hazard-pairs rep-w2) => '())))

    (test-case "Ascent legality verifier rejects negative controls: linear-effect replay & WAW region hazard"
      (let* ((mod (.get Kernel tile-schedule))
             ;; Negative control 1: placing a 'replay cut AFTER linear-one-shot tool-quote-rpc in W3
             (w3 ((.get mod make-speculative-tree-program) 12))
             (c-tool ((.get mod find-cursor) w3 'tool-quote-rpc))
             (w3-bad-replay ((.get mod sched-place-cut) w3 c-tool 'bad-replay-cut 'replay))
             (rep-bad-replay ((.get mod verify-schedule-legality) w3-bad-replay))
             ;; Negative control 2: same cut with 'keep policy preserves linear-one-shot receipt -> LEGAL
             (w3-ok-keep ((.get mod sched-place-cut) w3 c-tool 'ok-keep-cut 'keep))
             (rep-ok-keep ((.get mod verify-schedule-legality) w3-ok-keep))
             ;; Negative control 3: unordered WAW write conflict on same (region, version)
             (bad-waw-prog
              (make-sched-program
                'neg-waw
                (list
                  (make-sched-op 1 'w-a 'tree-attention 'r1 16 64 'pure-cow-multishot #t
                                 (list (make-region-access 'kv-shared 'write 0)) '() 100 'none)
                  (make-sched-op 2 'w-b 'tree-attention 'r2 16 64 'pure-cow-multishot #t
                                 (list (make-region-access 'kv-shared 'write 0)) '() 100 'none))
                '() 8 'paired #t 16 4 '()))
             (rep-waw ((.get mod verify-schedule-legality) bad-waw-prog)))
        (check (legality-report-legal? rep-bad-replay) => #f)
        (check (legality-report-illegal-replay-ops rep-bad-replay) => '(2))
        (check (legality-report-legal? rep-ok-keep) => #t)
        (check (legality-report-legal? rep-waw) => #f)
        (check (pair? (legality-report-hazard-pairs rep-waw)) => #t)))

    (test-case "Joint solver matches ContinuationSchedule.lean exact coupled & orphan-pin theorems and lowers Metal plan"
      (let* ((mod (.get Kernel tile-schedule))
             ;; Exact profile from ContinuationSchedule.lean `exampleProfile 6`
             (prof6 (make-joint-cost-profile 10 9 2 4 4 1 1 1 2 1 4 5 6))
             (prof9 (make-joint-cost-profile 10 9 2 4 4 1 1 1 2 1 4 5 9))
             ;; Coupled example: 1 ready sibling pair, 0 orphan pages, budget 6 -> joint picks keep+paired = 26 (< sep 30, 31)
             (dec6 ((.get mod solve-joint-schedule) prof6 (list (vector 2 0 0 #t))))
             ;; Roomy budget 9 -> joint picks replay+paired = 21
             (dec9 ((.get mod solve-joint-schedule) prof9 (list (vector 2 0 0 #t))))
             ;; Clean trace (empty windows) -> joint picks replay = 10 (< keep 19)
             (dec-clean ((.get mod solve-joint-schedule) prof6 '()))
             ;; Orphan pin wait (OnlineContinuationSchedule.lean): 2 orphan pages, wait=2 < 5 -> wait-paired = 28 (< serial 31)
             (dec-wait ((.get mod solve-joint-schedule) prof6 (list (vector 2 2 2 #t))))
             ;; Orphan pin wait too long (wait=7 >= 5) -> dispatch serial now = 31
             (dec-nowait ((.get mod solve-joint-schedule) prof6 (list (vector 2 2 7 #t))))
             ;; Lower verified W1 program with dec6 into concrete Metal execution plan
             (w1 ((.get mod make-canonical-clause-program) 8))
             (c-pref ((.get mod find-cursor) w1 'prefix-prefill))
             (c-cl1  ((.get mod find-cursor) w1 'clause1-decode))
             (c-ver  ((.get mod find-cursor) w1 'clause1-verify))
             (w1-sched ((compose-schedules
                          (lambda (p) ((.get mod sched-fuse-region) p c-pref c-cl1 'r-fused))
                          (lambda (p) ((.get mod sched-place-cut) p c-ver 'cut1 'keep))
                          (lambda (p) ((.get mod sched-pack-shared-prefix) p 8)))
                        w1))
             (mplan ((.get mod lower-schedule-to-metal-plan) w1-sched dec6)))
        (check (joint-schedule-decision-layout dec6) => 'keep)
        (check (joint-schedule-decision-total-us dec6) => 26)
        (check (joint-schedule-decision-sep-forward-us dec6) => 30)
        (check (joint-schedule-decision-sep-keep-serial-us dec6) => 31)
        (check (joint-schedule-decision-layout dec9) => 'replay)
        (check (joint-schedule-decision-total-us dec9) => 21)
        (check (joint-schedule-decision-layout dec-clean) => 'replay)
        (check (joint-schedule-decision-total-us dec-clean) => 10)
        (check (joint-schedule-decision-wait-for-orphan? dec-wait) => #t)
        (check (joint-schedule-decision-total-us dec-wait) => 28)
        (check (joint-schedule-decision-wait-for-orphan? dec-nowait) => #f)
        (check (joint-schedule-decision-total-us dec-nowait) => 31)
        (check (metal-exec-plan-legality-ok? mplan) => #t)
        (check (metal-exec-plan-det-gemm mplan) => 1)
        (check (metal-exec-plan-cut-policy mplan) => 'keep)
        (check (metal-exec-plan-dispatch-width mplan) => 'paired)
        (check (metal-exec-plan-static-eliminated-ops mplan) => 1)
        (check (metal-exec-plan-runtime-cut-count mplan) => 1)))

    (test-case "RFC-0004 Ascend DaVinci GQA-folded M_eff >= 16 Vector/UB vs 2-Bank Ping-Pong UB-Cube J/VCA router"
      ;; 1. GQA head-folding (`32Q / 4KV -> G = 8`): B_Q=2 parallel holes saturate a full 16-row Cube fractal tile
      (check (ascend-gqa-effective-query-rows 1 32 4 #t) => 8)
      (check (ascend-gqa-effective-query-rows 2 32 4 #t) => 16)
      ;; 2. Narrow decode (`B_Q = 1`, `M_eff = 8 < 16`) stays on `asymmetric-vector-ub` (`341.9 uJ < 1252 uJ`)
      (let ((p1 (solve-ascend-davinci-attn-island 1 32 4 32 128 stage-idx: 3)))
        (check (ascend-ub-cube-dispatch-plan-island p1) => 'asymmetric-vector-ub)
        (check (ascend-ub-cube-dispatch-plan-cube-read-bank p1) => 1)
        (check (ascend-ub-cube-dispatch-plan-vector-write-bank p1) => 0)
        (check (<= (ascend-ub-cube-dispatch-plan-ub-used-kib p1) +ascend-ub-max-kib+) => #t))
      ;; 3. Above HBM J/VCA knee (`B_Q = 16`) OR L1-spine `M-Cone` (`B_Q = 5`, `M_eff = 40 >= 16`) wakes Ping-Pong UB-Cube
      (let ((p16-hbm (solve-ascend-davinci-attn-island 16 32 4 32 128 stage-idx: 4 kv-residency: 'hbm))
            (p5-l1   (solve-ascend-davinci-attn-island 5  32 4 32 128 stage-idx: 5 kv-residency: 'l1-spine)))
        (check (ascend-ub-cube-dispatch-plan-island p16-hbm) => 'ping-pong-ub-packed-cube)
        (check (< (ascend-ub-cube-dispatch-plan-cube-uj p16-hbm) (ascend-ub-cube-dispatch-plan-vector-uj p16-hbm)) => #t)
        (check (ascend-ub-cube-dispatch-plan-island p5-l1) => 'ping-pong-ub-packed-cube)
        (check (not (= (ascend-ub-cube-dispatch-plan-cube-read-bank p5-l1)
                       (ascend-ub-cube-dispatch-plan-vector-write-bank p5-l1))) => #t))
      ;; 4. Thermal cap below 31,000 mW (`20,000 mW`) auto-demotes fail-safe to `asymmetric-vector-ub`
      (let ((p-therm (solve-ascend-davinci-attn-island 32 32 4 32 128 thermal-cap-mw: 20000)))
        (check (ascend-ub-cube-dispatch-plan-island p-therm) => 'asymmetric-vector-ub)))

    (test-case "Profile-driven Phase-Split MIMO 8x8 Dark-Slot & CPS Megakernel Wave Solvers"
      (let* ((prof (active-accelerator-profile))
             ;; Dense phase: 8/8 rows (2 primary + 3 Tree-WY + 1 dirty scrub + 2 alien) -> 100% util, 0 extra DRAM
             (m-dense (solve-mimo-dark-slot-wave-plan
                        prof 'linear 'q4_0 4096 2560
                        'dense-projection 2 3 1 2 0 #b0011 #b0111))
             ;; Attention phase: alien dense rows MUST be masked out fail-closed
             (m-attn-bad (solve-mimo-dark-slot-wave-plan
                           prof 'linear 'q4_0 4096 2560
                           'attention-or-gdn 2 3 1 2 0 #b0011 #b0111))
             ;; Routed MoE phase: off-spine expert bit MUST be rejected fail-closed
             (m-moe-bad (solve-mimo-dark-slot-wave-plan
                          prof 'linear 'q4_0 4096 2560
                          'routed-moe 2 3 1 0 0 #b1001 #b0111))
             ;; Profile-driven Ordered-Spine 0-ULP E-Graph -> CPS Persistent Megakernel lowering
             (ast '(moe-routed-ffn
                     spine-moe-k
                     (gqa-super-attn
                       spine-attn-seq
                       (gdn-wy-recurrence
                         spine-gdn-wy
                         (tile-mma-ordered
                           spine-qkv-k
                           row-major
                           (prologue-rmsnorm (tile-load x-act row-major 24 4096) 22 4096)
                           (tile-load w-qkv row-major 24 8192)
                           44
                           12288)
                         48
                         16384)
                       52
                       24576)
                     54
                     24576))
             (cps-res (solve-cps-megakernel-wave-plan prof ast 2 #f #t 3 64 1280))
             (cps-mk  (cdr (assq 'megakernel cps-res))))
        (check (.@ m-dense admitted?) => #t)
        (check (.@ m-dense effective-batch) => 8)
        (check (= (.@ m-dense matrix-utilization-pct) 100.0) => #t)
        (check (.@ m-dense extra-weight-dram-bytes) => 0)
        (check (tile-dispatch-plan? (.@ m-dense dispatch-plan)) => #t)
        (check (.@ m-attn-bad admitted?) => #f)
        (check (.@ m-attn-bad reason) => 'mimo-attention-phase-masks-alien-rows)
        (check (.@ m-moe-bad admitted?) => #f)
        (check (.@ m-moe-bad reason) => 'mimo-off-spine-moe-expert-rejected)
        (check (>= (cdr (assq 'egraph-merges cps-res)) 3) => #t)
        (check (.@ cps-mk admitted?) => #t)
        (check (.@ cps-mk fence-protocol) => 'msl-coherent-device-release-acquire)
        (check (>= (.@ cps-mk super-stage-count) 3) => #t)))))
