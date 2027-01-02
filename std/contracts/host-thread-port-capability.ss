;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host OS/VM Thread & Scheduler Port Capability
;;; (`std/contracts/host-thread-port-capability.ss`).
;;;
;;; Encapsulates ALL 14 Gambit/OS thread-lifecycle, cooperative-yield,
;;; thread-identity, actor-spawn, and mailbox primitives behind Tier-1
;;; `HostThreadCap.` (`host.thread`, slice #16 of `HermeticWorldCap.` /
;;; slice #26 of `TotalHermeticWorldCap.`):
;;;   - `host-thread-make`, `host-thread-start!`, `host-thread-join!`,
;;;     `host-thread-terminate!`, `host-thread-yield!`
;;;   - `host-thread-current`, `host-thread-current-id`
;;;   - `host-thread-state`, `host-thread-terminated?`, `host-thread-alive?`
;;;   - `host-thread-spawn`, `host-thread-spawn/name`
;;;   - `host-thread-send`, `host-thread-receive`
;;;
;;; Proven in `dev/proofs/lean/TotalThreadSocketAndAdapterBoundaryClosureSafety.lean`.
;;; Strictly ZERO upward imports, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix .slot? object?)
        (only-in :clan/poo/type define-type Record)
        (only-in :tao3k/kontinuum/std/types/still-slab still-slab-set-yield-hook!)
        "types.ss"
        "capability-mop.ss")

(export
  HostThreadContract
  HostThreadCap.
  DefaultHostThreadCap.
  make-host-thread-capability
  make-hermetic-host-thread-capability
  host-thread-capability?
  register-host-thread-capability!
  unregister-host-thread-capability!
  active-host-thread-capability
  with-host-thread-capability
  hermetic-virtual-thread?
  hermetic-virtual-thread-id
  hermetic-virtual-thread-name
  hermetic-virtual-thread-state
  hermetic-host-thread-spawn-count
  hermetic-host-thread-yield-count
  host-thread-make
  host-thread-start!
  host-thread-join!
  host-thread-terminate!
  host-thread-yield!
  host-thread-current
  host-thread-current-id
  host-thread-state
  host-thread-terminated?
  host-thread-alive?
  host-thread-spawn
  host-thread-spawn/name
  host-thread-send
  host-thread-receive)

(declare (block) (standard-bindings) (extended-bindings))

(define-type HostThreadContract
  (.mix (Record make-thread:       [ProcedureType]
                start-thread!:     [ProcedureType]
                join-thread!:      [ProcedureType]
                terminate-thread!: [ProcedureType]
                yield!:            [ProcedureType]
                current-thread:    [ProcedureType]
                current-thread-id: [ProcedureType]
                thread-state:      [ProcedureType]
                thread-terminated?: [ProcedureType]
                thread-alive?:     [ProcedureType]
                spawn:             [ProcedureType]
                spawn/name:        [ProcedureType]
                thread-send:       [ProcedureType]
                thread-receive:    [ProcedureType])
        CapabilitySliceContract))

(.def (HostThreadCap. self [CapabilitySliceBase.])
  feature-name: 'host-thread-capability
  slice-name:   'host.thread
  .contract:    HostThreadContract)

;; ── Native Gambit/OS VM direct path Implementations ──────────────────────────

(def (%host-make-thread thunk rest)
  (cond
    ((null? rest)       (make-thread thunk))
    ((null? (cdr rest)) (make-thread thunk (car rest)))
    (else               (make-thread thunk (car rest) (cadr rest)))))

(def (%host-start-thread! th) (thread-start! th))

(def (%host-join-thread! th rest)
  (cond
    ((null? rest)       (thread-join! th))
    ((null? (cdr rest)) (thread-join! th (car rest)))
    (else               (thread-join! th (car rest) (cadr rest)))))

(def (%host-terminate-thread! th) (thread-terminate! th))
(def (%host-yield!) => :void (thread-yield!) (void))
(def (%host-current-thread) (current-thread))

(def (%host-current-thread-id) => :fixnum
  (fxmax 1 (fxand (##object->serial-number (current-thread)) #x3FFFFFFF)))

(def (%host-thread-state th) (thread-state th))

(def (%host-thread-terminated? th) => :boolean
  (let ((st (thread-state th)))
    (or (thread-state-normally-terminated? st)
        (thread-state-abnormally-terminated? st))))

(def (%native-thread-alive? th) => :boolean
  (not (%host-thread-terminated? th)))

(def (%host-spawn fn args)
  (apply spawn fn args))

(def (%host-spawn/name name fn args)
  (apply spawn/name name fn args))

(def (%host-thread-send th msg)
  (thread-send th msg))

(def (%host-thread-receive rest)
  (cond
    ((null? rest)       (thread-receive))
    ((null? (cdr rest)) (thread-receive (car rest)))
    (else               (thread-receive (car rest) (cadr rest)))))

(.def (DefaultHostThreadCap. self [HostThreadCap.])
  provider-id:        'native-host-thread
  registered?:        #t
  make-thread:        %host-make-thread
  start-thread!:      %host-start-thread!
  join-thread!:       %host-join-thread!
  terminate-thread!:  %host-terminate-thread!
  yield!:             %host-yield!
  current-thread:     %host-current-thread
  current-thread-id:  %host-current-thread-id
  thread-state:       %host-thread-state
  thread-terminated?: %host-thread-terminated?
  thread-alive?:      %native-thread-alive?
  spawn:              %host-spawn
  spawn/name:         %host-spawn/name
  thread-send:        %host-thread-send
  thread-receive:     %host-thread-receive)

(def (make-host-thread-capability (id : :symbol) overrides)
  (unless (object? overrides)
    (error "make-host-thread-capability requires POO object overrides" overrides))
  (materialize-capability-slice!
    (.mix (.mix (.o provider-id: id registered?: #t) overrides)
          DefaultHostThreadCap.)))

;; ── Pure-Scheme Deterministic Hermetic Virtual Thread Engine ───────────────
;; Zero OS threads spawned; lock-free atomic CAS mailboxes and state transitions.

(defstruct %hermetic-virtual-thread
  (id name thunk state-box result-box mailbox-box)
  final: #t)

(def hermetic-virtual-thread? %hermetic-virtual-thread?)

(def (hermetic-virtual-thread-id vt) => :fixnum
  (if (%hermetic-virtual-thread? vt)
    (:- (%hermetic-virtual-thread-id vt) :fixnum)
    1))

(def (hermetic-virtual-thread-name vt)
  (if (%hermetic-virtual-thread? vt)
    (%hermetic-virtual-thread-name vt)
    'unknown))

(def (hermetic-virtual-thread-state vt) => :symbol
  (if (%hermetic-virtual-thread? vt)
    (:- (atomic-box-ref (%hermetic-virtual-thread-state-box vt) (memory-order acquire)) :symbol)
    'unknown))

(def (%vth-mailbox-push! vt msg) => :void
  (let ((mb (%hermetic-virtual-thread-mailbox-box vt)))
    (let lp ()
      (let* ((old (:- (atomic-box-ref mb (memory-order acquire)) :list))
             (nxt (append old (list msg))))
        (if (eq? (atomic-box-compare-and-swap! mb old nxt (memory-order acquire-release)) old)
          (void)
          (lp))))))

(def (%vth-mailbox-pop! vt has-default? default-val)
  (let ((mb (%hermetic-virtual-thread-mailbox-box vt)))
    (let lp ()
      (let ((old (:- (atomic-box-ref mb (memory-order acquire)) :list)))
        (if (null? old)
          (if has-default?
            default-val
            (error "hermetic-host-thread: empty virtual mailbox on receive"
                   (%hermetic-virtual-thread-name vt)))
          (if (eq? (atomic-box-compare-and-swap! mb old (cdr old) (memory-order acquire-release)) old)
            (car old)
            (lp)))))))

(def (%vth-run-inline! vt cur-box)
  (let ((sbox (%hermetic-virtual-thread-state-box vt)))
    (when (eq? (atomic-box-compare-and-swap! sbox 'created 'running (memory-order acquire-release)) 'created)
      (let ((prev (atomic-box-swap! cur-box vt (memory-order acquire-release))))
        (unwind-protect
          (with-catch
            (lambda (e)
              (atomic-box-set! (%hermetic-virtual-thread-result-box vt) e (memory-order release))
              (atomic-box-set! sbox 'abnormally-terminated (memory-order release)))
            (lambda ()
              (let ((res ((%hermetic-virtual-thread-thunk vt))))
                (atomic-box-set! (%hermetic-virtual-thread-result-box vt) res (memory-order release))
                (atomic-box-set! sbox 'normally-terminated (memory-order release)))))
          (atomic-box-set! cur-box prev (memory-order release))))))
  vt)

(def %vth-terminated-sentinel (gensym 'hermetic-thread-terminated))

(def (%vth-terminate! vt) => :void
  (let ((sbox (%hermetic-virtual-thread-state-box vt)))
    (let lp ()
      (let ((cur (atomic-box-ref sbox (memory-order acquire))))
        (cond
          ((or (eq? cur 'normally-terminated)
               (eq? cur 'abnormally-terminated))
           (void))
          (else
           (atomic-box-compare-and-swap!
             (%hermetic-virtual-thread-result-box vt)
             (void)
             %vth-terminated-sentinel
             (memory-order acquire-release))
           (if (eq? (atomic-box-compare-and-swap! sbox cur 'abnormally-terminated (memory-order acquire-release)) cur)
             (void)
             (lp))))))))

(def (make-hermetic-host-thread-capability
       (id : :symbol := 'hermetic-host-thread)
       main-thread-id:   (%main-id : :fixnum := 1)
       main-thread-name: (%main-name 'hermetic-main-thread)
       deny-spawn?:      (%deny-spawn? : :boolean := #f))
  (let* ((safe-main-id (fxmax 1 (fxmin #x3FFFFFFE (fxand %main-id #x3FFFFFFF))))
         (main-vt (make-%hermetic-virtual-thread
                    safe-main-id %main-name void
                    (make-atomic-box 'running)
                    (make-atomic-box (void))
                    (make-atomic-box '())))
         (%cur-box     (make-atomic-box main-vt))
         (%next-id-box (make-atomic-fxbox (fx+ safe-main-id 1)))
         (%spawns-box  (make-atomic-fxbox 0))
         (%yields-box  (make-atomic-fxbox 0))
         (%alloc-vth
           (lambda (thunk name)
             (when %deny-spawn?
               (error "hermetic-host-thread: thread creation blocked" name))
             (unless (procedure? thunk)
               (error "hermetic-host-thread: thunk must be a procedure" name thunk))
             (let* ((raw-vid (fxmax 1 (fxand (atomic-fxbox-fetch-add! %next-id-box 1 (memory-order acquire-release))
                                             #x3FFFFFFF)))
                    (vid (if (fx= raw-vid safe-main-id)
                           (fx+ (fxmodulo raw-vid #x3FFFFFFE) 1)
                           raw-vid)))
               (atomic-fxbox-fetch-add! %spawns-box 1 (memory-order relaxed))
               (make-%hermetic-virtual-thread
                 vid name thunk
                 (make-atomic-box 'created)
                 (make-atomic-box (void))
                 (make-atomic-box '()))))))
    (materialize-capability-slice!
      (.mix (.o provider-id:  id
                registered?:  #t
                spawns-box:   %spawns-box
                yields-box:   %yields-box
                make-thread:
                  (lambda (thunk rest)
                    (let ((nm (if (pair? rest) (car rest) 'hermetic-thread)))
                      (%alloc-vth thunk nm)))
                start-thread!:
                  (lambda (th)
                    (if (%hermetic-virtual-thread? th)
                      (%vth-run-inline! th %cur-box)
                      th))
                join-thread!:
                  (lambda (th rest)
                    (if (%hermetic-virtual-thread? th)
                      (begin
                        (when (eq? (atomic-box-ref (%hermetic-virtual-thread-state-box th) (memory-order acquire))
                                   'created)
                          (%vth-run-inline! th %cur-box))
                        (let ((st (atomic-box-ref (%hermetic-virtual-thread-state-box th) (memory-order acquire))))
                          (if (eq? st 'abnormally-terminated)
                            (if (and (pair? rest) (pair? (cdr rest)))
                              (cadr rest)
                              (let ((err-val (atomic-box-ref (%hermetic-virtual-thread-result-box th) (memory-order acquire))))
                                (if (eq? err-val %vth-terminated-sentinel)
                                  (error "hermetic-host-thread: thread terminated" (%hermetic-virtual-thread-name th))
                                  (raise err-val))))
                            (atomic-box-ref (%hermetic-virtual-thread-result-box th) (memory-order acquire)))))
                      (%host-join-thread! th rest)))
                terminate-thread!:
                  (lambda (th)
                    (if (%hermetic-virtual-thread? th)
                      (%vth-terminate! th)
                      (void)))
                yield!:
                  (lambda ()
                    (atomic-fxbox-fetch-add! %yields-box 1 (memory-order relaxed))
                    (void))
                current-thread:
                  (lambda ()
                    (atomic-box-ref %cur-box (memory-order acquire)))
                current-thread-id:
                  (lambda ()
                    (let ((cur (atomic-box-ref %cur-box (memory-order acquire))))
                      (if (%hermetic-virtual-thread? cur)
                        (:- (%hermetic-virtual-thread-id cur) :fixnum)
                        safe-main-id)))
                thread-state:
                  (lambda (th)
                    (if (%hermetic-virtual-thread? th)
                      (atomic-box-ref (%hermetic-virtual-thread-state-box th) (memory-order acquire))
                      (%host-thread-state th)))
                thread-terminated?:
                  (lambda (th)
                    (if (%hermetic-virtual-thread? th)
                      (let ((st (atomic-box-ref (%hermetic-virtual-thread-state-box th) (memory-order acquire))))
                        (or (eq? st 'normally-terminated)
                            (eq? st 'abnormally-terminated)))
                      (%host-thread-terminated? th)))
                thread-alive?:
                  (lambda (th)
                    (if (%hermetic-virtual-thread? th)
                      (let ((st (atomic-box-ref (%hermetic-virtual-thread-state-box th) (memory-order acquire))))
                        (not (or (eq? st 'normally-terminated)
                                 (eq? st 'abnormally-terminated))))
                      (%native-thread-alive? th)))
                spawn:
                  (lambda (fn args)
                    (unless (procedure? fn)
                      (error "hermetic-host-thread: spawn requires procedure" fn))
                    (let ((vt (%alloc-vth (lambda () (apply fn args)) 'hermetic-spawn)))
                      (%vth-run-inline! vt %cur-box)))
                spawn/name:
                  (lambda (name fn args)
                    (unless (procedure? fn)
                      (error "hermetic-host-thread: spawn/name requires procedure" name fn))
                    (let ((vt (%alloc-vth (lambda () (apply fn args)) name)))
                      (%vth-run-inline! vt %cur-box)))
                thread-send:
                  (lambda (th msg)
                    (if (%hermetic-virtual-thread? th)
                      (%vth-mailbox-push! th msg)
                      (%host-thread-send th msg)))
                thread-receive:
                  (lambda (rest)
                    (let ((cur (atomic-box-ref %cur-box (memory-order acquire))))
                      (if (%hermetic-virtual-thread? cur)
                        (%vth-mailbox-pop! cur
                                           (and (pair? rest) (pair? (cdr rest)))
                                           (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
                        (%host-thread-receive rest)))))
            HostThreadCap.))))

(def (hermetic-host-thread-spawn-count cap) => :fixnum
  (if (and (object? cap) (.slot? cap 'spawns-box))
    (:- (atomic-fxbox-ref (.@ cap spawns-box) (memory-order acquire)) :fixnum)
    0))

(def (hermetic-host-thread-yield-count cap) => :fixnum
  (if (and (object? cap) (.slot? cap 'yields-box))
    (:- (atomic-fxbox-ref (.@ cap yields-box) (memory-order acquire)) :fixnum)
    0))

(def (host-thread-capability? x) => :boolean
  (capability-slice-instance? x HostThreadCap.))

(def (register-host-thread-capability! cap)  (register-capability-slice! 'host.thread cap))
(def (unregister-host-thread-capability!)    (unregister-capability-slice! 'host.thread))
(def (active-host-thread-capability)         (or (active-capability-slice 'host.thread) DefaultHostThreadCap.))
(def (with-host-thread-capability cap thunk) (with-capability-slice 'host.thread cap thunk))

;; ── Canonical Zero-Overhead direct path Port Wrappers ────────────────────────

(def (host-thread-make thunk . rest)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (%host-make-thread thunk rest)
      ((.@ cap make-thread) thunk rest))))

(def (host-thread-start! th)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (thread-start! th)
      ((.@ cap start-thread!) th))))

(def (host-thread-join! th . rest)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (%host-join-thread! th rest)
      ((.@ cap join-thread!) th rest))))

(def (host-thread-terminate! th)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (thread-terminate! th)
      ((.@ cap terminate-thread!) th))))

(def (host-thread-yield!) => :void
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (begin (thread-yield!) (void))
      (begin ((.@ cap yield!)) (void)))))

(def (host-thread-current)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (current-thread)
      ((.@ cap current-thread)))))

(def (host-thread-current-id) => :fixnum
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (%host-current-thread-id)
      (let ((id ((.@ cap current-thread-id))))
        (if (and (fixnum? id) (fx> id 0)) (:- id :fixnum) 1)))))

(def (host-thread-state th)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (thread-state th)
      ((.@ cap thread-state) th))))

(def (host-thread-terminated? th) => :boolean
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (%host-thread-terminated? th)
      (if ((.@ cap thread-terminated?) th) #t #f))))

(def (host-thread-alive? th) => :boolean
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (%native-thread-alive? th)
      (if ((.@ cap thread-alive?) th) #t #f))))

(def (host-thread-spawn fn . args)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (apply spawn fn args)
      ((.@ cap spawn) fn args))))

(def (host-thread-spawn/name name fn . args)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (apply spawn/name name fn args)
      ((.@ cap spawn/name) name fn args))))

(def (host-thread-send th msg)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (thread-send th msg)
      ((.@ cap thread-send) th msg))))

(def (host-thread-receive . rest)
  (let ((cap (active-capability-slice 'host.thread)))
    (if (not cap)
      (%host-thread-receive rest)
      ((.@ cap thread-receive) rest))))

;; Dock Tier-1 yield port downward into Tier-0 `std/types/still-slab` hook.
(still-slab-set-yield-hook! host-thread-yield!)

(for-each materialize-capability-slice! (list HostThreadCap. DefaultHostThreadCap.))
