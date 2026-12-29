;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/spec-forest-risk-governor/objects
;;; Multi-Tenant Conformal Risk-Ledger Speculative Forest Governor coupling
;;; `Kernel.bitplane-dma` (`+spec-tree-wave-lowering`) and
;;; `Router.wavefront-fabric-orchestrator` (`< 400 LOC`, strict downward `prefix-in`,
;;; canonical POO prototype and core operations directly in `objects.ss`).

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
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/types stw-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/objects stw.)
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types wfo-t.)
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/objects wfo.)
        "./types.ss")

(export
  RouterSpecForestRiskGovernorProto.
  default-router-spec-forest-risk-governor-telemetry-sink
  router-spec-forest-risk-governor-metrics
  reset-router-spec-forest-risk-governor-metrics!
  router-govern-spec-forest-risk!
  router-recertify-spec-forest-risk-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterSpecForestRiskGovernorProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:           'router-conformal-risk-ledger-speculative-forest-governor
  implementation-name:    'multi-tenant-conformal-risk-spec-forest-governor
  zero-ulp-exact?:        #t
  default-tau-cert-mnats: 105
  max-tau-cert-mnats:     500
  max-tb5-uc-qps:         10
  proof-full-mask:        #b11111
  proof-sfr-touch:        #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterSpecForestRiskGovernorProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-tau-cert-mnats) :fixnum) 0)
           (fx<= (:- (.@ m default-tau-cert-mnats) :fixnum)
                 (:- (.@ m max-tau-cert-mnats) :fixnum))
           (fx<= (:- (.@ m max-tb5-uc-qps) :fixnum) 10)))))

(force-object RouterSpecForestRiskGovernorProto.)

(def +sfr-tel-slots+
  '((forests-admitted . 0) (forests-rejected . 1)
    (exact-fallbacks-triggered . 2) (cross-tenant-blocks . 3)
    (risk-overdraft-rejects . 4) (cross-tenant-leak-rejects . 5)
    (branches-governed . 6) (selective-policy-recerts . 7)))

(def default-router-spec-forest-risk-governor-telemetry-sink
  (make-still-telemetry-sink
    8 '(sfr-adm sfr-rej sfr-fallback sfr-xten-blk
        sfr-overdraft sfr-xten-rej sfr-br sfr-recert)))

(def (%sfr-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-spec-forest-risk-governor-telemetry-sink slot delta))
  (void))

(def (%sfr-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-router-spec-forest-risk-governor-telemetry-sink slot))) s))

(def (reset-router-spec-forest-risk-governor-metrics!) => :void
  (telemetry-sink-reset! default-router-spec-forest-risk-governor-telemetry-sink) (void))

(def (router-spec-forest-risk-governor-metrics) => :list
  (map (lambda (p) (cons (car p) (%sfr-tel-ref (cdr p)))) +sfr-tel-slots+))

(def (%rejected-sfr (verdict : :symbol) (backend : :symbol) (tenant : :string)
                    (wdom : :fixnum) (min-dep : :fixnum) (tau : :fixnum)
                    (xblk : :fixnum) (stw-fr #f) (wfo-rc #f))
  (%sfr-tel! 1 1)
  (make-spec-forest-risk-receipt
    #f verdict backend tenant wdom min-dep
    tau 0 tau #t 0 xblk 0 0 0 0 0 'S0 #t 0 0 0 0 0 1.0 stw-fr wfo-rc))

;; Applies sequential conformal risk-ledger conservation across candidate branches:
;; sum(admitted_risk_i) + remaining_risk == tau_cert. Any directly or transitively
;; DRed-refuted/stale branch spends 0 risk; any live branch exceeding remaining risk
;; budget is demoted to exact 0-risk deterministic fallback rather than overdrafting.
(def (%apply-conformal-risk-ledger (branches : :list) (tau-cert : :fixnum) (min-dep : :fixnum))
  (let ((refuted-ids (make-hash-table)))
    (let lp ((rest branches) (rem tau-cert) (spent 0) (fallbacks 0) (out '()) (neg-err? #f))
      (if (null? rest)
        (values (not neg-err?) spent rem fallbacks (reverse out))
        (let ((n (car rest)))
          (if (not (stw-t.spec-tree-branch-node? n))
            (lp (cdr rest) rem spent fallbacks (cons n out) neg-err?)
            (let* ((bid   (stw-t.spec-tree-branch-node-branch-id n))
                   (pid   (stw-t.spec-tree-branch-node-parent-id n))
                   (p-ref (and (fx>= pid 0) (hash-ref refuted-ids pid #f)))
                   (ref?  (or (stw-t.spec-tree-branch-node-dred-refuted? n)
                              (fx< (stw-t.spec-tree-branch-node-dred-epoch n) min-dep)
                              p-ref))
                   (r     (stw-t.spec-tree-branch-node-branch-risk-mnats n)))
              (when ref? (hash-put! refuted-ids bid #t))
              (cond
                ((fx< r 0)
                 (lp (cdr rest) rem spent fallbacks out #t))
                (ref?
                 ;; Directly or transitively refuted/stale branches spend 0 risk
                 (lp (cdr rest) rem spent fallbacks (cons n out) neg-err?))
                ((fx<= r rem)
                 (lp (cdr rest) (fx- rem r) (fx+ spent r) fallbacks (cons n out) neg-err?))
                (else
                 ;; Exact 0-risk deterministic fallback preserves strict risk ledger conservation
                 (let ((exact-node
                         (stw-t.make-spec-tree-branch-node
                           bid pid
                           (stw-t.spec-tree-branch-node-depth n)
                           #f
                           (stw-t.spec-tree-branch-node-dred-epoch n)
                           (stw-t.spec-tree-branch-node-cow-kv-block-id n)
                           (stw-t.spec-tree-branch-node-shared-weight-bytes n)
                           (stw-t.spec-tree-branch-node-branch-kv-bytes n)
                           0)))
                   (lp (cdr rest) rem spent (fx+ fallbacks 1) (cons exact-node out) neg-err?)))))))))))

(def (router-govern-spec-forest-risk!
       (ring : command-ring)
       (backend : :symbol)
       (tenant-id : :string)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       (tau-cert-mnats : :fixnum)
       (tenant-requests : :list)
       (tp : wfo-t.thermal-pressure-telemetry)
       (sg-pages : :list)
       (fabric-peers : :list)
       vq-index
       w-lmhead-flat
       h-query
       hardware-sram-cap-bytes: (sram-cap #f)
       outward-rounding-certified?: (outward-cert? #t)
       allow-risk-overdraft?: (allow-overdraft? #f)
       allow-cross-tenant-merge?: (allow-xten? #f)
       allow-refuted-branch-emit?: (allow-refuted? #f)
       allow-zone0-evict?: (allow-zone0-evict? #f)
       force-midwave-swap?: (force-midwave-swap? #f)
       requested-interstage-spill-bytes: (req-spill 0)
       proto: (proto RouterSpecForestRiskGovernorProto.))
  (let ((max-tau (:- (.@ proto max-tau-cert-mnats) :fixnum)))
    (cond
      ((not (engine-contract-admissible? proto 'spec-forest-risk-governor))
       (%rejected-sfr 'rejected-contract-inadmissible backend tenant-id wave-domain min-dred-epoch tau-cert-mnats 0))
      (allow-overdraft?
       (%sfr-tel! 4 1)
       (%rejected-sfr 'rejected-risk-budget-overdraft backend tenant-id wave-domain min-dred-epoch tau-cert-mnats 0))
      (allow-xten?
       (%sfr-tel! 5 1)
       (%rejected-sfr 'rejected-cross-tenant-branch-leak backend tenant-id wave-domain min-dred-epoch tau-cert-mnats 0))
      ((or (fx<= tau-cert-mnats 0) (fx> tau-cert-mnats max-tau))
       (%rejected-sfr 'rejected-invalid-tau-cert-budget backend tenant-id wave-domain min-dred-epoch tau-cert-mnats 0))
      ((or (not (list? tenant-requests)) (null? tenant-requests))
       (%rejected-sfr 'rejected-empty-forest-requests backend tenant-id wave-domain min-dred-epoch tau-cert-mnats 0))
      (else
       ;; Cryptographic multi-tenant & domain isolation: accept ONLY matching tenant+domain
       (let lp ((rs tenant-requests) (own-branches '()) (xblk 0))
         (if (pair? rs)
           (let ((r (car rs)))
             (if (and (spec-forest-tenant-request? r)
                      (string=? (spec-forest-tenant-request-tenant-id r) tenant-id)
                      (fx= (spec-forest-tenant-request-wave-domain r) wave-domain)
                      (fx>= (spec-forest-tenant-request-dred-epoch r) min-dred-epoch))
               (lp (cdr rs) (append own-branches (spec-forest-tenant-request-branches r)) xblk)
               (begin (%sfr-tel! 3 1) (lp (cdr rs) own-branches (fx+ xblk 1)))))
           (if (null? own-branches)
             (%rejected-sfr 'rejected-no-admissible-tenant-branches backend tenant-id wave-domain min-dred-epoch tau-cert-mnats xblk)
             (let-values (((risk-ok? spent rem fallbacks gov-branches)
                           (%apply-conformal-risk-ledger own-branches tau-cert-mnats min-dred-epoch)))
               (cond
                 ((not risk-ok?)
                  (%rejected-sfr 'rejected-negative-branch-risk backend tenant-id wave-domain min-dred-epoch tau-cert-mnats xblk))
                 ((not (and (fx= (fx+ spent rem) tau-cert-mnats) (fx<= spent tau-cert-mnats)))
                  (%rejected-sfr 'rejected-risk-conservation-violated backend tenant-id wave-domain min-dred-epoch tau-cert-mnats xblk))
                 (else
                  (let* ((m-rows (fxmax 1 (length gov-branches)))
                         (wfo-rc (wfo.router-orchestrate-wavefront-fabric!
                                   ring backend tenant-id wave-domain min-dred-epoch m-rows
                                   tp sg-pages fabric-peers vq-index w-lmhead-flat h-query
                                   hardware-sram-cap-bytes: sram-cap
                                   requested-interstage-spill-bytes: req-spill
                                   outward-rounding-certified?: outward-cert?
                                   allow-zone0-evict?: allow-zone0-evict?
                                   force-midwave-swap?: force-midwave-swap?)))
                    (if (not (wfo-t.wavefront-fabric-orchestration-receipt-admitted? wfo-rc))
                      (%rejected-sfr (wfo-t.wavefront-fabric-orchestration-receipt-verdict-tag wfo-rc)
                                     backend tenant-id wave-domain min-dred-epoch tau-cert-mnats xblk #f wfo-rc)
                      (let* ((wf-fr  (wfo-t.wavefront-fabric-orchestration-receipt-wavefront-frame wfo-rc))
                             (sg-pk  (sg.pack-scatter-gather-descriptor! ring backend wave-domain min-dred-epoch 1 m-rows sg-pages))
                             (stw-fr (stw.lower-spec-tree-wave-frame!
                                       ring backend wave-domain min-dred-epoch sg-pk wf-fr gov-branches
                                       hardware-sram-cap-bytes: sram-cap
                                       requested-interstage-spill-bytes: req-spill
                                       allow-refuted-branch-emit?: allow-refuted?))
                             (stw-ok (and (stw-t.spec-tree-wave-frame-admitted? stw-fr)
                                          (stw.verify-spec-tree-wave-frame stw-fr ring wave-domain min-dred-epoch))))
                        (if (not stw-ok)
                          (%rejected-sfr (stw-t.spec-tree-wave-frame-verdict-tag stw-fr)
                                         backend tenant-id wave-domain min-dred-epoch tau-cert-mnats xblk stw-fr wfo-rc)
                          (let* ((w-wire (fx+ (stw-t.spec-tree-wave-frame-shared-wave-dram-bytes stw-fr)
                                              (wfo-t.wavefront-fabric-orchestration-receipt-orchestrated-wire-bytes wfo-rc)))
                                 (d-wire (fx+ (stw-t.spec-tree-wave-frame-unshared-branch-dram-bytes stw-fr)
                                              (wfo-t.wavefront-fabric-orchestration-receipt-dense-baseline-bytes wfo-rc)))
                                 (gain   (if (fx> w-wire 0)
                                           (fl/ (exact->inexact d-wire) (exact->inexact w-wire))
                                           (flmax 100.0 (exact->inexact d-wire)))))
                            (%sfr-tel! 0 1)
                            (%sfr-tel! 2 fallbacks)
                            (%sfr-tel! 6 (stw-t.spec-tree-wave-frame-emitted-branches stw-fr))
                            (make-spec-forest-risk-receipt
                              #t 'admitted-conformal-risk-spec-forest
                              backend tenant-id wave-domain min-dred-epoch
                              tau-cert-mnats spent rem #t fallbacks xblk 0
                              (stw-t.spec-tree-wave-frame-emitted-branches stw-fr)
                              (stw-t.spec-tree-wave-frame-pruned-refuted-branches stw-fr)
                              (stw-t.spec-tree-wave-frame-refuted-branch-waves-emitted stw-fr)
                              (stw-t.spec-tree-wave-frame-topo-order-violations stw-fr)
                              (wfo-t.wavefront-fabric-orchestration-receipt-effective-tier wfo-rc)
                              (wfo-t.wavefront-fabric-orchestration-receipt-zone0-local-pin-preserved? wfo-rc)
                              (wfo-t.wavefront-fabric-orchestration-receipt-tb5-active-uc-qps wfo-rc)
                              (wfo-t.wavefront-fabric-orchestration-receipt-tb5-deflected-qps wfo-rc)
                              (wfo-t.wavefront-fabric-orchestration-receipt-honest-false-slashes wfo-rc)
                              w-wire d-wire gain stw-fr wfo-rc))))))))))))))))

(def (router-recertify-spec-forest-risk-policy! obl-handle
                                                (new-tau-cert-mnats : :fixnum)
                                                (new-max-tb5-qps : :fixnum)
                                                proto: (proto RouterSpecForestRiskGovernorProto.))
  (let* ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
         (touch     (:- (.@ proto proof-sfr-touch) :fixnum))
         (max-tau   (:- (.@ proto max-tau-cert-mnats) :fixnum))
         (safe?     (and (fx> new-tau-cert-mnats 0)
                         (fx<= new-tau-cert-mnats max-tau)
                         (fx> new-max-tb5-qps 0)
                         (fx<= new-max-tb5-qps 10))))
    (if (not safe?)
      (begin (%sfr-tel! 1 1) (values #f 0 0))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending)))))
        (%sfr-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))
