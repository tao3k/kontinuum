;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/federated-counter-gossip/objects
;;; Module:    Router.federated-counter-gossip
;;;
;;; Honest Cross-Peer Worst-Case Tail 4D Pareto Cost Envelope Synthesis,
;;; Cluster-Quiescent `LeanPoo.FFI` `S-Tile-Lang` Super-Wave Promotion,
;;; Coupled `Kernel.bitplane-dma` (`+super32-scatter-gather`) `256B` Sealed
;;; Scatter-Gather Dispatch (via `prefix-in`), and `1/5` `LeanPoo` Selective
;;; Policy Recertification (`< 400 LOC`, zero C/FFI, zero OS mutexes).

(import :std/sync/atomic
        (only-in :clan/poo/object .@ object?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma kbdma.)
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/quiescent-superwave/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        "./types.ss"
        "./counter-gossip-ops.ss")

(export
  (import: "./types.ss")
  (import: "./counter-gossip-ops.ss")
  router-aggregate-honest-federated-cost-vector
  router-step-federated-counter-pareto-and-bitplane-dma!
  router-recertify-federated-counter-gossip-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%active-champ-name (coord : router-quiescent-superwave-coordinator)
                         (op-nm : :symbol) (bk-nm : :symbol)) => :symbol
  (let ((art (dispatcher-active-champion
               (router-quiescent-superwave-coordinator-champion-dispatcher coord)
               op-nm bk-nm)))
    (if (object? art) (.@ art proto-name) 'baseline-incumbent)))

(def (router-aggregate-honest-federated-cost-vector
       (hub : router-federated-counter-hub)
       min-honest-peers: (min-peers-opt #f))
  (using (h hub :- router-federated-counter-hub)
    (let* ((xs    (atomic-box-ref h.peer-samples-box (memory-order acquire)))
           (min-p (if (fixnum? min-peers-opt)
                    (fxmax 1 min-peers-opt)
                    (:- (.@ h.proto default-min-honest-peers) :fixnum))))
      (if (fx< (length xs) min-p)
        (values #f (length xs))
        (let lp ((ys xs) (mw 0) (md 0) (me 0) (mr 0))
          (if (null? ys)
            (values (make-evolution-cost-vector #t mw md me mr) (length xs))
            (let ((s (:- (car ys) :vector)))
              (lp (cdr ys)
                  (fxmax mw (vector-ref s 2))
                  (fxmax md (vector-ref s 3))
                  (fxmax me (vector-ref s 4))
                  (fxmax mr (vector-ref s 5))))))))))

(def (%default-dma-pages)
  (list (kbdma.make-page-request 0 #t #f 512 512 #t 0)
        (kbdma.make-page-request 2 #f #t 512 512 #t 1024)
        (kbdma.make-page-request 5 #f #f 512 512 #t 2048)
        (kbdma.make-page-request 9 #f #f 512 512 #f 3072)))

(def (router-step-federated-counter-pareto-and-bitplane-dma!
       (coord : router-quiescent-superwave-coordinator)
       (hub : router-federated-counter-hub)
       (operator-name : :symbol)
       (backend : :symbol)
       candidate-spec:         (spec-opt #f)
       candidate-artifact:     (art-opt #f)
       canonical-recipe:       (recipe : :string := "")
       claimed-digest:         (digest : :string := "")
       proof-marshaled-bytes:  (marshaled-bytes : :fixnum := 0)
       dma-backend:            (dma-bk : :symbol := 'metal)
       dred-epoch:             (dred-epoch : :fixnum := 1)
       plasticity-epoch:       (plasticity-epoch : :fixnum := 1)
       active-m-rows:          (active-m-rows : :fixnum := 8)
       total-context-pages:    (total-pages : :fixnum := 16)
       require-exact-0ulp?:    (exact-0ulp? : :boolean := #f)
       page-requests:          (page-reqs-opt #f)
       inject-parity-failure?: (inject-parity-fail? : :boolean := #f))
  => router-federated-pareto-and-dma-receipt
  (using (h hub :- router-federated-counter-hub)
    (let* ((reqs (if (and (list? page-reqs-opt) (pair? page-reqs-opt))
                   page-reqs-opt
                   (%default-dma-pages)))
           (wdom (fxmax 1 (bitwise-and h.weave-domain-u64 #x3FFFFFFF)))
           (pk   (kbdma.pack-scatter-gather-descriptor!
                   h.command-ring dma-bk wdom dred-epoch plasticity-epoch
                   active-m-rows reqs
                   total-context-pages: total-pages
                   require-exact-0ulp?: exact-0ulp?))
           (dok? (kbdma.super32-sealed-dma-pack-admitted? pk))
           (sok? (and dok? (kbdma.verify-sealed-dma-pack pk h.command-ring wdom dred-epoch))))
      (when dok? (fcg-record-telemetry! 6 1))
      (let-values (((cvec n-honest) (router-aggregate-honest-federated-cost-vector hub)))
        (let* ((gov     (router-quiescent-superwave-coordinator-pareto-governor coord))
               (env     (open-pareto-governor-envelope gov))
               (slo-cap (evolution-envelope-slo-cap-us env)))
          (cond
            (inject-parity-fail?
             (let* ((cb (router-record-superwave-silicon-telemetry!
                          coord operator-name backend 1200.0
                          parity-ok?: #f nan-inf-count: 1
                          tail-latency-us: 1200.0 max-tail-jitter-ratio: 1.0))
                    (tr? (let ((p (assq 'tripped? cb))) (and p (cdr p) #t))))
               (when tr? (fcg-record-telemetry! 5 1))
               (make-router-federated-pareto-and-dma-receipt
                 #f 'federated-circuit-breaker-quarantine n-honest 0 0 0 0
                 #f #f tr? tr? (%active-champ-name coord operator-name backend)
                 (superwave-dispatch-cache-generation)
                 dok? sok? (kbdma.super32-sealed-dma-pack-descriptor-bytes pk)
                 (kbdma.super32-sealed-dma-pack-scatter-gather-dma-bytes pk)
                 (kbdma.super32-sealed-dma-pack-dense-full-dma-bytes pk)
                 (kbdma.super32-sealed-dma-pack-dma-shannon-gain pk)
                 (kbdma.super32-sealed-dma-pack-compute-wave-path pk) 0 0)))
            ((not cvec)
             (make-router-federated-pareto-and-dma-receipt
               #f 'insufficient-honest-federated-peers n-honest 0 0 0 0
               #f #f #f #f (%active-champ-name coord operator-name backend)
               (superwave-dispatch-cache-generation)
               dok? sok? (kbdma.super32-sealed-dma-pack-descriptor-bytes pk)
               (kbdma.super32-sealed-dma-pack-scatter-gather-dma-bytes pk)
               (kbdma.super32-sealed-dma-pack-dense-full-dma-bytes pk)
               (kbdma.super32-sealed-dma-pack-dma-shannon-gain pk)
               (kbdma.super32-sealed-dma-pack-compute-wave-path pk) 0 0))
            (else
             (let ((ww (evolution-cost-vector-tail-wait-us cvec))
                   (wd (evolution-cost-vector-dram-bytes cvec))
                   (we (evolution-cost-vector-energy-uj cvec))
                   (wr (evolution-cost-vector-risk-mnats cvec)))
               (if (fx> ww slo-cap)
                 (let* ((cb (router-record-superwave-silicon-telemetry!
                              coord operator-name backend (exact->inexact ww)
                              parity-ok?: #t nan-inf-count: 0
                              tail-latency-us: (exact->inexact ww) max-tail-jitter-ratio: 1.0))
                        (tr? (let ((p (assq 'tripped? cb))) (and p (cdr p) #t))))
                   (when tr? (fcg-record-telemetry! 5 1))
                   (make-router-federated-pareto-and-dma-receipt
                     #f 'federated-tail-slo-circuit-breaker n-honest ww wd we wr
                     #f #f tr? tr? (%active-champ-name coord operator-name backend)
                     (superwave-dispatch-cache-generation)
                     dok? sok? (kbdma.super32-sealed-dma-pack-descriptor-bytes pk)
                     (kbdma.super32-sealed-dma-pack-scatter-gather-dma-bytes pk)
                     (kbdma.super32-sealed-dma-pack-dense-full-dma-bytes pk)
                     (kbdma.super32-sealed-dma-pack-dma-shannon-gain pk)
                     (kbdma.super32-sealed-dma-pack-compute-wave-path pk) 0 0))
                 (if (or (not spec-opt) (not art-opt))
                   (make-router-federated-pareto-and-dma-receipt
                     (and dok? sok?) 'federated-envelope-healthy-hold n-honest ww wd we wr
                     #f #f #f #f (%active-champ-name coord operator-name backend)
                     (superwave-dispatch-cache-generation)
                     dok? sok? (kbdma.super32-sealed-dma-pack-descriptor-bytes pk)
                     (kbdma.super32-sealed-dma-pack-scatter-gather-dma-bytes pk)
                     (kbdma.super32-sealed-dma-pack-dense-full-dma-bytes pk)
                     (kbdma.super32-sealed-dma-pack-dma-shannon-gain pk)
                     (kbdma.super32-sealed-dma-pack-compute-wave-path pk) 0 0)
                   (let* ((ev   (router-propose-pareto-champion-hotbind!
                                  coord spec-opt art-opt cvec recipe digest
                                  touched-mask: #b00010 discharged-mask: #b00010
                                  proof-marshaled-bytes: marshaled-bytes))
                          (adm? (and (router-champion-evolution-receipt-admitted? ev) dok? sok?))
                          (stg? (router-champion-evolution-receipt-staged-for-quiescence? ev))
                          (com? (router-champion-evolution-receipt-committed-now? ev))
                          (rsn  (router-champion-evolution-receipt-reason ev)))
                     (when adm? (fcg-record-telemetry! 4 1))
                     (make-router-federated-pareto-and-dma-receipt
                       adm?
                       (cond (stg? 'staged-zero-tear-federated-champion)
                             (com? 'promoted-quiescent-federated-champion)
                             (else rsn))
                       n-honest ww wd we wr stg? com? #f (eq? rsn 'champion-quarantined)
                       (%active-champ-name coord operator-name backend)
                       (router-champion-evolution-receipt-superwave-cache-generation ev)
                       dok? sok? (kbdma.super32-sealed-dma-pack-descriptor-bytes pk)
                       (kbdma.super32-sealed-dma-pack-scatter-gather-dma-bytes pk)
                       (kbdma.super32-sealed-dma-pack-dense-full-dma-bytes pk)
                       (kbdma.super32-sealed-dma-pack-dma-shannon-gain pk)
                       (kbdma.super32-sealed-dma-pack-compute-wave-path pk)
                       (router-champion-evolution-receipt-pending-mask ev)
                       (router-champion-evolution-receipt-recertified-mask ev)))))))))))))

(def (router-recertify-federated-counter-gossip-policy!
       obl-table
       new-min-honest-peers:    (new-min-peers : :fixnum := 2)
       new-shannon-min-wait-us: (new-min-wait : :fixnum := 50)
       new-tau-cert-mnats:      (new-tau : :fixnum := 95)
       proto:                   (proto RouterFederatedCounterGossipProto.)) => :list
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-gossip-touch) :fixnum))
         (safe?   (and (fx>= new-min-peers 1)
                       (fx>= new-min-wait 10)
                       (fx> new-tau 0)
                       (fx<= new-tau (:- (.@ proto default-tau-cert-mnats) :fixnum))))
         (pend    (formal-proof-kernel-pending-mask obl-table touch-m))
         (cert    (if safe?
                    (formal-proof-kernel-close-pending-mask full-m full-m pend touch-m)
                    0)))
    (when (and safe? (= cert full-m)) (fcg-record-telemetry! 7 1))
    (list (cons 'admitted? (and safe? (= cert full-m)))
          (cons 'touched-mask touch-m)
          (cons 'pending-mask pend)
          (cons 'recertified-mask cert)
          (cons 'cached-untouched-obligations (fx- 5 (bit-count pend))))))
