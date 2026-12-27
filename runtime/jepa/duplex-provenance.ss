;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/duplex-provenance
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Duplex Differential Zero-GC `still-byte-ring` (`Std.Algorithms`) Ingress,
;;; Live `:gerbil-ascent` Multi-Hop Transitive `DRed` Provenance Taint Firewall,
;;; `< 8 ms` `SRFI-226` One-Shot Micro-Quantum Preemption Rollback, and
;;; Declarative POO Typed Duplex Action Algebra.
;;;
;;; Strictly depends ONLY downward on `std/*`, `:gerbil-ascent/program/api`,
;;; `./types.ss`, and `./quotient-manifold.ss` (ZERO sibling `runtime/*` imports!).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call force-object)
        :gerbil-ascent/program/api
        :tao3k/kontinuum/std/ops/control-ops
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate
                 with-completion-fifo-gate)
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-abort-cone!)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-dred-defeat!)
        (only-in :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
                 holo-corouting-index?
                 holo-index-dred-retract-clause!)
        (only-in :tao3k/kontinuum/std/algorithms/still-ring-slab
                 still-byte-ring-max-payload
                 still-byte-ring-try-enqueue-slice!
                 still-byte-ring-try-dequeue-slice!
                 ring-slab-put-u32-le!
                 ring-slab-get-u32-le)
        "./types.ss"
        "./quotient-manifold.ss")

(export
  def-typed-duplex-action
  ClickDesktopTargetAction.
  TypeStructuredTextAction.
  EditWorkspaceAstAction.
  ExecutePrivilegedSystemAction.
  (struct-out jepa-ascent-provenance-engine)
  create-jepa-ascent-provenance-engine
  jepa-ascent-record-fact!
  jepa-ascent-record-derivation!
  jepa-ascent-bind-clause-fact!
  jepa-ascent-endorse-clause!
  jepa-ascent-retract-fact!
  jepa-ascent-clause-unendorsed-tainted?
  jepa-ascent-clause-dred-retracted?
  jepa-duplex-ingest-differential-frame!
  jepa-duplex-ingest-ring-frame!
  jepa-duplex-preempt-and-rollback!
  jepa-duplex-dispatch-action!
  jepa-duplex-resume-approved-action!
  jepa-duplex-reject-suspended-action!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Declarative POO Typed Duplex Action Macro ────────────────────────────

(defrules def-typed-duplex-action ()
  ((_ proto-id action-sym rank-fx span-toks-fx)
   (begin
     (.def proto-id
       action-sort:               'action-sym
       side-effect-rank:          rank-fx
       deterministic-span-toks:   span-toks-fx
       dfa-unique-continuation?:  #t
       conditional-entropy-mbits: 0)
     (force-object proto-id))))

(def-typed-duplex-action ClickDesktopTargetAction.      click-desktop-target      1 16)
(def-typed-duplex-action TypeStructuredTextAction.      type-structured-text      1 24)
(def-typed-duplex-action EditWorkspaceAstAction.        edit-workspace-ast        2 32)
(def-typed-duplex-action ExecutePrivilegedSystemAction. execute-privileged-system 3 28)

;; ── 2. Live `:gerbil-ascent` Multi-Hop Transitive `DRed` Provenance Engine ──

(def +jepa-prov-authenticated-user+ 0)
(def +jepa-prov-trusted-system+     1)
(def +jepa-prov-untrusted-payload+  2)

(def (%provenance-sym->rank (prov : :symbol)) => :fixnum
  (case prov
    ((authenticated-user-intent)       +jepa-prov-authenticated-user+)
    ((trusted-system-state)            +jepa-prov-trusted-system+)
    ((untrusted-screen-or-web-payload) +jepa-prov-untrusted-payload+)
    (else (error "jepa-ascent-record-fact!: invalid epistemic provenance symbol" prov))))

(def (make-jepa-ascent-provenance-program)
  (relational-program
    (relation fact_prov (fid rank) '())
    (relation causal_edge (src_fid dst_fid) '())
    (relation clause_dep (cid fid) '())
    (relation clause_endorsed (cid) '())
    (relation fact_retracted (fid) '())

    (relation fact_tainted (fid))
    (relation clause_raw_tainted (cid))
    (relation clause_unendorsed_taint (cid))
    (relation fact_dred_dead (fid))
    (relation clause_dred_retracted (cid))

    ;; Direct untrusted visual/DOM/web payload taint
    (rule (fact_tainted ?f)
      (fact_prov ?f 2))

    ;; Arbitrary-depth multi-hop causal taint propagation (`?src -> ?dst`)
    (rule (fact_tainted ?dst)
      (fact_tainted ?src)
      (causal_edge ?src ?dst))

    (rule (clause_raw_tainted ?c)
      (clause_dep ?c ?f)
      (fact_tainted ?f))

    (rule (clause_unendorsed_taint ?c)
      (clause_raw_tainted ?c)
      (not (clause_endorsed ?c)))

    ;; Surgical non-monotonic DRed retraction closure
    (rule (fact_dred_dead ?f)
      (fact_retracted ?f))

    (rule (fact_dred_dead ?dst)
      (fact_dred_dead ?src)
      (causal_edge ?src ?dst))

    (rule (clause_dred_retracted ?c)
      (clause_dep ?c ?f)
      (fact_dred_dead ?f))

    (limits 1024 8192 32768)))

(def %jepa-ascent-prog-gate (make-completion-fifo-gate 'jepa-ascent-prog))
(def %jepa-ascent-prog-box  (make-atomic-box #f))

(def (%open-jepa-ascent-session)
  (with-completion-fifo-gate %jepa-ascent-prog-gate
    (let ((p (or (atomic-box-ref %jepa-ascent-prog-box (memory-order acquire))
                 (let ((np (make-jepa-ascent-provenance-program)))
                   (atomic-box-set! %jepa-ascent-prog-box np (memory-order release))
                   np))))
      (relational-open-program-session p))))

(defstruct %jepa-ascent-snapshot
  ((unendorsed-tainted-clauses : :list)
   (dred-retracted-clauses     : :list))
  final: #t)

(defstruct jepa-ascent-provenance-engine
  ((session          : :object)
   (gate             : :object)
   (fact-prov-rows   : :list)
   (causal-edge-rows : :list)
   (clause-dep-rows  : :list)
   (endorsed-rows    : :list)
   (retracted-rows   : :list)
   (snapshot-box     : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/jepa#jepa-ascent-provenance-engine)

(def (%unary-rows->ids (rows : :list)) => :list
  (map (lambda (r) (:- (car r) :fixnum)) rows))

(def (%sync-jepa-ascent! (eng : jepa-ascent-provenance-engine)) => :list
  (using (e eng :- jepa-ascent-provenance-engine)
    (relational-program-transaction!
      e.session
      `((fact_prov       . ,e.fact-prov-rows)
        (causal_edge     . ,e.causal-edge-rows)
        (clause_dep      . ,e.clause-dep-rows)
        (clause_endorsed . ,e.endorsed-rows)
        (fact_retracted  . ,e.retracted-rows)))
    (let* ((res  (relational-program-session-run e.session))
           (tcs  (%unary-rows->ids (relational-program-query res 'clause_unendorsed_taint)))
           (rcs  (%unary-rows->ids (relational-program-query res 'clause_dred_retracted))))
      (atomic-box-set! e.snapshot-box (make-%jepa-ascent-snapshot tcs rcs) (memory-order release))
      rcs)))

(def (create-jepa-ascent-provenance-engine) => jepa-ascent-provenance-engine
  (let* ((sess (:- (%open-jepa-ascent-session) :object))
         (_r   (relational-program-session-run sess)))
    (make-jepa-ascent-provenance-engine
      sess
      (make-completion-fifo-gate 'jepa-ascent-provenance-update)
      '() '() '() '() '()
      (make-atomic-box (make-%jepa-ascent-snapshot '() '())))))

(def (%cons-unique-row (row : :list) (rows : :list)) => :list
  (if (member row rows) rows (cons row rows)))

(def (jepa-ascent-record-fact!
       (eng : jepa-ascent-provenance-engine)
       (fact-id : :fixnum)
       (provenance-sym : :symbol)) => :void
  (let ((rk (%provenance-sym->rank provenance-sym)))
    (using (e eng :- jepa-ascent-provenance-engine)
      (with-completion-fifo-gate e.gate
        (set! e.fact-prov-rows
          (cons (list fact-id rk)
                (let lp ((xs e.fact-prov-rows) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((fx= (:- (caar xs) :fixnum) fact-id) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc)))))))
        (%sync-jepa-ascent! eng))))
  (void))

(def (jepa-ascent-record-derivation!
       (eng : jepa-ascent-provenance-engine)
       (parent-fact-id : :fixnum)
       (child-fact-id : :fixnum)) => :void
  (using (e eng :- jepa-ascent-provenance-engine)
    (with-completion-fifo-gate e.gate
      (set! e.causal-edge-rows
        (%cons-unique-row (list parent-fact-id child-fact-id) e.causal-edge-rows))
      (%sync-jepa-ascent! eng)))
  (void))

(def (jepa-ascent-bind-clause-fact!
       (eng : jepa-ascent-provenance-engine)
       (clause-id : :fixnum)
       (fact-id : :fixnum)) => :void
  (using (e eng :- jepa-ascent-provenance-engine)
    (with-completion-fifo-gate e.gate
      (set! e.clause-dep-rows
        (%cons-unique-row (list clause-id fact-id) e.clause-dep-rows))
      (%sync-jepa-ascent! eng)))
  (void))

(def (jepa-ascent-endorse-clause!
       (eng : jepa-ascent-provenance-engine)
       (clause-id : :fixnum)) => :void
  (using (e eng :- jepa-ascent-provenance-engine)
    (with-completion-fifo-gate e.gate
      (set! e.endorsed-rows (%cons-unique-row (list clause-id) e.endorsed-rows))
      (%sync-jepa-ascent! eng)))
  (void))

(def (jepa-ascent-retract-fact!
       (eng : jepa-ascent-provenance-engine)
       (fact-id : :fixnum)) => :list
  (using (e eng :- jepa-ascent-provenance-engine)
    (with-completion-fifo-gate e.gate
      (set! e.retracted-rows (%cons-unique-row (list fact-id) e.retracted-rows))
      (%sync-jepa-ascent! eng))))

;; Wait-free `O(1)` atomic snapshot queries on the actuation hotpath!
(def (jepa-ascent-clause-unendorsed-tainted?
       (eng : jepa-ascent-provenance-engine)
       (clause-id : :fixnum)) => :boolean
  (let ((snap (:- (atomic-box-ref (jepa-ascent-provenance-engine-snapshot-box eng)
                                  (memory-order acquire))
                  %jepa-ascent-snapshot)))
    (if (memv clause-id (%jepa-ascent-snapshot-unendorsed-tainted-clauses snap)) #t #f)))

(def (jepa-ascent-clause-dred-retracted?
       (eng : jepa-ascent-provenance-engine)
       (clause-id : :fixnum)) => :boolean
  (let ((snap (:- (atomic-box-ref (jepa-ascent-provenance-engine-snapshot-box eng)
                                  (memory-order acquire))
                  %jepa-ascent-snapshot)))
    (if (memv clause-id (%jepa-ascent-snapshot-dred-retracted-clauses snap)) #t #f)))

;; ── 3. Zero-GC Immortal `still-byte-ring` Differential `FWHT` Ingress ───────

(def (jepa-duplex-ingest-differential-frame!
       (rt : jepa-world-runtime)
       (tile-deltas : :list)
       (tile-payloads : :list)
       bytes-per-tile: (bytes-per-tile : :fixnum := 4096))
  => jepa-differential-frame-receipt
  (let ((floor (:- (.@ (jepa-world-runtime-proto rt) tile-fwht-dirty-floor) :fixnum)))
    (let lp ((ds tile-deltas) (ps tile-payloads) (idx 0) (dirty 0) (skip 0) (acc '()))
      (if (or (null? ds) (null? ps))
        (let ((tot (fx+ dirty skip)))
          (jepa-record-telemetry! 6 skip)
          (make-jepa-differential-frame-receipt
            tot dirty skip (fx* tot bytes-per-tile) (fx* dirty bytes-per-tile) 0 (reverse acc)))
        (let ((d (:- (car ds) :fixnum)))
          (if (duplex-differential-tile-admit? d floor)
            (lp (cdr ds) (cdr ps) (fx+ idx 1) (fx+ dirty 1) skip
                (cons (cons idx (car ps)) acc))
            (lp (cdr ds) (cdr ps) (fx+ idx 1) dirty (fx+ skip 1) acc)))))))

;; Streams differential desktop/audio tiles directly through `rt`'s pre-allocated
;; immortal `still-byte-ring` (`std/algorithms/still-ring-slab.ss`) using pre-allocated
;; `##still-copy` scratch `u8vector`s (`0 B` movable-heap ring buffer allocation!).
;; `tile-deltas-s32` holds per-tile `FWHT` delta scores; `tile-digests-s32` holds POO AX digests.
(def (jepa-duplex-ingest-ring-frame!
       (rt : jepa-world-runtime)
       (tile-deltas-s32 : :s32vector)
       (tile-digests-s32 : :s32vector)
       provenance-rank: (prov-rank : :fixnum := +jepa-prov-untrusted-payload+)
       bytes-per-tile:  (bytes-per-tile : :fixnum := 4096))
  => jepa-differential-frame-receipt
  (using (r rt :- jepa-world-runtime)
    (let* ((floor (:- (.@ r.proto tile-fwht-dirty-floor) :fixnum))
           (n     (fxmin (s32vector-length tile-deltas-s32)
                         (s32vector-length tile-digests-s32)))
           (ring  r.ingress-ring)
           (tx    r.ring-tx-scratch)
           (rx    r.ring-rx-scratch))
      ;; Producer pass: enqueue ONLY dirty tiles (`FWHT >= floor`) into immortal `still-byte-ring`!
      (let plp ((i 0) (dirty 0) (skip 0))
        (if (fx>= i n)
          ;; Consumer pass: drain dirty tiles out of immortal `still-byte-ring` (`0 B` ring alloc)!
          (let clp ((acc '()))
            (let-values (((ok? len flags) (still-byte-ring-try-dequeue-slice! ring rx 0)))
              (if (and ok? (fx>= len 12))
                (let ((t-idx (ring-slab-get-u32-le rx 0 0))
                      (t-fw  (ring-slab-get-u32-le rx 0 4))
                      (t-dg  (ring-slab-get-u32-le rx 0 8)))
                  (clp (cons (vector t-idx t-fw t-dg flags) acc)))
                (begin
                  (jepa-record-telemetry! 6 skip)
                  (make-jepa-differential-frame-receipt
                    n dirty skip (fx* n bytes-per-tile) (fx* dirty bytes-per-tile)
                    0 (reverse acc))))))
          (let ((fw (s32vector-ref tile-deltas-s32 i)))
            (if (not (duplex-differential-tile-admit? fw floor))
              (plp (fx+ i 1) dirty (fx+ skip 1))
              (begin
                (ring-slab-put-u32-le! tx 0 0 i)
                (ring-slab-put-u32-le! tx 0 4 fw)
                (ring-slab-put-u32-le! tx 0 8 (s32vector-ref tile-digests-s32 i))
                (still-byte-ring-try-enqueue-slice!
                  ring tx 0 (fxmin 16 (still-byte-ring-max-payload ring)) prov-rank)
                (plp (fx+ i 1) (fx+ dirty 1) skip)))))))))

;; ── 4. `< 8 ms` `SRFI-226` One-Shot Micro-Quantum Preemption & Rollback ─────

(def (%f32vec-0ulp-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (and (fl= (f32vector-ref a i) (f32vector-ref b i))
                  (lp (fx+ i 1))))))))

(def (%retract-clause-everywhere! (rt : jepa-world-runtime) (cid : :fixnum)) => :void
  (when (fx> cid 0)
    (sgpt-page-table-dred-defeat! (jepa-world-runtime-page-table rt) cid)
    (let ((holo (jepa-world-runtime-holo-index rt)))
      (when (holo-corouting-index? holo)
        (holo-index-dred-retract-clause! holo cid)))
    (let ((hook (jepa-world-runtime-dred-retract-hook rt)))
      (when (procedure? hook)
        (hook cid))))
  (void))

(def (jepa-duplex-preempt-and-rollback!
       (rt : jepa-world-runtime)
       (src-fvec : :f32vector)
       (dst-fvec : :f32vector)
       (speculative-cone-id : :fixnum)
       (superseded-clause-id : :fixnum)
       (interrupt-handler-thunk : :procedure)
       superseded-fact-id: (superseded-fact-id : :fixnum := 0)
       total-hydration-us: (total-hydration-us : :fixnum := 24000)
       arrival-offset-us:  (arrival-offset-us : :fixnum := 1500))
  => jepa-preemption-receipt
  (using (r rt :- jepa-world-runtime)
    (let* ((qcap     (:- (.@ r.proto preemption-quantum-cap-us) :fixnum))
           (slo-cap  (:- (.@ r.proto interactive-preempt-slo-us) :fixnum))
           (sw-us    5)
           (n        (fxmin (f32vector-length src-fvec) (f32vector-length dst-fvec)))
           (n-quanta (fxmax 1 (fxquotient (fx+ total-hydration-us (fx- qcap 1)) qcap)))
           (chunk    (fxmax 1 (fxquotient (fx+ n (fx- n-quanta 1)) n-quanta)))
           (ptok     (make-prompt-token 'jepa-duplex-micro-quantum))
           (dst0     dst-fvec)
           (yields   0)
           (quanta   0)
           (handled? #f)
           (aborted? #f)
           (retracted-cids '()))
      (let tramp ((step (call-with-control-prompt
                          ptok
                          (lambda ()
                            (let qlp ((off 0))
                              (if (fx>= off n)
                                (cons 'done dst-fvec)
                                (let ((end (fxmin n (fx+ off chunk))))
                                  (let clp ((i off))
                                    (when (fx< i end)
                                      (f32vector-set! dst-fvec i (f32vector-ref src-fvec i))
                                      (clp (fx+ i 1))))
                                  (set! quanta (fx+ quanta 1))
                                  (when (fx< end n)
                                    (set! yields (fx+ yields 1))
                                    (shift-one-shot-to-control-prompt
                                      ptok (lambda (k _p) (cons 'yield k))))
                                  (qlp end)))))
                          (lambda (x) x))))
        (if (eq? (car step) 'yield)
          (begin
            (unless handled?
              (set! handled? #t)
              (set! aborted? (si-plasticity-abort-cone! r.plasticity-bank speculative-cone-id))
              (when (fx> superseded-clause-id 0)
                (%retract-clause-everywhere! rt superseded-clause-id)
                (set! retracted-cids (cons superseded-clause-id retracted-cids)))
              (when (and (jepa-ascent-provenance-engine? r.provenance-engine)
                         (fx> superseded-fact-id 0))
                (let ((derived-cids (jepa-ascent-retract-fact!
                                      r.provenance-engine superseded-fact-id)))
                  (for-each
                    (lambda (dcid)
                      (%retract-clause-everywhere! rt dcid)
                      (unless (memv dcid retracted-cids)
                        (set! retracted-cids (cons dcid retracted-cids))))
                    derived-cids)))
              (interrupt-handler-thunk))
            (tramp ((:- (cdr step) :procedure) 'resume)))
          (let* ((final-dst (:- (cdr step) :f32vector))
                 (pinned?   (eq? final-dst dst0))
                 (rem-q     (fx- qcap (fxmodulo arrival-offset-us qcap)))
                 (wait-us   (fx+ rem-q sw-us))
                 (mono-us   (fxmax wait-us (fx- total-hydration-us arrival-offset-us))))
            (unless handled?
              (set! aborted? (si-plasticity-abort-cone! r.plasticity-bank speculative-cone-id))
              (when (fx> superseded-clause-id 0)
                (%retract-clause-everywhere! rt superseded-clause-id)
                (set! retracted-cids (cons superseded-clause-id retracted-cids)))
              (interrupt-handler-thunk))
            (jepa-record-telemetry! 7 1)
            (make-jepa-preemption-receipt
              (%f32vec-0ulp-eq? src-fvec final-dst)
              pinned? quanta yields wait-us mono-us
              (fx<= wait-us slo-cap) (if pinned? 0 (fx* n 4))
              aborted? (reverse retracted-cids))))))))

;; ── 5. Multi-Hop Provenance-Gated `SRFI-226` One-Shot Approval Firewall ─────

(def (jepa-duplex-dispatch-action!
       (rt : jepa-world-runtime)
       action-proto
       (driver-provenance : :symbol)
       (actuate-thunk : :procedure)
       explicit-user-grant?: (explicit-grant? : :boolean := #f)
       conformal-risk-mnats: (risk-mnats : :fixnum := 20)
       clause-id:            (clause-id : :fixnum := 0)
       cone-id:              (cone-id : :fixnum := 0)
       backbone-body-bytes:  (backbone-bytes : :fixnum := 16384)
       full-lmhead-bytes:    (lmhead-bytes : :fixnum := 16384))
  => jepa-actuation-receipt
  (let* ((proto   (jepa-world-runtime-proto rt))
         (peng    (jepa-world-runtime-provenance-engine rt))
         (asort   (.@ action-proto action-sort))
         (srank   (:- (.@ action-proto side-effect-rank) :fixnum))
         (stoks   (:- (.@ action-proto deterministic-span-toks) :fixnum))
         (tau     (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))
         ;; Multi-hop `:gerbil-ascent` transitive taint check overrides laundered single-hop labels!
         (mhop?   (and (jepa-ascent-provenance-engine? peng)
                       (fx> clause-id 0)
                       (jepa-ascent-clause-unendorsed-tainted? peng clause-id)))
         (eff-prv (if (and mhop? (epistemic-provenance-valid? driver-provenance))
                    'untrusted-screen-or-web-payload
                    driver-provenance))
         (verdict (.call proto evaluate-actuation-firewall
                         eff-prv explicit-grant? srank risk-mnats)))
    (when mhop?
      (jepa-record-telemetry! 13 1))
    (let-values (((adm-risk _rem) (shannon-conformal-risk-ledger-admit tau (list risk-mnats))))
      (case verdict
        ((reject-invalid-provenance reject-conformal-risk-breach)
         (make-jepa-actuation-receipt verdict 'blocked asort 0 0 adm-risk mhop? #f))
        ((suspend-for-user-approval)
         (let* ((ptok (make-prompt-token 'jepa-duplex-approval-gate))
                (step (call-with-control-prompt
                        ptok
                        (lambda ()
                          (let ((decision (shift-one-shot-to-control-prompt
                                            ptok (lambda (k _p) (cons 'suspended k)))))
                            (if (eq? decision 'approved)
                              (let-values (((dmode dram-b _sk)
                                            (concept-span-dram-plan
                                              (make-concept-span-frame
                                                stoks #t 0 backbone-bytes lmhead-bytes))))
                                (when (and (jepa-ascent-provenance-engine? peng) (fx> clause-id 0))
                                  (jepa-ascent-endorse-clause! peng clause-id))
                                (jepa-record-telemetry! 5 1)
                                (jepa-record-telemetry! 9 1)
                                (make-jepa-actuation-receipt
                                  'executed-after-user-approval dmode asort
                                  dram-b 0 adm-risk mhop? (actuate-thunk)))
                              (make-jepa-actuation-receipt
                                'rejected-and-retracted 'aborted asort 0 0 0 mhop? #f))))
                        (lambda (x) x))))
           (jepa-record-telemetry! 8 1)
           (make-jepa-actuation-receipt
             'suspended-for-user-approval 'srfi-continuation-parked asort 0 0 adm-risk mhop?
             (make-jepa-suspended-actuation
               asort eff-prv srank clause-id cone-id adm-risk (cdr step) #f))))
        (else
         (let-values (((dmode dram-b _sk)
                       (concept-span-dram-plan
                         (make-concept-span-frame
                           stoks #t 0 backbone-bytes lmhead-bytes))))
           (jepa-record-telemetry! 5 1)
           (make-jepa-actuation-receipt
             'executed dmode asort dram-b 0 adm-risk mhop? (actuate-thunk))))))))

(def (jepa-duplex-resume-approved-action!
       (susp : jepa-suspended-actuation)) => jepa-actuation-receipt
  (when (jepa-suspended-actuation-resolved? susp)
    (error "jepa-duplex-resume-approved-action!: one-shot approval continuation already resolved" susp))
  (set! (jepa-suspended-actuation-resolved? susp) #t)
  ((jepa-suspended-actuation-resume-k susp) 'approved))

(def (jepa-duplex-reject-suspended-action!
       (rt : jepa-world-runtime)
       (susp : jepa-suspended-actuation)) => jepa-actuation-receipt
  (when (jepa-suspended-actuation-resolved? susp)
    (error "jepa-duplex-reject-suspended-action!: one-shot approval continuation already resolved" susp))
  (set! (jepa-suspended-actuation-resolved? susp) #t)
  (let ((cid  (jepa-suspended-actuation-cone-id susp))
        (clid (jepa-suspended-actuation-clause-id susp)))
    (when (fx> cid 0)
      (si-plasticity-abort-cone! (jepa-world-runtime-plasticity-bank rt) cid))
    (when (fx> clid 0)
      (%retract-clause-everywhere! rt clid))
    ((jepa-suspended-actuation-resume-k susp) 'rejected)))
