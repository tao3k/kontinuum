;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live End-to-End Neural Crucibles for:
;;;   1. `Kernel.bitplane-dma` (`+multi-layer-superblock-stitcher`) `2304B` (`9 x 256B`)
;;;      4-Layer `GpuTapeOps.` `1-CB` Zero-Bounce Slice-Exit-Flushed Superblock Command-Tape
;;;      Stitcher (`command_buffers == 1`, `interlayer_host_bounces == 0`, `G_MultiLayerTape > 5.0x`),
;;;   2. `Router.declarative-policy-pipeline` x `1-Hop O(1)` `Server.HttpPlane` Rank-Ordered
;;;      Residual-Feedback Declarative Policy Pipeline (`G_Pipeline > 55.0x`, monotone
;;;      post-wave residual tightening `8 -> 16 -> 32` exact bitplanes, `admitted + remaining == tau_cert`).
;;; (`dev/paper/multilayer-policy-pipeline-crucible.ss`, `< 400 LOC`).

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
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/types stw-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/objects stw.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/objects stb.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/types mls-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/objects mls.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/interface mls-i.)
        :tao3k/kontinuum/router/declarative-policy-pipeline/types
        :tao3k/kontinuum/router/declarative-policy-pipeline/objects
        (prefix-in :tao3k/kontinuum/router/declarative-policy-pipeline/interface dpp-i.)
        :tao3k/kontinuum/server/http-plane/weave-mode-dispatch-registry
        :tao3k/kontinuum/server/http-plane/weave-policy-pipeline-ingress
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-multilayer-superblock-and-policy-pipeline-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ht . kvs)
  (let ((h (make-hash-table)))
    (let lp ((xs kvs))
      (unless (null? xs)
        (hash-put! h (car xs) (cadr xs))
        (lp (cddr xs))))
    h))

(def (%make-crucible-vq)
  (let* ((V 128) (H 32) (K-hot 8) (G 16)
         (w-flat (make-f32vector (fx* V H) 0.0))
         (hq     (make-f32vector H 0.0))
         (hot    '(0 1 2 3 4 5 6 7)))
    (let lp ((v 0))
      (when (fx< v V)
        (let ((ax (if (fx< v K-hot) v (fx+ 8 (fxmodulo v 16)))))
          (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.5 1.1))
          (lp (fx+ v 1)))))
    (f32vector-set! hq 0 3.2)
    (values (vocab-quotient-build-index w-flat V H hot G (fx* H 4)) w-flat hq)))

(def (run-live-multilayer-superblock-and-policy-pipeline-crucible)
  (let ((cap (make-native-leanpoo-proof-kernel-capability)))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        (let-values (((vq-idx w-flat hq) (%make-crucible-vq)))
          (let* ((ring   (create-command-ring 64))
                 (pages  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
                               (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #f 4096)))
                 (tree   (list (stw-t.make-spec-tree-branch-node 0 -1 0 #f 5 100 65536 4096 15)
                               (stw-t.make-spec-tree-branch-node 1  0 1 #f 5 101 65536 4096 25)
                               (stw-t.make-spec-tree-branch-node 2  0 1 #t 5 102 65536 4096 15)
                               (stw-t.make-spec-tree-branch-node 3  1 2 #f 5 103 65536 4096 20)))
                 (sg-m   (sg.pack-scatter-gather-descriptor! ring 'metal 951 5 2 4 pages))
                 (vce-m  (vce.pack-vocab-centroid-epilogue-descriptor! ring 'metal 951 5 4 vq-idx w-flat hq))
                 (wf-m   (wfl.lower-persistent-wavefront-epilogue-frame! ring 'metal 951 5 4 sg-m vce-m))
                 (stw-m  (stw.lower-spec-tree-wave-frame! ring 'metal 951 5 sg-m wf-m tree))
                 (lplans (list (stb.compile-superblock-command-tape! ring 'metal 951 5 wf-m stw-m)
                               (stb.compile-superblock-command-tape! ring 'metal 951 5 wf-m stw-m)
                               (stb.compile-superblock-command-tape! ring 'metal 951 5 wf-m stw-m)
                               (stb.compile-superblock-command-tape! ring 'metal 951 5 wf-m stw-m)))
                 (mls-ok (mls.stitch-multilayer-superblock-tape! ring 'metal 951 5 lplans))
                 (mls-bd (mls.stitch-multilayer-superblock-tape! ring 'metal 951 5 lplans
                                                                 requested-interlayer-bounces: 1))
                 (obl5   (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((mls-rec? mls-pend mls-cach)
                          (mls.recertify-multilayer-superblock-policy! obl5 524288 1 0))
                         ((dpp-rec? dpp-pend dpp-cach)
                          (router-recertify-declarative-policy-pipeline! obl5 140 150 0))
                         ((_t1 fr1 _n1 _w1 _s1 meta1)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_multilayer_superblock_stitch"
                                 (%ht "backend" "metal" "wave_domain" 952 "layer_count" 4))))
                         ((_t2 fr2 _n2 _w2 _s2 meta2)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_declarative_policy_pipeline"
                                 (%ht "backend" "metal" "tenant_id" "tenant-paper" "wave_domain" 953
                                      "layer_count" 4 "post_wave_residual_drift_ppm" 20 "residual_guard_ppm" 200))))
                         ((_t3 fr3 _n3 _w3 _s3 meta3)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_declarative_policy_pipeline"
                                 (%ht "backend" "metal" "tenant_id" "tenant-paper" "wave_domain" 954
                                      "layer_count" 4 "post_wave_residual_drift_ppm" 240 "residual_guard_ppm" 200))))
                         ((_t4 fr4 _n4 _w4 _s4 _meta4)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_declarative_policy_pipeline"
                                 (%ht "inject_nonmonotone_stages" #t)))))
              (let* ((mls-gain (mls-t.multilayer-superblock-tape-plan-shannon-multilayer-tape-gain mls-ok))
                     (dpp-gain (exact->inexact (hash-ref meta2 "pipeline_compound_shannon_gain" 1.0)))
                     (m-ok?
                      (and (element? (.@ mls-i.Feature contract)
                                     (mls.EnableMultiLayerSuperblockStitcherFeature
                                       (.@ bdma-i.BitplaneDma core exports)))
                           (mls-t.multilayer-superblock-tape-plan-admitted? mls-ok)
                           (mls.verify-multilayer-superblock-tape mls-ok ring 951 5)
                           (fx= (mls-t.multilayer-superblock-tape-plan-command-buffers-emitted mls-ok) 1)
                           (fx= (mls-t.multilayer-superblock-tape-plan-interlayer-host-bounces mls-ok) 0)
                           (mls-t.multilayer-superblock-tape-plan-slice-exit-flush-emitted? mls-ok)
                           (fx= (mls-t.multilayer-superblock-tape-plan-tape-byte-length mls-ok) 2304)
                           (not (mls-t.multilayer-superblock-tape-plan-admitted? mls-bd))
                           mls-rec? (fx= mls-pend #b00010) (fx= mls-cach 4)
                           (http-weave-mode-registered? 'weave-multilayer-superblock-stitch)
                           (equal? fr1 "stop") (eq? (hash-ref meta1 "admitted" #f) #t)
                           (> mls-gain 5.0)))
                     (d-ok?
                      (and (element? RouterDeclarativePolicyPipelineScopeType
                                     (.@ dpp-i.DeclarativePolicyPipeline core exports))
                           (engine-contract-admissible? RouterDeclarativePolicyPipelineProto. 'paper)
                           dpp-rec? (fx= dpp-pend #b00010) (fx= dpp-cach 4)
                           (http-weave-mode-registered? 'weave-declarative-policy-pipeline)
                           (equal? fr2 "stop")
                           (equal? (hash-ref meta2 "effective_bitplane_regime" "") "msb-8bit-cegar")
                           (eq? (hash-ref meta2 "risk_ledger_conserved" #f) #t)
                           (equal? fr3 "stop")
                           (eq? (hash-ref meta3 "residual_tightened" #f) #t)
                           (equal? (hash-ref meta3 "effective_bitplane_regime" "") "exact-full-32bit")
                           (equal? fr4 "declarative_policy_pipeline_rejected")
                           (> dpp-gain 55.0))))
                (values m-ok? mls-gain d-ok? dpp-gain)))))))))
