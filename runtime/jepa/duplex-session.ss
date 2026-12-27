;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/duplex-session
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Protocol-Agnostic Duplex World Session Lifecycle, Lock-Free Multi-Session
;;; Registry, Parked `SRFI-226` One-Shot Approval Continuation Custody, and
;;; Non-Mutating `0-GPU` Stationary-Frame & `L0` Morphism Readiness Probes.
;;;
;;; Strictly depends ONLY downward on `std/*` + `:tao3k/kontinuum/runtime/jepa/*`
;;; (`JEPA_SIBLING_RUNTIME_IMPORTS = 0`, ZERO HTTP/JSON/Server imports, ZERO glue
;;; wrappers — callers invoke `Runtime.Jepa` primitives directly on the session!).

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-bank-epoch
                 l0-morphism-tlb-lookup-and-run)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-rectification-epoch)
        "./types.ss"
        "./quotient-manifold.ss"
        "./selective-discharge.ss"
        "./duplex-provenance.ss")

(export
  create-jepa-duplex-session
  create-jepa-duplex-session-registry
  reset-jepa-duplex-session-registry!
  resolve-jepa-duplex-session!
  jepa-session-park-or-dispatch-action!
  jepa-session-resume-approval!
  jepa-session-reject-approval!
  jepa-session-has-pending-approval?
  jepa-session-stationary-frame?
  jepa-session-l0-morphism-warm?)

(declare (block) (standard-bindings) (extended-bindings))

(def (create-jepa-duplex-session
       (dim : :fixnum := 32)
       (rank : :fixnum := 4)
       proto:            (proto JepaWorldFrameworkProto.)
       synthesizer-port: (sport JepaGrammarSynthesizerPort.))
  => jepa-duplex-session
  (let* ((peng (create-jepa-ascent-provenance-engine))
         (jrt  (create-jepa-world-runtime dim rank proto: proto provenance-engine: peng))
         (grad (create-jepa-turn-graduator jrt synthesizer-port: sport)))
    (make-jepa-duplex-session
      jrt peng grad
      (make-concurrent-table 16 equal? equal?-hash)
      (make-atomic-fxbox 0))))

(def (create-jepa-duplex-session-registry)
  (make-atomic-box (make-concurrent-table 16 equal? equal?-hash)))

(def (reset-jepa-duplex-session-registry! reg-box) => :void
  (atomic-box-set! reg-box (make-concurrent-table 16 equal? equal?-hash) (memory-order release))
  (void))

(def (resolve-jepa-duplex-session!
       reg-box
       (session-key : :string)
       dim:              (dim : :fixnum := 32)
       rank:             (rank : :fixnum := 4)
       synthesizer-port: (sport JepaGrammarSynthesizerPort.))
  => jepa-duplex-session
  (let* ((tbl (atomic-box-ref reg-box (memory-order acquire)))
         (hit (concurrent-table-ref tbl session-key #f)))
    (if (jepa-duplex-session? hit)
      hit
      (let ((fresh (create-jepa-duplex-session dim rank synthesizer-port: sport)))
        (concurrent-table-set! tbl session-key fresh)
        fresh))))

;; Dispatches a typed POO duplex action through `jepa-duplex-dispatch-action!`;
;; when suspended by the `:gerbil-ascent` multi-hop provenance firewall, stores
;; the one-shot `SRFI-226` continuation in `sess.pending-approvals` under an
;; atomic token and returns `(values actuation-receipt approval-token-or-#f)`.
(def (jepa-session-park-or-dispatch-action!
       (sess : jepa-duplex-session)
       action-proto
       (driver-provenance : :symbol)
       (actuate-thunk : :procedure)
       explicit-user-grant?: (explicit-grant? : :boolean := #f)
       clause-id:            (clause-id : :fixnum := 0)
       cone-id:              (cone-id : :fixnum := 0))
  (using (s sess :- jepa-duplex-session)
    (let ((ar (jepa-duplex-dispatch-action!
                s.jepa-rt action-proto driver-provenance actuate-thunk
                explicit-user-grant?: explicit-grant?
                clause-id: clause-id
                cone-id: cone-id)))
      (if (eq? (jepa-actuation-receipt-status ar) 'suspended-for-user-approval)
        (let* ((seq (atomic-fxbox-fetch-add! s.approval-seq-af 1))
               (tok (string-append "jepa-appr-" (number->string (fx+ seq 1)))))
          (concurrent-table-set! s.pending-approvals tok
            (jepa-actuation-receipt-payload-or-susp ar))
          (values ar tok))
        (values ar #f)))))

(def (jepa-session-has-pending-approval?
       (sess : jepa-duplex-session)
       (approval-token : :string)) => :boolean
  (jepa-suspended-actuation?
    (concurrent-table-ref (jepa-duplex-session-pending-approvals sess) approval-token #f)))

(def (jepa-session-resume-approval!
       (sess : jepa-duplex-session)
       (approval-token : :string))
  (let* ((ptbl (jepa-duplex-session-pending-approvals sess))
         (susp (concurrent-table-ref ptbl approval-token #f)))
    (if (not (jepa-suspended-actuation? susp))
      #f
      (begin
        (concurrent-table-delete! ptbl approval-token)
        (jepa-duplex-resume-approved-action! (:- susp jepa-suspended-actuation))))))

(def (jepa-session-reject-approval!
       (sess : jepa-duplex-session)
       (approval-token : :string))
  (using (s sess :- jepa-duplex-session)
    (let ((susp (concurrent-table-ref s.pending-approvals approval-token #f)))
      (if (not (jepa-suspended-actuation? susp))
        #f
        (begin
          (concurrent-table-delete! s.pending-approvals approval-token)
          (jepa-duplex-reject-suspended-action!
            s.jepa-rt (:- susp jepa-suspended-actuation)))))))

(def (jepa-session-stationary-frame?
       (sess : jepa-duplex-session)
       (tile-deltas-s32 : :s32vector)) => :boolean
  (let* ((proto (jepa-world-runtime-proto (jepa-duplex-session-jepa-rt sess)))
         (floor (:- (.@ proto tile-fwht-dirty-floor) :fixnum))
         (n     (s32vector-length tile-deltas-s32)))
    (and (fx> n 0)
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (and (not (duplex-differential-tile-admit?
                         (s32vector-ref tile-deltas-s32 i) floor))
                  (lp (fx+ i 1))))))))

;; Strictly non-mutating `0-GPU` probe: `#t` iff `workflow-key` has graduated
;; to a certified `L0` Epistemic Morphism TLB entry for `(anchor-fvec, current-fvec)`.
(def (jepa-session-l0-morphism-warm?
       (sess : jepa-duplex-session)
       (workflow-key : :string)
       (anchor-fvec : :f32vector)
       (current-fvec : :f32vector)
       ascent-constraint-flipped?: (ascent-flipped? : :boolean := #f)
       conformal-risk-mnats:       (risk-mnats : :fixnum := 25)
       logit-margin-milli:         (margin-milli : :fixnum := 120)) => :boolean
  (if ascent-flipped?
    #f
    (using (s sess :- jepa-duplex-session)
      (let* ((rt   s.jepa-rt)
             (grad s.turn-graduator)
             (rec  (concurrent-table-ref (jepa-turn-graduator-topology-table grad) workflow-key #f)))
        (if (or (not (vector? rec))
                (fx< (:- (vector-ref rec 0) :fixnum) 2)
                (not (vector-ref rec 3)))
          #f
          (let* ((proto (jepa-world-runtime-proto rt))
                 (z-anc (jepa-world-project-latent rt anchor-fvec))
                 (z-cur (jepa-world-project-latent rt current-fvec))
                 (edist (jepa-world-energy-distance-milli rt z-anc z-cur))
                 (p-ep  (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank rt)))
                 (d-ep  (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt)))
                 (sub   (string->symbol (string-append "jepa-grad:" workflow-key))))
            (and (neuro-symbolic-jepa-shortcut-admissible?
                   edist
                   (:- (.@ proto quotient-energy-radius-milli) :fixnum)
                   #f risk-mnats
                   (:- (.@ proto tau-cert-mnats-ceiling) :fixnum)
                   (:- (.@ proto lipschitz-error-bound-milli) :fixnum)
                   margin-milli)
                 (let-values (((hit? _val _w)
                               (l0-morphism-tlb-lookup-and-run
                                 (jepa-world-runtime-morphism-tlb rt)
                                 sub (jepa-world-compute-fwht-lanes z-cur)
                                 p-ep d-ep z-cur)))
                   hit?))))))))
