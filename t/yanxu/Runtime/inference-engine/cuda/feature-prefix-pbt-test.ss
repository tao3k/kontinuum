;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Strict Yuanxu `(inference-engine +cuda)` Feature Mount
;;; and `prefix-in` Down-Propagation (`REQ-EDVM-73`)
;;; (`t/yanxu/Runtime/inference-engine/cuda/feature-prefix-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
                 make-native-leanpoo-proof-kernel-capability leanpoo-make-u64-table)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/interface inf-i.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/interface cuda-feat.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/types cuda-t.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe probe.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-streaming ovram.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/hybrid-spec-tree tree.))

(export cuda-feature-prefix-pbt-test)

(def (%next-rng s) (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))

(def cuda-feature-prefix-pbt-test
  (test-suite "Yuanxu (inference-engine +cuda) Feature & prefix-in Convergence"

    (test-case "InferenceEngine feature lattice, sealed scope contract, and Shannon mixin"
      (let* ((feats        (.@ inf-i.InferenceEngine features))
             (base-exports (.@ inf-i.InferenceEngine core exports))
             (scope-t      (.@ inf-i.InferenceEngine core scope-contract))
             (refined      ((.@ cuda-feat.Feature refine) base-exports))
             (cf           (.@ refined cuda))
             (proto        (.@ cf CudaFeatureProto.))
             (iface        (.@ cf cuda-iface)))
        (check (and (memq 'cuda feats) #t) => #t)
        (check (element? scope-t base-exports) => #t)
        (check (element? scope-t refined) => #t)
        (check (element? (.@ cuda-feat.Feature contract) refined) => #t)
        (validate scope-t refined)
        (validate (.@ cuda-feat.Feature contract) refined)
        (check (object? cf) => #t)
        (check (eq? (.@ cf feature) 'inference-engine-cuda) => #t)
        (check (shannon-source-channel-contract-valid? proto) => #t)
        (check (engine-contract-admissible? proto 'test) => #t)
        (check (cuda-t.CudaFeatureIface? iface) => #t)))

    (test-case "1/5 LeanPoo.Proof.closePending selective policy recertification via prefix-in"
      (let* ((refined ((.@ cuda-feat.Feature refine) (.@ inf-i.InferenceEngine core exports)))
             (cf      (.@ refined cuda))
             (iface   (.@ cf cuda-iface)))
        ((.@ cf reset-telemetry!))
        (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
          (lambda ()
            (let* ((obl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                   (r-ok   (cuda-t.CudaFeatureIface-recertify-policy! iface obl 8 16 13 0))
                   (r-bad1 (cuda-t.CudaFeatureIface-recertify-policy! iface obl 9 16 13 0))
                   (r-bad2 (cuda-t.CudaFeatureIface-recertify-policy! iface obl 8 17 13 0))
                   (r-bad3 (cuda-t.CudaFeatureIface-recertify-policy! iface obl 8 16 14 0))
                   (r-bad4 (cuda-t.CudaFeatureIface-recertify-policy! iface obl 8 16 13 1)))
              (check (cuda-t.cuda-policy-recert-receipt-admitted? r-ok) => #t)
              (check (cuda-t.cuda-policy-recert-receipt-pending-mask r-ok) => #b00010)
              (check (cuda-t.cuda-policy-recert-receipt-cached-proofs-count r-ok) => 4)
              (check (cuda-t.cuda-policy-recert-receipt-admitted? r-bad1) => #f)
              (check (cuda-t.cuda-policy-recert-receipt-admitted? r-bad2) => #f)
              (check (cuda-t.cuda-policy-recert-receipt-admitted? r-bad3) => #f)
              (check (cuda-t.cuda-policy-recert-receipt-admitted? r-bad4) => #f)
              (let ((tel ((.@ cf telemetry))))
                (check (cdr (assq 'recerts-ok tel)) => 1)
                (check (cdr (assq 'recerts-rejected tel)) => 4)))))))

    (test-case "Randomized zero-hardcoding planning, tree, and M=16 draft dispatch strictly via prefix-in"
      (let* ((refined ((.@ cuda-feat.Feature refine) (.@ inf-i.InferenceEngine core exports)))
             (cf      (.@ refined cuda))
             (iface   (.@ cf cuda-iface)))
        (let lp ((i 0) (st 20261230))
          (when (fx< i 64)
            (let* ((s1   (%next-rng st))
                   (cc   (fx+ 7 (fxmodulo s1 3)))
                   (sms  (fx+ 24 (fx* 8 (fxmodulo (fxquotient s1 7) 16))))
                   (H    (fx* 1024 (fx+ 2 (fxmodulo (fxquotient s1 17) 7))))
                   (M    (vector-ref '#(1 4 8 16 32 64 128) (fxmodulo (fxquotient s1 31) 7)))
                   (caps (probe.make-cuda-silicon-caps cc 0 sms 98304 102400 4194304 32 24576 192 6250000 2000000 12040 0 0 0))
                   (path (cuda-t.CudaFeatureIface-select-adaptive-prefill-path iface caps H M))
                   (vram (* (fx+ 16 (fxmodulo s1 48)) 1024 1024 1024))
                   (layb (* 512 1024 1024))
                   (pl0  (cuda-t.CudaFeatureIface-plan-overvram-residency iface vram (* 2 1024 1024 1024) 80 layb 0 800))
                   (pla  (cuda-t.CudaFeatureIface-plan-overvram-residency iface vram (* 2 1024 1024 1024) 80 layb 'auto 800)))
              (check (if (fx< cc 8) (eq? path 'dp4a-oopp) (or (eq? path 'dp4a-oopp) (eq? path 'tc-mma-oopp))) => #t)
              (check (ovram.cuda-overvram-plan-pinned-layers pl0) => 0)
              (check (ovram.cuda-overvram-plan-fits-vram? pl0) => #t)
              (check (ovram.cuda-overvram-plan-fits-vram? pla) => #t)
              (check (fx= (fx+ (ovram.cuda-overvram-plan-pinned-layers pla)
                               (ovram.cuda-overvram-plan-streamed-layers pla)) 80) => #t)
              (lp (fx+ i 1) s1))))
        (let* ((plan (cuda-t.CudaFeatureIface-make-spec-tree-plan
                       iface '(10 20 30 40 50 60 70 80) '(-1 0 1 2 0 4 5 6)))
               (dr   ((.@ cf create-drafter)))
               (ovdr ((.@ cf create-overvram-drafter) max-m: 16)))
          (let-values (((acc wp ws nacc res?)
                        (cuda-t.CudaFeatureIface-select-tree-winner
                          iface plan '#(50 99 99 99 60 70 80 91))))
            (check nacc => 5)
            (check wp => '(0 4 5 6 7))
            (check ws => 7)
            (check res? => #t)
            (check acc => '(50 60 70 80 91)))
          ((.@ cf drafter-ingest-list!) dr '(1 2 3 4 10 11 12 1 2 3 4 20 21 22 1 2 3 4))
          (let ((tplan (cuda-t.CudaFeatureIface-propose-spec-tree iface dr 4 16 8)))
            (check (fx>= (tree.cuda-spec-tree-plan-n-branches tplan) 2) => #t))
          ((.@ cf overvram-drafter-ingest-list!) ovdr '(5 6 7 8 9 10 11 12 5 6 7 8))
          (let-values (((toks m _ml) (cuda-t.CudaFeatureIface-propose-overvram-draft iface ovdr 8 16)))
            (check (fx> m 1) => #t)
            (check (car toks) => 8)))))))
