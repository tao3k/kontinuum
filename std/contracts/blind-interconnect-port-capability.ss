;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Blind Interconnect Port Capability
;;; (`std/contracts/blind-interconnect-port-capability.ss`, `48.02`).
;;;
;;; Symmetric sibling of `std/contracts/blind-gpu-device-capability.ss`:
;;;   - `BlindInterconnectPortCap.` inherits `CapabilitySliceBase.`
;;;     (`ContractProtocolMixin.`) over 6 blind interconnect primitives
;;;     (`open-endpoint!`, `close-endpoint!`, `post-doorbell!`,
;;;      `harvest-completions!`, `write-arena-slice!`, `read-arena-slice!`).
;;;   - `UnregisteredBlindInterconnectPortCap.` specializes authentic CLOS-MOP
;;;     2-arg multi-dispatch to fail-closed sentinels (`#f`, `(void)`, `-1`).
;;;   - ZERO-SHACKLE FAST PATH: `interconnect-open-endpoint!` resolves a
;;;     `final: #t` `blind-interconnect-endpoint` struct caching direct unboxed
;;;     closures (plus optional direct `##still-copy` backing buffer) so the
;;;     hot data plane pays ZERO CLOS dispatch, ZERO hash lookup, ZERO mutex,
;;;     and ZERO per-frame heap allocation.
;;;   - Strictly ZERO C/FFI, ZERO network protocol/routing/gossip logic,
;;;     ZERO upward imports.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype eql)
        "types.ss"
        "capability-mop.ss")

(export
  ;; Status & Provider Kind Constants (aligned with 48.02 / 48.05 / 48.06 / 48.07)
  +interconnect-arena-total-bytes+ +interconnect-max-uc-qps+ +interconnect-max-harvest-budget+
  +interconnect-max-wr-batch+ +interconnect-post-defer-doorbell+ +interconnect-post-qp-connect+
  +interconnect-post-rx-refill+ +interconnect-ring-telem-offset+ +interconnect-qp-mbox-offset+
  +interconnect-qp-state-reset+ +interconnect-qp-state-init+ +interconnect-qp-state-rtr+
  +interconnect-qp-state-rts+ +interconnect-qp-cmd-magic+
  +interconnect-prov-still-loopback+ +interconnect-prov-file-shm+ +interconnect-prov-ibverbs-uc+
  +interconnect-prov-ascend-p2p+ +interconnect-prov-ip-escape+
  +interconnect-status-ok+ +interconnect-status-ring-full+ +interconnect-status-uc-dropped+
  +interconnect-status-qp-cap-evict+ +interconnect-status-integrity+
  ;; Fast-path zero-shackle endpoint struct
  (struct-out blind-interconnect-endpoint)
  ;; Contract, prototypes & validators
  BlindInterconnectPortContract
  BlindInterconnectPortCap.
  UnregisteredBlindInterconnectPortCap.
  blind-interconnect-op-known?
  blind-interconnect-op-count
  blind-interconnect-slice-valid?
  blind-interconnect-port-sealed?
  ;; Construction & capability registration
  make-blind-interconnect-port-capability
  make-hermetic-blind-interconnect-port-capability
  blind-interconnect-port-capability?
  blind-interconnect-port-capability-id
  register-blind-interconnect-port-capability!
  unregister-blind-interconnect-port-capability!
  active-blind-interconnect-port-capability
  with-blind-interconnect-port-capability
  ;; CLOS-MOP control-plane & direct zero-shackle hot-path accessors
  interconnect-open-endpoint! interconnect-close-endpoint! interconnect-post-doorbell!
  interconnect-harvest-completions! interconnect-write-arena-slice! interconnect-read-arena-slice!
  interconnect-ep-post-doorbell! interconnect-ep-harvest! interconnect-ep-write-slice!
  interconnect-ep-read-slice! interconnect-ep-read-doorbell-stats interconnect-ep-read-rx-refills
  interconnect-ep-post-rx-refill! interconnect-ep-read-qp-state
  interconnect-ep-program-qp-transition! interconnect-ep-bringup-uc-qp! interconnect-ep-close!
  register-interconnect-native-probe! interconnect-probe-native-caps)

(def +interconnect-arena-total-bytes+   33554432) ; 32 MiB (`0x2000000`)
(def +interconnect-max-uc-qps+                10) ; Apple TB5 UC QP ceiling
(def +interconnect-max-harvest-budget+        32) ; 120Hz VSync CQE budget
(def +interconnect-max-wr-batch+              32) ; 1..32 chained-WR doorbell cap
(def +interconnect-post-defer-doorbell+      256) ; bit-8 chained-WR defer flag
(def +interconnect-post-qp-connect+          512) ; bit-9 Verbs QP mailbox doorbell
(def +interconnect-post-rx-refill+          1024) ; bit-10 two-sided UC exact-bucket RX refill
(def +interconnect-ring-telem-offset+        384) ; `kont_ic_ring_t.mmio_doorbells`
(def +interconnect-qp-mbox-offset+          8192) ; `kont_ic_qp_mailbox_t` offset
(def +interconnect-qp-state-reset+             0)
(def +interconnect-qp-state-init+              1)
(def +interconnect-qp-state-rtr+               2)
(def +interconnect-qp-state-rts+               3)
(def +interconnect-qp-cmd-magic+      #x4B515043) ; 'KQPC'

;; Provider kinds.
(def +interconnect-prov-still-loopback+ 0)
(def +interconnect-prov-file-shm+       1)
(def +interconnect-prov-ibverbs-uc+     2)
(def +interconnect-prov-ascend-p2p+     3)
(def +interconnect-prov-ip-escape+      4)

;; Canonical blind doorbell / completion status codes.
(def +interconnect-status-ok+           0)
(def +interconnect-status-ring-full+    1)
(def +interconnect-status-uc-dropped+   2)
(def +interconnect-status-qp-cap-evict+ 3)
(def +interconnect-status-integrity+    4)

;; Zero-shackle hot-path endpoint handle: resolved ONCE at `open-endpoint!` so
;; data-plane TX/RX/harvest never pays CLOS dispatch or hash-table lookup.
(defstruct blind-interconnect-endpoint
  ((provider-kind    : :fixnum)
   (qp-limit         : :fixnum)
   (arena-bytes      : :fixnum)
   (still-buf        : :t)         ; optional `##still-copy` u8vector for 0-copy fast path
   (handle           : :t)         ; opaque backend state
   (post-doorbell-fn : :procedure) ; (ep bucket-cls peer-slot off frame-bytes ticket) => fixnum
   (harvest-fn       : :procedure) ; (ep budget out-tickets-u32 out-statuses-u32) => fixnum
   (write-slice-fn   : :procedure) ; (ep off src-u8 src-off nbytes) => fixnum
   (read-slice-fn    : :procedure) ; (ep off dst-u8 dst-off nbytes) => fixnum
   (close-fn         : :procedure) ; (ep) => void
   (closed-af        : AtomicFxBox))
  id: tao3k/kontinuum#blind-interconnect-endpoint
  final: #t)

(def +blind-interconnect-op-set+
  (let ((ht (make-hash-table-eq size: 16)))
    (for-each (lambda (op) (hash-put! ht op #t))
              '(open-endpoint! close-endpoint! post-doorbell!
                harvest-completions! write-arena-slice! read-arena-slice!))
    ht))

(def (blind-interconnect-op-known? op) => :boolean
  (if (and (symbol? op) (hash-key? +blind-interconnect-op-set+ op)) #t #f))

(def (blind-interconnect-op-count) => :fixnum
  (:- (hash-length +blind-interconnect-op-set+) :fixnum))

(def (blind-interconnect-slice-valid? off nbytes total-len) => :boolean
  (if (and (fixnum? off) (fixnum? nbytes) (fixnum? total-len)
           (fx>= off 0) (fx>= nbytes 0) (fx>= total-len 0)
           (fx<= off total-len)
           (fx<= nbytes (fx- total-len off)))
    #t
    #f))

;; ── 1. Typed POO Record Contract, Prototype & CLOS Multi-Dispatch Sentinels ─

(define-type BlindInterconnectPortContract
  (.mix (Record open-endpoint!:       [ProcedureType]
                close-endpoint!:      [ProcedureType]
                post-doorbell!:       [ProcedureType]
                harvest-completions!: [ProcedureType]
                write-arena-slice!:   [ProcedureType]
                read-arena-slice!:    [ProcedureType])
        CapabilitySliceContract))

(.def (BlindInterconnectPortCap. self [CapabilitySliceBase.])
  feature-name: 'blind-interconnect-port-capability
  slice-name:   'interconnect.blind-port
  .contract:    BlindInterconnectPortContract)

(.def (UnregisteredBlindInterconnectPortCap. self [UnregisteredCapabilitySlice.])
  slice-name: 'interconnect.blind-port)

(without-observation
  (lambda ()
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindInterconnectPortCap.)) (op (eql 'open-endpoint!)) _args) #f)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindInterconnectPortCap.)) (op (eql 'close-endpoint!)) _args) (void))
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindInterconnectPortCap.)) (op (eql 'post-doorbell!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindInterconnectPortCap.)) (op (eql 'harvest-completions!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindInterconnectPortCap.)) (op (eql 'write-arena-slice!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindInterconnectPortCap.)) (op (eql 'read-arena-slice!)) _args) -1)))

(def (make-blind-interconnect-port-capability
       (id : :symbol)
       %open-endpoint! %close-endpoint! %post-doorbell!
       %harvest-completions! %write-arena-slice! %read-arena-slice!)
  (unless (and (symbol? id) (fx> (string-length (symbol->string id)) 0))
    (error "blind interconnect port capability id must be a non-empty symbol" id))
  (unless (and (procedure? %open-endpoint!) (procedure? %close-endpoint!)
               (procedure? %post-doorbell!) (procedure? %harvest-completions!)
               (procedure? %write-arena-slice!) (procedure? %read-arena-slice!))
    (error "all 6 blind interconnect port capability ops must be procedures" id))
  (.mix (.o provider-id:          id
            registered?:          #t
            open-endpoint!:       %open-endpoint!
            close-endpoint!:      %close-endpoint!
            post-doorbell!:       %post-doorbell!
            harvest-completions!: %harvest-completions!
            write-arena-slice!:   %write-arena-slice!
            read-arena-slice!:    %read-arena-slice!)
        BlindInterconnectPortCap.))

(def (blind-interconnect-port-capability? x) => :boolean
  (capability-slice-instance? x BlindInterconnectPortCap.))

(def (blind-interconnect-port-capability-id cap) => :symbol
  (let ((id (.@ cap provider-id)))
    (if (symbol? id) id 'unregistered)))

;; ── 2. Pure-Scheme Hermetic Still-Memory Loopback Provider (0 C/FFI, 0 GC) ──

(def +hermetic-ring-cap+  256)
(def +hermetic-ring-mask+ 255)

(defstruct %hermetic-ring-state
  ((buf         : :u8vector)    ; `##still-copy` 32 MiB (or compact test-size) arena
   (sq-head-af  : AtomicFxBox)
   (sq-tail-af  : AtomicFxBox)
   (sq-tickets  : :u32vector)
   (sq-offsets  : :u32vector)
   (sq-lengths  : :u32vector)
   (sq-peers    : :u32vector)
   (drop-fn     : :t)           ; optional `(lambda (peer-slot offset frame-bytes ticket) => status)`
   (ring-cap    : :fixnum))
  final: #t)

(def (make-hermetic-blind-interconnect-port-capability
       (id : :symbol := 'hermetic-still-interconnect)
       arena-bytes: (arena-bytes : :fixnum := +interconnect-arena-total-bytes+)
       fault-hook:  (fault-hook : :t := #f))
  (let* ((cap-bytes (if (and (fx> arena-bytes 0) (fx<= arena-bytes +interconnect-arena-total-bytes+))
                      arena-bytes
                      +interconnect-arena-total-bytes+))
         (%write!
           (lambda (ep off src src-off nbytes)
             (using (e ep :- blind-interconnect-endpoint)
               (if (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                 -1
                 (let ((dst (:- e.still-buf :u8vector)))
                   (if (and (u8vector? src)
                            (blind-interconnect-slice-valid? off nbytes (u8vector-length dst))
                            (blind-interconnect-slice-valid? src-off nbytes (u8vector-length src)))
                     (begin
                       (when (fx> nbytes 0)
                         (subu8vector-move! src src-off (fx+ src-off nbytes) dst off))
                       0)
                     -1))))))
         (%read!
           (lambda (ep off dst dst-off nbytes)
             (using (e ep :- blind-interconnect-endpoint)
               (if (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                 -1
                 (let ((src (:- e.still-buf :u8vector)))
                   (if (and (u8vector? dst)
                            (blind-interconnect-slice-valid? off nbytes (u8vector-length src))
                            (blind-interconnect-slice-valid? dst-off nbytes (u8vector-length dst)))
                     (begin
                       (when (fx> nbytes 0)
                         (subu8vector-move! src off (fx+ off nbytes) dst dst-off))
                       0)
                     -1))))))
         (%post!
           (lambda (ep _bucket-cls peer-slot off frame-bytes ticket)
             (using (e ep :- blind-interconnect-endpoint)
               (if (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                 +interconnect-status-integrity+
                 (if (and (fx>= peer-slot e.qp-limit)
                          (not (fx= e.provider-kind +interconnect-prov-ip-escape+)))
                   +interconnect-status-qp-cap-evict+
                   (if (not (blind-interconnect-slice-valid? off frame-bytes e.arena-bytes))
                     +interconnect-status-integrity+
                     (using (st (:- e.handle %hermetic-ring-state) :- %hermetic-ring-state)
                       (let* ((tail (atomic-fxbox-ref st.sq-tail-af (memory-order relaxed)))
                              (head (atomic-fxbox-ref st.sq-head-af (memory-order acquire))))
                         (if (fx>= (fx- tail head) st.ring-cap)
                           +interconnect-status-ring-full+
                           (let ((slot (fxand tail +hermetic-ring-mask+)))
                             (u32vector-set! st.sq-tickets slot ticket)
                             (u32vector-set! st.sq-offsets slot off)
                             (u32vector-set! st.sq-lengths slot frame-bytes)
                             (u32vector-set! st.sq-peers   slot peer-slot)
                             (atomic-fxbox-set! st.sq-tail-af (fx+ tail 1) (memory-order release))
                             +interconnect-status-ok+))))))))))
         (%harvest!
           (lambda (ep budget out-tickets out-statuses)
             (using (e ep :- blind-interconnect-endpoint)
               (if (or (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                       (not (u32vector? out-tickets))
                       (not (u32vector? out-statuses)))
                 -1
                 (let ((lim (fxmin (fxmin budget +interconnect-max-harvest-budget+)
                                   (fxmin (u32vector-length out-tickets)
                                          (u32vector-length out-statuses)))))
                   (using (st (:- e.handle %hermetic-ring-state) :- %hermetic-ring-state)
                     (let ((sq-t (atomic-fxbox-ref st.sq-tail-af (memory-order acquire)))
                           (hook st.drop-fn))
                       (let lp ((sq-h (atomic-fxbox-ref st.sq-head-af (memory-order relaxed)))
                                (cnt 0))
                         (if (and (fx< sq-h sq-t) (fx< cnt lim))
                           (let* ((slot (fxand sq-h +hermetic-ring-mask+))
                                  (tkt  (u32vector-ref st.sq-tickets slot))
                                  (off  (u32vector-ref st.sq-offsets slot))
                                  (flen (u32vector-ref st.sq-lengths slot))
                                  (peer (u32vector-ref st.sq-peers   slot))
                                  (rc   (if (procedure? hook)
                                          (let ((r (hook peer off flen tkt)))
                                            (if (fixnum? r) r +interconnect-status-ok+))
                                          +interconnect-status-ok+)))
                             (u32vector-set! out-tickets  cnt tkt)
                             (u32vector-set! out-statuses cnt rc)
                             (lp (fx+ sq-h 1) (fx+ cnt 1)))
                           (begin
                             (when (fx> cnt 0)
                               (atomic-fxbox-set! st.sq-head-af sq-h (memory-order release)))
                             cnt))))))))))
         (%close!
           (lambda (ep)
             (using (e ep :- blind-interconnect-endpoint)
               (atomic-fxbox-set! e.closed-af 1 (memory-order release))
               (set! e.still-buf #f)
               (set! e.handle #f))
             (void)))
         (%open!
           (lambda (prov-kind _path qp-limit)
             (let* ((qpl (if (and (fixnum? qp-limit) (fx> qp-limit 0)) qp-limit +interconnect-max-uc-qps+))
                    (buf (##still-copy (make-u8vector cap-bytes 0)))
                    (st  (make-%hermetic-ring-state
                           buf
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (##still-copy (make-u32vector +hermetic-ring-cap+ 0))
                           (##still-copy (make-u32vector +hermetic-ring-cap+ 0))
                           (##still-copy (make-u32vector +hermetic-ring-cap+ 0))
                           (##still-copy (make-u32vector +hermetic-ring-cap+ 0))
                           fault-hook
                           +hermetic-ring-cap+)))
               (make-blind-interconnect-endpoint
                 (if (fixnum? prov-kind) prov-kind +interconnect-prov-still-loopback+)
                 qpl cap-bytes buf st
                 %post! %harvest! %write! %read! %close!
                 (make-atomic-fxbox 0))))))
    (make-blind-interconnect-port-capability
      id %open! %close! %post! %harvest! %write! %read!)))

;; ── 3. Wait-Free Registration & Scoped Override ─────────────────────────────

(def (register-blind-interconnect-port-capability! cap) => :void
  (unless (blind-interconnect-port-capability? cap)
    (error "register-blind-interconnect-port-capability!: expected BlindInterconnectPortCap." cap))
  (register-capability-slice! 'interconnect.blind-port cap))

(def (unregister-blind-interconnect-port-capability!) => :void
  (unregister-capability-slice! 'interconnect.blind-port))

(def (active-blind-interconnect-port-capability)
  (active-capability-slice 'interconnect.blind-port))

(def (with-blind-interconnect-port-capability cap thunk)
  (unless (procedure? thunk)
    (error "with-blind-interconnect-port-capability requires procedure thunk" thunk))
  (with-capability-slice 'interconnect.blind-port cap thunk))

;; ── 4. CLOS-MOP Control Plane + Direct Zero-Shackle Hot-Path Surface ────────

(def (interconnect-open-endpoint! (prov-kind : :fixnum) path (qp-limit : :fixnum := +interconnect-max-uc-qps+))
  (invoke-capability-slice/fallback 'interconnect.blind-port UnregisteredBlindInterconnectPortCap.
                                    'open-endpoint! prov-kind path qp-limit))

(def (interconnect-close-endpoint! ep)
  (invoke-capability-slice/fallback 'interconnect.blind-port UnregisteredBlindInterconnectPortCap.
                                    'close-endpoint! ep))

(def (interconnect-post-doorbell! ep (bucket-cls : :fixnum) (peer-slot : :fixnum)
                                  (arena-off : :fixnum) (frame-bytes : :fixnum) (ticket : :fixnum)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'interconnect.blind-port UnregisteredBlindInterconnectPortCap.
                                             'post-doorbell! ep bucket-cls peer-slot arena-off frame-bytes ticket)))
    (if (fixnum? r) r -1)))

(def (interconnect-harvest-completions! ep (budget : :fixnum) (out-tickets : :u32vector) (out-statuses : :u32vector)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'interconnect.blind-port UnregisteredBlindInterconnectPortCap.
                                             'harvest-completions! ep budget out-tickets out-statuses)))
    (if (fixnum? r) r -1)))

(def (interconnect-write-arena-slice! ep (arena-off : :fixnum) (src : :u8vector) (src-off : :fixnum) (nbytes : :fixnum)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'interconnect.blind-port UnregisteredBlindInterconnectPortCap.
                                             'write-arena-slice! ep arena-off src src-off nbytes)))
    (if (fixnum? r) r -1)))

(def (interconnect-read-arena-slice! ep (arena-off : :fixnum) (dst : :u8vector) (dst-off : :fixnum) (nbytes : :fixnum)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'interconnect.blind-port UnregisteredBlindInterconnectPortCap.
                                             'read-arena-slice! ep arena-off dst dst-off nbytes)))
    (if (fixnum? r) r -1)))

;; Direct zero-shackle hot-path calls (0 CLOS lookup, 0 `using`, 0 boxing, 0 allocation).
(def (interconnect-ep-post-doorbell! ep bucket-cls peer-slot arena-off frame-bytes ticket)
  ((blind-interconnect-endpoint-post-doorbell-fn ep) ep bucket-cls peer-slot arena-off frame-bytes ticket))

(def (interconnect-ep-harvest! ep budget out-tickets out-statuses)
  ((blind-interconnect-endpoint-harvest-fn ep) ep budget out-tickets out-statuses))

(def (interconnect-ep-write-slice! ep arena-off src src-off nbytes)
  ((blind-interconnect-endpoint-write-slice-fn ep) ep arena-off src src-off nbytes))

(def (interconnect-ep-read-slice! ep arena-off dst dst-off nbytes)
  ((blind-interconnect-endpoint-read-slice-fn ep) ep arena-off dst dst-off nbytes))

(def (%u8-le-u64 (buf : :u8vector) (off : :fixnum)) => :integer
  (let loop ((i 7) (acc 0))
    (if (fx< i 0)
      acc
      (loop (fx- i 1)
            (bitwise-ior (arithmetic-shift acc 8) (u8vector-ref buf (fx+ off i)))))))

(def (%u8-put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (##u8vector-set! buf off (##fxand v #xFF))
  (##u8vector-set! buf (##fx+ off 1) (##fxand (##fxarithmetic-shift-right v 8) #xFF))
  (##u8vector-set! buf (##fx+ off 2) (##fxand (##fxarithmetic-shift-right v 16) #xFF))
  (##u8vector-set! buf (##fx+ off 3) (##fxand (##fxarithmetic-shift-right v 24) #xFF))
  (void))

(def (%u8-ref-u32-le (buf : :u8vector) (off : :fixnum)) => :fixnum
  (##fxior (##u8vector-ref buf off)
           (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ off 1)) 8)
           (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ off 2)) 16)
           (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ off 3)) 24)))

;; Zero-new-FFI read of C11 ring doorbell counters `(mmio-doorbells wrs-posted coalesced-flushes)`.
(def (interconnect-ep-read-doorbell-stats (ep : blind-interconnect-endpoint))
  (let ((buf (make-u8vector 24 0)))
    (if (fx= (interconnect-ep-read-slice! ep +interconnect-ring-telem-offset+ buf 0 24) 0)
      (values (%u8-le-u64 buf 0) (%u8-le-u64 buf 8) (%u8-le-u64 buf 16)) (values 0 0 0))))

;; Zero-new-FFI exact-bucket two-sided UC RX refill (`KONT_IC_POST_RX_REFILL`) & telemetry read.
(def (interconnect-ep-post-rx-refill! (ep : blind-interconnect-endpoint) (bucket-cls : :fixnum)
       (peer-slot : :fixnum) (rx-off : :fixnum) (frame-bytes : :fixnum) (ticket : :fixnum := 0)) => :fixnum
  (interconnect-ep-post-doorbell! ep (fxior +interconnect-post-rx-refill+ (fxand bucket-cls 3)) peer-slot rx-off frame-bytes ticket))
(def (interconnect-ep-read-rx-refills (ep : blind-interconnect-endpoint)) => :integer
  (let ((buf (make-u8vector 8 0)))
    (if (fx= (interconnect-ep-read-slice! ep (fx+ +interconnect-ring-telem-offset+ 24) buf 0 8) 0) (%u8-le-u64 buf 0) 0)))

;; Zero-new-FFI read of Verbs UC QP state (`0=RESET, 1=INIT, 2=RTR, 3=RTS, 4=ERR`).
(def (interconnect-ep-read-qp-state (ep : blind-interconnect-endpoint) (peer-slot : :fixnum)) => :fixnum
  (if (or (fx< peer-slot 0) (fx>= peer-slot +interconnect-max-uc-qps+)) -1
    (let ((buf (make-u8vector 4 0)))
      (if (fx= (interconnect-ep-read-slice! ep (fx+ +interconnect-qp-mbox-offset+ 112 (fx* peer-slot 4)) buf 0 4) 0) (%u8-ref-u32-le buf 0) -1))))

;; Zero-new-FFI single-step Verbs QP mailbox transition (`write-slice!` + `KONT_IC_POST_QP_CONNECT`).
(def (interconnect-ep-program-qp-transition!
       (ep : blind-interconnect-endpoint) (peer-slot : :fixnum) (target-state : :fixnum)
       (remote-qpn : :fixnum) (remote-psn : :fixnum := 1) (remote-lid : :fixnum := 0)
       (gid-index : :fixnum := 0) (path-mtu : :fixnum := 5) (connect-epoch : :fixnum := 1)
       (remote-gid-opt : :t := #f)) => :fixnum
  (if (or (fx< peer-slot 0) (fx>= peer-slot +interconnect-max-uc-qps+))
    +interconnect-status-qp-cap-evict+
    (let ((cmd (make-u8vector 64 0))
          (off (fx+ +interconnect-qp-mbox-offset+ 160 (fx* peer-slot 64))))
      (%u8-put-u32-le! cmd 0 +interconnect-qp-cmd-magic+)
      (%u8-put-u32-le! cmd 4 remote-qpn)
      (%u8-put-u32-le! cmd 8 remote-psn)
      (##u8vector-set! cmd 12 (##fxand remote-lid #xFF))
      (##u8vector-set! cmd 13 (##fxand (##fxarithmetic-shift-right remote-lid 8) #xFF))
      (##u8vector-set! cmd 14 (##fxand gid-index #xFF))
      (##u8vector-set! cmd 15 (##fxand path-mtu #xFF))
      (%u8-put-u32-le! cmd 16 target-state)
      (%u8-put-u32-le! cmd 20 connect-epoch)
      (when (and (u8vector? remote-gid-opt) (fx>= (u8vector-length remote-gid-opt) 16))
        (subu8vector-move! remote-gid-opt 0 16 cmd 24))
      (if (fx= (interconnect-ep-write-slice! ep off cmd 0 64) 0)
        (interconnect-ep-post-doorbell! ep +interconnect-post-qp-connect+ peer-slot off 64 0)
        +interconnect-status-integrity+))))

;; Drive full monotonic Verbs UC QP bring-up `RESET -> INIT -> RTR -> RTS` with 0 new FFI exports.
(def (interconnect-ep-bringup-uc-qp!
       (ep : blind-interconnect-endpoint) (peer-slot : :fixnum)
       (remote-qpn : :fixnum) (remote-psn : :fixnum := 1) (remote-lid : :fixnum := 0)
       (gid-index : :fixnum := 0) (path-mtu : :fixnum := 5) (connect-epoch : :fixnum := 1)
       (remote-gid-opt : :t := #f)) => :fixnum
  (let ((r0 (interconnect-ep-program-qp-transition!
              ep peer-slot +interconnect-qp-state-reset+ 0 0 0 0 path-mtu connect-epoch #f)))
    (if (not (fx= r0 +interconnect-status-ok+)) r0
      (let ((r1 (interconnect-ep-program-qp-transition!
                  ep peer-slot +interconnect-qp-state-init+ remote-qpn remote-psn remote-lid gid-index path-mtu connect-epoch remote-gid-opt)))
        (if (not (fx= r1 +interconnect-status-ok+)) r1
          (let ((r2 (interconnect-ep-program-qp-transition!
                      ep peer-slot +interconnect-qp-state-rtr+ remote-qpn remote-psn remote-lid gid-index path-mtu connect-epoch remote-gid-opt)))
            (if (not (fx= r2 +interconnect-status-ok+)) r2
              (interconnect-ep-program-qp-transition!
                ep peer-slot +interconnect-qp-state-rts+ remote-qpn remote-psn remote-lid gid-index path-mtu connect-epoch remote-gid-opt))))))))

(def (interconnect-ep-close! (ep : blind-interconnect-endpoint)) => :void
  (using (e ep :- blind-interconnect-endpoint)
    (e.close-fn ep))
  (void))

(def %interconnect-native-probe-ab (make-atomic-box #f))

(def (register-interconnect-native-probe! proc) => :void
  (atomic-box-set! %interconnect-native-probe-ab (and (procedure? proc) proc) (memory-order release))
  (void))

(def (interconnect-probe-native-caps)
  (let ((fn (atomic-box-ref %interconnect-native-probe-ab (memory-order acquire))))
    (if (procedure? fn) (fn) #f)))

(for-each materialize-capability-slice!
          (list BlindInterconnectPortCap. UnregisteredBlindInterconnectPortCap.))

(def (blind-interconnect-port-sealed?) => :boolean
  (and (fx= (blind-interconnect-op-count) 6)
       (fx= +interconnect-arena-total-bytes+ 33554432)
       (fx= +interconnect-max-uc-qps+ 10)
       (eq? (.@ BlindInterconnectPortCap. slice-name) 'interconnect.blind-port)
       (eq? (.@ UnregisteredBlindInterconnectPortCap. slice-name) 'interconnect.blind-port)))
