;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/declarative-policy-pipeline/objects
;;; Composable Rank-Ordered Declarative Router Policy Pipeline with Post-Wave
;;; Residual-Error Monotone Feedback Calibration & Multi-Layer `1-CB` Superblock
;;; Command-Tape Stitching (`< 400 LOC`, strict downward `prefix-in`,
;;; canonical POO objects directly in `objects.ss`).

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
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/types stb-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/objects stb.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/types mls-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/objects mls.)
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types wfo-t.)
        (prefix-in :tao3k/kontinuum/router/spec-forest-risk-governor/types sfr-t.)
        (prefix-in :tao3k/kontinuum/router/compound-shannon-autotuner/types csa-t.)
        (prefix-in :tao3k/kontinuum/router/compound-shannon-autotuner/objects csa.)
        "./types.ss")

(export
  RouterDeclarativePolicyPipelineProto.
  default-router-declarative-policy-pipeline-telemetry-sink
  router-declarative-policy-pipeline-metrics
  reset-router-declarative-policy-pipeline-metrics!
  make-default-router-declarative-policy-stages
  router-execute-declarative-policy-pipeline!
  router-recertify-declarative-policy-pipeline!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterDeclarativePolicyPipelineProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:                'router-declarative-residual-feedback-policy-pipeline
  implementation-name:         'rank-ordered-residual-calibrated-multilayer-policy-pipeline
  zero-ulp-exact?:             #t
  min-stitched-layers:         2
  max-stitched-layers:         32
  min-residual-guard-ppm:      100
  tighten-16bit-entropy-mbits: 3400
  tighten-16bit-margin-ppm:    140000
  tighten-32bit-entropy-mbits: 6400
  tighten-32bit-margin-ppm:    20000
  max-tau-cert-mnats:          500
  max-tb5-uc-qps:              10
  proof-full-mask:             #b11111
  proof-dpp-touch:             #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterDeclarativePolicyPipelineProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m min-stitched-layers) :fixnum) 2)
           (fx<= (:- (.@ m max-tb5-uc-qps) :fixnum) 10)
           (fx> (:- (.@ m min-residual-guard-ppm) :fixnum) 0)))))

(force-object RouterDeclarativePolicyPipelineProto.)

(def +dpp-tel-slots+
  '((pipelines-admitted . 0) (pipelines-rejected . 1)
    (residual-tightenings . 2) (exact32-residual-escalations . 3)
    (stage-order-rejects . 4) (multilayer-stitch-rejects . 5)
    (layers-stitched-total . 6) (selective-policy-recerts . 7)))

(def default-router-declarative-policy-pipeline-telemetry-sink
  (make-still-telemetry-sink
    8 '(dpp-adm dpp-rej dpp-tight dpp-esc32
        dpp-ord-rej dpp-mls-rej dpp-layers dpp-recert)))

(def (%dpp-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-declarative-policy-pipeline-telemetry-sink slot delta))
  (void))

(def (%dpp-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-router-declarative-policy-pipeline-telemetry-sink slot))) s))

(def (reset-router-declarative-policy-pipeline-metrics!) => :void
  (telemetry-sink-reset! default-router-declarative-policy-pipeline-telemetry-sink) (void))

(def (router-declarative-policy-pipeline-metrics) => :list
  (map (lambda (p) (cons (car p) (%dpp-tel-ref (cdr p)))) +dpp-tel-slots+))

(def (make-default-router-declarative-policy-stages) => :list
  (list
    (make-policy-pipeline-stage-spec 'telemetry-integrity-gate       10 'shannon-entropy-floor      #t)
    (make-policy-pipeline-stage-spec 'residual-feedback-calibration  20 'monotone-residual-tighten  #t)
    (make-policy-pipeline-stage-spec 'compound-conformal-pareto      30 'conformal-risk-conservation #t)
    (make-policy-pipeline-stage-spec 'multilayer-superblock-stitch   40 'single-cb-zero-bounce-tape #t)))

(def +mandatory-stage-ids+
  '(telemetry-integrity-gate
    residual-feedback-calibration
    compound-conformal-pareto
    multilayer-superblock-stitch))

(def (%validate-stage-pipeline (stages : :list))
  (if (or (not (list? stages)) (null? stages))
    (values #f '())
    (let lp ((xs stages) (prev-rank -1) (acc '()))
      (if (null? xs)
        (let* ((ids (reverse acc))
               (all-present? (let mp ((req +mandatory-stage-ids+))
                               (if (null? req) #t
                                 (and (memq (car req) ids) (mp (cdr req)))))))
          (values (if all-present? #t #f) ids))
        (let ((st (car xs)))
          (if (not (and (policy-pipeline-stage-spec? st)
                        (policy-pipeline-stage-spec-enabled? st)
                        (fx> (policy-pipeline-stage-spec-stage-rank st) prev-rank)))
            (values #f (reverse acc))
            (lp (cdr xs)
                (policy-pipeline-stage-spec-stage-rank st)
                (cons (policy-pipeline-stage-spec-stage-id st) acc))))))))

;; Monotone Post-Wave Residual-Error Feedback Law:
;; High or near-guard post-wave residual drift monotonically tightens bitplane precision
;; (`msb-8bit-cegar -> msb-16bit-cegar -> exact-full-32bit`) and NEVER relaxes below certified bounds.
(def (%calibrate-telemetry-with-residual-feedback
       (base : csa-t.compound-telemetry-observation)
       (drift-ppm : :fixnum)
       (guard-ppm : :fixnum)
       proto)
  (let ((ent (csa-t.compound-telemetry-observation-observed-entropy-mbits base))
        (mrg (csa-t.compound-telemetry-observation-confidence-margin-ppm base))
        (cbu (csa-t.compound-telemetry-observation-per-op-cb-overhead-us base))
        (vsb (csa-t.compound-telemetry-observation-dense-vocab-scan-bytes base))
        (pok (csa-t.compound-telemetry-observation-zero-ulp-parity-ok? base))
        (spf (csa-t.compound-telemetry-observation-sub-shannon-spoof-claim? base))
        (e16 (:- (.@ proto tighten-16bit-entropy-mbits) :fixnum))
        (m16 (:- (.@ proto tighten-16bit-margin-ppm) :fixnum))
        (e32 (:- (.@ proto tighten-32bit-entropy-mbits) :fixnum))
        (m32 (:- (.@ proto tighten-32bit-margin-ppm) :fixnum)))
    (cond
      ;; Residual breached guard -> escalate monotonically to exact 32-bit lossless execution!
      ((fx>= drift-ppm guard-ppm)
       (%dpp-tel! 2 1)
       (%dpp-tel! 3 1)
       (values (csa-t.make-compound-telemetry-observation
                 (fxmax ent e32) (fxmin mrg m32) cbu vsb pok spf)
               #t))
      ;; Residual entered upper half of guard -> tighten at least to 16-bit CEGAR (forbid 8-bit)!
      ((fx>= (fx* drift-ppm 2) guard-ppm)
       (%dpp-tel! 2 1)
       (values (csa-t.make-compound-telemetry-observation
                 (fxmax ent e16) (fxmin mrg m16) cbu vsb pok spf)
               #t))
      ;; Clean low-residual regime -> preserve certified telemetry without relaxation!
      (else
       (values base #f)))))

(def (%rejected-dpp (verdict : :symbol) (backend : :symbol) (tenant : :string)
                    (wdom : :fixnum) (dep : :fixnum) (tau : :fixnum)
                    (stage-ids : :list) (monotone? : :boolean)
                    (mls-plan #f) (csa-rc #f))
  (%dpp-tel! 1 1)
  (make-declarative-policy-pipeline-receipt
    #f verdict backend tenant wdom dep
    stage-ids monotone? #f 'rejected-regime 32 #t 0
    tau 0 tau #t 0 0 #f #t 0 0 0 0 1.0 1.0 mls-plan csa-rc))

(def (router-execute-declarative-policy-pipeline!
       (ring : command-ring)
       (backend : :symbol)
       (target-tenant : :string)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       (tau-cert-mnats : :fixnum)
       (rf-obs : residual-feedback-observation)
       (tenant-requests : :list)
       (thermal-tel : wfo-t.thermal-pressure-telemetry)
       (sg-pages : :list)
       (fabric-peers : :list)
       vq-idx (w-flat : :f32vector) (h-query : :f32vector)
       stages: (stages #f)
       allow-risk-overdraft?: (allow-overdraft? : :boolean := #f)
       requested-command-buffers: (req-cbs : :fixnum := 1)
       requested-interlayer-bounces: (req-bounces : :fixnum := 0)
       emit-slice-exit-flush?: (slice-flush? : :boolean := #t)
       proto: (proto RouterDeclarativePolicyPipelineProto.))
  => declarative-policy-pipeline-receipt
  (let ((st-list (if stages stages (make-default-router-declarative-policy-stages))))
    (let-values (((stages-ok? stage-ids) (%validate-stage-pipeline st-list)))
      (if (not stages-ok?)
        (begin
          (%dpp-tel! 4 1)
          (%rejected-dpp 'rejected-nonmonotone-or-incomplete-stage-pipeline
                         backend target-tenant wave-domain min-dred-epoch
                         (fxmax 0 tau-cert-mnats) stage-ids #f))
        (let* ((ok-obs? (and (residual-feedback-observation? rf-obs)
                             (csa-t.compound-telemetry-observation?
                               (residual-feedback-observation-base-telemetry rf-obs))))
               (drift   (if ok-obs? (residual-feedback-observation-post-wave-residual-drift-ppm rf-obs) -1))
               (guard   (if ok-obs? (residual-feedback-observation-residual-guard-ppm rf-obs) 0))
               (nl      (if ok-obs? (residual-feedback-observation-layer-count rf-obs) 0))
               (min-g   (:- (.@ proto min-residual-guard-ppm) :fixnum))
               (min-l   (:- (.@ proto min-stitched-layers) :fixnum))
               (max-l   (:- (.@ proto max-stitched-layers) :fixnum)))
          (cond
            ((or (not ok-obs?) (fx< drift 0) (fx< guard min-g))
             (%rejected-dpp 'rejected-invalid-residual-feedback-telemetry
                            backend target-tenant wave-domain min-dred-epoch
                            (fxmax 0 tau-cert-mnats) stage-ids #t))
            ((or (fx< nl min-l) (fx> nl max-l))
             (%rejected-dpp 'rejected-invalid-layer-count
                            backend target-tenant wave-domain min-dred-epoch
                            (fxmax 0 tau-cert-mnats) stage-ids #t))
            (else
             (let-values (((cal-obs tightened?)
                           (%calibrate-telemetry-with-residual-feedback
                             (residual-feedback-observation-base-telemetry rf-obs)
                             drift guard proto)))
               (let ((csa-rc (csa.router-autotune-compound-shannon-operating-point!
                               ring backend target-tenant wave-domain min-dred-epoch tau-cert-mnats
                               cal-obs tenant-requests thermal-tel sg-pages fabric-peers
                               vq-idx w-flat h-query
                               allow-risk-overdraft?: allow-overdraft?
                               requested-command-buffers: req-cbs)))
                 (if (not (csa-t.compound-shannon-autotune-receipt-admitted? csa-rc))
                   (%rejected-dpp (csa-t.compound-shannon-autotune-receipt-verdict-tag csa-rc)
                                  backend target-tenant wave-domain min-dred-epoch
                                  tau-cert-mnats stage-ids #t #f csa-rc)
                   (let* ((sfr-rc   (csa-t.compound-shannon-autotune-receipt-forest-risk-receipt csa-rc))
                          (wfo-rc   (sfr-t.spec-forest-risk-receipt-orchestrator-receipt sfr-rc))
                          (wf-fr    (wfo-t.wavefront-fabric-orchestration-receipt-wavefront-frame wfo-rc))
                          (stw-fr   (sfr-t.spec-forest-risk-receipt-spec-tree-frame sfr-rc))
                          (p0       (csa-t.compound-shannon-autotune-receipt-superblock-tape-plan csa-rc))
                          (l-plans  (let lp ((k 1) (acc (list p0)))
                                      (if (fx>= k nl)
                                        (reverse acc)
                                        (lp (fx+ k 1)
                                            (cons (stb.compile-superblock-command-tape!
                                                    ring backend wave-domain min-dred-epoch wf-fr stw-fr)
                                                  acc)))))
                          (mls-pl   (mls.stitch-multilayer-superblock-tape!
                                      ring backend wave-domain min-dred-epoch l-plans
                                      requested-command-buffers: req-cbs
                                      requested-interlayer-bounces: req-bounces
                                      emit-slice-exit-flush?: slice-flush?)))
                     (if (not (and (mls-t.multilayer-superblock-tape-plan-admitted? mls-pl)
                                   (mls.verify-multilayer-superblock-tape
                                     mls-pl ring wave-domain min-dred-epoch)))
                       (begin
                         (%dpp-tel! 5 1)
                         (%rejected-dpp (mls-t.multilayer-superblock-tape-plan-verdict-tag mls-pl)
                                        backend target-tenant wave-domain min-dred-epoch
                                        tau-cert-mnats stage-ids #t mls-pl csa-rc))
                       (let* ((l1-eff    (csa-t.compound-shannon-autotune-receipt-compound-effective-bytes csa-rc))
                              (l1-mcb    (csa-t.compound-shannon-autotune-receipt-unoptimized-multi-cb-bytes csa-rc))
                              ;; Resident multi-layer slice shares single slice-exit LM-Head flush across L layers!
                              (trunk-eff (fxmax 256 (fxquotient (fx* l1-eff (fx+ nl 1)) 2)))
                              (unopt-ml  (fx* nl l1-mcb))
                              (ml-t-gain (mls-t.multilayer-superblock-tape-plan-shannon-multilayer-tape-gain mls-pl))
                              (pipe-gain (fl/ (exact->inexact unopt-ml)
                                              (exact->inexact trunk-eff))))
                         (%dpp-tel! 0 1)
                         (%dpp-tel! 6 nl)
                         (make-declarative-policy-pipeline-receipt
                           #t 'admitted-declarative-multilayer-policy-pipeline
                           backend target-tenant wave-domain min-dred-epoch
                           stage-ids #t tightened?
                           (csa-t.compound-shannon-autotune-receipt-cegar-bitplane-regime csa-rc)
                           (csa-t.compound-shannon-autotune-receipt-bitplane-active-planes csa-rc)
                           (csa-t.compound-shannon-autotune-receipt-exact-lossless-fallback? csa-rc)
                           nl tau-cert-mnats
                           (csa-t.compound-shannon-autotune-receipt-admitted-risk-mnats csa-rc)
                           (csa-t.compound-shannon-autotune-receipt-remaining-risk-mnats csa-rc)
                           (csa-t.compound-shannon-autotune-receipt-risk-ledger-conserved? csa-rc)
                           1 0 #t
                           (csa-t.compound-shannon-autotune-receipt-zone0-local-pin-preserved? csa-rc)
                           (csa-t.compound-shannon-autotune-receipt-tb5-active-uc-qps csa-rc)
                           (csa-t.compound-shannon-autotune-receipt-tb5-deflected-qps csa-rc)
                           trunk-eff unopt-ml ml-t-gain pipe-gain
                           mls-pl csa-rc))))))))))))))

(def (router-recertify-declarative-policy-pipeline!
       obl-handle (new-tau-cert-mnats : :fixnum) (new-min-guard-ppm : :fixnum)
       (new-max-bounces : :fixnum)
       proto: (proto RouterDeclarativePolicyPipelineProto.))
  (let* ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
         (touch     (:- (.@ proto proof-dpp-touch) :fixnum))
         (safe?     (and (fx> new-tau-cert-mnats 0)
                         (fx<= new-tau-cert-mnats (:- (.@ proto max-tau-cert-mnats) :fixnum))
                         (fx>= new-min-guard-ppm (:- (.@ proto min-residual-guard-ppm) :fixnum))
                         (fx= new-max-bounces 0))))
    (if (not safe?)
      (begin (%dpp-tel! 1 1) (values #f 0 0))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending)))))
        (%dpp-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))
