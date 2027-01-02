;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/weave-fabric/objects
;;; Module:    Router.weave-fabric (Top-Level WEAVE Cluster & Zero-Trust Affinity Router)
;;;
;;; Macro-Cluster & WEAVE Zero-Trust Epistemic Affinity Router surpassing `vllm-router`:
;;;   1. Strict WEAVE Tenant + Cryptographic Domain + Model-Epoch Isolation (`0` cross-tenant leaks),
;;;   2. Non-Prefix `EMUU-KV` `Split-Merkle` `Super32` Block Reuse vs `vllm-router` 1D Prefix LCP,
;;;   3. Joint Physical Shannon Cost over KV Delta + Endogenous MoE Expert Affinity + 256-Bit
;;;      Spectral Neighborhood + Heterogeneous `Two-Sort` (`E_iso` vs `E_univ`) Fallback (< 400 LOC).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/router/endogenous-substrate/objects
        "./types.ss")

(export
  (import: "./types.ss")
  WeaveFabricRouterProto.
  default-weave-fabric-router-telemetry-sink
  weave-fabric-router-metrics
  reset-weave-fabric-router-metrics!
  weave-1d-prefix-lcp-blocks
  weave-split-merkle-reused-blocks
  weave-route-cluster-request!
  weave-recertify-fabric-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (WeaveFabricRouterProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                    'router-weave-zero-trust-shannon-affinity-fabric
  implementation-name:             'split-merkle-spectral-expert-two-sort-weave-router
  zero-ulp-exact?:                 #t
  default-super32-block-bytes:     16384
  default-expert-reload-bytes:     65536
  default-e-univ-cartridge-bytes:  2048
  default-queue-slo-penalty-bytes: 24576
  default-spectral-match-pct:      35
  proof-full-mask:                 #b11111
  proof-weave-touch:               #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype WeaveFabricRouterProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-super32-block-bytes) :fixnum) 0)
           (fx> (:- (.@ m default-expert-reload-bytes) :fixnum) 0)
           (fx<= (:- (.@ m default-e-univ-cartridge-bytes) :fixnum) 2048)))
    (.defmethod (engine-capabilities (m (prototype WeaveFabricRouterProto.)))
      (qualifier (policy-append))
      '(weave-zero-trust-tenant-and-domain-isolation
        nonprefix-split-merkle-super32-affinity-routing
        endogenous-moe-expert-and-spectral-neighborhood-co-routing
        heterogeneous-two-sort-e-iso-failclosed-e-univ-fallback))))

(force-object WeaveFabricRouterProto.)

(def +weave-tel-slots+
  '((requests-routed . 0) (e-iso-homogeneous-routes . 1) (e-univ-heterogeneous-routes . 2)
    (cross-tenant-rejections . 3) (cross-arch-e-iso-rejections . 4)
    (split-merkle-blocks-saved . 5) (expert-reloads-avoided . 6) (selective-policy-recerts . 7)))

(def default-weave-fabric-router-telemetry-sink
  (make-still-telemetry-sink
    8 '(wv-requests-routed wv-e-iso-routes wv-e-univ-routes wv-cross-tenant-rejects
        wv-cross-arch-rejects wv-split-merkle-saved wv-expert-reloads-saved wv-selective-recerts)))

(def (%wv-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-weave-fabric-router-telemetry-sink slot delta))
  (void))

(def (%wv-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-weave-fabric-router-telemetry-sink slot))) s))

(def (reset-weave-fabric-router-metrics!) => :void
  (telemetry-sink-reset! default-weave-fabric-router-telemetry-sink) (void))

(def (weave-fabric-router-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%wv-tel-ref (cdr kv)))) +weave-tel-slots+))

;; What mainstream `vllm-router` 1D Radix Prefix Routing sees: ONLY contiguous prefix match!
(def (weave-1d-prefix-lcp-blocks (req-blks : :list) (worker-prefix-blks : :list)) => :fixnum
  (let lp ((a req-blks) (b worker-prefix-blks) (n 0))
    (if (or (null? a) (null? b) (not (equal? (car a) (car b))))
      n
      (lp (cdr a) (cdr b) (fx+ n 1)))))

;; What Kontinuum `EMUU-KV` `Split-Merkle` Routing sees: order-independent content-addressed `Super32` DAG!
(def (weave-split-merkle-reused-blocks (req-blks : :list) (worker-cached-blks : :list)) => :fixnum
  (let lp ((xs req-blks) (n 0))
    (if (null? xs)
      n
      (lp (cdr xs) (if (member (car xs) worker-cached-blks) (fx+ n 1) n)))))

(def (%count-expert-affinity (req-by-lyr : :vector) (wrk-by-lyr : :vector))
  (let ((nl (vector-length req-by-lyr))
        (wl (vector-length wrk-by-lyr)))
    (let llp ((l 0) (hits 0) (misses 0))
      (if (fx>= l nl)
        (values hits misses)
        (let ((res (if (fx< l wl) (vector-ref wrk-by-lyr l) '())))
          (let elp ((es (vector-ref req-by-lyr l)) (h hits) (m misses))
            (if (null? es)
              (llp (fx+ l 1) h m)
              (if (memv (car es) res)
                (elp (cdr es) (fx+ h 1) m)
                (elp (cdr es) h (fx+ m 1))))))))))

(def (%attest-weave-decision (req-id : :string) (wid : :symbol) (dom : :integer) (cost : :integer)) => :integer
  (let* ((s   (string-append req-id "|" (symbol->string wid)))
         (len (string-length s)))
    (let lp ((i 0) (h (bitwise-and (bitwise-xor 14695981039346656037 dom cost) #xFFFFFFFFFFFFFFFF)))
      (if (fx>= i len)
        h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i))) 1099511628211)
                         #xFFFFFFFFFFFFFFFF))))))

(def (weave-route-cluster-request!
       (req : weave-routing-request)
       (workers : :list)
       proto: (proto WeaveFabricRouterProto.))
  => weave-route-decision
  (using (rq req :- weave-routing-request)
    (%wv-tel! 0 1)
    (let* ((blk-b   (:- (.@ proto default-super32-block-bytes) :fixnum))
           (exp-b   (:- (.@ proto default-expert-reload-bytes) :fixnum))
           (cart-b  (:- (.@ proto default-e-univ-cartridge-bytes) :fixnum))
           (qpen-b  (:- (.@ proto default-queue-slo-penalty-bytes) :fixnum))
           (mpct    (:- (.@ proto default-spectral-match-pct) :fixnum))
           (tot-blk (length rq.split-merkle-blks))
           (tot-exp (let lp ((l 0) (s 0))
                      (if (fx>= l (vector-length rq.inferred-experts-by-lyr)) s
                        (lp (fx+ l 1) (fx+ s (length (vector-ref rq.inferred-experts-by-lyr l)))))))
           (ct-rej  0)
           (ca-rej  0)
           (best-w  #f)
           (best-sort 'fail-closed-no-admissible-worker)
           (best-cost -1)
           (best-sm-reused 0)
           (best-ehits 0)
           (best-emiss 0)
           (best-sdist 256)
           ;; Best 1D prefix baseline across same-tenant homogeneous workers (what `vllm-router` incurs!)
           (vllm-best-lcp 0))
      (for-each
        (lambda (w-raw)
          (let ((w (:- w-raw weave-worker-node)))
            (using (wn w :- weave-worker-node)
              (cond
                ;; Gate 1: Strict WEAVE Tenant + Cryptographic Domain + Model-Epoch Firewall
                ((or (not (string=? wn.weave-tenant-id rq.weave-tenant-id))
                     (not (= wn.weave-domain-u64 rq.weave-domain-u64))
                     (not (fx= wn.model-epoch rq.model-epoch)))
                 (set! ct-rej (fx+ ct-rej 1)))
                ;; Gate 2: Queue SLO Admission Ceiling
                ((fx>= wn.inflight-queue-depth wn.max-slo-queue-depth)
                 (void))
                ;; Gate 3: Homogeneous `E_iso` vs Heterogeneous `E_univ` Two-Sort Gate
                ((not (eq? wn.arch-sort rq.source-arch-sort))
                 (set! ca-rej (fx+ ca-rej 1))
                 (when (and rq.allow-e-univ-fallback? wn.supports-e-univ?)
                   (let-values (((ehits emiss) (%count-expert-affinity rq.inferred-experts-by-lyr wn.resident-experts-by-lyr)))
                     (let* ((sdist (router-spectral-sig256-hamming rq.intent-spectral-sig256 wn.resident-spectral-sig256))
                            (sbonus (if (router-spectral-neighborhood-match? sdist 128 mpct) (fxquotient exp-b 2) 0))
                            (cost  (max cart-b (- (+ cart-b (* emiss exp-b) (* wn.inflight-queue-depth qpen-b)) sbonus))))
                       (when (or (not best-w) (< cost best-cost)
                                 (and (= cost best-cost) (fx< sdist best-sdist)))
                         (set! best-w wn) (set! best-sort 'e-univ-lemma-cartridge)
                         (set! best-cost cost) (set! best-sm-reused 0)
                         (set! best-ehits ehits) (set! best-emiss emiss) (set! best-sdist sdist))))))
                (else
                 (let ((lcp (weave-1d-prefix-lcp-blocks rq.split-merkle-blks wn.prefix-ordered-blks))
                       (smr (weave-split-merkle-reused-blocks rq.split-merkle-blks wn.cached-split-merkle-blks)))
                   (when (fx> lcp vllm-best-lcp) (set! vllm-best-lcp lcp))
                   (let-values (((ehits emiss) (%count-expert-affinity rq.inferred-experts-by-lyr wn.resident-experts-by-lyr)))
                     (let* ((delta-b (fxmax 0 (fx- tot-blk smr)))
                            (sdist   (router-spectral-sig256-hamming rq.intent-spectral-sig256 wn.resident-spectral-sig256))
                            (sbonus  (if (router-spectral-neighborhood-match? sdist 128 mpct) (fxquotient exp-b 2) 0))
                            (cost    (max 64 (- (+ (* delta-b blk-b) (* emiss exp-b) (* wn.inflight-queue-depth qpen-b))
                                                sbonus))))
                       (when (or (not best-w) (< cost best-cost)
                                 (and (= cost best-cost) (fx< sdist best-sdist)))
                         (set! best-w wn) (set! best-sort 'e-iso-split-merkle)
                         (set! best-cost cost) (set! best-sm-reused smr)
                         (set! best-ehits ehits) (set! best-emiss emiss) (set! best-sdist sdist))))))))))
        workers)
      (%wv-tel! 3 ct-rej)
      (%wv-tel! 4 ca-rej)
      (if (not best-w)
        (make-weave-route-decision
          #f 'none 'fail-closed-no-admissible-worker #t ct-rej ca-rej
          0 tot-blk 0 0 tot-exp 0 0 1.0 0)
        (let* ((wid    (weave-worker-node-worker-id best-w))
               (delta  (if (eq? best-sort 'e-iso-split-merkle) (fxmax 0 (fx- tot-blk best-sm-reused)) 0))
               ;; `vllm-router` baseline: pays `(tot_blk - vllm_best_lcp) * blk_b + tot_exp * exp_b` (blind to internal MoE residency!)
               (vllm-b (max 64 (+ (* (fxmax 0 (fx- tot-blk vllm-best-lcp)) blk-b)
                                  (* tot-exp exp-b))))
               (gain   (fl/ (exact->inexact vllm-b) (exact->inexact (max 1 best-cost))))
               (att    (%attest-weave-decision rq.request-id wid rq.weave-domain-u64 best-cost)))
          (if (eq? best-sort 'e-iso-split-merkle) (%wv-tel! 1 1) (%wv-tel! 2 1))
          (%wv-tel! 5 best-sm-reused)
          (%wv-tel! 6 best-ehits)
          (make-weave-route-decision
            #t wid best-sort #t ct-rej ca-rej
            best-sm-reused delta vllm-best-lcp best-ehits best-emiss
            best-cost vllm-b gain att))))))

(def (weave-recertify-fabric-policy!
       (obl-table-5 : :t) (new-cartridge-cap-bytes : :fixnum)
       (proto WeaveFabricRouterProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-weave-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (valid?  (and (fx> new-cartridge-cap-bytes 0) (fx<= new-cartridge-cap-bytes 2048)))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if valid? pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%wv-tel! 7 1))
    (values ok? pend-m cert)))
