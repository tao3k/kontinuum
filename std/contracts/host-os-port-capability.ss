;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host OS Environment, Subprocess & Telemetry Port
;;; (`std/contracts/host-os-port-capability.ss`).
;;;
;;; Decouples all pure-Scheme planes (`kernel/`, `runtime/`, `reasoning/`,
;;; `server/`) from physical OS process spawning (`open-process`/`run-process`),
;;; raw environment lookups (`getenv`), hardcoded host paths (`/opt/homebrew/bin`),
;;; and platform-specific OS telemetry via 3 orthogonal wait-free POO CLOS-MOP
;;; capability slices:
;;;   1. `HostEnvCap.`         (`host.env`)       — environment lookup
;;;   2. `HostProcessCap.`     (`host.process`)   — executable resolution, capture,
;;;                                                 spawn, and POSIX signal delivery
;;;   3. `HostOsTelemetryCap.` (`host.telemetry`) — portable OS kind / page size /
;;;                                                 topology / footprint queries
;;;
;;; Proven in `dev/proofs/lean/PhysicalWorldPortDecouplingSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/os/signal
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss"
        "host-io-clock-port-capability.ss")

(export
  ;; Contracts & Prototypes
  HostEnvContract         HostEnvCap.         PosixHostEnvCap.
  HostProcessContract     HostProcessCap.     PosixHostProcessCap.
  HostOsTelemetryContract HostOsTelemetryCap. PortableDefaultHostOsTelemetryCap.
  ;; Constructors & Predicates
  make-host-env-capability
  make-hermetic-host-env-capability
  host-env-capability?
  make-host-process-capability
  host-process-capability?
  make-host-os-telemetry-capability
  host-os-telemetry-capability?
  ;; Wait-Free Registry & LIFO Scoped Override Facade
  register-host-env-capability!
  unregister-host-env-capability!
  active-host-env-capability
  with-host-env-capability
  register-host-process-capability!
  unregister-host-process-capability!
  active-host-process-capability
  with-host-process-capability
  register-host-os-telemetry-capability!
  unregister-host-os-telemetry-capability!
  active-host-os-telemetry-capability
  with-host-os-telemetry-capability
  ;; Host Env Operations
  host-env-get
  ;; Host Process Operations
  host-process-resolve-executable
  host-process-run-capture
  host-process-spawn
  host-process-signal-pid!
  ;; Host OS Telemetry Operations
  host-os-port-kind
  host-os-port-page-size
  host-os-port-footprint-kb)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Internal Pure Helpers ──────────────────────────────────────────────────

(def (%split-colon (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (st 0 :- :fixnum) (acc '() :- :list))
      => :list
      (cond
        ((fx>= i n)
         (let ((seg (substring s st n)))
           (:- (reverse (if (fx> (string-length seg) 0) (cons seg acc) acc)) :list)))
        ((char=? (string-ref s i) #\:)
         (let ((seg (substring s st i)))
           (lp (fx+ i 1) (fx+ i 1)
               (if (fx> (string-length seg) 0) (cons seg acc) acc))))
        (else (lp (fx+ i 1) st acc))))))

(def (%drain-port-text port) => :string
  (let lp ((acc '() :- :list))
    => :string
    (let ((ln (read-line port)))
      (if (eof-object? ln)
        (:- (apply string-append (reverse acc)) :string)
        (lp (cons (string-append (:- ln :string) "\n") acc))))))

(def (%decode-exit-status (raw : :fixnum)) => :fixnum
  (if (fx= (fxand raw 127) 0)
    (fxarithmetic-shift-right raw 8)
    (fx- 0 (fxand raw 127))))

(def (%posix-run-capture (exe : :string) (args : :list)
                         (stdin-str : :t) (stderr-to-stdout? : :boolean)
                         (timeout-ms : :t))
  (let ((p (open-process
             (list path: exe
                   arguments: args
                   stdin-redirection: (if (string? stdin-str) #t #f)
                   stdout-redirection: #t
                   stderr-redirection: stderr-to-stdout?))))
    (with-catch
      (lambda (_e)
        (with-catch void (lambda () (kill (process-pid p) SIGKILL)))
        (with-catch void (lambda () (close-port p)))
        (values -1 "" #f))
      (lambda ()
        (when (string? stdin-str)
          (display stdin-str p)
          (force-output p)
          (close-output-port p))
        (if (and (fixnum? timeout-ms) (fx> timeout-ms 0))
          (let* ((timeout-s (max 0.05 (/ (exact->inexact timeout-ms) 1000.0)))
                 (out-box (box ""))
                 (reader (spawn (lambda ()
                                  (with-catch void
                                    (lambda () (set-box! out-box (%drain-port-text p)))))))
                 (done? (with-catch (lambda (_) #f)
                                    (lambda () (thread-join! reader timeout-s 'timeout)))))
            (if (eq? done? 'timeout)
              (begin
                (with-catch void (lambda () (kill (process-pid p) SIGKILL)))
                (with-catch void (lambda () (close-port p)))
                (values 124 (unbox out-box) #t))
              (let ((raw (process-status p)))
                (with-catch void (lambda () (close-port p)))
                (values (%decode-exit-status raw) (unbox out-box) #f))))
          (let* ((out (%drain-port-text p))
                 (raw (process-status p)))
            (with-catch void (lambda () (close-port p)))
            (values (%decode-exit-status raw) out #f)))))))

(def (%posix-spawn (exe : :string) (args : :list)
                   (stdin? : :boolean) (stdout? : :boolean) (stderr? : :boolean))
  (open-process
    (list path: exe
          arguments: args
          stdin-redirection: stdin?
          stdout-redirection: stdout?
          stderr-redirection: stderr?)))

(def (%posix-signal-pid! (pid : :integer) (sig : :fixnum)) => :boolean
  (if (and (integer? pid) (> pid 1))
    (with-catch
      (lambda (_) #f)
      (lambda ()
        (kill pid sig)
        #t))
    #f))

;; ── 1. HostEnvCap. (`host.env`) ────────────────────────────────────────────

(define-type HostEnvContract
  (.mix (Record env-get: [ProcedureType])
        CapabilitySliceContract))

(.def (HostEnvCap. self [CapabilitySliceBase.])
  feature-name: 'host-env-capability
  slice-name:   'host.env
  .contract:    HostEnvContract)

(.def (PosixHostEnvCap. self [HostEnvCap.])
  provider-id: 'posix-host-env
  registered?: #t
  env-get:     (lambda (name default) (getenv name default)))

(def (make-host-env-capability (id : :symbol) %env-get)
  (.mix (.o provider-id: id
            registered?: #t
            env-get:     %env-get)
        HostEnvCap.))

(def (make-hermetic-host-env-capability (id : :symbol) entries)
  (let ((ht (cond
              ((hash-table? entries) entries)
              ((list? entries)
               (let ((t (make-hash-table)))
                 (for-each (lambda (kv)
                             (when (pair? kv)
                               (hash-put! t (car kv) (cdr kv))))
                           entries)
                 t))
              (else (make-hash-table)))))
    (make-host-env-capability id
      (lambda (name default)
        (hash-ref ht name default)))))

(def (host-env-capability? x) => :boolean
  (capability-slice-instance? x HostEnvCap.))

(def (register-host-env-capability! cap)   (register-capability-slice! 'host.env cap))
(def (unregister-host-env-capability!)     (unregister-capability-slice! 'host.env))
(def (active-host-env-capability)          (or (active-capability-slice 'host.env) PosixHostEnvCap.))
(def (with-host-env-capability cap thunk)  (with-capability-slice 'host.env cap thunk))

(def (host-env-get (name : :string) (default #f))
  (let ((cap (or (active-capability-slice 'host.env) PosixHostEnvCap.)))
    ((.@ cap env-get) name default)))

;; ── 2. HostProcessCap. (`host.process`) ────────────────────────────────────

(define-type HostProcessContract
  (.mix (Record run-capture: [ProcedureType]
                spawn:       [ProcedureType]
                signal-pid!: [ProcedureType])
        CapabilitySliceContract))

(.def (HostProcessCap. self [CapabilitySliceBase.])
  feature-name: 'host-process-capability
  slice-name:   'host.process
  .contract:    HostProcessContract)

(.def (PosixHostProcessCap. self [HostProcessCap.])
  provider-id: 'posix-host-process
  registered?: #t
  run-capture: %posix-run-capture
  spawn:       %posix-spawn
  signal-pid!: %posix-signal-pid!)

(def (make-host-process-capability (id : :symbol) %run-capture %spawn %signal-pid!)
  (.mix (.o provider-id: id
            registered?: #t
            run-capture: %run-capture
            spawn:       %spawn
            signal-pid!: %signal-pid!)
        HostProcessCap.))

(def (host-process-capability? x) => :boolean
  (capability-slice-instance? x HostProcessCap.))

(def (register-host-process-capability! cap)  (register-capability-slice! 'host.process cap))
(def (unregister-host-process-capability!)    (unregister-capability-slice! 'host.process))
(def (active-host-process-capability)         (or (active-capability-slice 'host.process) PosixHostProcessCap.))
(def (with-host-process-capability cap thunk) (with-capability-slice 'host.process cap thunk))

;; Portable executable lookup driven strictly through `HostEnvCap.` `PATH`
;; (plus optional caller-supplied fallback dirs; zero hardcoded host paths).
(def (host-process-resolve-executable (name : :string) (extra-dirs : :list := '()))
  (cond
    ((fx= (string-length name) 0) #f)
    ((and (fx> (string-length name) 0) (char=? (string-ref name 0) #\/))
     (and (host-storage-file-exists? name) name))
    (else
     (let* ((path-env (host-env-get "PATH" ""))
            (dirs (append (if (string? path-env) (%split-colon path-env) '())
                          extra-dirs)))
       (let lp ((xs dirs))
         (if (null? xs)
           #f
           (let ((cand (string-append (car xs) "/" name)))
             (if (and (host-storage-file-exists? cand)
                      (not (eq? (host-storage-file-type cand) 'directory)))
               cand
               (lp (cdr xs))))))))))

(def (host-process-run-capture (exe : :string) (args : :list)
                               stdin-str:        (stdin-str #f)
                               stderr-to-stdout?: (stderr-to-stdout? : :boolean := #t)
                               timeout-ms:       (timeout-ms #f))
  (let ((cap (or (active-capability-slice 'host.process) PosixHostProcessCap.)))
    ((.@ cap run-capture) exe args stdin-str stderr-to-stdout? timeout-ms)))

(def (host-process-spawn (exe : :string) (args : :list)
                         stdin?:  (stdin?  : :boolean := #f)
                         stdout?: (stdout? : :boolean := #t)
                         stderr?: (stderr? : :boolean := #f))
  (let ((cap (or (active-capability-slice 'host.process) PosixHostProcessCap.)))
    ((.@ cap spawn) exe args stdin? stdout? stderr?)))

(def (host-process-signal-pid! (pid : :integer) (sig : :fixnum := SIGKILL)) => :boolean
  (let ((cap (or (active-capability-slice 'host.process) PosixHostProcessCap.)))
    (and ((.@ cap signal-pid!) pid sig) #t)))

;; ── 3. HostOsTelemetryCap. (`host.telemetry`) ──────────────────────────────

(define-type HostOsTelemetryContract
  (.mix (Record os-kind:      [ProcedureType]
                page-size:    [ProcedureType]
                footprint-kb: [ProcedureType])
        CapabilitySliceContract))

(.def (HostOsTelemetryCap. self [CapabilitySliceBase.])
  feature-name: 'host-os-telemetry-capability
  slice-name:   'host.telemetry
  .contract:    HostOsTelemetryContract)

(.def (PortableDefaultHostOsTelemetryCap. self [HostOsTelemetryCap.])
  provider-id:  'portable-default-host-telemetry
  registered?:  #t
  os-kind:      (lambda () 'portable)
  page-size:    (lambda () 16384)
  footprint-kb: (lambda () 65536))

(def (make-host-os-telemetry-capability (id : :symbol) %os-kind %page-size %footprint-kb)
  (.mix (.o provider-id:  id
            registered?:  #t
            os-kind:      %os-kind
            page-size:    %page-size
            footprint-kb: %footprint-kb)
        HostOsTelemetryCap.))

(def (host-os-telemetry-capability? x) => :boolean
  (capability-slice-instance? x HostOsTelemetryCap.))

(def (register-host-os-telemetry-capability! cap)
  (register-capability-slice! 'host.telemetry cap))
(def (unregister-host-os-telemetry-capability!)
  (unregister-capability-slice! 'host.telemetry))
(def (active-host-os-telemetry-capability)
  (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.))
(def (with-host-os-telemetry-capability cap thunk)
  (with-capability-slice 'host.telemetry cap thunk))

(def (host-os-port-kind) => :symbol
  (let* ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.))
         (k   ((.@ cap os-kind))))
    (if (symbol? k) (:- k :symbol) 'portable)))

(def (host-os-port-page-size) => :fixnum
  (let* ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.))
         (sz  ((.@ cap page-size))))
    (if (and (fixnum? sz) (fx> sz 0)) (:- sz :fixnum) 16384)))

(def (host-os-port-footprint-kb) => :fixnum
  (let* ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.))
         (kb  ((.@ cap footprint-kb))))
    (if (and (fixnum? kb) (fx>= kb 0)) (:- kb :fixnum) 65536)))
