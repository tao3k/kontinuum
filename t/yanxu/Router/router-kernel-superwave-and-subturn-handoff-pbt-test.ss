;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Randomized Property-Based & Adversarial Verification Suite for
;;; `Router.kernel-superwave` (`t/yanxu/Router/router-kernel-superwave-and-subturn-handoff-pbt-test.ss`).

(import :std/test
        :clan/poo/object
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/objects
        :tao3k/kontinuum/router/kernel-superwave/types
        :tao3k/kontinuum/router/kernel-superwave/objects
        :tao3k/kontinuum/router/kernel-superwave/interface)

(export router-kernel-superwave-and-subturn-handoff-pbt-test)

(def router-kernel-superwave-and-subturn-handoff-pbt-test
  (test-suite "Router.kernel-superwave 256B STileLang Co-Scheduler & Sub-Turn WEAVE Handoff PBT"

    (test-case "sealed scope contract, tri-backend STileLang 0-ULP CST audit, and narrow-vs-wide phase transition"
      (check (element? RouterKernelSuperwaveScopeType (.@ (.@ KernelSuperwave core) exports)) => #t)
      (reset-router-kernel-superwave-metrics!)
      (for-each
        (lambda (bk)
          (check (router-certify-stile-router-0ulp? bk) => #t))
        '(metal cuda ascend))
      (let* ((nl 2) (nexp 6) (hdim 32) (moed 32)
             (m    (model-create-gqa-moe nl hdim 4 2 1 nexp 2 moed 0 64 4 20261401))
             (dcap (make-hermetic-host-block-device-capability))
             (expb (* 3 hdim moed 4))
             (q2b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
             (eob  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
             (tape (make-u8vector (* 16 256) 0)))
        (with-host-block-device-capability dcap
          (lambda ()
            (let* ((bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                             expert-bytes: expb q2-bytes: q2b eora-bytes: eob))
                   (pstore (create-physical-elastic-moe-store
                             nl nexp hdim moed backing-path: "rks-test.bin" eora-rank: 2 ring-cap-bytes: 4096)))
              (physical-elastic-moe-bind-model-weights!
                pstore bank (model-prop m 'layers)
                layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
              ;; Hot-load experts 2 & 3 then demote to Q2+EoRA so lowbit + epilogue records emit
              (intent-moe-enter-reasoning-phase! bank 1 'superwave-bench (vector '(2 3) '(2 3)))
              (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank 0 2))
              (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank 0 3))
              ;; 1. Narrow M_eff = 2 -> asymmetric-vector-or-amx across all 3 silicon substrates
              (for-each
                (lambda (bk)
                  (let ((rn (router-co-schedule-kernel-superwave!
                              pstore bank 0 '(2 3) bk tape group-sizes: '(1 1))))
                    (check (router-kernel-superwave-receipt-admitted? rn) => #t)
                    (check (router-kernel-superwave-receipt-stile-router-0ulp-clean? rn) => #t)
                    (check (router-kernel-superwave-receipt-compute-wave-path rn) => 'asymmetric-vector-or-amx)
                    (check (router-kernel-superwave-receipt-pingpong-zero-hbm? rn) => #t)
                    (check (router-kernel-superwave-receipt-interstage-hbm-spill-bytes rn) => 0)
                    (check (> (router-kernel-superwave-receipt-unfused-hbm-bytes rn) 0) => #t)
                    (check (router-kernel-superwave-receipt-lowbit-dispatches rn) => 2)
                    (check (router-kernel-superwave-receipt-tape-records-emitted rn) => 4)
                    (check (> (router-kernel-superwave-receipt-shannon-superwave-gain rn) 2.5) => #t)))
                '(metal cuda ascend))
              ;; 2. Wide M_eff = 32 -> ping-pong-matrix-or-cube across all 3 silicon substrates
              (for-each
                (lambda (bk)
                  (let ((rw (router-co-schedule-kernel-superwave!
                              pstore bank 0 '(2 3) bk tape group-sizes: '(16 16))))
                    (check (router-kernel-superwave-receipt-admitted? rw) => #t)
                    (check (router-kernel-superwave-receipt-compute-wave-path rw) => 'ping-pong-matrix-or-cube)
                    (check (< (router-kernel-superwave-receipt-matrix-channel-cost rw)
                              (router-kernel-superwave-receipt-vector-channel-cost rw)) => #t)
                    (check (router-kernel-superwave-receipt-pingpong-zero-hbm? rw) => #t)
                    (check (> (router-kernel-superwave-receipt-shannon-superwave-gain rw) 10.0) => #t)))
                '(metal cuda ascend))
              ;; 3. Grammar-constrained mode deterministically forces 0-ULP exact dispatches
              (let ((rg (router-co-schedule-kernel-superwave!
                          pstore bank 0 '(2 3) 'metal tape group-sizes: '(4 4) grammar-constrained?: #t)))
                (check (router-kernel-superwave-receipt-admitted? rg) => #t)
                (check (router-kernel-superwave-receipt-exact-dispatches rg) => 2)
                (check (router-kernel-superwave-receipt-lowbit-dispatches rg) => 0)
                (check (router-kernel-superwave-receipt-tape-records-emitted rg) => 2))
              ;; 4. Corrupted slab seal fails closed atomically with 0 emitted records
              (let ((sl2 (physical-elastic-moe-slab-ref pstore 0 2)))
                (set! (physical-expert-slab-seal-valid? sl2) #f)
                (let ((rbad (router-co-schedule-kernel-superwave!
                              pstore bank 0 '(2 3) 'cuda tape group-sizes: '(4 4))))
                  (check (router-kernel-superwave-receipt-admitted? rbad) => #f)
                  (check (router-kernel-superwave-receipt-tape-records-emitted rbad) => 0))
                (set! (physical-expert-slab-seal-valid? sl2) #t))
              ;; 5. Randomized 18-trial invariant sweep
              (let lp ((t 0))
                (when (< t 18)
                  (let* ((bk (list-ref '(metal cuda ascend) (modulo t 3)))
                         (g1 (+ 1 (modulo (* t 5) 20)))
                         (g2 (+ 1 (modulo (* t 7) 20)))
                         (gr (zero? (modulo t 4)))
                         (rc (router-co-schedule-kernel-superwave!
                               pstore bank 0 '(2 3) bk tape group-sizes: (list g1 g2)
                               grammar-constrained?: gr)))
                    (check (router-kernel-superwave-receipt-admitted? rc) => #t)
                    (check (+ (router-kernel-superwave-receipt-exact-dispatches rc)
                              (router-kernel-superwave-receipt-lowbit-dispatches rc)) => 2)
                    (check (<= (router-kernel-superwave-receipt-shannon-superwave-bytes rc)
                               (router-kernel-superwave-receipt-degenerate-roofline-bytes rc)) => #t)
                    (check (router-kernel-superwave-receipt-interstage-hbm-spill-bytes rc) => 0))
                  (lp (+ t 1))))
              (physical-elastic-moe-store-close! pstore))))
        (model-destroy! m)))

    (test-case "sub-turn streaming <think> CJK/EN spectral drift: retain vs local hotswap vs zero-copy Split-Merkle WEAVE handoff"
      (let* ((nl 2) (nexp 6) (hdim 32) (moed 16)
             (m   (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed 0 64 4 20261409))
             (bnk (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 4
                    expert-bytes: 65536 q2-bytes: 8192 eora-bytes: 4096))
             (rtr (create-endogenous-substrate-router bnk))
             (h0  (let ((v (make-f32vector hdim 0.0)))
                    (let lp ((i 0))
                      (when (< i hdim)
                        (f32vector-set! v i (if (< i 16) 0.75 -0.65))
                        (lp (+ i 1))))
                    v))
             (h0-near (let ((v (make-f32vector hdim 0.0)))
                        (let lp ((i 0))
                          (when (< i hdim)
                            (f32vector-set! v i (if (< i 16) 0.72 -0.62))
                            (lp (+ i 1))))
                        v))
             (h1-shift (let ((v (make-f32vector hdim 0.0)))
                         (let lp ((i 0))
                           (when (< i hdim)
                             (f32vector-set! v i (if (even? i) -0.90 0.85))
                             (lp (+ i 1))))
                         v))
             (sig0 (router-compute-centered-spectral-sig256 h0)))
        ;; Warm initial regime experts locally
        (let-values (((e0 _s0 _h _d) (router-infer-endogenous-experts rtr m h0)))
          (intent-moe-enter-reasoning-phase! bnk 1 'initial-think-regime e0))
        ;; 1. Low drift at sentence end -> retain-current-residency (0 churn)
        (let ((v-keep (router-evaluate-subturn-think-drift-and-handoff!
                        rtr m h0-near sig0 8 piece-text: "保持当前子目标推演。")))
          (check (router-subturn-drift-verdict-action v-keep) => 'retain-current-residency)
          (check (router-subturn-drift-verdict-cjk-clause? v-keep) => #t)
          (check (router-subturn-drift-verdict-handoff-shannon-cost-bytes v-keep) => 0))
        ;; 2. High drift with no WEAVE peer advantage -> local-endogenous-hotswap (0 hardcoded hints)
        (let ((v-loc (router-evaluate-subturn-think-drift-and-handoff!
                       rtr m h1-shift sig0 8 piece-text: "切换至跨模态非前缀代数证明。"
                       clause-id: 9 current-worker-id: 'worker-a)))
          (check (router-subturn-drift-verdict-action v-loc) => 'local-endogenous-hotswap)
          (check (router-subturn-drift-verdict-cjk-clause? v-loc) => #t)
          (check (>= (router-subturn-drift-verdict-spectral-drift-pct v-loc) 38) => #t))
        ;; 3. Fresh cold bank + high drift where zero-trust WEAVE peer holds warm Split-Merkle blocks & hot experts
        (let* ((bnk2 (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 4 expert-bytes: 65536))
               (rtr2 (create-endogenous-substrate-router bnk2)))
          (let-values (((e1 sig1 _h _d) (router-infer-endogenous-experts rtr2 m h1-shift)))
            (let* ((w-evil (make-weave-worker-node
                             'worker-evil "tenant-attacker" #xCAFE 'hybrid-ssm-moe 1
                             '(101 102 103 104) '(101 102 103 104) e1 sig1 0 8 #t))
                   (w-local (make-weave-worker-node
                              'worker-a "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                              '(101) '(101) (vector '() '()) sig0 2 8 #t))
                   (w-peer  (make-weave-worker-node
                              'worker-b "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                              '(103 101 102) '(101 102 103) e1 sig1 0 8 #t))
                   (v-wv (router-evaluate-subturn-think-drift-and-handoff!
                           rtr2 m h1-shift sig0 8
                           piece-text: "转向远端热驻节点继续零拷贝推演。"
                           current-worker-id: 'worker-a
                           weave-workers: (list w-evil w-local w-peer)
                           weave-tenant-id: "tenant-alpha"
                           weave-domain-u64: #xBEEF
                           source-arch-sort: 'hybrid-ssm-moe
                           model-epoch: 1
                           split-merkle-blks: '(102 103 101 104))))
              (check (router-subturn-drift-verdict-action v-wv) => 'handoff-to-weave-peer)
              (check (router-subturn-drift-verdict-selected-worker-id v-wv) => 'worker-b)
              (check (router-subturn-drift-verdict-tenant-isolated? v-wv) => #t)
              (check (router-subturn-drift-verdict-reused-split-merkle-blocks v-wv) => 3)
              (check (router-subturn-drift-verdict-delta-split-merkle-blocks v-wv) => 1)
              (check (< (router-subturn-drift-verdict-handoff-shannon-cost-bytes v-wv)
                        (router-subturn-drift-verdict-local-cold-reload-bytes v-wv)) => #t))))
        (model-destroy! m))
      ;; 4. Native LeanPoo 1/5 selective policy recertification
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cert) (router-recertify-kernel-superwave-policy! obl5 42)))
              (check ok? => #t)
              (check pend => #b00001)
              (check cert => #b11111))))))))
