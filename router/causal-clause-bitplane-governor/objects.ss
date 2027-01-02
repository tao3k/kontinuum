;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/causal-clause-bitplane-governor/objects
;;; Module:    Router.causal-clause-bitplane-governor
;;;
;;; Re-exports `./types.ss` and `./clause-bitplane-ops.ss` and implements:
;;;   1. Lock-free SRFI-230 hardware performance-counter sliding window;
;;;   2. Closed-loop hardware-counter 4D Pareto `S-Tile-Lang` Super-Wave
;;;      promotion (zero-tear mid-turn staging, quiescent atomic commit, and
;;;      hardware anomaly circuit-breaker quarantine & rollback);
;;;   3. Selective `1/5` `LeanPoo` policy recertification (`< 400 LOC`).

(import :std/sync/atomic
        (only-in :clan/poo/object .@ object?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/quiescent-superwave/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        "./types.ss"
        "./clause-bitplane-ops.ss")

(export
  (import: "./types.ss")
  (import: "./clause-bitplane-ops.ss")
  create-router-hardware-counter-window
  router-record-hardware-counter-sample!
  router-synthesize-counter-cost-vector
  router-closed-loop-counter-pareto-step!
  router-recertify-causal-clause-bitplane-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(def (create-router-hardware-counter-window
       window-capacity: (cap : :fixnum := 8)) => router-hardware-counter-window
  (make-router-hardware-counter-window
    (fxmax 1 cap)
    (make-atomic-box '())
    (make-atomic-fxbox 0)))

(def (%take-at-most (xs : :list) (k : :fixnum)) => :list
  (if (or (fx<= k 0) (null? xs)) '()
    (cons (car xs) (%take-at-most (cdr xs) (fx- k 1)))))

(def (router-record-hardware-counter-sample!
       (win : router-hardware-counter-window)
       (wait-us : :fixnum)
       (dram-bytes : :fixnum)
       (energy-uj : :fixnum)
       (risk-mnats : :fixnum)
       parity-ok?:    (parity-ok? : :boolean := #t)
       nan-inf-count: (nan-inf-cnt : :fixnum := 0)) => :fixnum
  (using (w win :- router-hardware-counter-window)
    (let ((samp (vector (fxmax 1 wait-us) (fxmax 64 dram-bytes)
                        (fxmax 1 energy-uj) (fxmax 0 risk-mnats)
                        parity-ok? (fxmax 0 nan-inf-cnt))))
      (let cas-lp ()
        (let* ((cur (atomic-box-ref w.samples-box (memory-order acquire)))
               (nxt (%take-at-most (cons samp cur) w.window-capacity)))
          (unless (eq? (atomic-box-compare-and-swap!
                         w.samples-box cur nxt (memory-order acquire-release))
                       cur)
            (cas-lp))))
      (fx+ 1 (atomic-fxbox-fetch-add! w.total-samples-box 1 (memory-order acquire-release))))))

(def (router-synthesize-counter-cost-vector
       (win : router-hardware-counter-window)
       min-samples: (min-s : :fixnum := 2))
  (using (w win :- router-hardware-counter-window)
    (let ((xs (atomic-box-ref w.samples-box (memory-order acquire))))
      (if (fx< (length xs) (fxmax 1 min-s))
        #f
        (let ((recent (%take-at-most xs (fxmax 1 min-s))))
          (let lp ((ys recent) (ok? #t) (mw 0) (md 0) (me 0) (mr 0))
            (if (null? ys)
              (make-evolution-cost-vector ok? mw md me mr)
              (let ((s (:- (car ys) :vector)))
                (lp (cdr ys)
                    (and ok? (vector-ref s 4) (fx= (vector-ref s 5) 0))
                    (fxmax mw (vector-ref s 0))
                    (fxmax md (vector-ref s 1))
                    (fxmax me (vector-ref s 2))
                    (fxmax mr (vector-ref s 3)))))))))))

(def (%active-champ-proto (coord : router-quiescent-superwave-coordinator)
                          (op-nm : :symbol) (bk-nm : :symbol)) => :symbol
  (let ((art (dispatcher-active-champion
               (router-quiescent-superwave-coordinator-champion-dispatcher coord)
               op-nm bk-nm)))
    (if (object? art) (.@ art proto-name) 'baseline-incumbent)))

(def (router-closed-loop-counter-pareto-step!
       (coord : router-quiescent-superwave-coordinator)
       (win : router-hardware-counter-window)
       (operator-name : :symbol)
       (backend : :symbol)
       candidate-spec:       (spec-opt #f)
       candidate-artifact:   (art-opt #f)
       canonical-recipe:     (recipe : :string := "")
       claimed-digest:       (digest : :string := "")
       proof-marshaled-bytes: (marshaled-bytes : :fixnum := 0)
       proto:                (proto RouterCausalClauseBitplaneGovernorProto.))
  => router-counter-pareto-evolution-receipt
  (using (w win :- router-hardware-counter-window)
    (let* ((xs       (atomic-box-ref w.samples-box (memory-order acquire)))
           (gov      (router-quiescent-superwave-coordinator-pareto-governor coord))
           (env      (open-pareto-governor-envelope gov))
           (slo-cap  (evolution-envelope-slo-cap-us env))
           (min-s    (:- (.@ proto default-min-counter-samples) :fixnum)))
      (if (null? xs)
        (make-router-counter-pareto-evolution-receipt
          #f 'insufficient-counter-samples #f #f #f #f
          (%active-champ-proto coord operator-name backend)
          0 0 0 0 (superwave-dispatch-cache-generation) 0 0)
        (let* ((latest  (:- (car xs) :vector))
               (lw      (:- (vector-ref latest 0) :fixnum))
               (ld      (:- (vector-ref latest 1) :fixnum))
               (le      (:- (vector-ref latest 2) :fixnum))
               (lr      (:- (vector-ref latest 3) :fixnum))
               (lok?    (and (vector-ref latest 4) #t))
               (lnan    (:- (vector-ref latest 5) :fixnum))
               (anom?   (or (not lok?) (fx> lnan 0) (fx> lw slo-cap))))
          (if anom?
            (let* ((cb-res (router-record-superwave-silicon-telemetry!
                             coord operator-name backend (exact->inexact lw)
                             parity-ok?: lok?
                             nan-inf-count: (if (not lok?) (fxmax 1 lnan) lnan)
                             tail-latency-us: (exact->inexact lw)
                             max-tail-jitter-ratio: 1.0))
                   (trip?  (let ((p (assq 'tripped? cb-res))) (and p (cdr p) #t))))
              (when trip? (ccbg-record-telemetry! 7 1))
              (make-router-counter-pareto-evolution-receipt
                #f 'circuit-breaker-quarantine-rollback #f #f trip? trip?
                (%active-champ-proto coord operator-name backend)
                lw ld le lr (superwave-dispatch-cache-generation) 0 0))
            (let ((cvec (router-synthesize-counter-cost-vector win min-samples: min-s)))
              (if (or (not cvec) (not spec-opt) (not art-opt))
                (make-router-counter-pareto-evolution-receipt
                  #t 'counter-window-healthy-hold #f #f #f #f
                  (%active-champ-proto coord operator-name backend)
                  lw ld le lr (superwave-dispatch-cache-generation) 0 0)
                (let* ((ev (router-propose-pareto-champion-hotbind!
                             coord spec-opt art-opt cvec recipe digest
                             touched-mask: #b01000 discharged-mask: #b01000
                             proof-marshaled-bytes: marshaled-bytes))
                       (adm?  (router-champion-evolution-receipt-admitted? ev))
                       (stg?  (router-champion-evolution-receipt-staged-for-quiescence? ev))
                       (com?  (router-champion-evolution-receipt-committed-now? ev))
                       (rsn   (router-champion-evolution-receipt-reason ev)))
                  (when adm? (ccbg-record-telemetry! 6 1))
                  (make-router-counter-pareto-evolution-receipt
                    adm?
                    (cond (stg? 'staged-zero-tear-for-quiescence)
                          (com? 'promoted-quiescent-counter-champion)
                          (else rsn))
                    stg? com? #f (eq? rsn 'champion-quarantined)
                    (%active-champ-proto coord operator-name backend)
                    (evolution-cost-vector-tail-wait-us cvec)
                    (evolution-cost-vector-dram-bytes cvec)
                    (evolution-cost-vector-energy-uj cvec)
                    (evolution-cost-vector-risk-mnats cvec)
                    (router-champion-evolution-receipt-superwave-cache-generation ev)
                    (router-champion-evolution-receipt-pending-mask ev)
                    (router-champion-evolution-receipt-recertified-mask ev)))))))))))

(def (router-recertify-causal-clause-bitplane-policy!
       obl-table
       new-cegar-margin-bp:     (new-margin-bp : :fixnum := 22000)
       new-min-counter-samples: (new-min-s : :fixnum := 3)
       new-tau-cert-mnats:      (new-tau : :fixnum := 95)
       proto:                   (proto RouterCausalClauseBitplaneGovernorProto.)) => :list
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-prefetch-touch) :fixnum))
         (safe?   (and (fx>= new-margin-bp 20000)
                       (fx>= new-min-s 1)
                       (fx> new-tau 0)
                       (fx<= new-tau (:- (.@ proto default-tau-cert-mnats) :fixnum))))
         (pend    (formal-proof-kernel-pending-mask obl-table touch-m))
         (cert    (if safe?
                    (formal-proof-kernel-close-pending-mask full-m full-m pend touch-m)
                    0)))
    (list (cons 'admitted? (and safe? (= cert full-m)))
          (cons 'touched-mask touch-m)
          (cons 'pending-mask pend)
          (cons 'recertified-mask cert)
          (cons 'cached-untouched-obligations 4))))
