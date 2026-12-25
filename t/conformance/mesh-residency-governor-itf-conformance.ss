;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/mesh_residency_governor_spec.qnt` directly to the REAL
;;; production Gerbil module:
;;;   - `runtime/residency/mesh-residency-governor.ss`

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor)

(include "itf-harness.ss")

(def (jbool st key)
  (if (jref st key) #t #f))

(def (expected-mode admit-gpu? mem-admit? lvl)
  (cond
   ((or (not admit-gpu?) (not mem-admit?) (>= lvl 3)) 'fail-closed-breaker-deny)
   ((>= lvl 1) 'pressure-contracted-mesh)
   (else 'adaptive-full-mesh)))

(def (replay-backward-attack-trace! root)
  (let ((steps (let ((s (jref root "steps"))) (if (vector? s) (vector->list s) s))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (lvl     (jint (jref st "pressureLvl")))
               (claimed (jint (jref st "leaseMs")))
               (real-ms (mesh-residency-branch-lease-ms 500 #t #t lvl)))
          (assert-eq! 'backward-attack-branch-lease-ms real-ms claimed)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (call-with-input-file path read-all-as-string))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let* ((states (let ((s (jref root "states"))) (if (vector? s) (vector->list s) s)))
             (st0    (car states)))
        (let lp ((rest states)
                 (prev-ep     (jint (jref st0 "victimEpoch")))
                 (prev-sden   (jint (jref st0 "stealDeniedUnderOpen")))
                 (prev-tsup   (jint (jref st0 "tripleSuppressedUnderOpen")))
                 (idx 0))
          (when (pair? rest)
            (let* ((st      (car rest))
                   (admit?  (jbool st "admitGpu"))
                   (mem?    (jbool st "memAdmit"))
                   (lvl     (jint (jref st "pressureLvl")))
                   (open?   (or (not admit?) (not mem?) (>= lvl 3)))
                   (ep      (jint (jref st "victimEpoch")))
                   (sden    (jint (jref st "stealDeniedUnderOpen")))
                   (tsup    (jint (jref st "tripleSuppressedUnderOpen")))
                   (memo-sz (jint (jref st "sfRemoteMemoSize")))
                   (mode    (classify-mesh-residency-mode #f #f admit? mem? lvl)))
              (assert-eq! 'mode-match mode (expected-mode admit? mem? lvl))
              (assert-eq! 'mop-select-mode
                (mesh-residency-select-mode DefaultMeshResidencyPolicy. #f #f admit? mem? lvl)
                mode)
              (assert-eq! 'mop-admissible
                (mesh-residency-policy-admissible? DefaultMeshResidencyPolicy. #f #f admit? mem? lvl)
                (not open?))
              (assert-eq! 'dispatch-admissible
                (mesh-residency-dispatch-admissible? admit? mem? lvl)
                (not open?))
              (assert-eq! 'branch-steal-admissible
                (mesh-residency-branch-steal-admissible? admit? mem? lvl)
                (not open?))
              (assert-eq! 'triple-overlap-admissible
                (mesh-residency-triple-overlap-admissible? admit? mem? lvl)
                (not open?))
              (assert-eq! 'sf-leader-admissible
                (mesh-residency-sf-leader-admissible? admit? mem? lvl)
                (not open?))
              (assert-eq! 'offheap-admissible
                (mesh-residency-offheap-admissible? admit? mem? lvl)
                (not open?))
              (assert-eq! 'lineage-publish-admissible
                (mesh-residency-lineage-publish-admissible? admit? mem? lvl)
                (and admit? mem? (< lvl 2)))
              (when (> sden prev-sden)
                (assert-eq! 'steal-denied-requires-open
                  (mesh-residency-branch-steal-admissible? admit? mem? lvl) #f))
              (when (> tsup prev-tsup)
                (assert-eq! 'triple-suppressed-requires-open
                  (mesh-residency-triple-overlap-admissible? admit? mem? lvl) #f))
              (assert-true! 'epoch-monotonic (>= ep prev-ep))
              (assert-eq! 'no-epoch-regression (jbool st "epochRegressed") #f)
              (assert-eq! 'no-steal-under-open (jint (jref st "stealAdmittedUnderOpen")) 0)
              (assert-eq! 'no-triple-under-open (jint (jref st "tripleGpuUnderOpen")) 0)
              (assert-eq! 'no-spec-draft-under-open (jint (jref st "specDraftUnderOpen")) 0)
              (assert-eq! 'no-sf-leader-under-open (jint (jref st "sfLeaderUnderOpen")) 0)
              (assert-eq! 'no-offheap-leaks (jint (jref st "offheapLeakedSlots")) 0)
              (assert-eq! 'no-offheap-under-open (jint (jref st "offheapAdmittedUnderOpen")) 0)
              (assert-eq! 'no-lineage-under-open (jint (jref st "lineagePublishUnderOpenOrHard")) 0)
              (assert-eq! 'no-lineage-open-spec (jint (jref st "lineageOpenSpecViolations")) 0)
              (assert-eq! 'no-mode-split-brain (jint (jref st "modeSplitBrainViolations")) 0)
              (assert-true! 'sf-remote-memo-bounded
                (<= memo-sz (max 0 +mrg-sf-remote-memo-default-cap+)))
              (when open?
                (assert-eq! 'memo-cap-zero-open (mesh-residency-effective-memo-cap 2048 admit? mem? lvl) 0)
                (assert-eq! 'draft-w-zero-open (mesh-residency-effective-draft-w 63 admit? mem? lvl) 0)
                (assert-eq! 'offheap-lanes-zero-open (mesh-residency-effective-offheap-lanes 4 8 admit? mem? lvl) 0))
              (lp (cdr rest) ep sden tsup (+ idx 1)))))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): pressure clamp, strict antitonicity across ALL levels (incl. OPEN),
  ;; zero-GPU/reclaim precedence, and mode/capability lattice
  (assert-eq! 'zero-gpu-top (classify-mesh-residency-mode #t #t #f #f 3) 'zero-gpu-metadata-bypass)
  (assert-eq! 'reclaim-second (classify-mesh-residency-mode #f #t #f #f 3) 'reclaim-and-shed-only)
  (assert-eq! 'clamp-neg-lvl (classify-mesh-residency-mode #f #f #t #t -5) 'adaptive-full-mesh)
  (assert-eq! 'clamp-zero-lvl (classify-mesh-residency-mode #f #f #t #t 0) 'adaptive-full-mesh)
  (assert-eq! 'clamp-one-lvl (classify-mesh-residency-mode #f #f #t #t 1) 'pressure-contracted-mesh)
  (assert-eq! 'clamp-two-lvl (classify-mesh-residency-mode #f #f #t #t 2) 'pressure-contracted-mesh)
  (assert-eq! 'clamp-three-lvl (classify-mesh-residency-mode #f #f #t #t 3) 'fail-closed-breaker-deny)
  (assert-eq! 'clamp-high-lvl (classify-mesh-residency-mode #f #f #t #t 99) 'fail-closed-breaker-deny)
  (assert-eq! 'rank-order
    (list (mesh-residency-mode-rank 'zero-gpu-metadata-bypass)
          (mesh-residency-mode-rank 'reclaim-and-shed-only)
          (mesh-residency-mode-rank 'fail-closed-breaker-deny)
          (mesh-residency-mode-rank 'pressure-contracted-mesh)
          (mesh-residency-mode-rank 'adaptive-full-mesh))
    '(5 4 3 2 1))
  ;; Strict antitonicity of branch-lease across lvl 0..3 for small & large base-ms
  (for-each
    (lambda (base)
      (let ((l0 (mesh-residency-branch-lease-ms base #t #t 0))
            (l1 (mesh-residency-branch-lease-ms base #t #t 1))
            (l2 (mesh-residency-branch-lease-ms base #t #t 2))
            (l3 (mesh-residency-branch-lease-ms base #t #t 3))
            (lo (mesh-residency-branch-lease-ms base #f #t 0)))
        (assert-true! 'lease-antitone (and (>= l0 l1) (>= l1 l2) (>= l2 l3) (= l3 lo)))
        (assert-true! 'lease-open-cap (<= l3 +mrg-branch-lease-open-cap-ms+))))
    '(0 1 3 100 500 999 1000 5000))
  (assert-eq! 'lease-500-open (mesh-residency-branch-lease-ms 500 #t #t 3) 125)
  (assert-eq! 'lease-5000-open (mesh-residency-branch-lease-ms 5000 #f #t 0) 250)
  (assert-eq! 'p-workers-antitone
    (list (mesh-residency-effective-p-workers 8 #t #t 0)
          (mesh-residency-effective-p-workers 8 #t #t 1)
          (mesh-residency-effective-p-workers 8 #t #t 2)
          (mesh-residency-effective-p-workers 8 #t #t 3))
    '(8 4 1 1))
  (assert-eq! 'draft-w-antitone
    (list (mesh-residency-effective-draft-w 63 #t #t 0)
          (mesh-residency-effective-draft-w 63 #t #t 1)
          (mesh-residency-effective-draft-w 63 #t #t 2)
          (mesh-residency-effective-draft-w 63 #t #t 3))
    '(63 16 4 0))
  (assert-eq! 'memo-cap-antitone
    (list (mesh-residency-effective-memo-cap 2048 #t #t 0)
          (mesh-residency-effective-memo-cap 2048 #t #t 1)
          (mesh-residency-effective-memo-cap 2048 #t #t 2)
          (mesh-residency-effective-memo-cap 2048 #t #t 3))
    '(2048 1024 512 0))
  (assert-eq! 'offheap-lanes-antitone
    (list (mesh-residency-effective-offheap-lanes 8 4 #t #t 0)
          (mesh-residency-effective-offheap-lanes 8 4 #t #t 1)
          (mesh-residency-effective-offheap-lanes 8 4 #t #t 2)
          (mesh-residency-effective-offheap-lanes 8 4 #t #t 3))
    '(4 2 1 0))
  (assert-eq! 'lineage-spec-w-sentinel
    (list (mesh-residency-effective-lineage-spec-w -1 #t #t 1)
          (mesh-residency-effective-lineage-spec-w -1 #t #t 2)
          (mesh-residency-effective-lineage-spec-w -1 #t #t 3))
    '(-1 4 0))
  (assert-eq! 'lineage-branches-antitone
    (list (mesh-residency-effective-lineage-spec-branches 4 #t #t 0)
          (mesh-residency-effective-lineage-spec-branches 4 #t #t 1)
          (mesh-residency-effective-lineage-spec-branches 4 #t #t 2))
    '(4 2 1))
  (assert-true! 'policy-caps (pair? (mesh-residency-policy-capabilities DefaultMeshResidencyPolicy.)))
  (emit-refute-probe! "boundary" "mesh-residency-governor:antitone-branch-lease-open-and-clamp-bounds")

  ;; Probe 2 (concurrency): 4 concurrent threads hammering a fresh governor's atomic telemetry
  ;; (verifies eager POO slot materialization & exact lock-free atomic accounting)
  (let* ((gov (make-mesh-residency-governor))
         (ts  (map (lambda (_tid)
                     (spawn
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 50)
                             (mesh-residency-governor-record-branch-steal-suppression! gov)
                             (mesh-residency-governor-record-triple-overlap-suppression! gov)
                             (mesh-residency-governor-record-spec-memo-suppression! gov)
                             (mesh-residency-governor-record-sf-breaker-denial! gov)
                             (mesh-residency-governor-record-offheap-suppression! gov)
                             (mesh-residency-governor-record-lineage-suppression! gov)
                             (mesh-residency-governor-record-zero-gpu-bypass! gov)
                             (lp (+ i 1)))))))
                   '(0 1 2 3))))
    (for-each thread-join! ts)
    (let ((tel (mesh-residency-governor-telemetry gov)))
      (for-each
        (lambda (k) (assert-eq! k (cdr (assq k tel)) 200))
        '(branch-steal-suppressions triple-overlap-suppressions spec-memo-suppressions
          sf-breaker-denials offheap-suppressions lineage-suppressions zero-gpu-bypasses)))
    (mesh-residency-governor-reset! gov)
    (assert-eq! 'post-reset-zero
      (cdr (assq 'branch-steal-suppressions (mesh-residency-governor-telemetry gov)))
      0))
  (emit-refute-probe! "concurrency" "mesh-residency-governor:concurrent-eager-poo-telemetry-and-reset"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
