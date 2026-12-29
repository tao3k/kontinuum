;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live End-to-End Neural Crucibles for:
;;;   1. `Kernel.bitplane-dma` (`+wavefront-epilogue-lowering`) Persistent Tri-Silicon
;;;      (`Metal 3 / CUDA / Ascend`) `256B` GF(2) `rotl60`-sealed Wavefront Frame Lowering
;;;      (`0B` interstage HBM spill, SRAM budget fail-closed guard, optical CXL/UB coupling,
;;;      `0-ULP` parity, `W_wf < W_unfused`, `1/5` `LeanPoo` `closePending`),
;;;   2. `Router.wavefront-fabric-orchestrator` x `Server.HttpPlane` Multi-Host Quiescent
;;;      Champion Promotion (`0` mid-wave torn reads), Thermal/Pressure `S2 -> S1 -> S0`
;;;      `Zone-0` Local Pin Immunity, and `TB5 <= 10-QP` / `RoCEv2` / `HIXL` Coupled Dispatch.
;;; (`dev/paper/wavefront-fabric-orchestrator-crucible.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 with-formal-proof-kernel-capability)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
                 make-native-leanpoo-proof-kernel-capability
                 leanpoo-make-u64-table)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-build-index)
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/interface bdma-i.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma cxl.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/objects wfl-o.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/interface wfl-i.)
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects efs.)
        :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types
        :tao3k/kontinuum/router/wavefront-fabric-orchestrator/objects
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/interface wfo-i.)
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-wavefront-lowering-and-fabric-orchestrator-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ht . kvs)
  (let ((h (make-hash-table)))
    (let lp ((xs kvs))
      (unless (null? xs)
        (hash-put! h (car xs) (cadr xs))
        (lp (cddr xs))))
    h))

(def (%make-crucible-vq)
  (let* ((V 256) (H 32) (K-hot 16) (G 24)
         (w-flat (make-f32vector (fx* V H) 0.0))
         (hq     (make-f32vector H 0.0))
         (hot    (let lp ((i 0) (acc '())) (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
    (let vlp ((v 0))
      (when (fx< v V)
        (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 16)))))
          (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.5 1.1))
          (vlp (fx+ v 1)))))
    (f32vector-set! hq 0 3.4)
    (values (vocab-quotient-build-index w-flat V H hot G (fx* H 4)) w-flat hq)))

(def (run-live-wavefront-lowering-and-fabric-orchestrator-crucible)
  (let ((cap (make-native-leanpoo-proof-kernel-capability)))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        (let-values (((vq-idx w-flat hq) (%make-crucible-vq)))
          (let* ((ring   (create-command-ring 64))
                 (pages  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
                               (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #t 4096)
                               (sg.make-super32-page-dma-request 3 #f #t 1024 3072 #f 8192)))
                 (rpages (list (sg.make-super32-page-dma-request 10 #f #f 1024 3072 #t 0)
                               (sg.make-super32-page-dma-request 11 #f #f 1024 3072 #t 4096)))
                 (sg-m   (sg.pack-scatter-gather-descriptor! ring 'metal 701 5 2 8 pages))
                 (vce-m  (vce.pack-vocab-centroid-epilogue-descriptor! ring 'metal 701 5 8 vq-idx w-flat hq))
                 (wf-m   (wfl.lower-persistent-wavefront-epilogue-frame! ring 'metal 701 5 8 sg-m vce-m))
                 (sg-c   (sg.pack-scatter-gather-descriptor! ring 'cuda 702 6 3 64 pages))
                 (hops   (list (cxl.make-optical-hop-spec 0 11 801 4 15 5 rpages)))
                 (cxl-c  (cxl.pack-chained-cxl-ub-descriptors! ring 'cuda 702 6 3 64 hops))
                 (vce-c  (vce.pack-vocab-centroid-epilogue-descriptor! ring 'cuda 702 6 64 vq-idx w-flat hq))
                 (wf-c   (wfl.lower-persistent-wavefront-epilogue-frame!
                           ring 'cuda 702 6 64 sg-c vce-c
                           cxl-pack: cxl-c cxl-pool-epoch-alist: '((801 . 4))))
                 (wf-ovf (wfl.lower-persistent-wavefront-epilogue-frame!
                           ring 'metal 701 5 8 sg-m vce-m hardware-sram-cap-bytes: 32768))
                 (wf-spl (wfl.lower-persistent-wavefront-epilogue-frame!
                           ring 'metal 701 5 8 sg-m vce-m requested-interstage-spill-bytes: 4096))
                 (obl5   (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((wfl-rec? wfl-pend wfl-cach)
                          (wfl.recertify-wavefront-lowering-policy! obl5 524288 8192 0))
                         ((wfo-rec? wfo-pend wfo-cach)
                          (router-recertify-wavefront-orchestrator-policy! obl5 80 78 90 0))
                         ((_t1 fr1 _n1 _w1 _s1 meta1)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_wavefront_epilogue_lower"
                                 (%ht "backend" "metal" "wave_domain" 703 "dred_epoch" 5 "active_m_rows" 8))))
                         ((_t2 fr2 _n2 _w2 _s2 meta2)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_wavefront_fabric_orchestrate"
                                 (%ht "backend" "metal" "tenant_id" "tenant-paper" "wave_domain" 704
                                      "min_dred_epoch" 5 "active_m_rows" 16 "node_temp_c" 70 "hbm_used_pct" 55
                                      "inflight_waves" 0 "tb5_requested_qps" 14))))
                         ((_t3 fr3 _n3 _w3 _s3 meta3)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_wavefront_fabric_orchestrate"
                                 (%ht "backend" "ascend" "tenant_id" "tenant-paper" "wave_domain" 705
                                      "min_dred_epoch" 5 "node_temp_c" 92 "hbm_used_pct" 94 "inflight_waves" 2))))
                         ((_t4 fr4 _n4 _w4 _s4 meta4)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_wavefront_fabric_orchestrate"
                                 (%ht "backend" "cuda" "tenant_id" "tenant-paper" "allow_zone0_evict" #t)))))
              (let* ((wfl-gain (wfl.wavefront-epilogue-frame-shannon-wavefront-gain wf-m))
                     (wfo-gain (exact->inexact (hash-ref meta2 "shannon_orchestrator_gain" 1.0)))
                     (wfl-ok?
                      (and (element? (.@ wfl-i.Feature contract)
                                     (wfl-o.EnableWavefrontEpilogueLoweringFeature
                                       (.@ bdma-i.BitplaneDma core exports)))
                           (wfl.wavefront-epilogue-frame-admitted? wf-m)
                           (wfl.verify-wavefront-epilogue-frame wf-m ring 701 5)
                           (fx= (wfl.wavefront-epilogue-frame-interstage-hbm-spill-bytes wf-m) 0)
                           (wfl.wavefront-epilogue-frame-admitted? wf-c)
                           (wfl.verify-wavefront-epilogue-frame wf-c ring 702 6)
                           (not (wfl.wavefront-epilogue-frame-admitted? wf-ovf))
                           (not (wfl.wavefront-epilogue-frame-admitted? wf-spl))
                           wfl-rec? (fx= wfl-pend #b00010) (fx= wfl-cach 4)
                           (equal? fr1 "stop") (eq? (hash-ref meta1 "admitted" #f) #t)
                           (> wfl-gain 3.0)))
                     (wfo-ok?
                      (and (element? RouterWavefrontFabricOrchestratorScopeType
                                     (.@ wfo-i.WavefrontFabricOrchestrator core exports))
                           (engine-contract-admissible? RouterWavefrontFabricOrchestratorProto. 'paper)
                           wfo-rec? (fx= wfo-pend #b00010) (fx= wfo-cach 4)
                           (equal? fr2 "stop")
                           (eq? (hash-ref meta2 "quiescent_swap_executed" #f) #t)
                           (fx= (hash-ref meta2 "midwave_torn_reads" -1) 0)
                           (fx= (hash-ref meta2 "tb5_active_uc_qps" -1) 10)
                           (fx= (hash-ref meta2 "tb5_deflected_qps" -1) 4)
                           (fx= (hash-ref meta2 "honest_false_slashes" -1) 0)
                           (equal? fr3 "stop")
                           (equal? (hash-ref meta3 "effective_tier" "") "S0")
                           (eq? (hash-ref meta3 "zone0_local_pin_preserved" #f) #t)
                           (equal? fr4 "wavefront_fabric_orchestrator_rejected")
                           (> wfo-gain 4.0))))
                (values wfl-ok? wfl-gain wfo-ok? wfo-gain)))))))))
