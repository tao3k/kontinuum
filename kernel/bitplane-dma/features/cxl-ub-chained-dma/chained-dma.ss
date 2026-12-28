;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma
;;; Feature:   `(bitplane-dma +cxl-ub-chained-dma)` — Multi-Switch Disaggregated Optical
;;;            CXL / UnifiedBus Hash-Chained `256B` (`32 x u64`) `Super32` Progressive
;;;            Scatter-Gather DMA (`< 400 LOC`, `KERNEL_IMPORTS_HIGHER == 0`).
;;;
;;; Strictly pure `Kernel` plane: consumes `+super32-scatter-gather` via explicit
;;; `prefix-in`, preserves `Zone-0` local pin immunity, excludes `DRed` zombies across
;;; disaggregated pools, enforces GF(2) `rotl60` chain linkage (`prev_seal -> next_seal`),
;;; and falls back to local `S0/S1` exact path when optical link `BER` degrades below
;;; the Shannon noise floor.

(import (only-in :clan/poo/object .def .@ .call force-object)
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
        "../../objects.ss"
        (prefix-in "../super32-scatter-gather/scatter-gather-dma.ss" sg.)
        "./types.ss")

(export
  (import: "./types.ss")
  CxlUbChainedDmaProto.
  default-cxl-ub-chained-dma-telemetry-sink
  cxl-ub-chained-dma-metrics
  reset-cxl-ub-chained-dma-metrics!
  make-optical-hop-spec
  compute-chain-genesis-u60
  pack-chained-cxl-ub-descriptors!
  verify-chained-cxl-ub-pack
  recertify-cxl-ub-chained-dma-policy!
  make-cxl-ub-chained-dma-iface)

(declare (block) (standard-bindings) (extended-bindings))

(def +cxl-chain-mask-u60+   #x0FFFFFFFFFFFFFFF)
(def +cxl-chain-seed-u60+   #x05343584C554232) ;; 'SCXLUB2' 60-bit genesis salt

(.def (CxlUbChainedDmaProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:              'kernel-cxl-ub-optical-chained-256b-dma
  implementation-name:       'gf2-rotl60-chained-optical-cxl-ub-super32-dma
  zero-ulp-exact?:           #t
  descriptor-words:          32
  descriptor-bytes:          256
  min-optical-ber-exp-neg:   12
  max-switch-hops:           8
  proof-full-mask:           #b11111
  proof-cxl-chain-touch:     #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype CxlUbChainedDmaProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m descriptor-words) :fixnum) 32)
           (fx= (:- (.@ m descriptor-bytes) :fixnum) 256)
           (fx>= (:- (.@ m min-optical-ber-exp-neg) :fixnum) 10)
           (fx>= (:- (.@ m max-switch-hops) :fixnum) 1)))))

(force-object CxlUbChainedDmaProto.)

(def +cxl-tel-slots+
  '((chains-packed . 0) (hops-sealed . 1) (ber-local-fallbacks . 2)
    (zone0-remote-rejects . 3) (dred-zombies-excluded . 4)
    (chain-verifications-ok . 5) (chain-tamper-or-epoch-rejects . 6)
    (selective-policy-recerts . 7)))

(def default-cxl-ub-chained-dma-telemetry-sink
  (make-still-telemetry-sink
    8 '(cxl-chains cxl-hops cxl-ber-fb cxl-z0-rej
        cxl-zombies cxl-ver-ok cxl-ver-rej cxl-recerts)))

(def (%cxl-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-cxl-ub-chained-dma-telemetry-sink slot delta))
  (void))

(def (%cxl-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-cxl-ub-chained-dma-telemetry-sink slot))) s))

(def (reset-cxl-ub-chained-dma-metrics!) => :void
  (telemetry-sink-reset! default-cxl-ub-chained-dma-telemetry-sink) (void))

(def (cxl-ub-chained-dma-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%cxl-tel-ref (cdr kv)))) +cxl-tel-slots+))

(def (make-optical-hop-spec
       (hop-index : :fixnum)
       (switch-fabric-id : :fixnum)
       (remote-pool-id : :fixnum)
       (remote-pool-epoch : :fixnum)
       (link-ber-exp-neg : :fixnum)
       (hop-pj-per-bit : :fixnum)
       (page-requests : :list))
  => optical-cxl-hop-spec
  (make-optical-cxl-hop-spec
    (fxmax 0 hop-index) (fxmax 0 switch-fabric-id) (fxmax 0 remote-pool-id)
    (fxmax 0 remote-pool-epoch) (fxmax 0 link-ber-exp-neg) (fxmax 1 hop-pj-per-bit)
    page-requests))

(def (compute-chain-genesis-u60 (wave-domain : :fixnum) (dred-epoch : :fixnum) (plasticity-epoch : :fixnum))
  => :integer
  (let ((g (bitwise-and
             (bitwise-xor +cxl-chain-seed-u60+
                          (arithmetic-shift (bitwise-and wave-domain #xFFFFF) 40)
                          (arithmetic-shift (bitwise-and dred-epoch #xFFFFF) 20)
                          (bitwise-and plasticity-epoch #xFFFFF))
             +cxl-chain-mask-u60+)))
    (if (= g 0) 1 g)))

(def (%pack-hop-meta-u60 (sw-id : :fixnum) (pool-id : :fixnum) (pool-ep : :fixnum)) => :integer
  (bitwise-and
    (+ (arithmetic-shift (bitwise-and sw-id #xFFFFF) 40)
       (arithmetic-shift (bitwise-and pool-id #xFFFFF) 20)
       (bitwise-and pool-ep #xFFFFF))
    +cxl-chain-mask-u60+))

(def (%hop-has-zone0-anchor? (reqs : :list)) => :boolean
  (let lp ((xs reqs))
    (cond
      ((null? xs) #f)
      ((and (sg.super32-page-dma-request? (car xs))
            (sg.super32-page-dma-request-zone0-anchor? (:- (car xs) sg.super32-page-dma-request)))
       #t)
      (else (lp (cdr xs))))))

(def (%build-chained-desc (base-desc : :u64vector) (hop-meta : :integer) (prev-seal : :integer))
  (let ((d (make-u64vector 32 0)))
    (let lp ((i 0))
      (when (fx< i 28)
        (u64vector-set! d i (u64vector-ref base-desc i))
        (lp (fx+ i 1))))
    (u64vector-set! d 28 hop-meta)
    (u64vector-set! d 29 (bitwise-and prev-seal +cxl-chain-mask-u60+))
    (u64vector-set! d 30 (u64vector-ref base-desc 30))
    (let ((seal (sg.compute-descriptor-seal-u60 d)))
      (u64vector-set! d 31 seal)
      (values d seal))))

(def (%reject-pack (fb? : :boolean) (vtag : :symbol) (bk : :symbol)
                   (wdom : :fixnum) (dep : :fixnum) (pep : :fixnum) (z0-ok? : :boolean))
  => cxl-ub-chained-dma-pack
  (make-cxl-ub-chained-dma-pack
    #f fb? vtag bk wdom dep pep 0 0 0 '() z0-ok? 0 0 0 0 0 1.0 1.0))

(def (pack-chained-cxl-ub-descriptors!
       (ring : command-ring)
       (backend : :symbol)
       (wave-domain : :fixnum)
       (dred-epoch : :fixnum)
       (plasticity-epoch : :fixnum)
       (active-m-rows : :fixnum)
       (hop-specs : :list)
       total-context-pages-per-hop: (tot-pgs-opt #f)
       min-optical-ber-exp-neg:     (min-ber-opt #f)
       require-exact-0ulp?:         (exact-0ulp? : :boolean := #f)
       proto:                       (proto CxlUbChainedDmaProto.))
  => cxl-ub-chained-dma-pack
  (let* ((max-hops (:- (.@ proto max-switch-hops) :fixnum))
         (min-ber  (if (fixnum? min-ber-opt) min-ber-opt
                     (:- (.@ proto min-optical-ber-exp-neg) :fixnum)))
         (nhops    (length hop-specs)))
    (cond
      ((or (fx<= wave-domain 0) (fx< dred-epoch 0) (fx< plasticity-epoch 0)
           (fx<= nhops 0) (fx> nhops max-hops))
       (%cxl-tel! 6 1)
       (%reject-pack #f 'rejected-invalid-domain-or-hops backend wave-domain dred-epoch plasticity-epoch #f))
      (else
       (let ((genesis (compute-chain-genesis-u60 wave-domain dred-epoch plasticity-epoch)))
         (let lp ((xs hop-specs) (prev-seal genesis) (entries '())
                  (zombies 0) (sg-b 0) (dns-b 0) (opt-pj 0) (dns-pj 0))
           (if (null? xs)
             (let* ((ordered (reverse entries))
                    (chan    (resolve-backend-shannon-channel backend))
                    (gain    (exact->inexact (.call chan shannon-compression-gain
                                                    (fxmax 1 dns-b) (fxmax 1 sg-b))))
                    (eratio  (exact->inexact (/ (max 1 dns-pj) (max 1 opt-pj)))))
               (%cxl-tel! 0 1)
               (%cxl-tel! 1 nhops)
               (when (fx> zombies 0) (%cxl-tel! 4 zombies))
               (make-cxl-ub-chained-dma-pack
                 #t #f 'admitted-chained-optical backend wave-domain dred-epoch plasticity-epoch
                 genesis prev-seal nhops ordered #t zombies sg-b dns-b opt-pj dns-pj gain eratio))
             (using (h (:- (car xs) optical-cxl-hop-spec) :- optical-cxl-hop-spec)
               (cond
                 ;; Zone-0 local pin immunity: remote switches (`switch-fabric-id > 0`) MUST NOT hold Zone-0 anchors.
                 ((and (fx> h.switch-fabric-id 0) (%hop-has-zone0-anchor? h.page-requests))
                  (%cxl-tel! 3 1)
                  (%reject-pack #f 'rejected-zone0-remote-violation backend wave-domain dred-epoch plasticity-epoch #f))
                 ;; Shannon channel optical link BER degradation -> fail-closed fallback to local S0/S1 exact path.
                 ((and (fx> h.switch-fabric-id 0) (fx< h.link-ber-exp-neg min-ber))
                  (%cxl-tel! 2 1)
                  (%reject-pack #t 'fallback-local-s0-s1-ber-degraded backend wave-domain dred-epoch plasticity-epoch #t))
                 (else
                  (let* ((base-pk (sg.pack-scatter-gather-descriptor!
                                    ring backend wave-domain dred-epoch plasticity-epoch
                                    active-m-rows h.page-requests
                                    total-context-pages: tot-pgs-opt
                                    require-exact-0ulp?: exact-0ulp?))
                         (hmeta   (%pack-hop-meta-u60 h.switch-fabric-id h.remote-pool-id h.remote-pool-epoch)))
                    (if (not (sg.super32-sealed-dma-pack-admitted? base-pk))
                      (begin
                        (%cxl-tel! 6 1)
                        (%reject-pack #f 'rejected-invalid-domain-or-hops backend wave-domain dred-epoch plasticity-epoch #f))
                      (let-values (((cdesc cseal)
                                    (%build-chained-desc
                                      (sg.super32-sealed-dma-pack-descriptor-u64 base-pk)
                                      hmeta prev-seal)))
                        (let* ((hsg  (sg.super32-sealed-dma-pack-scatter-gather-dma-bytes base-pk))
                               (hdns (sg.super32-sealed-dma-pack-dense-full-dma-bytes base-pk))
                               (hzmb (sg.super32-sealed-dma-pack-dred-zombies-excluded base-pk))
                               (epj  (* hsg 8 h.hop-pj-per-bit))
                               (dpj  (* hdns 8 h.hop-pj-per-bit))
                               (ent  (make-cxl-ub-chained-hop-entry
                                       h.hop-index h.switch-fabric-id h.remote-pool-id
                                       h.remote-pool-epoch prev-seal cseal base-pk cdesc)))
                          (lp (cdr xs) cseal (cons ent entries)
                              (fx+ zombies hzmb) (fx+ sg-b hsg) (fx+ dns-b hdns)
                              (+ opt-pj epj) (+ dns-pj dpj))))))))))))))))

(def (%expected-pool-epoch (pool-id : :fixnum) (alist : :list)) => :fixnum
  (let ((kv (assv pool-id alist)))
    (if (and kv (fixnum? (cdr kv))) (cdr kv) 0)))

(def (verify-chained-cxl-ub-pack
       (pack : cxl-ub-chained-dma-pack)
       (ring : command-ring)
       (expected-domain : :fixnum)
       (min-dred-epoch : :fixnum := 0)
       (pool-epoch-alist : :list := '()))
  => :boolean
  (using (p pack :- cxl-ub-chained-dma-pack)
    (let ((ok?
            (and p.admitted?
                 (not p.fallback-local-s0-s1?)
                 p.zone0-local-pin-preserved?
                 (fx> expected-domain 0)
                 (fx= p.wave-domain expected-domain)
                 (fx>= p.dred-epoch min-dred-epoch)
                 (fx> p.hop-count 0)
                 (fx= (length p.hop-entries) p.hop-count)
                 (= p.genesis-seal-u60
                    (compute-chain-genesis-u60 p.wave-domain p.dred-epoch p.plasticity-epoch))
                 (let lp ((xs p.hop-entries) (expect-prev p.genesis-seal-u60))
                   (if (null? xs)
                     (= expect-prev p.terminal-chain-seal-u60)
                     (using (e (:- (car xs) cxl-ub-chained-hop-entry) :- cxl-ub-chained-hop-entry)
                       (let* ((d       e.chained-descriptor-u64)
                              (hmeta   (%pack-hop-meta-u60 e.switch-fabric-id e.remote-pool-id e.remote-pool-epoch))
                              (min-pe  (%expected-pool-epoch e.remote-pool-id pool-epoch-alist))
                              (hop-ok? (and (fx= (u64vector-length d) 32)
                                            (= (u64vector-ref d 2) expected-domain)
                                            (fx= (bitwise-and (u64vector-ref d 1) #xFFFF)
                                                 (ring-current-epoch ring))
                                            (fx>= e.remote-pool-epoch min-pe)
                                            (= (u64vector-ref d 28) hmeta)
                                            (= e.prev-chain-seal-u60 expect-prev)
                                            (= (u64vector-ref d 29) expect-prev)
                                            (> e.chain-seal-u60 0)
                                            (= (u64vector-ref d 31) e.chain-seal-u60)
                                            (= (sg.compute-descriptor-seal-u60 d) e.chain-seal-u60))))
                         (and hop-ok? (lp (cdr xs) e.chain-seal-u60)))))))))
      (if ok?
        (begin (%cxl-tel! 5 1) #t)
        (begin (%cxl-tel! 6 1) #f)))))

(def (recertify-cxl-ub-chained-dma-policy!
       dep-table
       (tuned-min-ber-exp-neg : :fixnum)
       (proto CxlUbChainedDmaProto.))
  (let* ((full-mask  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-mask (:- (.@ proto proof-cxl-chain-touch) :fixnum))
         (valid?     (and (engine-contract-admissible? proto 'cxl-ub-chained-dma-recert)
                          (fx>= tuned-min-ber-exp-neg 10)
                          (fx<= tuned-min-ber-exp-neg 18)))
         (pend       (if valid? (formal-proof-kernel-pending-mask dep-table touch-mask) full-mask))
         (closed     (if valid? (formal-proof-kernel-close-pending-mask full-mask full-mask pend pend) 0))
         (cached     (if valid? (fx- 5 (bit-count pend)) 0)))
    (when (and valid? (= closed full-mask)) (%cxl-tel! 7 1))
    (values (and valid? (= closed full-mask)) pend closed cached)))

(defstruct cxl-ub-chained-adapter () final: #t)
(defmethod {make-optical-hop-spec cxl-ub-chained-adapter}
  (lambda (_s hi sw pid pep ber pj reqs) (make-optical-hop-spec hi sw pid pep ber pj reqs)))
(defmethod {pack-chained-cxl-ub-descriptors! cxl-ub-chained-adapter}
  (lambda (_s r bk wd de pe mr hs) (pack-chained-cxl-ub-descriptors! r bk wd de pe mr hs)))
(defmethod {verify-chained-cxl-ub-pack cxl-ub-chained-adapter}
  (lambda (_s pk r dom mde pal) (verify-chained-cxl-ub-pack pk r dom mde pal)))

(def (make-cxl-ub-chained-dma-iface)
  (CxlUbChainedDmaFeatureIface (make-cxl-ub-chained-adapter)))
