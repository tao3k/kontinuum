;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Seventh lazy witness replay shard (`causal-spec-tree` & `host-uma-process-lease`)
;;; loaded on demand by `t/conformance/algorithmic-witness-replay.ss` so lightweight
;;; witnesses stay sub-second and well under `h200000`.

(import "./witness-replay-common"
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/lease/host-uma-process-lease
        :tao3k/kontinuum/runtime/wavefront/causal-spec
        :tao3k/kontinuum/std/algorithms/epistemic-governor)

;; Witness #99 (`causal-spec-tree`):
;; Naive unguarded speculative tree accepts cycles, leaks descendants of retracted nodes,
;; and fails Theorem 16 disjointness or high-word 512-bit expert mask packing.
(def (replay-causal-spec-tree-naive-cycle-and-retract wit)
  (let* ((rseed (jint (jref wit "retractSeed")))
         (hexp  (jint (jref wit "highExpert")))
         (mexp  (jint (jref wit "maxExpert")))
         (cyc   (ascent-certify-spec-tree (s32vector -1 2 1) 3))
         (dag   (ascent-certify-spec-tree (s32vector -1 0 1 0) 4 (list rseed)))
         (ret   (causal-spec-tree-cert-retracted-nodes dag))
         (masks (causal-spec-tree-cert-ancestor-masks dag)))
    (register-causal-expert-analyzer! #f)
    (let* ((plan (ascent-govern-decode-experts
                   (list 0 1 2 3 4 hexp mexp)
                   '(0) '(1) (list (cons 2 hexp) (cons 3 4))
                   '(2 3) '(3) (list hexp) 4))
           (prot (append (causal-expert-budget-plan-must-pin plan)
                         (causal-expert-budget-plan-causal-active plan)))
           (ev   (causal-expert-budget-plan-safe-evict plan))
           (disjoint? (let lp ((xs ev))
                        (or (null? xs) (and (not (member (car xs) prot)) (lp (cdr xs))))))
           (m8   (pack-experts->u64-mask8 (list -1 hexp mexp 512))))
      (if (and (not (causal-spec-tree-cert-ok? cyc))
               (causal-spec-tree-cert-ok? dag)
               (member 1 ret) (member 2 ret) (not (member 3 ret))
               (= (u64vector-ref masks 2) 7)
               (= (u64vector-ref masks 3) 9)
               disjoint?
               (= (u64vector-ref m8 (fxarithmetic-shift-right hexp 6))
                  (arithmetic-shift 1 (fxand hexp 63)))
               (= (u64vector-ref m8 7) (arithmetic-shift 1 63)))
        (begin
          (displayln "[WITNESS-REJECTED] causal-spec-tree cycOk=" (causal-spec-tree-cert-ok? cyc)
                     " ret=" ret " disjoint=" disjoint?)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] cycOk=" (causal-spec-tree-cert-ok? cyc)
                     " ret=" ret " disjoint=" disjoint?)
          (exit 0))))))

;; Witness #102 (`host-uma-process-lease`):
;; Naive admission ignores lazy-mmap peer reservations, dual-primary exclusion,
;; static UMA ceiling, and warn-pressure background reload blocking.
(def (replay-host-uma-process-lease-naive-lazy-and-dual wit)
  (let* ((tot   (jint (jref wit "totalRamMb")))
         (avail (jint (jref wit "effectiveAvailMb")))
         (gcap  (jint (jref wit "gpuWorkingSetCapMb")))
         (req   (jint (jref wit "primaryReqMb")))
         (over  (jint (jref wit "staticOverCapMb")))
         (tel   (make-host-memory-telemetry
                  tot avail avail 4096 0 0 0 0 0 0 50 gcap 0 0 0 0 12 8 4 #t))
         (twarn (make-host-memory-telemetry
                  tot 20000 20000 4096 0 0 0 0 0 1 50 gcap 0 0 0 0 12 8 4 #t))
         (peer  (make-host-uma-process-reservation "uma-a" 81964 'primary req 0 req "gemma4" 1))
         (res   (host-uma-windowserver-reserve-mib HostUmaCrossProcessGuard. tot #t))
         (cap   (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel))
         (v2    (host-uma-classify-admission HostUmaCrossProcessGuard. tel (list peer) 'primary req #t 0.0))
         (vst   (host-uma-classify-admission HostUmaCrossProcessGuard. tel '() 'primary over #t 300.0))
         (bg?   (host-uma-bg-reload-pressure-safe? telemetry: twarn)))
    (if (and (= res 11468)
             (= cap 21300)
             (eq? (host-uma-admission-verdict-action v2) 'reject-timeout)
             (eq? (host-uma-admission-verdict-action vst) 'reject-static)
             (not bg?))
      (begin
        (displayln "[WITNESS-REJECTED] host-uma-process-lease res=" res " cap=" cap
                   " v2=" (host-uma-admission-verdict-action v2))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] res=" res " cap=" cap " v2=" v2)
        (exit 0)))))

;; Witness #39 (`epistemic-gain-calibration-governor`):
;; Naive eager JIT (`330 > 300`), uncalibrated SLC cascade (`1100 > 1000`), and
;; out-of-window micro-quanta (`200 us` over-sliced / `2000 us` VSync breach) degrade
;; net gain; real `std/algorithms/epistemic-governor.ss` rejects all four breaches.
(def (replay-epistemic-governor-negative-roi-and-double-tax wit)
  (let* ((k     (jint (jref wit "jitFilesK")))
         (d     (jint (jref wit "jitDeoptsD")))
         (cc    (jint (jref wit "jitCompileCost")))
         (cs    (jint (jref wit "jitSymCost")))
         (cd    (jint (jref wit "jitDirectCost")))
         (tries (jint (jref wit "slcTries")))
         (hits  (jint (jref wit "slcHits")))
         (cslc  (jint (jref wit "slcVerCost")))
         (cl3   (jint (jref wit "slcL3Cost")))
         (s-lo  (jint (jref wit "overSlicedUs")))
         (s-hi  (jint (jref wit "vsyncBreachUs")))
         (s-ok  (jint (jref wit "paretoSliceUs")))
         (jit-bad? (jit-positive-roi? k d cc cs cd))
         (jit-ok?  (jit-positive-roi? 5 0 cc cs cd))
         (slc-bad? (closed-set-ranker-admitted? hits tries cslc cl3))
         (slc-ok?  (closed-set-ranker-admitted? 5 tries cslc cl3))
         (p-lo?    (policy-within-envelope? (make-sealed-epistemic-policy 3 12 8 s-lo #f)))
         (p-hi?    (policy-within-envelope? (make-sealed-epistemic-policy 3 12 8 s-hi #f)))
         (p-ok?    (policy-within-envelope? (make-sealed-epistemic-policy 3 12 8 s-ok #f))))
    (if (and (not jit-bad?) jit-ok?
             (not slc-bad?) slc-ok?
             (not p-lo?) (not p-hi?) p-ok?)
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-governor rejected negative-ROI eager JIT (330>300), SLC double-tax (1100>1000), and out-of-window slices (200/2000 us)")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] jit-bad=" jit-bad? " slc-bad=" slc-bad?
                   " p-lo=" p-lo? " p-hi=" p-hi? " p-ok=" p-ok?)
        (exit 0)))))

(register-witness-shard-dispatch!
  (lambda (prop wit _exp _act)
    (cond
      ((string=? prop "naive-unguarded-spec-tree-and-retract-evict-match-ascent-causal-cert")
       (replay-causal-spec-tree-naive-cycle-and-retract wit))
      ((string=? prop "naive-lazy-mmap-and-dual-primary-respect-windowserver-uma-bound")
       (replay-host-uma-process-lease-naive-lazy-and-dual wit))
      ((string=? prop "naive-eager-jit-slc-cascade-and-unbounded-slice-preserve-positive-roi")
       (replay-epistemic-governor-negative-roi-and-double-tax wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT7] " prop)
       (exit 0)))))
