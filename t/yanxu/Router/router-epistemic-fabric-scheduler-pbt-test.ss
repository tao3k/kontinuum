;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for `Router.epistemic-fabric-scheduler`
;;; (`t/yanxu/Router/router-epistemic-fabric-scheduler-pbt-test.ss`, `< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@)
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
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/types vce-t.)
        :tao3k/kontinuum/router/epistemic-fabric-scheduler/types
        :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/interface efs-i.))

(export router-epistemic-fabric-scheduler-pbt-test)

(def (%make-vq-fixture)
  (let* ((vsz 256) (hdim 16) (k-hot 16) (g-cold 12)
         (w-flat (make-f32vector (fx* vsz hdim) 0.0))
         (hot-ids (let lp ((i 0) (acc '()))
                    (if (fx>= i k-hot) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (h-hot (make-f32vector hdim 0.0)))
    (let vlp ((v 0))
      (when (fx< v vsz)
        (let ((base (fx* v hdim)))
          (if (fx< v k-hot)
            (f32vector-set! w-flat (fx+ base (fxmodulo v 4)) (if (fx= v 0) 3.0 2.0))
            (f32vector-set! w-flat (fx+ base (fx+ 4 (fxmodulo v 11))) 0.8))
          (vlp (fx+ v 1)))))
    (f32vector-set! h-hot 0 3.0)
    (values (vocab-quotient-build-index w-flat vsz hdim hot-ids g-cold (fx* hdim 2))
            w-flat h-hot)))

(def router-epistemic-fabric-scheduler-pbt-test
  (test-suite "Router.epistemic-fabric-scheduler Tri-Fabric TB5/RoCEv2/HIXL + Vocab Epilogue PBT"

    (test-case "Yuanxu ScopeType, TB5 <=10-QP overflow deflection, 2M scaling, honest tie quarantine, and Byzantine slashing"
      (reset-router-epistemic-fabric-scheduler-metrics!)
      (check (element? RouterEpistemicFabricSchedulerScopeType
                       (.@ efs-i.EpistemicFabricScheduler core exports)) => #t)
      (check (engine-contract-admissible? RouterEpistemicFabricSchedulerProto. 'tri-fabric) => #t)

      (let ((ring (create-command-ring 64)))
        (let-values (((vq-idx w-flat h-hot) (%make-vq-fixture)))
          (let* ((peers
                   (list
                     ;; Apple TB5 Bucket-1 E_univ lemma (6 QPs)
                     (make-fabric-peer-transfer
                       "apple-m4-a" 'tb5 "tenant-alpha" 'hybrid-ssm 'bucket1-lemma
                       6 64 32768 claimed-margin-milli: 1000 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: 5)
                     ;; Apple TB5 Bucket-3 failover cut requesting 8 more QPs -> 4 active + 4 idempotently deflected!
                     (make-fabric-peer-transfer
                       "apple-m4-b" 'tb5 "tenant-alpha" 'gqa-moe 'bucket3-failover-cut
                       8 512 65536 claimed-margin-milli: 1000 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: 5)
                     ;; Linux RoCEv2 Bucket-1 E_univ lemma
                     (make-fabric-peer-transfer
                       "h200-roce-1" 'rocev2 "tenant-alpha" 'mla-moe 'bucket1-lemma
                       4 64 32768 claimed-margin-milli: 1000 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: 5)
                     ;; Ascend HIXL Bucket-3 failover cut (4th model family -> 2M=8 < M*(M-1)=12!)
                     (make-fabric-peer-transfer
                       "ascend-910c-1" 'hixl "tenant-alpha" 'jepa-world 'bucket3-failover-cut
                       4 512 65536 claimed-margin-milli: 1000 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: 5)
                     ;; Honest cross-silicon narrow tie within [-2*eps_hw, 2*eps_hw] (diff=25 <= 30) -> QUARANTINED, 0 false slashes!
                     (make-fabric-peer-transfer
                       "honest-cross-silicon" 'rocev2 "tenant-alpha" 'gqa-moe 'bucket1-lemma
                       2 64 32768 claimed-margin-milli: 1025 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: 5)
                     ;; Byzantine forged MAC peer -> SLASHED
                     (make-fabric-peer-transfer
                       "byz-forged-mac" 'rocev2 "tenant-alpha" 'gqa-moe 'bucket1-lemma
                       2 64 32768 mac-valid?: #f dred-epoch: 5)
                     ;; Byzantine margin drift beyond 2*eps_hw (diff=120 > 30) -> SLASHED
                     (make-fabric-peer-transfer
                       "byz-drift" 'hixl "tenant-alpha" 'mla-moe 'bucket1-lemma
                       2 64 32768 claimed-margin-milli: 1120 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t dred-epoch: 5)
                     ;; Cross-tenant peer -> BLOCKED
                     (make-fabric-peer-transfer
                       "evil-tenant" 'tb5 "tenant-evil" 'hybrid-ssm 'bucket1-lemma
                       2 64 32768 dred-epoch: 5)
                     ;; Stale DRed epoch peer -> BLOCKED
                     (make-fabric-peer-transfer
                       "stale-epoch" 'rocev2 "tenant-alpha" 'mla-moe 'bucket3-failover-cut
                       2 512 65536 dred-epoch: 2)))
                 (rc (router-schedule-tri-fabric-with-vocab-epilogue!
                       ring "tenant-alpha" 701 5 peers vq-idx w-flat h-hot
                       epilogue-backend: 'metal active-m-rows: 1)))
            (check (router-tri-fabric-schedule-receipt-admitted? rc) => #t)
            (check (router-tri-fabric-schedule-receipt-verdict-tag rc)
                   => 'admitted-tri-fabric-with-tb5-overflow-deflection)
            (check (router-tri-fabric-schedule-receipt-model-families-count rc) => 4)
            (check (router-tri-fabric-schedule-receipt-two-sort-codecs rc) => 8)
            (check (router-tri-fabric-schedule-receipt-pairwise-adapter-cost rc) => 12)
            (check (router-tri-fabric-schedule-receipt-two-sort-strictly-dominant? rc) => #t)
            ;; Apple TB5 <= 10 UC QP hardware invariant + idempotent overflow deflection
            (check (router-tri-fabric-schedule-receipt-tb5-active-uc-qps rc) => 10)
            (check (router-tri-fabric-schedule-receipt-tb5-deflected-qps rc) => 4)
            (check (router-tri-fabric-schedule-receipt-tb5-qp-cap-respected? rc) => #t)
            (check (router-tri-fabric-schedule-receipt-rocev2-admitted-count rc) => 1)
            (check (router-tri-fabric-schedule-receipt-hixl-admitted-count rc) => 1)
            (check (router-tri-fabric-schedule-receipt-bucket1-lemma-zero-wave-count rc) => 2)
            (check (router-tri-fabric-schedule-receipt-bucket3-failover-cut-count rc) => 2)
            ;; Honest tie quarantine (0 false slashes!) vs Byzantine slashing & tenant/epoch blocks
            (check (router-tri-fabric-schedule-receipt-honest-tie-quarantined-count rc) => 1)
            (check (router-tri-fabric-schedule-receipt-honest-false-slashes rc) => 0)
            (check (router-tri-fabric-schedule-receipt-byzantine-slashed-count rc) => 2)
            (check (router-tri-fabric-schedule-receipt-tenant-or-epoch-blocked-count rc) => 2)
            ;; Paired vocab-centroid-epilogue verified + Shannon dominance
            (check (router-tri-fabric-schedule-receipt-vocab-epilogue-verified? rc) => #t)
            (check (vce-t.vocab-epilogue-descriptor-pack-winner-id
                     (router-tri-fabric-schedule-receipt-vocab-epilogue-pack rc)) => 0)
            (check (fx< (router-tri-fabric-schedule-receipt-total-fabric-wire-bytes rc)
                        (router-tri-fabric-schedule-receipt-total-dense-baseline-bytes rc)) => #t)
            (check (fl> (router-tri-fabric-schedule-receipt-shannon-fabric-gain rc) 10.0) => #t)))))

    (test-case "Fail-closed uncertified epilogue rejection and 1/5 LeanPoo closePending recertification"
      (let ((ring (create-command-ring 64)))
        (let-values (((vq-idx w-flat h-hot) (%make-vq-fixture)))
          (let* ((p1 (make-fabric-peer-transfer "tb5-1" 'tb5 "tenant-a" 'hybrid-ssm 'bucket1-lemma
                                                4 64 32768 dred-epoch: 3))
                 (rej (router-schedule-tri-fabric-with-vocab-epilogue!
                        ring "tenant-a" 702 3 (list p1) vq-idx w-flat h-hot
                        outward-rounding-certified?: #f)))
            (check (router-tri-fabric-schedule-receipt-admitted? rej) => #f)
            (check (router-tri-fabric-schedule-receipt-verdict-tag rej)
                   => 'rejected-vocab-epilogue-uncertified))))

      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
              (let-values (((ok? pend cached) (router-recertify-epistemic-fabric-policy! obl5 8 150))
                           ((bad-qp? _p1 _c1) (router-recertify-epistemic-fabric-policy! obl5 12 150))
                           ((bad-ppm? _p2 _c2) (router-recertify-epistemic-fabric-policy! obl5 10 50)))
                (check ok? => #t)
                (check pend => #b00010)
                (check cached => 4)
                (check bad-qp? => #f)
                (check bad-ppm? => #f)))))))))
