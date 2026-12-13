;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;;   MeshResidencyGovernor (`REQ-DELC-56`, `RT-181..RT-187`)
;;;
;;; Exercises live pure-Scheme `:clan/poo` + tracked CLOS-MOP + SRFI-230
;;; MeshResidencyGovernor across all 6 mesh/continuation/off-heap/lineage planes
;;; under healthy, warn, hard-pressure, and breaker-OPEN regimes via the live
;;; single-authority horizon probe.

(import :std/test
        :tao3k/kontinuum/runtime/substrate-bridge/slice-residency-governor
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/runtime/residency/features/triple-overlap-scheduler/scheduler
        :tao3k/kontinuum/runtime/residency/features/request-cascade/single-flight-forest
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session)

(export mesh-residency-governor-test)

(def (%with-mesh-probe admit-gpu? pressure-lvl mem-admit? thunk)
  (let ((saved (slice-residency-horizon-probe)))
    (dynamic-wind
      (lambda ()
        (slice-residency-register-horizon-probe!
          (lambda () (values admit-gpu? pressure-lvl mem-admit?))))
      thunk
      (lambda ()
        (slice-residency-register-horizon-probe! saved)))))

(def mesh-residency-governor-test
  (test-suite "MeshResidencyGovernor Adversarial Closure (REQ-DELC-56, RT-181..RT-187)"

    (test-case "RT-187: 5-mode C4-linearized policy hierarchy & lock-free SRFI-230 telemetry"
      (mesh-residency-governor-reset!)
      ;; Strict 5-mode precedence: zero-gpu > reclaim > breaker-deny > pressure-contracted > adaptive-full
      (check (mesh-residency-select-mode DefaultMeshResidencyPolicy. #t #t #f #f 3)
             => 'zero-gpu-metadata-bypass)
      (check (mesh-residency-select-mode DefaultMeshResidencyPolicy. #f #t #f #f 3)
             => 'reclaim-and-shed-only)
      (check (mesh-residency-select-mode DefaultMeshResidencyPolicy. #f #f #f #t 0)
             => 'fail-closed-breaker-deny)
      (check (mesh-residency-select-mode DefaultMeshResidencyPolicy. #f #f #t #f 0)
             => 'fail-closed-breaker-deny)
      (check (mesh-residency-select-mode DefaultMeshResidencyPolicy. #f #f #t #t 3)
             => 'fail-closed-breaker-deny)
      (check (mesh-residency-select-mode DefaultMeshResidencyPolicy. #f #f #t #t 1)
             => 'pressure-contracted-mesh)
      (check (mesh-residency-select-mode DefaultMeshResidencyPolicy. #f #f #t #t 0)
             => 'adaptive-full-mesh)
      ;; Mode ranks strictly ordered
      (check (> (mesh-residency-mode-rank 'zero-gpu-metadata-bypass)
                (mesh-residency-mode-rank 'reclaim-and-shed-only)) => #t)
      (check (> (mesh-residency-mode-rank 'reclaim-and-shed-only)
                (mesh-residency-mode-rank 'fail-closed-breaker-deny)) => #t)
      (check (> (mesh-residency-mode-rank 'fail-closed-breaker-deny)
                (mesh-residency-mode-rank 'pressure-contracted-mesh)) => #t)
      (check (> (mesh-residency-mode-rank 'pressure-contracted-mesh)
                (mesh-residency-mode-rank 'adaptive-full-mesh)) => #t)
      ;; Tracked CLOS-MOP capability inheritance
      (let ((caps (mesh-residency-policy-capabilities DefaultMeshResidencyPolicy.)))
        (check (pair? (memq 'branch-steal-epoch-and-lease-governor caps)) => #t)
        (check (pair? (memq 'offheap-session-lane-and-slab-governor caps)) => #t)
        (check (pair? (memq 'lineage-pool-spec-and-publish-governor caps)) => #t))
      ;; Policy admissibility mirrors breaker state while keeping zero-gpu & reclaim immune
      (check (mesh-residency-policy-admissible? DefaultMeshResidencyPolicy. #t #f #f #f 3) => #t)
      (check (mesh-residency-policy-admissible? DefaultMeshResidencyPolicy. #f #t #f #f 3) => #t)
      (check (mesh-residency-policy-admissible? DefaultMeshResidencyPolicy. #f #f #f #f 3) => #f))

    (test-case "RT-181 & RT-183 & RT-185: Antitone lease, draft-W & off-heap lane contraction"
      ;; Branch lease contraction: 5000 -> 2500 -> 1250 -> 250 (OPEN)
      (check (mesh-residency-branch-lease-ms 5000 #t #t 0) => 5000)
      (check (mesh-residency-branch-lease-ms 5000 #t #t 1) => 2500)
      (check (mesh-residency-branch-lease-ms 5000 #t #t 2) => 1250)
      (check (mesh-residency-branch-lease-ms 5000 #f #t 0) => 250)
      (check (mesh-residency-branch-steal-admissible? #f #t 0) => #f)
      (check (mesh-residency-branch-steal-admissible? #t #t 0) => #t)
      ;; Spec-memo draft W contraction: 63 -> 16 -> 4 -> 0 (OPEN)
      (check (mesh-residency-effective-draft-w 63 #t #t 0) => 63)
      (check (mesh-residency-effective-draft-w 63 #t #t 1) => 16)
      (check (mesh-residency-effective-draft-w 63 #t #t 2) => 4)
      (check (mesh-residency-effective-draft-w 63 #f #t 0) => 0)
      (check (mesh-residency-effective-draft-w 63 #t #f 0) => 0)
      ;; Off-heap lanes contraction: 8 -> 4 -> 1 -> 0 (OPEN)
      (check (mesh-residency-effective-offheap-lanes 8 8 #t #t 0) => 8)
      (check (mesh-residency-effective-offheap-lanes 8 8 #t #t 1) => 4)
      (check (mesh-residency-effective-offheap-lanes 8 8 #t #t 2) => 1)
      (check (mesh-residency-effective-offheap-lanes 8 8 #f #t 0) => 0)
      (check (mesh-residency-offheap-admissible? #f #t 0) => #f))

    (test-case "RT-182: Triple-overlap scheduler fail-closed wave firewall & P-worker contraction"
      (mesh-residency-governor-reset!)
      (let ((coord (open-triple-overlap-coordinator! p-workers: 4 staging-bytes: 0)))
        (dynamic-wind void
          (lambda ()
            ;; Under lvl=1, P-workers contracts 4 -> 2
            (%with-mesh-probe #t 1 #t
              (lambda ()
                (let-values (((g p e stats)
                              (triple-overlap-run-wave!
                                coord
                                (lambda () 'gpu-ok)
                                (lambda (pw) pw)
                                (lambda () 'ecore-ok))))
                  (check g => 'gpu-ok)
                  (check p => 2)
                  (check e => 'ecore-ok)
                  (check (cdr (assq 'effective-p-workers stats)) => 2))))
            ;; Under breaker OPEN, wave fails closed WITHOUT running gpu/pcore/ecore thunks!
            (let ((ran? #f))
              (%with-mesh-probe #f 3 #f
                (lambda ()
                  (let-values (((g p e stats)
                                (triple-overlap-run-wave!
                                  coord
                                  (lambda () (set! ran? #t) 'bad)
                                  (lambda (_pw) (set! ran? #t) 'bad)
                                  (lambda () (set! ran? #t) 'bad))))
                    (check g => 'residency-breaker-open)
                    (check p => #f)
                    (check e => #f)
                    (check ran? => #f)
                    (check (cdr (assq 'residency-suppressed stats)) => #t)
                    (check (>= (cdr (assq 'pressure-suppressions (triple-overlap-stats coord))) 1) => #t))))))
          ;; Close remains 100% breaker-immune even under OPEN
          (lambda ()
            (%with-mesh-probe #f 3 #f
              (lambda () (close-triple-overlap-coordinator! coord)))))))

    (test-case "RT-184: Single-flight breaker-immune memo-hit & retract vs fail-closed new leader"
      (mesh-residency-governor-reset!)
      (let ((sf (new-single-flight-forest max-memo: 16))
            (k1 (make-u8vector 32 1))
            (k2 (make-u8vector 32 2)))
        ;; Healthy: populate k1 via leader
        (%with-mesh-probe #t 0 #t
          (lambda ()
            (let-values (((role val) (single-flight-run! sf k1 1 10 (lambda () 'v1))))
              (check role => 'leader)
              (check val => 'v1))))
        ;; Under breaker OPEN:
        ;; 1) Cached k1 STILL succeeds via lock-free zero-GPU 'memo-hit!
        ;; 2) Uncached k2 fails closed ('residency-breaker-open) without calling compute-thunk!
        ;; 3) Bypass opaque-top? also fails closed under OPEN!
        ;; 4) Retract zones remains 100% breaker-immune!
        (let ((called? #f))
          (%with-mesh-probe #f 3 #f
            (lambda ()
              (let-values (((r1 v1) (single-flight-run! sf k1 1 10 (lambda () (set! called? #t) 'bad))))
                (check r1 => 'memo-hit)
                (check v1 => 'v1)
                (check called? => #f))
              (let-values (((r2 v2) (single-flight-run! sf k2 2 10 (lambda () (set! called? #t) 'bad))))
                (check r2 => 'residency-breaker-open)
                (check v2 => #f)
                (check called? => #f))
              (let-values (((r3 v3) (single-flight-run! sf k2 2 10 (lambda () (set! called? #t) 'bad) opaque-top?: #t)))
                (check r3 => 'residency-breaker-open)
                (check v3 => #f)
                (check called? => #f))
              (let-values (((ev pois) (single-flight-retract-zones! sf 1)))
                (check ev => 1)
                (check pois => 0))
              (check (>= (cdr (assq 'breaker-denials (single-flight-stats sf))) 2) => #t))))))

    (test-case "RT-186: Lineage pool parse-spec-options antitone collapse & publish pressure gate"
      (mesh-residency-governor-reset!)
      (let ((req-fixed (hash ("speculative_w" 63) ("speculative_branches" 4)))
            (req-auto  (hash ("execution_mode" "auto") ("speculative_branches" 4))))
        ;; Healthy lvl=0: full (63, 4) and (-1, 4)
        (%with-mesh-probe #t 0 #t
          (lambda ()
            (let-values (((w b _c _v _d) (parse-spec-options req-fixed #f)))
              (check w => 63)
              (check b => 4))
            (let-values (((w b _c _v _d) (parse-spec-options req-auto #f)))
              (check w => -1)
              (check b => 4))))
        ;; Warn lvl=1: (16, 2)
        (%with-mesh-probe #t 1 #t
          (lambda ()
            (let-values (((w b _c _v _d) (parse-spec-options req-fixed #f)))
              (check w => 16)
              (check b => 2))))
        ;; Hard lvl=2: (4, 1) and auto clamped to (4, 1), publish gated off
        (%with-mesh-probe #t 2 #t
          (lambda ()
            (let-values (((w b _c _v _d) (parse-spec-options req-fixed #f)))
              (check w => 4)
              (check b => 1))
            (let-values (((w b _c _v _d) (parse-spec-options req-auto #f)))
              (check w => 4)
              (check b => 1))
            (check (mesh-residency-lineage-publish-admissible? #t #t 2) => #f)))
        ;; Breaker OPEN: collapses BOTH fixed and auto to (0, 1); cleanup/metrics stay open
        (%with-mesh-probe #f 3 #f
          (lambda ()
            (let-values (((w b _c _v _d) (parse-spec-options req-fixed #f)))
              (check w => 0)
              (check b => 1))
            (let-values (((w b _c _v _d) (parse-spec-options req-auto #f)))
              (check w => 0)
              (check b => 1))
            (check (hash-table? (lineage-pool-metrics)) => #t)
            (clear-lineage-pool!)))))))
