;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Adaptive fan-out Task Scheduler & Calibration Planner.
;;;
;;; Replaces hardcoded million-scale constants with live host probing:
;;;   1. Queries P-cores, E-cores, total cores, RAM, L2 cache, and cacheline size.
;;;   2. Runs a ~15-25 ms single-core calibration probe per workload class.
;;;   3. Computes adaptive unit counts, L2-resident wave sizes, and optimal
;;;      worker-tier counts bounded by BOTH wall-time budget (`KONTINUUM_BUDGET_MS`)
;;;      and host RAM ceiling (<= 4% host RAM by default).

(import :tao3k/kontinuum/benchmarks/lib/common)

(export recommend-worker-tier
        recommend-min-heap-mb
        calibrate-workload-rate
        plan-adaptive-units
        plan-l2-wave-size
        print-hardware-plan)

;;; Select optimal worker count for a workload class given host topology & VM procs:
;;; - 'p-core-optimal: caps to homogeneous Performance cores to avoid P/E barrier skew.
;;; - 'full-heterogeneous: uses all active VM processors (P+E).
(def (recommend-worker-tier hw vm-procs policy)
  (let ((p-cores (hw-ref hw 'p-cores)))
    (case policy
      ((p-core-optimal) (max 1 (min vm-procs p-cores)))
      ((full-heterogeneous) (max 1 vm-procs))
      (else (max 1 (min vm-procs p-cores))))))

;;; Recommended Gambit `-:m<KB>` young-nursery floor scaled to worker count
;;; (addresses upstream multi-core minor-GC barrier storm; 32 MB/worker, capped at 256 MB
;;; or 2% of host RAM).
(def (recommend-min-heap-mb hw workers)
  (let* ((ram-mb (hw-ref hw 'ram-mb))
         (ram-cap (max 32 (quotient ram-mb 50)))
         (desired (* (max 1 workers) 32)))
    (min 256 (min ram-cap (max 32 desired)))))

;;; Run a short calibration probe on `probe-fn` (takes unit count `n`), doubling
;;; `n` until elapsed >= ~15 ms (or cap reached), returning measured ops/sec.
(def (calibrate-workload-rate probe-fn init-n max-probe-n)
  (let loop ((n (max 1 init-n)))
    (let* ((t0 (now-s))
           (_ (probe-fn n))
           (dt (max 0.000001 (- (now-s) t0))))
      (if (or (>= dt 0.015) (>= (* n 2) max-probe-n))
        (/ (exact->inexact n) dt)
        (loop (* n 2))))))

;;; Compute hardware-adaptive unit count bounded by:
;;;   (a) wall-time budget (`budget-ms`) scaled by expected multi-core efficiency,
;;;   (b) memory budget (`ram-pct-cap` % of host RAM / `bytes-per-unit`),
;;;   (c) `[min-units, max-units]` safety clamps and clean divisibility by `align`.
(def (plan-adaptive-units hw workers rate-1c-ops-s bytes-per-unit
                          budget-ms ram-pct-cap min-units max-units align)
  (let* ((ram-mb (hw-ref hw 'ram-mb))
         (ram-bytes (* ram-mb 1024 1024))
         (mem-budget-bytes (quotient (* ram-bytes ram-pct-cap) 100))
         (mem-cap-units (if (> bytes-per-unit 0)
                          (max min-units (quotient mem-budget-bytes bytes-per-unit))
                          max-units))
         ;; Conservative scaling factor: sqrt-blended sub-linear estimate avoids runaway
         ;; wall times even if an upstream runtime lock or GC barrier degrades scaling.
         (scale-est (if (<= workers 1)
                      1.0
                      (min (exact->inexact workers)
                           (+ 1.0 (* 0.55 (- (exact->inexact workers) 1.0))))))
         (budget-s (/ (exact->inexact (max 50 budget-ms)) 1000.0))
         (time-est-units (inexact->exact (round (* rate-1c-ops-s scale-est budget-s))))
         (clamped (max min-units (min max-units (min mem-cap-units time-est-units))))
         (a (max 1 align))
         (aligned (* a (max 1 (quotient (+ clamped (quotient a 2)) a)))))
    (list aligned
          (list (cons 'rate-1c rate-1c-ops-s)
                (cons 'time-est time-est-units)
                (cons 'mem-cap mem-cap-units)
                (cons 'budget-ms budget-ms)))))

;;; Size per-wave task batch so each worker's active working set fits comfortably
;;; inside L2 cache (~25% of per-core L2 slice) while amortizing nursery barriers.
(def (plan-l2-wave-size hw workers bytes-per-task min-wave max-wave)
  (let* ((l2-bytes (* (hw-ref hw 'l2-cache-kb) 1024))
         (per-worker-l2 (max 65536 (quotient l2-bytes (max 1 (min workers 8)))))
         (target-bytes (quotient per-worker-l2 4))
         (raw (quotient target-bytes (max 64 bytes-per-task))))
    (max min-wave (min max-wave raw))))

(def (print-hardware-plan hw workers budget-ms)
  (let* ((p-cores (hw-ref hw 'p-cores))
         (e-cores (hw-ref hw 'e-cores))
         (total (hw-ref hw 'total-cores))
         (ram-mb (hw-ref hw 'ram-mb))
         (cl (hw-ref hw 'cacheline-bytes))
         (l2-kb (hw-ref hw 'l2-cache-kb))
         (gpu-mb (hw-ref hw 'gpu-working-set-mb))
         (rec-heap (recommend-min-heap-mb hw workers))
         (tier-note (if (and (> e-cores 0) (> workers p-cores))
                      "heterogeneous P+E (straggler-sensitive)"
                      "homogeneous P-core optimal")))
    (displayln "  [HwTopology] P-cores=" p-cores " E-cores=" e-cores " Total=" total
               " | RAM=" ram-mb " MB | L2=" l2-kb " KB | Cacheline=" cl " B"
               (if (> gpu-mb 0) (string-append " | MetalWS=" (number->string gpu-mb) " MB") ""))
    (displayln "  [HwPlan]     VM-procs=" (hw-ref hw 'vm-procs) " Active-workers=" workers
               " (" tier-note ") | Budget=" budget-ms " ms/class | Rec-MinHeap=" rec-heap " MB")))
