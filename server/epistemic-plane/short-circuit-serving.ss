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
        :std/sync/completion
        :std/sync/mutex-guard
        (only-in :clan/poo/object .o .@ .call .ref)
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/server/delimited-control/epistemic-boot-barrier)

(export
  (struct-out epistemic-serving-plane)
  epistemic-serving-plane-create
  epistemic-serving-plane-perm-dfa
  epistemic-serving-plane-mount-perm-dfa!
  epistemic-serving-plane-boot!
  epistemic-serving-plane-online?
  epistemic-serving-plane-close!
  epistemic-serving-plane-closed?
  epistemic-serving-plane-reset-vsync-frame!
  epistemic-serving-plane-ingest-port!
  epistemic-serving-plane-flush-port!
  epistemic-serving-plane-handle!
  epistemic-serving-plane-handle-fast!
  epistemic-serving-plane-handle-fast-val!
  epistemic-serving-plane-stage-tool!
  epistemic-serving-plane-commit-tools!
  epistemic-serving-plane-guarded-rewind!
  epistemic-serving-plane-admit-handoff!
  epistemic-serving-plane-open-turn!
  epistemic-serving-plane-close-think!
  epistemic-serving-plane-close-turn!
  epistemic-serving-plane-hot-reload-config!
  epistemic-serving-plane-flush-elevator!
  epistemic-serving-plane-cascade!
  epistemic-serving-plane-seal-checkpoint!
  epistemic-serving-plane-metrics)

;; Lock-Free SRFI-230 Atomic Telemetry Counters (`Server.epistemic-plane`):
;; Eliminates non-atomic True-SMP RMW lost updates across concurrent threads
;; while keeping zero hot-path heap allocations (`0 B/op`).
;;   idx 0: total-reqs        idx 1: silent-steps      idx 2: gpu-submits
;;   idx 3: elevator-batches  idx 4: srfi-suspensions  idx 5: dfa-accepted
;;   idx 6: dfa-rejected      idx 7: vsync-denied      idx 8: verified-commits
;;   idx 9: entropy-centibits
(defrules %sp-tel-ref ()
  ((_ v idx) (atomic-fxbox-ref (##vector-ref v idx) (memory-order acquire))))

(defrules %sp-tel-add! ()
  ((_ v idx delta) (atomic-fxbox-fetch-add! (##vector-ref v idx) delta (memory-order relaxed))))

(defrules %sp-tel-inc! ()
  ((_ v idx) (atomic-fxbox-fetch-add! (##vector-ref v idx) 1 (memory-order relaxed))))

(def (%make-sp-telemetry-boxes)
  (let ((v (make-vector 10 #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i 10)
        (vector-set! v i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    v))

;; RT-36a: Per-item completion envelope preventing cross-tenant elevator hijack,
;; wrong-slot L0 poisoning, and lost completions under concurrent slow-path calls.
(defstruct %sp-pending-item
  ((payload     : :t)
   (resolve-fn  : :t)
   (target-slot : :fixnum)
   (drained-b   : :t)
   (done-comp   : :t))
  final: #t)

(defstruct epistemic-serving-plane
  ((module-id         : :string)
   (model-id          : :string)
   (grammar-id        : :string)
   (abi-id            : :string)
   (store-dir         : :string)
   (emmu              : :t)       ;; `ShortCircuitEmmu.` POO instance
   (slab              : :t)       ;; cached `gambit-emmu-slab` (0 POO overhead on fast path)
   (tx-ring           : :t)       ;; cached immortal `still` tx ring
   (online-flag       : :t)       ;; atomic-fxbox (1 once boot barrier open & not closed)
   (closed-flag       : :t)       ;; atomic-fxbox (0=open, 1=closed; exact-once freeze)
   (coord             : :t)       ;; `long-horizon-coordinator`
   (frame-bank        : frame-quantum-bank)
   (effect-ledger     : :t)       ;; immortal 128B `still` ToolEffectLedger
   (handoff-firewall  : :t)       ;; immortal 128B `still` CausalHandoffFirewall
   (config-fence      : :t)       ;; immortal 128B `still` TurnQuiescentConfigFence
   (perm-dfa-box      : :t)       ;; SRFI-230 atomic-box holding optional `perm-byte-dfa`
   (perm-dfa-ver-box  : :t)       ;; SRFI-230 monotonic version counter for `perm-dfa` mounts
   (elevator-mu       : :t)       ;; protects elevator enqueue/drain + `frame-bank` transitions
   (telemetry-u64     : :vector)  ;; 10 SRFI-230 `atomic-fxbox` counters (0 lost SMP RMW)
   (fast-hit-stripes  : :vector)  ;; 16-way 128B-separated Per-CPU fast L0 hit counters
   (fast-hit-pads     : :vector)  ;; retained 128B `still` spacers
   (fast-ent-stripes  : :vector)  ;; 16-way 128B-separated Per-CPU fast entropy deltas
   (fast-ent-pads     : :vector)) ;; retained 128B `still` spacers
  final: #t)

(def (epistemic-serving-plane-create (module-id : :string)
                                     (store-dir : :string)
                                     (model-id : :string)
                                     (grammar-id : :string)
                                     (abi-id : :string)
                                     (max-cells : :fixnum := 256))
  (let* ((emmu    (make-short-circuit-emmu-instance module-id max-cells))
         (st      (.@ emmu state))
         (slab    (hash-ref st 'slab))
         (tx-ring (hash-ref st 'tx-ring))
         (fh-pair (make-padded-cpu-stripes))
         (fe-pair (make-padded-cpu-stripes)))
    ;; RT-36a: Eagerly materialize immutable POO method slots at single-threaded creation
    ;; so concurrent True-SMP callers never race `:clan/poo` lazy slot realization.
    (for-each (lambda (sym) (.ref emmu sym))
              '(route-symbolic-first translate confirm-hit! install-l0!
                elevator-enqueue! elevator-should-dispatch? elevator-drain!
                enqueue-tx-frame! recv-port-into-ring! send-ring-to-port!
                with-fault-prompt tail-cascade stats))
    (for-each (lambda (lvl)
                (.ref lvl 'admit?)
                (.ref lvl 'level-name))
              (list L0MorphismTlbLevel. L1SlcMicroCoreLevel. L2EpistemicFaultLevel.))
    (.ref L0MorphismTlbLevel. 'max-trust-radius)
    (make-epistemic-serving-plane
      module-id model-id grammar-id abi-id store-dir
      emmu slab tx-ring (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-long-horizon-coordinator)
      (frame-quantum-bank-create)
      (tool-effect-ledger-create)
      (causal-handoff-create +TECH-DEFAULT-MAX-ENVELOPE-SLOTS+ #b1111)
      (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+)
      (make-atomic-box #f)
      (make-atomic-fxbox 0)
      (make-mutex 'epistemic-serving-elevator)
      (%make-sp-telemetry-boxes)
      (car fh-pair)
      (cdr fh-pair)
      (car fe-pair)
      (cdr fe-pair))))

(def (epistemic-serving-plane-closed? (sp : epistemic-serving-plane)) => :boolean
  (fx= (atomic-fxbox-ref (epistemic-serving-plane-closed-flag sp) (memory-order acquire)) 1))

;; RT-36c: Exact-once atomic shutdown fence; freezes online flag and fails closed any queued items.
(def (epistemic-serving-plane-close! (sp : epistemic-serving-plane)) => :boolean
  (if (fx= (atomic-fxbox-swap! (epistemic-serving-plane-closed-flag sp) 1 (memory-order acquire-release)) 0)
    (begin
      (atomic-fxbox-set! (epistemic-serving-plane-online-flag sp) 0 (memory-order release))
      (let ((stranded
              (with-owned-mutex-wait (epistemic-serving-plane-elevator-mu sp)
                (.call (epistemic-serving-plane-emmu sp) elevator-drain!))))
        (for-each
          (lambda (it)
            (let ((p (.@ it payload)))
              (when (%sp-pending-item? p)
                (atomic-fxbox-set! (%sp-pending-item-drained-b p) 1 (memory-order release))
                (completion-try-post! (%sp-pending-item-done-comp p) (cons #f 'plane-closed)))))
          stranded))
      #t)
    #f))

(def (epistemic-serving-plane-mount-perm-dfa! (sp : epistemic-serving-plane)
                                              (dfa : perm-byte-dfa)) => :void
  (unless (epistemic-serving-plane-closed? sp)
    (atomic-box-set! (epistemic-serving-plane-perm-dfa-box sp) dfa (memory-order release))
    (atomic-fxbox-fetch-add! (epistemic-serving-plane-perm-dfa-ver-box sp) 1 (memory-order release)))
  (void))

(def (%sp-load-perm-dfa (sp : epistemic-serving-plane))
  (atomic-box-ref (epistemic-serving-plane-perm-dfa-box sp) (memory-order acquire)))

;; Backward-compatible wait-free acquire reader for mounted `perm-byte-dfa`.
(def (epistemic-serving-plane-perm-dfa (sp : epistemic-serving-plane))
  (%sp-load-perm-dfa sp))

(def (epistemic-serving-plane-online? (sp : epistemic-serving-plane)) => :boolean
  (and (not (epistemic-serving-plane-closed? sp))
       (fx= (atomic-fxbox-ref sp.online-flag (memory-order acquire)) 1)
       (epistemic-boot-barrier-ready? sp.emmu)))

;; REQ-EZPR-5 Boot Barrier: derives 4-tuple provenance seal via `Runtime.evidence`,
;; hydrates & re-binds canonical closures, and atomically opens the serving plane.
(def (epistemic-serving-plane-boot! (sp : epistemic-serving-plane)
                                    (policy-epoch : :fixnum)
                                    (resolve-morphism #f))
  (if (epistemic-serving-plane-closed? sp)
    (.o (ready? := #f) (status := 'plane-closed))
    (let* ((seal (evidence-store-build-provenance-seal
                   sp.model-id sp.grammar-id sp.abi-id policy-epoch))
           (res  (epistemic-boot-barrier-hydrate-and-open!
                   sp.emmu sp.store-dir seal resolve-morphism)))
      (when (and (not (epistemic-serving-plane-closed? sp))
                 (epistemic-boot-barrier-ready? sp.emmu))
        (atomic-fxbox-set! sp.online-flag 1 (memory-order release)))
      res)))

;; RT-36b: Serialize `frame-bank` tick reset under `elevator-mu` (`:std/sync/mutex-guard`).
(def (epistemic-serving-plane-reset-vsync-frame! (sp : epistemic-serving-plane)
                                                 (frame-epoch : :fixnum)
                                                 (fg-waiting : :fixnum := 0)
                                                 (host-pressure : :fixnum := 0))
  => :void
  (unless (epistemic-serving-plane-closed? sp)
    (with-owned-mutex-wait sp.elevator-mu
      (unless (epistemic-serving-plane-closed? sp)
        (frame-bank-reset-tick! sp.frame-bank fg-waiting host-pressure)
        (when (fx>= frame-epoch 0)
          (frame-quantum-bank-frame-epoch-set! sp.frame-bank frame-epoch)))))
  (void))

;; Zero-GC direct port ingest into pre-allocated immortal `still` `u8vector` `rx-ring`.
(def (epistemic-serving-plane-ingest-port! (sp : epistemic-serving-plane)
                                           port (want-len : :fixnum) (flags : :fixnum := 0))
  => :fixnum
  (:- (.call sp.emmu recv-port-into-ring! port want-len flags) :fixnum))

;; Zero-GC direct port flush out of pre-allocated immortal `still` `u8vector` `tx-ring`.
(def (epistemic-serving-plane-flush-port! (sp : epistemic-serving-plane) port)
  (.call sp.emmu send-ring-to-port! port))

;; Resolve one drained item using its own `%sp-pending-item` envelope when present
;; (eliminating cross-tenant hijack & wrong-slot L0 install), or the caller's
;; `l2-batch-resolve-fn` for raw direct elevator callers.
(def (%sp-resolve-pending-item! (sp : epistemic-serving-plane) it (p : %sp-pending-item))
  (let* ((rfn   (%sp-pending-item-resolve-fn p))
         (tslot (%sp-pending-item-target-slot p))
         (pay   (%sp-pending-item-payload p))
         (comp  (%sp-pending-item-done-comp p)))
    (with-catch
      (lambda (e)
        (completion-try-post! comp (cons #f e))
        #f)
      (lambda ()
        (let ((val
               (if (procedure? rfn)
                 (let-values (((v new-proc rid gid) (rfn (.@ it eva) pay)))
                   (when (and (fx>= tslot 0) (procedure? new-proc)
                              (not (epistemic-serving-plane-closed? sp)))
                     (with-owned-mutex-wait (epistemic-serving-plane-elevator-mu sp)
                       (unless (epistemic-serving-plane-closed? sp)
                         (.call sp.emmu install-l0! tslot (.@ it eva)
                                new-proc #f +emmu-default-trust-radius+ rid gid))))
                   v)
                 pay)))
          (completion-try-post! comp (cons #t val))
          val)))))

;; Drain the 3-Trigger Fault Elevator through the 120Hz Global FrameQuantumBank
;; under `:std/sync/mutex-guard` (`with-owned-mutex-wait`, race-free SMP drain/re-enqueue).
(def (epistemic-serving-plane-flush-elevator! (sp : epistemic-serving-plane)
                                              (runnable-symbolic : :fixnum)
                                              (now-us : :fixnum)
                                              (slice-us : :fixnum)
                                              (l2-batch-resolve-fn #f))
  (let-values (((dispatched? trigger items)
                (with-owned-mutex-wait sp.elevator-mu
                  (if (epistemic-serving-plane-closed? sp)
                    (values #f 'plane-closed '())
                    (let ((trig (.call sp.emmu elevator-should-dispatch? runnable-symbolic now-us)))
                      (if (not trig)
                        (values #f #f '())
                        (let* ((drained (.call sp.emmu elevator-drain!))
                               (has-fg? (let lp ((xs drained))
                                          (cond ((null? xs) #f)
                                                ((.@ (car xs) foreground?) #t)
                                                (else (lp (cdr xs))))))
                               (admitted? (fx> (if has-fg?
                                                 (frame-bank-admit-fg! sp.frame-bank slice-us)
                                                 (frame-bank-admit-bg! sp.frame-bank slice-us))
                                               0)))
                          (if (not admitted?)
                            (begin
                              (%sp-tel-inc! sp.telemetry-u64 7)
                              (for-each
                                (lambda (it)
                                  (.call sp.emmu elevator-enqueue!
                                         (.@ it actor-id) (.@ it eva) (.@ it foreground?)
                                         (.@ it enqueue-us) (.@ it payload)))
                                drained)
                              (values #f 'vsync-frame-bank-denied drained))
                            (begin
                              (for-each
                                (lambda (it)
                                  (let ((p (.@ it payload)))
                                    (when (%sp-pending-item? p)
                                      (atomic-fxbox-set! (%sp-pending-item-drained-b p) 1 (memory-order release)))))
                                drained)
                              (%sp-tel-inc! sp.telemetry-u64 3)
                              (%sp-tel-inc! sp.telemetry-u64 2)
                              (values #t trig drained))))))))))
    (cond
      ((not dispatched?)
       (.o (dispatched? := #f) (trigger := trigger)
           (batch-size := (length items)) (results := '())))
      (else
       (let ((has-envelopes?
              (let lp ((xs items))
                (cond ((null? xs) #f)
                      ((%sp-pending-item? (.@ (car xs) payload)) #t)
                      (else (lp (cdr xs)))))))
         (let ((out
                (if has-envelopes?
                  (map
                    (lambda (it)
                      (let ((p (.@ it payload)))
                        (if (%sp-pending-item? p)
                          (%sp-resolve-pending-item! sp it p)
                          (if (procedure? l2-batch-resolve-fn)
                            (let ((r (l2-batch-resolve-fn (list it))))
                              (if (pair? r) (car r) p))
                            p))))
                    items)
                  (if (procedure? l2-batch-resolve-fn)
                    (l2-batch-resolve-fn items)
                    (map (lambda (it) (.@ it payload)) items)))))
           (.o (dispatched? := #t)
               (trigger     := trigger)
               (batch-size  := (length items))
               (results     := out))))))))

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
  (if (or (epistemic-serving-plane-closed? sp)
          (not (epistemic-boot-barrier-ready? sp.emmu)))
    (.o (status := (if (epistemic-serving-plane-closed? sp) 'plane-closed 'boot-barrier-not-ready))
        (admitted? := #f) (value := #f))
    (begin
      (%sp-tel-inc! sp.telemetry-u64 0)
      ;; Stage 1: Zero-copy `___PERM` CSR Grammar DFA gate (0 B/op, 0 GC).
      (let* ((dfa (%sp-load-perm-dfa sp))
             (dfa-ok?
               (if (and (perm-byte-dfa? dfa) (u8vector? dfa-bytes))
                 (let ((st (byte-dfa-perm-match-bytes
                             dfa 0 dfa-bytes 0 (##u8vector-length dfa-bytes))))
                   (if (and (fx>= st 0) (byte-dfa-perm-accept? dfa st))
                     (begin
                       (%sp-tel-inc! sp.telemetry-u64 5)
                       #t)
                     (begin
                       (%sp-tel-inc! sp.telemetry-u64 6)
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
                     (%sp-tel-inc! sp.telemetry-u64 1)
                     (%sp-tel-inc! sp.telemetry-u64 8)
                     (%sp-tel-add! sp.telemetry-u64 9 entropy-centibits)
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
                   (%sp-tel-inc! sp.telemetry-u64 1)
                   (%sp-tel-inc! sp.telemetry-u64 8)
                   (%sp-tel-add! sp.telemetry-u64 9 entropy-centibits)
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
                  ;; RT-36a: Synchronized enqueue + per-item completion envelope guarantees
                  ;; zero cross-tenant result hijack, zero wrong-slot L0 poisoning, zero lost wakeup.
                  (else
                   (let* ((pending (make-%sp-pending-item
                                     ctx l2-resolve-fn target-slot
                                     (make-atomic-fxbox 0)
                                     (make-completion 'sp-l2-item)))
                          (enq-ok? (with-owned-mutex-wait sp.elevator-mu
                                     (if (epistemic-serving-plane-closed? sp)
                                       #f
                                       (begin
                                         (.call sp.emmu elevator-enqueue!
                                                actor-id eva foreground? now-us pending)
                                         #t)))))
                     (if (not enq-ok?)
                       (.o (status := 'plane-closed) (admitted? := #f) (route := route)
                           (slot := target-slot) (graduated? := #f) (gpu-invoked? := #f) (value := #f))
                       (let* ((ev (epistemic-serving-plane-flush-elevator!
                                    sp runnable-symbolic now-us slice-us #f))
                              (drained? (fx= (atomic-fxbox-ref (%sp-pending-item-drained-b pending)
                                                               (memory-order acquire))
                                             1)))
                         (if (not drained?)
                           (.o (status       := (if (eq? (.@ ev trigger) 'vsync-frame-bank-denied)
                                                  'vsync-deferred
                                                  'elevator-queued))
                               (admitted?    := #f)
                               (route        := route)
                               (slot         := target-slot)
                               (graduated?   := #f)
                               (gpu-invoked? := #f)
                               (value        := #f))
                           (let ((res-pair (completion-wait! (%sp-pending-item-done-comp pending))))
                             (if (not (and (pair? res-pair) (car res-pair)))
                               (.o (status       := (if (and (pair? res-pair) (eq? (cdr res-pair) 'plane-closed))
                                                      'plane-closed
                                                      'l2-resolve-failed))
                                   (admitted?    := #f)
                                   (route        := route)
                                   (slot         := target-slot)
                                   (graduated?   := #f)
                                   (gpu-invoked? := #t)
                                   (value        := #f))
                               (let ((val (cdr res-pair)))
                                 (%sp-tel-inc! sp.telemetry-u64 8)
                                 (%sp-tel-add! sp.telemetry-u64 9 entropy-centibits)
                                 (when (u8vector? tx-frame-u8)
                                   (.call sp.emmu enqueue-tx-frame! tx-frame-u8 0 (##u8vector-length tx-frame-u8) 3))
                                 (.o (status       := 'l2-elevator-resolved)
                                     (admitted?    := #t)
                                     (route        := route)
                                     (slot         := target-slot)
                                     (graduated?   := #f)
                                     (gpu-invoked? := #t)
                                     (batch-size   := (fxmax 1 (.@ ev batch-size)))
                                     (value        := val)))))))))))))))))))

;; Fixed-arity zero-allocation Pillar-1 core for L0 Short-Circuit Serving (`0 B/op`, `0 GC`,
;; `0` cross-core contention via 128B-separated Per-CPU striped counters).
(def (%epistemic-serving-plane-handle-fast-val-core!
       sp split-merkle-spine choice-context intent-schema invariant-mask
       fwht-lanes intent-open? ctx dfa-bytes tx-frame-u8 entropy-centibits)
  (if (not (##fx= (atomic-fxbox-ref (epistemic-serving-plane-online-flag sp) (memory-order acquire)) 1))
    #f
    (let* ((tel (epistemic-serving-plane-telemetry-u64 sp))
           (dfa (%sp-load-perm-dfa sp))
           (dfa-ok?
             (if (and dfa (u8vector? dfa-bytes))
               (let ((st (byte-dfa-perm-match-bytes
                           dfa 0 dfa-bytes 0 (##u8vector-length dfa-bytes))))
                 (if (and (##fx>= st 0) (byte-dfa-perm-accept? dfa st))
                   (begin (%sp-tel-inc! tel 5) #t)
                   (begin (%sp-tel-inc! tel 6) #f)))
               #t)))
      (if (or (not dfa-ok?) intent-open?)
        (begin (%sp-tel-inc! tel 0) #f)
        (let* ((slab (epistemic-serving-plane-slab sp))
               (key  (##fxxor (##fxxor (mask-unboxed-lane split-merkle-spine)
                                       (##fxarithmetic-shift (##fxand intent-schema #xFFFFF) 20))
                              (##fxand choice-context #xFFFFF)))
               (slot (gambit-emmu-slab-dir-lookup slab key)))
          (if (##fx< slot 0)
            (begin (%sp-tel-inc! tel 0) #f)
            (let ((handler (gambit-emmu-slab-lookup-proc-fast
                             slab slot split-merkle-spine invariant-mask intent-schema fwht-lanes)))
              (if handler
                (let ((val (handler ctx)))
                  (gambit-emmu-slab-record-clean-hit! slab slot)
                  (padded-cpu-stripe-add! (epistemic-serving-plane-fast-hit-stripes sp) 1)
                  (unless (##fx= entropy-centibits 100)
                    (padded-cpu-stripe-add! (epistemic-serving-plane-fast-ent-stripes sp)
                                            (##fx- entropy-centibits 100)))
                  (when (u8vector? tx-frame-u8)
                    (still-byte-ring-try-enqueue-slice!
                      (epistemic-serving-plane-tx-ring sp) tx-frame-u8 0 (##u8vector-length tx-frame-u8) 1))
                  val)
                (begin (%sp-tel-inc! tel 0) #f)))))))))

;; Single-value zero-GC fast path (`0.00 B/op`, `0 GC` on graduated L0 slots).
(def (epistemic-serving-plane-handle-fast-val! sp
                                               split-merkle-spine
                                               choice-context
                                               intent-schema
                                               invariant-mask
                                               fwht-lanes
                                               intent-open?
                                               ctx
                                               (dfa-bytes #f)
                                               (tx-frame-u8 #f)
                                               (entropy-centibits 100))
  (%epistemic-serving-plane-handle-fast-val-core!
    sp split-merkle-spine choice-context intent-schema invariant-mask
    fwht-lanes intent-open? ctx dfa-bytes tx-frame-u8 entropy-centibits))

;; Fixed-arity zero-dispatch core returning `(values status slot val)`.
(def (%epistemic-serving-plane-handle-fast-core!
       sp split-merkle-spine choice-context intent-schema invariant-mask
       fwht-lanes intent-open? ctx dfa-bytes tx-frame-u8 entropy-centibits)
  (if (not (##fx= (atomic-fxbox-ref (epistemic-serving-plane-online-flag sp) (memory-order acquire)) 1))
    (values 'boot-barrier-not-ready -1 #f)
    (let* ((tel (epistemic-serving-plane-telemetry-u64 sp))
           (dfa (%sp-load-perm-dfa sp))
           (dfa-ok?
             (if (and dfa (u8vector? dfa-bytes))
               (let ((st (byte-dfa-perm-match-bytes
                           dfa 0 dfa-bytes 0 (##u8vector-length dfa-bytes))))
                 (if (and (##fx>= st 0) (byte-dfa-perm-accept? dfa st))
                   (begin (%sp-tel-inc! tel 5) #t)
                   (begin (%sp-tel-inc! tel 6) #f)))
               #t)))
      (if (not dfa-ok?)
        (begin (%sp-tel-inc! tel 0) (values 'perm-dfa-rejected -1 #f))
        (if intent-open?
          (begin (%sp-tel-inc! tel 0) (values 'l2-fault -1 #f))
          (let* ((slab (epistemic-serving-plane-slab sp))
                 (key  (##fxxor (##fxxor (mask-unboxed-lane split-merkle-spine)
                                         (##fxarithmetic-shift (##fxand intent-schema #xFFFFF) 20))
                                (##fxand choice-context #xFFFFF)))
                 (slot (gambit-emmu-slab-dir-lookup slab key)))
            (if (##fx< slot 0)
              (begin (%sp-tel-inc! tel 0) (values 'l2-fault -1 #f))
              (let ((handler (gambit-emmu-slab-lookup-proc-fast
                               slab slot split-merkle-spine invariant-mask intent-schema fwht-lanes)))
                (if handler
                  (let ((val (handler ctx)))
                    (gambit-emmu-slab-record-clean-hit! slab slot)
                    (padded-cpu-stripe-add! (epistemic-serving-plane-fast-hit-stripes sp) 1)
                    (unless (##fx= entropy-centibits 100)
                      (padded-cpu-stripe-add! (epistemic-serving-plane-fast-ent-stripes sp)
                                              (##fx- entropy-centibits 100)))
                    (when (u8vector? tx-frame-u8)
                      (still-byte-ring-try-enqueue-slice!
                        (epistemic-serving-plane-tx-ring sp) tx-frame-u8 0 (##u8vector-length tx-frame-u8) 1))
                    (values 'l0-short-circuit slot val))
                  (begin
                    (%sp-tel-inc! tel 0)
                    (values 'l2-fault slot #f)))))))))))

;; Zero-Alloc Flat Fast Path for L0 Short-Circuit Serving:
;; Bypasses POO `.call`/`.o` dict allocations on the hot path by driving
;; `byte-dfa-perm-match-bytes`, `gambit-emmu-slab-dir-lookup`,
;; `gambit-emmu-slab-lookup-tlb`, `gambit-emmu-slab-record-clean-hit!`, and
;; `still-byte-ring-try-enqueue-slice!` directly. Returns `(values status slot val)`.
(def (epistemic-serving-plane-handle-fast! sp
                                           split-merkle-spine
                                           choice-context
                                           intent-schema
                                           invariant-mask
                                           fwht-lanes
                                           intent-open?
                                           ctx
                                           (dfa-bytes #f)
                                           (tx-frame-u8 #f)
                                           (entropy-centibits 100))
  (%epistemic-serving-plane-handle-fast-core!
    sp split-merkle-spine choice-context intent-schema invariant-mask
    fwht-lanes intent-open? ctx dfa-bytes tx-frame-u8 entropy-centibits))

;; External tool-effect staging, winner commit & guarded rewind compensation
;; directly on the serving plane's immortal 128B `still` ledger.
(def (epistemic-serving-plane-stage-tool! (sp : epistemic-serving-plane)
                                          (eff-bit : :fixnum)
                                          (irreversible? : :boolean := #f)) => :boolean
  (tool-effect-ledger-stage! sp.effect-ledger eff-bit irreversible?))

(def (epistemic-serving-plane-commit-tools! (sp : epistemic-serving-plane)
                                            (branch-epoch : :fixnum)
                                            (verified? : :boolean)
                                            (tool-pos : :fixnum := 0)) => :boolean
  (tool-effect-ledger-commit-winner! sp.effect-ledger branch-epoch verified? tool-pos))

(def (epistemic-serving-plane-guarded-rewind! (sp : epistemic-serving-plane)
                                              (target-pos : :fixnum)
                                              (sse-flushed-pos : :fixnum)
                                              (rewind-mask : :fixnum)) => :boolean
  (tool-effect-ledger-guarded-rewind-compensate!
    sp.effect-ledger target-pos sse-flushed-pos rewind-mask))

;; Admit typed O(1) causal-contract handoff envelope from a specialist agent,
;; enforcing world-epoch, dirty-cone, think-closed, and live-tool checks.
(def (epistemic-serving-plane-admit-handoff! (sp : epistemic-serving-plane) env) => :boolean
  (causal-handoff-admit-envelope! sp.handoff-firewall env sp.effect-ledger))

;; Ceiling XXX (M22a-M22c): Turn-quiescent live config governance directly on the
;; serving plane's immortal 128B `still` fence.
(def (epistemic-serving-plane-open-turn! (sp : epistemic-serving-plane)) => :boolean
  (turn-config-fence-open-turn! sp.config-fence))

(def (epistemic-serving-plane-close-think! (sp : epistemic-serving-plane)) => :boolean
  (turn-config-fence-close-think! sp.config-fence))

(def (epistemic-serving-plane-close-turn! (sp : epistemic-serving-plane)) => :boolean
  (turn-config-fence-close-turn! sp.config-fence))

(def (epistemic-serving-plane-hot-reload-config! (sp : epistemic-serving-plane)
                                                 (enable-thinking? : :boolean)
                                                 (proj-mode : :fixnum)
                                                 (gdn-target : :fixnum))
  (turn-config-fence-apply-reload! sp.config-fence enable-thinking? proj-mode gdn-target))

;; Execute an AOT tail-call morphism cascade with live SRFI-226 L2 fault suspension
;; gated by the 120Hz FrameQuantumBank!
(def (epistemic-serving-plane-cascade! (sp : epistemic-serving-plane)
                                       (slots : :list)
                                       init-ctx
                                       (foreground? : :boolean := #t)
                                       (slice-us : :fixnum := 1000)
                                       (fault-resolve-fn #f))
  (if (or (epistemic-serving-plane-closed? sp)
          (not (epistemic-boot-barrier-ready? sp.emmu)))
    (values (if (epistemic-serving-plane-closed? sp) 'plane-closed 'boot-barrier-not-ready) #f)
    (let ((res
           (.call sp.emmu with-fault-prompt
             (lambda () (.call sp.emmu tail-cascade slots init-ctx))
             (lambda (ev)
               (let ((slot (cadr ev))
                     (acc  (caddr ev))
                     (rk   (cadddr ev)))
                 (%sp-tel-inc! sp.telemetry-u64 4)
                 ;; RT-36b: Serialize `frame-bank` admission under `elevator-mu`.
                 (let ((admitted?
                        (with-owned-mutex-wait sp.elevator-mu
                          (if (epistemic-serving-plane-closed? sp)
                            #f
                            (fx> (if foreground?
                                   (frame-bank-admit-fg! sp.frame-bank slice-us)
                                   (frame-bank-admit-bg! sp.frame-bank slice-us))
                                 0)))))
                   (if (not admitted?)
                     (begin
                       (%sp-tel-inc! sp.telemetry-u64 7)
                       'vsync-deferred)
                     (begin
                       (%sp-tel-inc! sp.telemetry-u64 2)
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
  (if (epistemic-serving-plane-closed? sp)
    (.o (ok? := #f) (status := 'plane-closed))
    (lh-coord-epistemic-seal-and-commit!
      sp.coord sp.emmu verified? folded-bytes subsumed-slots
      sp.store-dir sp.model-id sp.grammar-id sp.abi-id simulate-crash-stage)))

;; Live Post-Bandwidth Epistemic Telemetry (`VCV`, `NSR`, Boot Barrier, VSync, Ring, M10/M11/M22).
(def (epistemic-serving-plane-metrics (sp : epistemic-serving-plane) (elapsed-sec : :flonum := 1.0))
  (let* ((tel   sp.telemetry-u64)
         (fhits (padded-cpu-stripe-sum sp.fast-hit-stripes))
         (fent  (fx+ (fx* fhits 100) (padded-cpu-stripe-sum sp.fast-ent-stripes)))
         (tot   (fx+ (%sp-tel-ref tel 0) fhits))
         (sil   (fx+ (%sp-tel-ref tel 1) fhits))
         (comm  (fx+ (%sp-tel-ref tel 8) fhits))
         (bits  (fl/ (exact->inexact (fx+ (%sp-tel-ref tel 9) fent)) 100.0))
         (vcv   (epistemic-vcv bits comm elapsed-sec))
         (nsr   (epistemic-nsr sil tot)))
    (.o (online?             := (epistemic-boot-barrier-ready? sp.emmu))
        (epoch               := (lh-coord-epoch sp.coord))
        (total-reqs          := tot)
        (silent-steps        := sil)
        (gpu-submits         := (%sp-tel-ref tel 2))
        (elevator-batches    := (%sp-tel-ref tel 3))
        (srfi-suspensions    := (%sp-tel-ref tel 4))
        (dfa-accepted        := (%sp-tel-ref tel 5))
        (dfa-rejected        := (%sp-tel-ref tel 6))
        (vsync-denied        := (%sp-tel-ref tel 7))
        (vcv-bits-per-sec    := vcv)
        (nsr-ratio           := nsr)
        (effect-ledger-safe? := (tool-effect-ledger-safe? sp.effect-ledger))
        (handoff-safe?       := (causal-handoff-safe? sp.handoff-firewall))
        (config-fence-safe?  := (turn-config-fence-safe? sp.config-fence))
        (config-live-gen     := (turn-config-fence-live-gen sp.config-fence))
        (config-soft-limit   := (turn-config-fence-soft-limit sp.config-fence))
        (emmu-stats          := (.call sp.emmu stats)))))
