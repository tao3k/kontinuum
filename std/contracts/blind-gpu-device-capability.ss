;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Blind GPU Hardware Device Capability Port
;;; (`std/contracts/blind-gpu-device-capability.ss`).
;;;
;;; Decouples Kontinuum's entire pure-Scheme runtime (`runtime/decode/`,
;;; `runtime/inference-engine/`, `runtime/residency/`, `server/`) from the
;;; 13 raw C/FFI blind hardware primitives in `csrc/ffi-gpu-device.ss`:
;;;   - `BlindGpuDeviceCap.` inherits `CapabilitySliceBase.` (`ContractProtocolMixin.`)
;;;     with checked `:clan/poo/type` `Record` `ProcedureType` contract over all 13 ops.
;;;   - `UnregisteredBlindGpuDeviceCap.` specializes authentic CLOS multi-dispatch
;;;     `(capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql ...)) args)`
;;;     to fail-closed sentinels (`#f`, `(void)`, `-1`) with zero physical mutation.
;;;   - Strictly ONE edge adapter (`runtime/substrate-actuators/blind-gpu-device-adapter.ss`)
;;;     docks the live C/FFI hardware actuator onto this port; tests and simulators
;;;     inject 100% pure-Scheme virtual devices via `with-blind-gpu-device-capability`.
;;;
;;; Proven in `dev/proofs/lean/PhysicalWorldPortDecouplingSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype eql)
        "types.ss"
        "capability-mop.ss")

(export
  BlindGpuDeviceContract
  BlindGpuDeviceCap.
  UnregisteredBlindGpuDeviceCap.
  +hermetic-gpu-max-buf-bytes+
  blind-gpu-op-known?
  blind-gpu-op-count
  blind-gpu-range-valid?
  blind-gpu-device-port-sealed?
  make-blind-gpu-device-capability
  make-hermetic-blind-gpu-device-capability
  hermetic-blind-gpu-stats
  blind-gpu-device-capability?
  blind-gpu-device-capability-id
  register-blind-gpu-device-capability!
  unregister-blind-gpu-device-capability!
  active-blind-gpu-device-capability
  with-blind-gpu-device-capability
  ;; 13 Blind GPU Device Hardware Operations (1:1 with sealed C actuator ABI)
  blind-gpu-dev-create
  blind-gpu-dev-close!
  blind-gpu-dev-alloc-buf!
  blind-gpu-dev-bind-file-range!
  blind-gpu-dev-write-buf!
  blind-gpu-dev-read-buf!
  blind-gpu-dev-copy-buf!
  blind-gpu-dev-load-library!
  blind-gpu-dev-resolve-pso!
  blind-gpu-dev-submit-tape!
  blind-gpu-dev-poll-ticket
  blind-gpu-dev-wait-ticket!
  blind-gpu-dev-release-tickets!)

(declare (block) (standard-bindings) (extended-bindings))

;; Maximum single-buffer allocation permitted in the pure-Scheme hermetic GPU (64 MiB).
(def +hermetic-gpu-max-buf-bytes+ 67108864)

;; Immutable load-time O(1) `eq?` set of the 13 canonical blind GPU operations.
(def +blind-gpu-op-set+
  (let ((ht (make-hash-table-eq size: 32)))
    (for-each (lambda (op) (hash-put! ht op #t))
              '(dev-create dev-close! alloc-buf! bind-file-range!
                write-buf! read-buf! copy-buf! load-library! resolve-pso!
                submit-tape! poll-ticket wait-ticket! release-tickets!))
    ht))

(def (blind-gpu-op-known? op) => :boolean
  (if (and (symbol? op) (hash-key? +blind-gpu-op-set+ op)) #t #f))

(def (blind-gpu-op-count) => :fixnum
  (:- (hash-length +blind-gpu-op-set+) :fixnum))

(def (blind-gpu-range-valid? off nbytes buf-len) => :boolean
  (if (and (fixnum? off) (fixnum? nbytes) (fixnum? buf-len)
           (fx>= off 0) (fx>= nbytes 0) (fx>= buf-len 0)
           (fx<= nbytes (fx- buf-len off)))
    #t
    #f))

;; ── 1. Typed POO Record Contract, Prototype & CLOS Multi-Dispatch Sentinels ─

(define-type BlindGpuDeviceContract
  (.mix (Record dev-create:      [ProcedureType]
                dev-close!:      [ProcedureType]
                alloc-buf!:      [ProcedureType]
                bind-file-range!: [ProcedureType]
                write-buf!:      [ProcedureType]
                read-buf!:       [ProcedureType]
                copy-buf!:       [ProcedureType]
                load-library!:   [ProcedureType]
                resolve-pso!:    [ProcedureType]
                submit-tape!:    [ProcedureType]
                poll-ticket:     [ProcedureType]
                wait-ticket!:    [ProcedureType]
                release-tickets!: [ProcedureType])
        CapabilitySliceContract))

(.def (BlindGpuDeviceCap. self [CapabilitySliceBase.])
  feature-name: 'blind-gpu-device-capability
  slice-name:   'device.blind-gpu
  .contract:    BlindGpuDeviceContract)

(.def (UnregisteredBlindGpuDeviceCap. self [UnregisteredCapabilitySlice.])
  slice-name: 'device.blind-gpu)

;; Authentic CLOS-MOP 2-arg multi-dispatch: exact fail-closed sentinels for all
;; 13 blind GPU primitives when no physical or virtual device provider is docked.
(without-observation
  (lambda ()
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'dev-create)) _args) #f)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'dev-close!)) _args) (void))
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'alloc-buf!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'bind-file-range!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'write-buf!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'read-buf!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'copy-buf!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'load-library!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'resolve-pso!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'submit-tape!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'poll-ticket)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'wait-ticket!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredBlindGpuDeviceCap.)) (op (eql 'release-tickets!)) _args) (void))))

(def (make-blind-gpu-device-capability
       (id : :symbol)
       %dev-create %dev-close! %alloc-buf! %bind-file-range!
       %write-buf! %read-buf! %copy-buf!
       %load-library! %resolve-pso!
       %submit-tape! %poll-ticket %wait-ticket! %release-tickets!)
  (unless (and (symbol? id) (fx> (string-length (symbol->string id)) 0))
    (error "blind GPU device capability id must be a non-empty symbol" id))
  (unless (and (procedure? %dev-create) (procedure? %dev-close!)
               (procedure? %alloc-buf!) (procedure? %bind-file-range!)
               (procedure? %write-buf!) (procedure? %read-buf!) (procedure? %copy-buf!)
               (procedure? %load-library!) (procedure? %resolve-pso!)
               (procedure? %submit-tape!) (procedure? %poll-ticket)
               (procedure? %wait-ticket!) (procedure? %release-tickets!))
    (error "all 13 blind GPU device capability ops must be procedures" id))
  (.mix (.o provider-id:      id
            registered?:      #t
            dev-create:       %dev-create
            dev-close!:       %dev-close!
            alloc-buf!:       %alloc-buf!
            bind-file-range!: %bind-file-range!
            write-buf!:       %write-buf!
            read-buf!:        %read-buf!
            copy-buf!:        %copy-buf!
            load-library!:    %load-library!
            resolve-pso!:     %resolve-pso!
            submit-tape!:     %submit-tape!
            poll-ticket:      %poll-ticket
            wait-ticket!:     %wait-ticket!
            release-tickets!: %release-tickets!)
        BlindGpuDeviceCap.))

(def (blind-gpu-device-capability? x) => :boolean
  (capability-slice-instance? x BlindGpuDeviceCap.))

(def (blind-gpu-device-capability-id cap) => :symbol
  (let ((id (.@ cap provider-id)))
    (if (symbol? id) id 'unregistered)))

;; Wait-free CAS-COW pure-Scheme virtual Blind GPU device provider (ZERO C/FFI).
(def (%gpu-alist-get xs (k : :fixnum))
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((fx= (:- (caar cur) :fixnum) k) (car cur))
      (else (lp (cdr cur))))))

(def (%gpu-alist-set xs (k : :fixnum) v) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse (cons (cons k v) acc)) :list))
      ((fx= (:- (caar cur) :fixnum) k) (:- (append (reverse acc) (cons (cons k v) (cdr cur))) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%gpu-cas-update! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (make-hermetic-blind-gpu-device-capability (id : :symbol := 'hermetic-blind-gpu-device))
  (let ((next-dev  (make-atomic-fxbox 1))
        (next-buf  (make-atomic-fxbox 1))
        (next-pso  (make-atomic-fxbox 1))
        (next-tkt  (make-atomic-fxbox 1))
        (bufs-box  (make-atomic-box '()))
        (libs-box  (make-atomic-box '()))
        (psos-box  (make-atomic-box '()))
        (sub-box   (make-atomic-fxbox 0))
        (closed-b  (make-atomic-fxbox 0)))
    (let ((%buf-ref (lambda (bid)
                      (let ((p (%gpu-alist-get (:- (atomic-box-ref bufs-box (memory-order acquire)) :list) bid)))
                        (and p (cdr p))))))
      (.mix (.o provider-id:          id
                registered?:          #t
                hermetic-bufs-box:    bufs-box
                hermetic-submits-box: sub-box
                hermetic-closed-box:  closed-b
                dev-create:
                  (lambda ()
                    (cons 'hermetic-gpu-dev (atomic-fxbox-fetch-add! next-dev 1 (memory-order relaxed))))
                dev-close!:
                  (lambda (_dev)
                    (atomic-fxbox-fetch-add! closed-b 1 (memory-order acquire-release))
                    (void))
                alloc-buf!:
                  (lambda (_dev nbytes _kind)
                    (if (and (fixnum? nbytes) (fx> nbytes 0) (fx<= nbytes +hermetic-gpu-max-buf-bytes+))
                      (let* ((bid (atomic-fxbox-fetch-add! next-buf 1 (memory-order relaxed)))
                             (u8  (make-u8vector nbytes 0)))
                        ;; O(1) wait-free CAS prepend (monotonic `bid` guarantees uniqueness).
                        (%gpu-cas-update! bufs-box (lambda (xs) (cons (cons bid u8) xs)))
                        bid)
                      -1))
                bind-file-range!:
                  (lambda (_dev path off byte-len)
                    (if (and (string? path) (fx> (string-length path) 0)
                             (integer? off) (>= off 0)
                             (fixnum? byte-len) (fx> byte-len 0) (fx<= byte-len +hermetic-gpu-max-buf-bytes+))
                      (let* ((bid (atomic-fxbox-fetch-add! next-buf 1 (memory-order relaxed)))
                             (u8  (make-u8vector byte-len 0)))
                        (%gpu-cas-update! bufs-box (lambda (xs) (cons (cons bid u8) xs)))
                        bid)
                      -1))
                write-buf!:
                  (lambda (_dev bid off src nbytes)
                    (let ((dst (and (fixnum? bid) (%buf-ref bid))))
                      (if (and (u8vector? dst) (u8vector? src)
                               (blind-gpu-range-valid? off nbytes (u8vector-length dst))
                               (fx<= nbytes (u8vector-length src)))
                        (begin (subu8vector-move! src 0 nbytes dst off) 0)
                        -1)))
                read-buf!:
                  (lambda (_dev bid off dst nbytes)
                    (let ((src (and (fixnum? bid) (%buf-ref bid))))
                      (if (and (u8vector? src) (u8vector? dst)
                               (blind-gpu-range-valid? off nbytes (u8vector-length src))
                               (fx<= nbytes (u8vector-length dst)))
                        (begin (subu8vector-move! src off (fx+ off nbytes) dst 0) 0)
                        -1)))
                copy-buf!:
                  (lambda (_sdev sbid soff _ddev dbid doff nbytes)
                    (let ((src (and (fixnum? sbid) (%buf-ref sbid)))
                          (dst (and (fixnum? dbid) (%buf-ref dbid))))
                      (if (and (u8vector? src) (u8vector? dst)
                               (blind-gpu-range-valid? soff nbytes (u8vector-length src))
                               (blind-gpu-range-valid? doff nbytes (u8vector-length dst)))
                        (begin (subu8vector-move! src soff (fx+ soff nbytes) dst doff) 0)
                        -1)))
                load-library!:
                  (lambda (_dev slot src _fast-math)
                    (if (and (fixnum? slot) (fx>= slot 0) (string? src) (fx> (string-length src) 0))
                      (begin
                        (%gpu-cas-update! libs-box (lambda (xs) (%gpu-alist-set xs slot src)))
                        0)
                      -1))
                resolve-pso!:
                  (lambda (_dev slot fn-name _hc0 _c0 _hc1 _c1)
                    (if (and (fixnum? slot) (fx>= slot 0) (string? fn-name) (fx> (string-length fn-name) 0))
                      (let ((pid (atomic-fxbox-fetch-add! next-pso 1 (memory-order relaxed))))
                        (%gpu-cas-update! psos-box (lambda (xs) (cons (cons pid (cons slot fn-name)) xs)))
                        pid)
                      -1))
                submit-tape!:
                  (lambda (_dev tape n-disp)
                    (if (and (u8vector? tape) (fixnum? n-disp) (fx> n-disp 0))
                      (begin
                        (atomic-fxbox-fetch-add! sub-box n-disp (memory-order acquire-release))
                        (atomic-fxbox-fetch-add! next-tkt 1 (memory-order relaxed)))
                      -1))
                poll-ticket:
                  (lambda (_dev tkt)
                    (if (and (fixnum? tkt) (fx> tkt 0)) 1 -1))
                wait-ticket!:
                  (lambda (_dev tkt)
                    (if (and (fixnum? tkt) (fx> tkt 0)) 0 -1))
                release-tickets!: (lambda (_dev) (void)))
            BlindGpuDeviceCap.))))

(def (hermetic-blind-gpu-stats cap) => :list
  (list (cons 'buffers (length (:- (atomic-box-ref (.@ cap hermetic-bufs-box) (memory-order acquire)) :list)))
        (cons 'submits (atomic-fxbox-ref (.@ cap hermetic-submits-box) (memory-order acquire)))
        (cons 'closes  (atomic-fxbox-ref (.@ cap hermetic-closed-box) (memory-order acquire)))))

;; ── 2. Wait-Free Registry & Scoped Hermetic Override Facade ────────────────

(def (register-blind-gpu-device-capability! cap)
  (register-capability-slice! 'device.blind-gpu cap))
(def (unregister-blind-gpu-device-capability!)
  (unregister-capability-slice! 'device.blind-gpu))
(def (active-blind-gpu-device-capability)
  (active-capability-slice 'device.blind-gpu))
(def (with-blind-gpu-device-capability cap thunk)
  (unless (procedure? thunk)
    (error "with-blind-gpu-device-capability requires procedure thunk" thunk))
  (with-capability-slice 'device.blind-gpu cap thunk))

;; ── 3. CLOS-MOP 13-Primitive Blind GPU Dispatch Surface ────────────────────

(def (blind-gpu-dev-create)
  (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap. 'dev-create))

(def (blind-gpu-dev-close! dev)
  (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap. 'dev-close! dev))

(def (blind-gpu-dev-alloc-buf! dev (nbytes : :integer) (kind : :fixnum)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'alloc-buf! dev nbytes kind)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-bind-file-range! dev (path : :string) (off : :integer) (byte-len : :integer)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'bind-file-range! dev path off byte-len)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-write-buf! dev (buf-id : :fixnum) (off : :integer) src (nbytes : :integer)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'write-buf! dev buf-id off src nbytes)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-read-buf! dev (buf-id : :fixnum) (off : :integer) dst (nbytes : :integer)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'read-buf! dev buf-id off dst nbytes)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-copy-buf! src-dev (src-buf : :fixnum) (src-off : :integer)
                              dst-dev (dst-buf : :fixnum) (dst-off : :integer)
                              (nbytes : :integer)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'copy-buf! src-dev src-buf src-off dst-dev dst-buf dst-off nbytes)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-load-library! dev (slot : :fixnum) (src : :string) (fast-math : :fixnum)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'load-library! dev slot src fast-math)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-resolve-pso! dev (slot : :fixnum) (fn-name : :string)
                                 (hc0 : :fixnum) (c0 : :integer)
                                 (hc1 : :fixnum) (c1 : :integer)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'resolve-pso! dev slot fn-name hc0 c0 hc1 c1)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-submit-tape! dev (tape : :u8vector) (n-disp : :fixnum)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'submit-tape! dev tape n-disp)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-poll-ticket dev (ticket : :fixnum)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'poll-ticket dev ticket)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-wait-ticket! dev (ticket : :fixnum)) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap.
                                             'wait-ticket! dev ticket)))
    (if (fixnum? r) r -1)))

(def (blind-gpu-dev-release-tickets! dev)
  (invoke-capability-slice/fallback 'device.blind-gpu UnregisteredBlindGpuDeviceCap. 'release-tickets! dev))

(for-each materialize-capability-slice! (list BlindGpuDeviceCap. UnregisteredBlindGpuDeviceCap.))

(def (blind-gpu-device-port-sealed?) => :boolean
  (and (fx= (blind-gpu-op-count) 13)
       (fx= +hermetic-gpu-max-buf-bytes+ 67108864)
       (eq? (.@ BlindGpuDeviceCap. slice-name) 'device.blind-gpu)
       (eq? (.@ UnregisteredBlindGpuDeviceCap. slice-name) 'device.blind-gpu)))
