;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Zero-C11-FFI Post-Bandwidth Epistemic Short-Circuit Serving Plane
;;; (`server/epistemic-plane/short-circuit-serving.ss`).
;;;
;;; Closes the full single-node / single-stream post-bandwidth execution loop
;;; with ZERO C11 FFI across all four Zero-FFI EMMU pillars:
;;;   1. Cold-Start Boot Barrier (`REQ-EZPR-5`): refuses all traffic until
;;;      verified zero-copy hydration (or clean `gen = 0` fallback) completes
;;;      against `Runtime.evidence` 4-tuple provenance seal.
;;;   2. Pre-Allocated Immortal `still` `u8vector` SRFI-230 Ring I/O
;;;      (`+still-ring-slab`): zero movable-heap buffers on port ingest/flush.
;;;   3. Optional Zero-Copy `___PERM` `.o1` CSR Grammar DFA Pre-Gate
;;;      (`byte-dfa-mount-perm-csr`): validates byte/token prefixes in read-only
;;;      `___PERM` memory before any neural invocation.
;;;   4. Symbolic-First Routing -> Lock-Free Flat `still` L0 TLB -> AOT Tail-Call
;;;      Cascade + Native SRFI-226 Suspension -> 120Hz Global `FrameQuantumBank`
;;;      -> 3-Trigger Fault Elevator -> Probationary Upward Compilation (`k >= 3`)
;;;      -> Lock-Step Lineage/Ascent/Evolution Milestone Seal & A/B Slab Commit.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/runtime/evidence/store
        :tao3k/kontinuum/runtime/evolution/long-horizon-coordinator
        :tao3k/kontinuum/server/delimited-control/epistemic-boot-barrier)

(export
  (struct-out epistemic-serving-plane)
  epistemic-serving-plane-create
  epistemic-serving-plane-mount-perm-dfa!
  epistemic-serving-plane-boot!
  epistemic-serving-plane-online?
  epistemic-serving-plane-reset-vsync-frame!
  epistemic-serving-plane-ingest-port!
  epistemic-serving-plane-flush-port!
  epistemic-serving-plane-handle!
  epistemic-serving-plane-flush-elevator!
  epistemic-serving-plane-cascade!
  epistemic-serving-plane-seal-checkpoint!
  epistemic-serving-plane-metrics)

(defstruct epistemic-serving-plane
  ((module-id         : :string)
   (model-id          : :string)
   (grammar-id        : :string)
   (abi-id            : :string)
   (store-dir         : :string)
   (emmu              : :t)       ;; `ShortCircuitEmmu.` POO instance
   (coord             : :t)       ;; `long-horizon-coordinator`
   (frame-bank        : frame-quantum-bank)
   (perm-dfa          : :t)       ;; optional mounted `perm-byte-dfa`
   (total-reqs        : :t)       ;; atomic-fxbox
   (silent-steps      : :t)       ;; atomic-fxbox (0 B DRAM steps)
   (gpu-submits       : :t)       ;; atomic-fxbox
   (elevator-batches  : :t)       ;; atomic-fxbox
   (srfi-suspensions  : :t)       ;; atomic-fxbox
   (dfa-accepted      : :t)       ;; atomic-fxbox
   (dfa-rejected      : :t)       ;; atomic-fxbox
   (vsync-denied      : :t)       ;; atomic-fxbox
   (verified-commits  : :t)       ;; atomic-fxbox
   (entropy-centibits : :t))      ;; atomic-fxbox (fixed-point 0.01 bits)
  final: #t)

(def (epistemic-serving-plane-create (module-id : :string)
                                     (store-dir : :string)
                                     (model-id : :string)
                                     (grammar-id : :string)
                                     (abi-id : :string)
                                     (max-cells : :fixnum := 256))
  (make-epistemic-serving-plane
    module-id model-id grammar-id abi-id store-dir
    (make-short-circuit-emmu-instance module-id max-cells)
    (make-long-horizon-coordinator)
    (frame-quantum-bank-create)
    #f
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (epistemic-serving-plane-mount-perm-dfa! (sp : epistemic-serving-plane)
                                              (dfa : perm-byte-dfa)) => :void
  (set! sp.perm-dfa dfa)
  (void))

(def (epistemic-serving-plane-online? (sp : epistemic-serving-plane)) => :boolean
  (epistemic-boot-barrier-ready? sp.emmu))

;; REQ-EZPR-5 Boot Barrier: derives 4-tuple provenance seal via `Runtime.evidence`,
;; hydrates & re-binds canonical closures, and atomically opens the serving plane.
(def (epistemic-serving-plane-boot! (sp : epistemic-serving-plane)
                                    (policy-epoch : :fixnum)
                                    (resolve-morphism #f))
  (let ((seal (evidence-store-build-provenance-seal
                sp.model-id sp.grammar-id sp.abi-id policy-epoch)))
    (epistemic-boot-barrier-hydrate-and-open!
      sp.emmu sp.store-dir seal resolve-morphism)))

(def (epistemic-serving-plane-reset-vsync-frame! (sp : epistemic-serving-plane)
                                                 (frame-epoch : :fixnum)
                                                 (fg-waiting : :fixnum := 0)
                                                 (host-pressure : :fixnum := 0))
  => :void
  (frame-bank-reset-tick! sp.frame-bank fg-waiting host-pressure)
  (when (fx>= frame-epoch 0)
    (frame-quantum-bank-frame-epoch-set! sp.frame-bank frame-epoch))
  (void))

;; Zero-GC direct port ingest into pre-allocated immortal `still` `u8vector` `rx-ring`.
(def (epistemic-serving-plane-ingest-port! (sp : epistemic-serving-plane)
                                           port (want-len : :fixnum) (flags : :fixnum := 0))
  => :fixnum
  (:- (.call sp.emmu recv-port-into-ring! port want-len flags) :fixnum))

;; Zero-GC direct port flush out of pre-allocated immortal `still` `u8vector` `tx-ring`.
(def (epistemic-serving-plane-flush-port! (sp : epistemic-serving-plane) port)
  (.call sp.emmu send-ring-to-port! port))

;; Drain the 3-Trigger Fault Elevator through the 120Hz Global FrameQuantumBank.
(def (epistemic-serving-plane-flush-elevator! (sp : epistemic-serving-plane)
                                              (runnable-symbolic : :fixnum)
                                              (now-us : :fixnum)
                                              (slice-us : :fixnum)
                                              (l2-batch-resolve-fn #f))
  (let ((trigger (.call sp.emmu elevator-should-dispatch? runnable-symbolic now-us)))
    (if (not trigger)
      (.o (dispatched? := #f) (trigger := #f) (batch-size := 0) (results := '()))
      (let* ((items (let ((raw (.call sp.emmu elevator-drain!))) raw))
             (has-fg? (let lp ((xs items))
                        (cond ((null? xs) #f)
                              ((.@ (car xs) foreground?) #t)
                              (else (lp (cdr xs))))))
             (admitted? (fx> (if has-fg?
                               (frame-bank-admit-fg! sp.frame-bank slice-us)
                               (frame-bank-admit-bg! sp.frame-bank slice-us))
                             0)))
        (if (not admitted?)
          (begin
            (atomic-fxbox-fetch-add! sp.vsync-denied 1 (memory-order relaxed))
            ;; Re-enqueue deferred items fail-closed for the next 120Hz VSync frame.
            (for-each
              (lambda (it)
                (.call sp.emmu elevator-enqueue!
                       (.@ it actor-id) (.@ it eva) (.@ it foreground?)
                       (.@ it enqueue-us) (.@ it payload)))
              items)
            (.o (dispatched? := #f) (trigger := 'vsync-frame-bank-denied)
                (batch-size := (length items)) (results := '())))
          (begin
            (atomic-fxbox-fetch-add! sp.elevator-batches 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! sp.gpu-submits 1 (memory-order relaxed))
            (let ((out (if (procedure? l2-batch-resolve-fn)
                         (l2-batch-resolve-fn items)
                         (map (lambda (it) (.@ it payload)) items))))
              (.o (dispatched? := #t)
                  (trigger     := trigger)
                  (batch-size  := (length items))
                  (results     := out)))))))))

;; Unified live request handler:
;;   Boot Barrier -> Optional `___PERM` Grammar DFA Pre-Gate -> Symbolic-First Route
;;   -> Lock-Free Flat `still` L0 TLB -> 3-Trigger Fault Elevator + 120Hz FrameQuantumBank
;;   -> Probationary Upward Compilation (`k >= 3`) -> Optional zero-GC `tx-ring` frame emit.
(def (epistemic-serving-plane-handle! (sp : epistemic-serving-plane)
                                      (actor-id : :fixnum)
                                      eva ctx
                                      (foreground? : :boolean := #t)
                                      (now-us : :fixnum := 0)
                                      (slice-us : :fixnum := 1200)
                                      (runnable-symbolic : :fixnum := 0)
                                      (unresolved-bifurcations : :fixnum := 0)
                                      (dfa-bytes #f)
                                      (target-slot : :fixnum := -1)
                                      (l2-resolve-fn #f)
                                      (tx-frame-u8 #f)
                                      (entropy-centibits : :fixnum := 100))
  (if (not (epistemic-boot-barrier-ready? sp.emmu))
    (.o (status := 'boot-barrier-not-ready) (admitted? := #f) (value := #f))
    (begin
      (atomic-fxbox-fetch-add! sp.total-reqs 1 (memory-order relaxed))
      ;; Stage 1: Zero-copy `___PERM` CSR Grammar DFA gate (0 B/op, 0 GC).
      (let ((dfa-ok?
             (if (and (perm-byte-dfa? sp.perm-dfa) (u8vector? dfa-bytes))
               (let ((st (byte-dfa-perm-match-bytes
                           sp.perm-dfa 0 dfa-bytes 0 (##u8vector-length dfa-bytes))))
                 (if (and (fx>= st 0) (byte-dfa-perm-accept? sp.perm-dfa st))
                   (begin
                     (atomic-fxbox-fetch-add! sp.dfa-accepted 1 (memory-order relaxed))
                     #t)
                   (begin
                     (atomic-fxbox-fetch-add! sp.dfa-rejected 1 (memory-order relaxed))
                     #f)))
               #t)))
        (if (not dfa-ok?)
          (.o (status := 'perm-dfa-rejected) (admitted? := #f) (value := #f))
          (let ((route (.call sp.emmu route-symbolic-first
                              unresolved-bifurcations (.@ eva legal-choices))))
            (let-values (((lvl slot handler) (.call sp.emmu translate eva)))
              (let ((lname (.@ lvl level-name)))
                (cond
                  ;; Fast Path 1: Lock-Free Flat `still` L0 Morphism TLB Hit (0 B DRAM, 0 GPU!)
                  ((eq? lname 'l0-morphism-tlb)
                   (let* ((val   (handler ctx))
                          (grad? (.call sp.emmu confirm-hit! slot)))
                     (atomic-fxbox-fetch-add! sp.silent-steps 1 (memory-order relaxed))
                     (atomic-fxbox-fetch-add! sp.verified-commits 1 (memory-order relaxed))
                     (atomic-fxbox-fetch-add! sp.entropy-centibits entropy-centibits (memory-order relaxed))
                     (when (u8vector? tx-frame-u8)
                       (.call sp.emmu enqueue-tx-frame! tx-frame-u8 0 (##u8vector-length tx-frame-u8) 1))
                     (.o (status       := 'l0-short-circuit)
                         (admitted?    := #t)
                         (route        := route)
                         (slot         := slot)
                         (graduated?   := grad?)
                         (gpu-invoked? := #f)
                         (value        := val))))
                  ;; Fast Path 2: L1 Closed-Set SLC Micro-Core (0 B DRAM, 0 GPU!)
                  ((eq? lname 'l1-slc-micro-core)
                   (atomic-fxbox-fetch-add! sp.silent-steps 1 (memory-order relaxed))
                   (atomic-fxbox-fetch-add! sp.verified-commits 1 (memory-order relaxed))
                   (atomic-fxbox-fetch-add! sp.entropy-centibits entropy-centibits (memory-order relaxed))
                   (when (u8vector? tx-frame-u8)
                     (.call sp.emmu enqueue-tx-frame! tx-frame-u8 0 (##u8vector-length tx-frame-u8) 2))
                   (.o (status       := 'l1-slc-narrow)
                       (admitted?    := #t)
                       (route        := route)
                       (slot         := -1)
                       (graduated?   := #f)
                       (gpu-invoked? := #f)
                       (value        := ctx)))
                  ;; Slow Path: 3-Trigger Fault Elevator + 120Hz FrameQuantumBank + L0 Promotion
                  (else
                   (.call sp.emmu elevator-enqueue! actor-id eva foreground? now-us ctx)
                   (let ((ev (epistemic-serving-plane-flush-elevator!
                               sp runnable-symbolic now-us slice-us
                               (lambda (items)
                                 (map
                                   (lambda (it)
                                     (if (procedure? l2-resolve-fn)
                                       (let-values (((val new-proc rid gid)
                                                     (l2-resolve-fn (.@ it eva) (.@ it payload))))
                                         (when (and (fx>= target-slot 0) (procedure? new-proc))
                                           (.call sp.emmu install-l0! target-slot (.@ it eva)
                                                  new-proc #f +emmu-default-trust-radius+ rid gid))
                                         val)
                                       (.@ it payload)))
                                   items)))))
                     (if (not (.@ ev dispatched?))
                       (.o (status       := (if (eq? (.@ ev trigger) 'vsync-frame-bank-denied)
                                              'vsync-deferred
                                              'elevator-queued))
                           (admitted?    := #f)
                           (route        := route)
                           (slot         := target-slot)
                           (graduated?   := #f)
                           (gpu-invoked? := #f)
                           (value        := #f))
                       (let ((val (if (pair? (.@ ev results)) (car (.@ ev results)) ctx)))
                         (atomic-fxbox-fetch-add! sp.verified-commits 1 (memory-order relaxed))
                         (atomic-fxbox-fetch-add! sp.entropy-centibits entropy-centibits (memory-order relaxed))
                         (when (u8vector? tx-frame-u8)
                           (.call sp.emmu enqueue-tx-frame! tx-frame-u8 0 (##u8vector-length tx-frame-u8) 3))
                         (.o (status       := 'l2-elevator-resolved)
                             (admitted?    := #t)
                             (route        := route)
                             (slot         := target-slot)
                             (graduated?   := #f)
                             (gpu-invoked? := #t)
                             (batch-size   := (.@ ev batch-size))
                             (value        := val)))))))))))))))

;; Execute an AOT tail-call morphism cascade with live SRFI-226 L2 fault suspension
;; gated by the 120Hz FrameQuantumBank!
(def (epistemic-serving-plane-cascade! (sp : epistemic-serving-plane)
                                       (slots : :list)
                                       init-ctx
                                       (foreground? : :boolean := #t)
                                       (slice-us : :fixnum := 1000)
                                       (fault-resolve-fn #f))
  (if (not (epistemic-boot-barrier-ready? sp.emmu))
    (values 'boot-barrier-not-ready #f)
    (let ((res
           (.call sp.emmu with-fault-prompt
             (lambda () (.call sp.emmu tail-cascade slots init-ctx))
             (lambda (ev)
               (let ((slot (cadr ev))
                     (acc  (caddr ev))
                     (rk   (cadddr ev)))
                 (atomic-fxbox-fetch-add! sp.srfi-suspensions 1 (memory-order relaxed))
                 (let ((admitted? (fx> (if foreground?
                                         (frame-bank-admit-fg! sp.frame-bank slice-us)
                                         (frame-bank-admit-bg! sp.frame-bank slice-us))
                                       0)))
                   (if (not admitted?)
                     (begin
                       (atomic-fxbox-fetch-add! sp.vsync-denied 1 (memory-order relaxed))
                       'vsync-deferred)
                     (begin
                       (atomic-fxbox-fetch-add! sp.gpu-submits 1 (memory-order relaxed))
                       (rk (if (procedure? fault-resolve-fn)
                             (fault-resolve-fn slot acc)
                             acc))))))))))
      (if (eq? res 'vsync-deferred)
        (values 'vsync-deferred #f)
        (values 'ok res)))))

;; Lock-step milestone seal + Subsumption GC + durable alternating A/B slab commit.
(def (epistemic-serving-plane-seal-checkpoint! (sp : epistemic-serving-plane)
                                               (verified? : :boolean := #t)
                                               (folded-bytes : :fixnum := 2048)
                                               (subsumed-slots : :list := '())
                                               (simulate-crash-stage 'none))
  (lh-coord-epistemic-seal-and-commit!
    sp.coord sp.emmu verified? folded-bytes subsumed-slots
    sp.store-dir sp.model-id sp.grammar-id sp.abi-id simulate-crash-stage))

;; Live Post-Bandwidth Epistemic Telemetry (`VCV`, `NSR`, Boot Barrier, VSync, Ring).
(def (epistemic-serving-plane-metrics (sp : epistemic-serving-plane) (elapsed-sec : :flonum := 1.0))
  (let* ((tot   (atomic-fxbox-ref sp.total-reqs (memory-order acquire)))
         (sil   (atomic-fxbox-ref sp.silent-steps (memory-order acquire)))
         (comm  (atomic-fxbox-ref sp.verified-commits (memory-order acquire)))
         (bits  (fl/ (exact->inexact (atomic-fxbox-ref sp.entropy-centibits (memory-order acquire))) 100.0))
         (vcv   (epistemic-vcv bits comm elapsed-sec))
         (nsr   (epistemic-nsr sil tot)))
    (.o (online?          := (epistemic-boot-barrier-ready? sp.emmu))
        (epoch            := (lh-coord-epoch sp.coord))
        (total-reqs       := tot)
        (silent-steps     := sil)
        (gpu-submits      := (atomic-fxbox-ref sp.gpu-submits (memory-order acquire)))
        (elevator-batches := (atomic-fxbox-ref sp.elevator-batches (memory-order acquire)))
        (srfi-suspensions := (atomic-fxbox-ref sp.srfi-suspensions (memory-order acquire)))
        (dfa-accepted     := (atomic-fxbox-ref sp.dfa-accepted (memory-order acquire)))
        (dfa-rejected     := (atomic-fxbox-ref sp.dfa-rejected (memory-order acquire)))
        (vsync-denied     := (atomic-fxbox-ref sp.vsync-denied (memory-order acquire)))
        (vcv-bits-per-sec := vcv)
        (nsr-ratio        := nsr)
        (emmu-stats       := (.call sp.emmu stats)))))
