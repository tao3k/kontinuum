;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/progressive-cut-failover/cegar-bitplane-codec
;;; Module:    Router.progressive-cut-failover (Progressive CEGAR Bitplane Cut Codec)
;;;
;;; Implements `RouterProgressiveCutFailoverProto.` (POO C4 Shannon-Concept-Envelope
;;; Contract), lock-free telemetry sink, and Law `PCF-1`: exact IEEE-754 `BF16-MSB`
;;; + `Mantissa-LSB` progressive `Split-Merkle` cut transport (`< 400 LOC`).

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
                 ConceptManifoldContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        "./types.ss")

(export
  (import: "./types.ss")
  RouterProgressiveCutFailoverProto.
  default-router-progressive-cut-telemetry-sink
  pcf-record-telemetry!
  router-progressive-cut-failover-metrics
  reset-router-progressive-cut-failover-metrics!
  router-split-slab-cegar-bitplanes
  router-reconstruct-slab-from-bitplanes
  router-cegar-msb-certified-no-flip?
  router-build-progressive-cegar-cut-packet
  router-execute-progressive-cegar-subturn-cut!
  router-escalate-progressive-cut-to-exact-0ulp!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterProgressiveCutFailoverProto. self
        [ShannonSourceChannelContractMixin.
         ConceptManifoldContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                  'router-progressive-cegar-cut-and-pingpong-failover
  implementation-name:           'cegar-msb-lsb-split-merkle-vocab-quotient-and-bucket3-failover
  zero-ulp-exact?:               #t
  default-merkle-digest-bytes:   32
  default-msb-header-bytes:      8
  default-cegar-margin-scale-bp: 20000
  default-max-sigkill-tail-toks: 15
  proof-full-mask:               #b11111
  proof-failover-touch:          #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterProgressiveCutFailoverProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>  (:- (.@ m default-merkle-digest-bytes) :fixnum) 0)
           (fx>= (:- (.@ m default-cegar-margin-scale-bp) :fixnum) 20000)
           (fx<= (:- (.@ m default-max-sigkill-tail-toks) :fixnum) 15)))
    (.defmethod (engine-capabilities (m (prototype RouterProgressiveCutFailoverProto.)))
      (qualifier (policy-append))
      '(cegar-progressive-msb-lsb-split-merkle-cut-transport
        fused-vocab-quotient-and-dfa-epilogue-superwave
        bucket3-pingpong-zero-reprefill-tombstone-fenced-failover))))

(force-object RouterProgressiveCutFailoverProto.)

(def default-router-progressive-cut-telemetry-sink
  (make-still-telemetry-sink
    8 '(pcf-progressive-cuts pcf-cegar-msb-slabs pcf-cegar-lsb-escalations
        pcf-e-univ-fallbacks pcf-epilogue-dfa-coalesces pcf-epilogue-vq-evals
        pcf-pingpong-snapshots pcf-sigkill-takeovers)))

(def (pcf-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-progressive-cut-telemetry-sink slot delta))
  (void))

(def (%pcf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-router-progressive-cut-telemetry-sink slot)))
    s))

(def (reset-router-progressive-cut-failover-metrics!) => :void
  (telemetry-sink-reset! default-router-progressive-cut-telemetry-sink) (void))

(def (router-progressive-cut-failover-metrics) => :list
  (list (cons 'progressive-cuts       (%pcf-tel-ref 0))
        (cons 'cegar-msb-slabs        (%pcf-tel-ref 1))
        (cons 'cegar-lsb-escalations  (%pcf-tel-ref 2))
        (cons 'e-univ-fallbacks       (%pcf-tel-ref 3))
        (cons 'epilogue-dfa-coalesces (%pcf-tel-ref 4))
        (cons 'epilogue-vq-evals      (%pcf-tel-ref 5))
        (cons 'pingpong-snapshots     (%pcf-tel-ref 6))
        (cons 'sigkill-takeovers      (%pcf-tel-ref 7))))

(def (%f32-lane-trunc-err (b0 : :fixnum) (b1 : :fixnum) (b2 : :fixnum) (b3 : :fixnum)) => :flonum
  (let ((mant-lo (fxior (fxarithmetic-shift-left b1 8) b0)))
    (if (fx= mant-lo 0) 0.0
      (let ((exp (fxior (fxarithmetic-shift-left (fxand b3 #x7F) 1)
                        (fxarithmetic-shift-right b2 7))))
        (cond
          ((fx= exp 255) 1.0e6)
          ((fx= exp 0)   (fl* (exact->inexact mant-lo) (expt 2.0 -149)))
          (else          (fl* (exact->inexact mant-lo) (expt 2.0 (fx- exp 150)))))))))

(def (router-split-slab-cegar-bitplanes (slab : :u8vector))
  (let* ((n     (u8vector-length slab))
         (words (fxquotient n 4))
         (rem   (fxmodulo n 4))
         (msb   (make-u8vector (fx+ (fx* words 2) rem) 0))
         (lsb   (make-u8vector (fx* words 2) 0)))
    (let lp ((w 0) (ss 0.0))
      (if (fx>= w words)
        (begin
          (let tlp ((r 0))
            (when (fx< r rem)
              (u8vector-set! msb (fx+ (fx* words 2) r) (u8vector-ref slab (fx+ (fx* words 4) r)))
              (tlp (fx+ r 1))))
          (let ((bound (if (fl= ss 0.0) 0.0 (fl+ (fl* (flsqrt ss) 1.0001) 1.0e-6))))
            (values msb lsb bound)))
        (let* ((off (fx* w 4)) (moff (fx* w 2))
               (b0  (u8vector-ref slab off))       (b1 (u8vector-ref slab (fx+ off 1)))
               (b2  (u8vector-ref slab (fx+ off 2))) (b3 (u8vector-ref slab (fx+ off 3)))
               (err (%f32-lane-trunc-err b0 b1 b2 b3)))
          (u8vector-set! lsb moff b0) (u8vector-set! lsb (fx+ moff 1) b1)
          (u8vector-set! msb moff b2) (u8vector-set! msb (fx+ moff 1) b3)
          (lp (fx+ w 1) (fl+ ss (fl* err err))))))))

(def (router-reconstruct-slab-from-bitplanes
       (raw-byte-len : :fixnum) (msb : :u8vector) (lsb-opt #f)) => :u8vector
  (let* ((words (fxquotient raw-byte-len 4))
         (rem   (fxmodulo raw-byte-len 4))
         (out   (make-u8vector raw-byte-len 0))
         (has-l (and (u8vector? lsb-opt) (fx>= (u8vector-length lsb-opt) (fx* words 2)))))
    (let lp ((w 0))
      (when (fx< w words)
        (let ((off (fx* w 4)) (moff (fx* w 2)))
          (when has-l
            (u8vector-set! out off         (u8vector-ref lsb-opt moff))
            (u8vector-set! out (fx+ off 1) (u8vector-ref lsb-opt (fx+ moff 1))))
          (u8vector-set! out (fx+ off 2) (u8vector-ref msb moff))
          (u8vector-set! out (fx+ off 3) (u8vector-ref msb (fx+ moff 1)))
          (lp (fx+ w 1)))))
    (let tlp ((r 0))
      (when (fx< r rem)
        (u8vector-set! out (fx+ (fx* words 4) r) (u8vector-ref msb (fx+ (fx* words 2) r)))
        (tlp (fx+ r 1))))
    out))

(def (router-cegar-msb-certified-no-flip?
       (observed-margin : :flonum) (query-l2-norm : :flonum) (residual-l2-bound : :flonum)) => :boolean
  (and (fl> observed-margin 0.0)
       (fl>= query-l2-norm 0.0)
       (fl>= residual-l2-bound 0.0)
       (fl> observed-margin (fl* 2.0 (fl* query-l2-norm residual-l2-bound)))))

(def (router-build-progressive-cegar-cut-packet
       (src-arena : emmu-slab-arena) (src-seq : emmu-seq) (peer-pool : emuu-canonical-pool)
       model-epoch: (model-epoch 1) plasticity-epoch: (plasticity-epoch 1)
       tokens-per-block: (tpb 4) query-l2-norm: (q-norm 1.0) observed-margin: (margin 1.0)
       require-exact-0ulp?: (exact-0ulp? #f) proto: (proto RouterProgressiveCutFailoverProto.))
  => router-progressive-cut-packet
  (let* ((nblks (emmu-seq-block-count src-seq))
         (bpb   (emmu-slab-arena-bytes-per-block src-arena))
         (mdig  (:- (.@ proto default-merkle-digest-bytes) :fixnum))
         (mhdr  (:- (.@ proto default-msb-header-bytes) :fixnum)))
    (let lp ((bi 0) (shared 0) (msb-cnt 0) (esc-cnt 0) (pwire 0) (ops '()))
      (if (fx>= bi nblks)
        (let* ((mono-b  (fxmax 1 (fx* nblks bpb)))
               (split-b (fxmax 1 (fx+ (fx* shared mdig) (fx* (fx+ msb-cnt esc-cnt) bpb))))
               (prog-b  (fxmax 1 pwire))
               (gain    (exact->inexact (.call proto shannon-compression-gain mono-b prog-b))))
          (when (fx> msb-cnt 0) (pcf-record-telemetry! 1 msb-cnt))
          (when (fx> esc-cnt 0) (pcf-record-telemetry! 2 esc-cnt))
          (make-router-progressive-cut-packet
            nblks shared msb-cnt esc-cnt bpb mdig prog-b split-b mono-b gain (reverse ops)))
        (let* ((bid (emmu-seq-block-at src-seq bi))
               (buf (make-u8vector bpb 0)))
          (when (fx>= bid 0) (emmu-slab-read-bytes! src-arena bid buf 0 bpb))
          (let* ((dig  (emuu-clause-digest-u8 buf))
                 (key  (make-emuu-canonical-clause-key model-epoch plasticity-epoch dig))
                 (cpos (fx* bi tpb)))
            (if (emuu-canonical-pool-lookup peer-pool key)
              (lp (fx+ bi 1) (fx+ shared 1) msb-cnt esc-cnt (fx+ pwire mdig)
                  (cons (make-router-cegar-progressive-slab-op
                          bi key cpos 'shared-merkle-hit bpb #f #f #f 0.0 mdig) ops))
              (let-values (((msb lsb rbound) (router-split-slab-cegar-bitplanes buf)))
                (if (and (not exact-0ulp?)
                         (router-cegar-msb-certified-no-flip? margin q-norm rbound))
                  (let ((wb (fx+ mhdr (u8vector-length msb))))
                    (lp (fx+ bi 1) shared (fx+ msb-cnt 1) esc-cnt (fx+ pwire wb)
                        (cons (make-router-cegar-progressive-slab-op
                                bi key cpos 'cegar-msb-certified bpb msb #f lsb rbound wb) ops)))
                  (let ((wb (fx+ mhdr (u8vector-length msb) (u8vector-length lsb))))
                    (lp (fx+ bi 1) shared msb-cnt (fx+ esc-cnt 1) (fx+ pwire wb)
                        (cons (make-router-cegar-progressive-slab-op
                                bi key cpos 'cegar-lsb-escalated bpb msb lsb #f rbound wb) ops))))))))))))

(def (%copy-ssm-slot! (sa : emmu-slab-arena) (ss : emmu-seq) (da : emmu-slab-arena) (ds : emmu-seq)) => :fixnum
  (let ((ssp (emmu-slab-arena-ssm-pool sa)) (dsp (emmu-slab-arena-ssm-pool da))
        (sid (emmu-seq-ssm-slot-id ss)))
    (if (and (emmu-slab-arena? ssp) (emmu-slab-arena? dsp) (fx>= sid 0))
      (let* ((len (fxmin (emmu-slab-arena-bytes-per-block ssp) (emmu-slab-arena-bytes-per-block dsp)))
             (ns  (emmu-seq-ensure-writable-ssm-slot! ds)))
        (if (and (fx>= ns 0) (fx> len 0))
          (let ((tmp (make-u8vector len 0)))
            (emmu-slab-read-bytes! ssp sid tmp 0 len)
            (emmu-slab-write-bytes! dsp ns tmp 0 len) len)
          0))
      0)))

(def (%hydrate-progressive-packet!
       (dst-arena : emmu-slab-arena) (dst-seq : emmu-seq)
       (peer-pool : emuu-canonical-pool) (pkt : router-progressive-cut-packet)) => :boolean
  (let lp ((ops (router-progressive-cut-packet-slab-ops pkt)))
    (if (null? ops) #t
      (using (op (:- (car ops) router-cegar-progressive-slab-op) :- router-cegar-progressive-slab-op)
        (if (eq? op.mode 'shared-merkle-hit)
          (let ((ent (emuu-canonical-pool-lookup peer-pool op.key)))
            (and ent (begin (emuu-mount-canonical-slab-into-seq! dst-arena dst-seq op.block-idx ent)
                            (lp (cdr ops)))))
          (let ((slab (router-reconstruct-slab-from-bitplanes op.raw-byte-len op.msb-payload op.lsb-shipped)))
            (when (eq? op.mode 'cegar-lsb-escalated)
              (using (k op.key :- emuu-canonical-clause-key)
                (emuu-canonical-pool-intern! peer-pool k.model-epoch k.plasticity-epoch op.canonical-pos slab)))
            (let lp-grow ()
              (when (fx<= (emmu-seq-block-count dst-seq) op.block-idx)
                (emmu-seq-append-new-block! dst-seq) (lp-grow)))
            (let ((bid (emmu-seq-ensure-writable-block! dst-seq op.block-idx)))
              (emmu-slab-write-bytes! dst-arena bid slab 0 (u8vector-length slab))
              (lp (cdr ops)))))))))

(def (router-escalate-progressive-cut-to-exact-0ulp!
       (dst-arena : emmu-slab-arena) (dst-seq : emmu-seq)
       (peer-pool : emuu-canonical-pool) (pkt : router-progressive-cut-packet)) => :fixnum
  (let lp ((ops (router-progressive-cut-packet-slab-ops pkt)) (faulted 0))
    (if (null? ops) faulted
      (using (op (:- (car ops) router-cegar-progressive-slab-op) :- router-cegar-progressive-slab-op)
        (if (and (eq? op.mode 'cegar-msb-certified) (u8vector? op.lsb-deferred))
          (let ((slab (router-reconstruct-slab-from-bitplanes op.raw-byte-len op.msb-payload op.lsb-deferred)))
            (using (k op.key :- emuu-canonical-clause-key)
              (let ((ent (emuu-canonical-pool-intern!
                           peer-pool k.model-epoch k.plasticity-epoch op.canonical-pos slab)))
                (emuu-mount-canonical-slab-into-seq! dst-arena dst-seq op.block-idx ent)))
            (pcf-record-telemetry! 2 1)
            (lp (cdr ops) (fx+ faulted 1)))
          (lp (cdr ops) faulted))))))

(def (router-execute-progressive-cegar-subturn-cut!
       src-model (src-arena : emmu-slab-arena) (src-seq : emmu-seq)
       (peer-ep : weave-peer-handoff-endpoint)
       weave-tenant-id: (tenant-id "tenant-default") weave-domain-u64: (domain-u64 1)
       source-arch-sort: (src-arch 'hybrid-ssm-moe) model-epoch: (model-epoch 1)
       plasticity-epoch: (plasticity-epoch 1) query-l2-norm: (q-norm 1.0)
       observed-margin: (margin 1.2) require-exact-0ulp?: (exact-0ulp? #f)
       tx-federation-rt: (tx-fed #f) clause-id: (clause-id 1)
       proto: (proto RouterProgressiveCutFailoverProto.))
  => router-progressive-cut-receipt
  (pcf-record-telemetry! 0 1)
  (using (p peer-ep :- weave-peer-handoff-endpoint)
    (using (wn p.worker-node :- weave-worker-node)
      (cond
        ((or (not (string=? wn.weave-tenant-id tenant-id))
             (not (= wn.weave-domain-u64 domain-u64)))
         (make-router-progressive-cut-receipt
           #f 'fail-closed-cross-tenant 'none 'none #f #f 0 0 0 0 0 0 64 64 1.0 0 #f #f #f #f))
        ((and (eq? wn.arch-sort src-arch) (= wn.model-epoch model-epoch)
              (emmu-slab-arena? p.arena) (emuu-canonical-pool? p.canonical-pool))
         (let* ((tpb   (fxmax 1 (model-tokens-per-block src-model)))
                (pkt   (router-build-progressive-cegar-cut-packet
                         src-arena src-seq p.canonical-pool model-epoch: model-epoch
                         plasticity-epoch: plasticity-epoch tokens-per-block: tpb
                         query-l2-norm: q-norm observed-margin: margin
                         require-exact-0ulp?: exact-0ulp? proto: proto))
                (dseq  (emmu-seq-create p.arena (emmu-seq-max-blocks src-seq)))
                (hyd?  (and dseq (%hydrate-progressive-packet! p.arena dseq p.canonical-pool pkt)))
                (ssmb  (if (and hyd? dseq) (%copy-ssm-slot! src-arena src-seq p.arena dseq) 0))
                (_mf   (let ((smf (seq-edvm-manifold src-seq)))
                         (when (and hyd? dseq smf)
                           (attach-edvm-manifold! dseq (edvm-manifold-fork smf)))))
                (lane  (if (epistemic-federation-runtime? tx-fed)
                         (let* ((fw  (epistemic-federation-runtime-firewall tx-fed))
                                (hdr (make-fed-envelope-hdr
                                       +fed-env-magic+ +fed-abi-version+ +fed-sort-isomorphic+
                                       2 +fed-kind-sigma-cut+ 32
                                       (fed-firewall-state-local-merkle fw)
                                       (fed-firewall-state-local-layout fw)
                                       (fed-firewall-state-local-vocab fw) 1 15 #f #t 0 0 1))
                                (pl  (make-u8vector 32 7)))
                           (let-values (((ln _o _f _t _s)
                                         (epistemic-federation-send-envelope! tx-fed wn.worker-id 0 0 hdr pl 0 32)))
                             ln))
                         'in-memory-slab-lane))
                (bit?  (and hyd? dseq (emuu-seqs-bit-identical? src-arena src-seq p.arena dseq)))
                (pwb   (+ (router-progressive-cut-packet-progressive-wire-bytes pkt) ssmb))
                (swb   (+ (router-progressive-cut-packet-split-merkle-full-wire-bytes pkt) ssmb))
                (mwb   (+ (router-progressive-cut-packet-monolithic-wire-bytes pkt) ssmb))
                (gain  (exact->inexact (.call proto shannon-compression-gain (max 1 mwb) (max 1 pwb)))))
           (make-router-progressive-cut-receipt
             (and hyd? (if exact-0ulp? bit? #t))
             (if (fx> (router-progressive-cut-packet-cegar-msb-only-blocks pkt) 0)
               'isomorphic-cegar-progressive-msb 'isomorphic-cegar-exact-0ulp)
             wn.worker-id lane #t #f
             (router-progressive-cut-packet-total-blocks pkt)
             (router-progressive-cut-packet-shared-merkle-blocks pkt)
             (router-progressive-cut-packet-cegar-msb-only-blocks pkt)
             (router-progressive-cut-packet-cegar-lsb-escalated-blocks pkt)
             ssmb pwb swb mwb gain 0 bit? dseq pkt #f)))
        ((and (epistemic-federation-runtime? tx-fed)
              (epistemic-federation-runtime? p.federation-rt)
              p.consumer-model (sgpt-plasticity-runtime? p.consumer-sgpt)
              (edvm-seq-manifold? p.consumer-mf))
         (let* ((iso-v  (edvm-attempt-cross-arch-isomorphic-cut! tx-fed p.federation-rt 'local-worker 0 0 1))
                (iso-b? (not (fed-ingress-verdict-mounted? iso-v)))
                (cart   (edvm-emit-neural-lemma-cartridge!
                          src-model src-seq tx-fed p.federation-rt 'local-worker 0 1 2
                          'progressive-e-univ-lemma '#(1 -1 1 -1 1 -1 1 -1) clause-id 2 7))
                (mrcpt  (edvm-graduate-cartridge-to-peer!
                          p.consumer-model p.consumer-mf p.consumer-sgpt p.federation-rt cart 'local-worker))
                (ok?    (and iso-b? (graduated-peer-mount-receipt-mounted-zero-gpu? mrcpt)))
                (phys   (fxmax 64 (emitted-lemma-cartridge-frame-bytes cart)))
                (mono   (fxmax phys (* (fxmax 1 (emmu-seq-block-count src-seq))
                                       (emmu-slab-arena-bytes-per-block src-arena))))
                (gain   (exact->inexact (.call proto shannon-compression-gain mono phys))))
           (when ok? (pcf-record-telemetry! 3 1))
           (make-router-progressive-cut-receipt
             ok? 'heterogeneous-e-univ-cartridge-zero-wave wn.worker-id 'primary-ring
             #t iso-b? 0 0 0 0 0 phys mono mono gain 0 #f #f #f mrcpt)))
        (else
         (make-router-progressive-cut-receipt
           #f 'fail-closed-incompatible-endpoint wn.worker-id 'none #t #t 0 0 0 0 0 0 64 64 1.0 0 #f #f #f #f))))))
