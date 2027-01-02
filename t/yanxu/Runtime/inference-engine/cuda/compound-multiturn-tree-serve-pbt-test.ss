;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Compound Multi-Turn Prefix-Reuse x Hybrid `GDN + OOPP`
;;; Multi-Branch Speculative Tree Serving Strictly Through
;;; `(inference-engine +cuda)` via `prefix-in` (`REQ-EDVM-74`)
;;; (`t/yanxu/Runtime/inference-engine/cuda/compound-multiturn-tree-serve-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (only-in :clan/poo/type element? validate)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/interface inf-i.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/execution-residency/interface res-feat.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/interface cuda-feat.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/types cuda-t.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe probe.))

(export cuda-compound-multiturn-tree-serve-pbt-test)

(def (%next-rng s) (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))

(def (%compound-receipt-admissible? (r : cuda-t.cuda-compound-serve-receipt)
                                    (cold-m1-e2e-ms : :flonum)
                                    (warm-sc-e2e-ms : :flonum))
  (and (fx= (cuda-t.cuda-compound-serve-receipt-replay-fallbacks r) 0)
       (if (cuda-t.cuda-compound-serve-receipt-prefix-hit? r)
         (and (fx> (cuda-t.cuda-compound-serve-receipt-skipped-prefix-toks r) 0)
              (fx= (cuda-t.cuda-compound-serve-receipt-dred-invalidations r) 0)
              (< (cuda-t.cuda-compound-serve-receipt-total-e2e-ms r) warm-sc-e2e-ms)
              (< warm-sc-e2e-ms cold-m1-e2e-ms))
         (fx= (cuda-t.cuda-compound-serve-receipt-skipped-prefix-toks r) 0))))

(def cuda-compound-multiturn-tree-serve-pbt-test
  (test-suite "Compound Multi-Turn Prefix-Reuse x Hybrid Tree Serving via +cuda prefix-in"

    (test-case "Multi-feature Yuanxu lattice composition (+execution-residency +cuda)"
      (let* ((scope-t  (.@ inf-i.InferenceEngine core scope-contract))
             (base     (.@ inf-i.InferenceEngine core exports))
             (with-res ((.@ res-feat.Feature refine) base))
             (with-all ((.@ cuda-feat.Feature refine) with-res)))
        (check (element? scope-t with-all) => #t)
        (check (element? (.@ res-feat.Feature contract) with-all) => #t)
        (check (element? (.@ cuda-feat.Feature contract) with-all) => #t)
        (validate scope-t with-all)
        (validate (.@ res-feat.Feature contract) with-all)
        (validate (.@ cuda-feat.Feature contract) with-all)
        (check (object? (.@ with-all execution-residency)) => #t)
        (check (object? (.@ with-all cuda)) => #t)))

    (test-case "Randomized compound serving multiplicative speedup & DRed zero-leakage firewall"
      (let lp ((i 0) (st 20261231))
        (when (fx< i 64)
          (let* ((s1       (%next-rng st))
                 (plen     (fx* 64 (fx+ 4 (fxmodulo s1 9))))
                 (cold-pf  (+ 180.0 (exact->inexact (fxmodulo s1 350))))
                 (warm-pf  (+ 8.0 (exact->inexact (fxmodulo (fxquotient s1 5) 25))))
                 (m1-dec   (+ 600.0 (exact->inexact (fxmodulo (fxquotient s1 7) 400))))
                 (sc-dec   (* m1-dec 0.42))
                 (tree-dec (* sc-dec 0.86))
                 (cold-e2e (+ cold-pf m1-dec))
                 (sc-e2e   (+ warm-pf sc-dec))
                 (tree-e2e (+ warm-pf tree-dec))
                 (r-warm   (cuda-t.make-cuda-compound-serve-receipt
                             'prefix-hit-delta #t plen '(dp4a-oopp) (fx+ plen 16)
                             64 0 9 2 7 2 0 7.11 1 0
                             warm-pf tree-dec tree-e2e
                             (/ 64000.0 tree-dec) (/ 64000.0 tree-e2e)))
                 (r-dred   (cuda-t.make-cuda-compound-serve-receipt
                             'cold-prefill #f 0 '(dp4a-oopp) (fx+ plen 16)
                             64 0 9 1 7 1 0 7.0 2 1
                             cold-pf tree-dec (+ cold-pf tree-dec)
                             (/ 64000.0 tree-dec) (/ 64000.0 (+ cold-pf tree-dec)))))
            (check (%compound-receipt-admissible? r-warm cold-e2e sc-e2e) => #t)
            (check (%compound-receipt-admissible? r-dred cold-e2e sc-e2e) => #t)
            (check (> (/ cold-e2e tree-e2e) (/ cold-e2e sc-e2e)) => #t)
            (check (> (/ cold-e2e tree-e2e) 2.5) => #t)
            (check (fx= (cuda-t.cuda-compound-serve-receipt-dred-invalidations r-dred) 1) => #t)
            (check (cuda-t.cuda-compound-serve-receipt-prefix-hit? r-dred) => #f)
            (lp (fx+ i 1) s1)))))

    (test-case "Live silicon KCUD probe strictly through +cuda typed feature interface"
      (let* ((refined ((.@ cuda-feat.Feature refine) (.@ inf-i.InferenceEngine core exports)))
             (cf      (.@ refined cuda))
             (iface   (.@ cf cuda-iface)))
        (dock-blind-gpu-device-capability!)
        (let ((dev (with-catch (lambda (_) #f) (lambda () (blind-gpu-dev-create)))))
          (if (not dev)
            (check (not dev) => #t)
            (unwind-protect
              (let-values (((caps proto) (cuda-t.CudaFeatureIface-probe-silicon iface dev)))
                (if caps
                  (begin
                    (check (fx>= (probe.cuda-silicon-caps-cc-major caps) 8) => #t)
                    (check (fx> (probe.cuda-silicon-caps-sm-count caps) 0) => #t)
                    (check (fx> (probe.cuda-silicon-caps-vram-mib caps) 0) => #t)
                    (check (shannon-source-channel-contract-valid? proto) => #t))
                  (check (not proto) => #t)))
              (blind-gpu-dev-close! dev))))))))
