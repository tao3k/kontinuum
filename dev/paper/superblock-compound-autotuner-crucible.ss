;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live End-to-End Neural Crucibles for:
;;;   1. `Kernel.bitplane-dma` (`+superblock-tape-binding`) `768B` (`3 x 256B`)
;;;      `GpuTapeOps.` `1-CB` Zero-Barrier Superblock Command-Tape Bridge
;;;      (`command_buffers == 1`, `host_sync_barriers == 0`, `spill == 0B`, `G_Tape > 3.5x`),
;;;   2. `Router.compound-shannon-autotuner` x `O(1)` `Server.HttpPlane` Data-Driven
;;;      Closed-Loop 4D-Pareto Compound Shannon Autotuner (`G_Compound > 35.0x`,
;;;      high-entropy exact `32-bit` `0`-risk fallback, `admitted + remaining == tau_cert`).
;;; (`dev/paper/superblock-compound-autotuner-crucible.ss`, `< 400 LOC`).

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
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/types stb-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/objects stb.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/interface stb-i.)
        :tao3k/kontinuum/router/compound-shannon-autotuner/types
        :tao3k/kontinuum/router/compound-shannon-autotuner/objects
        (prefix-in :tao3k/kontinuum/router/compound-shannon-autotuner/interface csa-i.)
        :tao3k/kontinuum/server/http-plane/weave-mode-dispatch-registry
        :tao3k/kontinuum/server/http-plane/weave-compound-autotuner-ingress
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-superblock-tape-and-compound-autotuner-crucible)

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

(def (run-live-superblock-tape-and-compound-autotuner-crucible)
  (let ((cap (make-native-leanpoo-proof-kernel-capability)))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        (let-values (((vq-idx w-flat hq) (%make-crucible-vq)))
          (let* ((ring  (create-command-ring 64))
                 (pages (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
                              (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #f 4096)))
                 (tree  (list (stw-t.make-spec-tree-branch-node 0 -1 0 #f 5 100 65536 4096 15)
                              (stw-t.make-spec-tree-branch-node 1  0 1 #f 5 101 65536 4096 25)
                              (stw-t.make-spec-tree-branch-node 2  0 1 #t 5 102 65536 4096 15)
                              (stw-t.make-spec-tree-branch-node 3  1 2 #f 5 103 65536 4096 20)))
                 (sg-m  (sg.pack-scatter-gather-descriptor! ring 'metal 901 5 2 4 pages))
                 (vce-m (vce.pack-vocab-centroid-epilogue-descriptor! ring 'metal 901 5 4 vq-idx w-flat hq))
                 (wf-m  (wfl.lower-persistent-wavefront-epilogue-frame! ring 'metal 901 5 4 sg-m vce-m))
                 (stw-m (stw.lower-spec-tree-wave-frame! ring 'metal 901 5 sg-m wf-m tree))
                 (tp-m  (stb.compile-superblock-command-tape! ring 'metal 901 5 wf-m stw-m))
                 (tp-bd (stb.compile-superblock-command-tape! ring 'metal 901 5 wf-m stw-m
                                                              requested-command-buffers: 2))
                 (obl5  (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((stb-rec? stb-pend stb-cach)
                          (stb.recertify-superblock-tape-policy! obl5 524288 1 0))
                         ((csa-rec? csa-pend csa-cach)
                          (router-recertify-compound-autotuner-policy! obl5 140 10 1))
                         ((_t1 fr1 _n1 _w1 _s1 meta1)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_superblock_tape_bridge"
                                 (%ht "backend" "metal" "wave_domain" 902 "dred_epoch" 5))))
                         ((_t2 fr2 _n2 _w2 _s2 meta2)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_compound_shannon_autotune"
                                 (%ht "backend" "metal" "tenant_id" "tenant-paper" "wave_domain" 903
                                      "observed_entropy_mbits" 1400 "confidence_margin_ppm" 320000
                                      "tau_cert_mnats" 120))))
                         ((_t3 fr3 _n3 _w3 _s3 meta3)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_compound_shannon_autotune"
                                 (%ht "backend" "metal" "tenant_id" "tenant-paper" "wave_domain" 904
                                      "observed_entropy_mbits" 6500 "confidence_margin_ppm" 20000
                                      "tau_cert_mnats" 120))))
                         ((_t4 fr4 _n4 _w4 _s4 _meta4)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_compound_shannon_autotune"
                                 (%ht "sub_shannon_spoof_claim" #t)))))
              (let* ((stb-gain (stb-t.superblock-command-tape-plan-shannon-tape-gain tp-m))
                     (csa-gain (exact->inexact (hash-ref meta2 "compound_shannon_gain" 1.0)))
                     (stb-ok?
                      (and (element? (.@ stb-i.Feature contract)
                                     (stb.EnableSuperblockTapeBridgeFeature
                                       (.@ bdma-i.BitplaneDma core exports)))
                           (stb-t.superblock-command-tape-plan-admitted? tp-m)
                           (stb.verify-superblock-command-tape tp-m ring 901 5)
                           (fx= (stb-t.superblock-command-tape-plan-command-buffers-emitted tp-m) 1)
                           (fx= (stb-t.superblock-command-tape-plan-host-sync-barriers tp-m) 0)
                           (fx= (stb-t.superblock-command-tape-plan-tape-byte-length tp-m) 768)
                           (not (stb-t.superblock-command-tape-plan-admitted? tp-bd))
                           stb-rec? (fx= stb-pend #b00010) (fx= stb-cach 4)
                           (http-weave-mode-registered? 'weave-superblock-tape-binding)
                           (equal? fr1 "stop") (eq? (hash-ref meta1 "admitted" #f) #t)
                           (> stb-gain 3.5)))
                     (csa-ok?
                      (and (element? RouterCompoundShannonAutotunerScopeType
                                     (.@ csa-i.CompoundShannonAutotuner core exports))
                           (engine-contract-admissible? RouterCompoundShannonAutotunerProto. 'paper)
                           csa-rec? (fx= csa-pend #b00010) (fx= csa-cach 4)
                           (http-weave-mode-registered? 'weave-compound-shannon-autotune)
                           (equal? fr2 "stop")
                           (equal? (hash-ref meta2 "cegar_bitplane_regime" "") "msb-8bit-cegar")
                           (eq? (hash-ref meta2 "risk_ledger_conserved" #f) #t)
                           (equal? fr3 "stop")
                           (equal? (hash-ref meta3 "cegar_bitplane_regime" "") "exact-full-32bit")
                           (eq? (hash-ref meta3 "exact_lossless_fallback" #f) #t)
                           (equal? fr4 "compound_shannon_autotuner_rejected")
                           (> csa-gain 35.0))))
                (values stb-ok? stb-gain csa-ok? csa-gain)))))))))
