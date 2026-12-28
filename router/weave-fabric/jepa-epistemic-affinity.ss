;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity
;;; Module:    Router.weave-fabric (Direct Consumer of `Runtime.Jepa`)
;;;
;;; Beyond-Prefix, Beyond-Exact-Block `JEPA` Pyramidal `FWHT` Bounding-Box
;;; Landmark & AGM `DRed` Epoch-Fenced `WEAVE` Cluster Router (`< 400` LOC,
;;; zero C/FFI, zero OS mutexes):
;;;   1. Closed-World Refuted-Premise Ingress Short-Circuit (`0` wire bytes, `0` queue),
;;;   2. Strict `WEAVE` Tenant + Domain + Model-Epoch + Monotonic `DRed` Epoch Firewall
;;;      (`0` cross-tenant leaks, `0` stale `DRed`-epoch zombie routes),
;;;   3. Paraphrase-Aware `JEPA` Pyramidal Landmark + Calibrated Cone Affinity strictly
;;;      dominating both `vllm-router` 1D LCP and landmark-blind `Split-Merkle`,
;;;   4. Heterogeneous `E_iso` Fail-Closed / `E_univ` `64B` Capsule Fallback.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope
                 EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/router/endogenous-substrate/objects
        "./types.ss"
        "./objects.ss")

(export
  WeaveJepaEpistemicAffinityProto.
  weave-jepa-epistemic-metrics
  reset-weave-jepa-epistemic-metrics!
  (struct-out weave-jepa-routing-request)
  (struct-out weave-jepa-epistemic-worker)
  (struct-out weave-jepa-route-decision)
  weave-route-jepa-epistemic-request!
  weave-recertify-jepa-epistemic-affinity-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (WeaveJepaEpistemicAffinityProto. self
        [JepaClosedLoopEpochContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                    'router-weave-jepa-pyramidal-landmark-and-dred-epoch
  implementation-name:             'direct-jepa-fwht-landmark-dred-fenced-weave-router
  zero-ulp-exact?:                 #t
  default-super32-block-bytes:     16384
  default-expert-reload-bytes:     65536
  default-e-univ-cartridge-bytes:  2048
  default-queue-slo-penalty-bytes: 24576
  default-spectral-match-pct:      35
  default-blocks-per-landmark:     4
  proof-full-mask:                 #b11111
  proof-closed-loop-touch:         #b00100)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype WeaveJepaEpistemicAffinityProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (jepa-closed-loop-epoch-contract-valid? m)
           (fx> (:- (.@ m default-super32-block-bytes) :fixnum) 0)
           (fx<= (:- (.@ m default-e-univ-cartridge-bytes) :fixnum) 2048)))
    (.defmethod (engine-capabilities (m (prototype WeaveJepaEpistemicAffinityProto.)))
      (qualifier (policy-append))
      '(closed-world-refuted-premise-zero-wire-ingress-rejection
        monotonic-agm-dred-epoch-zero-stale-worker-firewall
        beyond-exact-block-jepa-pyramidal-fwht-landmark-affinity
        calibrated-jepa-cone-warm-cluster-co-routing))))

(force-object WeaveJepaEpistemicAffinityProto.)

(def +wje-tel-slots+
  '((requests-evaluated . 0) (premise-refuted-rejects . 1) (stale-dred-rejects . 2)
    (cross-tenant-rejects . 3) (pyramidal-landmark-routes . 4)
    (e-univ-fallback-routes . 5) (selective-policy-recerts . 6)))

(def %wje-still-sink
  (make-still-telemetry-sink
    7 '(wje-reqs wje-prem-rej wje-dred-rej wje-tenant-rej
        wje-landmark-routes wje-euniv-routes wje-recerts)))

(def (%wje-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 7) (fx> delta 0))
    (telemetry-sink-record-slot! %wje-still-sink slot delta))
  (void))

(def (%wje-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %wje-still-sink slot))) s))

(def (reset-weave-jepa-epistemic-metrics!) => :void
  (telemetry-sink-reset! %wje-still-sink) (void))

(def (weave-jepa-epistemic-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%wje-tel-ref (cdr kv)))) +wje-tel-slots+))

(defstruct weave-jepa-routing-request
  ((base-request          : weave-routing-request)
   (query-latent          : :f32vector)
   (premise-refuted?      : :boolean)
   (landmark-radius-milli : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/router#weave-jepa-routing-request)

(defstruct weave-jepa-epistemic-worker
  ((worker-node     : weave-worker-node)
   (epistemic-state : jepa-worker-epistemic-state))
  transparent: #t final: #t id: tao3k/kontinuum/router#weave-jepa-epistemic-worker)

(defstruct weave-jepa-route-decision
  ((admitted?                    : :boolean)
   (selected-worker-id           : :symbol)
   (transport-sort               : :symbol)
   (premise-short-circuited?     : :boolean)
   (cross-tenant-rejected        : :fixnum)
   (stale-dred-rejected          : :fixnum)
   (cross-arch-e-iso-rejected    : :fixnum)
   (reused-split-merkle-blocks   : :fixnum)
   (reused-landmark-blocks       : :fixnum)
   (matched-landmark-id          : :t)
   (cone-warm-bonus-bytes        : :fixnum)
   (weave-epistemic-cost-bytes   : :integer)
   (block-blind-cost-bytes       : :integer)
   (vllm-1d-baseline-bytes       : :integer)
   (gain-vs-block-blind          : :flonum)
   (gain-vs-vllm-1d              : :flonum)
   (envelope-attest-fnv64        : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/router#weave-jepa-route-decision)

(def (%count-exp-aff (req-by-lyr : :vector) (wrk-by-lyr : :vector))
  (let ((nl (vector-length req-by-lyr)) (wl (vector-length wrk-by-lyr)))
    (let llp ((l 0) (hits 0) (misses 0))
      (if (fx>= l nl) (values hits misses)
        (let ((res (if (fx< l wl) (vector-ref wrk-by-lyr l) '())))
          (let elp ((es (vector-ref req-by-lyr l)) (h hits) (m misses))
            (if (null? es) (llp (fx+ l 1) h m)
              (if (memv (car es) res) (elp (cdr es) (fx+ h 1) m) (elp (cdr es) h (fx+ m 1))))))))))

(def (%attest-jepa-route (req-id : :string) (wid : :symbol) (dom : :integer) (ep : :fixnum) (cost : :integer)) => :integer
  (let* ((s (string-append req-id "|" (symbol->string wid))) (len (string-length s)))
    (let lp ((i 0) (h (bitwise-and (bitwise-xor 14695981039346656037 dom ep cost) #xFFFFFFFFFFFFFFFF)))
      (if (fx>= i len) h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i))) 1099511628211)
                         #xFFFFFFFFFFFFFFFF))))))

(def (weave-route-jepa-epistemic-request!
       (jreq : weave-jepa-routing-request)
       (ep-workers : :list)
       (jrt : jepa-world-runtime)
       (fence : jepa-causal-epoch-fence)
       proto: (proto WeaveJepaEpistemicAffinityProto.))
  => weave-jepa-route-decision
  (%wje-tel! 0 1)
  (using (jr jreq :- weave-jepa-routing-request)
    (using (rq jr.base-request :- weave-routing-request)
      (if jr.premise-refuted?
        (begin
          (%wje-tel! 1 1)
          (make-weave-jepa-route-decision
            #f 'none 'fail-closed-premise-refuted #t 0 0 0 0 0 #f 0 0 0 0 1.0 1.0 0))
        (let* ((blk-b   (:- (.@ proto default-super32-block-bytes) :fixnum))
               (exp-b   (:- (.@ proto default-expert-reload-bytes) :fixnum))
               (cart-b  (:- (.@ proto default-e-univ-cartridge-bytes) :fixnum))
               (qpen-b  (:- (.@ proto default-queue-slo-penalty-bytes) :fixnum))
               (mpct    (:- (.@ proto default-spectral-match-pct) :fixnum))
               (bph     (:- (.@ proto default-blocks-per-landmark) :fixnum))
               (rad     (if (fx> jr.landmark-radius-milli 0)
                          jr.landmark-radius-milli
                          (:- (.@ proto default-landmark-box-radius) :fixnum)))
               (tot-blk (length rq.split-merkle-blks))
               (tot-exp (let lp ((l 0) (s 0))
                          (if (fx>= l (vector-length rq.inferred-experts-by-lyr)) s
                            (lp (fx+ l 1) (fx+ s (length (vector-ref rq.inferred-experts-by-lyr l)))))))
               (ct-rej  0) (dred-rej 0) (ca-rej 0)
               (best-w  #f) (best-sort 'fail-closed-no-admissible-worker)
               (best-cost -1) (best-sm 0) (best-lm-b 0) (best-lm-id #f) (best-cone-b 0)
               (best-block-blind -1) (vllm-best-lcp 0))
          (for-each
            (lambda (ew-raw)
              (let ((ew (:- ew-raw weave-jepa-epistemic-worker)))
                (using (wn (weave-jepa-epistemic-worker-worker-node ew) :- weave-worker-node)
                  (let ((ws (weave-jepa-epistemic-worker-epistemic-state ew)))
                    (cond
                      ;; Gate 1: Strict WEAVE Tenant + Domain + Model-Epoch Firewall
                      ((or (not (string=? wn.weave-tenant-id rq.weave-tenant-id))
                           (not (= wn.weave-domain-u64 rq.weave-domain-u64))
                           (not (fx= wn.model-epoch rq.model-epoch)))
                       (set! ct-rej (fx+ ct-rej 1)))
                      ;; Gate 2: Strict Monotonic AGM `DRed` Epoch Watermark Firewall (`0` Zombies!)
                      ((not (jepa-epoch-fence-worker-fresh? fence ws))
                       (set! dred-rej (fx+ dred-rej 1)))
                      ;; Gate 3: Queue SLO Ceiling
                      ((fx>= wn.inflight-queue-depth wn.max-slo-queue-depth)
                       (void))
                      ;; Gate 4a: Heterogeneous `E_univ` `64B` Capsule Fallback
                      ((not (eq? wn.arch-sort rq.source-arch-sort))
                       (set! ca-rej (fx+ ca-rej 1))
                       (when (and rq.allow-e-univ-fallback? wn.supports-e-univ?)
                         (let* ((sc    (jepa-score-worker-pyramidal-landmark-affinity
                                         jrt jr.query-latent fence ws radius-milli: rad blocks-per-hit: bph))
                                (cb    (jepa-landmark-affinity-score-cone-warm-bonus-bytes sc))
                                (lm-id (jepa-landmark-affinity-score-matched-landmark-id sc)))
                           (let-values (((_eh emiss) (%count-exp-aff rq.inferred-experts-by-lyr wn.resident-experts-by-lyr)))
                             (let ((cost (max cart-b (- (+ cart-b (* emiss exp-b) (* wn.inflight-queue-depth qpen-b)) cb))))
                               (when (or (not best-w) (< cost best-cost))
                                 (set! best-w wn) (set! best-sort 'e-univ-jepa-capsule)
                                 (set! best-cost cost) (set! best-sm 0) (set! best-lm-b 0)
                                 (set! best-lm-id lm-id) (set! best-cone-b cb)))))))
                      ;; Gate 4b: Homogeneous `E_iso` Split-Merkle + Beyond-Exact-Block `JEPA` Landmark Affinity
                      (else
                       (let* ((lcp   (weave-1d-prefix-lcp-blocks rq.split-merkle-blks wn.prefix-ordered-blks))
                              (smr   (weave-split-merkle-reused-blocks rq.split-merkle-blks wn.cached-split-merkle-blks))
                              (sc    (jepa-score-worker-pyramidal-landmark-affinity
                                       jrt jr.query-latent fence ws radius-milli: rad blocks-per-hit: bph))
                              (lmb   (jepa-landmark-affinity-score-reusable-landmark-blocks sc))
                              (lm-id (jepa-landmark-affinity-score-matched-landmark-id sc))
                              (cb    (jepa-landmark-affinity-score-cone-warm-bonus-bytes sc))
                              (eff-r (fxmin tot-blk (fx+ smr lmb))))
                         (when (fx> lcp vllm-best-lcp) (set! vllm-best-lcp lcp))
                         (let-values (((_eh emiss) (%count-exp-aff rq.inferred-experts-by-lyr wn.resident-experts-by-lyr)))
                           (let* ((sdist  (router-spectral-sig256-hamming rq.intent-spectral-sig256 wn.resident-spectral-sig256))
                                  (sbonus (if (router-spectral-neighborhood-match? sdist 128 mpct) (fxquotient exp-b 2) 0))
                                  (bb-c   (max 64 (- (+ (* (fxmax 0 (fx- tot-blk smr)) blk-b)
                                                        (* emiss exp-b) (* wn.inflight-queue-depth qpen-b))
                                                     sbonus)))
                                  (ep-c   (max 64 (- (+ (* (fxmax 0 (fx- tot-blk eff-r)) blk-b)
                                                        (* emiss exp-b) (* wn.inflight-queue-depth qpen-b))
                                                     (+ sbonus cb)))))
                             (when (or (< best-block-blind 0) (< bb-c best-block-blind))
                               (set! best-block-blind bb-c))
                             (when (or (not best-w) (< ep-c best-cost))
                               (set! best-w wn)
                               (set! best-sort (if (fx> lmb 0) 'e-iso-jepa-pyramidal-landmark 'e-iso-split-merkle))
                               (set! best-cost ep-c) (set! best-sm smr) (set! best-lm-b lmb)
                               (set! best-lm-id lm-id) (set! best-cone-b cb)))))))))))
            ep-workers)
          (%wje-tel! 2 dred-rej)
          (%wje-tel! 3 ct-rej)
          (if (not best-w)
            (make-weave-jepa-route-decision
              #f 'none 'fail-closed-no-admissible-worker #f ct-rej dred-rej ca-rej
              0 0 #f 0 0 0 0 1.0 1.0 0)
            (let* ((wid    (weave-worker-node-worker-id best-w))
                   (vllm-b (max 64 (+ (* (fxmax 0 (fx- tot-blk vllm-best-lcp)) blk-b) (* tot-exp exp-b))))
                   (bb-ref (if (> best-block-blind 0) best-block-blind vllm-b))
                   (g-bb   (fl/ (exact->inexact bb-ref) (exact->inexact (max 1 best-cost))))
                   (g-vllm (fl/ (exact->inexact vllm-b) (exact->inexact (max 1 best-cost))))
                   (att    (%attest-jepa-route rq.request-id wid rq.weave-domain-u64
                                               (jepa-causal-epoch-fence-dred-epoch fence) best-cost)))
              (cond
                ((eq? best-sort 'e-iso-jepa-pyramidal-landmark) (%wje-tel! 4 1))
                ((eq? best-sort 'e-univ-jepa-capsule) (%wje-tel! 5 1)))
              (make-weave-jepa-route-decision
                #t wid best-sort #f ct-rej dred-rej ca-rej
                best-sm best-lm-b best-lm-id best-cone-b best-cost bb-ref vllm-b g-bb g-vllm att))))))))

(def (weave-recertify-jepa-epistemic-affinity-policy!
       (obl-table-5 : :t)
       (new-landmark-radius-milli : :fixnum)
       (proto WeaveJepaEpistemicAffinityProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-closed-loop-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (valid?  (and (fx> new-landmark-radius-milli 0) (fx<= new-landmark-radius-milli 2000)))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if valid? pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%wje-tel! 6 1))
    (values ok? pend-m cert)))
