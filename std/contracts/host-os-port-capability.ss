;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host OS Environment, Process, Telemetry & Signal Port
;;; (`std/contracts/host-os-port-capability.ss`).
;;;
;;; Decouples all pure-Scheme planes (`std/`, `profiles/`, `compiler/`, `kernel/`,
;;; `models/`, `reasoning/`, `runtime/`, `server/`) from physical OS process
;;; spawning, raw environment lookups (`getenv`), hardcoded host paths, PID /
;;; working-directory / CPU-count / `system-type` introspection, and POSIX signal
;;; handlers via 4 orthogonal wait-free POO CLOS-MOP capability slices:
;;;   1. `HostEnvCap.`         (`host.env`)       — environment lookup
;;;   2. `HostProcessCap.`     (`host.process`)   — executable resolution, capture,
;;;                                                 spawn, PID, cwd, signal delivery
;;;   3. `HostOsTelemetryCap.` (`host.telemetry`) — portable OS kind / page size /
;;;                                                 footprint / processor-count /
;;;                                                 arch / os-tag / memory headroom
;;;   4. `HostSignalCap.`      (`host.signal`)    — symbolic SIGHUP/SIGTERM/SIGINT
;;;                                                 handler registry & self-raise
;;;
;;; Proven in `dev/proofs/lean/PhysicalWorldPortDecouplingSafety.lean` and
;;; `dev/proofs/lean/HostSignalIdentityPortDecouplingSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        :std/os/signal
        (only-in :std/os/signal-handler add-signal-handler! remove-signal-handler!)
        (only-in :std/os/pid getpid)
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
  HostSignalContract      HostSignalCap.      PosixHostSignalCap.
  ;; Constructors & Predicates
  make-host-env-capability
  make-hermetic-host-env-capability
  host-env-capability?
  make-host-process-capability
  make-hermetic-host-process-capability
  host-process-capability?
  make-host-os-telemetry-capability
  make-hermetic-host-os-telemetry-capability
  host-os-telemetry-capability?
  make-host-signal-capability
  make-hermetic-host-signal-capability
  host-signal-capability?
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
  register-host-signal-capability!
  unregister-host-signal-capability!
  active-host-signal-capability
  with-host-signal-capability
  ;; Host Env Operations
  host-env-get
  ;; Host Process Operations
  (struct-out hermetic-process-exit)
  host-process-resolve-executable
  host-process-run-capture
  host-process-spawn
  host-process-signal-pid!
  host-process-current-pid
  host-process-current-directory
  host-process-command-line
  host-process-exit!
  ;; Host OS Telemetry Operations
  host-os-port-kind
  host-os-port-page-size
  host-os-port-footprint-kb
  host-os-port-processor-count
  host-os-port-arch-name
  host-os-port-system-os-tag
  host-os-port-memory-headroom-mb
  host-os-port-gc-collect!
  host-os-port-vm-statistics
  hermetic-host-os-telemetry-gc-count
  ;; Host Signal Operations
  host-signal-install-handler!
  host-signal-remove-handler!
  host-signal-raise-self!)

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

(def (%posix-current-pid) => :fixnum
  (let ((p (getpid)))
    (if (and (fixnum? p) (fx> p 0)) (:- p :fixnum) 1)))

(def (%posix-current-directory) => :string
  (:- (current-directory) :string))

(def (%posix-command-line) => :list
  (let ((cl (command-line)))
    (if (list? cl) (:- cl :list) '(""))))

(def (%posix-exit! (code : :fixnum))
  (exit code))

(defstruct hermetic-process-exit
  ((code : :fixnum))
  id: tao3k/kontinuum#hermetic-process-exit
  transparent: #t
  final: #t)

(def (%str-starts-with? (s : :string) (pfx : :string)) => :boolean
  (let ((sl (string-length s))
        (pl (string-length pfx)))
    (and (fx>= sl pl)
         (let lp ((i 0 :- :fixnum))
           (cond
             ((fx>= i pl) #t)
             ((char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
             (else #f))))))

(def (%posix-processor-count) => :fixnum
  (fxmax 1 (:- (##current-vm-processor-count) :fixnum)))

(def (%posix-arch-name) => :symbol
  (let ((a (symbol->string (car (system-type)))))
    (cond
      ((or (string=? a "arm64") (string=? a "aarch64")) 'arm64)
      ((or (string=? a "x86_64") (string=? a "amd64"))  'x86_64)
      ((string=? a "riscv64")                           'riscv64)
      (else (string->symbol a)))))

(def (%posix-system-os-tag) => :symbol
  (let ((v (caddr (system-type))))
    (if (symbol? v) (:- v :symbol) 'posix)))

(def (%posix-os-kind) => :symbol
  (let ((s (symbol->string (%posix-system-os-tag))))
    (cond
      ((%str-starts-with? s "darwin") 'macos)
      ((%str-starts-with? s "linux")  'linux)
      (else 'portable))))

(def (%posix-page-size) => :fixnum
  (if (and (eq? (%posix-os-kind) 'macos)
           (eq? (%posix-arch-name) 'arm64))
    16384
    4096))

(def (%posix-default-memory-headroom-mb)
  (values 32768 16384))

(def (%sig-sym->posix (sig-sym : :symbol)) => :fixnum
  (cond
    ((eq? sig-sym 'sighup)  SIGHUP)
    ((eq? sig-sym 'sigterm) SIGTERM)
    ((eq? sig-sym 'sigint)  SIGINT)
    (else (error "host-signal: unsupported symbolic signal" sig-sym))))

(def (%posix-signal-install-handler! (sig-sym : :symbol) thunk) => :boolean
  (add-signal-handler! (%sig-sym->posix sig-sym) thunk)
  #t)

(def (%posix-signal-remove-handler! (sig-sym : :symbol)) => :boolean
  (remove-signal-handler! (%sig-sym->posix sig-sym))
  #t)

(def (%posix-signal-raise-self! (sig-sym : :symbol)) => :boolean
  (kill (getpid) (%sig-sym->posix sig-sym))
  #t)

(def (%sym-alist-set xs (k : :symbol) v) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse (cons (cons k v) acc)) :list))
      ((eq? (caar cur) k)
       (:- (append (reverse acc) (cons (cons k v) (cdr cur))) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%sym-alist-del xs (k : :symbol)) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse acc) :list))
      ((eq? (caar cur) k) (:- (append (reverse acc) (cdr cur)) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%sym-alist-get xs (k : :symbol))
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((eq? (caar cur) k) (car cur))
      (else (lp (cdr cur))))))

(def (%cas-update-sig-box! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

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
  (.mix (Record run-capture:       [ProcedureType]
                spawn:             [ProcedureType]
                signal-pid!:       [ProcedureType]
                current-pid:       [ProcedureType]
                current-directory: [ProcedureType]
                command-line:      [ProcedureType]
                exit!:             [ProcedureType])
        CapabilitySliceContract))

(.def (HostProcessCap. self [CapabilitySliceBase.])
  feature-name: 'host-process-capability
  slice-name:   'host.process
  .contract:    HostProcessContract)

(.def (PosixHostProcessCap. self [HostProcessCap.])
  provider-id:       'posix-host-process
  registered?:       #t
  run-capture:       %posix-run-capture
  spawn:             %posix-spawn
  signal-pid!:       %posix-signal-pid!
  current-pid:       %posix-current-pid
  current-directory: %posix-current-directory
  command-line:      %posix-command-line
  exit!:             %posix-exit!)

(def (make-host-process-capability (id : :symbol) %run-capture %spawn %signal-pid!
                                   (%current-pid #f)
                                   (%current-directory #f)
                                   (%command-line #f)
                                   (%exit! #f))
  (.mix (.o provider-id:       id
            registered?:       #t
            run-capture:       %run-capture
            spawn:             %spawn
            signal-pid!:       %signal-pid!
            current-pid:       (or %current-pid %posix-current-pid)
            current-directory: (or %current-directory %posix-current-directory)
            command-line:      (or %command-line %posix-command-line)
            exit!:             (or %exit! %posix-exit!))
        HostProcessCap.))

(def (make-hermetic-host-process-capability
       (id : :symbol)
       pid:         (pid : :fixnum := 4242)
       cwd:         (cwd : :string := "/hermetic")
       argv:        (argv : :list := '("kontinuum-hermetic"))
       run-capture: (rc (lambda (_exe _args _stdin _err _to) (values 0 "" #f)))
       spawn:       (sp (lambda (_exe _args _in _out _err) #f))
       signal-pid!: (sg (lambda (_p _s) #t))
       exit!:       (ex #f))
  (let ((e-box (make-atomic-box '())))
    (.mix (.o provider-id:       id
              registered?:       #t
              exits-box:         e-box
              run-capture:       rc
              spawn:             sp
              signal-pid!:       sg
              current-pid:       (lambda () pid)
              current-directory: (lambda () cwd)
              command-line:      (lambda () argv)
              exit!:             (or ex
                                     (lambda (code)
                                       (let ((c (if (fixnum? code) (:- code :fixnum) 1)))
                                         (%cas-update-sig-box! e-box (lambda (xs) (cons c xs)))
                                         (raise (make-hermetic-process-exit c))))))
          HostProcessCap.)))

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

(def (host-process-current-pid) => :fixnum
  (let* ((cap (or (active-capability-slice 'host.process) PosixHostProcessCap.))
         (p   ((.@ cap current-pid))))
    (if (and (fixnum? p) (fx> p 0)) (:- p :fixnum) 1)))

(def (host-process-current-directory) => :string
  (let* ((cap (or (active-capability-slice 'host.process) PosixHostProcessCap.))
         (d   ((.@ cap current-directory))))
    (if (string? d) (:- d :string) ".")))

(def (host-process-command-line) => :list
  (let* ((cap (or (active-capability-slice 'host.process) PosixHostProcessCap.))
         (cl  ((.@ cap command-line))))
    (if (list? cl) (:- cl :list) '(""))))

(def (host-process-exit! (code : :fixnum := 0))
  (let ((cap (or (active-capability-slice 'host.process) PosixHostProcessCap.)))
    ((.@ cap exit!) code)))

(def (%posix-gc-collect!)
  (##gc)
  (void))

(def (%posix-vm-statistics)
  (##process-statistics))

(def (%make-virtual-vm-statistics (heap-bytes : :flonum))
  (let ((v (make-f64vector 22 0.0)))
    (f64vector-set! v 7 heap-bytes)
    v))

;; ── 3. HostOsTelemetryCap. (`host.telemetry`) ──────────────────────────────

(define-type HostOsTelemetryContract
  (.mix (Record os-kind:           [ProcedureType]
                page-size:         [ProcedureType]
                footprint-kb:      [ProcedureType]
                processor-count:   [ProcedureType]
                arch-name:         [ProcedureType]
                system-os-tag:     [ProcedureType]
                memory-headroom-mb: [ProcedureType]
                gc-collect!:       [ProcedureType]
                vm-statistics:     [ProcedureType])
        CapabilitySliceContract))

(.def (HostOsTelemetryCap. self [CapabilitySliceBase.])
  feature-name: 'host-os-telemetry-capability
  slice-name:   'host.telemetry
  .contract:    HostOsTelemetryContract)

(.def (PortableDefaultHostOsTelemetryCap. self [HostOsTelemetryCap.])
  provider-id:       'portable-default-host-telemetry
  registered?:       #t
  os-kind:           %posix-os-kind
  page-size:         %posix-page-size
  footprint-kb:      (lambda () 65536)
  processor-count:   %posix-processor-count
  arch-name:         %posix-arch-name
  system-os-tag:     %posix-system-os-tag
  memory-headroom-mb: %posix-default-memory-headroom-mb
  gc-collect!:       %posix-gc-collect!
  vm-statistics:     %posix-vm-statistics)

(def (make-host-os-telemetry-capability
       (id : :symbol) %os-kind %page-size %footprint-kb
       (%processor-count    #f)
       (%arch-name          #f)
       (%system-os-tag      #f)
       (%memory-headroom-mb #f)
       (%gc-collect!        #f)
       (%vm-statistics      #f))
  (.mix (.o provider-id:        id
            registered?:        #t
            os-kind:            %os-kind
            page-size:          %page-size
            footprint-kb:       %footprint-kb
            processor-count:    (or %processor-count %posix-processor-count)
            arch-name:          (or %arch-name %posix-arch-name)
            system-os-tag:      (or %system-os-tag %posix-system-os-tag)
            memory-headroom-mb: (or %memory-headroom-mb %posix-default-memory-headroom-mb)
            gc-collect!:        (or %gc-collect! %posix-gc-collect!)
            vm-statistics:      (or %vm-statistics %posix-vm-statistics))
        HostOsTelemetryCap.))

(def (make-hermetic-host-os-telemetry-capability
       (id : :symbol)
       os-kind:            (%os-kind : :symbol := 'portable)
       page-size:          (%page-size : :fixnum := 16384)
       footprint-kb:       (%footprint-kb : :fixnum := 65536)
       processor-count:    (%processor-count : :fixnum := 8)
       arch-name:          (%arch-name : :symbol := 'arm64)
       system-os-tag:      (%system-os-tag : :symbol := 'hermetic)
       total-mb:           (%total-mb : :fixnum := 32768)
       avail-mb:           (%avail-mb : :fixnum := 16384)
       virtual-heap-bytes: (%virtual-heap-bytes : :flonum := 0.0))
  (let ((gc-box (make-atomic-fxbox 0)))
    (.mix (.o provider-id:        id
              registered?:        #t
              hermetic-gc-box:    gc-box
              os-kind:            (lambda () %os-kind)
              page-size:          (lambda () %page-size)
              footprint-kb:       (lambda () %footprint-kb)
              processor-count:    (lambda () (fxmax 1 %processor-count))
              arch-name:          (lambda () %arch-name)
              system-os-tag:      (lambda () %system-os-tag)
              memory-headroom-mb: (lambda () (values %total-mb (fxmin %total-mb (fxmax 0 %avail-mb))))
              gc-collect!:        (lambda ()
                                    (atomic-fxbox-fetch-add! gc-box 1 (memory-order acquire-release))
                                    (void))
              vm-statistics:      (lambda () (%make-virtual-vm-statistics %virtual-heap-bytes)))
          HostOsTelemetryCap.)))

(def (hermetic-host-os-telemetry-gc-count cap) => :fixnum
  (atomic-fxbox-ref (.@ cap hermetic-gc-box) (memory-order acquire)))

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

(def (host-os-port-processor-count) => :fixnum
  (let* ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.))
         (n   ((.@ cap processor-count))))
    (if (and (fixnum? n) (fx> n 0)) (:- n :fixnum) 1)))

(def (host-os-port-arch-name) => :symbol
  (let* ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.))
         (a   ((.@ cap arch-name))))
    (if (symbol? a) (:- a :symbol) 'unknown)))

(def (host-os-port-system-os-tag) => :symbol
  (let* ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.))
         (t   ((.@ cap system-os-tag))))
    (if (symbol? t) (:- t :symbol) 'posix)))

(def (host-os-port-memory-headroom-mb)
  (let ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.)))
    ((.@ cap memory-headroom-mb))))

(def (host-os-port-gc-collect!) => :void
  (let ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.)))
    ((.@ cap gc-collect!))
    (void)))

(def (host-os-port-vm-statistics)
  (let ((cap (or (active-capability-slice 'host.telemetry) PortableDefaultHostOsTelemetryCap.)))
    ((.@ cap vm-statistics))))

;; ── 4. HostSignalCap. (`host.signal`) ──────────────────────────────────────

(define-type HostSignalContract
  (.mix (Record install-handler!: [ProcedureType]
                remove-handler!:  [ProcedureType]
                raise-self!:      [ProcedureType])
        CapabilitySliceContract))

(.def (HostSignalCap. self [CapabilitySliceBase.])
  feature-name: 'host-signal-capability
  slice-name:   'host.signal
  .contract:    HostSignalContract)

(.def (PosixHostSignalCap. self [HostSignalCap.])
  provider-id:      'posix-host-signal
  registered?:      #t
  install-handler!: %posix-signal-install-handler!
  remove-handler!:  %posix-signal-remove-handler!
  raise-self!:      %posix-signal-raise-self!)

(def (make-host-signal-capability (id : :symbol) %install! %remove! %raise!)
  (.mix (.o provider-id:      id
            registered?:      #t
            install-handler!: %install!
            remove-handler!:  %remove!
            raise-self!:      %raise!)
        HostSignalCap.))

;; Wait-free CAS-COW in-memory signal bus (ZERO OS kill(), ZERO POSIX signal
;; delivery; deterministic synchronous handler invocation for tests/sandboxes).
(def (make-hermetic-host-signal-capability (id : :symbol := 'hermetic-host-signal))
  (let ((h-box (make-atomic-box '()))
        (r-box (make-atomic-box '())))
    (.mix (.o provider-id:  id
              registered?:  #t
              handlers-box: h-box
              raised-box:   r-box
              install-handler!:
                (lambda (sig-sym thunk)
                  (%cas-update-sig-box! h-box
                    (lambda (xs) (%sym-alist-set xs sig-sym thunk)))
                  #t)
              remove-handler!:
                (lambda (sig-sym)
                  (%cas-update-sig-box! h-box
                    (lambda (xs) (%sym-alist-del xs sig-sym)))
                  #t)
              raise-self!:
                (lambda (sig-sym)
                  (%cas-update-sig-box! r-box (lambda (xs) (cons sig-sym xs)))
                  (let ((pair (%sym-alist-get
                                (:- (atomic-box-ref h-box (memory-order acquire)) :list)
                                sig-sym)))
                    (when (and pair (procedure? (cdr pair)))
                      ((cdr pair))))
                  #t))
          HostSignalCap.)))

(def (host-signal-capability? x) => :boolean
  (capability-slice-instance? x HostSignalCap.))

(def (register-host-signal-capability! cap)  (register-capability-slice! 'host.signal cap))
(def (unregister-host-signal-capability!)    (unregister-capability-slice! 'host.signal))
(def (active-host-signal-capability)         (or (active-capability-slice 'host.signal) PosixHostSignalCap.))
(def (with-host-signal-capability cap thunk) (with-capability-slice 'host.signal cap thunk))

(def (host-signal-install-handler! (sig-sym : :symbol) thunk) => :boolean
  (let ((cap (or (active-capability-slice 'host.signal) PosixHostSignalCap.)))
    (and ((.@ cap install-handler!) sig-sym thunk) #t)))

(def (host-signal-remove-handler! (sig-sym : :symbol)) => :boolean
  (let ((cap (or (active-capability-slice 'host.signal) PosixHostSignalCap.)))
    (and ((.@ cap remove-handler!) sig-sym) #t)))

(def (host-signal-raise-self! (sig-sym : :symbol)) => :boolean
  (let ((cap (or (active-capability-slice 'host.signal) PosixHostSignalCap.)))
    (and ((.@ cap raise-self!) sig-sym) #t)))
