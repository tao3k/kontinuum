;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Multi-Core Race Property-Based Test Suite for Concurrent
;;; Multi-Core Async `EoRA` Slab Refinement & Dual-Track `Split-Merkle` /
;;; Tri-Silicon Byzantine Federation Mesh
;;; (`t/yanxu/Runtime/edvm/edvm-federated-async-refinement-mesh-pbt-test.ss`, < 400 LOC).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/actor-epistemic-mesh
        :tao3k/kontinuum/runtime/edvm/federated-async-refinement-mesh)

(export edvm-federated-async-refinement-mesh-pbt-test)

(def edvm-federated-async-refinement-mesh-pbt-test
  (test-suite "Runtime.Edvm — Concurrent Multi-Core Async EoRA Refinement & Split-Merkle Byzantine Federation Mesh"

    (test-case "POO C4 contract admissibility, EdvmScopeType seal, and 1/5 LeanPoo selective recertification"
      (check (element? EdvmScopeType (.@ Edvm core exports)) => #t)
      (check (engine-contract-admissible? EdvmFederatedAsyncRefinementMeshProto. 'unit) => #t)
      (check (and (memq 'lockfree-multicore-aba-fenced-async-eora-refinement
                        (engine-capabilities EdvmFederatedAsyncRefinementMeshProto.)) #t) => #t)
      (let ((pcap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability pcap
          (lambda ()
            (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
              (let-values (((ok? pend cert) (edvm-recertify-federated-refinement-policy! obl5 4 500)))
                (check ok? => #t)
                (check pend => #b00001)
                (check cert => #b11111))
              (let-values (((bad? _p _c) (edvm-recertify-federated-refinement-policy! obl5 0 500)))
                (check bad? => #f)))))))

    (test-case "Multi-core concurrent async EoRA refinement + mid-flight foreground N:M wave + ABA generation race fence + 0-ULP grammar exactness"
      (reset-federated-refinement-mesh-metrics!)
      (let* ((nl 4) (hdim 64) (moed 128) (nexp 6) (vsz 96)
             (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 vsz 4 20261291))
             (m-ref (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 vsz 4 20261291))
             (exp-b (* 3 hdim moed 4))
             (q2-b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
             (eo-b  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
             (ar    (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m))))
             (dcap  (make-hermetic-host-block-device-capability)))
        ;; Sub-threshold 32x32 preflight test: 0 wasted cold direct reads when Q2+EoRA(rank=1) >= Q4 bytes!
        (with-host-block-device-capability dcap
          (lambda ()
            (let* ((b32 (create-intent-moe-bank 1 3 base-core-cap: 1 cap-per-layer: 3))
                   (s32 (create-physical-elastic-moe-store
                          1 3 32 32 backing-path: "frm-sub32.bin" eora-rank: 2 async-eora-demote?: #t))
                   (m32 (model-create-hybrid-ssm 1 32 4 2 1 2 4 4 4 "S" 3 2 32 0 32 4 20261290)))
              (physical-elastic-moe-bind-model-weights!
                s32 b32 (model-prop m32 'layers)
                layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
              (intent-moe-bind-user-intent! b32 1 'coding '(1))
              (intent-moe-slot-demote-step! b32 (intent-moe-slot-ref b32 0 1))
              (let* ((rd0 (cdr (assq 'cold-direct-reads (physical-elastic-moe-store-stats s32))))
                     (r32 (edvm-run-concurrent-async-eora-refinement! s32 worker-lanes: 2))
                     (rd1 (cdr (assq 'cold-direct-reads (physical-elastic-moe-store-stats s32)))))
                (check (concurrent-eora-refinement-receipt-commits-installed r32) => 0)
                (check (- rd1 rd0) => 0))
              (physical-elastic-moe-store-close! s32)
              (model-destroy! m32))))
        (with-host-block-device-capability dcap
          (lambda ()
            (let* ((bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                             expert-bytes: exp-b q2-bytes: q2-b eora-bytes: eo-b tau-tail-bps: 600))
                   (ugov   (create-uma-coexistent-moe-governor ring-cap-bytes: 4096))
                   (pstore (create-physical-elastic-moe-store
                             nl nexp hdim moed backing-path: "frm-async-eora.bin"
                             eora-rank: 2 power-iters: 4 ring-cap-bytes: 4096 async-eora-demote?: #t)))
              (uma-coexist-attach-bank! ugov bank auto-prewave-sync?: #f)
              (physical-elastic-moe-bind-model-weights!
                pstore bank (model-prop m 'layers)
                layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
              (intent-moe-bind-user-intent! bank 1 'coding '(2 3 4))
              ;; Demote dynamic experts (2, 3, 4 across 4 layers = 12 slabs) to `q2-eora` with deferred async queue!
              (let llp ((l 0))
                (when (fx< l nl)
                  (for-each
                    (lambda (e)
                      (let ((sl (intent-moe-slot-ref bank l e)))
                        (when sl (intent-moe-slot-demote-step! bank sl))))
                    '(2 3 4))
                  (llp (fx+ l 1))))
              (check (physical-elastic-moe-pending-refinements pstore) => 12)
              ;; Run 3-lane concurrent background EoRA refinement WHILE concurrently:
              ;;   (a) running a 4-lane x 8-fiber foreground Actor N:M neural wave on `m`, AND
              ;;   (b) triggering an adversarial ABA generation cycle (`cold-unloaded -> hot-resident -> q2-eora`)
              ;;       on `(layer=0, eid=2)` and `(layer=1, eid=3)` mid-flight!
              (let* ((tasks (map (lambda (i)
                                   (make-actor-epistemic-task-spec
                                     i (list (make-u8vector 64 (fx+ 10 (fxmodulo i 3))))
                                     (list 3 (fx+ 5 (fxmodulo i 4)))
                                     semantic-promise-digest: (fx+ 800 (fxmodulo i 2))))
                                 '(0 1 2 3 4 5 6 7)))
                     (mesh-box (box #f))
                     (rcpt (edvm-run-concurrent-async-eora-refinement!
                             pstore worker-lanes: 3
                             midflight-interleave-fn:
                             (lambda ()
                               ;; ABA hazard injection on 2 slots while refiner threads compute EoRA!
                               (physical-elastic-moe-transition-slot! pstore 0 2 'q2-eora 'cold-unloaded)
                               (physical-elastic-moe-transition-slot! pstore 0 2 'cold-unloaded 'hot-resident)
                               (physical-elastic-moe-transition-slot! pstore 0 2 'hot-resident 'q2-eora)
                               (physical-elastic-moe-transition-slot! pstore 1 3 'q2-eora 'q2-warm)
                               ;; Live 4-lane x 8-fiber N:M inference wave running concurrently with refiners!
                               (set-box! mesh-box (edvm-run-actor-epistemic-mesh! m tasks worker-lanes: 4))))))
                (check (concurrent-eora-refinement-receipt-jobs-extracted rcpt) => 12)
                ;; 10 valid slabs installed, 2 ABA-mutated slabs deterministically rejected (`0` stale overwrites)!
                (check (concurrent-eora-refinement-receipt-commits-installed rcpt) => 10)
                (check (concurrent-eora-refinement-receipt-aba-stale-rejected rcpt) => 2)
                (check (concurrent-eora-refinement-receipt-aba-stale-overwrites rcpt) => 0)
                (check (concurrent-eora-refinement-receipt-distortion-strictly-reduced? rcpt) => #t)
                (check (< (concurrent-eora-refinement-receipt-eora-frobenius-sq-err rcpt)
                          (concurrent-eora-refinement-receipt-warm-frobenius-sq-err rcpt)) => #t)
                (check (concurrent-eora-refinement-receipt-seals-intact? rcpt) => #t)
                (check (actor-epistemic-mesh-receipt-linear-dma-double-frees (unbox mesh-box)) => 0)
                ;; Verify `(1, 3)` remained `'q2-warm` with `rank == 0` (no ABA overwrite from stale EoRA job!)
                (let ((sl13 (physical-elastic-moe-slab-ref pstore 1 3)))
                  (check (physical-expert-slab-tier sl13) => 'q2-warm)
                  (check (q2-eora-matrix-rank (physical-expert-slab-q2-gate sl13)) => 0))
                ;; Verify grammar-constrained execution on refined store matches exact FP32 `m-ref` at `0-ULP`!
                (let ((sq-e (emmu-seq-create ar 8))
                      (sq-r (emmu-seq-create ar 8))
                      (mf-e (create-edvm-seq-manifold 32 nl))
                      (bs   (vocab-bitset-create vsz)))
                  (vocab-bitset-allow! bs 5) (vocab-bitset-allow! bs 19) (vocab-bitset-allow! bs 41)
                  (edvm-manifold-set-moe-residency-bank! mf-e bank)
                  (attach-edvm-manifold! sq-e mf-e)
                  (let-values (((te _le fnv-e) (forward-row-step! m sq-e 0 7 bs #t 0 nl #f))
                               ((tr _lr fnv-r) (forward-row-step! m-ref sq-r 0 7 bs #t 0 nl #f)))
                    (check te => tr)
                    (check fnv-e => fnv-r))
                  (emmu-seq-release-all! sq-e) (emmu-seq-release-all! sq-r)))
              (physical-elastic-moe-store-close! pstore))))
        (emmu-arena-destroy! ar)
        (model-destroy! m) (model-destroy! m-ref)))

    (test-case "Dual-track non-prefix Split-Merkle EMUU-KV hydration + Tri-Silicon Byzantine E_univ adjudication"
      (let* ((pcap  (make-native-leanpoo-proof-kernel-capability))
             (m-ssm (model-create-hybrid-ssm 4 32 4 2 1 2 4 4 4 "SGSG" 6 2 16 0 96 4 20261292))
             (m-gqa (model-create-gqa-moe 2 24 4 2 1 4 2 16 0 64 4 20261293))
             (m-mla (model-create-mla-moe 2 28 4 8 16 8 4 2 16 0 80 4 20261294))
             (m-byz (model-create-gqa-moe 2 24 4 2 1 4 2 16 0 64 4 20261295))
             (bpb   (max 1024 (model-kv-block-bytes m-ssm)))
             (ar-s  (emmu-arena-create 24 bpb))
             (ar-d  (emmu-arena-create 24 bpb))
             (sq-s  (emmu-seq-create ar-s 8))
             (sq-d  (emmu-seq-create ar-d 8))
             (sq-p  (emmu-seq-create ar-s 8))
             (cpool (emuu-canonical-pool-create))
             (mf-g  (create-edvm-seq-manifold 24 2))
             (mf-m  (create-edvm-seq-manifold 24 2))
             (mf-b  (create-edvm-seq-manifold 24 2))
             (sg-g  (sgpt-plasticity-runtime-create 24 4))
             (sg-m  (sgpt-plasticity-runtime-create 28 4))
             (sg-b  (sgpt-plasticity-runtime-create 24 4)))
        ;; Prefill 3 blocks (12 tokens) into `sq-s`, pre-seed first 2 non-prefix blocks into `cpool`,
        ;; and append a 3rd delta block so Split-Merkle ships ONLY 1 delta block + 2 32B Merkle digests!
        (let lp ((p 0))
          (when (fx< p 8)
            (forward-row-step! m-ssm sq-s p (fx+ 3 p) 0 #f 0 4 #f)
            (lp (fx+ p 1))))
        (let ((buf (make-u8vector bpb 0)))
          (let blp ((bi 0))
            (when (fx< bi (emmu-seq-block-count sq-s))
              (emmu-slab-read-bytes! ar-s (emmu-seq-block-at sq-s bi) buf 0 bpb)
              (emuu-canonical-pool-intern! cpool 1 1 (fx* bi 4) buf)
              (blp (fx+ bi 1)))))
        (let lp ((p 8))
          (when (fx< p 12)
            (forward-row-step! m-ssm sq-s p (fx+ 11 p) 0 #f 0 4 #f)
            (lp (fx+ p 1))))
        (with-formal-proof-kernel-capability pcap
          (lambda ()
            (let* ((tx-fed  (epistemic-federation-runtime-create 7101 11 96 4455 eps-hw-milli: 15))
                   (rx-wide (epistemic-federation-runtime-create 7202 22 64 4455 sgpt-runtime: sg-g eps-hw-milli: 15))
                   (rx-tie  (epistemic-federation-runtime-create 7303 33 80 4455 sgpt-runtime: sg-m eps-hw-milli: 15))
                   (rx-byz  (epistemic-federation-runtime-create 7404 44 64 4455 sgpt-runtime: sg-b eps-hw-milli: 15))
                   (lanes   '#(#x1234 #x2345 #x3456 #x4567 #x5678 #x6789))
                   (rcpt    (edvm-run-federated-split-merkle-and-byzantine-handoff!
                              ar-s sq-s ar-d sq-d cpool
                              m-ssm sq-p tx-fed
                              m-gqa mf-g sg-g rx-wide
                              m-mla mf-m sg-m rx-tie
                              m-byz mf-b sg-b rx-byz
                              'fed-lemma-beta lanes 2 0 5)))
              (check (federated-handoff-mesh-receipt-split-merkle-hydrated? rcpt) => #t)
              (check (federated-handoff-mesh-receipt-split-merkle-bit-identical? rcpt) => #t)
              (check (< (federated-handoff-mesh-receipt-split-merkle-wire-bytes rcpt)
                        (federated-handoff-mesh-receipt-monolithic-wire-bytes rcpt)) => #t)
              (check (> (federated-handoff-mesh-receipt-split-merkle-wire-gain rcpt) 2.0) => #t)
              (check (federated-handoff-mesh-receipt-cross-arch-e-iso-rejected? rcpt) => #t)
              (check (federated-handoff-mesh-receipt-honest-wide-mounted-zero-gpu? rcpt) => #t)
              (check (federated-handoff-mesh-receipt-honest-tie-quarantined? rcpt) => #t)
              (check (federated-handoff-mesh-receipt-honest-false-slashes rcpt) => 0)
              (check (federated-handoff-mesh-receipt-byzantine-slashed? rcpt) => #t)
              (check (federated-handoff-mesh-receipt-byzantine-slashed-bond rcpt) => 500)
              (check (federated-handoff-mesh-receipt-byzantine-mounts rcpt) => 0)
              (for-each epistemic-federation-runtime-close! (list tx-fed rx-wide rx-tie rx-byz)))))
        (for-each emmu-seq-release-all! (list sq-s sq-d sq-p))
        (emmu-arena-destroy! ar-s) (emmu-arena-destroy! ar-d)
        (for-each model-destroy! (list m-ssm m-gqa m-mla m-byz))))))
