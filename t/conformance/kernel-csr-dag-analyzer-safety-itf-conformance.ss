;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/kernel_csr_dag_analyzer_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/kernel-csr-dag-analyzer-safety-attack.json`
;;; directly to REAL production module
;;; `kernel/tile-schedule/graph-dag-analyzer.ss`.

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .o .@)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/kernel/tile-schedule/graph-dag-analyzer)

(include "itf-harness.ss")

(def (assert-false! lbl v) (assert-true! lbl (not v)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def %test-accel-profile
  (.o name: 'test-csr-accel
      bandwidth-gbps: 400
      l2-bandwidth-gbps: 1600
      mma-tflops-x10: 600
      simd-tflops-x10: 150
      mma-stage-overhead-us: 2
      mem-compute-overlap-pct: 50
      core-sram-bytes: 32768
      max-live-mma-tiles: 4
      compute-units: 16
      min-tgs-per-core: 2
      fp16-mma-2x?: #t
      async-blit-us: 3
      recur-replay-base-us: 8))

(def (replay-backward-attack-trace! root)
  (let ((steps (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (c-cyc   (jint (jref st "cycleDetected")))
               (c-oob   (jint (jref st "oobAccesses")))
               ;; Real cyclic speculative tree (1 <-> 2) and truncated buffer (len 4, n=5)
               (cyc-ok  (certify-spec-tree-csr (s32vector -1 2 1) 3))
               (oob-ok  (certify-spec-tree-csr (s32vector -1 0 1 2) 5))
               (cyc-v   (if cyc-ok 1 0))
               (oob-v   (if oob-ok 1 0)))
          (assert-eq! 'attack-zero-cycle cyc-v c-cyc)
          (assert-eq! 'attack-zero-oob oob-v c-oob)))
      steps)))

(def (make-chain-nodes n)
  (let ((v (make-vector n #f)))
    (do ((i 0 (fx+ i 1))) ((fx= i n) v)
      (vector-set! v i
        (make-op-dag-node
          i
          (if (fx= (fxmodulo i 2) 0) 'rmsnorm 'linear-qkv)
          'bf16
          256
          256
          (if (fx= i 0) '(input) (list (fx- i 1)))
          (list i))))))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((states (jlist (jref root "states"))))
        (for-each
          (lambda (st)
            (let* ((act   (jstr st "lastAction"))
                   (q-n   (jint (jref st "nodeCount")))
                   (q-dc  (jint (jref st "dirtyConeSize")))
                   (q-cyc (jint (jref st "cycleDetected")))
                   (q-oob (jint (jref st "oobAccesses")))
                   (pars  (make-s32vector 6 0)))
              (s32vector-set! pars 0 -1)
              (do ((i 1 (fx+ i 1))) ((fx= i q-n))
                (s32vector-set! pars i (fx- i 1)))
              (assert-true! 'itf-tree-certified (certify-spec-tree-csr pars q-n))
              (when (and (string=? act "dirty-cone") (fx> q-dc 0))
                (let* ((nodes (make-chain-nodes q-n))
                       (dirty-idx (fx- q-n q-dc))
                       (cone (compute-dirty-op-cone nodes (list dirty-idx))))
                  (assert-eq! 'itf-dirty-cone-len (length cone) q-dc)))
              (assert-eq! 'itf-zero-cycle 0 q-cyc)
              (assert-eq! 'itf-zero-oob 0 q-oob)))
          states)))))

(def (probe-boundary-csr-dag-analyzer!)
  ;; 1. certify-spec-tree-csr valid & fail-closed boundaries
  (assert-true!  'tree-root-only (certify-spec-tree-csr (s32vector -1) 1))
  (assert-true!  'tree-branching (certify-spec-tree-csr (s32vector -1 0 0 1 2) 5))
  (assert-false! 'tree-n-zero    (certify-spec-tree-csr (s32vector -1) 0))
  (assert-false! 'tree-n-neg     (certify-spec-tree-csr (s32vector -1) -1))
  (assert-false! 'tree-not-s32   (certify-spec-tree-csr '(-1 0) 2))
  (assert-false! 'tree-truncated (certify-spec-tree-csr (s32vector -1 0) 3))
  (assert-false! 'tree-bad-root  (certify-spec-tree-csr (s32vector 0 0) 2))
  (assert-false! 'tree-self-loop (certify-spec-tree-csr (s32vector -1 1) 2))
  (assert-false! 'tree-2-cycle   (certify-spec-tree-csr (s32vector -1 2 1) 3))
  (assert-false! 'tree-neg-par   (certify-spec-tree-csr (s32vector -1 -1) 2))
  (assert-false! 'tree-oob-par   (certify-spec-tree-csr (s32vector -1 2) 2))

  ;; 2. build-op-dependency-graph, analyze-profile-critical-path, compute-dirty-op-cone
  (let* ((n0 (make-op-dag-node 0 'rmsnorm 'bf16 128 128 '(in) '(b0)))
         (n1 (make-op-dag-node 1 'linear-qkv 'bf16 256 128 '(b0) '(b1)))
         (n2 (make-op-dag-node 2 'rmsnorm 'bf16 256 256 '(b0) '(b2)))
         (n3 (make-op-dag-node 3 'rmsnorm 'bf16 256 256 '(b1 b2 b1) '(out)))
         (nodes (vector n0 n1 n2 n3))
         (rep (analyze-profile-critical-path nodes %test-accel-profile 4 #t))
         (rep0 (analyze-profile-critical-path (vector) %test-accel-profile 0 #t))
         (cone1 (compute-dirty-op-cone nodes '(1)))
         (cone0 (compute-dirty-op-cone nodes '(0))))
    (assert-true! 'rep-acyclic (critical-path-report-acyclic? rep))
    (assert-eq!   'rep-feature (critical-path-report-feature-name rep) 'csr-dag-analyzer)
    (assert-eq!   'rep-count (critical-path-report-op-count rep) 4)
    (assert-true! 'rep-tot-pos (> (critical-path-report-total-critical-us rep) 0.0))
    (assert-true! 'rep-bn-pos (> (critical-path-report-bottleneck-us rep) 0.0))
    (assert-eq!   'rep-topo-len (length (critical-path-report-topo-order rep)) 4)
    ;; Empty graph fail-safe: bottleneck-us is 0.0 (not -1.0)
    (assert-eq!   'rep0-count (critical-path-report-op-count rep0) 0)
    (assert-eq!   'rep0-bn-zero (critical-path-report-bottleneck-us rep0) 0.0)
    ;; Dirty cone propagation
    (assert-eq!   'cone1-len (length cone1) 2)
    (assert-true! 'cone1-has-3 (and (memv 3 cone1) #t))
    (assert-eq!   'cone0-all-4 (length cone0) 4))

  ;; 3. Prototype interface `CsrSccGraphAnalyzer.`
  (assert-eq! 'proto-feature (.@ CsrSccGraphAnalyzer. feature-name) 'csr-dag-analyzer)
  (assert-true! 'proto-0ulp (.@ CsrSccGraphAnalyzer. zero-ulp-exact?))
  (assert-true! 'proto-cert ((.@ CsrSccGraphAnalyzer. .certify-spec-tree) (s32vector -1 0 1) 3)))

(def (probe-concurrency-8thread-csr-storm!)
  (let* ((errs (make-atomic-fxbox 0))
         (nodes (make-chain-nodes 5))
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 40)
                            (let ((ok1 (certify-spec-tree-csr (s32vector -1 0 1 1 2) 5))
                                  (ok2 (not (certify-spec-tree-csr (s32vector -1 2 1) 3)))
                                  (ok3 (not (certify-spec-tree-csr (s32vector -1 0) 5)))
                                  (cone (compute-dirty-op-cone nodes '(2)))
                                  (rep  (analyze-profile-critical-path nodes %test-accel-profile 2 #t)))
                              (unless (and ok1 ok2 ok3
                                           (fx= (length cone) 3)
                                           (critical-path-report-acyclic? rep)
                                           (> (critical-path-report-total-critical-us rep) 0.0))
                                (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (assert-eq! 'storm-csr-zero-errors (atomic-fxbox-ref errs (memory-order acquire)) 0)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi kernel-csr-dag-analyzer-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-csr-dag-analyzer!)
  (emit-refute-probe! "boundary" "kernel-csr-dag-analyzer-safety:spec-tree-bounds-and-critical-path")
  (probe-concurrency-8thread-csr-storm!)
  (emit-refute-probe! "concurrency" "kernel-csr-dag-analyzer-safety:concurrent-8thread-dag-and-cert-storm"))
