;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & End-to-End Tests for `Router.weave-handoff`:
;;;   1. Isomorphic `E_iso` sub-turn `<think>` zero-copy `Split-Merkle` `EMUU-KV` +
;;;      decoupled `SSM` + `SRFI-226` micro-quantum physical migration (`0-ULP`
;;;      multi-step post-handoff `forward-row-step!` token & `fnv64` identity);
;;;   2. Heterogeneous cross-arch (`HybridSsm -> GqaMoe`) `E_iso` fail-closed firewall
;;;      (`0` raw-KV leaks) & `64B` `Bucket-1` `E_univ` Lemma-Cartridge `0-Wave`
;;;      graduation + `OESTM -> DRed` premise retraction revocation;
;;;   3. Zero-trust cross-tenant isolation & `1/5` `LeanPoo.FFI` selective recertification.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-layer-major
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/objects
        :tao3k/kontinuum/router/weave-handoff/interface)

(export router-weave-physical-handoff-pbt-test)

(def (%prefill! m seq toks)
  (let lp ((xs toks) (p 0))
    (if (null? xs) p
      (begin
        (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

(def (%mk-alt-hidden hdim)
  (let ((v (make-f32vector hdim 0.0)))
    (let lp ((i 0))
      (when (fx< i hdim)
        (f32vector-set! v i (if (even? i) -0.88 0.91))
        (lp (fx+ i 1))))
    v))

(def router-weave-physical-handoff-pbt-test
  (test-suite "Router.weave-handoff Physical Split-Merkle Migration & Two-Sort Cartridge PBT"

    (test-case "Isomorphic HybridSsm E_iso sub-turn Split-Merkle + SSM + SRFI-226 migration preserves 0-ULP decode"
      ;; Validate Yuanxu `WeaveHandoff` module interface descriptor & `RouterWeaveHandoffScopeType` contract
      (let ((exports-obj (.@ (.@ WeaveHandoff core) exports)))
        (check (eq? (.@ WeaveHandoff identity) 'weave-handoff) => #t)
        (check (eq? (.@ (validate RouterWeaveHandoffScopeType exports-obj) RouterWeavePhysicalHandoffProto.)
                    RouterWeavePhysicalHandoffProto.) => #t)
        (check (and (engine-contract-admissible? RouterWeavePhysicalHandoffProto. 'weave-handoff) #t) => #t))
      (reset-router-weave-handoff-metrics!)
      (let* ((cap   (make-native-leanpoo-proof-kernel-capability))
             (nl 2) (hdim 32) (nexp 6) (vsz 64) (tpb 4)
             (mk-m  (lambda ()
                      (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261511)))
             (m-src (mk-m))
             (m-dst (mk-m))
             (bpb   (max 1024 (model-kv-block-bytes m-src)))
             (ar-s  (emmu-arena-create 32 bpb))
             (ar-d  (emmu-arena-create 32 bpb))
             (ssm-b (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m-src))))))
        (emmu-arena-attach-ssm-pool! ar-s 16 ssm-b)
        (emmu-arena-attach-ssm-pool! ar-d 16 ssm-b)
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((sq-s   (emmu-seq-create ar-s 16))
                   (mf-s   (attach-edvm-manifold! sq-s (create-edvm-seq-manifold 64 nl)))
                   (bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 4 expert-bytes: 65536))
                   (_bm    (edvm-manifold-set-moe-residency-bank! mf-s bank))
                   (rtr    (create-endogenous-substrate-router bank seq-manifold: mf-s))
                   ;; Prefill 16 tokens -> 4 Super32 slabs (`0..3`)
                   (p0     (%prefill! m-src sq-s '(3 5 7 9 11 13 15 17 19 21 23 25 27 29 31 33)))
                   (pool-d (emuu-canonical-pool-create))
                   ;; Deliberately preseed out-of-order non-prefix slabs `(2 0 1)` on peer!
                   (seeded (router-preseed-peer-canonical-slabs!
                             ar-s sq-s pool-d '(2 0 1) model-epoch: 1 plasticity-epoch: 1 tokens-per-block: tpb))
                   (h0     (make-f32vector hdim 0.72))
                   (h1     (%mk-alt-hidden hdim))
                   (sig0   (router-compute-centered-spectral-sig256 h0))
                   (dec-n  0))
              (check seeded => 3)
              (let-values (((e1 sig1 _h _d) (router-infer-endogenous-experts rtr m-src h1)))
                (let* ((ep-evil (make-weave-peer-handoff-endpoint
                                  (make-weave-worker-node 'worker-attacker "tenant-evil" #xDEAD 'hybrid-ssm-moe 1
                                    '(201 202 203 204) '(201 202 203 204) e1 sig1 0 8 #t)
                                  ar-d pool-d #f m-dst #f #f))
                       (ep-loc  (make-weave-peer-handoff-endpoint
                                  (make-weave-worker-node 'worker-local "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                                    '(201) '(201) (vector '() '()) sig0 2 8 #t)
                                  ar-s #f #f m-src #f #f))
                       (ep-peer (make-weave-peer-handoff-endpoint
                                  (make-weave-worker-node 'worker-iso-b "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                                    '(203 201 202) '(201 202 203) e1 sig1 0 8 #t)
                                  ar-d pool-d #f m-dst #f #f))
                       (rcpt    (router-execute-subturn-weave-physical-handoff!
                                  rtr m-src ar-s sq-s h1 sig0 8
                                  (list ep-evil ep-loc ep-peer)
                                  piece-text: "亚轮次谱漂移触发远端零拷贝非前缀块与递归状态迁移。"
                                  current-worker-id: 'worker-local
                                  weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                                  source-arch-sort: 'hybrid-ssm-moe model-epoch: 1 plasticity-epoch: 1
                                  split-merkle-blks: '(202 203 201 204)
                                  interactive-decode-fn: (lambda () (set! dec-n (fx+ dec-n 1)))))
                       (sq-d    (router-weave-subturn-handoff-receipt-hydrated-seq rcpt)))
                  (check (router-weave-subturn-handoff-receipt-admitted? rcpt) => #t)
                  (check (router-weave-subturn-handoff-receipt-handoff-mode rcpt) => 'isomorphic-split-merkle-zero-copy)
                  (check (router-weave-subturn-handoff-receipt-selected-worker-id rcpt) => 'worker-iso-b)
                  (check (router-weave-subturn-handoff-receipt-tenant-isolated? rcpt) => #t)
                  (check (router-weave-subturn-handoff-receipt-reused-merkle-slabs rcpt) => 3)
                  (check (router-weave-subturn-handoff-receipt-delta-shipped-slabs rcpt) => 1)
                  (check (router-weave-subturn-handoff-receipt-preempt-copied-bytes rcpt) => 0)
                  (check (router-weave-subturn-handoff-receipt-meets-interactive-slo? rcpt) => #t)
                  (check (< (router-weave-subturn-handoff-receipt-interactive-wait-us rcpt)
                            (router-weave-subturn-handoff-receipt-monolithic-wait-us rcpt)) => #t)
                  (check (< (router-weave-subturn-handoff-receipt-physical-wire-bytes rcpt)
                            (router-weave-subturn-handoff-receipt-monolithic-prefix-bytes rcpt)) => #t)
                  (check (> (router-weave-subturn-handoff-receipt-shannon-handoff-gain rcpt) 2.5) => #t)
                  (check (router-weave-subturn-handoff-receipt-hydrated-bit-identical? rcpt) => #t)
                  (check dec-n => 1)
                  ;; Multi-step post-handoff neural decode MUST be 100% 0-ULP token & fnv64 identical!
                  (let verify-steps ((step 0) (pos p0) (tok 37))
                    (when (fx< step 3)
                      (let-values (((ts _ls fs) (forward-row-step! m-src sq-s pos tok #f #t 0 nl #f))
                                   ((td _ld fd) (forward-row-step! m-dst sq-d pos tok #f #t 0 nl #f)))
                        (check td => ts)
                        (check fd => fs)
                        (verify-steps (fx+ step 1) (fx+ pos 1) ts))))
                  (emmu-seq-release-all! sq-d)))
              (emmu-seq-release-all! sq-s))))
        (emmu-arena-destroy! ar-s) (emmu-arena-destroy! ar-d)
        (model-destroy! m-src) (model-destroy! m-dst)))

    (test-case "Heterogeneous HybridSsm -> GqaMoe blocks E_iso raw KV, mounts 0-wave E_univ cartridge, and revokes on DRed"
      (dock-blind-interconnect-port-capability!)
      (let* ((cap    (make-native-leanpoo-proof-kernel-capability))
             (nl 2) (hdim 32) (nexp 6) (vsz 64)
             (m-ssm  (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz 4 20261521))
             (m-gqa  (model-create-gqa-moe nl hdim 4 2 1 nexp 2 16 0 vsz 4 20261522))
             (ar-ssm (emmu-arena-create 24 (max 1024 (model-kv-block-bytes m-ssm))))
             (ar-gqa (emmu-arena-create 24 (max 1024 (model-kv-block-bytes m-gqa)))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((sq-ssm  (emmu-seq-create ar-ssm 12))
                   (sq-gqa  (emmu-seq-create ar-gqa 12))
                   (mf-ssm  (attach-edvm-manifold! sq-ssm (create-edvm-seq-manifold 48 nl)))
                   (mf-gqa  (attach-edvm-manifold! sq-gqa (create-edvm-seq-manifold 48 nl)))
                   (sp-gqa  (sgpt-plasticity-runtime-create hdim 4))
                   (fed-ssm (epistemic-federation-runtime-create #x1111 101 vsz #x55aa))
                   (fed-gqa (epistemic-federation-runtime-create #x2222 202 vsz #x55aa sgpt-runtime: sp-gqa))
                   (bank    (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 4 expert-bytes: 65536))
                   (rtr     (create-endogenous-substrate-router bank seq-manifold: mf-ssm))
                   (p0      (%prefill! m-ssm sq-ssm '(4 8 12 16)))
                   (h0      (make-f32vector hdim 0.65))
                   (h1      (%mk-alt-hidden hdim))
                   (sig0    (router-compute-centered-spectral-sig256 h0))
                   (lanes   (vector 1 -1 1 -1 1 -1 1 -1)))
              (let-values (((e1 sig1 _h _d) (router-infer-endogenous-experts rtr m-ssm h1)))
                (let* ((ep-loc  (make-weave-peer-handoff-endpoint
                                  (make-weave-worker-node 'worker-ssm "tenant-beta" #xCAFE 'hybrid-ssm-moe 1
                                    '() '() (vector '() '()) sig0 3 8 #t)
                                  ar-ssm #f fed-ssm m-ssm #f mf-ssm))
                       (ep-gqa  (make-weave-peer-handoff-endpoint
                                  (make-weave-worker-node 'worker-gqa "tenant-beta" #xCAFE 'gqa-moe 1
                                    '() '() e1 sig1 0 8 #t)
                                  ar-gqa #f fed-gqa m-gqa sp-gqa mf-gqa))
                       (rcpt    (router-execute-subturn-weave-physical-handoff!
                                  rtr m-ssm ar-ssm sq-ssm h1 sig0 8 (list ep-loc ep-gqa)
                                  piece-text: "Switching mid-turn to heterogeneous GQA-MoE peer via E_univ."
                                  clause-id: 2 current-worker-id: 'worker-ssm
                                  weave-tenant-id: "tenant-beta" weave-domain-u64: #xCAFE
                                  source-arch-sort: 'hybrid-ssm-moe model-epoch: 1
                                  allow-e-univ-fallback?: #t tx-federation-rt: fed-ssm
                                  cartridge-route-key: 'subturn-lemma-q2 cartridge-fwht-lanes: lanes
                                  cartridge-query-pos: p0 cartridge-query-tok: 19))
                       (mrcpt   (router-weave-subturn-handoff-receipt-graduated-mount-receipt rcpt))
                       (eng-gqa (engine-create "cpu" m-gqa ar-gqa 4 32))
                       (bc-gqa  (batch-ctx-create m-gqa 4 32)))
                  (check (router-weave-subturn-handoff-receipt-admitted? rcpt) => #t)
                  (check (router-weave-subturn-handoff-receipt-handoff-mode rcpt)
                         => 'heterogeneous-e-univ-cartridge-zero-wave)
                  (check (router-weave-subturn-handoff-receipt-cross-arch-iso-blocked? rcpt) => #t)
                  (check (graduated-peer-mount-receipt-mounted-zero-gpu? mrcpt) => #t)
                  (check (graduated-peer-mount-receipt-gpu-waves mrcpt) => 0)
                  (check (> (router-weave-subturn-handoff-receipt-shannon-handoff-gain rcpt) 100.0) => #t)
                  ;; Verify 0-wave L0 hit on GqaMoe peer, then instant revocation on OESTM -> DRed!
                  (batch-reset! bc-gqa)
                  (batch-push-probe-ex! bc-gqa sq-gqa 0 19 #f 0 #t 'subturn-lemma-q2 lanes)
                  (engine-batch-exec! eng-gqa bc-gqa 1 0)
                  (check (batch-l0-short-circuits bc-gqa) => 1)
                  (let ((obank (oestm-bank-create 8 4)))
                    (edvm-revoke-graduated-clause-dred! mf-gqa sp-gqa obank '(0) 2))
                  (batch-reset! bc-gqa)
                  (batch-push-probe-ex! bc-gqa sq-gqa 0 19 #f 0 #t 'subturn-lemma-q2 lanes)
                  (engine-batch-exec! eng-gqa bc-gqa 1 0)
                  (check (batch-l0-short-circuits bc-gqa) => 1)
                  ;; Cross-tenant-only pool MUST fail closed (`admitted? == #f`)
                  (let* ((ep-bad (make-weave-peer-handoff-endpoint
                                   (make-weave-worker-node 'worker-rogue "tenant-rogue" #xBAD0 'gqa-moe 2
                                     '() '() e1 sig1 0 8 #t)
                                   ar-gqa #f fed-gqa m-gqa sp-gqa mf-gqa))
                         (rbad   (router-execute-subturn-weave-physical-handoff!
                                   rtr m-ssm ar-ssm sq-ssm h1 sig0 8 (list ep-bad)
                                   piece-text: "Probe rogue tenant isolation."
                                   weave-tenant-id: "tenant-beta" weave-domain-u64: #xCAFE))
                         (obl5   (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
                    (check (router-weave-subturn-handoff-receipt-admitted? rbad) => #f)
                    (check (router-weave-subturn-handoff-receipt-handoff-mode rbad) => 'fail-closed-zero-trust)
                    (let-values (((ok1? p1 c1) (router-recertify-weave-handoff-policy! obl5 240 350))
                                 ((ok2? _p2 _c2) (router-recertify-weave-handoff-policy! obl5 400 350)))
                      (check ok1? => #t)
                      (check p1 => #b00001)
                      (check c1 => #b11111)
                      (check ok2? => #f)))
                  (engine-destroy! eng-gqa)))
              (epistemic-federation-runtime-close! fed-ssm)
              (epistemic-federation-runtime-close! fed-gqa)
              (for-each emmu-seq-release-all! (list sq-ssm sq-gqa)))))
        (for-each emmu-arena-destroy! (list ar-ssm ar-gqa))
        (for-each model-destroy! (list m-ssm m-gqa))))))
