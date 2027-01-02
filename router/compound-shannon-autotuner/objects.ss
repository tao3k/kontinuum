;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/compound-shannon-autotuner/objects
;;; Data-Driven Closed-Loop 4D-Pareto Compound Shannon-Pareto Operating-Point
;;; Autotuner coupling `Router.spec-forest-risk-governor` and
;;; `Kernel.bitplane-dma` (`+superblock-tape-binding`) (`< 400 LOC`,
;;; strict downward `prefix-in`, canonical POO objects directly in `objects.ss`).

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
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/types sg-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/types stb-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/objects stb.)
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types wfo-t.)
        (prefix-in :tao3k/kontinuum/router/spec-forest-risk-governor/types sfr-t.)
        (prefix-in :tao3k/kontinuum/router/spec-forest-risk-governor/objects sfr.)
        "./types.ss")

(export
  RouterCompoundShannonAutotunerProto.
  default-router-compound-shannon-autotuner-telemetry-sink
  router-compound-shannon-autotuner-metrics
  reset-router-compound-shannon-autotuner-metrics!
  router-autotune-compound-shannon-operating-point!
  router-recertify-compound-autotuner-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterCompoundShannonAutotunerProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:             'router-data-driven-compound-shannon-autotuner
  implementation-name:      'closed-loop-4d-pareto-compound-shannon-autotuner
  zero-ulp-exact?:          #t
  low-entropy-mbits-cap:    2400
  high-entropy-mbits-floor: 5600
  high-margin-ppm-floor:    220000
  medium-margin-ppm-floor:  90000
  msb8-risk-cost-mnats:     8
  msb16-risk-cost-mnats:    3
  min-entropy-floor-mbits:  64
  max-tau-cert-mnats:       500
  max-tb5-uc-qps:           10
  proof-full-mask:          #b11111
  proof-csa-touch:          #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterCompoundShannonAutotunerProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m low-entropy-mbits-cap) :fixnum) 0)
           (fx< (:- (.@ m low-entropy-mbits-cap) :fixnum)
                (:- (.@ m high-entropy-mbits-floor) :fixnum))
           (fx<= (:- (.@ m max-tb5-uc-qps) :fixnum) 10)))))

(force-object RouterCompoundShannonAutotunerProto.)

(def +csa-tel-slots+
  '((autotunes-admitted . 0) (autotunes-rejected . 1)
    (msb8-aggressive-selected . 2) (msb16-balanced-selected . 3)
    (exact32-lossless-fallbacks . 4) (sub-shannon-spoof-rejects . 5)
    (tape-bridge-rejects . 6) (selective-policy-recerts . 7)))

(def default-router-compound-shannon-autotuner-telemetry-sink
  (make-still-telemetry-sink
    8 '(csa-adm csa-rej csa-msb8 csa-msb16
        csa-exact32 csa-spoof-rej csa-tape-rej csa-recert)))

(def (%csa-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-compound-shannon-autotuner-telemetry-sink slot delta))
  (void))

(def (%csa-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-router-compound-shannon-autotuner-telemetry-sink slot))) s))

(def (reset-router-compound-shannon-autotuner-metrics!) => :void
  (telemetry-sink-reset! default-router-compound-shannon-autotuner-telemetry-sink) (void))

(def (router-compound-shannon-autotuner-metrics) => :list
  (map (lambda (p) (cons (car p) (%csa-tel-ref (cdr p)))) +csa-tel-slots+))

(def (%rejected-csa (verdict : :symbol) (backend : :symbol) (tenant : :string)
                    (wdom : :fixnum) (min-dep : :fixnum) (tau : :fixnum)
                    (tape-plan #f) (sfr-rc #f))
  (%csa-tel! 1 1)
  (make-compound-shannon-autotune-receipt
    #f verdict backend tenant wdom min-dep
    'rejected-regime 32 #t tau 0 tau #t
    0 0 0 0 0 #t 0 0 0 0 1.0 1.0 1.0 1.0 tape-plan sfr-rc))

;; Selects data-driven CEGAR bitplane operating point strictly within remaining risk budget:
;; returns `(values regime active-planes bitplane-risk-mnats exact-fallback?)`.
(def (%solve-cegar-bitplane-regime (obs : compound-telemetry-observation)
                                   (rem-risk : :fixnum)
                                   proto)
  (let ((ent    (compound-telemetry-observation-observed-entropy-mbits obs))
        (margin (compound-telemetry-observation-confidence-margin-ppm obs))
        (lo-ent (:- (.@ proto low-entropy-mbits-cap) :fixnum))
        (hi-ent (:- (.@ proto high-entropy-mbits-floor) :fixnum))
        (hi-mrg (:- (.@ proto high-margin-ppm-floor) :fixnum))
        (md-mrg (:- (.@ proto medium-margin-ppm-floor) :fixnum))
        (r8     (:- (.@ proto msb8-risk-cost-mnats) :fixnum))
        (r16    (:- (.@ proto msb16-risk-cost-mnats) :fixnum)))
    (cond
      ((and (fx<= ent lo-ent) (fx>= margin hi-mrg) (fx<= r8 rem-risk))
       (%csa-tel! 2 1)
       (values 'msb-8bit-cegar 8 r8 #f))
      ((and (fx< ent hi-ent) (fx>= margin md-mrg) (fx<= r16 rem-risk))
       (%csa-tel! 3 1)
       (values 'msb-16bit-cegar 16 r16 #f))
      (else
       (%csa-tel! 4 1)
       (values 'exact-full-32bit 32 0 #t)))))

;; Rewrites non-pinned Super32 pages according to data-driven CEGAR bitplane width
;; while unconditionally preserving Zone-0 pinned full-32-bit pages!
(def (%tune-super32-pages (pages : :list) (active-planes : :fixnum))
  (map (lambda (pg)
         (if (or (not (sg-t.super32-page-dma-request? pg))
                 (sg-t.super32-page-dma-request-zone0-anchor? pg)
                 (fx>= active-planes 32))
           pg
           (let* ((msb-b (sg-t.super32-page-dma-request-msb-bytes pg))
                  (lsb-b (sg-t.super32-page-dma-request-lsb-bytes pg))
                  (tot   (fx+ msb-b lsb-b))
                  (act-b (fxmax 256 (fxquotient (fx* tot active-planes) 32))))
             (sg.make-super32-page-dma-request
               (sg-t.super32-page-dma-request-page-id pg)
               #f
               (sg-t.super32-page-dma-request-dred-retracted? pg)
               act-b
               (fxmax 0 (fx- tot act-b))
               #t
               (sg-t.super32-page-dma-request-slab-offset pg)))))
       pages))

(def (router-autotune-compound-shannon-operating-point!
       (ring : command-ring)
       (backend : :symbol)
       (target-tenant : :string)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       (tau-cert-mnats : :fixnum)
       (obs : compound-telemetry-observation)
       (tenant-requests : :list)
       (thermal-tel : wfo-t.thermal-pressure-telemetry)
       (sg-pages : :list)
       (fabric-peers : :list)
       vq-idx (w-flat : :f32vector) (h-query : :f32vector)
       allow-risk-overdraft?: (allow-overdraft? : :boolean := #f)
       allow-cross-tenant-merge?: (allow-xtenant? : :boolean := #f)
       requested-command-buffers: (req-cbs : :fixnum := 1)
       requested-sync-barriers: (req-bars : :fixnum := 0)
       proto: (proto RouterCompoundShannonAutotunerProto.))
  => compound-shannon-autotune-receipt
  (cond
    ((or (not (compound-telemetry-observation? obs))
         (compound-telemetry-observation-sub-shannon-spoof-claim? obs)
         (fx< (compound-telemetry-observation-observed-entropy-mbits obs)
              (:- (.@ proto min-entropy-floor-mbits) :fixnum)))
     (%csa-tel! 5 1)
     (%rejected-csa 'rejected-sub-shannon-telemetry-spoof backend target-tenant
                    wave-domain min-dred-epoch (fxmax 0 tau-cert-mnats)))
    ((not (compound-telemetry-observation-zero-ulp-parity-ok? obs))
     (%rejected-csa 'rejected-zero-ulp-parity-drift backend target-tenant
                    wave-domain min-dred-epoch (fxmax 0 tau-cert-mnats)))
    ((or (fx<= tau-cert-mnats 0)
         (fx> tau-cert-mnats (:- (.@ proto max-tau-cert-mnats) :fixnum)))
     (%rejected-csa 'rejected-invalid-tau-cert-budget backend target-tenant
                    wave-domain min-dred-epoch (fxmax 0 tau-cert-mnats)))
    (else
     ;; Step 1: Reserve up to msb8-risk-cost-mnats headroom or solve forest risk first,
     ;; then spend only from remaining conformal risk budget so total risk is strictly conserved!
     (let* ((reserve (fxmin (:- (.@ proto msb8-risk-cost-mnats) :fixnum)
                            (fxquotient tau-cert-mnats 5)))
            (forest-tau (fx- tau-cert-mnats reserve))
            (prelim-sfr (sfr.router-govern-spec-forest-risk!
                          ring backend target-tenant wave-domain min-dred-epoch forest-tau
                          tenant-requests thermal-tel sg-pages fabric-peers vq-idx w-flat h-query
                          allow-risk-overdraft?: allow-overdraft?
                          allow-cross-tenant-merge?: allow-xtenant?)))
       (if (not (sfr-t.spec-forest-risk-receipt-admitted? prelim-sfr))
         (%rejected-csa (sfr-t.spec-forest-risk-receipt-verdict-tag prelim-sfr)
                        backend target-tenant wave-domain min-dred-epoch tau-cert-mnats
                        #f prelim-sfr)
         (let* ((f-spent (sfr-t.spec-forest-risk-receipt-admitted-risk-mnats prelim-sfr))
                (avail   (fx- tau-cert-mnats f-spent)))
           (let-values (((regime planes bp-risk exact-fb?)
                         (%solve-cegar-bitplane-regime obs avail proto)))
             (let* ((tuned-pgs (%tune-super32-pages sg-pages planes))
                    (sfr-rc    (if (fx= planes 32)
                                 prelim-sfr
                                 (sfr.router-govern-spec-forest-risk!
                                   ring backend target-tenant wave-domain min-dred-epoch forest-tau
                                   tenant-requests thermal-tel tuned-pgs fabric-peers vq-idx w-flat h-query
                                   allow-risk-overdraft?: allow-overdraft?
                                   allow-cross-tenant-merge?: allow-xtenant?))))
               (if (not (sfr-t.spec-forest-risk-receipt-admitted? sfr-rc))
                 (%rejected-csa (sfr-t.spec-forest-risk-receipt-verdict-tag sfr-rc)
                                backend target-tenant wave-domain min-dred-epoch tau-cert-mnats
                                #f sfr-rc)
                 (let* ((wfo-rc  (sfr-t.spec-forest-risk-receipt-orchestrator-receipt sfr-rc))
                        (wf-fr   (wfo-t.wavefront-fabric-orchestration-receipt-wavefront-frame wfo-rc))
                        (stw-fr  (sfr-t.spec-forest-risk-receipt-spec-tree-frame sfr-rc))
                        (tape-pl (stb.compile-superblock-command-tape!
                                   ring backend wave-domain min-dred-epoch wf-fr stw-fr
                                   requested-command-buffers: req-cbs
                                   requested-sync-barriers: req-bars)))
                   (if (not (and (stb-t.superblock-command-tape-plan-admitted? tape-pl)
                                 (stb.verify-superblock-command-tape
                                   tape-pl ring wave-domain min-dred-epoch)))
                     (begin
                       (%csa-tel! 6 1)
                       (%rejected-csa (stb-t.superblock-command-tape-plan-verdict-tag tape-pl)
                                      backend target-tenant wave-domain min-dred-epoch tau-cert-mnats
                                      tape-pl sfr-rc))
                     (let* ((tot-spent (fx+ (sfr-t.spec-forest-risk-receipt-admitted-risk-mnats sfr-rc)
                                            bp-risk))
                            (tot-rem   (fx- tau-cert-mnats tot-spent))
                            (bp-gain   (fl/ 32.0 (exact->inexact planes)))
                            (st-gain   (sfr-t.spec-forest-risk-receipt-shannon-forest-gain sfr-rc))
                            (tp-gain   (stb-t.superblock-command-tape-plan-shannon-tape-gain tape-pl))
                            (gov-wb    (fxmax 256 (sfr-t.spec-forest-risk-receipt-governed-wire-bytes sfr-rc)))
                            (eff-bytes (fxmax 256 (inexact->exact
                                                    (flround (fl/ (exact->inexact gov-wb) bp-gain)))))
                            (vscan-b   (fxmax 65536 (compound-telemetry-observation-dense-vocab-scan-bytes obs)))
                            (unsh-b    (sfr-t.spec-forest-risk-receipt-unshared-dense-bytes sfr-rc))
                            (mcb-bytes (fx+ (fx* unsh-b 2)
                                            (fx* (fxmax 1 (sfr-t.spec-forest-risk-receipt-emitted-branches sfr-rc))
                                                 vscan-b)))
                            (cmp-gain  (fl/ (exact->inexact mcb-bytes)
                                            (exact->inexact eff-bytes))))
                       (%csa-tel! 0 1)
                       (make-compound-shannon-autotune-receipt
                         #t 'admitted-compound-shannon-operating-point
                         backend target-tenant wave-domain min-dred-epoch
                         regime planes exact-fb?
                         tau-cert-mnats tot-spent tot-rem
                         (and (fx>= tot-rem 0) (fx= (fx+ tot-spent tot-rem) tau-cert-mnats))
                         1 0 0
                         (sfr-t.spec-forest-risk-receipt-emitted-branches sfr-rc)
                         (sfr-t.spec-forest-risk-receipt-cross-tenant-branch-leaks sfr-rc)
                         (sfr-t.spec-forest-risk-receipt-zone0-local-pin-preserved? sfr-rc)
                         (sfr-t.spec-forest-risk-receipt-tb5-active-uc-qps sfr-rc)
                         (sfr-t.spec-forest-risk-receipt-tb5-deflected-qps sfr-rc)
                         eff-bytes mcb-bytes
                         bp-gain st-gain tp-gain cmp-gain
                         tape-pl sfr-rc)))))))))))))

(def (router-recertify-compound-autotuner-policy!
       obl-handle (new-tau-cert-mnats : :fixnum) (new-max-tb5-qps : :fixnum)
       (new-max-cbs : :fixnum)
       proto: (proto RouterCompoundShannonAutotunerProto.))
  (let* ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
         (touch     (:- (.@ proto proof-csa-touch) :fixnum))
         (safe?     (and (fx> new-tau-cert-mnats 0)
                         (fx<= new-tau-cert-mnats (:- (.@ proto max-tau-cert-mnats) :fixnum))
                         (fx> new-max-tb5-qps 0)
                         (fx<= new-max-tb5-qps 10)
                         (fx= new-max-cbs 1))))
    (if (not safe?)
      (begin (%csa-tel! 1 1) (values #f 0 0))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending)))))
        (%csa-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))
