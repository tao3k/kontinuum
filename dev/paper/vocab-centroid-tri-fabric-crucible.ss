;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live End-to-End Neural Crucibles for:
;;;   1. `Kernel.bitplane-dma` (`+vocab-centroid-epilogue`) Outward-Rounded Cauchy-Schwarz
;;;      `256B` `LM-Head` Tile Epilogue (`0-ULP` hot-hit pruning, rare cold-cluster escape,
;;;      `DFA` `0-LMHead` span coalescing, and fail-closed red-team rejections),
;;;   2. `Router.epistemic-fabric-scheduler` x `Server.HttpPlane` Multi-Host `TB5` (`<= 10`
;;;      UC QP overflow deflection) / `RoCEv2` / `HIXL` Dual-Track `Bucket-1`/`Bucket-3`
;;;      Scheduler with `2M` scaling and honest `[-2*eps_hw, 2*eps_hw]` zero false slashing.
;;; (`dev/paper/vocab-centroid-tri-fabric-crucible.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 with-formal-proof-kernel-capability)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
                 make-native-leanpoo-proof-kernel-capability
                 leanpoo-make-u64-table)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-build-index
                 vocab-quotient-full-argmax-f32)
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/types vce-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/objects vce-o.)
        :tao3k/kontinuum/router/epistemic-fabric-scheduler/types
        :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-vocab-centroid-epilogue-and-tri-fabric-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ht . kvs)
  (let ((h (make-hash-table)))
    (let lp ((xs kvs))
      (unless (null? xs)
        (hash-put! h (car xs) (cadr xs))
        (lp (cddr xs))))
    h))

(def (%build-crucible-lmhead (vsz : :fixnum) (hdim : :fixnum) (k-hot : :fixnum) (g-cold : :fixnum))
  (let ((w-flat (make-f32vector (fx* vsz hdim) 0.0))
        (hot-ids (let lp ((i 0) (acc '()))
                   (if (fx>= i k-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
    (let vlp ((v 0))
      (when (fx< v vsz)
        (let ((base (fx* v hdim)))
          (cond
            ((fx< v k-hot)
             (f32vector-set! w-flat (fx+ base (fxmodulo v 4)) (if (fx= v 0) 3.0 2.1)))
            ((fx= v (fx+ k-hot 7))
             (f32vector-set! w-flat (fx+ base 0) 2.5)
             (f32vector-set! w-flat (fx+ base 15) 4.0))
            (else
             (f32vector-set! w-flat (fx+ base (fx+ 4 (fxmodulo v 11))) 0.9)))
          (vlp (fx+ v 1)))))
    (values w-flat (vocab-quotient-build-index w-flat vsz hdim hot-ids g-cold (fx* hdim 2)))))

(def (run-live-vocab-centroid-epilogue-and-tri-fabric-crucible)
  (let ((cap (make-native-leanpoo-proof-kernel-capability)))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        (let ((ring (create-command-ring 64))
              (vsz 256) (hdim 16) (k-hot 16) (g-cold 12))
          (let-values (((w-flat vq-idx) (%build-crucible-lmhead vsz hdim k-hot g-cold)))
            ;; 1) Live Kernel.bitplane-dma +vocab-centroid-epilogue: hot-hit, rare cold escape, DFA 0-LMHead, red-team
            (let ((h-hot (make-f32vector hdim 0.0))
                  (h-cold (make-f32vector hdim 0.0)))
              (f32vector-set! h-hot 0 3.0)
              (f32vector-set! h-cold 0 1.0)
              (f32vector-set! h-cold 15 2.0)
              (let-values (((ref-cold-id _rv) (vocab-quotient-full-argmax-f32 w-flat vsz h-cold hdim)))
                (let* ((pk-hot  (vce.pack-vocab-centroid-epilogue-descriptor!
                                  ring 'metal 601 4 1 vq-idx w-flat h-hot verify-0ulp-exact?: #t))
                       (pk-cold (vce.pack-vocab-centroid-epilogue-descriptor!
                                  ring 'cuda 601 4 16 vq-idx w-flat h-cold verify-0ulp-exact?: #t))
                       (pk-dfa  (vce.pack-vocab-centroid-epilogue-descriptor!
                                  ring 'ascend 601 4 8 vq-idx w-flat h-hot
                                  dfa-forced-span-tokens: 4 dfa-cond-entropy-mbits: 0 dfa-winner-id: 9))
                       (pk-rej  (vce.pack-vocab-centroid-epilogue-descriptor!
                                  ring 'metal 601 4 1 vq-idx w-flat h-hot outward-rounding-certified?: #f))
                       (obl5    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                       (vce-gain (vce-t.vocab-epilogue-descriptor-pack-shannon-epilogue-gain pk-hot)))
                  (let-values (((rec-ok? rec-p rec-c) (vce.recertify-vocab-centroid-epilogue-policy! obl5 150 2))
                               ((_t1 fr1 _tk1 _w1 _s1 m1)
                                (execute-http-jepa-cluster-ingress!
                                  (%ht "mode" "weave_vocab_centroid_epilogue"
                                       "backend" "metal" "wave_domain" 601 "dred_epoch" 4
                                       "query_mode" "rare_cold_escape")))
                               ((_t2 fr2 _tk2 _w2 _s2 m2)
                                (execute-http-jepa-cluster-ingress!
                                  (%ht "mode" "weave_vocab_centroid_epilogue"
                                       "tamper_winner_bit" #t))))
                    (let ((vce-ok?
                            (and (element? vce-t.VocabCentroidEpilogueFeatureContract
                                           (vce-o.EnableVocabCentroidEpilogueFeature (.o)))
                                 (engine-contract-admissible? vce.VocabCentroidEpilogueProto. 'paper-vce)
                                 (vce.verify-vocab-centroid-epilogue-pack pk-hot ring 601 4)
                                 (vce.verify-vocab-centroid-epilogue-pack pk-cold ring 601 4)
                                 (vce.verify-vocab-centroid-epilogue-pack pk-dfa ring 601 4)
                                 (fx= (vce-t.vocab-epilogue-descriptor-pack-winner-id pk-hot) 0)
                                 (fx= (vce-t.vocab-epilogue-descriptor-pack-winner-id pk-cold) ref-cold-id)
                                 (eq? (vce-t.vocab-epilogue-descriptor-pack-mode pk-cold) 'cold-cluster-escape)
                                 (eq? (vce-t.vocab-epilogue-descriptor-pack-mode pk-dfa) 'dfa-zero-lmhead-coalesced)
                                 (fx= (vce-t.vocab-epilogue-descriptor-pack-rows-evaluated pk-dfa) 0)
                                 (not (vce-t.vocab-epilogue-descriptor-pack-admitted? pk-rej))
                                 rec-ok? (fx= rec-p #b00010) (fx= rec-c 4)
                                 (equal? fr1 "stop")
                                 (eq? (hash-get m1 "zero_ulp_argmax_verified") #t)
                                 (equal? fr2 "vocab_centroid_epilogue_rejected")
                                 (fl> vce-gain 3.0))))
                      ;; 2) Live Router.epistemic-fabric-scheduler x Server.HttpPlane tri-fabric crucible
                      (let-values (((_t3 fr3 _tk3 _w3 _s3 m3)
                                    (execute-http-jepa-cluster-ingress!
                                      (%ht "mode" "weave_tri_fabric_scheduler"
                                           "tenant_id" "tenant-paper" "wave_domain" 602 "min_dred_epoch" 5
                                           "tb5_burst_qps" 14 "include_honest_tie" #t
                                           "include_byzantine_peer" #t "include_cross_tenant" #t)))
                                   ((_t4 fr4 _tk4 _w4 _s4 m4)
                                    (execute-http-jepa-cluster-ingress!
                                      (%ht "mode" "weave_tri_fabric_scheduler" "premise_refuted" #t)))
                                   ((frec-ok? frec-p frec-c)
                                    (router-recertify-epistemic-fabric-policy! obl5 10 150)))
                        (let* ((tfs-gain (or (hash-get m3 "shannon_fabric_gain") 1.0))
                               (tfs-ok?
                                 (and (engine-contract-admissible? RouterEpistemicFabricSchedulerProto. 'paper-tfs)
                                      (equal? fr3 "stop")
                                      (eq? (hash-get m3 "admitted") #t)
                                      (fx= (hash-get m3 "tb5_active_uc_qps") 10)
                                      (fx= (hash-get m3 "tb5_deflected_qps") 4)
                                      (eq? (hash-get m3 "tb5_qp_cap_respected") #t)
                                      (eq? (hash-get m3 "two_sort_strictly_dominant") #t)
                                      (fx= (hash-get m3 "honest_tie_quarantined_count") 1)
                                      (fx= (hash-get m3 "honest_false_slashes") 0)
                                      (fx= (hash-get m3 "byzantine_slashed_count") 1)
                                      (fx= (hash-get m3 "tenant_or_epoch_blocked_count") 1)
                                      (eq? (hash-get m3 "vocab_epilogue_verified") #t)
                                      (equal? fr4 "premise_refuted_short_circuit")
                                      (eq? (hash-get m4 "premise_short_circuited") #t)
                                      frec-ok? (fx= frec-p #b00010) (fx= frec-c 4)
                                      (fl> tfs-gain 10.0))))
                          (values vce-ok? vce-gain tfs-ok? tfs-gain))))))))))))))
