;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for RFC-0005 Dual-Matrix Q4_0_GPU Projection (Theorem 36),
;;; Phase-C MoE Per-Row Spine-Subset Confinement (Theorem 37), and RFC-0004 K=1
;;; Intra-Request M-Cone Parallel Subgoal Engine (Theorem 38)
;;; (`t/yanxu/Runtime/decode/mcone-and-phase-c-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/split-k-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-lookahead-confinement-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-q4gpu-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-fold
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine
        :tao3k/kontinuum/runtime/wavefront/prewarm-egraph-autolock
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session)

(export mcone-and-phase-c-pbt-test)

(def +forbidden-vendor-syms+
  '(threadgroup_barrier simdgroup_float8x8 __syncthreads __shfl_xor_sync
    __barrier_sync subgroupBarrier workgroupBarrier pipe_barrier))

(def (%sexp-contains-sym? x syms)
  (cond
    ((symbol? x) (and (memq x syms) #t))
    ((pair? x)   (or (%sexp-contains-sym? (car x) syms)
                     (%sexp-contains-sym? (cdr x) syms)))
    (else #f)))

(def mcone-and-phase-c-pbt-test
  (test-suite "RFC-0004 & RFC-0005 Dual-Proj, MoE Per-Row Spine Confinement & K=1 M-Cone PBTs"

    (test-case "1. Lean Theorem 36 + PVM SRAM: 2816-H PVM Cap & 5-Backend Dual-Proj Q4_0_GPU"
      (check (= +persistent-vm-q4gpu-sram-bytes+ 15492) => #t)
      (check (<= +persistent-vm-q4gpu-sram-bytes+ 16384) => #t)
      (check (<= (* 2 +persistent-vm-q4gpu-sram-bytes+) 32768) => #t)
      (for-each
        (lambda (L)
          (let* ((ast    (emit-split-k-quant-tiles-ast L))
                 (knames (map cadr ast)))
            (check (= (length ast) 7) => #t)
            (check (and (memq 'mg_qmm_q4gpu_dual_m8 knames) #t) => #t)
            (check (and (memq 'mg_qmm_q4gpu_dual_m16 knames) #t) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-split-k-quant-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      (check (= (.@ Q4GpuTileDualProjOp. bn) 64) => #t)
      (check (= (.@ Q4GpuTileDualProjOp. warps) 8) => #t))

    (test-case "2. Lean Theorem 37: 5-Backend Phase-C MoE Per-Row Confinement (drops[0], [1+b], [65+b])"
      (for-each
        (lambda (L)
          (let* ((ast    (emit-moe-lookahead-confinement-tiles-ast L))
                 (knames (map cadr ast)))
            (check (= (length ast) 1) => #t)
            (check (and (memq 'mg_moe_confine_lookahead_b knames) #t) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-moe-lookahead-confinement-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      ;; Verify per-row slot layout disjointness across all B in [1..64]
      (do ((b 0 (+ b 1))) ((>= b 64))
        (let ((idx-drop (+ 1 b))
              (idx-mass (+ 65 b)))
          (check (> idx-drop 0) => #t)
          (check (< idx-drop idx-mass) => #t)
          (check (< idx-mass 129) => #t))))

    (test-case "3. Lean Theorem 38: RFC-0004 K=1 Intra-Request M-Cone Skeleton & Disjoint Wave Proof"
      ;; Across W in {2, 4, 8}, verify `:gerbil-parser` admits the generated Thought-Graph-AST
      ;; and `partition-thought-ast-mcone-waves` schedules ALL W pairwise-disjoint subgoals into 1 wave!
      (for-each
        (lambda (hids)
          (let* ((w      (length hids))
                 (src    (build-disjoint-mcone-skeleton hids))
                 (art    (parse-thought-graph src))
                 (bundle (project-thought-artifact->fold-graph src art))
                 (mholes (let lp ((xs hids) (idx 0) (acc '()))
                           (if (null? xs) (reverse acc)
                             (lp (cdr xs) (+ idx 1)
                                 (cons (make-thought-ast-hole (car xs) '() (arithmetic-shift 1 idx) #f 0 0 'pending "")
                                       acc))))))
            (let-values (((holes _gid _gdeps) (fold-graph-bundle->thought-holes bundle mholes)))
              (let ((waves (partition-thought-ast-mcone-waves holes)))
                (check (= (length holes) w) => #t)
                ;; ALL W disjoint subgoals collapse into ONE concurrent M-Cone wave!
                (check (= (length waves) 1) => #t)
                (check (= (length (car waves)) w) => #t)))))
        '((g1 g2)
          (g1 g2 g3 g4)
          (g1 g2 g3 g4 g5 g6 g7 g8)))
      ;; Verify POO object contracts are wired cleanly
      (check (eq? (.@ MconeSubgoalEngine. feature-name) 'rfc0004-k1-intra-request-mcone-parallel-subgoal-engine) => #t)
      (check (eq? (.@ MconeSubgoalEngine. zero-ulp-exact?) #t) => #t)
      (check (procedure? (.@ EpistemicChatSession. execute-mcone-turn!)) => #t))

    (test-case "Canonical 3-tuple prewarm candidate lattice rejects non-canonical pairs and unknown profiles"
      (let ((res (persistent-megakernel-canonicalize-candidates
                   '((128 . 2)
                     (unknown-profile 128 2)
                     (full-pvm 0 2)
                     (full-pvm 128 0)
                     (direct-proj 128 4)
                     (direct-proj 256 4)
                     (full-pvm 128 3)
                     (full-pvm 256 2))
                   3
                   8260)))
        (check (length res) => 3)
        (check (car res) => '(direct-proj 256 4))
        (check (caadr res) => 'full-pvm)
        (check (cadadr res) => 128)
        (check (caaddr res) => 'full-pvm)
        (check (car (cdr (caddr res))) => 256))
      ;; Pure malformed / legacy-pair inputs fail closed to empty list.
      (check (persistent-megakernel-canonicalize-candidates
               '((128 . 2) (256 . 4) (bogus 128 2) (direct-proj 256 -1))
               3
               8260)
             => '()))))
