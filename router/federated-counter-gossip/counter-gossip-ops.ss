;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/federated-counter-gossip/counter-gossip-ops
;;; Module:    Router.federated-counter-gossip
;;;
;;; `Bucket-1` `64B` MAC-Authenticated Cross-Node Federated Hardware-Counter
;;; Telemetry Wire Codec & Five-Gate Zero-Trust Byzantine Ingress Firewall
;;; (`< 400 LOC`, zero C/FFI, zero raw OS mutexes).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/kernel/ring-buffer/objects
        "./types.ss")

(export
  RouterFederatedCounterGossipProto.
  default-router-federated-counter-gossip-telemetry-sink
  router-federated-counter-gossip-metrics
  reset-router-federated-counter-gossip-metrics!
  fcg-record-telemetry!
  create-router-federated-counter-hub
  encode-federated-counter-bucket1-frame
  router-ingest-federated-counter-gossip!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterFederatedCounterGossipProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                    'router-bucket1-mac-federated-counter-pareto-gossip
  implementation-name:             'byzantine-resilient-bucket1-counter-gossip-and-kernel-bitplane-dma
  zero-ulp-exact?:                 #t
  counter-telemetry-sort-id:       3
  counter-payload-bytes:           32
  default-min-honest-peers:        2
  default-shannon-min-wait-us:     50
  default-shannon-min-dram-bytes:  1024
  default-shannon-min-energy-uj:   100
  default-tau-cert-mnats:          105
  default-stake-bond:              250
  proof-full-mask:                 #b11111
  proof-gossip-touch:              #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterFederatedCounterGossipProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m counter-payload-bytes) :fixnum) 32)
           (fx>= (:- (.@ m default-min-honest-peers) :fixnum) 1)
           (fx> (:- (.@ m default-tau-cert-mnats) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype RouterFederatedCounterGossipProto.)))
      (qualifier (policy-append))
      '(bucket1-64b-mac-authenticated-federated-counter-gossip
        byzantine-clock-spoof-and-impossible-shannon-floor-slashing
        worst-case-tail-honest-peer-four-dim-pareto-aggregation
        coupled-kernel-256b-sealed-super32-scatter-gather-dma))))

(force-object RouterFederatedCounterGossipProto.)

(def +fcg-tel-slots+
  '((gossip-packets-admitted . 0) (forged-or-replay-drops . 1)
    (byzantine-clock-spoof-slashes . 2) (cross-tenant-or-quarantined-blocks . 3)
    (federated-pareto-promotions . 4) (federated-circuit-breaker-trips . 5)
    (coupled-bitplane-dma-packs . 6) (selective-policy-recerts . 7)))

(def default-router-federated-counter-gossip-telemetry-sink
  (make-still-telemetry-sink
    8 '(fcg-admitted fcg-mac-replay-drops fcg-byz-slashes fcg-tenant-blocks
        fcg-promotions fcg-cb-trips fcg-dma-packs fcg-recerts)))

(def (fcg-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-federated-counter-gossip-telemetry-sink slot delta))
  (void))

(def (%fcg-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-router-federated-counter-gossip-telemetry-sink slot)))
    s))

(def (reset-router-federated-counter-gossip-metrics!) => :void
  (telemetry-sink-reset! default-router-federated-counter-gossip-telemetry-sink) (void))

(def (router-federated-counter-gossip-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%fcg-tel-ref (cdr kv)))) +fcg-tel-slots+))

(def (%put-u64-le! (buf : :u8vector) (off : :fixnum) (val : :integer)) => :void
  (let lp ((i 0))
    (when (fx< i 8)
      (u8vector-set! buf (fx+ off i) (bitwise-and (arithmetic-shift val (fx* -8 i)) #xFF))
      (lp (fx+ i 1))))
  (void))

(def (%ref-u64-le (buf : :u8vector) (off : :fixnum)) => :integer
  (let lp ((i 0) (acc 0))
    (if (fx>= i 8) acc
      (lp (fx+ i 1) (+ acc (arithmetic-shift (u8vector-ref buf (fx+ off i)) (fx* 8 i)))))))

(def (%decode-counter-payload (src : :u8vector) (pay-off : :fixnum))
  (let* ((w-us (%ref-u64-le src pay-off))
         (d-b  (%ref-u64-le src (fx+ pay-off 8)))
         (e-uj (%ref-u64-le src (fx+ pay-off 16)))
         (w3   (%ref-u64-le src (fx+ pay-off 24)))
         (risk (bitwise-and w3 #xFFFFFFFF))
         (pok? (bit-set? 32 w3))
         (nans (bitwise-and (arithmetic-shift w3 -40) #xFFFF)))
    (values w-us d-b e-uj risk pok? nans)))

(def (create-router-federated-counter-hub
       weave-tenant-id:  (tenant-id : :string := "tenant-default")
       weave-domain-u64: (domain-u64 : :integer := 1)
       shared-key-lo:    (key-lo : :fixnum := #x5A17ED01)
       local-merkle:     (local-merkle : :integer := #x11223344)
       local-layout:     (local-layout : :fixnum := 64)
       local-vocab:      (local-vocab : :fixnum := 151936)
       ring-capacity:    (ring-cap : :fixnum := 128)
       proto:            (proto RouterFederatedCounterGossipProto.))
  => router-federated-counter-hub
  (let* ((tau     (:- (.@ proto default-tau-cert-mnats) :fixnum))
         (sort-id (:- (.@ proto counter-telemetry-sort-id) :fixnum))
         (min-w   (:- (.@ proto default-shannon-min-wait-us) :fixnum))
         (min-d   (:- (.@ proto default-shannon-min-dram-bytes) :fixnum))
         (min-e   (:- (.@ proto default-shannon-min-energy-uj) :fixnum))
         (fw      (fed-firewall-create local-merkle local-layout local-vocab key-lo
                                       tau-cert-mnats: tau)))
    (fed-register-envelope-sort!
      fw sort-id 'counter-pareto-telemetry
      (lambda (fw-st hdr src src-off _eff-r ascent-ok? _obs-diff _mrg)
        (if (not (fx= (fed-envelope-hdr-payload-bytes hdr) 32))
          #f
          (let-values (((w-us d-b e-uj risk pok? nans)
                        (%decode-counter-payload src (fx+ src-off +fed-env-hdr-bytes+))))
            (cond
              ((or (not ascent-ok?) (< w-us min-w) (< d-b min-d) (< e-uj min-e) (> nans 0))
               'slash)
              ((or (not pok?) (> risk (fed-firewall-state-tau-cert-mnats fw-st)))
               #f)
              (else #t))))))
    (make-router-federated-counter-hub
      proto tenant-id domain-u64 key-lo fw
      (make-atomic-box '()) (make-atomic-box '()) (create-command-ring ring-cap))))

(def (encode-federated-counter-bucket1-frame
       (hub : router-federated-counter-hub)
       (seq-gen : :integer)
       (wait-us : :fixnum)
       (dram-bytes : :fixnum)
       (energy-uj : :fixnum)
       (risk-mnats : :fixnum)
       parity-ok?:     (parity-ok? : :boolean := #t)
       nan-inf-count:  (nan-inf-cnt : :fixnum := 0)
       claimed-lcb:    (claimed-lcb-opt #f)
       tamper-mac?:    (tamper-mac? : :boolean := #f)) => :u8vector
  (using (h hub :- router-federated-counter-hub)
    (let* ((proto   h.proto)
           (sort-id (:- (.@ proto counter-telemetry-sort-id) :fixnum))
           (fw      (:- h.firewall fed-firewall-state))
           (pay     (make-u8vector 32 0))
           (w3      (+ (bitwise-and (fxmax 0 risk-mnats) #xFFFFFFFF)
                       (if parity-ok? (arithmetic-shift 1 32) 0)
                       (arithmetic-shift (bitwise-and (fxmax 0 nan-inf-cnt) #xFFFF) 40)))
           (lcb     (if (fixnum? claimed-lcb-opt) claimed-lcb-opt (fxmax 0 risk-mnats)))
           (hdr     (make-fed-envelope-hdr
                      +fed-env-magic+ +fed-abi-version+ sort-id 1 1 32
                      (fed-firewall-state-local-merkle fw)
                      (fed-firewall-state-local-layout fw)
                      (fed-firewall-state-local-vocab fw)
                      seq-gen lcb #t #t 0 0 1))
           (frame   (make-u8vector 96 0)))
      (%put-u64-le! pay 0 (fxmax 0 wait-us))
      (%put-u64-le! pay 8 (fxmax 0 dram-bytes))
      (%put-u64-le! pay 16 (fxmax 0 energy-uj))
      (%put-u64-le! pay 24 w3)
      (fed-encode-envelope-into! frame 0 hdr pay 0 32 h.shared-key-lo)
      (when tamper-mac?
        (u8vector-set! frame 48 (fxand (fx+ 1 (u8vector-ref frame 48)) #xFF)))
      frame)))

(def (%peer-slashed? (hub : router-federated-counter-hub) (peer-id : :symbol)) => :boolean
  (and (memq peer-id (atomic-box-ref (router-federated-counter-hub-slashed-peers-box hub)
                                     (memory-order acquire)))
       #t))

(def (%record-slashed-peer! (hub : router-federated-counter-hub) (peer-id : :symbol)) => :void
  (let ((bx (router-federated-counter-hub-slashed-peers-box hub)))
    (let lp ()
      (let ((cur (atomic-box-ref bx (memory-order acquire))))
        (unless (memq peer-id cur)
          (unless (eq? (atomic-box-compare-and-swap! bx cur (cons peer-id cur) (memory-order acquire-release)) cur)
            (lp))))))
  (void))

(def (%upsert-peer-sample! (hub : router-federated-counter-hub) (peer-id : :symbol) (rec : :vector)) => :fixnum
  (let ((bx (router-federated-counter-hub-peer-samples-box hub)))
    (let lp ()
      (let* ((cur (atomic-box-ref bx (memory-order acquire)))
             (flt (let flp ((xs cur) (acc '()))
                    (cond ((null? xs) (reverse acc))
                          ((eq? (vector-ref (car xs) 0) peer-id) (flp (cdr xs) acc))
                          (else (flp (cdr xs) (cons (car xs) acc))))))
             (nxt (cons rec flt)))
        (if (eq? (atomic-box-compare-and-swap! bx cur nxt (memory-order acquire-release)) cur)
          (length nxt)
          (lp))))))

(def (%evict-peer-sample! (hub : router-federated-counter-hub) (peer-id : :symbol)) => :void
  (let ((bx (router-federated-counter-hub-peer-samples-box hub)))
    (let lp ()
      (let* ((cur (atomic-box-ref bx (memory-order acquire)))
             (flt (let flp ((xs cur) (acc '()))
                    (cond ((null? xs) (reverse acc))
                          ((eq? (vector-ref (car xs) 0) peer-id) (flp (cdr xs) acc))
                          (else (flp (cdr xs) (cons (car xs) acc)))))))
        (unless (eq? (atomic-box-compare-and-swap! bx cur flt (memory-order acquire-release)) cur)
          (lp)))))
  (void))

(def (router-ingest-federated-counter-gossip!
       (hub : router-federated-counter-hub)
       (peer-id : :symbol)
       (frame : :u8vector)
       peer-tenant-id:    (peer-tenant : :string := "tenant-default")
       peer-domain-u64:   (peer-domain : :integer := 1)
       peer-quarantined?: (peer-quar? : :boolean := #f)
       local-step-risk:   (local-risk : :fixnum := 0)
       cross-silicon-pen: (silicon-pen : :fixnum := 0)
       stake-bond:        (bond-opt #f)
       ascent-ok?:        (ascent-ok? : :boolean := #t))
  => router-federated-gossip-ingest-receipt
  (using (h hub :- router-federated-counter-hub)
    (let* ((flen  (u8vector-length frame))
           (hdr   (fed-decode-envelope-header frame 0 flen h.shared-key-lo))
           (sgen  (if hdr (fed-envelope-hdr-seq-generation hdr) 0))
           (mac?  (and hdr (fed-envelope-hdr-mac-valid? hdr) #t))
           (bond  (if (fixnum? bond-opt) bond-opt (:- (.@ h.proto default-stake-bond) :fixnum)))
           (cur-n (length (atomic-box-ref h.peer-samples-box (memory-order acquire)))))
      (if (or (not (string=? peer-tenant h.weave-tenant-id))
              (not (= peer-domain h.weave-domain-u64))
              peer-quar?
              (%peer-slashed? hub peer-id))
        (begin
          (fcg-record-telemetry! 3 1)
          (make-router-federated-gossip-ingest-receipt
            #f 'blocked-tenant-or-quarantined peer-id sgen flen mac? 0 0 cur-n))
        (let* ((verd (fed-firewall-admit-frame!
                       (:- h.firewall fed-firewall-state) peer-id frame 0 flen
                       local-risk silicon-pen bond ascent-ok? 0 50))
               (vtag (fed-ingress-verdict-verdict verd)))
          (cond
            ((eq? vtag 'slash-byzantine)
             (%record-slashed-peer! hub peer-id)
             (%evict-peer-sample! hub peer-id)
             (fcg-record-telemetry! 2 1)
             (make-router-federated-gossip-ingest-receipt
               #f 'slash-byzantine peer-id sgen flen mac?
               (fed-ingress-verdict-slashed-bond verd)
               (fed-ingress-verdict-effective-risk verd)
               (length (atomic-box-ref h.peer-samples-box (memory-order acquire)))))
            ((not (fed-ingress-verdict-mounted? verd))
             (fcg-record-telemetry! 1 1)
             (make-router-federated-gossip-ingest-receipt
               #f vtag peer-id sgen flen mac? 0
               (fed-ingress-verdict-effective-risk verd) cur-n))
            (else
             (let-values (((w-us d-b e-uj risk _pok? _nans)
                           (%decode-counter-payload frame +fed-env-hdr-bytes+)))
               (let ((new-n (%upsert-peer-sample!
                              hub peer-id (vector peer-id sgen w-us d-b e-uj risk))))
                 (fcg-record-telemetry! 0 1)
                 (make-router-federated-gossip-ingest-receipt
                   #t 'admitted-honest-counter-gossip peer-id sgen flen #t 0
                   (fed-ingress-verdict-effective-risk verd) new-n))))))))))
