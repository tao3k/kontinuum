;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/wavefront-fabric-orchestrator/objects
;;; Multi-Host Quiescent Wavefront Champion Swap, Thermal/Pressure `Zone-0`-Preserving
;;; Tier Downgrade (`S2 -> S1 -> S0`), and Tri-Fabric (`TB5/RoCEv2/HIXL`) Coupled
;;; Persistent Wavefront Orchestrator (`< 400 LOC`, strict downward `prefix-in`).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/types efs-t.)
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects efs.)
        "./types.ss")

(export
  RouterWavefrontFabricOrchestratorProto.
  default-router-wavefront-fabric-orchestrator-telemetry-sink
  router-wavefront-fabric-orchestrator-metrics
  reset-router-wavefront-fabric-orchestrator-metrics!
  router-orchestrate-wavefront-fabric!
  router-recertify-wavefront-orchestrator-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterWavefrontFabricOrchestratorProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:             'router-quiescent-wavefront-thermal-tri-fabric-orchestrator
  implementation-name:      'quiescent-wavefront-swap-thermal-zone0-tri-fabric
  zero-ulp-exact?:          #t
  default-thermal-throttle-c: 82
  default-thermal-s0-delta-c: 8
  default-pressure-s1-pct:  80
  default-pressure-s0-pct:  92
  max-inflight-for-swap:    0
  max-tb5-uc-qps:           10
  proof-full-mask:          #b11111
  proof-wfo-touch:          #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterWavefrontFabricOrchestratorProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m max-inflight-for-swap) :fixnum) 0)
           (fx<= (:- (.@ m max-tb5-uc-qps) :fixnum) 10)
           (fx< (:- (.@ m default-pressure-s1-pct) :fixnum)
                (:- (.@ m default-pressure-s0-pct) :fixnum))))))

(force-object RouterWavefrontFabricOrchestratorProto.)

(def +wfo-tel-slots+
  '((orchestrations-admitted . 0) (orchestrations-rejected . 1)
    (quiescent-swaps-executed . 2) (swaps-deferred-inflight . 3)
    (tier-downgrades-s1 . 4) (tier-downgrades-s0 . 5)
    (zone0-evict-rejects . 6) (selective-policy-recerts . 7)))

(def default-router-wavefront-fabric-orchestrator-telemetry-sink
  (make-still-telemetry-sink
    8 '(wfo-adm wfo-rej wfo-swap wfo-defer
        wfo-s1 wfo-s0 wfo-z0-rej wfo-recert)))

(def (%wfo-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-wavefront-fabric-orchestrator-telemetry-sink slot delta))
  (void))

(def (%wfo-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-router-wavefront-fabric-orchestrator-telemetry-sink slot))) s))

(def (reset-router-wavefront-fabric-orchestrator-metrics!) => :void
  (telemetry-sink-reset! default-router-wavefront-fabric-orchestrator-telemetry-sink) (void))

(def (router-wavefront-fabric-orchestrator-metrics) => :list
  (map (lambda (p) (cons (car p) (%wfo-tel-ref (cdr p)))) +wfo-tel-slots+))

(def (%rejected-orch (verdict : :symbol) (backend : :symbol) (tenant : :string)
                     (wdom : :fixnum) (min-dep : :fixnum) (tier : :symbol) (champ : :symbol)
                     (wf-frame #f) (fab-rcpt #f))
  (%wfo-tel! 1 1)
  (make-wavefront-fabric-orchestration-receipt
    #f verdict backend tenant wdom min-dep tier (not (eq? tier 'S2))
    #t #f 0 champ #f 0 0 0 #t 0 0 0 1.0 wf-frame fab-rcpt))

(def (%resolve-thermal-pressure-tier (tp : thermal-pressure-telemetry)
                                     (proto RouterWavefrontFabricOrchestratorProto.)) => :symbol
  (let* ((temp   (thermal-pressure-telemetry-node-temp-c tp))
         (tcap   (thermal-pressure-telemetry-thermal-throttle-c tp))
         (s0-del (:- (.@ proto default-thermal-s0-delta-c) :fixnum))
         (hbm    (thermal-pressure-telemetry-hbm-used-pct tp))
         (s1-p   (thermal-pressure-telemetry-pressure-s1-pct tp))
         (s0-p   (thermal-pressure-telemetry-pressure-s0-pct tp)))
    (cond
      ((or (fx>= hbm s0-p) (fx>= temp (fx+ tcap s0-del))) 'S0)
      ((or (fx>= hbm s1-p) (fx>= temp tcap)) 'S1)
      (else 'S2))))

(def (router-orchestrate-wavefront-fabric!
       (ring : command-ring)
       (backend : :symbol)
       (tenant-id : :string)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       (active-m-rows : :fixnum)
       (tp : thermal-pressure-telemetry)
       (sg-pages : :list)
       (peers : :list)
       vq-idx
       (w-flat : :f32vector)
       (h-vec : :f32vector)
       cxl-pack: (cxl-pack #f)
       cxl-pool-epoch-alist: (cxl-pool-epoch-alist '())
       hardware-sram-cap-bytes: (sram-cap #f)
       outward-rounding-certified?: (outward-cert? #t)
       allow-zone0-evict?: (allow-z0-evict? #f)
       force-midwave-swap?: (force-midwave-swap? #f)
       requested-interstage-spill-bytes: (req-spill 0)
       proto: (proto RouterWavefrontFabricOrchestratorProto.))
  (let* ((tier    (%resolve-thermal-pressure-tier tp proto))
         (down?   (not (eq? tier 'S2)))
         (cur-ch  (thermal-pressure-telemetry-current-champion-id tp))
         (cand-ch (thermal-pressure-telemetry-candidate-champion-id tp))
         (want-sw (not (eq? cur-ch cand-ch)))
         (infl    (thermal-pressure-telemetry-inflight-waves tp))
         (c-quar? (thermal-pressure-telemetry-candidate-quarantined? tp))
         (c-en    (thermal-pressure-telemetry-candidate-energy-uj tp))
         (cur-en  (thermal-pressure-telemetry-current-energy-uj tp))
         ;; Under thermal/pressure downgrade, cap effective active-m-rows without losing 0-ULP or Zone-0
         (eff-m   (case tier
                    ((S0) (fxmin (fxmax 1 active-m-rows) 4))
                    ((S1) (fxmin (fxmax 1 active-m-rows) 16))
                    (else (fxmax 1 active-m-rows)))))
    (cond
      ((not (engine-contract-admissible? proto 'wavefront-fabric-orchestrator))
       (%rejected-orch 'rejected-contract-inadmissible backend tenant-id wave-domain min-dred-epoch tier cur-ch))
      (allow-z0-evict?
       (%wfo-tel! 6 1)
       (%rejected-orch 'rejected-zone0-eviction-forbidden backend tenant-id wave-domain min-dred-epoch tier cur-ch))
      ((and want-sw c-quar?)
       (%rejected-orch 'rejected-quarantined-wavefront-champion backend tenant-id wave-domain min-dred-epoch tier cur-ch))
      ((and want-sw force-midwave-swap? (fx> infl 0))
       (%rejected-orch 'rejected-midwave-torn-swap backend tenant-id wave-domain min-dred-epoch tier cur-ch))
      (else
       (let* ((do-swap?  (and want-sw (fx= infl 0) (not c-quar?) (fx< c-en cur-en)))
              (act-ch    (if do-swap? cand-ch cur-ch))
              ;; Step 1: Schedule Tri-Fabric (`TB5<=10`, `RoCEv2`, `HIXL`) + Outward Vocab Epilogue
              (fab-rcpt  (efs.router-schedule-tri-fabric-with-vocab-epilogue!
                           ring tenant-id wave-domain min-dred-epoch peers vq-idx w-flat h-vec
                           epilogue-backend: backend
                           active-m-rows: eff-m
                           outward-rounding-certified?: outward-cert?))
              (fab-ok?   (efs-t.router-tri-fabric-schedule-receipt-admitted? fab-rcpt)))
         (if (not fab-ok?)
           (%rejected-orch 'rejected-tri-fabric-schedule backend tenant-id wave-domain min-dred-epoch tier act-ch #f fab-rcpt)
           (let* ((vce-pk  (efs-t.router-tri-fabric-schedule-receipt-vocab-epilogue-pack fab-rcpt))
                  ;; Step 2: Pack local Super32 scatter-gather (Zone-0 pinned locally) and lower unified 256B wavefront frame
                  (sg-pk   (sg.pack-scatter-gather-descriptor!
                             ring backend wave-domain min-dred-epoch 1 eff-m sg-pages))
                  (wf-fr   (wfl.lower-persistent-wavefront-epilogue-frame!
                             ring backend wave-domain min-dred-epoch eff-m sg-pk vce-pk
                             cxl-pack: cxl-pack
                             cxl-pool-epoch-alist: cxl-pool-epoch-alist
                             hardware-sram-cap-bytes: sram-cap
                             requested-interstage-spill-bytes: req-spill))
                  (wf-ok?  (and (wfl.wavefront-epilogue-frame-admitted? wf-fr)
                                (wfl.verify-wavefront-epilogue-frame wf-fr ring wave-domain min-dred-epoch))))
             (if (not wf-ok?)
               (%rejected-orch (wfl.wavefront-epilogue-frame-verdict-tag wf-fr)
                               backend tenant-id wave-domain min-dred-epoch tier act-ch wf-fr fab-rcpt)
               (let* ((wf-wire  (wfl.wavefront-epilogue-frame-wavefront-dram-bytes wf-fr))
                      (wf-dns   (wfl.wavefront-epilogue-frame-unfused-host-loop-bytes wf-fr))
                      (fb-wire  (efs-t.router-tri-fabric-schedule-receipt-total-fabric-wire-bytes fab-rcpt))
                      (fb-dns   (efs-t.router-tri-fabric-schedule-receipt-total-dense-baseline-bytes fab-rcpt))
                      (tot-w    (fx+ wf-wire fb-wire))
                      (tot-d    (fx+ wf-dns fb-dns))
                      (gain     (if (fx> tot-w 0)
                                  (fl/ (exact->inexact tot-d) (exact->inexact tot-w))
                                  1.0))
                      (tb5-act  (efs-t.router-tri-fabric-schedule-receipt-tb5-active-uc-qps fab-rcpt))
                      (tb5-def  (efs-t.router-tri-fabric-schedule-receipt-tb5-deflected-qps fab-rcpt))
                      (tb5-ok?  (efs-t.router-tri-fabric-schedule-receipt-tb5-qp-cap-respected? fab-rcpt))
                      (fslash   (efs-t.router-tri-fabric-schedule-receipt-honest-false-slashes fab-rcpt)))
                 (%wfo-tel! 0 1)
                 (cond
                   (do-swap? (%wfo-tel! 2 1))
                   ((and want-sw (fx> infl 0)) (%wfo-tel! 3 1)))
                 (case tier
                   ((S1) (%wfo-tel! 4 1))
                   ((S0) (%wfo-tel! 5 1)))
                 (make-wavefront-fabric-orchestration-receipt
                   #t
                   (cond
                     (do-swap? 'admitted-quiescent-wavefront-champion-promoted)
                     (down?    'admitted-thermal-pressure-graceful-downgrade)
                     (else     'admitted-persistent-wavefront-tri-fabric))
                   backend tenant-id wave-domain min-dred-epoch tier down?
                   (sg.super32-sealed-dma-pack-zone0-pinned-preserved? sg-pk)
                   do-swap? 0 act-ch #t
                   (wfl.wavefront-epilogue-frame-interstage-hbm-spill-bytes wf-fr)
                   tb5-act tb5-def tb5-ok? fslash tot-w tot-d gain wf-fr fab-rcpt))))))))))

(def (router-recertify-wavefront-orchestrator-policy! obl-handle
                                                      (new-thermal-throttle-c : :fixnum)
                                                      (new-pressure-s1-pct : :fixnum)
                                                      (new-pressure-s0-pct : :fixnum)
                                                      (new-max-inflight-swap : :fixnum)
                                                      proto: (proto RouterWavefrontFabricOrchestratorProto.))
  (let* ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
         (touch     (:- (.@ proto proof-wfo-touch) :fixnum))
         (safe?     (and (fx>= new-thermal-throttle-c 60)
                         (fx<= new-thermal-throttle-c 95)
                         (fx>= new-pressure-s1-pct 50)
                         (fx< new-pressure-s1-pct new-pressure-s0-pct)
                         (fx<= new-pressure-s0-pct 98)
                         (fx= new-max-inflight-swap 0))))
    (if (not safe?)
      (begin (%wfo-tel! 1 1) (values #f 0 0))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending)))))
        (%wfo-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))
