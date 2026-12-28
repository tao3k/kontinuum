;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/epistemic-fabric-scheduler/fabric-scheduler-ops
;;; Role:      Multi-Host Apple TB5 (`<= 10` UC QP Overflow Deflection) / Linux RoCEv2 /
;;;            Ascend HIXL Dual-Track (`Bucket-1` `E_univ` Lemma + `Bucket-3` Ping-Pong Cut)
;;;            Epistemic Transport Scheduler Coupled with `Kernel.bitplane-dma (+vocab-centroid-epilogue)`
;;;            (`< 400 LOC`, strict downward `prefix-in`, zero duplicate KV/Attention wrappers).

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/objects bdma.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/types vce-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        "./types.ss")

(export
  (import: "./types.ss")
  RouterEpistemicFabricSchedulerProto.
  default-router-epistemic-fabric-telemetry-sink
  router-epistemic-fabric-scheduler-metrics
  reset-router-epistemic-fabric-scheduler-metrics!
  make-fabric-peer-transfer
  router-schedule-tri-fabric-with-vocab-epilogue!
  router-recertify-epistemic-fabric-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterEpistemicFabricSchedulerProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:           'router-tri-fabric-dual-track-epistemic-scheduler
  implementation-name:    'tb5-rocev2-hixl-two-sort-bucket1-bucket3-vocab-epilogue
  zero-ulp-exact?:        #t
  tb5-max-active-uc-qps:  10
  min-outward-guard-ppm:  100
  min-two-sort-families:  4
  proof-full-mask:        #b11111
  proof-fabric-touch:     #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterEpistemicFabricSchedulerProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m tb5-max-active-uc-qps) :fixnum) 0)
           (fx<= (:- (.@ m tb5-max-active-uc-qps) :fixnum) 10)
           (fx>= (:- (.@ m min-outward-guard-ppm) :fixnum) 100)))))

(force-object RouterEpistemicFabricSchedulerProto.)

(def +rfs-tel-slots+
  '((schedules-run . 0) (tb5-overflow-deflections . 1)
    (bucket1-zero-wave-lemmas . 2) (bucket3-failover-cuts . 3)
    (honest-ties-quarantined . 4) (byzantine-peers-slashed . 5)
    (tenant-or-epoch-blocks . 6) (selective-policy-recerts . 7)))

(def default-router-epistemic-fabric-telemetry-sink
  (make-still-telemetry-sink
    8 '(rfs-runs rfs-tb5-defl rfs-b1 rfs-b3
        rfs-tie rfs-slash rfs-blk rfs-recerts)))

(def (%rfs-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-epistemic-fabric-telemetry-sink slot delta))
  (void))

(def (%rfs-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-router-epistemic-fabric-telemetry-sink slot))) s))

(def (reset-router-epistemic-fabric-scheduler-metrics!) => :void
  (telemetry-sink-reset! default-router-epistemic-fabric-telemetry-sink) (void))

(def (router-epistemic-fabric-scheduler-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%rfs-tel-ref (cdr kv)))) +rfs-tel-slots+))

(def (make-fabric-peer-transfer
       (peer-id : :string)
       (transport-fabric : :symbol)
       (tenant-id : :string)
       (model-arch : :symbol)
       (track-kind : :symbol)
       (requested-uc-qps : :fixnum)
       (payload-bytes : :fixnum)
       (dense-baseline-bytes : :fixnum)
       claimed-margin-milli:   (claimed-m : :fixnum := 1000)
       reference-margin-milli: (ref-m : :fixnum := 1000)
       eps-hw-milli:           (eps-m : :fixnum := 15)
       mac-valid?:             (mac-ok? : :boolean := #t)
       equivocating?:          (equiv? : :boolean := #f)
       dred-epoch:             (dep : :fixnum := 1))
  => fabric-peer-transfer-spec
  (make-fabric-peer-transfer-spec
    peer-id transport-fabric tenant-id model-arch track-kind
    (fxmax 1 requested-uc-qps) (fxmax 64 payload-bytes)
    (fxmax (fxmax 64 payload-bytes) dense-baseline-bytes)
    claimed-m ref-m (fxmax 1 eps-m) mac-ok? equiv? (fxmax 0 dep)))

(def (%fabric->backend (fab : :symbol)) => :symbol
  (case fab
    ((tb5) 'metal)
    ((hixl) 'ascend)
    (else 'cuda)))

(def (%distinct-arch-count (specs : :list)) => :fixnum
  (let lp ((xs specs) (seen '()))
    (if (null? xs)
      (length seen)
      (let ((a (fabric-peer-transfer-spec-model-arch (:- (car xs) fabric-peer-transfer-spec))))
        (lp (cdr xs) (if (memq a seen) seen (cons a seen)))))))

(def (router-schedule-tri-fabric-with-vocab-epilogue!
       (ring : command-ring)
       (tenant-id : :string)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       (peer-specs : :list)
       (vq-idx : vocab-quotient-index)
       (w-flat : :f32vector)
       (h-vec : :f32vector)
       epilogue-backend:            (epi-backend : :symbol := 'metal)
       active-m-rows:               (m-rows : :fixnum := 1)
       outward-rounding-certified?: (outward-cert? : :boolean := #t)
       outward-guard-ppm:           (out-ppm : :fixnum := 100)
       dfa-forced-span-tokens:      (dfa-span : :fixnum := 0)
       model-families-override:     (mf-override #f)
       proto:                       (proto RouterEpistemicFabricSchedulerProto.))
  => router-tri-fabric-schedule-receipt
  (let* ((tb5-cap (:- (.@ proto tb5-max-active-uc-qps) :fixnum))
         (m-fam   (if (and (fixnum? mf-override) (fx> mf-override 0))
                    mf-override
                    (fxmax 1 (%distinct-arch-count peer-specs))))
         (two-m   (fx* 2 m-fam))
         (pair-c  (fx* m-fam (fxmax 0 (fx- m-fam 1))))
         (dom2m?  (fx< two-m pair-c))
         (vce-pk  (vce.pack-vocab-centroid-epilogue-descriptor!
                    ring epi-backend wave-domain min-dred-epoch m-rows
                    vq-idx w-flat h-vec
                    outward-rounding-certified?: outward-cert?
                    outward-guard-ppm: out-ppm
                    dfa-forced-span-tokens: dfa-span
                    verify-0ulp-exact?: #t))
         (vce-ok? (vce.verify-vocab-centroid-epilogue-pack vce-pk ring wave-domain min-dred-epoch)))
    (let lp ((xs peer-specs) (decs '())
             (tb5-used 0) (tb5-defl 0)
             (roce-n 0) (hixl-n 0) (b1-n 0) (b3-n 0)
             (tie-n 0) (slash-n 0) (blk-n 0)
             (wire-b 0) (dense-b 0))
      (if (null? xs)
        (let* ((epi-b   (vce-t.vocab-epilogue-descriptor-pack-epilogue-dram-bytes vce-pk))
               (epi-dn  (vce-t.vocab-epilogue-descriptor-pack-dense-lmhead-bytes vce-pk))
               (tot-w   (fx+ wire-b (if vce-ok? epi-b 0)))
               (tot-d   (fx+ dense-b (if vce-ok? epi-dn 0)))
               (chan    (bdma.resolve-backend-shannon-channel epi-backend))
               (gain    (exact->inexact (.call chan shannon-compression-gain
                                               (fxmax 1 tot-d) (fxmax 1 tot-w))))
               (admitted-peers (fx+ b1-n b3-n))
               (ok?     (and vce-ok?
                             (fx<= tb5-used tb5-cap)
                             (fx> admitted-peers 0)
                             (fx< tot-w tot-d)))
               (vtag    (cond
                          ((not vce-ok?) 'rejected-vocab-epilogue-uncertified)
                          ((fx= admitted-peers 0) 'rejected-no-admitted-peers)
                          ((fx> tb5-defl 0) 'admitted-tri-fabric-with-tb5-overflow-deflection)
                          (else 'admitted-tri-fabric-dual-track))))
          (%rfs-tel! 0 1)
          (when (fx> tb5-defl 0) (%rfs-tel! 1 1))
          (when (fx> b1-n 0) (%rfs-tel! 2 b1-n))
          (when (fx> b3-n 0) (%rfs-tel! 3 b3-n))
          (when (fx> tie-n 0) (%rfs-tel! 4 tie-n))
          (when (fx> slash-n 0) (%rfs-tel! 5 slash-n))
          (when (fx> blk-n 0) (%rfs-tel! 6 blk-n))
          (make-router-tri-fabric-schedule-receipt
            ok? vtag tenant-id wave-domain min-dred-epoch
            m-fam two-m pair-c dom2m?
            tb5-used tb5-defl (fx<= tb5-used tb5-cap)
            roce-n hixl-n b1-n b3-n
            tie-n 0 slash-n blk-n
            vce-pk vce-ok? tot-w tot-d gain (reverse decs)))
        (using (p (:- (car xs) fabric-peer-transfer-spec) :- fabric-peer-transfer-spec)
          (let ((diff (fxabs (fx- p.claimed-margin-milli p.reference-margin-milli)))
                (tie-band (fx* 2 p.eps-hw-milli)))
            (cond
              ;; Gate 1: Strict tenant & DRed causal epoch isolation
              ((or (not (string=? p.tenant-id tenant-id))
                   (fx< p.dred-epoch min-dred-epoch))
               (lp (cdr xs)
                   (cons (make-fabric-dispatch-decision
                           p.peer-id p.transport-fabric p.track-kind
                           #f #f #f #f 0 0 'blocked-tenant-or-stale-epoch 0)
                         decs)
                   tb5-used tb5-defl roce-n hixl-n b1-n b3-n
                   tie-n slash-n (fx+ blk-n 1) wire-b dense-b))
              ;; Gate 2: MAC authentication & anti-equivocation Byzantine slashing
              ((or (not p.mac-valid?) p.equivocating?)
               (lp (cdr xs)
                   (cons (make-fabric-dispatch-decision
                           p.peer-id p.transport-fabric p.track-kind
                           #f #f #t #f 0 0 'slashed-byzantine-forged-or-equivocating 0)
                         decs)
                   tb5-used tb5-defl roce-n hixl-n b1-n b3-n
                   tie-n (fx+ slash-n 1) blk-n wire-b dense-b))
              ;; Gate 3: Honest cross-silicon [-2*eps_hw, 2*eps_hw] tie quarantine (0 false slashes!)
              ((and (fx> diff 0) (fx<= diff tie-band))
               (lp (cdr xs)
                   (cons (make-fabric-dispatch-decision
                           p.peer-id p.transport-fabric p.track-kind
                           #f #t #f #f 0 0 'quarantined-honest-cross-silicon-tie 0)
                         decs)
                   tb5-used tb5-defl roce-n hixl-n b1-n b3-n
                   (fx+ tie-n 1) slash-n blk-n wire-b dense-b))
              ;; Gate 4: Beyond 2*eps_hw numerical drift -> Byzantine forgery slash
              ((fx> diff tie-band)
               (lp (cdr xs)
                   (cons (make-fabric-dispatch-decision
                           p.peer-id p.transport-fabric p.track-kind
                           #f #f #t #f 0 0 'slashed-byzantine-margin-drift 0)
                         decs)
                   tb5-used tb5-defl roce-n hixl-n b1-n b3-n
                   tie-n (fx+ slash-n 1) blk-n wire-b dense-b))
              ;; Gate 5: Admit over Apple TB5 (<= 10 UC QP idempotent overflow deflection), RoCEv2, or HIXL
              (else
               (let* ((is-tb5?  (eq? p.transport-fabric 'tb5))
                      (rem-qp   (if is-tb5? (fxmax 0 (fx- tb5-cap tb5-used)) p.requested-uc-qps))
                      (take-qp  (if is-tb5? (fxmin p.requested-uc-qps rem-qp) p.requested-uc-qps))
                      (ovf-qp   (if is-tb5? (fxmax 0 (fx- p.requested-uc-qps take-qp)) 0))
                      (defl?    (fx> ovf-qp 0))
                      (is-b1?   (eq? p.track-kind 'bucket1-lemma))
                      (dtag     (cond
                                  (defl? 'admitted-tb5-overflow-deflected-idempotent)
                                  (is-b1? 'admitted-bucket1-e-univ-zero-wave)
                                  (else 'admitted-bucket3-pingpong-cut))))
                 (lp (cdr xs)
                     (cons (make-fabric-dispatch-decision
                             p.peer-id p.transport-fabric p.track-kind
                             #t #f #f defl? take-qp ovf-qp dtag p.payload-bytes)
                           decs)
                     (if is-tb5? (fx+ tb5-used take-qp) tb5-used)
                     (fx+ tb5-defl ovf-qp)
                     (if (eq? p.transport-fabric 'rocev2) (fx+ roce-n 1) roce-n)
                     (if (eq? p.transport-fabric 'hixl) (fx+ hixl-n 1) hixl-n)
                     (if is-b1? (fx+ b1-n 1) b1-n)
                     (if is-b1? b3-n (fx+ b3-n 1))
                     tie-n slash-n blk-n
                     (fx+ wire-b p.payload-bytes)
                     (fx+ dense-b p.dense-baseline-bytes)))))))))))

(def (router-recertify-epistemic-fabric-policy!
       obl-handle
       (new-tb5-max-uc-qps : :fixnum)
       (new-outward-guard-ppm : :fixnum)
       proto: (proto RouterEpistemicFabricSchedulerProto.))
  (let* ((full-mask  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-mask (:- (.@ proto proof-fabric-touch) :fixnum))
         (pending    (formal-proof-kernel-pending-mask obl-handle touch-mask))
         (safe?      (and (fx> new-tb5-max-uc-qps 0)
                          (fx<= new-tb5-max-uc-qps 10)
                          (fx>= new-outward-guard-ppm 100))))
    (if (not safe?)
      (values #f pending 0)
      (let* ((closed (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached (fx- 5 (fxbit-count pending))))
        (%rfs-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))
