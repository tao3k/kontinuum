;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/weave-handoff/objects
;;; Module:    Router.weave-handoff (Beyond-Transformer Sub-Turn Physical State Handoff)
;;;
;;; Couples `Router.kernel-superwave` endogenous `<think>` sub-turn drift verdicts to:
;;;   1. `Runtime.Edvm` zero-copy `Split-Merkle` `EMUU-KV` non-prefix delta-cut migration,
;;;      decoupled `SSM` slot transfer, `edvm-manifold-fork` causal manifold synchronization,
;;;      and `SRFI-226` one-shot continuation micro-quantum preemption (`0-ULP` post-handoff
;;;      decode parity, `preempt_copied_bytes == 0`, `wait_us <= interactive_slo_cap_us`);
;;;   2. Cross-architecture `E_iso` fail-closed rejection (`0` cross-arch raw-KV leaks) and
;;;      `64B` MAC-authenticated `Bucket-1` `E_univ` Lemma-Cartridge `0-Wave` graduation;
;;;   3. `1/5` `LeanPoo.FFI` selective policy recertification.
;;; Strictly `< 400 LOC`, zero hardcoded keyword hints, zero raw OS mutexes/threads.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/router/endogenous-substrate/types
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/kernel-superwave/types
        :tao3k/kontinuum/router/kernel-superwave/objects
        "./types.ss")

(export
  (import: "./types.ss")
  RouterWeavePhysicalHandoffProto.
  default-router-weave-handoff-telemetry-sink
  reset-router-weave-handoff-metrics!
  router-weave-handoff-metrics
  router-preseed-peer-canonical-slabs!
  router-execute-subturn-weave-physical-handoff!
  router-recertify-weave-handoff-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterWeavePhysicalHandoffProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                'router-weave-subturn-physical-state-handoff
  implementation-name:         'zero-copy-split-merkle-srfi226-and-two-sort-cartridge-relay
  zero-ulp-exact?:             #t
  default-merkle-digest-bytes: 32
  default-quantum-cap-us:      250
  default-srfi226-switch-us:   4
  default-heavy-copy-switch-us: 640
  default-interactive-slo-us:  350
  default-total-hydration-us:  1200
  default-arrival-offset-us:   40
  default-subturn-drift-pct:   25
  proof-full-mask:             #b11111
  proof-handoff-touch:         #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterWeavePhysicalHandoffProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-merkle-digest-bytes) :fixnum) 0)
           (fx<= (fx+ (:- (.@ m default-quantum-cap-us) :fixnum)
                      (:- (.@ m default-srfi226-switch-us) :fixnum))
                 (:- (.@ m default-interactive-slo-us) :fixnum))))
    (.defmethod (engine-capabilities (m (prototype RouterWeavePhysicalHandoffProto.)))
      (qualifier (policy-append))
      '(zero-copy-split-merkle-and-ssm-subturn-physical-migration
        srfi226-one-shot-micro-quantum-hol-preemption
        cross-arch-e-iso-firewall-and-zero-wave-e-univ-cartridge-relay))))

(force-object RouterWeavePhysicalHandoffProto.)

(def default-router-weave-handoff-telemetry-sink
  (make-still-telemetry-sink
    8 '(subturn-handoff-evals e-iso-split-merkle-handoffs e-univ-cartridge-relays
        cross-arch-e-iso-rejects cross-tenant-rejects srfi226-zero-copy-quanta
        ssm-slot-transfers selective-recerts)))

(def (%rwh-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-weave-handoff-telemetry-sink slot delta))
  (void))

(def (%rwh-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-router-weave-handoff-telemetry-sink slot)))
    s))

(def (reset-router-weave-handoff-metrics!) => :void
  (telemetry-sink-reset! default-router-weave-handoff-telemetry-sink)
  (void))

(def (router-weave-handoff-metrics) => :list
  (list (cons 'subturn-handoff-evals       (%rwh-tel-ref 0))
        (cons 'e-iso-split-merkle-handoffs (%rwh-tel-ref 1))
        (cons 'e-univ-cartridge-relays     (%rwh-tel-ref 2))
        (cons 'cross-arch-e-iso-rejects    (%rwh-tel-ref 3))
        (cons 'cross-tenant-rejects        (%rwh-tel-ref 4))
        (cons 'srfi226-zero-copy-quanta    (%rwh-tel-ref 5))
        (cons 'ssm-slot-transfers          (%rwh-tel-ref 6))
        (cons 'selective-recerts           (%rwh-tel-ref 7))))

;; Interns an arbitrary (including out-of-order non-prefix) subset of `Super32` slabs
;; from `(src-arena, src-seq)` into `peer-pool` at `(model-epoch, plasticity-epoch)`.
(def (router-preseed-peer-canonical-slabs!
       (src-arena : emmu-slab-arena) (src-seq : emmu-seq)
       (peer-pool : emuu-canonical-pool) (block-indices : :list)
       model-epoch: (model-epoch 1) plasticity-epoch: (plasticity-epoch 1)
       tokens-per-block: (tpb 4)) => :fixnum
  (let* ((bpb   (emmu-slab-arena-bytes-per-block src-arena))
         (nblks (emmu-seq-block-count src-seq))
         (buf   (make-u8vector bpb 0)))
    (let lp ((xs block-indices) (cnt 0))
      (if (null? xs) cnt
        (let ((bi (:- (car xs) :fixnum)))
          (if (and (fx>= bi 0) (fx< bi nblks))
            (let ((bid (emmu-seq-block-at src-seq bi)))
              (when (fx>= bid 0)
                (emmu-slab-read-bytes! src-arena bid buf 0 bpb)
                (emuu-canonical-pool-intern!
                  peer-pool model-epoch plasticity-epoch (fx* bi tpb) buf))
              (lp (cdr xs) (fx+ cnt 1)))
            (lp (cdr xs) cnt)))))))

(def (%transfer-decoupled-ssm-slot!
       (src-arena : emmu-slab-arena) (src-seq : emmu-seq)
       (dst-arena : emmu-slab-arena) (dst-seq : emmu-seq)) => :fixnum
  (let ((src-sp  (emmu-slab-arena-ssm-pool src-arena))
        (dst-sp  (emmu-slab-arena-ssm-pool dst-arena))
        (src-sid (emmu-seq-ssm-slot-id src-seq)))
    (if (and (emmu-slab-arena? src-sp) (emmu-slab-arena? dst-sp) (fx>= src-sid 0))
      (let* ((sb  (emmu-slab-arena-bytes-per-block src-sp))
             (db  (emmu-slab-arena-bytes-per-block dst-sp))
             (len (fxmin sb db))
             (ns  (emmu-seq-ensure-writable-ssm-slot! dst-seq)))
        (if (and (fx>= ns 0) (fx> len 0))
          (let ((tmp (make-u8vector len 0)))
            (emmu-slab-read-bytes! src-sp src-sid tmp 0 len)
            (emmu-slab-write-bytes! dst-sp ns tmp 0 len)
            (%rwh-tel! 6 1)
            len)
          0))
      0)))

(def (%find-endpoint-by-id (eps : :list) (wid : :symbol))
  (let lp ((xs eps))
    (if (null? xs) #f
      (let ((ep (:- (car xs) weave-peer-handoff-endpoint)))
        (if (eq? (weave-worker-node-worker-id (weave-peer-handoff-endpoint-worker-node ep)) wid)
          ep (lp (cdr xs)))))))

(def (%filter-tenant-isolated-endpoints (eps : :list) (tenant-id : :string) (domain-u64 : :integer))
  (let lp ((xs eps) (admitted '()) (rejected 0))
    (if (null? xs)
      (begin
        (when (fx> rejected 0) (%rwh-tel! 4 rejected))
        (values (reverse admitted) rejected))
      (let* ((ep (:- (car xs) weave-peer-handoff-endpoint))
             (wn (weave-peer-handoff-endpoint-worker-node ep)))
        (if (and (string=? (weave-worker-node-weave-tenant-id wn) tenant-id)
                 (= (weave-worker-node-weave-domain-u64 wn) domain-u64))
          (lp (cdr xs) (cons ep admitted) rejected)
          (lp (cdr xs) admitted (fx+ rejected 1)))))))

(def (router-execute-subturn-weave-physical-handoff!
       (rtr : endogenous-substrate-router)
       src-model
       (src-arena : emmu-slab-arena)
       (src-seq : emmu-seq)
       (current-hidden : :f32vector)
       (anchor-sig256 : :u64vector)
       (subturn-tokens : :fixnum)
       (peer-endpoints : :list)
       piece-text:             (piece-text "")
       explicit-boundary?:     (explicit-boundary? #f)
       clause-id:              (clause-id 1)
       current-worker-id:      (current-worker-id 'local-worker)
       weave-tenant-id:        (weave-tenant-id "tenant-default")
       weave-domain-u64:       (weave-domain-u64 1)
       source-arch-sort:       (source-arch-sort 'hybrid-ssm-moe)
       model-epoch:            (model-epoch 1)
       plasticity-epoch:       (plasticity-epoch 1)
       split-merkle-blks:      (split-merkle-blks '())
       allow-e-univ-fallback?: (allow-e-univ? #t)
       drift-threshold-pct:    (drift-thr-opt #f)
       tx-federation-rt:       (tx-fed #f)
       cartridge-route-key:    (cart-route-key 'subturn-e-univ-lemma)
       cartridge-fwht-lanes:   (cart-fwht-lanes '#(1 -1 1 -1 1 -1 1 -1))
       cartridge-query-pos:    (cart-pos 4)
       cartridge-query-tok:    (cart-tok 11)
       interactive-decode-fn:  (decode-fn (lambda () (void)))
       proto:                  (proto RouterWeavePhysicalHandoffProto.))
  => router-weave-subturn-handoff-receipt
  (%rwh-tel! 0 1)
  (let-values (((adm-eps _rej-cnt)
                (%filter-tenant-isolated-endpoints peer-endpoints weave-tenant-id weave-domain-u64)))
    (if (null? adm-eps)
      (make-router-weave-subturn-handoff-receipt
        #f 'fail-closed-zero-trust 'none 'none #t #f 0 0 0 0 64 1.0 0 0 0 #t #f #f #f #f)
      (let* ((workers (map weave-peer-handoff-endpoint-worker-node adm-eps))
             (thr     (or drift-thr-opt (:- (.@ proto default-subturn-drift-pct) :fixnum)))
             (verdict (router-evaluate-subturn-think-drift-and-handoff!
                        rtr src-model current-hidden anchor-sig256 subturn-tokens
                        piece-text: piece-text explicit-boundary?: explicit-boundary?
                        clause-id: clause-id current-worker-id: current-worker-id
                        weave-workers: workers weave-tenant-id: weave-tenant-id
                        weave-domain-u64: weave-domain-u64 source-arch-sort: source-arch-sort
                        model-epoch: model-epoch split-merkle-blks: split-merkle-blks
                        allow-e-univ-fallback?: allow-e-univ? drift-threshold-pct: thr))
             (act     (router-subturn-drift-verdict-action verdict))
             (sel-id  (router-subturn-drift-verdict-selected-worker-id verdict))
             (tsort   (router-subturn-drift-verdict-transport-sort verdict))
             (ep      (%find-endpoint-by-id adm-eps sel-id)))
        (if (or (not (eq? act 'handoff-to-weave-peer)) (not ep))
          (make-router-weave-subturn-handoff-receipt
            #t (if (eq? act 'local-endogenous-hotswap) 'local-endogenous-hotswap 'retain-local)
            current-worker-id 'local-in-place #t #f (emmu-seq-block-count src-seq) 0 0 0 64 1.0
            0 0 0 #t src-seq #t #f #f)
          (using (p ep :- weave-peer-handoff-endpoint)
            (let* ((mq-cfg (make-micro-quantum-config
                             (:- (.@ proto default-quantum-cap-us) :fixnum)
                             (:- (.@ proto default-srfi226-switch-us) :fixnum)
                             (:- (.@ proto default-heavy-copy-switch-us) :fixnum)
                             (:- (.@ proto default-interactive-slo-us) :fixnum)))
                   (hsrc   (make-f32vector 128 0.5))
                   (hdst   (make-f32vector 128 0.0))
                   (mq-r   (run-preemptive-micro-quantum-schedule!
                             mq-cfg hsrc hdst
                             (:- (.@ proto default-total-hydration-us) :fixnum)
                             (:- (.@ proto default-arrival-offset-us) :fixnum)
                             decode-fn))
                   (_qt    (%rwh-tel! 5 (micro-quantum-receipt-quanta-executed mq-r)))
                   (cp-b   (micro-quantum-receipt-preempt-copied-bytes mq-r))
                   (w-us   (micro-quantum-receipt-max-interactive-wait-us mq-r))
                   (m-us   (micro-quantum-receipt-monolithic-wait-us mq-r))
                   (slo?   (micro-quantum-receipt-meets-interactive-slo? mq-r)))
              (cond
                ;; Case A: Isomorphic `E_iso` Zero-Copy Split-Merkle + Decoupled SSM Migration
                ((and (memq tsort '(e-iso-split-merkle e-iso-jepa-pyramidal-landmark))
                      (emmu-slab-arena? p.arena)
                      (emuu-canonical-pool? p.canonical-pool))
                 (let* ((tpb    (fxmax 1 (model-tokens-per-block src-model)))
                        (mdig-b (:- (.@ proto default-merkle-digest-bytes) :fixnum))
                        (pkt    (emuu-split-merkle-build-delta-packet
                                  src-arena src-seq p.canonical-pool
                                  model-epoch plasticity-epoch tpb mdig-b))
                        (dseq   (emmu-seq-create p.arena (emmu-seq-max-blocks src-seq)))
                        (hyd?   (and dseq (emuu-split-merkle-hydrate-cut!
                                            p.arena dseq p.canonical-pool pkt)))
                        (ssm-b  (if (and hyd? dseq)
                                  (%transfer-decoupled-ssm-slot! src-arena src-seq p.arena dseq)
                                  0))
                        (_mf    (let ((smf (seq-edvm-manifold src-seq)))
                                  (when (and hyd? dseq smf)
                                    (attach-edvm-manifold! dseq (edvm-manifold-fork smf)))))
                        (bit?   (and hyd? dseq
                                     (emuu-seqs-bit-identical? src-arena src-seq p.arena dseq)))
                        (loc-cb (router-subturn-drift-verdict-local-cold-reload-bytes verdict))
                        (phys-b (fxmax 1 (fx+ (emuu-split-merkle-cut-packet-split-merkle-wire-bytes pkt) ssm-b)))
                        (mono-b (fxmax phys-b (+ (emuu-split-merkle-cut-packet-monolithic-wire-bytes pkt)
                                                 ssm-b loc-cb)))
                        (gain   (exact->inexact
                                  (.call proto shannon-compression-gain mono-b phys-b))))
                   (when (and hyd? bit?) (%rwh-tel! 1 1))
                   (make-router-weave-subturn-handoff-receipt
                     (and hyd? bit? (fx= cp-b 0) slo?)
                     'isomorphic-split-merkle-zero-copy sel-id tsort #t #f
                     (emuu-split-merkle-cut-packet-shared-slabs-on-peer pkt)
                     (emuu-split-merkle-cut-packet-missing-delta-slabs pkt)
                     ssm-b phys-b mono-b gain cp-b w-us m-us slo? dseq bit? #f #f)))

                ;; Case B: Heterogeneous Cross-Arch `E_iso` Firewall + `E_univ` 0-Wave Cartridge Relay
                ((and (memq tsort '(e-univ-lemma-cartridge e-univ-jepa-capsule))
                      (epistemic-federation-runtime? tx-fed)
                      (epistemic-federation-runtime? p.federation-rt)
                      p.consumer-model
                      (sgpt-plasticity-runtime? p.consumer-sgpt)
                      (edvm-seq-manifold? p.consumer-mf))
                 (let* ((iso-v  (edvm-attempt-cross-arch-isomorphic-cut!
                                  tx-fed p.federation-rt current-worker-id 0 0 1))
                        (iso-b? (not (fed-ingress-verdict-mounted? iso-v)))
                        (_ib    (when iso-b? (%rwh-tel! 3 1)))
                        (cart   (edvm-emit-neural-lemma-cartridge!
                                  src-model src-seq tx-fed p.federation-rt
                                  current-worker-id 0 1 2 cart-route-key cart-fwht-lanes
                                  clause-id cart-pos cart-tok))
                        (mrcpt  (edvm-graduate-cartridge-to-peer!
                                  p.consumer-model p.consumer-mf p.consumer-sgpt
                                  p.federation-rt cart current-worker-id))
                        (ok-m?  (and iso-b?
                                     (graduated-peer-mount-receipt-mounted-zero-gpu? mrcpt)
                                     (fx= (graduated-peer-mount-receipt-gpu-waves mrcpt) 0)))
                        (phys-b (fxmax 64 (emitted-lemma-cartridge-frame-bytes cart)))
                        (loc-cb (router-subturn-drift-verdict-local-cold-reload-bytes verdict))
                        (mono-b (fxmax phys-b (+ (* (fxmax 1 (emmu-seq-block-count src-seq))
                                                    (emmu-slab-arena-bytes-per-block src-arena))
                                                 loc-cb)))
                        (gain   (exact->inexact
                                  (.call proto shannon-compression-gain mono-b phys-b))))
                   (when ok-m? (%rwh-tel! 2 1))
                   (make-router-weave-subturn-handoff-receipt
                     (and ok-m? (fx= cp-b 0) slo?)
                     'heterogeneous-e-univ-cartridge-zero-wave sel-id tsort #t iso-b?
                     0 0 0 phys-b mono-b gain cp-b w-us m-us slo? #f #f mrcpt cart)))

                (else
                 (make-router-weave-subturn-handoff-receipt
                   #f 'fail-closed-zero-trust sel-id tsort #t #f 0 0 0 0 64 1.0
                   cp-b w-us m-us slo? #f #f #f #f))))))))))

(def (router-recertify-weave-handoff-policy!
       obl-table (new-quantum-cap-us : :fixnum) (interactive-slo-us : :fixnum)
       proto: (proto RouterWeavePhysicalHandoffProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-handoff-touch) :fixnum))
         (sw-us   (:- (.@ proto default-srfi226-switch-us) :fixnum))
         (admit?  (and (fx> new-quantum-cap-us 0)
                       (fx<= (fx+ new-quantum-cap-us sw-us) interactive-slo-us)))
         (pend    (formal-proof-kernel-pending-mask obl-table touch-m))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend (if admit? pend 0)))
         (ok?     (and admit? (fx= pend touch-m) (fx= cert full-m))))
    (when ok? (%rwh-tel! 7 1))
    (values ok? pend cert)))
