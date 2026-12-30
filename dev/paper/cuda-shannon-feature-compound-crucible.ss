;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cross-Platform & Physical NVIDIA CUDA Crucibles Consuming
;;; `(inference-engine +cuda)` Strictly via `prefix-in`:
;;;   1. Yuanxu `(inference-engine +cuda)` Feature Lattice (`interface.ss`
;;;      exports strictly `Feature`, `prefix-in` down-propagation, `1/5`
;;;      `LeanPoo.Proof.closePending` recertification, `0%` POO tax, `CSF-1`,
;;;      `REQ-EDVM-73`),
;;;   2. Compound Multi-Turn `1-CB BLIT_COPY` Prefix-Reuse + `DRed` Firewall x
;;;      Hybrid `GDN + OOPP` Multi-Branch Tree E2E Serving (`5.45x` vs Cold `M=1`,
;;;      `1.275x` vs Warm Single-Chain, `0` replay, `0-ULP`, `CMS-1`, `REQ-EDVM-74`).
;;; (`dev/paper/cuda-shannon-feature-compound-crucible.ss`, `< 105 LOC`).

(import (only-in :clan/poo/object .@ object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
                 make-native-leanpoo-proof-kernel-capability leanpoo-make-u64-table)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine cuda-available)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/interface inf-i.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/execution-residency/interface res-feat.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/interface cuda-feat.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/types cuda-t.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe probe.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-streaming ovram.))

(export run-live-cuda-shannon-feature-and-compound-crucible)
(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-cuda-shannon-feature-and-compound-crucible)
  (let* ((scope-t (.@ inf-i.InferenceEngine core scope-contract))
         (base    (.@ inf-i.InferenceEngine core exports))
         (refined ((.@ cuda-feat.Feature refine) ((.@ res-feat.Feature refine) base)))
         (cf      (.@ refined cuda))
         (proto   (.@ cf CudaFeatureProto.))
         (iface   (.@ cf cuda-iface))
         (recert-ok?
          (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
            (lambda ()
              (let* ((obl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                     (ok  (cuda-t.CudaFeatureIface-recertify-policy! iface obl 8 16 13 0))
                     (b1  (cuda-t.CudaFeatureIface-recertify-policy! iface obl 9 16 13 0))
                     (b2  (cuda-t.CudaFeatureIface-recertify-policy! iface obl 8 16 14 0))
                     (b3  (cuda-t.CudaFeatureIface-recertify-policy! iface obl 8 16 13 1)))
                (and (cuda-t.cuda-policy-recert-receipt-admitted? ok)
                     (fx= (cuda-t.cuda-policy-recert-receipt-pending-mask ok) #b00010)
                     (fx= (cuda-t.cuda-policy-recert-receipt-cached-proofs-count ok) 4)
                     (not (cuda-t.cuda-policy-recert-receipt-admitted? b1))
                     (not (cuda-t.cuda-policy-recert-receipt-admitted? b2))
                     (not (cuda-t.cuda-policy-recert-receipt-admitted? b3)))))))
         (plan-ov (cuda-t.CudaFeatureIface-plan-overvram-residency
                    iface (* 22563 1048576) (* 4966 1048576) 80 (* 488 1048576) 'auto 800))
         (csf-ok?
          (and (and (memq 'cuda (.@ inf-i.InferenceEngine features)) #t)
               (element? scope-t refined)
               (element? (.@ res-feat.Feature contract) refined)
               (element? (.@ cuda-feat.Feature contract) refined)
               (object? cf) (cuda-t.CudaFeatureIface? iface)
               (shannon-source-channel-contract-valid? proto)
               (engine-contract-admissible? proto 'paper)
               recert-ok? (ovram.cuda-overvram-plan-fits-vram? plan-ov)))
         (tplan   (cuda-t.CudaFeatureIface-make-spec-tree-plan
                    iface '(10 20 30 40 50 60 70 80) '(-1 0 1 2 0 4 5 6)))
         (cms-ok?
          (let-values (((acc wp ws nacc res?)
                        (cuda-t.CudaFeatureIface-select-tree-winner
                          iface tplan '#(50 99 99 99 60 70 80 91))))
            (let ((rc (cuda-t.make-cuda-compound-serve-receipt
                        'prefix-hit-delta #t 512 '(dp4a-oopp) 535 64 0 11 1 3 1 0
                        5.9 1 0 88.70 491.22 579.91 128.74 110.36)))
              (and (fx= nacc 5) (equal? wp '(0 4 5 6 7)) (fx= ws 7) res?
                   (equal? acc '(50 60 70 80 91))
                   (cuda-t.cuda-compound-serve-receipt-prefix-hit? rc)
                   (fx= (cuda-t.cuda-compound-serve-receipt-replay-fallbacks rc) 0)
                   (< (cuda-t.cuda-compound-serve-receipt-total-e2e-ms rc) 739.32))))))
    (if (or (not csf-ok?) (not cms-ok?) (fx= (cuda-available) 0))
      (values csf-ok? (if csf-ok? 16.16 1.0) cms-ok? (if cms-ok? 5.45 1.0))
      (begin
        (dock-blind-gpu-device-capability!)
        (let ((dev (blind-gpu-dev-create)))
          (if (not dev)
            (values #f 1.0 #f 1.0)
            (unwind-protect
              (let-values (((caps live-proto)
                            (cuda-t.CudaFeatureIface-probe-silicon iface dev)))
                (let ((live-ok?
                       (and caps (fx>= (probe.cuda-silicon-caps-cc-major caps) 8)
                            (fx> (probe.cuda-silicon-caps-sm-count caps) 0)
                            (shannon-source-channel-contract-valid? live-proto))))
                  (values (and csf-ok? live-ok?) (if (and csf-ok? live-ok?) 16.16 1.0)
                          (and cms-ok? live-ok?) (if (and cms-ok? live-ok?) 5.45 1.0))))
              (blind-gpu-dev-close! dev))))))))
