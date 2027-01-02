;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host Console Capability Port (Slice #13: `host.console`)
;;; (`std/contracts/host-console-port-capability.ss`).
;;;
;;; Sole production module permitted to touch physical OS stdio ports
;;; `(current-error-port)` (`fd 2`) and `(current-output-port)` (`fd 1`).
;;; All 8 production planes route diagnostic/console output through this port
;;; so hermetic execution, deterministic replay, and embedded SDK sessions
;;; capture all stdout/stderr transcripts in lock-free memory with ZERO writes
;;; to physical host file descriptors.
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/TotalConsoleAddressPathRuntimeDecouplingSafety.lean`
;;;   - `dev/proofs/quint/total_console_address_path_runtime_decoupling_negative_mutants.qnt`
;;;   - `dev/sysml/compiler/structural-context/total-console-address-path-runtime-decoupling.sysml`
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .mix .o .@ .has? force-object)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss")

(export
  HostConsoleContract HostConsoleCap. PosixHostConsoleCap.
  make-host-console-capability
  make-hermetic-host-console-capability
  host-console-capability?
  hermetic-host-console-capability?
  register-host-console-capability!
  unregister-host-console-capability!
  active-host-console-capability
  with-host-console-capability
  host-console-error-port
  host-console-output-port
  host-console-input-port
  host-console-emit-stderr!
  host-console-emit-stdout!
  host-console-display
  host-console-displayln
  host-console-flush-stderr!
  host-console-flush-stdout!
  host-console-read-line
  hermetic-host-console-stderr-text
  hermetic-host-console-stdout-text
  hermetic-host-console-reset!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%console-cas-update! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(define-type HostConsoleContract
  (.mix (Record error-port:   [ProcedureType]
                output-port:  [ProcedureType]
                input-port:   [ProcedureType]
                emit-stderr!: [ProcedureType]
                emit-stdout!: [ProcedureType]
                flush-stderr!: [ProcedureType]
                flush-stdout!: [ProcedureType]
                read-line!:   [ProcedureType])
        CapabilitySliceContract))

(.def (HostConsoleCap. self [CapabilitySliceBase.])
  feature-name: 'host-console-capability
  slice-name:   'host.console
  .contract:    HostConsoleContract)

(def (%posix-error-port)  (current-error-port))
(def (%posix-output-port) (current-output-port))
(def (%posix-input-port)  (current-input-port))

(def (%posix-emit-stderr! msg)
  (display msg (current-error-port))
  (void))

(def (%posix-emit-stdout! msg)
  (display msg (current-output-port))
  (void))

(def (%posix-flush-stderr!)
  (force-output (current-error-port))
  (void))

(def (%posix-flush-stdout!)
  (force-output (current-output-port))
  (void))

(def (%posix-read-line!)
  (read-line (current-input-port)))

(.def (PosixHostConsoleCap. self [HostConsoleCap.])
  provider-id:   'posix-host-console
  registered?:   #t
  error-port:    %posix-error-port
  output-port:   %posix-output-port
  input-port:    %posix-input-port
  emit-stderr!:  %posix-emit-stderr!
  emit-stdout!:  %posix-emit-stdout!
  flush-stderr!: %posix-flush-stderr!
  flush-stdout!: %posix-flush-stdout!
  read-line!:    %posix-read-line!)

(def (%require-console-id! who id)
  (unless (and (symbol? id)
               (not (eq? id 'unregistered))
               (fx> (string-length (symbol->string id)) 0))
    (error who "expected non-empty provider-id symbol (not 'unregistered)" id)))

(def (%require-opt-proc! who name fn)
  (when (and fn (not (procedure? fn)))
    (error who "expected #f or procedure" name fn)))

(def (%require-string-list! who xs)
  (unless (and (list? xs)
               (let lp ((ys xs))
                 (or (null? ys)
                     (and (string? (car ys)) (lp (cdr ys))))))
    (error who "expected list of strings" xs)))

(def (%msg->string msg) => :string
  (if (string? msg)
    (:- msg :string)
    (let ((p (open-output-string)))
      (display msg p)
      (:- (get-output-string p) :string))))

(def (make-host-console-capability
       (id : :symbol)
       (%err-port   #f)
       (%out-port   #f)
       (%emit-err!  #f)
       (%emit-out!  #f)
       (%flush-err! #f)
       (%flush-out! #f)
       (%in-port    #f)
       (%read-ln!   #f))
  (%require-console-id! "make-host-console-capability:" id)
  (%require-opt-proc! "make-host-console-capability:" 'error-port %err-port)
  (%require-opt-proc! "make-host-console-capability:" 'output-port %out-port)
  (%require-opt-proc! "make-host-console-capability:" 'emit-stderr! %emit-err!)
  (%require-opt-proc! "make-host-console-capability:" 'emit-stdout! %emit-out!)
  (%require-opt-proc! "make-host-console-capability:" 'flush-stderr! %flush-err!)
  (%require-opt-proc! "make-host-console-capability:" 'flush-stdout! %flush-out!)
  (%require-opt-proc! "make-host-console-capability:" 'input-port %in-port)
  (%require-opt-proc! "make-host-console-capability:" 'read-line! %read-ln!)
  (let ((cap
          (.mix (.o provider-id:   id
                    registered?:   #t
                    error-port:    (or %err-port %posix-error-port)
                    output-port:   (or %out-port %posix-output-port)
                    input-port:    (or %in-port  %posix-input-port)
                    emit-stderr!:  (or %emit-err! %posix-emit-stderr!)
                    emit-stdout!:  (or %emit-out! %posix-emit-stdout!)
                    flush-stderr!: (or %flush-err! %posix-flush-stderr!)
                    flush-stdout!: (or %flush-out! %posix-flush-stdout!)
                    read-line!:    (or %read-ln! %posix-read-line!))
                HostConsoleCap.)))
    (force-object cap)
    cap))

;; Drains newly written characters from an in-memory string output port and
;; monotonically appends them to the lock-free CAS-COW transcript list so
;; repeated snapshots never lose previously captured bytes.
(def (%drain-string-port-into! port log-box) => :string
  (let ((delta (get-output-string port)))
    (when (and (string? delta) (fx> (string-length (:- delta :string)) 0))
      (%console-cas-update! log-box (lambda (xs) (cons delta xs))))
    (let ((chunks (reverse (:- (atomic-box-ref log-box (memory-order acquire)) :list))))
      (if (null? chunks)
        ""
        (:- (apply string-append chunks) :string)))))

(def (%stdin-lines->string (lines : :list)) => :string
  (if (null? lines)
    ""
    (let lp ((xs lines) (acc ""))
      (if (null? xs)
        acc
        (lp (cdr xs) (string-append acc (:- (car xs) :string) "\n"))))))

;; Wait-free CAS-COW in-memory hermetic console (ZERO physical OS fd 0/1/2 I/O).
(def (make-hermetic-host-console-capability
       (id : :symbol := 'hermetic-host-console)
       stdin-lines: (initial-stdin : :list := '()))
  (%require-console-id! "make-hermetic-host-console-capability:" id)
  (%require-string-list! "make-hermetic-host-console-capability:" initial-stdin)
  (let ((err-port (open-output-string))
        (out-port (open-output-string))
        (in-port  (open-input-string (%stdin-lines->string initial-stdin)))
        (err-log  (make-atomic-box '()))
        (out-log  (make-atomic-box '()))
        (in-queue (make-atomic-box (:- initial-stdin :list))))
    (let ((cap
            (.mix (.o provider-id:       id
                      registered?:       #t
                      hermetic-err-port: err-port
                      hermetic-out-port: out-port
                      hermetic-in-port:  in-port
                      hermetic-err-log:  err-log
                      hermetic-out-log:  out-log
                      hermetic-in-queue: in-queue
                      error-port:    (lambda () err-port)
                      output-port:   (lambda () out-port)
                      input-port:    (lambda () in-port)
                      emit-stderr!:
                        (lambda (msg)
                          (let ((s (%msg->string msg)))
                            (when (fx> (string-length s) 0)
                              (%console-cas-update! err-log (lambda (xs) (cons s xs)))))
                          (void))
                      emit-stdout!:
                        (lambda (msg)
                          (let ((s (%msg->string msg)))
                            (when (fx> (string-length s) 0)
                              (%console-cas-update! out-log (lambda (xs) (cons s xs)))))
                          (void))
                      flush-stderr!: (lambda () (%drain-string-port-into! err-port err-log) (void))
                      flush-stdout!: (lambda () (%drain-string-port-into! out-port out-log) (void))
                      read-line!:
                        (lambda ()
                          (let lp ()
                            (let ((old (:- (atomic-box-ref in-queue (memory-order acquire)) :list)))
                              (if (null? old)
                                #!eof
                                (if (eq? (atomic-box-compare-and-swap! in-queue old (cdr old) (memory-order acquire-release)) old)
                                  (car old)
                                  (lp)))))))
                  HostConsoleCap.)))
      (force-object cap)
      cap)))

(def (hermetic-host-console-capability? x) => :boolean
  (if (and (host-console-capability? x)
           (.has? x hermetic-err-port)
           (.has? x hermetic-out-port)
           (.has? x hermetic-err-log)
           (.has? x hermetic-out-log)
           (.has? x hermetic-in-queue))
    #t #f))

(def (hermetic-host-console-stderr-text cap) => :string
  (unless (hermetic-host-console-capability? cap)
    (error "hermetic-host-console-stderr-text: expected hermetic host console capability" cap))
  (%drain-string-port-into! (.@ cap hermetic-err-port) (.@ cap hermetic-err-log)))

(def (hermetic-host-console-stdout-text cap) => :string
  (unless (hermetic-host-console-capability? cap)
    (error "hermetic-host-console-stdout-text: expected hermetic host console capability" cap))
  (%drain-string-port-into! (.@ cap hermetic-out-port) (.@ cap hermetic-out-log)))

(def (hermetic-host-console-reset! cap) => :void
  (unless (hermetic-host-console-capability? cap)
    (error "hermetic-host-console-reset!: expected hermetic host console capability" cap))
  (get-output-string (.@ cap hermetic-err-port))
  (get-output-string (.@ cap hermetic-out-port))
  (atomic-box-set! (.@ cap hermetic-err-log) '() (memory-order release))
  (atomic-box-set! (.@ cap hermetic-out-log) '() (memory-order release))
  (void))

(def (host-console-capability? x) => :boolean
  (capability-slice-instance? x HostConsoleCap.))

(def (register-host-console-capability! cap)
  (unless (host-console-capability? cap)
    (error "register-host-console-capability!: expected HostConsoleCap instance" cap))
  (register-capability-slice! 'host.console cap))

(def (unregister-host-console-capability!)    (unregister-capability-slice! 'host.console))
(def (active-host-console-capability)         (or (active-capability-slice 'host.console) PosixHostConsoleCap.))

(def (with-host-console-capability cap thunk)
  (unless (host-console-capability? cap)
    (error "with-host-console-capability: expected HostConsoleCap instance" cap))
  (unless (procedure? thunk)
    (error "with-host-console-capability: expected procedure thunk" thunk))
  (with-capability-slice 'host.console cap thunk))

(def (host-console-error-port)
  ((.@ (active-host-console-capability) error-port)))

(def (host-console-output-port)
  ((.@ (active-host-console-capability) output-port)))

(def (host-console-input-port)
  ((.@ (active-host-console-capability) input-port)))

(def (host-console-emit-stderr! msg) => :void
  ((.@ (active-host-console-capability) emit-stderr!) msg)
  (void))

(def (host-console-emit-stdout! msg) => :void
  ((.@ (active-host-console-capability) emit-stdout!) msg)
  (void))

(def (host-console-display val) => :void
  (let ((cap (active-host-console-capability)))
    (if (hermetic-host-console-capability? cap)
      ((.@ cap emit-stdout!) val)
      (display val ((.@ cap output-port)))))
  (void))

(def (host-console-displayln . args) => :void
  (let ((cap (active-host-console-capability)))
    (if (hermetic-host-console-capability? cap)
      (let ((p (open-output-string)))
        (for-each (lambda (x) (display x p)) args)
        (newline p)
        ((.@ cap emit-stdout!) (get-output-string p)))
      (let ((out ((.@ cap output-port))))
        (for-each (lambda (x) (display x out)) args)
        (newline out))))
  (void))

(def (host-console-flush-stderr!) => :void
  ((.@ (active-host-console-capability) flush-stderr!))
  (void))

(def (host-console-flush-stdout!) => :void
  ((.@ (active-host-console-capability) flush-stdout!))
  (void))

(def (host-console-read-line)
  ((.@ (active-host-console-capability) read-line!)))

(for-each materialize-capability-slice! (list HostConsoleCap. PosixHostConsoleCap.))
(force-object HostConsoleContract)
